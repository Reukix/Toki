import RetokenCore
import SwiftUI

private enum RequestSortColumn: String, CaseIterable {
    case time
    case input
    case contextFill
    case output
    case cacheHit
    case cost
    case ttft
    case duration
    case speed
}

private struct RequestsFilteredSummary: Equatable {
    var count: Int = 0
    var usage: TokenUsage = .zero
    var costUSD: Double = 0
    var avgTTFT: Double? = nil
    var avgSpeed: Double? = nil
}

struct RequestsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedAgent: AgentSource? = nil
    @State private var selectedModel: String? = nil
    @State private var searchQuery: String = ""
    @State private var sortColumn: RequestSortColumn = .time
    @State private var sortAscending: Bool = false
    @State private var expandedRecordId: String? = nil
    @State private var visibleLimit: Int = 200
    @State private var copiedRecordId: String? = nil
    @State private var showModelPicker: Bool = false
    @FocusState private var isSearchFocused: Bool

    // Cached filtered rows & summary so mouse hover / row expand NEVER re-sorts 2,000+ rows!
    @State private var cachedRows: [RequestLogRecord] = []
    @State private var cachedSummary = RequestsFilteredSummary()
    @State private var cachedModelCounts: [String: Int] = [:]

    private var ledger: RequestsLedgerSnapshot { appState.requestsLedger }
    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }
    private var muted: Color { NativePalette.mutedCaption(for: colorScheme) }
    private var subtle: Color { NativePalette.subtleCaption(for: colorScheme) }

    private var ledgerSignature: String {
        let customCtxSig = appState.pricing.customRates
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.contextWindowTokens ?? 0)" }
            .joined(separator: ",")
        let firstCtx = ledger.records.first?.contextWindowLimit ?? 0
        let lastCtx = ledger.records.last?.contextWindowLimit ?? 0
        return "\(appState.requestsLedgerVersion)|\(ledger.records.count)|\(ledger.totalUsage.totalTokens)|\(Int((ledger.totalCostUSD * 1000).rounded()))|\(ledger.records.first?.id ?? "")|\(firstCtx)|\(lastCtx)|\(customCtxSig)"
    }

    private static func compareComparable<T: Comparable>(_ lhs: T, _ rhs: T, ascending: Bool) -> ComparisonResult {
        if lhs == rhs { return .orderedSame }
        return (ascending ? lhs < rhs : lhs > rhs) ? .orderedAscending : .orderedDescending
    }

    private static func compareOptionalDouble(_ lhs: Double?, _ rhs: Double?, ascending: Bool) -> ComparisonResult {
        let lVal = lhs.flatMap { $0.isFinite ? $0 : nil }
        let rVal = rhs.flatMap { $0.isFinite ? $0 : nil }
        switch (lVal, rVal) {
        case let (l?, r?):
            if l == r { return .orderedSame }
            return (ascending ? l < r : l > r) ? .orderedAscending : .orderedDescending
        case (_?, nil):
            return .orderedAscending // non-nil always before nil
        case (nil, _?):
            return .orderedDescending // nil always last
        case (nil, nil):
            return .orderedSame
        }
    }

    private func recomputeFilteredState() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base: [RequestLogRecord]
        if selectedAgent == nil && selectedModel == nil && q.isEmpty {
            base = ledger.records
        } else {
            base = ledger.records.filter { rec in
                if let agent = selectedAgent, rec.source != agent { return false }
                if let model = selectedModel, rec.displayModel != model { return false }
                if !q.isEmpty {
                    let hit = rec.displayModel.lowercased().contains(q)
                        || rec.rawModel.lowercased().contains(q)
                        || rec.projectName.lowercased().contains(q)
                        || rec.sessionTitle.lowercased().contains(q)
                        || rec.source.displayName.lowercased().contains(q)
                    if !hit { return false }
                }
                return true
            }
        }

        let sorted: [RequestLogRecord]
        if sortColumn == .time && !sortAscending {
            sorted = base
        } else {
            let asc = sortAscending
            let col = sortColumn
            sorted = base.sorted { lhs, rhs in
                let cmp: ComparisonResult
                switch col {
                case .time:
                    cmp = Self.compareComparable(lhs.timestamp, rhs.timestamp, ascending: asc)
                case .input:
                    cmp = Self.compareComparable(lhs.usage.totalInputTokens, rhs.usage.totalInputTokens, ascending: asc)
                case .contextFill:
                    cmp = Self.compareOptionalDouble(lhs.contextFillRatio, rhs.contextFillRatio, ascending: asc)
                case .output:
                    cmp = Self.compareComparable(lhs.usage.outputTokens, rhs.usage.outputTokens, ascending: asc)
                case .cacheHit:
                    cmp = Self.compareOptionalDouble(lhs.usage.cacheHitRate, rhs.usage.cacheHitRate, ascending: asc)
                case .cost:
                    cmp = Self.compareOptionalDouble(lhs.costUSD, rhs.costUSD, ascending: asc)
                case .ttft:
                    cmp = Self.compareOptionalDouble(lhs.ttftSeconds, rhs.ttftSeconds, ascending: asc)
                case .duration:
                    cmp = Self.compareOptionalDouble(lhs.durationSeconds, rhs.durationSeconds, ascending: asc)
                case .speed:
                    cmp = Self.compareOptionalDouble(lhs.outputTokensPerSecond, rhs.outputTokensPerSecond, ascending: asc)
                }
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                return lhs.id < rhs.id
            }
        }

        cachedRows = sorted

        var counts: [String: Int] = [:]
        for r in ledger.records {
            if let agent = selectedAgent, r.source != agent { continue }
            counts[r.displayModel, default: 0] += 1
        }
        cachedModelCounts = counts

        if selectedAgent == nil && selectedModel == nil && q.isEmpty {
            cachedSummary = RequestsFilteredSummary(
                count: ledger.records.count,
                usage: ledger.totalUsage,
                costUSD: ledger.totalCostUSD,
                avgTTFT: ledger.averageTTFTSeconds,
                avgSpeed: ledger.averageSpeedTokPerSec
            )
            return
        }

        var usage = TokenUsage.zero
        var cost = 0.0
        var ttftSum = 0.0
        var ttftCount = 0
        var spdTokens = 0.0
        var spdSec = 0.0
        for r in sorted {
            usage += r.usage
            cost += r.costUSD
            if let t = r.ttftSeconds {
                ttftSum += t
                ttftCount += 1
            }
            if r.outputTokensPerSecond != nil {
                let d = r.decodeDurationSeconds ?? r.durationSeconds ?? 0
                if d > 0 {
                    spdTokens += Double(r.usage.outputTokens)
                    spdSec += d
                }
            }
        }
        cachedSummary = RequestsFilteredSummary(
            count: sorted.count,
            usage: usage,
            costUSD: cost,
            avgTTFT: ttftCount > 0 ? ttftSum / Double(ttftCount) : nil,
            avgSpeed: spdSec > 0 ? spdTokens / spdSec : nil
        )
    }

    var body: some View {
        let rows = cachedRows
        let visibleRows = Array(rows.prefix(visibleLimit))
        let summary = cachedSummary

        GeometryReader { geo in
            let availWidth = geo.size.width - 48
            let showProjectCol = availWidth >= 1000
            let showContextCol = availWidth >= 850
            let showTTFTCol = availWidth >= 780

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    topSummaryAndControlsBar(summary: summary, currentRows: rows)
                    agentSegmentStrip
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 12)

                // Main Request Table Card
                VStack(spacing: 0) {
                    tableHeaderRow(
                        showProjectCol: showProjectCol,
                        showContextCol: showContextCol,
                        showTTFTCol: showTTFTCol
                    )

                    Divider()
                        .opacity(colorScheme == .dark ? 0.16 : 0.25)

                    if rows.isEmpty {
                        emptyRequestsState
                    } else {
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(visibleRows) { record in
                                    RequestLedgerRowView(
                                        record: record,
                                        pricing: appState.pricing,
                                        isExpanded: expandedRecordId == record.id,
                                        showProjectCol: showProjectCol,
                                        showContextCol: showContextCol,
                                        showTTFTCol: showTTFTCol,
                                        colorScheme: colorScheme,
                                        onToggleExpand: {
                                            expandedRecordId = (expandedRecordId == record.id) ? nil : record.id
                                        },
                                        detailContent: {
                                            requestDetailDrawer(record)
                                        }
                                    )
                                }

                                if rows.count > visibleRows.count {
                                    loadMoreFooter(showing: visibleRows.count, total: rows.count)
                                }
                            }
                            .padding(.bottom, 14)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(colorScheme == .dark ? Color(hex: 0x1A1C24) : Color.white.opacity(0.92))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08),
                            lineWidth: 0.75
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            appState.ensureRequestsLedgerLoaded()
            applyPendingDrilldownIfNeeded()
            recomputeFilteredState()
        }
        .onChange(of: appState.pendingRequestsResetToken) { _, _ in
            applyPendingDrilldownIfNeeded()
            recomputeFilteredState()
        }
        .onChange(of: ledgerSignature) { _, _ in
            applyPendingDrilldownIfNeeded()
            recomputeFilteredState()
        }
        .onChange(of: selectedAgent) { _, _ in
            visibleLimit = 200
            recomputeFilteredState()
        }
        .onChange(of: selectedModel) { _, _ in
            visibleLimit = 200
            recomputeFilteredState()
        }
        .onChange(of: searchQuery) { _, _ in
            visibleLimit = 200
            recomputeFilteredState()
        }
        .onChange(of: sortColumn) { _, _ in recomputeFilteredState() }
        .onChange(of: sortAscending) { _, _ in recomputeFilteredState() }
        .onChange(of: appState.timeRange) { _, _ in
            visibleLimit = 200
            expandedRecordId = nil
        }
        .onChange(of: appState.customDateRange) { _, _ in
            guard appState.timeRange == .custom else { return }
            visibleLimit = 200
            expandedRecordId = nil
        }
        .background {
            Button("") {
                guard appState.selectedTab == .requests else { return }
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
        }
    }

    private func applyPendingDrilldownIfNeeded() {
        let pendingAgent = appState.pendingRequestsAgentFilter
        let pendingModel = appState.pendingRequestsModelFilter
        guard pendingAgent != nil || pendingModel != nil else { return }

        if let pendingAgent {
            appState.pendingRequestsAgentFilter = nil
            selectedAgent = pendingAgent
            expandedRecordId = nil
            visibleLimit = 200
        }

        if let targetModel = pendingModel, !targetModel.isEmpty {
            expandedRecordId = nil
            visibleLimit = 200
            if let exact = ledger.availableModels.first(where: { $0.caseInsensitiveCompare(targetModel) == .orderedSame }) {
                selectedModel = exact
                searchQuery = ""
                appState.pendingRequestsModelFilter = nil
            } else if let matchedRecord = ledger.records.first(where: {
                $0.rawModel.caseInsensitiveCompare(targetModel) == .orderedSame
                    || $0.displayModel.caseInsensitiveCompare(targetModel) == .orderedSame
            }) {
                selectedModel = matchedRecord.displayModel
                searchQuery = ""
                appState.pendingRequestsModelFilter = nil
            } else if appState.isRequestsLedgerReadyForCurrentRange {
                selectedModel = nil
                searchQuery = targetModel
                appState.pendingRequestsModelFilter = nil
            } else {
                // Keep pendingModel until the async ledger for the active range finishes loading
                selectedModel = nil
                searchQuery = targetModel
            }
        } else {
            appState.pendingRequestsModelFilter = nil
            selectedModel = nil
            searchQuery = ""
        }
    }

    // MARK: - Top Telemetry Strip + Filters (Matching Magpie Top Line)

    private func topSummaryAndControlsBar(
        summary: RequestsFilteredSummary,
        currentRows: [RequestLogRecord]
    ) -> some View {
        @Bindable var state = appState

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                TimeRangeSelectorBar(
                    timeRange: $state.timeRange,
                    customDateRange: appState.customDateRange,
                    active7DayCycle: appState.activePrimary7DayCycleRange(),
                    onApplyCustomRange: { appState.applyCustomDateRange($0) }
                )

                // Compact Search Input (⌘F shortcut)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(isSearchFocused ? accentColor : subtle)
                    TextField("搜索模型 / 项目 / 会话", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($isSearchFocused)
                        .frame(width: 150)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(subtle)
                        }
                        .buttonStyle(.plain)
                    } else if !isSearchFocused {
                        Text("⌘F")
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(subtle.opacity(0.8))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isSearchFocused
                                ? accentColor.opacity(0.65)
                                : (colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)),
                            lineWidth: isSearchFocused ? 1.0 : 0.65
                        )
                )

                // Model Filter Popover Button (pure SwiftUI so icon size is strictly 13pt and every dropdown item shows its real AI icon)
                Button {
                    showModelPicker.toggle()
                } label: {
                    HStack(spacing: 6) {
                        if let model = selectedModel {
                            ModelBrandIconView(model: model, size: 13)
                        } else if let agent = selectedAgent {
                            AgentLogoView(source: agent, size: 13)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(accentColor)
                                .frame(width: 13, height: 13)
                        }
                        Text(selectedModel ?? "全部模型")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(subtle)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                selectedModel != nil
                                    ? accentColor.opacity(colorScheme == .dark ? 0.16 : 0.12)
                                    : (colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.045))
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                selectedModel != nil
                                    ? accentColor.opacity(0.42)
                                    : (colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)),
                                lineWidth: 0.65
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showModelPicker, arrowEdge: .bottom) {
                    modelPickerPopoverContent
                }

                Spacer(minLength: 8)

                // Export CSV
                Button {
                    let csv = RequestsLedgerSnapshot.exportCSV(records: currentRows, pricing: appState.pricing)
                    let fileTag: String = {
                        if let custom = appState.activeCustomDateRange {
                            return "custom-\(custom.fileStamp())"
                        }
                        let df = DateFormatter()
                        df.dateFormat = "yyyyMMdd-HHmm"
                        return "\(appState.timeRange.rawValue)-\(df.string(from: Date()))"
                    }()
                    _ = SystemActions.saveTextFile(
                        defaultName: "toki-requests-\(fileTag).csv",
                        content: csv
                    )
                } label: {
                    Label("导出 CSV", systemImage: "square.and.arrow.up")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .glassButton()
                .controlSize(.small)
                .disabled(currentRows.isEmpty)
            }

            // Magpie-Style Dense Monospaced Telemetry Line
            HStack(spacing: 6) {
                Text("\(TokenFormatter.compact(summary.count)) 个请求")
                    .foregroundStyle(.primary.opacity(0.85))
                Text("·").foregroundStyle(subtle)
                Text("输入 \(TokenFormatter.compact(summary.usage.inputTokens))")
                Text("·").foregroundStyle(subtle)
                Text("输出 \(TokenFormatter.compact(summary.usage.outputTokens))")
                Text("·").foregroundStyle(subtle)
                Text("缓存写入 \(TokenFormatter.compact(summary.usage.cacheWriteTokens))")
                Text("·").foregroundStyle(subtle)
                Text("缓存读取 \(TokenFormatter.compact(summary.usage.cacheReadTokens))")

                if let avgTTFT = summary.avgTTFT {
                    Text("·").foregroundStyle(subtle)
                    Text("均首字 \(formatLatency(avgTTFT))")
                }
                if let avgSpd = summary.avgSpeed {
                    Text("·").foregroundStyle(subtle)
                    Text("均速 \(formatSpeed(avgSpd))")
                }

                Spacer(minLength: 8)

                Text("估算费用 \(appState.pricing.formatCost(usd: summary.costUSD))")
                    .foregroundStyle(costColor)
            }
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(muted)
            .lineLimit(1)
        }
    }

    // MARK: - Model Filter Popover (Guaranteed 14pt Real AI Brand Icons)

    private var modelPickerPopoverContent: some View {
        let models = ledger.availableModels.filter { model in
            selectedAgent == nil || (cachedModelCounts[model] ?? 0) > 0
        }
        let totalInScope = selectedAgent == nil
            ? ledger.records.count
            : cachedModelCounts.values.reduce(0, +)

        return VStack(alignment: .leading, spacing: 2) {
            modelPickerRow(
                title: "全部模型",
                modelForIcon: nil,
                count: totalInScope,
                isSelected: selectedModel == nil
            ) {
                selectedModel = nil
                showModelPicker = false
            }

            if !models.isEmpty {
                Divider()
                    .opacity(0.25)
                    .padding(.vertical, 3)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(models, id: \.self) { model in
                            modelPickerRow(
                                title: model,
                                modelForIcon: model,
                                count: cachedModelCounts[model] ?? 0,
                                isSelected: selectedModel == model
                            ) {
                                selectedModel = model
                                showModelPicker = false
                            }
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .padding(8)
        .frame(width: 248)
    }

    private func modelPickerRow(
        title: String,
        modelForIcon: String?,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let modelForIcon {
                    ModelBrandIconView(model: modelForIcon, size: 14)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 14, height: 14)
                }

                Text(title)
                    .font(modelForIcon != nil ? .system(size: 12, design: .monospaced) : .system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                if count > 0 {
                    Text(TokenFormatter.compact(count))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(subtle)
                }

                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(accentColor)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? accentColor.opacity(colorScheme == .dark ? 0.16 : 0.12) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Magpie-Style Top Agent Segment Tabs (With Crisp Bottom Accent Indicator)

    private var agentSegmentStrip: some View {
        let agentTabs = ledger.byAgent
        let totalTokens = ledger.totalUsage.totalTokens

        return HStack(spacing: 0) {
            agentTabCell(
                title: "全部请求",
                source: nil,
                count: ledger.records.count,
                tokens: totalTokens,
                costUSD: ledger.totalCostUSD,
                isSelected: selectedAgent == nil
            ) {
                selectedAgent = nil
            }

            ForEach(agentTabs) { item in
                Rectangle()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.075))
                    .frame(width: 1)

                agentTabCell(
                    title: item.source.displayName,
                    source: item.source,
                    count: item.requestCount,
                    tokens: item.totalTokens,
                    costUSD: item.totalCostUSD,
                    isSelected: selectedAgent == item.source
                ) {
                    selectedAgent = (selectedAgent == item.source) ? nil : item.source
                }
            }
        }
        .frame(height: 76)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(colorScheme == .dark ? Color(hex: 0x1A1C24) : Color.white.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08),
                    lineWidth: 0.75
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func agentTabCell(
        title: String,
        source: AgentSource?,
        count: Int,
        tokens: Int,
        costUSD: Double,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if let source {
                        AgentLogoView(source: source, size: 13)
                    }
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.primary : muted)
                        .lineLimit(1)
                    Spacer()
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(TokenFormatter.compact(count))
                        .font(.system(size: 20, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.76))
                    Text("请求")
                        .font(.system(size: 11.5))
                        .foregroundStyle(muted)
                }

                HStack(spacing: 6) {
                    Text("\(TokenFormatter.compact(tokens)) token")
                    Text("·").foregroundStyle(subtle)
                    Text(appState.pricing.formatCost(usd: costUSD))
                        .foregroundStyle(isSelected ? costColor : subtle)
                }
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(subtle)
                .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? (colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.04))
                    : Color.clear
            )
            .overlay(alignment: .bottom) {
                if isSelected {
                    Rectangle()
                        .fill(source?.accentColor ?? accentColor)
                        .frame(height: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Table Header & Rows

    private func tableHeaderRow(showProjectCol: Bool, showContextCol: Bool, showTTFTCol: Bool) -> some View {
        HStack(spacing: 8) {
            sortableHeader("时间", column: .time, width: 72, alignment: .leading)
            Text("工具")
                .frame(width: 102, alignment: .leading)
            Text("模型")
                .frame(width: showProjectCol ? 190 : 164, alignment: .leading)

            if showProjectCol {
                Text("项目 · 会话")
                    .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 4)
            }

            sortableHeader("输入", column: .input, width: 58, alignment: .trailing)
            if showContextCol {
                sortableHeader("上下文", column: .contextFill, width: 58, alignment: .trailing)
            }
            sortableHeader("输出", column: .output, width: 52, alignment: .trailing)
            sortableHeader("缓存命中率", column: .cacheHit, width: 68, alignment: .trailing)
            sortableHeader("费用", column: .cost, width: 64, alignment: .trailing)

            if showTTFTCol {
                sortableHeader("首字耗时", column: .ttft, width: 64, alignment: .trailing)
            }

            sortableHeader("耗时", column: .duration, width: 60, alignment: .trailing)
            sortableHeader("速度", column: .speed, width: 86, alignment: .trailing)

            Text("状态")
                .frame(width: 50, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(subtle)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(colorScheme == .dark ? Color.white.opacity(0.025) : Color.black.opacity(0.02))
    }

    private func sortableHeader(
        _ title: String,
        column: RequestSortColumn,
        width: CGFloat,
        alignment: Alignment
    ) -> some View {
        let isActive = sortColumn == column
        return Button {
            if sortColumn == column {
                sortAscending.toggle()
            } else {
                sortColumn = column
                sortAscending = false
            }
        } label: {
            HStack(spacing: 2.5) {
                if alignment == .trailing { Spacer(minLength: 0) }
                Text(title)
                    .foregroundStyle(isActive ? Color.primary : subtle)
                if isActive {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(accentColor)
                }
                if alignment == .leading { Spacer(minLength: 0) }
            }
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Inline Expanded Request Detail Inspector

    private func requestDetailDrawer(_ record: RequestLogRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Row 1: Session & Model Context + Quick Jump
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(record.sessionTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if record.isSubagent {
                            Text("子代理")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(accentColor.opacity(0.14), in: Capsule())
                        }
                    }

                    HStack(spacing: 8) {
                        Text("完整时间：\(fullTimestampWithSeconds(record.timestamp))")
                        Text("·").foregroundStyle(subtle)
                        Text("原始模型：\(record.rawModel)")
                            .font(.system(size: 11, design: .monospaced))
                        if let effort = record.reasoningEffort {
                            Text("·").foregroundStyle(subtle)
                            Text("推理强度：\(effort)")
                        }
                        if let path = record.projectPath, !path.isEmpty {
                            Text("·").foregroundStyle(subtle)
                            Text(path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(muted)
                }

                Spacer(minLength: 10)

                Button {
                    let summaryText = buildCopySummary(for: record)
                    SystemActions.copyToPasteboard(summaryText)
                    copiedRecordId = record.id
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        if copiedRecordId == record.id {
                            copiedRecordId = nil
                        }
                    }
                } label: {
                    Label(copiedRecordId == record.id ? "已复制" : "复制详情", systemImage: copiedRecordId == record.id ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .glassButton()
                .controlSize(.small)

                Button {
                    appState.jumpToSession(bySummaryId: record.sessionSummaryId)
                } label: {
                    Label("查看对应会话", systemImage: "arrow.up.right.square")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .glassButton(prominent: true)
                .controlSize(.small)
            }

            // Row 1.5: Context Window Fill Gauge (Magpie-inspired Inspector)
            if let limit = record.contextWindowLimit, let ratio = record.contextFillRatio {
                contextWindowInspectorBanner(record: record, limit: limit, ratio: ratio)
            }

            // Row 2: 3 Structured Telemetry Tiles (Tokens / Timing / Cost)
            HStack(alignment: .top, spacing: 12) {
                // Token Breakdown Tile
                detailTile(title: "Token 明细") {
                    detailMetricRow("新输入", TokenFormatter.exact(record.usage.inputTokens))
                    detailMetricRow("缓存读取", TokenFormatter.exact(record.usage.cacheReadTokens), valueColor: costColor)
                    detailMetricRow("缓存写入", TokenFormatter.exact(record.usage.cacheWriteTokens))
                    detailMetricRow("总输出", TokenFormatter.exact(record.usage.outputTokens))
                    if record.usage.reasoningTokens > 0 {
                        detailMetricRow("其中思考推理", TokenFormatter.exact(record.usage.reasoningTokens), valueColor: accentColor)
                    }
                    detailMetricRow("缓存命中率", formatCacheHitRate(record.usage))
                }

                // Timing Breakdown Tile
                detailTile(title: "耗时与吞吐") {
                    detailMetricRow("首字耗时", record.ttftSeconds.map { formatLatency($0) } ?? "—", valueColor: record.ttftSeconds.map { ttftColor($0) })
                    detailMetricRow("流式解码耗时", record.decodeDurationSeconds.map { formatLatency($0) } ?? "—")
                    detailMetricRow("总耗时", record.durationSeconds.map { formatLatency($0) } ?? "—", valueColor: record.durationSeconds.map { durationColor($0) })
                    detailMetricRow("输出速度", record.outputTokensPerSecond.map { formatSpeed($0) } ?? "—")

                    if let ttft = record.ttftSeconds, let total = record.durationSeconds, total > 0 {
                        let ttftRatio = min(1.0, max(0.0, ttft / total))
                        VStack(alignment: .leading, spacing: 4) {
                            GeometryReader { g in
                                HStack(spacing: 2) {
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(accentColor.opacity(0.85))
                                        .frame(width: max(4, g.size.width * ttftRatio))
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(costColor.opacity(0.9))
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .frame(height: 5)

                            HStack(spacing: 10) {
                                HStack(spacing: 4) {
                                    Circle().fill(accentColor).frame(width: 5, height: 5)
                                    Text("首字等待 \(Int((ttftRatio * 100).rounded()))%")
                                }
                                HStack(spacing: 4) {
                                    Circle().fill(costColor).frame(width: 5, height: 5)
                                    Text("流式输出 \(Int(((1 - ttftRatio) * 100).rounded()))%")
                                }
                            }
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(subtle)
                        }
                        .padding(.top, 4)
                    }
                }

                // Cost Breakdown Tile
                detailTile(title: "费用拆解") {
                    detailMetricRow("新输入费用", formatDetailedCost(record.inputCostUSD))
                    detailMetricRow("缓存读取费用", formatDetailedCost(record.cacheReadCostUSD))
                    if record.cacheWriteCostUSD > 0 {
                        detailMetricRow("缓存写入费用", formatDetailedCost(record.cacheWriteCostUSD))
                    }
                    detailMetricRow("输出费用", formatDetailedCost(record.outputCostUSD))
                    if record.cacheSavingsUSD > 0.0001 {
                        detailMetricRow("缓存已节省", "-\(formatDetailedCost(record.cacheSavingsUSD))", valueColor: costColor)
                    }
                    Divider().opacity(0.18).padding(.vertical, 2)
                    detailMetricRow("本次合计", formatDetailedCost(record.costUSD), valueColor: costColor, bold: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(
            colorScheme == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.025)
        )
    }

    private func contextWindowInspectorBanner(
        record: RequestLogRecord,
        limit: Int,
        ratio: Double
    ) -> some View {
        let totalInput = record.usage.totalInputTokens
        let cacheRead = min(totalInput, record.usage.cacheReadTokens)
        let freshAndWrite = max(0, totalInput - cacheRead)
        let remaining = max(0, limit - totalInput)
        let fillTint = RequestTelemetryFormatters.contextFillColor(ratio, scheme: colorScheme)
        let cacheShare = min(1.0, Double(cacheRead) / Double(limit))
        let freshShare = min(max(0, 1.0 - cacheShare), Double(freshAndWrite) / Double(limit))

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.split.3x1")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(fillTint)
                Text("上下文窗口占用")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.88))

                Text("\(TokenFormatter.compact(totalInput)) / \(TokenFormatter.contextWindow(limit))")
                    .font(.system(size: 11, design: .monospaced).monospacedDigit())
                    .foregroundStyle(muted)

                Spacer()

                HStack(spacing: 4) {
                    if ratio >= 0.80 {
                        Text(ratio >= 1.0 ? "超限" : "接近上限")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    Text(String(format: "%.1f%%", ratio * 100.0))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(fillTint)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(fillTint.opacity(colorScheme == .dark ? 0.16 : 0.12), in: Capsule())
            }

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let cacheW = w * cacheShare
                let freshW = w * freshShare
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                    HStack(spacing: 1) {
                        if cacheW > 0.5 {
                            Rectangle()
                                .fill(costColor.opacity(0.88))
                                .frame(width: max(2, cacheW))
                        }
                        if freshW > 0.5 {
                            Rectangle()
                                .fill((ratio >= 0.80 ? fillTint : accentColor).opacity(0.92))
                                .frame(width: max(2, freshW))
                        }
                    }
                    .clipShape(Capsule())
                }
            }
            .frame(height: 6)

            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Circle().fill(costColor).frame(width: 5.5, height: 5.5)
                    Text("缓存命中 \(TokenFormatter.compact(cacheRead))")
                }
                HStack(spacing: 4) {
                    Circle().fill(ratio >= 0.80 ? fillTint : accentColor).frame(width: 5.5, height: 5.5)
                    Text("新增输入 \(TokenFormatter.compact(freshAndWrite))")
                }
                Spacer()
                Text(remaining > 0 ? "剩余可用 \(TokenFormatter.compact(remaining))" : "超出标准窗口 \(TokenFormatter.compact(totalInput - limit))")
                    .foregroundStyle(remaining > 0 ? subtle : fillTint)
            }
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(muted)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(NativePalette.innerTileFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    ratio >= 0.80
                        ? fillTint.opacity(0.35)
                        : NativePalette.innerTileBorder(for: colorScheme),
                    lineWidth: 0.75
                )
        )
    }

    private func detailTile<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(muted)
                .padding(.bottom, 2)
            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(NativePalette.innerTileFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(NativePalette.innerTileBorder(for: colorScheme), lineWidth: 0.65)
        )
    }

    private func detailMetricRow(_ label: String, _ value: String, valueColor: Color? = nil, bold: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11, weight: bold ? .medium : .regular))
                .foregroundStyle(bold ? Color.primary : muted)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11.5, weight: bold ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(valueColor ?? .primary.opacity(0.88))
        }
    }

    // MARK: - Load More & Empty State

    private func loadMoreFooter(showing: Int, total: Int) -> some View {
        HStack(spacing: 12) {
            Text("已显示 \(TokenFormatter.exact(showing)) / \(TokenFormatter.exact(total)) 条请求")
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(muted)

            Button("加载更多 (+200)") {
                visibleLimit += 200
            }
            .glassButton()
            .controlSize(.small)

            if total - showing <= 2000 {
                Button("显示全部") {
                    visibleLimit = total
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(accentColor)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }

    private var emptyRequestsState: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(subtle)
            Text(ledger.records.isEmpty ? "当前时间范围内暂无请求记录" : "没有符合筛选条件的请求")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            if selectedAgent != nil || selectedModel != nil || !searchQuery.isEmpty {
                Button("清除筛选条件") {
                    selectedAgent = nil
                    selectedModel = nil
                    searchQuery = ""
                }
                .glassButton()
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 64)
    }

    // MARK: - Magpie-Faithful Formatters & Color Coding (Delegated to Shared Helper)

    private func fullTimestampWithSeconds(_ date: Date) -> String {
        RequestTelemetryFormatters.fullTimestampWithSeconds(date)
    }

    private func formatCacheHitRate(_ usage: TokenUsage) -> String {
        RequestTelemetryFormatters.cacheHitRate(usage)
    }

    private func formatDetailedCost(_ usd: Double) -> String {
        RequestTelemetryFormatters.detailedCost(usd, pricing: appState.pricing)
    }

    private func formatLatency(_ seconds: Double) -> String {
        RequestTelemetryFormatters.latency(seconds)
    }

    private func formatSpeed(_ tokPerSec: Double) -> String {
        RequestTelemetryFormatters.speed(tokPerSec)
    }

    private func ttftColor(_ seconds: Double) -> Color {
        RequestTelemetryFormatters.ttftColor(seconds, scheme: colorScheme)
    }

    private func durationColor(_ seconds: Double) -> Color {
        RequestTelemetryFormatters.durationColor(seconds, scheme: colorScheme)
    }

    private func buildCopySummary(for r: RequestLogRecord) -> String {
        var parts: [String] = [
            "[\(fullTimestampWithSeconds(r.timestamp))] \(r.source.displayName) · \(r.rawModel)",
            "项目: \(r.projectName) | 会话: \(r.sessionTitle)",
            "输入: \(TokenFormatter.exact(r.usage.totalInputTokens)) (新 \(TokenFormatter.exact(r.usage.inputTokens)) / 缓读 \(TokenFormatter.exact(r.usage.cacheReadTokens)) / 缓写 \(TokenFormatter.exact(r.usage.cacheWriteTokens)))",
            "输出: \(TokenFormatter.exact(r.usage.outputTokens))" + (r.usage.reasoningTokens > 0 ? " (推理 \(TokenFormatter.exact(r.usage.reasoningTokens)))" : ""),
            "缓存命中率: \(formatCacheHitRate(r.usage)) | 费用: \(formatDetailedCost(r.costUSD))"
        ]
        if let limit = r.contextWindowLimit, let ratio = r.contextFillRatio {
            parts.append("上下文窗口: \(TokenFormatter.compact(r.usage.totalInputTokens)) / \(TokenFormatter.contextWindow(limit)) (\(String(format: "%.1f%%", ratio * 100.0)))")
        }
        var timing: [String] = []
        if let t = r.ttftSeconds { timing.append("首字 \(formatLatency(t))") }
        if let d = r.durationSeconds { timing.append("总耗时 \(formatLatency(d))") }
        if let s = r.outputTokensPerSecond { timing.append("速度 \(formatSpeed(s))") }
        if !timing.isEmpty {
            parts.append(timing.joined(separator: " | "))
        }
        return parts.joined(separator: "\n")
    }
}

// MARK: - Isolated Per-Row View (Local Hover State -> Zero Parent Re-Evaluation at 120Hz)

private struct RequestLedgerRowView<Detail: View>: View {
    let record: RequestLogRecord
    let pricing: PricingCatalog
    let isExpanded: Bool
    let showProjectCol: Bool
    let showContextCol: Bool
    let showTTFTCol: Bool
    let colorScheme: ColorScheme
    let onToggleExpand: () -> Void
    @ViewBuilder let detailContent: () -> Detail

    @State private var isHovered: Bool = false

    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }
    private var muted: Color { NativePalette.mutedCaption(for: colorScheme) }
    private var subtle: Color { NativePalette.subtleCaption(for: colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onToggleExpand) {
                HStack(spacing: 8) {
                    // 时间
                    Text(RequestTelemetryFormatters.compactTimestamp(record.timestamp))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(muted)
                        .lineLimit(1)
                        .frame(width: 72, alignment: .leading)

                    // 工具 (Agent)
                    HStack(spacing: 6) {
                        AgentLogoView(source: record.source, size: 14)
                        Text(record.source.displayName)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.86))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(width: 102, alignment: .leading)

                    // 模型 (+ 真实 AI 品牌图标 + 推理强度徽章，固定合理列宽避免产生大空白带)
                    HStack(spacing: 5.5) {
                        ModelBrandIconView(model: record.rawModel, size: 13)

                        Text(record.displayModel)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.primary.opacity(0.90))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let effort = record.reasoningEffort {
                            Text(effort)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(subtle)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.055))
                                )
                        }
                    }
                    .frame(width: showProjectCol ? 190 : 164, alignment: .leading)

                    // 项目 · 会话 (弹性吸收宽屏剩余空间，零空白浪费)
                    if showProjectCol {
                        HStack(spacing: 5) {
                            Text(record.projectName)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.74))
                                .lineLimit(1)
                                .layoutPriority(1)
                            if !record.sessionTitle.isEmpty {
                                Text("·")
                                    .font(.system(size: 11))
                                    .foregroundStyle(subtle)
                                Text(record.sessionTitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(subtle)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 4)
                    }

                    // 输入 (总输入 = 新输入 + 缓存读取 + 缓存写入，对齐 Magpie 口径)
                    Text(TokenFormatter.compact(record.usage.totalInputTokens))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.86))
                        .frame(width: 58, alignment: .trailing)

                    // 上下文占用率 (Magpie-inspired)
                    if showContextCol {
                        contextFillCell
                            .frame(width: 58, alignment: .trailing)
                    }

                    // 输出
                    Text(TokenFormatter.compact(record.usage.outputTokens))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.86))
                        .frame(width: 52, alignment: .trailing)

                    // 缓存命中率
                    Text(RequestTelemetryFormatters.cacheHitRate(record.usage))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(record.usage.cacheReadTokens > 0 ? .primary.opacity(0.78) : subtle)
                        .frame(width: 68, alignment: .trailing)

                    // 费用 (3 位小数精度)
                    Text(RequestTelemetryFormatters.requestCost(record.costUSD, pricing: pricing))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(costColor)
                        .frame(width: 64, alignment: .trailing)

                    // 首字耗时 (TTFT)
                    if showTTFTCol {
                        if let ttft = record.ttftSeconds {
                            Text(RequestTelemetryFormatters.latency(ttft))
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(RequestTelemetryFormatters.ttftColor(ttft, scheme: colorScheme))
                                .frame(width: 64, alignment: .trailing)
                        } else {
                            Text("—")
                                .font(.system(size: 12))
                                .foregroundStyle(subtle)
                                .frame(width: 64, alignment: .trailing)
                        }
                    }

                    // 总耗时
                    if let dur = record.durationSeconds {
                        Text(RequestTelemetryFormatters.latency(dur))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(RequestTelemetryFormatters.durationColor(dur, scheme: colorScheme))
                            .frame(width: 60, alignment: .trailing)
                    } else {
                        Text("—")
                            .font(.system(size: 12))
                            .foregroundStyle(subtle)
                            .frame(width: 60, alignment: .trailing)
                    }

                    // 速度 (token/秒)
                    if let spd = record.outputTokensPerSecond {
                        Text(RequestTelemetryFormatters.speed(spd))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.primary.opacity(0.82))
                            .lineLimit(1)
                            .frame(width: 86, alignment: .trailing)
                    } else {
                        Text("—")
                            .font(.system(size: 12))
                            .foregroundStyle(subtle)
                            .frame(width: 86, alignment: .trailing)
                    }

                    // 状态
                    statusCell
                        .frame(width: 50, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8.5)
                .background(
                    isExpanded
                        ? (colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.05))
                        : (isHovered
                            ? (colorScheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.028))
                            : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }

            if isExpanded {
                detailContent()
            }

            Divider()
                .opacity(colorScheme == .dark ? 0.08 : 0.14)
        }
    }

    @ViewBuilder
    private var contextFillCell: some View {
        if let ratio = record.contextFillRatio, let limit = record.contextWindowLimit {
            let tint = RequestTelemetryFormatters.contextFillColor(ratio, scheme: colorScheme)
            let clamped = min(1.0, max(0.0, ratio))
            VStack(alignment: .trailing, spacing: 2.5) {
                Text(ratio >= 0.995 ? "\(Int((ratio * 100).rounded()))%" : String(format: "%.0f%%", ratio * 100.0))
                    .font(.system(size: 11, weight: ratio >= 0.60 ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(ratio >= 0.60 ? tint : muted)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.09))
                    Capsule()
                        .fill(tint.opacity(0.88))
                        .frame(width: max(2, 42 * clamped))
                }
                .frame(width: 42, height: 3)
            }
            .help("上下文窗口占用 \(TokenFormatter.compact(record.usage.totalInputTokens)) / \(TokenFormatter.contextWindow(limit))（\(String(format: "%.1f%%", ratio * 100.0))）")
        } else {
            Text("—")
                .font(.system(size: 12))
                .foregroundStyle(subtle)
        }
    }

    private var statusCell: some View {
        let (dotColor, label): (Color, String) = {
            switch record.status {
            case "error":
                return (NativePalette.quotaColor(for: .critical, scheme: colorScheme), "失败")
            case "cancelled":
                return (NativePalette.quotaColor(for: .warning, scheme: colorScheme), "取消")
            default:
                return (NativePalette.quotaColor(for: .normal, scheme: colorScheme), "成功")
            }
        }()

        return HStack(spacing: 4.5) {
            Circle()
                .fill(dotColor)
                .frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(record.status == "success" ? muted : dotColor)
        }
    }
}

