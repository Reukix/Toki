import AppKit
import RetokenCore
import SwiftUI

private enum ExtensionCategoryTab: String, CaseIterable, Identifiable {
    case skills = "Skills"
    case plugins = "插件"
    case mcpServers = "MCP"
    case analytics = "使用画像"
    case builtInSkills = "系统内置"
    var id: String { rawValue }
}

private enum SkillPreviewMode: String, CaseIterable, Identifiable {
    case rendered = "渲染预览"
    case raw = "原始 SKILL.md"
    var id: String { rawValue }
}

private enum PendingRemovalTarget: Identifiable {
    case plugin(InstalledPlugin)
    case skill(InstalledSkill, parentPackage: InstalledPlugin?)
    case mcp(InstalledMCPServer)

    var id: String {
        switch self {
        case .plugin(let p): return "plugin:\(p.id)"
        case .skill(let s, _): return "skill:\(s.id)"
        case .mcp(let m): return "mcp:\(m.id)"
        }
    }

    var title: String {
        switch self {
        case .plugin(let p): return "移除插件「\(p.displayName)」？"
        case .skill(let s, let parent):
            if let parent { return "移除技能「\(parent.displayName)」？" }
            return "移除技能「\(s.name)」？"
        case .mcp(let m): return "移除 MCP 服务「\(m.name)」？"
        }
    }

    var confirmButtonLabel: String {
        switch self {
        case .plugin(let p): return p.isSymlink ? "移除软链接" : "整包移至废纸篓"
        case .skill(let s, let parent):
            if let parent { return parent.isSymlink ? "移除软链接" : "整包移至废纸篓" }
            return s.isSymlink ? "移除软链接" : "移至废纸篓"
        case .mcp: return "从配置移除"
        }
    }

    var message: String {
        switch self {
        case .plugin(let p):
            var lines: [String] = []
            if p.isSymlink {
                lines.append("该插件是软链接，仅移除链接本身，不会删除源目录。")
            } else {
                lines.append("将整个插件目录移至 macOS 废纸篓（含 \(p.skills.count) 个 Skills、\(p.mcpServers.count) 个 MCP、\(p.ruleFiles.count) 个规则，共 \(TokenFormatter.fileSize(p.totalSizeBytes))），可随时从废纸篓恢复。")
            }
            lines.append("路径：\(p.directoryPath)")
            return lines.joined(separator: "\n\n")

        case .skill(let s, let parent):
            if let parent {
                var lines: [String] = []
                lines.append("「\(parent.displayName)」通过插件包形式安装（内含此技能与配套规则，共 \(TokenFormatter.fileSize(parent.totalSizeBytes))）。移除后将整包移至 macOS 废纸篓，不留空壳目录，且可随时从废纸篓恢复。")
                lines.append("路径：\(parent.directoryPath)")
                return lines.joined(separator: "\n\n")
            }
            var lines: [String] = []
            if s.isSymlink {
                lines.append("这是一个软链接，仅移除链接本身，不会删除源文件目录。")
                if let target = s.symlinkTargetPath { lines.append("指向目标：\(target)") }
            } else {
                lines.append("技能目录将被移至 macOS 废纸篓（\(s.fileCount) 个文件，\(TokenFormatter.fileSize(s.totalSizeBytes))），如需恢复可随时在废纸篓中放回。")
            }
            if s.scope == .plugin, let pn = s.pluginName {
                lines.append("提示：该技能隶属于套装插件「\(pn)」，若想彻底卸载整个套装请切到「插件」标签操作。")
            }
            lines.append("路径：\(s.directoryPath)")
            return lines.joined(separator: "\n\n")

        case .mcp(let m):
            return "将从配置文件中删除 `mcpServers.\(m.name)` 条目（其他 MCP 配置保持不变）。\n\n配置文件：\(m.configFilePath)"
        }
    }
}

