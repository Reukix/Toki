import Foundation

/// Parses Google Antigravity (Desktop/IDE & CLI `agy`) local JSONL transcripts under:
/// - `~/.gemini/antigravity/brain/<conversation-id>/.system_generated/logs/transcript_full.jsonl` (or `transcript.jsonl`)
/// - `~/.gemini/antigravity-cli/brain/<conversation-id>/.system_generated/logs/transcript_full.jsonl` (or `transcript.jsonl`)
public struct AntigravityParser: AgentSessionParser {
    public let source: AgentSource = .antigravity

    public init() {}

    public func discoverSessionFiles(in rootPaths: [String]) -> [DiscoveredSessionFile] {
        let fm = FileManager.default
        var results: [DiscoveredSessionFile] = []
        var seenConversationIds = Set<String>()

        for root in rootPaths {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let children = try? fm.contentsOfDirectory(atPath: root) else { continue }

            for convId in children {
                guard !convId.hasPrefix("."), !seenConversationIds.contains(convId) else { continue }
                let convDir = (root as NSString).appendingPathComponent(convId)
                var childIsDir: ObjCBool = false
                guard fm.fileExists(atPath: convDir, isDirectory: &childIsDir), childIsDir.boolValue else { continue }

                let logsDir = (convDir as NSString).appendingPathComponent(".system_generated/logs")
                let fullPath = (logsDir as NSString).appendingPathComponent("transcript_full.jsonl")
                let compactPath = (logsDir as NSString).appendingPathComponent("transcript.jsonl")

                let chosenPath: String
                if fm.fileExists(atPath: fullPath) {
                    chosenPath = fullPath
                } else if fm.fileExists(atPath: compactPath) {
                    chosenPath = compactPath
                } else {
                    continue
                }

                guard let attrs = ParserUtilities.fileAttributes(at: chosenPath), attrs.size > 0 else { continue }
                seenConversationIds.insert(convId)

                let auxFingerprint: String? = {
                    guard let dbPath = AntigravityTelemetryReader.siblingDatabasePath(
                        forTranscriptPath: chosenPath,
                        conversationId: convId
                    ), let dbAttrs = ParserUtilities.fileAttributes(at: dbPath) else {
                        return nil
                    }
                    let walPath = dbPath + "-wal"
                    if let walAttrs = ParserUtilities.fileAttributes(at: walPath) {
                        return "\(dbAttrs.size):\(Int(dbAttrs.modifiedAt.timeIntervalSince1970))|\(walAttrs.size):\(Int(walAttrs.modifiedAt.timeIntervalSince1970))"
                    }
                    return "\(dbAttrs.size):\(Int(dbAttrs.modifiedAt.timeIntervalSince1970))"
                }()

                results.append(
                    DiscoveredSessionFile(
                        source: .antigravity,
                        filePath: chosenPath,
                        fileSize: attrs.size,
                        modifiedAt: attrs.modifiedAt,
                        sessionIdHint: convId,
                        auxiliaryFingerprint: auxFingerprint
                    )
                )
            }
        }
        return results
    }

