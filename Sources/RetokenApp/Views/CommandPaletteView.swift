import RetokenCore
import SwiftUI

private enum PaletteItemKind: Identifiable {
    case ftsHit(SessionSearchHit)
    case session(SessionSummary, isStarred: Bool, isPinned: Bool)
    case skill(InstalledSkill)
    case mcp(InstalledMCPServer)
    case plugin(InstalledPlugin)
    case command(id: String, title: String, subtitle: String, symbol: String, shortcut: String?)

    var id: String {
        switch self {
        case .ftsHit(let h): return "fts:\(h.id)"
        case .session(let s, _, _): return "sess:\(s.id)"
        case .skill(let sk): return "skill:\(sk.id)"
        case .mcp(let m): return "mcp:\(m.id)"
        case .plugin(let p): return "plugin:\(p.id)"
        case .command(let id, _, _, _, _): return "cmd:\(id)"
        }
    }
}

private struct PaletteSection: Identifiable {
    let id: String
    let title: String
    let items: [PaletteItemKind]
}

/// Spotlight / Linear-inspired Global Command Palette (`⌘K`) spanning FTS5 session full-text search,
/// bookmarks, Skills/Plugins/MCP lookup, and instant tab/terminal commands.
struct CommandPaletteOverlay: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var query: String = ""
    @State private var ftsHits: [SessionSearchHit] = []
    @State private var isSearchingFTS: Bool = false
    @State private var selectedIndex: Int = 0
    @FocusState private var isInputFocused: Bool

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }

    private var sections: [PaletteSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        var result: [PaletteSection] = []

        if trimmed.isEmpty {
            // 1. Starred / Pinned Knowledge Sessions
            let annMap = appState.knowledgeData.annotations
            let pinnedOrStarred = appState.activeSessions
                .filter { !$0.isSubagent && ((annMap[$0.id]?.isPinned ?? false) || (annMap[$0.id]?.isStarred ?? false)) }
                .sorted { lhs, rhs in
                    let lp = annMap[lhs.id]?.isPinned ?? false
                    let rp = annMap[rhs.id]?.isPinned ?? false
                    if lp != rp { return lp }
                    return lhs.updatedAt > rhs.updatedAt
                }
                .prefix(4)
            if !pinnedOrStarred.isEmpty {
                result.append(PaletteSection(
                    id: "starred",
                    title: "收藏与置顶会话",
                    items: pinnedOrStarred.map {
                        .session($0, isStarred: annMap[$0.id]?.isStarred ?? false, isPinned: annMap[$0.id]?.isPinned ?? false)
                    }
                ))
            }

            // 2. Recent Sessions
            let starredIds = Set(pinnedOrStarred.map(\.id))
            let recent = appState.activeSessions
                .filter { !$0.isSubagent && !starredIds.contains($0.id) }
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(5)
            if !recent.isEmpty {
                result.append(PaletteSection(
                    id: "recent",
                    title: "最近会话",
                    items: recent.map { .session($0, isStarred: false, isPinned: false) }
                ))
            }

            // 3. Quick Commands
            result.append(PaletteSection(
                id: "commands",
                title: "快捷跳转与操作",
                items: defaultCommands
            ))
            return result
        }

        // Non-empty query: Full-Text Hits first!
        if !ftsHits.isEmpty {
            result.append(PaletteSection(
                id: "fts",
                title: "历史会话全文命中（\(ftsHits.count)）",
                items: ftsHits.prefix(10).map { .ftsHit($0) }
            ))
        } else {
            // Metadata fallback while FTS index is warming up
            let annMap = appState.knowledgeData.annotations
            let metaMatches = appState.activeSessions.filter { s in
                s.title.localizedCaseInsensitiveContains(trimmed)
                    || s.projectName.localizedCaseInsensitiveContains(trimmed)
                    || s.touchedFiles.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) })
                    || (annMap[s.id]?.tags.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) }) ?? false)
                    || (annMap[s.id]?.note.localizedCaseInsensitiveContains(trimmed) ?? false)
            }.prefix(6)
            if !metaMatches.isEmpty {
                result.append(PaletteSection(
                    id: "meta-sessions",
                    title: "匹配会话",
                    items: metaMatches.map {
                        .session($0, isStarred: annMap[$0.id]?.isStarred ?? false, isPinned: annMap[$0.id]?.isPinned ?? false)
                    }
                ))
            }
        }

        // Installed Extensions (Skills, MCP, Plugins)
        let inv = appState.activeExtensionsInventory
        var extItems: [PaletteItemKind] = []
        let allSkills = inv.standaloneSkills + inv.plugins.flatMap(\.skills) + inv.builtInSkills
        for sk in allSkills where sk.name.lowercased().contains(lower) || sk.description.lowercased().contains(lower) {
            extItems.append(.skill(sk))
            if extItems.count >= 5 { break }
        }
        for srv in inv.mcpServers where srv.name.lowercased().contains(lower) || srv.endpoint.lowercased().contains(lower) {
            extItems.append(.mcp(srv))
            if extItems.count >= 8 { break }
        }
        for p in inv.plugins where p.displayName.lowercased().contains(lower) || p.identifier.lowercased().contains(lower) {
            extItems.append(.plugin(p))
            if extItems.count >= 10 { break }
        }
        if !extItems.isEmpty {
            result.append(PaletteSection(id: "extensions", title: "已安装 Skills / 插件 / MCP", items: extItems))
        }

        // Matching Commands
        let matchedCmds = defaultCommands.filter { item in
            if case .command(_, let title, let subtitle, _, _) = item {
                return title.lowercased().contains(lower) || subtitle.lowercased().contains(lower)
            }
            return false
        }
        if !matchedCmds.isEmpty {
            result.append(PaletteSection(id: "commands", title: "快捷操作", items: matchedCmds))
        }

        return result
    }

    private var defaultCommands: [PaletteItemKind] {
        [
            .command(id: "tool-profile", title: "打开工具调用与扩展使用率画像", subtitle: "查看高频工具排行、报错率与闲置扩展体检", symbol: "chart.bar.doc.horizontal", shortcut: nil),
            .command(id: "tab-usage", title: "切换到用量仪表盘", subtitle: "费用趋势、账号周期额度与耗尽预测", symbol: "chart.bar.xaxis", shortcut: "⌘1"),
            .command(id: "tab-requests", title: "切换到逐条请求台账", subtitle: "Context Window 占用率、TTFT 与输出速度", symbol: "arrow.left.arrow.right", shortcut: "⌘2"),
            .command(id: "tab-sessions", title: "切换到会话知识库", subtitle: "全文检索、Diff 审查、标签与复盘笔记", symbol: "text.bubble", shortcut: "⌘3"),
            .command(id: "tab-github", title: "切换到 GitHub 看板", subtitle: "贡献热力图、PR / CI 状态与本地提交", symbol: "chevron.left.forwardslash.chevron.right", shortcut: "⌘4"),
            .command(id: "tab-models", title: "切换到模型与定价表", subtitle: "账单明细与 models.dev 4 维定价同步", symbol: "cpu", shortcut: "⌘5"),
            .command(id: "tab-skills", title: "切换到工具与扩展管理", subtitle: "Skills、插件与 MCP 配置及调用画像", symbol: "wrench.and.screwdriver", shortcut: "⌘6"),
            .command(id: "action-refresh", title: "立即刷新本地日志与统计", subtitle: "增量同步三端会话日志与索引", symbol: "arrow.clockwise", shortcut: "⌘R"),
            .command(id: "action-appearance", title: "切换界面外观（浅色 / 深色 / 跟随系统）", subtitle: "当前：\(appState.appearance.label)", symbol: appState.appearance.symbolName, shortcut: nil)
        ]
    }

    private var flatItems: [PaletteItemKind] {
        sections.flatMap(\.items)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(colorScheme == .dark ? 0.48 : 0.24)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(spacing: 0) {
                // Search Input Row
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(accentColor)

                    TextField("全文搜索历史会话、报错、改动文件、Skills 或跳转命令…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .focused($isInputFocused)
                        .onSubmit {
                            activateSelected()
                        }

                    if isSearchingFTS {
                        ProgressView().controlSize(.mini)
                    } else if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("ESC")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Divider().opacity(0.45)

                // Results List
                let activeSections = sections
                let flat = activeSections.flatMap(\.items)
                if flat.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                        Text("未找到与「\(query)」匹配的内容")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 44)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(activeSections) { section in
                                    Text(section.title)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 14)
                                        .padding(.top, 8)
                                        .padding(.bottom, 2)

                                    ForEach(section.items) { item in
                                        let globalIdx = flat.firstIndex(where: { $0.id == item.id }) ?? 0
                                        let isSel = globalIdx == selectedIndex
                                        paletteRow(item: item, isSelected: isSel)
                                            .id(item.id)
                                            .onTapGesture {
                                                execute(item)
                                            }
                                            .onHover { inside in
                                                if inside { selectedIndex = globalIdx }
                                            }
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.bottom, 10)
                        }
                        .frame(maxHeight: 420)
                        .onChange(of: selectedIndex) { _, idx in
                            if flat.indices.contains(idx) {
                                withAnimation(.easeOut(duration: 0.12)) {
                                    proxy.scrollTo(flat[idx].id, anchor: .center)
                                }
                            }
                        }
                    }
                }

                Divider().opacity(0.4)

                // Footer Key Hints & Index Status
                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        keyCap("↑↓")
                        Text("选择")
                    }
                    HStack(spacing: 4) {
                        keyCap("⏎")
                        Text("打开并定位")
                    }
                    HStack(spacing: 4) {
                        keyCap("⌘K")
                        Text("随时唤起")
                    }
                    Spacer()
                    if appState.searchIndexStatus.isIndexing {
                        Text("索引构建中 \(appState.searchIndexStatus.indexedSessionCount)/\(appState.searchIndexStatus.totalSessionCount)")
                            .foregroundStyle(.secondary)
                    } else if appState.searchIndexStatus.indexedDocumentCount > 0 {
                        Text("FTS5 已索引 \(appState.searchIndexStatus.indexedSessionCount) 会话 · \(TokenFormatter.compact(appState.searchIndexStatus.indexedDocumentCount)) 片段")
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.025))
            }
            .frame(width: 650)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(colorScheme == .dark ? Color(hex: 0x1D1F28).opacity(0.97) : Color.white.opacity(0.97))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                        lineWidth: 0.9
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.55 : 0.18), radius: 34, y: 18)
            .padding(.top, 68)
        }
        .onAppear {
            selectedIndex = 0
            DispatchQueue.main.async {
                isInputFocused = true
            }
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .task(id: query) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                ftsHits = []
                isSearchingFTS = false
                selectedIndex = min(selectedIndex, max(0, flatItems.count - 1))
                return
            }
            isSearchingFTS = true
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let hits = await appState.searchKnowledgeBase(query: trimmed, limit: 15)
            guard !Task.isCancelled else { return }
            ftsHits = hits
            isSearchingFTS = false
            selectedIndex = min(selectedIndex, max(0, flatItems.count - 1))
        }
        .onChange(of: flatItems.count) { _, newCount in
            if newCount == 0 {
                selectedIndex = 0
            } else if selectedIndex >= newCount {
                selectedIndex = newCount - 1
            }
        }
        .onKeyPress(.escape) {
            close()
            return .handled
        }
        .onKeyPress(.upArrow) {
            let count = flatItems.count
            if count > 0 {
                selectedIndex = (selectedIndex - 1 + count) % count
            }
            return .handled
        }
        .onKeyPress(.downArrow) {
            let count = flatItems.count
            if count > 0 {
                selectedIndex = (selectedIndex + 1) % count
            }
            return .handled
        }
        .onKeyPress(.return) {
            activateSelected()
            return .handled
        }
    }

    @ViewBuilder
    private func paletteRow(item: PaletteItemKind, isSelected: Bool) -> some View {
        let bg = isSelected
            ? accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12)
            : Color.clear

        HStack(spacing: 10) {
            switch item {
            case .ftsHit(let hit):
                AgentLogoView(source: hit.source, size: 16)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(hit.sessionTitle)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Label(hit.role.label, systemImage: hit.role.symbolName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(accentColor.opacity(0.14), in: Capsule())
                        if hit.turnIndex > 0 {
                            Text("#\(hit.turnIndex)轮")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    HighlightedSnippetText(
                        text: hit.snippet,
                        terms: hit.highlightTerms,
                        highlightColor: accentColor
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(hit.projectName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(DateFormatting.relativeChinese(hit.updatedAt))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

            case .session(let sess, let isStarred, let isPinned):
                AgentLogoView(source: sess.source, size: 16)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if isPinned {
                            Image(systemName: "pin.fill").font(.system(size: 9.5)).foregroundStyle(accentColor)
                        }
                        if isStarred {
                            Image(systemName: "star.fill").font(.system(size: 9.5)).foregroundStyle(.orange)
                        }
                        Text(sess.title)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Text(sess.projectName)
                        Text("·")
                        Text(sess.primaryModel).font(.caption2.monospaced())
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text(DateFormatting.relativeChinese(sess.updatedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)

            case .skill(let sk):
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.callout)
                    .foregroundStyle(accentColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sk.name)
                        .font(.callout.monospaced().weight(.medium))
                        .lineLimit(1)
                    Text(sk.description)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("Skill · \(sk.provider.shortName)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

            case .mcp(let srv):
                Image(systemName: "cable.connector")
                    .font(.callout)
                    .foregroundStyle(costColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(srv.name)
                        .font(.callout.monospaced().weight(.medium))
                        .lineLimit(1)
                    Text(srv.endpoint)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text("MCP · \(srv.transport.label)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

            case .plugin(let p):
                Image(systemName: "puzzlepiece.extension")
                    .font(.callout)
                    .foregroundStyle(.purple)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.displayName)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(p.description)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(p.kindLabel)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

            case .command(_, let title, let subtitle, let symbol, let shortcut):
                Image(systemName: symbol)
                    .font(.callout)
                    .foregroundStyle(isSelected ? accentColor : .secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let shortcut {
                    keyCap(shortcut)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(bg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func keyCap(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
    }

    private func activateSelected() {
        let items = flatItems
        guard items.indices.contains(selectedIndex) else { return }
        execute(items[selectedIndex])
    }

    private func execute(_ item: PaletteItemKind) {
        close()
        switch item {
        case .ftsHit(let hit):
            appState.jumpToSession(
                bySummaryId: hit.sessionId,
                scrollToMessageId: hit.messageId,
                highlightQuery: query
            )
        case .session(let sess, _, _):
            appState.jumpToSession(bySummaryId: sess.id)
        case .skill(let sk):
            appState.jumpToExtension(category: "skill", itemId: sk.id)
        case .mcp(let srv):
            appState.jumpToExtension(category: "mcp", itemId: srv.id)
        case .plugin(let p):
            appState.jumpToExtension(category: "plugin", itemId: p.id)
        case .command(let id, _, _, _, _):
            switch id {
            case "tool-profile": appState.jumpToExtension(category: "analytics", itemId: "analytics")
            case "tab-usage": appState.selectedTab = .usage
            case "tab-requests": appState.selectedTab = .requests
            case "tab-sessions": appState.selectedTab = .sessions
            case "tab-github": appState.selectedTab = .github
            case "tab-models": appState.selectedTab = .models
            case "tab-skills": appState.selectedTab = .skills
            case "action-refresh": Task { await appState.refreshActiveContext() }
            case "action-appearance": appState.cycleAppearance()
            default: break
            }
        }
    }

    private func close() {
        appState.isCommandPalettePresented = false
    }
}