@MainActor
private enum RequestTelemetryFormatters {
    private static let todayTimeSecFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let olderMonthDayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    private static let fullSecFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func compactTimestamp(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return todayTimeSecFormatter.string(from: date)
        }
        return olderMonthDayTimeFormatter.string(from: date)
    }

    static func fullTimestampWithSeconds(_ date: Date) -> String {
        fullSecFormatter.string(from: date)
    }

    static func cacheHitRate(_ usage: TokenUsage) -> String {
        guard usage.totalInputTokens > 0 else { return "—" }
        return String(format: "%.2f%%", usage.cacheHitRate * 100.0)
    }

    static func requestCost(_ usd: Double, pricing: PricingCatalog) -> String {
        let converted = pricing.currency == .cny ? usd * pricing.usdToCnyRate : usd
        let sym = pricing.currency.symbol
        if converted == 0 { return "\(sym)0.000" }
        if converted < 0.001 { return String(format: "%@%.4f", sym, converted) }
        if converted < 1.0 { return String(format: "%@%.3f", sym, converted) }
        return String(format: "%@%.2f", sym, converted)
    }

    static func detailedCost(_ usd: Double, pricing: PricingCatalog) -> String {
        let converted = pricing.currency == .cny ? usd * pricing.usdToCnyRate : usd
        let sym = pricing.currency.symbol
        if converted == 0 { return "\(sym)0.0000" }
        if converted < 0.1 { return String(format: "%@%.4f", sym, converted) }
        if converted < 10.0 { return String(format: "%@%.3f", sym, converted) }
        return String(format: "%@%.2f", sym, converted)
    }

    static func latency(_ seconds: Double) -> String {
        if seconds < 10.0 {
            return String(format: "≈%.1f 秒", seconds)
        }
        if seconds < 60.0 {
            return String(format: "≈%.0f 秒", seconds.rounded())
        }
        let mins = Int(seconds) / 60
        let rem = Int(seconds) % 60
        return "≈\(mins)m\(rem)s"
    }

    static func speed(_ tokPerSec: Double) -> String {
        if tokPerSec >= 1000 {
            return String(format: "%.1fK token/秒", tokPerSec / 1000.0)
        }
        if tokPerSec >= 10 {
            return String(format: "%.0f token/秒", tokPerSec.rounded())
        }
        return String(format: "%.1f token/秒", tokPerSec)
    }

    static func ttftColor(_ seconds: Double, scheme: ColorScheme) -> Color {
        if seconds >= 25.0 { return NativePalette.quotaColor(for: .critical, scheme: scheme) }
        if seconds >= 10.0 { return NativePalette.quotaColor(for: .warning, scheme: scheme) }
        return scheme == .dark ? Color.white.opacity(0.74) : Color.black.opacity(0.70)
    }

    static func durationColor(_ seconds: Double, scheme: ColorScheme) -> Color {
        if seconds >= 30.0 { return NativePalette.quotaColor(for: .critical, scheme: scheme) }
        if seconds >= 10.0 { return NativePalette.quotaColor(for: .warning, scheme: scheme) }
        return NativePalette.costGreen(for: scheme)
    }

    static func contextFillColor(_ ratio: Double, scheme: ColorScheme) -> Color {
        if ratio >= 0.80 { return NativePalette.quotaColor(for: .critical, scheme: scheme) }
        if ratio >= 0.60 { return NativePalette.quotaColor(for: .warning, scheme: scheme) }
        return NativePalette.costGreen(for: scheme)
    }
}
