import Foundation

/// Parses OpenAI Codex CLI / Desktop rollout JSONL files under `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`.
public struct CodexParser: AgentSessionParser {
    public let source: AgentSource = .codex

    public init() {}

    public func discoverSessionFiles(in rootPaths: [String]) -> [DiscoveredSessionFile] {
        let fm = FileManager.default
        var results: [DiscoveredSessionFile] = []
        var seenPaths = Set<String>()

        for root in rootPaths {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { continue }
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension.lowercased() == "jsonl" else { continue }
                let path = fileURL.path
                guard !seenPaths.contains(path) else { continue }
                seenPaths.insert(path)

                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                let size = Int64(values?.fileSize ?? 0)
                guard size > 0 else { continue }
                let modifiedAt = values?.contentModificationDate ?? Date()

                let sessionIdHint = fileURL.deletingPathExtension().lastPathComponent
                results.append(
                    DiscoveredSessionFile(
                        source: .codex,
                        filePath: path,
                        fileSize: size,
                        modifiedAt: modifiedAt,
                        sessionIdHint: sessionIdHint
                    )
                )
            }
        }
        return results
    }

    public func parseSummary(file: DiscoveredSessionFile) throws -> SessionSummary? {
        var sessionId = file.sessionIdHint
        var parentSessionId: String? = nil
        var projectPath: String? = nil
        var gitBranch: String? = nil
        var currentModel = "codex"
        var firstUserPrompt: String? = nil
        var isSubagent = false

        var startedAt: Date? = nil
        var updatedAt: Date? = nil
        var messageCount = 0
        var toolCallCount = 0
        var toolCounts: [String: (calls: Int, errors: Int)] = [:]
        var toolKeyByCallId: [String: String] = [:]
        var invokedSkillsSet = Set<String>()
        var touchedFilesList: [String] = []
        var touchedFilesSet = Set<String>()

        // Codex `token_count` events report cumulative `total_token_usage` and per-turn `last_token_usage`.
        // We diff `total_token_usage` to avoid counting duplicate heartbeat events, and normalize
        // `cached_input_tokens` (which in OpenAI/Codex is a subset of `input_tokens`) into disjoint fresh vs cached input.
        var prevTotalInput = 0
        var prevTotalCached = 0
        var prevTotalOutput = 0
        var prevTotalReasoning = 0
        var hasSeenCumulative = false

        var usageEvents: [UsageEvent] = []
        var totalUsage = TokenUsage.zero
        var modelTokenTotals: [String: Int] = [:]
        var lastTriggerTimestamp: Date? = nil
        var firstOutputTimestamp: Date? = nil
        var currentEffort: String? = nil
        var lastContextWindowLimit: Int? = nil
        var pendingCompactionBeforeNextTurn = false

        try ParserUtilities.enumerateJSONLines(at: file.filePath) { lineIndex, json in
            let type = json["type"] as? String ?? ""
            let timestamp = ParserUtilities.parseDate(json["timestamp"])

            if let ts = timestamp {
                if startedAt == nil || ts < startedAt! { startedAt = ts }
                if updatedAt == nil || ts > updatedAt! { updatedAt = ts }
            }

            let payload = json["payload"] as? [String: Any] ?? [:]

            switch type {
            case "session_meta":
                if let id = payload["id"] as? String, !id.isEmpty { sessionId = id }
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty { projectPath = cwd }
                if let git = payload["git"] as? [String: Any], let branch = git["branch"] as? String, !branch.isEmpty {
                    gitBranch = branch
                }
                if let sourceObj = payload["source"] as? [String: Any], let sub = sourceObj["subagent"] {
                    isSubagent = true
                    if let subDict = sub as? [String: Any] {
                        if let spawn = subDict["thread_spawn"] as? [String: Any],
                           let pid = (spawn["parent_thread_id"] as? String) ?? (spawn["parent_id"] as? String), !pid.isEmpty {
                            parentSessionId = pid
                        } else if let pid = (subDict["parent_thread_id"] as? String) ?? (subDict["parent_session_id"] as? String), !pid.isEmpty {
                            parentSessionId = pid
                        }
                    }
                } else if let sourceStr = payload["source"] as? String, sourceStr.lowercased().contains("subagent") {
                    isSubagent = true
                }
                if parentSessionId == nil,
                   let pid = (payload["parent_session_id"] as? String) ?? (payload["parent_thread_id"] as? String) ?? (payload["forked_from_id"] as? String),
                   !pid.isEmpty {
                    parentSessionId = pid
                }
                if let model = payload["model"] as? String, !model.isEmpty {
                    currentModel = model
                }

            case "turn_context":
                if let ts = timestamp {
                    lastTriggerTimestamp = ts
                    firstOutputTimestamp = nil
                }
                if let model = payload["model"] as? String, !model.isEmpty {
                    currentModel = model
                }
                if let effort = payload["effort"] as? String, !effort.isEmpty {
                    currentEffort = effort.lowercased()
                } else if let collab = payload["collaboration_mode"] as? [String: Any],
                          let settings = collab["settings"] as? [String: Any],
                          let effort = settings["reasoning_effort"] as? String, !effort.isEmpty {
                    currentEffort = effort.lowercased()
                }
                if projectPath == nil, let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    projectPath = cwd
                }

            case "response_item":
                let itemType = payload["type"] as? String ?? ""
                if itemType == "message" {
                    let role = payload["role"] as? String ?? ""
                    if role == "assistant", firstOutputTimestamp == nil, let ts = timestamp {
                        firstOutputTimestamp = ts
                    }
                    if role == "user" || role == "assistant" {
                        let text = Self.extractMessageText(payload["content"])
                        if !text.isEmpty {
                            messageCount += 1
                            if role == "user", firstUserPrompt == nil, !Self.isSystemInjectedUserBlock(text) {
                                firstUserPrompt = text
                            }
                        }
                    }
                } else if itemType == "reasoning" {
                    if firstOutputTimestamp == nil, let ts = timestamp {
                        firstOutputTimestamp = ts
                    }
                } else if itemType == "function_call" || itemType == "custom_tool_call" || itemType == "web_search_call" {
                    if firstOutputTimestamp == nil, let ts = timestamp {
                        firstOutputTimestamp = ts
                    }
                    toolCallCount += 1
                    let rawName = (payload["name"] as? String) ?? (itemType == "web_search_call" ? "web_search" : "tool")
                    let rawArgs = payload["arguments"] ?? payload["input"]
                    let key = ParserUtilities.canonicalToolKey(rawName: rawName, arguments: rawArgs)
                    if let cid = payload["call_id"] as? String, !cid.isEmpty {
                        toolKeyByCallId[cid] = key
                    }
                    var entry = toolCounts[key] ?? (0, 0)
                    entry.calls += 1
                    toolCounts[key] = entry

                    if let skill = ParserUtilities.detectInvokedSkill(rawName: rawName, arguments: rawArgs) {
                        invokedSkillsSet.insert(skill)
                    }
                    if touchedFilesList.count < 64 {
                        for p in ParserUtilities.extractTouchedFilePaths(rawName: rawName, arguments: rawArgs) {
                            if touchedFilesSet.insert(p).inserted {
                                touchedFilesList.append(p)
                                if touchedFilesList.count >= 64 { break }
                            }
                        }
                    }
                } else if itemType == "function_call_output" || itemType == "custom_tool_call_output" {
                    if let ts = timestamp {
                        lastTriggerTimestamp = ts
                        firstOutputTimestamp = nil
                    }
                    let outputStr = (payload["output"] as? String) ?? ParserUtilities.stringifyJSON(payload["output"], pretty: false)
                    if ParserUtilities.looksLikeToolError(outputStr),
                       let cid = payload["call_id"] as? String,
                       let toolKey = toolKeyByCallId[cid] {
                        var entry = toolCounts[toolKey] ?? (0, 0)
                        entry.errors += 1
                        toolCounts[toolKey] = entry
                    }
                }

            case "event_msg":
                let eventType = payload["type"] as? String ?? ""
                if eventType == "user_message" {
                    if let ts = timestamp {
                        lastTriggerTimestamp = ts
                        firstOutputTimestamp = nil
                    }
                    if let msg = payload["message"] as? String, !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if firstUserPrompt == nil {
                            firstUserPrompt = msg
                        }
                    }
                } else if eventType == "context_compacted" || eventType == "compacted" {
                    pendingCompactionBeforeNextTurn = true
                } else if eventType == "token_count" {
                    guard let info = payload["info"] as? [String: Any] else { return }
                    let rawContextWindow = ParserUtilities.intValue(info["model_context_window"])
                    if rawContextWindow > 0 {
                        lastContextWindowLimit = rawContextWindow
                    }

                    var deltaRawInput = 0
                    var deltaCached = 0
                    var deltaOutput = 0
                    var deltaReasoning = 0

                    if let totalDict = info["total_token_usage"] as? [String: Any] {
                        let curInput = ParserUtilities.intValue(totalDict["input_tokens"])
                        let curCached = ParserUtilities.intValue(totalDict["cached_input_tokens"])
                        let curOutput = ParserUtilities.intValue(totalDict["output_tokens"])
                        let curReasoning = ParserUtilities.intValue(totalDict["reasoning_output_tokens"])

                        if !hasSeenCumulative {
                            hasSeenCumulative = true
                            deltaRawInput = curInput
                            deltaCached = curCached
                            deltaOutput = curOutput
                            deltaReasoning = curReasoning
                        } else if curInput >= prevTotalInput && curOutput >= prevTotalOutput {
                            deltaRawInput = curInput - prevTotalInput
                            deltaCached = max(0, curCached - prevTotalCached)
                            deltaOutput = curOutput - prevTotalOutput
                            deltaReasoning = max(0, curReasoning - prevTotalReasoning)
                        } else if let lastDict = info["last_token_usage"] as? [String: Any] {
                            // Fallback if cumulative counter reset mid-file
                            deltaRawInput = ParserUtilities.intValue(lastDict["input_tokens"])
                            deltaCached = ParserUtilities.intValue(lastDict["cached_input_tokens"])
                            deltaOutput = ParserUtilities.intValue(lastDict["output_tokens"])
                            deltaReasoning = ParserUtilities.intValue(lastDict["reasoning_output_tokens"])
                        } else {
                            // Cumulative counter reset without `last_token_usage`: treat new totals as this turn's usage
                            deltaRawInput = curInput
                            deltaCached = curCached
                            deltaOutput = curOutput
                            deltaReasoning = curReasoning
                        }

                        prevTotalInput = curInput
                        prevTotalCached = curCached
                        prevTotalOutput = curOutput
                        prevTotalReasoning = curReasoning
                    } else if let lastDict = info["last_token_usage"] as? [String: Any] {
                        deltaRawInput = ParserUtilities.intValue(lastDict["input_tokens"])
                        deltaCached = ParserUtilities.intValue(lastDict["cached_input_tokens"])
                        deltaOutput = ParserUtilities.intValue(lastDict["output_tokens"])
                        deltaReasoning = ParserUtilities.intValue(lastDict["reasoning_output_tokens"])
                    }

                    // Normalize: cached_input_tokens is a subset of input_tokens in Codex
                    let clampedCached = min(deltaRawInput, max(0, deltaCached))
                    let freshInput = max(0, deltaRawInput - clampedCached)
                    let turnUsage = TokenUsage(
                        inputTokens: freshInput,
                        cacheReadTokens: clampedCached,
                        cacheWriteTokens: 0,
                        outputTokens: max(0, deltaOutput),
                        reasoningTokens: max(0, deltaReasoning)
                    )

                    if !turnUsage.isZero {
                        totalUsage += turnUsage
                        modelTokenTotals[currentModel, default: 0] += turnUsage.totalTokens
                        let eventDate = timestamp ?? updatedAt ?? file.modifiedAt
                        let duration: Double? = lastTriggerTimestamp.flatMap { start in
                            let dt = eventDate.timeIntervalSince(start)
                            return (dt >= 0.4 && dt <= 240) ? dt : nil
                        }
                        let ttft: Double? = {
                            guard let start = lastTriggerTimestamp, let first = firstOutputTimestamp else { return nil }
                            let dt = first.timeIntervalSince(start)
                            guard dt >= 0.05 && dt <= 180 else { return nil }
                            if let dur = duration, dt > dur { return nil }
                            return dt
                        }()
                        if let ts = timestamp {
                            lastTriggerTimestamp = ts
                            firstOutputTimestamp = nil
                        }
                        let didCompact = pendingCompactionBeforeNextTurn
                        pendingCompactionBeforeNextTurn = false
                        usageEvents.append(
                            UsageEvent(
                                id: "\(source.rawValue):\(sessionId):\(lineIndex)",
                                timestamp: eventDate,
                                source: source,
                                sessionId: sessionId,
                                model: currentModel,
                                projectName: ParserUtilities.projectName(from: projectPath),
                                usage: turnUsage,
                                durationSeconds: duration,
                                ttftSeconds: ttft,
                                reasoningEffort: currentEffort ?? UsageEvent.splitModelAndEffort(currentModel).effort,
                                status: "success",
                                contextWindowLimit: rawContextWindow > 0 ? rawContextWindow : lastContextWindowLimit,
                                didCompactBefore: didCompact,
                                compactionTrigger: didCompact ? "auto" : nil
                            )
                        )
                    }
                }

            case "compacted":
                pendingCompactionBeforeNextTurn = true

            default:
                break
            }
        }

        if messageCount == 0 && usageEvents.isEmpty {
            return nil
        }

        let projectName = ParserUtilities.projectName(from: projectPath)
        // Backfill projectName on usageEvents in case session_meta appeared late or was parsed after
        if usageEvents.contains(where: { $0.projectName != projectName }) {
            for i in usageEvents.indices {
                usageEvents[i].projectName = projectName
            }
        }

        let orderedModels = modelTokenTotals
            .sorted { $0.value > $1.value }
            .map(\.key)
        let primaryModel = orderedModels.first ?? currentModel
        let rawTitle = firstUserPrompt ?? sessionId
        let title = ParserUtilities.cleanTitle(rawTitle)
        let preview = ParserUtilities.cleanTitle(firstUserPrompt ?? "", maxLength: 160)

        let sortedToolStats = toolCounts.map { SessionToolStat(name: $0.key, callCount: $0.value.calls, errorCount: $0.value.errors) }
            .sorted { lhs, rhs in
                if lhs.callCount != rhs.callCount { return lhs.callCount > rhs.callCount }
                return lhs.name < rhs.name
            }

        return SessionSummary(
            id: "\(source.rawValue):\(sessionId)",
            sessionId: sessionId,
            source: source,
            title: isSubagent && !title.hasPrefix("[Subagent]") ? "[Subagent] \(title)" : title,
            firstPromptPreview: preview,
            projectPath: projectPath,
            projectName: projectName,
            gitBranch: gitBranch,
            filePath: file.filePath,
            fileSize: file.fileSize,
            fileModifiedAt: file.modifiedAt,
            startedAt: startedAt ?? file.modifiedAt,
            updatedAt: updatedAt ?? file.modifiedAt,
            models: orderedModels.isEmpty ? [primaryModel] : orderedModels,
            primaryModel: primaryModel,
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
        var currentModel: String? = nil
        var toolNameByCallId: [String: String] = [:]
        var prevTotalInput = 0
        var prevTotalCached = 0
        var prevTotalOutput = 0
        var prevTotalReasoning = 0
        var hasSeenCumulative = false

        try ParserUtilities.enumerateJSONLines(at: filePath) { lineIndex, json in
            let type = json["type"] as? String ?? ""
            let timestamp = ParserUtilities.parseDate(json["timestamp"])
            let payload = json["payload"] as? [String: Any] ?? [:]

            switch type {
            case "turn_context":
                if let m = payload["model"] as? String, !m.isEmpty {
                    currentModel = m
                }

            case "response_item":
                let itemType = payload["type"] as? String ?? ""
                switch itemType {
                case "message":
                    let role = payload["role"] as? String ?? ""
                    let text = Self.extractMessageText(payload["content"])
                    let attachments = Self.extractMessageAttachments(payload["content"], lineIndex: lineIndex)
                    guard !text.isEmpty || !attachments.isEmpty else { return }

                    if role == "user" {
                        if Self.isSystemInjectedUserBlock(text) && attachments.isEmpty { return }
                        messages.append(
                            TranscriptMessage(
                                id: "m-\(lineIndex)",
                                role: .user,
                                timestamp: timestamp,
                                text: text.isEmpty ? nil : text,
                                attachments: attachments
                            )
                        )
                    } else if role == "assistant" {
                        messages.append(
                            TranscriptMessage(
                                id: "m-\(lineIndex)",
                                role: .assistant,
                                timestamp: timestamp,
                                model: currentModel,
                                text: text.isEmpty ? nil : text,
                                attachments: attachments
                            )
                        )
                    }

                case "reasoning":
                    let reasoningText = Self.extractReasoningText(payload)
                    guard !reasoningText.isEmpty else { return }
                    messages.append(
                        TranscriptMessage(
                            id: "r-\(lineIndex)",
                            role: .assistant,
                            timestamp: timestamp,
                            model: currentModel,
                            thinking: reasoningText
                        )
                    )

                case "function_call", "custom_tool_call":
                    let callId = (payload["call_id"] as? String) ?? "fc-\(lineIndex)"
                    let name = (payload["name"] as? String) ?? "tool"
                    toolNameByCallId[callId] = name
                    let rawArgVal = payload["arguments"] ?? payload["input"]
                    let rawArgs: String
                    if let str = rawArgVal as? String {
                        rawArgs = Self.prettyFormatIfJSON(str)
                    } else {
                        rawArgs = ParserUtilities.stringifyJSON(rawArgVal, pretty: true)
                    }
                    let item = ToolCallItem(
                        id: callId,
                        name: name,
                        argumentsPreview: ParserUtilities.previewString(rawArgs, maxLength: 120),
                        rawArguments: rawArgs
                    )
                    messages.append(
                        TranscriptMessage(
                            id: "tc-\(lineIndex)",
                            role: .assistant,
                            timestamp: timestamp,
                            model: currentModel,
                            toolCalls: [item]
                        )
                    )

                case "function_call_output", "custom_tool_call_output":
                    let callId = payload["call_id"] as? String
                    let output = (payload["output"] as? String) ?? ParserUtilities.stringifyJSON(payload["output"], pretty: true)
                    messages.append(
                        TranscriptMessage(
                            id: "to-\(lineIndex)",
                            role: .tool,
                            timestamp: timestamp,
                            toolResult: ToolResultItem(
                                callId: callId,
                                toolName: callId.flatMap { toolNameByCallId[$0] },
                                output: output,
                                isError: ParserUtilities.looksLikeToolError(output)
                            )
                        )
                    )

                default:
                    break
                }

            case "event_msg":
                let eventType = payload["type"] as? String ?? ""
                if eventType == "token_count", let info = payload["info"] as? [String: Any] {
                    var dIn = 0
                    var dCache = 0
                    var dOut = 0
                    var dReas = 0

                    if let totalDict = info["total_token_usage"] as? [String: Any] {
                        let curInput = ParserUtilities.intValue(totalDict["input_tokens"])
                        let curCached = ParserUtilities.intValue(totalDict["cached_input_tokens"])
                        let curOutput = ParserUtilities.intValue(totalDict["output_tokens"])
                        let curReasoning = ParserUtilities.intValue(totalDict["reasoning_output_tokens"])

                        if !hasSeenCumulative {
                            hasSeenCumulative = true
                            dIn = curInput
                            dCache = curCached
                            dOut = curOutput
                            dReas = curReasoning
                        } else if curInput >= prevTotalInput && curOutput >= prevTotalOutput {
                            dIn = curInput - prevTotalInput
                            dCache = max(0, curCached - prevTotalCached)
                            dOut = curOutput - prevTotalOutput
                            dReas = max(0, curReasoning - prevTotalReasoning)
                        } else if let lastDict = info["last_token_usage"] as? [String: Any] {
                            dIn = ParserUtilities.intValue(lastDict["input_tokens"])
                            dCache = ParserUtilities.intValue(lastDict["cached_input_tokens"])
                            dOut = ParserUtilities.intValue(lastDict["output_tokens"])
                            dReas = ParserUtilities.intValue(lastDict["reasoning_output_tokens"])
                        } else {
                            dIn = curInput
                            dCache = curCached
                            dOut = curOutput
                            dReas = curReasoning
                        }
                        prevTotalInput = curInput
                        prevTotalCached = curCached
                        prevTotalOutput = curOutput
                        prevTotalReasoning = curReasoning
                    } else if let lastDict = info["last_token_usage"] as? [String: Any] {
                        dIn = ParserUtilities.intValue(lastDict["input_tokens"])
                        dCache = ParserUtilities.intValue(lastDict["cached_input_tokens"])
                        dOut = ParserUtilities.intValue(lastDict["output_tokens"])
                        dReas = ParserUtilities.intValue(lastDict["reasoning_output_tokens"])
                    } else {
                        return
                    }

                    let clampedCache = min(dIn, max(0, dCache))
                    let turnUsage = TokenUsage(
                        inputTokens: max(0, dIn - clampedCache),
                        cacheReadTokens: clampedCache,
                        cacheWriteTokens: 0,
                        outputTokens: dOut,
                        reasoningTokens: dReas
                    )
                    if !turnUsage.isZero, let lastAssistantIdx = messages.lastIndex(where: { $0.role == .assistant }) {
                        if let existing = messages[lastAssistantIdx].usage {
                            messages[lastAssistantIdx].usage = existing + turnUsage
                        } else {
                            messages[lastAssistantIdx].usage = turnUsage
                        }
                    }
                }

            default:
                break
            }
        }

        return SessionTranscript(sessionId: sessionId, source: source, messages: messages)
    }

    private static func extractMessageAttachments(_ content: Any?, lineIndex: Int) -> [TranscriptAttachment] {
        guard let blocks = content as? [[String: Any]] else { return [] }
        var attachments: [TranscriptAttachment] = []
        for (idx, block) in blocks.enumerated() {
            let bType = block["type"] as? String ?? ""
            if bType == "input_image" || bType == "image" || bType == "local_image" {
                let raw = (block["image_url"] as? String)
                    ?? (block["path"] as? String)
                    ?? (block["url"] as? String)
                if let raw, !raw.isEmpty {
                    if let decoded = ParserUtilities.decodeDataURL(raw) {
                        attachments.append(
                            TranscriptAttachment(
                                id: "cx-img-\(lineIndex)-\(idx)",
                                kind: .image,
                                title: "图片 \(attachments.count + 1)",
                                mimeType: decoded.mimeType ?? "image/png",
                                inlineBase64Data: decoded.data,
                                fileSize: Int64(decoded.data.count)
                            )
                        )
                    } else {
                        attachments.append(
                            ParserUtilities.makeFileAttachment(
                                id: "cx-img-\(lineIndex)-\(idx)",
                                rawURIOrPath: raw,
                                mimeType: "image/png"
                            )
                        )
                    }
                }
            } else if bType == "input_file" || bType == "file" {
                let filename = (block["filename"] as? String) ?? (block["name"] as? String) ?? "文档附件"
                let raw = (block["file_url"] as? String) ?? (block["path"] as? String)
                if let raw, !raw.isEmpty {
                    attachments.append(
                        ParserUtilities.makeFileAttachment(
                            id: "cx-doc-\(lineIndex)-\(idx)",
                            rawURIOrPath: raw,
                            titleOverride: filename
                        )
                    )
                } else {
                    attachments.append(
                        TranscriptAttachment(
                            id: "cx-doc-\(lineIndex)-\(idx)",
                            kind: .document,
                            title: filename
                        )
                    )
                }
            }
        }
        return attachments
    }

    private static func extractMessageText(_ content: Any?) -> String {
        if let str = content as? String { return str.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let blocks = content as? [[String: Any]] {
            var parts: [String] = []
            for block in blocks {
                if let text = block["text"] as? String, !text.isEmpty {
                    parts.append(text)
                }
            }
            return parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func extractReasoningText(_ payload: [String: Any]) -> String {
        if let summary = payload["summary"] as? [[String: Any]] {
            let texts = summary.compactMap { $0["text"] as? String }.filter { !$0.isEmpty }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        }
        if let content = payload["content"] as? [[String: Any]] {
            let texts = content.compactMap { $0["text"] as? String }.filter { !$0.isEmpty }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        }
        return ""
    }

    private static func isSystemInjectedUserBlock(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("<environment_context>") ||
            trimmed.hasPrefix("<permissions instructions>") ||
            trimmed.hasPrefix("# AGENTS.md instructions") ||
            trimmed.hasPrefix("<INSTRUCTIONS>")
    }

    private static func prettyFormatIfJSON(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: []),
              JSONSerialization.isValidJSONObject(obj),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: pretty, encoding: .utf8) else {
            return raw
        }
        return str
    }
}
