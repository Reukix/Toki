import AppKit
import RetokenCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Highlighted Search Snippet Helper

struct HighlightedSnippetText: View {
    let text: String
    let terms: [String]
    let highlightColor: Color

    var body: some View {
        Text(attributedSnippet)
    }

    private var attributedSnippet: AttributedString {
        var attr = AttributedString(text)
        let uniqueTerms = terms.filter { !$0.isEmpty }
        guard !uniqueTerms.isEmpty else { return attr }

        for term in uniqueTerms {
            var searchStart = attr.startIndex
            while searchStart < attr.endIndex,
                  let range = attr[searchStart..<attr.endIndex].range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                attr[range].backgroundColor = highlightColor.opacity(0.24)
                attr[range].foregroundColor = .primary
                attr[range].font = .caption.weight(.semibold)
                searchStart = range.upperBound
            }
        }
        return attr
    }
}

// MARK: - Unified Diff Inspector Sheet

struct SessionDiffSheet: View {
    let allDiffs: [SessionFileDiff]
    let initialFilePath: String
    let onJumpToMessage: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedPath: String
    @State private var copiedDiff = false

    init(
        allDiffs: [SessionFileDiff],
        initialFilePath: String,
        onJumpToMessage: @escaping (String) -> Void
    ) {
        self.allDiffs = allDiffs
        self.initialFilePath = initialFilePath
        self.onJumpToMessage = onJumpToMessage
        self._selectedPath = State(initialValue: initialFilePath)
    }

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }

    private var activeDiff: SessionFileDiff? {
        allDiffs.first(where: { $0.resolvedPath == selectedPath }) ?? allDiffs.first
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.headline)
                    .foregroundStyle(accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(activeDiff?.fileName ?? "代码改动 Diff")
                        .font(.headline)
                    if let diff = activeDiff {
                        Text(diff.displayPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()

                if let diff = activeDiff {
                    HStack(spacing: 6) {
                        Text("+\(diff.totalAdded)")
                            .foregroundStyle(costColor)
                        Text("-\(diff.totalRemoved)")
                            .foregroundStyle(NativePalette.quotaColor(for: .critical, scheme: colorScheme))
                        Text("· \(diff.hunks.count) 处改动")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .liquidGlassCapsule()

                    Button {
                        SystemActions.copyToPasteboard(diff.unifiedDiffText())
                        copiedDiff = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.4))
                            copiedDiff = false
                        }
                    } label: {
                        Label(copiedDiff ? "已复制" : "复制 Diff", systemImage: copiedDiff ? "checkmark" : "doc.on.doc")
                    }
                    .glassButton()
                    .controlSize(.small)

                    if FileManager.default.fileExists(atPath: diff.resolvedPath) {
                        Button {
                            SystemActions.openFile(diff.resolvedPath)
                        } label: {
                            Label("打开文件", systemImage: "arrow.up.forward.app")
                        }
                        .glassButton()
                        .controlSize(.small)
                    }
                }

                Button("关闭") { dismiss() }
                    .glassButton(prominent: true)
                    .controlSize(.small)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(NativePalette.windowCanvas(for: colorScheme))

            if allDiffs.count > 1 {
                Divider().opacity(0.45)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(allDiffs) { diff in
                            let isSel = diff.resolvedPath == activeDiff?.resolvedPath
                            Button {
                                selectedPath = diff.resolvedPath
                            } label: {
                                HStack(spacing: 5) {
                                    Text(diff.fileName)
                                        .font(.caption.monospaced().weight(isSel ? .semibold : .regular))
                                    Text("+\(diff.totalAdded)")
                                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(costColor)
                                    if diff.totalRemoved > 0 {
                                        Text("-\(diff.totalRemoved)")
                                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(NativePalette.quotaColor(for: .critical, scheme: colorScheme))
                                    }
                                }
                                .foregroundStyle(isSel ? .primary : .secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .liquidGlassCapsule(tint: isSel ? accentColor.opacity(0.20) : nil, interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                }
                .background(NativePalette.sidebarCanvas(for: colorScheme))
            }

            Divider().opacity(0.5)

            if let diff = activeDiff {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(diff.hunks) { hunk in
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(spacing: 8) {
                                    Text("第 #\(hunk.turnIndex) 轮")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(accentColor.opacity(0.14), in: Capsule())

                                    Text(hunk.toolName)
                                        .font(.caption2.monospaced().weight(.medium))
                                        .foregroundStyle(.secondary)

                                    Text(hunk.action)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)

                                    Spacer()

                                    HStack(spacing: 5) {
                                        if hunk.addedCount > 0 {
                                            Text("+\(hunk.addedCount)")
                                                .foregroundStyle(costColor)
                                        }
                                        if hunk.removedCount > 0 {
                                            Text("-\(hunk.removedCount)")
                                                .foregroundStyle(NativePalette.quotaColor(for: .critical, scheme: colorScheme))
                                        }
                                    }
                                    .font(.caption2.monospacedDigit().weight(.semibold))

                                    Button {
                                        let target = hunk.messageId
                                        dismiss()
                                        onJumpToMessage(target)
                                    } label: {
                                        Label("定位轮次", systemImage: "arrow.turn.down.left")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(accentColor)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))

                                Divider().opacity(0.45)

                                UnifiedDiffLinesView(lines: hunk.lines)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75)
                            )
                        }
                    }
                    .padding(18)
                }
                .scrollContentBackground(.hidden)
                .background(NativePalette.windowCanvas(for: colorScheme))
            } else {
                ContentUnavailableView("暂无可展示的 Diff 内容", systemImage: "doc.plaintext")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 760, idealWidth: 900, minHeight: 520, idealHeight: 640)
    }
}

