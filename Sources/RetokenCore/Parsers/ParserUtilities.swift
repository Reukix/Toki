import Foundation

public struct DiscoveredSessionFile: Hashable, Sendable {
    public let source: AgentSource
    public let filePath: String
    public let fileSize: Int64
    public let modifiedAt: Date
    public let sessionIdHint: String
    public let projectHint: String?
    public let isSubagentHint: Bool
    /// Optional fingerprint for auxiliary metadata files (e.g. Antigravity sibling `conversations/<id>.db` + `-wal`).
    public let auxiliaryFingerprint: String?

    public init(
        source: AgentSource,
        filePath: String,
        fileSize: Int64,
        modifiedAt: Date,
        sessionIdHint: String,
        projectHint: String? = nil,
        isSubagentHint: Bool = false,
        auxiliaryFingerprint: String? = nil
    ) {
        self.source = source
        self.filePath = filePath
        self.fileSize = fileSize
        self.modifiedAt = modifiedAt
        self.sessionIdHint = sessionIdHint
        self.projectHint = projectHint
        self.isSubagentHint = isSubagentHint
        self.auxiliaryFingerprint = auxiliaryFingerprint
    }
}

public protocol AgentSessionParser: Sendable {
    var source: AgentSource { get }
    func discoverSessionFiles(in rootPaths: [String]) -> [DiscoveredSessionFile]
    func parseSummary(file: DiscoveredSessionFile) throws -> SessionSummary?
    func parseTranscript(filePath: String, sessionId: String) throws -> SessionTranscript
}

enum ParserUtilities {
    /// Fast allocation-free ASCII substring search over raw UTF-8 line bytes.
    @inline(__always)
    static func containsASCII(_ haystack: UnsafeBufferPointer<UInt8>, needle: StaticString) -> Bool {
        let needleLen = needle.utf8CodeUnitCount
        guard needleLen > 0, haystack.count >= needleLen, let hBase = haystack.baseAddress else {
            return false
        }
        let nBase = needle.utf8Start
        let first = nBase[0]
        let limit = haystack.count - needleLen
        var i = 0
        while i <= limit {
            if hBase[i] == first {
                if needleLen == 1 || memcmp(hBase.advanced(by: i + 1), nBase.advanced(by: 1), needleLen - 1) == 0 {
                    return true
                }
            }
            i += 1
        }
        return false
    }

    /// Streams JSON objects from a `.jsonl` file line-by-line with zero-copy chunk scanning,
    /// safely skipping blank, filtered, or malformed lines (such as a partially written active line).
    static func enumerateJSONLines(
        at path: String,
        lineFilter: ((UnsafeBufferPointer<UInt8>) -> Bool)? = nil,
        _ body: (_ lineIndex: Int, _ json: [String: Any]) -> Void
    ) throws {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        defer { try? handle.close() }

        let chunkSize = 256 * 1024
        let newline = UInt8(ascii: "\n")
        var carry = [UInt8]()
        var lineIndex = 0

        func processBytes(_ base: UnsafePointer<UInt8>, count: Int) {
            guard count > 0 else { return }
            var trimmedStart = 0
            while trimmedStart < count {
                let b = base[trimmedStart]
                if b == 32 || b == 9 || b == 13 {
                    trimmedStart += 1
                } else {
                    break
                }
            }
            let remaining = count - trimmedStart
            guard remaining > 0 else { return }
            let startPtr = base.advanced(by: trimmedStart)
            guard startPtr[0] == UInt8(ascii: "{") else { return }

            if let lineFilter {
                let buf = UnsafeBufferPointer(start: startPtr, count: remaining)
                guard lineFilter(buf) else {
                    lineIndex += 1
                    return
                }
            }

            let slice = Data(
                bytesNoCopy: UnsafeMutableRawPointer(mutating: startPtr),
                count: remaining,
                deallocator: .none
            )
            if let obj = try? JSONSerialization.jsonObject(with: slice, options: []) as? [String: Any] {
                body(lineIndex, obj)
                lineIndex += 1
            }
        }

        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }

            chunk.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
                let len = rawBuf.count
                var pos = 0

