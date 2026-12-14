import Foundation

/// Supported local AI coding agents whose native session logs Retoken parses read-only.
public enum AgentSource: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case claudeCode = "claude_code"
    case codex = "codex"
    case antigravity = "antigravity"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    public var shortName: String {
        switch self {
        case .claudeCode: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    public var symbolName: String {
        switch self {
        case .claudeCode: return "terminal.fill"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .antigravity: return "sparkles"
        }
    }

    public var defaultSearchPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let env = ProcessInfo.processInfo.environment
        switch self {
        case .claudeCode:
            var paths: [String] = []
            if let custom = env["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
                paths.append((custom as NSString).appendingPathComponent("projects"))
            }
            let defaultPath = (home as NSString).appendingPathComponent(".claude/projects")
            if !paths.contains(defaultPath) {
                paths.append(defaultPath)
            }
            return paths
        case .codex:
            var paths: [String] = []
            if let codexHome = env["CODEX_HOME"], !codexHome.isEmpty {
                paths.append((codexHome as NSString).appendingPathComponent("sessions"))
                paths.append((codexHome as NSString).appendingPathComponent("archived_sessions"))
            }
            let defaultSessions = (home as NSString).appendingPathComponent(".codex/sessions")
            let defaultArchived = (home as NSString).appendingPathComponent(".codex/archived_sessions")
            if !paths.contains(defaultSessions) { paths.append(defaultSessions) }
            if !paths.contains(defaultArchived) { paths.append(defaultArchived) }
            return paths
        case .antigravity:
            return [
                (home as NSString).appendingPathComponent(".gemini/antigravity/brain"),
                (home as NSString).appendingPathComponent(".gemini/antigravity-cli/brain")
            ]
        }
    }
}

/// Unified token usage representation across all agents.
/// `inputTokens` strictly holds non-cached fresh input tokens.
/// `reasoningTokens` is informational (already counted inside `outputTokens` when reported by OpenAI/Codex).
public struct TokenUsage: Codable, Hashable, Sendable {
    public var inputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var outputTokens: Int
    public var reasoningTokens: Int

    public static let zero = TokenUsage()

    public init(
        inputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        outputTokens: Int = 0,
        reasoningTokens: Int = 0
    ) {
        self.inputTokens = max(0, inputTokens)
        self.cacheReadTokens = max(0, cacheReadTokens)
        self.cacheWriteTokens = max(0, cacheWriteTokens)
        self.outputTokens = max(0, outputTokens)
        self.reasoningTokens = max(0, reasoningTokens)
    }

    public var totalInputTokens: Int {
        inputTokens + cacheReadTokens + cacheWriteTokens
    }

    public var totalTokens: Int {
        totalInputTokens + outputTokens
    }

    public var isZero: Bool {
        totalTokens == 0 && reasoningTokens == 0
    }

    public var cacheHitRate: Double {
        let denom = totalInputTokens
        guard denom > 0 else { return 0 }
        return Double(cacheReadTokens) / Double(denom)
    }

    public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            inputTokens: lhs.inputTokens + rhs.inputTokens,
            cacheReadTokens: lhs.cacheReadTokens + rhs.cacheReadTokens,
            cacheWriteTokens: lhs.cacheWriteTokens + rhs.cacheWriteTokens,
            outputTokens: lhs.outputTokens + rhs.outputTokens,
            reasoningTokens: lhs.reasoningTokens + rhs.reasoningTokens
        )
    }

    public static func += (lhs: inout TokenUsage, rhs: TokenUsage) {
        lhs = lhs + rhs
    }
}