struct UnifiedDiffLinesView: View {
    let lines: [DiffLine]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let addBg = (colorScheme == .dark ? Color(hex: 0x1B4332) : Color(hex: 0xDCFCE7)).opacity(colorScheme == .dark ? 0.45 : 0.78)
        let remBg = (colorScheme == .dark ? Color(hex: 0x5C1A24) : Color(hex: 0xFEE2E2)).opacity(colorScheme == .dark ? 0.45 : 0.80)
        let addFg = colorScheme == .dark ? Color(hex: 0x6EE7B7) : Color(hex: 0x166534)
        let remFg = colorScheme == .dark ? Color(hex: 0xFDA4AF) : Color(hex: 0x991B1B)
        let hdrBg = NativePalette.accent(for: colorScheme).opacity(0.09)

        ScrollView(.horizontal, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    HStack(spacing: 0) {
                        if line.kind == .hunkHeader {
                            Text(line.text)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(NativePalette.accent(for: colorScheme))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(hdrBg)
                        } else {
                            Text(line.oldLineNumber.map(String.init) ?? "")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(width: 34, alignment: .trailing)
                                .padding(.trailing, 4)

                            Text(line.newLineNumber.map(String.init) ?? "")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(width: 34, alignment: .trailing)
                                .padding(.trailing, 8)

                            Text(prefixChar(for: line.kind))
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(line.kind == .added ? addFg : (line.kind == .removed ? remFg : .secondary))
                                .frame(width: 14, alignment: .center)

                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(line.kind == .added ? addFg : (line.kind == .removed ? remFg : .primary.opacity(0.88)))
                                .textSelection(.enabled)
                                .padding(.trailing, 14)

                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.vertical, 1.5)
                    .background(line.kind == .added ? addBg : (line.kind == .removed ? remBg : Color.clear))
                }
            }
            .frame(minWidth: 680, alignment: .leading)
        }
    }

    private func prefixChar(for kind: DiffLineKind) -> String {
        switch kind {
        case .added: return "+"
        case .removed: return "-"
        case .context: return " "
        case .hunkHeader: return "@"
        }
    }
}

// MARK: - Knowledge Distillation Sheet (Prompt Template & SKILL.md Draft)

enum DistillAssetMode: String, CaseIterable, Identifiable {
    case prompt = "Prompt 模板"
    case skill = "SKILL.md 草稿"
    var id: String { rawValue }
}

