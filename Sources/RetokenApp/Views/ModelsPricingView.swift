import RetokenCore
import SwiftUI

private enum ModelSortColumn: String, CaseIterable {
    case model
    case turns
    case speed
    case input
    case cacheRead
    case output
    case hitRate
    case cost
}

private enum PricingCatalogFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case active = "使用中"
    case anthropic = "Anthropic"
    case openai = "OpenAI"
    case google = "Google"
    case deepseek = "DeepSeek"
    case custom = "自定义"

    var id: String { rawValue }
}

struct ModelsPricingView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var sortColumn: ModelSortColumn = .cost
    @State private var sortAscending: Bool = false
    @State private var modelSearch: String = ""

    @State private var catalogFilter: PricingCatalogFilter = .all
    @State private var catalogSearch: String = ""

    @State private var editingRate: ModelRate? = nil
    @State private var editingSourceHint: AgentSource? = nil
    @State private var isCreatingNewRule: Bool = false
    @FocusState private var isCatalogSearchFocused: Bool

    // Precomputed catalog state so typing/hovering never re-sorts 400+ synced models.dev entries per frame.
    @State private var cachedCatalogEntries: [ModelRate] = []
    @State private var cachedActivePatterns: Set<String> = []
    @State private var cachedFilterCounts: [PricingCatalogFilter: Int] = [:]
    @State private var cachedFilteredEntries: [ModelRate] = []

    private static let builtInPatternSet: Set<String> = Set(
        PricingCatalog.builtInRates.map { $0.pattern.lowercased() }
    )

    private var costColor: Color { NativePalette.quotaColor(for: .normal, scheme: colorScheme) }
    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var muted: Color { NativePalette.mutedCaption(for: colorScheme) }
    private var subtle: Color { NativePalette.subtleCaption(for: colorScheme) }

    private var sortedUsageRows: [ModelUsageRow] {
        let q = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rows = appState.dashboardSnapshot.byModel.filter { row in
            guard !q.isEmpty else { return true }
            return row.model.lowercased().contains(q)
                || row.sources.contains { $0.displayName.lowercased().contains(q) }
        }
        let asc = sortAscending
        let col = sortColumn
        return rows.sorted { lhs, rhs in
            let cmp: ComparisonResult
            switch col {
            case .model:
                let c = lhs.model.localizedCaseInsensitiveCompare(rhs.model)
                cmp = asc ? c : (c == .orderedAscending ? .orderedDescending : (c == .orderedDescending ? .orderedAscending : .orderedSame))
            case .turns:
                cmp = lhs.turnCount == rhs.turnCount ? .orderedSame : ((asc ? lhs.turnCount < rhs.turnCount : lhs.turnCount > rhs.turnCount) ? .orderedAscending : .orderedDescending)
            case .speed:
                let lVal = lhs.averageOutputTokPerSec.flatMap { $0.isFinite ? $0 : nil }
                let rVal = rhs.averageOutputTokPerSec.flatMap { $0.isFinite ? $0 : nil }
                switch (lVal, rVal) {
                case let (l?, r?):
                    cmp = l == r ? .orderedSame : ((asc ? l < r : l > r) ? .orderedAscending : .orderedDescending)
                case (_?, nil): cmp = .orderedAscending
                case (nil, _?): cmp = .orderedDescending
                case (nil, nil): cmp = .orderedSame
                }
            case .input:
                cmp = lhs.usage.inputTokens == rhs.usage.inputTokens ? .orderedSame : ((asc ? lhs.usage.inputTokens < rhs.usage.inputTokens : lhs.usage.inputTokens > rhs.usage.inputTokens) ? .orderedAscending : .orderedDescending)
            case .cacheRead:
                cmp = lhs.usage.cacheReadTokens == rhs.usage.cacheReadTokens ? .orderedSame : ((asc ? lhs.usage.cacheReadTokens < rhs.usage.cacheReadTokens : lhs.usage.cacheReadTokens > rhs.usage.cacheReadTokens) ? .orderedAscending : .orderedDescending)
            case .output:
                cmp = lhs.usage.outputTokens == rhs.usage.outputTokens ? .orderedSame : ((asc ? lhs.usage.outputTokens < rhs.usage.outputTokens : lhs.usage.outputTokens > rhs.usage.outputTokens) ? .orderedAscending : .orderedDescending)
            case .hitRate:
                let l = lhs.usage.cacheHitRate, r = rhs.usage.cacheHitRate
                cmp = l == r ? .orderedSame : ((asc ? l < r : l > r) ? .orderedAscending : .orderedDescending)
            case .cost:
                let l = lhs.costUSD, r = rhs.costUSD
                cmp = l == r ? .orderedSame : ((asc ? l < r : l > r) ? .orderedAscending : .orderedDescending)
            }
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.model < rhs.model
        }
    }

    private var catalogSignature: String {
        let customHash = appState.pricing.customRates
            .sorted { $0.key < $1.key }
            .map { key, val in
                "\(key):\(val.displayName):\(val.provider.rawValue):\(val.inputPerMillion):\(val.outputPerMillion):\(val.cacheReadPerMillion):\(val.cacheWritePerMillion):\(val.contextWindowTokens ?? 0)"
            }
            .joined(separator: ",")
        let syncStamp = appState.pricing.lastModelsDevSyncAt?.timeIntervalSinceReferenceDate ?? 0
        let activeModels = appState.rangeAllAgentsSnapshot.byModel.map(\.model).joined(separator: ",")
        return "\(appState.pricing.syncedRates.count)|\(syncStamp)|\(customHash)|\(activeModels)"
    }

    private func recomputeCatalogEntries() {
        let entries = appState.pricing.allCatalogEntries()
        var activeSet = Set<String>()
        for row in appState.rangeAllAgentsSnapshot.byModel {
            let matched = appState.pricing.rate(for: row.model)
            activeSet.insert(matched.pattern.lowercased())
            activeSet.insert(row.model.lowercased())
        }

        var counts: [PricingCatalogFilter: Int] = [.all: entries.count]
        var activeCnt = 0
        var anthropicCnt = 0
        var openaiCnt = 0
        var googleCnt = 0
        var deepseekCnt = 0
        var customCnt = 0
        for entry in entries {
            if activeSet.contains(entry.pattern.lowercased()) { activeCnt += 1 }
            switch entry.provider {
            case .anthropic: anthropicCnt += 1
            case .openai: openaiCnt += 1
            case .google: googleCnt += 1
            case .deepseek: deepseekCnt += 1
            case .other: break
            }
            if entry.source == .custom { customCnt += 1 }
        }
        counts[.active] = activeCnt
        counts[.anthropic] = anthropicCnt
        counts[.openai] = openaiCnt
        counts[.google] = googleCnt
        counts[.deepseek] = deepseekCnt
        counts[.custom] = customCnt

        cachedCatalogEntries = entries
        cachedActivePatterns = activeSet
        cachedFilterCounts = counts
        recomputeFilteredCatalog()
    }

    private func recomputeFilteredCatalog() {
        let q = catalogSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let activePatterns = cachedActivePatterns
        cachedFilteredEntries = cachedCatalogEntries.filter { entry in
            let matchesFilter: Bool
            switch catalogFilter {
            case .all: matchesFilter = true
            case .active: matchesFilter = activePatterns.contains(entry.pattern.lowercased())
            case .anthropic: matchesFilter = entry.provider == .anthropic
            case .openai: matchesFilter = entry.provider == .openai
            case .google: matchesFilter = entry.provider == .google
            case .deepseek: matchesFilter = entry.provider == .deepseek
            case .custom: matchesFilter = entry.source == .custom
            }
            guard matchesFilter else { return false }
            guard !q.isEmpty else { return true }
            return entry.pattern.lowercased().contains(q)
                || entry.displayName.lowercased().contains(q)
                || entry.provider.rawValue.lowercased().contains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                topBar
                modelsSummaryStrip
                sortableModelsCard
                pricingCatalogCard
            }
            .frame(maxWidth: 1080)
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .onAppear { recomputeCatalogEntries() }
        .onChange(of: catalogSignature) { _, _ in recomputeCatalogEntries() }
        .onChange(of: catalogFilter) { _, _ in recomputeFilteredCatalog() }
        .onChange(of: catalogSearch) { _, _ in recomputeFilteredCatalog() }
        .background {
            Button("") {
                guard appState.selectedTab == .models else { return }
                isCatalogSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
        }
        .sheet(item: $editingRate) { rate in
            let lowerPat = rate.pattern.lowercased()
            let existingCustom = appState.pricing.customRates[lowerPat]
            let hasCustomOverride = existingCustom != nil
            let hasUnderlyingDefault = Self.builtInPatternSet.contains(lowerPat)
                || appState.pricing.syncedRates[lowerPat] != nil
            let defaultCatalog = PricingCatalog(
                customRates: [:],
                currency: appState.pricing.currency,
                usdToCnyRate: appState.pricing.usdToCnyRate,
                syncedRates: appState.pricing.syncedRates
            )
            let defaultContextTokens = defaultCatalog.effectiveContextWindowLimit(
                for: rate.pattern,
                source: editingSourceHint
            ) ?? rate.contextWindowTokens
            EditModelRateSheet(
                initialRate: rate,
                initialCustomContextWindowTokens: existingCustom?.contextWindowTokens,
                defaultContextWindowTokens: defaultContextTokens,
                isNewRule: isCreatingNewRule,
                usdToCnyRate: appState.pricing.usdToCnyRate,
                presetChoices: cachedCatalogEntries,
                deleteLabel: hasCustomOverride ? (hasUnderlyingDefault ? "恢复默认单价" : "删除自定义模型") : nil,
                onSave: { updated in
                    appState.setCustomModelRate(updated)
                    editingRate = nil
                    editingSourceHint = nil
                },
                onDelete: hasCustomOverride ? {
                    appState.removeCustomModelRate(pattern: rate.pattern)
                    editingRate = nil
                    editingSourceHint = nil
                } : nil
            )
        }
    }

    // MARK: - Top Control Bar
    private var topBar: some View {
        @Bindable var state = appState

        return HStack(spacing: 12) {
            TimeRangeSelectorBar(
                timeRange: Binding(
                    get: { appState.timeRange },
                    set: { appState.timeRange = $0 }
                ),
                customDateRange: appState.customDateRange,
                active7DayCycle: appState.activePrimary7DayCycleRange(),
                onApplyCustomRange: { appState.applyCustomDateRange($0) }
            )

            Spacer()

            LiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    LiquidSegmentedControl(
                        items: CurrencyCode.allCases,
                        selection: $state.pricing.currency,
                        compact: true,
                        title: { "\($0.rawValue) \($0.symbol)" }
                    )

                    // Live FX pill (never stale, syncs live USD -> CNY rate)
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(appState.autoUpdateExchangeRate && appState.exchangeRateSnapshot != nil ? costColor : Color.secondary.opacity(0.45))
                                .frame(width: 5.5, height: 5.5)
                            Text(appState.autoUpdateExchangeRate ? "实时汇率" : "手动汇率")
                                .font(.caption)
                                .foregroundStyle(muted)
                        }

                        if appState.autoUpdateExchangeRate {
                            Text(String(format: "%.4f", appState.pricing.usdToCnyRate))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.primary)
                        } else {
                            TextField(
                                "6.70",
                                value: Binding(
                                    get: { appState.pricing.usdToCnyRate },
                                    set: { appState.setManualExchangeRate($0) }
                                ),
                                format: .number.precision(.fractionLength(2...4))
                            )
                            .id(appState.pricing.usdToCnyRate)
                            .textFieldStyle(.plain)
                            .font(.callout.monospacedDigit())
                            .frame(width: 52)
                            .multilineTextAlignment(.trailing)
                        }

                        Button {
                            appState.autoUpdateExchangeRate = true
                            Task { await appState.refreshExchangeRate(force: true) }
                        } label: {
                            if appState.isSyncingExchangeRate {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(muted)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(appState.isSyncingExchangeRate)
                        .help(
                            appState.exchangeRateSnapshot.map {
                                "\($0.sourceName) · 更新于 \(DateFormatting.timeOnly($0.fetchedAt))（点击立即同步最新 USD/CNY 汇率）"
                            } ?? "点击拉取实时 USD/CNY 汇率"
                        )
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule()
                }
            }
        }
    }

    // MARK: - 3-Cell Models Summary Strip
    private var modelsSummaryStrip: some View {
        let snap = appState.dashboardSnapshot
        let topModel = snap.byModel.first
        let speed = snap.speedStats

        return ContentSurfaceCard(cornerRadius: 16, padding: 0) {
            HStack(spacing: 0) {
                modelsMetricCell(
                    icon: "banknote.fill",
                    iconColor: costColor,
                    label: "估算总费用",
                    value: appState.pricing.formatCost(usd: snap.totalCostUSD),
                    caption: topModel.map { "主力 \($0.model)（\(TokenFormatter.percent($0.costShare))）" } ?? "当前范围暂无调用",
                    valueTint: costColor
                )
                Divider().opacity(0.45).padding(.vertical, 12)
                modelsMetricCell(
                    icon: "cpu.fill",
                    iconColor: accentColor,
                    label: "活跃模型",
                    value: "\(snap.byModel.count) 个",
                    caption: snap.cacheSavingsUSD > 0.01
                        ? "缓存已节省 \(appState.pricing.formatCost(usd: snap.cacheSavingsUSD))"
                        : "\(TokenFormatter.exact(snap.turnCount)) 轮调用 · 缓存 \(TokenFormatter.percent(snap.totalUsage.cacheHitRate))"
                )
                Divider().opacity(0.45).padding(.vertical, 12)
                modelsMetricCell(
                    icon: "speedometer",
                    iconColor: NativePalette.paceColor(for: .elevated, scheme: colorScheme),
                    label: "平均输出速度",
                    value: speed.averageOutputTokPerSec.map { TokenFormatter.speed($0) } ?? "—",
                    caption: speed.peakOutputTokPerSec.map { "峰值 \(TokenFormatter.speed($0)) · \(TokenFormatter.exact(speed.measuredTurnCount)) 轮实测" }
                        ?? "1 USD = ¥\(String(format: "%.4f", appState.pricing.usdToCnyRate))",
                    valueTint: speed.averageOutputTokPerSec != nil ? accentColor : .secondary
                )
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func modelsMetricCell(
        icon: String,
        iconColor: Color,
        label: String,
        value: String,
        caption: String,
        valueTint: Color = .primary
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(iconColor)
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(muted)
            }
            Text(value)
                .font(.system(size: 21, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(valueTint)
                .contentTransition(.numericText())
                .lineLimit(1)
            Text(caption)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(muted)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Active Models Bill Table
    private var sortableModelsCard: some View {
        ContentSurfaceCard(cornerRadius: 16, padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("模型账单明细")
                        .font(.headline)

                    if appState.dashboardSnapshot.byModel.count > 3 || !modelSearch.isEmpty {
                        GlassSearchField(
                            placeholder: "筛选账单模型…",
                            text: $modelSearch,
                            compact: true,
                            glassStyle: false
                        )
                        .frame(width: 175)
                    }

                    Spacer()
                    Text("\(sortedUsageRows.count) 个模型 · 合计 \(appState.pricing.formatCost(usd: appState.dashboardSnapshot.totalCostUSD))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(muted)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 13)

                Divider().opacity(0.45)

                if sortedUsageRows.isEmpty {
                    ContentUnavailableView(
                        modelSearch.isEmpty ? "当前时间范围内暂无模型记录" : "未找到匹配「\(modelSearch)」的模型",
                        systemImage: "cpu",
                        description: Text(modelSearch.isEmpty ? "请切换时间范围或在设置中检查本地数据源。" : "可清空关键词查看全部模型。")
                    )
                    .frame(height: 160)
                } else {
                    HStack(spacing: 8) {
                        sortHeader("模型", col: .model, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        sortHeader("轮次", col: .turns, alignment: .trailing)
                            .frame(width: 50, alignment: .trailing)
                        sortHeader("速度", col: .speed, alignment: .trailing)
                            .frame(width: 72, alignment: .trailing)
                        sortHeader("新输入", col: .input, alignment: .trailing)
                            .frame(width: 68, alignment: .trailing)
                        sortHeader("缓存读", col: .cacheRead, alignment: .trailing)
                            .frame(width: 74, alignment: .trailing)
                        sortHeader("输出", col: .output, alignment: .trailing)
                            .frame(width: 68, alignment: .trailing)
                        sortHeader("缓存率", col: .hitRate, alignment: .trailing)
                            .frame(width: 56, alignment: .trailing)
                        sortHeader("估算费用", col: .cost, alignment: .trailing)
                            .frame(width: 78, alignment: .trailing)
                        Text("单价 (/1M)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(muted)
                            .frame(width: 106, alignment: .trailing)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(NativePalette.innerTileFill(for: colorScheme))

                    Divider().opacity(0.45)

                    LazyVStack(spacing: 0) {
                        ForEach(Array(sortedUsageRows.enumerated()), id: \.element.id) { idx, row in
                            let rate = appState.pricing.rate(for: row.model)
                            let hasCustom = rate.source == .custom

                            SortableModelRowView(
                                row: row,
                                rate: rate,
                                hasCustom: hasCustom,
                                costText: appState.pricing.formatCost(usd: row.costUSD),
                                accentColor: accentColor,
                                costColor: costColor,
                                muted: muted,
                                colorScheme: colorScheme,
                                isAlternating: idx % 2 == 1,
                                onEdit: {
                                    isCreatingNewRule = false
                                    editingSourceHint = row.sources.first
                                    editingRate = ModelRate(
                                        pattern: row.model,
                                        displayName: rate.pattern.lowercased() == row.model.lowercased() ? rate.displayName : row.model,
                                        provider: ModelProviderGroup.infer(from: row.model),
                                        inputPerMillion: rate.inputPerMillion,
                                        cacheReadPerMillion: rate.cacheReadPerMillion,
                                        cacheWritePerMillion: rate.cacheWritePerMillion,
                                        outputPerMillion: rate.outputPerMillion,
                                        source: .custom,
                                        contextWindowTokens: rate.contextWindowTokens,
                                        maxOutputTokens: rate.maxOutputTokens
                                    )
                                },
                                onViewRequests: {
                                    appState.jumpToModelRequests(row.model)
                                },
                                onViewSessions: {
                                    appState.jumpToModelSessions(row.model)
                                }
                            )

                            if idx < sortedUsageRows.count - 1 {
                                Divider().opacity(0.32)
                            }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func sortHeader(_ title: String, col: ModelSortColumn, alignment: Alignment) -> some View {
        let isActive = sortColumn == col
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                if sortColumn == col {
                    sortAscending.toggle()
                } else {
                    sortColumn = col
                    sortAscending = (col == .model)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isActive ? .primary : muted)
                if isActive {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(accentColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Official 4-Dimension Model Pricing Catalog Card
    private var pricingCatalogCard: some View {
        let entries = cachedCatalogEntries
        let filtered = cachedFilteredEntries
        let activePatterns = cachedActivePatterns
        let hasOverrides = !appState.pricing.customRates.isEmpty

        return ContentSurfaceCard(cornerRadius: 16, padding: 0) {
            VStack(spacing: 0) {
                // Header
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text("模型定价表")
                                .font(.headline)
                            Text("\(entries.count) 项")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(muted)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 1.5)
                                .background(NativePalette.innerTileFill(for: colorScheme), in: Capsule())
                        }
                        if let syncAt = appState.pricing.lastModelsDevSyncAt {
                            Text("单位：USD / 1M Tokens · 已从 models.dev 同步 \(appState.pricing.syncedRates.count) 项（\(DateFormatting.relativeChinese(syncAt))）")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(muted)
                        } else {
                            Text("4 维官方计价（输入 · 输出 · 缓存写 · 缓存读，USD / 1M Tokens），修改后即时重算全站费用")
                                .font(.caption2)
                                .foregroundStyle(muted)
                        }
                    }

                    Spacer(minLength: 8)

                    Button {
                        Task { await appState.syncModelsDevPricing() }
                    } label: {
                        if appState.isSyncingPricingCatalog {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text("同步中…")
                            }
                            .font(.caption)
                        } else {
                            Label("同步 models.dev", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption)
                        }
                    }
                    .glassButton()
                    .controlSize(.small)
                    .disabled(appState.isSyncingPricingCatalog)
                    .help("从开源 models.dev/api.json 一键拉取最新官方模型定价（不会覆盖你的自定义规则）")

                    if hasOverrides {
                        Button("恢复默认") {
                            appState.resetAllCustomRates()
                        }
                        .glassButton()
                        .controlSize(.small)
                        .help("清空所有自定义覆盖并恢复默认单价")
                    }

                    Button {
                        isCreatingNewRule = true
                        editingSourceHint = nil
                        editingRate = ModelRate(
                            pattern: "",
                            displayName: "",
                            provider: .anthropic,
                            inputPerMillion: 3.0,
                            cacheReadPerMillion: 0.3,
                            cacheWritePerMillion: 3.75,
                            outputPerMillion: 15.0,
                            source: .custom
                        )
                    } label: {
                        Label("添加模型", systemImage: "plus")
                            .font(.caption)
                    }
                    .glassButton(prominent: true)
                    .controlSize(.small)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)

                // Sync Notice / Error Banner
                if let err = appState.pricingSyncError, !err.isEmpty {
                    Divider().opacity(0.35)
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(NativePalette.paceColor(for: .elevated, scheme: colorScheme))
                        Text(err)
                            .font(.caption)
                        Spacer()
                        Button("关闭") { appState.clearPricingBanner() }
                            .buttonStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(muted)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(NativePalette.paceColor(for: .elevated, scheme: colorScheme).opacity(0.10))
                } else if let notice = appState.pricingSyncNotice, !notice.isEmpty {
                    Divider().opacity(0.35)
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(costColor)
                        Text(notice)
                            .font(.caption)
                        Spacer()
                        Button("关闭") { appState.clearPricingBanner() }
                            .buttonStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(muted)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(costColor.opacity(0.10))
                }

                Divider().opacity(0.4)

                // Provider Filter Pills + Search Field
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(PricingCatalogFilter.allCases) { filter in
                                let cnt = cachedFilterCounts[filter] ?? 0
                                let isSel = catalogFilter == filter
                                Button {
                                    withAnimation(.snappy(duration: 0.16)) {
                                        catalogFilter = filter
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(filter.rawValue)
                                            .font(.system(size: 11.5, weight: isSel ? .semibold : .medium))
                                        if cnt > 0 || filter == .custom {
                                            Text("\(cnt)")
                                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(isSel ? accentColor : subtle)
                                        }
                                    }
                                    .foregroundStyle(isSel ? .primary : muted)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(
                                        isSel
                                            ? (colorScheme == .dark ? Color.white.opacity(0.10) : accentColor.opacity(0.10))
                                            : Color.clear,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            isSel ? accentColor.opacity(0.45) : Color.clear,
                                            lineWidth: 0.75
                                        )
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    GlassSearchField(
                        placeholder: "搜索模型 ID 或名称…",
                        text: $catalogSearch,
                        compact: true,
                        glassStyle: false,
                        shortcutHint: "⌘F",
                        externalFocus: $isCatalogSearchFocused
                    )
                    .frame(width: 215)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)

                Divider().opacity(0.4)

                // 5-Column Official Pricing Table Header
                HStack(spacing: 8) {
                    Text("模型 / 模型标识")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("输入 (/1M)")
                        .frame(width: 82, alignment: .trailing)
                    Text("输出 (/1M)")
                        .frame(width: 82, alignment: .trailing)
                    Text("缓存写入")
                        .frame(width: 84, alignment: .trailing)
                    Text("缓存读取")
                        .frame(width: 84, alignment: .trailing)
                    Text("操作")
                        .frame(width: 64, alignment: .trailing)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(muted)
                .padding(.horizontal, 18)
                .padding(.vertical, 8.5)
                .background(NativePalette.innerTileFill(for: colorScheme))

                Divider().opacity(0.4)

                // Table Rows
                if filtered.isEmpty {
                    VStack(spacing: 8) {
                        Text(catalogFilter == .custom ? "尚未添加自定义模型单价" : "未找到匹配的定价条目")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(catalogFilter == .custom ? "点击右上角「添加模型」，或直接点击任意内置模型的编辑图标即可覆盖单价。" : "可清空搜索关键词或切换厂商筛选查看完整定价表。")
                            .font(.caption)
                            .foregroundStyle(muted)
                    }
                    .padding(.vertical, 32)
                    .frame(maxWidth: .infinity)
                } else {
                    let rowList = LazyVStack(spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, entry in
                            let lowerPat = entry.pattern.lowercased()
                            let isInUse = activePatterns.contains(lowerPat)
                            let hasUnderlyingDefault = Self.builtInPatternSet.contains(lowerPat)
                                || appState.pricing.syncedRates[lowerPat] != nil

                            PricingCatalogRowView(
                                rate: entry,
                                isInUse: isInUse,
                                hasUnderlyingDefault: hasUnderlyingDefault,
                                accentColor: accentColor,
                                costColor: costColor,
                                muted: muted,
                                colorScheme: colorScheme,
                                isAlternating: idx % 2 == 1,
                                onEdit: {
                                    isCreatingNewRule = false
                                    editingSourceHint = nil
                                    editingRate = entry
                                },
                                onResetOrDelete: entry.source == .custom ? {
                                    appState.removeCustomModelRate(pattern: entry.pattern)
                                } : nil
                            )

                            if idx < filtered.count - 1 {
                                Divider().opacity(0.28)
                            }
                        }
                    }

                    if filtered.count > 10 {
                        ScrollView {
                            rowList
                        }
                        .frame(height: 460)
                    } else {
                        rowList
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

// MARK: - Pricing Catalog Row View (5-Column Official Layout)

private struct PricingCatalogRowView: View {
    let rate: ModelRate
    let isInUse: Bool
    let hasUnderlyingDefault: Bool
    let accentColor: Color
    let costColor: Color
    let muted: Color
    let colorScheme: ColorScheme
    let isAlternating: Bool
    let onEdit: () -> Void
    let onResetOrDelete: (() -> Void)?

    @State private var isHovered = false

    var body: some View {
        let goldTint = NativePalette.paceColor(for: .elevated, scheme: colorScheme)

        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    ModelBrandIconView(model: rate.pattern, provider: rate.provider, size: 13)
                    Text(rate.displayName)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)

                    if isInUse {
                        HStack(spacing: 3.5) {
                            Circle()
                                .fill(costColor)
                                .frame(width: 5, height: 5)
                            Text("使用中")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(costColor)
                        }
                    }

                    if rate.source == .custom {
                        Text("自定义")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(goldTint)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(goldTint.opacity(0.14), in: Capsule())
                    } else if rate.source == .modelsDev {
                        Text("models.dev")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(accentColor.opacity(0.13), in: Capsule())
                    }
                }

                HStack(spacing: 5) {
                    Text(rate.pattern)
                        .font(.caption2.monospaced())
                        .foregroundStyle(muted)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))
                    Text(rate.provider.rawValue)
                        .font(.caption2)
                        .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))
                    if let ctx = rate.contextWindowTokens {
                        let agCap = rate.source == .custom
                            ? nil
                            : PricingCatalog.agentOperationalContextCap(
                                lowerModel: rate.pattern.lowercased(),
                                source: .antigravity,
                                rawLimit: ctx
                            )
                        let ctxLabel: String = {
                            if let agCap, agCap < ctx {
                                return "\(TokenFormatter.contextWindow(ctx)) 上下文（Antigravity \(TokenFormatter.contextWindow(agCap))）"
                            }
                            return "\(TokenFormatter.contextWindow(ctx)) 上下文"
                        }()
                        Text("·")
                            .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))
                        Text(ctxLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(PricingCatalog.formatRateUSD(rate.inputPerMillion))
                .foregroundStyle(.primary)
                .frame(width: 82, alignment: .trailing)

            Text(PricingCatalog.formatRateUSD(rate.outputPerMillion))
                .foregroundStyle(accentColor)
                .frame(width: 82, alignment: .trailing)

            Text(PricingCatalog.formatRateUSD(rate.cacheWritePerMillion))
                .foregroundStyle(muted)
                .frame(width: 84, alignment: .trailing)

            Text(PricingCatalog.formatRateUSD(rate.cacheReadPerMillion))
                .foregroundStyle(costColor)
                .frame(width: 84, alignment: .trailing)

            HStack(spacing: 4) {
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isHovered ? .primary : muted)
                        .frame(width: 24, height: 24)
                        .background(
                            isHovered ? NativePalette.innerTileFill(for: colorScheme) : .clear,
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .help("编辑 \(rate.displayName) 的 4 维单价")

                if let onResetOrDelete {
                    Button(action: onResetOrDelete) {
                        Image(systemName: hasUnderlyingDefault ? "arrow.uturn.backward" : "trash")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(hasUnderlyingDefault ? muted : NativePalette.paceColor(for: .atRisk, scheme: colorScheme))
                            .frame(width: 24, height: 24)
                            .background(
                                isHovered ? NativePalette.innerTileFill(for: colorScheme) : .clear,
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .help(hasUnderlyingDefault ? "恢复默认定价" : "删除自定义定价")
                }
            }
            .frame(width: 64, alignment: .trailing)
        }
        .font(.callout.monospacedDigit())
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(
            isHovered
                ? Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04)
                : (isAlternating ? Color.primary.opacity(colorScheme == .dark ? 0.018 : 0.012) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { onEdit() }
        .contextMenu {
            Button("编辑单价", action: onEdit)
            Button("复制 Model ID") { SystemActions.copyToPasteboard(rate.pattern) }
            if let onResetOrDelete {
                Divider()
                Button(hasUnderlyingDefault ? "恢复默认定价" : "删除自定义定价", role: .destructive, action: onResetOrDelete)
            }
        }
    }
}

// MARK: - Active Bill Model Row View

private struct SortableModelRowView: View {
    let row: ModelUsageRow
    let rate: ModelRate
    let hasCustom: Bool
    let costText: String
    let accentColor: Color
    let costColor: Color
    let muted: Color
    let colorScheme: ColorScheme
    let isAlternating: Bool
    let onEdit: () -> Void
    let onViewRequests: () -> Void
    let onViewSessions: () -> Void

    @State private var isHovered = false

    var body: some View {
        let rateHelp = """
        \(rate.displayName)（\(rate.source.badgeLabel)）
        输入 \(PricingCatalog.formatRateUSD(rate.inputPerMillion)) · 输出 \(PricingCatalog.formatRateUSD(rate.outputPerMillion))
        缓存写 \(PricingCatalog.formatRateUSD(rate.cacheWritePerMillion)) · 缓存读 \(PricingCatalog.formatRateUSD(rate.cacheReadPerMillion)) / 1M
        点击立即编辑覆盖
        """

        VStack(spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ModelBrandIconView(model: row.model, size: 14)
                    Text(row.model)
                        .font(.callout.monospaced().weight(.medium))
                        .lineLimit(1)
                    HStack(spacing: 3) {
                        ForEach(row.sources) { src in
                            AgentLogoView(source: src, size: 13)
                        }
                    }
                    if hasCustom {
                        let gold = NativePalette.paceColor(for: .elevated, scheme: colorScheme)
                        Text("自定义")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(gold)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(gold.opacity(0.14), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("\(row.turnCount)")
                    .foregroundStyle(muted)
                    .frame(width: 50, alignment: .trailing)

                Text(row.averageOutputTokPerSec.map { TokenFormatter.speed($0) } ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(row.averageOutputTokPerSec != nil ? accentColor : muted)
                    .frame(width: 72, alignment: .trailing)

                Text(TokenFormatter.compact(row.usage.inputTokens))
                    .frame(width: 68, alignment: .trailing)

                Text(TokenFormatter.compact(row.usage.cacheReadTokens))
                    .foregroundStyle(muted)
                    .frame(width: 74, alignment: .trailing)

                Text(TokenFormatter.compact(row.usage.outputTokens))
                    .foregroundStyle(accentColor)
                    .frame(width: 68, alignment: .trailing)

                Text(TokenFormatter.percent(row.usage.cacheHitRate))
                    .foregroundStyle(muted)
                    .frame(width: 56, alignment: .trailing)

                Text(costText)
                    .fontWeight(.semibold)
                    .foregroundStyle(costColor)
                    .frame(width: 78, alignment: .trailing)

                Button(action: onEdit) {
                    Text("\(PricingCatalog.formatRateUSD(rate.inputPerMillion)) / \(PricingCatalog.formatRateUSD(rate.outputPerMillion))")
                        .font(.caption.monospacedDigit())
                }
                .glassButton()
                .controlSize(.mini)
                .frame(width: 106, alignment: .trailing)
                .help(rateHelp)
            }
            .font(.callout.monospacedDigit())

            SleekCapsuleBar(progress: row.costShare, tint: accentColor, height: 4)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            isHovered
                ? Color.primary.opacity(0.055)
                : (isAlternating ? Color.primary.opacity(0.018) : .clear)
        )
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("查看该模型的请求明细", action: onViewRequests)
            Button("查看使用该模型的会话", action: onViewSessions)
            Button("编辑模型单价", action: onEdit)
            Button("复制模型名称") { SystemActions.copyToPasteboard(row.model) }
        }
    }
}

// MARK: - 4-Decimal Model Pricing Editor Sheet

private struct EditModelRateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var pattern: String
    @State private var displayName: String
    @State private var provider: ModelProviderGroup
    @State private var inputPerM: Double
    @State private var outputPerM: Double
    @State private var cacheWritePerM: Double
    @State private var cacheReadPerM: Double
    @State private var customContextText: String

    let defaultContextWindowTokens: Int?
    let initialMaxOutputTokens: Int?
    let isNewRule: Bool
    let usdToCnyRate: Double
    let presetChoices: [ModelRate]
    let deleteLabel: String?
    let onSave: (ModelRate) -> Void
    let onDelete: (() -> Void)?

    init(
        initialRate: ModelRate,
        initialCustomContextWindowTokens: Int?,
        defaultContextWindowTokens: Int?,
        isNewRule: Bool,
        usdToCnyRate: Double,
        presetChoices: [ModelRate],
        deleteLabel: String?,
        onSave: @escaping (ModelRate) -> Void,
        onDelete: (() -> Void)?
    ) {
        _pattern = State(initialValue: initialRate.pattern)
        _displayName = State(initialValue: initialRate.displayName)
        _provider = State(initialValue: initialRate.provider)
        _inputPerM = State(initialValue: initialRate.inputPerMillion)
        _outputPerM = State(initialValue: initialRate.outputPerMillion)
        _cacheWritePerM = State(initialValue: initialRate.cacheWritePerMillion)
        _cacheReadPerM = State(initialValue: initialRate.cacheReadPerMillion)
        _customContextText = State(
            initialValue: initialCustomContextWindowTokens.map { TokenFormatter.contextWindow($0) } ?? ""
        )
        self.defaultContextWindowTokens = defaultContextWindowTokens
        self.initialMaxOutputTokens = initialRate.maxOutputTokens
        self.isNewRule = isNewRule
        self.usdToCnyRate = usdToCnyRate
        self.presetChoices = presetChoices
        self.deleteLabel = deleteLabel
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        let sampleUSD = max(0, inputPerM) + max(0, outputPerM) + 5.0 * max(0, cacheReadPerM)
        let sampleCNY = sampleUSD * usdToCnyRate

        VStack(spacing: 0) {
            // Sheet Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(NativePalette.accent(for: colorScheme).opacity(0.16))
                    Image(systemName: "slider.horizontal.3")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(NativePalette.accent(for: colorScheme))
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(isNewRule ? "添加模型定价" : "编辑模型定价 · \(displayName.isEmpty ? pattern : displayName)")
                        .font(.headline)
                        .lineLimit(1)
                    Text("支持 4 位小数子分精度（USD / 1M Tokens），保存后立即重算全站费用")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !presetChoices.isEmpty {
                    Menu {
                        ForEach(presetChoices.prefix(30)) { preset in
                            Button("\(preset.displayName) (\(PricingCatalog.formatRateUSD(preset.inputPerMillion)) / \(PricingCatalog.formatRateUSD(preset.outputPerMillion)))") {
                                if isNewRule {
                                    pattern = preset.pattern
                                    displayName = preset.displayName
                                }
                                provider = preset.provider
                                inputPerM = preset.inputPerMillion
                                outputPerM = preset.outputPerMillion
                                cacheWritePerM = preset.cacheWritePerMillion
                                cacheReadPerM = preset.cacheReadPerMillion
                            }
                        }
                    } label: {
                        Label("套用预设", systemImage: "wand.and.stars")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.5)

            Form {
                Section("模型标识") {
                    TextField("Model ID / 匹配前缀（如 claude-opus-4-6）", text: $pattern)
                        .font(.callout.monospaced())
                        .disabled(!isNewRule)
                        .onChange(of: pattern) { _, newVal in
                            if isNewRule {
                                provider = ModelProviderGroup.infer(from: newVal)
                            }
                        }

                    TextField("显示名称（如 Claude Opus 4.6）", text: $displayName)

                    Picker("厂商分组", selection: $provider) {
                        ForEach(ModelProviderGroup.allCases) { group in
                            Text(group.rawValue).tag(group)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("上下文 / 压缩上限")
                            Spacer()
                            TextField(
                                defaultContextWindowTokens.map { "自动（\(TokenFormatter.contextWindow($0))）" } ?? "自动（如 512K）",
                                text: $customContextText
                            )
                            .textFieldStyle(.roundedBorder)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 132)
                        }
                        HStack(spacing: 5) {
                            Spacer()
                            quickPresetButton("自动") { customContextText = "" }
                            quickPresetButton("200K") { customContextText = "200K" }
                            quickPresetButton("256K") { customContextText = "256K" }
                            quickPresetButton("400K") { customContextText = "400K" }
                            quickPresetButton("512K") { customContextText = "512K" }
                            quickPresetButton("1M") { customContextText = "1M" }
                        }
                    }
                }

                Section {
                    rateRow(title: "输入单价 (Input / 1M)", value: $inputPerM)
                    rateRow(title: "输出单价 (Output / 1M)", value: $outputPerM)

                    VStack(alignment: .leading, spacing: 5) {
                        rateRow(title: "缓存写入 (Cache Write / 1M)", value: $cacheWritePerM)
                        HStack(spacing: 6) {
                            Spacer()
                            quickPresetButton("1.25× 输入 (Claude)") {
                                cacheWritePerM = round4(inputPerM * 1.25)
                            }
                            quickPresetButton("1.0× 输入 (标准)") {
                                cacheWritePerM = round4(inputPerM)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        rateRow(title: "缓存读取 (Cache Read / 1M)", value: $cacheReadPerM)
                        HStack(spacing: 6) {
                            Spacer()
                            quickPresetButton("0.1× 输入") {
                                cacheReadPerM = round4(inputPerM * 0.1)
                            }
                            quickPresetButton("0.25× 输入") {
                                cacheReadPerM = round4(inputPerM * 0.25)
                            }
                            quickPresetButton("0.5× 输入") {
                                cacheReadPerM = round4(inputPerM * 0.5)
                            }
                        }
                    }
                } header: {
                    Text("单价配置（USD / 1M Tokens）")
                } footer: {
                    Text(String(format: "示例估算（1M 输入 + 1M 输出 + 5M 缓存读）：$%.2f USD ≈ ¥%.2f CNY", sampleUSD, sampleCNY))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            Divider().opacity(0.5)

            HStack {
                if let onDelete, let deleteLabel {
                    Button(deleteLabel, role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                    .glassButton()
                }
                Spacer()
                Button("取消") { dismiss() }
                    .glassButton()
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    let trimmedId = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedId.isEmpty else { return }
                    let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let parsedCustomCtx = PricingCatalog.parseContextWindowInput(customContextText)
                    onSave(
                        ModelRate(
                            pattern: trimmedId,
                            displayName: trimmedName.isEmpty ? trimmedId : trimmedName,
                            provider: provider,
                            inputPerMillion: max(0, inputPerM),
                            cacheReadPerMillion: max(0, cacheReadPerM),
                            cacheWritePerMillion: max(0, cacheWritePerM),
                            outputPerMillion: max(0, outputPerM),
                            source: .custom,
                            contextWindowTokens: parsedCustomCtx,
                            maxOutputTokens: initialMaxOutputTokens
                        )
                    )
                    dismiss()
                }
                .glassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
                .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
        }
        .frame(width: 500, height: 550)
    }

    private func rateRow(title: String, value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("$")
                .foregroundStyle(.secondary)
            TextField("0", value: value, format: .number.precision(.fractionLength(0...4)))
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 96)
        }
    }

    private func quickPresetButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(NativePalette.innerTileFill(for: colorScheme), in: Capsule())
            .buttonStyle(.plain)
    }

    private func round4(_ v: Double) -> Double {
        (max(0, v) * 10_000).rounded() / 10_000
    }
}