/// One model turn / API call usage event inside a session.
public struct UsageEvent: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var timestamp: Date
    public var source: AgentSource
    public var sessionId: String
    public var model: String
    public var projectName: String
    public var usage: TokenUsage
    /// Optional measured wall-clock total duration in seconds (start -> last chunk).
    public var durationSeconds: Double?
    /// Optional measured Time-To-First-Token (TTFT) in seconds (start -> first streamed chunk).
    public var ttftSeconds: Double?
    /// Optional reasoning/thinking effort level (e.g. "xhigh", "high", "medium", "low").
    public var reasoningEffort: String?
    /// Request execution status ("success", "error", "cancelled").
    public var status: String
    /// Optional upstream provider response ID (e.g. Antigravity `steps.metadata` field `9.7`/`35`)
    /// used for deterministic cross-session deduplication across forked conversations.
    public var responseId: String?
    /// Optional actual runtime context window limit reported directly by the agent for this turn
    /// (e.g. Codex `event_msg/token_count` `info.model_context_window`).
    public var contextWindowLimit: Int?
    /// True when this usage event itself is an explicit context-compaction / checkpoint summary step
    /// (e.g. Antigravity SQLite `step_type = 23`).
    public var isCompactionCheckpoint: Bool
    /// True when the agent explicitly logged a compaction boundary immediately before this turn
    /// (e.g. Claude Code `system/compact_boundary` or Codex `compacted`/`context_compacted`).
    public var didCompactBefore: Bool
    /// Optional compaction trigger reported by the agent (`"auto"` or `"manual"`).
    public var compactionTrigger: String?
    /// Optional pre-compaction context token count reported in compaction boundary metadata (e.g. Claude Code `preTokens`).
    public var preCompactionTokens: Int?

    public init(
        id: String,
        timestamp: Date,
        source: AgentSource,
        sessionId: String,
        model: String,
        projectName: String,
        usage: TokenUsage,
        durationSeconds: Double? = nil,
        ttftSeconds: Double? = nil,
        reasoningEffort: String? = nil,
        status: String = "success",
        responseId: String? = nil,
        contextWindowLimit: Int? = nil,
        isCompactionCheckpoint: Bool = false,
        didCompactBefore: Bool = false,
        compactionTrigger: String? = nil,
        preCompactionTokens: Int? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.sessionId = sessionId
        self.model = model
        self.projectName = projectName
        self.usage = usage
        self.durationSeconds = durationSeconds
        self.ttftSeconds = ttftSeconds
        self.reasoningEffort = reasoningEffort
        self.status = status
        self.responseId = responseId
        self.contextWindowLimit = contextWindowLimit.flatMap { $0 > 0 ? $0 : nil }
        self.isCompactionCheckpoint = isCompactionCheckpoint
        self.didCompactBefore = didCompactBefore
        self.compactionTrigger = compactionTrigger
        self.preCompactionTokens = preCompactionTokens.flatMap { $0 > 0 ? $0 : nil }
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestamp, source, sessionId, model, projectName, usage
        case durationSeconds, ttftSeconds, reasoningEffort, status, responseId
        case contextWindowLimit, isCompactionCheckpoint, didCompactBefore, compactionTrigger, preCompactionTokens
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.timestamp = try c.decode(Date.self, forKey: .timestamp)
        self.source = try c.decode(AgentSource.self, forKey: .source)
        self.sessionId = try c.decode(String.self, forKey: .sessionId)
        self.model = try c.decode(String.self, forKey: .model)
        self.projectName = try c.decode(String.self, forKey: .projectName)
        self.usage = try c.decode(TokenUsage.self, forKey: .usage)
        self.durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        self.ttftSeconds = try c.decodeIfPresent(Double.self, forKey: .ttftSeconds)
        self.reasoningEffort = try c.decodeIfPresent(String.self, forKey: .reasoningEffort)
        self.status = try c.decodeIfPresent(String.self, forKey: .status) ?? "success"
        self.responseId = try c.decodeIfPresent(String.self, forKey: .responseId)
        let rawCtx = try c.decodeIfPresent(Int.self, forKey: .contextWindowLimit)
        self.contextWindowLimit = rawCtx.flatMap { $0 > 0 ? $0 : nil }
        self.isCompactionCheckpoint = try c.decodeIfPresent(Bool.self, forKey: .isCompactionCheckpoint) ?? false
        self.didCompactBefore = try c.decodeIfPresent(Bool.self, forKey: .didCompactBefore) ?? false
        self.compactionTrigger = try c.decodeIfPresent(String.self, forKey: .compactionTrigger)
        let rawPre = try c.decodeIfPresent(Int.self, forKey: .preCompactionTokens)
        self.preCompactionTokens = rawPre.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Clean base model name with reasoning effort suffix stripped for table display (pricing still uses raw `model`).
    public var displayModelName: String {
        Self.splitModelAndEffort(model).baseModel
    }

    /// Effective reasoning effort (explicitly captured or inferred from model suffix).
    public var effectiveReasoningEffort: String? {
        if let explicit = reasoningEffort, !explicit.isEmpty {
            return explicit
        }
        return Self.splitModelAndEffort(model).effort
    }

    /// Splits effort suffixes like `-xhigh`, `-high`, `-medium`, `-low`, `-minimal` from a raw model ID.
    public static func splitModelAndEffort(_ rawModel: String) -> (baseModel: String, effort: String?) {
        let trimmed = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let suffixes: [(suffix: String, label: String)] = [
            ("-xhigh", "xhigh"),
            ("-high", "high"),
            ("-medium", "medium"),
            ("-low", "low"),
            ("-minimal", "minimal")
        ]
        for item in suffixes {
            if lower.hasSuffix(item.suffix), trimmed.count > item.suffix.count + 2 {
                let base = String(trimmed.dropLast(item.suffix.count))
                return (base, item.label)
            }
        }
        return (trimmed, nil)
    }

    /// Decode duration (excluding TTFT wait) when both TTFT and total duration are measured.
    public var decodeDurationSeconds: Double? {
        guard let total = durationSeconds, let ttft = ttftSeconds, total > ttft else { return nil }
        return total - ttft
    }

    /// Output token generation speed in tokens/second.
    /// Uses pure decode window (`duration - ttft`) when TTFT is known (matching Magpie); falls back to total duration otherwise.
    public var outputTokensPerSecond: Double? {
        if let ttft = ttftSeconds, let total = durationSeconds {
            let decode = total - ttft
            guard decode >= 0.9, usage.outputTokens >= 12 else { return nil }
            let speed = Double(usage.outputTokens) / decode
            guard speed >= 0.5 && speed <= 2500 else { return nil }
            return speed
        }
        guard let d = durationSeconds, d >= 0.4, usage.outputTokens >= 8 else { return nil }
        let speed = Double(usage.outputTokens) / d
        // Guard against clock skew / stale timestamps producing implausible outliers
        guard speed >= 0.5 && speed <= 2500 else { return nil }
        return speed
    }
}

