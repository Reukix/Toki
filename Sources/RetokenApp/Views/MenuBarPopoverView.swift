import AppKit
import RetokenCore
import SwiftUI

private enum PopoverTab: String, CaseIterable, Identifiable {
    case usage = "用量"
    case requests = "请求"
    case sessions = "会话"
    case github = "GitHub"
    var id: String { rawValue }
}

struct MenuBarPopoverView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    @State private var activeTab: PopoverTab = .usage

    private var today: AnalyticsSnapshot { appState.todaySnapshot }
    private var last7Days: AnalyticsSnapshot { appState.last7DaysSnapshot }
    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }
    private var ghGreen: Color { NativePalette.githubHeatmapColor(level: 3, scheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Crisp Header with clickable brand + uniform 3-button circular action cluster
            HStack(spacing: 8) {
                Button {
                    openMainWindow()
                } label: {
                    HStack(spacing: 7) {
                        TokiGlyph(size: 20)
                        Text("Toki")
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开 Toki 主窗口")

                if appState.useDemoData {
                    Text("演示")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .popoverGlassCapsule(tint: .orange.opacity(0.22))
                }
                if today.speedStats.isLiveActive {
                    HStack(spacing: 4) {
                        PulsingLiveDot(color: costColor, size: 5)
                        Text(
                            today.speedStats.liveOutputTokPerSec.map { TokenFormatter.speed($0) }
                                ?? TokenFormatter.ratePerMinute(today.speedStats.liveTokensPerMin)
                        )
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(costColor)
                    }
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 2.5)
                    .popoverGlassCapsule(tint: costColor.opacity(0.18))
                    .help("近 5 分钟实时速度 · \(TokenFormatter.ratePerMinute(today.speedStats.liveTokensPerMin))")
                }
                Spacer()
                popoverGlassCluster(spacing: 5) {
                    popoverIconButton(
                        systemName: "arrow.clockwise",
                        helpText: activeTab == .github ? "同步 GitHub" : "刷新本地日志与额度",
                        isSpinning: appState.isScanning || (activeTab == .github && appState.isSyncingGitHub)
                    ) {
                        Task {
                            if activeTab == .github {
                                await appState.refreshGitHub(force: true)
                                await appState.refreshLocalGit(force: true)
                            } else {
                                await appState.refresh()
                                await appState.refreshAccountQuotas(force: true)
                            }
                        }
                    }
                    popoverIconButton(
                        systemName: "terminal",
                        helpText: "快捷启动终端（右键可一键启动 agy / codex / 最近项目）"
                    ) {
                        SystemActions.openTerminalApp(preferredBundleId: appState.preferredTerminalBundleId)
                    }
                    .contextMenu {
                        Button {
                            SystemActions.openTerminalApp(preferredBundleId: appState.preferredTerminalBundleId)
                        } label: {
                            Label("打开终端（主目录）", systemImage: "terminal")
                        }

                        Divider()

                        Button {
                            SystemActions.launchCLICommandInTerminal("agy", preferredBundleId: appState.preferredTerminalBundleId)
                        } label: {
                            Label("启动 Antigravity (agy)", systemImage: "sparkles")
                        }

                        Button {
                            SystemActions.launchCLICommandInTerminal("codex", preferredBundleId: appState.preferredTerminalBundleId)
                        } label: {
                            Label("启动 Codex (codex)", systemImage: "chevron.left.forwardslash.chevron.right")
                        }

                        Button {
                            SystemActions.launchCLICommandInTerminal("claude", preferredBundleId: appState.preferredTerminalBundleId)
                        } label: {
                            Label("启动 Claude Code (claude)", systemImage: "bubble.left.and.text.bubble.right")
                        }

                        let recentDirs = appState.recentProjectDirectories
                        if !recentDirs.isEmpty {
                            Divider()
                            ForEach(recentDirs.prefix(4)) { proj in
                                Button {
                                    SystemActions.openInTerminal(proj.path, preferredBundleId: appState.preferredTerminalBundleId)
                                } label: {
                                    Label("在 \(proj.name) 打开终端", systemImage: "folder")
                                }
                            }
                        }
                    }

                    popoverIconButton(systemName: "gearshape", helpText: "打开设置") {
                        appState.selectedTab = .settings
                        openMainWindow()
                    }
                }
            }

            PopoverLiquidGlassTabs(selection: $activeTab)

            Group {
                switch activeTab {
                case .usage:
                    usageTabContent
                case .requests:
                    requestsTabContent
                case .sessions:
                    sessionsTabContent
                case .github:
                    githubTabContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider().opacity(colorScheme == .dark ? 0.28 : 0.45)

            HStack {
                HStack(spacing: 5) {
                    Circle()
                        .fill(appState.isScanning ? accentColor : costColor)
                        .frame(width: 6, height: 6)
                    if let scanned = appState.lastScannedAt {
                        Text("更新于 \(DateFormatting.timeOnly(scanned))")
                    } else {
                        Text("本地只读监控")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                Spacer()

                Button("打开主窗口") {
                    openMainWindow()
                }
                .buttonStyle(.link)
                .font(.caption)

                Text("·")
                    .foregroundStyle(.tertiary)

                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(width: 400, height: 676, alignment: .top)
        .task {
            if !appState.useDemoData {
                if Date().timeIntervalSince(appState.lastScannedAt ?? .distantPast) >= 5 {
                    await appState.refresh(silent: true)
                }
                await appState.refreshAccountQuotas(force: false)
                await appState.refreshGitHub(force: false)
            }
        }
    }

    @ViewBuilder
    private func popoverGlassCluster<Content: View>(spacing: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                HStack(spacing: spacing) {
                    content()
                }
            }
        } else {
            HStack(spacing: spacing) {
                content()
            }
        }
    }

    private func popoverIconButton(
        systemName: String,
        helpText: String,
        isSpinning: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if isSpinning {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.88))
                }
            }
            .frame(width: 26, height: 26)
            .popoverGlassCircle(interactive: true)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isSpinning)
        .help(helpText)
    }

    // MARK: - Tab 1: Today Usage
    private var usageTabContent: some View {
        let budget = appState.budgetEvaluation
        let speed = today.speedStats
        let primaryBudget: (title: String, item: BudgetProgressItem)? = {
            guard appState.budgetSettings.hasActiveLimit else { return nil }
            if budget.daily.isConfigured { return ("今日预算", budget.daily) }
            if budget.monthly.isConfigured { return ("本月预算", budget.monthly) }
            return nil
        }()

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                // 4-Cell Pure-Chinese KPI Strip + speed / budget footer
                PopoverSurfaceCard(
                    cornerRadius: 14,
                    padding: 0,
                    tint: primaryBudget.flatMap { $0.item.level == .normal ? nil : NativePalette.budgetColor(for: $0.item.level, scheme: colorScheme).opacity(0.08) },
                    highlightBorder: primaryBudget.flatMap { $0.item.level == .exceeded ? NativePalette.budgetColor(for: .exceeded, scheme: colorScheme).opacity(0.45) : nil }
                ) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            popoverKPI(
                                value: appState.pricing.formatCost(usd: today.totalCostUSD, compact: true),
                                label: "今日费用",
                                tint: primaryBudget.map { NativePalette.budgetColor(for: $0.item.level, scheme: colorScheme) } ?? costColor
                            )
                            Divider().opacity(0.45).padding(.vertical, 9)
                            popoverKPI(
                                value: TokenFormatter.compact(today.totalUsage.totalTokens),
                                label: "今日用量"
                            )
                            Divider().opacity(0.45).padding(.vertical, 9)
                            popoverKPI(
                                value: TokenFormatter.percent(today.totalUsage.cacheHitRate),
                                label: "缓存命中",
                                tint: accentColor
                            )
                            Divider().opacity(0.45).padding(.vertical, 9)
                            Button {
                                appState.jumpToRequests()
                                openMainWindow()
                            } label: {
                                popoverKPI(
                                    value: speed.averageOutputTokPerSec.map { String(format: "%.0f/s", $0) } ?? "\(today.turnCount)",
                                    label: speed.averageOutputTokPerSec != nil ? "输出速度" : "调用轮次"
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("点击在主窗口查看逐条请求记录")
                        }
                        .fixedSize(horizontal: false, vertical: true)

                        if speed.isLiveActive || speed.recentHourTokens > 0 || speed.peakOutputTokPerSec != nil {
                            Divider().opacity(0.35)
                            HStack(spacing: 6) {
                                Image(systemName: speed.isLiveActive ? "bolt.fill" : "gauge.with.dots.needle.67percent")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(speed.isLiveActive ? costColor : accentColor)
                                if speed.isLiveActive {
                                    Text("实时 \(TokenFormatter.ratePerMinute(speed.liveTokensPerMin))")
                                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(costColor)
                                } else if let avg = speed.averageOutputTokPerSec {
                                    Text("均速 \(TokenFormatter.speed(avg))")
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                if let peak = speed.peakOutputTokPerSec {
                                    Text("· 峰值 \(TokenFormatter.speed(peak))")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if speed.recentHourCostUSD > 0 {
                                    Text("近 1 小时 \(appState.pricing.formatCost(usd: speed.recentHourCostUSD, compact: true))")
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("\(today.turnCount) 轮")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                        }

                        if let primaryBudget {
                            let barColor = NativePalette.budgetColor(for: primaryBudget.item.level, scheme: colorScheme)
                            Divider().opacity(0.4)
                            HStack(spacing: 8) {
                                Text("\(primaryBudget.title) \(Int((primaryBudget.item.ratio * 100).rounded()))%")
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(barColor)
                                SleekCapsuleBar(progress: min(1.0, primaryBudget.item.ratio), tint: barColor, height: 4.5)
                                Text(
                                    primaryBudget.item.level == .exceeded
                                        ? "超 \(appState.pricing.formatCost(usd: primaryBudget.item.spentUSD - primaryBudget.item.limitUSD, compact: true))"
                                        : "余 \(appState.pricing.formatCost(usd: primaryBudget.item.remainingUSD, compact: true))"
                                )
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(primaryBudget.item.level == .exceeded ? barColor : .secondary)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6.5)
                        }
                    }
                }

                // Dedicated Clean Account Quota Card (shows ALL active windows cleanly without truncation)
                let activeQuotaSnapshots: [AccountQuotaSnapshot] = AgentSource.allCases
                    .compactMap { appState.activeAccountQuotas[$0] }
                    .filter { $0.dataSource.isAuthoritative && !$0.windows.isEmpty }
                    .sorted { $0.windows.count > $1.windows.count }

                if !activeQuotaSnapshots.isEmpty {
                    PopoverQuotaSummaryCard(
                        snapshots: activeQuotaSnapshots,
                        forecastsBySource: appState.cachedQuotaForecasts,
                        pricing: appState.pricing,
                        isSyncingQuotas: appState.isSyncingQuotas,
                        costColor: costColor,
                        colorScheme: colorScheme,
                        onRefreshQuotas: {
                            Task { await appState.refreshAccountQuotas(force: true) }
                        },
                        onOpenDashboard: {
                            appState.selectedTab = .usage
                            openMainWindow()
                        },
                        onSelectWindow: { src, winId in
                            appState.focusQuotaWindow(source: src, windowId: winId)
                            openMainWindow()
                        }
                    )
                }

                // Clean single-line per-agent today consumption rows (sorted by usage descending; unlogged & unused tools hidden)
                let rowsBySource = Dictionary(uniqueKeysWithValues: today.byAgent.map { ($0.source, $0) })
                let visibleSources: [AgentSource] = AgentSource.allCases
                    .filter { src in
                        if (rowsBySource[src]?.usage.totalTokens ?? 0) > 0 { return true }
                        if let q = appState.activeAccountQuotas[src] {
                            return q.dataSource.isAuthoritative || !(q.accountLabel ?? "").isEmpty
                        }
                        return false
                    }
                    .sorted { lhs, rhs in
                        let lTok = rowsBySource[lhs]?.usage.totalTokens ?? 0
                        let rTok = rowsBySource[rhs]?.usage.totalTokens ?? 0
                        if lTok != rTok { return lTok > rTok }
                        let lCost = rowsBySource[lhs]?.costUSD ?? 0
                        let rCost = rowsBySource[rhs]?.costUSD ?? 0
                        if abs(lCost - rCost) > 0.0001 { return lCost > rCost }
                        let l7d = appState.activeAccountQuotas[lhs]?.rolling7dTokens ?? 0
                        let r7d = appState.activeAccountQuotas[rhs]?.rolling7dTokens ?? 0
                        if l7d != r7d { return l7d > r7d }
                        return lhs.displayName < rhs.displayName
                    }

                if !visibleSources.isEmpty {
                    PopoverSurfaceCard(cornerRadius: 14, padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleSources.enumerated()), id: \.element.id) { idx, src in
                                let row = rowsBySource[src]
                                let tokens = row?.usage.totalTokens ?? 0
                                let share = min(1.0, max(0.0, row?.tokenShare ?? 0))

                                PopoverAgentRow(
                                    source: src,
                                    tokens: tokens,
                                    share: share,
                                    costUSD: row?.costUSD ?? 0,
                                    costText: appState.pricing.formatCost(usd: row?.costUSD ?? 0, compact: true),
                                    costColor: costColor,
                                    colorScheme: colorScheme
                                ) {
                                    appState.sourceFilter = src
                                    appState.selectedTab = .usage
                                    openMainWindow()
                                }

                                if idx < visibleSources.count - 1 {
                                    Divider().opacity(0.35)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }

                PopoverMini7DayChartCard(
                    days: last7Days.dailySeries,
                    total7DayCostText: appState.pricing.formatCost(usd: last7Days.totalCostUSD, compact: true),
                    pricing: appState.pricing,
                    accentColor: accentColor,
                    colorScheme: colorScheme
                )
            }
        }
    }

    private func popoverKPI(value: String, label: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Tab 2: Recent Requests (Live Magpie-Style Telemetry Feed)
    private var requestsTabContent: some View {
        let ledger = appState.requestsLedger
        let recent = Array(ledger.records.prefix(25))

        return VStack(alignment: .leading, spacing: 8) {
            PopoverSurfaceCard(cornerRadius: 14, padding: 10) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("\(TokenFormatter.compact(ledger.records.count)) 条请求")
                                .font(.caption.weight(.semibold).monospacedDigit())
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(appState.pricing.formatCost(usd: ledger.totalCostUSD))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(costColor)
                        }
                        HStack(spacing: 6) {
                            if let avgTTFT = ledger.averageTTFTSeconds {
                                Text("均首字 ≈\(String(format: "%.1f", avgTTFT))秒")
                            }
                            if let avgSpd = ledger.averageSpeedTokPerSec {
                                if ledger.averageTTFTSeconds != nil { Text("·").foregroundStyle(.tertiary) }
                                Text("均速 \(Int(avgSpd.rounded())) tok/s")
                            }
                            if ledger.averageTTFTSeconds == nil && ledger.averageSpeedTokPerSec == nil {
                                Text("缓存命中 \(TokenFormatter.percent(ledger.totalUsage.cacheHitRate))")
                            }
                        }
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("完整台账 →") {
                        appState.jumpToRequests()
                        openMainWindow()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(accentColor)
                }
            }

            PopoverSurfaceCard(cornerRadius: 14, padding: 0) {
                if recent.isEmpty {
                    VStack(spacing: 8) {
                        Text("当前时间范围内暂无请求记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("在主窗口查看全部") {
                            appState.jumpToRequests()
                            openMainWindow()
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(recent.enumerated()), id: \.element.id) { idx, rec in
                                PopoverRequestRow(
                                    record: rec,
                                    costText: appState.pricing.formatCost(usd: rec.costUSD, compact: true),
                                    costColor: costColor,
                                    accentColor: accentColor,
                                    colorScheme: colorScheme
                                ) {
                                    appState.jumpToSession(bySummaryId: rec.sessionSummaryId)
                                    openMainWindow()
                                }
                                if idx < recent.count - 1 {
                                    Divider().opacity(0.35)
                                }
                            }
                        }
                    }
                    .scrollIndicators(.automatic)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            appState.ensureRequestsLedgerLoaded()
        }
    }

    // MARK: - Tab 3: Recent Sessions
    private var sessionsTabContent: some View {
        let recent = Array(appState.activeSessions.filter { !$0.isSubagent }.prefix(15))
        let liveThreshold = Date().addingTimeInterval(-5 * 60)

        return PopoverSurfaceCard(cornerRadius: 14, padding: 0) {
            if recent.isEmpty {
                VStack(spacing: 8) {
                    Text("暂无本地会话记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("前往设置配置目录") {
                        appState.selectedTab = .settings
                        openMainWindow()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { idx, session in
                            PopoverSessionRow(
                                session: session,
                                costText: appState.pricing.formatCost(usd: appState.estimatedCostUSD(for: session), compact: true),
                                costColor: costColor,
                                isLiveActive: session.updatedAt >= liveThreshold
                            ) {
                                appState.jumpToSession(session)
                                openMainWindow()
                            }
                            .contextMenu {
                                Button {
                                    SystemActions.launchCLICommandInTerminal(
                                        SystemActions.resumeBaseCLICommand(for: session),
                                        directory: session.projectPath,
                                        preferredBundleId: appState.preferredTerminalBundleId
                                    )
                                } label: {
                                    Label("在终端续聊", systemImage: "terminal.fill")
                                }
                                Button {
                                    SystemActions.copyToPasteboard(SystemActions.resumeShellCommand(for: session))
                                } label: {
                                    Label("复制续聊命令", systemImage: "doc.on.doc")
                                }
                                Divider()
                                Button {
                                    appState.jumpToSession(session)
                                    openMainWindow()
                                } label: {
                                    Label("在主窗口查看", systemImage: "arrow.up.right.square")
                                }
                            }

                            if idx < recent.count - 1 {
                                Divider().opacity(0.4)
                            }
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Tab 3: GitHub Quick HUD
    private var githubTabContent: some View {
        let gh = appState.activeGitHubActivity
        let localGit = appState.activeLocalGitSummary

        return Group {
            if let gh {
                let todayCount = gh.contributionsCount(in: .today)
                let allPRs: [GitHubPRItem] = {
                    var seen = Set<String>()
                    return (gh.reviewRequestedPRs + gh.openPRs).filter { seen.insert($0.id).inserted }
                }()

                VStack(alignment: .leading, spacing: 8) {
                    PopoverSurfaceCard(cornerRadius: 14, padding: 11, tint: ghGreen.opacity(0.07)) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("@\(gh.username)")
                                        .font(.callout.monospaced().weight(.semibold))
                                    if gh.currentStreakDays > 0 {
                                        Label("\(gh.currentStreakDays)天", systemImage: "flame.fill")
                                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.orange.opacity(0.15), in: Capsule())
                                    }
                                    if !gh.organizations.isEmpty {
                                        Text("\(gh.organizations.count) 组织")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text("今日 \(todayCount) 贡献 · 年度 \(TokenFormatter.exact(gh.totalContributions)) · \(gh.openPRs.count) PR")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("看板") {
                                appState.selectedTab = .github
                                openMainWindow()
                            }
                            .glassButton()
                            .controlSize(.mini)
                        }
                    }

                    PopoverSurfaceCard(cornerRadius: 14, padding: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                if !allPRs.isEmpty {
                                    Text("合并请求 (\(allPRs.count))")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 12)
                                        .padding(.top, 9)
                                        .padding(.bottom, 5)

                                    ForEach(Array(allPRs.prefix(4).enumerated()), id: \.element.id) { idx, pr in
                                        PopoverPRRow(pr: pr, costColor: costColor)
                                        if idx < min(4, allPRs.count) - 1 {
                                            Divider().opacity(0.35)
                                        }
                                    }

                                    Divider().opacity(0.45)
                                }

                                let commits = !gh.recentCommits.isEmpty ? gh.recentCommits : localGit.recentCommits
                                Text(commits.isEmpty ? "活跃仓库" : "最近提交")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.top, 9)
                                    .padding(.bottom, 5)

                                if !commits.isEmpty {
                                    ForEach(Array(commits.prefix(6).enumerated()), id: \.element.id) { idx, commit in
                                        PopoverCommitRow(commit: commit)
                                        if idx < min(6, commits.count) - 1 {
                                            Divider().opacity(0.35)
                                        }
                                    }
                                } else if !gh.recentRepos.isEmpty {
                                    ForEach(Array(gh.recentRepos.prefix(6).enumerated()), id: \.element.id) { idx, repo in
                                        Button {
                                            SystemActions.openURL(repo.url)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: repo.isPrivate ? "lock.fill" : "book.closed.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(repo.isPrivate ? .orange : .secondary)
                                                Text(repo.nameWithOwner)
                                                    .font(.caption.weight(.medium))
                                                    .lineLimit(1)
                                                Spacer()
                                                if let pushed = repo.pushedAt {
                                                    Text(DateFormatting.relativeChinese(pushed))
                                                        .font(.caption2.monospacedDigit())
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        if idx < min(6, gh.recentRepos.count) - 1 {
                                            Divider().opacity(0.35)
                                        }
                                    }
                                } else {
                                    Text("暂无最近提交记录")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(16)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            } else {
                PopoverSurfaceCard(cornerRadius: 14, padding: 18) {
                    VStack(spacing: 12) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.title2)
                            .foregroundStyle(ghGreen)
                        Text("尚未连接 GitHub")
                            .font(.callout.weight(.semibold))
                        Text("连接后可在菜单栏直接查看今日贡献、连续打卡、进行中 PR 与 CI 状态。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("前往连接 GitHub") {
                            appState.selectedTab = .github
                            openMainWindow()
                        }
                        .glassButton(prominent: true)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func openMainWindow() {
        appState.registerMainWindowOpener { [openWindow] in
            openWindow(id: "main")
        }
        appState.reopenMainWindow()
    }
}

// MARK: - Native macOS 26+ Liquid Glass Primitives for Menu Bar Popover

private extension View {
    @ViewBuilder
    func popoverGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            let finalGlass = interactive ? base.interactive() : base
            self.glassEffect(finalGlass, in: .capsule)
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().fill(tint ?? .clear))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6))
        }
    }

    @ViewBuilder
    func popoverGlassCircle(interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: .circle)
        } else {
            self
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6))
        }
    }
}

/// Native macOS 26+ Liquid Glass morphing segmented tab bar for the Menu Bar Popover.
/// Note: Keep `GlassEffectContainer` strictly in `.background` behind the foreground `Text` labels;
/// placing `.glassEffect` inside a child `.background` within an outer `GlassEffectContainer` causes
/// CoreAnimation's `SDFLayer` (`CABackdropLayer`) to hoist above sibling `CGDrawingLayer` text and blur it.
private struct PopoverLiquidGlassTabs: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: PopoverTab
    @Namespace private var thumbNamespace
    @State private var hoveredTab: PopoverTab? = nil

    var body: some View {
        tabButtonsRow
            .background {
                activeThumbTrack
                    .allowsHitTesting(false)
            }
            .padding(3)
            .background {
                if #available(macOS 26.0, *) {
                    Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.065))
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay(
                Capsule().strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08),
                    lineWidth: 0.55
                )
            )
            .animation(.snappy(duration: 0.22), value: selection)
    }

    private var tabButtonsRow: some View {
        HStack(spacing: 2) {
            ForEach(PopoverTab.allCases) { tab in
                let isSelected = selection == tab
                let isHovered = hoveredTab == tab && !isSelected

                Button {
                    selection = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : (isHovered ? Color.primary.opacity(0.90) : Color.secondary))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if isHovered {
                                Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hoveredTab = tab } else if hoveredTab == tab { hoveredTab = nil }
                }
            }
        }
    }

    @ViewBuilder
    private var activeThumbTrack: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 2) {
                HStack(spacing: 2) {
                    ForEach(PopoverTab.allCases) { tab in
                        if selection == tab {
                            Capsule()
                                .fill(.clear)
                                .glassEffect(.regular, in: .capsule)
                                .glassEffectID("popoverActiveTab", in: thumbNamespace)
                        } else {
                            Color.clear
                        }
                    }
                }
            }
        } else {
            HStack(spacing: 2) {
                ForEach(PopoverTab.allCases) { tab in
                    if selection == tab {
                        Capsule()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.92))
                            .matchedGeometryEffect(id: "popoverActiveTabLegacy", in: thumbNamespace)
                    } else {
                        Color.clear
                    }
                }
            }
        }
    }
}

