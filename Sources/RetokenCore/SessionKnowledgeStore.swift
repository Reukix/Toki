import Foundation

// MARK: - Session Annotations (Bookmarks, Pins, Tags, Personal Notes)

public struct SessionAnnotation: Codable, Hashable, Sendable, Identifiable {
    public var id: String { sessionId }
    public var sessionId: String
    public var isStarred: Bool
    public var isPinned: Bool
    public var tags: [String]
    public var note: String
    public var updatedAt: Date

    public init(
        sessionId: String,
        isStarred: Bool = false,
        isPinned: Bool = false,
        tags: [String] = [],
        note: String = "",
        updatedAt: Date = Date()
    ) {
        self.sessionId = sessionId
        self.isStarred = isStarred
        self.isPinned = isPinned
        self.tags = Self.normalizeTags(tags)
        self.note = note
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        !isStarred
            && !isPinned
            && tags.isEmpty
            && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func normalizeTags(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in raw {
            let cleaned = tag
                .trimmingCharacters(in: CharacterSet(charactersIn: "# \t\n\r"))
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            guard !cleaned.isEmpty, cleaned.count <= 28 else { continue }
            let key = cleaned.lowercased()
            if seen.insert(key).inserted {
                result.append(cleaned)
            }
        }
        return result
    }
}

public struct SessionKnowledgeData: Codable, Hashable, Sendable {
    public var version: Int
    public var annotations: [String: SessionAnnotation]

    public static let recommendedTags: [String] = [
        "架构方案",
        "踩坑记录",
        "性能优化",
        "重构",
        "Bug 排查",
        "可复用 Prompt"
    ]

    public static let empty = SessionKnowledgeData(version: 1, annotations: [:])

    public init(version: Int = 1, annotations: [String: SessionAnnotation] = [:]) {
        self.version = version
        self.annotations = annotations
    }

    public func annotation(for sessionId: String) -> SessionAnnotation? {
        annotations[sessionId]
    }

    public var starredSessionIds: Set<String> {
        Set(annotations.values.filter(\.isStarred).map(\.sessionId))
    }

    public var pinnedSessionIds: Set<String> {
        Set(annotations.values.filter(\.isPinned).map(\.sessionId))
    }

    public var allTagCounts: [(tag: String, count: Int)] {
        var counts: [String: (display: String, count: Int)] = [:]
        for ann in annotations.values {
            for tag in ann.tags {
                let key = tag.lowercased()
                if var entry = counts[key] {
                    entry.count += 1
                    counts[key] = entry
                } else {
                    counts[key] = (tag, 1)
                }
            }
        }
        return counts.values
            .map { (tag: $0.display, count: $0.count) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.tag.localizedCaseInsensitiveCompare(rhs.tag) == .orderedAscending
            }
    }
}

public enum SessionKnowledgeStore {
    public static func defaultFileURL() -> URL {
        AppStoragePaths.appSupportDirectory()
            .appendingPathComponent("session-knowledge-v1.json")
    }

    public static func load(from url: URL = defaultFileURL()) -> SessionKnowledgeData {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return .empty
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(SessionKnowledgeData.self, from: data) {
            return decoded
        }
        return .empty
    }

    public static func save(_ storeData: SessionKnowledgeData, to url: URL = defaultFileURL()) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(storeData) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Knowledge Distillation (Reusable Prompt & SKILL.md Generator)

public struct DistilledSkillDraft: Hashable, Sendable {
    public let slug: String
    public let name: String
    public let description: String
    public let markdown: String

    public init(slug: String, name: String, description: String, markdown: String) {
        self.slug = slug
        self.name = name
        self.description = description
        self.markdown = markdown
    }
}

public enum SessionKnowledgeDistiller {
    /// Distills a session (or single conversation turn) into a clean, reusable Prompt template.
    public static func distillPromptTemplate(
        session: SessionSummary,
        readerModel: SessionReaderModel,
        targetTurn: ConversationTurn? = nil,
        annotation: SessionAnnotation? = nil
    ) -> String {
        var lines: [String] = []
        lines.append("# 任务目标")
        if let turn = targetTurn, let prompt = turn.userMessage?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            lines.append(prompt)
        } else if let firstUser = readerModel.turns.first?.userMessage?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !firstUser.isEmpty {
            lines.append(firstUser)
        } else {
            lines.append(session.title)
        }
        lines.append("")

        lines.append("# 项目上下文")
        lines.append("- 项目：`\(session.projectName)`\(session.gitBranch.map { "（分支 `\($0)`）" } ?? "")")
        let files: [String]
        if let turn = targetTurn, !turn.summary.modifiedFileNames.isEmpty {
            files = turn.summary.modifiedFileNames
        } else {
            files = readerModel.changedFiles.prefix(8).map(\.displayPath)
        }
        if !files.isEmpty {
            lines.append("- 重点关注文件：")
            for f in files {
                lines.append("  - `\(f)`")
            }
        }
        if let note = annotation?.note.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            lines.append("- 关键约束与备注：\(note)")
        }
        lines.append("")

        if let turn = targetTurn, let reply = turn.finalAssistantMessage?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty {
            lines.append("# 参考实现思路")
            lines.append(truncateBlock(reply, maxChars: 900))
            lines.append("")
        } else if readerModel.outline.count > 1 {
            lines.append("# 执行步骤参考")
            for item in readerModel.outline.prefix(6) {
                lines.append("\(item.turnIndex). \(item.promptPreview)")
            }
            lines.append("")
        }

