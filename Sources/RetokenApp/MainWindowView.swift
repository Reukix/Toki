import RetokenCore
import SwiftUI

struct MainWindowView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var chromeMetrics = WindowChromeMetrics()

    private let sidebarWidth: CGFloat = 204
    private let sidebarToggleWidth: CGFloat = 28

    private var topBarHeight: CGFloat { chromeMetrics.topBarHeight }
    private var sidebarToggleLeading: CGFloat { chromeMetrics.sidebarToggleLeadingPadding }
    private var collapsedTabLeadingReserve: CGFloat { sidebarToggleLeading + sidebarToggleWidth + 12 }

    private var topTabsOrder: [SidebarTab] {
        [.usage, .requests, .sessions, .github, .models, .skills, .settings]
    }

    var body: some View {
        // NOTE: MainWindowView intentionally observes ONLY `isSidebarVisible` and `selectedTab`.
        // Sidebar metrics & top-right refresh spinner live in isolated child views so background scans
        // NEVER trigger a full-window re-render or disturb the active tab!
        HStack(spacing: 0) {
            if appState.isSidebarVisible {
                MagpieSidebarContainer(
                    topBarHeight: topBarHeight,
                    leadingReserveWidth: sidebarToggleLeading + sidebarToggleWidth + 8,
                    colorScheme: colorScheme
                )
                .frame(width: sidebarWidth)

                Rectangle()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.075))
                    .frame(width: 1)
                    .ignoresSafeArea(edges: .top)
            }

            // Detail Area (single active tab — zero hidden NSScrollView/Chart compositor overdraw!)
            VStack(spacing: 0) {
                detailTopBar

                tabContentView(for: appState.selectedTab)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NativePalette.windowCanvas(for: colorScheme))
        }
        .overlay(alignment: .topLeading) {
            // Single permanent sidebar toggle pinned right beside macOS traffic lights:
            // never moves, duplicates, or drops clicks when toggling the sidebar.
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: sidebarToggleLeading, height: 1)
                    .allowsHitTesting(false)

                MagpieChromeIconButton(
                    systemName: "sidebar.left",
                    helpText: appState.isSidebarVisible ? "收起侧边栏 (⌃⌘S)" : "展开侧边栏 (⌃⌘S)",
                    colorScheme: colorScheme,
                    action: toggleSidebar
                )
            }
            .frame(height: topBarHeight)
        }
        .overlay {
            if appState.isCommandPalettePresented {
                CommandPaletteOverlay()
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .ignoresSafeArea(edges: .top)
        .translucentWindowBackdrop { metrics in
            chromeMetrics = metrics
        }
    }

    @ViewBuilder
    private func tabContentView(for tab: SidebarTab) -> some View {
        switch tab {
        case .usage:
            UsageDashboardView()
        case .requests:
            RequestsView()
        case .sessions:
            SessionsView()
        case .github:
            GitHubView()
        case .skills:
            SkillsView()
        case .models:
            ModelsPricingView()
        case .settings:
            SettingsView()
        }
    }

    private func toggleSidebar() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            appState.isSidebarVisible.toggle()
        }
    }

    // MARK: - Seamless Magpie Top Bar (Matches Reference Image 2 Exactly When Sidebar Is Collapsed)
    private var detailTopBar: some View {
        let rightControlsTotalWidth: CGFloat = 104 // 28 + 4 + 28 + 4 + 28 + 12 trailing
        let leftBalanceWidth = max(0, rightControlsTotalWidth - collapsedTabLeadingReserve)
        let rightBalanceWidth = max(0, collapsedTabLeadingReserve - rightControlsTotalWidth)

        return HStack(spacing: 0) {
            if !appState.isSidebarVisible {
                Color.clear
                    .frame(width: collapsedTabLeadingReserve, height: topBarHeight)
                    .allowsHitTesting(false)

                if leftBalanceWidth > 0 {
                    WindowDragSurface()
                        .frame(width: leftBalanceWidth, height: topBarHeight)
                }

                WindowDragSurface()
                    .frame(minWidth: 8, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(0)

                MagpieTopTabBar(
                    items: topTabsOrder,
                    selection: Binding(
                        get: { appState.selectedTab },
                        set: { newTab in
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                appState.selectedTab = newTab
                            }
                        }
                    ),
                    colorScheme: colorScheme
                )
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)

                WindowDragSurface()
                    .frame(minWidth: 8, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(0)

                if rightBalanceWidth > 0 {
                    WindowDragSurface()
                        .frame(width: rightBalanceWidth, height: topBarHeight)
                }
            } else {
                WindowDragSurface()
                    .frame(minWidth: 16, maxWidth: .infinity, maxHeight: .infinity)
            }

            TopBarTrailingActions(colorScheme: colorScheme)
                .padding(.trailing, 12)
        }
        .frame(height: topBarHeight)
        .frame(maxWidth: .infinity)
        .background(NativePalette.windowCanvas(for: colorScheme))
    }
}

/// Isolated top-right action buttons so `isScanning` / sync spinners never invalidate `MainWindowView` or active tabs.
private struct TopBarTrailingActions: View {
    @Environment(AppState.self) private var appState
    let colorScheme: ColorScheme