/// Native macOS 26+ Liquid Glass card surface (replaces opaque solid stickers inside the translucent popover).
private struct PopoverSurfaceCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 14
    var padding: CGFloat = 11
    var tint: Color? = nil
    var highlightBorder: Color? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            let glass: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            content()
                .padding(padding)
                .glassEffect(glass, in: shape)
                .overlay {
                    if let highlightBorder {
                        shape.strokeBorder(highlightBorder, lineWidth: 1.15)
                    }
                }
        } else {
            content()
                .padding(padding)
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    if let tint {
                        shape.fill(tint)
                    }
                }
                .overlay(
                    shape.strokeBorder(
                        highlightBorder ?? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.09),
                        lineWidth: highlightBorder != nil ? 1.15 : 0.65
                    )
                )
        }
    }
}

// MARK: - Isolated GPU Canvas Mini Chart (Flat-Bottom, Top-Rounded Gradient Bars)

private struct PopoverMini7DayChartCard: View {
    let days: [DailyUsagePoint]
    let total7DayCostText: String
    let pricing: PricingCatalog
    let accentColor: Color
    let colorScheme: ColorScheme

    @State private var hoveredIndex: Int? = nil

    private var selectedPoint: DailyUsagePoint? {
        guard let idx = hoveredIndex, idx >= 0, idx < days.count else { return nil }
        return days[idx]
    }

