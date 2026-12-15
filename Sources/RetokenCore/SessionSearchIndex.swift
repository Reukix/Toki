import Foundation
import SQLite3

// MARK: - Full-Text Search Models

public enum SearchHitRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case user
    case assistant
    case tool
    case file
    case note
    case meta

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .user: return "提问"
        case .assistant: return "回复"
        case .tool: return "工具"
        case .file: return "改动文件"
        case .note: return "笔记/标签"
        case .meta: return "标题"
        }
    }

    public var symbolName: String {
        switch self {
        case .user: return "person.fill"
        case .assistant: return "sparkles"
        case .tool: return "wrench.and.screwdriver"
        case .file: return "doc.badge.gearshape"
        case .note: return "note.text"
        case .meta: return "text.bubble"
        }
    }
}

public enum SearchScopeFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case conversation = "对话"
    case files = "文件"
    case tools = "工具输出"
    case notes = "笔记"

    public var id: String { rawValue }

    public var allowedRoles: Set<SearchHitRole>? {
        switch self {
        case .all: return nil
        case .conversation: return [.user, .assistant, .meta]
        case .files: return [.file]
        case .tools: return [.tool]
        case .notes: return [.note]
        }
    }
}

public struct SessionSearchHit: Identifiable, Hashable, Sendable {
    public let id: String
    public let sessionId: String
    public let source: AgentSource
    public let sessionTitle: String
    public let projectName: String
    public let updatedAt: Date
    public let messageId: String
    public let turnIndex: Int
    public let role: SearchHitRole
    public let snippet: String
    public let highlightTerms: [String]
    public let sessionMatchCount: Int
    public let score: Double

    public init(
        id: String,
        sessionId: String,
        source: AgentSource,
        sessionTitle: String,
        projectName: String,
        updatedAt: Date,
        messageId: String,
        turnIndex: Int,
        role: SearchHitRole,
        snippet: String,
        highlightTerms: [String],
        sessionMatchCount: Int,
        score: Double
    ) {
        self.id = id
        self.sessionId = sessionId
        self.source = source
        self.sessionTitle = sessionTitle
        self.projectName = projectName
        self.updatedAt = updatedAt
        self.messageId = messageId
        self.turnIndex = turnIndex
        self.role = role
        self.snippet = snippet
        self.highlightTerms = highlightTerms
        self.sessionMatchCount = sessionMatchCount
        self.score = score
    }
}

public struct SearchIndexStatus: Hashable, Sendable {
    public let indexedSessionCount: Int
    public let totalSessionCount: Int
    public let indexedDocumentCount: Int
    public let isIndexing: Bool
    public let lastIndexedAt: Date?

    public static let empty = SearchIndexStatus(
        indexedSessionCount: 0,
        totalSessionCount: 0,
        indexedDocumentCount: 0,
        isIndexing: false,
        lastIndexedAt: nil
    )

    public init(
        indexedSessionCount: Int,
        totalSessionCount: Int,
        indexedDocumentCount: Int,
        isIndexing: Bool,
        lastIndexedAt: Date?
    ) {
        self.indexedSessionCount = indexedSessionCount
        self.totalSessionCount = totalSessionCount
        self.indexedDocumentCount = indexedDocumentCount
        self.isIndexing = isIndexing
        self.lastIndexedAt = lastIndexedAt
    }
}

// MARK: - SQLite FTS5 Cross-Session Search Index (Zero External Dependencies)

