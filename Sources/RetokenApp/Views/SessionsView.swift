import AppKit
import RetokenCore
import SwiftUI
import UniformTypeIdentifiers

private struct ProjectSessionGroup: Identifiable {
    let projectName: String
    let projectPath: String?
    let sessions: [SessionSummary]
    let totalCostUSD: Double
    let latestDate: Date

    var id: String { projectName }
}

private enum SessionInspectorTab: String, CaseIterable, Identifiable {
    case outline = "大纲"
    case changedFiles = "改动文件"
    case knowledge = "笔记"

    var id: String { rawValue }
}

private struct DistillRequest: Identifiable {
    let id = UUID()
    let session: SessionSummary
    let readerModel: SessionReaderModel
    let targetTurn: ConversationTurn?
    let initialMode: DistillAssetMode
}

private struct DiffSheetRequest: Identifiable {
    let id = UUID()
    let allDiffs: [SessionFileDiff]
    let initialPath: String
}

struct SessionsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var collapsedFolders: Set<String> = []
    @State private var expandedSubagentParents: Set<String> = []
    @State private var compactReadingMode: Bool = false
    @State private var showInspectorRail: Bool = false
    @State private var inspectorTab: SessionInspectorTab = .outline
    @State private var expandedCompactTurnIds: Set<String> = []
    @State private var pendingScrollTargetId: String? = nil
    @State private var showThinking: Bool = true
    @State private var showTools: Bool = true
    @State private var onlyUserMessages: Bool = false
    @State private var onlyAttachments: Bool = false
    @State private var transcriptSearch: String = ""
    @State private var previewingImage: TranscriptAttachment? = nil
    @State private var copiedMarkdownToast: Bool = false
    @FocusState private var isTranscriptSearchFocused: Bool

    // Knowledge Base: Full-text search, Diff inspector & Knowledge distillation sheets
    @State private var fullTextSearchEnabled: Bool = true
    @State private var ftsScope: SearchScopeFilter = .all
    @State private var ftsHits: [SessionSearchHit] = []
    @State private var isSearchingFTS: Bool = false
    @State private var activeDiffSheet: DiffSheetRequest? = nil
    @State private var activeDistillSheet: DistillRequest? = nil

    // Memoized left-pane folder groups so SwiftUI body passes don't re-group/re-sort hundreds of sessions.
    @State private var cachedFolderGroups: [ProjectSessionGroup] = []
    @State private var cachedFolderSignature: String = ""

    // Cached transcript filter, reader model, diffs & context trajectory results so hovering/scrolling never rescans messages.
    @State private var cachedFilteredMessages: [TranscriptMessage] = []
    @State private var cachedReaderModel: SessionReaderModel = .empty
    @State private var cachedFileDiffs: [String: SessionFileDiff] = [:]
    @State private var cachedContextTrajectory: SessionContextTrajectory = .empty
    @State private var cachedAttachmentMessageCount: Int = 0
    @State private var cachedAverageSpeed: Double? = nil
    @State private var cachedFilterSignature: String = ""

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }

    private var ftsSearchTaskKey: String {
        let q = appState.sessionSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard fullTextSearchEnabled, !q.isEmpty else { return "" }
        return "\(q)|\(ftsScope.rawValue)|\(appState.sessionSourceFilter?.rawValue ?? "")|\(appState.sessionProjectFilter ?? "")|\(appState.sessionOnlyStarred)|\(appState.sessionTagFilter ?? "")|\(appState.useDemoData)|\(appState.searchIndexStatus.indexedDocumentCount)"
    }

    private var isShowingFTSResults: Bool {
        fullTextSearchEnabled && !appState.sessionSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var folderGroupSignature: String {
        let sessions = appState.filteredSessions
        var hasher = Hasher()
        hasher.combine(sessions.count)
        hasher.combine(appState.sessionSortOrder)
        hasher.combine(appState.sessionCostsUSD.count)
        for s in sessions {
            hasher.combine(s.id)
            hasher.combine(Int(s.updatedAt.timeIntervalSince1970))
            if let cost = appState.sessionCostsUSD[s.id] {
                hasher.combine(Int((cost * 1000).rounded()))
            }
        }
        return "\(hasher.finalize())"
    }

    private func recomputeFolderGroups() {
        let sig = folderGroupSignature
        guard sig != cachedFolderSignature else { return }
        cachedFolderGroups = buildFolderGroups(from: appState.filteredSessions)
        cachedFolderSignature = sig
    }

    var body: some View {
        VStack(spacing: 0) {
            filterHeaderBar
            Divider().opacity(0.5)

            HStack(spacing: 0) {
                sessionBrowserPane
                    .frame(width: 356)

                Rectangle()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.075))
                    .frame(width: 1)

                sessionDetailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(item: $previewingImage) { attachment in
            ImageLightboxSheet(attachment: attachment)
        }
        .sheet(item: $activeDiffSheet) { req in
            SessionDiffSheet(
                allDiffs: req.allDiffs,
                initialFilePath: req.initialPath,
                onJumpToMessage: { targetId in
                    jumpWithinCurrentTranscript(to: targetId)
                }
            )
        }
        .sheet(item: $activeDistillSheet) { req in
            KnowledgeDistillSheet(
                session: req.session,
                readerModel: req.readerModel,
                targetTurn: req.targetTurn,
                annotation: appState.knowledgeData.annotation(for: req.session.id),
                initialMode: req.initialMode
            )
            .environment(appState)
        }
        .onAppear {
            recomputeFolderGroups()
            consumePendingCrossSessionScrollIfReady()
        }
        .onChange(of: folderGroupSignature) { _, _ in
            recomputeFolderGroups()
        }
        .onChange(of: appState.selectedSessionId) { _, _ in
            transcriptSearch = ""
            onlyUserMessages = false
            onlyAttachments = false
            expandedCompactTurnIds.removeAll()
            pendingScrollTargetId = nil
        }
        .onChange(of: appState.pendingSessionScrollToken) { _, _ in
            consumePendingCrossSessionScrollIfReady()
        }
        .task(id: ftsSearchTaskKey) {
            let query = appState.sessionSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard fullTextSearchEnabled, !query.isEmpty else {
                ftsHits = []
                isSearchingFTS = false
                return
            }
            isSearchingFTS = true
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let hits = await appState.searchKnowledgeBase(
                query: query,
                sourceFilter: appState.sessionSourceFilter,
                projectFilter: appState.sessionProjectFilter,
                scope: ftsScope,
                onlyStarred: appState.sessionOnlyStarred,
                tagFilter: appState.sessionTagFilter,
                limit: 60
            )
            guard !Task.isCancelled else { return }
            ftsHits = hits
            isSearchingFTS = false
        }
        .background {
            Group {
                Button("") {
                    guard appState.selectedTab == .sessions else { return }
                    isTranscriptSearchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("") {
                    guard appState.selectedTab == .sessions else { return }
                    stepSessionSelection(delta: -1)
                }
                .keyboardShortcut(.upArrow, modifiers: .option)

                Button("") {
                    guard appState.selectedTab == .sessions else { return }
                    stepSessionSelection(delta: 1)
                }
                .keyboardShortcut(.downArrow, modifiers: .option)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
        }
        .onKeyPress(.upArrow) {
            guard appState.selectedTab == .sessions, !isTranscriptSearchFocused else { return .ignored }
            stepSessionSelection(delta: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard appState.selectedTab == .sessions, !isTranscriptSearchFocused else { return .ignored }
            stepSessionSelection(delta: 1)
            return .handled
        }
    }

    private func stepSessionSelection(delta: Int) {
        let visibleList: [SessionSummary]
        if appState.groupSessionsByFolder {
            let groups = cachedFolderSignature == folderGroupSignature
                ? cachedFolderGroups
                : buildFolderGroups(from: appState.filteredSessions)
            visibleList = groups
                .filter { !collapsedFolders.contains($0.projectName) }
                .flatMap(\.sessions)
        } else {
            visibleList = appState.filteredSessions
        }
        guard !visibleList.isEmpty else { return }
        guard let currentId = appState.selectedSessionId,
              let idx = visibleList.firstIndex(where: { $0.id == currentId }) else {
            appState.selectedSessionId = visibleList.first?.id
            return
        }
        let nextIdx = max(0, min(visibleList.count - 1, idx + delta))
        if nextIdx != idx {
            appState.selectedSessionId = visibleList[nextIdx].id
        }
    }

    private func launchResumeInTerminal(for session: SessionSummary) {
        SystemActions.launchCLICommandInTerminal(
            SystemActions.resumeBaseCLICommand(for: session),
            directory: session.projectPath,
            preferredBundleId: appState.preferredTerminalBundleId
        )
    }

    private func jumpWithinCurrentTranscript(to messageId: String) {
        guard !messageId.isEmpty else { return }
        if messageId == "__note__" {
            inspectorTab = .knowledge
            showInspectorRail = true
            return
        }
        if messageId == "__files__" {
            inspectorTab = .changedFiles
            showInspectorRail = true
            return
        }
        if messageId == "__meta__" {
            return
        }
        // Ensure target message isn't hidden by compact mode, search query, or filters
        if !transcriptSearch.isEmpty {
            transcriptSearch = ""
        }
        if compactReadingMode, !cachedReaderModel.turns.contains(where: { $0.id == messageId }) {
            compactReadingMode = false
        }
        if onlyUserMessages || onlyAttachments {
            onlyUserMessages = false
            onlyAttachments = false
        }
        if !showTools {
            showTools = true
        }
        pendingScrollTargetId = messageId
    }

    private func consumePendingCrossSessionScrollIfReady() {
        guard let targetId = appState.pendingSessionScrollTargetId,
              let currentId = appState.selectedSessionId,
              appState.loadedTranscripts[currentId] != nil else { return }
        if let expectedSessionId = appState.pendingSessionScrollTargetSessionId,
           expectedSessionId != currentId {
            return
        }
        appState.pendingSessionScrollTargetId = nil
        appState.pendingSessionScrollTargetSessionId = nil
        appState.pendingSessionSearchHighlight = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            guard appState.selectedSessionId == currentId else { return }
            jumpWithinCurrentTranscript(to: targetId)
        }
    }

    // MARK: - Top Liquid Glass Filter Bar
    private var filterHeaderBar: some View {
        @Bindable var state = appState
        let activeIds = Set(appState.activeSessions.map(\.id))
        let scopedAnnotations = appState.knowledgeData.annotations.filter { activeIds.contains($0.key) }
        let starredCount = scopedAnnotations.values.filter(\.isStarred).count
        let allTags: [(tag: String, count: Int)] = {
            var counts: [String: Int] = [:]
            for ann in scopedAnnotations.values {
                for t in ann.tags {
                    counts[t, default: 0] += 1
                }
            }
            return counts.map { ($0.key, $0.value) }.sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                return $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending
            }
        }()

        return HStack(spacing: 8) {
            LiquidGlassGroup(spacing: 6) {
                HStack(spacing: 5) {
                    agentFilterChip(nil, title: "全部", count: appState.sessionCount(for: nil))
                    ForEach(AgentSource.allCases) { src in
                        agentFilterChip(src, title: src.shortName, count: appState.sessionCount(for: src))
                    }
                }
            }

            // Starred Filter Pill
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    appState.sessionOnlyStarred.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: appState.sessionOnlyStarred ? "star.fill" : "star")
                        .font(.system(size: 10.5))
                        .foregroundStyle(appState.sessionOnlyStarred ? Color.orange : .secondary)
                    Text("收藏")
                        .font(.caption.weight(appState.sessionOnlyStarred ? .semibold : .medium))
                    if starredCount > 0 {
                        Text("\(starredCount)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .liquidGlassCapsule(tint: appState.sessionOnlyStarred ? Color.orange.opacity(0.18) : nil, interactive: true)
            }
            .buttonStyle(.plain)
            .help("仅查看已星标收藏的知识会话")

            // Tag Filter Dropdown (shown when any tags exist or active)
            if !allTags.isEmpty || appState.sessionTagFilter != nil {
                Menu {
                    Button {
                        appState.sessionTagFilter = nil
                    } label: {
                        HStack {
                            Text("全部标签")
                            if appState.sessionTagFilter == nil { Image(systemName: "checkmark") }
                        }
                    }
                    Divider()
                    ForEach(allTags, id: \.tag) { item in
                        Button {
                            appState.sessionTagFilter = item.tag
                        } label: {
                            HStack {
                                Text("#\(item.tag) (\(item.count))")
                                if appState.sessionTagFilter?.caseInsensitiveCompare(item.tag) == .orderedSame {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(appState.sessionTagFilter != nil ? accentColor : .secondary)
                        Text(appState.sessionTagFilter.map { "#\($0)" } ?? "标签")
                            .font(.caption.weight(appState.sessionTagFilter != nil ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule(tint: appState.sessionTagFilter != nil ? accentColor.opacity(0.18) : nil, interactive: true)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("按知识标签筛选会话")
            }

            if let proj = appState.sessionProjectFilter {
                Button {
                    appState.sessionProjectFilter = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.fill")
                            .font(.caption2)
                        Text(proj)
                            .font(.caption.weight(.medium))
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule(tint: accentColor.opacity(0.18), interactive: true)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            LiquidGlassGroup(spacing: 7) {
                HStack(spacing: 7) {
                    // Unified Liquid Glass Search Capsule (supports FTS5 Full-Text Search!)
                    GlassSearchField(
                        placeholder: fullTextSearchEnabled ? "全文搜索对话、报错、文件、笔记…" : "搜索标题、项目、模型…",
                        text: $state.sessionSearchQuery
                    )
                    .frame(width: 232)

                    Button {
                        fullTextSearchEnabled.toggle()
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "text.magnifyingglass")
                                .font(.system(size: 10.5))
                            Text("全文")
                                .font(.caption2.weight(fullTextSearchEnabled ? .semibold : .medium))
                        }
                        .foregroundStyle(fullTextSearchEnabled ? accentColor : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .liquidGlassCapsule(tint: fullTextSearchEnabled ? accentColor.opacity(0.18) : nil, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help(fullTextSearchEnabled ? "已开启 SQLite FTS5 跨会话全文搜索（点击切为仅标题筛选）" : "当前仅按标题/元数据筛选（点击开启全文搜索）")

                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                            appState.groupSessionsByFolder.toggle()
                        }
                    } label: {
                        Image(systemName: appState.groupSessionsByFolder ? "folder.fill" : "list.bullet")
                            .font(.caption)
                    }
                    .glassButton()
                    .controlSize(.small)
                    .help(appState.groupSessionsByFolder ? "按目录分组（点击切平铺）" : "平铺列表（点击按目录分组）")

                    Menu {
                        Picker("排序", selection: $state.sessionSortOrder) {
                            ForEach(SessionSortOrder.allCases) { order in
                                Text(order.label).tag(order)
                            }
                        }
                        Divider()
                        Toggle("平铺显示子代理会话", isOn: $state.includeSubagents)
                    } label: {
                        Label(appState.sessionSortOrder.label, systemImage: "arrow.up.arrow.down")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule(interactive: true)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func agentFilterChip(_ source: AgentSource?, title: String, count: Int) -> some View {
        let isSelected = appState.sessionSourceFilter == source
        let tintColor: Color? = isSelected ? (source?.accentColor ?? accentColor).opacity(0.22) : nil

        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                appState.sessionSourceFilter = source
            }
        } label: {
            HStack(spacing: 5) {
                if let source {
                    AgentLogoView(source: source, size: 13)
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .liquidGlassCapsule(tint: tintColor, interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Left Session Browser (Crash-Free LazyVStack Tree + FTS5 Full-Text Results)
    private var sessionBrowserPane: some View {
        let sessions = appState.filteredSessions

        return VStack(spacing: 0) {
            if isShowingFTSResults {
                ftsSearchResultsPane
            } else if sessions.isEmpty {
                ContentUnavailableView(
                    "未找到匹配的会话",
                    systemImage: "tray",
                    description: Text(appState.activeSessions.isEmpty
                                      ? "可在「设置」中配置本地日志目录或启用演示数据。"
                                      : "请尝试调整筛选条件、取消收藏/标签筛选或清空搜索关键词。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        if appState.groupSessionsByFolder {
                            let groups = cachedFolderSignature == folderGroupSignature
                                ? cachedFolderGroups
                                : buildFolderGroups(from: sessions)
                            HStack {
                                Text("\(groups.count) 个项目 · \(sessions.count) 个会话")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Button(collapsedFolders.count == groups.count ? "全部展开" : "全部折叠") {
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                                        if collapsedFolders.count == groups.count {
                                            collapsedFolders.removeAll()
                                        } else {
                                            collapsedFolders = Set(groups.map(\.projectName))
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.bottom, 4)

                            ForEach(groups) { group in
                                folderSection(group)
                            }
                        } else {
                            ForEach(sessions) { session in
                                sessionRowWithSubagentTree(session: session, indented: false, showProjectBadge: true)
                            }
                        }
                    }
                    .padding(10)
                }
                .scrollContentBackground(.hidden)
            }

            if appState.searchIndexStatus.isIndexing {
                Divider().opacity(0.35)
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text("全文检索索引中 \(appState.searchIndexStatus.indexedSessionCount)/\(appState.searchIndexStatus.totalSessionCount)…")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .background(NativePalette.sidebarCanvas(for: colorScheme))
    }

    @ViewBuilder
    private func sessionRowWithSubagentTree(session: SessionSummary, indented: Bool, showProjectBadge: Bool) -> some View {
        let children = appState.includeSubagents ? [] : appState.childSubagents(for: session)
        let isExpanded = expandedSubagentParents.contains(session.id)
        let ann = appState.knowledgeData.annotation(for: session.id)
        let effectiveCost = children.isEmpty
            ? appState.estimatedCostUSD(for: session)
            : appState.combinedCostUSD(for: session)
        let effectiveTokens: Int? = children.isEmpty
            ? nil
            : appState.combinedTotalTokens(for: session)

        VStack(spacing: 3) {
            SessionBrowserRow(
                session: session,
                costText: appState.pricing.formatCost(usd: effectiveCost, compact: true),
                tokensOverride: effectiveTokens,
                isSelected: appState.selectedSessionId == session.id,
                isLiveActive: Date().timeIntervalSince(session.updatedAt) < 300,
                isStarred: ann?.isStarred ?? false,
                isPinned: ann?.isPinned ?? false,
                tags: ann?.tags ?? [],
                hasNote: !(ann?.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                subagentCount: children.count,
                isSubagentTreeExpanded: isExpanded,
                accentColor: accentColor,
                costColor: costColor,
                indented: indented,
                showProjectBadge: showProjectBadge,
                onToggleSubagentTree: children.isEmpty ? nil : {
                    withAnimation(.spring(response: 0.2, dampingFraction: 0.86)) {
                        if isExpanded {
                            expandedSubagentParents.remove(session.id)
                        } else {
                            expandedSubagentParents.insert(session.id)
                        }
                    }
                }
            ) {
                appState.selectedSessionId = session.id
            }
            .contextMenu { sessionContextMenu(for: session) }

            if !children.isEmpty && isExpanded {
                VStack(spacing: 3) {
                    ForEach(children) { child in
                        let childAnn = appState.knowledgeData.annotation(for: child.id)
                        SessionBrowserRow(
                            session: child,
                            costText: appState.pricing.formatCost(usd: appState.estimatedCostUSD(for: child), compact: true),
                            isSelected: appState.selectedSessionId == child.id,
                            isLiveActive: Date().timeIntervalSince(child.updatedAt) < 300,
                            isStarred: childAnn?.isStarred ?? false,
                            isPinned: childAnn?.isPinned ?? false,
                            tags: childAnn?.tags ?? [],
                            hasNote: !(childAnn?.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                            subagentCount: 0,
                            isSubagentTreeExpanded: false,
                            accentColor: accentColor,
                            costColor: costColor,
                            indented: true,
                            showProjectBadge: false,
                            isChildSubagent: true,
                            onToggleSubagentTree: nil
                        ) {
                            appState.selectedSessionId = child.id
                        }
                        .contextMenu { sessionContextMenu(for: child) }
                    }
                }
                .padding(.leading, indented ? 18 : 12)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(accentColor.opacity(0.28))
                        .frame(width: 2)
                        .padding(.leading, indented ? 13 : 7)
                        .padding(.vertical, 4)
                }
            }
        }
    }

    private var ftsSearchResultsPane: some View {
        VStack(spacing: 0) {
            // Scope Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(SearchScopeFilter.allCases) { scope in
                        let isSel = ftsScope == scope
                        Button {
                            ftsScope = scope
                        } label: {
                            Text(scope.rawValue)
                                .font(.system(size: 10.5, weight: isSel ? .semibold : .medium))
                                .foregroundStyle(isSel ? accentColor : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    isSel ? accentColor.opacity(0.16) : Color.primary.opacity(0.045),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }

            Divider().opacity(0.4)

            if isSearchingFTS && ftsHits.isEmpty {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在全文检索历史会话…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if ftsHits.isEmpty {
                ContentUnavailableView(
                    "全文索引中未找到匹配内容",
                    systemImage: "text.magnifyingglass",
                    description: Text("尝试更换关键词、切换检索范围，或等待后台索引完成。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        HStack {
                            Text("命中 \(ftsHits.count) 场会话（点击直达对应轮次）")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 2)

                        ForEach(ftsHits) { hit in
                            FTSSearchHitRow(
                                hit: hit,
                                isSelected: appState.selectedSessionId == hit.sessionId,
                                accentColor: accentColor,
                                colorScheme: colorScheme
                            ) {
                                selectFTSHit(hit)
                            }
                        }
                    }
                    .padding(10)
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func selectFTSHit(_ hit: SessionSearchHit) {
        if appState.selectedSessionId == hit.sessionId {
            jumpWithinCurrentTranscript(to: hit.messageId)
        } else {
            appState.selectedSessionId = hit.sessionId
            appState.pendingSessionScrollTargetId = hit.messageId
            appState.pendingSessionScrollTargetSessionId = hit.sessionId
            appState.pendingSessionSearchHighlight = appState.sessionSearchQuery
        }
    }

    private func folderSection(_ group: ProjectSessionGroup) -> some View {
        let isCollapsed = collapsedFolders.contains(group.projectName)

        return VStack(spacing: 3) {
            Button {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    if isCollapsed {
                        collapsedFolders.remove(group.projectName)
                    } else {
                        collapsedFolders.insert(group.projectName)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Image(systemName: "folder.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(group.projectName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Text("\(group.sessions.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary.opacity(0.65), in: Capsule())
                    Spacer()
                    Text(appState.pricing.formatCost(usd: group.totalCostUSD, compact: true))
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(costColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isCollapsed {
                ForEach(group.sessions) { session in
                    sessionRowWithSubagentTree(session: session, indented: true, showProjectBadge: false)
                }
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func sessionContextMenu(for session: SessionSummary) -> some View {
        let starred = appState.isStarred(session.id)
        let pinned = appState.isPinned(session.id)
        Button {
            appState.toggleStar(for: session.id)
        } label: {
            Label(starred ? "取消星标收藏" : "星标收藏", systemImage: starred ? "star.slash" : "star.fill")
        }
        Button {
            appState.togglePin(for: session.id)
        } label: {
            Label(pinned ? "取消置顶" : "置顶会话", systemImage: pinned ? "pin.slash" : "pin.fill")
        }
        Button {
            appState.selectedSessionId = session.id
            inspectorTab = .knowledge
            showInspectorRail = true
        } label: {
            Label("编辑标签与笔记…", systemImage: "tag")
        }
        Divider()
        if !session.filePath.hasPrefix("demo://") {
            Button {
                launchResumeInTerminal(for: session)
            } label: {
                Label("在终端续聊", systemImage: "terminal.fill")
            }
        }
        Button("复制续聊命令") {
            SystemActions.copyToPasteboard(SystemActions.resumeShellCommand(for: session))
        }
        if let projPath = session.projectPath, !projPath.isEmpty {
            Button("在终端中打开项目目录") {
                SystemActions.openInTerminal(projPath, preferredBundleId: appState.preferredTerminalBundleId)
            }
        }
        Divider()
        if !session.filePath.hasPrefix("demo://") {
            Button("在 Finder 中显示日志文件") {
                SystemActions.revealInFinder(session.filePath)
            }
        }
        if let projPath = session.projectPath {
            Button("复制项目路径") {
                SystemActions.copyToPasteboard(projPath)
            }
        }
        Button("复制会话 ID") {
            SystemActions.copyToPasteboard(session.sessionId)
        }
    }

    private func buildFolderGroups(from sessions: [SessionSummary]) -> [ProjectSessionGroup] {
        let grouped = Dictionary(grouping: sessions, by: \.projectName)
        let includeSub = appState.includeSubagents
        let groups = grouped.map { name, items -> ProjectSessionGroup in
            let cost = items.reduce(0.0) { acc, s in
                acc + (includeSub ? appState.estimatedCostUSD(for: s) : appState.combinedCostUSD(for: s))
            }
            let latest = items.map(\.updatedAt).max() ?? .distantPast
            let path = items.compactMap(\.projectPath).first
            return ProjectSessionGroup(
                projectName: name,
                projectPath: path,
                sessions: items,
                totalCostUSD: cost,
                latestDate: latest
            )
        }
        switch appState.sessionSortOrder {
        case .recent:
            return groups.sorted { $0.latestDate > $1.latestDate }
        case .highestCost:
            return groups.sorted { $0.totalCostUSD > $1.totalCostUSD }
        case .mostTokens:
            return groups.sorted { lhs, rhs in
                let lt = lhs.sessions.reduce(0) { $0 + (includeSub ? $1.totalUsage.totalTokens : appState.combinedTotalTokens(for: $1)) }
                let rt = rhs.sessions.reduce(0) { $0 + (includeSub ? $1.totalUsage.totalTokens : appState.combinedTotalTokens(for: $1)) }
                return lt > rt
            }
        case .mostMessages:
            return groups.sorted {
                $0.sessions.reduce(0) { $0 + $1.messageCount } > $1.sessions.reduce(0) { $0 + $1.messageCount }
            }
        }
    }

    // MARK: - Right Detail Pane
    private func recomputeTranscriptCache(for session: SessionSummary, allMessages: [TranscriptMessage], signature: String) {
        cachedFilteredMessages = filterMessages(allMessages)
        cachedReaderModel = SessionReaderModel.build(from: allMessages, projectPath: session.projectPath)
        cachedFileDiffs = SessionDiffBuilder.buildDiffs(from: allMessages, projectPath: session.projectPath)
        cachedContextTrajectory = SessionContextTrajectory.build(from: session, pricing: appState.pricing)
        var attachCount = 0
        var spdSum = 0.0
        var spdCount = 0
        for msg in allMessages {
            if !msg.attachments.isEmpty { attachCount += 1 }
            if let s = msg.outputTokensPerSecond {
                spdSum += s
                spdCount += 1
            }
        }
        cachedAttachmentMessageCount = attachCount
        cachedAverageSpeed = spdCount > 0 ? spdSum / Double(spdCount) : nil
        cachedFilterSignature = signature
    }

    @ViewBuilder
    private var sessionDetailPane: some View {
        if let session = appState.selectedSession {
            let transcript = appState.loadedTranscripts[session.id]
            let allMessages = transcript?.messages ?? []
            let customCtxSig = appState.pricing.customRates
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value.contextWindowTokens ?? 0)" }
                .joined(separator: ",")
            let syncStamp = Int(appState.pricing.lastModelsDevSyncAt?.timeIntervalSinceReferenceDate ?? 0)
            let modStamp = Int(session.fileModifiedAt.timeIntervalSinceReferenceDate)
            let filterSig = "\(session.id)|\(session.usageEvents.count)|\(modStamp)|\(session.auxiliaryFingerprint ?? "")|\(allMessages.count)|\(allMessages.last?.id ?? "")|\(showThinking)|\(showTools)|\(onlyUserMessages)|\(onlyAttachments)|\(transcriptSearch)|\(appState.pricing.syncedRates.count)|\(syncStamp)|\(customCtxSig)"
            let isCacheValid = cachedFilterSignature == filterSig
            let visibleMessages = isCacheValid ? cachedFilteredMessages : filterMessages(allMessages)
            let readerModel = isCacheValid ? cachedReaderModel : SessionReaderModel.build(from: allMessages, projectPath: session.projectPath)
            let fileDiffs = isCacheValid ? cachedFileDiffs : SessionDiffBuilder.buildDiffs(from: allMessages, projectPath: session.projectPath)
            let trajectory = isCacheValid ? cachedContextTrajectory : SessionContextTrajectory.build(from: session, pricing: appState.pricing)
            let attachmentCount = isCacheValid ? cachedAttachmentMessageCount : allMessages.reduce(0) { $0 + ($1.attachments.isEmpty ? 0 : 1) }
            let avgSpeed: Double? = isCacheValid ? cachedAverageSpeed : {
                let speeds = allMessages.compactMap(\.outputTokensPerSecond)
                return speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count)
            }()

            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    sessionHeader(session, avgSpeed: avgSpeed, trajectory: trajectory, readerModel: readerModel)
                    Divider().opacity(0.4)
                    transcriptFilterBar(
                        session: session,
                        totalCount: allMessages.count,
                        attachmentMsgCount: attachmentCount,
                        filteredCount: visibleMessages.count,
                        readerModel: readerModel
                    )
                }
                .background(NativePalette.windowCanvas(for: colorScheme))

                Divider().opacity(0.5)

                HStack(spacing: 0) {
                    transcriptStream(session, visible: visibleMessages, readerModel: readerModel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if showInspectorRail && transcript != nil {
                        Rectangle()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.075))
                            .frame(width: 1)

                        sessionInspectorRail(session: session, readerModel: readerModel, fileDiffs: fileDiffs)
                            .frame(width: 268)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
            .task(id: session.id) {
                await appState.loadTranscriptIfNeeded(for: session)
                consumePendingCrossSessionScrollIfReady()
            }
            .onAppear {
                recomputeTranscriptCache(for: session, allMessages: allMessages, signature: filterSig)
                consumePendingCrossSessionScrollIfReady()
            }
            .onChange(of: filterSig) { _, newSig in
                recomputeTranscriptCache(for: session, allMessages: allMessages, signature: newSig)
            }
        } else {
            ContentUnavailableView(
                "选择一个会话查看记录",
                systemImage: "text.bubble",
                description: Text("在左侧选择任意本地会话，即可回放完整对话、思考过程、工具调用与每轮 Token 消耗。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sessionHeader(
        _ session: SessionSummary,
        avgSpeed: Double?,
        trajectory: SessionContextTrajectory,
        readerModel: SessionReaderModel
    ) -> some View {
        let childSubagents = appState.childSubagents(for: session)
        let costUSD = childSubagents.isEmpty
            ? appState.estimatedCostUSD(for: session)
            : appState.combinedCostUSD(for: session)
        let ann = appState.knowledgeData.annotation(for: session.id)
        let isStarred = ann?.isStarred ?? false
        let isPinned = ann?.isPinned ?? false
        let tags = ann?.tags ?? []
        let noteText = ann?.note.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parentSession: SessionSummary? = {
            guard session.isSubagent, let parentRaw = session.parentSessionId, !parentRaw.isEmpty else { return nil }
            let targetId = "\(session.source.rawValue):\(parentRaw)"
            return appState.activeSessions.first(where: { $0.id == targetId })
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        AgentTag(source: session.source)

                        if let parent = parentSession {
                            Button {
                                appState.selectedSessionId = parent.id
                            } label: {
                                Label("返回主会话", systemImage: "arrow.uturn.left")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .liquidGlassCapsule(tint: accentColor.opacity(0.16), interactive: true)
                            }
                            .buttonStyle(.plain)
                            .help("跳转至主会话：\(parent.title)")
                        }

                        if let branch = session.gitBranch, !branch.isEmpty {
                            Label(branch, systemImage: "arrow.triangle.branch")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .liquidGlassCapsule()
                        }

                        if let path = session.projectPath {
                            Button {
                                SystemActions.revealInFinder(path)
                            } label: {
                                Label(path, systemImage: "folder")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .buttonStyle(.plain)
                            .help("在 Finder 中打开项目目录")
                        }
                    }

                    Text(session.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .textSelection(.enabled)

                    if !tags.isEmpty || !noteText.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(tags.prefix(5), id: \.self) { tag in
                                Button {
                                    appState.sessionTagFilter = tag
                                } label: {
                                    Text("#\(tag)")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(accentColor.opacity(0.13), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("按标签 #\(tag) 筛选会话")
                            }
                            if !noteText.isEmpty {
                                Button {
                                    inspectorTab = .knowledge
                                    showInspectorRail = true
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "note.text")
                                            .font(.system(size: 10))
                                        Text(noteText)
                                            .font(.caption2)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                    .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("点击在右侧打开完整复盘笔记")
                            }
                        }
                    }
                }

                Spacer()

                LiquidGlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        Button {
                            appState.toggleStar(for: session.id)
                        } label: {
                            Image(systemName: isStarred ? "star.fill" : "star")
                                .foregroundStyle(isStarred ? Color.orange : .secondary)
                        }
                        .glassButton()
                        .controlSize(.small)
                        .help(isStarred ? "取消星标收藏" : "星标收藏此会话")

                        Button {
                            appState.togglePin(for: session.id)
                        } label: {
                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                .foregroundStyle(isPinned ? accentColor : .secondary)
                        }
                        .glassButton()
                        .controlSize(.small)
                        .help(isPinned ? "取消置顶" : "置顶到列表顶部")

                        Button {
                            activeDistillSheet = DistillRequest(
                                session: session,
                                readerModel: readerModel,
                                targetTurn: nil,
                                initialMode: .prompt
                            )
                        } label: {
                            Label("提炼", systemImage: "sparkles")
                        }
                        .glassButton()
                        .controlSize(.small)
                        .help("将此会话沉淀为可复用 Prompt 模板或 SKILL.md 草稿")

                        if !session.filePath.hasPrefix("demo://") {
                            Button {
                                launchResumeInTerminal(for: session)
                            } label: {
                                Label("在终端续聊", systemImage: "terminal.fill")
                            }
                            .glassButton(prominent: true)
                            .controlSize(.small)
                            .help("在首选终端打开项目目录并执行：\(SystemActions.resumeBaseCLICommand(for: session))")
                        }

                        if let ghRepo = appState.activeLocalGitSummary.project(
                            matchingProjectPath: session.projectPath,
                            projectName: session.projectName
                        ),
                           let ghURL = ghRepo.remoteGitHubURL {
                            Button {
                                SystemActions.openURL(ghURL)
                            } label: {
                                Label("GitHub", systemImage: "arrow.up.right.square")
                            }
                            .glassButton()
                            .controlSize(.small)
                            .help("打开项目对应的 GitHub 仓库：\(ghRepo.remoteRepoSlug ?? ghURL)")
                        }

                        Menu {
                            Button {
                                activeDistillSheet = DistillRequest(
                                    session: session,
                                    readerModel: readerModel,
                                    targetTurn: nil,
                                    initialMode: .prompt
                                )
                            } label: {
                                Label("提炼为 Prompt 模板…", systemImage: "text.badge.star")
                            }
                            Button {
                                activeDistillSheet = DistillRequest(
                                    session: session,
                                    readerModel: readerModel,
                                    targetTurn: nil,
                                    initialMode: .skill
                                )
                            } label: {
                                Label("提炼为 SKILL.md 草稿…", systemImage: "sparkles.rectangle.stack")
                            }
                            Divider()
                            Button {
                                copySessionMarkdown(session)
                            } label: {
                                Label("复制为 Markdown", systemImage: "doc.on.doc")
                            }
                            Button {
                                saveSessionMarkdownFile(session)
                            } label: {
                                Label("保存为 .md 文件…", systemImage: "square.and.arrow.down")
                            }
                            Divider()
                            if !session.filePath.hasPrefix("demo://") {
                                Button {
                                    SystemActions.revealInFinder(session.filePath)
                                } label: {
                                    Label("在 Finder 中显示原日志", systemImage: "doc.text.magnifyingglass")
                                }
                                Button {
                                    launchResumeInTerminal(for: session)
                                } label: {
                                    Label("在终端续聊", systemImage: "terminal.fill")
                                }
                            }
                            Button {
                                SystemActions.copyToPasteboard(SystemActions.resumeShellCommand(for: session))
                            } label: {
                                Label("复制续聊命令", systemImage: "terminal")
                            }
                            if let projPath = session.projectPath, !projPath.isEmpty {
                                Button {
                                    SystemActions.openInTerminal(projPath, preferredBundleId: appState.preferredTerminalBundleId)
                                } label: {
                                    Label("在终端打开项目目录", systemImage: "folder.badge.gearshape")
                                }
                            }
                            Divider()
                            Button {
                                SystemActions.copyToPasteboard(session.sessionId)
                            } label: {
                                Label("复制会话 ID", systemImage: "number")
                            }
                        } label: {
                            Label(copiedMarkdownToast ? "已复制" : "导出", systemImage: copiedMarkdownToast ? "checkmark" : "square.and.arrow.up")
                                .font(.caption)
                        }
                        .menuStyle(.borderlessButton)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .liquidGlassCapsule(interactive: true)
                        .fixedSize()
                        .help("提炼资产、导出 Markdown 或在终端打开")

                        Button {
                            Task { await appState.reloadTranscript(for: session) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .glassButton()
                        .controlSize(.small)
                        .help("重新解析此会话")
                    }
                }
            }

            ContentSurfaceCard(cornerRadius: 12, padding: 0) {
                HStack(spacing: 0) {
                    miniStat(
                        label: childSubagents.isEmpty ? "估算费用" : "合并总费用（含子代理）",
                        value: appState.pricing.formatCost(usd: costUSD),
                        subtitle: childSubagents.isEmpty ? nil : "主会话 \(appState.pricing.formatCost(usd: appState.estimatedCostUSD(for: session))) + \(childSubagents.count) 子代理",
                        tint: costColor
                    )
                    Divider().opacity(0.5).padding(.vertical, 10)
                    miniStat(
                        label: "总用量",
                        value: TokenFormatter.compact(childSubagents.isEmpty ? session.totalUsage.totalTokens : appState.combinedTotalTokens(for: session)),
                        subtitle: "新输入 \(TokenFormatter.compact(session.totalUsage.inputTokens)) · 输出 \(TokenFormatter.compact(session.totalUsage.outputTokens))"
                    )
                    Divider().opacity(0.5).padding(.vertical, 10)
                    miniStat(
                        label: "缓存读取",
                        value: TokenFormatter.compact(session.totalUsage.cacheReadTokens),
                        subtitle: "命中率 \(TokenFormatter.percent(session.totalUsage.cacheHitRate))"
                    )
                    Divider().opacity(0.5).padding(.vertical, 10)
                    miniStat(label: "主力模型", value: session.primaryModel, mono: true, modelForIcon: session.primaryModel)
                    Divider().opacity(0.5).padding(.vertical, 10)
                    miniStat(
                        label: "会话信息",
                        value: avgSpeed.map { "\(session.turnCount) 轮 · \(TokenFormatter.speed($0))" }
                            ?? "\(session.turnCount) 轮 · \(TokenFormatter.duration(session.durationSeconds))",
                        subtitle: "\(DateFormatting.fullDateTime(session.startedAt)) · \(TokenFormatter.fileSize(session.fileSize))"
                    )
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            if !childSubagents.isEmpty {
                ContentSurfaceCard(cornerRadius: 11, padding: 9) {
                    HStack(spacing: 8) {
                        Label("子代理任务 (\(childSubagents.count))", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.orange)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(childSubagents) { child in
                                    Button {
                                        appState.selectedSessionId = child.id
                                    } label: {
                                        HStack(spacing: 5) {
                                            Text(child.title.replacingOccurrences(of: "[Subagent] ", with: "").replacingOccurrences(of: "[子代理] ", with: ""))
                                                .font(.caption2.weight(.medium))
                                                .lineLimit(1)
                                                .frame(maxWidth: 160, alignment: .leading)
                                            Text(appState.pricing.formatCost(usd: appState.estimatedCostUSD(for: child), compact: true))
                                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(costColor)
                                        }
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(NativePalette.innerTileFill(for: colorScheme), in: Capsule())
                                        .overlay(Capsule().strokeBorder(NativePalette.innerTileBorder(for: colorScheme), lineWidth: 0.7))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }

            if trajectory.points.count >= 2 {
                SessionContextTrajectoryStrip(
                    trajectory: trajectory,
                    accentColor: accentColor,
                    costColor: costColor,
                    colorScheme: colorScheme
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func miniStat(
        label: String,
        value: String,
        subtitle: String? = nil,
        tint: Color = .primary,
        mono: Bool = false,
        modelForIcon: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            HStack(spacing: 5) {
                if let modelForIcon {
                    ModelBrandIconView(model: modelForIcon, size: 13)
                }
                Text(value)
                    .font(mono ? .caption.monospaced().weight(.semibold) : .callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
    }

    private func transcriptFilterBar(
        session: SessionSummary,
        totalCount: Int,
        attachmentMsgCount: Int,
        filteredCount: Int,
        readerModel: SessionReaderModel
    ) -> some View {
        let isFiltered = !transcriptSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || onlyUserMessages || onlyAttachments
        let inspectorBadgeCount = readerModel.changedFiles.count
        let ann = appState.knowledgeData.annotation(for: session.id)
        let hasKnowledge = !(ann?.isEmpty ?? true)

        return HStack(spacing: 8) {
            LiquidGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    glassToggleChip(title: "精简阅读", symbol: "text.alignleft", isOn: $compactReadingMode)
                        .help("将每轮中间思考与工具调用折叠为一行工作摘要，专注阅读提问与结论")

                    if !compactReadingMode {
                        glassToggleChip(title: "思考过程", symbol: "brain", isOn: $showThinking)
                        glassToggleChip(title: "工具调用", symbol: "wrench.and.screwdriver", isOn: $showTools)
                    }
                    glassToggleChip(title: "仅看提问", symbol: "person", isOn: $onlyUserMessages)
                    if attachmentMsgCount > 0 || onlyAttachments {
                        glassToggleChip(
                            title: attachmentMsgCount > 0 ? "含附件 (\(attachmentMsgCount))" : "含附件",
                            symbol: "paperclip",
                            isOn: $onlyAttachments
                        )
                    }
                }
            }

            Spacer()

            if isFiltered && totalCount > 0 {
                Text("\(filteredCount) / \(totalCount) 条")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .liquidGlassCapsule()
            }

            GlassSearchField(
                placeholder: "在当前会话中查找…",
                text: $transcriptSearch,
                compact: true,
                shortcutHint: "⌘F",
                externalFocus: $isTranscriptSearchFocused
            )
            .frame(width: 190)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    showInspectorRail.toggle()
                }
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "sidebar.right")
                        .font(.caption)
                    Text(inspectorBadgeCount > 0 ? "大纲 · \(inspectorBadgeCount)文件" : (hasKnowledge ? "大纲 · 笔记" : "大纲/笔记"))
                        .font(.caption.weight(showInspectorRail ? .semibold : .regular))
                        .lineLimit(1)
                }
                .foregroundStyle(showInspectorRail ? accentColor : .secondary)
                .padding(.horizontal, 9.5)
                .padding(.vertical, 4.5)
                .liquidGlassCapsule(tint: showInspectorRail ? accentColor.opacity(0.16) : nil, interactive: true)
            }
            .buttonStyle(.plain)
            .help("展开或收起右侧对话大纲、改动文件 Diff 与知识笔记")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func glassToggleChip(title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            Label(title, systemImage: symbol)
                .font(.caption.weight(isOn.wrappedValue ? .semibold : .regular))
                .foregroundStyle(isOn.wrappedValue ? accentColor : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .liquidGlassCapsule(tint: isOn.wrappedValue ? accentColor.opacity(0.16) : nil, interactive: true)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func transcriptStream(
        _ session: SessionSummary,
        visible: [TranscriptMessage],
        readerModel: SessionReaderModel
    ) -> some View {
        let userAccountLabel = appState.accountLabel(for: session.source)
        let useCompactTurns = compactReadingMode
            && !onlyUserMessages
            && !onlyAttachments
            && transcriptSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if appState.loadingTranscriptId == session.id {
            VStack(spacing: 10) {
                ProgressView()
                Text("正在解析完整会话记录…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = appState.transcriptError {
            ContentUnavailableView("加载会话失败", systemImage: "exclamationmark.triangle", description: Text(error))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if appState.loadedTranscripts[session.id] != nil {
            if useCompactTurns ? readerModel.turns.isEmpty : visible.isEmpty {
                ContentUnavailableView(
                    "没有可显示的对话消息",
                    systemImage: "text.alignleft",
                    description: Text(transcriptSearch.isEmpty ? "可尝试打开「思考过程」或「工具调用」。" : "未找到包含「\(transcriptSearch)」的消息。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                if useCompactTurns {
                                    ForEach(readerModel.turns) { turn in
                                        CompactConversationTurnView(
                                            turn: turn,
                                            source: session.source,
                                            projectPath: session.projectPath,
                                            userAccountLabel: userAccountLabel,
                                            accentColor: accentColor,
                                            costColor: costColor,
                                            colorScheme: colorScheme,
                                            isWorkExpanded: expandedCompactTurnIds.contains(turn.id),
                                            onToggleWork: {
                                                withAnimation(.easeOut(duration: 0.16)) {
                                                    if expandedCompactTurnIds.contains(turn.id) {
                                                        expandedCompactTurnIds.remove(turn.id)
                                                    } else {
                                                        expandedCompactTurnIds.insert(turn.id)
                                                    }
                                                }
                                            },
                                            onDistillTurn: {
                                                activeDistillSheet = DistillRequest(
                                                    session: session,
                                                    readerModel: readerModel,
                                                    targetTurn: turn,
                                                    initialMode: .prompt
                                                )
                                            },
                                            onPreviewImage: { previewingImage = $0 }
                                        )
                                        .id(turn.id)
                                    }
                                } else {
                                    ForEach(visible) { msg in
                                        NativeTranscriptMessageView(
                                            message: msg,
                                            source: session.source,
                                            projectPath: session.projectPath,
                                            userAccountLabel: userAccountLabel,
                                            accentColor: accentColor,
                                            costColor: costColor,
                                            showThinking: showThinking,
                                            showTools: showTools,
                                            onPreviewImage: { previewingImage = $0 }
                                        )
                                        .id(msg.id)
                                    }
                                }
                            }
                            .frame(maxWidth: 820, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 18)
                            .frame(maxWidth: .infinity)
                        }
                        .scrollContentBackground(.hidden)
                        .onChange(of: pendingScrollTargetId) { _, target in
                            guard let target else { return }
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(target, anchor: .top)
                            }
                            pendingScrollTargetId = nil
                        }

                        let itemCount = useCompactTurns ? readerModel.turns.count : visible.count
                        let firstAnchorId = useCompactTurns ? readerModel.turns.first?.id : visible.first?.id
                        let lastAnchorId = useCompactTurns ? readerModel.turns.last?.id : visible.last?.id

                        if itemCount > 4 {
                            LiquidGlassGroup(spacing: 6) {
                                HStack(spacing: 6) {
                                    Button {
                                        if let firstId = firstAnchorId {
                                            withAnimation(.easeOut(duration: 0.25)) {
                                                proxy.scrollTo(firstId, anchor: .top)
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "arrow.up")
                                            .font(.caption.weight(.semibold))
                                            .frame(width: 28, height: 28)
                                            .liquidGlassCapsule(interactive: true)
                                    }
                                    .buttonStyle(.plain)
                                    .help("回到顶部")

                                    Button {
                                        if let lastId = lastAnchorId {
                                            withAnimation(.easeOut(duration: 0.25)) {
                                                proxy.scrollTo(lastId, anchor: .bottom)
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "arrow.down")
                                            .font(.caption.weight(.semibold))
                                            .frame(width: 28, height: 28)
                                            .liquidGlassCapsule(interactive: true)
                                    }
                                    .buttonStyle(.plain)
                                    .help("跳到最新")
                                }
                            }
                            .padding(16)
                        }
                    }
                }
            }
        } else {
            Color.clear
        }
    }

    // MARK: - Right-Side Outline, Changed Files (with Unified Diff) & Knowledge Inspector Rail

    private func sessionInspectorRail(
        session: SessionSummary,
        readerModel: SessionReaderModel,
        fileDiffs: [String: SessionFileDiff]
    ) -> some View {
        let ann = appState.knowledgeData.annotation(for: session.id)
        let knowledgeBadge = (ann?.tags.count ?? 0) + ((ann?.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) ? 0 : 1)
        let orderedDiffs: [SessionFileDiff] = readerModel.changedFiles.compactMap { fileDiffs[$0.resolvedPath] }

        return VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(SessionInspectorTab.allCases) { tab in
                    let isSel = inspectorTab == tab
                    let count: Int = {
                        switch tab {
                        case .outline: return readerModel.outline.count
                        case .changedFiles: return readerModel.changedFiles.count
                        case .knowledge: return knowledgeBadge
                        }
                    }()
                    Button {
                        inspectorTab = tab
                    } label: {
                        HStack(spacing: 3.5) {
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: isSel ? .semibold : .medium))
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(isSel ? accentColor : .secondary)
                            }
                        }
                        .foregroundStyle(isSel ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5.5)
                        .background(
                            isSel
                                ? (colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.06))
                                : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)

            Divider().opacity(0.45)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    switch inspectorTab {
                    case .outline:
                        if readerModel.outline.isEmpty {
                            Text("暂无对话轮次")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                        } else {
                            ForEach(readerModel.outline) { item in
                                Button {
                                    jumpWithinCurrentTranscript(to: item.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3.5) {
                                        HStack(spacing: 5) {
                                            Text("#\(item.turnIndex)")
                                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(accentColor)
                                            if let ts = item.timestamp {
                                                Text(DateFormatting.compactDateTimeWithSeconds(ts))
                                                    .font(.system(size: 10).monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                    .help(DateFormatting.fullDateTimeWithWeekday(ts))
                                            }
                                            Spacer()
                                            if item.errorCount > 0 {
                                                HStack(spacing: 2) {
                                                    Image(systemName: "exclamationmark.circle.fill")
                                                        .font(.system(size: 9))
                                                    Text("\(item.errorCount)")
                                                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                                }
                                                .foregroundStyle(NativePalette.quotaColor(for: .critical, scheme: colorScheme))
                                            }
                                            if item.toolCallCount > 0 {
                                                Text("\(item.toolCallCount)步")
                                                    .font(.system(size: 9.5).monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        Text(item.promptPreview)
                                            .font(.caption)
                                            .foregroundStyle(.primary.opacity(0.88))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(colorScheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.03))
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    case .changedFiles:
                        if readerModel.changedFiles.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "doc.badge.gearshape")
                                    .font(.title3)
                                    .foregroundStyle(.tertiary)
                                Text("本会话未检测到文件改动")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                        } else {
                            if !orderedDiffs.isEmpty {
                                HStack {
                                    Text("共 +\(orderedDiffs.reduce(0) { $0 + $1.totalAdded }) / -\(orderedDiffs.reduce(0) { $0 + $1.totalRemoved }) 行")
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("查看全部 Diff") {
                                        activeDiffSheet = DiffSheetRequest(
                                            allDiffs: orderedDiffs,
                                            initialPath: orderedDiffs[0].resolvedPath
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(accentColor)
                                }
                                .padding(.horizontal, 6)
                                .padding(.bottom, 4)
                            }

                            ForEach(readerModel.changedFiles) { file in
                                let diff = fileDiffs[file.resolvedPath]
                                ChangedFileInspectorRow(
                                    file: file,
                                    diff: diff,
                                    accentColor: accentColor,
                                    costColor: costColor,
                                    colorScheme: colorScheme,
                                    onJumpToTurn: {
                                        jumpWithinCurrentTranscript(to: file.firstMessageId)
                                    },
                                    onViewDiff: diff == nil ? nil : {
                                        let list = orderedDiffs.isEmpty ? [diff!] : orderedDiffs
                                        activeDiffSheet = DiffSheetRequest(
                                            allDiffs: list,
                                            initialPath: file.resolvedPath
                                        )
                                    }
                                )
                            }
                        }
                    case .knowledge:
                        SessionKnowledgeInspectorPane(session: session) { mode in
                            activeDistillSheet = DistillRequest(
                                session: session,
                                readerModel: readerModel,
                                targetTurn: nil,
                                initialMode: mode
                            )
                        }
                        .padding(4)
                    }
                }
                .padding(8)
            }
            .scrollContentBackground(.hidden)
        }
        .background(NativePalette.sidebarCanvas(for: colorScheme))
    }

    private func buildSessionMarkdown(_ session: SessionSummary) -> String {
        let accountLabel = appState.accountLabel(for: session.source)
        let userHeading = accountLabel ?? "User"
        var lines: [String] = []
        lines.append("# \(session.title)")
        lines.append("")
        lines.append("- **工具**：\(session.source.displayName)")
        if let accountLabel {
            lines.append("- **账号**：\(accountLabel)")
        }
        lines.append("- **项目**：\(session.projectPath ?? session.projectName)")
        lines.append("- **模型**：\(session.models.joined(separator: ", "))")
        lines.append("- **用量**：\(TokenFormatter.compact(session.totalUsage.totalTokens)) Tokens · \(appState.pricing.formatCost(usd: appState.estimatedCostUSD(for: session)))")
        lines.append("- **时间**：\(DateFormatting.fullDateTimeWithSeconds(session.startedAt))")
        lines.append("")

        if let transcript = appState.loadedTranscripts[session.id] {
            for msg in transcript.messages {
                let tsSuffix = msg.timestamp.map { " · \(DateFormatting.fullDateTimeWithSeconds($0))" } ?? ""
                switch msg.role {
                case .user:
                    lines.append("## \(userHeading)\(tsSuffix)")
                    if !msg.attachments.isEmpty {
                        lines.append("附件：" + msg.attachments.map(\.title).joined(separator: ", "))
                    }
                    if let text = msg.text, !text.isEmpty { lines.append(text) }
                    lines.append("")
                case .assistant:
                    lines.append("## Assistant (\(msg.model ?? session.primaryModel)\(tsSuffix))")
                    if let text = msg.text, !text.isEmpty { lines.append(text) }
                    lines.append("")
                case .tool, .system:
                    break
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func copySessionMarkdown(_ session: SessionSummary) {
        SystemActions.copyToPasteboard(buildSessionMarkdown(session))
        withAnimation(.easeOut(duration: 0.16)) { copiedMarkdownToast = true }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.easeOut(duration: 0.2)) { copiedMarkdownToast = false }
        }
    }

    private func saveSessionMarkdownFile(_ session: SessionSummary) {
        let safeTitle = session.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .prefix(40)
        let filename = safeTitle.isEmpty ? "\(session.sessionId).md" : "\(safeTitle).md"
        let mdType = UTType(filenameExtension: "md") ?? .plainText
        SystemActions.saveTextFile(defaultName: filename, content: buildSessionMarkdown(session), contentType: mdType)
    }

    private func filterMessages(_ messages: [TranscriptMessage]) -> [TranscriptMessage] {
        let query = transcriptSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return messages.filter { msg in
            if onlyUserMessages && msg.role != .user { return false }
            if onlyAttachments && msg.attachments.isEmpty { return false }
            if msg.role == .tool && !showTools { return false }
            if msg.role == .assistant {
                let hasText = !(msg.text ?? "").isEmpty
                let hasThinking = showThinking && !(msg.thinking ?? "").isEmpty
                let hasTools = showTools && !msg.toolCalls.isEmpty
                let hasAttachments = !msg.attachments.isEmpty
                if !hasText && !hasThinking && !hasTools && !hasAttachments { return false }
            }
            if !query.isEmpty {
                if let text = msg.text, text.localizedCaseInsensitiveContains(query) { return true }
                if msg.attachments.contains(where: { $0.title.localizedCaseInsensitiveContains(query) }) { return true }
                if showThinking, let thinking = msg.thinking, thinking.localizedCaseInsensitiveContains(query) { return true }
                if showTools {
                    if msg.toolCalls.contains(where: { $0.name.localizedCaseInsensitiveContains(query) || $0.rawArguments.localizedCaseInsensitiveContains(query) }) {
                        return true
                    }
                    if let output = msg.toolResult?.output, output.localizedCaseInsensitiveContains(query) { return true }
                }
                return false
            }
            return true
        }
    }
}

// MARK: - GPU Canvas Context Trajectory Strip (Magpie-Inspired)

private struct SessionContextTrajectoryStrip: View {
    let trajectory: SessionContextTrajectory
    let accentColor: Color
    let costColor: Color
    let colorScheme: ColorScheme

    @State private var hoveredIndex: Int? = nil

    private var hoveredPoint: ContextTrajectoryPoint? {
        guard let idx = hoveredIndex, trajectory.points.indices.contains(idx) else { return nil }
        return trajectory.points[idx]
    }

    private func ratioTint(_ ratio: Double) -> Color {
        if ratio >= 0.80 { return NativePalette.quotaColor(for: .critical, scheme: colorScheme) }
        if ratio >= 0.60 { return NativePalette.quotaColor(for: .warning, scheme: colorScheme) }
        return costColor
    }

    var body: some View {
        let limit = trajectory.primaryContextLimit
        let maxScale = Double(max(1, limit ?? trajectory.peakInputTokens, trajectory.peakInputTokens))
        let warningColor = NativePalette.quotaColor(for: .warning, scheme: colorScheme)
        let criticalColor = NativePalette.quotaColor(for: .critical, scheme: colorScheme)

        ContentSurfaceCard(cornerRadius: 11, padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg.rectangle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text("上下文增长轨迹")
                        .font(.system(size: 11, weight: .semibold))

                    if let pt = hoveredPoint {
                        HStack(spacing: 6) {
                            Text("#\(pt.turnIndex)")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(accentColor)
                            Text(
                                pt.contextWindowLimit.map {
                                    "\(TokenFormatter.compact(pt.totalInputTokens)) / \(TokenFormatter.contextWindow($0))"
                                } ?? TokenFormatter.compact(pt.totalInputTokens)
                            )
                            if let ratio = pt.fillRatio {
                                Text(String(format: "(%.0f%%)", ratio * 100.0))
                                    .foregroundStyle(ratioTint(ratio))
                                    .fontWeight(.semibold)
                            }
                            if pt.totalInputTokens > 0 {
                                let cachePct = Double(pt.cacheReadTokens) / Double(pt.totalInputTokens)
                                Text("· 缓存 \(Int((cachePct * 100).rounded()))%")
                            }
                            if pt.isCompactionCheckpoint && !pt.isCompactionDrop {
                                Text("· 压缩摘要")
                                    .foregroundStyle(warningColor)
                                    .fontWeight(.semibold)
                            } else if pt.isCompactionDrop {
                                Text(pt.compactionTrigger == "manual" ? "· 手动压缩" : "· 触发压缩")
                                    .foregroundStyle(warningColor)
                                    .fontWeight(.semibold)
                            }
                        }
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 6) {
                            Text("峰值 \(TokenFormatter.compact(trajectory.peakInputTokens))")
                            if let lim = limit {
                                Text("/ \(TokenFormatter.contextWindow(lim))")
                            }
                            if let peakRatio = trajectory.peakFillRatio {
                                Text(String(format: "(%.0f%%)", peakRatio * 100.0))
                                    .foregroundStyle(ratioTint(peakRatio))
                                    .fontWeight(.semibold)
                            }
                            if let latest = trajectory.latestFillRatio {
                                Text("· 最新 \(Int((latest * 100).rounded()))%")
                            }
                        }
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if trajectory.compactionCount > 0 {
                        Label("压缩 \(trajectory.compactionCount) 次", systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(warningColor)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(warningColor.opacity(0.14), in: Capsule())
                            .help(
                                limit.map {
                                    "按实际上下文上限 \(TokenFormatter.contextWindow($0)) 统计，共检测到 \(trajectory.compactionCount) 次压缩"
                                } ?? "共检测到 \(trajectory.compactionCount) 次上下文压缩"
                            )
                    }

                    HStack(spacing: 8) {
                        HStack(spacing: 3.5) {
                            Circle().fill(costColor).frame(width: 5, height: 5)
                            Text("缓存")
                        }
                        HStack(spacing: 3.5) {
                            Circle().fill(accentColor).frame(width: 5, height: 5)
                            Text("新增")
                        }
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                }

                GeometryReader { geo in
                    let count = trajectory.points.count
                    Canvas { ctx, size in
                        guard count > 0, size.width > 4, size.height > 4 else { return }

                        // Subtle 60% & 80% context-limit threshold lines
                        if let lim = limit, lim > 0 {
                            let y60 = size.height * (1.0 - min(1.0, (Double(lim) * 0.60) / maxScale))
                            let y80 = size.height * (1.0 - min(1.0, (Double(lim) * 0.80) / maxScale))
                            let dashStyle = StrokeStyle(lineWidth: 0.75, dash: [3, 3])
                            var p60 = Path()
                            p60.move(to: CGPoint(x: 0, y: y60))
                            p60.addLine(to: CGPoint(x: size.width, y: y60))
                            ctx.stroke(p60, with: .color(warningColor.opacity(0.28)), style: dashStyle)

                            var p80 = Path()
                            p80.move(to: CGPoint(x: 0, y: y80))
                            p80.addLine(to: CGPoint(x: size.width, y: y80))
                            ctx.stroke(p80, with: .color(criticalColor.opacity(0.32)), style: dashStyle)
                        }

                        let step = size.width / CGFloat(count)
                        let barWidth = step < 2.2 ? max(0.9, step * 0.86) : min(14.0, step * 0.72)
                        let cornerRadius: CGFloat = barWidth >= 2.2 ? 1.5 : 0

                        for (idx, pt) in trajectory.points.enumerated() {
                            let xCenter = (CGFloat(idx) + 0.5) * step
                            let xLeft = xCenter - barWidth / 2
                            let totalFrac = min(1.0, Double(pt.totalInputTokens) / maxScale)
                            let totalH = max(2.0, CGFloat(totalFrac) * (size.height - 2))
                            let cacheFrac = pt.totalInputTokens > 0
                                ? Double(pt.cacheReadTokens) / Double(pt.totalInputTokens)
                                : 0
                            let cacheH = totalH * CGFloat(cacheFrac)
                            let freshH = max(0, totalH - cacheH)
                            let isHov = hoveredIndex == idx

                            // Hover highlight track
                            if isHov {
                                let trackW = max(3.0, barWidth + 3)
                                let trackRect = CGRect(x: xCenter - trackW / 2, y: 0, width: trackW, height: size.height)
                                ctx.fill(
                                    Path(roundedRect: trackRect, cornerRadius: 3),
                                    with: .color(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
                                )
                            }

                            // Bottom segment: cached tokens
                            if cacheH > 0.5 {
                                let cacheRect = CGRect(x: xLeft, y: size.height - cacheH, width: barWidth, height: cacheH)
                                let cachePath = cornerRadius > 0
                                    ? Path(roundedRect: cacheRect, cornerRadius: cornerRadius)
                                    : Path(cacheRect)
                                ctx.fill(
                                    cachePath,
                                    with: .color(costColor.opacity(isHov ? 1.0 : 0.78))
                                )
                            }

                            // Top segment: fresh/written input tokens (amber/red if near limit)
                            if freshH > 0.5 {
                                let freshColor: Color = {
                                    if let r = pt.fillRatio, r >= 0.80 { return criticalColor }
                                    if let r = pt.fillRatio, r >= 0.60 { return warningColor }
                                    return accentColor
                                }()
                                let freshRect = CGRect(x: xLeft, y: size.height - totalH, width: barWidth, height: freshH)
                                let freshPath = cornerRadius > 0
                                    ? Path(roundedRect: freshRect, cornerRadius: cornerRadius)
                                    : Path(freshRect)
                                ctx.fill(
                                    freshPath,
                                    with: .color(freshColor.opacity(isHov ? 1.0 : 0.84))
                                )
                            }

                            // Compaction drop marker at top of bar
                            if pt.isCompactionDrop {
                                let dotRect = CGRect(x: xCenter - 2.5, y: 1, width: 5, height: 5)
                                ctx.fill(Path(ellipseIn: dotRect), with: .color(warningColor))
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            guard count > 0, geo.size.width > 0 else { return }
                            let idx = Int((loc.x / geo.size.width) * CGFloat(count))
                            hoveredIndex = max(0, min(count - 1, idx))
                        case .ended:
                            hoveredIndex = nil
                        }
                    }
                }
                .frame(height: 36)
            }
        }
    }
}

// MARK: - Compact Turn Card (Turn-Summary Reading Mode)

private struct CompactConversationTurnView: View {
    let turn: ConversationTurn
    let source: AgentSource
    var projectPath: String? = nil
    var userAccountLabel: String? = nil
    let accentColor: Color
    let costColor: Color
    let colorScheme: ColorScheme
    let isWorkExpanded: Bool
    let onToggleWork: () -> Void
    var onDistillTurn: (() -> Void)? = nil
    let onPreviewImage: (TranscriptAttachment) -> Void

    @State private var copiedQA: Bool = false

    var body: some View {
        let errorColor = NativePalette.quotaColor(for: .critical, scheme: colorScheme)
        let hasFinalReply = turn.finalAssistantMessage?.text?.isEmpty == false

        VStack(alignment: .leading, spacing: 10) {
            if let userMsg = turn.userMessage {
                NativeTranscriptMessageView(
                    message: userMsg,
                    source: source,
                    projectPath: projectPath,
                    userAccountLabel: userAccountLabel,
                    accentColor: accentColor,
                    costColor: costColor,
                    showThinking: false,
                    showTools: false,
                    onDistillTurn: hasFinalReply ? onDistillTurn : nil,
                    onCopyTurnQA: hasFinalReply ? {
                        SystemActions.copyToPasteboard(turn.copyableQAMarkdown())
                        withAnimation(.easeOut(duration: 0.14)) { copiedQA = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.3))
                            withAnimation(.easeOut(duration: 0.16)) { copiedQA = false }
                        }
                    } : nil,
                    copiedTurnQA: copiedQA,
                    onPreviewImage: onPreviewImage
                )
            }

            if turn.summary.hasProcessSteps && !turn.processMessages.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button(action: onToggleWork) {
                        HStack(spacing: 8) {
                            Image(systemName: isWorkExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 11)

                            Image(systemName: turn.summary.errorCount > 0 ? "exclamationmark.triangle.fill" : "wrench.and.screwdriver")
                                .font(.system(size: 10.5))
                                .foregroundStyle(turn.summary.errorCount > 0 ? errorColor : .orange)

                            Text(workSummaryHeadline)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(turn.summary.errorCount > 0 ? errorColor : .secondary)
                                .lineLimit(1)

                            if !turn.summary.modifiedFileNames.isEmpty {
                                HStack(spacing: 4) {
                                    ForEach(turn.summary.modifiedFileNames.prefix(3), id: \.self) { name in
                                        Text(name)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.055))
                                            )
                                            .lineLimit(1)
                                    }
                                    if turn.summary.modifiedFileNames.count > 3 {
                                        Text("+\(turn.summary.modifiedFileNames.count - 3)")
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }

                            Spacer(minLength: 6)

                            if !turn.summary.turnUsage.isZero {
                                Text("\(TokenFormatter.compact(turn.summary.turnUsage.totalTokens)) tok")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7.5)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(
                                    turn.summary.errorCount > 0
                                        ? errorColor.opacity(colorScheme == .dark ? 0.11 : 0.08)
                                        : Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.038)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    turn.summary.errorCount > 0
                                        ? errorColor.opacity(0.32)
                                        : Color(nsColor: .separatorColor).opacity(0.45),
                                    lineWidth: 0.75
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if isWorkExpanded {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(turn.processMessages) { stepMsg in
                                NativeTranscriptMessageView(
                                    message: stepMsg,
                                    source: source,
                                    projectPath: projectPath,
                                    userAccountLabel: userAccountLabel,
                                    accentColor: accentColor,
                                    costColor: costColor,
                                    showThinking: true,
                                    showTools: true,
                                    onPreviewImage: onPreviewImage
                                )
                            }
                        }
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(accentColor.opacity(0.28))
                                .frame(width: 2)
                                .padding(.leading, 5)
                        }
                    }
                }
            }

            if let finalMsg = turn.finalAssistantMessage {
                NativeTranscriptMessageView(
                    message: finalMsg,
                    source: source,
                    projectPath: projectPath,
                    userAccountLabel: userAccountLabel,
                    accentColor: accentColor,
                    costColor: costColor,
                    showThinking: false,
                    showTools: false,
                    onPreviewImage: onPreviewImage
                )
            }
        }
    }

    private var workSummaryHeadline: String {
        var parts: [String] = []
        if turn.summary.toolCallCount > 0 {
            parts.append("执行 \(turn.summary.toolCallCount) 次工具")
        }
        if turn.summary.thinkingCount > 0 {
            parts.append("思考 \(turn.summary.thinkingCount) 次")
        }
        if !turn.summary.modifiedFileNames.isEmpty {
            parts.append("改动 \(turn.summary.modifiedFileNames.count) 个文件")
        }
        if turn.summary.errorCount > 0 {
            parts.append("\(turn.summary.errorCount) 处失败")
        }
        if parts.isEmpty {
            parts.append("中间执行步骤 (\(turn.processMessages.count))")
        }
        return parts.joined(separator: " · ")
    }
}

private struct ChangedFileInspectorRow: View {
    let file: SessionChangedFile
    var diff: SessionFileDiff? = nil
    let accentColor: Color
    let costColor: Color
    let colorScheme: ColorScheme
    let onJumpToTurn: () -> Void
    var onViewDiff: (() -> Void)? = nil

    @State private var isHovered: Bool = false
    @State private var fileExists: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(nsImage: SystemActions.fileIcon(forPath: file.resolvedPath, fileName: file.fileName))
                    .resizable()
                    .frame(width: 15, height: 15)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(file.fileName)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if let diff, (diff.totalAdded > 0 || diff.totalRemoved > 0) {
                            HStack(spacing: 3) {
                                if diff.totalAdded > 0 {
                                    Text("+\(diff.totalAdded)")
                                        .foregroundStyle(costColor)
                                }
                                if diff.totalRemoved > 0 {
                                    Text("-\(diff.totalRemoved)")
                                        .foregroundStyle(NativePalette.quotaColor(for: .critical, scheme: colorScheme))
                                }
                            }
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        } else if file.editCount > 1 {
                            Text("×\(file.editCount)")
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(accentColor)
                        }
                        Text(file.lastAction)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                            )
                    }
                    Text(file.displayPath)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            if isHovered || onViewDiff != nil {
                HStack(spacing: 8) {
                    if let onViewDiff {
                        Button(action: onViewDiff) {
                            Label("查看 Diff", systemImage: "plusminus.circle")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(accentColor)
                    }

                    if isHovered {
                        Button {
                            onJumpToTurn()
                        } label: {
                            Label("定位", systemImage: "arrow.turn.down.left")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)

                        if fileExists {
                            Button {
                                SystemActions.openFile(file.resolvedPath)
                            } label: {
                                Label("打开", systemImage: "arrow.up.forward.app")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.leading, 22)
                .padding(.top, 1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isHovered
                        ? (colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.055))
                        : (colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.025))
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {
            if let onViewDiff {
                onViewDiff()
            } else if fileExists {
                SystemActions.openFile(file.resolvedPath)
            } else {
                onJumpToTurn()
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            if let onViewDiff {
                Button("查看代码 Diff") { onViewDiff() }
            }
            Button("定位到对应轮次") { onJumpToTurn() }
            if fileExists {
                Button("用默认编辑器打开") { SystemActions.openFile(file.resolvedPath) }
                Button("在 Finder 中显示") { SystemActions.revealInFinder(file.resolvedPath) }
            }
            Button("复制路径") { SystemActions.copyToPasteboard(file.resolvedPath) }
        }
        .onAppear {
            fileExists = FileManager.default.fileExists(atPath: file.resolvedPath)
        }
    }
}

// MARK: - Full-Text Search Hit Row (SQLite FTS5)

private struct FTSSearchHitRow: View {
    let hit: SessionSearchHit
    let isSelected: Bool
    let accentColor: Color
    let colorScheme: ColorScheme
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    AgentLogoView(source: hit.source, size: 13)
                    Text(hit.sessionTitle)
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(DateFormatting.relativeChinese(hit.updatedAt))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                HighlightedSnippetText(
                    text: hit.snippet,
                    terms: hit.highlightTerms,
                    highlightColor: accentColor
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    Label(hit.role.label, systemImage: hit.role.symbolName)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(accentColor.opacity(0.13), in: Capsule())

                    if hit.turnIndex > 0 {
                        Text("#\(hit.turnIndex) 轮")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Text(hit.projectName)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)

                    Spacer()

                    if hit.sessionMatchCount > 1 {
                        Text("\(hit.sessionMatchCount) 处命中")
                            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8.5)
            .background {
                SidebarSelectionBackground(
                    isSelected: isSelected,
                    isHovered: isHovered,
                    accentColor: accentColor
                )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Crash-Free Session Browser Row with Liquid Glass Selection & Knowledge Badges
private struct SessionBrowserRow: View {
    let session: SessionSummary
    let costText: String
    var tokensOverride: Int? = nil
    let isSelected: Bool
    let isLiveActive: Bool
    var isStarred: Bool = false
    var isPinned: Bool = false
    var tags: [String] = []
    var hasNote: Bool = false
    var subagentCount: Int = 0
    var isSubagentTreeExpanded: Bool = false
    let accentColor: Color
    let costColor: Color
    let indented: Bool
    let showProjectBadge: Bool
    var isChildSubagent: Bool = false
    var onToggleSubagentTree: (() -> Void)? = nil
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 8) {
                    ZStack(alignment: .bottomTrailing) {
                        if isChildSubagent {
                            Image(systemName: "arrow.turn.down.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                                .frame(width: 15, height: 15)
                        } else {
                            AgentLogoView(source: session.source, size: 15)
                        }
                        if isLiveActive {
                            Circle()
                                .fill(costColor)
                                .frame(width: 5.5, height: 5.5)
                                .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                                .offset(x: 2, y: 2)
                        }
                    }
                    .padding(.top, 2)

                    Text(isChildSubagent
                         ? session.title.replacingOccurrences(of: "[Subagent] ", with: "").replacingOccurrences(of: "[子代理] ", with: "")
                         : session.title)
                        .font((isChildSubagent ? Font.caption : Font.callout).weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    HStack(spacing: 3.5) {
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(accentColor)
                        }
                        if isStarred {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.orange)
                        }
                        if hasNote {
                            Image(systemName: "note.text")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        Text(DateFormatting.relativeChinese(session.updatedAt))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(isLiveActive ? costColor : Color.secondary.opacity(0.72))
                    }
                }

                HStack(spacing: 6) {
                    if showProjectBadge {
                        Text(session.projectName)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    ModelBrandIconView(model: session.primaryModel, size: 11)
                    Text(session.primaryModel)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer()

                    Text(TokenFormatter.compact(tokensOverride ?? session.totalUsage.totalTokens))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(costText)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(costColor)
                }
                .padding(.leading, 23)

                if !tags.isEmpty || subagentCount > 0 {
                    HStack(spacing: 5) {
                        if subagentCount > 0, let onToggleSubagentTree {
                            Button(action: onToggleSubagentTree) {
                                HStack(spacing: 3) {
                                    Image(systemName: isSubagentTreeExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 8, weight: .bold))
                                    Text("\(subagentCount) 子代理")
                                        .font(.system(size: 9.5, weight: .semibold))
                                }
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(tags.prefix(3), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(accentColor.opacity(0.12), in: Capsule())
                        }
                        if tags.count > 3 {
                            Text("+\(tags.count - 3)")
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                    }
                    .padding(.leading, 23)
                }
            }
            .padding(.leading, indented ? 20 : 12)
            .padding(.trailing, 10)
            .padding(.vertical, isChildSubagent ? 6.5 : 8.5)
            .background {
                SidebarSelectionBackground(
                    isSelected: isSelected,
                    isHovered: isHovered,
                    accentColor: accentColor
                )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Transcript Message Cards
private struct NativeTranscriptMessageView: View {
    @Environment(\.colorScheme) private var colorScheme

    let message: TranscriptMessage
    let source: AgentSource
    var projectPath: String? = nil
    var userAccountLabel: String? = nil
    let accentColor: Color
    let costColor: Color
    let showThinking: Bool
    let showTools: Bool
    var onDistillTurn: (() -> Void)? = nil
    var onCopyTurnQA: (() -> Void)? = nil
    var copiedTurnQA: Bool = false
    let onPreviewImage: (TranscriptAttachment) -> Void

    @State private var thinkingExpanded = false
    @State private var expandedCallIds: Set<String> = []
    @State private var rawJSONCallIds: Set<String> = []
    @State private var toolOutputExpanded = false
    @State private var copiedMessage = false
    @State private var copiedCallId: String? = nil

    private func triggerCopy(_ text: String) {
        SystemActions.copyToPasteboard(text)
        withAnimation(.easeOut(duration: 0.14)) { copiedMessage = true }
        Task {
            try? await Task.sleep(for: .seconds(1.3))
            withAnimation(.easeOut(duration: 0.16)) { copiedMessage = false }
        }
    }

    var body: some View {
        switch message.role {
        case .user:
            userCard
        case .assistant:
            assistantCard
        case .tool:
            toolOutputCard
        case .system:
            if let text = message.text, !text.isEmpty {
                systemTaskCard(text: text)
            }
        }
    }

    private func systemTaskCard(text: String) -> some View {
        LiquidGlassCard(cornerRadius: 14, padding: 14, tint: Color.orange.opacity(0.10)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("子代理任务")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.16), in: Capsule())

                    if let ts = message.timestamp {
                        Text(DateFormatting.fullDateTimeWithSeconds(ts))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .help(DateFormatting.fullDateTimeWithWeekday(ts))
                    }
                    Spacer()
                }
                Text(text)
                    .font(.callout)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var userCard: some View {
        let cleanedAccount = userAccountLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayUser = (cleanedAccount?.isEmpty == false) ? cleanedAccount! : "用户"

        return LiquidGlassCard(cornerRadius: 14, padding: 14, tint: accentColor.opacity(0.12)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(accentColor.opacity(0.20))
                        Image(systemName: "person.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                    .frame(width: 17, height: 17)

                    Text(displayUser)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(
                            (cleanedAccount?.isEmpty == false)
                                ? "\(source.displayName) 账号：\(cleanedAccount!)"
                                : "用户"
                        )

                    if let ts = message.timestamp {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(DateFormatting.fullDateTimeWithSeconds(ts))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .help(DateFormatting.fullDateTimeWithWeekday(ts))
                    }

                    if !message.attachments.isEmpty {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Label("\(message.attachments.count) 个附件", systemImage: "paperclip")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 6)

                    if onDistillTurn != nil || onCopyTurnQA != nil {
                        HStack(spacing: 5) {
                            if let onDistillTurn {
                                Button(action: onDistillTurn) {
                                    Label("提炼", systemImage: "sparkles")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(accentColor.opacity(0.14))
                                        )
                                }
                                .buttonStyle(.plain)
                                .fixedSize()
                                .help("将本轮问答提炼为可复用 Prompt 模板")
                            }

                            if let onCopyTurnQA {
                                Button(action: onCopyTurnQA) {
                                    Label(copiedTurnQA ? "已复制本轮" : "复制问答", systemImage: copiedTurnQA ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(copiedTurnQA ? costColor : .secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                                        )
                                }
                                .buttonStyle(.plain)
                                .fixedSize()
                                .help("复制本轮提问与最终回复（Markdown）")
                            }
                        }
                    }

                    if let text = message.text {
                        Button {
                            triggerCopy(text)
                        } label: {
                            Image(systemName: copiedMessage ? "checkmark" : "doc.on.doc")
                                .font(.caption2)
                                .foregroundStyle(copiedMessage ? costColor : .secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(copiedMessage ? "已复制" : "复制消息")
                    }
                }

                if !message.attachments.isEmpty {
                    AttachmentGalleryView(
                        attachments: message.attachments,
                        onPreviewImage: onPreviewImage
                    )
                }

                if let text = message.text {
                    Text(text)
                        .font(.body)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var assistantCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                AgentLogoView(source: source, size: 15)
                Text(message.model ?? source.displayName)
                    .font(.caption.monospaced().weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let ts = message.timestamp {
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(DateFormatting.fullDateTimeWithSeconds(ts))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(DateFormatting.fullDateTimeWithWeekday(ts))
                }
                Spacer(minLength: 6)
                if let usage = message.usage, !usage.isZero {
                    HStack(spacing: 6) {
                        Text("输入 \(TokenFormatter.compact(usage.inputTokens))")
                        if usage.cacheReadTokens > 0 {
                            Text("缓存 \(TokenFormatter.compact(usage.cacheReadTokens))")
                                .foregroundStyle(costColor)
                        }
                        Text("输出 \(TokenFormatter.compact(usage.outputTokens))")
                            .foregroundStyle(accentColor)
                        if let spd = message.outputTokensPerSecond {
                            Text("· \(TokenFormatter.speed(spd))")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .liquidGlassCapsule()
                }
                if let text = message.text, !text.isEmpty {
                    Button {
                        triggerCopy(text)
                    } label: {
                        Image(systemName: copiedMessage ? "checkmark" : "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(copiedMessage ? costColor : .secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(copiedMessage ? "已复制回复" : "复制助手回复")
                }
            }

            if showThinking, let thinking = message.thinking, !thinking.isEmpty {
                DisclosureGroup(isExpanded: $thinkingExpanded) {
                    Text(thinking)
                        .font(.callout)
                        .lineSpacing(3.5)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                } label: {
                    Label("思考过程 · \(thinking.count) 字", systemImage: "brain")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }

            if showTools && !message.toolCalls.isEmpty {
                VStack(spacing: 6) {
                    ForEach(message.toolCalls) { call in
                        let isOpen = Binding<Bool>(
                            get: { expandedCallIds.contains(call.id) },
                            set: { open in
                                if open { expandedCallIds.insert(call.id) } else { expandedCallIds.remove(call.id) }
                            }
                        )
                        DisclosureGroup(isExpanded: isOpen) {
                            let callDiffs = SessionDiffBuilder.diffForToolCall(call, projectPath: projectPath)
                            let showingRaw = rawJSONCallIds.contains(call.id) || callDiffs.isEmpty

                            VStack(alignment: .leading, spacing: 6) {
                                if !callDiffs.isEmpty {
                                    HStack(spacing: 8) {
                                        Text(callDiffs.map(\.fileName).joined(separator: ", "))
                                            .font(.caption2.monospaced().weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        let addSum = callDiffs.reduce(0) { $0 + $1.totalAdded }
                                        let remSum = callDiffs.reduce(0) { $0 + $1.totalRemoved }
                                        Text("+\(addSum)")
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(costColor)
                                        if remSum > 0 {
                                            Text("-\(remSum)")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(.red)
                                        }
                                        Spacer()
                                        Button(showingRaw ? "切换 Diff 视图" : "查看原始 JSON") {
                                            if rawJSONCallIds.contains(call.id) {
                                                rawJSONCallIds.remove(call.id)
                                            } else {
                                                rawJSONCallIds.insert(call.id)
                                            }
                                        }
                                        .buttonStyle(.borderless)
                                        .font(.caption2)
                                        .foregroundStyle(accentColor)
                                    }
                                    .padding(.top, 4)
                                }

                                if showingRaw {
                                    ZStack(alignment: .topTrailing) {
                                        ScrollView(.horizontal, showsIndicators: true) {
                                            Text(call.rawArguments)
                                                .font(.caption.monospaced())
                                                .textSelection(.enabled)
                                                .padding(10)
                                        }
                                        Button {
                                            SystemActions.copyToPasteboard(call.rawArguments)
                                            withAnimation(.easeOut(duration: 0.14)) { copiedCallId = call.id }
                                            Task {
                                                try? await Task.sleep(for: .seconds(1.3))
                                                if copiedCallId == call.id {
                                                    withAnimation(.easeOut(duration: 0.16)) { copiedCallId = nil }
                                                }
                                            }
                                        } label: {
                                            Image(systemName: copiedCallId == call.id ? "checkmark" : "doc.on.doc")
                                                .font(.caption2)
                                                .foregroundStyle(copiedCallId == call.id ? costColor : .secondary)
                                        }
                                        .buttonStyle(.borderless)
                                        .padding(6)
                                        .help(copiedCallId == call.id ? "已复制参数" : "复制工具参数")
                                    }
                                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                } else {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ForEach(callDiffs) { fDiff in
                                            ForEach(fDiff.hunks) { hunk in
                                                UnifiedDiffLinesView(lines: hunk.lines)
                                            }
                                        }
                                    }
                                    .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                            .padding(.top, 4)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "wrench.and.screwdriver")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                Text(call.name)
                                    .font(.caption.monospaced().weight(.semibold))
                                Text(call.argumentsPreview)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
                        )
                    }
                }
            }

            if !message.attachments.isEmpty {
                AttachmentGalleryView(
                    attachments: message.attachments,
                    onPreviewImage: onPreviewImage
                )
            }

            if let text = message.text, !text.isEmpty {
                ContentSurfaceCard(cornerRadius: 14, padding: 15) {
                    RichMarkdownContentView(rawText: text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private var toolOutputCard: some View {
        if let result = message.toolResult {
            DisclosureGroup(isExpanded: $toolOutputExpanded) {
                ScrollView([.vertical, .horizontal], showsIndicators: true) {
                    Text(result.output)
                        .font(.caption.monospaced())
                        .foregroundStyle(result.isError ? .red : .secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 260)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.top, 6)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: result.isError ? "xmark.octagon.fill" : "terminal")
                        .font(.caption2)
                        .foregroundStyle(result.isError ? .red : .secondary)
                    Text(result.toolName.map { "工具输出 · \($0)" } ?? "工具输出")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(result.isError ? .red : .secondary)
                    Text("(\(result.output.count) 字符)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    if let ts = message.timestamp {
                        Spacer(minLength: 6)
                        Text(DateFormatting.timeWithSeconds(ts))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: true, vertical: false)
                            .help(DateFormatting.fullDateTimeWithWeekday(ts))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Color.primary.opacity(0.045),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .padding(.leading, 14)
        }
    }
}

// MARK: - Inline Image Thumbnails, Document Cards & Full-Res Lightbox
private struct AttachmentGalleryView: View {
    let attachments: [TranscriptAttachment]
    let onPreviewImage: (TranscriptAttachment) -> Void

    var body: some View {
        let images = attachments.filter { $0.kind == .image }
        let docs = attachments.filter { $0.kind != .image }

        VStack(alignment: .leading, spacing: 8) {
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(images) { item in
                            AttachmentImageTile(attachment: item) {
                                onPreviewImage(item)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if !docs.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 185, maximum: 280), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(docs) { doc in
                        AttachmentDocumentChip(attachment: doc)
                    }
                }
            }
        }
    }
}

private struct AttachmentImageTile: View {
    let attachment: TranscriptAttachment
    let onTap: () -> Void

    @State private var loadedImage: NSImage? = nil
    @State private var isHovered = false

    var body: some View {
        let displayImage = loadedImage ?? AttachmentThumbnailCache.cached(for: "\(attachment.id):280")

        Button(action: onTap) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let img = displayImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Color.primary.opacity(0.06)
                            VStack(spacing: 4) {
                                Image(systemName: "photo")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                Text(attachment.title)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                            }
                        }
                    }
                }
                .frame(width: 124, height: 88)
                .clipped()

                if isHovered {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.55)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9, weight: .semibold))
                        Text(attachment.title)
                            .font(.system(size: 9.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
            }
            .frame(width: 124, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isHovered ? 0.35 : 0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("预览大图") { onTap() }
            if let path = attachment.filePath, !path.isEmpty {
                Button("用默认应用打开") { SystemActions.openFile(path) }
                Button("在 Finder 中显示") { SystemActions.revealInFinder(path) }
            }
        }
        .task(id: attachment.id) {
            if let cached = AttachmentThumbnailCache.cached(for: "\(attachment.id):280") {
                loadedImage = cached
                return
            }
            loadedImage = await AttachmentThumbnailCache.loadThumbnail(
                id: attachment.id,
                filePath: attachment.filePath,
                inlineData: attachment.inlineBase64Data,
                maxPixelSize: 280
            )
        }
    }
}

private struct AttachmentDocumentChip: View {
    @Environment(\.colorScheme) private var colorScheme
    let attachment: TranscriptAttachment
    @State private var isHovered = false
    @State private var fileExists: Bool = true

    private var extLabel: String {
        let ext = (attachment.title as NSString).pathExtension.uppercased()
        if !ext.isEmpty { return ext }
        if let mime = attachment.mimeType {
            return mime.split(separator: "/").last.map(String.init)?.uppercased() ?? "FILE"
        }
        return "DOC"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: FileIconCache.icon(forPath: attachment.filePath, fileName: attachment.title))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(attachment.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(extLabel)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if let sz = attachment.fileSize, sz > 0 {
                        Text("· \(TokenFormatter.fileSize(sz))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    } else if attachment.filePath != nil && !fileExists {
                        Text("· 原文件已移动")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Spacer(minLength: 4)

            if fileExists, let path = attachment.filePath {
                Button {
                    SystemActions.revealInFinder(path)
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中显示")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.055) : NativePalette.innerTileFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(NativePalette.innerTileBorder(for: colorScheme), lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture {
            if fileExists, let path = attachment.filePath {
                SystemActions.openFile(path)
            }
        }
        .onHover { isHovered = $0 }
        .help(attachment.filePath ?? attachment.title)
        .task(id: attachment.filePath) {
            guard let path = attachment.filePath, !path.isEmpty else {
                fileExists = false
                return
            }
            let exists = await Task.detached(priority: .utility) {
                FileManager.default.fileExists(atPath: path)
            }.value
            fileExists = exists
        }
    }
}

private struct ImageLightboxSheet: View {
    @Environment(\.dismiss) private var dismiss
    let attachment: TranscriptAttachment
    @State private var fullImage: NSImage? = nil
    @State private var zoomScale: CGFloat = 1.0
    @State private var copiedImageToast: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(attachment.title)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        if let img = fullImage {
                            Text("\(Int(img.size.width)) × \(Int(img.size.height))")
                        }
                        if let sz = attachment.fileSize, sz > 0 {
                            Text(TokenFormatter.fileSize(sz))
                        }
                        if let path = attachment.filePath {
                            Text(path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if let img = fullImage {
                    HStack(spacing: 4) {
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) { zoomScale = max(0.5, zoomScale - 0.25) }
                        } label: {
                            Image(systemName: "minus.magnifyingglass")
                        }
                        .glassButton()
                        .controlSize(.small)

                        Button("\(Int((zoomScale * 100).rounded()))%") {
                            withAnimation(.easeOut(duration: 0.15)) { zoomScale = 1.0 }
                        }
                        .glassButton()
                        .controlSize(.small)
                        .monospacedDigit()

                        Button {
                            withAnimation(.easeOut(duration: 0.15)) { zoomScale = min(3.0, zoomScale + 0.25) }
                        } label: {
                            Image(systemName: "plus.magnifyingglass")
                        }
                        .glassButton()
                        .controlSize(.small)
                    }

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([img])
                        copiedImageToast = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedImageToast = false
                        }
                    } label: {
                        Label(copiedImageToast ? "已复制" : "复制图片", systemImage: copiedImageToast ? "checkmark" : "doc.on.doc")
                    }
                    .glassButton()
                    .controlSize(.small)
                }

                if let path = attachment.filePath, !path.isEmpty {
                    Button("用预览打开") {
                        SystemActions.openFile(path)
                    }
                    .glassButton()
                    .controlSize(.small)

                    Button("在 Finder 中显示") {
                        SystemActions.revealInFinder(path)
                    }
                    .glassButton()
                    .controlSize(.small)
                }

                Button("关闭") { dismiss() }
                    .glassButton(prominent: true)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Divider()

            ZStack {
                Color.black.opacity(0.06)
                if let img = fullImage {
                    if zoomScale <= 1.01 {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .scaleEffect(zoomScale)
                            .padding(16)
                    } else {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(
                                    width: max(680, min(img.size.width, 1200)) * zoomScale,
                                    height: max(460, min(img.size.height, 900)) * zoomScale
                                )
                                .padding(16)
                        }
                    }
                } else {
                    ContentUnavailableView(
                        "无法加载图片",
                        systemImage: "photo.badge.exclamationmark",
                        description: Text(attachment.filePath ?? "原图片文件不存在或已被清理。")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 740, minHeight: 540)
        .task(id: attachment.id) {
            let rawData: Data?
            if let inline = attachment.inlineBase64Data {
                rawData = inline
            } else if let path = attachment.filePath {
                rawData = await Task.detached(priority: .userInitiated) {
                    try? Data(contentsOf: URL(fileURLWithPath: path))
                }.value
            } else {
                rawData = nil
            }
            if let rawData {
                fullImage = NSImage(data: rawData)
            }
        }
    }
}

// MARK: - Rich Structured Markdown View (Headings, Lists, Blockquotes, Tables, Code Blocks)
private enum MarkdownBlock: Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case blockquote(id: Int, text: String)
    case list(id: Int, items: [(marker: String, text: String)])
    case table(id: Int, headers: [String], rows: [[String]])
    case divider(id: Int)
    case code(id: Int, language: String, code: String)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .blockquote(let id, _),
             .list(let id, _),
             .table(let id, _, _),
             .divider(let id),
             .code(let id, _, _):
            return id
        }
    }
}

/// Thread-safe pre-rendered Markdown block holding already-computed `AttributedString`s so SwiftUI `body` NEVER parses Markdown on the main thread.
private struct PreRenderedMarkdownDoc: Sendable {
    let blocks: [RenderedBlock]
}

private enum RenderedBlock: Identifiable, Sendable {
    case heading(id: Int, level: Int, attributed: AttributedString?, plain: String)
    case paragraph(id: Int, attributed: AttributedString?, plain: String)
    case blockquote(id: Int, attributed: AttributedString?, plain: String)
    case list(id: Int, items: [RenderedListItem])
    case table(id: Int, headers: [RenderedInlineText], rows: [[RenderedInlineText]])
    case divider(id: Int)
    case code(id: Int, language: String, code: String)

    var id: Int {
        switch self {
        case .heading(let id, _, _, _),
             .paragraph(let id, _, _),
             .blockquote(let id, _, _),
             .list(let id, _),
             .table(let id, _, _),
             .divider(let id),
             .code(let id, _, _):
            return id
        }
    }
}

private struct RenderedListItem: Sendable {
    let marker: String
    let attributed: AttributedString?
    let plain: String
}

private struct RenderedInlineText: Sendable {
    let attributed: AttributedString?
    let plain: String
}

/// In-memory cache of fully pre-rendered Markdown documents (`blocks` + inline `AttributedString`s).
@MainActor
private enum MarkdownRenderCache {
    private static var docCache: [String: PreRenderedMarkdownDoc] = [:]
    private static var docOrder: [String] = []

    static func cacheKey(for rawText: String) -> String {
        "\(rawText.count):\(rawText.prefix(64).hashValue):\(rawText.suffix(64).hashValue)"
    }

    static func cachedDoc(for rawText: String) -> PreRenderedMarkdownDoc? {
        docCache[cacheKey(for: rawText)]
    }

    static func store(_ doc: PreRenderedMarkdownDoc, for rawText: String) {
        let key = cacheKey(for: rawText)
        if docCache[key] == nil {
            if docCache.count >= 64, let oldest = docOrder.first {
                docOrder.removeFirst()
                docCache.removeValue(forKey: oldest)
            }
            docOrder.append(key)
        }
        docCache[key] = doc
    }

    nonisolated static func parseInline(_ text: String) -> AttributedString? {
        guard text.contains("*") || text.contains("`") || text.contains("[") || text.contains("_") || text.contains("~") else {
            return nil
        }
        return try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )
    }

    nonisolated static func buildDocument(from rawText: String, blocks: [MarkdownBlock]) -> PreRenderedMarkdownDoc {
        let rendered: [RenderedBlock] = blocks.map { block in
            switch block {
            case .heading(let id, let level, let text):
                return .heading(id: id, level: level, attributed: parseInline(text), plain: text)
            case .paragraph(let id, let text):
                return .paragraph(id: id, attributed: parseInline(text), plain: text)
            case .blockquote(let id, let text):
                return .blockquote(id: id, attributed: parseInline(text), plain: text)
            case .list(let id, let items):
                return .list(id: id, items: items.map {
                    RenderedListItem(marker: $0.marker, attributed: parseInline($0.text), plain: $0.text)
                })
            case .table(let id, let headers, let rows):
                let rHeaders = headers.map { RenderedInlineText(attributed: parseInline($0), plain: $0) }
                let rRows = rows.map { row in
                    row.map { RenderedInlineText(attributed: parseInline($0), plain: $0) }
                }
                return .table(id: id, headers: rHeaders, rows: rRows)
            case .divider(let id):
                return .divider(id: id)
            case .code(let id, let language, let code):
                return .code(id: id, language: language, code: code)
            }
        }
        return PreRenderedMarkdownDoc(blocks: rendered)
    }
}

struct RichMarkdownContentView: View {
    let rawText: String

    @State private var asyncDoc: PreRenderedMarkdownDoc? = nil
    @State private var asyncDocKey: String = ""

    private var activeDoc: PreRenderedMarkdownDoc? {
        let key = MarkdownRenderCache.cacheKey(for: rawText)
        if asyncDocKey == key, let doc = asyncDoc {
            return doc
        }
        if let cached = MarkdownRenderCache.cachedDoc(for: rawText) {
            return cached
        }
        // Small texts parse inline in <0.5ms; large SKILL.md docs (>1.8KB) parse asynchronously off the main thread!
        if rawText.count <= 1800 {
            let doc = MarkdownRenderCache.buildDocument(from: rawText, blocks: Self.parse(rawText))
            return doc
        }
        return nil
    }

    var body: some View {
        let key = MarkdownRenderCache.cacheKey(for: rawText)
        Group {
            if let doc = activeDoc {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(doc.blocks) { block in
                        switch block {
                        case .heading(_, let level, let attr, let plain):
                            VStack(alignment: .leading, spacing: 5) {
                                renderedText(attr, plain)
                                    .font(headingFont(level))
                                if level <= 2 {
                                    Divider().opacity(0.32)
                                }
                            }
                            .padding(.top, level <= 2 ? 6 : 2)

                        case .paragraph(_, let attr, let plain):
                            renderedText(attr, plain)
                                .font(.body)
                                .lineSpacing(4)

                        case .blockquote(_, let attr, let plain):
                            HStack(alignment: .top, spacing: 10) {
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.65))
                                    .frame(width: 3)
                                renderedText(attr, plain)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(3.5)
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 10)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        case .list(_, let items):
                            VStack(alignment: .leading, spacing: 4.5) {
                                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                                        Text(item.marker)
                                            .font(item.marker == "•" ? .body.weight(.bold) : .caption.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .frame(minWidth: 14, alignment: .trailing)
                                        renderedText(item.attributed, item.plain)
                                            .font(.body)
                                            .lineSpacing(3.5)
                                    }
                                }
                            }
                            .padding(.leading, 4)

                        case .table(_, let headers, let rows):
                            MarkdownTableView(headers: headers, rows: rows)

                        case .divider:
                            Divider().opacity(0.55).padding(.vertical, 2)

                        case .code(_, let language, let code):
                            MarkdownCodeBlockView(language: language, code: code)
                        }
                    }
                }
            } else {
                // Zero-hitch immediate frame while background thread finishes parsing long SKILL.md (~10ms)
                Text(rawText.prefix(2400))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: key) {
            if let cached = MarkdownRenderCache.cachedDoc(for: rawText) {
                asyncDoc = cached
                asyncDocKey = key
                return
            }
            let textCopy = rawText
            let built = await Task.detached(priority: .userInitiated) {
                let blocks = RichMarkdownContentView.parse(textCopy)
                return MarkdownRenderCache.buildDocument(from: textCopy, blocks: blocks)
            }.value
            guard !Task.isCancelled else { return }
            MarkdownRenderCache.store(built, for: textCopy)
            asyncDoc = built
            asyncDocKey = key
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.weight(.bold)
        case 2: return .headline.weight(.semibold)
        case 3: return .callout.weight(.semibold)
        default: return .callout.weight(.medium)
        }
    }

    @ViewBuilder
    private func renderedText(_ attributed: AttributedString?, _ plain: String) -> some View {
        if let attributed {
            Text(attributed)
                .textSelection(.enabled)
        } else {
            Text(plain)
                .textSelection(.enabled)
        }
    }

    nonisolated private static func parse(_ input: String) -> [MarkdownBlock] {
        let lines = input.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var nextId = 0
        var i = 0

        func nextBlockId() -> Int {
            defer { nextId += 1 }
            return nextId
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 1. Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.code(id: nextBlockId(), language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider(id: nextBlockId()))
                i += 1
                continue
            }

            // 3. Heading (# ... ####)
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }
                let level = min(4, hashes.count)
                let rest = String(trimmed.dropFirst(hashes.count))
                if rest.hasPrefix(" ") {
                    blocks.append(.heading(id: nextBlockId(), level: level, text: rest.trimmingCharacters(in: .whitespaces)))
                    i += 1
                    continue
                }
            }

            // 4. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    let body = String(qt.dropFirst()).trimmingCharacters(in: .whitespaces)
                    quoteLines.append(body)
                    i += 1
                }
                blocks.append(.blockquote(id: nextBlockId(), text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 5. Markdown Table
            if trimmed.contains("|"),
               i + 1 < lines.count,
               isTableSeparatorLine(lines[i + 1]) {
                let headers = splitTableRow(trimmed)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let rt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !rt.isEmpty && rt.contains("|") else { break }
                    rows.append(splitTableRow(rt))
                    i += 1
                }
                blocks.append(.table(id: nextBlockId(), headers: headers, rows: rows))
                continue
            }

            // 6. Bullet or Numbered List
            if let firstItem = parseListLine(trimmed) {
                var items: [(marker: String, text: String)] = [firstItem]
                i += 1
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    if let nextItem = parseListLine(lt) {
                        items.append(nextItem)
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.list(id: nextBlockId(), items: items))
                continue
            }

            // 7. Regular paragraph (group contiguous plain lines)
            var paraLines: [String] = [line]
            i += 1
            while i < lines.count {
                let nt = lines[i].trimmingCharacters(in: .whitespaces)
                if nt.isEmpty
                    || nt.hasPrefix("```")
                    || nt.hasPrefix("#")
                    || nt.hasPrefix(">")
                    || nt == "---" || nt == "***" || nt == "___"
                    || parseListLine(nt) != nil
                    || (nt.contains("|") && i + 1 < lines.count && isTableSeparatorLine(lines[i + 1])) {
                    break
                }
                paraLines.append(lines[i])
                i += 1
            }
            let paragraph = paraLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !paragraph.isEmpty {
                blocks.append(.paragraph(id: nextBlockId(), text: paragraph))
            }
        }
        return blocks
    }

    nonisolated private static func parseListLine(_ trimmed: String) -> (marker: String, text: String)? {
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
            return ("•", String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces))
        }
        // Ordered list like "1. foo"
        var digits = ""
        for ch in trimmed {
            if ch.isNumber {
                digits.append(ch)
            } else if ch == "." && !digits.isEmpty {
                let restIdx = trimmed.index(trimmed.startIndex, offsetBy: digits.count + 1)
                if restIdx < trimmed.endIndex && trimmed[restIdx] == " " {
                    let body = String(trimmed[trimmed.index(after: restIdx)...]).trimmingCharacters(in: .whitespaces)
                    return ("\(digits).", body)
                }
                break
            } else {
                break
            }
        }
        return nil
    }

    nonisolated private static func isTableSeparatorLine(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    nonisolated private static func splitTableRow(_ raw: String) -> [String] {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

private struct MarkdownTableView: View {
    let headers: [RenderedInlineText]
    let rows: [[RenderedInlineText]]

    @ViewBuilder
    private func cellText(_ cell: RenderedInlineText) -> some View {
        if let attr = cell.attributed {
            Text(attr).textSelection(.enabled)
        } else {
            Text(cell.plain).textSelection(.enabled)
        }
    }

    var body: some View {
        let colCount = max(headers.count, rows.map(\.count).max() ?? 0)
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(0..<colCount, id: \.self) { c in
                        cellText(c < headers.count ? headers[c] : RenderedInlineText(attributed: nil, plain: ""))
                            .font(.caption.weight(.semibold))
                            .frame(minWidth: 100, alignment: .leading)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                    }
                }
                .background(.quaternary.opacity(0.45))

                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                    Divider().opacity(0.45)
                    HStack(spacing: 0) {
                        ForEach(0..<colCount, id: \.self) { c in
                            let cell = c < row.count ? row[c] : RenderedInlineText(attributed: nil, plain: "")
                            cellText(cell)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 100, alignment: .leading)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                        }
                    }
                    .background(rIdx % 2 == 1 ? Color.primary.opacity(0.028) : .clear)
                }
            }
            .background(.quaternary.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
            )
        }
    }
}

private struct MarkdownCodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

    private var lineCount: Int {
        max(1, code.components(separatedBy: "\n").count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("· \(lineCount) 行")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    SystemActions.copyToPasteboard(code)
                    withAnimation(.easeOut(duration: 0.14)) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation(.easeOut(duration: 0.16)) { copied = false }
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(copied ? Color.green : .secondary)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.quaternary.opacity(0.42))

            Divider().opacity(0.45)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.caption.monospaced())
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(.quaternary.opacity(0.20), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
        )
    }
}