    private var isActiveRefreshing: Bool {
        appState.isScanning
            || (appState.selectedTab == .github && appState.isSyncingGitHub)
            || (appState.selectedTab == .skills && appState.isScanningSkills)
            || (appState.selectedTab == .models && appState.isSyncingExchangeRate)
    }

    var body: some View {
        HStack(spacing: 4) {
            MagpieChromeIconButton(
                systemName: "magnifyingglass",
                helpText: "全局命令面板与全文搜索 (⌘K)",
                colorScheme: colorScheme
            ) {
                appState.isCommandPalettePresented.toggle()
            }

            MagpieChromeIconButton(
                systemName: appState.appearance.symbolName,
                helpText: "外观：\(appState.appearance.label)（点击切换）",
                colorScheme: colorScheme
            ) {
                appState.cycleAppearance()
            }

            MagpieChromeIconButton(
                systemName: "arrow.clockwise",
                helpText: appState.selectedTab == .github
                    ? "同步 GitHub 与本地数据 (⌘R)"
                    : (appState.selectedTab == .skills ? "重新扫描本地工具（Skills / 插件 / MCP） (⌘R)" : "刷新本地日志 (⌘R)"),
                isSpinning: isActiveRefreshing,
                colorScheme: colorScheme
            ) {
                Task { await appState.refreshActiveContext() }
            }
        }
    }
}

/// Isolated sidebar container observing badge counts & status footer without invalidating the detail pane.
private struct MagpieSidebarContainer: View {
    @Environment(AppState.self) private var appState
    let topBarHeight: CGFloat
    let leadingReserveWidth: CGFloat
    let colorScheme: ColorScheme

    var body: some View {
        MagpieSidebarView(
            selectedTab: Binding(
                get: { appState.selectedTab },
                set: { newTab in
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        appState.selectedTab = newTab
                    }
                }
            ),
            requestCount: appState.rangeAllAgentsSnapshot.turnCount,
            sessionCount: appState.sessionCount(for: nil),
            hasUrgentQuota: appState.mostUrgentQuotaAlert != nil,
            useDemoData: appState.useDemoData,
            isScanning: appState.isScanning,
            liveSpeed: appState.todaySnapshot.speedStats,
            lastScannedAt: appState.lastScannedAt,
            topBarHeight: topBarHeight,
            leadingReserveWidth: leadingReserveWidth,
            colorScheme: colorScheme,
            onRefresh: {
                Task { await appState.refreshActiveContext() }
            }
        )
    }
}

// MARK: - Magpie Clean Text-Only Horizontal Tab Bar (Reference Image 2)

private struct MagpieTopTabBar: View {
    let items: [SidebarTab]
    @Binding var selection: SidebarTab
    let colorScheme: ColorScheme

    @State private var hoveredTab: SidebarTab? = nil

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { tab in
                let isSelected = selection == tab
                let isHovered = hoveredTab == tab && !isSelected

                Button {
                    selection = tab
                } label: {
                    ZStack {
                        // Reserve bold/medium width so switching tabs never causes 1px horizontal jitter or truncation.
                        Text(tab.title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .hidden()

                        Text(tab.title)
                            .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(
                                isSelected
                                    ? Color.primary
                                    : (isHovered
                                        ? Color.primary.opacity(0.85)
                                        : (colorScheme == .dark ? Color.white.opacity(0.56) : Color.black.opacity(0.54)))
                            )
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        colorScheme == .dark
                                            ? Color.white.opacity(0.11)
                                            : Color.black.opacity(0.08)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(
                                                colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06),
                                                lineWidth: 0.5
                                            )
                                    )
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        colorScheme == .dark
                                            ? Color.white.opacity(0.045)
                                            : Color.black.opacity(0.035)
                                    )
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("\(tab.title) (\(tab.shortcutHint))")
                .onHover { inside in
                    if inside {
                        hoveredTab = tab
                    } else if hoveredTab == tab {
                        hoveredTab = nil
                    }
                }
            }
        }
    }
}

