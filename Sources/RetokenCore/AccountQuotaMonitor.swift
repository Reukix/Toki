import Darwin
import Foundation

// MARK: - Account Quota Domain Models

public enum QuotaDataSource: String, Codable, Hashable, Sendable {
    case officialCLI
    case statusLineHook
    case sessionLog
    case localEstimate
    case unavailable

    public var badgeLabel: String {
        switch self {
        case .officialCLI: return "官方 CLI"
        case .statusLineHook: return "StatusLine"
        case .sessionLog: return "CLI 日志"
        case .localEstimate: return "仅本地用量"
        case .unavailable: return "未检测到"
        }
    }

    public var isAuthoritative: Bool {
        switch self {
        case .officialCLI, .statusLineHook, .sessionLog:
            return true
        case .localEstimate, .unavailable:
            return false
        }
    }
}

public enum QuotaSeverity: String, Codable, Hashable, Sendable, Comparable {
    case normal
    case warning
    case critical

    private var rank: Int {
        switch self {
        case .normal: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    public static func < (lhs: QuotaSeverity, rhs: QuotaSeverity) -> Bool {
        lhs.rank < rhs.rank
    }
}

public struct QuotaWindow: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let usedPercent: Double
    public let windowMinutes: Int?
    public let resetsAt: Date?
    /// Human-readable reset hint when CLI emits text-only schedule (e.g. "Resets Dec 15, 3am").
    public let detail: String?
    public let isModelPool: Bool

    public init(
        id: String,
        label: String,
        usedPercent: Double,
        windowMinutes: Int? = nil,
        resetsAt: Date? = nil,
        detail: String? = nil,
        isModelPool: Bool = false
    ) {
        self.id = id
        self.label = label
        self.usedPercent = max(0, usedPercent)
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
        self.detail = detail
        self.isModelPool = isModelPool
    }

    /// Effective used percentage, automatically treating expired windows (`resetsAt <= now`) as reset (0%).
    public func effectiveUsedPercent(at now: Date = Date()) -> Double {
        if let resetsAt, resetsAt <= now {
            return 0
        }
        return usedPercent
    }

    public func effectiveRemainingPercent(at now: Date = Date()) -> Double {
        max(0, min(100, 100.0 - effectiveUsedPercent(at: now)))
    }

    public func isExpired(at now: Date = Date()) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }

    public func severity(at now: Date = Date()) -> QuotaSeverity {
        let remaining = effectiveRemainingPercent(at: now)
        if remaining <= 5 { return .critical }
        if remaining <= 25 { return .warning }
        return .normal
    }

    public func resetDisplayText(at now: Date = Date()) -> String? {
        if let countdown = TokenFormatter.resetCountdown(until: resetsAt, now: now) {
            return countdown
        }
        if let detail, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return detail
        }
        return nil
    }
}

public struct QuotaResetCreditItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String?
    public let description: String?
    public let status: String
    public let resetType: String?
    public let grantedAt: Date?
    public let expiresAt: Date?

    public init(
        id: String,
        title: String? = nil,
        description: String? = nil,
        status: String = "available",
        resetType: String? = nil,
        grantedAt: Date? = nil,
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.status = status
        self.resetType = resetType
        self.grantedAt = grantedAt
        self.expiresAt = expiresAt
    }

    public func isAvailable(at now: Date = Date()) -> Bool {
        guard status.lowercased() == "available" else { return false }
        if let exp = expiresAt, exp <= now { return false }
        return true
    }

    public func isExpiringSoon(within horizon: TimeInterval = 48 * 3600, at now: Date = Date()) -> Bool {
        guard isAvailable(at: now), let exp = expiresAt else { return false }
        let rem = exp.timeIntervalSince(now)
        return rem > 0 && rem <= horizon
    }

    public var displayTitle: String {
        let raw = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        if lower.contains("full reset") && lower.contains("month") {
            return "月度全额重置卡"
        }
        if lower.contains("full reset") && lower.contains("week") {
            return "周度全额重置卡"
        }
        if lower.contains("full reset") {
            return "全额重置卡"
        }
        if !raw.isEmpty {
            return raw
        }
        return "限额重置卡"
    }
}

public enum ResetCreditConsumeOutcome: String, Codable, Hashable, Sendable {
    case reset
    case nothingToReset
    case noCredit
    case alreadyRedeemed

    public var isSuccess: Bool {
        self == .reset || self == .alreadyRedeemed
    }

    public var localizedSummary: String {
        switch self {
        case .reset:
            return "已使用重置卡，符合条件的 Codex 限额窗口已恢复满额。"
        case .nothingToReset:
            return "当前限额窗口暂未达到官方重置条件（额度仍较充足），重置卡已保留未消耗。"
        case .noCredit:
            return "当前账号暂无可用的重置卡。"
        case .alreadyRedeemed:
            return "该重置卡已完成兑换。"
        }
    }
}

public struct QuotaCreditInfo: Codable, Hashable, Sendable {
    public let hasCredits: Bool
    public let unlimited: Bool
    public let balanceText: String?
    public let monthlyLimitUSD: Double?
    public let usedUSD: Double?
    public let resetCreditsAvailable: Int?
    public let resetCredits: [QuotaResetCreditItem]

    public init(
        hasCredits: Bool,
        unlimited: Bool = false,
        balanceText: String? = nil,
        monthlyLimitUSD: Double? = nil,
        usedUSD: Double? = nil,
        resetCreditsAvailable: Int? = nil,
        resetCredits: [QuotaResetCreditItem] = []
    ) {
        self.hasCredits = hasCredits
        self.unlimited = unlimited
        self.balanceText = balanceText
        self.monthlyLimitUSD = monthlyLimitUSD
        self.usedUSD = usedUSD
        self.resetCreditsAvailable = resetCreditsAvailable
        self.resetCredits = resetCredits
    }

    enum CodingKeys: String, CodingKey {
        case hasCredits, unlimited, balanceText, monthlyLimitUSD, usedUSD, resetCreditsAvailable, resetCredits
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasCredits = try c.decodeIfPresent(Bool.self, forKey: .hasCredits) ?? false
        unlimited = try c.decodeIfPresent(Bool.self, forKey: .unlimited) ?? false
        balanceText = try c.decodeIfPresent(String.self, forKey: .balanceText)
        monthlyLimitUSD = try c.decodeIfPresent(Double.self, forKey: .monthlyLimitUSD)
        usedUSD = try c.decodeIfPresent(Double.self, forKey: .usedUSD)
        resetCreditsAvailable = try c.decodeIfPresent(Int.self, forKey: .resetCreditsAvailable)
        resetCredits = try c.decodeIfPresent([QuotaResetCreditItem].self, forKey: .resetCredits) ?? []
    }

    public func availableResetCredits(at now: Date = Date()) -> [QuotaResetCreditItem] {
        resetCredits
            .filter { $0.isAvailable(at: now) }
            .sorted { lhs, rhs in
                switch (lhs.expiresAt, rhs.expiresAt) {
                case (.some(let a), .some(let b)): return a < b
                case (.some, .none): return true
                case (.none, .some): return false
                case (.none, .none): return lhs.id < rhs.id
                }
            }
    }

    public func soonestExpiringResetCredit(at now: Date = Date()) -> QuotaResetCreditItem? {
        availableResetCredits(at: now).first
    }

    public func effectiveResetCount(at now: Date = Date()) -> Int {
        let liveItems = availableResetCredits(at: now)
        if !resetCredits.isEmpty {
            return liveItems.count
        }
        return max(0, resetCreditsAvailable ?? 0)
    }
}

public struct AccountQuotaSnapshot: Identifiable, Codable, Hashable, Sendable {
    public var id: String { source.rawValue }
    public let source: AgentSource
    public let accountLabel: String?
    public let planTier: String?
    public let dataSource: QuotaDataSource
    public let sourceComponentLabel: String?
    public let detectedCLIPath: String?
    public let desktopAppInstalled: Bool
    public let windows: [QuotaWindow]
    public let credits: QuotaCreditInfo?
    public let rolling5hTokens: Int
    public let rolling5hCostUSD: Double
    public let rolling7dTokens: Int
    public let rolling7dCostUSD: Double
    public let lastUpdatedAt: Date
    public let statusMessage: String?
    public let supportsStatusLineBridge: Bool
    public let statusLineBridgeInstalled: Bool
    /// Recent official quota history samples for this provider (used for CPA burn-rate & projection charts).
    public let historySamples: [QuotaHistorySample]
    /// Local tokens consumed inside each active window's cycle, keyed by `QuotaWindow.id`.
    public let matchedWindowTokens: [String: Int]
    /// Full local usage breakdown (tokens, I/O/cache, equivalent USD cost, turns, top models) inside each active window's cycle.
    public let matchedWindowUsages: [String: QuotaCycleUsage]
    /// Persisted historical & active cycle records keyed by `QuotaWindow.id`.
    public let archivedCycles: [String: [QuotaCycleRecord]]

    public init(
        source: AgentSource,
        accountLabel: String? = nil,
        planTier: String? = nil,
        dataSource: QuotaDataSource,
        sourceComponentLabel: String? = nil,
        detectedCLIPath: String? = nil,
        desktopAppInstalled: Bool = false,
        windows: [QuotaWindow] = [],
        credits: QuotaCreditInfo? = nil,
        rolling5hTokens: Int = 0,
        rolling5hCostUSD: Double = 0,
        rolling7dTokens: Int = 0,
        rolling7dCostUSD: Double = 0,
        lastUpdatedAt: Date = Date(),
        statusMessage: String? = nil,
        supportsStatusLineBridge: Bool = false,
        statusLineBridgeInstalled: Bool = false,
        historySamples: [QuotaHistorySample] = [],
        matchedWindowTokens: [String: Int] = [:],
        matchedWindowUsages: [String: QuotaCycleUsage] = [:],
        archivedCycles: [String: [QuotaCycleRecord]] = [:]
    ) {
        self.source = source
        self.accountLabel = accountLabel
        self.planTier = planTier
        self.dataSource = dataSource
        self.sourceComponentLabel = sourceComponentLabel
        self.detectedCLIPath = detectedCLIPath
        self.desktopAppInstalled = desktopAppInstalled
        self.windows = windows
        self.credits = credits
        self.rolling5hTokens = rolling5hTokens
        self.rolling5hCostUSD = rolling5hCostUSD
        self.rolling7dTokens = rolling7dTokens
        self.rolling7dCostUSD = rolling7dCostUSD
        self.lastUpdatedAt = lastUpdatedAt
        self.statusMessage = statusMessage
        self.supportsStatusLineBridge = supportsStatusLineBridge
        self.statusLineBridgeInstalled = statusLineBridgeInstalled
        self.historySamples = historySamples
        self.matchedWindowTokens = matchedWindowTokens
        self.matchedWindowUsages = matchedWindowUsages
        self.archivedCycles = archivedCycles
    }

    private enum CodingKeys: String, CodingKey {
        case source, accountLabel, planTier, dataSource, sourceComponentLabel
        case detectedCLIPath, desktopAppInstalled, windows, credits
        case rolling5hTokens, rolling5hCostUSD, rolling7dTokens, rolling7dCostUSD
        case lastUpdatedAt, statusMessage, supportsStatusLineBridge, statusLineBridgeInstalled
        case historySamples, matchedWindowTokens, matchedWindowUsages, archivedCycles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(AgentSource.self, forKey: .source)
        accountLabel = try c.decodeIfPresent(String.self, forKey: .accountLabel)
        planTier = try c.decodeIfPresent(String.self, forKey: .planTier)
        dataSource = try c.decode(QuotaDataSource.self, forKey: .dataSource)
        sourceComponentLabel = try c.decodeIfPresent(String.self, forKey: .sourceComponentLabel)
        detectedCLIPath = try c.decodeIfPresent(String.self, forKey: .detectedCLIPath)
        desktopAppInstalled = try c.decodeIfPresent(Bool.self, forKey: .desktopAppInstalled) ?? false
        windows = try c.decodeIfPresent([QuotaWindow].self, forKey: .windows) ?? []
        credits = try c.decodeIfPresent(QuotaCreditInfo.self, forKey: .credits)
        rolling5hTokens = try c.decodeIfPresent(Int.self, forKey: .rolling5hTokens) ?? 0
        rolling5hCostUSD = try c.decodeIfPresent(Double.self, forKey: .rolling5hCostUSD) ?? 0
        rolling7dTokens = try c.decodeIfPresent(Int.self, forKey: .rolling7dTokens) ?? 0
        rolling7dCostUSD = try c.decodeIfPresent(Double.self, forKey: .rolling7dCostUSD) ?? 0
        lastUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .lastUpdatedAt) ?? Date()
        statusMessage = try c.decodeIfPresent(String.self, forKey: .statusMessage)
        supportsStatusLineBridge = try c.decodeIfPresent(Bool.self, forKey: .supportsStatusLineBridge) ?? false
        statusLineBridgeInstalled = try c.decodeIfPresent(Bool.self, forKey: .statusLineBridgeInstalled) ?? false
        historySamples = try c.decodeIfPresent([QuotaHistorySample].self, forKey: .historySamples) ?? []
        matchedWindowTokens = try c.decodeIfPresent([String: Int].self, forKey: .matchedWindowTokens) ?? [:]
        matchedWindowUsages = try c.decodeIfPresent([String: QuotaCycleUsage].self, forKey: .matchedWindowUsages) ?? [:]
        archivedCycles = try c.decodeIfPresent([String: [QuotaCycleRecord]].self, forKey: .archivedCycles) ?? [:]
    }

    public func withForecastContext(
        historySamples: [QuotaHistorySample],
        matchedWindowTokens: [String: Int],
        matchedWindowUsages: [String: QuotaCycleUsage] = [:],
        archivedCycles: [String: [QuotaCycleRecord]] = [:]
    ) -> AccountQuotaSnapshot {
        AccountQuotaSnapshot(
            source: source,
            accountLabel: accountLabel,
            planTier: planTier,
            dataSource: dataSource,
            sourceComponentLabel: sourceComponentLabel,
            detectedCLIPath: detectedCLIPath,
            desktopAppInstalled: desktopAppInstalled,
            windows: windows,
            credits: credits,
            rolling5hTokens: rolling5hTokens,
            rolling5hCostUSD: rolling5hCostUSD,
            rolling7dTokens: rolling7dTokens,
            rolling7dCostUSD: rolling7dCostUSD,
            lastUpdatedAt: lastUpdatedAt,
            statusMessage: statusMessage,
            supportsStatusLineBridge: supportsStatusLineBridge,
            statusLineBridgeInstalled: statusLineBridgeInstalled,
            historySamples: historySamples,
            matchedWindowTokens: matchedWindowTokens,
            matchedWindowUsages: matchedWindowUsages,
            archivedCycles: archivedCycles
        )
    }

    public var badgeText: String {
        sourceComponentLabel ?? dataSource.badgeLabel
    }

    public func worstSeverity(at now: Date = Date()) -> QuotaSeverity {
        guard dataSource.isAuthoritative else { return .normal }
        return windows.map { $0.severity(at: now) }.max() ?? .normal
    }

    public func tightestWindow(at now: Date = Date()) -> QuotaWindow? {
        guard dataSource.isAuthoritative else { return nil }
        return windows.min { $0.effectiveRemainingPercent(at: now) < $1.effectiveRemainingPercent(at: now) }
    }
}

// MARK: - Countdown Formatting Helper

extension TokenFormatter {
    /// Formats a positive duration concisely in Chinese (e.g. `45m`, `2h 15m`, `3天 4h`).
    public static func shortDuration(seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let totalMinutes = Int(ceil(clamped / 60.0))
        if totalMinutes < 60 {
            return "\(max(1, totalMinutes))m"
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours < 24 {
            return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h"
        }
        let days = hours / 24
        let remHours = hours % 24
        return remHours > 0 ? "\(days)天 \(remHours)h" : "\(days)天"
    }

    /// Formats time until a quota reset timestamp in concise Chinese (e.g. `2h 15m 后重置`, `3天 4h 后重置`, `窗口已重置`).
    public static func resetCountdown(until resetsAt: Date?, now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        let diff = resetsAt.timeIntervalSince(now)
        if diff <= 0 { return "窗口已重置" }
        return "\(shortDuration(seconds: diff)) 后重置"
    }
}

// MARK: - Official CLI Binary Locator (GUI-Safe PATH Discovery)

public enum OfficialCLILocator {
    /// Resolves the installed official CLI executable path for a given agent even when launched from Finder/Dock.
    public static func locate(
        for source: AgentSource,
        homeDirectory: String = NSHomeDirectory(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        let binaryName: String
        var extraCandidates: [String] = []
        switch source {
        case .antigravity:
            binaryName = "agy"
            extraCandidates = [
                "\(homeDirectory)/.local/bin/agy",
                "\(homeDirectory)/.gemini/antigravity-cli/bin/agy",
                "\(homeDirectory)/.antigravity/bin/agy",
                "\(homeDirectory)/.antigravity/antigravity/bin/agy",
                "/Applications/Antigravity.app/Contents/Resources/bin/agy",
                "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
                "/Applications/Antigravity IDE.app/Contents/Resources/app/bin/agy",
                "/Applications/Antigravity.app/Contents/MacOS/agy"
            ]
        case .codex:
            binaryName = "codex"
            extraCandidates = [
                "/Applications/Codex.app/Contents/Resources/codex",
                "\(homeDirectory)/.local/bin/codex"
            ]
        case .claudeCode:
            binaryName = "claude"
            extraCandidates = [
                "\(homeDirectory)/.local/bin/claude",
                "\(homeDirectory)/.claude/local/claude"
            ]
        }

        let fm = FileManager.default
        var candidates: [String] = extraCandidates

        // Standard Homebrew, npm, volta, bun, pnpm, cargo, shims, and nvm/fnm paths
        var searchDirs: [String] = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(homeDirectory)/.local/bin",
            "\(homeDirectory)/.npm-global/bin",
            "\(homeDirectory)/.volta/bin",
            "\(homeDirectory)/.bun/bin",
            "\(homeDirectory)/.cargo/bin",
            "\(homeDirectory)/Library/pnpm",
            "\(homeDirectory)/.pnpm",
            "\(homeDirectory)/.asdf/shims",
            "\(homeDirectory)/.mise/shims"
        ]

        if let envPath = environment["PATH"] {
            searchDirs.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }

        // Scan newest nvm & fnm Node installations so npm-installed claude/codex work from Finder
        searchDirs.append(contentsOf: nodeVersionBins(under: "\(homeDirectory)/.nvm/versions/node", suffix: "bin"))
        searchDirs.append(contentsOf: nodeVersionBins(under: "\(homeDirectory)/.fnm/node-versions", suffix: "installation/bin"))

        for dir in searchDirs where !dir.isEmpty {
            candidates.append((dir as NSString).appendingPathComponent(binaryName))
        }

        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }

        // Last resort: ask user's login shell `command -v` with short timeout
        if let shellFound = resolveViaLoginShell(binaryName: binaryName), fm.isExecutableFile(atPath: shellFound) {
            return shellFound
        }
        return nil
    }

    /// Detects whether the companion macOS desktop `.app` bundle is installed for a given tool.
    public static func isDesktopAppInstalled(for source: AgentSource) -> Bool {
        let fm = FileManager.default
        let paths: [String]
        switch source {
        case .antigravity:
            paths = ["/Applications/Antigravity.app", "/Applications/Antigravity IDE.app"]
        case .codex:
            paths = ["/Applications/Codex.app"]
        case .claudeCode:
            paths = ["/Applications/Claude.app"]
        }
        return paths.contains { fm.fileExists(atPath: $0) }
    }

    /// Builds a clean environment dictionary with rich PATH so Node/Rust shebang CLIs (`#!/usr/bin/env node`) work in GUI apps.
    public static func enrichedEnvironment(
        forExecutablePath exePath: String,
        homeDirectory: String = NSHomeDirectory(),
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var env = base
        let exeDir = (exePath as NSString).deletingLastPathComponent
        var pathParts: [String] = [
            exeDir,
            "\(homeDirectory)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(homeDirectory)/.volta/bin",
            "\(homeDirectory)/.bun/bin",
            "\(homeDirectory)/.npm-global/bin"
        ]
        pathParts.append(contentsOf: nodeVersionBins(under: "\(homeDirectory)/.nvm/versions/node", suffix: "bin"))
        pathParts.append(contentsOf: nodeVersionBins(under: "\(homeDirectory)/.fnm/node-versions", suffix: "installation/bin"))
        if let existing = base["PATH"], !existing.isEmpty {
            pathParts.append(contentsOf: existing.split(separator: ":").map(String.init))
        }
        pathParts.append(contentsOf: ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])