/// Incremental local SQLite3 FTS5 full-text search engine across all sessions (Claude Code, Codex, Antigravity),
/// supporting both CJK (Chinese/Japanese/Korean) and code/identifier queries with millisecond latency.
public actor SessionSearchIndex {
    private static let schemaVersion = "2"
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private final class HandleBox: @unchecked Sendable {
        var raw: OpaquePointer? = nil

        func close() {
            if let handle = raw {
                sqlite3_close(handle)
                raw = nil
            }
        }

        deinit {
            close()
        }
    }

    private let dbURL: URL
    private let parsers: [AgentSource: any AgentSessionParser]
    private let handleBox = HandleBox()
    private var db: OpaquePointer? {
        get { handleBox.raw }
        set { handleBox.raw = newValue }
    }
    private var isInitialized = false
    private var indexGeneration: UInt64 = 0
    private var annotationMutationSeq: UInt64 = 0
    private var annotationMutationEpochs: [String: UInt64] = [:]

    public init(
        databaseURL: URL? = nil,
        parsers: [any AgentSessionParser] = [
            ClaudeCodeParser(),
            CodexParser(),
            AntigravityParser()
        ]
    ) {
        if let databaseURL {
            self.dbURL = databaseURL
        } else {
            self.dbURL = AppStoragePaths.cachesDirectory()
                .appendingPathComponent("session-fts-v1.sqlite")
        }
        var map: [AgentSource: any AgentSessionParser] = [:]
        for p in parsers { map[p.source] = p }
        self.parsers = map
    }

    // MARK: - Incremental Indexing

    public func syncIndex(
        sessions: [SessionSummary],
        annotations: [String: SessionAnnotation] = [:],
        onProgress: (@Sendable (SearchIndexStatus) -> Void)? = nil
    ) async -> SearchIndexStatus {
        indexGeneration &+= 1
        let myGeneration = indexGeneration
        let startAnnEpoch = annotationMutationSeq
        guard ensureOpen() else { return .empty }

        let existingMeta = loadIndexedSessionFingerprints()
        let activeIds = Set(sessions.map(\.id))

        // 1. Remove sessions that no longer exist on disk
        let staleIds = existingMeta.keys.filter { !activeIds.contains($0) }
        if !staleIds.isEmpty {
            execute("BEGIN IMMEDIATE;")
            for sid in staleIds {
                deleteSessionRows(sessionId: sid)
            }
            execute("COMMIT;")
        }

        // 2. Partition into unchanged vs dirty/new sessions, and detect annotation drift on unchanged sessions
        var toIndex: [SessionSummary] = []
        var annotationsToSync: [(sessionId: String, annotation: SessionAnnotation?, fp: String)] = []
        var alreadyIndexedCount = 0
        for session in sessions {
            guard !session.filePath.hasPrefix("demo://") else { continue }
            if let fp = existingMeta[session.id],
               fp.fileSize == session.fileSize,
               abs(fp.fileMtime - session.fileModifiedAt.timeIntervalSince1970) < 0.5,
               fp.auxFingerprint == (session.auxiliaryFingerprint ?? "") {
                alreadyIndexedCount += 1
                let ann = annotations[session.id]
                let desiredAnnFp = Self.annotationFingerprint(ann)
                if fp.annotationFp != desiredAnnFp,
                   (annotationMutationEpochs[session.id] ?? 0) <= startAnnEpoch {
                    annotationsToSync.append((session.id, ann, desiredAnnFp))
                }
            } else {
                toIndex.append(session)
            }
        }

        if !annotationsToSync.isEmpty {
            execute("BEGIN IMMEDIATE;")
            for item in annotationsToSync {
                deleteAnnotationRows(sessionId: item.sessionId)
                if let ann = item.annotation, let doc = Self.makeAnnotationDocument(ann) {
                    insertDocument(sessionId: item.sessionId, doc: doc)
                }
                updateSessionAnnotationFingerprint(sessionId: item.sessionId, fingerprint: item.fp)
            }
            execute("COMMIT;")
        }

        let totalTarget = alreadyIndexedCount + toIndex.count
        if toIndex.isEmpty {
            let docCount = countIndexedDocuments()
            return SearchIndexStatus(
                indexedSessionCount: alreadyIndexedCount,
                totalSessionCount: totalTarget,
                indexedDocumentCount: docCount,
                isIndexing: false,
                lastIndexedAt: Date()
            )
        }

        onProgress?(SearchIndexStatus(
            indexedSessionCount: alreadyIndexedCount,
            totalSessionCount: totalTarget,
            indexedDocumentCount: countIndexedDocuments(),
            isIndexing: true,
            lastIndexedAt: nil
        ))

        // Process most-recently updated sessions first so recent work is immediately searchable
        toIndex.sort { $0.updatedAt > $1.updatedAt }

        var completed = alreadyIndexedCount
        let batchSize = 8
        var cursor = 0

        while cursor < toIndex.count {
            if Task.isCancelled || indexGeneration != myGeneration || db == nil { break }
            let end = min(cursor + batchSize, toIndex.count)
            let batch = Array(toIndex[cursor..<end])
            cursor = end

            // Parse transcripts for this batch off the SQLite transaction lock
            var preparedBatch: [(session: SessionSummary, docs: [PreparedDoc], annFp: String)] = []
            preparedBatch.reserveCapacity(batch.count)
            for session in batch {
                let parser = parsers[session.source]
                let transcript = try? parser?.parseTranscript(filePath: session.filePath, sessionId: session.sessionId)
                let ann = annotations[session.id]
                let docs = Self.extractDocuments(
                    session: session,
                    transcript: transcript,
                    annotation: ann
                )
                preparedBatch.append((session, docs, Self.annotationFingerprint(ann)))
            }

            // Re-verify generation/handle before touching SQLite
            if Task.isCancelled || indexGeneration != myGeneration || db == nil { break }

            // Write batch in a single fast SQLite transaction
            execute("BEGIN IMMEDIATE;")
            for item in preparedBatch {
                let hasNewerLiveAnnotation = (annotationMutationEpochs[item.session.id] ?? 0) > startAnnEpoch
                if hasNewerLiveAnnotation {
                    let preservedAnnFp = querySessionAnnotationFingerprint(sessionId: item.session.id)
                    deleteNonAnnotationSessionRows(sessionId: item.session.id)
                    insertSessionRecord(item.session, annotationFp: preservedAnnFp)
                    for doc in item.docs where doc.role != .note {
                        insertDocument(sessionId: item.session.id, doc: doc)
                    }
                } else {
                    deleteSessionRows(sessionId: item.session.id)
                    insertSessionRecord(item.session, annotationFp: item.annFp)
                    for doc in item.docs {
                        insertDocument(sessionId: item.session.id, doc: doc)
                    }
                }
            }
            execute("COMMIT;")

            completed += batch.count
            onProgress?(SearchIndexStatus(
                indexedSessionCount: completed,
                totalSessionCount: totalTarget,
                indexedDocumentCount: countIndexedDocuments(),
                isIndexing: cursor < toIndex.count,
                lastIndexedAt: nil
            ))

            // Yield briefly between batches to keep interactive queries & UI responsive
            await Task.yield()
            if Task.isCancelled || indexGeneration != myGeneration || db == nil { break }
        }

        let finished = indexGeneration == myGeneration && db != nil
        return SearchIndexStatus(
            indexedSessionCount: finished ? completed : 0,
            totalSessionCount: finished ? totalTarget : 0,
            indexedDocumentCount: finished ? countIndexedDocuments() : 0,
            isIndexing: false,
            lastIndexedAt: finished ? Date() : nil
        )
    }

    /// Updates just the user note/tag document for a single session in O(1) without re-parsing JSONL.
    public func updateAnnotation(sessionId: String, annotation: SessionAnnotation?) {
        annotationMutationSeq &+= 1
        annotationMutationEpochs[sessionId] = annotationMutationSeq
        guard ensureOpen() else { return }
        execute("BEGIN IMMEDIATE;")
        deleteAnnotationRows(sessionId: sessionId)
        if let ann = annotation, let doc = Self.makeAnnotationDocument(ann) {
            insertDocument(sessionId: sessionId, doc: doc)
        }
        updateSessionAnnotationFingerprint(sessionId: sessionId, fingerprint: Self.annotationFingerprint(annotation))
        execute("COMMIT;")
    }

    public func clearAll() {
        indexGeneration &+= 1
        annotationMutationEpochs.removeAll()
        handleBox.close()
        isInitialized = false
        try? FileManager.default.removeItem(at: dbURL)
        try? FileManager.default.removeItem(atPath: dbURL.path + "-wal")
        try? FileManager.default.removeItem(atPath: dbURL.path + "-shm")
    }

    // MARK: - Search Query

    public func search(
        query rawQuery: String,
        sourceFilter: AgentSource? = nil,
        projectFilter: String? = nil,
        scope: SearchScopeFilter = .all,
        allowedSessionIds: Set<String>? = nil,
        limit: Int = 60
    ) -> [SessionSearchHit] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, ensureOpen(), let db else { return [] }
        if let allowedSessionIds, allowedSessionIds.isEmpty { return [] }
        guard let ftsExpr = Self.buildFTSMatchExpression(from: trimmed) else { return [] }

        let queryTerms = Self.extractHighlightTerms(from: trimmed)

        var whereClauses = "WHERE docs_fts MATCH ?"
        var bindStrings: [String] = [ftsExpr]

        if let sourceFilter {
            whereClauses += " AND s.source = ?"
            bindStrings.append(sourceFilter.rawValue)
        }
        if let projectFilter, !projectFilter.isEmpty {
            whereClauses += " AND s.project_name = ?"
            bindStrings.append(projectFilter)
        }
        if let roles = scope.allowedRoles, !roles.isEmpty {
            let placeholders = roles.map { _ in "?" }.joined(separator: ",")
            whereClauses += " AND d.role IN (\(placeholders))"
            for r in roles { bindStrings.append(r.rawValue) }
        }
        if let allowedSessionIds {
            if allowedSessionIds.count <= 500 {
                let placeholders = allowedSessionIds.map { _ in "?" }.joined(separator: ",")
                whereClauses += " AND d.session_id IN (\(placeholders))"
                for sid in allowedSessionIds { bindStrings.append(sid) }
            } else {
                execute("CREATE TEMP TABLE IF NOT EXISTS _allowed_sessions (session_id TEXT PRIMARY KEY);")
                execute("DELETE FROM _allowed_sessions;")
                execute("BEGIN IMMEDIATE;")
                var insStmt: OpaquePointer? = nil
                if sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO _allowed_sessions (session_id) VALUES (?);", -1, &insStmt, nil) == SQLITE_OK,
                   let insStmt {
                    for sid in allowedSessionIds {
                        sqlite3_reset(insStmt)
                        sqlite3_bind_text(insStmt, 1, sid, -1, Self.sqliteTransient)
                        sqlite3_step(insStmt)
                    }
                    sqlite3_finalize(insStmt)
                }
                execute("COMMIT;")
                whereClauses += " AND d.session_id IN (SELECT session_id FROM _allowed_sessions)"
            }
        }

        // Push per-session deduplication, total match counts, and filtering into SQL BEFORE LIMIT
        // so prolific sessions or filtered-out sessions never crowd out valid matches.
        let safeLimit = max(1, limit)
        let sql = """
        WITH matched AS (
            SELECT d.doc_id, d.session_id, s.source, s.title, s.project_name, s.updated_at,
                   d.message_id, d.turn_index, d.role, d.raw_text, bm25(docs_fts) AS rank
            FROM docs_fts
            JOIN docs d ON d.doc_id = docs_fts.rowid
            JOIN indexed_sessions s ON s.session_id = d.session_id
            \(whereClauses)
        ),
        ranked AS (
            SELECT *,
                   ROW_NUMBER() OVER (PARTITION BY session_id ORDER BY rank ASC, doc_id ASC) AS rn,
                   COUNT(*) OVER (PARTITION BY session_id) AS session_match_count
            FROM matched
        )
        SELECT doc_id, session_id, source, title, project_name, updated_at,
               message_id, turn_index, role, raw_text, rank, session_match_count
        FROM ranked
        WHERE rn = 1
        ORDER BY rank ASC, updated_at DESC
        LIMIT \(safeLimit);
        """

        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        for (idx, val) in bindStrings.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), val, -1, Self.sqliteTransient)
        }

        var hits: [SessionSearchHit] = []
        hits.reserveCapacity(safeLimit)
        while sqlite3_step(stmt) == SQLITE_ROW {
            let docId = sqlite3_column_int64(stmt, 0)
            guard let sidPtr = sqlite3_column_text(stmt, 1),
                  let srcPtr = sqlite3_column_text(stmt, 2),
                  let titlePtr = sqlite3_column_text(stmt, 3),
                  let projPtr = sqlite3_column_text(stmt, 4),
                  let msgPtr = sqlite3_column_text(stmt, 6),
                  let rolePtr = sqlite3_column_text(stmt, 8),
                  let rawPtr = sqlite3_column_text(stmt, 9) else { continue }

            let sid = String(cString: sidPtr)
            guard let source = AgentSource(rawValue: String(cString: srcPtr)) else { continue }
            let role = SearchHitRole(rawValue: String(cString: rolePtr)) ?? .assistant
            let rawText = String(cString: rawPtr)
            let matchCount = max(1, Int(sqlite3_column_int(stmt, 11)))
            let snippet = Self.extractSnippet(from: rawText, terms: queryTerms, maxChars: 170)

            hits.append(SessionSearchHit(
                id: "\(sid)::\(docId)",
                sessionId: sid,
                source: source,
                sessionTitle: String(cString: titlePtr),
                projectName: String(cString: projPtr),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                messageId: String(cString: msgPtr),
                turnIndex: Int(sqlite3_column_int(stmt, 7)),
                role: role,
                snippet: snippet,
                highlightTerms: queryTerms,
                sessionMatchCount: matchCount,
                score: sqlite3_column_double(stmt, 10)
            ))
        }
        return hits
    }

    // MARK: - In-Memory Demo Search Fallback

    public static func searchInMemory(
        query rawQuery: String,
        sessions: [SessionSummary],
        transcripts: [String: SessionTranscript],
        annotations: [String: SessionAnnotation] = [:],
        sourceFilter: AgentSource? = nil,
        projectFilter: String? = nil,
        scope: SearchScopeFilter = .all,
        allowedSessionIds: Set<String>? = nil,
        limit: Int = 40
    ) -> [SessionSearchHit] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let terms = extractHighlightTerms(from: trimmed)
        guard !terms.isEmpty else { return [] }

        var results: [SessionSearchHit] = []
        for session in sessions.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            if let sourceFilter, session.source != sourceFilter { continue }
            if let projectFilter, session.projectName != projectFilter { continue }
            if let allowedSessionIds, !allowedSessionIds.contains(session.id) { continue }

            let docs = extractDocuments(
                session: session,
                transcript: transcripts[session.id],
                annotation: annotations[session.id]
            )
            var matchedDocs: [PreparedDoc] = []
            for doc in docs {
                if let allowedRoles = scope.allowedRoles, !allowedRoles.contains(doc.role) { continue }
                let lower = doc.rawText.lowercased()
                if terms.allSatisfy({ lower.contains($0.lowercased()) }) {
                    matchedDocs.append(doc)
                }
            }
            if let best = matchedDocs.first {
                results.append(SessionSearchHit(
                    id: "\(session.id)::\(best.messageId)::\(best.role.rawValue)",
                    sessionId: session.id,
                    source: session.source,
                    sessionTitle: session.title,
                    projectName: session.projectName,
                    updatedAt: session.updatedAt,
                    messageId: best.messageId,
                    turnIndex: best.turnIndex,
                    role: best.role,
                    snippet: extractSnippet(from: best.rawText, terms: terms, maxChars: 170),
                    highlightTerms: terms,
                    sessionMatchCount: matchedDocs.count,
                    score: 0
                ))
                if results.count >= limit { break }
            }
        }
        return results
    }

    // MARK: - CJK-Aware Tokenization & Snippet Helpers

    /// Inserts spaces around CJK / Kana / Hangul characters while preserving ASCII/code identifiers
    /// so SQLite FTS5 `unicode61` accurately indexes and matches 1-char, 2-char, and multi-char CJK queries
    /// alongside identifiers like `AppState.swift` or `sqlite3_open_v2`.
    public static func tokenizeForFTS(_ input: String) -> String {
        guard !input.isEmpty else { return "" }
        var out = String()
        out.reserveCapacity(input.count + input.count / 4)
        var prevWasSpace = true

        for scalar in input.unicodeScalars {
            if isCJKLikeScalar(scalar) {
                if !prevWasSpace { out.append(" ") }
                out.unicodeScalars.append(scalar)
                out.append(" ")
                prevWasSpace = true
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !prevWasSpace {
                    out.append(" ")
                    prevWasSpace = true
                }
            } else {
                out.unicodeScalars.append(scalar)
                prevWasSpace = false
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Converts a user search string into a safe FTS5 MATCH expression.
    public static func buildFTSMatchExpression(from rawQuery: String) -> String? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Split by whitespace; each term becomes an FTS5 clause joined by AND.
        let rawTerms = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            .filter { !$0.isEmpty }
        guard !rawTerms.isEmpty else { return nil }

        var clauses: [String] = []
        for term in rawTerms.prefix(10) {
            let hasCJK = term.unicodeScalars.contains(where: isCJKLikeScalar)
            let hasAlnum = term.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) })
            // Skip pure operator/punctuation tokens (e.g. "=", "&&", "->", "/") that unicode61 discards
            guard hasCJK || hasAlnum else { continue }

            if hasCJK {
                let spaced = tokenizeForFTS(term)
                let cleaned = sanitizeFTSText(spaced)
                if !cleaned.isEmpty {
                    clauses.append("\"\(cleaned)\"")
                }
            } else {
                let cleaned = sanitizeFTSText(term)
                if !cleaned.isEmpty {
                    // Use quoted prefix match only when token contains valid word/path chars
                    // and ends on an actual FTS5 tokenchar (never trailing/leading "/").
                    let isSimpleToken = !cleaned.hasPrefix("/")
                        && !cleaned.hasSuffix("/")
                        && !cleaned.contains("//")
                        && cleaned.unicodeScalars.allSatisfy { s in
                            CharacterSet.alphanumerics.contains(s)
                                || s == "_" || s == "-" || s == "." || s == "/"
                        }
                    if isSimpleToken {
                        clauses.append("\"\(cleaned)\"*")
                    } else {
                        clauses.append("\"\(cleaned)\"")
                    }
                }
            }
        }
        guard !clauses.isEmpty else { return nil }
        return clauses.joined(separator: " AND ")
    }

    public static func extractHighlightTerms(from rawQuery: String) -> [String] {
        rawQuery
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            .filter { !$0.isEmpty }
    }

    public static func extractSnippet(from rawText: String, terms: [String], maxChars: Int = 170) -> String {
        let collapsed = rawText
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return "" }
        if collapsed.count <= maxChars { return collapsed }

        // Locate earliest occurrence of any search term
        var earliest: String.Index? = nil
        for term in terms {
            if let range = collapsed.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                if earliest == nil || range.lowerBound < earliest! {
                    earliest = range.lowerBound
                }
            }
        }

        let start: String.Index
        if let matchPos = earliest {
            let leadBack = min(48, maxChars / 3)
            start = collapsed.index(matchPos, offsetBy: -leadBack, limitedBy: collapsed.startIndex) ?? collapsed.startIndex
        } else {
            start = collapsed.startIndex
        }

        let end = collapsed.index(start, offsetBy: maxChars, limitedBy: collapsed.endIndex) ?? collapsed.endIndex
        var snippet = String(collapsed[start..<end]).trimmingCharacters(in: .whitespaces)
        if start > collapsed.startIndex { snippet = "…" + snippet }
        if end < collapsed.endIndex { snippet += "…" }
        return snippet
    }

    private static func sanitizeFTSText(_ s: String) -> String {
        s.replacingOccurrences(of: "\"", with: " ")
            .replacingOccurrences(of: "*", with: " ")
            .replacingOccurrences(of: "^", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isCJKLikeScalar(_ s: UnicodeScalar) -> Bool {
        let v = s.value
        return (0x4E00...0x9FFF).contains(v)
            || (0x3400...0x4DBF).contains(v)
            || (0xF900...0xFAFF).contains(v)
            || (0x3040...0x30FF).contains(v)
            || (0xAC00...0xD7AF).contains(v)
            || (0x20000...0x2A6DF).contains(v)
    }

    // MARK: - Document Extraction

    private struct PreparedDoc {
        let messageId: String
        let turnIndex: Int
        let role: SearchHitRole
        let timestamp: Date?
        let rawText: String
    }

    private static func extractDocuments(
        session: SessionSummary,
        transcript: SessionTranscript?,
        annotation: SessionAnnotation?
    ) -> [PreparedDoc] {
        var docs: [PreparedDoc] = []

        // 1. Session Metadata document
        var metaParts: [String] = [session.title, session.projectName, session.primaryModel, session.sessionId]
        if let path = session.projectPath, !path.isEmpty { metaParts.append(path) }
        if let branch = session.gitBranch, !branch.isEmpty { metaParts.append(branch) }
        if !session.firstPromptPreview.isEmpty && session.firstPromptPreview != session.title {
            metaParts.append(session.firstPromptPreview)
        }
        if !session.invokedSkills.isEmpty {
            metaParts.append("skills: " + session.invokedSkills.joined(separator: " "))
        }
        let metaRaw = metaParts.joined(separator: " · ")
        docs.append(PreparedDoc(
            messageId: "__meta__",
            turnIndex: 0,
            role: .meta,
            timestamp: session.updatedAt,
            rawText: capText(metaRaw, maxChars: 2000)
        ))

        // 2. Touched files document
        if !session.touchedFiles.isEmpty {
            let filesRaw = session.touchedFiles.joined(separator: "\n")
            docs.append(PreparedDoc(
                messageId: "__files__",
                turnIndex: 0,
                role: .file,
                timestamp: session.updatedAt,
                rawText: capText(filesRaw, maxChars: 4000)
            ))
        }

        // 3. Annotation (tags & note) document
        if let annotation, let annDoc = makeAnnotationDocument(annotation) {
            docs.append(annDoc)
        }

        // 4. Transcript messages
        if let transcript {
            var turnIndex = 0
            for msg in transcript.messages {
                if msg.role == .user {
                    turnIndex += 1
                    if let text = msg.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                        docs.append(PreparedDoc(
                            messageId: msg.id,
                            turnIndex: turnIndex,
                            role: .user,
                            timestamp: msg.timestamp,
                            rawText: capText(text, maxChars: 6000)
                        ))
                    }
                } else {
                    if turnIndex == 0 {
                        turnIndex = 1
                    }
                    if msg.role == .assistant {
                        var parts: [String] = []
                        if let text = msg.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                            parts.append(text)
                        }
                        if !msg.toolCalls.isEmpty {
                            let toolSummary = msg.toolCalls.map { "\($0.name) \($0.argumentsPreview)" }.joined(separator: "\n")
                            parts.append(toolSummary)
                        }
                        if !parts.isEmpty {
                            docs.append(PreparedDoc(
                                messageId: msg.id,
                                turnIndex: turnIndex,
                                role: .assistant,
                                timestamp: msg.timestamp,
                                rawText: capText(parts.joined(separator: "\n"), maxChars: 6000)
                            ))
                        }
                    } else if msg.role == .tool, let res = msg.toolResult {
                        let trimmed = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            let prefix = res.toolName.map { "[\($0)] " } ?? ""
                            docs.append(PreparedDoc(
                                messageId: msg.id,
                                turnIndex: turnIndex,
                                role: .tool,
                                timestamp: msg.timestamp,
                                rawText: capText(prefix + trimmed, maxChars: 2400)
                            ))
                        }
                    }
                }
            }
        }

        return docs
    }

    private static func makeAnnotationDocument(_ annotation: SessionAnnotation) -> PreparedDoc? {
        var parts: [String] = []
        if !annotation.tags.isEmpty {
            parts.append(annotation.tags.map { "#\($0)" }.joined(separator: " "))
        }
        let note = annotation.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            parts.append(note)
        }
        guard !parts.isEmpty else { return nil }
        return PreparedDoc(
            messageId: "__note__",
            turnIndex: 0,
            role: .note,
            timestamp: annotation.updatedAt,
            rawText: capText(parts.joined(separator: "\n"), maxChars: 4000)
        )
    }

    private static func capText(_ text: String, maxChars: Int) -> String {
        if text.count <= maxChars { return text }
        return String(text.prefix(maxChars))
    }

    // MARK: - SQLite Plumbing

    private static func annotationFingerprint(_ annotation: SessionAnnotation?) -> String {
        guard let annotation else { return "" }
        let note = annotation.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !annotation.tags.isEmpty || !note.isEmpty else { return "" }
        return annotation.tags.joined(separator: "\u{1F}") + "\u{1E}" + note
    }

    private struct SessionFingerprint {
        let fileSize: Int64
        let fileMtime: Double
        let auxFingerprint: String
        let annotationFp: String
    }

    private func ensureOpen() -> Bool {
        if isInitialized && db != nil { return true }
        let dir = dbURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var handle: OpaquePointer? = nil
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(dbURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            return false
        }
        self.db = handle
        sqlite3_busy_timeout(handle, 2500)
        execute("PRAGMA journal_mode = WAL;")
        execute("PRAGMA synchronous = NORMAL;")
        execute("PRAGMA temp_store = MEMORY;")

        // Verify schema version; recreate cleanly if upgraded
        execute("CREATE TABLE IF NOT EXISTS index_meta (key TEXT PRIMARY KEY, value TEXT);")
        if queryMetaValue(forKey: "schema_version") != Self.schemaVersion {
            execute("DROP TABLE IF EXISTS docs_fts;")
            execute("DROP TABLE IF EXISTS docs;")
            execute("DROP TABLE IF EXISTS indexed_sessions;")
            execute("INSERT OR REPLACE INTO index_meta (key, value) VALUES ('schema_version', '\(Self.schemaVersion)');")
        }

        execute("""
        CREATE TABLE IF NOT EXISTS indexed_sessions (
            session_id TEXT PRIMARY KEY,
            source TEXT NOT NULL,
            title TEXT NOT NULL,
            project_name TEXT NOT NULL,
            file_path TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            file_mtime REAL NOT NULL,
            aux_fingerprint TEXT NOT NULL,
            updated_at REAL NOT NULL,
            annotation_fp TEXT NOT NULL DEFAULT ''
        );
        """)
        if !tableHasColumn("indexed_sessions", column: "annotation_fp") {
            execute("ALTER TABLE indexed_sessions ADD COLUMN annotation_fp TEXT NOT NULL DEFAULT '';")
        }
        execute("""
        CREATE TABLE IF NOT EXISTS docs (
            doc_id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL,
            message_id TEXT NOT NULL,
            turn_index INTEGER NOT NULL,
            role TEXT NOT NULL,
            timestamp REAL,
            raw_text TEXT NOT NULL
        );
        """)
        execute("CREATE INDEX IF NOT EXISTS idx_docs_session ON docs(session_id);")
        execute("CREATE VIRTUAL TABLE IF NOT EXISTS docs_fts USING fts5(indexed_text, tokenize='unicode61 tokenchars ''_.-''');")

        isInitialized = true
        return true
    }

    private func execute(_ sql: String) {
        guard let db else { return }
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func queryMetaValue(forKey key: String) -> String? {
        guard let db else { return nil }
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, "SELECT value FROM index_meta WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, Self.sqliteTransient)
        if sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) {
            return String(cString: ptr)
        }
        return nil
    }

    private func tableHasColumn(_ table: String, column: String) -> Bool {
        guard let db else { return false }
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_text(stmt, 1), String(cString: ptr) == column {
                return true
            }
        }
        return false
    }

    private func loadIndexedSessionFingerprints() -> [String: SessionFingerprint] {
        guard let db else { return [:] }
        var result: [String: SessionFingerprint] = [:]
        var stmt: OpaquePointer? = nil
        let sql = "SELECT session_id, file_size, file_mtime, aux_fingerprint, annotation_fp FROM indexed_sessions;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [:] }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idPtr = sqlite3_column_text(stmt, 0) else { continue }
            let id = String(cString: idPtr)
            let size = sqlite3_column_int64(stmt, 1)
            let mtime = sqlite3_column_double(stmt, 2)
            let aux = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
            let annFp = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
            result[id] = SessionFingerprint(fileSize: size, fileMtime: mtime, auxFingerprint: aux, annotationFp: annFp)
        }
        return result
    }

    private func countIndexedDocuments() -> Int {
        guard let db else { return 0 }
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM docs;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return 0 }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return 0
    }

    private func deleteSessionRows(sessionId: String) {
        guard let db else { return }
        let sqls = [
            "DELETE FROM docs_fts WHERE rowid IN (SELECT doc_id FROM docs WHERE session_id = ?);",
            "DELETE FROM docs WHERE session_id = ?;",
            "DELETE FROM indexed_sessions WHERE session_id = ?;"
        ]
        for sql in sqls {
            var stmt: OpaquePointer? = nil
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                sqlite3_bind_text(stmt, 1, sessionId, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    private func deleteAnnotationRows(sessionId: String) {
        guard let db else { return }
        let sqls = [
            "DELETE FROM docs_fts WHERE rowid IN (SELECT doc_id FROM docs WHERE session_id = ? AND role = 'note');",
            "DELETE FROM docs WHERE session_id = ? AND role = 'note';"
        ]
        for sql in sqls {
            var stmt: OpaquePointer? = nil
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                sqlite3_bind_text(stmt, 1, sessionId, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    private func deleteNonAnnotationSessionRows(sessionId: String) {
        guard let db else { return }
        let sqls = [
            "DELETE FROM docs_fts WHERE rowid IN (SELECT doc_id FROM docs WHERE session_id = ? AND role != 'note');",
            "DELETE FROM docs WHERE session_id = ? AND role != 'note';",
            "DELETE FROM indexed_sessions WHERE session_id = ?;"
        ]
        for sql in sqls {
            var stmt: OpaquePointer? = nil
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                sqlite3_bind_text(stmt, 1, sessionId, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    private func querySessionAnnotationFingerprint(sessionId: String) -> String {
        guard let db else { return "" }
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, "SELECT annotation_fp FROM indexed_sessions WHERE session_id = ?;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return "" }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, sessionId, -1, Self.sqliteTransient)
        if sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) {
            return String(cString: ptr)
        }
        return ""
    }

    private func updateSessionAnnotationFingerprint(sessionId: String, fingerprint: String) {
        guard let db else { return }
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, "UPDATE indexed_sessions SET annotation_fp = ? WHERE session_id = ?;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, fingerprint, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 2, sessionId, -1, Self.sqliteTransient)
        sqlite3_step(stmt)
    }

    private func insertSessionRecord(_ session: SessionSummary, annotationFp: String) {
        guard let db else { return }
        let sql = """
        INSERT OR REPLACE INTO indexed_sessions
        (session_id, source, title, project_name, file_path, file_size, file_mtime, aux_fingerprint, updated_at, annotation_fp)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, session.id, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 2, session.source.rawValue, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 3, session.title, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 4, session.projectName, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 5, session.filePath, -1, Self.sqliteTransient)
        sqlite3_bind_int64(stmt, 6, session.fileSize)
        sqlite3_bind_double(stmt, 7, session.fileModifiedAt.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 8, session.auxiliaryFingerprint ?? "", -1, Self.sqliteTransient)
        sqlite3_bind_double(stmt, 9, session.updatedAt.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 10, annotationFp, -1, Self.sqliteTransient)
        sqlite3_step(stmt)
    }

    private func insertDocument(sessionId: String, doc: PreparedDoc) {
        guard let db else { return }
        let indexedText = Self.tokenizeForFTS(doc.rawText)
        guard !indexedText.isEmpty else { return }

        let sqlDoc = """
        INSERT INTO docs (session_id, message_id, turn_index, role, timestamp, raw_text)
        VALUES (?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, sqlDoc, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        sqlite3_bind_text(stmt, 1, sessionId, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 2, doc.messageId, -1, Self.sqliteTransient)
        sqlite3_bind_int(stmt, 3, Int32(doc.turnIndex))
        sqlite3_bind_text(stmt, 4, doc.role.rawValue, -1, Self.sqliteTransient)
        if let ts = doc.timestamp {
            sqlite3_bind_double(stmt, 5, ts.timeIntervalSince1970)
        } else {
            sqlite3_bind_null(stmt, 5)
        }
        sqlite3_bind_text(stmt, 6, doc.rawText, -1, Self.sqliteTransient)
        let rc = sqlite3_step(stmt)
        sqlite3_finalize(stmt)
        guard rc == SQLITE_DONE else { return }

        let rowId = sqlite3_last_insert_rowid(db)
        var ftsStmt: OpaquePointer? = nil
        let sqlFTS = "INSERT INTO docs_fts (rowid, indexed_text) VALUES (?, ?);"
        if sqlite3_prepare_v2(db, sqlFTS, -1, &ftsStmt, nil) == SQLITE_OK, let ftsStmt {
            sqlite3_bind_int64(ftsStmt, 1, rowId)
            sqlite3_bind_text(ftsStmt, 2, indexedText, -1, Self.sqliteTransient)
            sqlite3_step(ftsStmt)
            sqlite3_finalize(ftsStmt)
        }
    }
}
