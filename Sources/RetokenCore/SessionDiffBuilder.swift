import Foundation

// MARK: - Inline Unified Diff Models for Session Changed Files

public enum DiffLineKind: String, Hashable, Sendable {
    case context
    case added
    case removed
    case hunkHeader
}

public struct DiffLine: Identifiable, Hashable, Sendable {
    public let id: Int
    public let kind: DiffLineKind
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    public let text: String

    public init(id: Int, kind: DiffLineKind, oldLineNumber: Int? = nil, newLineNumber: Int? = nil, text: String) {
        self.id = id
        self.kind = kind
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.text = text
    }
}

public struct SessionFileDiffHunk: Identifiable, Hashable, Sendable {
    public let id: String
    public let turnIndex: Int
    public let messageId: String
    public let toolName: String
    public let action: String
    public let lines: [DiffLine]
    public let addedCount: Int
    public let removedCount: Int

    public init(
        id: String,
        turnIndex: Int,
        messageId: String,
        toolName: String,
        action: String,
        lines: [DiffLine],
        addedCount: Int,
        removedCount: Int
    ) {
        self.id = id
        self.turnIndex = turnIndex
        self.messageId = messageId
        self.toolName = toolName
        self.action = action
        self.lines = lines
        self.addedCount = addedCount
        self.removedCount = removedCount
    }
}

public struct SessionFileDiff: Identifiable, Hashable, Sendable {
    public var id: String { resolvedPath }
    public let resolvedPath: String
    public let displayPath: String
    public let fileName: String
    public let hunks: [SessionFileDiffHunk]
    public let totalAdded: Int
    public let totalRemoved: Int

    public init(
        resolvedPath: String,
        displayPath: String,
        fileName: String,
        hunks: [SessionFileDiffHunk],
        totalAdded: Int,
        totalRemoved: Int
    ) {
        self.resolvedPath = resolvedPath
        self.displayPath = displayPath
        self.fileName = fileName
        self.hunks = hunks
        self.totalAdded = totalAdded
        self.totalRemoved = totalRemoved
    }

    public func unifiedDiffText() -> String {
        var out: [String] = ["--- a/\(displayPath)", "+++ b/\(displayPath)"]
        for hunk in hunks {
            out.append("@@ #\(hunk.turnIndex) \(hunk.toolName) (\(hunk.action)) @@")
            for line in hunk.lines {
                switch line.kind {
                case .hunkHeader:
                    out.append(line.text)
                case .context:
                    out.append(" " + line.text)
                case .added:
                    out.append("+" + line.text)
                case .removed:
                    out.append("-" + line.text)
                }
            }
        }
        return out.joined(separator: "\n")
    }
}

// MARK: - Unified Diff Extraction Engine

public enum SessionDiffBuilder {
    private static let editTools: Set<String> = [
        "edit", "edit_file", "multiedit", "multi_edit",
        "replace_file_content", "multi_replace_file_content",
        "str_replace", "str_replace_editor", "str_replace_based_edit_tool"
    ]
    private static let writeTools: Set<String> = [
        "write", "write_file", "write_to_file", "create_file", "save_file"
    ]
    private static let patchTools: Set<String> = [
        "apply_patch", "patch_file", "apply_diff"
    ]

    /// Extracts chronological per-file unified diffs directly from transcript tool calls (zero Git dependency).
    public static func buildDiffs(
        from messages: [TranscriptMessage],
        projectPath: String? = nil
    ) -> [String: SessionFileDiff] {
        guard !messages.isEmpty else { return [:] }

        let projectRoot: String? = {
            guard let raw = projectPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            var expanded = (raw as NSString).expandingTildeInPath
            while expanded.count > 1 && expanded.hasSuffix("/") { expanded.removeLast() }
            return expanded
        }()

        struct FileAcc {
            let resolved: String
            let display: String
            let fileName: String
            var hunks: [SessionFileDiffHunk] = []
            var totalAdded: Int = 0
            var totalRemoved: Int = 0
        }

        var map: [String: FileAcc] = [:]
        var turnIndex = 0
        var anchorMessageId: String? = nil

        for msg in messages {
            if msg.role == .user {
                turnIndex += 1
                anchorMessageId = msg.id
                continue
            }
            if turnIndex == 0 {
                turnIndex = 1
                anchorMessageId = msg.id
            }
            guard !msg.toolCalls.isEmpty else { continue }
            let effTurn = turnIndex
            let targetAnchor = anchorMessageId ?? msg.id

            for call in msg.toolCalls {
                let extracted = extractHunks(from: call, turnIndex: effTurn, messageId: targetAnchor, projectRoot: projectRoot)
                for item in extracted {
                    if var acc = map[item.resolved] {
                        acc.hunks.append(item.hunk)
                        acc.totalAdded += item.hunk.addedCount
                        acc.totalRemoved += item.hunk.removedCount
                        map[item.resolved] = acc
                    } else {
                        map[item.resolved] = FileAcc(
                            resolved: item.resolved,
                            display: item.display,
                            fileName: item.fileName,
                            hunks: [item.hunk],
                            totalAdded: item.hunk.addedCount,
                            totalRemoved: item.hunk.removedCount
                        )
                    }
                }
            }
        }

        var output: [String: SessionFileDiff] = [:]
        output.reserveCapacity(map.count)
        for (key, acc) in map {
            output[key] = SessionFileDiff(
                resolvedPath: acc.resolved,
                displayPath: acc.display,
                fileName: acc.fileName,
                hunks: acc.hunks,
                totalAdded: acc.totalAdded,
                totalRemoved: acc.totalRemoved
            )
        }
        return output
    }