/// Per-tool invocation and failure summary aggregated inside a single session.
public struct SessionToolStat: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    /// Canonical tool identifier (e.g. `run_command`, `Read`, `mcp__github__create_issue`, `mcp::cloudflare::docs`).
    public var name: String
    public var callCount: Int
    public var errorCount: Int

    public init(name: String, callCount: Int, errorCount: Int = 0) {
        self.name = name
        self.callCount = max(0, callCount)
        self.errorCount = max(0, errorCount)
    }

    public var errorRate: Double {
        guard callCount > 0 else { return 0 }
        return min(1.0, Double(errorCount) / Double(callCount))
    }
}

/// Lightweight indexed summary for a single local session file.
public struct SessionSummary: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var sessionId: String
    public var source: AgentSource
    public var title: String
    public var firstPromptPreview: String
    public var projectPath: String?
    public var projectName: String
    public var gitBranch: String?
    public var filePath: String
    public var fileSize: Int64
    public var fileModifiedAt: Date
    public var auxiliaryFingerprint: String?
    public var startedAt: Date
    public var updatedAt: Date
    public var models: [String]
    public var primaryModel: String
    public var messageCount: Int
    public var turnCount: Int
    public var toolCallCount: Int
    public var isSubagent: Bool
    /// Parent session's raw `sessionId` when this session was spawned as a subagent (if detectable).
    public var parentSessionId: String?
    /// Aggregated per-tool call & error counts inside this session.
    public var toolStats: [SessionToolStat]
    /// Normalized skill identifiers invoked or read (`SKILL.md`) during this session.
    public var invokedSkills: [String]
    /// Deduplicated normalized paths of files created/edited/patched in this session.
    public var touchedFiles: [String]
    public var totalUsage: TokenUsage
    public var usageEvents: [UsageEvent]

    public init(
        id: String,
        sessionId: String,
        source: AgentSource,
        title: String,
        firstPromptPreview: String = "",
        projectPath: String? = nil,
        projectName: String,
        gitBranch: String? = nil,
        filePath: String,
        fileSize: Int64,
        fileModifiedAt: Date,
        auxiliaryFingerprint: String? = nil,
        startedAt: Date,
        updatedAt: Date,
        models: [String],
        primaryModel: String,
        messageCount: Int,
        turnCount: Int,
        toolCallCount: Int,
        isSubagent: Bool = false,
        parentSessionId: String? = nil,
        toolStats: [SessionToolStat] = [],
        invokedSkills: [String] = [],
        touchedFiles: [String] = [],
        totalUsage: TokenUsage,
        usageEvents: [UsageEvent]
    ) {
        self.id = id
        self.sessionId = sessionId
        self.source = source
        self.title = title
        self.firstPromptPreview = firstPromptPreview
        self.projectPath = projectPath
        self.projectName = projectName
        self.gitBranch = gitBranch
        self.filePath = filePath
        self.fileSize = fileSize
        self.fileModifiedAt = fileModifiedAt
        self.auxiliaryFingerprint = auxiliaryFingerprint
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.models = models
        self.primaryModel = primaryModel
        self.messageCount = messageCount
        self.turnCount = turnCount
        self.toolCallCount = toolCallCount
        self.isSubagent = isSubagent
        self.parentSessionId = parentSessionId
        self.toolStats = toolStats
        self.invokedSkills = invokedSkills
        self.touchedFiles = touchedFiles
        self.totalUsage = totalUsage
        self.usageEvents = usageEvents
    }

    private enum CodingKeys: String, CodingKey {
        case id, sessionId, source, title, firstPromptPreview, projectPath, projectName, gitBranch
        case filePath, fileSize, fileModifiedAt, auxiliaryFingerprint, startedAt, updatedAt
        case models, primaryModel, messageCount, turnCount, toolCallCount, isSubagent
        case parentSessionId, toolStats, invokedSkills, touchedFiles
        case totalUsage, usageEvents
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.sessionId = try c.decode(String.self, forKey: .sessionId)
        self.source = try c.decode(AgentSource.self, forKey: .source)
        self.title = try c.decode(String.self, forKey: .title)
        self.firstPromptPreview = try c.decodeIfPresent(String.self, forKey: .firstPromptPreview) ?? ""
        self.projectPath = try c.decodeIfPresent(String.self, forKey: .projectPath)
        self.projectName = try c.decode(String.self, forKey: .projectName)
        self.gitBranch = try c.decodeIfPresent(String.self, forKey: .gitBranch)
        self.filePath = try c.decode(String.self, forKey: .filePath)
        self.fileSize = try c.decode(Int64.self, forKey: .fileSize)
        self.fileModifiedAt = try c.decode(Date.self, forKey: .fileModifiedAt)
        self.auxiliaryFingerprint = try c.decodeIfPresent(String.self, forKey: .auxiliaryFingerprint)
        self.startedAt = try c.decode(Date.self, forKey: .startedAt)
        self.updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        self.models = try c.decode([String].self, forKey: .models)
        self.primaryModel = try c.decode(String.self, forKey: .primaryModel)
        self.messageCount = try c.decode(Int.self, forKey: .messageCount)
        self.turnCount = try c.decode(Int.self, forKey: .turnCount)
        self.toolCallCount = try c.decode(Int.self, forKey: .toolCallCount)
        self.isSubagent = try c.decodeIfPresent(Bool.self, forKey: .isSubagent) ?? false
        self.parentSessionId = try c.decodeIfPresent(String.self, forKey: .parentSessionId)
        self.toolStats = try c.decodeIfPresent([SessionToolStat].self, forKey: .toolStats) ?? []
        self.invokedSkills = try c.decodeIfPresent([String].self, forKey: .invokedSkills) ?? []
        self.touchedFiles = try c.decodeIfPresent([String].self, forKey: .touchedFiles) ?? []
        self.totalUsage = try c.decode(TokenUsage.self, forKey: .totalUsage)
        self.usageEvents = try c.decode([UsageEvent].self, forKey: .usageEvents)
    }

    public var durationSeconds: TimeInterval {
        max(0, updatedAt.timeIntervalSince(startedAt))
    }

    public var totalToolErrorCount: Int {
        toolStats.reduce(0) { $0 + $1.errorCount }
    }
}