    private func topRoundedBarPath(rect: CGRect, radius: CGFloat) -> Path {
        let r = min(radius, rect.width / 2, rect.height)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }

    var body: some View {
        let peakTokens = max(1, days.map(\.usage.totalTokens).max() ?? 1)
        let cal = Calendar.current

        PopoverSurfaceCard(cornerRadius: 14, padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if let point = selectedPoint {
                        Text("\(DateFormatting.shortMonthDay(point.date)) · \(TokenFormatter.compact(point.usage.totalTokens)) · \(pricing.formatCost(usd: point.costUSD))")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                    } else {
                        Text("近 7 天趋势")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("7日 \(total7DayCostText)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 4) {
                    GeometryReader { geo in
                        let w = max(1, geo.size.width)
                        let count = max(1, days.count)
                        let slotW = w / CGFloat(count)
                        let barW = min(22, max(9, slotW * 0.46))

                        Canvas { ctx, size in
                            let topPad: CGFloat = 4
                            let drawH = max(1, size.height - topPad)
                            let gridColor = colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.06)

                            // Crisp 0% baseline + 50% dashed guide
                            var baseLine = Path()
                            baseLine.move(to: CGPoint(x: 0, y: size.height))
                            baseLine.addLine(to: CGPoint(x: size.width, y: size.height))
                            ctx.stroke(baseLine, with: .color(gridColor), style: StrokeStyle(lineWidth: 0.6))

                            var midLine = Path()
                            let midY = size.height - drawH * 0.5
                            midLine.move(to: CGPoint(x: 0, y: midY))
                            midLine.addLine(to: CGPoint(x: size.width, y: midY))
                            ctx.stroke(midLine, with: .color(gridColor), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))

                            for (i, day) in days.enumerated() {
                                let isToday = cal.isDateInToday(day.date)
                                let isHov = hoveredIndex == i
                                let cx = (CGFloat(i) + 0.5) * slotW
                                let barX = cx - barW / 2

                                if isHov {
                                    let band = CGRect(x: CGFloat(i) * slotW + 2, y: 0, width: max(4, slotW - 4), height: size.height)
                                    ctx.fill(
                                        Path(roundedRect: band, cornerRadius: 5),
                                        with: .color(accentColor.opacity(colorScheme == .dark ? 0.11 : 0.07))
                                    )
                                }

                                let tokens = day.usage.totalTokens
                                if tokens > 0 {
                                    let barH = max(5, drawH * CGFloat(Double(tokens) / Double(peakTokens)))
                                    let rect = CGRect(x: barX, y: size.height - barH, width: barW, height: barH)
                                    let fillAlpha: Double = (isToday || isHov) ? 1.0 : (hoveredIndex == nil ? 0.45 : 0.28)
                                    ctx.fill(
                                        topRoundedBarPath(rect: rect, radius: 4),
                                        with: .color(accentColor.opacity(fillAlpha))
                                    )
                                } else {
                                    let rect = CGRect(x: barX + barW * 0.2, y: size.height - 2.5, width: barW * 0.6, height: 2.5)
                                    ctx.fill(
                                        Path(roundedRect: rect, cornerRadius: 1.25),
                                        with: .color(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.08))
                                    )
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let loc):
                                let idx = max(0, min(days.count - 1, Int(loc.x / max(1, slotW))))
                                if hoveredIndex != idx { hoveredIndex = idx }
                            case .ended:
                                if hoveredIndex != nil { hoveredIndex = nil }
                            }
                        }
                    }
                    .frame(height: 44)

                    HStack(spacing: 0) {
                        ForEach(Array(days.enumerated()), id: \.element.id) { idx, day in
                            let isToday = cal.isDateInToday(day.date)
                            Text(DateFormatting.shortMonthDay(day.date))
                                .font(.system(size: 9, weight: (isToday || hoveredIndex == idx) ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle((isToday || hoveredIndex == idx) ? .primary : .secondary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }
}

private struct PopoverQuotaSummaryCard: View {
    let snapshots: [AccountQuotaSnapshot]
    let forecastsBySource: [AgentSource: [String: QuotaWindowForecast]]
    let pricing: PricingCatalog
    let isSyncingQuotas: Bool
    let costColor: Color
    let colorScheme: ColorScheme
    let onRefreshQuotas: () -> Void
    let onOpenDashboard: () -> Void
    let onSelectWindow: (AgentSource, String) -> Void

    private var muted: Color { .secondary }

    private func compactWindowTitle(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "Claude / GPT", with: "Claude")
            .replacingOccurrences(of: " 小时", with: "h")
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            cardBody(now: context.date)
        }
    }

    private func cardBody(now: Date) -> some View {
        let goldColor = NativePalette.paceColor(for: .elevated, scheme: colorScheme)

        return PopoverSurfaceCard(cornerRadius: 14, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("账号剩余额度")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(muted)
                    Button(action: onRefreshQuotas) {
                        if isSyncingQuotas {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(muted)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncingQuotas)
                    .help("立即刷新账号额度")
                    Spacer()
                    Button("详情与预测 →", action: onOpenDashboard)
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(NativePalette.accent(for: colorScheme))
                }

                ForEach(Array(snapshots.enumerated()), id: \.element.id) { idx, snap in
                    let forecasts = forecastsBySource[snap.source] ?? [:]
                    let resetCount = snap.credits?.effectiveResetCount(at: now) ?? 0
                    let soonestCard = snap.credits?.soonestExpiringResetCredit(at: now)
                    let cardExpiringSoon = soonestCard?.isExpiringSoon(within: 48 * 3600, at: now) ?? false

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            AgentLogoView(source: snap.source, size: 13)
                            VStack(alignment: .leading, spacing: 0.5) {
                                HStack(spacing: 5) {
                                    Text(snap.source.displayName)
                                        .font(.caption.weight(.semibold))
                                    if let tier = snap.planTier {
                                        Text(tier)
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(muted)
                                    }
                                }
                                if let acct = snap.accountLabel, !acct.isEmpty {
                                    Text(acct)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(muted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            Spacer(minLength: 4)
                            if let bal = snap.credits?.balanceText {
                                let cleanBal = bal.replacingOccurrences(of: " Credits", with: " 积分")
                                Text(cleanBal)
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(costColor)
                            } else {
                                Text(snap.badgeText)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(muted)
                            }
                        }

                        if snap.windows.count >= 3 {
                            let list = Array(snap.windows.prefix(4))
                            VStack(spacing: 5.5) {
                                HStack(spacing: 6) {
                                    popoverQuotaTile(source: snap.source, win: list[0], forecast: forecasts[list[0].id], now: now)
                                    if list.count > 1 {
                                        popoverQuotaTile(source: snap.source, win: list[1], forecast: forecasts[list[1].id], now: now)
                                    }
                                }
                                if list.count > 2 {
                                    HStack(spacing: 6) {
                                        popoverQuotaTile(source: snap.source, win: list[2], forecast: forecasts[list[2].id], now: now)
                                        if list.count > 3 {
                                            popoverQuotaTile(source: snap.source, win: list[3], forecast: forecasts[list[3].id], now: now)
                                        }
                                    }
                                }
                            }
                        } else {
                            VStack(spacing: 5.5) {
                                ForEach(snap.windows) { win in
                                    popoverQuotaTile(source: snap.source, win: win, forecast: forecasts[win.id], now: now, wide: true)
                                }
                            }
                        }

                        if resetCount > 0 {
                            Button(action: onOpenDashboard) {
                                HStack(spacing: 5) {
                                    Image(systemName: "ticket.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(cardExpiringSoon ? goldColor : NativePalette.accent(for: colorScheme))
                                    Text("重置卡 \(resetCount) 张")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(cardExpiringSoon ? goldColor : .primary)
                                    if let exp = soonestCard?.expiresAt {
                                        let eta = TokenFormatter.shortDuration(seconds: max(60, exp.timeIntervalSince(now)))
                                        Text("· \(eta) 后过期")
                                            .font(.system(size: 9.5).monospacedDigit())
                                            .foregroundStyle(cardExpiringSoon ? goldColor : muted)
                                    }
                                    Spacer()
                                    Text("去使用 →")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(NativePalette.accent(for: colorScheme))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    cardExpiringSoon
                                        ? goldColor.opacity(colorScheme == .dark ? 0.09 : 0.07)
                                        : NativePalette.innerTileFill(for: colorScheme),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            cardExpiringSoon ? goldColor.opacity(0.35) : NativePalette.innerTileBorder(for: colorScheme),
                                            lineWidth: 0.5
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if idx < snapshots.count - 1 {
                        Divider().opacity(0.3)
                    }
                }
            }
        }
    }

    private func popoverQuotaTile(
        source: AgentSource,
        win: QuotaWindow,
        forecast: QuotaWindowForecast?,
        now: Date,
        wide: Bool = false
    ) -> some View {
        let expired = win.isExpired(at: now)
        let rem = win.effectiveRemainingPercent(at: now)
        let remInt = Int(rem.rounded())
        let pace: QuotaPaceStatus = expired ? .untouched : (forecast?.paceStatus ?? .comfortable)
        let tint: Color = {
            if expired {
                return NativePalette.quotaColor(for: .normal, scheme: colorScheme)
            }
            return pace >= .elevated
                ? NativePalette.paceColor(for: pace, scheme: colorScheme)
                : NativePalette.quotaColor(for: win.severity(at: now), scheme: colorScheme)
        }()

        let subText: (text: String, tint: Color) = {
            if expired {
                return ("已重置 · 待刷新", tint)
            }
            if (pace == .atRisk || pace == .exhausted),
               let dep = forecast?.estimatedDepletionDate {
                let sec = max(0, dep.timeIntervalSince(now))
                if sec <= 60 {
                    return ("即将耗尽", tint)
                }
                return ("预计 \(TokenFormatter.shortDuration(seconds: sec)) 耗尽", tint)
            }
            if let reset = win.resetsAt {
                return (TokenFormatter.resetCountdown(until: reset, now: now) ?? "待激活", muted)
            }
            return (pace == .untouched ? "满额待命" : (win.detail ?? "待激活"), muted)
        }()

        let tooltipText: String = {
            var parts: [String] = ["\(source.displayName) · \(win.label)：剩余 \(remInt)%"]
            if let u = forecast?.cycleUsage, !u.isEmpty {
                parts.append("本周期已用 \(pricing.formatCost(usd: u.costUSD, compact: true)) (\(TokenFormatter.compact(u.totalTokens)))")
            }
            if let cap = forecast?.capacityEstimate, cap.estimatedTotalCostUSD > 0 {
                parts.append("预计满额 ≈\(pricing.formatCost(usd: cap.estimatedTotalCostUSD, compact: true))")
                parts.append("预计还可用 ≈\(pricing.formatCost(usd: cap.estimatedRemainingCostUSD, compact: true))")
            }
            return parts.joined(separator: " · ") + "（点击在主窗口查看详情）"
        }()

        return PopoverQuotaTileButton(
            title: wide ? win.label : compactWindowTitle(win.label),
            percentText: expired ? "100%" : "\(remInt)%",
            subText: subText.text,
            subTint: subText.tint,
            remainingFraction: rem / 100.0,
            projectedFraction: expired ? nil : forecast?.projectedRemainingAtReset.map { $0 / 100.0 },
            expectedFraction: expired ? nil : forecast?.expectedRemainingPercent.map { $0 / 100.0 },
            tint: tint,
            wide: wide,
            colorScheme: colorScheme
        ) {
            onSelectWindow(source, win.id)
        }
        .help(tooltipText)
    }
}

private struct PopoverQuotaTileButton: View {
    let title: String
    let percentText: String
    let subText: String
    let subTint: Color
    let remainingFraction: Double
    let projectedFraction: Double?
    let expectedFraction: Double?
    let tint: Color
    let wide: Bool
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if wide {
                        Text("· \(subText)")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(subTint)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Text(percentText)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(tint)
                }

                CPAPaceProgressBar(
                    remainingFraction: remainingFraction,
                    projectedFraction: projectedFraction,
                    expectedFraction: expectedFraction,
                    tint: tint,
                    height: 4.5
                )

                if !wide {
                    Text(subText)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(subTint)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isHovered
                    ? Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.075)
                    : Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.042),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isHovered
                            ? tint.opacity(0.50)
                            : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.075),
                        lineWidth: isHovered ? 0.8 : 0.5
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct PopoverRequestRow: View {
    let record: RequestLogRecord
    let costText: String
    let costColor: Color
    let accentColor: Color
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let dayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    private var timestampLabel: String {
        Calendar.current.isDateInToday(record.timestamp)
            ? Self.timeFormatter.string(from: record.timestamp)
            : Self.dayTimeFormatter.string(from: record.timestamp)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    ModelBrandIconView(model: record.rawModel, size: 12.5)
                    Text(record.displayModel)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let effort = record.reasoningEffort {
                        Text(effort)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 0.5)
                            .background(NativePalette.innerTileFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 3.5))
                    }
                    Spacer(minLength: 4)
                    AgentLogoView(source: record.source, size: 11)
                    Text(timestampLabel)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text("\(TokenFormatter.compact(record.usage.totalInputTokens))→\(TokenFormatter.compact(record.usage.outputTokens))")
                        .foregroundStyle(.secondary)
                    if record.usage.cacheReadTokens > 0 {
                        Text("缓存 \(TokenFormatter.percent(record.usage.cacheHitRate))")
                            .foregroundStyle(.secondary)
                    }
                    if let dur = record.durationSeconds {
                        Text(dur >= 10 ? "≈\(Int(dur.rounded()))秒" : String(format: "≈%.1f秒", dur))
                            .foregroundStyle(dur >= 30 ? Color.red.opacity(0.85) : (dur >= 10 ? NativePalette.paceColor(for: .elevated, scheme: colorScheme) : costColor))
                    }
                    if let spd = record.outputTokensPerSecond {
                        Text("\(Int(spd.rounded()))/s")
                            .foregroundStyle(accentColor)
                    }
                    Spacer(minLength: 4)
                    Text(costText)
                        .fontWeight(.semibold)
                        .foregroundStyle(costColor)
                }
                .font(.system(size: 10).monospacedDigit())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isHovered ? Color.primary.opacity(0.055) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("点击打开对应会话 · \(record.projectName)")
    }
}

private struct PopoverAgentRow: View {
    let source: AgentSource
    let tokens: Int
    let share: Double
    let costUSD: Double
    let costText: String
    let costColor: Color
    let colorScheme: ColorScheme
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        let hasActiveVisual = tokens > 0

        Button(action: onTap) {
            HStack(spacing: 9) {
                AgentLogoView(source: source, size: 16)
                Text(source.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(hasActiveVisual ? .primary : .secondary)
                    .frame(width: 82, alignment: .leading)

                SleekCapsuleBar(progress: tokens > 0 ? share : 0, tint: source.accentColor, height: 4.5)

                Text(TokenFormatter.compact(tokens))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)

                Text(costText)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(costUSD > 0 ? costColor : .secondary)
                    .frame(width: 52, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isHovered ? Color.primary.opacity(0.055) : .clear)
            .opacity(hasActiveVisual || isHovered ? 1.0 : 0.82)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("点击在主窗口筛选查看 \(source.displayName) 用量")
    }
}

private struct PopoverSessionRow: View {
    let session: SessionSummary
    let costText: String
    let costColor: Color
    let isLiveActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack(alignment: .bottomTrailing) {
                    AgentLogoView(source: session.source, size: 17)
                    if isLiveActive {
                        Circle()
                            .fill(costColor)
                            .frame(width: 6, height: 6)
                            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                            .offset(x: 2, y: 2)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text(session.projectName)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        ModelBrandIconView(model: session.primaryModel, size: 10.5)
                        Text(session.primaryModel)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .font(.caption2)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(costText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(costColor)
                    Text("\(TokenFormatter.compact(session.totalUsage.totalTokens)) · \(DateFormatting.relativeChinese(session.updatedAt))")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(isLiveActive ? costColor : .secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .background(isHovered ? Color.primary.opacity(0.055) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct PopoverPRRow: View {
    let pr: GitHubPRItem
    let costColor: Color
    @State private var isHovered = false

    private var ciColor: Color {
        switch pr.ciState {
        case .success: return costColor
        case .failure: return .red
        case .pending: return .orange
        case .unknown: return .secondary
        }
    }

    var body: some View {
        Button {
            SystemActions.openURL(pr.url)
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(ciColor)
                    .frame(width: 6.5, height: 6.5)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(pr.title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text("\(pr.repoNameWithOwner) #\(pr.number)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if pr.category == .reviewRequested {
                            Text("待评审")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Spacer(minLength: 4)
                Text(DateFormatting.relativeChinese(pr.updatedAt))
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7.5)
            .background(isHovered ? Color.primary.opacity(0.055) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct PopoverCommitRow: View {
    let commit: GitHubCommitItem
    @State private var isHovered = false

    var body: some View {
        Button {
            if !commit.url.isEmpty {
                SystemActions.openURL(commit.url)
            } else if let root = commit.localRepoRoot {
                SystemActions.revealInFinder(root)
            }
        } label: {
            HStack(spacing: 8) {
                Text(commit.shortSha)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(commit.message)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Text(commit.repoNameWithOwner)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(DateFormatting.relativeChinese(commit.committedAt))
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7.5)
            .background(isHovered ? Color.primary.opacity(0.055) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