    /// Extracts diff hunks for a single `ToolCallItem` (useful for inline diff preview on tool cards).
    public static func diffForToolCall(
        _ call: ToolCallItem,
        turnIndex: Int = 1,
        messageId: String = "",
        projectPath: String? = nil
    ) -> [SessionFileDiff] {
        let projectRoot: String? = projectPath.flatMap { raw in
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            var expanded = (t as NSString).expandingTildeInPath
            while expanded.count > 1 && expanded.hasSuffix("/") { expanded.removeLast() }
            return expanded
        }
        let items = extractHunks(from: call, turnIndex: turnIndex, messageId: messageId, projectRoot: projectRoot)
        var grouped: [String: SessionFileDiff] = [:]
        var order: [String] = []
        for item in items {
            if let existing = grouped[item.resolved] {
                grouped[item.resolved] = SessionFileDiff(
                    resolvedPath: existing.resolvedPath,
                    displayPath: existing.displayPath,
                    fileName: existing.fileName,
                    hunks: existing.hunks + [item.hunk],
                    totalAdded: existing.totalAdded + item.hunk.addedCount,
                    totalRemoved: existing.totalRemoved + item.hunk.removedCount
                )
            } else {
                order.append(item.resolved)
                grouped[item.resolved] = SessionFileDiff(
                    resolvedPath: item.resolved,
                    displayPath: item.display,
                    fileName: item.fileName,
                    hunks: [item.hunk],
                    totalAdded: item.hunk.addedCount,
                    totalRemoved: item.hunk.removedCount
                )
            }
        }
        return order.compactMap { grouped[$0] }
    }

    // MARK: - Internal Extraction

    private struct ExtractedHunk {
        let resolved: String
        let display: String
        let fileName: String
        let hunk: SessionFileDiffHunk
    }

