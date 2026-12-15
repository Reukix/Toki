import Foundation

/// Parses Claude Code local JSONL transcripts stored under `~/.claude/projects/<encoded-project>/<session>.jsonl`.
public struct ClaudeCodeParser: AgentSessionParser {
    public let source: AgentSource = .claudeCode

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
                let fileName = fileURL.lastPathComponent
                if fileName == "history.jsonl" { continue }

                let path = fileURL.path
                guard !seenPaths.contains(path) else { continue }
                seenPaths.insert(path)

                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                let size = Int64(values?.fileSize ?? 0)
                guard size > 0 else { continue }
                let modifiedAt = values?.contentModificationDate ?? Date()

                // Relative path structure: <encoded-project>/<session>.jsonl or <encoded-project>/<parent>/subagents/agent-xxx.jsonl
                let normalizedRoot = rootURL.path
                let rootPrefix = normalizedRoot.hasSuffix("/") ? normalizedRoot : normalizedRoot + "/"
                let relPath = path.hasPrefix(rootPrefix) ? String(path.dropFirst(rootPrefix.count)) : fileName
                let components = relPath.split(separator: "/").map(String.init)
                let projectHint = components.first.map(ParserUtilities.decodeClaudeProjectFolder)
                let isSubagent = components.contains("subagents") || fileName.hasPrefix("agent-")
                let sessionIdHint = fileURL.deletingPathExtension().lastPathComponent

