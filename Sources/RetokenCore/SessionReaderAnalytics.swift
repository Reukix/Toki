import Foundation

// MARK: - Session Context Trajectory (Magpie-Inspired Per-Turn Context Inspector)

public struct ContextTrajectoryPoint: Identifiable, Hashable, Sendable {
    public let id: String
    public let turnIndex: Int
    public let timestamp: Date
    public let model: String
    public let totalInputTokens: Int
    public let cacheReadTokens: Int
    public let freshInputTokens: Int
    public let outputTokens: Int
    public let contextWindowLimit: Int?
    public let fillRatio: Double?
    /// True when context was compacted right before this turn (via native log marker or >35% drop after >=20K input).
    public let isCompactionDrop: Bool
    /// True when this turn itself is a native context-compaction / checkpoint summary step (e.g. Antigravity `step_type = 23`).
    public let isCompactionCheckpoint: Bool
    /// Optional native compaction trigger (`"auto"` or `"manual"`).
    public let compactionTrigger: String?

    public init(
        id: String,
        turnIndex: Int,
        timestamp: Date,
        model: String,
        totalInputTokens: Int,
        cacheReadTokens: Int,
        freshInputTokens: Int,
        outputTokens: Int,
        contextWindowLimit: Int?,
        fillRatio: Double?,
        isCompactionDrop: Bool,
        isCompactionCheckpoint: Bool = false,
        compactionTrigger: String? = nil
    ) {
        self.id = id
        self.turnIndex = turnIndex
        self.timestamp = timestamp
        self.model = model
        self.totalInputTokens = totalInputTokens
        self.cacheReadTokens = cacheReadTokens
        self.freshInputTokens = freshInputTokens
        self.outputTokens = outputTokens
        self.contextWindowLimit = contextWindowLimit
        self.fillRatio = fillRatio
        self.isCompactionDrop = isCompactionDrop
        self.isCompactionCheckpoint = isCompactionCheckpoint
        self.compactionTrigger = compactionTrigger
    }
}

public struct SessionContextTrajectory: Hashable, Sendable {
    public let points: [ContextTrajectoryPoint]
    public let primaryContextLimit: Int?
    public let peakInputTokens: Int
    public let peakFillRatio: Double?
    public let latestFillRatio: Double?
    public let compactionCount: Int

    public static let empty = SessionContextTrajectory(
        points: [],
        primaryContextLimit: nil,
        peakInputTokens: 0,
        peakFillRatio: nil,
        latestFillRatio: nil,
        compactionCount: 0
    )

    public init(
        points: [ContextTrajectoryPoint],
        primaryContextLimit: Int?,
        peakInputTokens: Int,
        peakFillRatio: Double?,
        latestFillRatio: Double?,
        compactionCount: Int
    ) {
        self.points = points
        self.primaryContextLimit = primaryContextLimit
        self.peakInputTokens = peakInputTokens
        self.peakFillRatio = peakFillRatio
        self.latestFillRatio = latestFillRatio
        self.compactionCount = compactionCount
    }

    private struct CompactionAnnotation {
        var isDrop: Bool
        var isCheckpoint: Bool
        var trigger: String?
        var preCompactionTokens: Int?
        var preCompactionModel: String?
    }