                while pos < len {
                    let nlOffset: Int?
                    if let found = memchr(base.advanced(by: pos), Int32(newline), len - pos) {
                        nlOffset = base.distance(to: UnsafePointer(found.assumingMemoryBound(to: UInt8.self)))
                    } else {
                        nlOffset = nil
                    }

                    if let nl = nlOffset {
                        let segLen = nl - pos
                        if !carry.isEmpty {
                            if segLen > 0 {
                                carry.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: pos), count: segLen))
                            }
                            carry.withUnsafeBufferPointer { cBuf in
                                if let cBase = cBuf.baseAddress {
                                    processBytes(cBase, count: cBuf.count)
                                }
                            }
                            carry.removeAll(keepingCapacity: true)
                        } else if segLen > 0 {
                            processBytes(base.advanced(by: pos), count: segLen)
                        }
                        pos = nl + 1
                    } else {
                        let tailLen = len - pos
                        if tailLen > 0 {
                            carry.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: pos), count: tailLen))
                        }
                        break
                    }
                }
            }
        }

        if !carry.isEmpty {
            carry.withUnsafeBufferPointer { cBuf in
                if let cBase = cBuf.baseAddress {
                    processBytes(cBase, count: cBuf.count)
                }
            }
        }
    }

    /// Reads only the trailing `maxBytes` of a `.jsonl` file and enumerates valid JSON objects from that tail window.
    /// Ideal for locating recent status / `rate_limits` events in large rollout logs without parsing the full file.
    static func enumerateTailJSONLines(
        at path: String,
        maxBytes: Int = 256 * 1024,
        _ body: (_ json: [String: Any]) -> Void
    ) throws {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        defer { try? handle.close() }

        let fileSize = try handle.seekToEnd()
        guard fileSize > 0 else { return }

        let clampedWindow = UInt64(max(4096, maxBytes))
        let startOffset: UInt64 = fileSize > clampedWindow ? (fileSize - clampedWindow) : 0
        try handle.seek(toOffset: startOffset)
        guard let data = try handle.readToEnd(), !data.isEmpty else { return }

        let newline = UInt8(ascii: "\n")
        var cursor = data.startIndex
        // If we started mid-file, discard the likely truncated first line up to the first newline.
        if startOffset > 0 {
            guard let firstNL = data.firstIndex(of: newline) else { return }
            cursor = data.index(after: firstNL)
        }

        while cursor < data.endIndex {
            let nextNL = data[cursor...].firstIndex(of: newline) ?? data.endIndex
            if nextNL > cursor {
                var trimmedStart = cursor
                while trimmedStart < nextNL && (data[trimmedStart] == 32 || data[trimmedStart] == 9 || data[trimmedStart] == 13) {
                    trimmedStart = data.index(after: trimmedStart)
                }
                if trimmedStart < nextNL && data[trimmedStart] == UInt8(ascii: "{") {
                    let slice = Data(data[trimmedStart..<nextNL])
                    if let obj = try? JSONSerialization.jsonObject(with: slice, options: []) as? [String: Any] {
                        body(obj)
                    }
                }
            }
            if nextNL == data.endIndex { break }
            cursor = data.index(after: nextNL)
        }
    }

    /// Parses ISO-8601 strings (with or without fractional seconds / timezone offset) or Unix timestamps (s or ms).
    static func parseDate(_ raw: Any?) -> Date? {
        if let str = raw as? String {
            return parseISO8601(str)
        }
        if let num = raw as? NSNumber {
            let value = num.doubleValue
            if value > 10_000_000_000 { // milliseconds
                return Date(timeIntervalSince1970: value / 1000.0)
            } else if value > 1_000_000_000 { // seconds
                return Date(timeIntervalSince1970: value)
            }
        }
        return nil
    }

    static func parseISO8601(_ str: String) -> Date? {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Fast path for standard RFC3339 / ISO8601 UTC & offset timestamps
        if let date = fastParseISO8601(trimmed) {
            return date
        }

        let withFrac = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let d = try? withFrac.parse(trimmed) {
            return d
        }
        let standard = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
        if let d = try? standard.parse(trimmed) {
            return d
        }
        return nil
    }

    private static func fastParseISO8601(_ s: String) -> Date? {
        let bytes = Array(s.utf8)
        guard bytes.count >= 19 else { return nil }
        guard bytes[4] == UInt8(ascii: "-"),
              bytes[7] == UInt8(ascii: "-"),
              (bytes[10] == UInt8(ascii: "T") || bytes[10] == UInt8(ascii: " ")),
              bytes[13] == UInt8(ascii: ":"),
              bytes[16] == UInt8(ascii: ":") else {
            return nil
        }

        func digit(_ i: Int) -> Int? {
            let b = bytes[i]
            guard b >= 48 && b <= 57 else { return nil }
            return Int(b - 48)
        }

        func num(_ start: Int, _ len: Int) -> Int? {
            var acc = 0
            for offset in 0..<len {
                guard let d = digit(start + offset) else { return nil }
                acc = acc * 10 + d
            }
            return acc
        }

        guard let year = num(0, 4),
              let month = num(5, 2), (1...12).contains(month),
              let day = num(8, 2), (1...31).contains(day),
              let hour = num(11, 2), (0...23).contains(hour),
              let minute = num(14, 2), (0...59).contains(minute),
              let second = num(17, 2), (0...60).contains(second) else {
            return nil
        }

        var idx = 19
        var fractionalSeconds: Double = 0
        if idx < bytes.count && bytes[idx] == UInt8(ascii: ".") {
            idx += 1
            var scale = 0.1
            while idx < bytes.count, let d = digit(idx) {
                fractionalSeconds += Double(d) * scale
                scale *= 0.1
                idx += 1
            }
        }

        var tzOffsetSeconds = 0
        if idx < bytes.count {
            let ch = bytes[idx]
            if ch == UInt8(ascii: "Z") || ch == UInt8(ascii: "z") {
                tzOffsetSeconds = 0
            } else if ch == UInt8(ascii: "+") || ch == UInt8(ascii: "-") {
                let sign = ch == UInt8(ascii: "+") ? 1 : -1
                idx += 1
                guard idx + 2 <= bytes.count, let tzH = num(idx, 2) else { return nil }
                idx += 2
                if idx < bytes.count && bytes[idx] == UInt8(ascii: ":") { idx += 1 }
                let tzM: Int
                if idx + 2 <= bytes.count, let parsedM = num(idx, 2) {
                    tzM = parsedM
                } else {
                    tzM = 0
                }
                tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
            } else {
                return nil
            }
        }

        // Howard Hinnant civil-from-days formula (UTC epoch days)
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let daysSinceEpoch = era * 146097 + doe - 719468

        let totalSeconds = Double(daysSinceEpoch * 86400 + hour * 3600 + minute * 60 + second - tzOffsetSeconds) + fractionalSeconds
        return Date(timeIntervalSince1970: totalSeconds)
    }

    static func intValue(_ raw: Any?) -> Int {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String, let i = Int(s) { return i }
        return 0
    }

    static func projectName(from path: String?) -> String {
        guard let path, !path.isEmpty else { return "未归类项目" }
        let cleaned = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty else { return "/" }
        return (cleaned as NSString).lastPathComponent
    }

    /// Best-effort decoding of Claude Code's encoded project directory name like `-Users-alice-Projects-MyApp`.
    static func decodeClaudeProjectFolder(_ folderName: String) -> String {
        guard folderName.hasPrefix("-") else { return folderName }
        let replaced = "/" + folderName.dropFirst().replacingOccurrences(of: "-", with: "/")
        return replaced
    }

    static func extractXMLTagContent(_ text: String, tag: String) -> String? {
        let open = "<\(tag)>"
        let close = "</\(tag)>"
        guard let startRange = text.range(of: open),
              let endRange = text.range(of: close, range: startRange.upperBound..<text.endIndex) else {
            return nil
        }
        return String(text[startRange.upperBound..<endRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripXMLTagBlocks(_ text: String, tags: [String]) -> String {
        var result = text
        for tag in tags {
            let open = "<\(tag)>"
            let close = "</\(tag)>"
            while let startRange = result.range(of: open),
                  let endRange = result.range(of: close, range: startRange.upperBound..<result.endIndex) {
                result.removeSubrange(startRange.lowerBound..<endRange.upperBound)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanTitle(_ raw: String, maxLength: Int = 88) -> String {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let nonEmptyLines = normalized
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Skip leading standalone URL-only lines (e.g. "https://github.com/...\n我想做一个...") when descriptive text follows.
        let isStandaloneURL: (String) -> Bool = { line in
            let lower = line.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
            return !line.contains(" ") && !line.contains("\t")
        }
        let preferredSource: String
        if let firstNonURLIdx = nonEmptyLines.firstIndex(where: { !isStandaloneURL($0) }) {
            preferredSource = nonEmptyLines[firstNonURLIdx...].joined(separator: " ")
        } else {
            preferredSource = normalized
        }

        let cleaned = preferredSource
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "未命名会话" }
        if cleaned.count <= maxLength { return cleaned }
        let endIdx = cleaned.index(cleaned.startIndex, offsetBy: maxLength)
        return String(cleaned[..<endIdx]) + "…"
    }

    static func stringifyJSON(_ value: Any?, pretty: Bool = false) -> String {
        guard let value else { return "" }
        if let str = value as? String { return str }
        guard JSONSerialization.isValidJSONObject(value) else {
            return String(describing: value)
        }
        let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        if let data = try? JSONSerialization.data(withJSONObject: value, options: options),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: value)
    }

    static func previewString(_ text: String, maxLength: Int = 140) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        if singleLine.count <= maxLength { return singleLine }
        let idx = singleLine.index(singleLine.startIndex, offsetBy: maxLength)
        return String(singleLine[..<idx]) + "…"
    }

    static func fileAttributes(at path: String) -> (size: Int64, modifiedAt: Date)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mod = (attrs[.modificationDate] as? Date) ?? Date()
        return (size, mod)
    }

    static func normalizeLocalPath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("file://"), let url = URL(string: trimmed) {
            return url.path
        }
        return (trimmed as NSString).expandingTildeInPath
    }

    static func inferAttachmentKind(mimeType: String?, pathOrName: String?) -> AttachmentKind {
        let ext = pathOrName.map { ($0 as NSString).pathExtension.lowercased() } ?? ""
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif", "svg"]
        let mediaExts: Set<String> = ["mp4", "mov", "m4v", "webm", "mp3", "wav", "m4a", "ogg", "flac"]

        if imageExts.contains(ext) { return .image }
        if mediaExts.contains(ext) { return .media }

        if let mime = mimeType?.lowercased() {
            if mime.hasPrefix("image/") { return .image }
            if mime.hasPrefix("video/") || mime.hasPrefix("audio/") { return .media }
        }
        return .document
    }

    static func makeFileAttachment(
        id: String,
        rawURIOrPath: String,
        mimeType: String? = nil,
        titleOverride: String? = nil
    ) -> TranscriptAttachment {
        let path = normalizeLocalPath(rawURIOrPath)
        let fileName = (path as NSString).lastPathComponent
        let title = (titleOverride?.isEmpty == false) ? titleOverride! : (fileName.isEmpty ? path : fileName)
        let kind = inferAttachmentKind(mimeType: mimeType, pathOrName: path)
        let size = fileAttributes(at: path)?.size
        return TranscriptAttachment(
            id: id,
            kind: kind,
            title: title,
            mimeType: mimeType,
            filePath: path,
            inlineBase64Data: nil,
            fileSize: size
        )
    }

    static func decodeDataURL(_ urlString: String) -> (mimeType: String?, data: Data)? {
        guard urlString.hasPrefix("data:"), let commaIdx = urlString.firstIndex(of: ",") else { return nil }
        let header = String(urlString[urlString.index(urlString.startIndex, offsetBy: 5)..<commaIdx])
        let payload = String(urlString[urlString.index(after: commaIdx)...])
        let parts = header.split(separator: ";").map(String.init)
        let mime = parts.first
        guard parts.contains("base64"), let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return (mime, data)
    }

    // MARK: - Tool Telemetry, Skill Invocation & Touched File Extraction

    /// Normalizes raw tool names across Claude Code, Codex, and Antigravity (unwrapping `default_api:`
    /// and resolving Antigravity lazy `call_mcp_tool` / `read_resource` / `list_resources` into `mcp::<server>::<tool>`).
    static func canonicalToolKey(rawName: String, arguments: Any?) -> String {
        var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "tool" }
        if name.hasPrefix("default_api:") {
            name = String(name.dropFirst("default_api:".count))
        }
        let lower = name.lowercased()
        if lower == "call_mcp_tool" || lower == "read_resource" || lower == "list_resources" {
            let dict = parseArgumentsDict(arguments)
            let server = (dict?["ServerName"] as? String)
                ?? (dict?["server_name"] as? String)
                ?? (dict?["server"] as? String)
            let tool = (dict?["ToolName"] as? String)
                ?? (dict?["tool_name"] as? String)
                ?? (lower == "call_mcp_tool" ? nil : lower)
            if let server, !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let s = server.trimmingCharacters(in: .whitespacesAndNewlines)
                if let tool, !tool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return "mcp::\(s)::\(tool.trimmingCharacters(in: .whitespacesAndNewlines))"
                }
                return "mcp::\(s)::\(lower)"
            }
        }
        return name
    }

    /// Detects whether a tool call invoked a Skill (via Claude's `Skill` tool or reading `<skill-dir>/SKILL.md`).
    static func detectInvokedSkill(rawName: String, arguments: Any?) -> String? {
        let cleanedName: String = {
            let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let colon = trimmed.lastIndex(of: ":") {
                return String(trimmed[trimmed.index(after: colon)...]).lowercased()
            }
            return trimmed.lowercased()
        }()

        let dict = parseArgumentsDict(arguments)

        if cleanedName == "skill" || cleanedName == "use_skill" || cleanedName == "load_skill" {
            if let dict {
                for key in ["skill", "name", "skill_name", "skillName", "id"] {
                    if let val = dict[key] as? String {
                        let norm = val.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !norm.isEmpty { return norm }
                    }
                }
            }
        }

        // Check path/command arguments for `.../<skillFolder>/SKILL.md`
        var candidateStrings: [String] = []
        if let dict {
            for key in ["Path", "path", "file_path", "filePath", "AbsolutePath", "absolute_path", "target_file", "TargetFile", "CommandLine", "cmd", "command"] {
                if let val = dict[key] as? String, !val.isEmpty {
                    candidateStrings.append(val)
                }
            }
        } else if let str = arguments as? String, !str.isEmpty {
            candidateStrings.append(str)
        }

        for candidate in candidateStrings {
            if let skillName = extractSkillFolderName(fromPathOrCommand: candidate) {
                return skillName
            }
        }
        return nil
    }

    /// Extracts `<folder>` from paths containing `/<folder>/SKILL.md` (case-insensitive).
    static func extractSkillFolderName(fromPathOrCommand text: String) -> String? {
        guard let range = text.range(of: "/SKILL.md", options: .caseInsensitive) else {
            return nil
        }
        let prefix = text[..<range.lowerBound]
        guard let lastSlash = prefix.lastIndex(of: "/") else { return nil }
        let folder = String(prefix[prefix.index(after: lastSlash)...])
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'` \t\n\r"))
        guard !folder.isEmpty, folder != ".", folder != "..", folder.count <= 80 else { return nil }
        return folder
    }

    private static let summaryEditTools: Set<String> = [
        "edit", "edit_file", "multiedit", "multi_edit",
        "replace_file_content", "multi_replace_file_content",
        "str_replace", "str_replace_editor", "str_replace_based_edit_tool",
        "notebookedit", "notebook_edit",
        "write", "write_file", "write_to_file", "create_file", "save_file",
        "delete_file", "remove_file"
    ]

    private static let summaryPatchTools: Set<String> = [
        "apply_patch", "patch_file", "apply_diff"
    ]

    /// Extracts modified file paths directly from a tool call's arguments during summary parsing.
    static func extractTouchedFilePaths(rawName: String, arguments: Any?) -> [String] {
        let lower = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let afterColon = lower.components(separatedBy: ":").last ?? lower
        let cleanTool = afterColon.components(separatedBy: ".").last ?? afterColon

        if summaryPatchTools.contains(cleanTool) || cleanTool.contains("apply_patch") {
            var patchText: String? = nil
            if let str = arguments as? String {
                if let dict = parseArgumentsDict(str) {
                    patchText = (dict["patch"] as? String) ?? (dict["input"] as? String) ?? (dict["diff"] as? String) ?? str
                } else {
                    patchText = str
                }
            } else if let dict = arguments as? [String: Any] {
                patchText = (dict["patch"] as? String) ?? (dict["input"] as? String) ?? (dict["diff"] as? String)
            }
            guard let patchText else { return [] }
            let prefixes = ["*** Update File:", "*** Add File:", "*** Delete File:", "*** Move to:", "+++ b/"]
            var paths: [String] = []
            for rawLine in patchText.components(separatedBy: .newlines) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                for p in prefixes {
                    if trimmed.hasPrefix(p) {
                        let candidate = String(trimmed.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !candidate.isEmpty && candidate != "/dev/null" {
                            paths.append(candidate)
                        }
                        break
                    }
                }
            }
            return paths
        }

        guard summaryEditTools.contains(cleanTool) else { return [] }
        guard let dict = parseArgumentsDict(arguments) else { return [] }
        let pathKeys = [
            "file_path", "path", "TargetFile", "target_file",
            "AbsolutePath", "absolute_path", "filePath",
            "notebook_path", "filename", "Path"
        ]
        var results: [String] = []
        for key in pathKeys {
            if let val = dict[key] as? String {
                let cleaned = normalizeLocalPath(val)
                if !cleaned.isEmpty && cleaned != "/dev/null" {
                    results.append(cleaned)
                }
            }
        }
        if let files = dict["files"] as? [[String: Any]] {
            for item in files {
                for key in pathKeys {
                    if let val = item[key] as? String {
                        let cleaned = normalizeLocalPath(val)
                        if !cleaned.isEmpty && cleaned != "/dev/null" {
                            results.append(cleaned)
                        }
                    }
                }
            }
        }
        return results
    }

    /// Detects genuine tool failure outputs (non-zero shell exit codes or explicit tool error envelopes)
    /// while avoiding false positives when source code merely contains the word "error".
    static func looksLikeToolError(_ output: String) -> Bool {
        guard !output.isEmpty else { return false }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // Check explicit non-zero exit code markers (Codex / Antigravity / bash)
        if let codeRange = trimmed.range(of: "Command exited with code ", options: .caseInsensitive) {
            let tail = trimmed[codeRange.upperBound...]
            let digits = tail.prefix { $0.isNumber || $0 == "-" }
            if let code = Int(digits), code != 0 { return true }
        }
        if let codeRange = trimmed.range(of: "Exit code: ", options: .caseInsensitive) {
            let tail = trimmed[codeRange.upperBound...]
            let digits = tail.prefix { $0.isNumber || $0 == "-" }
            if let code = Int(digits), code != 0 { return true }
        }
        if let codeRange = trimmed.range(of: "Process exited with code ", options: .caseInsensitive) {
            let tail = trimmed[codeRange.upperBound...]
            let digits = tail.prefix { $0.isNumber || $0 == "-" }
            if let code = Int(digits), code != 0 { return true }
        }
        if let codeRange = trimmed.range(of: "\"exit_code\":", options: .caseInsensitive) {
            let tail = trimmed[codeRange.upperBound...].drop(while: { $0 == " " || $0 == "\t" })
            let digits = tail.prefix { $0.isNumber || $0 == "-" }
            if let code = Int(digits), code != 0 { return true }
        }

        // Check structured error prefixes in the first ~3 lines (tool failure envelopes)
        let head = trimmed.prefix(320)
        let lowerHead = head.lowercased()
        if lowerHead.hasPrefix("error:")
            || lowerHead.hasPrefix("tool error")
            || lowerHead.hasPrefix("failed to ")
            || lowerHead.hasPrefix("fatal:")
            || lowerHead.contains("\"is_error\":true")
            || lowerHead.contains("\"is_error\": true")
            || lowerHead.contains("tool execution failed")
            || lowerHead.contains("permission denied")
            || lowerHead.contains("no such file or directory") {
            return true
        }
        return false
    }

    static func parseArgumentsDict(_ raw: Any?) -> [String: Any]? {
        if let dict = raw as? [String: Any] {
            return dict
        }
        if let str = raw as? String,
           str.first == "{" || str.trimmingCharacters(in: .whitespacesAndNewlines).first == "{",
           let data = str.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
            return obj
        }
        return nil
    }
}