struct KnowledgeDistillSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let session: SessionSummary
    let readerModel: SessionReaderModel
    let targetTurn: ConversationTurn?
    let initialMode: DistillAssetMode

    @State private var mode: DistillAssetMode
    @State private var promptDraft: String
    @State private var skillSlug: String
    @State private var skillMarkdown: String
    @State private var copiedToast: Bool = false
    @State private var saveError: String? = nil
    @State private var savedSkillPath: String? = nil
    @State private var isSavingSkill: Bool = false

    init(
        session: SessionSummary,
        readerModel: SessionReaderModel,
        targetTurn: ConversationTurn? = nil,
        annotation: SessionAnnotation? = nil,
        initialMode: DistillAssetMode = .prompt
    ) {
        self.session = session
        self.readerModel = readerModel
        self.targetTurn = targetTurn
        self.initialMode = initialMode
        self._mode = State(initialValue: initialMode)
        self._promptDraft = State(
            initialValue: SessionKnowledgeDistiller.distillPromptTemplate(
                session: session,
                readerModel: readerModel,
                targetTurn: targetTurn,
                annotation: annotation
            )
        )
        let skill = SessionKnowledgeDistiller.distillSkillDraft(
            session: session,
            readerModel: readerModel,
            annotation: annotation
        )
        self._skillSlug = State(initialValue: skill.slug)
        self._skillMarkdown = State(initialValue: skill.markdown)
    }

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.headline)
                    .foregroundStyle(accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(targetTurn != nil ? "提炼第 #\(targetTurn!.turnIndex) 轮为可复用资产" : "从历史会话提炼知识资产")
                        .font(.headline)
                    Text(session.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()

                LiquidSegmentedControl(
                    items: DistillAssetMode.allCases,
                    selection: $mode,
                    compact: true,
                    title: \.rawValue
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(NativePalette.windowCanvas(for: colorScheme))

            Divider().opacity(0.45)

            VStack(alignment: .leading, spacing: 12) {
                if mode == .skill {
                    HStack(spacing: 10) {
                        Text("Skill 目录短名")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("my-workflow-skill", text: $skillSlug)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .frame(width: 220)
                        Text("→ ~/.agents/skills/\(SessionKnowledgeDistiller.sanitizeSlug(skillSlug))/SKILL.md")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                    }
                }

                TextEditor(text: mode == .prompt ? $promptDraft : $skillMarkdown)
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(3.5)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75)
                    )

                if let saveError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(saveError).font(.caption).foregroundStyle(.orange)
                    }
                } else if let savedSkillPath {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(costColor)
                        Text("已保存到 \(savedSkillPath)，「工具」页已自动同步。")
                            .font(.caption)
                            .foregroundStyle(costColor)
                        Spacer()
                        Button("在 Finder 中打开") {
                            SystemActions.revealInFinder(savedSkillPath)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            }
            .padding(18)
            .background(NativePalette.windowCanvas(for: colorScheme))

            Divider().opacity(0.45)

            HStack(spacing: 10) {
                Button("关闭") { dismiss() }
                    .glassButton()
                    .controlSize(.small)
                    .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                Button {
                    let content = mode == .prompt ? promptDraft : skillMarkdown
                    SystemActions.copyToPasteboard(content)
                    copiedToast = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedToast = false
                    }
                } label: {
                    Label(copiedToast ? "已复制" : "复制到剪贴板", systemImage: copiedToast ? "checkmark" : "doc.on.doc")
                }
                .glassButton()
                .controlSize(.small)

                Button {
                    let content = mode == .prompt ? promptDraft : skillMarkdown
                    let filename = mode == .prompt
                        ? "\(SessionKnowledgeDistiller.sanitizeSlug(session.title))-prompt.md"
                        : "SKILL.md"
                    let mdType = UTType(filenameExtension: "md") ?? .plainText
                    SystemActions.saveTextFile(defaultName: filename, content: content, contentType: mdType)
                } label: {
                    Label("另存为 .md…", systemImage: "square.and.arrow.down")
                }
                .glassButton()
                .controlSize(.small)

                if mode == .skill {
                    Button {
                        saveError = nil
                        savedSkillPath = nil
                        isSavingSkill = true
                        let slugToSave = skillSlug
                        let mdToSave = skillMarkdown
                        Task {
                            do {
                                let url = try await appState.saveDistilledSkill(slug: slugToSave, markdown: mdToSave)
                                savedSkillPath = url.path
                            } catch {
                                saveError = error.localizedDescription
                            }
                            isSavingSkill = false
                        }
                    } label: {
                        if isSavingSkill {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label("保存到全局 Skills", systemImage: "sparkles")
                        }
                    }
                    .glassButton(prominent: true)
                    .controlSize(.small)
                    .disabled(isSavingSkill)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(NativePalette.sidebarCanvas(for: colorScheme))
        }
        .frame(minWidth: 680, idealWidth: 780, minHeight: 480, idealHeight: 580)
    }
}

// MARK: - Right Inspector Rail: Session Knowledge Notes & Tags Pane