        var unique: [String] = []
        var seen = Set<String>()
        for part in pathParts where !part.isEmpty && seen.insert(part).inserted {
            unique.append(part)
        }
        env["PATH"] = unique.joined(separator: ":")
        env["HOME"] = homeDirectory
        return env
    }

    private static func nodeVersionBins(under root: String, suffix: String) -> [String] {
        guard let versions = try? FileManager.default.contentsOfDirectory(atPath: root) else { return [] }
        return versions
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            .map { ((root as NSString).appendingPathComponent($0) as NSString).appendingPathComponent(suffix) }
    }

    private static func resolveViaLoginShell(binaryName: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", "command -v \(binaryName) 2>/dev/null"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(2.5)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            OfficialCLIRunners.terminateProcessSafely(proc)
            return nil
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        guard let out = String(data: data, encoding: .utf8)?
            .split(whereSeparator: \.isNewline)
            .last
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              out.hasPrefix("/") else {
            return nil
        }
        return out
    }
}

// MARK: - Official Quota Payload Parsers (Pure, Unit-Testable)

public enum QuotaPayloadParser {
    public struct ParsedQuotaPayload: Sendable, Equatable {
        public let accountLabel: String?
        public let planTier: String?
        public let windows: [QuotaWindow]
        public let credits: QuotaCreditInfo?
        public let observedAt: Date?

        public init(
            accountLabel: String? = nil,
            planTier: String? = nil,
            windows: [QuotaWindow] = [],
            credits: QuotaCreditInfo? = nil,
            observedAt: Date? = nil
        ) {
            self.accountLabel = accountLabel
            self.planTier = planTier
            self.windows = windows
            self.credits = credits
            self.observedAt = observedAt
        }
    }

    // MARK: Shared Normalization Helpers