/// Full conversation transcript loaded lazily on demand when viewing a session.
public struct SessionTranscript: Sendable {
    public var sessionId: String
    public var source: AgentSource
    public var messages: [TranscriptMessage]

    public init(sessionId: String, source: AgentSource, messages: [TranscriptMessage]) {
        self.sessionId = sessionId
        self.source = source
        self.messages = messages
    }
}

public enum TranscriptRole: String, Codable, Sendable {
    case user
    case assistant
    case tool
    case system
}

public struct ToolCallItem: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var argumentsPreview: String
    public var rawArguments: String

    public init(id: String, name: String, argumentsPreview: String, rawArguments: String) {
        self.id = id
        self.name = name
        self.argumentsPreview = argumentsPreview
        self.rawArguments = rawArguments
    }
}

public struct ToolResultItem: Hashable, Sendable {
    public var callId: String?
    public var toolName: String?
    public var output: String
    public var isError: Bool

    public init(callId: String? = nil, toolName: String? = nil, output: String, isError: Bool = false) {
        self.callId = callId
        self.toolName = toolName
        self.output = output
        self.isError = isError
    }
}

public enum AttachmentKind: String, Codable, Hashable, Sendable {
    case image
    case document
    case media
}

public struct TranscriptAttachment: Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: AttachmentKind
    public var title: String
    public var mimeType: String?
    public var filePath: String?
    public var inlineBase64Data: Data?
    public var fileSize: Int64?

    public init(
        id: String,
        kind: AttachmentKind,
        title: String,
        mimeType: String? = nil,
        filePath: String? = nil,
        inlineBase64Data: Data? = nil,
        fileSize: Int64? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.mimeType = mimeType
        self.filePath = filePath
        self.inlineBase64Data = inlineBase64Data
        self.fileSize = fileSize
    }
}