struct SessionKnowledgeInspectorPane: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    let session: SessionSummary
    let onOpenDistill: (DistillAssetMode) -> Void

    @State private var newTagDraft: String = ""
    @State private var noteDraft: String = ""
    @State private var syncedSessionId: String = ""

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }

    private var annotation: SessionAnnotation {
        appState.annotation(for: session.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Star & Pin Quick Toggles
            HStack(spacing: 6) {
                Button {
                    appState.toggleStar(for: session.id)
                } label: {
                    Label(annotation.isStarred ? "已收藏" : "收藏", systemImage: annotation.isStarred ? "star.fill" : "star")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(annotation.isStarred ? Color.orange : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(annotation.isStarred ? Color.orange.opacity(0.15) : NativePalette.innerTileFill(for: colorScheme))
                        )
                }
                .buttonStyle(.plain)

                Button {
                    appState.togglePin(for: session.id)
                } label: {
                    Label(annotation.isPinned ? "已置顶" : "置顶", systemImage: annotation.isPinned ? "pin.fill" : "pin")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(annotation.isPinned ? accentColor : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(annotation.isPinned ? accentColor.opacity(0.15) : NativePalette.innerTileFill(for: colorScheme))
                        )
                }
                .buttonStyle(.plain)
            }

            // Tags Section
            VStack(alignment: .leading, spacing: 7) {
                Text("标签（可被全文搜索命中）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                if !annotation.tags.isEmpty {
                    FlowTagsWrap(tags: annotation.tags) { tag in
                        HStack(spacing: 4) {
                            Text("#\(tag)")
                                .font(.caption2.weight(.medium))
                            Button {
                                appState.removeTag(tag, from: session.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(accentColor.opacity(0.14), in: Capsule())
                    }
                }

                HStack(spacing: 5) {
                    TextField("输入标签后回车…", text: $newTagDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .onSubmit {
                            commitTag()
                        }
                    Button {
                        commitTag()
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.semibold))
                    }
                    .glassButton()
                    .controlSize(.small)
                    .disabled(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                // Recommended quick tags not yet added
                let remaining = SessionKnowledgeData.recommendedTags.filter { rec in
                    !annotation.tags.contains(where: { $0.caseInsensitiveCompare(rec) == .orderedSame })
                }
                if !remaining.isEmpty {
                    FlowTagsWrap(tags: Array(remaining.prefix(6))) { tag in
                        Button {
                            appState.addTag(tag, to: session.id)
                        } label: {
                            Text("+ \(tag)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(NativePalette.innerTileFill(for: colorScheme), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.4)

            // Personal Notes
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("个人复盘笔记")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if noteDraft != annotation.note {
                        Text("自动保存中…")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }

                TextEditor(text: $noteDraft)
                    .font(.caption)
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 110, maxHeight: 200)
                    .padding(7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(NativePalette.innerTileFill(for: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(NativePalette.innerTileBorder(for: colorScheme), lineWidth: 0.75)
                    )
                    .onChange(of: noteDraft) { _, newValue in
                        guard syncedSessionId == session.id, newValue != annotation.note else { return }
                        appState.updateNote(newValue, for: session.id)
                    }
            }

            Divider().opacity(0.4)

            // Knowledge Distillation Quick Actions
            VStack(alignment: .leading, spacing: 7) {
                Text("沉淀为复用资产")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                Button {
                    onOpenDistill(.prompt)
                } label: {
                    Label("提炼为 Prompt 模板…", systemImage: "text.badge.star")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(NativePalette.innerTileFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    onOpenDistill(.skill)
                } label: {
                    Label("提炼为 SKILL.md 草稿…", systemImage: "sparkles.rectangle.stack")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(costColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(costColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear { syncNoteDraft() }
        .onChange(of: session.id) { _, _ in syncNoteDraft() }
    }

    private func syncNoteDraft() {
        syncedSessionId = session.id
        noteDraft = annotation.note
    }

    private func commitTag() {
        let trimmed = newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.addTag(trimmed, to: session.id)
        newTagDraft = ""
    }
}

/// Simple adaptive horizontal tag wrap layout (SwiftUI `Layout` protocol, macOS 14+).
struct FlowTagsWrap<ItemView: View>: View {
    let tags: [String]
    @ViewBuilder let itemView: (String) -> ItemView

    var body: some View {
        FlowWrapLayout(spacing: 5) {
            ForEach(tags, id: \.self) { tag in
                itemView(tag)
            }
        }
    }
}

private struct FlowWrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 220
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += sz.width + spacing
            rowHeight = max(rowHeight, sz.height)
        }
        return CGSize(width: maxW, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowHeight = max(rowHeight, sz.height)
        }
    }
}
