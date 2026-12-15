import Foundation

public struct ScanResult: Sendable {
    public var sessions: [SessionSummary]
    public var statuses: [SourceScanStatus]
    public var parsedFileCount: Int
    public var cacheHitCount: Int
    public var scannedAt: Date

    public init(
        sessions: [SessionSummary],
        statuses: [SourceScanStatus],
        parsedFileCount: Int,
        cacheHitCount: Int,
        scannedAt: Date
    ) {
        self.sessions = sessions
        self.statuses = statuses
        self.parsedFileCount = parsedFileCount
        self.cacheHitCount = cacheHitCount
        self.scannedAt = scannedAt
    }
}

private struct EmptyFileRecord: Codable, Sendable {
    var fileSize: Int64
    var fileModifiedAt: Date
    var auxiliaryFingerprint: String?
}

private struct IndexCacheFile: Codable {
    var version: Int
    var entries: [String: SessionSummary]
    var emptyFiles: [String: EmptyFileRecord]?
}

/// Manages concurrent discovery, incremental mtime+size caching, and on-demand transcript loading.
public actor SessionIndexStore {
    private static let cacheVersion = 10
    private let parsers: [AgentSource: any AgentSessionParser]
    private let cacheURL: URL
    private var cache: [String: SessionSummary] = [:]
    private var emptyCache: [String: EmptyFileRecord] = [:]
    private var cacheLoaded = false
    private var cacheGeneration: UInt64 = 0
    private var pendingSaveTask: Task<Void, Never>? = nil

    public init(
        cacheURL: URL? = nil,
        parsers: [any AgentSessionParser] = [
            ClaudeCodeParser(),
            CodexParser(),
            AntigravityParser()
        ]
    ) {
        var map: [AgentSource: any AgentSessionParser] = [:]
        for p in parsers { map[p.source] = p }
        self.parsers = map

        if let cacheURL {
            self.cacheURL = cacheURL
        } else {
            self.cacheURL = AppStoragePaths.cachesDirectory()
                .appendingPathComponent("session-index-v3.plist")
        }
    }

    public func clearCache() {
        cacheGeneration &+= 1
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        cache.removeAll()
        emptyCache.removeAll()
        cacheLoaded = true
        try? FileManager.default.removeItem(at: cacheURL)
    }

    /// Scans all enabled sources concurrently, reusing cached summaries for unchanged files.
    public func scan(configurations: [SourceConfiguration]) async -> ScanResult {
        loadCacheIfNeeded()
        let scanGeneration = cacheGeneration

        let fm = FileManager.default
        var allDiscovered: [DiscoveredSessionFile] = []
        var filesBySource: [AgentSource: [DiscoveredSessionFile]] = [:]
        var existingPathsBySource: [AgentSource: [String]] = [:]
        var scannedPathsBySource: [AgentSource: [String]] = [:]

        for config in configurations {
            let paths = config.effectivePaths
            scannedPathsBySource[config.source] = paths
            existingPathsBySource[config.source] = paths.filter { fm.fileExists(atPath: $0) }

            guard config.isEnabled, let parser = parsers[config.source] else {
                filesBySource[config.source] = []
                continue
            }

            let files = parser.discoverSessionFiles(in: paths)
            filesBySource[config.source] = files
            allDiscovered.append(contentsOf: files)
        }

        let discoveredPaths = Set(allDiscovered.map(\.filePath))

        // Partition into cache hits (positive & negative) vs files needing (re)parsing
        var summaries: [SessionSummary] = []
        var filesToParse: [DiscoveredSessionFile] = []
        var cacheHits = 0

        for file in allDiscovered {
            if let cached = cache[file.filePath],
               cached.fileSize == file.fileSize,
               abs(cached.fileModifiedAt.timeIntervalSince(file.modifiedAt)) < 0.5,
               cached.auxiliaryFingerprint == file.auxiliaryFingerprint {
                summaries.append(cached)
                cacheHits += 1
            } else if let empty = emptyCache[file.filePath],
                      empty.fileSize == file.fileSize,
                      abs(empty.fileModifiedAt.timeIntervalSince(file.modifiedAt)) < 0.5,
                      empty.auxiliaryFingerprint == file.auxiliaryFingerprint {
                cacheHits += 1
            } else {
                filesToParse.append(file)
            }
        }

        // Parse modified/new files concurrently
        let parsersCopy = self.parsers
        let parsedPairs: [(DiscoveredSessionFile, SessionSummary?)] = await withTaskGroup(of: (DiscoveredSessionFile, SessionSummary?).self) { group in
            for file in filesToParse {
                guard let parser = parsersCopy[file.source] else { continue }
                group.addTask {
                    let summary = try? parser.parseSummary(file: file)
                    return (file, summary)
                }
            }
            var results: [(DiscoveredSessionFile, SessionSummary?)] = []
            results.reserveCapacity(filesToParse.count)
            for await item in group {
                results.append(item)
            }
            return results
        }

        if scanGeneration == cacheGeneration {
            var updatedCache = cache.filter { discoveredPaths.contains($0.key) }
            var updatedEmpty = emptyCache.filter { discoveredPaths.contains($0.key) }
            for (file, maybeSummary) in parsedPairs {
                if let summary = maybeSummary {
                    summaries.append(summary)
                    updatedCache[file.filePath] = summary
                    updatedEmpty.removeValue(forKey: file.filePath)
                } else {
                    updatedCache.removeValue(forKey: file.filePath)
                    updatedEmpty[file.filePath] = EmptyFileRecord(
                        fileSize: file.fileSize,
                        fileModifiedAt: file.modifiedAt,
                        auxiliaryFingerprint: file.auxiliaryFingerprint
                    )
                }
            }

            let cacheChanged = !filesToParse.isEmpty
                || updatedCache.count != cache.count
                || updatedEmpty.count != emptyCache.count
            cache = updatedCache
            emptyCache = updatedEmpty
            if cacheChanged {
                scheduleDeferredCacheSave(generation: scanGeneration)
            }
        } else {
            // `clearCache()` ran while this scan was suspended; return parsed results without repopulating cleared cache.
            for (_, maybeSummary) in parsedPairs {
                if let summary = maybeSummary {
                    summaries.append(summary)
                }
            }
        }

        // Deduplicate by `SessionSummary.id` (e.g., if Codex `sessions` and `archived_sessions` contain the same sessionId)
        // preferring the fresher/larger record so SwiftUI `ForEach` and dictionary lookups never crash on duplicate IDs.
        var dedupById: [String: SessionSummary] = [:]
        dedupById.reserveCapacity(summaries.count)
        for summary in summaries {
            if let existing = dedupById[summary.id] {
                if summary.updatedAt > existing.updatedAt
                    || (summary.updatedAt == existing.updatedAt && summary.fileSize > existing.fileSize) {
                    dedupById[summary.id] = summary
                }
            } else {
                dedupById[summary.id] = summary
            }
        }
        summaries = Array(dedupById.values)

        // Sort sessions by most recently updated first
        summaries.sort { $0.updatedAt > $1.updatedAt }

        let now = Date()
        var sessionCountBySource: [AgentSource: Int] = [:]
        for s in summaries where !s.isSubagent {
            sessionCountBySource[s.source, default: 0] += 1
        }

        let statuses = configurations.map { config in
            SourceScanStatus(
                source: config.source,
                isEnabled: config.isEnabled,
                scannedPaths: scannedPathsBySource[config.source] ?? [],
                existingPaths: existingPathsBySource[config.source] ?? [],
                discoveredFileCount: filesBySource[config.source]?.count ?? 0,
                indexedSessionCount: sessionCountBySource[config.source] ?? 0,
                lastScannedAt: now
            )
        }

        return ScanResult(
            sessions: summaries,
            statuses: statuses,
            parsedFileCount: filesToParse.count,
            cacheHitCount: cacheHits,
            scannedAt: now
        )
    }

    public func loadTranscript(for session: SessionSummary) async throws -> SessionTranscript {
        guard let parser = parsers[session.source] else {
            return SessionTranscript(sessionId: session.sessionId, source: session.source, messages: [])
        }
        return try parser.parseTranscript(filePath: session.filePath, sessionId: session.sessionId)
    }

    private func loadCacheIfNeeded() {
        guard !cacheLoaded else { return }
        cacheLoaded = true
        guard let data = try? Data(contentsOf: cacheURL), !data.isEmpty else { return }
        // Fast binary plist path (5-10x faster than JSON + ISO8601), with transparent JSON fallback.
        if data.count >= 6,
           data[data.startIndex] == UInt8(ascii: "b"),
           data[data.index(data.startIndex, offsetBy: 1)] == UInt8(ascii: "p"),
           data[data.index(data.startIndex, offsetBy: 2)] == UInt8(ascii: "l"),
           data[data.index(data.startIndex, offsetBy: 3)] == UInt8(ascii: "i"),
           data[data.index(data.startIndex, offsetBy: 4)] == UInt8(ascii: "s"),
           data[data.index(data.startIndex, offsetBy: 5)] == UInt8(ascii: "t") {
            if let decoded = try? PropertyListDecoder().decode(IndexCacheFile.self, from: data),
               decoded.version == Self.cacheVersion {
                cache = decoded.entries
                emptyCache = decoded.emptyFiles ?? [:]
                return
            }
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(IndexCacheFile.self, from: data),
           decoded.version == Self.cacheVersion {
            cache = decoded.entries
            emptyCache = decoded.emptyFiles ?? [:]
        }
    }

    private func scheduleDeferredCacheSave(generation: UInt64) {
        pendingSaveTask?.cancel()
        let url = cacheURL
        let needsImmediatePersist = !FileManager.default.fileExists(atPath: url.path)

        if needsImmediatePersist {
            persistCacheIfCurrent(generation: generation)
            return
        }

        pendingSaveTask = Task(priority: .background) {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self.persistCacheIfCurrent(generation: generation)
        }
    }

    private func persistCacheIfCurrent(generation: UInt64) {
        guard cacheGeneration == generation else { return }
        Self.writeCacheFile(entries: cache, emptyFiles: emptyCache, to: cacheURL, version: Self.cacheVersion)
    }

    private static func writeCacheFile(
        entries: [String: SessionSummary],
        emptyFiles: [String: EmptyFileRecord],
        to url: URL,
        version: Int
    ) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payload = IndexCacheFile(
            version: version,
            entries: entries,
            emptyFiles: emptyFiles.isEmpty ? nil : emptyFiles
        )
        if let data = try? encoder.encode(payload) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
