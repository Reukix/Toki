import RetokenCore
import SwiftUI

private enum UsageChartMode: String, CaseIterable, Identifiable {
    case ioSplit = "输入/输出"
    case byAgent = "按工具"
    case cost = "费用"
    var id: String { rawValue }
}

struct UsageDashboardView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var copiedSummaryToast: Bool = false
    @State private var pendingBridgeInstallSource: AgentSource? = nil
    @State private var expandInactiveQuotas: Bool = false
    @State private var pendingResetCreditConfirm: PendingResetCardConfirm? = nil

    private struct PendingResetCardConfirm: Identifiable {
        let id = UUID()
        let credit: QuotaResetCreditItem?
        let availableCount: Int
        let currentRemainingSummary: String?
    }

    private var snapshot: AnalyticsSnapshot { appState.dashboardSnapshot }
    private var allAgentsSnapshot: AnalyticsSnapshot { appState.rangeAllAgentsSnapshot }

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerControls

                if appState.useDemoData {
                    demoBanner
                } else if appState.liveSessions.isEmpty && !appState.isScanning {
                    emptyBanner
                }

                agentSummaryCards
                heroTelemetryCard
                if appState.budgetSettings.hasActiveLimit {
                    budgetProgressStrip
                }
                accountQuotaSection
                UsageTrendChartCard(
                    snapshot: snapshot,
                    timeRange: appState.timeRange,
                    customRange: appState.activeCustomDateRange,
                    pricing: appState.pricing,
                    accentColor: accentColor,
                    costColor: costColor,
                    colorScheme: colorScheme
                )
                bottomRankingsRow
            }
            .frame(maxWidth: 1080)
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .alert(
            pendingBridgeInstallSource.map { "接入 \($0.displayName) 官方 StatusLine 实时额度？" } ?? "接入实时额度？",
            isPresented: Binding(
                get: { pendingBridgeInstallSource != nil },
                set: { if !$0 { pendingBridgeInstallSource = nil } }
            ),
            presenting: pendingBridgeInstallSource
        ) { source in
            Button("取消", role: .cancel) { pendingBridgeInstallSource = nil }
            Button("确认接入") {
                let target = source
                pendingBridgeInstallSource = nil
                Task { await appState.installStatusLineBridge(for: target) }
            }
        } message: { source in
            let settingsPath = source == .claudeCode ? "~/.claude/settings.json" : "~/.gemini/antigravity-cli/settings.json"
            Text("Toki 会在 ~/Library/Application Support/Toki/hooks/ 创建只读转发脚本，并在 \(settingsPath) 配置官方 statusLine 以本地保存实时剩余额度（0600 权限，不弹钥匙串密码框）。若你已有自定义 statusLine 命令，将自动串联保留，并可随时在「设置」中一键卸载还原。")
        }
        .alert(
            "使用 Codex 重置卡？",
            isPresented: Binding(
                get: { pendingResetCreditConfirm != nil },
                set: { if !$0 { pendingResetCreditConfirm = nil } }
            ),
            presenting: pendingResetCreditConfirm
        ) { info in
            Button("取消", role: .cancel) { pendingResetCreditConfirm = nil }
            Button("确认使用") {
                let targetCredit = info.credit
                pendingResetCreditConfirm = nil
                Task { await appState.consumeCodexResetCredit(targetCredit) }
            }
        } message: { info in
            let cardTitle = info.credit?.displayTitle ?? "月度全额重置卡"
            let expiryLine: String = {
                guard let exp = info.credit?.expiresAt else { return "" }
                let eta = TokenFormatter.shortDuration(seconds: max(60, exp.timeIntervalSinceNow))
                return "\n到期时间：\(DateFormatting.compactForecastTime(exp))（约 \(eta) 后过期）"
            }()
            let currentLine = info.currentRemainingSummary.map { "\n当前状态：\($0)" } ?? ""
            Text("即将通过官方 codex app-server 兑换「\(cardTitle)」（当前剩余 \(info.availableCount) 张）。\(expiryLine)\(currentLine)\n\n说明：若当前限额窗口仍较充足，官方会返回暂无需重置并保留重置卡不消耗。")
        }
    }

    // MARK: - Top Control Row
    private var headerControls: some View {
        HStack(spacing: 10) {
            LiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    TimeRangeSelectorBar(
                        timeRange: Binding(
                            get: { appState.timeRange },
                            set: { appState.timeRange = $0 }
                        ),
                        customDateRange: appState.customDateRange,
                        active7DayCycle: appState.activePrimary7DayCycleRange(),
                        onApplyCustomRange: { appState.applyCustomDateRange($0) }
                    )

                    if let activeSource = appState.sourceFilter {
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                appState.sourceFilter = nil
                            }
                        } label: {
                            HStack(spacing: 5) {
                                AgentLogoView(source: activeSource, size: 13)
                                Text(activeSource.displayName)
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .liquidGlassCapsule(tint: activeSource.accentColor.opacity(0.18), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .help("清除工具筛选")
                    }
                }
            }

            Spacer()

            LiquidGlassGroup(spacing: 8) {
                HStack(spacing: 10) {
                    if snapshot.cacheSavingsUSD > 0.01 {
                        Label("缓存已省 \(appState.pricing.formatCost(usd: snapshot.cacheSavingsUSD))", systemImage: "leaf.fill")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(costColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .liquidGlassCapsule(tint: costColor.opacity(0.16))
                    }

                    HStack(alignment: .center, spacing: 7) {
                        Text("≈\(appState.pricing.formatCost(usd: snapshot.totalCostUSD))")
                            .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                        if let delta = snapshot.costDeltaRatio,
                           let prevLabel = appState.timeRange.previousPeriodLabel(customRange: appState.activeCustomDateRange) {
                            let isDown = delta <= 0
                            let pct = Int(min(999, abs(delta) * 100).rounded())
                            let deltaColor = isDown ? costColor : Color.orange
                            Text("\(isDown ? "↓" : "↑")\(pct)% \(prevLabel)")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(deltaColor)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(deltaColor.opacity(0.14), in: Capsule())
                        } else {
                            Text("估算费用")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule()
                    .help(
                        snapshot.previousPeriodCostUSD >= 0.01
                            ? "上期估算费用：\(appState.pricing.formatCost(usd: snapshot.previousPeriodCostUSD))"
                            : "当前所选时间范围内的估算 API 等效费用"
                    )

                    Menu {
                        Button {
                            let summary = snapshot.exportSummaryText(
                                pricing: appState.pricing,
                                timeRange: appState.timeRange,
                                customRange: appState.activeCustomDateRange
                            )
                            SystemActions.copyToPasteboard(summary)
                            copiedSummaryToast = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.8))
                                copiedSummaryToast = false
                            }
                        } label: {
                            Label("复制用量摘要", systemImage: "doc.on.doc")
                        }

                        Button {
                            let custom = appState.activeCustomDateRange
                            let csv = snapshot.exportCSV(
                                pricing: appState.pricing,
                                timeRange: appState.timeRange,
                                customRange: custom
                            )
                            let fileTag: String = {
                                if let custom {
                                    return "custom-\(custom.fileStamp())"
                                }
                                let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
                                return "\(appState.timeRange.rawValue)-\(stamp)"
                            }()
                            SystemActions.saveTextFile(
                                defaultName: "toki-\(fileTag).csv",
                                content: csv
                            )
                        } label: {
                            Label("导出 CSV 账单…", systemImage: "tablecells")
                        }
                    } label: {
                        Label(copiedSummaryToast ? "已复制" : "导出", systemImage: copiedSummaryToast ? "checkmark" : "square.and.arrow.up")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(copiedSummaryToast ? costColor : .secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule(interactive: true)
                    .fixedSize()
                    .help("导出当前时间范围的账单摘要或 CSV")
                }
            }
        }
    }

    // MARK: - Banners
    private var demoBanner: some View {
        LiquidGlassCard(cornerRadius: 14, padding: 12, tint: .orange.opacity(0.14)) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.orange)
                Text("当前正在使用演示数据预览图表与会话回放。")
                    .font(.callout)
                Spacer()
                Button("切回本地真实日志") {
                    appState.useDemoData = false
                }
                .glassButton(prominent: true)
                .controlSize(.small)
            }
        }
    }

    private var emptyBanner: some View {
        LiquidGlassCard(cornerRadius: 16, padding: 16) {
            HStack(spacing: 14) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text("尚未在默认目录发现本地会话日志")
                        .font(.headline)
                    Text("默认以只读方式扫描 ~/.claude/projects、~/.codex/sessions 与 ~/.gemini/antigravity/brain。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("配置数据源") {
                    appState.selectedTab = .settings
                }
                .glassButton()
                Button("加载演示数据") {
                    appState.useDemoData = true
                }
                .glassButton(prominent: true)
            }
        }
    }

    // MARK: - Interactive Liquid Glass Agent Cards (Sorted by Usage, Hiding Unlogged & Unused Tools)
    private var agentSummaryCards: some View {
        let rowsBySource = Dictionary(uniqueKeysWithValues: allAgentsSnapshot.byAgent.map { ($0.source, $0) })
        let quotas = appState.activeAccountQuotas
        let visibleSources: [AgentSource] = {
            let filtered = AgentSource.allCases.filter { src in
                if appState.sourceFilter == src { return true }
                if (rowsBySource[src]?.usage.totalTokens ?? 0) > 0 { return true }
                if let q = quotas[src] {
                    return q.dataSource.isAuthoritative || !(q.accountLabel ?? "").isEmpty
                }
                return false
            }
            let base = filtered.isEmpty ? AgentSource.allCases : filtered
            return base.sorted { lhs, rhs in
                let lTok = rowsBySource[lhs]?.usage.totalTokens ?? 0
                let rTok = rowsBySource[rhs]?.usage.totalTokens ?? 0
                if lTok != rTok { return lTok > rTok }
                let lCost = rowsBySource[lhs]?.costUSD ?? 0
                let rCost = rowsBySource[rhs]?.costUSD ?? 0
                if abs(lCost - rCost) > 0.0001 { return lCost > rCost }
                let l7d = quotas[lhs]?.rolling7dTokens ?? 0
                let r7d = quotas[rhs]?.rolling7dTokens ?? 0
                if l7d != r7d { return l7d > r7d }
                return lhs.displayName < rhs.displayName
            }
        }()

        return LiquidGlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                ForEach(visibleSources) { src in
                    let row = rowsBySource[src]
                    let isSelected = appState.sourceFilter == src
                    let isDimmed = appState.sourceFilter != nil && !isSelected

                    AgentSummaryCardView(
                        source: src,
                        row: row,
                        costText: appState.pricing.formatCost(usd: row?.costUSD ?? 0),
                        isSelected: isSelected,
                        isDimmed: isDimmed
                    ) {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            appState.toggleSourceFilter(src)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Streamlined Pure-Chinese Hero KPI Card (Magpie Minimalist Style)
    private var heroTelemetryCard: some View {
        let u = snapshot.totalUsage
        let speed = snapshot.speedStats
        let dailyAvgUSD = snapshot.averageDailyCostUSD
        let muted = NativePalette.mutedCaption(for: colorScheme)

        let fourthCell: (icon: String, iconColor: Color, value: String, label: String, caption: String, tint: Color) = {
            if speed.isLiveActive {
                let liveVal = speed.liveOutputTokPerSec.map { TokenFormatter.speed($0) }
                    ?? TokenFormatter.ratePerMinute(speed.liveTokensPerMin)
                let cap = speed.averageOutputTokPerSec.map { "均速 \(TokenFormatter.speed($0)) · 近 5 分钟活跃" }
                    ?? "近 5 分钟 \(speed.liveTurnCount) 轮活跃"
                return ("bolt.fill", costColor, liveVal, "实时输出速度", cap, costColor)
            }
            if let avg = speed.averageOutputTokPerSec {
                var capParts: [String] = []
                if let peak = speed.peakOutputTokPerSec {
                    capParts.append("峰值 \(TokenFormatter.speed(peak))")
                }
                if dailyAvgUSD > 0.01 {
                    capParts.append("日均 \(appState.pricing.formatCost(usd: dailyAvgUSD, compact: true))")
                }
                return ("speedometer", accentColor, TokenFormatter.speed(avg), "平均输出速度", capParts.isEmpty ? "\(TokenFormatter.exact(speed.measuredTurnCount)) 轮实测" : capParts.joined(separator: " · "), accentColor)
            }
            if u.reasoningTokens > 0 {
                return ("brain.head.profile", NativePalette.paceColor(for: .elevated, scheme: colorScheme), TokenFormatter.compact(u.reasoningTokens), "深度思考", "计入总输出内", .primary)
            }
            let dailyVal = dailyAvgUSD > 0.01 ? "\(appState.pricing.formatCost(usd: dailyAvgUSD, compact: true))/天" : "—"
            return ("calendar.badge.clock", costColor, dailyVal, "活跃日均费用", "按活跃天数统计", .primary)
        }()

        return ContentSurfaceCard(cornerRadius: 16, padding: 0) {
            HStack(spacing: 0) {
                kpiCell(
                    icon: "circle.hexagongrid.fill",
                    iconColor: accentColor,
                    value: TokenFormatter.compact(u.totalTokens),
                    label: "总用量",
                    caption: "输入 \(TokenFormatter.compact(u.totalInputTokens)) · 输出 \(TokenFormatter.compact(u.outputTokens))",
                    captionTint: muted
                )
                Divider().opacity(0.45).padding(.vertical, 14)
                kpiCell(
                    icon: "bolt.shield.fill",
                    iconColor: costColor,
                    value: TokenFormatter.compact(u.cacheReadTokens),
                    label: "缓存读取",
                    caption: "命中率 \(TokenFormatter.percent(u.cacheHitRate))\(u.cacheWriteTokens > 0 ? " · 写入 \(TokenFormatter.compact(u.cacheWriteTokens))" : "")",
                    captionTint: u.cacheHitRate >= 0.5 ? costColor : muted
                )
                Divider().opacity(0.45).padding(.vertical, 14)
                Button {
                    appState.jumpToRequests(agent: appState.sourceFilter)
                } label: {
                    kpiCell(
                        icon: "bubble.left.and.bubble.right.fill",
                        iconColor: Color(hex: 0x38BDF8),
                        value: TokenFormatter.exact(snapshot.turnCount),
                        label: "调用轮次",
                        caption: "\(snapshot.sessionCount) 个会话 · \(snapshot.activeDays) 活跃天",
                        captionTint: muted
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击查看逐条请求明细")
                Divider().opacity(0.45).padding(.vertical, 14)
                kpiCell(
                    icon: fourthCell.icon,
                    iconColor: fourthCell.iconColor,
                    value: fourthCell.value,
                    label: fourthCell.label,
                    caption: fourthCell.caption,
                    valueTint: fourthCell.tint,
                    captionTint: muted
                )
            }
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func kpiCell(
        icon: String,
        iconColor: Color,
        value: String,
        label: String,
        caption: String,
        valueTint: Color = .primary,
        captionTint: Color = .secondary
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(iconColor)
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NativePalette.mutedCaption(for: colorScheme))
            }
            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(valueTint)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(caption)
                .font(.caption.monospacedDigit())
                .foregroundStyle(captionTint)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Daily & Monthly Budget Progress Strip
    private var budgetProgressStrip: some View {
        let eval = appState.budgetEvaluation

        return LiquidGlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                if eval.daily.isConfigured {
                    budgetProgressCard(title: "今日预算", item: eval.daily)
                }
                if eval.monthly.isConfigured {
                    budgetProgressCard(title: "本月预算", item: eval.monthly)
                }
            }
        }
    }

    private func budgetProgressCard(title: String, item: BudgetProgressItem) -> some View {
        let barColor = NativePalette.budgetColor(for: item.level, scheme: colorScheme)
        let pctText = String(format: "%.0f%%", item.ratio * 100)
        let statusText: String = {
            if item.level == .exceeded {
                return "超出 \(appState.pricing.formatCost(usd: item.spentUSD - item.limitUSD))"
            }
            return "剩余 \(appState.pricing.formatCost(usd: item.remainingUSD))"
        }()

        return LiquidGlassCard(
            cornerRadius: 14,
            padding: 14,
            tint: item.level == .normal ? nil : barColor.opacity(0.10),
            highlightBorder: item.level == .exceeded ? barColor.opacity(0.45) : nil
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: item.level == .exceeded ? "exclamationmark.triangle.fill" : "gauge.with.dots.needle.67percent")
                        .font(.caption)
                        .foregroundStyle(barColor)
                    Text(title)
                        .font(.caption.weight(.semibold))
                    Text(pctText)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(barColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(barColor.opacity(0.15), in: Capsule())

                    Spacer()

                    Text("\(appState.pricing.formatCost(usd: item.spentUSD)) / \(appState.pricing.formatCost(usd: item.limitUSD))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)

                    Text("· \(statusText)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(item.level == .exceeded ? barColor : .secondary)
                }

                SleekCapsuleBar(progress: min(1.0, item.ratio), tint: barColor, height: 6)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Account Quota & CPA Forecast Section (Magpie Bento Style)
    private func quotaSelectionKey(source: AgentSource, windowId: String) -> String {
        "\(source.rawValue)::\(windowId)"
    }

    private func resolveFocusedForecastTarget(
        quotas: [AgentSource: AccountQuotaSnapshot],
        forecastsBySource: [AgentSource: [String: QuotaWindowForecast]],
        pool: PoolRecoverySummary,
        now: Date
    ) -> (source: AgentSource, snapshot: AccountQuotaSnapshot, window: QuotaWindow, forecast: QuotaWindowForecast)? {
        if let key = appState.focusedQuotaKey {
            for src in AgentSource.allCases {
                guard let snap = quotas[src], snap.dataSource.isAuthoritative else { continue }
                if let win = snap.windows.first(where: { quotaSelectionKey(source: src, windowId: $0.id) == key }) {
                    let fc = forecastsBySource[src]?[win.id] ?? QuotaForecastEngine.forecast(
                        for: win,
                        history: snap.historySamples,
                        matchedWindowTokens: snap.matchedWindowTokens[win.id] ?? 0,
                        cycleUsage: snap.matchedWindowUsages[win.id],
                        historicalCycles: QuotaForecastEngine.buildHistoricalCycles(
                            for: src,
                            window: win,
                            archivedCycles: snap.archivedCycles[win.id] ?? [],
                            historySamples: snap.historySamples,
                            orderedSourceSessions: nil,
                            pricing: nil,
                            now: now
                        ),
                        now: now
                    )
                    return (src, snap, win, fc)
                }
            }
        }
        let preferred: (AgentSource, QuotaWindow)? = {
            if let s = pool.earliestDepletionSource, let w = pool.earliestDepletionWindow { return (s, w) }
            if let s = pool.tightestSource, let w = pool.tightestWindow { return (s, w) }
            return nil
        }()
        if let (src, win) = preferred, let snap = quotas[src] {
            let fc = forecastsBySource[src]?[win.id] ?? QuotaForecastEngine.forecast(
                for: win,
                history: snap.historySamples,
                matchedWindowTokens: snap.matchedWindowTokens[win.id] ?? 0,
                cycleUsage: snap.matchedWindowUsages[win.id],
                historicalCycles: QuotaForecastEngine.buildHistoricalCycles(
                    for: src,
                    window: win,
                    archivedCycles: snap.archivedCycles[win.id] ?? [],
                    historySamples: snap.historySamples,
                    orderedSourceSessions: nil,
                    pricing: nil,
                    now: now
                ),
                now: now
            )
            return (src, snap, win, fc)
        }
        return nil
    }

    @ViewBuilder
    private var accountQuotaSection: some View {
        if appState.selectedTab == .usage {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                accountQuotaSectionBody(now: context.date)
            }
        } else {
            accountQuotaSectionBody(now: Date())
        }
    }

    private func accountQuotaSectionBody(now: Date) -> some View {
        let quotas = appState.activeAccountQuotas
        let forecastsBySource = appState.cachedQuotaForecasts
        let pool = appState.quotaPoolSummary
        let muted = NativePalette.mutedCaption(for: colorScheme)

        // Show richer multi-window provider first for balanced left-to-right visual anchor
        let activeSources = AgentSource.allCases
            .filter { src in
                guard let snap = quotas[src] else { return false }
                return snap.dataSource.isAuthoritative && !snap.windows.isEmpty
            }
            .sorted { lhs, rhs in
                let lCount = quotas[lhs]?.windows.count ?? 0
                let rCount = quotas[rhs]?.windows.count ?? 0
                if lCount != rCount { return lCount > rCount }
                return (quotas[lhs]?.rolling7dTokens ?? 0) > (quotas[rhs]?.rolling7dTokens ?? 0)
            }
        let inactiveSources = AgentSource.allCases.filter { !activeSources.contains($0) }
        let displayedSources: [AgentSource] = (activeSources.isEmpty || expandInactiveQuotas)
            ? (activeSources + inactiveSources)
            : activeSources

        let focusedTarget = resolveFocusedForecastTarget(
            quotas: quotas,
            forecastsBySource: forecastsBySource,
            pool: pool,
            now: now
        )
        let effectiveFocusedKey = focusedTarget.map { quotaSelectionKey(source: $0.source, windowId: $0.window.id) }

        return VStack(alignment: .leading, spacing: 11) {
            // Magpie-clean unboxed section header (calm typography, zero badge soup)
            HStack(alignment: .center, spacing: 10) {
                Text("账号剩余额度")
                    .font(.headline)

                if pool.connectedCount > 0 {
                    HStack(spacing: 8) {
                        if let recWin = pool.nextRecoveryWindow, let recAt = pool.nextRecoveryAt {
                            HStack(spacing: 4) {
                                Image(systemName: "clock.arrow.2.circlepath")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(costColor)
                                Text("下次重置 \(recWin.label) · \(TokenFormatter.shortDuration(seconds: recAt.timeIntervalSince(now))) 后")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(muted)
                            }
                        }

                        if let depWin = pool.earliestDepletionWindow, let depAt = pool.earliestDepletionAt {
                            let riskColor = NativePalette.paceColor(for: .atRisk, scheme: colorScheme)
                            Text("·")
                                .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("\(depWin.label) 预计 \(TokenFormatter.shortDuration(seconds: depAt.timeIntervalSince(now))) 后耗尽")
                                    .font(.caption.weight(.medium).monospacedDigit())
                            }
                            .foregroundStyle(riskColor)
                        }
                    }
                    .lineLimit(1)
                } else {
                    Text("官方 CLI 实时检测")
                        .font(.caption)
                        .foregroundStyle(muted)
                }

                Spacer(minLength: 8)

                if pool.connectedCount > 0 {
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            appState.showQuotaForecastCharts.toggle()
                        }
                    } label: {
                        Label(appState.showQuotaForecastCharts ? "收起预测" : "周期与总额", systemImage: "chart.xyaxis.line")
                            .font(.caption)
                            .foregroundStyle(appState.showQuotaForecastCharts ? accentColor : .secondary)
                    }
                    .glassButton()
                    .controlSize(.small)
                    .help("展开或收起底部周期用量、总可用额度预测与历史周期对比面板")
                }

                Button {
                    Task { await appState.refreshAccountQuotas(force: true) }
                } label: {
                    if appState.isSyncingQuotas {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text("刷新中")
                                .font(.caption)
                        }
                    } else {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .font(.caption)
                    }
                }
                .glassButton()
                .controlSize(.small)
                .disabled(appState.isSyncingQuotas)
                .help("并发刷新各工具的官方剩余额度（快速工具会优先更新）")
            }
            .padding(.horizontal, 2)

            if let err = appState.quotaActionError, !err.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                    Spacer()
                    Button("关闭") { appState.clearQuotaBanner() }
                        .buttonStyle(.plain)
                        .font(.caption2)
                        .foregroundStyle(muted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if let notice = appState.quotaActionNotice, !notice.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(costColor)
                    Text(notice)
                        .font(.caption)
                    Spacer()
                    Button("关闭") { appState.clearQuotaBanner() }
                        .buttonStyle(.plain)
                        .font(.caption2)
                        .foregroundStyle(muted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(costColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // Magpie-style independent sibling provider cards (symmetric bento grid, zero empty void)
            HStack(alignment: .top, spacing: 14) {
                ForEach(displayedSources) { src in
                    let snap = quotas[src] ?? AccountQuotaSnapshot(
                        source: src,
                        dataSource: .unavailable,
                        supportsStatusLineBridge: src != .codex
                    )
                    MagpieQuotaProviderCard(
                        snapshot: snap,
                        forecasts: forecastsBySource[src] ?? [:],
                        pricing: appState.pricing,
                        accentColor: accentColor,
                        costColor: costColor,
                        colorScheme: colorScheme,
                        now: now,
                        focusedQuotaKey: appState.showQuotaForecastCharts ? effectiveFocusedKey : nil,
                        isSyncing: appState.isSyncingQuota(for: src),
                        isConsumingResetCredit: src == .codex && appState.isConsumingResetCredit,
                        onSelectWindow: { winId in
                            withAnimation(.snappy(duration: 0.18)) {
                                appState.focusedQuotaKey = quotaSelectionKey(source: src, windowId: winId)
                                if !appState.showQuotaForecastCharts {
                                    appState.showQuotaForecastCharts = true
                                }
                            }
                        },
                        onRefresh: {
                            Task { await appState.refreshAccountQuotas(force: true, targetSource: src) }
                        },
                        onInstallBridge: {
                            pendingBridgeInstallSource = src
                        },
                        onRedeemResetCredit: { credit in
                            let remSummary = snap.windows.first.map {
                                "\($0.label)剩余 \(Int($0.effectiveRemainingPercent(at: now).rounded()))%"
                            }
                            pendingResetCreditConfirm = PendingResetCardConfirm(
                                credit: credit,
                                availableCount: snap.credits?.effectiveResetCount(at: now) ?? 1,
                                currentRemainingSummary: remSummary
                            )
                        }
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            // Unified Wide CPA Forecast & Cycle Capacity Panel (click any quota tile above to inspect!)
            if appState.showQuotaForecastCharts, let target = focusedTarget {
                CPAUnifiedForecastCard(
                    source: target.source,
                    snapshot: target.snapshot,
                    window: target.window,
                    forecast: target.forecast,
                    pricing: appState.pricing,
                    colorScheme: colorScheme,
                    costColor: costColor,
                    now: now
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Quiet unboxed strip for unsubscribed tools (e.g. Claude Code without membership)
            if !activeSources.isEmpty && !inactiveSources.isEmpty {
                HStack(spacing: 8) {
                    Text("未接入订阅")
                        .font(.caption2)
                        .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))

                    ForEach(inactiveSources) { src in
                        let snap = quotas[src]
                        HStack(spacing: 5) {
                            AgentLogoView(source: src, size: 12)
                            Text(src.displayName)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(muted)
                            if let tok7 = snap?.rolling7dTokens, tok7 > 0 {
                                Text("近 7 天 \(TokenFormatter.compact(tok7))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))
                            } else {
                                Text("未登录")
                                    .font(.caption2)
                                    .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))
                            }
                        }
                    }

                    Spacer()

                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            expandInactiveQuotas.toggle()
                        }
                    } label: {
                        Label(
                            expandInactiveQuotas ? "收起未接入" : "展开配置",
                            systemImage: expandInactiveQuotas ? "chevron.up" : "chevron.down"
                        )
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(muted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
            }
        }
    }

    // MARK: - Bottom 2-Column Rankings
    private var bottomRankingsRow: some View {
        HStack(alignment: .top, spacing: 14) {
            ContentSurfaceCard(cornerRadius: 16, padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("模型分布")
                            .font(.headline)
                        Spacer()
                        Text("点击看请求")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.quaternary)
                        Button("定价") {
                            appState.selectedTab = .models
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }

                    if snapshot.byModel.isEmpty {
                        Text("暂无模型记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 110)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(snapshot.byModel.prefix(6)) { row in
                                ModelSummaryRow(
                                    row: row,
                                    costText: appState.pricing.formatCost(usd: row.costUSD),
                                    accentColor: accentColor,
                                    costColor: costColor,
                                    onTapRequests: { appState.jumpToModelRequests(row.model) },
                                    onOpenPricing: { appState.selectedTab = .models },
                                    onJumpSessions: { appState.jumpToModelSessions(row.model) }
                                )
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            ContentSurfaceCard(cornerRadius: 16, padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("项目分布")
                            .font(.headline)
                        Spacer()
                        Text("点击跳转会话")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    if snapshot.byProject.isEmpty {
                        Text("暂无项目记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 110)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(snapshot.byProject.prefix(6)) { project in
                                let gitInfo = appState.activeLocalGitSummary.project(
                                    matchingProjectPath: project.projectPath,
                                    projectName: project.projectName
                                )
                                let gitRange = gitInfo?.totals(in: appState.timeRange, customRange: appState.activeCustomDateRange)
                                ProjectSummaryRow(
                                    project: project,
                                    gitCommits: gitRange?.commits ?? 0,
                                    gitAdditions: gitRange?.additions ?? 0,
                                    gitDeletions: gitRange?.deletions ?? 0,
                                    githubURL: gitInfo?.remoteGitHubURL,
                                    costText: appState.pricing.formatCost(usd: project.costUSD),
                                    accentColor: accentColor,
                                    costColor: costColor
                                ) {
                                    appState.jumpToProjectSessions(project.projectName)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Isolated GPU Canvas Chart Card (Locked 120Hz Scrolling & Hover Scrub)

private struct UsageTrendChartCard: View {
    let snapshot: AnalyticsSnapshot
    let timeRange: UsageTimeRange
    let customRange: CustomDateRange?
    let pricing: PricingCatalog
    let accentColor: Color
    let costColor: Color
    let colorScheme: ColorScheme

    @State private var chartMode: UsageChartMode = .ioSplit
    @State private var hoveredIndex: Int? = nil

    private var isHourlyChart: Bool { !snapshot.hourlySeries.isEmpty }
    private var chartSeries: [DailyUsagePoint] { isHourlyChart ? snapshot.hourlySeries : snapshot.dailySeries }

    private var chartTitle: String {
        if timeRange == .custom, let customRange {
            return isHourlyChart ? "\(customRange.shortLabel()) 分时趋势" : "每日趋势（\(customRange.shortLabel())）"
        }
        return isHourlyChart ? "今日分时趋势" : "每日趋势"
    }

    private var selectedDailyPoint: DailyUsagePoint? {
        guard let idx = hoveredIndex, idx >= 0, idx < chartSeries.count else { return nil }
        return chartSeries[idx]
    }

    private func formatBucketDate(_ date: Date) -> String {
        isHourlyChart ? DateFormatting.hourOnly(date) : DateFormatting.shortMonthDay(date)
    }

    var body: some View {
        let points = chartSeries
        let peakTokens = points.map(\.usage.totalTokens).max() ?? 0
        let peakCostUSD = points.map(\.costUSD).max() ?? 0

        ContentSurfaceCard(cornerRadius: 16, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text(chartTitle)
                        .font(.headline)

                    LiquidSegmentedControl(
                        items: UsageChartMode.allCases,
                        selection: $chartMode,
                        compact: true,
                        title: \.rawValue
                    )

                    if let selected = selectedDailyPoint {
                        Text("\(formatBucketDate(selected.date)) · \(TokenFormatter.compact(selected.usage.totalTokens)) Tokens · \(pricing.formatCost(usd: selected.costUSD)) · \(selected.turnCount) 轮")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Text("峰值 \(chartMode == .cost ? pricing.formatCost(usd: peakCostUSD, compact: true) : TokenFormatter.compact(peakTokens))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                if points.isEmpty || snapshot.totalUsage.isZero {
                    ContentUnavailableView(
                        "当前时间范围内暂无调用记录",
                        systemImage: "chart.bar",
                        description: Text("请切换时间范围或检查本地日志目录。")
                    )
                    .frame(height: 195)
                } else {
                    chartLegendRow
                    dailyCanvasChart(days: points, peakTokens: peakTokens, peakCostUSD: peakCostUSD)
                    Divider().opacity(0.35)
                    tokenMixStrip
                }
            }
        }
        .onChange(of: timeRange) { _, _ in
            hoveredIndex = nil
        }
        .onChange(of: customRange) { _, _ in
            hoveredIndex = nil
        }
    }

    private var outputAccent: Color {
        colorScheme == .dark ? Color(hex: 0x38BDF8) : Color(hex: 0x0284C7)
    }

    @ViewBuilder
    private var chartLegendRow: some View {
        switch chartMode {
        case .ioSplit:
            HStack(spacing: 14) {
                legendItem(color: accentColor.opacity(colorScheme == .dark ? 0.68 : 0.62), label: "输入与缓存")
                legendItem(color: outputAccent, label: "输出")
                Spacer()
            }
        case .byAgent:
            HStack(spacing: 14) {
                ForEach(AgentSource.allCases) { src in
                    legendItem(color: src.accentColor, label: src.displayName)
                }
                Spacer()
            }
        case .cost:
            HStack(spacing: 14) {
                legendItem(color: costColor, label: "估算费用 (\(pricing.currency.rawValue))")
                Spacer()
            }
        }
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    /// Computes a clean human-friendly axis ceiling (e.g. 262.4M -> 300M, 18.2 -> 20) so Y-axis labels never show awkward decimals like 283.42M.
    private func niceAxisCeiling(_ rawPeak: Double) -> Double {
        guard rawPeak > 0 else { return 1 }
        let exp = floor(log10(rawPeak))
        let mag = pow(10.0, exp)
        let norm = rawPeak / mag
        let steps: [Double] = [1.0, 1.2, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]
        let chosen = steps.first(where: { $0 >= norm * 1.03 }) ?? 10.0
        return chosen * mag
    }

    private func formatNiceTokenAxis(_ value: Double) -> String {
        if value <= 0 { return "0" }
        let formatClean: (Double, String) -> String = { v, suffix in
            let rounded = (v * 10).rounded() / 10
            if abs(rounded - rounded.rounded()) < 0.05 {
                return "\(Int(rounded.rounded()))\(suffix)"
            }
            return String(format: "%.1f%@", rounded, suffix)
        }
        if value >= 1_000_000_000 { return formatClean(value / 1_000_000_000, "B") }
        if value >= 1_000_000 { return formatClean(value / 1_000_000, "M") }
        if value >= 1_000 { return formatClean(value / 1_000, "K") }
        return "\(Int(value.rounded()))"
    }

    private func formatNiceCostAxis(_ value: Double) -> String {
        if value <= 0 { return "0" }
        let sym = pricing.currency.symbol
        if value >= 10 {
            return "\(sym)\(Int(value.rounded()))"
        }
        if value >= 1 {
            let r = (value * 10).rounded() / 10
            return abs(r - r.rounded()) < 0.05 ? "\(sym)\(Int(r.rounded()))" : "\(sym)\(String(format: "%.1f", r))"
        }
        return "\(sym)\(String(format: "%.2f", value))"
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

    private func dailyCanvasChart(days: [DailyUsagePoint], peakTokens: Int, peakCostUSD: Double) -> some View {
        let yAxisWidth: CGFloat = 44
        let topPad: CGFloat = 10
        let plotHeight: CGFloat = 166
        let peakDisplayCost = pricing.convertFromUSD(peakCostUSD)
        let maxY: Double = chartMode == .cost
            ? niceAxisCeiling(max(0.05, peakDisplayCost))
            : niceAxisCeiling(max(10.0, Double(peakTokens)))

        let tickFractions: [Double] = [1.0, 0.5, 0.0]
        let yTopLabel = chartMode == .cost ? formatNiceCostAxis(maxY) : formatNiceTokenAxis(maxY)
        let yMidLabel = chartMode == .cost ? formatNiceCostAxis(maxY * 0.5) : formatNiceTokenAxis(maxY * 0.5)

        let tickIndices = xAxisTickIndices(count: days.count)

        return VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                // Crisp round Y-Axis labels
                VStack(alignment: .trailing) {
                    Text(yTopLabel)
                    Spacer()
                    Text(yMidLabel)
                    Spacer()
                    Text("0")
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: yAxisWidth, height: plotHeight, alignment: .trailing)
                .padding(.top, topPad - 5)

                // Single-pass GPU Canvas bar chart with sculptural flat-bottom top-rounded gradient bars
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let h = plotHeight
                    let count = max(1, days.count)
                    let slotW = w / CGFloat(count)
                    let barW = min(26, max(5, slotW * 0.56))
                    let cornerR = min(5.0, barW * 0.34)

                    ZStack(alignment: .topLeading) {
                        Canvas { ctx, size in
                            let drawTop = topPad
                            let drawBottom = size.height
                            let drawH = max(1, drawBottom - drawTop)

                            // Clean horizontal gridlines (solid baseline at 0, subtle dashed guides at 50% & 100%)
                            let gridColor = colorScheme == .dark
                                ? Color.white.opacity(0.075)
                                : Color.black.opacity(0.07)
                            let baseLineColor = colorScheme == .dark
                                ? Color.white.opacity(0.11)
                                : Color.black.opacity(0.10)
                            for frac in tickFractions {
                                let y = drawBottom - drawH * frac
                                var line = Path()
                                line.move(to: CGPoint(x: 0, y: y))
                                line.addLine(to: CGPoint(x: size.width, y: y))
                                ctx.stroke(
                                    line,
                                    with: .color(frac == 0 ? baseLineColor : gridColor),
                                    style: StrokeStyle(lineWidth: frac == 0 ? 0.7 : 0.6, dash: frac == 0 ? [] : [2.5, 3.5])
                                )
                            }

                            // Hover vertical spotlight column & dashed guide
                            if let hi = hoveredIndex, hi >= 0, hi < days.count {
                                let cx = (CGFloat(hi) + 0.5) * slotW
                                let bandRect = CGRect(
                                    x: CGFloat(hi) * slotW + 1,
                                    y: drawTop,
                                    width: max(4, slotW - 2),
                                    height: drawH
                                )
                                ctx.fill(
                                    Path(roundedRect: bandRect, cornerRadius: 6),
                                    with: .color(Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.035))
                                )
                                var guide = Path()
                                guide.move(to: CGPoint(x: cx, y: drawTop))
                                guide.addLine(to: CGPoint(x: cx, y: drawBottom))
                                ctx.stroke(
                                    guide,
                                    with: .color(Color.secondary.opacity(0.28)),
                                    style: StrokeStyle(lineWidth: 0.85, dash: [3, 3])
                                )
                            }

                            // Draw sculptural bars for each bucket
                            for (i, day) in days.enumerated() {
                                let isHov = hoveredIndex == i
                                let dimFactor: Double = (hoveredIndex == nil || isHov) ? 1.0 : 0.52
                                let cx = (CGFloat(i) + 0.5) * slotW
                                let barX = cx - barW / 2

                                switch chartMode {
                                case .ioSplit:
                                    let inputVal = Double(day.usage.totalInputTokens)
                                    let outputVal = Double(day.usage.outputTokens)
                                    let totalVal = inputVal + outputVal
                                    guard totalVal > 0 else {
                                        // Subtle rhythmic baseline marker on empty days
                                        let pill = CGRect(x: cx - min(4, barW * 0.25), y: drawBottom - 2.5, width: min(8, barW * 0.5), height: 2.5)
                                        ctx.fill(
                                            Path(roundedRect: pill, cornerRadius: 1.25),
                                            with: .color(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.06))
                                        )
                                        continue
                                    }

                                    let totalH = max(5, min(drawH, drawH * CGFloat(totalVal / maxY)))
                                    let rawOutH = totalH * CGFloat(outputVal / totalVal)
                                    let outH: CGFloat = outputVal > 0 ? max(3.5, min(totalH - (inputVal > 0 ? 3 : 0), rawOutH)) : 0
                                    let gapH: CGFloat = (inputVal > 0 && outH > 0 && totalH >= 9) ? 1.5 : 0
                                    let inH = max(0, totalH - outH - gapH)

                                    if inH > 0 {
                                        let inRect = CGRect(x: barX, y: drawBottom - inH, width: barW, height: inH)
                                        let inPath = outH > 0
                                            ? Path(roundedRect: inRect, cornerSize: CGSize(width: 1.5, height: 1.5))
                                            : topRoundedBarPath(rect: inRect, radius: cornerR)
                                        ctx.fill(
                                            inPath,
                                            with: .color(accentColor.opacity((colorScheme == .dark ? 0.68 : 0.62) * dimFactor))
                                        )
                                    }
                                    if outH > 0 {
                                        let outY = drawBottom - inH - gapH - outH
                                        let outRect = CGRect(x: barX, y: outY, width: barW, height: outH)
                                        let outPath = topRoundedBarPath(rect: outRect, radius: min(cornerR, outH))
                                        ctx.fill(
                                            outPath,
                                            with: .color(outputAccent.opacity(dimFactor))
                                        )
                                    }

                                case .byAgent:
                                    let activeSegments = AgentSource.allCases.compactMap { src -> (AgentSource, Double)? in
                                        let v = Double(day.tokensBySource[src] ?? 0)
                                        return v > 0 ? (src, v) : nil
                                    }
                                    guard !activeSegments.isEmpty else {
                                        let pill = CGRect(x: cx - min(4, barW * 0.25), y: drawBottom - 2.5, width: min(8, barW * 0.5), height: 2.5)
                                        ctx.fill(
                                            Path(roundedRect: pill, cornerRadius: 1.25),
                                            with: .color(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.06))
                                        )
                                        continue
                                    }
                                    var yCursor = drawBottom
                                    for (segIdx, pair) in activeSegments.enumerated() {
                                        let (src, val) = pair
                                        let isTop = segIdx == activeSegments.count - 1
                                        let segH = max(3, min(yCursor - drawTop, drawH * CGFloat(val / maxY)))
                                        let rect = CGRect(x: barX, y: yCursor - segH, width: barW, height: segH)
                                        let path = isTop
                                            ? topRoundedBarPath(rect: rect, radius: cornerR)
                                            : Path(rect)
                                        ctx.fill(
                                            path,
                                            with: .color(src.accentColor.opacity(0.92 * dimFactor))
                                        )
                                        yCursor -= (segH + 1.5)
                                    }

                                case .cost:
                                    let costVal = pricing.convertFromUSD(day.costUSD)
                                    guard costVal > 0 else {
                                        let pill = CGRect(x: cx - min(4, barW * 0.25), y: drawBottom - 2.5, width: min(8, barW * 0.5), height: 2.5)
                                        ctx.fill(
                                            Path(roundedRect: pill, cornerRadius: 1.25),
                                            with: .color(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.06))
                                        )
                                        continue
                                    }
                                    let barH = max(5, min(drawH, drawH * CGFloat(costVal / maxY)))
                                    let rect = CGRect(x: barX, y: drawBottom - barH, width: barW, height: barH)
                                    ctx.fill(
                                        topRoundedBarPath(rect: rect, radius: cornerR),
                                        with: .color(costColor.opacity(0.92 * dimFactor))
                                    )
                                }
                            }
                        }
                        .frame(width: w, height: h + topPad)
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

                        // Floating hover tooltip clamped cleanly within chart width
                        if let hi = hoveredIndex, hi >= 0, hi < days.count {
                            let pt = days[hi]
                            let centerX = (CGFloat(hi) + 0.5) * slotW
                            let clampedX = min(max(106, centerX), max(106, w - 106))
                            chartTooltip(for: pt)
                                .position(x: clampedX, y: 26)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .frame(height: plotHeight + topPad)
            }

            // Bottom X-axis ticks aligned cleanly to plot area
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: yAxisWidth + 8, height: 1)

                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let slotW = w / CGFloat(max(1, days.count))
                    ZStack(alignment: .leading) {
                        ForEach(tickIndices, id: \.self) { idx in
                            let cx = (CGFloat(idx) + 0.5) * slotW
                            let clampedX = min(max(18, cx), max(18, w - 18))
                            Text(formatBucketDate(days[idx].date))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(hoveredIndex == idx ? .primary : .secondary)
                                .fixedSize()
                                .position(x: clampedX, y: 7)
                        }
                    }
                }
                .frame(height: 14)
            }
        }
    }

    private func xAxisTickIndices(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if isHourlyChart {
            return stride(from: 0, to: count, by: 4).map { $0 }
        }
        if count <= 7 {
            return Array(0..<count)
        }
        let targetTicks = 7
        var result: [Int] = []
        let step = Double(count - 1) / Double(targetTicks - 1)
        for i in 0..<targetTicks {
            let idx = Int((Double(i) * step).rounded())
            if result.last != idx {
                result.append(idx)
            }
        }
        return result
    }

    private var tokenMixStrip: some View {
        let u = snapshot.totalUsage
        let total = max(1.0, Double(u.totalTokens))
        let items: [(String, Int, Color)] = [
            ("新输入", u.inputTokens, Color(hex: 0x3B82F6)),
            ("缓存读取", u.cacheReadTokens, costColor),
            ("缓存写入", u.cacheWriteTokens, Color(hex: 0xF59E0B)),
            ("输出", u.outputTokens, accentColor)
        ].filter { $0.1 > 0 }

        return VStack(alignment: .leading, spacing: 8) {
            if !items.isEmpty {
                GeometryReader { geo in
                    let gap: CGFloat = 2
                    let usableW = max(1, geo.size.width - gap * CGFloat(max(0, items.count - 1)))
                    HStack(spacing: gap) {
                        ForEach(items, id: \.0) { _, count, color in
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(color)
                                .frame(width: max(4, usableW * (Double(count) / total)))
                        }
                    }
                }
                .frame(height: 5)
            }

            HStack(spacing: 16) {
                ForEach(items, id: \.0) { label, count, color in
                    HStack(spacing: 5) {
                        Circle().fill(color).frame(width: 6, height: 6)
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(TokenFormatter.compact(count))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                        Text("(\(TokenFormatter.percent(Double(count) / total)))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
            }
        }
    }

    private func chartTooltip(for point: DailyUsagePoint) -> some View {
        ChartGlassTooltip {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(formatBucketDate(point.date))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(pricing.formatCost(usd: point.costUSD))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(costColor)
                }
                Text("\(TokenFormatter.compact(point.usage.totalTokens)) Tokens · \(point.turnCount) 轮调用")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct AgentSummaryCardView: View {
    let source: AgentSource
    let row: AgentUsageRow?
    let costText: String
    let isSelected: Bool
    let isDimmed: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var hasData: Bool { (row?.usage.totalTokens ?? 0) > 0 }

    var body: some View {
        Button(action: action) {
            LiquidGlassCard(
                cornerRadius: 16,
                padding: 15,
                tint: isSelected ? source.accentColor.opacity(0.18) : nil,
                interactive: true,
                highlightBorder: isSelected ? source.accentColor.opacity(0.55) : (isHovered ? Color.primary.opacity(0.16) : nil)
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(source.accentColor.opacity(hasData ? 0.13 : 0.07))
                            AgentLogoView(source: source, size: 20)
                        }
                        .frame(width: 32, height: 32)

                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 5) {
                                Text(source.displayName)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if hasData {
                                    Circle()
                                        .fill(source.accentColor)
                                        .frame(width: 5, height: 5)
                                }
                            }
                            Text(row.map { "\($0.sessionCount) 会话 · \($0.turnCount) 轮" } ?? "暂无记录")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(source.accentColor)
                        }
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            if let row {
                                Text("\(TokenFormatter.compact(row.usage.totalTokens)) · 缓存 \(TokenFormatter.percent(row.usage.cacheHitRate))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else {
                                Text("暂无用量")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Text(costText)
                                .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(hasData ? .primary : .secondary)
                                .contentTransition(.numericText())
                        }

                        SleekCapsuleBar(progress: row?.tokenShare ?? 0, tint: source.accentColor, height: 3.5)
                    }
                }
            }
            .opacity(isDimmed ? 0.56 : (hasData || isSelected || isHovered ? 1.0 : 0.78))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("点击仅查看 \(source.displayName) 用量")
    }
}

private struct ModelSummaryRow: View {
    let row: ModelUsageRow
    let costText: String
    let accentColor: Color
    let costColor: Color
    let onTapRequests: () -> Void
    let onOpenPricing: () -> Void
    let onJumpSessions: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onTapRequests) {
            VStack(alignment: .leading, spacing: 4.5) {
                HStack(spacing: 6) {
                    ModelBrandIconView(model: row.model, size: 13)
                    Text(row.model)
                        .font(.caption.monospaced().weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 3) {
                        ForEach(row.sources) { src in
                            AgentLogoView(source: src, size: 12)
                        }
                    }
                    if let spd = row.averageOutputTokPerSec {
                        Text(TokenFormatter.speed(spd))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(TokenFormatter.compact(row.usage.totalTokens))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(costText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(costColor)
                        .frame(width: 62, alignment: .trailing)
                }
                SleekCapsuleBar(progress: row.tokenShare, tint: accentColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.055) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("点击查看 \(row.model) 的逐条请求明细（右键可跳会话或调整单价）")
        .contextMenu {
            Button("查看该模型的请求明细", action: onTapRequests)
            Button("查看使用该模型的会话", action: onJumpSessions)
            Button("前往模型与费用调整单价", action: onOpenPricing)
        }
    }
}

private struct ProjectSummaryRow: View {
    let project: ProjectUsageRow
    let gitCommits: Int
    let gitAdditions: Int
    let gitDeletions: Int
    let githubURL: String?
    let costText: String
    let accentColor: Color
    let costColor: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(project.projectName)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        HStack(spacing: 3) {
                            ForEach(project.sources) { src in
                                AgentLogoView(source: src, size: 12)
                            }
                        }
                        if gitCommits > 0 {
                            Text("\(gitCommits)c · +\(TokenFormatter.compact(gitAdditions))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(costColor.opacity(0.9))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(costColor.opacity(0.11), in: Capsule())
                        }
                        Spacer()
                        Text("\(project.sessionCount) 会话")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                        Text(TokenFormatter.compact(project.usage.totalTokens))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(costText)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(costColor)
                            .frame(width: 62, alignment: .trailing)
                    }

                    SleekCapsuleBar(progress: project.tokenShare, tint: accentColor)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let githubURL {
                Button {
                    SystemActions.openURL(githubURL)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("在浏览器打开 GitHub 仓库：\(githubURL)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.06) : .clear)
        )
        .onHover { isHovered = $0 }
    }
}