    public func parseSummary(file: DiscoveredSessionFile) throws -> SessionSummary? {
        let sessionId = file.sessionIdHint
        var parentSessionId: String? = nil
        var firstUserPrompt: String? = nil
        var firstSubagentPrompt: String? = nil
        var hasUserInput = false
        var hasUserAttachments = false
        var hasParentSenderMessage = false
        var hasSendMessageTool = false
        var inferredProjectPath: String? = nil

        var startedAt: Date? = nil
        var updatedAt: Date? = nil
        var seenUserSteps = Set<Int>()
        var seenPlannerContentSteps = Set<Int>()
        var plannerToolsByStep: [Int: [String]] = [:]
        var toolErrorsByGenericStep: [Int: String] = [:]
        var invokedSkillsSet = Set<String>()
        var touchedFilesList: [String] = []
        var touchedFilesSet = Set<String>()
        var lastPlannerStepIndex: Int? = nil
        var lastPlannerToolKeys: [String] = []

        // Deduplicate by step_index in case a step was logged twice (e.g. RUNNING then DONE)
        struct StepUsage {
            var stepIndex: Int
            var timestamp: Date
            var model: String
            var usage: TokenUsage
            var durationSeconds: Double?
            var ttftSeconds: Double?
            var reasoningEffort: String?
            var status: String
            var responseId: String?
            var isCompactionCheckpoint: Bool
            var compactionTrigger: String?
        }
        var usageByStep: [Int: StepUsage] = [:]
        var modelByEnumId: [Int: String] = [:]
        var transcriptModelCounts: [String: Int] = [:]
        var pendingPlannerStepIndex: Int? = nil

        // Read optional sibling SQLite conversation telemetry (`conversations/<id>.db`, strictly read-only)
        // for exact TTFT, duration, and reasoning tokens without modifying or locking Antigravity's DB.
        let stepTelemetry: [Int: AntigravityStepTelemetry] = {
            guard let dbPath = AntigravityTelemetryReader.siblingDatabasePath(
                forTranscriptPath: file.filePath,
                conversationId: sessionId
            ) else {
                return [:]
            }
            return AntigravityTelemetryReader.readStepTelemetry(databasePath: dbPath)
        }()

        // Fast-skip bulky non-error `GENERIC` tool-output lines during summary scans when no pending planner
        // duration needs the next step's timestamp (eliminates ~70-85% of JSONSerialization work while still capturing tool errors).
        let shouldParseSummaryLine: (UnsafeBufferPointer<UInt8>) -> Bool = { bytes in
            if pendingPlannerStepIndex != nil {
                return true
            }
            if ParserUtilities.containsASCII(bytes, needle: "PLANNER_RESPONSE")
                || ParserUtilities.containsASCII(bytes, needle: "USER_INPUT")
                || ParserUtilities.containsASCII(bytes, needle: "SYSTEM_MESSAGE") {
                return true
            }
            if !lastPlannerToolKeys.isEmpty
                && ParserUtilities.containsASCII(bytes, needle: "GENERIC")
                && (ParserUtilities.containsASCII(bytes, needle: "exited with code")
                    || ParserUtilities.containsASCII(bytes, needle: "Exit code")
                    || ParserUtilities.containsASCII(bytes, needle: "exit code")
                    || ParserUtilities.containsASCII(bytes, needle: "Error")
                    || ParserUtilities.containsASCII(bytes, needle: "error")
                    || ParserUtilities.containsASCII(bytes, needle: "ERROR")
                    || ParserUtilities.containsASCII(bytes, needle: "failed")
                    || ParserUtilities.containsASCII(bytes, needle: "Failed")
                    || ParserUtilities.containsASCII(bytes, needle: "FAILED")
                    || ParserUtilities.containsASCII(bytes, needle: "fatal")
                    || ParserUtilities.containsASCII(bytes, needle: "Fatal")
                    || ParserUtilities.containsASCII(bytes, needle: "FATAL")
                    || ParserUtilities.containsASCII(bytes, needle: "denied")
                    || ParserUtilities.containsASCII(bytes, needle: "Denied")
                    || ParserUtilities.containsASCII(bytes, needle: "No such file")
                    || ParserUtilities.containsASCII(bytes, needle: "no such file")
                    || ParserUtilities.containsASCII(bytes, needle: "is_error")) {
                return true
            }
            return false
        }

        try ParserUtilities.enumerateJSONLines(at: file.filePath, lineFilter: shouldParseSummaryLine) { lineIndex, json in
            let type = json["type"] as? String ?? ""
            let stepIndex = (json["step_index"] as? Int) ?? lineIndex
            let timestamp = ParserUtilities.parseDate(json["created_at"])

            if let ts = timestamp {
                if startedAt == nil || ts < startedAt! { startedAt = ts }
                if updatedAt == nil || ts > updatedAt! { updatedAt = ts }
            }

            // If a non-user step immediately follows a PLANNER_RESPONSE, its `created_at` marks
            // when the planner finished generating and dispatched tools/next action.
            if let pendingIdx = pendingPlannerStepIndex, type != "PLANNER_RESPONSE" {
                if type != "USER_INPUT",
                   let ts = timestamp,
                   var prev = usageByStep[pendingIdx],
                   prev.durationSeconds == nil {
                    let dt = ts.timeIntervalSince(prev.timestamp)
                    if dt >= 0.4 && dt <= 300 {
                        prev.durationSeconds = dt
                        usageByStep[pendingIdx] = prev
                    }
                }
                pendingPlannerStepIndex = nil
            }

            if type == "USER_INPUT" {
                hasUserInput = true
                if let rawContent = json["content"] as? String {
                    let cleaned = Self.extractUserRequestText(rawContent)
                    if !cleaned.isEmpty {
                        seenUserSteps.insert(stepIndex)
                        if firstUserPrompt == nil {
                            firstUserPrompt = cleaned
                        }
                    }
                    if inferredProjectPath == nil {
                        inferredProjectPath = Self.inferWorkspacePath(from: rawContent)
                    }
                    if !hasUserAttachments && !Self.extractAttachments(from: json, rawContent: rawContent, stepIndex: stepIndex).isEmpty {
                        hasUserAttachments = true
                    }
                } else if !hasUserAttachments && !Self.extractAttachments(from: json, rawContent: "", stepIndex: stepIndex).isEmpty {
                    hasUserAttachments = true
                }
            } else if type == "SYSTEM_MESSAGE" {
                if let rawContent = json["content"] as? String {
                    if let subPrompt = Self.extractSubagentPrompt(from: rawContent) {
                        hasParentSenderMessage = true
                        if firstSubagentPrompt == nil {
                            firstSubagentPrompt = subPrompt
                        }
                        if parentSessionId == nil {
                            parentSessionId = Self.extractSubagentSenderId(from: rawContent)
                        }
                    }
                    if inferredProjectPath == nil {
                        inferredProjectPath = Self.inferWorkspacePath(from: rawContent)
                    }
                }
            } else if type == "GENERIC" {
                if let rawContent = json["content"] as? String,
                   !lastPlannerToolKeys.isEmpty,
                   ParserUtilities.looksLikeToolError(rawContent) {
                    let toolKey: String
                    if let baseStep = lastPlannerStepIndex {
                        let offset = stepIndex - baseStep - 1
                        if offset >= 0 && offset < lastPlannerToolKeys.count {
                            toolKey = lastPlannerToolKeys[offset]
                        } else {
                            toolKey = lastPlannerToolKeys[0]
                        }
                    } else {
                        toolKey = lastPlannerToolKeys[0]
                    }
                    toolErrorsByGenericStep[stepIndex] = toolKey
                }
            } else if type == "PLANNER_RESPONSE" {
                let model = (json["model"] as? String) ?? "gemini"
                let inputTokens = ParserUtilities.intValue(json["input_tokens"])
                let cacheRead = ParserUtilities.intValue(json["cache_read_tokens"])
                let cacheWrite = max(
                    ParserUtilities.intValue(json["cache_creation_tokens"]),
                    ParserUtilities.intValue(json["cache_write_tokens"])
                )
                let outputTokens = ParserUtilities.intValue(json["output_tokens"])
                let reasoningTokens = max(
                    ParserUtilities.intValue(json["reasoning_tokens"]),
                    ParserUtilities.intValue(json["thought_tokens"])
                )

                if let content = json["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    seenPlannerContentSteps.insert(stepIndex)
                }

                if let calls = json["tool_calls"] as? [[String: Any]] {
                    var stepToolKeys: [String] = []
                    stepToolKeys.reserveCapacity(calls.count)
                    for call in calls {
                        let rawName = (call["name"] as? String) ?? "tool"
                        let args = call["args"]
                        if rawName == "send_message" || rawName == "default_api:send_message" {
                            hasSendMessageTool = true
                        }
                        let key = ParserUtilities.canonicalToolKey(rawName: rawName, arguments: args)
                        stepToolKeys.append(key)

                        if let skill = ParserUtilities.detectInvokedSkill(rawName: rawName, arguments: args) {
                            invokedSkillsSet.insert(skill)
                        }
                        if touchedFilesList.count < 64 {
                            for p in ParserUtilities.extractTouchedFilePaths(rawName: rawName, arguments: args) {
                                if touchedFilesSet.insert(p).inserted {
                                    touchedFilesList.append(p)
                                    if touchedFilesList.count >= 64 { break }
                                }
                            }
                        }
                        if inferredProjectPath == nil,
                           let argsDict = args as? [String: Any],
                           let pathCandidate = Self.inferWorkspacePath(fromToolArgs: argsDict) {
                            inferredProjectPath = pathCandidate
                        }
                    }
                    plannerToolsByStep[stepIndex] = stepToolKeys
                    lastPlannerStepIndex = stepIndex
                    lastPlannerToolKeys = stepToolKeys
                } else {
                    if plannerToolsByStep[stepIndex] == nil {
                        lastPlannerStepIndex = nil
                        lastPlannerToolKeys = []
                    }
                }

                let rawStatus = (json["status"] as? String ?? "DONE").uppercased()
                let normalizedStatus: String
                if rawStatus.contains("ERR") || rawStatus.contains("FAIL") {
                    normalizedStatus = "error"
                } else if rawStatus.contains("CANCEL") || rawStatus.contains("ABORT") {
                    normalizedStatus = "cancelled"
                } else {
                    normalizedStatus = "success"
                }

                let telemetry = stepTelemetry[stepIndex]
                let mergedInput = max(inputTokens, telemetry?.inputTokens ?? 0)
                let mergedCacheRead = max(cacheRead, telemetry?.cacheReadTokens ?? 0)
                let mergedOutput = max(outputTokens, telemetry?.outputTokens ?? 0)
                let mergedReasoning = max(reasoningTokens, telemetry?.reasoningTokens ?? 0)
                let mergedCacheWrite = max(cacheWrite, telemetry?.cacheWriteTokens ?? 0)

                let stepUsage = TokenUsage(
                    inputTokens: mergedInput,
                    cacheReadTokens: mergedCacheRead,
                    cacheWriteTokens: mergedCacheWrite,
                    outputTokens: mergedOutput,
                    reasoningTokens: mergedReasoning
                )

                var explicitDuration: Double? = telemetry?.durationSeconds
                if explicitDuration == nil {
                    if let ms = json["duration_ms"] as? Double, ms > 0 {
                        explicitDuration = ms / 1000.0
                    } else if let ms = json["duration_ms"] as? Int, ms > 0 {
                        explicitDuration = Double(ms) / 1000.0
                    } else if let completed = ParserUtilities.parseDate(json["completed_at"]), let ts = timestamp {
                        let dt = completed.timeIntervalSince(ts)
                        if dt >= 0.4 && dt <= 300 { explicitDuration = dt }
                    }
                }

                let effort = UsageEvent.splitModelAndEffort(model).effort

                if !stepUsage.isZero {
                    if let enumId = telemetry?.modelEnumId, !model.isEmpty {
                        modelByEnumId[enumId] = model
                    }
                    transcriptModelCounts[model, default: 0] += 1
                    let isCheckpoint = telemetry?.stepType == 23
                    usageByStep[stepIndex] = StepUsage(
                        stepIndex: stepIndex,
                        timestamp: telemetry?.startAt ?? timestamp ?? updatedAt ?? file.modifiedAt,
                        model: model,
                        usage: stepUsage,
                        durationSeconds: explicitDuration,
                        ttftSeconds: telemetry?.ttftSeconds,
                        reasoningEffort: effort,
                        status: normalizedStatus,
                        responseId: telemetry?.responseId,
                        isCompactionCheckpoint: isCheckpoint,
                        compactionTrigger: isCheckpoint ? "auto" : nil
                    )
                    pendingPlannerStepIndex = explicitDuration == nil ? stepIndex : nil
                }
            }
        }

        // Merge DB-only usage steps (e.g. `step_type = 23` context-compaction / checkpoint summary calls)
        // recorded in `conversations/<id>.db` with real token usage but omitted from `PLANNER_RESPONSE` JSONL lines.
        if !stepTelemetry.isEmpty {
            let primaryTranscriptModel = transcriptModelCounts.max(by: { $0.value < $1.value })?.key ?? "gemini"
            let transcriptStepIndices = usageByStep.keys.sorted()

            for idx in stepTelemetry.keys.sorted() {
                guard usageByStep[idx] == nil,
                      let telemetry = stepTelemetry[idx],
                      telemetry.hasTokenUsage else {
                    continue
                }
                let dbUsage = TokenUsage(
                    inputTokens: telemetry.inputTokens ?? 0,
                    cacheReadTokens: telemetry.cacheReadTokens ?? 0,
                    cacheWriteTokens: telemetry.cacheWriteTokens ?? 0,
                    outputTokens: telemetry.outputTokens ?? 0,
                    reasoningTokens: telemetry.reasoningTokens ?? 0
                )
                guard !dbUsage.isZero else { continue }

                let resolvedModel: String = {
                    if let enumId = telemetry.modelEnumId, let mapped = modelByEnumId[enumId] {
                        return mapped
                    }
                    if let prevIdx = transcriptStepIndices.last(where: { $0 < idx }),
                       let prevModel = usageByStep[prevIdx]?.model {
                        return prevModel
                    }
                    return primaryTranscriptModel
                }()
                let ts = telemetry.startAt ?? updatedAt ?? file.modifiedAt
                if startedAt == nil || ts < startedAt! { startedAt = ts }
                if updatedAt == nil || ts > updatedAt! { updatedAt = ts }

                let isCheckpoint = telemetry.stepType == 23
                usageByStep[idx] = StepUsage(
                    stepIndex: idx,
                    timestamp: ts,
                    model: resolvedModel,
                    usage: dbUsage,
                    durationSeconds: telemetry.durationSeconds,
                    ttftSeconds: telemetry.ttftSeconds,
                    reasoningEffort: UsageEvent.splitModelAndEffort(resolvedModel).effort,
                    status: "success",
                    responseId: telemetry.responseId,
                    isCompactionCheckpoint: isCheckpoint,
                    compactionTrigger: isCheckpoint ? "auto" : nil
                )
            }
        }

        let messageCount = seenUserSteps.count + seenPlannerContentSteps.count
        var toolCallCount = 0
        var toolCounts: [String: (calls: Int, errors: Int)] = [:]
        for keys in plannerToolsByStep.values {
            toolCallCount += keys.count
            for key in keys {
                var entry = toolCounts[key] ?? (0, 0)
                entry.calls += 1
                toolCounts[key] = entry
            }
        }
        for key in toolErrorsByGenericStep.values {
            var entry = toolCounts[key] ?? (0, 0)
            entry.errors += 1
            toolCounts[key] = entry
        }

        let sortedSteps = usageByStep.values.sorted { $0.stepIndex < $1.stepIndex }
        if messageCount == 0 && sortedSteps.isEmpty {
            return nil
        }

        // Antigravity subagent conversations never contain USER_INPUT; they begin with a parent SYSTEM_MESSAGE
        // (`[Message] ... sender=<parent-uuid> ... content=...`) and report back via `send_message`.
        let isSubagent = !hasUserInput && (hasParentSenderMessage || hasSendMessageTool || firstUserPrompt == nil)

        let projectName = inferredProjectPath.map { ParserUtilities.projectName(from: $0) } ?? "Antigravity"

        var totalUsage = TokenUsage.zero
        var modelTokenTotals: [String: Int] = [:]
        var usageEvents: [UsageEvent] = []
        usageEvents.reserveCapacity(sortedSteps.count)

        for step in sortedSteps {
            totalUsage += step.usage
            modelTokenTotals[step.model, default: 0] += step.usage.totalTokens
            usageEvents.append(
                UsageEvent(
                    id: "\(source.rawValue):\(sessionId):\(step.stepIndex)",
                    timestamp: step.timestamp,
                    source: source,
                    sessionId: sessionId,
                    model: step.model,
                    projectName: projectName,
                    usage: step.usage,
                    durationSeconds: step.durationSeconds,
                    ttftSeconds: step.ttftSeconds,
                    reasoningEffort: step.reasoningEffort,
                    status: step.status,
                    responseId: step.responseId,
                    isCompactionCheckpoint: step.isCompactionCheckpoint,
                    compactionTrigger: step.compactionTrigger
                )
            )
        }

        let orderedModels = modelTokenTotals
            .sorted { $0.value > $1.value }
            .map(\.key)

        let title: String
        let preview: String
        if let prompt = firstUserPrompt, !prompt.isEmpty {
            title = ParserUtilities.cleanTitle(prompt)
            preview = ParserUtilities.cleanTitle(prompt, maxLength: 160)
        } else if isSubagent {
            if let subPrompt = firstSubagentPrompt, !subPrompt.isEmpty {
                let cleanedSub = ParserUtilities.cleanTitle(subPrompt, maxLength: 72)
                title = "[子代理] \(cleanedSub)"
                preview = ParserUtilities.cleanTitle(subPrompt, maxLength: 160)
            } else {
                title = "[子代理] \(sessionId.prefix(8))"
                preview = ""
            }
        } else if hasUserAttachments {
            title = "图片 / 附件会话"
            preview = ""
        } else {
            title = ParserUtilities.cleanTitle(sessionId)
            preview = ""
        }

        let sortedToolStats = toolCounts.map { SessionToolStat(name: $0.key, callCount: $0.value.calls, errorCount: $0.value.errors) }
            .sorted { lhs, rhs in
                if lhs.callCount != rhs.callCount { return lhs.callCount > rhs.callCount }
                return lhs.name < rhs.name
            }

        return SessionSummary(
            id: "\(source.rawValue):\(sessionId)",
            sessionId: sessionId,
            source: source,
            title: title,
            firstPromptPreview: preview,
            projectPath: inferredProjectPath,
            projectName: projectName,
            gitBranch: nil,
            filePath: file.filePath,
            fileSize: file.fileSize,
            fileModifiedAt: file.modifiedAt,
            auxiliaryFingerprint: file.auxiliaryFingerprint,
            startedAt: startedAt ?? file.modifiedAt,
            updatedAt: updatedAt ?? file.modifiedAt,
            models: orderedModels,
            primaryModel: orderedModels.first ?? "gemini",
            messageCount: messageCount,
            turnCount: usageEvents.count,
            toolCallCount: toolCallCount,
            isSubagent: isSubagent,
            parentSessionId: isSubagent ? parentSessionId : nil,
            toolStats: sortedToolStats,
            invokedSkills: invokedSkillsSet.sorted(),
            touchedFiles: touchedFilesList,
            totalUsage: totalUsage,
            usageEvents: usageEvents
        )
    }