private struct MagpieChromeIconButton: View {
    let systemName: String
    let helpText: String
    var isSpinning: Bool = false
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Group {
                if isSpinning {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(
                            isHovered
                                ? Color.primary
                                : (colorScheme == .dark ? Color.white.opacity(0.62) : Color.black.opacity(0.58))
                        )
                }
            }
            .frame(width: 28, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(
                        isHovered
                            ? (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.065))
                            : Color.clear
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isSpinning)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

// MARK: - Magpie-Style Crash-Free Sidebar (Zero NSOutlineView / Minimal & Unified)

private struct MagpieSidebarView: View {
    @Binding var selectedTab: SidebarTab
    let requestCount: Int
    let sessionCount: Int
    let hasUrgentQuota: Bool
    let useDemoData: Bool
    let isScanning: Bool
    let liveSpeed: TokenSpeedStats
    let lastScannedAt: Date?
    let topBarHeight: CGFloat
    let leadingReserveWidth: CGFloat
    let colorScheme: ColorScheme
    let onRefresh: () -> Void

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.quotaColor(for: .normal, scheme: colorScheme) }
    private var muted: Color { NativePalette.mutedCaption(for: colorScheme) }
    private var subtle: Color { NativePalette.subtleCaption(for: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top bar reserves traffic lights + overlay sidebar toggle on the left; remaining area is draggable.
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: leadingReserveWidth, height: topBarHeight)
                    .allowsHitTesting(false)

                WindowDragSurface()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if useDemoData {
                    Text("演示")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                        .padding(.trailing, 12)
                }
            }
            .frame(height: topBarHeight)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    sidebarSection(title: "观测") {
                        MagpieSidebarRow(
                            tab: .usage,
                            isSelected: selectedTab == .usage,
                            badgeText: nil,
                            alertDotColor: hasUrgentQuota ? NativePalette.paceColor(for: .atRisk, scheme: colorScheme) : nil,
                            colorScheme: colorScheme
                        ) { selectedTab = .usage }

                        MagpieSidebarRow(
                            tab: .requests,
                            isSelected: selectedTab == .requests,
                            badgeText: requestCount > 0 ? TokenFormatter.compact(requestCount) : nil,
                            alertDotColor: nil,
                            colorScheme: colorScheme
                        ) { selectedTab = .requests }

                        MagpieSidebarRow(
                            tab: .sessions,
                            isSelected: selectedTab == .sessions,
                            badgeText: sessionCount > 0 ? "\(sessionCount)" : nil,
                            alertDotColor: nil,
                            colorScheme: colorScheme
                        ) { selectedTab = .sessions }

                        MagpieSidebarRow(
                            tab: .github,
                            isSelected: selectedTab == .github,
                            badgeText: nil,
                            alertDotColor: nil,
                            colorScheme: colorScheme
                        ) { selectedTab = .github }
                    }

                    sidebarSection(title: "管理") {
                        MagpieSidebarRow(
                            tab: .models,
                            isSelected: selectedTab == .models,
                            badgeText: nil,
                            alertDotColor: nil,
                            colorScheme: colorScheme
                        ) { selectedTab = .models }

                        MagpieSidebarRow(
                            tab: .skills,
                            isSelected: selectedTab == .skills,
                            badgeText: nil,
                            alertDotColor: nil,
                            colorScheme: colorScheme
                        ) { selectedTab = .skills }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }

            Spacer(minLength: 0)

            // Magpie-Style Pinned Bottom Settings + Live Status Strip
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                    .opacity(colorScheme == .dark ? 0.22 : 0.35)
                    .padding(.horizontal, 10)

                MagpieSidebarRow(
                    tab: .settings,
                    isSelected: selectedTab == .settings,
                    badgeText: nil,
                    alertDotColor: nil,
                    colorScheme: colorScheme
                ) { selectedTab = .settings }
                .padding(.horizontal, 10)

                Button(action: onRefresh) {
                    HStack(spacing: 7) {
                        if liveSpeed.isLiveActive {
                            PulsingLiveDot(color: costColor, size: 6.5)
                        } else {
                            Circle()
                                .fill(isScanning ? accentColor : costColor)
                                .frame(width: 6.5, height: 6.5)
                        }

                        Text(statusFooterText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(muted)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击立即同步本地日志与状态 (⌘R)")
            }
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(NativePalette.sidebarCanvas(for: colorScheme))
    }

    private var statusFooterText: String {
        if isScanning {
            return "正在同步日志…"
        }
        if liveSpeed.isLiveActive {
            let spd = liveSpeed.liveOutputTokPerSec.map { TokenFormatter.speed($0) }
                ?? TokenFormatter.ratePerMinute(liveSpeed.liveTokensPerMin)
            return "实时输出 \(spd)"
        }
        if let scanned = lastScannedAt {
            return "实时监控 · \(DateFormatting.timeOnly(scanned))"
        }
        return "本地只读监控"
    }

    private func sidebarSection<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(subtle)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
            content()
        }
    }
}

private struct MagpieSidebarRow: View {
    let tab: SidebarTab
    let isSelected: Bool
    let badgeText: String?
    let alertDotColor: Color?
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered: Bool = false

    private var rowFill: Color {
        if isSelected {
            return colorScheme == .dark
                ? Color.white.opacity(0.095)
                : Color.black.opacity(0.075)
        }
        if isHovered {
            return colorScheme == .dark
                ? Color.white.opacity(0.05)
                : Color.black.opacity(0.04)
        }
        return .clear
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : NativePalette.mutedCaption(for: colorScheme))
                    .frame(width: 18, alignment: .center)

                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : (colorScheme == .dark ? Color.white.opacity(0.76) : Color.black.opacity(0.74)))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let alertDotColor {
                    Circle()
                        .fill(alertDotColor)
                        .frame(width: 6, height: 6)
                }

                if let badgeText {
                    Text(badgeText)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(NativePalette.subtleCaption(for: colorScheme))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? Color.white.opacity(colorScheme == .dark ? 0.09 : 0.45)
                            : Color.clear,
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(tab.title) (\(tab.shortcutHint))")
        .onHover { isHovered = $0 }
    }
}