        lines.append("# 验收标准")
        lines.append("- 保持改动最小且符合项目既有架构风格")
        lines.append("- 补充或运行单元测试并确认全部通过")
        return lines.joined(separator: "\n")
    }

    /// Distills a completed session into a ready-to-save `SKILL.md` draft with valid YAML frontmatter.
    public static func distillSkillDraft(
        session: SessionSummary,
        readerModel: SessionReaderModel,
        annotation: SessionAnnotation? = nil
    ) -> DistilledSkillDraft {
        let slug = makeSlug(from: session.title, fallbackProject: session.projectName)
        let summaryDesc: String = {
            if let note = annotation?.note.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                return singleLine(note, maxChars: 140)
            }
            return singleLine("基于历史实践沉淀的工作流：\(session.title)（适用于 \(session.projectName) 及同类场景）。", maxChars: 140)
        }()

        var md: [String] = []
        md.append("---")
        md.append("name: \(slug)")
        let escapedDesc = summaryDesc
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        md.append("description: \"\(escapedDesc)\"")
        md.append("---")
        md.append("")
        md.append("# \(session.title)")
        md.append("")
        md.append("## 适用场景")
        if let tags = annotation?.tags, !tags.isEmpty {
            md.append("- 标签：\(tags.joined(separator: "、"))")
        }
        md.append("- 来源项目：`\(session.projectName)`（原工具：\(session.source.displayName)）")
        if let note = annotation?.note.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            md.append("- 核心经验：\(note)")
        }
        md.append("")

        md.append("## 推荐执行步骤")
        if readerModel.outline.isEmpty {
            md.append("1. 检查目标目录与相关源码文件，确认最小改动范围。")
            md.append("2. 实施修改并运行测试验证。")
        } else {
            for item in readerModel.outline.prefix(8) {
                let stepNote = item.modifiedFileCount > 0 ? "（涉及 \(item.modifiedFileCount) 个文件改动）" : ""
                md.append("\(item.turnIndex). \(item.promptPreview)\(stepNote)")
            }
        }
        md.append("")

        if !readerModel.changedFiles.isEmpty {
            md.append("## 关键涉及文件")
            for f in readerModel.changedFiles.prefix(12) {
                md.append("- `\(f.displayPath)`（\(f.lastAction) ×\(f.editCount)）")
            }
            md.append("")
        }

        if let lastAnswer = readerModel.turns.last?.finalAssistantMessage?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lastAnswer.isEmpty {
            md.append("## 验证与注意事项")
            md.append(truncateBlock(lastAnswer, maxChars: 900))
            md.append("")
        }

        if readerModel.totalErrors > 0 {
            md.append("## 已知避坑提示")
            md.append("- 原会话过程中曾出现 \(readerModel.totalErrors) 处工具执行报错，执行前请确认依赖路径、权限与构建缓存状态。")
            md.append("")
        }

        return DistilledSkillDraft(
            slug: slug,
            name: session.title,
            description: summaryDesc,
            markdown: md.joined(separator: "\n")
        )
    }

    /// Saves a distilled `SKILL.md` into `~/.agents/skills/<slug>/SKILL.md` (or a custom root for tests).
    public static func saveSkillDraft(
        slug rawSlug: String,
        markdown: String,
        rootDirectory: String? = nil,
        overwrite: Bool = false
    ) throws -> URL {
        let safeSlug = sanitizeSlug(rawSlug)
        let baseDir: URL
        if let rootDirectory, !rootDirectory.isEmpty {
            baseDir = URL(fileURLWithPath: (rootDirectory as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            baseDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".agents/skills", isDirectory: true)
        }
        let skillDir = baseDir.appendingPathComponent(safeSlug, isDirectory: true)
        let skillFile = skillDir.appendingPathComponent("SKILL.md")

        let fm = FileManager.default
        if fm.fileExists(atPath: skillFile.path), !overwrite {
            throw NSError(
                domain: "com.toki.knowledge",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "技能目录「\(safeSlug)」已存在，请更换英文短名后再保存。"]
            )
        }

        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try markdown.write(to: skillFile, atomically: true, encoding: .utf8)
        return skillFile
    }

    public static func sanitizeSlug(_ raw: String) -> String {
        let lower = raw.lowercased()
        var out = ""
        var prevDash = false
        for ch in lower {
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") {
                out.append(ch)
                prevDash = false
            } else if (ch == "-" || ch == "_" || ch == " " || ch == "/"), !prevDash, !out.isEmpty {
                out.append("-")
                prevDash = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "session-skill" : String(trimmed.prefix(48))
    }

    private static func makeSlug(from title: String, fallbackProject: String) -> String {
        let asciiPart = sanitizeSlug(title)
        if asciiPart != "session-skill" && asciiPart.count >= 4 {
            return asciiPart
        }
        let projSlug = sanitizeSlug(fallbackProject)
        return projSlug == "session-skill" ? "custom-workflow" : "\(projSlug)-workflow"
    }

    private static func singleLine(_ text: String, maxChars: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count <= maxChars { return collapsed }
        return String(collapsed.prefix(maxChars - 1)) + "…"
    }

    private static func truncateBlock(_ text: String, maxChars: Int) -> String {
        if text.count <= maxChars { return text }
        return String(text.prefix(maxChars)) + "\n…（已节选）"
    }
}