    private static func orderedValidEvents(from session: SessionSummary) -> [UsageEvent] {
        session.usageEvents
            .enumerated()
            .filter { $0.element.usage.totalInputTokens > 0 }
            .sorted { lhs, rhs in
                if lhs.element.timestamp != rhs.element.timestamp {
                    return lhs.element.timestamp < rhs.element.timestamp
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func sameModelFamily(_ lhs: String, _ rhs: String) -> Bool {
        UsageEvent.splitModelAndEffort(lhs).baseModel.lowercased()
            == UsageEvent.splitModelAndEffort(rhs).baseModel.lowercased()
    }

    private static func analyzeCompactions(in validEvents: [UsageEvent]) -> [CompactionAnnotation] {
        var annotations: [CompactionAnnotation] = []
        annotations.reserveCapacity(validEvents.count)

        for idx in validEvents.indices {
            let ev = validEvents[idx]
            let prev = idx > 0 ? validEvents[idx - 1] : nil
            let next = (idx + 1 < validEvents.count) ? validEvents[idx + 1] : nil
            let totalIn = ev.usage.totalInputTokens
            let prevIn = prev?.usage.totalInputTokens ?? 0

            var isDrop = false
            var trigger: String? = ev.compactionTrigger
            var preTokens: Int? = ev.preCompactionTokens
            var preModel: String? = prev?.model ?? ev.model

            if let prev, prev.isCompactionCheckpoint {
                // Native checkpoint summary call immediately preceded this turn.
                if totalIn < prevIn {
                    isDrop = true
                    trigger = prev.compactionTrigger ?? ev.compactionTrigger ?? "auto"
                    preTokens = max(preTokens ?? 0, prevIn)
                    preModel = prev.model
                }
            } else if ev.didCompactBefore {
                // Explicit boundary logged by Claude Code (`compact_boundary`) or Codex (`compacted`/`context_compacted`).
                isDrop = true
                if preTokens == nil && prevIn > 0 {
                    preTokens = prevIn
                }
                preModel = prev?.model ?? ev.model
            } else if ev.isCompactionCheckpoint && next == nil {
                // Session ended right on a native compaction checkpoint step before the next post-compaction turn.
                isDrop = true
                trigger = ev.compactionTrigger ?? "auto"
                preTokens = totalIn
                preModel = ev.model
            } else if !ev.isCompactionCheckpoint,
                      let prev,
                      idx > 0,
                      prevIn >= 20_000,
                      Double(totalIn) < Double(prevIn) * 0.65,
                      Self.sameModelFamily(ev.model, prev.model) {
                // Fallback heuristic when logs do not contain an explicit compaction marker
                // (requires same base model so switching tokenizers e.g. Claude -> Gemini never falsely counts as compaction).
                isDrop = true
                preTokens = prevIn
                preModel = prev.model
            }

            annotations.append(
                CompactionAnnotation(
                    isDrop: isDrop,
                    isCheckpoint: ev.isCompactionCheckpoint,
                    trigger: trigger,
                    preCompactionTokens: preTokens,
                    preCompactionModel: preModel
                )
            )
        }
        return annotations
    }

    /// Resolves effective per-model context window limits for a session, combining custom overrides,
    /// log-reported runtime windows (e.g. Codex `model_context_window`), agent operational caps
    /// (e.g. Gemini 4 Neon = 512K in Antigravity), and observed auto-compaction ceiling calibration.
    public static func calibratedContextLimitsByModel(
        for session: SessionSummary,
        pricing: PricingCatalog
    ) -> [String: Int] {
        let validEvents = orderedValidEvents(from: session)
        guard !validEvents.isEmpty else { return [:] }
        let annotations = analyzeCompactions(in: validEvents)
        return resolveCalibratedLimits(
            source: session.source,
            primaryModel: session.primaryModel,
            validEvents: validEvents,
            annotations: annotations,
            pricing: pricing
        )
    }

    private static func resolveCalibratedLimits(
        source: AgentSource,
        primaryModel: String,
        validEvents: [UsageEvent],
        annotations: [CompactionAnnotation],
        pricing: PricingCatalog
    ) -> [String: Int] {
        var peakByModel: [String: Int] = [:]
        var runtimeLimitByModel: [String: Int] = [:]
        var autoCompactionPeaksByModel: [String: [Int]] = [:]
        var anyCompactionPeaksByModel: [String: [Int]] = [:]

        for (idx, ev) in validEvents.enumerated() {
            let totalIn = ev.usage.totalInputTokens
            if totalIn > (peakByModel[ev.model] ?? 0) {
                peakByModel[ev.model] = totalIn
            }
            if let rt = ev.contextWindowLimit, rt > 0 {
                runtimeLimitByModel[ev.model] = rt
            }
            let ann = annotations[idx]
            if ann.isDrop, let pre = ann.preCompactionTokens, pre > 0 {
                let targetModel = ann.preCompactionModel ?? ev.model
                anyCompactionPeaksByModel[targetModel, default: []].append(pre)
                if ann.trigger?.lowercased() == "auto" {
                    autoCompactionPeaksByModel[targetModel, default: []].append(pre)
                }
            }
        }

        var models = Set(validEvents.map(\.model))
        if !primaryModel.isEmpty {
            models.insert(primaryModel)
        }

        var resolved: [String: Int] = [:]
        for model in models {
            let peak = peakByModel[model] ?? 0
            let runtimeLim = runtimeLimitByModel[model]
            guard var limit = pricing.effectiveContextWindowLimit(
                for: model,
                source: source,
                runtimeLimit: runtimeLim,
                observedPeakTokens: peak
            ) else {
                continue
            }

            // Session-level calibration for 1M-spec models when actual auto-compaction fired at a known lower harness tier
            // (never overrides user custom context limits, agent-reported runtime limits, or explicit `[1m]` variants).
            let lower = model.lowercased()
            if pricing.customContextWindowOverride(for: model) == nil,
               runtimeLim == nil,
               !lower.contains("[1m]"),
               limit >= 900_000 {
                switch source {
                case .claudeCode:
                    if let autoMax = autoCompactionPeaksByModel[model]?.max() {
                        if (140_000...210_000).contains(autoMax), peak <= 230_000 {
                            limit = 200_000
                        } else if (320_000...420_000).contains(autoMax), peak <= 450_000 {
                            limit = 400_000
                        }
                    }
                case .antigravity:
                    if let compMax = anyCompactionPeaksByModel[model]?.max() {
                        if (235_000...275_000).contains(compMax), peak <= 285_000 {
                            limit = 262_144
                        } else if (480_000...550_000).contains(compMax), peak <= 565_000 {
                            limit = 524_288
                        }
                    }
                case .codex:
                    break
                }
            }

            resolved[model] = limit
        }
        return resolved
    }

    public static func build(from session: SessionSummary, pricing: PricingCatalog) -> SessionContextTrajectory {
        let validEvents = orderedValidEvents(from: session)
        guard !validEvents.isEmpty else { return .empty }

        let annotations = analyzeCompactions(in: validEvents)
        let limitsByModel = resolveCalibratedLimits(
            source: session.source,
            primaryModel: session.primaryModel,
            validEvents: validEvents,
            annotations: annotations,
            pricing: pricing
        )

        let primaryLimit = limitsByModel[session.primaryModel]
            ?? validEvents.lazy.compactMap { $0.contextWindowLimit ?? limitsByModel[$0.model] }.first

        var points: [ContextTrajectoryPoint] = []
        points.reserveCapacity(validEvents.count)

        var peakInput = 0
        var peakRatio: Double? = nil
        var compactionCount = 0

        for (idx, ev) in validEvents.enumerated() {
            let totalIn = ev.usage.totalInputTokens
            let cacheRead = min(totalIn, ev.usage.cacheReadTokens)
            let freshIn = max(0, totalIn - cacheRead)
            let limit: Int? = {
                if let custom = pricing.customContextWindowOverride(for: ev.model) {
                    return custom
                }
                return ev.contextWindowLimit ?? limitsByModel[ev.model] ?? primaryLimit
            }()
            let ratio: Double? = limit.flatMap { $0 > 0 ? Double(totalIn) / Double($0) : nil }
            let ann = annotations[idx]

            if ann.isDrop {
                compactionCount += 1
            }
            if totalIn > peakInput {
                peakInput = totalIn
            }
            if let ratio {
                if let currentPeak = peakRatio {
                    if ratio > currentPeak { peakRatio = ratio }
                } else {
                    peakRatio = ratio
                }
            }

            points.append(
                ContextTrajectoryPoint(
                    id: ev.id,
                    turnIndex: idx + 1,
                    timestamp: ev.timestamp,
                    model: ev.model,
                    totalInputTokens: totalIn,
                    cacheReadTokens: cacheRead,
                    freshInputTokens: freshIn,
                    outputTokens: ev.usage.outputTokens,
                    contextWindowLimit: limit,
                    fillRatio: ratio,
                    isCompactionDrop: ann.isDrop,
                    isCompactionCheckpoint: ann.isCheckpoint,
                    compactionTrigger: ann.trigger
                )
            )
        }

        return SessionContextTrajectory(
            points: points,
            primaryContextLimit: primaryLimit,
            peakInputTokens: peakInput,
            peakFillRatio: peakRatio,
            latestFillRatio: points.last?.fillRatio,
            compactionCount: compactionCount
        )
    }
}

// MARK: - Session Reader Analytics (Turn Grouping, Outline & Changed Files)

public struct SessionChangedFile: Identifiable, Hashable, Sendable {
    public var id: String { resolvedPath }
    /// Absolute path when resolvable (or raw relative path).
    public let resolvedPath: String
    /// Compact display path (relative to project root when inside it).
    public let displayPath: String
    public let fileName: String
    public let editCount: Int
    public let lastAction: String
    public let firstMessageId: String

    public init(
        resolvedPath: String,
        displayPath: String,
        fileName: String,
        editCount: Int,
        lastAction: String,
        firstMessageId: String
    ) {
        self.resolvedPath = resolvedPath
        self.displayPath = displayPath
        self.fileName = fileName
        self.editCount = editCount
        self.lastAction = lastAction
        self.firstMessageId = firstMessageId
    }
}

public struct SessionOutlineItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let turnIndex: Int
    public let promptPreview: String
    public let timestamp: Date?
    public let toolCallCount: Int
    public let errorCount: Int
    public let modifiedFileCount: Int

    public init(
        id: String,
        turnIndex: Int,
        promptPreview: String,
        timestamp: Date?,
        toolCallCount: Int,
        errorCount: Int,
        modifiedFileCount: Int
    ) {
        self.id = id
        self.turnIndex = turnIndex
        self.promptPreview = promptPreview
        self.timestamp = timestamp
        self.toolCallCount = toolCallCount
        self.errorCount = errorCount
        self.modifiedFileCount = modifiedFileCount
    }
}

public struct TurnWorkSummary: Hashable, Sendable {
    public let thinkingCount: Int
    public let toolCallCount: Int
    public let toolResultCount: Int
    public let errorCount: Int
    public let modifiedFileNames: [String]
    public let turnUsage: TokenUsage

    public var totalStepCount: Int {
        thinkingCount + toolCallCount
    }

    public var hasProcessSteps: Bool {
        thinkingCount > 0 || toolCallCount > 0 || toolResultCount > 0
    }

    public init(
        thinkingCount: Int,
        toolCallCount: Int,
        toolResultCount: Int,
        errorCount: Int,
        modifiedFileNames: [String],
        turnUsage: TokenUsage
    ) {
        self.thinkingCount = thinkingCount
        self.toolCallCount = toolCallCount
        self.toolResultCount = toolResultCount
        self.errorCount = errorCount
        self.modifiedFileNames = modifiedFileNames
        self.turnUsage = turnUsage
    }
}

public struct ConversationTurn: Identifiable, Hashable, Sendable {
    public let id: String
    public let turnIndex: Int
    public let userMessage: TranscriptMessage?
    /// Intermediate assistant steps, tool calls, tool outputs, and system notices belonging to this turn.
    public let processMessages: [TranscriptMessage]
    /// The concluding assistant response message (with text/attachments), if any.
    public let finalAssistantMessage: TranscriptMessage?
    /// All original messages belonging to this turn in chronological order.
    public let allMessages: [TranscriptMessage]
    public let summary: TurnWorkSummary

    public init(
        id: String,
        turnIndex: Int,
        userMessage: TranscriptMessage?,
        processMessages: [TranscriptMessage],
        finalAssistantMessage: TranscriptMessage?,
        allMessages: [TranscriptMessage],
        summary: TurnWorkSummary
    ) {
        self.id = id
        self.turnIndex = turnIndex
        self.userMessage = userMessage
        self.processMessages = processMessages
        self.finalAssistantMessage = finalAssistantMessage
        self.allMessages = allMessages
        self.summary = summary
    }

    /// Formats a clean Q&A Markdown excerpt for one-click single-turn copying.
    public func copyableQAMarkdown() -> String {
        var blocks: [String] = []
        if let userText = userMessage?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !userText.isEmpty {
            blocks.append("### 提问 (#\(turnIndex))\n\n\(userText)")
        }
        if let finalText = finalAssistantMessage?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !finalText.isEmpty {
            let modelSuffix = (finalAssistantMessage?.model).map { " (\($0))" } ?? ""
            blocks.append("### 回复\(modelSuffix)\n\n\(finalText)")
        }
        return blocks.joined(separator: "\n\n")
    }
}

public struct SessionReaderModel: Hashable, Sendable {
    public let turns: [ConversationTurn]
    public let outline: [SessionOutlineItem]
    public let changedFiles: [SessionChangedFile]
    public let totalToolCalls: Int
    public let totalErrors: Int

    public static let empty = SessionReaderModel(
        turns: [],
        outline: [],
        changedFiles: [],
        totalToolCalls: 0,
        totalErrors: 0
    )

    public init(
        turns: [ConversationTurn],
        outline: [SessionOutlineItem],
        changedFiles: [SessionChangedFile],
        totalToolCalls: Int,
        totalErrors: Int
    ) {
        self.turns = turns
        self.outline = outline
        self.changedFiles = changedFiles
        self.totalToolCalls = totalToolCalls
        self.totalErrors = totalErrors
    }

    public static func build(
        from transcript: SessionTranscript,
        projectPath: String? = nil
    ) -> SessionReaderModel {
        build(from: transcript.messages, projectPath: projectPath)
    }

    public static func build(
        from messages: [TranscriptMessage],
        projectPath: String? = nil
    ) -> SessionReaderModel {
        guard !messages.isEmpty else { return .empty }

        let normalizedProjectRoot: String? = {
            guard let raw = projectPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return nil
            }
            var expanded = (raw as NSString).expandingTildeInPath
            while expanded.count > 1 && expanded.hasSuffix("/") {
                expanded.removeLast()
            }
            return expanded
        }()

        // Step 1: Partition messages into turns starting on each `.user` message.
        var rawBuckets: [[TranscriptMessage]] = []
        var currentBucket: [TranscriptMessage] = []

        for msg in messages {
            if msg.role == .user && !currentBucket.isEmpty {
                rawBuckets.append(currentBucket)
                currentBucket = [msg]
            } else {
                currentBucket.append(msg)
            }
        }
        if !currentBucket.isEmpty {
            rawBuckets.append(currentBucket)
        }

        // Step 2: Analyze each turn + aggregate session-wide changed files.
        struct FileAccumulator {
            var resolvedPath: String
            var displayPath: String
            var fileName: String
            var editCount: Int
            var lastAction: String
            var firstMessageId: String
            var order: Int
        }
        var fileMap: [String: FileAccumulator] = [:]
        var nextFileOrder = 0

        var turns: [ConversationTurn] = []
        var outline: [SessionOutlineItem] = []
        var totalToolCalls = 0
        var totalErrors = 0

        for (idx, bucket) in rawBuckets.enumerated() {
            let turnIndex = idx + 1
            let userMsg = bucket.first?.role == .user ? bucket.first : nil
            let anchorId = userMsg?.id ?? bucket[0].id
            let rest = userMsg != nil ? Array(bucket.dropFirst()) : bucket

            // Pick the last assistant message that contains actual visible text or attachments as the final response.
            let finalIdx: Int? = rest.lastIndex { msg in
                msg.role == .assistant
                    && (!(msg.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                        || !msg.attachments.isEmpty)
            }
            let finalMsg = finalIdx.map { rest[$0] }

            var processMsgs: [TranscriptMessage] = []
            var thinkingCount = 0
            var toolCallCount = 0
            var toolResultCount = 0
            var errorCount = 0
            var turnUsage = TokenUsage.zero
            var turnFileNames: [String] = []
            var turnFileSeen = Set<String>()

            for (mIdx, msg) in rest.enumerated() {
                if let u = msg.usage {
                    turnUsage += u
                }

                let hasThinking = !(msg.thinking?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                if hasThinking {
                    thinkingCount += 1
                }
                if !msg.toolCalls.isEmpty {
                    toolCallCount += msg.toolCalls.count
                    for call in msg.toolCalls {
                        let touched = extractModifiedFiles(from: call, projectRoot: normalizedProjectRoot)
                        for item in touched {
                            if turnFileSeen.insert(item.resolvedPath).inserted {
                                turnFileNames.append(item.fileName)
                            }
                            if var acc = fileMap[item.resolvedPath] {
                                acc.editCount += 1
                                acc.lastAction = item.action
                                fileMap[item.resolvedPath] = acc
                            } else {
                                fileMap[item.resolvedPath] = FileAccumulator(
                                    resolvedPath: item.resolvedPath,
                                    displayPath: item.displayPath,
                                    fileName: item.fileName,
                                    editCount: 1,
                                    lastAction: item.action,
                                    firstMessageId: anchorId,
                                    order: nextFileOrder
                                )
                                nextFileOrder += 1
                            }
                        }
                    }
                }
                if let res = msg.toolResult {
                    toolResultCount += 1
                    if res.isError {
                        errorCount += 1
                    }
                }

                if mIdx == finalIdx {
                    // If the final assistant message also carries thinking or tool calls, keep a copy in processMessages
                    // stripped of its final body text so compact mode cleanly shows those steps inside the collapsible work bar.
                    if hasThinking || !msg.toolCalls.isEmpty {
                        processMsgs.append(
                            TranscriptMessage(
                                id: "\(msg.id)#work",
                                role: .assistant,
                                timestamp: msg.timestamp,
                                model: msg.model,
                                text: nil,
                                thinking: msg.thinking,
                                toolCalls: msg.toolCalls,
                                toolResult: nil,
                                attachments: [],
                                usage: nil,
                                durationSeconds: nil
                            )
                        )
                    }
                } else {
                    processMsgs.append(msg)
                }
            }

            totalToolCalls += toolCallCount
            totalErrors += errorCount

            let summary = TurnWorkSummary(
                thinkingCount: thinkingCount,
                toolCallCount: toolCallCount,
                toolResultCount: toolResultCount,
                errorCount: errorCount,
                modifiedFileNames: turnFileNames,
                turnUsage: turnUsage
            )

            turns.append(
                ConversationTurn(
                    id: anchorId,
                    turnIndex: turnIndex,
                    userMessage: userMsg,
                    processMessages: processMsgs,
                    finalAssistantMessage: finalMsg,
                    allMessages: bucket,
                    summary: summary
                )
            )

            let previewText: String = {
                if let uText = userMsg?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !uText.isEmpty {
                    return singleLinePreview(uText, maxChars: 72)
                }
                if let att = userMsg?.attachments.first {
                    return "[附件] \(att.title)"
                }
                if let fText = finalMsg?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !fText.isEmpty {
                    return singleLinePreview(fText, maxChars: 72)
                }
                return "第 \(turnIndex) 轮"
            }()

            outline.append(
                SessionOutlineItem(
                    id: anchorId,
                    turnIndex: turnIndex,
                    promptPreview: previewText,
                    timestamp: userMsg?.timestamp ?? finalMsg?.timestamp ?? bucket.first?.timestamp,
                    toolCallCount: toolCallCount,
                    errorCount: errorCount,
                    modifiedFileCount: turnFileNames.count
                )
            )
        }

        let changedFiles = fileMap.values
            .sorted { lhs, rhs in
                if lhs.editCount != rhs.editCount { return lhs.editCount > rhs.editCount }
                return lhs.order < rhs.order
            }
            .map {
                SessionChangedFile(
                    resolvedPath: $0.resolvedPath,
                    displayPath: $0.displayPath,
                    fileName: $0.fileName,
                    editCount: $0.editCount,
                    lastAction: $0.lastAction,
                    firstMessageId: $0.firstMessageId
                )
            }

        return SessionReaderModel(
            turns: turns,
            outline: outline,
            changedFiles: changedFiles,
            totalToolCalls: totalToolCalls,
            totalErrors: totalErrors
        )
    }

    // MARK: - Tool File Path Extraction

    private struct ExtractedFileTouch {
        let resolvedPath: String
        let displayPath: String
        let fileName: String
        let action: String
    }

    private static let editToolNames: Set<String> = [
        "edit", "edit_file", "multiedit", "multi_edit",
        "replace_file_content", "multi_replace_file_content",
        "str_replace", "str_replace_editor", "str_replace_based_edit_tool",
        "notebookedit", "notebook_edit"
    ]

    private static let writeToolNames: Set<String> = [
        "write", "write_file", "write_to_file", "create_file", "save_file"
    ]

    private static let patchToolNames: Set<String> = [
        "apply_patch", "patch_file", "apply_diff"
    ]

    private static let deleteToolNames: Set<String> = [
        "delete_file", "remove_file"
    ]

    private static func extractModifiedFiles(
        from call: ToolCallItem,
        projectRoot: String?
    ) -> [ExtractedFileTouch] {
        let toolLower = call.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .components(separatedBy: ":").last ?? call.name.lowercased()

        // Strip common MCP / namespace prefixes (e.g. `default_api:edit_file` -> `edit_file`)
        let cleanTool = toolLower.components(separatedBy: ".").last ?? toolLower

        let rawPaths: [(path: String, action: String)]
        if patchToolNames.contains(cleanTool) || cleanTool.contains("apply_patch") {
            rawPaths = extractPathsFromPatch(call.rawArguments)
        } else if editToolNames.contains(cleanTool) {
            rawPaths = extractPathFieldsFromJSON(call.rawArguments).map { ($0, "编辑") }
        } else if writeToolNames.contains(cleanTool) {
            rawPaths = extractPathFieldsFromJSON(call.rawArguments).map { ($0, "写入") }
        } else if deleteToolNames.contains(cleanTool) {
            rawPaths = extractPathFieldsFromJSON(call.rawArguments).map { ($0, "删除") }
        } else {
            return []
        }

        var results: [ExtractedFileTouch] = []
        var seen = Set<String>()
        for (raw, action) in rawPaths {
            guard let normalized = normalizeFilePath(raw, projectRoot: projectRoot),
                  seen.insert(normalized.resolved).inserted else {
                continue
            }
            results.append(
                ExtractedFileTouch(
                    resolvedPath: normalized.resolved,
                    displayPath: normalized.display,
                    fileName: normalized.fileName,
                    action: action
                )
            )
        }
        return results
    }

    private static func extractPathsFromPatch(_ rawArguments: String) -> [(path: String, action: String)] {
        var patchText = rawArguments
        if let data = rawArguments.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let s = (obj["patch"] as? String) ?? (obj["input"] as? String) ?? (obj["diff"] as? String) {
                patchText = s
            }
        }

        var found: [(String, String)] = []
        let prefixes: [(prefix: String, action: String)] = [
            ("*** Update File:", "编辑"),
            ("*** Add File:", "写入"),
            ("*** Delete File:", "删除"),
            ("*** Move to:", "移动"),
            ("+++ b/", "补丁")
        ]

        for rawLine in patchText.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            for rule in prefixes {
                if trimmed.hasPrefix(rule.prefix) {
                    let path = String(trimmed.dropFirst(rule.prefix.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !path.isEmpty && path != "/dev/null" {
                        found.append((path, rule.action))
                    }
                    break
                }
            }
        }
        return found
    }

    private static func extractPathFieldsFromJSON(_ rawArguments: String) -> [String] {
        let pathKeys = [
            "file_path", "path", "TargetFile", "target_file",
            "AbsolutePath", "absolute_path", "filePath",
            "notebook_path", "filename", "Path"
        ]

        if let data = rawArguments.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var paths: [String] = []
            for key in pathKeys {
                if let val = obj[key] as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    paths.append(val)
                }
            }
            if let files = obj["files"] as? [[String: Any]] {
                for item in files {
                    for key in pathKeys {
                        if let val = item[key] as? String, !val.isEmpty {
                            paths.append(val)
                        }
                    }
                }
            }
            if !paths.isEmpty {
                return paths
            }
        }

        // Regex fallback for truncated/non-strict JSON arguments
        let pattern = #""(?:file_path|path|TargetFile|target_file|AbsolutePath|filePath|Path)"\s*:\s*"([^"\\]+(?:\\.[^"\\]*)*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(rawArguments.startIndex..., in: rawArguments)
        return regex.matches(in: rawArguments, range: nsRange).compactMap { match in
            guard let range = Range(match.range(at: 1), in: rawArguments) else { return nil }
            let unescaped = String(rawArguments[range]).replacingOccurrences(of: "\\/", with: "/")
            return unescaped.isEmpty ? nil : unescaped
        }
    }

    private static func normalizeFilePath(
        _ raw: String,
        projectRoot: String?
    ) -> (resolved: String, display: String, fileName: String)? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("file://"), let url = URL(string: cleaned) {
            cleaned = url.path
        }
        guard !cleaned.isEmpty, cleaned != "/dev/null" else { return nil }

        let resolved: String
        if cleaned.hasPrefix("/") {
            resolved = (cleaned as NSString).standardizingPath
        } else if cleaned.hasPrefix("~/") {
            resolved = (cleaned as NSString).expandingTildeInPath
        } else if let root = projectRoot {
            resolved = ((root as NSString).appendingPathComponent(cleaned) as NSString).standardizingPath
        } else {
            resolved = cleaned
        }

        let display: String
        if let root = projectRoot, resolved.hasPrefix(root + "/") {
            display = String(resolved.dropFirst(root.count + 1))
        } else {
            display = resolved
        }

        let fileName = (display as NSString).lastPathComponent
        guard !fileName.isEmpty else { return nil }
        return (resolved, display, fileName)
    }

    private static func singleLinePreview(_ text: String, maxChars: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count <= maxChars { return collapsed }
        return String(collapsed.prefix(maxChars - 1)) + "…"
    }
}