    private static func extractHunks(
        from call: ToolCallItem,
        turnIndex: Int,
        messageId: String,
        projectRoot: String?
    ) -> [ExtractedHunk] {
        let lower = call.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let afterColon = lower.components(separatedBy: ":").last ?? lower
        let cleanTool = afterColon.components(separatedBy: ".").last ?? afterColon

        if patchTools.contains(cleanTool) || cleanTool.contains("apply_patch") {
            return extractPatchHunks(call: call, turnIndex: turnIndex, messageId: messageId, projectRoot: projectRoot)
        }

        guard let dict = ParserUtilities.parseArgumentsDict(call.rawArguments) else {
            return []
        }

        if editTools.contains(cleanTool) {
            guard let rawPath = firstPath(in: dict),
                  let norm = normalizePath(rawPath, projectRoot: projectRoot) else {
                return []
            }
            let pairs = extractEditPairs(from: dict)
            guard !pairs.isEmpty else { return [] }

            var results: [ExtractedHunk] = []
            for (idx, pair) in pairs.enumerated() {
                let computed = computeLineDiff(oldText: pair.old, newText: pair.new)
                guard !computed.lines.isEmpty else { continue }
                results.append(ExtractedHunk(
                    resolved: norm.resolved,
                    display: norm.display,
                    fileName: norm.fileName,
                    hunk: SessionFileDiffHunk(
                        id: "\(call.id)-e\(idx)",
                        turnIndex: turnIndex,
                        messageId: messageId,
                        toolName: call.name,
                        action: "编辑",
                        lines: computed.lines,
                        addedCount: computed.added,
                        removedCount: computed.removed
                    )
                ))
            }
            return results
        }

        if writeTools.contains(cleanTool) {
            guard let rawPath = firstPath(in: dict),
                  let norm = normalizePath(rawPath, projectRoot: projectRoot) else {
                return []
            }
            let content = (dict["Content"] as? String)
                ?? (dict["content"] as? String)
                ?? (dict["CodeContent"] as? String)
                ?? (dict["text"] as? String)
            guard let content, !content.isEmpty else { return [] }

            let rawLines = content.components(separatedBy: "\n")
            let maxLines = 140
            var diffLines: [DiffLine] = []
            diffLines.reserveCapacity(min(rawLines.count, maxLines) + 1)
            for (i, line) in rawLines.prefix(maxLines).enumerated() {
                diffLines.append(DiffLine(id: i, kind: .added, oldLineNumber: nil, newLineNumber: i + 1, text: line))
            }
            if rawLines.count > maxLines {
                diffLines.append(DiffLine(
                    id: maxLines,
                    kind: .hunkHeader,
                    text: "… 其余 \(rawLines.count - maxLines) 行已折叠（共 \(rawLines.count) 行）"
                ))
            }
            return [ExtractedHunk(
                resolved: norm.resolved,
                display: norm.display,
                fileName: norm.fileName,
                hunk: SessionFileDiffHunk(
                    id: "\(call.id)-w0",
                    turnIndex: turnIndex,
                    messageId: messageId,
                    toolName: call.name,
                    action: "写入",
                    lines: diffLines,
                    addedCount: rawLines.count,
                    removedCount: 0
                )
            )]
        }

        return []
    }

    private static func extractEditPairs(from dict: [String: Any]) -> [(old: String, new: String)] {
        var pairs: [(String, String)] = []
        // Single replacement keys across Antigravity / Claude Code / Codex / Cursor
        let singleKeys: [(String, String)] = [
            ("Target", "Replacement"),
            ("old_string", "new_string"),
            ("old_str", "new_str"),
            ("TargetContent", "ReplacementContent"),
            ("old_text", "new_text"),
            ("search", "replace")
        ]
        for (ok, nk) in singleKeys {
            if let o = dict[ok] as? String, let n = dict[nk] as? String {
                pairs.append((o, n))
            }
        }
        // Multi-edit arrays (`Edits`, `edits`, `ReplacementChunks`)
        for arrKey in ["Edits", "edits", "ReplacementChunks", "replacements"] {
            if let arr = dict[arrKey] as? [[String: Any]] {
                for entry in arr {
                    for (ok, nk) in singleKeys {
                        if let o = entry[ok] as? String, let n = entry[nk] as? String {
                            pairs.append((o, n))
                            break
                        }
                    }
                }
            }
        }
        return pairs
    }