                results.append(
                    DiscoveredSessionFile(
                        source: .claudeCode,
                        filePath: path,
                        fileSize: size,
                        modifiedAt: modifiedAt,
                        sessionIdHint: sessionIdHint,
                        projectHint: projectHint,
                        isSubagentHint: isSubagent
                    )
                )
            }
        }
        return results
    }

    public func parseSummary(file: DiscoveredSessionFile) throws -> SessionSummary? {
        var sessionId = file.sessionIdHint
        var parentSessionId: String? = nil
        if file.isSubagentHint {
            // Path pattern: .../<encoded-project>/<parent-session-id>/subagents/agent-xxx.jsonl
            let comps = (file.filePath as NSString).pathComponents
            if let subIdx = comps.lastIndex(of: "subagents"), subIdx > 0 {
                let candidate = comps[subIdx - 1]
                if !candidate.isEmpty && !candidate.hasPrefix("-") {
                    parentSessionId = candidate
                }
            }
        }
        var projectPath: String? = nil
        var gitBranch: String? = nil
        var summaryTitle: String? = nil
        var firstUserPrompt: String? = nil
        var isSidechain = file.isSubagentHint

        var startedAt: Date? = nil
        var updatedAt: Date? = nil
        var messageCount = 0
        var toolCallCount = 0
        var toolCounts: [String: (calls: Int, errors: Int)] = [:]
        var toolKeyByCallId: [String: String] = [:]
        var invokedSkillsSet = Set<String>()
        var touchedFilesList: [String] = []
        var touchedFilesSet = Set<String>()

        // Deduplicate streaming assistant chunks by `message.id:requestId`, preserving the largest token snapshot.
        struct PendingTurn {
            var id: String
            var firstTimestamp: Date
            var timestamp: Date
            var triggerTimestamp: Date?
            var model: String
            var usage: TokenUsage
            var order: Int
            var didCompactBefore: Bool
            var compactionTrigger: String?
            var preCompactionTokens: Int?
        }
        var turnOrder = 0
        var turnsByKey: [String: PendingTurn] = [:]
        var seenAssistantMsgIds = Set<String>()
        var seenToolUseIds = Set<String>()
        var lastTriggerTimestamp: Date? = nil
        var pendingCompactionBeforeNextTurn = false
        var pendingCompactionTrigger: String? = nil
        var pendingPreCompactionTokens: Int? = nil

        try ParserUtilities.enumerateJSONLines(at: file.filePath) { lineIndex, json in
            let type = json["type"] as? String ?? ""
            let timestamp = ParserUtilities.parseDate(json["timestamp"])

            if let ts = timestamp {
                if startedAt == nil || ts < startedAt! { startedAt = ts }
                if updatedAt == nil || ts > updatedAt! { updatedAt = ts }
            }

            if let sidechain = json["isSidechain"] as? Bool, sidechain {
                isSidechain = true
            }
            if let sid = json["sessionId"] as? String, !sid.isEmpty {
                if file.isSubagentHint || isSidechain {
                    if parentSessionId == nil && sid != file.sessionIdHint {
                        parentSessionId = sid
                    }
                } else {
                    sessionId = sid
                }
            }
            if projectPath == nil, let cwd = json["cwd"] as? String, !cwd.isEmpty {
                projectPath = cwd
            }
            if gitBranch == nil, let branch = json["gitBranch"] as? String, !branch.isEmpty {
                gitBranch = branch
            }

            if type == "summary" {
                if let text = json["summary"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    summaryTitle = text
                }
                return
            }

            if type == "system" {
                let subtype = (json["subtype"] as? String) ?? ""
                if subtype == "compact_boundary" {
                    pendingCompactionBeforeNextTurn = true
                    if let meta = json["compactMetadata"] as? [String: Any] {
                        if let trigger = meta["trigger"] as? String, !trigger.isEmpty {
                            pendingCompactionTrigger = trigger.lowercased()
                        }
                        let preTok = ParserUtilities.intValue(meta["preTokens"] ?? meta["pre_tokens"])
                        if preTok > 0 {
                            pendingPreCompactionTokens = preTok
                        }
                    }
                }
                return
            }

            if type == "user" {
                if let ts = timestamp { lastTriggerTimestamp = ts }
                let message = json["message"] as? [String: Any]
                if let blocks = message?["content"] as? [[String: Any]] {
                    for block in blocks where (block["type"] as? String) == "tool_result" {
                        if (block["is_error"] as? Bool) == true,
                           let toolUseId = block["tool_use_id"] as? String,
                           let toolKey = toolKeyByCallId[toolUseId] {
                            var entry = toolCounts[toolKey] ?? (0, 0)
                            entry.errors += 1
                            toolCounts[toolKey] = entry
                        }
                    }
                }
                let extracted = Self.extractUserPrompt(from: message?["content"])
                if let text = extracted, !text.isEmpty {
                    messageCount += 1
                    if firstUserPrompt == nil {
                        firstUserPrompt = text
                    }
                }
                return
            }

            if type == "assistant", let message = json["message"] as? [String: Any] {
                let msgId = message["id"] as? String
                let reqId = json["requestId"] as? String
                let modelRaw = (message["model"] as? String) ?? ""

                if let contentBlocks = message["content"] as? [[String: Any]] {
                    for (bIdx, block) in contentBlocks.enumerated() {
                        if (block["type"] as? String) == "tool_use" {
                            let callId: String
                            if let cid = block["id"] as? String, !cid.isEmpty {
                                callId = cid
                            } else {
                                callId = "\(msgId ?? "line-\(lineIndex)"):\(bIdx)"
                            }
                            if seenToolUseIds.insert(callId).inserted {
                                toolCallCount += 1
                                let rawName = (block["name"] as? String) ?? "tool"
                                let input = block["input"]
                                let key = ParserUtilities.canonicalToolKey(rawName: rawName, arguments: input)
                                toolKeyByCallId[callId] = key
                                var entry = toolCounts[key] ?? (0, 0)
                                entry.calls += 1
                                toolCounts[key] = entry

                                if let skill = ParserUtilities.detectInvokedSkill(rawName: rawName, arguments: input) {
                                    invokedSkillsSet.insert(skill)
                                }
                                if touchedFilesList.count < 64 {
                                    for p in ParserUtilities.extractTouchedFilePaths(rawName: rawName, arguments: input) {
                                        if touchedFilesSet.insert(p).inserted {
                                            touchedFilesList.append(p)
                                            if touchedFilesList.count >= 64 { break }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if let msgId, !msgId.isEmpty {
                    if !seenAssistantMsgIds.contains(msgId) {
                        seenAssistantMsgIds.insert(msgId)
                        messageCount += 1
                    }
                } else {
                    messageCount += 1
                }

                // Parse token usage if present and not synthetic placeholder
                if let usageDict = message["usage"] as? [String: Any],
                   !modelRaw.isEmpty,
                   modelRaw != "<synthetic>" {
                    let inputTokens = ParserUtilities.intValue(usageDict["input_tokens"])
                    let cacheRead = ParserUtilities.intValue(usageDict["cache_read_input_tokens"])
                    let cacheWrite = ParserUtilities.intValue(usageDict["cache_creation_input_tokens"])
                    let outputTokens = ParserUtilities.intValue(usageDict["output_tokens"])
                    let usage = TokenUsage(
                        inputTokens: inputTokens,
                        cacheReadTokens: cacheRead,
                        cacheWriteTokens: cacheWrite,
                        outputTokens: outputTokens
                    )

                    if !usage.isZero {
                        let dedupKey: String
                        if let msgId, !msgId.isEmpty, let reqId, !reqId.isEmpty {
                            dedupKey = "\(msgId):\(reqId)"
                        } else if let msgId, !msgId.isEmpty {
                            dedupKey = msgId
                        } else if let reqId, !reqId.isEmpty {
                            dedupKey = reqId
                        } else {
                            dedupKey = "line-\(lineIndex)"
                        }

                        let eventDate = timestamp ?? updatedAt ?? file.modifiedAt
                        if var existing = turnsByKey[dedupKey] {
                            // Streaming updates monotonically increase token counts; keep highest values
                            existing.usage = TokenUsage(
                                inputTokens: max(existing.usage.inputTokens, usage.inputTokens),
                                cacheReadTokens: max(existing.usage.cacheReadTokens, usage.cacheReadTokens),
                                cacheWriteTokens: max(existing.usage.cacheWriteTokens, usage.cacheWriteTokens),
                                outputTokens: max(existing.usage.outputTokens, usage.outputTokens)
                            )
                            if eventDate < existing.firstTimestamp {
                                existing.firstTimestamp = eventDate
                            }
                            if eventDate > existing.timestamp {
                                existing.timestamp = eventDate
                            }
                            turnsByKey[dedupKey] = existing
                        } else {
                            turnsByKey[dedupKey] = PendingTurn(
                                id: dedupKey,
                                firstTimestamp: eventDate,
                                timestamp: eventDate,
                                triggerTimestamp: lastTriggerTimestamp,
                                model: modelRaw,
                                usage: usage,
                                order: turnOrder,
                                didCompactBefore: pendingCompactionBeforeNextTurn,
                                compactionTrigger: pendingCompactionTrigger,
                                preCompactionTokens: pendingPreCompactionTokens
                            )
                            pendingCompactionBeforeNextTurn = false
                            pendingCompactionTrigger = nil
                            pendingPreCompactionTokens = nil
                            turnOrder += 1
                        }
                    }
                }
            }
        }

        let sortedTurns = turnsByKey.values.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
            return lhs.order < rhs.order
        }

        if messageCount == 0 && sortedTurns.isEmpty {
            return nil
        }

        let effectiveProjectPath = projectPath ?? file.projectHint
        let projectName = ParserUtilities.projectName(from: effectiveProjectPath)

        // Subagents/sidechains can share a parent's sessionId or reuse identical filenames across different parents,
        // so derive the unique session key BEFORE building usageEvents (keeping UsageEvent.sessionId == SessionSummary.sessionId).
        let uniqueSessionKey: String = {
            if file.isSubagentHint || isSidechain {
                if let parent = parentSessionId, !parent.isEmpty, parent != file.sessionIdHint {
                    return "\(parent):\(file.sessionIdHint)"
                }
                if sessionId != file.sessionIdHint {
                    return "\(sessionId):\(file.sessionIdHint)"
                }
                return file.sessionIdHint
            }
            return sessionId
        }()

        var totalUsage = TokenUsage.zero
        var modelCounts: [String: Int] = [:]
        var usageEvents: [UsageEvent] = []
        usageEvents.reserveCapacity(sortedTurns.count)

        for turn in sortedTurns {
            totalUsage += turn.usage
            modelCounts[turn.model, default: 0] += turn.usage.totalTokens
            let streamDT = turn.timestamp.timeIntervalSince(turn.firstTimestamp)
            let ttft: Double?
            if let trigger = turn.triggerTimestamp {
                let firstDT = turn.firstTimestamp.timeIntervalSince(trigger)
                ttft = (firstDT >= 0.05 && firstDT <= 180) ? firstDT : nil
            } else {
                ttft = nil
            }

            let duration: Double?
            if let trigger = turn.triggerTimestamp {
                let waitDT = turn.timestamp.timeIntervalSince(trigger)
                if waitDT >= 0.4 && waitDT <= 300 {
                    duration = waitDT
                } else if streamDT >= 0.4 && streamDT <= 300 {
                    duration = streamDT
                } else {
                    duration = nil
                }
            } else if streamDT >= 0.4 && streamDT <= 300 {
                duration = streamDT
            } else {
                duration = nil
            }

            let validatedTTFT: Double? = {
                guard let t = ttft, let d = duration, t <= d else { return nil }
                return t
            }()

            usageEvents.append(
                UsageEvent(
                    id: "\(source.rawValue):\(uniqueSessionKey):\(turn.id)",
                    timestamp: turn.timestamp,
                    source: source,
                    sessionId: uniqueSessionKey,
                    model: turn.model,
                    projectName: projectName,
                    usage: turn.usage,
                    durationSeconds: duration,
                    ttftSeconds: validatedTTFT,
                    reasoningEffort: UsageEvent.splitModelAndEffort(turn.model).effort,
                    status: "success",
                    didCompactBefore: turn.didCompactBefore,
                    compactionTrigger: turn.compactionTrigger,
                    preCompactionTokens: turn.preCompactionTokens
                )
            )
        }

        let orderedModels = modelCounts
            .sorted { $0.value > $1.value }
            .map(\.key)

        let rawTitle = summaryTitle ?? firstUserPrompt ?? sessionId
        let title = ParserUtilities.cleanTitle(rawTitle)
        let preview = ParserUtilities.cleanTitle(firstUserPrompt ?? summaryTitle ?? "", maxLength: 160)
        let finalStarted = startedAt ?? file.modifiedAt
        let finalUpdated = updatedAt ?? file.modifiedAt

        let sortedToolStats = toolCounts.map { SessionToolStat(name: $0.key, callCount: $0.value.calls, errorCount: $0.value.errors) }
            .sorted { lhs, rhs in
                if lhs.callCount != rhs.callCount { return lhs.callCount > rhs.callCount }
                return lhs.name < rhs.name
            }

        return SessionSummary(
            id: "\(source.rawValue):\(uniqueSessionKey)",
            sessionId: uniqueSessionKey,
            source: source,
            title: isSidechain && !title.hasPrefix("[Subagent]") ? "[Subagent] \(title)" : title,
            firstPromptPreview: preview,
            projectPath: effectiveProjectPath,
            projectName: projectName,
            gitBranch: gitBranch,
            filePath: file.filePath,
            fileSize: file.fileSize,
            fileModifiedAt: file.modifiedAt,
            startedAt: finalStarted,
            updatedAt: finalUpdated,
            models: orderedModels,
            primaryModel: orderedModels.first ?? "claude",
            messageCount: messageCount,
            turnCount: usageEvents.count,
            toolCallCount: toolCallCount,
            isSubagent: isSidechain,
            parentSessionId: isSidechain ? parentSessionId : nil,
            toolStats: sortedToolStats,
            invokedSkills: invokedSkillsSet.sorted(),
            touchedFiles: touchedFilesList,
            totalUsage: totalUsage,
            usageEvents: usageEvents
        )
    }

    public func parseTranscript(filePath: String, sessionId: String) throws -> SessionTranscript {
        var messages: [TranscriptMessage] = []
        var assistantIndexById: [String: Int] = [:]
        var toolNameById: [String: String] = [:]

        try ParserUtilities.enumerateJSONLines(at: filePath) { lineIndex, json in
            let type = json["type"] as? String ?? ""
            let timestamp = ParserUtilities.parseDate(json["timestamp"])

            if type == "user", let message = json["message"] as? [String: Any] {
                if let strContent = message["content"] as? String {
                    let cleaned = Self.cleanSystemReminders(strContent)
                    if !cleaned.isEmpty {
                        messages.append(
                            TranscriptMessage(
                                id: "u-\(lineIndex)",
                                role: .user,
                                timestamp: timestamp,
                                text: cleaned
                            )
                        )
                    }
                } else if let blocks = message["content"] as? [[String: Any]] {
                    var textParts: [String] = []
                    var attachments: [TranscriptAttachment] = []
                    for (idx, block) in blocks.enumerated() {
                        let bType = block["type"] as? String ?? ""
                        if bType == "text", let t = block["text"] as? String {
                            let cleaned = Self.cleanSystemReminders(t)
                            if !cleaned.isEmpty { textParts.append(cleaned) }
                        } else if bType == "image", let src = block["source"] as? [String: Any] {
                            let mediaType = (src["media_type"] as? String) ?? "image/png"
                            if let b64 = src["data"] as? String,
                               let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
                                attachments.append(
                                    TranscriptAttachment(
                                        id: "cl-img-\(lineIndex)-\(idx)",
                                        kind: .image,
                                        title: "图片 \(attachments.count + 1)",
                                        mimeType: mediaType,
                                        inlineBase64Data: data,
                                        fileSize: Int64(data.count)
                                    )
                                )
                            } else if let path = (src["file_path"] as? String) ?? (src["url"] as? String) {
                                attachments.append(
                                    ParserUtilities.makeFileAttachment(
                                        id: "cl-img-\(lineIndex)-\(idx)",
                                        rawURIOrPath: path,
                                        mimeType: mediaType
                                    )
                                )
                            }
                        } else if bType == "document" {
                            let title = (block["title"] as? String) ?? "文档附件"
                            let src = block["source"] as? [String: Any]
                            let mediaType = src?["media_type"] as? String
                            if let path = (src?["file_path"] as? String) ?? (src?["url"] as? String) {
                                attachments.append(
                                    ParserUtilities.makeFileAttachment(
                                        id: "cl-doc-\(lineIndex)-\(idx)",
                                        rawURIOrPath: path,
                                        mimeType: mediaType,
                                        titleOverride: title
                                    )
                                )
                            } else if let b64 = src?["data"] as? String,
                                      let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
                                attachments.append(
                                    TranscriptAttachment(
                                        id: "cl-doc-\(lineIndex)-\(idx)",
                                        kind: .document,
                                        title: title,
                                        mimeType: mediaType,
                                        inlineBase64Data: data,
                                        fileSize: Int64(data.count)
                                    )
                                )
                            } else {
                                attachments.append(
                                    TranscriptAttachment(
                                        id: "cl-doc-\(lineIndex)-\(idx)",
                                        kind: .document,
                                        title: title,
                                        mimeType: mediaType
                                    )
                                )
                            }
                        } else if bType == "tool_result" {
                            let toolUseId = block["tool_use_id"] as? String
                            let isError = block["is_error"] as? Bool ?? false
                            let output = Self.extractToolResultText(block["content"])
                            messages.append(
                                TranscriptMessage(
                                    id: "tr-\(lineIndex)-\(idx)",
                                    role: .tool,
                                    timestamp: timestamp,
                                    toolResult: ToolResultItem(
                                        callId: toolUseId,
                                        toolName: toolUseId.flatMap { toolNameById[$0] },
                                        output: output,
                                        isError: isError
                                    )
                                )
                            )
                        }
                    }
                    if !textParts.isEmpty || !attachments.isEmpty {
                        messages.append(
                            TranscriptMessage(
                                id: "u-\(lineIndex)",
                                role: .user,
                                timestamp: timestamp,
                                text: textParts.isEmpty ? nil : textParts.joined(separator: "\n\n"),
                                attachments: attachments
                            )
                        )
                    }
                }
            } else if type == "assistant", let message = json["message"] as? [String: Any] {
                let msgId = (message["id"] as? String) ?? "a-\(lineIndex)"
                let model = message["model"] as? String
                if model == "<synthetic>" { return }

                var textParts: [String] = []
                var thinkingParts: [String] = []
                var toolCalls: [ToolCallItem] = []

                if let str = message["content"] as? String, !str.isEmpty {
                    textParts.append(str)
                } else if let blocks = message["content"] as? [[String: Any]] {
                    for (idx, block) in blocks.enumerated() {
                        let bType = block["type"] as? String ?? ""
                        switch bType {
                        case "text":
                            if let t = block["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                textParts.append(t)
                            }
                        case "thinking":
                            if let t = block["thinking"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                thinkingParts.append(t)
                            }
                        case "tool_use":
                            let callId = (block["id"] as? String) ?? "tc-\(lineIndex)-\(idx)"
                            let name = (block["name"] as? String) ?? "tool"
                            toolNameById[callId] = name
                            let rawArgs = ParserUtilities.stringifyJSON(block["input"], pretty: true)
                            let compactArgs = ParserUtilities.stringifyJSON(block["input"], pretty: false)
                            toolCalls.append(
                                ToolCallItem(
                                    id: callId,
                                    name: name,
                                    argumentsPreview: ParserUtilities.previewString(compactArgs, maxLength: 120),
                                    rawArguments: rawArgs
                                )
                            )
                        default:
                            break
                        }
                    }
                }

                var usage: TokenUsage? = nil
                if let usageDict = message["usage"] as? [String: Any], model != "<synthetic>" {
                    let parsed = TokenUsage(
                        inputTokens: ParserUtilities.intValue(usageDict["input_tokens"]),
                        cacheReadTokens: ParserUtilities.intValue(usageDict["cache_read_input_tokens"]),
                        cacheWriteTokens: ParserUtilities.intValue(usageDict["cache_creation_input_tokens"]),
                        outputTokens: ParserUtilities.intValue(usageDict["output_tokens"])
                    )
                    if !parsed.isZero { usage = parsed }
                }

                if let existingIdx = assistantIndexById[msgId] {
                    // Merge streaming chunks belonging to the same assistant message
                    var existing = messages[existingIdx]
                    if !textParts.isEmpty {
                        let combined = textParts.joined(separator: "\n\n")
                        if let prev = existing.text, !prev.contains(combined) {
                            existing.text = prev + "\n\n" + combined
                        } else if existing.text == nil {
                            existing.text = combined
                        }
                    }
                    if !thinkingParts.isEmpty {
                        let combined = thinkingParts.joined(separator: "\n\n")
                        if let prev = existing.thinking, !prev.contains(combined) {
                            existing.thinking = prev + "\n\n" + combined
                        } else if existing.thinking == nil {
                            existing.thinking = combined
                        }
                    }
                    if !toolCalls.isEmpty {
                        let existingCallIds = Set(existing.toolCalls.map(\.id))
                        for call in toolCalls where !existingCallIds.contains(call.id) {
                            existing.toolCalls.append(call)
                        }
                    }
                    if let newUsage = usage {
                        if let old = existing.usage {
                            existing.usage = TokenUsage(
                                inputTokens: max(old.inputTokens, newUsage.inputTokens),
                                cacheReadTokens: max(old.cacheReadTokens, newUsage.cacheReadTokens),
                                cacheWriteTokens: max(old.cacheWriteTokens, newUsage.cacheWriteTokens),
                                outputTokens: max(old.outputTokens, newUsage.outputTokens)
                            )
                        } else {
                            existing.usage = newUsage
                        }
                    }
                    messages[existingIdx] = existing
                } else if !textParts.isEmpty || !thinkingParts.isEmpty || !toolCalls.isEmpty {
                    assistantIndexById[msgId] = messages.count
                    messages.append(
                        TranscriptMessage(
                            id: msgId,
                            role: .assistant,
                            timestamp: timestamp,
                            model: model,
                            text: textParts.isEmpty ? nil : textParts.joined(separator: "\n\n"),
                            thinking: thinkingParts.isEmpty ? nil : thinkingParts.joined(separator: "\n\n"),
                            toolCalls: toolCalls,
                            usage: usage
                        )
                    )
                }
            }
        }

        return SessionTranscript(sessionId: sessionId, source: source, messages: messages)
    }

    private static func extractUserPrompt(from content: Any?) -> String? {
        if let str = content as? String {
            let cleaned = cleanSystemReminders(str)
            return cleaned.isEmpty ? nil : cleaned
        }
        if let blocks = content as? [[String: Any]] {
            var parts: [String] = []
            for block in blocks where (block["type"] as? String) == "text" {
                if let text = block["text"] as? String {
                    let cleaned = cleanSystemReminders(text)
                    if !cleaned.isEmpty { parts.append(cleaned) }
                }
            }
            let joined = parts.joined(separator: "\n")
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static func cleanSystemReminders(_ text: String) -> String {
        let stripped = ParserUtilities.stripXMLTagBlocks(
            text,
            tags: ["system-reminder", "local-command-caveat", "command-name", "command-args", "ide_opened_file", "ide_selection"]
        )
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractToolResultText(_ content: Any?) -> String {
        if let str = content as? String { return str }
        if let blocks = content as? [[String: Any]] {
            return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ParserUtilities.stringifyJSON(content, pretty: true)
    }
}