struct SkillsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var activeTab: ExtensionCategoryTab = .skills
    @State private var providerFilter: SkillProvider? = nil
    @State private var searchQuery: String = ""
    @State private var onlyUnusedFilter: Bool = false
    @State private var sortByUsage: Bool = false
    @State private var toggledBundleIds: Set<String> = []
    @FocusState private var isSearchFocused: Bool

    @State private var selectedPluginId: String? = nil
    @State private var selectedPluginSkillId: String? = nil
    @State private var selectedSkillId: String? = nil
    @State private var selectedMCPId: String? = nil
    @State private var previewMode: SkillPreviewMode = .rendered
    @State private var pendingRemoval: PendingRemovalTarget? = nil
    @State private var copiedToast: Bool = false

    // Memoized filtered slices so tab/row switching never re-scans arrays repeatedly inside body.
    @State private var cachedPrimarySkills: [InstalledSkill] = []
    @State private var cachedBundleGroups: [(plugin: InstalledPlugin, skills: [InstalledSkill])] = []
    @State private var cachedBuiltInSkills: [InstalledSkill] = []
    @State private var cachedPlugins: [InstalledPlugin] = []
    @State private var cachedMCPs: [InstalledMCPServer] = []
    @State private var cachedParentPackageBySkillId: [String: InstalledPlugin] = [:]

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }

    private var inventory: ExtensionsInventory { appState.activeExtensionsInventory }
    private var toolProfile: ToolUsageProfileSnapshot { appState.toolUsageProfile }

    private var inventorySignature: String {
        "\(inventory.scannedAt.timeIntervalSinceReferenceDate)|\(inventory.plugins.count)|\(inventory.standaloneSkills.count)|\(allUserSkillsCount)|\(inventory.mcpServers.count)|\(inventory.builtInSkills.count)|\(toolProfile.horizon.rawValue)|\(appState.toolUsageSourceFilter?.rawValue ?? "all")|\(toolProfile.totalCalls)|\(toolProfile.activeSkillCount)|\(toolProfile.activeMCPCount)"
    }

    private func ensureBundleExpanded(forSkillId skillId: String) {
        if let group = cachedBundleGroups.first(where: { $0.skills.contains(where: { $0.id == skillId }) }) {
            let defaultOpen = group.skills.count <= 4
            if defaultOpen {
                toggledBundleIds.remove(group.plugin.id)
            } else {
                toggledBundleIds.insert(group.plugin.id)
            }
        }
    }

    private func parentSingleSkillPackage(for skill: InstalledSkill) -> InstalledPlugin? {
        cachedParentPackageBySkillId[skill.id]
    }

    private var allUserSkillsCount: Int {
        inventory.standaloneSkills.count + inventory.plugins.reduce(0) { $0 + $1.skills.count }
    }

    private func recomputeFilteredLists() {
        let singlePkgs = inventory.plugins.filter(\.isSingleSkillPackage)
        let bundlePkgs = inventory.plugins.filter { !$0.isSingleSkillPackage && !$0.skills.isEmpty }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let skillUsageMap = toolProfile.skillUsageById
        let pluginUsageMap = toolProfile.pluginUsageById
        let mcpUsageMap = toolProfile.mcpUsageById

        func skillMatches(_ s: InstalledSkill, extraText: String = "", applyUnusedFilter: Bool = true) -> Bool {
            if let prov = providerFilter, s.provider != prov { return false }
            if applyUnusedFilter && onlyUnusedFilter {
                let calls = skillUsageMap[s.id]?.callCount ?? 0
                if calls > 0 { return false }
            }
            guard !q.isEmpty else { return true }
            return s.name.lowercased().contains(q)
                || s.folderName.lowercased().contains(q)
                || s.description.lowercased().contains(q)
                || (s.pluginName?.lowercased().contains(q) ?? false)
                || (s.projectName?.lowercased().contains(q) ?? false)
                || s.directoryPath.lowercased().contains(q)
                || (!extraText.isEmpty && extraText.lowercased().contains(q))
        }

        var parentMap: [String: InstalledPlugin] = [:]
        var singleWrapped: [InstalledSkill] = []
        for plugin in singlePkgs {
            for sk in plugin.skills {
                parentMap[sk.id] = plugin
            }
            if let first = plugin.skills.first, skillMatches(first, extraText: plugin.displayName) {
                singleWrapped.append(first)
            }
        }
        cachedParentPackageBySkillId = parentMap
        var primaries = inventory.standaloneSkills.filter { skillMatches($0) } + singleWrapped
        if sortByUsage {
            primaries.sort { lhs, rhs in
                let lc = skillUsageMap[lhs.id]?.callCount ?? 0
                let rc = skillUsageMap[rhs.id]?.callCount ?? 0
                if lc != rc { return lc > rc }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
        cachedPrimarySkills = primaries

        cachedBundleGroups = bundlePkgs.compactMap { plugin in
            if let prov = providerFilter, plugin.provider != prov { return nil }
            var matched = plugin.skills.filter { skillMatches($0, extraText: plugin.displayName) }
            if sortByUsage {
                matched.sort { (skillUsageMap[$0.id]?.callCount ?? 0) > (skillUsageMap[$1.id]?.callCount ?? 0) }
            }
            return matched.isEmpty ? nil : (plugin, matched)
        }

        var builtIns = inventory.builtInSkills.filter { skillMatches($0, applyUnusedFilter: false) }
        if sortByUsage {
            builtIns.sort { (skillUsageMap[$0.id]?.callCount ?? 0) > (skillUsageMap[$1.id]?.callCount ?? 0) }
        }
        cachedBuiltInSkills = builtIns

        var plugins = inventory.plugins.filter { p in
            if let prov = providerFilter, p.provider != prov { return false }
            if onlyUnusedFilter && (pluginUsageMap[p.id]?.callCount ?? 0) > 0 { return false }
            guard !q.isEmpty else { return true }
            return p.displayName.lowercased().contains(q)
                || p.identifier.lowercased().contains(q)
                || p.description.lowercased().contains(q)
                || (p.author?.lowercased().contains(q) ?? false)
                || p.directoryPath.lowercased().contains(q)
                || p.skills.contains { $0.name.lowercased().contains(q) }
                || p.mcpServers.contains { $0.name.lowercased().contains(q) }
        }
        if sortByUsage {
            plugins.sort { (pluginUsageMap[$0.id]?.callCount ?? 0) > (pluginUsageMap[$1.id]?.callCount ?? 0) }
        }
        cachedPlugins = plugins

        var mcps = inventory.mcpServers.filter { m in
            if let prov = providerFilter, m.provider != prov { return false }
            if onlyUnusedFilter && (mcpUsageMap[m.id]?.callCount ?? 0) > 0 { return false }
            guard !q.isEmpty else { return true }
            return m.name.lowercased().contains(q)
                || m.endpoint.lowercased().contains(q)
                || (m.pluginName?.lowercased().contains(q) ?? false)
                || (m.projectName?.lowercased().contains(q) ?? false)
                || m.configFilePath.lowercased().contains(q)
        }
        if sortByUsage {
            mcps.sort { (mcpUsageMap[$0.id]?.callCount ?? 0) > (mcpUsageMap[$1.id]?.callCount ?? 0) }
        }
        cachedMCPs = mcps
    }

    private var filteredPrimarySkills: [InstalledSkill] { cachedPrimarySkills }
    private var filteredBundleGroups: [(plugin: InstalledPlugin, skills: [InstalledSkill])] { cachedBundleGroups }
    private var filteredBuiltInSkills: [InstalledSkill] { cachedBuiltInSkills }
    private var filteredPlugins: [InstalledPlugin] { cachedPlugins }
    private var filteredMCPs: [InstalledMCPServer] { cachedMCPs }

    private var allVisibleSkillsInSkillsTab: [InstalledSkill] {
        cachedPrimarySkills + cachedBundleGroups.flatMap(\.skills)
    }

    private var selectedPlugin: InstalledPlugin? {
        if let id = selectedPluginId, let p = filteredPlugins.first(where: { $0.id == id }) { return p }
        return filteredPlugins.first
    }

    private var selectedSkill: InstalledSkill? {
        let pool = activeTab == .builtInSkills ? filteredBuiltInSkills : allVisibleSkillsInSkillsTab
        if let id = selectedSkillId, let s = pool.first(where: { $0.id == id }) { return s }
        return pool.first
    }

    private var selectedMCP: InstalledMCPServer? {
        if let id = selectedMCPId, let m = filteredMCPs.first(where: { $0.id == id }) { return m }
        return filteredMCPs.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Divider().opacity(0.5)
            statusBannerIfNeeded

            if activeTab == .analytics {
                ToolUsageProfileView(
                    onSelectSkill: { skill in
                        onlyUnusedFilter = false
                        searchQuery = ""
                        providerFilter = nil
                        recomputeFilteredLists()
                        ensureBundleExpanded(forSkillId: skill.id)
                        selectedSkillId = skill.id
                        activeTab = skill.scope == .builtIn ? .builtInSkills : .skills
                    },
                    onSelectMCP: { server in
                        onlyUnusedFilter = false
                        searchQuery = ""
                        providerFilter = nil
                        selectedMCPId = server.id
                        activeTab = .mcpServers
                    },
                    onSelectPlugin: { plugin in
                        onlyUnusedFilter = false
                        searchQuery = ""
                        providerFilter = nil
                        selectedPluginId = plugin.id
                        activeTab = .plugins
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    leftBrowserPane
                        .frame(width: 364)

                    Rectangle()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.075))
                        .frame(width: 1)

                    rightDetailPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear {
            recomputeFilteredLists()
            applyPendingExtensionJumpIfNeeded()
            if !appState.useDemoData && inventory.scannedAt == .distantPast {
                Task { await appState.refreshSkills() }
            }
        }
        .onChange(of: inventorySignature) { _, _ in recomputeFilteredLists() }
        .onChange(of: providerFilter) { _, _ in recomputeFilteredLists() }
        .onChange(of: searchQuery) { _, _ in recomputeFilteredLists() }
        .onChange(of: onlyUnusedFilter) { _, _ in recomputeFilteredLists() }
        .onChange(of: sortByUsage) { _, _ in recomputeFilteredLists() }
        .onChange(of: appState.pendingSkillsJumpToken) { _, _ in
            applyPendingExtensionJumpIfNeeded()
        }
        .onChange(of: selectedPluginId) { _, _ in
            selectedPluginSkillId = nil
        }
        .background {
            Button("") {
                guard appState.selectedTab == .skills else { return }
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
        }
        .alert(
            pendingRemoval?.title ?? "确认移除？",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            presenting: pendingRemoval
        ) { target in
            Button("取消", role: .cancel) { pendingRemoval = nil }
            Button(target.confirmButtonLabel, role: .destructive) {
                let confirmed = target
                pendingRemoval = nil
                Task {
                    switch confirmed {
                    case .plugin(let p):
                        await appState.removeInstalledPlugin(p)
                    case .skill(let s, let parent):
                        if let parent {
                            await appState.removeInstalledPlugin(parent)
                        } else {
                            await appState.removeInstalledSkill(s)
                        }
                    case .mcp(let m):
                        await appState.removeStandaloneMCPServer(m)
                    }
                }
            }
        } message: { target in
            Text(target.message)
        }
    }

    @ViewBuilder
    private var statusBannerIfNeeded: some View {
        if let err = appState.skillActionError, !err.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(err).font(.caption)
                Spacer()
                Button("关闭") { appState.clearSkillBanner() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.12))
            Divider().opacity(0.4)
        } else if let notice = appState.skillActionNotice, !notice.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(costColor)
                Text(notice).font(.caption)
                Spacer()
                Button("关闭") { appState.clearSkillBanner() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(costColor.opacity(0.11))
            Divider().opacity(0.4)
        }
    }

    private func applyPendingExtensionJumpIfNeeded() {
        guard let cat = appState.pendingSkillsJumpCategory,
              let itemId = appState.pendingSkillsJumpItemId else { return }
        appState.pendingSkillsJumpCategory = nil
        appState.pendingSkillsJumpItemId = nil
        onlyUnusedFilter = false
        searchQuery = ""
        providerFilter = nil
        recomputeFilteredLists()
        switch cat {
        case "skill":
            ensureBundleExpanded(forSkillId: itemId)
            selectedSkillId = itemId
            activeTab = inventory.builtInSkills.contains(where: { $0.id == itemId }) ? .builtInSkills : .skills
        case "plugin":
            selectedPluginId = itemId
            activeTab = .plugins
        case "mcp":
            selectedMCPId = itemId
            activeTab = .mcpServers
        case "analytics":
            activeTab = .analytics
        default:
            break
        }
    }

    // MARK: - Top Header Bar (5 Crystal-Clear Tabs)
    private var topHeaderBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                LiquidSegmentedControl(
                    items: ExtensionCategoryTab.allCases,
                    selection: $activeTab,
                    compact: true,
                    title: \.rawValue,
                    badge: { tab in
                        switch tab {
                        case .skills: return "\(allUserSkillsCount)"
                        case .plugins: return "\(inventory.plugins.count)"
                        case .mcpServers: return "\(inventory.mcpServers.count)"
                        case .analytics: return toolProfile.totalCalls > 0 ? TokenFormatter.compact(toolProfile.totalCalls) : nil
                        case .builtInSkills: return "\(inventory.builtInSkills.count)"
                        }
                    }
                )

                Spacer()

                if activeTab != .analytics {
                    LiquidGlassGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            GlassSearchField(
                                placeholder: "搜索 Skill、插件、MCP…",
                                text: $searchQuery,
                                shortcutHint: "⌘F",
                                externalFocus: $isSearchFocused
                            )
                            .frame(width: 225)

                            Button {
                                Task { await appState.refreshSkills() }
                            } label: {
                                if appState.isScanningSkills {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption)
                                }
                            }
                            .glassButton()
                            .controlSize(.small)
                            .disabled(appState.isScanningSkills)
                            .help("重新扫描本地 Skills、插件与 MCP (⌘R)")
                        }
                    }
                }
            }

            if activeTab != .analytics {
                let activeProviders = presentProviders
                HStack(spacing: 6) {
                    if activeProviders.count > 1 || providerFilter != nil {
                        providerFilterChip(nil, title: "全部来源")
                        ForEach(activeProviders) { prov in
                            providerFilterChip(prov, title: prov.displayName)
                        }
                    }
                    Spacer()

                    Button {
                        sortByUsage.toggle()
                    } label: {
                        Label("按活跃度", systemImage: "flame")
                            .font(.caption2.weight(sortByUsage ? .semibold : .medium))
                            .foregroundStyle(sortByUsage ? accentColor : .secondary)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 3.5)
                            .liquidGlassCapsule(tint: sortByUsage ? accentColor.opacity(0.18) : nil, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("按历史调用次数降序排列")

                    if activeTab != .builtInSkills {
                        Button {
                            onlyUnusedFilter.toggle()
                        } label: {
                            Label("仅看闲置", systemImage: "moon.zzz")
                                .font(.caption2.weight(onlyUnusedFilter ? .semibold : .medium))
                                .foregroundStyle(onlyUnusedFilter ? Color.orange : .secondary)
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 3.5)
                                .liquidGlassCapsule(tint: onlyUnusedFilter ? Color.orange.opacity(0.18) : nil, interactive: true)
                        }
                        .buttonStyle(.plain)
                        .help("仅显示当前周期 0 调用的闲置扩展，便于评估清理")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var presentProviders: [SkillProvider] {
        var set = Set<SkillProvider>()
        inventory.plugins.forEach { set.insert($0.provider) }
        inventory.standaloneSkills.forEach { set.insert($0.provider) }
        inventory.mcpServers.forEach { set.insert($0.provider) }
        inventory.builtInSkills.forEach { set.insert($0.provider) }
        return SkillProvider.allCases.filter { set.contains($0) }
    }

    private func providerFilterChip(_ provider: SkillProvider?, title: String) -> some View {
        let isSelected = providerFilter == provider
        let tint: Color? = isSelected ? (provider?.agentSource?.accentColor ?? accentColor).opacity(0.20) : nil
        return Button {
            providerFilter = provider
        } label: {
            HStack(spacing: 4) {
                if let src = provider?.agentSource {
                    AgentLogoView(source: src, size: 11.5)
                }
                Text(title)
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 8.5)
            .padding(.vertical, 3.5)
            .liquidGlassCapsule(tint: tint, interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Left Browser Pane
    @ViewBuilder
    private var leftBrowserPane: some View {
        Group {
            if appState.isScanningSkills && inventory.scannedAt == .distantPast {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在扫描本地 Skills、插件与 MCP…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch activeTab {
                case .skills:
                    groupedSkillsListPane
                case .plugins:
                    pluginsListPane
                case .mcpServers:
                    mcpListPane
                case .builtInSkills:
                    flatSkillsListPane(filteredBuiltInSkills, isBuiltInTab: true)
                case .analytics:
                    EmptyView()
                }
            }
        }
        .background(NativePalette.sidebarCanvas(for: colorScheme))
    }

    // MARK: - Grouped Skills Pane (Primary Standalone/Single-Skill Extensions Upfront + Collapsible Suite Bundles)
    private var groupedSkillsListPane: some View {
        let primary = filteredPrimarySkills
        let bundles = filteredBundleGroups
        let isSearching = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return Group {
            if primary.isEmpty && bundles.isEmpty {
                ContentUnavailableView(
                    allUserSkillsCount == 0 ? "尚未安装外部 Skill" : "未找到匹配的 Skill",
                    systemImage: "sparkles.rectangle.stack",
                    description: Text(
                        allUserSkillsCount == 0
                            ? "自动扫描 ~/.agents/skills、~/.gemini/config/skills、~/.gemini/config/plugins、~/.claude/skills 与 ~/.codex/skills。"
                            : "请尝试调整来源筛选或清空搜索关键词。"
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if !primary.isEmpty {
                            HStack {
                                Text("已安装 Skills（\(primary.count)）")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 2)

                            ForEach(primary) { skill in
                                let parentPkg = parentSingleSkillPackage(for: skill)
                                SkillListRowView(
                                    skill: skill,
                                    displayTitle: parentPkg?.displayName ?? skill.name,
                                    versionTag: parentPkg?.version,
                                    badgeLabel: parentPkg != nil ? "Skill 扩展" : (skill.scope == .workspace ? (skill.projectName ?? "项目") : "个人"),
                                    badgeColor: costColor,
                                    sizeOverride: parentPkg?.totalSizeBytes,
                                    usageStat: toolProfile.skillUsageById[skill.id],
                                    isSelected: selectedSkill?.id == skill.id,
                                    accentColor: accentColor,
                                    costColor: costColor
                                ) {
                                    selectedSkillId = skill.id
                                }
                                .contextMenu { skillContextMenu(for: skill, parentPackage: parentPkg) }
                            }
                        }

                        if !bundles.isEmpty {
                            HStack {
                                Text("插件套装附带 Skills")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, primary.isEmpty ? 2 : 10)

                            ForEach(bundles, id: \.plugin.id) { group in
                                let plugin = group.plugin
                                let defaultOpen = group.skills.count <= 4
                                let isOpen = isSearching || (defaultOpen != toggledBundleIds.contains(plugin.id))

                                VStack(spacing: 4) {
                                    Button {
                                        if toggledBundleIds.contains(plugin.id) {
                                            toggledBundleIds.remove(plugin.id)
                                        } else {
                                            toggledBundleIds.insert(plugin.id)
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(.secondary)
                                                .frame(width: 11)
                                            PluginAvatarView(logoPath: plugin.logoImagePath, provider: plugin.provider, size: 20)
                                            VStack(alignment: .leading, spacing: 1) {
                                                HStack(spacing: 5) {
                                                    Text(plugin.displayName)
                                                        .font(.callout.weight(.semibold))
                                                        .foregroundStyle(.primary)
                                                    if !plugin.mcpServers.isEmpty {
                                                        Text("+ \(plugin.mcpServers.count) MCP")
                                                            .font(.system(size: 9.5, weight: .semibold))
                                                            .foregroundStyle(costColor)
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 1)
                                                            .background(costColor.opacity(0.13), in: Capsule())
                                                    }
                                                }
                                                Text("\(group.skills.count) 个 Skills · 点击\(isOpen ? "折叠" : "展开")")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.tertiary)
                                            }
                                            Spacer()
                                            Text(TokenFormatter.fileSize(plugin.totalSizeBytes))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 7)
                                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("在「插件」标签查看整包详情") {
                                            selectedPluginId = plugin.id
                                            activeTab = .plugins
                                        }
                                        if !appState.useDemoData {
                                            Button("在 Finder 中打开插件目录") { SystemActions.revealInFinder(plugin.directoryPath) }
                                        }
                                        Divider()
                                        Button("整包移除「\(plugin.displayName)」…", role: .destructive) {
                                            pendingRemoval = .plugin(plugin)
                                        }
                                    }

                                    if isOpen {
                                        ForEach(group.skills) { sk in
                                            SkillListRowView(
                                                skill: sk,
                                                displayTitle: sk.name,
                                                versionTag: nil,
                                                badgeLabel: plugin.displayName,
                                                badgeColor: .purple,
                                                sizeOverride: nil,
                                                usageStat: toolProfile.skillUsageById[sk.id],
                                                isSelected: selectedSkill?.id == sk.id,
                                                accentColor: accentColor,
                                                costColor: costColor,
                                                indented: true
                                            ) {
                                                selectedSkillId = sk.id
                                            }
                                            .contextMenu { skillContextMenu(for: sk, parentPackage: nil) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(10)
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func flatSkillsListPane(_ items: [InstalledSkill], isBuiltInTab: Bool) -> some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView(
                    isBuiltInTab ? "未检测到内置 Skill" : "未找到匹配的 Skill",
                    systemImage: "lock.shield",
                    description: Text("内置技能受系统只读保护，不会与你自行安装的扩展混淆计数。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        HStack {
                            Text("\(items.count) 个系统内置技能 · 只读保护")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 3)

                        ForEach(items) { skill in
                            SkillListRowView(
                                skill: skill,
                                displayTitle: skill.name,
                                versionTag: nil,
                                badgeLabel: "内置",
                                badgeColor: .secondary,
                                sizeOverride: nil,
                                usageStat: toolProfile.skillUsageById[skill.id],
                                isSelected: selectedSkill?.id == skill.id,
                                accentColor: accentColor,
                                costColor: costColor
                            ) {
                                selectedSkillId = skill.id
                            }
                            .contextMenu { skillContextMenu(for: skill, parentPackage: nil) }
                        }
                    }
                    .padding(10)
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    @ViewBuilder
    private func skillContextMenu(for skill: InstalledSkill, parentPackage: InstalledPlugin?) -> some View {
        let dirToOpen = parentPackage?.directoryPath ?? skill.directoryPath
        if !appState.useDemoData {
            Button("在 Finder 中显示目录") { SystemActions.revealInFinder(dirToOpen) }
            Button("打开 SKILL.md") { SystemActions.openFile(skill.skillFilePath) }
        }
        Button("复制路径") { SystemActions.copyToPasteboard(dirToOpen) }
        if skill.isRemovable {
            Divider()
            Button(
                parentPackage != nil ? "整包移除技能（移至废纸篓）…" : (skill.isSymlink ? "移除软链接…" : "移除技能（移至废纸篓）…"),
                role: .destructive
            ) {
                pendingRemoval = .skill(skill, parentPackage: parentPackage)
            }
        }
    }

    private var pluginsListPane: some View {
        let items = filteredPlugins
        return Group {
            if items.isEmpty {
                ContentUnavailableView(
                    inventory.plugins.isEmpty ? "未发现已安装插件" : "未找到匹配的插件",
                    systemImage: "puzzlepiece.extension",
                    description: Text("自动扫描 ~/.gemini/config/plugins、~/.gemini/extensions、~/.claude/plugins 与项目 .agents/plugins 目录。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        HStack {
                            Text("\(items.count) 个插件包 · 含 \(items.reduce(0) { $0 + $1.skills.count }) Skills · \(items.reduce(0) { $0 + $1.mcpServers.count }) MCP")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 3)

                        ForEach(items) { plugin in
                            PluginListRowView(
                                plugin: plugin,
                                usageStat: toolProfile.pluginUsageById[plugin.id],
                                isSelected: selectedPlugin?.id == plugin.id,
                                accentColor: accentColor,
                                costColor: costColor
                            ) {
                                selectedPluginId = plugin.id
                            }
                            .contextMenu {
                                if !appState.useDemoData {
                                    Button("在 Finder 中显示插件目录") { SystemActions.revealInFinder(plugin.directoryPath) }
                                }
                                Button("复制插件路径") { SystemActions.copyToPasteboard(plugin.directoryPath) }
                                if let repo = plugin.repositoryURL ?? plugin.homepageURL {
                                    Button("在浏览器打开主页") { SystemActions.openURL(repo) }
                                }
                                if plugin.isRemovable {
                                    Divider()
                                    Button("移除整个插件（移至废纸篓）…", role: .destructive) {
                                        pendingRemoval = .plugin(plugin)
                                    }
                                }
                            }
                        }
                    }
                    .padding(10)
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var mcpListPane: some View {
        let items = filteredMCPs
        return Group {
            if items.isEmpty {
                ContentUnavailableView(
                    inventory.mcpServers.isEmpty ? "未发现已配置的 MCP 服务" : "未找到匹配的 MCP 服务",
                    systemImage: "cable.connector",
                    description: Text("自动扫描 ~/.gemini/config/mcp_config.json、插件 mcp_config.json、~/.claude.json、~/.codex/config.toml 与项目 .mcp.json。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        HStack {
                            Text("\(items.count) 个 MCP 服务")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 3)

                        ForEach(items) { srv in
                            MCPListRowView(
                                server: srv,
                                usageStat: toolProfile.mcpUsageById[srv.id],
                                isSelected: selectedMCP?.id == srv.id,
                                accentColor: accentColor,
                                costColor: costColor
                            ) {
                                selectedMCPId = srv.id
                            }
                            .contextMenu {
                                Button("复制端点 / 命令") { SystemActions.copyToPasteboard(srv.endpoint) }
                                if !appState.useDemoData {
                                    Button("在 Finder 中显示配置文件") { SystemActions.revealInFinder(srv.configFilePath) }
                                    Button("打开配置文件") { SystemActions.openFile(srv.configFilePath) }
                                }
                                if srv.isStandaloneRemovable {
                                    Divider()
                                    Button("从配置移除此 MCP…", role: .destructive) {
                                        pendingRemoval = .mcp(srv)
                                    }
                                }
                            }
                        }
                    }
                    .padding(10)
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    // MARK: - Right Detail Inspector
    @ViewBuilder
    private var rightDetailPane: some View {
        switch activeTab {
        case .skills, .builtInSkills:
            if let skill = selectedSkill {
                skillDetailView(skill, parentPackage: activeTab == .skills ? parentSingleSkillPackage(for: skill) : nil)
            } else {
                ContentUnavailableView("选择一个 Skill 查看说明", systemImage: "sparkles.rectangle.stack", description: Text("预览完整 SKILL.md 文档、伴随脚本文件或安全移至废纸篓。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .plugins:
            if let plugin = selectedPlugin {
                pluginDetailView(plugin)
            } else {
                ContentUnavailableView("选择一个插件查看详情", systemImage: "puzzlepiece.extension", description: Text("查看插件版本、内含 Skills、MCP 服务与规则，或一键安全卸载。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .mcpServers:
            if let srv = selectedMCP {
                mcpDetailView(srv)
            } else {
                ContentUnavailableView("选择一个 MCP 服务查看配置", systemImage: "cable.connector", description: Text("查看传输方式、端点/命令、环境变量键与来源配置文件。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .analytics:
            EmptyView()
        }
    }

    // MARK: - Plugin Detail View
    private func pluginDetailView(_ plugin: InstalledPlugin) -> some View {
        let activeInnerSkill: InstalledSkill? = {
            if let id = selectedPluginSkillId, let s = plugin.skills.first(where: { $0.id == id }) { return s }
            return plugin.skills.first
        }()

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LiquidGlassCard(cornerRadius: 16, padding: 18, tint: accentColor.opacity(0.06)) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            PluginAvatarView(logoPath: plugin.logoImagePath, provider: plugin.provider, size: 40, isSingleSkill: plugin.isSingleSkillPackage)

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 7) {
                                    Text(plugin.displayName)
                                        .font(.title3.weight(.semibold))
                                    if let ver = plugin.version {
                                        Text("v\(ver)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(.quaternary.opacity(0.65), in: Capsule())
                                    }
                                    Text(plugin.kindLabel)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(plugin.isSingleSkillPackage ? costColor : accentColor)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background((plugin.isSingleSkillPackage ? costColor : accentColor).opacity(0.14), in: Capsule())
                                    if !plugin.isEnabled {
                                        Text("已停用")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(.quaternary.opacity(0.7), in: Capsule())
                                    }
                                }

                                Text(plugin.description)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)

                                HStack(spacing: 10) {
                                    providerBadge(plugin.provider)
                                    if let author = plugin.author {
                                        Label(author, systemImage: "person")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(TokenFormatter.fileSize(plugin.totalSizeBytes))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                    Text("更新于 \(DateFormatting.relativeChinese(plugin.modifiedAt))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }

                            Spacer(minLength: 8)

                            LiquidGlassGroup(spacing: 6) {
                                HStack(spacing: 6) {
                                    if let webURL = plugin.repositoryURL ?? plugin.homepageURL {
                                        Button { SystemActions.openURL(webURL) } label: {
                                            Label("主页", systemImage: "arrow.up.right.square")
                                        }
                                        .glassButton()
                                        .controlSize(.small)
                                    }
                                    if !appState.useDemoData {
                                        Button { SystemActions.revealInFinder(plugin.directoryPath) } label: {
                                            Label("Finder", systemImage: "folder")
                                        }
                                        .glassButton()
                                        .controlSize(.small)
                                    }
                                    Button(role: .destructive) {
                                        pendingRemoval = .plugin(plugin)
                                    } label: {
                                        Label("移除", systemImage: "trash")
                                            .foregroundStyle(.red)
                                    }
                                    .glassButton()
                                    .controlSize(.small)
                                    .help("将整个目录移至 macOS 废纸篓")
                                }
                            }
                        }

                        Button {
                            if !appState.useDemoData { SystemActions.revealInFinder(plugin.directoryPath) }
                        } label: {
                            Label(plugin.directoryPath, systemImage: "folder")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 10) {
                    pluginStatBadge(icon: "sparkles.rectangle.stack", label: "Skills", value: "\(plugin.skills.count)", tint: accentColor)
                    pluginStatBadge(icon: "cable.connector", label: "MCP 服务", value: "\(plugin.mcpServers.count)", tint: costColor)
                    pluginStatBadge(icon: "doc.text", label: "规则", value: "\(plugin.ruleFiles.count)", tint: .orange)
                    if plugin.hasSidecars || plugin.hasHooks {
                        pluginStatBadge(
                            icon: "puzzlepiece.extension",
                            label: "组件",
                            value: [plugin.hasSidecars ? "UI/Sidecar" : nil, plugin.hasHooks ? "Hooks" : nil].compactMap { $0 }.joined(separator: " · "),
                            tint: .purple
                        )
                    }
                    Spacer()
                }

                if let stat = toolProfile.pluginUsageById[plugin.id] {
                    extensionUsageCard(stat: stat, title: "插件历史调用画像（\(toolProfile.horizon.label)）")
                }

                if !plugin.mcpServers.isEmpty {
                    ContentSurfaceCard(cornerRadius: 14, padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("包含的 MCP 服务（\(plugin.mcpServers.count)）", systemImage: "cable.connector")
                                .font(.callout.weight(.semibold))
                            ForEach(plugin.mcpServers) { srv in
                                HStack(spacing: 10) {
                                    Text(srv.transport.label)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(srv.transport == .http ? costColor : accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background((srv.transport == .http ? costColor : accentColor).opacity(0.14), in: Capsule())
                                    Text(srv.name)
                                        .font(.callout.monospaced().weight(.semibold))
                                    Text(srv.endpoint)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .textSelection(.enabled)
                                    Spacer()
                                    Button { SystemActions.copyToPasteboard(srv.endpoint) } label: {
                                        Image(systemName: "doc.on.doc").font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }

                if !plugin.ruleFiles.isEmpty {
                    ContentSurfaceCard(cornerRadius: 14, padding: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("包含的规则文件（\(plugin.ruleFiles.count)）", systemImage: "doc.text")
                                .font(.callout.weight(.semibold))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(plugin.ruleFiles) { rf in
                                        Button {
                                            if !appState.useDemoData { SystemActions.openFile(rf.path) }
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "doc.plaintext").font(.caption2).foregroundStyle(.orange)
                                                Text(rf.relativePath).font(.caption.monospaced())
                                                Text(TokenFormatter.fileSize(rf.fileSize)).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                                            }
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4.5)
                                            .background(.quaternary.opacity(0.35), in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }

                if !plugin.skills.isEmpty {
                    ContentSurfaceCard(cornerRadius: 14, padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("包含的 Skills（\(plugin.skills.count)）", systemImage: "sparkles.rectangle.stack")
                                    .font(.callout.weight(.semibold))
                                Spacer()
                                if let s = activeInnerSkill, !appState.useDemoData {
                                    Button("编辑 SKILL.md") { SystemActions.openFile(s.skillFilePath) }
                                        .glassButton()
                                        .controlSize(.mini)
                                }
                            }

                            if plugin.skills.count > 1 {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(plugin.skills) { sk in
                                            let selected = activeInnerSkill?.id == sk.id
                                            Button {
                                                withAnimation(.snappy(duration: 0.16)) { selectedPluginSkillId = sk.id }
                                            } label: {
                                                Text(sk.name)
                                                    .font(.caption.monospaced().weight(selected ? .semibold : .regular))
                                                    .foregroundStyle(selected ? accentColor : .secondary)
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 4)
                                                    .background(
                                                        selected ? accentColor.opacity(0.15) : Color.primary.opacity(0.05),
                                                        in: Capsule()
                                                    )
                                                    .overlay(
                                                        Capsule().strokeBorder(selected ? accentColor.opacity(0.45) : .clear, lineWidth: 0.75)
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            if let s = activeInnerSkill {
                                Divider().opacity(0.4)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(s.name).font(.headline.monospaced())
                                        Spacer()
                                        Text("\(s.fileCount) 文件 · \(TokenFormatter.fileSize(s.totalSizeBytes))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    Text(s.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Divider().opacity(0.35)
                                RichMarkdownContentView(rawText: s.bodyMarkdown.isEmpty ? s.rawMarkdown : s.bodyMarkdown)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                } else if plugin.mcpServers.isEmpty {
                    ContentSurfaceCard(cornerRadius: 14, padding: 18) {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles").foregroundStyle(.purple)
                            Text("该插件为界面/运行时扩展插件（不含独立 SKILL.md 或 MCP 配置）。可在上方直接打开插件目录或整包移除。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
    }

    private func pluginStatBadge(icon: String, label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption).foregroundStyle(tint)
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .liquidGlassCapsule()
    }

    // MARK: - MCP Detail View
    private func mcpDetailView(_ srv: InstalledMCPServer) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LiquidGlassCard(cornerRadius: 16, padding: 18, tint: costColor.opacity(0.06)) {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill((srv.transport == .http ? costColor : accentColor).opacity(0.16))
                            Image(systemName: srv.transport == .http ? "globe" : "terminal.fill")
                                .font(.title3)
                                .foregroundStyle(srv.transport == .http ? costColor : accentColor)
                        }
                        .frame(width: 40, height: 40)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                Text(srv.name)
                                    .font(.title3.monospaced().weight(.semibold))
                                Text(srv.transport == .http ? "Streamable HTTP" : "Stdio 本地进程")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(srv.transport == .http ? costColor : accentColor)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background((srv.transport == .http ? costColor : accentColor).opacity(0.14), in: Capsule())
                                if !srv.isEnabled {
                                    Text("已停用")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(.quaternary.opacity(0.7), in: Capsule())
                                }
                            }
                            HStack(spacing: 8) {
                                providerBadge(srv.provider)
                                if let pluginName = srv.pluginName {
                                    Text("隶属插件 · \(pluginName)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.purple)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.purple.opacity(0.14), in: Capsule())
                                } else if let proj = srv.projectName {
                                    Text("项目 · \(proj)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(accentColor.opacity(0.14), in: Capsule())
                                } else {
                                    Text("用户全局配置")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Spacer()

                        LiquidGlassGroup(spacing: 6) {
                            HStack(spacing: 6) {
                                if !appState.useDemoData {
                                    Button { SystemActions.openFile(srv.configFilePath) } label: {
                                        Label("编辑配置", systemImage: "pencil")
                                    }
                                    .glassButton()
                                    .controlSize(.small)

                                    Button { SystemActions.revealInFinder(srv.configFilePath) } label: {
                                        Label("Finder", systemImage: "folder")
                                    }
                                    .glassButton()
                                    .controlSize(.small)
                                }

                                if srv.isStandaloneRemovable {
                                    Button(role: .destructive) {
                                        pendingRemoval = .mcp(srv)
                                    } label: {
                                        Label("移除 MCP", systemImage: "trash")
                                            .foregroundStyle(.red)
                                    }
                                    .glassButton()
                                    .controlSize(.small)
                                } else if let pluginName = srv.pluginName,
                                          let parent = inventory.plugins.first(where: { $0.displayName == pluginName }) {
                                    Button {
                                        onlyUnusedFilter = false
                                        searchQuery = ""
                                        providerFilter = nil
                                        recomputeFilteredLists()
                                        selectedPluginId = parent.id
                                        activeTab = .plugins
                                    } label: {
                                        Label("查看所属插件", systemImage: "puzzlepiece.extension")
                                    }
                                    .glassButton()
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }

                if let stat = toolProfile.mcpUsageById[srv.id] {
                    extensionUsageCard(stat: stat, title: "MCP 历史调用画像（\(toolProfile.horizon.label)）")
                }

                ContentSurfaceCard(cornerRadius: 14, padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        MCPCopyInfoRow(label: srv.transport == .http ? "服务 URL" : "启动命令", value: srv.endpoint, costColor: costColor)
                        Divider().opacity(0.4)
                        MCPCopyInfoRow(label: "配置文件", value: srv.configFilePath, costColor: costColor)
                        if !srv.envKeys.isEmpty {
                            Divider().opacity(0.4)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("环境变量键（仅展示键名，不暴露密钥值）")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 6) {
                                    ForEach(srv.envKeys, id: \.self) { k in
                                        Text(k)
                                            .font(.caption.monospaced())
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(.quaternary.opacity(0.5), in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 840, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - Skill Detail View
    private func skillDetailView(_ skill: InstalledSkill, parentPackage: InstalledPlugin?) -> some View {
        let displayTitle = parentPackage?.displayName ?? skill.name
        let effectiveDir = parentPackage?.directoryPath ?? skill.directoryPath
        let effectiveSize = parentPackage?.totalSizeBytes ?? skill.totalSizeBytes

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            providerBadge(skill.provider)
                            if let pkg = parentPackage {
                                Text("Skill 扩展\(pkg.version.map { " · v\($0)" } ?? "")")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(costColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(costColor.opacity(0.13), in: Capsule())
                            } else {
                                skillScopeBadge(skill)
                            }
                            if skill.isSymlink {
                                Label("软链接", systemImage: "link")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .liquidGlassCapsule(tint: .orange.opacity(0.14))
                            }
                            Text("\(skill.fileCount) 文件 · \(TokenFormatter.fileSize(effectiveSize))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }

                        HStack(spacing: 8) {
                            Text(displayTitle)
                                .font(.title3.weight(.semibold))
                                .textSelection(.enabled)
                            if displayTitle != skill.name {
                                Text(skill.name)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text(skill.description)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .textSelection(.enabled)

                        HStack(spacing: 8) {
                            Button {
                                if !appState.useDemoData { SystemActions.revealInFinder(effectiveDir) }
                            } label: {
                                Label(effectiveDir, systemImage: "folder")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .buttonStyle(.plain)
                            if let symTarget = skill.symlinkTargetPath {
                                Text("→ \(symTarget)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }

                    Spacer(minLength: 10)

                    LiquidGlassGroup(spacing: 6) {
                        HStack(spacing: 6) {
                            if let webURL = parentPackage?.repositoryURL ?? parentPackage?.homepageURL {
                                Button { SystemActions.openURL(webURL) } label: {
                                    Label("主页", systemImage: "arrow.up.right.square")
                                }
                                .glassButton()
                                .controlSize(.small)
                            }
                            if !appState.useDemoData {
                                Button { SystemActions.revealInFinder(effectiveDir) } label: {
                                    Label("Finder", systemImage: "folder")
                                }
                                .glassButton()
                                .controlSize(.small)

                                Button { SystemActions.openFile(skill.skillFilePath) } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                .glassButton()
                                .controlSize(.small)
                            }

                            Button {
                                SystemActions.copyToPasteboard(effectiveDir)
                                copiedToast = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.5))
                                    copiedToast = false
                                }
                            } label: {
                                Image(systemName: copiedToast ? "checkmark" : "doc.on.doc")
                            }
                            .glassButton()
                            .controlSize(.small)

                            Button(role: .destructive) {
                                pendingRemoval = .skill(skill, parentPackage: parentPackage)
                            } label: {
                                Label(skill.isRemovable ? "移除" : "内置保护", systemImage: skill.isRemovable ? "trash" : "lock.fill")
                                    .foregroundStyle(skill.isRemovable ? Color.red : Color.secondary)
                            }
                            .glassButton()
                            .controlSize(.small)
                            .disabled(!skill.isRemovable)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(NativePalette.windowCanvas(for: colorScheme))

            Divider().opacity(0.45)

            let extraFiles = skill.companionFiles + (parentPackage?.ruleFiles ?? [])
            if !extraFiles.isEmpty {
                HStack(spacing: 8) {
                    Label("配套文件 (\(extraFiles.count))", systemImage: "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(extraFiles) { file in
                                Button {
                                    if !appState.useDemoData { SystemActions.openFile(file.path) }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "doc.text").font(.system(size: 9.5)).foregroundStyle(.secondary)
                                        Text(file.relativePath).font(.caption2.monospaced()).foregroundStyle(.primary)
                                        Text(TokenFormatter.fileSize(file.fileSize)).font(.system(size: 9.5).monospacedDigit()).foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(.quaternary.opacity(0.38), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if !appState.useDemoData {
                                        Button("打开文件") { SystemActions.openFile(file.path) }
                                        Button("在 Finder 中显示") { SystemActions.revealInFinder(file.path) }
                                    }
                                    Button("复制路径") { SystemActions.copyToPasteboard(file.path) }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                Divider().opacity(0.45)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let stat = toolProfile.skillUsageById[skill.id] {
                        extensionUsageCard(stat: stat, title: "Skill 历史调用画像（\(toolProfile.horizon.label)）")
                    }

                    HStack {
                        LiquidSegmentedControl(
                            items: SkillPreviewMode.allCases,
                            selection: $previewMode,
                            compact: true,
                            title: \.rawValue
                        )
                        Spacer()
                        Text("最后修改：\(DateFormatting.fullDateTime(skill.modifiedAt))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    ContentSurfaceCard(cornerRadius: 14, padding: 18) {
                        if previewMode == .rendered {
                            RichMarkdownContentView(rawText: skill.bodyMarkdown.isEmpty ? skill.rawMarkdown : skill.bodyMarkdown)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ScrollView(.horizontal, showsIndicators: true) {
                                Text(skill.rawMarkdown)
                                    .font(.caption.monospaced())
                                    .lineSpacing(3.5)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(maxWidth: 840, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity)
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func extensionUsageCard(stat: ExtensionUsageStat, title: String) -> some View {
        let recentSessions: [SessionSummary] = stat.recentSessionIds.compactMap { sid in
            appState.activeSessions.first(where: { $0.id == sid })
        }
        let errColor = NativePalette.quotaColor(for: .critical, scheme: colorScheme)

        return ContentSurfaceCard(cornerRadius: 13, padding: 13) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: stat.callCount > 0 ? "chart.bar.fill" : "moon.zzz")
                        .font(.caption)
                        .foregroundStyle(stat.callCount > 0 ? costColor : .secondary)
                    Text(title)
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if stat.callCount > 0 {
                        HStack(spacing: 10) {
                            Text("\(stat.callCount) 次调用")
                                .foregroundStyle(costColor)
                                .fontWeight(.semibold)
                            Text("\(stat.sessionCount) 场会话")
                                .foregroundStyle(.secondary)
                            if stat.errorCount > 0 {
                                Text("报错 \(stat.errorCount) 次 (\(String(format: "%.0f%%", stat.errorRate * 100)))")
                                    .foregroundStyle(errColor)
                                    .fontWeight(.semibold)
                            }
                            if let last = stat.lastUsedAt {
                                Text("最近 \(DateFormatting.relativeChinese(last))")
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .font(.caption2.monospacedDigit())
                    } else {
                        Text("当前周期 0 次调用（闲置）")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }

                if !recentSessions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("相关会话：")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            ForEach(recentSessions.prefix(4)) { sess in
                                Button {
                                    appState.jumpToSession(bySummaryId: sess.id)
                                } label: {
                                    HStack(spacing: 4) {
                                        AgentLogoView(source: sess.source, size: 10.5)
                                        Text(sess.title)
                                            .font(.caption2)
                                            .lineLimit(1)
                                            .frame(maxWidth: 165, alignment: .leading)
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 8.5, weight: .semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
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
    }

    private func providerBadge(_ provider: SkillProvider) -> some View {
        HStack(spacing: 5) {
            if let src = provider.agentSource {
                AgentLogoView(source: src, size: 12)
            } else {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 10))
                    .foregroundStyle(accentColor)
            }
            Text(provider.displayName)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .liquidGlassCapsule()
    }

    private func skillScopeBadge(_ skill: InstalledSkill) -> some View {
        let text: String
        let tint: Color
        switch skill.scope {
        case .userGlobal: text = "个人全局"; tint = costColor
        case .workspace: text = skill.projectName.map { "项目 · \($0)" } ?? "项目工作区"; tint = accentColor
        case .plugin: text = skill.pluginName.map { "套装 · \($0)" } ?? "插件"; tint = .purple
        case .builtIn: text = "系统内置"; tint = .secondary
        }
        return Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.13), in: Capsule())
    }
}

// MARK: - List Row Subcomponents

private struct MCPCopyInfoRow: View {
    let label: String
    let value: String
    let costColor: Color
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(value)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                Spacer()
                Button {
                    SystemActions.copyToPasteboard(value)
                    withAnimation(.easeOut(duration: 0.14)) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation(.easeOut(duration: 0.16)) { copied = false }
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(copied ? costColor : .secondary)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

private struct PluginAvatarView: View {
    @Environment(\.colorScheme) private var colorScheme
    let logoPath: String?
    let provider: SkillProvider
    let size: CGFloat
    var isSingleSkill: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        if let logoPath, let img = AgentIconCache.fileImage(at: logoPath) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(shape)
        } else {
            let tint: Color = isSingleSkill
                ? NativePalette.costGreen(for: colorScheme)
                : NativePalette.accent(for: colorScheme)
            ZStack {
                shape
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(colorScheme == .dark ? 0.24 : 0.17), tint.opacity(colorScheme == .dark ? 0.12 : 0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                shape
                    .strokeBorder(tint.opacity(colorScheme == .dark ? 0.32 : 0.24), lineWidth: 0.75)
                Image(systemName: isSingleSkill ? "sparkles.rectangle.stack.fill" : "puzzlepiece.extension.fill")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: size, height: size)
        }
    }
}

private struct PluginListRowView: View {
    let plugin: InstalledPlugin
    var usageStat: ExtensionUsageStat? = nil
    let isSelected: Bool
    let accentColor: Color
    let costColor: Color
    let onSelect: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                PluginAvatarView(
                    logoPath: plugin.logoImagePath,
                    provider: plugin.provider,
                    size: 28,
                    isSingleSkill: plugin.isSingleSkillPackage
                )
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(plugin.displayName)
                            .font(.callout.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let ver = plugin.version {
                            Text("v\(ver)")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(plugin.kindLabel)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(plugin.isSingleSkillPackage ? costColor : .secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background((plugin.isSingleSkillPackage ? costColor : Color.secondary).opacity(0.13), in: Capsule())
                    }

                    Text(plugin.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        if !plugin.skills.isEmpty {
                            Text("\(plugin.skills.count) Skill")
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(accentColor.opacity(0.12), in: Capsule())
                        }
                        if !plugin.mcpServers.isEmpty {
                            Text("\(plugin.mcpServers.count) MCP")
                                .foregroundStyle(costColor)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(costColor.opacity(0.13), in: Capsule())
                        }
                        if !plugin.ruleFiles.isEmpty {
                            Text("\(plugin.ruleFiles.count) Rule")
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.12), in: Capsule())
                        }
                        if plugin.skills.isEmpty && plugin.mcpServers.isEmpty {
                            Text(plugin.hasSidecars ? "UI 插件" : "扩展插件")
                                .foregroundStyle(.purple)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(Color.purple.opacity(0.12), in: Capsule())
                        }
                        Spacer()
                        if let stat = usageStat {
                            if stat.callCount > 0 {
                                Text("\(stat.callCount)次")
                                    .foregroundStyle(costColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(costColor.opacity(0.13), in: Capsule())
                            } else {
                                Text("闲置")
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        Text(TokenFormatter.fileSize(plugin.totalSizeBytes))
                            .foregroundStyle(.tertiary)
                    }
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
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

private struct MCPListRowView: View {
    let server: InstalledMCPServer
    var usageStat: ExtensionUsageStat? = nil
    let isSelected: Bool
    let accentColor: Color
    let costColor: Color
    let onSelect: () -> Void
    @State private var isHovered = false

    var body: some View {
        let transportColor = server.transport == .http ? costColor : accentColor
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: server.transport == .http ? "globe" : "terminal.fill")
                        .font(.caption)
                        .foregroundStyle(transportColor)
                        .frame(width: 14)
                    Text(server.name)
                        .font(.callout.monospaced().weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Text(server.transport.label)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(transportColor)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(transportColor.opacity(0.13), in: Capsule())
                }

                Text(server.endpoint)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 21)

                HStack(spacing: 6) {
                    Text(server.provider.shortName)
                    Text("·")
                    Text(server.pluginName.map { "插件 \($0)" } ?? (server.projectName.map { "项目 \($0)" } ?? "全局配置"))
                    Spacer()
                    if let stat = usageStat {
                        if stat.callCount > 0 {
                            HStack(spacing: 4) {
                                Text("\(stat.callCount) 次")
                                    .foregroundStyle(costColor)
                                if stat.errorCount > 0 {
                                    Text("· \(stat.errorCount)错")
                                        .foregroundStyle(.red)
                                }
                            }
                            .font(.caption2.weight(.semibold).monospacedDigit())
                        } else {
                            Text("闲置")
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if server.isStandaloneRemovable {
                        Text("可移除").foregroundStyle(.secondary)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.leading, 21)
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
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

private struct SkillListRowView: View {
    let skill: InstalledSkill
    let displayTitle: String
    let versionTag: String?
    let badgeLabel: String
    let badgeColor: Color
    let sizeOverride: Int64?
    var usageStat: ExtensionUsageStat? = nil
    let isSelected: Bool
    let accentColor: Color
    var costColor: Color = .green
    var indented: Bool = false
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    if let src = skill.provider.agentSource {
                        AgentLogoView(source: src, size: 14)
                    } else {
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 12))
                            .foregroundStyle(accentColor)
                            .frame(width: 14, height: 14)
                    }

                    Text(displayTitle)
                        .font(.callout.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let ver = versionTag {
                        Text("v\(ver)")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if skill.isSymlink {
                        Image(systemName: "link")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.orange)
                    }

                    Text(badgeLabel)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(badgeColor.opacity(0.13), in: Capsule())
                }

                Text(skill.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, 21)

                HStack(spacing: 8) {
                    Text(skill.provider.shortName)
                        .foregroundStyle(.tertiary)
                    Text("·")
                        .foregroundStyle(.quaternary)
                    Text("\(skill.fileCount) 文件")
                        .foregroundStyle(.tertiary)
                    Spacer()
                    if let stat = usageStat {
                        if stat.callCount > 0 {
                            Text("\(stat.callCount) 次")
                                .fontWeight(.semibold)
                                .foregroundStyle(costColor)
                        } else {
                            Text("闲置")
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Text(TokenFormatter.fileSize(sizeOverride ?? skill.totalSizeBytes))
                        .foregroundStyle(.tertiary)
                }
                .font(.caption2.monospacedDigit())
                .padding(.leading, 21)
            }
            .padding(.leading, indented ? 20 : 12)
            .padding(.trailing, 10)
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
