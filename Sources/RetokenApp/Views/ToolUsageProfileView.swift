import RetokenCore
import SwiftUI

private enum ToolLeaderboardSort: String, CaseIterable, Identifiable {
    case calls = "调用最多"
    case errors = "报错最多"
    case errorRate = "报错率"
    var id: String { rawValue }
}

private enum DormantAuditTab: String, CaseIterable, Identifiable {
    case skills = "闲置 Skills"
    case mcp = "闲置 MCP"
    case plugins = "闲置插件"
    var id: String { rawValue }
}

/// Full-width Tool Call & Extension Usage Profile dashboard embedded inside the "工具" tab.
struct ToolUsageProfileView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    let onSelectSkill: (InstalledSkill) -> Void
    let onSelectMCP: (InstalledMCPServer) -> Void
    let onSelectPlugin: (InstalledPlugin) -> Void

    @State private var selectedCategory: ToolCategory? = nil
    @State private var sortMode: ToolLeaderboardSort = .calls
    @State private var dormantTab: DormantAuditTab = .skills
    @State private var showAllTools: Bool = false

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }
    private var warningColor: Color { NativePalette.quotaColor(for: .warning, scheme: colorScheme) }
    private var criticalColor: Color { NativePalette.quotaColor(for: .critical, scheme: colorScheme) }
    private var profile: ToolUsageProfileSnapshot { appState.toolUsageProfile }

    private var displayedTools: [ToolCallRankingRow] {
        var rows = profile.topTools
        if let cat = selectedCategory {
            rows = rows.filter { $0.category == cat }
        }
        switch sortMode {
        case .calls:
            rows.sort { lhs, rhs in
                if lhs.totalCalls != rhs.totalCalls { return lhs.totalCalls > rhs.totalCalls }
                return lhs.displayName < rhs.displayName
            }
        case .errors:
            rows = rows.filter { $0.errorCount > 0 }
            rows.sort { lhs, rhs in
                if lhs.errorCount != rhs.errorCount { return lhs.errorCount > rhs.errorCount }
                return lhs.errorRate > rhs.errorRate
            }
        case .errorRate:
            rows = rows.filter { $0.errorCount > 0 }
            rows.sort { lhs, rhs in
                if lhs.errorRate != rhs.errorRate { return lhs.errorRate > rhs.errorRate }
                return lhs.errorCount > rhs.errorCount
            }
        }
        return showAllTools ? rows : Array(rows.prefix(15))
    }

    var body: some View {
        @Bindable var state = appState

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Control Bar: Horizon + Source Filter
                HStack(spacing: 10) {
                    LiquidSegmentedControl(
                        items: ToolUsageHorizon.allCases,
                        selection: $state.toolUsageHorizon,
                        compact: true,
                        title: \.label
                    )

                    Spacer()

                    HStack(spacing: 5) {
                        sourceChip(nil, title: "全部工具")
                        ForEach(AgentSource.allCases) { src in
                            sourceChip(src, title: src.shortName)
                        }
                    }
                }

                // 4-Cell KPI Summary Strip
                kpiSummaryStrip

                // Category Composition Bar
                if !profile.categoryBreakdown.isEmpty {
                    categoryCompositionCard
                }

                if profile.totalCalls == 0 && profile.skillAudits.isEmpty && profile.mcpAudits.isEmpty {
                    ContentSurfaceCard(cornerRadius: 16, padding: 36) {
                        ContentUnavailableView(
                            "当前时间范围暂无工具调用记录",
                            systemImage: "wrench.and.screwdriver",
                            description: Text("切换「全部历史」或在设置中开启演示数据，即可查看工具调用分布、报错率与扩展使用画像。")
                        )
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    // Main 2-Column Split: Tool Leaderboard + Extension Audit
                    HStack(alignment: .top, spacing: 14) {
                        toolLeaderboardCard
                            .frame(maxWidth: .infinity, alignment: .topLeading)

                        VStack(alignment: .leading, spacing: 14) {
                            activeExtensionsCard
                            dormantExtensionsCard
                            if !profile.errorProneTools.isEmpty {
                                errorHotspotCard
                            }
                        }
                        .frame(width: 400, alignment: .topLeading)
                    }
                }
            }
            .frame(maxWidth: 1180, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - Controls

    private func sourceChip(_ source: AgentSource?, title: String) -> some View {
        let isSelected = appState.toolUsageSourceFilter == source
        let tint: Color? = isSelected ? (source?.accentColor ?? accentColor).opacity(0.20) : nil
        return Button {
            appState.toolUsageSourceFilter = source
        } label: {
            HStack(spacing: 4) {
                if let source {
                    AgentLogoView(source: source, size: 11.5)
                }
                Text(title)
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .liquidGlassCapsule(tint: tint, interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 4-Cell KPI Strip

    private var kpiSummaryStrip: some View {
        let errColor: Color = profile.errorRate >= 0.12
            ? criticalColor
            : (profile.errorRate >= 0.05 ? warningColor : costColor)

        return ContentSurfaceCard(cornerRadius: 14, padding: 0) {
            HStack(spacing: 0) {
                kpiCell(
                    label: "总工具调用",
                    value: TokenFormatter.compact(profile.totalCalls),
                    subtitle: "\(profile.uniqueToolCount) 种工具 · \(profile.activeSessionCount) 场会话",
                    tint: accentColor
                )
                Divider().opacity(0.45).padding(.vertical, 12)
                kpiCell(
                    label: "工具报错率",
                    value: String(format: "%.1f%%", profile.errorRate * 100.0),
                    subtitle: profile.totalErrors > 0 ? "共 \(profile.totalErrors) 次工具返回错误" : "无工具失败记录",
                    tint: errColor
                )
                Divider().opacity(0.45).padding(.vertical, 12)
                kpiCell(
                    label: "Skills 活跃率",
                    value: "\(profile.activeSkillCount) / \(profile.skillAudits.count)",
                    subtitle: profile.unusedSkillCount > 0 ? "闲置 \(profile.unusedSkillCount) 个可检查清理" : "已安装 Skills 均有调用",
                    tint: profile.activeSkillCount > 0 ? costColor : .secondary
                )
                Divider().opacity(0.45).padding(.vertical, 12)
                kpiCell(
                    label: "MCP 服务活跃率",
                    value: "\(profile.activeMCPCount) / \(profile.mcpAudits.count)",
                    subtitle: profile.unusedMCPCount > 0 ? "闲置 \(profile.unusedMCPCount) 个未曾调用" : "已配置 MCP 均有调用",
                    tint: profile.activeMCPCount > 0 ? costColor : .secondary
                )
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func kpiCell(label: String, value: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Category Composition Card

    private var categoryCompositionCard: some View {
        ContentSurfaceCard(cornerRadius: 14, padding: 15) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Label("工具调用类型分布", systemImage: "chart.bar.doc.horizontal")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if let selectedCategory {
                        Button {
                            self.selectedCategory = nil
                        } label: {
                            HStack(spacing: 4) {
                                Text("筛选：\(selectedCategory.label)")
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(categoryColor(selectedCategory))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(categoryColor(selectedCategory).opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("点击任意分类筛选下方工具排行")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                // Segmented Horizontal Bar
                GeometryReader { geo in
                    let totalW = max(1, geo.size.width)
                    let cats = profile.categoryBreakdown
                    HStack(spacing: 2) {
                        ForEach(cats) { item in
                            let isDimmed = selectedCategory != nil && selectedCategory != item.category
                            let w = max(6, totalW * CGFloat(item.share) - 2)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(categoryColor(item.category).opacity(isDimmed ? 0.25 : 0.88))
                                .frame(width: w, height: 11)
                                .onTapGesture {
                                    selectedCategory = (selectedCategory == item.category) ? nil : item.category
                                }
                                .help("\(item.category.label)：\(item.callCount) 次（\(String(format: "%.1f%%", item.share * 100))）")
                        }
                    }
                }
                .frame(height: 11)

                // Interactive Legend Pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(profile.categoryBreakdown) { item in
                            let isSel = selectedCategory == item.category
                            let tint = categoryColor(item.category)
                            Button {
                                selectedCategory = isSel ? nil : item.category
                            } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(tint).frame(width: 6.5, height: 6.5)
                                    Text(item.category.label)
                                        .font(.caption2.weight(isSel ? .semibold : .medium))
                                        .foregroundStyle(isSel ? .primary : .secondary)
                                    Text(TokenFormatter.compact(item.callCount))
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.primary)
                                    Text(String(format: "%.0f%%", item.share * 100))
                                        .font(.system(size: 9.5).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                    if item.errorCount > 0 {
                                        Text("\(item.errorCount)错")
                                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(criticalColor)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSel ? tint.opacity(0.16) : NativePalette.innerTileFill(for: colorScheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(isSel ? tint.opacity(0.45) : NativePalette.innerTileBorder(for: colorScheme), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Left Column: Tool Leaderboard

    private var toolLeaderboardCard: some View {
        let rows = displayedTools
        let maxCalls = max(1, rows.map(\.totalCalls).max() ?? 1)
        let totalMatchingCount: Int = {
            var base = profile.topTools
            if let cat = selectedCategory { base = base.filter { $0.category == cat } }
            if sortMode != .calls { base = base.filter { $0.errorCount > 0 } }
            return base.count
        }()

        return ContentSurfaceCard(cornerRadius: 14, padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label("工具调用排行", systemImage: "list.number")
                        .font(.callout.weight(.semibold))
                    Text("\(totalMatchingCount) 项")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Spacer()
                    LiquidSegmentedControl(
                        items: ToolLeaderboardSort.allCases,
                        selection: $sortMode,
                        compact: true,
                        title: \.rawValue
                    )
                }

                if rows.isEmpty {
                    Text(sortMode == .calls ? "暂无匹配的工具调用记录。" : "太棒了，当前筛选下没有工具报错记录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                            toolRankingRowView(rank: idx + 1, row: row, maxCalls: maxCalls)
                        }
                    }

                    if totalMatchingCount > 15 {
                        Button {
                            showAllTools.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Text(showAllTools ? "收起至 Top 15" : "展开全部 \(totalMatchingCount) 个工具")
                                Image(systemName: showAllTools ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(accentColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func toolRankingRowView(rank: Int, row: ToolCallRankingRow, maxCalls: Int) -> some View {
        let tint = categoryColor(row.category)
        let ratio = CGFloat(row.totalCalls) / CGFloat(max(1, maxCalls))
        let hasError = row.errorCount > 0

        return HStack(spacing: 10) {
            Text("\(rank)")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 20, alignment: .trailing)

            Image(systemName: row.category.symbolName)
                .font(.system(size: 11.5))
                .foregroundStyle(tint)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(row.displayName)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(row.category.shortLabel)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(tint.opacity(0.13), in: Capsule())

                    ForEach(row.sources) { src in
                        AgentLogoView(source: src, size: 11)
                    }

                    Spacer(minLength: 4)

                    if hasError {
                        Text("\(row.errorCount) 错 · \(String(format: "%.0f%%", row.errorRate * 100))")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(row.errorRate >= 0.15 ? criticalColor : warningColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background((row.errorRate >= 0.15 ? criticalColor : warningColor).opacity(0.13), in: Capsule())
                    }

                    Text("\(TokenFormatter.compact(row.totalCalls)) 次")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .frame(minWidth: 46, alignment: .trailing)
                }

                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.06))
                            Capsule()
                                .fill(tint.opacity(0.75))
                                .frame(width: max(4, geo.size.width * ratio))
                        }
                    }
                    .frame(height: 4.5)

                    Text("\(row.sessionCount) 会话")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(minWidth: 46, alignment: .trailing)

                    if let latestId = row.recentSessionIds.first {
                        Button {
                            appState.jumpToSession(bySummaryId: latestId)
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("跳转到最近调用该工具的会话")
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(NativePalette.innerTileFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Right Column: Active & Dormant Extensions

    private var activeExtensionsCard: some View {
        let activeSkills = profile.skillAudits.filter { $0.usage.callCount > 0 }.prefix(6)
        let activeMCPs = profile.mcpAudits.filter { $0.usage.callCount > 0 }.prefix(6)

        return ContentSurfaceCard(cornerRadius: 14, padding: 15) {
            VStack(alignment: .leading, spacing: 11) {
                Label("活跃 Skills 与 MCP", systemImage: "flame.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)

                if activeSkills.isEmpty && activeMCPs.isEmpty && profile.unmatchedInvokedSkills.isEmpty {
                    Text("当前时间范围内尚未记录到已安装 Skill 或 MCP 的调用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                } else {
                    if !activeSkills.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("高频 Skills")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(Array(activeSkills)) { item in
                                Button {
                                    onSelectSkill(item.skill)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "sparkles.rectangle.stack")
                                            .font(.caption2)
                                            .foregroundStyle(accentColor)
                                        Text(item.skill.name)
                                            .font(.caption.monospaced().weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(item.usage.sessionCount) 会话 · \(item.usage.callCount) 次")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(costColor)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(NativePalette.innerTileFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !activeMCPs.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("高频 MCP 服务")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(Array(activeMCPs)) { item in
                                Button {
                                    onSelectMCP(item.server)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "cable.connector")
                                            .font(.caption2)
                                            .foregroundStyle(costColor)
                                        Text(item.server.name)
                                            .font(.caption.monospaced().weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        if item.usage.errorCount > 0 {
                                            Text("\(item.usage.errorCount)错")
                                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(criticalColor)
                                        }
                                        Text("\(item.usage.callCount) 次")
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(costColor)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(NativePalette.innerTileFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !profile.unmatchedInvokedSkills.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("历史曾调用（未在当前目录找到）")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                            ForEach(profile.unmatchedInvokedSkills.prefix(4), id: \.name) { item in
                                HStack(spacing: 6) {
                                    Text(item.name)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(item.stat.callCount) 次")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
            }
        }
    }

    private var dormantExtensionsCard: some View {
        let unusedSkills = profile.skillAudits.filter { $0.usage.callCount == 0 }
        let unusedMCPs = profile.mcpAudits.filter { $0.usage.callCount == 0 }
        let unusedPlugins = profile.pluginAudits.filter { $0.usage.callCount == 0 }

        return ContentSurfaceCard(cornerRadius: 14, padding: 15) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Label("闲置扩展体检（0 调用）", systemImage: "moon.zzz")
                        .font(.callout.weight(.semibold))
                    Spacer()
                }

                LiquidSegmentedControl(
                    items: DormantAuditTab.allCases,
                    selection: $dormantTab,
                    compact: true,
                    title: \.rawValue,
                    badge: { tab in
                        switch tab {
                        case .skills: return "\(unusedSkills.count)"
                        case .mcp: return "\(unusedMCPs.count)"
                        case .plugins: return "\(unusedPlugins.count)"
                        }
                    }
                )

                switch dormantTab {
                case .skills:
                    if unusedSkills.isEmpty {
                        dormantEmptyNote("所有已安装 Skills 在统计区间内均有实际调用。")
                    } else {
                        VStack(spacing: 5) {
                            ForEach(unusedSkills.prefix(8)) { item in
                                dormantRow(
                                    title: item.skill.name,
                                    subtitle: "\(item.skill.provider.shortName) · \(TokenFormatter.fileSize(item.skill.totalSizeBytes))",
                                    actionLabel: "查看"
                                ) {
                                    onSelectSkill(item.skill)
                                }
                            }
                            if unusedSkills.count > 8 {
                                Text("还有 \(unusedSkills.count - 8) 个闲置 Skills，可在「Skills」标签开启「仅看闲置」逐一清理。")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 2)
                            }
                        }
                    }
                case .mcp:
                    if unusedMCPs.isEmpty {
                        dormantEmptyNote("所有已配置 MCP 服务均被使用过。")
                    } else {
                        VStack(spacing: 5) {
                            ForEach(unusedMCPs.prefix(8)) { item in
                                dormantRow(
                                    title: item.server.name,
                                    subtitle: "\(item.server.provider.shortName) · \(item.server.transport.label)",
                                    actionLabel: "检查"
                                ) {
                                    onSelectMCP(item.server)
                                }
                            }
                        }
                    }
                case .plugins:
                    if unusedPlugins.isEmpty {
                        dormantEmptyNote("所有已安装插件均在活跃使用中。")
                    } else {
                        VStack(spacing: 5) {
                            ForEach(unusedPlugins.prefix(8)) { item in
                                dormantRow(
                                    title: item.plugin.displayName,
                                    subtitle: "\(item.plugin.kindLabel) · \(TokenFormatter.fileSize(item.plugin.totalSizeBytes))",
                                    actionLabel: "查看"
                                ) {
                                    onSelectPlugin(item.plugin)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func dormantEmptyNote(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(costColor)
                .font(.caption)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }

    private func dormantRow(title: String, subtitle: String, actionLabel: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.caption.monospaced().weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer()
            Button(actionLabel, action: action)
                .glassButton()
                .controlSize(.mini)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(NativePalette.innerTileFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var errorHotspotCard: some View {
        ContentSurfaceCard(cornerRadius: 14, padding: 15) {
            VStack(alignment: .leading, spacing: 9) {
                Label("高报错工具 / 命令预警", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(criticalColor)

                ForEach(profile.errorProneTools.prefix(5)) { row in
                    HStack(spacing: 8) {
                        Text(row.displayName)
                            .font(.caption.monospaced().weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(row.errorCount)/\(row.totalCalls) (\(String(format: "%.0f%%", row.errorRate * 100)))")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(criticalColor)
                        if let latestId = row.recentSessionIds.first {
                            Button {
                                appState.jumpToSession(bySummaryId: latestId)
                            } label: {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("查看关联会话")
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(criticalColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func categoryColor(_ cat: ToolCategory) -> Color {
        switch cat {
        case .fileRead: return accentColor
        case .fileEdit: return costColor
        case .shell: return Color.orange
        case .mcp: return Color.purple
        case .web: return Color.cyan
        case .agent: return Color.pink
        case .other: return Color.secondary
        }
    }
}