    /// Decodes the JSON payload segment of a JWT (`header.payload.signature`) locally without network calls.
    public static func decodeJWTClaims(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    public static func normalizePlanTier(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        switch lower {
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "prolite", "pro_lite", "self_serve_business_prolite": return "Pro Lite"
        case "team": return "Team"
        case "business": return "Business"
        case "enterprise": return "Enterprise"
        case "edu": return "Edu"
        case "go": return "Go"
        case "free": return "Free"
        case "max": return "Max"
        case "default_claude_max_5x", "claude_max_5x", "max_5x": return "Max 5x"
        case "default_claude_max_20x", "claude_max_20x", "max_20x": return "Max 20x"
        case "default_claude_pro", "claude_pro": return "Pro"
        case "g1-ultra-lite-tier", "g1_ultra_lite_tier", "google_ai_ultra_lite", "google_ai_ultra_5x", "ai_ultra_5x", "ultra_5x", "ultra-5x":
            return "AI Ultra 5x"
        case "g1-ultra-tier", "g1_ultra_tier", "google_ai_ultra_20x", "ai_ultra_20x", "ultra_20x", "ultra-20x":
            return "AI Ultra 20x"
        case "ultra", "google_ai_ultra": return "AI Ultra"
        case "g1-pro-tier", "g1_pro_tier", "google_ai_pro", "ai_pro": return "AI Pro"
        case "g1-plus-tier", "g1_plus_tier", "g1-ai-plus-tier", "google_ai_plus", "ai_plus": return "AI Plus"
        case "free-tier", "free_tier": return "Free"
        default:
            if lower.contains("ultra") {
                if lower.contains("lite") || lower.contains("5x") { return "AI Ultra 5x" }
                if lower.contains("20x") { return "AI Ultra 20x" }
                return "AI Ultra"
            }
            if lower.contains("g1-pro") || lower.contains("g1_pro") || lower.contains("ai_pro") || lower.contains("ai pro") {
                return "AI Pro"
            }
            if lower.contains("g1-plus") || lower.contains("g1_plus") || lower.contains("ai_plus") || lower.contains("ai plus") {
                return "AI Plus"
            }
            if lower.contains("max_20x") || lower.contains("20x") { return "Max 20x" }
            if lower.contains("max_5x") || lower.contains("5x") { return "Max 5x" }
            if lower.contains("max") { return "Max" }
            if lower.contains("pro") { return "Pro" }
            if lower.contains("plus") { return "Plus" }
            if lower.contains("team") { return "Team" }
            if lower.contains("enterprise") { return "Enterprise" }
            return raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }

    // MARK: 1. Antigravity Official CLI (`agy` Keychain Direct Fast Path, `agy usage --json` & `agy` StatusLine)

    /// Read-only view of the OAuth token slot `agy` stores in macOS Keychain (`service="gemini"`, `account="antigravity"`).
    public struct AgyKeychainSlot: Hashable, Sendable {
        public let accessToken: String
        public let expiry: Date?
        public let email: String?
        public let authMethod: String?

        public init(
            accessToken: String,
            expiry: Date? = nil,
            email: String? = nil,
            authMethod: String? = nil
        ) {
            self.accessToken = accessToken
            self.expiry = expiry
            self.email = email
            self.authMethod = authMethod
        }

        public func isFresh(at now: Date = Date(), minimumRemainingSeconds: TimeInterval = 60) -> Bool {
            guard !accessToken.isEmpty, let expiry else { return false }
            return expiry.timeIntervalSince(now) > minimumRemainingSeconds
        }
    }

    /// Parses RFC 3339 timestamps with arbitrary fractional-second precision (including Go's 9-digit nanoseconds).
    public static func parseRFC3339Flexible(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        var main = s
        var fraction = 0.0
        if let dot = s.firstIndex(of: ".") {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isNumber {
                end = s.index(after: end)
            }
            if end > s.index(after: dot) {
                fraction = Double("0" + s[dot..<end]) ?? 0
            }
            main = String(s[..<dot]) + String(s[end...])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let base = formatter.date(from: main) {
            return base.addingTimeInterval(fraction)
        }
        return ParserUtilities.parseDate(s)
    }

    /// Decodes the raw output of `/usr/bin/security find-generic-password -s gemini -a antigravity -w`.
    /// Handles plain JSON, `zalando/go-keyring` `go-keyring-base64:` payloads, and hex-encoded `security` output.
    public static func decodeAgyKeychainPayload(_ raw: String) -> AgyKeychainSlot? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // `/usr/bin/security -w` emits hex when the Keychain secret contains non-ASCII or newline bytes.
        if !text.hasPrefix("{"), !text.hasPrefix("go-keyring-base64:"),
           let decodedHex = decodeHexUTF8(text) {
            text = decodedHex.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // `zalando/go-keyring` encodes long or structured secrets with a `go-keyring-base64:` prefix.
        let b64Prefix = "go-keyring-base64:"
        if text.hasPrefix(b64Prefix) {
            let b64Body = String(text.dropFirst(b64Prefix.count))
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let decoded = Data(base64Encoded: b64Body),
                  let utf8 = String(data: decoded, encoding: .utf8) else {
                return nil
            }
            text = utf8.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let data = text.data(using: .utf8),
              let root = parseJSONObjectRobust(from: data) else {
            return nil
        }

        let tokenObj = (root["token"] as? [String: Any]) ?? root
        guard let accessToken = (tokenObj["access_token"] as? String ?? tokenObj["accessToken"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !accessToken.isEmpty else {
            return nil
        }

        let expiry: Date? = {
            if let expStr = tokenObj["expiry"] as? String {
                return parseRFC3339Flexible(expStr)
            }
            return parseFlexibleDate(tokenObj["expiry"] ?? tokenObj["expires_at"])
        }()

        let email = (root["id_token_email"] as? String
            ?? root["email"] as? String
            ?? tokenObj["email"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let authMethod = (root["auth_method"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        return AgyKeychainSlot(
            accessToken: accessToken,
            expiry: expiry,
            email: email?.isEmpty == false ? email : nil,
            authMethod: authMethod?.isEmpty == false ? authMethod : nil
        )
    }

    private static func decodeHexUTF8(_ hex: String) -> String? {
        guard hex.count >= 4, hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    /// Parses direct `v1internal:retrieveUserQuotaSummary` (+ optional `v1internal:loadCodeAssist`) JSON responses.
    public static func parseAgyDirectQuotaResponse(
        quotaData: Data,
        loadCodeAssistData: Data? = nil,
        fallbackEmail: String? = nil,
        now: Date = Date()
    ) -> ParsedQuotaPayload? {
        guard let root = parseJSONObjectRobust(from: quotaData),
              let groups = root["groups"] as? [[String: Any]] else {
            return nil
        }

        var planTier: String? = nil
        if let assistData = loadCodeAssistData,
           let assistRoot = parseJSONObjectRobust(from: assistData) {
            let paidTier = assistRoot["paidTier"] as? [String: Any]
            let currentTier = assistRoot["currentTier"] as? [String: Any]
            // Prefer `paidTier.id` before `paidTier.name` because Google returns `"name": "Google AI Ultra"` for both
            // 5x (`g1-ultra-lite-tier`) and 20x (`g1-ultra-tier`) plans.
            let rawTier = (paidTier?["id"] as? String)
                ?? (paidTier?["name"] as? String)
                ?? (currentTier?["id"] as? String)
                ?? (currentTier?["name"] as? String)
            var resolved = normalizePlanTier(rawTier)
            if resolved == "AI Ultra",
               let upgradeText = (paidTier?["upgradeSubscriptionText"] as? String)?.lowercased(),
               upgradeText.contains("higher") && upgradeText.contains("ultra") {
                resolved = "AI Ultra 5x"
            }
            planTier = resolved
        }

        var windows: [QuotaWindow] = []
        for (gIdx, group) in groups.enumerated() {
            let rawGroupName = (group["displayName"] as? String)
                ?? (group["name"] as? String)
                ?? "模型池 \(gIdx + 1)"
            let shortGroup = shortenAgyGroupName(rawGroupName)
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }

            let orderedBuckets = buckets.sorted { lhs, rhs in
                bucketOrderRank(lhs) < bucketOrderRank(rhs)
            }

            for (bIdx, bucket) in orderedBuckets.enumerated() {
                let bucketId = (bucket["bucketId"] as? String)
                    ?? (bucket["id"] as? String)
                    ?? "agy-direct-\(gIdx)-\(bIdx)"
                let rawWindow = ((bucket["window"] as? String)
                    ?? (bucket["displayName"] as? String)
                    ?? (bucket["name"] as? String)
                    ?? "").lowercased()
                let windowTag = agyWindowTag(rawWindow)
                let windowMins: Int? = rawWindow.contains("week") || rawWindow.contains("7d")
                    ? 10080
                    : ((rawWindow.contains("5h") || rawWindow.contains("five")) ? 300 : nil)
                let resetsAt = parseAgyResetDate(bucket["resetTime"] ?? bucket["reset_time"] ?? bucket["resets_at"])

                let usedPercent: Double?
                if let remFrac = doubleValue(bucket["remainingFraction"] ?? bucket["remaining_fraction"]) {
                    usedPercent = (1.0 - max(0, min(1, remFrac))) * 100.0
                } else if let remPct = doubleValue(bucket["remainingPercent"] ?? bucket["remaining_percentage"]) {
                    usedPercent = max(0, min(100, 100.0 - remPct))
                } else if let used = doubleValue(bucket["usedPercent"] ?? bucket["used_percentage"]) {
                    usedPercent = used
                } else if bucket["bucketId"] != nil || bucket["window"] != nil || (resetsAt.map { $0 > now } ?? false) {
                    // Proto3 omits `remainingFraction: 0.0` when a bucket is exhausted.
                    usedPercent = 100.0
                } else {
                    usedPercent = nil
                }

                guard let usedPercent else { continue }
                let label = windowTag.isEmpty ? shortGroup : "\(shortGroup) · \(windowTag)"
                windows.append(
                    QuotaWindow(
                        id: bucketId,
                        label: label,
                        usedPercent: usedPercent,
                        windowMinutes: windowMins,
                        resetsAt: resetsAt,
                        isModelPool: true
                    )
                )
            }
        }

        guard !windows.isEmpty else { return nil }
        let cleanEmail = fallbackEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedQuotaPayload(
            accountLabel: (cleanEmail?.isEmpty == false) ? cleanEmail : nil,
            planTier: planTier,
            windows: Array(windows.prefix(6)),
            credits: nil,
            observedAt: now
        )
    }

    /// Parses official `agy login --status` output such as `"Signed in as dev@example.com (Google OAuth)."`
    public static func parseAgyLoginStatusOutput(_ raw: String) -> (loggedIn: Bool, email: String?, authProvider: String?)? {
        let stripped = stripANSI(raw)
        let lines = stripped.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for line in lines {
            let lower = line.lowercased()
            if lower.contains("signed in as ") {
                if let range = line.range(of: "signed in as ", options: [.caseInsensitive]) {
                    var tail = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if tail.hasSuffix(".") { tail.removeLast() }
                    var emailPart = tail
                    var providerPart: String? = nil
                    if let openParen = tail.firstIndex(of: "("),
                       let closeParen = tail.lastIndex(of: ")"),
                       openParen < closeParen {
                        emailPart = String(tail[..<openParen]).trimmingCharacters(in: .whitespacesAndNewlines)
                        providerPart = String(tail[tail.index(after: openParen)..<closeParen]).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    let cleanEmail = emailPart.isEmpty ? nil : emailPart
                    return (true, cleanEmail, providerPart?.isEmpty == false ? providerPart : nil)
                }
            }
            if lower.contains("not signed in") || lower.contains("not logged in") {
                return (false, nil, nil)
            }
        }
        return nil
    }

    /// Parses official `agy usage --json` (and `agy -p /usage --output-format json`) output.
    public static func parseAgyUsageCLIJSON(_ data: Data, now: Date = Date()) -> ParsedQuotaPayload? {
        guard let root = parseJSONObjectRobust(from: data) else { return nil }

        // Extract `command.data` or `data` or root
        let commandObj = root["command"] as? [String: Any]
        let dataObj = (commandObj?["data"] as? [String: Any])
            ?? (root["data"] as? [String: Any])
            ?? root

        let email = (dataObj["email"] as? String) ?? (root["email"] as? String)
        let plan = normalizePlanTier(
            (dataObj["plan_tier"] as? String)
                ?? (dataObj["planTier"] as? String)
                ?? (root["plan_tier"] as? String)
                ?? (root["tier"] as? String)
        )

        var windows: [QuotaWindow] = []

        if let groups = dataObj["groups"] as? [[String: Any]] {
            for (gIdx, group) in groups.enumerated() {
                let rawGroupName = (group["name"] as? String) ?? "模型池 \(gIdx + 1)"
                let shortGroup = shortenAgyGroupName(rawGroupName)
                guard let buckets = group["buckets"] as? [[String: Any]] else { continue }

                // Prefer 5h before weekly within each group for crisp readability
                let orderedBuckets = buckets.sorted { lhs, rhs in
                    bucketOrderRank(lhs) < bucketOrderRank(rhs)
                }

                for (bIdx, bucket) in orderedBuckets.enumerated() {
                    let bucketId = (bucket["id"] as? String) ?? "agy-\(gIdx)-\(bIdx)"
                    let rawWindow = ((bucket["window"] as? String) ?? (bucket["name"] as? String) ?? "").lowercased()
                    let windowTag = agyWindowTag(rawWindow)
                    let windowMins: Int? = rawWindow.contains("week") ? 10080 : (rawWindow.contains("5h") || rawWindow.contains("five") ? 300 : nil)
                    let resetsAt = parseAgyResetDate(bucket["reset_time"] ?? bucket["resetTime"] ?? bucket["resets_at"])

                    let usedPercent: Double?
                    if let remFrac = doubleValue(bucket["remaining_fraction"] ?? bucket["remainingFraction"]) {
                        usedPercent = (1.0 - max(0, min(1, remFrac))) * 100.0
                    } else if let remPct = doubleValue(bucket["remaining_percentage"] ?? bucket["remainingPercent"]) {
                        usedPercent = max(0, min(100, 100.0 - remPct))
                    } else if let used = doubleValue(bucket["used_percentage"] ?? bucket["usedPercent"]) {
                        usedPercent = used
                    } else if let resetsAt, resetsAt > now {
                        // Proto3 omits 0.0 remaining_fraction when bucket is exhausted
                        usedPercent = 100.0
                    } else {
                        usedPercent = nil
                    }

                    guard let usedPercent else { continue }
                    let label = windowTag.isEmpty ? shortGroup : "\(shortGroup) · \(windowTag)"
                    windows.append(
                        QuotaWindow(
                            id: bucketId,
                            label: label,
                            usedPercent: usedPercent,
                            windowMinutes: windowMins,
                            resetsAt: resetsAt,
                            isModelPool: true
                        )
                    )
                }
            }
        }

        if windows.isEmpty {
            return parseAntigravityStatusLineJSON(data, fallbackDate: now)
        }

        return ParsedQuotaPayload(
            accountLabel: (email?.isEmpty == false) ? email : nil,
            planTier: plan,
            windows: Array(windows.prefix(6)),
            credits: nil,
            observedAt: now
        )
    }

    public static func parseAntigravityStatusLineJSON(_ data: Data, fallbackDate: Date = Date()) -> ParsedQuotaPayload? {
        guard let root = parseJSONObjectRobust(from: data) else { return nil }

        let observedAt = parseFlexibleDate(root["_toki_updated_at"] ?? root["_retoken_updated_at"] ?? root["updated_at"] ?? root["timestamp"]) ?? fallbackDate
        let email = (root["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let plan = normalizePlanTier(root["plan_tier"] as? String ?? root["planTier"] as? String ?? root["tier"] as? String)
        let modelObj = root["model"] as? [String: Any]
        let modelLabel = (modelObj?["display_name"] as? String) ?? (modelObj?["id"] as? String) ?? "当前模型"

        var windows: [QuotaWindow] = []

        if let list = (root["quotas"] as? [[String: Any]]) ?? (root["buckets"] as? [[String: Any]]) {
            for (idx, item) in list.enumerated() {
                let rawName = (item["label"] as? String)
                    ?? (item["display_name"] as? String)
                    ?? (item["model_id"] as? String)
                    ?? (item["modelId"] as? String)
                    ?? "额度池 \(idx + 1)"
                if let win = parseAntigravityQuotaEntry(item, id: "ag-q-\(idx)", label: prettifyModelPoolName(rawName), now: observedAt) {
                    windows.append(win)
                }
            }
        } else if let dict = root["quotas"] as? [String: Any] {
            for (key, value) in dict.sorted(by: { $0.key < $1.key }) {
                if let entry = value as? [String: Any],
                   let win = parseAntigravityQuotaEntry(entry, id: "ag-q-\(key)", label: prettifyModelPoolName(key), now: observedAt) {
                    windows.append(win)
                }
            }
        }

        if windows.isEmpty, let quotaObj = root["quota"] as? [String: Any] {
            if let win = parseAntigravityQuotaEntry(quotaObj, id: "ag-primary", label: prettifyModelPoolName(modelLabel), now: observedAt) {
                windows.append(win)
            }
        }

        if windows.isEmpty {
            if let win = parseAntigravityQuotaEntry(root, id: "ag-primary", label: prettifyModelPoolName(modelLabel), now: observedAt) {
                windows.append(win)
            }
        }

        guard !windows.isEmpty || plan != nil || (email?.isEmpty == false) else { return nil }
        return ParsedQuotaPayload(
            accountLabel: (email?.isEmpty == false) ? email : nil,
            planTier: plan,
            windows: Array(windows.prefix(6)),
            credits: nil,
            observedAt: observedAt
        )
    }

    private static func parseAntigravityQuotaEntry(
        _ dict: [String: Any],
        id: String,
        label: String,
        now: Date
    ) -> QuotaWindow? {
        let resetsAt: Date? = {
            if let d = parseAgyResetDate(dict["reset_time"] ?? dict["resetTime"] ?? dict["resets_at"]) {
                return d
            }
            if let sec = doubleValue(dict["reset_in_seconds"] ?? dict["resetAfterSeconds"]), sec > 0 {
                return now.addingTimeInterval(sec)
            }
            return nil
        }()

        let usedPercent: Double?
        if let used = doubleValue(dict["used_percentage"] ?? dict["usedPercent"] ?? dict["utilization"]) {
            usedPercent = used <= 1.0 && dict["used_fraction"] != nil ? used * 100.0 : used
        } else if let remFrac = doubleValue(dict["remaining_fraction"] ?? dict["remainingFraction"]) {
            usedPercent = (1.0 - max(0, min(1, remFrac))) * 100.0
        } else if let remPct = doubleValue(dict["remaining_percentage"] ?? dict["remainingPercent"]) {
            usedPercent = max(0, min(100, 100.0 - remPct))
        } else if let resetsAt, resetsAt > now {
            usedPercent = 100.0
        } else {
            usedPercent = nil
        }

        guard let usedPercent else { return nil }
        return QuotaWindow(
            id: id,
            label: label,
            usedPercent: usedPercent,
            windowMinutes: 300,
            resetsAt: resetsAt,
            isModelPool: true
        )
    }

    /// Ignores zero/epoch placeholder timestamps like `1970-01-01T00:00:00Z` emitted by `agy usage --json` for full untouched buckets.
    private static func parseAgyResetDate(_ value: Any?) -> Date? {
        guard let date = parseFlexibleDate(value) else { return nil }
        if date.timeIntervalSince1970 < 1_577_836_800 { // before 2020-01-01 -> placeholder epoch
            return nil
        }
        return date
    }

    private static func shortenAgyGroupName(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("gemini") && lower.contains("flash") { return "Gemini Flash" }
        if lower.contains("gemini") && lower.contains("pro") { return "Gemini Pro" }
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("claude") && lower.contains("gpt") { return "Claude / GPT" }
        if lower.contains("claude") { return "Claude" }
        if lower.contains("gpt") || lower.contains("openai") { return "GPT" }
        return raw.replacingOccurrences(of: " Models", with: "").trimmingCharacters(in: .whitespaces)
    }

    private static func agyWindowTag(_ lower: String) -> String {
        if lower.contains("5h") || lower.contains("five") { return "5 小时" }
        if lower.contains("week") || lower.contains("7d") { return "7 天" }
        if lower.contains("day") || lower.contains("24h") { return "24 小时" }
        return ""
    }

    private static func bucketOrderRank(_ bucket: [String: Any]) -> Int {
        let w = ((bucket["window"] as? String)
            ?? (bucket["displayName"] as? String)
            ?? (bucket["name"] as? String)
            ?? "").lowercased()
        if w.contains("5h") || w.contains("five") { return 0 }
        if w.contains("day") || w.contains("24h") { return 1 }
        if w.contains("week") || w.contains("7d") { return 2 }
        return 3
    }

    // MARK: 2. Codex Official CLI (`codex app-server` JSON-RPC & Local Rollout Logs)

    /// Parses JSON-RPC `result` objects from `account/read` and `account/rateLimits/read`.
    public static func parseCodexAppServerResults(
        accountResult: [String: Any]?,
        rateLimitsResult: [String: Any]?,
        now: Date = Date()
    ) -> ParsedQuotaPayload? {
        var email: String? = nil
        var planTier: String? = nil

        if let acct = accountResult?["account"] as? [String: Any] {
            email = (acct["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            planTier = normalizePlanTier((acct["planType"] as? String) ?? (acct["plan_type"] as? String))
            if planTier == nil, (acct["type"] as? String)?.lowercased() == "apikey" {
                planTier = "API 按量"
            }
        }

        var windows: [QuotaWindow] = []
        var credits: QuotaCreditInfo? = nil

        let primaryContainer: [String: Any]? = {
            if let rl = (rateLimitsResult?["rateLimits"] as? [String: Any]) ?? (rateLimitsResult?["rate_limits"] as? [String: Any]) {
                return rl
            }
            if let byId = (rateLimitsResult?["rateLimitsByLimitId"] as? [String: Any]) ?? (rateLimitsResult?["rate_limits_by_limit_id"] as? [String: Any]) {
                if let codex = byId["codex"] as? [String: Any] { return codex }
                return byId.values.first as? [String: Any]
            }
            return rateLimitsResult
        }()

        let parsedResetCredits = parseCodexResetCredits(rateLimitsResult?["rateLimitResetCredits"] as? [String: Any])

        if let rl = primaryContainer {
            if let pt = normalizePlanTier((rl["planType"] as? String) ?? (rl["plan_type"] as? String)) {
                planTier = pt
            }
            if let primary = (rl["primary"] as? [String: Any]) ?? (rl["primary_window"] as? [String: Any]),
               let win = parseCodexWindow(primary, id: "codex-primary", defaultLabel: "5 小时窗口", defaultMinutes: 300, now: now) {
                windows.append(win)
            }
            if let secondary = (rl["secondary"] as? [String: Any]) ?? (rl["secondary_window"] as? [String: Any]),
               let win = parseCodexWindow(secondary, id: "codex-secondary", defaultLabel: "7 天窗口", defaultMinutes: 10080, now: now) {
                windows.append(win)
            }
            credits = parseCodexCredits(
                rl["credits"] as? [String: Any],
                resetCreditsAvailable: parsedResetCredits.count,
                resetCredits: parsedResetCredits.items
            )
        }

        guard !windows.isEmpty || credits != nil || planTier != nil || (email?.isEmpty == false) else {
            return nil
        }

        return ParsedQuotaPayload(
            accountLabel: (email?.isEmpty == false) ? email : nil,
            planTier: planTier,
            windows: windows,
            credits: credits,
            observedAt: now
        )
    }

    private static func parseCodexWindow(
        _ dict: [String: Any],
        id: String,
        defaultLabel: String,
        defaultMinutes: Int,
        now: Date
    ) -> QuotaWindow? {
        guard let used = doubleValue(dict["usedPercent"] ?? dict["used_percent"]) else { return nil }
        let mins: Int = {
            if let m = intValue(dict["windowDurationMins"] ?? dict["window_minutes"]) { return max(1, m) }
            if let s = intValue(dict["limit_window_seconds"] ?? dict["limitWindowSeconds"]) { return max(1, s / 60) }
            return defaultMinutes
        }()
        let resetsAt: Date? = {
            if let ts = parseFlexibleDate(dict["resetsAt"] ?? dict["resets_at"] ?? dict["reset_at"] ?? dict["resetAt"]) {
                return ts
            }
            if let after = doubleValue(dict["reset_after_seconds"] ?? dict["resetAfterSeconds"]), after > 0 {
                return now.addingTimeInterval(after)
            }
            return nil
        }()
        return QuotaWindow(
            id: id,
            label: windowLabel(forMinutes: mins, fallback: defaultLabel),
            usedPercent: used,
            windowMinutes: mins,
            resetsAt: resetsAt
        )
    }

    public static func parseCodexConsumeResetCreditResult(_ dict: [String: Any]?) -> ResetCreditConsumeOutcome? {
        guard let raw = (dict?["outcome"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return ResetCreditConsumeOutcome(rawValue: raw)
    }

    private static func parseCodexResetCredits(_ dict: [String: Any]?) -> (count: Int?, items: [QuotaResetCreditItem]) {
        guard let dict else { return (nil, []) }
        let rawCount = intValue(dict["availableCount"] ?? dict["available_count"])
        var items: [QuotaResetCreditItem] = []
        if let list = dict["credits"] as? [[String: Any]] {
            for (idx, row) in list.enumerated() {
                let id = (row["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "reset-credit-\(idx)"
                let status = (row["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "available"
                let resetType = (row["resetType"] as? String) ?? (row["reset_type"] as? String)
                let title = (row["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let desc = (row["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let grantedAt = parseFlexibleDate(row["grantedAt"] ?? row["granted_at"])
                let expiresAt = parseFlexibleDate(row["expiresAt"] ?? row["expires_at"])
                items.append(
                    QuotaResetCreditItem(
                        id: id,
                        title: title?.isEmpty == false ? title : nil,
                        description: desc?.isEmpty == false ? desc : nil,
                        status: status,
                        resetType: resetType,
                        grantedAt: grantedAt,
                        expiresAt: expiresAt
                    )
                )
            }
            items.sort { lhs, rhs in
                switch (lhs.expiresAt, rhs.expiresAt) {
                case (.some(let a), .some(let b)): return a < b
                case (.some, .none): return true
                case (.none, .some): return false
                case (.none, .none): return lhs.id < rhs.id
                }
            }
        }
        let resolvedCount: Int? = {
            if let rawCount, rawCount > 0 { return rawCount }
            let avail = items.filter { $0.status.lowercased() == "available" }.count
            return avail > 0 ? avail : nil
        }()
        return (resolvedCount, items)
    }

    private static func parseCodexCredits(
        _ dict: [String: Any]?,
        resetCreditsAvailable: Int? = nil,
        resetCredits: [QuotaResetCreditItem] = []
    ) -> QuotaCreditInfo? {
        guard let dict else {
            if (resetCreditsAvailable ?? 0) > 0 || !resetCredits.isEmpty {
                return QuotaCreditInfo(
                    hasCredits: false,
                    unlimited: false,
                    balanceText: nil,
                    resetCreditsAvailable: resetCreditsAvailable,
                    resetCredits: resetCredits
                )
            }
            return nil
        }
        let hasCredits = (dict["hasCredits"] as? Bool) ?? (dict["has_credits"] as? Bool) ?? false
        let unlimited = (dict["unlimited"] as? Bool) ?? false
        let balanceStr: String? = {
            if let s = dict["balance"] as? String {
                return formatCodexCreditBalance(s)
            }
            if let num = doubleValue(dict["balance"]) {
                return formatCodexCreditNumber(num)
            }
            return nil
        }()
        guard hasCredits || unlimited || balanceStr != nil || (resetCreditsAvailable ?? 0) > 0 || !resetCredits.isEmpty else { return nil }
        return QuotaCreditInfo(
            hasCredits: hasCredits || unlimited,
            unlimited: unlimited,
            balanceText: unlimited ? "无限制" : balanceStr,
            resetCreditsAvailable: resetCreditsAvailable,
            resetCredits: resetCredits
        )
    }

    /// Formats raw Codex `credits.balance` values cleanly (e.g. `"1796.4976286250"` -> `"1,796.50 Credits"`, `"$18.50"` preserved).
    public static func formatCodexCreditBalance(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Preserve already-formatted currency strings like "$18.50"
        if trimmed.hasPrefix("$") || trimmed.hasPrefix("¥") || trimmed.hasPrefix("€") {
            return trimmed
        }
        if let num = Double(trimmed) {
            return formatCodexCreditNumber(num)
        }
        return trimmed
    }

    private static func formatCodexCreditNumber(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = abs(value.rounded() - value) < 0.005 ? 0 : 2
        formatter.maximumFractionDigits = 2
        let numStr = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        return "\(numStr) Credits"
    }

    /// Scans a Codex `rollout-*.jsonl` file for the latest official `event_msg -> token_count -> rate_limits` block.
    /// Tail-reads the last 256 KB first so multi-MB rollout logs don't get parsed from byte 0; falls back to full scan if needed.
    public static func parseCodexRolloutRateLimits(atPath filePath: String, now: Date = Date()) -> ParsedQuotaPayload? {
        var latestPlan: String? = nil
        var latestWindows: [QuotaWindow] = []
        var latestCredits: QuotaCreditInfo? = nil
        var latestTimestamp: Date? = nil

        func inspectLine(_ json: [String: Any]) {
            guard (json["type"] as? String) == "event_msg",
                  let payload = json["payload"] as? [String: Any],
                  (payload["type"] as? String) == "token_count",
                  let rl = payload["rate_limits"] as? [String: Any] else {
                return
            }

            var windows: [QuotaWindow] = []
            if let primary = rl["primary"] as? [String: Any],
               let win = parseCodexWindow(primary, id: "codex-primary", defaultLabel: "5 小时窗口", defaultMinutes: 300, now: now) {
                windows.append(win)
            }
            if let secondary = rl["secondary"] as? [String: Any],
               let win = parseCodexWindow(secondary, id: "codex-secondary", defaultLabel: "7 天窗口", defaultMinutes: 10080, now: now) {
                windows.append(win)
            }

            if !windows.isEmpty {
                latestWindows = windows
                if let pt = normalizePlanTier((rl["plan_type"] as? String) ?? (rl["planType"] as? String)) {
                    latestPlan = pt
                }
                if let c = parseCodexCredits(rl["credits"] as? [String: Any]) {
                    latestCredits = c
                }
                latestTimestamp = ParserUtilities.parseDate(json["timestamp"]) ?? now
            }
        }

        // Fast path: tail-read last 256 KB
        try? ParserUtilities.enumerateTailJSONLines(at: filePath, maxBytes: 256 * 1024, inspectLine)

        // Fallback: full file scan only if no rate_limits block existed in the tail window
        if latestWindows.isEmpty {
            try? ParserUtilities.enumerateJSONLines(at: filePath) { _, json in
                inspectLine(json)
            }
        }

        guard !latestWindows.isEmpty else { return nil }
        return ParsedQuotaPayload(
            accountLabel: nil,
            planTier: latestPlan,
            windows: latestWindows,
            credits: latestCredits,
            observedAt: latestTimestamp
        )
    }

    // MARK: 3. Claude Code Official CLI (`/usage` PTY Output & Official `statusLine` JSON)

    /// Strips ANSI CSI/OSC escape codes while turning cursor-forward escapes (`\x1B[nC`) into spaces so tokens stay separated.
    public static func stripANSI(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Replace cursor-forward CSI sequences (`\x1B[3C`) with spaces so TUI columns don't concatenate
        if let cursorFwd = try? NSRegularExpression(pattern: #"\x1B\[(\d*)C"#) {
            s = cursorFwd.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        }
        // Strip OSC sequences (`\x1B]...(\x07|\x1B\\)`)
        if let osc = try? NSRegularExpression(pattern: #"\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)"#) {
            s = osc.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        // Strip CSI & single-char escapes
        if let csi = try? NSRegularExpression(pattern: #"\x1B\[[0-9;?]*[ -/]*[@-~]|\x1B[@-Z\\-_]"#) {
            s = csi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        return s
    }

    /// Parses plain or ANSI-formatted terminal output produced by official `claude` CLI `/usage`.
    public static func parseClaudeUsageTerminalOutput(_ rawOutput: String, now: Date = Date()) -> ParsedQuotaPayload? {
        let cleaned = stripANSI(rawOutput)
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        enum Section {
            case none
            case session5h
            case weeklyAll
            case weeklySonnet
            case weeklyOpus
            case extraUsage
        }

        struct BucketDraft {
            var id: String
            var label: String
            var minutes: Int
            var isPool: Bool
            var usedPercent: Double?
            var resetsAt: Date?
            var resetDetail: String?
        }

        var drafts: [String: BucketDraft] = [:]
        var draftOrder: [String] = []
        var activeSection: Section = .none
        var extraCredits: QuotaCreditInfo? = nil

        func ensureDraft(id: String, label: String, minutes: Int, isPool: Bool) {
            if drafts[id] == nil {
                drafts[id] = BucketDraft(id: id, label: label, minutes: minutes, isPool: isPool)
                draftOrder.append(id)
            }
        }

        func sectionId(_ sec: Section) -> String? {
            switch sec {
            case .session5h: return "claude-5h"
            case .weeklyAll: return "claude-7d"
            case .weeklySonnet: return "claude-7d-sonnet"
            case .weeklyOpus: return "claude-7d-opus"
            case .none, .extraUsage: return nil
            }
        }

        let pctRegex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*%\s*(used|left|remaining)"#, options: .caseInsensitive)
        let extraSpendRegex = try? NSRegularExpression(pattern: #"\$([0-9]+(?:\.[0-9]+)?)\s*/\s*\$([0-9]+(?:\.[0-9]+)?)"#)

        for line in lines {
            let lower = line.lowercased()

            // Detect section headers
            if lower.contains("current session") || (lower.contains("5-hour") && lower.contains("limit")) {
                activeSection = .session5h
                ensureDraft(id: "claude-5h", label: "5 小时窗口", minutes: 300, isPool: false)
            } else if lower.contains("current week") && lower.contains("sonnet") {
                activeSection = .weeklySonnet
                ensureDraft(id: "claude-7d-sonnet", label: "Sonnet 7天池", minutes: 10080, isPool: true)
            } else if lower.contains("current week") && lower.contains("opus") {
                activeSection = .weeklyOpus
                ensureDraft(id: "claude-7d-opus", label: "Opus 7天池", minutes: 10080, isPool: true)
            } else if (lower.contains("current week") && lower.contains("all")) || lower.hasPrefix("all models") || lower == "weekly limits" {
                activeSection = .weeklyAll
                ensureDraft(id: "claude-7d", label: "7 天窗口", minutes: 10080, isPool: false)
            } else if lower.hasPrefix("sonnet") && !lower.contains("claude-") {
                activeSection = .weeklySonnet
                ensureDraft(id: "claude-7d-sonnet", label: "Sonnet 7天池", minutes: 10080, isPool: true)
            } else if lower.hasPrefix("opus") && !lower.contains("claude-") {
                activeSection = .weeklyOpus
                ensureDraft(id: "claude-7d-opus", label: "Opus 7天池", minutes: 10080, isPool: true)
            } else if lower.contains("extra usage") {
                activeSection = .extraUsage
            }

            // Extra usage dollar figures
            if activeSection == .extraUsage,
               let regex = extraSpendRegex,
               let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r1 = Range(match.range(at: 1), in: line),
               let r2 = Range(match.range(at: 2), in: line),
               let usedVal = Double(line[r1]),
               let limitVal = Double(line[r2]) {
                extraCredits = QuotaCreditInfo(
                    hasCredits: true,
                    unlimited: false,
                    balanceText: String(format: "$%.2f / $%.0f", usedVal, limitVal),
                    monthlyLimitUSD: limitVal,
                    usedUSD: usedVal
                )
            }

            // Percentage match (`XX% used` or `XX% left` / `remaining`)
            if let sid = sectionId(activeSection),
               let regex = pctRegex,
               let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let rNum = Range(match.range(at: 1), in: line),
               let rKind = Range(match.range(at: 2), in: line),
               let pct = Double(line[rNum]) {
                let kind = line[rKind].lowercased()
                let used = (kind == "left" || kind == "remaining") ? max(0, min(100, 100.0 - pct)) : pct
                drafts[sid]?.usedPercent = used
            }

            // Reset time match (`Resets in 2h 15m` or `Resets 3pm (Asia/Shanghai)` or `Resets Dec 15 at 9am`)
            if let sid = sectionId(activeSection), lower.contains("reset") {
                if let relative = parseRelativeResetOffset(from: line, now: now) {
                    drafts[sid]?.resetsAt = relative
                } else {
                    let cleanedReset = extractResetPhrase(from: line)
                    if !cleanedReset.isEmpty {
                        drafts[sid]?.resetDetail = cleanedReset
                    }
                }
            }
        }

        let windows: [QuotaWindow] = draftOrder.compactMap { id in
            guard let d = drafts[id], let used = d.usedPercent else { return nil }
            return QuotaWindow(
                id: d.id,
                label: d.label,
                usedPercent: used,
                windowMinutes: d.minutes,
                resetsAt: d.resetsAt,
                detail: d.resetDetail,
                isModelPool: d.isPool
            )
        }

        guard !windows.isEmpty || extraCredits != nil else { return nil }
        return ParsedQuotaPayload(
            accountLabel: nil,
            planTier: nil,
            windows: windows,
            credits: extraCredits,
            observedAt: now
        )
    }

    private static func parseRelativeResetOffset(from line: String, now: Date) -> Date? {
        guard let regex = try? NSRegularExpression(
            pattern: #"resets?\s+in\s+(?:(\d+)\s*d(?:ays?)?\s*)?(?:(\d+)\s*h(?:ours?|r)?\s*)?(?:(\d+)\s*m(?:in(?:utes?)?)?)?"#,
            options: .caseInsensitive
        ),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
            return nil
        }

        func captureInt(_ idx: Int) -> Int {
            guard match.range(at: idx).location != NSNotFound,
                  let r = Range(match.range(at: idx), in: line) else { return 0 }
            return Int(line[r]) ?? 0
        }

        let days = captureInt(1)
        let hours = captureInt(2)
        let mins = captureInt(3)
        let totalSec = Double(days * 86400 + hours * 3600 + mins * 60)
        guard totalSec > 0 else { return nil }
        return now.addingTimeInterval(totalSec)
    }

    private static func extractResetPhrase(from line: String) -> String {
        guard let range = line.range(of: "reset", options: .caseInsensitive) else { return "" }
        let tail = String(line[range.lowerBound...])
            .replacingOccurrences(of: #"^resets?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: " ·:()-"))
        if tail.isEmpty { return "" }
        return "\(tail) 重置"
    }

    public static func parseClaudeStatusLineJSON(_ data: Data, fallbackDate: Date = Date()) -> ParsedQuotaPayload? {
        guard let root = parseJSONObjectRobust(from: data) else { return nil }

        let observedAt = parseFlexibleDate(root["_toki_updated_at"] ?? root["_retoken_updated_at"] ?? root["updated_at"] ?? root["timestamp"]) ?? fallbackDate
        var windows: [QuotaWindow] = []

        if let rl = root["rate_limits"] as? [String: Any] {
            let mappings: [(key: String, id: String, label: String, minutes: Int)] = [
                ("five_hour", "claude-5h", "5 小时窗口", 300),
                ("seven_day", "claude-7d", "7 天窗口", 10080),
                ("spend_limit", "claude-spend", "费用上限", 43200)
            ]
            for m in mappings {
                guard let obj = rl[m.key] as? [String: Any],
                      let used = doubleValue(obj["used_percentage"] ?? obj["utilization"]) else {
                    continue
                }
                let resetsAt = parseFlexibleDate(obj["resets_at"] ?? obj["reset_at"])
                windows.append(
                    QuotaWindow(
                        id: m.id,
                        label: m.label,
                        usedPercent: used,
                        windowMinutes: m.minutes,
                        resetsAt: resetsAt
                    )
                )
            }
        }

        guard !windows.isEmpty else { return nil }
        return ParsedQuotaPayload(
            accountLabel: nil,
            planTier: nil,
            windows: windows,
            credits: nil,
            observedAt: observedAt
        )
    }

    // MARK: Internal Value Helpers

    private static func parseJSONObjectRobust(from data: Data) -> [String: Any]? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        // Some CLIs print a banner line before/after JSON — extract the outermost `{ ... }` block
        guard let raw = String(data: data, encoding: .utf8),
              let firstBrace = raw.firstIndex(of: "{"),
              let lastBrace = raw.lastIndex(of: "}"),
              firstBrace < lastBrace else {
            return nil
        }
        let slice = String(raw[firstBrace...lastBrace])
        guard let sliceData = slice.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: sliceData) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private static func prettifyModelPoolName(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower == "five_hour" || lower == "5h" { return "5 小时窗口" }
        if lower == "seven_day" || lower == "7d" { return "7 天窗口" }
        if lower.contains("claude") || lower.contains("sonnet") || lower.contains("opus") { return "Claude" }
        if lower.contains("flash") || lower.contains("lite") { return "Gemini Flash" }
        if lower.contains("gemini") || lower.contains("pro") || lower.contains("neon") { return "Gemini Pro" }
        return raw
    }

    private static func windowLabel(forMinutes minutes: Int, fallback: String) -> String {
        if minutes >= 2880 {
            let days = Int((Double(minutes) / 1440.0).rounded())
            return "\(days) 天窗口"
        }
        if minutes >= 1380 && minutes <= 1500 { return "24 小时窗口" }
        if minutes >= 290 && minutes <= 310 { return "5 小时窗口" }
        if minutes >= 60 {
            return "\(minutes / 60) 小时窗口"
        }
        return fallback
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double { return Int(d.rounded()) }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func parseFlexibleDate(_ value: Any?) -> Date? {
        if let d = value as? Double, d > 1_000_000_000 {
            return d > 10_000_000_000 ? Date(timeIntervalSince1970: d / 1000.0) : Date(timeIntervalSince1970: d)
        }
        if let i = value as? Int, i > 1_000_000_000 {
            let d = Double(i)
            return d > 10_000_000_000 ? Date(timeIntervalSince1970: d / 1000.0) : Date(timeIntervalSince1970: d)
        }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            if d > 1_000_000_000 {
                return d > 10_000_000_000 ? Date(timeIntervalSince1970: d / 1000.0) : Date(timeIntervalSince1970: d)
            }
        }
        if let s = value as? String {
            return parseRFC3339Flexible(s) ?? ParserUtilities.parseDate(s)
        }
        return nil
    }
}

// MARK: - Opt-In Non-Destructive Official StatusLine Bridge Manager

public enum StatusLineBridgeError: LocalizedError, Sendable {
    case unsupportedProvider
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedProvider:
            return "该工具无需安装 StatusLine 桥接（Codex 通过官方 app-server 与本地日志即可读取额度）。"
        case .writeFailed(let detail):
            return "配置 StatusLine 桥接失败：\(detail)"
        }
    }
}

public enum StatusLineBridgeManager {
    public static var appSupportRoot: URL {
        AppStoragePaths.appSupportDirectory()
    }

    public static func snapshotFileURL(for source: AgentSource, root: URL = appSupportRoot) -> URL {
        let dir = root.appendingPathComponent("quotas", isDirectory: true)
        return dir.appendingPathComponent("\(source.rawValue)-statusline.json")
    }

    public static func hookScriptURL(for source: AgentSource, root: URL = appSupportRoot) -> URL {
        let dir = root.appendingPathComponent("hooks", isDirectory: true)
        return dir.appendingPathComponent("\(source.rawValue)-statusline.sh")
    }

    public static func backupCommandURL(for source: AgentSource, root: URL = appSupportRoot) -> URL {
        let dir = root.appendingPathComponent("hooks", isDirectory: true)
        return dir.appendingPathComponent("\(source.rawValue)-previous-cmd.txt")
    }

    public static func settingsFileURL(for source: AgentSource, homeDirectory: String = NSHomeDirectory()) -> URL? {
        let home = URL(fileURLWithPath: homeDirectory, isDirectory: true)
        switch source {
        case .claudeCode:
            return home.appendingPathComponent(".claude/settings.json")
        case .antigravity:
            return home.appendingPathComponent(".gemini/antigravity-cli/settings.json")
        case .codex:
            return nil
        }
    }

    public static func isInstalled(
        for source: AgentSource,
        homeDirectory: String = NSHomeDirectory(),
        appSupport: URL = appSupportRoot
    ) -> Bool {
        guard let settingsURL = settingsFileURL(for: source, homeDirectory: homeDirectory),
              let data = try? Data(contentsOf: settingsURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sl = root["statusLine"] as? [String: Any],
              let cmd = sl["command"] as? String else {
            return false
        }
        let expectedScript = hookScriptURL(for: source, root: appSupport).path
        return cmd == expectedScript
            || cmd.contains("Toki/hooks/\(source.rawValue)-statusline.sh")
            || cmd.contains("Retoken/hooks/\(source.rawValue)-statusline.sh")
    }

    /// Installs a read-through POSIX shell script that captures official CLI `statusLine` JSON snapshots
    /// into `~/Library/Application Support/Retoken/quotas/` and chains any pre-existing user command.
    @discardableResult
    public static func install(
        for source: AgentSource,
        homeDirectory: String = NSHomeDirectory(),
        appSupport: URL = appSupportRoot
    ) throws -> URL {
        guard let settingsURL = settingsFileURL(for: source, homeDirectory: homeDirectory) else {
            throw StatusLineBridgeError.unsupportedProvider
        }

        let fm = FileManager.default
        let hooksDir = appSupport.appendingPathComponent("hooks", isDirectory: true)
        let quotasDir = appSupport.appendingPathComponent("quotas", isDirectory: true)
        try fm.createDirectory(at: hooksDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: quotasDir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: quotasDir.path)

        let settingsDir = settingsURL.deletingLastPathComponent()
        try fm.createDirectory(at: settingsDir, withIntermediateDirectories: true)

        var settingsDict: [String: Any] = [:]
        if fm.fileExists(atPath: settingsURL.path) {
            let existingData: Data
            do {
                existingData = try Data(contentsOf: settingsURL)
            } catch {
                throw StatusLineBridgeError.writeFailed("无法读取现有配置文件，已中止写入以防覆盖：\(settingsURL.path)（\(error.localizedDescription)）")
            }
            let hasNonWhitespace = String(data: existingData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            if !existingData.isEmpty && hasNonWhitespace {
                guard let parsed = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any] else {
                    throw StatusLineBridgeError.writeFailed("现有配置文件 JSON 格式异常，已中止写入以防覆盖原有设置：\(settingsURL.path)")
                }
                settingsDict = parsed
            }
        }

        let scriptURL = hookScriptURL(for: source, root: appSupport)
        let snapshotURL = snapshotFileURL(for: source, root: appSupport)
        let backupURL = backupCommandURL(for: source, root: appSupport)

        var chainedCommand: String? = nil
        if let existingSL = settingsDict["statusLine"] as? [String: Any],
           let prevCmd = existingSL["command"] as? String,
           !prevCmd.isEmpty,
           prevCmd != scriptURL.path,
           !prevCmd.contains("Toki/hooks/\(source.rawValue)-statusline.sh") &&
           !prevCmd.contains("Retoken/hooks/\(source.rawValue)-statusline.sh") {
            chainedCommand = prevCmd
            try prevCmd.write(to: backupURL, atomically: true, encoding: .utf8)
        } else if let saved = try? String(contentsOf: backupURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
            chainedCommand = saved
        }

        let escapedSnapshot = shellSingleQuote(snapshotURL.path)
        let chainBlock: String
        if let chainedCommand {
            let escapedChain = shellSingleQuote(chainedCommand)
            chainBlock = """
            if [ -n "$PAYLOAD" ]; then
                printf '%s' "$PAYLOAD" | /bin/sh -c \(escapedChain)
            fi
            """
        } else {
            chainBlock = ""
        }

        let scriptBody = """
        #!/bin/sh
        # Managed by Toki — captures official CLI statusLine quota snapshots locally (0600).
        PAYLOAD=$(cat)
        if [ -n "$PAYLOAD" ]; then
            TMP_FILE=\(escapedSnapshot).tmp.$$
            umask 077
            printf '%s' "$PAYLOAD" > "$TMP_FILE" && mv -f "$TMP_FILE" \(escapedSnapshot)
        fi
        \(chainBlock)
        """

        try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        var newSL = (settingsDict["statusLine"] as? [String: Any]) ?? [:]
        newSL["type"] = "command"
        newSL["command"] = scriptURL.path
        if source == .antigravity {
            newSL["enabled"] = true
            newSL["stack_with_default"] = true
        }
        settingsDict["statusLine"] = newSL

        let encoded = try JSONSerialization.data(withJSONObject: settingsDict, options: [.prettyPrinted, .sortedKeys])
        try encoded.write(to: settingsURL, options: .atomic)
        return scriptURL
    }

    /// Cleanly removes Retoken's statusLine bridge and restores any previously configured custom command.
    public static func uninstall(
        for source: AgentSource,
        homeDirectory: String = NSHomeDirectory(),
        appSupport: URL = appSupportRoot
    ) throws {
        guard let settingsURL = settingsFileURL(for: source, homeDirectory: homeDirectory) else {
            throw StatusLineBridgeError.unsupportedProvider
        }

        let fm = FileManager.default
        let scriptURL = hookScriptURL(for: source, root: appSupport)
        let backupURL = backupCommandURL(for: source, root: appSupport)

        if let data = try? Data(contentsOf: settingsURL),
           var settingsDict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let savedCmd = try? String(contentsOf: backupURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines), !savedCmd.isEmpty {
                var sl = (settingsDict["statusLine"] as? [String: Any]) ?? [:]
                sl["type"] = "command"
                sl["command"] = savedCmd
                settingsDict["statusLine"] = sl
            } else {
                settingsDict.removeValue(forKey: "statusLine")
            }
            let encoded = try JSONSerialization.data(withJSONObject: settingsDict, options: [.prettyPrinted, .sortedKeys])
            try encoded.write(to: settingsURL, options: .atomic)
        }

        try? fm.removeItem(at: scriptURL)
        try? fm.removeItem(at: backupURL)
    }

    private static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - Official CLI Process Runners (agy usage --json, codex app-server, claude /usage PTY)

enum OfficialCLIRunners {
    private final class AgyDirectCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cachedVersion: String?
        private var keychainBlockedUntil: Date = .distantPast

        func version(resolve: () -> String) -> String {
            lock.lock()
            if let existing = cachedVersion {
                lock.unlock()
                return existing
            }
            lock.unlock()
            let resolved = resolve()
            lock.lock()
            cachedVersion = resolved
            lock.unlock()
            return resolved
        }

        func isKeychainBlocked(at now: Date) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return now < keychainBlockedUntil
        }

        func markKeychainBlocked(for seconds: TimeInterval, now: Date) {
            lock.lock()
            keychainBlockedUntil = now.addingTimeInterval(seconds)
            lock.unlock()
        }
    }

    private static let agyDirectCache = AgyDirectCache()

    /// Ensures spawned helper subprocesses terminate cleanly (`SIGTERM` -> short grace -> `SIGKILL`) so no zombie/orphan processes linger.
    static func terminateProcessSafely(_ proc: Process) {
        guard proc.isRunning else { return }
        proc.terminate()
        let termDeadline = Date().addingTimeInterval(0.5)
        while proc.isRunning && Date() < termDeadline {
            Thread.sleep(forTimeInterval: 0.025)
        }
        if proc.isRunning {
            kill(proc.processIdentifier, SIGKILL)
            let killDeadline = Date().addingTimeInterval(0.3)
            while proc.isRunning && Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.025)
            }
        }
    }

    static func agyUserAgent(executablePath: String?, homeDirectory: String) -> String {
        let ver = agyDirectCache.version {
            guard let exe = executablePath else { return "1.5.27" }
            let env = OfficialCLILocator.enrichedEnvironment(forExecutablePath: exe, homeDirectory: homeDirectory)
            let out = runBlockingProcess(
                executablePath: exe,
                arguments: ["--version"],
                environment: env,
                timeout: 2.0
            )
            let raw = (String(data: out.stdout, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty, !raw.contains(" "), !raw.contains("\n") {
                return raw
            }
            // Some versions output `agy 1.x.y` — extract trailing semver token if present
            if let token = raw.split(whereSeparator: \.isWhitespace).last,
               token.first?.isNumber == true {
                return String(token)
            }
            return "1.5.27"
        }
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "amd64"
        #endif
        return "antigravity/cli/\(ver) (aidev_client; os_type=darwin; arch=\(arch); auth_method=consumer)"
    }

    /// Reads `agy`'s existing Keychain token slot read-only via `/usr/bin/security` (zero Keychain prompt, zero credential mutation).
    static func readAgyKeychainSlot(now: Date = Date()) -> QuotaPayloadParser.AgyKeychainSlot? {
        guard !agyDirectCache.isKeychainBlocked(at: now) else { return nil }
        let out = runBlockingProcess(
            executablePath: "/usr/bin/security",
            arguments: ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"],
            environment: ["PATH": "/usr/bin:/bin"],
            timeout: 2.5
        )
        if out.timedOut || out.exitCode == 128 || out.exitCode == 36 {
            // Back off if Keychain refused or timed out so we never nag or stall refreshes.
            agyDirectCache.markKeychainBlocked(for: 3600, now: now)
            return nil
        }
        guard out.exitCode == 0,
              let raw = String(data: out.stdout, encoding: .utf8) else {
            return nil
        }
        return QuotaPayloadParser.decodeAgyKeychainPayload(raw)
    }

    /// Fast path (~200-400ms): queries `retrieveUserQuotaSummary` + `loadCodeAssist` directly using `agy`'s already-valid OAuth access token.
    /// Returns `nil` whenever the token is absent, near-expiry, or rejected so caller falls back cleanly to official `agy usage --json`.
    static func runAgyDirectQuota(
        executablePath: String?,
        homeDirectory: String,
        now: Date
    ) async -> QuotaPayloadParser.ParsedQuotaPayload? {
        guard let slot = readAgyKeychainSlot(now: now),
              slot.isFresh(at: now, minimumRemainingSeconds: 60) else {
            return nil
        }

        let ua = agyUserAgent(executablePath: executablePath, homeDirectory: homeDirectory)
        guard let quotaURL = URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary"),
              let assistURL = URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist") else {
            return nil
        }

        func makeRequest(url: URL, body: String, timeout: TimeInterval) -> URLRequest {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = timeout
            req.setValue("Bearer \(slot.accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            req.httpBody = Data(body.utf8)
            return req
        }

        let quotaReq = makeRequest(url: quotaURL, body: #"{"project":"aicode-consumers"}"#, timeout: 8.0)
        let assistReq = makeRequest(url: assistURL, body: #"{"metadata":{"ideType":"ANTIGRAVITY"}}"#, timeout: 6.0)

        async let quotaFetch: (Data, URLResponse)? = try? await URLSession.shared.data(for: quotaReq)
        async let assistFetch: (Data, URLResponse)? = try? await URLSession.shared.data(for: assistReq)

        guard let (quotaData, quotaResp) = await quotaFetch,
              let quotaHTTP = quotaResp as? HTTPURLResponse,
              quotaHTTP.statusCode == 200 else {
            return nil
        }

        var assistData: Data? = nil
        if let (data, resp) = await assistFetch,
           let http = resp as? HTTPURLResponse,
           http.statusCode == 200 {
            assistData = data
        }

        return QuotaPayloadParser.parseAgyDirectQuotaResponse(
            quotaData: quotaData,
            loadCodeAssistData: assistData,
            fallbackEmail: slot.email,
            now: now
        )
    }

    /// Fast official pre-check via `agy login --status` (<100ms, no language server startup) to get active account email & sign-in state.
    static func checkAgyLoginStatus(
        executablePath: String,
        homeDirectory: String
    ) -> (loggedIn: Bool, email: String?, authProvider: String?)? {
        let env = OfficialCLILocator.enrichedEnvironment(forExecutablePath: executablePath, homeDirectory: homeDirectory)
        let output = runBlockingProcess(
            executablePath: executablePath,
            arguments: ["login", "--status"],
            environment: env,
            timeout: 3.5
        )
        let combined = (String(data: output.stdout, encoding: .utf8) ?? "")
            + "\n"
            + (String(data: output.stderr, encoding: .utf8) ?? "")
        return QuotaPayloadParser.parseAgyLoginStatusOutput(combined)
    }

    /// 1. Antigravity Official CLI: `agy usage --json` (fallback `agy -p /usage --output-format json`)
    static func runAgyUsage(
        executablePath: String,
        homeDirectory: String,
        now: Date
    ) -> Result<QuotaPayloadParser.ParsedQuotaPayload, Error> {
        let env = OfficialCLILocator.enrichedEnvironment(forExecutablePath: executablePath, homeDirectory: homeDirectory)
        let attempts: [[String]] = [
            ["usage", "--json"],
            ["-p", "/usage", "--output-format", "json"]
        ]
        var lastErrorMsg = "agy CLI 未返回有效配额 JSON"

        for (idx, args) in attempts.enumerated() {
            let output = runBlockingProcess(
                executablePath: executablePath,
                arguments: args,
                environment: env,
                timeout: 22.0
            )
            if let parsed = QuotaPayloadParser.parseAgyUsageCLIJSON(output.stdout, now: now) {
                return .success(parsed)
            }
            if output.timedOut {
                lastErrorMsg = "agy CLI 查询超时（冷启动较慢或网络繁忙），已保留上次缓存额度"
                if idx == 0 {
                    break
                }
            }
            let combined = (String(data: output.stderr, encoding: .utf8) ?? "") + " " + (String(data: output.stdout, encoding: .utf8) ?? "")
            let trimmed = combined.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lastErrorMsg = summarizeCLIError(trimmed, fallback: lastErrorMsg)
            }
        }
        return .failure(NSError(domain: "RetokenQuota", code: -1, userInfo: [NSLocalizedDescriptionKey: lastErrorMsg]))
    }

    /// 2. Codex Official CLI: `codex app-server` stateful JSON-RPC 2.0 (`initialize` -> `initialized` -> `account/read` + `account/rateLimits/read`)
    static func runCodexAppServer(
        executablePath: String,
        homeDirectory: String,
        now: Date
    ) -> Result<QuotaPayloadParser.ParsedQuotaPayload, Error> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = ["app-server"]
        proc.environment = OfficialCLILocator.enrichedEnvironment(forExecutablePath: executablePath, homeDirectory: homeDirectory)

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return .failure(error)
        }

        defer {
            try? inPipe.fileHandleForWriting.close()
            terminateProcessSafely(proc)
        }

        // Non-blocking poll on stdout fd so we never deadlock
        let outFD = outPipe.fileHandleForReading.fileDescriptor
        let oldFlags = fcntl(outFD, F_GETFL)
        _ = fcntl(outFD, F_SETFL, oldFlags | O_NONBLOCK)

        func writeJSONLine(_ json: String) {
            if let data = (json + "\n").data(using: .utf8) {
                try? inPipe.fileHandleForWriting.write(contentsOf: data)
            }
        }

        // Step 1: initialize handshake
        writeJSONLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"toki","version":"1.1.0"}}}"#)

        var buffer = Data()
        var initializedSent = false
        var accountResult: [String: Any]? = nil
        var accountCompleted = false
        var rateLimitsResult: [String: Any]? = nil
        var rateLimitsCompleted = false
        var rpcErrorMsg: String? = nil

        let deadline = Date().addingTimeInterval(10.0)
        var readChunk = [UInt8](repeating: 0, count: 4096)

        while Date() < deadline {
            var pfd = pollfd(fd: outFD, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 100)
            if ready > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                let n = Darwin.read(outFD, &readChunk, readChunk.count)
                if n > 0 {
                    buffer.append(contentsOf: readChunk[0..<n])
                    while let newlineIdx = buffer.firstIndex(of: 0x0A) {
                        let lineData = buffer.subdata(in: 0..<newlineIdx)
                        buffer.removeSubrange(0...newlineIdx)
                        guard !lineData.isEmpty,
                              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                            continue
                        }
                        let respId = (obj["id"] as? Int) ?? (obj["id"] as? NSNumber)?.intValue
                        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
                            rpcErrorMsg = msg
                        }
                        if respId == 1 && !initializedSent {
                            initializedSent = true
                            writeJSONLine(#"{"jsonrpc":"2.0","method":"initialized","params":{}}"#)
                            writeJSONLine(#"{"jsonrpc":"2.0","id":2,"method":"account/read","params":{}}"#)
                            writeJSONLine(#"{"jsonrpc":"2.0","id":3,"method":"account/rateLimits/read","params":{}}"#)
                        } else if respId == 2 {
                            accountResult = obj["result"] as? [String: Any]
                            accountCompleted = true
                        } else if respId == 3 {
                            rateLimitsResult = obj["result"] as? [String: Any]
                            rateLimitsCompleted = true
                        }
                    }
                } else if n == 0 {
                    break
                }
            }

            if rateLimitsCompleted && (accountCompleted || rpcErrorMsg != nil || Date() > deadline.addingTimeInterval(-1.5)) {
                break
            }
            if !proc.isRunning && ready <= 0 {
                break
            }
        }

        if let parsed = QuotaPayloadParser.parseCodexAppServerResults(
            accountResult: accountResult,
            rateLimitsResult: rateLimitsResult,
            now: now
        ) {
            return .success(parsed)
        }

        let friendlyMsg: String
        if let rawErr = rpcErrorMsg {
            if rawErr.lowercased().contains("authentication required") {
                friendlyMsg = "已检测到官方 codex CLI，请先在终端运行 codex login 登录账号。"
            } else {
                friendlyMsg = rawErr
            }
        } else {
            friendlyMsg = "codex app-server 未返回有效额度数据（请确认已在 Codex 登录订阅账号）。"
        }
        return .failure(NSError(domain: "RetokenQuota", code: -1, userInfo: [NSLocalizedDescriptionKey: friendlyMsg]))
    }

    /// 2b. Codex Official CLI: redeems a banked rate-limit reset card via `account/rateLimitResetCredit/consume`.
    static func consumeCodexResetCredit(
        executablePath: String,
        homeDirectory: String,
        creditId: String?,
        idempotencyKey: String = UUID().uuidString
    ) -> Result<ResetCreditConsumeOutcome, Error> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = ["app-server"]
        proc.environment = OfficialCLILocator.enrichedEnvironment(forExecutablePath: executablePath, homeDirectory: homeDirectory)

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return .failure(error)
        }

        defer {
            try? inPipe.fileHandleForWriting.close()
            terminateProcessSafely(proc)
        }

        let outFD = outPipe.fileHandleForReading.fileDescriptor
        let oldFlags = fcntl(outFD, F_GETFL)
        _ = fcntl(outFD, F_SETFL, oldFlags | O_NONBLOCK)

        func writeJSONObject(_ dict: [String: Any]) {
            guard let data = try? JSONSerialization.data(withJSONObject: dict),
                  var line = String(data: data, encoding: .utf8) else { return }
            line.append("\n")
            if let bytes = line.data(using: .utf8) {
                try? inPipe.fileHandleForWriting.write(contentsOf: bytes)
            }
        }

        writeJSONObject([
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": ["clientInfo": ["name": AppIdentity.rpcClientName, "version": "1.1.0"]]
        ])

        var buffer = Data()
        var initializedSent = false
        var consumeResult: [String: Any]? = nil
        var consumeCompleted = false
        var rpcErrorMsg: String? = nil

        let deadline = Date().addingTimeInterval(12.0)
        var readChunk = [UInt8](repeating: 0, count: 4096)

        while Date() < deadline {
            var pfd = pollfd(fd: outFD, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 100)
            if ready > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                let n = Darwin.read(outFD, &readChunk, readChunk.count)
                if n > 0 {
                    buffer.append(contentsOf: readChunk[0..<n])
                    while let newlineIdx = buffer.firstIndex(of: 0x0A) {
                        let lineData = buffer.subdata(in: 0..<newlineIdx)
                        buffer.removeSubrange(0...newlineIdx)
                        guard !lineData.isEmpty,
                              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                            continue
                        }
                        let respId = (obj["id"] as? Int) ?? (obj["id"] as? NSNumber)?.intValue
                        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
                            rpcErrorMsg = msg
                        }
                        if respId == 1 && !initializedSent {
                            initializedSent = true
                            writeJSONObject([
                                "jsonrpc": "2.0",
                                "method": "initialized",
                                "params": [:]
                            ])
                            var params: [String: Any] = ["idempotencyKey": idempotencyKey]
                            if let cid = creditId, !cid.isEmpty {
                                params["creditId"] = cid
                            }
                            writeJSONObject([
                                "jsonrpc": "2.0",
                                "id": 2,
                                "method": "account/rateLimitResetCredit/consume",
                                "params": params
                            ])
                        } else if respId == 2 {
                            consumeResult = obj["result"] as? [String: Any]
                            consumeCompleted = true
                        }
                    }
                } else if n == 0 {
                    break
                }
            }

            if consumeCompleted || rpcErrorMsg != nil {
                break
            }
            if !proc.isRunning && ready <= 0 {
                break
            }
        }

        if let outcome = QuotaPayloadParser.parseCodexConsumeResetCreditResult(consumeResult) {
            return .success(outcome)
        }

        let errMsg = rpcErrorMsg ?? "codex app-server 未返回重置卡兑换结果，请稍后重试。"
        return .failure(NSError(domain: "RetokenQuota", code: -1, userInfo: [NSLocalizedDescriptionKey: errMsg]))
    }

    /// Fast official pre-check via `claude auth status` JSON so logged-out / non-member installs never spawn an interactive PTY.
    static func checkClaudeAuthStatus(
        executablePath: String,
        homeDirectory: String
    ) -> (loggedIn: Bool, email: String?, planTier: String?)? {
        let env = OfficialCLILocator.enrichedEnvironment(forExecutablePath: executablePath, homeDirectory: homeDirectory)
        let output = runBlockingProcess(
            executablePath: executablePath,
            arguments: ["auth", "status"],
            environment: env,
            timeout: 4.0
        )
        let combined = output.stdout.isEmpty ? output.stderr : output.stdout
        guard let raw = String(data: combined, encoding: .utf8),
              let firstBrace = raw.firstIndex(of: "{"),
              let lastBrace = raw.lastIndex(of: "}"),
              firstBrace < lastBrace,
              let sliceData = String(raw[firstBrace...lastBrace]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: sliceData) as? [String: Any],
              let loggedIn = obj["loggedIn"] as? Bool else {
            return nil
        }
        let email = (obj["email"] as? String) ?? (obj["emailAddress"] as? String)
        let plan = QuotaPayloadParser.normalizePlanTier(
            (obj["subscriptionType"] as? String)
                ?? (obj["billingType"] as? String)
                ?? (obj["plan"] as? String)
        )
        return (loggedIn, email, plan)
    }

    /// 3. Claude Code Official CLI: runs official `claude` `/usage` inside a clean POSIX PTY (`openpty`).
    static func runClaudeUsagePTY(
        executablePath: String,
        homeDirectory: String,
        workingDirectory: String,
        now: Date
    ) -> Result<QuotaPayloadParser.ParsedQuotaPayload, Error> {
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        var winSize = winsize(ws_row: 40, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&masterFD, &slaveFD, nil, nil, &winSize) == 0 else {
            return .failure(NSError(domain: "RetokenQuota", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法创建本地 PTY 会话"]))
        }

        let masterHandle = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true)
        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = []
        proc.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        var env = OfficialCLILocator.enrichedEnvironment(forExecutablePath: executablePath, homeDirectory: homeDirectory)
        env["TERM"] = "xterm-256color"
        env["COLUMNS"] = "120"
        env["LINES"] = "40"
        env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        proc.environment = env
        proc.standardInput = slaveHandle
        proc.standardOutput = slaveHandle
        proc.standardError = slaveHandle

        do {
            try proc.run()
        } catch {
            return .failure(error)
        }

        // Parent closes slave side after child inherits it
        try? slaveHandle.close()

        defer {
            terminateProcessSafely(proc)
        }

        let oldFlags = fcntl(masterFD, F_GETFL)
        _ = fcntl(masterFD, F_SETFL, oldFlags | O_NONBLOCK)

        func sendKeys(_ str: String) {
            if let data = str.data(using: .utf8) {
                try? masterHandle.write(contentsOf: data)
            }
        }

        var collected = Data()
        var sentUsage = false
        var sentTrustConfirm = false
        let startTime = Date()
        let deadline = startTime.addingTimeInterval(12.0)
        var usageSentAt: Date? = nil
        var chunk = [UInt8](repeating: 0, count: 4096)

        while Date() < deadline {
            var pfd = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 120)
            if ready > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                let n = Darwin.read(masterFD, &chunk, chunk.count)
                if n > 0 {
                    collected.append(contentsOf: chunk[0..<n])
                } else if n == 0 {
                    break
                }
            }

            let text = QuotaPayloadParser.stripANSI(String(data: collected, encoding: .utf8) ?? "")
            let lower = text.lowercased()

            // Immediately detect first-run onboarding or login wizard so we never hang waiting 12s!
            if lower.contains("choose the text style")
                || lower.contains("select login method")
                || lower.contains("let's get started")
                || lower.contains("not logged in")
                || lower.contains("please login") {
                break
            }

            // Handle optional folder trust confirmation if encountered
            if !sentTrustConfirm && (lower.contains("trust this folder") || lower.contains("yes, proceed")) {
                sentTrustConfirm = true
                sendKeys("\r")
                continue
            }

            // Send `/usage` once CLI prompt initializes (or after 1.5s warm-up)
            if !sentUsage && (Date().timeIntervalSince(startTime) >= 1.5 || lower.contains("try \"") || text.contains("❯") || text.contains("> ")) {
                sentUsage = true
                usageSentAt = Date()
                sendKeys("/usage\r")
                continue
            }

            // Stop early as soon as usage bars & reset text finish rendering
            if sentUsage {
                let hasQuotaPercent = (lower.contains("% used") || lower.contains("% left"))
                    && (lower.contains("current session") || lower.contains("weekly") || lower.contains("current week"))
                if hasQuotaPercent, let sentAt = usageSentAt, Date().timeIntervalSince(sentAt) >= 1.2 {
                    sendKeys("\u{1B}")
                    Thread.sleep(forTimeInterval: 0.1)
                    sendKeys("/exit\r")
                    break
                }
                if lower.contains("failed to load usage") {
                    break
                }
            }

            if !proc.isRunning && ready <= 0 {
                break
            }
        }

        let finalText = String(data: collected, encoding: .utf8) ?? ""
        if let parsed = QuotaPayloadParser.parseClaudeUsageTerminalOutput(finalText, now: now) {
            return .success(parsed)
        }

        let stripped = QuotaPayloadParser.stripANSI(finalText)
        let lower = stripped.lowercased()
        if lower.contains("choose the text style")
            || lower.contains("select login method")
            || lower.contains("let's get started")
            || lower.contains("not logged in")
            || lower.contains("please login")
            || lower.contains("sign in") {
            return .failure(NSError(domain: "RetokenQuota", code: 401, userInfo: [NSLocalizedDescriptionKey: "已检测到官方 claude CLI，请先在终端运行 claude 完成登录。"]))
        }
        return .failure(NSError(domain: "RetokenQuota", code: -1, userInfo: [NSLocalizedDescriptionKey: "claude /usage 暂未返回剩余额度（也可接入官方 StatusLine 自动采集）"]))
    }

    static func runBlockingProcess(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval
    ) -> (exitCode: Int32, stdout: Data, stderr: Data, timedOut: Bool) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        proc.environment = environment
        proc.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return (-1, Data(), Data(error.localizedDescription.utf8), false)
        }

        final class LockedDataBox: @unchecked Sendable {
            private let lock = NSLock()
            private var storage = Data()
            func set(_ data: Data) {
                lock.lock()
                storage = data
                lock.unlock()
            }
            func get() -> Data {
                lock.lock()
                defer { lock.unlock() }
                return storage
            }
        }

        let outBox = LockedDataBox()
        let errBox = LockedDataBox()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            if let data = try? outPipe.fileHandleForReading.readToEnd() {
                outBox.set(data)
            }
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            if let data = try? errPipe.fileHandleForReading.readToEnd() {
                errBox.set(data)
            }
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }

        var didTimeout = false
        if proc.isRunning {
            didTimeout = true
            proc.terminate()
            let termDeadline = Date().addingTimeInterval(0.6)
            while proc.isRunning && Date() < termDeadline {
                Thread.sleep(forTimeInterval: 0.03)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
                let killDeadline = Date().addingTimeInterval(0.4)
                while proc.isRunning && Date() < killDeadline {
                    Thread.sleep(forTimeInterval: 0.03)
                }
            }
        }

        if group.wait(timeout: .now() + 0.6) == .timedOut {
            // Unblock utility reader threads if a grandchild inherited the pipe write FD
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            _ = group.wait(timeout: .now() + 0.2)
        }

        // CRITICAL: Never read `Process.terminationStatus` while `isRunning == true` (throws NSInvalidArgumentException / SIGABRT).
        let exitCode: Int32 = proc.isRunning ? -15 : proc.terminationStatus
        return (exitCode, outBox.get(), errBox.get(), didTimeout)
    }

    private static func summarizeCLIError(_ raw: String, fallback: String) -> String {
        let clean = QuotaPayloadParser.stripANSI(raw)
        let lines = clean.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let interesting = lines.first(where: {
            let l = $0.lowercased()
            return l.contains("error") || l.contains("login") || l.contains("auth") || l.contains("not found") || l.contains("expired")
        }) {
            return String(interesting.prefix(120))
        }
        return lines.first.map { String($0.prefix(120)) } ?? fallback
    }
}

// MARK: - Multi-Provider Account Quota Client (100% Official CLI Components + Local Fallbacks)

public actor AccountQuotaClient {
    private let cacheURL: URL
    private let historyURL: URL
    private let cyclesURL: URL
    private let homeDirectory: String
    private let appSupportRoot: URL
    private var lastCLIFetchAt: [AgentSource: Date] = [:]
    private var cachedSnapshots: [AgentSource: AccountQuotaSnapshot] = [:]
    private var historyStore: [String: [QuotaHistorySample]]? = nil
    private var cycleArchiveStore: [String: [QuotaCycleRecord]]? = nil

    public init(
        homeDirectory: String = NSHomeDirectory(),
        appSupportRoot: URL = StatusLineBridgeManager.appSupportRoot
    ) {
        self.homeDirectory = homeDirectory
        self.appSupportRoot = appSupportRoot
        let dir = appSupportRoot.appendingPathComponent("quotas", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheURL = dir.appendingPathComponent("quota-cache-v2.json")
        self.historyURL = dir.appendingPathComponent("quota-history-v1.json")
        self.cyclesURL = dir.appendingPathComponent("quota-cycles-v1.json")
    }

    public func loadCachedSnapshots() -> [AgentSource: AccountQuotaSnapshot] {
        if !cachedSnapshots.isEmpty { return cachedSnapshots }
        guard let data = try? Data(contentsOf: cacheURL) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([AccountQuotaSnapshot].self, from: data) else { return [:] }
        let map = Dictionary(uniqueKeysWithValues: list.map { ($0.source, $0) })
        cachedSnapshots = map
        return map
    }

    private func loadHistory() -> [String: [QuotaHistorySample]] {
        if let existing = historyStore { return existing }
        guard let data = try? Data(contentsOf: historyURL) else {
            historyStore = [:]
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = (try? decoder.decode([String: [QuotaHistorySample]].self, from: data)) ?? [:]
        historyStore = loaded
        return loaded
    }

    private func saveHistory(_ store: [String: [QuotaHistorySample]]) {
        historyStore = store
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(store) {
            try? data.write(to: historyURL, options: .atomic)
        }
    }

    public func clearHistory() {
        historyStore = [:]
        cycleArchiveStore = [:]
        try? FileManager.default.removeItem(at: historyURL)
        try? FileManager.default.removeItem(at: cyclesURL)
    }

    private func loadCycleArchive() -> [String: [QuotaCycleRecord]] {
        if let existing = cycleArchiveStore { return existing }
        guard let data = try? Data(contentsOf: cyclesURL) else {
            cycleArchiveStore = [:]
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = (try? decoder.decode([String: [QuotaCycleRecord]].self, from: data)) ?? [:]
        cycleArchiveStore = loaded
        return loaded
    }

    private func saveCycleArchive(_ store: [String: [QuotaCycleRecord]]) {
        cycleArchiveStore = store
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(store) {
            try? data.write(to: cyclesURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cyclesURL.path)
        }
    }

    private static func accountStorageKey(for source: AgentSource, accountLabel: String?) -> String {
        guard let label = accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !label.isEmpty else {
            return source.rawValue
        }
        return "\(source.rawValue)::\(label)"
    }

    private static func canConsumeLegacyUnscopedKey<T>(
        for source: AgentSource,
        scopedKey: String,
        in store: [String: [T]]
    ) -> Bool {
        guard scopedKey != source.rawValue, store[source.rawValue] != nil else { return false }
        let prefix = "\(source.rawValue)::"
        let otherScopedExists = store.keys.contains { $0.hasPrefix(prefix) && $0 != scopedKey }
        return !otherScopedExists
    }

    private static func mergeHistorySamples(
        _ primary: [QuotaHistorySample],
        with secondary: [QuotaHistorySample]
    ) -> [QuotaHistorySample] {
        struct SampleKey: Hashable {
            let windowId: String
            let epochSecond: Int
        }
        var byKey: [SampleKey: QuotaHistorySample] = [:]
        byKey.reserveCapacity(primary.count + secondary.count)
        func insert(_ sample: QuotaHistorySample) {
            let k = SampleKey(windowId: sample.windowId, epochSecond: Int(sample.timestamp.timeIntervalSince1970))
            if let existing = byKey[k] {
                let incomingRicher = (sample.observedCostUSD != nil || sample.observedTokens != nil)
                    && (existing.observedCostUSD == nil && existing.observedTokens == nil)
                let sameRichness = (sample.observedCostUSD != nil) == (existing.observedCostUSD != nil)
                if incomingRicher || (sameRichness && sample.timestamp >= existing.timestamp) {
                    byKey[k] = sample
                }
            } else {
                byKey[k] = sample
            }
        }
        for s in secondary { insert(s) }
        for s in primary { insert(s) }
        return byKey.values.sorted {
            if $0.timestamp != $1.timestamp { return $0.timestamp < $1.timestamp }
            return $0.windowId < $1.windowId
        }
    }

    private static func mergeCycleRecord(_ existing: QuotaCycleRecord, with incoming: QuotaCycleRecord) -> QuotaCycleRecord {
        let newer = incoming.lastObservedAt >= existing.lastObservedAt ? incoming : existing
        let peakUsed = max(existing.peakUsedPercent, incoming.peakUsedPercent)
        let bestTokens = max(existing.totalTokens, incoming.totalTokens)
        let bestCost = max(existing.costUSD, incoming.costUSD)
        let bestTurns = max(existing.turnCount, incoming.turnCount)
        let breakdownSource = incoming.totalTokens >= existing.totalTokens ? incoming : existing
        let isLocalOnly = existing.isLocalOnly && incoming.isLocalOnly
        let inferredCost: Double? = {
            if !isLocalOnly && peakUsed >= 8.0 && bestCost >= 0.05 {
                return bestCost / (peakUsed / 100.0)
            }
            return newer.inferredTotalCostUSD ?? existing.inferredTotalCostUSD
        }()
        let inferredTok: Int? = {
            if !isLocalOnly && peakUsed >= 8.0 && bestTokens >= 10_000 {
                return Int((Double(bestTokens) / (peakUsed / 100.0)).rounded())
            }
            return newer.inferredTotalTokens ?? existing.inferredTotalTokens
        }()
        return QuotaCycleRecord(
            id: existing.id,
            source: newer.source,
            windowId: newer.windowId,
            windowLabel: newer.windowLabel,
            windowMinutes: newer.windowMinutes,
            cycleStart: newer.cycleStart,
            resetsAt: newer.resetsAt,
            peakUsedPercent: peakUsed,
            lastUsedPercent: newer.lastUsedPercent,
            lastObservedAt: newer.lastObservedAt,
            totalTokens: bestTokens,
            inputTokens: breakdownSource.inputTokens,
            outputTokens: breakdownSource.outputTokens,
            cacheReadTokens: breakdownSource.cacheReadTokens,
            cacheWriteTokens: breakdownSource.cacheWriteTokens,
            costUSD: bestCost,
            turnCount: bestTurns,
            inferredTotalCostUSD: inferredCost,
            inferredTotalTokens: inferredTok,
            isLocalOnly: isLocalOnly
        )
    }

    private static func upsertCycleRecord(_ incoming: QuotaCycleRecord, into list: inout [QuotaCycleRecord]) {
        if let idx = list.firstIndex(where: {
            $0.windowId == incoming.windowId && abs($0.resetsAt.timeIntervalSince(incoming.resetsAt)) <= 15 * 60
        }) {
            list[idx] = mergeCycleRecord(list[idx], with: incoming)
        } else {
            list.append(incoming)
        }
    }

    private static func resolveScopedHistoryReadOnly(
        for source: AgentSource,
        accountLabel: String?,
        in store: [String: [QuotaHistorySample]]
    ) -> [QuotaHistorySample] {
        let scopedKey = accountStorageKey(for: source, accountLabel: accountLabel)
        let existing = store[scopedKey] ?? []
        if canConsumeLegacyUnscopedKey(for: source, scopedKey: scopedKey, in: store),
           let legacy = store[source.rawValue] {
            return mergeHistorySamples(existing, with: legacy)
        }
        return existing
    }

    private static func resolveScopedCyclesReadOnly(
        for source: AgentSource,
        accountLabel: String?,
        in store: [String: [QuotaCycleRecord]]
    ) -> [QuotaCycleRecord] {
        let scopedKey = accountStorageKey(for: source, accountLabel: accountLabel)
        var list = store[scopedKey] ?? []
        if canConsumeLegacyUnscopedKey(for: source, scopedKey: scopedKey, in: store),
           let legacy = store[source.rawValue] {
            for rec in legacy {
                upsertCycleRecord(rec, into: &list)
            }
        }
        return list
    }

    private static func inferFallbackWindow(
        for source: AgentSource,
        windowId: String,
        existingRecords: [QuotaCycleRecord]
    ) -> QuotaWindow {
        if let prev = existingRecords.first(where: { $0.windowId == windowId }) {
            return QuotaWindow(
                id: windowId,
                label: prev.windowLabel,
                usedPercent: 0,
                windowMinutes: prev.windowMinutes,
                resetsAt: nil,
                isModelPool: source == .antigravity || windowId.contains("sonnet") || windowId.contains("opus")
            )
        }
        let lower = windowId.lowercased()
        switch source {
        case .antigravity:
            if lower.contains("gemini") && (lower.contains("week") || lower.contains("7d")) {
                return QuotaWindow(id: windowId, label: "Gemini · 7 天", usedPercent: 0, windowMinutes: 10080, isModelPool: true)
            }
            if lower.contains("gemini") {
                return QuotaWindow(id: windowId, label: "Gemini · 5 小时", usedPercent: 0, windowMinutes: 300, isModelPool: true)
            }
            if lower.contains("3p") || lower.contains("claude") || lower.contains("gpt") {
                if lower.contains("week") || lower.contains("7d") {
                    return QuotaWindow(id: windowId, label: "Claude / GPT · 7 天", usedPercent: 0, windowMinutes: 10080, isModelPool: true)
                }
                return QuotaWindow(id: windowId, label: "Claude / GPT · 5 小时", usedPercent: 0, windowMinutes: 300, isModelPool: true)
            }
        case .claudeCode:
            if lower.contains("sonnet") {
                return QuotaWindow(id: windowId, label: "Sonnet 7天池", usedPercent: 0, windowMinutes: 10080, isModelPool: true)
            }
            if lower.contains("opus") {
                return QuotaWindow(id: windowId, label: "Opus 7天池", usedPercent: 0, windowMinutes: 10080, isModelPool: true)
            }
            if lower.contains("7d") || lower.contains("week") {
                return QuotaWindow(id: windowId, label: "7 天窗口", usedPercent: 0, windowMinutes: 10080, isModelPool: false)
            }
        case .codex:
            if lower.contains("secondary") || lower.contains("7d") || lower.contains("week") {
                return QuotaWindow(id: windowId, label: "7 天窗口", usedPercent: 0, windowMinutes: 10080, isModelPool: false)
            }
        }
        let mins: Int = (lower.contains("30d") || lower.contains("month")) ? 43200
            : ((lower.contains("week") || lower.contains("7d")) ? 10080 : 300)
        let label = mins >= 43200 ? "30 天窗口" : (mins >= 10080 ? "7 天窗口" : "5 小时窗口")
        return QuotaWindow(id: windowId, label: label, usedPercent: 0, windowMinutes: mins, isModelPool: false)
    }

    private static func isIdleZeroCycle(_ rec: QuotaCycleRecord) -> Bool {
        !rec.isLocalOnly && rec.peakUsedPercent < 0.05 && rec.totalTokens == 0 && rec.costUSD < 0.005 && rec.turnCount == 0
    }

    private static func cyclesOverlapSignificantly(_ a: QuotaCycleRecord, _ b: QuotaCycleRecord) -> Bool {
        let overlapStart = max(a.cycleStart, b.cycleStart)
        let overlapEnd = min(a.resetsAt, b.resetsAt)
        return overlapEnd.timeIntervalSince(overlapStart) > 60
    }

    static func recordCycleArchive(
        for source: AgentSource,
        accountLabel: String?,
        windows: [QuotaWindow],
        matchedUsages: [String: QuotaCycleUsage],
        providerHistory: [QuotaHistorySample] = [],
        sessions: [SessionSummary] = [],
        pricing: PricingCatalog = .defaultCatalog,
        observedAt: Date,
        in store: inout [String: [QuotaCycleRecord]]
    ) -> [String: [QuotaCycleRecord]] {
        let key = accountStorageKey(for: source, accountLabel: accountLabel)
        var list = store[key] ?? []
        if canConsumeLegacyUnscopedKey(for: source, scopedKey: key, in: store),
           let legacy = store.removeValue(forKey: source.rawValue) {
            for rec in legacy {
                upsertCycleRecord(rec, into: &list)
            }
        }

        let orderedSourceSessions: [SessionSummary] = sessions.isEmpty
            ? []
            : UsageAnalyticsEngine.orderedForDeduplication(sessions.filter { $0.source == source })

        // 1. Harvest any completed cycles present in history samples before history retention trims them
        var activeResetsByWindow: [String: Date] = [:]
        for win in windows where !win.isExpired(at: observedAt) {
            if let r = win.resetsAt, r > observedAt {
                activeResetsByWindow[win.id] = r
            }
        }

        struct CompletedGroup {
            let windowId: String
            var resetsAt: Date
            var samples: [QuotaHistorySample]
        }
        var completedGroups: [CompletedGroup] = []
        for sample in providerHistory {
            guard let sReset = sample.resetsAt, sReset <= observedAt.addingTimeInterval(60) else { continue }
            if let activeReset = activeResetsByWindow[sample.windowId],
               abs(activeReset.timeIntervalSince(sReset)) <= 15 * 60 {
                continue
            }
            if let idx = completedGroups.firstIndex(where: {
                $0.windowId == sample.windowId && abs($0.resetsAt.timeIntervalSince(sReset)) <= 15 * 60
            }) {
                completedGroups[idx].samples.append(sample)
                if sample.timestamp >= (completedGroups[idx].samples.map(\.timestamp).max() ?? .distantPast) {
                    completedGroups[idx].resetsAt = sReset
                }
            } else {
                completedGroups.append(CompletedGroup(windowId: sample.windowId, resetsAt: sReset, samples: [sample]))
            }
        }

        for group in completedGroups {
            let sorted = group.samples.sorted { $0.timestamp < $1.timestamp }
            guard let last = sorted.last else { continue }
            let peakUsed = sorted.map(\.usedPercent).max() ?? last.usedPercent
            let sampleTokens = sorted.compactMap(\.observedTokens).max() ?? 0
            let sampleCost = sorted.compactMap(\.observedCostUSD).max() ?? 0
            let sampleTurns = sorted.compactMap(\.observedTurnCount).max() ?? 0
            // Skip untouched idle 0% rolling-window placeholders (e.g. sliding `now + 5h` while inactive)
            guard peakUsed >= 0.05 || sampleTokens > 0 || sampleCost >= 0.005 || sampleTurns > 0 else { continue }

            let templateWin = windows.first(where: { $0.id == group.windowId })
                ?? inferFallbackWindow(for: source, windowId: group.windowId, existingRecords: list)
            let duration = QuotaForecastEngine.inferDurationSeconds(for: templateWin)
            let windowMinutes = templateWin.windowMinutes ?? max(1, Int((duration / 60.0).rounded()))
            let cycleStart = group.resetsAt.addingTimeInterval(-duration)

            let liveUsage: QuotaCycleUsage? = orderedSourceSessions.isEmpty ? nil : QuotaForecastEngine.computeCycleUsage(
                for: source,
                window: templateWin,
                cycleStart: cycleStart,
                cycleEnd: group.resetsAt,
                orderedSourceSessions: orderedSourceSessions,
                pricing: pricing,
                now: observedAt
            )
            let bestTokens = max(liveUsage?.totalTokens ?? 0, sampleTokens)
            let bestCost = max(liveUsage?.costUSD ?? 0, sampleCost)
            let bestTurns = max(liveUsage?.turnCount ?? 0, sampleTurns)
            let inferredCost: Double? = (peakUsed >= 8.0 && bestCost >= 0.05) ? (bestCost / (peakUsed / 100.0)) : nil
            let inferredTok: Int? = (peakUsed >= 8.0 && bestTokens >= 10_000) ? Int((Double(bestTokens) / (peakUsed / 100.0)).rounded()) : nil

            let harvested = QuotaCycleRecord(
                source: source,
                windowId: group.windowId,
                windowLabel: templateWin.label,
                windowMinutes: windowMinutes,
                cycleStart: cycleStart,
                resetsAt: group.resetsAt,
                peakUsedPercent: peakUsed,
                lastUsedPercent: last.usedPercent,
                lastObservedAt: last.timestamp,
                totalTokens: bestTokens,
                inputTokens: liveUsage?.inputTokens ?? 0,
                outputTokens: liveUsage?.outputTokens ?? 0,
                cacheReadTokens: liveUsage?.cacheReadTokens ?? 0,
                cacheWriteTokens: liveUsage?.cacheWriteTokens ?? 0,
                costUSD: bestCost,
                turnCount: bestTurns,
                inferredTotalCostUSD: inferredCost,
                inferredTotalTokens: inferredTok,
                isLocalOnly: false
            )
            upsertCycleRecord(harvested, into: &list)
        }

        // 2. Record currently active windows (skip creating brand-new empty 0% records for idle rolling windows)
        for win in windows {
            guard !win.isExpired(at: observedAt) else { continue }
            guard let resetsAt = win.resetsAt, resetsAt > observedAt else { continue }
            let bounds = QuotaForecastEngine.computeCycleBounds(for: win, now: observedAt)
            let windowMinutes = win.windowMinutes ?? max(1, Int((bounds.duration / 60.0).rounded()))
            let usage = matchedUsages[win.id]

            if let idx = list.firstIndex(where: {
                $0.windowId == win.id && abs($0.resetsAt.timeIntervalSince(resetsAt)) <= 15 * 60
            }) {
                let existing = list[idx]
                let peakUsed = max(existing.peakUsedPercent, win.usedPercent)
                let bestTokens = max(existing.totalTokens, usage?.totalTokens ?? 0)
                let bestCost = max(existing.costUSD, usage?.costUSD ?? 0)
                let bestTurns = max(existing.turnCount, usage?.turnCount ?? 0)
                let useLiveBreakdown = (usage?.totalTokens ?? 0) >= existing.totalTokens
                let inferredCost: Double? = (peakUsed >= 8.0 && bestCost >= 0.05)
                    ? (bestCost / (peakUsed / 100.0))
                    : existing.inferredTotalCostUSD
                let inferredTok: Int? = (peakUsed >= 8.0 && bestTokens >= 10_000)
                    ? Int((Double(bestTokens) / (peakUsed / 100.0)).rounded())
                    : existing.inferredTotalTokens

                list[idx] = QuotaCycleRecord(
                    id: existing.id,
                    source: source,
                    windowId: win.id,
                    windowLabel: win.label,
                    windowMinutes: windowMinutes,
                    cycleStart: bounds.start,
                    resetsAt: resetsAt,
                    peakUsedPercent: peakUsed,
                    lastUsedPercent: win.usedPercent,
                    lastObservedAt: observedAt,
                    totalTokens: bestTokens,
                    inputTokens: useLiveBreakdown ? (usage?.inputTokens ?? existing.inputTokens) : existing.inputTokens,
                    outputTokens: useLiveBreakdown ? (usage?.outputTokens ?? existing.outputTokens) : existing.outputTokens,
                    cacheReadTokens: useLiveBreakdown ? (usage?.cacheReadTokens ?? existing.cacheReadTokens) : existing.cacheReadTokens,
                    cacheWriteTokens: useLiveBreakdown ? (usage?.cacheWriteTokens ?? existing.cacheWriteTokens) : existing.cacheWriteTokens,
                    costUSD: bestCost,
                    turnCount: bestTurns,
                    inferredTotalCostUSD: inferredCost,
                    inferredTotalTokens: inferredTok,
                    isLocalOnly: false
                )
            } else {
                let used = win.usedPercent
                let tok = usage?.totalTokens ?? 0
                let cost = usage?.costUSD ?? 0
                let turns = usage?.turnCount ?? 0
                guard used >= 0.05 || tok > 0 || cost >= 0.005 || turns > 0 else { continue }
                let inferredCost: Double? = (used >= 8.0 && cost >= 0.05) ? (cost / (used / 100.0)) : nil
                let inferredTok: Int? = (used >= 8.0 && tok >= 10_000) ? Int((Double(tok) / (used / 100.0)).rounded()) : nil
                list.append(
                    QuotaCycleRecord(
                        source: source,
                        windowId: win.id,
                        windowLabel: win.label,
                        windowMinutes: windowMinutes,
                        cycleStart: bounds.start,
                        resetsAt: resetsAt,
                        peakUsedPercent: used,
                        lastUsedPercent: used,
                        lastObservedAt: observedAt,
                        totalTokens: tok,
                        inputTokens: usage?.inputTokens ?? 0,
                        outputTokens: usage?.outputTokens ?? 0,
                        cacheReadTokens: usage?.cacheReadTokens ?? 0,
                        cacheWriteTokens: usage?.cacheWriteTokens ?? 0,
                        costUSD: cost,
                        turnCount: turns,
                        inferredTotalCostUSD: inferredCost,
                        inferredTotalTokens: inferredTok,
                        isLocalOnly: false
                    )
                )
            }
        }

        // 3. Finalize local usage on completed cycles (catching turns right before reset) & prune 0% ghost cycles
        list = list.filter { !isIdleZeroCycle($0) }
        if !orderedSourceSessions.isEmpty {
            for idx in list.indices {
                let rec = list[idx]
                guard rec.resetsAt <= observedAt, !rec.isLocalOnly, rec.peakUsedPercent >= 0.05 else { continue }
                let templateWin = windows.first(where: { $0.id == rec.windowId })
                    ?? inferFallbackWindow(for: source, windowId: rec.windowId, existingRecords: list)
                let live = QuotaForecastEngine.computeCycleUsage(
                    for: source,
                    window: templateWin,
                    cycleStart: rec.cycleStart,
                    cycleEnd: rec.resetsAt,
                    orderedSourceSessions: orderedSourceSessions,
                    pricing: pricing,
                    now: observedAt
                )
                let bestTokens = max(rec.totalTokens, live.totalTokens)
                let bestCost = max(rec.costUSD, live.costUSD)
                let bestTurns = max(rec.turnCount, live.turnCount)
                if bestTokens > rec.totalTokens || bestCost > rec.costUSD + 0.001 || bestTurns > rec.turnCount {
                    let useLiveBreakdown = live.totalTokens >= rec.totalTokens
                    let inferredCost: Double? = (rec.peakUsedPercent >= 8.0 && bestCost >= 0.05)
                        ? (bestCost / (rec.peakUsedPercent / 100.0))
                        : rec.inferredTotalCostUSD
                    let inferredTok: Int? = (rec.peakUsedPercent >= 8.0 && bestTokens >= 10_000)
                        ? Int((Double(bestTokens) / (rec.peakUsedPercent / 100.0)).rounded())
                        : rec.inferredTotalTokens
                    list[idx] = QuotaCycleRecord(
                        id: rec.id,
                        source: rec.source,
                        windowId: rec.windowId,
                        windowLabel: rec.windowLabel,
                        windowMinutes: rec.windowMinutes,
                        cycleStart: rec.cycleStart,
                        resetsAt: rec.resetsAt,
                        peakUsedPercent: rec.peakUsedPercent,
                        lastUsedPercent: rec.lastUsedPercent,
                        lastObservedAt: rec.lastObservedAt,
                        totalTokens: bestTokens,
                        inputTokens: useLiveBreakdown ? live.inputTokens : rec.inputTokens,
                        outputTokens: useLiveBreakdown ? live.outputTokens : rec.outputTokens,
                        cacheReadTokens: useLiveBreakdown ? live.cacheReadTokens : rec.cacheReadTokens,
                        cacheWriteTokens: useLiveBreakdown ? live.cacheWriteTokens : rec.cacheWriteTokens,
                        costUSD: bestCost,
                        turnCount: bestTurns,
                        inferredTotalCostUSD: inferredCost,
                        inferredTotalTokens: inferredTok,
                        isLocalOnly: false
                    )
                }
            }
        }

        // Group per windowId, remove any residual <0.05% record overlapping a real cycle, and keep up to 16 newest cycles per window
        var grouped: [String: [QuotaCycleRecord]] = [:]
        for rec in list {
            grouped[rec.windowId, default: []].append(rec)
        }
        var trimmedAll: [QuotaCycleRecord] = []
        for (winId, recs) in grouped {
            let realRecs = recs.filter { $0.peakUsedPercent >= 0.05 }
            let cleaned = recs.filter { rec in
                if rec.peakUsedPercent >= 0.05 { return true }
                return !realRecs.contains { cyclesOverlapSignificantly(rec, $0) }
            }
            let newest = Array(cleaned.sorted { $0.resetsAt > $1.resetsAt }.prefix(16))
            grouped[winId] = newest
            trimmedAll.append(contentsOf: newest)
        }
        store[key] = trimmedAll
        return grouped
    }

    /// Compacts one window's history to `maxCount` while preserving full-resolution recent tail AND
    /// pinning cycle start/peak/end + earliest local-cost anchor in the older prefix.
    private static func compactSingleWindowHistory(
        _ sortedSamples: [QuotaHistorySample],
        maxCount: Int = 240,
        recentTailCount: Int = 120
    ) -> [QuotaHistorySample] {
        guard sortedSamples.count > maxCount else { return sortedSamples }
        let keepTail = min(recentTailCount, maxCount / 2)
        let splitIdx = sortedSamples.count - keepTail
        let older = Array(sortedSamples[..<splitIdx])
        let recent = Array(sortedSamples[splitIdx...])
        let olderBudget = maxCount - keepTail
        guard olderBudget > 0, !older.isEmpty else { return recent }
        if older.count <= olderBudget {
            return older + recent
        }

        // Pin earliest sample + cycle boundary/peak/cost-anchor indices across each reset cycle in `older`
        var pinned = Set<Int>([0, older.count - 1])
        var runStart = 0
        func pinRun(_ start: Int, _ end: Int) {
            guard start <= end else { return }
            pinned.insert(start)
            pinned.insert(end)
            var peakIdx = start
            var firstCostIdx: Int? = nil
            for i in start...end {
                if older[i].usedPercent > older[peakIdx].usedPercent {
                    peakIdx = i
                }
                if firstCostIdx == nil && older[i].observedCostUSD != nil {
                    firstCostIdx = i
                }
            }
            pinned.insert(peakIdx)
            if let cIdx = firstCostIdx {
                pinned.insert(cIdx)
            }
        }

        for i in 1..<older.count {
            let prevReset = older[i - 1].resetsAt
            let curReset = older[i].resetsAt
            let sameCycle: Bool = {
                switch (prevReset, curReset) {
                case (.some(let a), .some(let b)):
                    return abs(a.timeIntervalSince(b)) <= 15 * 60
                case (.none, .none):
                    return true
                default:
                    return false
                }
            }()
            if !sameCycle {
                pinRun(runStart, i - 1)
                runStart = i
            }
        }
        pinRun(runStart, older.count - 1)

        var selectedIndices: [Int]
        if pinned.count >= olderBudget {
            selectedIndices = Array(pinned.sorted().suffix(olderBudget))
        } else {
            let remainingSlots = olderBudget - pinned.count
            let unpinned = (0..<older.count).filter { !pinned.contains($0) }
            if unpinned.count <= remainingSlots {
                selectedIndices = (0..<older.count).map { $0 }
            } else {
                var picked = pinned
                let tMin = older.first!.timestamp.timeIntervalSince1970
                let tMax = older.last!.timestamp.timeIntervalSince1970
                let span = tMax - tMin
                if span > 60 {
                    // Time-stratified selection so the full multi-day trajectory stays visually even
                    var cursor = 0
                    for slot in 0..<remainingSlots {
                        let targetT = tMin + span * (Double(slot + 1) / Double(remainingSlots + 1))
                        while cursor + 1 < unpinned.count && older[unpinned[cursor]].timestamp.timeIntervalSince1970 < targetT {
                            cursor += 1
                        }
                        var best = unpinned[cursor]
                        if cursor > 0 {
                            let prevCand = unpinned[cursor - 1]
                            if !picked.contains(prevCand) {
                                let dCur = abs(older[best].timestamp.timeIntervalSince1970 - targetT)
                                let dPrev = abs(older[prevCand].timestamp.timeIntervalSince1970 - targetT)
                                if dPrev < dCur { best = prevCand }
                            }
                        }
                        picked.insert(best)
                    }
                }
                // Top up if any target timestamps collided on the same index
                if picked.count < olderBudget {
                    let strideStep = max(1.0, Double(unpinned.count) / Double(olderBudget - picked.count + 1))
                    var pos = 0.0
                    while picked.count < olderBudget && Int(pos) < unpinned.count {
                        picked.insert(unpinned[Int(pos)])
                        pos += strideStep
                    }
                }
                selectedIndices = picked.sorted()
            }
        }

        return selectedIndices.map { older[$0] } + recent
    }

    static func recordHistorySamples(
        for source: AgentSource,
        accountLabel: String?,
        windows: [QuotaWindow],
        matchedUsages: [String: QuotaCycleUsage],
        observedAt: Date,
        in store: inout [String: [QuotaHistorySample]]
    ) -> (unpruned: [QuotaHistorySample], retained: [QuotaHistorySample]) {
        let key = accountStorageKey(for: source, accountLabel: accountLabel)
        var list = store[key] ?? []
        if canConsumeLegacyUnscopedKey(for: source, scopedKey: key, in: store),
           let legacy = store.removeValue(forKey: source.rawValue) {
            list = mergeHistorySamples(list, with: legacy)
        } else {
            list = mergeHistorySamples(list, with: [])
        }

        let windowsById = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })

        for win in windows {
            let lastSame = list.last { $0.windowId == win.id }
            let usage = matchedUsages[win.id]
            let duration = QuotaForecastEngine.inferDurationSeconds(for: win)
            let isMultiDay = duration >= 36 * 3600
            let heartbeatInterval: TimeInterval = isMultiDay ? 3600 : 1200

            let shouldAppend: Bool
            if let last = lastSame {
                let dt = observedAt.timeIntervalSince(last.timestamp)
                let deltaUsed = abs(win.usedPercent - last.usedPercent)
                let resetChanged: Bool = {
                    switch (win.resetsAt, last.resetsAt) {
                    case (.some(let a), .some(let b)):
                        return abs(a.timeIntervalSince(b)) > 15 * 60
                    case (.none, .none):
                        return false
                    default:
                        return true
                    }
                }()
                if dt < 0 {
                    shouldAppend = false
                } else if resetChanged {
                    shouldAppend = dt >= 1 || deltaUsed >= 0.05
                } else if deltaUsed >= 0.5 {
                    shouldAppend = dt >= 30
                } else if deltaUsed >= 0.05 {
                    shouldAppend = dt >= 180
                } else {
                    shouldAppend = dt >= heartbeatInterval
                }
            } else {
                shouldAppend = true
            }

            if shouldAppend {
                list.append(
                    QuotaHistorySample(
                        timestamp: observedAt,
                        windowId: win.id,
                        usedPercent: win.usedPercent,
                        resetsAt: win.resetsAt,
                        observedTokens: usage?.totalTokens,
                        observedCostUSD: usage?.costUSD,
                        observedTurnCount: usage?.turnCount
                    )
                )
            }
        }

        let unpruned = mergeHistorySamples(list, with: [])

        // Bound history independently per windowId so idle/fast windows never evict 7d/30d cycles
        var byWindow: [String: [QuotaHistorySample]] = [:]
        for sample in unpruned {
            byWindow[sample.windowId, default: []].append(sample)
        }
        var retained: [QuotaHistorySample] = []
        retained.reserveCapacity(min(unpruned.count, byWindow.count * 240))
        for (winId, samples) in byWindow {
            let duration: TimeInterval = {
                if let win = windowsById[winId] {
                    return QuotaForecastEngine.inferDurationSeconds(for: win)
                }
                let lower = winId.lowercased()
                if lower.contains("30") || lower.contains("month") { return 30 * 86400 }
                if lower.contains("week") || lower.contains("7d") { return 7 * 86400 }
                return 5 * 3600
            }()
            let retentionSeconds: TimeInterval = duration >= 36 * 3600
                ? max(21 * 86400, duration * 1.5)
                : 14 * 86400
            let cutoff = observedAt.addingTimeInterval(-retentionSeconds)
            let fresh = samples.filter { $0.timestamp >= cutoff }
            let compacted = compactSingleWindowHistory(fresh, maxCount: 240, recentTailCount: 120)
            retained.append(contentsOf: compacted)
        }
        retained.sort {
            if $0.timestamp != $1.timestamp { return $0.timestamp < $1.timestamp }
            return $0.windowId < $1.windowId
        }
        store[key] = retained
        return (unpruned: unpruned, retained: retained)
    }

    private func saveCachedSnapshots(_ snapshots: [AgentSource: AccountQuotaSnapshot]) {
        cachedSnapshots = snapshots
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(Array(snapshots.values)) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    /// Detects and refreshes remaining quotas across all 3 tools using their official CLI components.
    /// Streams each provider's updated snapshot via `onProviderUpdated` as soon as it completes so fast CLIs (Codex ~1s) never wait on slower ones.
    public func fetchAll(
        sessions: [SessionSummary],
        sourceConfigs: [SourceConfiguration],
        pricing: PricingCatalog,
        allowCLIProbe: Bool,
        force: Bool,
        targetSource: AgentSource? = nil,
        targetSources: [AgentSource]? = nil,
        onProviderUpdated: (@Sendable (AgentSource, AccountQuotaSnapshot) async -> Void)? = nil
    ) async -> [AgentSource: AccountQuotaSnapshot] {
        let now = Date()
        let initialCached = loadCachedSnapshots()
        let sourcesToCheck = targetSources ?? targetSource.map { [$0] } ?? AgentSource.allCases

        let home = self.homeDirectory
        let support = self.appSupportRoot

        // Run provider checks concurrently and emit each snapshot immediately as soon as it returns!
        await withTaskGroup(of: (AgentSource, AccountQuotaSnapshot).self) { group in
            for src in sourcesToCheck {
                let rolling = computeRollingConsumption(for: src, sessions: sessions, pricing: pricing, now: now)
                let prevSnap = initialCached[src]
                let lastProbe = lastCLIFetchAt[src] ?? .distantPast
                let canProbeCLI = allowCLIProbe && (force || now.timeIntervalSince(lastProbe) >= 120)

                group.addTask {
                    let snap: AccountQuotaSnapshot
                    switch src {
                    case .antigravity:
                        snap = await Self.detectAntigravityQuota(
                            homeDirectory: home,
                            appSupportRoot: support,
                            rolling: rolling,
                            prevSnapshot: prevSnap,
                            canProbeCLI: canProbeCLI,
                            force: force,
                            now: now
                        )
                    case .codex:
                        snap = Self.detectCodexQuota(
                            homeDirectory: home,
                            rolling: rolling,
                            configs: sourceConfigs,
                            prevSnapshot: prevSnap,
                            canProbeCLI: canProbeCLI,
                            now: now
                        )
                    case .claudeCode:
                        snap = Self.detectClaudeQuota(
                            homeDirectory: home,
                            appSupportRoot: support,
                            rolling: rolling,
                            prevSnapshot: prevSnap,
                            canProbeCLI: canProbeCLI,
                            force: force,
                            now: now
                        )
                    }
                    return (src, snap)
                }
            }

            for await (src, snap) in group {
                let finishedAt = Date()
                if snap.dataSource == .officialCLI || (allowCLIProbe && (force || finishedAt.timeIntervalSince(lastCLIFetchAt[src] ?? .distantPast) >= 120)) {
                    lastCLIFetchAt[src] = finishedAt
                }

                // Anchor matched local token attribution to the snapshot's observation timestamp so stale fallback
                // snapshots never attribute tokens from a subsequent cycle into an already-expired window.
                let matchedUsages = QuotaForecastEngine.computeWindowCycleUsages(
                    for: src,
                    windows: snap.windows,
                    sessions: sessions,
                    pricing: pricing,
                    now: snap.lastUpdatedAt
                )
                let matchedTokens = Dictionary(
                    uniqueKeysWithValues: matchedUsages.compactMap { id, usage in
                        usage.totalTokens > 0 ? (id, usage.totalTokens) : nil
                    }
                )

                // Reload & mutate actor-owned state per provider AFTER awaiting so concurrent fetchAll calls
                // for different providers never clobber each other's cachedSnapshots, history, or cycleArchive.
                var liveHistory = loadHistory()
                var liveCycleArchive = loadCycleArchive()
                let providerHistory: [QuotaHistorySample]
                let providerCyclesByWindow: [String: [QuotaCycleRecord]]
                if snap.dataSource.isAuthoritative && !snap.windows.isEmpty {
                    let historyUpdate = Self.recordHistorySamples(
                        for: src,
                        accountLabel: snap.accountLabel,
                        windows: snap.windows,
                        matchedUsages: matchedUsages,
                        observedAt: snap.lastUpdatedAt,
                        in: &liveHistory
                    )
                    providerHistory = historyUpdate.retained
                    saveHistory(liveHistory)

                    providerCyclesByWindow = Self.recordCycleArchive(
                        for: src,
                        accountLabel: snap.accountLabel,
                        windows: snap.windows,
                        matchedUsages: matchedUsages,
                        providerHistory: historyUpdate.unpruned,
                        sessions: sessions,
                        pricing: pricing,
                        observedAt: snap.lastUpdatedAt,
                        in: &liveCycleArchive
                    )
                    saveCycleArchive(liveCycleArchive)
                } else {
                    providerHistory = Self.resolveScopedHistoryReadOnly(for: src, accountLabel: snap.accountLabel, in: liveHistory)
                    var grouped: [String: [QuotaCycleRecord]] = [:]
                    for rec in Self.resolveScopedCyclesReadOnly(for: src, accountLabel: snap.accountLabel, in: liveCycleArchive) {
                        grouped[rec.windowId, default: []].append(rec)
                    }
                    providerCyclesByWindow = grouped
                }

                let enriched = snap.withForecastContext(
                    historySamples: providerHistory,
                    matchedWindowTokens: matchedTokens,
                    matchedWindowUsages: matchedUsages,
                    archivedCycles: providerCyclesByWindow
                )
                var liveResults = loadCachedSnapshots()
                liveResults[src] = enriched
                saveCachedSnapshots(liveResults)
                await onProviderUpdated?(src, enriched)
            }
        }

        return loadCachedSnapshots()
    }

    /// Consumes a Codex rate-limit reset card via official `codex app-server` JSON-RPC (`account/rateLimitResetCredit/consume`).
    public func consumeCodexResetCredit(creditId: String?) async throws -> ResetCreditConsumeOutcome {
        let home = homeDirectory
        guard let cliPath = OfficialCLILocator.locate(for: .codex, homeDirectory: home) else {
            throw NSError(
                domain: "RetokenQuota",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "未检测到官方 codex CLI，无法兑换重置卡。"]
            )
        }
        let idempotencyKey = UUID().uuidString
        let result = await Task.detached(priority: .userInitiated) {
            OfficialCLIRunners.consumeCodexResetCredit(
                executablePath: cliPath,
                homeDirectory: home,
                creditId: creditId,
                idempotencyKey: idempotencyKey
            )
        }.value
        switch result {
        case .success(let outcome):
            return outcome
        case .failure(let error):
            throw error
        }
    }

    // MARK: Rolling 5h / 7d Local Consumption

    private struct RollingStats: Sendable {
        let tokens5h: Int
        let cost5hUSD: Double
        let tokens7d: Int
        let cost7dUSD: Double
    }

    private func computeRollingConsumption(
        for source: AgentSource,
        sessions: [SessionSummary],
        pricing: PricingCatalog,
        now: Date
    ) -> RollingStats {
        let cutoff5h = now.addingTimeInterval(-5 * 3600)
        let cutoff7d = now.addingTimeInterval(-7 * 86400)
        var tok5h = 0
        var cost5h = 0.0
        var tok7d = 0
        var cost7d = 0.0

        var rateCache: [String: ModelRate] = [:]
        var seenResponseKeys = Set<UsageAnalyticsEngine.ResponseDedupKey>()
        let ordered = UsageAnalyticsEngine.orderedForDeduplication(sessions.filter { $0.source == source })
        for session in ordered {
            guard session.updatedAt >= cutoff7d else { continue }
            for ev in session.usageEvents where ev.timestamp >= cutoff7d {
                if let rid = ev.responseId, !rid.isEmpty {
                    if !seenResponseKeys.insert(.init(source: ev.source, responseId: rid)).inserted {
                        continue
                    }
                }
                let rate: ModelRate
                if let cached = rateCache[ev.model] {
                    rate = cached
                } else {
                    rate = pricing.rate(for: ev.model)
                    rateCache[ev.model] = rate
                }
                let c = rate.costUSD(for: ev.usage)
                tok7d += ev.usage.totalTokens
                cost7d += c
                if ev.timestamp >= cutoff5h {
                    tok5h += ev.usage.totalTokens
                    cost5h += c
                }
            }
        }
        return RollingStats(tokens5h: tok5h, cost5hUSD: cost5h, tokens7d: tok7d, cost7dUSD: cost7d)
    }

    // MARK: 1. Antigravity (`agy` Keychain Direct Fast Path -> `agy usage --json` -> Official `agy` StatusLine)

    private static func detectAntigravityQuota(
        homeDirectory: String,
        appSupportRoot: URL,
        rolling: RollingStats,
        prevSnapshot: AccountQuotaSnapshot?,
        canProbeCLI: Bool,
        force: Bool,
        now: Date
    ) async -> AccountQuotaSnapshot {
        let cliPath = OfficialCLILocator.locate(for: .antigravity, homeDirectory: homeDirectory)
        let hasDesktopApp = OfficialCLILocator.isDesktopAppInstalled(for: .antigravity)
        let bridgeInstalled = StatusLineBridgeManager.isInstalled(
            for: .antigravity,
            homeDirectory: homeDirectory,
            appSupport: appSupportRoot
        )

        var email: String? = prevSnapshot?.accountLabel
        var planTier: String? = prevSnapshot?.planTier
        let accountsURL = URL(fileURLWithPath: homeDirectory).appendingPathComponent(".gemini/google_accounts.json")
        if let data = try? Data(contentsOf: accountsURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let active = root["active"] as? String, !active.isEmpty {
            if let prevEmail = prevSnapshot?.accountLabel,
               prevEmail.caseInsensitiveCompare(active) != .orderedSame {
                planTier = nil
            }
            email = active
        }
        var prevMatchesCurrentAgy: Bool = {
            guard let prevEmail = prevSnapshot?.accountLabel, let curEmail = email else { return true }
            return prevEmail.caseInsensitiveCompare(curEmail) == .orderedSame
        }()

        // Priority 0 (Fast Path ~200-400ms): Direct quota API using `agy`'s existing valid Keychain access token (read-only).
        if canProbeCLI {
            if let directParsed = await OfficialCLIRunners.runAgyDirectQuota(
                executablePath: cliPath,
                homeDirectory: homeDirectory,
                now: now
            ) {
                let resolvedPlanTier: String? = {
                    if let directTier = directParsed.planTier { return directTier }
                    if let parsedEmail = directParsed.accountLabel,
                       let prevEmail = prevSnapshot?.accountLabel,
                       parsedEmail.caseInsensitiveCompare(prevEmail) != .orderedSame {
                        return nil
                    }
                    return planTier
                }()
                return AccountQuotaSnapshot(
                    source: .antigravity,
                    accountLabel: directParsed.accountLabel ?? email,
                    planTier: resolvedPlanTier,
                    dataSource: .officialCLI,
                    sourceComponentLabel: "agy 直连",
                    detectedCLIPath: cliPath,
                    desktopAppInstalled: hasDesktopApp,
                    windows: directParsed.windows,
                    credits: directParsed.credits,
                    rolling5hTokens: rolling.tokens5h,
                    rolling5hCostUSD: rolling.cost5hUSD,
                    rolling7dTokens: rolling.tokens7d,
                    rolling7dCostUSD: rolling.cost7dUSD,
                    lastUpdatedAt: Date(),
                    statusMessage: nil,
                    supportsStatusLineBridge: true,
                    statusLineBridgeInstalled: bridgeInstalled
                )
            }
        }

        // Fast official pre-check (<100ms): `agy login --status` resolves the exact logged-in Google account email!
        var agySignedIn: Bool? = nil
        if let cliPath, (canProbeCLI || email == nil || email?.isEmpty == true) {
            if let authStatus = OfficialCLIRunners.checkAgyLoginStatus(executablePath: cliPath, homeDirectory: homeDirectory) {
                agySignedIn = authStatus.loggedIn
                if let authEmail = authStatus.email, !authEmail.isEmpty {
                    if let prevEmail = prevSnapshot?.accountLabel,
                       prevEmail.caseInsensitiveCompare(authEmail) != .orderedSame {
                        planTier = nil
                        prevMatchesCurrentAgy = false
                    }
                    email = authEmail
                }
            }
        }

        // Priority 1 (Safe Fallback): Official `agy usage --json` CLI (also refreshes expired Keychain tokens cleanly)
        var cliErrorHint: String? = nil
        if let cliPath, canProbeCLI {
            if agySignedIn == false {
                cliErrorHint = "已检测到官方 agy CLI，请先在终端运行 agy login 登录账号。"
            } else {
                switch OfficialCLIRunners.runAgyUsage(executablePath: cliPath, homeDirectory: homeDirectory, now: now) {
                case .success(let parsed):
                    let resolvedPlanTier: String? = {
                        if let parsedTier = parsed.planTier { return parsedTier }
                        if let parsedEmail = parsed.accountLabel,
                           let prevEmail = prevSnapshot?.accountLabel,
                           parsedEmail.caseInsensitiveCompare(prevEmail) != .orderedSame {
                            return nil
                        }
                        return planTier
                    }()
                    return AccountQuotaSnapshot(
                        source: .antigravity,
                        accountLabel: parsed.accountLabel ?? email,
                        planTier: resolvedPlanTier,
                        dataSource: .officialCLI,
                        sourceComponentLabel: "agy CLI",
                        detectedCLIPath: cliPath,
                        desktopAppInstalled: hasDesktopApp,
                        windows: parsed.windows,
                        credits: parsed.credits,
                        rolling5hTokens: rolling.tokens5h,
                        rolling5hCostUSD: rolling.cost5hUSD,
                        rolling7dTokens: rolling.tokens7d,
                        rolling7dCostUSD: rolling.cost7dUSD,
                        lastUpdatedAt: Date(),
                        statusMessage: nil,
                        supportsStatusLineBridge: true,
                        statusLineBridgeInstalled: bridgeInstalled
                    )
                case .failure(let err):
                    cliErrorHint = err.localizedDescription
                }
            }
        } else if let prev = prevSnapshot, prev.dataSource == .officialCLI, !prev.windows.isEmpty, !force, prevMatchesCurrentAgy {
            return AccountQuotaSnapshot(
                source: .antigravity,
                accountLabel: email ?? prev.accountLabel,
                planTier: prev.planTier ?? planTier,
                dataSource: .officialCLI,
                sourceComponentLabel: prev.sourceComponentLabel ?? "agy CLI",
                detectedCLIPath: cliPath ?? prev.detectedCLIPath,
                desktopAppInstalled: hasDesktopApp,
                windows: prev.windows,
                credits: prev.credits,
                rolling5hTokens: rolling.tokens5h,
                rolling5hCostUSD: rolling.cost5hUSD,
                rolling7dTokens: rolling.tokens7d,
                rolling7dCostUSD: rolling.cost7dUSD,
                lastUpdatedAt: prev.lastUpdatedAt,
                statusMessage: nil,
                supportsStatusLineBridge: true,
                statusLineBridgeInstalled: bridgeInstalled
            )
        }

        // If `agy usage --json` timed out temporarily, preserve previous authoritative quota data ONLY if same account!
        if let prev = prevSnapshot, prev.dataSource == .officialCLI, !prev.windows.isEmpty, agySignedIn != false, prevMatchesCurrentAgy {
            return AccountQuotaSnapshot(
                source: .antigravity,
                accountLabel: email ?? prev.accountLabel,
                planTier: prev.planTier ?? planTier,
                dataSource: .officialCLI,
                sourceComponentLabel: prev.sourceComponentLabel ?? "agy CLI",
                detectedCLIPath: cliPath ?? prev.detectedCLIPath,
                desktopAppInstalled: hasDesktopApp,
                windows: prev.windows,
                credits: prev.credits,
                rolling5hTokens: rolling.tokens5h,
                rolling5hCostUSD: rolling.cost5hUSD,
                rolling7dTokens: rolling.tokens7d,
                rolling7dCostUSD: rolling.cost7dUSD,
                lastUpdatedAt: prev.lastUpdatedAt,
                statusMessage: cliErrorHint,
                supportsStatusLineBridge: true,
                statusLineBridgeInstalled: bridgeInstalled
            )
        }

        // Priority 2: Official `agy` statusLine snapshot (Toki own, legacy Retoken, or CodexBar interop)
        let candidateSnapshots = [
            StatusLineBridgeManager.snapshotFileURL(for: .antigravity, root: appSupportRoot),
            StatusLineBridgeManager.snapshotFileURL(for: .antigravity, root: AppStoragePaths.legacyAppSupportDirectory()),
            URL(fileURLWithPath: homeDirectory).appendingPathComponent(".codexbar/antigravity/statusline.json")
        ]
        var freshestSL: (parsed: QuotaPayloadParser.ParsedQuotaPayload, mtime: Date)? = nil
        for url in candidateSnapshots {
            guard let attrs = ParserUtilities.fileAttributes(at: url.path),
                  let data = try? Data(contentsOf: url),
                  let parsed = QuotaPayloadParser.parseAntigravityStatusLineJSON(data, fallbackDate: attrs.modifiedAt) else {
                continue
            }
            if freshestSL == nil || attrs.modifiedAt > freshestSL!.mtime {
                freshestSL = (parsed, attrs.modifiedAt)
            }
        }
        if let sl = freshestSL, !sl.parsed.windows.isEmpty, agySignedIn != false {
            let slMatchesCurrentAccount: Bool = {
                if let slEmail = sl.parsed.accountLabel, !slEmail.isEmpty,
                   let curEmail = email, !curEmail.isEmpty {
                    return slEmail.caseInsensitiveCompare(curEmail) == .orderedSame
                }
                return prevMatchesCurrentAgy
            }()
            if slMatchesCurrentAccount {
                return AccountQuotaSnapshot(
                    source: .antigravity,
                    accountLabel: sl.parsed.accountLabel ?? email,
                    planTier: sl.parsed.planTier ?? planTier,
                    dataSource: .statusLineHook,
                    sourceComponentLabel: "agy StatusLine",
                    detectedCLIPath: cliPath,
                    desktopAppInstalled: hasDesktopApp,
                    windows: sl.parsed.windows,
                    credits: sl.parsed.credits,
                    rolling5hTokens: rolling.tokens5h,
                    rolling5hCostUSD: rolling.cost5hUSD,
                    rolling7dTokens: rolling.tokens7d,
                    rolling7dCostUSD: rolling.cost7dUSD,
                    lastUpdatedAt: sl.parsed.observedAt ?? sl.mtime,
                    statusMessage: nil,
                    supportsStatusLineBridge: true,
                    statusLineBridgeInstalled: bridgeInstalled
                )
            }
        }

        // Priority 3: Honest local consumption summary + clear guidance for Antigravity Desktop users
        let hasActivity = rolling.tokens7d > 0 || email != nil || hasDesktopApp
        let msg: String
        if let cliErrorHint {
            msg = cliErrorHint
        } else if cliPath == nil && hasDesktopApp {
            msg = "已检测到 Antigravity 桌面版（不内置公开配额接口）；安装官方配套 agy CLI 后即可实时读取同账号剩余额度。"
        } else if cliPath == nil {
            msg = "未检测到官方 agy CLI（安装并登录 agy 后可自动通过 agy usage --json 获取精确剩余额度）。"
        } else {
            msg = "点击「检测额度」通过官方 agy usage --json 查询剩余配额。"
        }

        return AccountQuotaSnapshot(
            source: .antigravity,
            accountLabel: email,
            planTier: planTier,
            dataSource: hasActivity ? .localEstimate : .unavailable,
            sourceComponentLabel: hasDesktopApp && cliPath == nil ? "桌面版（缺 agy CLI）" : nil,
            detectedCLIPath: cliPath,
            desktopAppInstalled: hasDesktopApp,
            windows: [],
            credits: nil,
            rolling5hTokens: rolling.tokens5h,
            rolling5hCostUSD: rolling.cost5hUSD,
            rolling7dTokens: rolling.tokens7d,
            rolling7dCostUSD: rolling.cost7dUSD,
            lastUpdatedAt: now,
            statusMessage: msg,
            supportsStatusLineBridge: true,
            statusLineBridgeInstalled: bridgeInstalled
        )
    }

    // MARK: 2. Codex (`codex app-server` Official JSON-RPC + Official Rollout Logs)

    private static func detectCodexQuota(
        homeDirectory: String,
        rolling: RollingStats,
        configs: [SourceConfiguration],
        prevSnapshot: AccountQuotaSnapshot?,
        canProbeCLI: Bool,
        now: Date
    ) -> AccountQuotaSnapshot {
        let cliPath = OfficialCLILocator.locate(for: .codex, homeDirectory: homeDirectory)

        // Read local ~/.codex/auth.json solely for offline identity display (zero network calls)
        var email: String? = nil
        var planTier: String? = nil
        var hasAPIKeyOnly = false
        let authURL = URL(fileURLWithPath: homeDirectory).appendingPathComponent(".codex/auth.json")
        if let data = try? Data(contentsOf: authURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let tokens = root["tokens"] as? [String: Any],
               let idToken = tokens["id_token"] as? String,
               let claims = QuotaPayloadParser.decodeJWTClaims(idToken) {
                email = claims["email"] as? String
                if let authClaim = claims["https://api.openai.com/auth"] as? [String: Any] {
                    planTier = QuotaPayloadParser.normalizePlanTier(authClaim["chatgpt_plan_type"] as? String)
                }
            } else if let apiKey = root["OPENAI_API_KEY"] as? String, !apiKey.isEmpty {
                hasAPIKeyOnly = true
                planTier = "API 按量"
            }
        }

        let prevMatchesCurrentCodex: Bool = {
            guard !hasAPIKeyOnly else { return false }
            guard let prevEmail = prevSnapshot?.accountLabel, let curEmail = email else { return true }
            return prevEmail.caseInsensitiveCompare(curEmail) == .orderedSame
        }()

        // Priority 1: Official `codex app-server` JSON-RPC 2.0 (`account/read` + `account/rateLimits/read`)
        var cliErrorHint: String? = nil
        if let cliPath, canProbeCLI, !hasAPIKeyOnly {
            switch OfficialCLIRunners.runCodexAppServer(executablePath: cliPath, homeDirectory: homeDirectory, now: now) {
            case .success(let parsed) where !parsed.windows.isEmpty:
                return AccountQuotaSnapshot(
                    source: .codex,
                    accountLabel: parsed.accountLabel ?? email,
                    planTier: parsed.planTier ?? planTier,
                    dataSource: .officialCLI,
                    sourceComponentLabel: "codex app-server",
                    detectedCLIPath: cliPath,
                    windows: parsed.windows,
                    credits: parsed.credits,
                    rolling5hTokens: rolling.tokens5h,
                    rolling5hCostUSD: rolling.cost5hUSD,
                    rolling7dTokens: rolling.tokens7d,
                    rolling7dCostUSD: rolling.cost7dUSD,
                    lastUpdatedAt: now,
                    statusMessage: nil,
                    supportsStatusLineBridge: false,
                    statusLineBridgeInstalled: false
                )
            case .success(let parsed):
                email = parsed.accountLabel ?? email
                planTier = parsed.planTier ?? planTier
            case .failure(let err):
                cliErrorHint = err.localizedDescription
            }
        } else if let prev = prevSnapshot, prev.dataSource == .officialCLI, !prev.windows.isEmpty, prevMatchesCurrentCodex {
            return AccountQuotaSnapshot(
                source: .codex,
                accountLabel: prev.accountLabel ?? email,
                planTier: prev.planTier ?? planTier,
                dataSource: .officialCLI,
                sourceComponentLabel: prev.sourceComponentLabel ?? "codex app-server",
                detectedCLIPath: cliPath ?? prev.detectedCLIPath,
                windows: prev.windows,
                credits: prev.credits,
                rolling5hTokens: rolling.tokens5h,
                rolling5hCostUSD: rolling.cost5hUSD,
                rolling7dTokens: rolling.tokens7d,
                rolling7dCostUSD: rolling.cost7dUSD,
                lastUpdatedAt: prev.lastUpdatedAt,
                statusMessage: nil,
                supportsStatusLineBridge: false,
                statusLineBridgeInstalled: false
            )
        }

        // Priority 2: Official Codex rollout JSONL logs (`~/.codex/sessions/**/rollout-*.jsonl` `rate_limits`)
        if !hasAPIKeyOnly {
            let codexRoots = configs.first(where: { $0.source == .codex })?.effectivePaths
                ?? SourceConfiguration(source: .codex).effectivePaths
            let discovered = CodexParser().discoverSessionFiles(in: codexRoots)
                .sorted { $0.modifiedAt > $1.modifiedAt }

            for file in discovered.prefix(8) {
                if let parsed = QuotaPayloadParser.parseCodexRolloutRateLimits(atPath: file.filePath, now: now) {
                    return AccountQuotaSnapshot(
                        source: .codex,
                        accountLabel: email,
                        planTier: parsed.planTier ?? planTier,
                        dataSource: .sessionLog,
                        sourceComponentLabel: "Codex 日志",
                        detectedCLIPath: cliPath,
                        windows: parsed.windows,
                        credits: parsed.credits,
                        rolling5hTokens: rolling.tokens5h,
                        rolling5hCostUSD: rolling.cost5hUSD,
                        rolling7dTokens: rolling.tokens7d,
                        rolling7dCostUSD: rolling.cost7dUSD,
                        lastUpdatedAt: parsed.observedAt ?? file.modifiedAt,
                        statusMessage: nil,
                        supportsStatusLineBridge: false,
                        statusLineBridgeInstalled: false
                    )
                }
            }
        }

        // Priority 3: Local consumption summary
        let hasActivity = rolling.tokens7d > 0 || email != nil || hasAPIKeyOnly
        let msg: String
        if hasAPIKeyOnly {
            msg = "当前使用 OpenAI API Key 按量计费，无订阅滑动窗口限额。"
        } else if let cliErrorHint {
            msg = cliErrorHint
        } else if cliPath == nil {
            msg = "未检测到官方 codex CLI 或本地会话日志。"
        } else {
            msg = "请先在终端运行 codex 登录 ChatGPT 订阅账号后重新检测。"
        }

        return AccountQuotaSnapshot(
            source: .codex,
            accountLabel: email,
            planTier: planTier,
            dataSource: hasActivity ? .localEstimate : .unavailable,
            sourceComponentLabel: nil,
            detectedCLIPath: cliPath,
            windows: [],
            credits: nil,
            rolling5hTokens: rolling.tokens5h,
            rolling5hCostUSD: rolling.cost5hUSD,
            rolling7dTokens: rolling.tokens7d,
            rolling7dCostUSD: rolling.cost7dUSD,
            lastUpdatedAt: now,
            statusMessage: msg,
            supportsStatusLineBridge: false,
            statusLineBridgeInstalled: false
        )
    }

    // MARK: 3. Claude Code (Official `statusLine` Snapshot + Official `claude` CLI `/usage` PTY)

    private static func detectClaudeQuota(
        homeDirectory: String,
        appSupportRoot: URL,
        rolling: RollingStats,
        prevSnapshot: AccountQuotaSnapshot?,
        canProbeCLI: Bool,
        force: Bool,
        now: Date
    ) -> AccountQuotaSnapshot {
        let cliPath = OfficialCLILocator.locate(for: .claudeCode, homeDirectory: homeDirectory)
        let bridgeInstalled = StatusLineBridgeManager.isInstalled(
            for: .claudeCode,
            homeDirectory: homeDirectory,
            appSupport: appSupportRoot
        )

        // Read ~/.claude.json for account identity & a known trusted workspace directory (avoids folder-trust prompt!)
        var email: String? = nil
        var planTier: String? = nil
        var trustedWorkingDir = homeDirectory
        let claudeJsonURL = URL(fileURLWithPath: homeDirectory).appendingPathComponent(".claude.json")
        if let data = try? Data(contentsOf: claudeJsonURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let oauthAcct = root["oauthAccount"] as? [String: Any] {
                email = (oauthAcct["emailAddress"] as? String) ?? (oauthAcct["organizationName"] as? String)
                planTier = QuotaPayloadParser.normalizePlanTier(oauthAcct["billingType"] as? String)
            }
            if let projects = root["projects"] as? [String: Any] {
                for (path, val) in projects {
                    if let pDict = val as? [String: Any],
                       (pDict["hasTrustDialogAccepted"] as? Bool) == true,
                       FileManager.default.fileExists(atPath: path) {
                        trustedWorkingDir = path
                        break
                    }
                }
            }
        }

        let prevMatchesCurrentClaude: Bool = {
            guard let prevEmail = prevSnapshot?.accountLabel, let curEmail = email else { return true }
            return prevEmail.caseInsensitiveCompare(curEmail) == .orderedSame
        }()

        // Priority 1: Fresh Official Claude Code `statusLine` snapshot (instant 0ms, zero CLI spawn!)
        let candidateSnapshots = [
            StatusLineBridgeManager.snapshotFileURL(for: .claudeCode, root: appSupportRoot),
            StatusLineBridgeManager.snapshotFileURL(for: .claudeCode, root: AppStoragePaths.legacyAppSupportDirectory()),
            URL(fileURLWithPath: homeDirectory).appendingPathComponent(".codexbar/claude/statusline.json")
        ]
        var freshestSL: (parsed: QuotaPayloadParser.ParsedQuotaPayload, mtime: Date)? = nil
        for url in candidateSnapshots {
            guard let attrs = ParserUtilities.fileAttributes(at: url.path),
                  let data = try? Data(contentsOf: url),
                  let parsed = QuotaPayloadParser.parseClaudeStatusLineJSON(data, fallbackDate: attrs.modifiedAt) else {
                continue
            }
            if freshestSL == nil || attrs.modifiedAt > freshestSL!.mtime {
                freshestSL = (parsed, attrs.modifiedAt)
            }
        }

        if let sl = freshestSL, prevMatchesCurrentClaude, (!force || now.timeIntervalSince(sl.mtime) < 60) {
            return AccountQuotaSnapshot(
                source: .claudeCode,
                accountLabel: sl.parsed.accountLabel ?? email,
                planTier: sl.parsed.planTier ?? planTier,
                dataSource: .statusLineHook,
                sourceComponentLabel: "Claude StatusLine",
                detectedCLIPath: cliPath,
                windows: sl.parsed.windows,
                credits: sl.parsed.credits,
                rolling5hTokens: rolling.tokens5h,
                rolling5hCostUSD: rolling.cost5hUSD,
                rolling7dTokens: rolling.tokens7d,
                rolling7dCostUSD: rolling.cost7dUSD,
                lastUpdatedAt: sl.parsed.observedAt ?? sl.mtime,
                statusMessage: nil,
                supportsStatusLineBridge: true,
                statusLineBridgeInstalled: bridgeInstalled
            )
        }

        // Priority 2: Official `claude` CLI `/usage` via POSIX PTY (pre-checked via fast `claude auth status` JSON)
        var cliErrorHint: String? = nil
        var claudeLoggedIn: Bool? = nil
        if let cliPath, canProbeCLI {
            if let authStatus = OfficialCLIRunners.checkClaudeAuthStatus(executablePath: cliPath, homeDirectory: homeDirectory) {
                claudeLoggedIn = authStatus.loggedIn
                if let authEmail = authStatus.email, !authEmail.isEmpty {
                    email = authEmail
                }
            }
            if claudeLoggedIn == false {
                cliErrorHint = "未登录 Claude 订阅账号（仅统计本地用量）"
            } else {
                switch OfficialCLIRunners.runClaudeUsagePTY(
                    executablePath: cliPath,
                    homeDirectory: homeDirectory,
                    workingDirectory: trustedWorkingDir,
                    now: now
                ) {
                case .success(let parsed):
                    return AccountQuotaSnapshot(
                        source: .claudeCode,
                        accountLabel: parsed.accountLabel ?? email,
                        planTier: parsed.planTier ?? planTier,
                        dataSource: .officialCLI,
                        sourceComponentLabel: "claude /usage",
                        detectedCLIPath: cliPath,
                        windows: parsed.windows,
                        credits: parsed.credits,
                        rolling5hTokens: rolling.tokens5h,
                        rolling5hCostUSD: rolling.cost5hUSD,
                        rolling7dTokens: rolling.tokens7d,
                        rolling7dCostUSD: rolling.cost7dUSD,
                        lastUpdatedAt: now,
                        statusMessage: nil,
                        supportsStatusLineBridge: true,
                        statusLineBridgeInstalled: bridgeInstalled
                    )
                case .failure(let err):
                    cliErrorHint = err.localizedDescription
                }
            }
        } else if let prev = prevSnapshot, prev.dataSource == .officialCLI, !prev.windows.isEmpty, !force, prevMatchesCurrentClaude {
            return AccountQuotaSnapshot(
                source: .claudeCode,
                accountLabel: prev.accountLabel ?? email,
                planTier: prev.planTier ?? planTier,
                dataSource: .officialCLI,
                sourceComponentLabel: prev.sourceComponentLabel ?? "claude /usage",
                detectedCLIPath: cliPath ?? prev.detectedCLIPath,
                windows: prev.windows,
                credits: prev.credits,
                rolling5hTokens: rolling.tokens5h,
                rolling5hCostUSD: rolling.cost5hUSD,
                rolling7dTokens: rolling.tokens7d,
                rolling7dCostUSD: rolling.cost7dUSD,
                lastUpdatedAt: prev.lastUpdatedAt,
                statusMessage: nil,
                supportsStatusLineBridge: true,
                statusLineBridgeInstalled: bridgeInstalled
            )
        }

        // Fall back to older StatusLine snapshot if CLI probe failed, ONLY when still signed into the matching account
        if let sl = freshestSL, claudeLoggedIn != false {
            let slMatchesCurrentAccount: Bool = {
                if let slEmail = sl.parsed.accountLabel, !slEmail.isEmpty,
                   let curEmail = email, !curEmail.isEmpty {
                    return slEmail.caseInsensitiveCompare(curEmail) == .orderedSame
                }
                return prevMatchesCurrentClaude
            }()
            if slMatchesCurrentAccount {
                return AccountQuotaSnapshot(
                    source: .claudeCode,
                    accountLabel: sl.parsed.accountLabel ?? email,
                    planTier: sl.parsed.planTier ?? planTier,
                    dataSource: .statusLineHook,
                    sourceComponentLabel: "Claude StatusLine",
                    detectedCLIPath: cliPath,
                    windows: sl.parsed.windows,
                    credits: sl.parsed.credits,
                    rolling5hTokens: rolling.tokens5h,
                    rolling5hCostUSD: rolling.cost5hUSD,
                    rolling7dTokens: rolling.tokens7d,
                    rolling7dCostUSD: rolling.cost7dUSD,
                    lastUpdatedAt: sl.parsed.observedAt ?? sl.mtime,
                    statusMessage: nil,
                    supportsStatusLineBridge: true,
                    statusLineBridgeInstalled: bridgeInstalled
                )
            }
        }

        // Priority 3: Honest local consumption summary + official component guidance
        let hasActivity = rolling.tokens7d > 0 || email != nil
        let msg: String
        if let cliErrorHint {
            msg = cliErrorHint
        } else if cliPath == nil {
            msg = "未检测到官方 claude CLI（安装并登录 Claude Code 后可通过官方 /usage 或 StatusLine 读取剩余额度）。"
        } else {
            msg = "点击「检测额度」通过官方 claude /usage 读取剩余额度，或接入官方 StatusLine 实时同步。"
        }

        return AccountQuotaSnapshot(
            source: .claudeCode,
            accountLabel: email,
            planTier: planTier,
            dataSource: hasActivity ? .localEstimate : .unavailable,
            sourceComponentLabel: nil,
            detectedCLIPath: cliPath,
            windows: [],
            credits: nil,
            rolling5hTokens: rolling.tokens5h,
            rolling5hCostUSD: rolling.cost5hUSD,
            rolling7dTokens: rolling.tokens7d,
            rolling7dCostUSD: rolling.cost7dUSD,
            lastUpdatedAt: now,
            statusMessage: msg,
            supportsStatusLineBridge: true,
            statusLineBridgeInstalled: bridgeInstalled
        )
    }
}