    private static func extractPatchHunks(
        call: ToolCallItem,
        turnIndex: Int,
        messageId: String,
        projectRoot: String?
    ) -> [ExtractedHunk] {
        var patchText = call.rawArguments
        if let dict = ParserUtilities.parseArgumentsDict(call.rawArguments) {
            if let s = (dict["patch"] as? String) ?? (dict["input"] as? String) ?? (dict["diff"] as? String) {
                patchText = s
            }
        }
        guard !patchText.isEmpty else { return [] }

        var results: [ExtractedHunk] = []
        var currentPath: String? = nil
        var pendingOldPath: String? = nil
        var currentAction: String = "补丁"
        var allowEmptyLines = false
        var currentLines: [DiffLine] = []
        var added = 0
        var removed = 0
        var nextLineId = 0
        var hunkSeq = 0

        func flushCurrent() {
            guard let rawPath = currentPath,
                  (!currentLines.isEmpty || allowEmptyLines),
                  let norm = normalizePath(rawPath, projectRoot: projectRoot) else {
                currentLines = []
                added = 0
                removed = 0
                allowEmptyLines = false
                return
            }
            let finalLines: [DiffLine] = currentLines.isEmpty
                ? [DiffLine(id: 0, kind: .hunkHeader, text: "@@ 文件已删除 @@")]
                : currentLines
            results.append(ExtractedHunk(
                resolved: norm.resolved,
                display: norm.display,
                fileName: norm.fileName,
                hunk: SessionFileDiffHunk(
                    id: "\(call.id)-p\(hunkSeq)",
                    turnIndex: turnIndex,
                    messageId: messageId,
                    toolName: call.name,
                    action: currentAction,
                    lines: finalLines,
                    addedCount: added,
                    removedCount: removed
                )
            ))
            hunkSeq += 1
            currentLines = []
            added = 0
            removed = 0
            nextLineId = 0
            allowEmptyLines = false
        }

        let applyPatchHeaders: [(prefix: String, action: String, allowEmpty: Bool)] = [
            ("*** Update File:", "编辑", false),
            ("*** Add File:", "写入", false),
            ("*** Delete File:", "删除", true)
        ]

        for line in patchText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "*** Begin Patch" || trimmed == "*** End Patch" {
                flushCurrent()
                currentPath = nil
                pendingOldPath = nil
                continue
            }
            if trimmed.hasPrefix("diff --git ") {
                flushCurrent()
                currentPath = nil
                pendingOldPath = nil
                continue
            }
            if trimmed.hasPrefix("*** Move to:") {
                let targetPath = String(trimmed.dropFirst("*** Move to:".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !targetPath.isEmpty && targetPath != "/dev/null" {
                    currentPath = targetPath
                    currentAction = "重命名"
                }
                continue
            }
            if trimmed == "--- /dev/null" {
                flushCurrent()
                currentPath = nil
                pendingOldPath = nil
                continue
            }
            if trimmed.hasPrefix("--- a/") {
                flushCurrent()
                currentPath = nil
                let oldPath = String(trimmed.dropFirst("--- a/".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                pendingOldPath = oldPath.isEmpty ? nil : oldPath
                continue
            }
            if trimmed == "+++ /dev/null" {
                flushCurrent()
                if let deletedPath = pendingOldPath, !deletedPath.isEmpty {
                    currentPath = deletedPath
                    currentAction = "删除"
                    allowEmptyLines = true
                } else {
                    currentPath = nil
                }
                pendingOldPath = nil
                continue
            }
            if trimmed.hasPrefix("+++ b/") {
                flushCurrent()
                let newPath = String(trimmed.dropFirst("+++ b/".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                currentPath = (newPath == "/dev/null" || newPath.isEmpty) ? nil : newPath
                currentAction = pendingOldPath == nil ? "写入" : "补丁"
                pendingOldPath = nil
                continue
            }

            var matchedHeader = false
            for rule in applyPatchHeaders {
                if trimmed.hasPrefix(rule.prefix) {
                    flushCurrent()
                    let path = String(trimmed.dropFirst(rule.prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    currentPath = (path == "/dev/null" || path.isEmpty) ? nil : path
                    currentAction = rule.action
                    allowEmptyLines = rule.allowEmpty
                    pendingOldPath = nil
                    matchedHeader = true
                    break
                }
            }
            if matchedHeader { continue }
            guard currentPath != nil else { continue }

            if line.hasPrefix("@@") {
                currentLines.append(DiffLine(id: nextLineId, kind: .hunkHeader, text: line))
                nextLineId += 1
            } else if line.hasPrefix("+") {
                currentLines.append(DiffLine(id: nextLineId, kind: .added, text: String(line.dropFirst())))
                added += 1
                nextLineId += 1
            } else if line.hasPrefix("-") {
                currentLines.append(DiffLine(id: nextLineId, kind: .removed, text: String(line.dropFirst())))
                removed += 1
                nextLineId += 1
            } else if line.hasPrefix(" ") {
                currentLines.append(DiffLine(id: nextLineId, kind: .context, text: String(line.dropFirst())))
                nextLineId += 1
            }
        }
        flushCurrent()
        return results
    }

    // MARK: - Line-Level LCS Diff Algorithm

    /// Computes a clean unified diff with up to 3 lines of surrounding context.
    /// Bounds DP matrix size so even huge edits stay instantaneous (< 2ms).
    public static func computeLineDiff(oldText: String, newText: String, contextLines: Int = 3) -> (lines: [DiffLine], added: Int, removed: Int) {
        let oldLines = oldText.isEmpty ? [] : oldText.components(separatedBy: "\n")
        let newLines = newText.isEmpty ? [] : newText.components(separatedBy: "\n")

        // Strip matching prefix & suffix first (dramatically shrinks DP work on large blocks!)
        var prefixLen = 0
        let minLen = min(oldLines.count, newLines.count)
        while prefixLen < minLen && oldLines[prefixLen] == newLines[prefixLen] {
            prefixLen += 1
        }

        var suffixLen = 0
        while suffixLen < (minLen - prefixLen)
            && oldLines[oldLines.count - 1 - suffixLen] == newLines[newLines.count - 1 - suffixLen] {
            suffixLen += 1
        }

        let oldMid = Array(oldLines[prefixLen..<(oldLines.count - suffixLen)])
        let newMid = Array(newLines[prefixLen..<(newLines.count - suffixLen)])

        enum Op {
            case equal(oldIdx: Int, newIdx: Int, text: String)
            case delete(oldIdx: Int, text: String)
            case insert(newIdx: Int, text: String)
            case header(text: String)
        }

        var ops: [Op] = []

        // Leading context (capped to `contextLines`)
        let leadStart = max(0, prefixLen - contextLines)
        if leadStart < prefixLen {
            for i in leadStart..<prefixLen {
                ops.append(.equal(oldIdx: i + 1, newIdx: i + 1, text: oldLines[i]))
            }
        }

        let m = oldMid.count
        let n = newMid.count
        var isLargeFallback = false
        if m == 0 && n == 0 {
            return ([], 0, 0)
        } else if m * n <= 160_000 {
            // Exact LCS table on trimmed middle region
            var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
            if m > 0 && n > 0 {
                for i in stride(from: m - 1, through: 0, by: -1) {
                    for j in stride(from: n - 1, through: 0, by: -1) {
                        if oldMid[i] == newMid[j] {
                            dp[i][j] = dp[i + 1][j + 1] + 1
                        } else {
                            dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                        }
                    }
                }
            }
            var i = 0
            var j = 0
            while i < m || j < n {
                if i < m && j < n && oldMid[i] == newMid[j] {
                    ops.append(.equal(oldIdx: prefixLen + i + 1, newIdx: prefixLen + j + 1, text: oldMid[i]))
                    i += 1
                    j += 1
                } else if i < m && (j == n || dp[i + 1][j] >= dp[i][j + 1]) {
                    ops.append(.delete(oldIdx: prefixLen + i + 1, text: oldMid[i]))
                    i += 1
                } else {
                    ops.append(.insert(newIdx: prefixLen + j + 1, text: newMid[j]))
                    j += 1
                }
            }
        } else {
            // Fast fallback for massive block replacements: show bounded preview while keeping exact line totals
            isLargeFallback = true
            let shownOld = oldMid.prefix(120)
            let shownNew = newMid.prefix(120)
            for (idx, line) in shownOld.enumerated() {
                ops.append(.delete(oldIdx: prefixLen + idx + 1, text: line))
            }
            for (idx, line) in shownNew.enumerated() {
                ops.append(.insert(newIdx: prefixLen + idx + 1, text: line))
            }
            let omittedOld = max(0, oldMid.count - shownOld.count)
            let omittedNew = max(0, newMid.count - shownNew.count)
            if omittedOld > 0 || omittedNew > 0 {
                ops.append(.header(text: "@@ 变更过大已折叠预览（其余 -\(omittedOld) / +\(omittedNew) 行省略） @@"))
            }
        }

        // Trailing context (capped to `contextLines`)
        let trailCount = min(suffixLen, contextLines)
        for k in 0..<trailCount {
            let oi = oldLines.count - suffixLen + k
            let ni = newLines.count - suffixLen + k
            ops.append(.equal(oldIdx: oi + 1, newIdx: ni + 1, text: oldLines[oi]))
        }

        var result: [DiffLine] = []
        result.reserveCapacity(ops.count)
        var added = 0
        var removed = 0
        for (idx, op) in ops.enumerated() {
            switch op {
            case .equal(let oi, let ni, let t):
                result.append(DiffLine(id: idx, kind: .context, oldLineNumber: oi, newLineNumber: ni, text: t))
            case .delete(let oi, let t):
                result.append(DiffLine(id: idx, kind: .removed, oldLineNumber: oi, newLineNumber: nil, text: t))
                removed += 1
            case .insert(let ni, let t):
                result.append(DiffLine(id: idx, kind: .added, oldLineNumber: nil, newLineNumber: ni, text: t))
                added += 1
            case .header(let t):
                result.append(DiffLine(id: idx, kind: .hunkHeader, oldLineNumber: nil, newLineNumber: nil, text: t))
            }
        }
        if isLargeFallback {
            added = newMid.count
            removed = oldMid.count
        }
        return (result, added, removed)
    }

    private static func firstPath(in dict: [String: Any]) -> String? {
        let keys = [
            "file_path", "path", "TargetFile", "target_file",
            "AbsolutePath", "absolute_path", "filePath", "Path", "filename"
        ]
        for k in keys {
            if let v = dict[k] as? String, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return v
            }
        }
        return nil
    }

    private static func normalizePath(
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
}