public struct TranscriptMessage: Identifiable, Hashable, Sendable {
    public var id: String
    public var role: TranscriptRole
    public var timestamp: Date?
    public var model: String?
    public var text: String?
    public var thinking: String?
    public var toolCalls: [ToolCallItem]
    public var toolResult: ToolResultItem?
    public var attachments: [TranscriptAttachment]
    public var usage: TokenUsage?
    public var durationSeconds: Double?

    public init(
        id: String,
        role: TranscriptRole,
        timestamp: Date? = nil,
        model: String? = nil,
        text: String? = nil,
        thinking: String? = nil,
        toolCalls: [ToolCallItem] = [],
        toolResult: ToolResultItem? = nil,
        attachments: [TranscriptAttachment] = [],
        usage: TokenUsage? = nil,
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.role = role
        self.timestamp = timestamp
        self.model = model
        self.text = text
        self.thinking = thinking
        self.toolCalls = toolCalls
        self.toolResult = toolResult
        self.attachments = attachments
        self.usage = usage
        self.durationSeconds = durationSeconds
    }

    public var outputTokensPerSecond: Double? {
        guard let d = durationSeconds, d >= 0.4, let u = usage, u.outputTokens >= 8 else { return nil }
        let speed = Double(u.outputTokens) / d
        guard speed >= 0.5 && speed <= 2500 else { return nil }
        return speed
    }
}

/// Configuration for scanning a specific local agent source.
public struct SourceConfiguration: Codable, Hashable, Sendable, Identifiable {
    public var source: AgentSource
    public var isEnabled: Bool
    public var customPaths: [String]

    public var id: AgentSource { source }

    public init(source: AgentSource, isEnabled: Bool = true, customPaths: [String] = []) {
        self.source = source
        self.isEnabled = isEnabled
        self.customPaths = customPaths
    }

    public var effectivePaths: [String] {
        let trimmed = customPaths.map { ($0 as NSString).expandingTildeInPath }.filter { !$0.isEmpty }
        return trimmed.isEmpty ? source.defaultSearchPaths : trimmed
    }
}

/// Diagnostic stats reported per agent source after scanning.
public struct SourceScanStatus: Identifiable, Hashable, Sendable {
    public var source: AgentSource
    public var isEnabled: Bool
    public var scannedPaths: [String]
    public var existingPaths: [String]
    public var discoveredFileCount: Int
    public var indexedSessionCount: Int
    public var lastScannedAt: Date?

    public var id: AgentSource { source }

    public init(
        source: AgentSource,
        isEnabled: Bool,
        scannedPaths: [String],
        existingPaths: [String],
        discoveredFileCount: Int,
        indexedSessionCount: Int,
        lastScannedAt: Date?
    ) {
        self.source = source
        self.isEnabled = isEnabled
        self.scannedPaths = scannedPaths
        self.existingPaths = existingPaths
        self.discoveredFileCount = discoveredFileCount
        self.indexedSessionCount = indexedSessionCount
        self.lastScannedAt = lastScannedAt
    }
}