    public func parseTranscript(filePath: String, sessionId: String) throws -> SessionTranscript {
        var messages: [TranscriptMessage] = []
        var messageIndexById: [String: Int] = [:]
        var lastToolNames: [String] = []
        var toolResultCursor = 0
        var pendingAssistantIndex: Int? = nil

        @discardableResult
        func upsertMessage(_ msg: TranscriptMessage) -> Int {
            if let existingIdx = messageIndexById[msg.id] {
                var updated = msg
                if updated.durationSeconds == nil {
                    updated.durationSeconds = messages[existingIdx].durationSeconds
                }
                messages[existingIdx] = updated
                return existingIdx
            }
            let idx = messages.count
            messages.append(msg)
            messageIndexById[msg.id] = idx
            return idx
        }

        try ParserUtilities.enumerateJSONLines(at: filePath) { lineIndex, json in
            let type = json["type"] as? String ?? ""
            let stepIndex = (json["step_index"] as? Int) ?? lineIndex
            let timestamp = ParserUtilities.parseDate(json["created_at"])

            if let idx = pendingAssistantIndex, type != "PLANNER_RESPONSE" {
                if type != "USER_INPUT",
                   let ts = timestamp,
                   let startTS = messages[idx].timestamp,
                   messages[idx].durationSeconds == nil {
                    let dt = ts.timeIntervalSince(startTS)
                    if dt >= 0.4 && dt <= 300 {
                        messages[idx].durationSeconds = dt
                    }
                }
                pendingAssistantIndex = nil
            }

            switch type {
            case "USER_INPUT":
                let rawContent = (json["content"] as? String) ?? ""
                let cleaned = Self.extractUserRequestText(rawContent)
                let attachments = Self.extractAttachments(from: json, rawContent: rawContent, stepIndex: stepIndex)
                if !cleaned.isEmpty || !attachments.isEmpty {
                    upsertMessage(
                        TranscriptMessage(
                            id: "ag-u-\(stepIndex)",
                            role: .user,
                            timestamp: timestamp,
                            text: cleaned.isEmpty ? nil : cleaned,
                            attachments: attachments
                        )
                    )
                }

            case "PLANNER_RESPONSE":
                let model = json["model"] as? String
                let content = (json["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let thinking = (json["thinking"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                var toolCalls: [ToolCallItem] = []
                if let calls = json["tool_calls"] as? [[String: Any]] {
                    lastToolNames = []
                    toolResultCursor = 0
                    for (idx, call) in calls.enumerated() {
                        let name = (call["name"] as? String) ?? "tool"
                        lastToolNames.append(name)
                        let rawArgs = ParserUtilities.stringifyJSON(call["args"], pretty: true)
                        let compactArgs = ParserUtilities.stringifyJSON(call["args"], pretty: false)
                        toolCalls.append(
                            ToolCallItem(
                                id: "ag-tc-\(stepIndex)-\(idx)",
                                name: name,
                                argumentsPreview: ParserUtilities.previewString(compactArgs, maxLength: 120),
                                rawArguments: rawArgs
                            )
                        )
                    }
                }

                let parsedUsage = TokenUsage(
                    inputTokens: ParserUtilities.intValue(json["input_tokens"]),
                    cacheReadTokens: ParserUtilities.intValue(json["cache_read_tokens"]),
                    cacheWriteTokens: max(
                        ParserUtilities.intValue(json["cache_creation_tokens"]),
                        ParserUtilities.intValue(json["cache_write_tokens"])
                    ),
                    outputTokens: ParserUtilities.intValue(json["output_tokens"]),
                    reasoningTokens: max(
                        ParserUtilities.intValue(json["reasoning_tokens"]),
                        ParserUtilities.intValue(json["thought_tokens"])
                    )
                )

                let plannerAttachments = Self.extractAttachments(from: json, rawContent: "", stepIndex: stepIndex)
                let hasVisible = !(content ?? "").isEmpty || !(thinking ?? "").isEmpty || !toolCalls.isEmpty || !plannerAttachments.isEmpty
                if hasVisible {
                    let storedIdx = upsertMessage(
                        TranscriptMessage(
                            id: "ag-a-\(stepIndex)",
                            role: .assistant,
                            timestamp: timestamp,
                            model: model,
                            text: (content?.isEmpty == false) ? content : nil,
                            thinking: (thinking?.isEmpty == false) ? thinking : nil,
                            toolCalls: toolCalls,
                            attachments: plannerAttachments,
                            usage: parsedUsage.isZero ? nil : parsedUsage
                        )
                    )
                    if !parsedUsage.isZero {
                        pendingAssistantIndex = storedIdx
                    }
                }

            case "GENERIC":
                if let rawContent = json["content"] as? String, !rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let toolName: String?
                    if let existingIdx = messageIndexById["ag-t-\(stepIndex)"] {
                        toolName = messages[existingIdx].toolResult?.toolName
                    } else if toolResultCursor < lastToolNames.count {
                        toolName = lastToolNames[toolResultCursor]
                        toolResultCursor += 1
                    } else {
                        toolName = nil
                    }
                    upsertMessage(
                        TranscriptMessage(
                            id: "ag-t-\(stepIndex)",
                            role: .tool,
                            timestamp: timestamp,
                            toolResult: ToolResultItem(
                                toolName: toolName,
                                output: rawContent,
                                isError: ParserUtilities.looksLikeToolError(rawContent)
                            )
                        )
                    )
                }

            case "SYSTEM_MESSAGE":
                if let rawContent = json["content"] as? String,
                   let subPrompt = Self.extractSubagentPrompt(from: rawContent),
                   !subPrompt.isEmpty {
                    upsertMessage(
                        TranscriptMessage(
                            id: "ag-sys-\(stepIndex)",
                            role: .system,
                            timestamp: timestamp,
                            text: subPrompt
                        )
                    )
                }

            default:
                break
            }
        }

        return SessionTranscript(sessionId: sessionId, source: source, messages: messages)
    }

    private static func extractAttachments(
        from json: [String: Any],
        rawContent: String,
        stepIndex: Int
    ) -> [TranscriptAttachment] {
        var attachments: [TranscriptAttachment] = []
        var seenPaths = Set<String>()

        func appendPath(_ rawPath: String, mimeType: String? = nil, title: String? = nil) {
            let normalized = ParserUtilities.normalizeLocalPath(rawPath)
            guard !normalized.isEmpty, !seenPaths.contains(normalized) else { return }
            seenPaths.insert(normalized)
            attachments.append(
                ParserUtilities.makeFileAttachment(
                    id: "ag-att-\(stepIndex)-\(attachments.count)",
                    rawURIOrPath: normalized,
                    mimeType: mimeType,
                    titleOverride: title
                )
            )
        }

        // 1. Structured `media` / `attachments` / `files` / `items` arrays on USER_INPUT
        for arrayKey in ["media", "attachments", "files", "context_items", "items"] {
            if let list = json[arrayKey] as? [[String: Any]] {
                for entry in list {
                    let mime = (entry["mime_type"] as? String) ?? (entry["mimeType"] as? String)
                    let title = (entry["name"] as? String) ?? (entry["title"] as? String) ?? (entry["filename"] as? String)
                    let uri = (entry["uri"] as? String)
                        ?? (entry["path"] as? String)
                        ?? (entry["file_path"] as? String)
                        ?? (entry["filePath"] as? String)
                        ?? (entry["url"] as? String)
                    if let uri, !uri.isEmpty {
                        if let decoded = ParserUtilities.decodeDataURL(uri) {
                            attachments.append(
                                TranscriptAttachment(
                                    id: "ag-att-\(stepIndex)-\(attachments.count)",
                                    kind: ParserUtilities.inferAttachmentKind(mimeType: decoded.mimeType ?? mime, pathOrName: title),
                                    title: title ?? "图片附件",
                                    mimeType: decoded.mimeType ?? mime,
                                    inlineBase64Data: decoded.data,
                                    fileSize: Int64(decoded.data.count)
                                )
                            )
                        } else {
                            appendPath(uri, mimeType: mime, title: title)
                        }
                    } else if let b64 = (entry["data"] as? String) ?? (entry["inline_data"] as? String),
                              let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
                        attachments.append(
                            TranscriptAttachment(
                                id: "ag-att-\(stepIndex)-\(attachments.count)",
                                kind: ParserUtilities.inferAttachmentKind(mimeType: mime, pathOrName: title),
                                title: title ?? "附件",
                                mimeType: mime,
                                inlineBase64Data: data,
                                fileSize: Int64(data.count)
                            )
                        )
                    }
                }
            } else if let paths = json[arrayKey] as? [String] {
                for p in paths where !p.isEmpty {
                    appendPath(p)
                }
            }
        }

        // 2. Fallback: extract uploaded/attached file bullet paths from <ADDITIONAL_METADATA> or <ATTACHED_FILES>
        let metadataBlocks = [
            ParserUtilities.extractXMLTagContent(rawContent, tag: "ADDITIONAL_METADATA"),
            ParserUtilities.extractXMLTagContent(rawContent, tag: "ATTACHED_FILES"),
            ParserUtilities.extractXMLTagContent(rawContent, tag: "USER_ATTACHMENTS")
        ].compactMap { $0 }

        for block in metadataBlocks {
            let lines = block.components(separatedBy: .newlines)
            var inUploadedSection = false
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let lower = trimmed.lowercased()
                if lower.contains("uploaded") || lower.contains("attached") || lower.contains("document") && trimmed.hasSuffix(":") {
                    inUploadedSection = true
                    continue
                }
                if trimmed.hasPrefix("- ") {
                    let candidate = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    // Extract path before any parenthetical note like `(/path/to/file.pdf)` or `/path/to/file.pdf (note)`
                    let pathToken = extractAbsolutePath(from: candidate)
                    if let pathToken, (inUploadedSection || pathToken.contains("/.user_uploaded/") || looksLikeDocumentOrImagePath(pathToken)) {
                        appendPath(pathToken)
                    }
                } else if trimmed.isEmpty {
                    inUploadedSection = false
                } else if let pathToken = extractMentionedFilePath(from: trimmed) {
                    appendPath(pathToken)
                }
            }
        }

        // 3. Also detect file references wrapped in markdown links `[name](file:///...)` inside USER_REQUEST
        if let userBody = ParserUtilities.extractXMLTagContent(rawContent, tag: "USER_REQUEST") {
            for path in extractFileURIs(from: userBody) {
                appendPath(path)
            }
        }

        return attachments
    }

    private static func extractAbsolutePath(from text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: CharacterSet(charactersIn: "`\"' "))
        if cleaned.hasPrefix("file://") {
            let token = cleaned.split(separator: " ", maxSplits: 1).first.map(String.init) ?? cleaned
            return ParserUtilities.normalizeLocalPath(token)
        }
        guard cleaned.hasPrefix("/") else { return nil }
        if FileManager.default.fileExists(atPath: cleaned) {
            return cleaned
        }
        if let parenRange = cleaned.range(of: " (") {
            let prefix = String(cleaned[..<parenRange.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "`\"' "))
            if !prefix.isEmpty { return prefix }
        }
        return cleaned
    }

    private static func extractMentionedFilePath(from line: String) -> String? {
        // Matches e.g. `Attached file: /Users/.../report.docx` or `File: file:///Users/...`
        let prefixes = ["Attached file:", "Uploaded file:", "Document:", "File:"]
        for p in prefixes {
            if let r = line.range(of: p, options: .caseInsensitive) {
                let tail = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if let path = extractAbsolutePath(from: tail) { return path }
            }
        }
        return nil
    }

    private static func extractFileURIs(from text: String) -> [String] {
        var found: [String] = []
        var searchStart = text.startIndex
        while let r = text.range(of: "file://", range: searchStart..<text.endIndex) {
            let tail = text[r.lowerBound...]
            let end = tail.firstIndex(where: { $0 == ")" || $0 == "\"" || $0 == "'" || $0 == " " || $0 == "\n" || $0 == "\r" || $0 == ">" }) ?? tail.endIndex
            let uri = String(tail[..<end])
            let normalized = ParserUtilities.normalizeLocalPath(uri)
            if !normalized.isEmpty { found.append(normalized) }
            searchStart = end
        }
        return found
    }

    private static func looksLikeDocumentOrImagePath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        let allowed: Set<String> = [
            "png", "jpg", "jpeg", "gif", "webp", "heic", "svg",
            "pdf", "doc", "docx", "ppt", "pptx", "xls", "xlsx",
            "md", "txt", "csv", "json", "rtf", "pages", "key", "numbers"
        ]
        return allowed.contains(ext)
    }

    private static func extractSubagentPrompt(from raw: String) -> String? {
        let block = ParserUtilities.extractXMLTagContent(raw, tag: "SYSTEM_MESSAGE") ?? raw
        guard block.contains("[Message]"), block.contains("sender=") else { return nil }
        if let contentRange = block.range(of: "content=") {
            let body = String(block[contentRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { return body }
        }
        return nil
    }

    private static func extractSubagentSenderId(from raw: String) -> String? {
        let block = ParserUtilities.extractXMLTagContent(raw, tag: "SYSTEM_MESSAGE") ?? raw
        guard let r = block.range(of: "sender=") else { return nil }
        let tail = block[r.upperBound...]
        let token = tail.prefix { !$0.isWhitespace && $0 != "," && $0 != "]" && $0 != ";" }
        let rawSender = String(token).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard !rawSender.isEmpty else { return nil }
        // Strip optional `/task-xx` suffix if present so we match the parent conversation UUID.
        if let slash = rawSender.firstIndex(of: "/") {
            let convId = String(rawSender[..<slash])
            return convId.isEmpty ? nil : convId
        }
        return rawSender
    }

    private static func extractUserRequestText(_ raw: String) -> String {
        if let inner = ParserUtilities.extractXMLTagContent(raw, tag: "USER_REQUEST") {
            return inner
        }
        return ParserUtilities.stripXMLTagBlocks(
            raw,
            tags: ["ADDITIONAL_METADATA", "USER_SETTINGS_CHANGE", "SYSTEM_MESSAGE"]
        )
    }

    private static func inferWorkspacePath(from text: String) -> String? {
        // Look for absolute macOS/Unix workspace paths referenced in prompts/metadata
        let markers = ["Active Workspaces:\n- ", "Workspace: ", "cwd: "]
        for marker in markers {
            if let range = text.range(of: marker) {
                let tail = text[range.upperBound...]
                let line = tail.prefix { $0 != "\n" && $0 != "\r" }.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("/") { return line }
            }
        }
        return nil
    }

    private static func inferWorkspacePath(fromToolArgs args: [String: Any]) -> String? {
        for key in ["Path", "path", "Cwd", "cwd", "Directory", "directory"] {
            if let raw = args[key] as? String {
                let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if cleaned.hasPrefix("/Users/") || cleaned.hasPrefix("/Volumes/") {
                    // Ignore internal .gemini/antigravity/brain paths
                    if cleaned.contains("/.gemini/antigravity/") { continue }
                    let url = URL(fileURLWithPath: cleaned)
                    return nearestProjectRoot(from: url) ?? url.deletingLastPathComponent().path
                }
            }
        }
        return nil
    }

    private static func nearestProjectRoot(from url: URL) -> String? {
        let fm = FileManager.default
        let markers = [".git", "Package.swift", "package.json", "Cargo.toml", "go.mod", "pyproject.toml"]
        var isDir: ObjCBool = false
        var current = fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            ? url
            : url.deletingLastPathComponent()

        for _ in 0..<8 {
            let path = current.path
            if path == "/" || path == "/Users" || path == NSHomeDirectory() { break }
            for marker in markers {
                if fm.fileExists(atPath: current.appendingPathComponent(marker).path) {
                    return path
                }
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return nil
    }
}
