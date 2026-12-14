import AppKit
import RetokenCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Appearance Preference
public enum AppearancePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case dark
    case light

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "深色"
        case .light: return "浅色"
        }
    }

    public var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .dark: return "moon"
        case .light: return "sun.max"
        }
    }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

// MARK: - Semantic Color Tokens
extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    init?(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else { return nil }
        self.init(hex: val)
    }
}

extension AgentSource {
    var accentColor: Color {
        switch self {
        case .claudeCode: return Color(hex: 0xD97757)
        case .codex: return Color(hex: 0x6F78FF)
        case .antigravity: return Color(hex: 0x2BB673)
        }
    }
}

enum NativePalette {
    static func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x9DA9FF) : Color(hex: 0x4F46E5)
    }

    static func costGreen(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x5AD68E) : Color(hex: 0x15803D)
    }

    static func heatmapColor(level: Int, scheme: ColorScheme) -> Color {
        let base = accent(for: scheme)
        switch level {
        case 0:
            return Color.primary.opacity(scheme == .dark ? 0.065 : 0.055)
        case 1:
            return base.opacity(0.25)
        case 2:
            return base.opacity(0.48)
        case 3:
            return base.opacity(0.74)
        default:
            return base
        }
    }

    static func githubHeatmapColor(level: Int, scheme: ColorScheme) -> Color {
        if scheme == .dark {
            switch level {
            case 0: return Color.primary.opacity(0.065)
            case 1: return Color(hex: 0x0E4429)
            case 2: return Color(hex: 0x006D32)
            case 3: return Color(hex: 0x26A641)
            default: return Color(hex: 0x39D353)
            }
        } else {
            switch level {
            case 0: return Color.primary.opacity(0.055)
            case 1: return Color(hex: 0x9BE9A8)
            case 2: return Color(hex: 0x40C463)
            case 3: return Color(hex: 0x30A14E)
            default: return Color(hex: 0x216E39)
            }
        }
    }

    static func budgetColor(for level: BudgetAlertLevel, scheme: ColorScheme) -> Color {
        switch level {
        case .normal:
            return costGreen(for: scheme)
        case .warning:
            return scheme == .dark ? Color(hex: 0xFBBF24) : Color(hex: 0xD97706)
        case .exceeded:
            return scheme == .dark ? Color(hex: 0xF87171) : Color(hex: 0xDC2626)
        }
    }

    static func quotaColor(for severity: QuotaSeverity, scheme: ColorScheme) -> Color {
        switch severity {
        case .normal:
            return scheme == .dark ? Color(hex: 0x34D399) : Color(hex: 0x10B981)
        case .warning:
            return scheme == .dark ? Color(hex: 0xF5C249) : Color(hex: 0xD97706)
        case .critical:
            return scheme == .dark ? Color(hex: 0xFB7185) : Color(hex: 0xE11D48)
        }
    }

    static func mutedCaption(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.56) : Color.black.opacity(0.50)
    }

    static func subtleCaption(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.42) : Color.black.opacity(0.38)
    }

    static func windowCanvas(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x16171C) : Color(hex: 0xF5F6FA)
    }

    static func sidebarCanvas(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x18191E) : Color(hex: 0xEFEFF4)
    }

    static func innerTileFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.042) : Color.black.opacity(0.028)
    }

    static func innerTileBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.065)
    }

    static func paceColor(for status: QuotaPaceStatus, scheme: ColorScheme) -> Color {
        switch status {
        case .untouched:
            return scheme == .dark ? Color(hex: 0x34D399) : Color(hex: 0x10B981)
        case .comfortable:
            return scheme == .dark ? Color(hex: 0x34D399) : Color(hex: 0x10B981)
        case .elevated:
            return scheme == .dark ? Color(hex: 0xF5C249) : Color(hex: 0xD97706)
        case .atRisk:
            return scheme == .dark ? Color(hex: 0xFB7185) : Color(hex: 0xE11D48)
        case .exhausted:
            return scheme == .dark ? Color(hex: 0xF87171) : Color(hex: 0xDC2626)
        }
    }
}

// MARK: - High-Performance Translucent Surface & macOS 26+ Native Glass Primitives

/// Layout grouping wrapper for toolbar / pill clusters (avoids heavy live Metal GlassEffectContainer passes inside ScrollViews).
struct LiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
    }
}

/// Sleek frosted interactive surface card (zero nested Metal refraction pass inside ScrollViews -> locked 120Hz scrolling).
struct LiquidGlassCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 16
    var padding: CGFloat = 16
    var tint: Color? = nil
    var interactive: Bool = false
    var highlightBorder: Color? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content()
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color(hex: 0x20222C).opacity(0.92), Color(hex: 0x181A22).opacity(0.94)]
                                : [Color.white.opacity(0.92), Color(hex: 0xF7F8FC).opacity(0.88)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    if let tint {
                        shape.fill(tint)
                    }
                }
            }
            .overlay(
                shape.strokeBorder(
                    highlightBorder ?? (colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.085)),
                    lineWidth: highlightBorder != nil ? 1.25 : 0.75
                )
            )
    }
}

/// Refined frosted content card for data panels (charts, quota grids, tables) — ultra-fast GPU compositing with zero blur lag.
struct ContentSurfaceCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 16
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content()
            .padding(padding)
            .background(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(hex: 0x1C1E26), Color(hex: 0x171920)]
                        : [Color.white.opacity(0.94), Color(hex: 0xF8F9FC).opacity(0.90)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.11 : 0.95),
                            Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.07)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            )
    }
}

/// Clean unified window backdrop (no heavy per-frame radial shader overdraw).
struct LiquidAmbientBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    var primaryTint: Color = Color(hex: 0x6366F1)
    var secondaryTint: Color = Color(hex: 0x10B981)

    var body: some View {
        NativePalette.windowCanvas(for: colorScheme)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

extension View {
    /// Lightweight high-contrast frosted capsule for pills, chips, and segmented controls inside scrolling views.
    func liquidGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        self.modifier(FrostedCapsuleModifier(tint: tint))
    }

    func liquidGlassRect(cornerRadius: CGFloat = 10, tint: Color? = nil, interactive: Bool = false) -> some View {
        self.modifier(FrostedRectModifier(cornerRadius: cornerRadius, tint: tint))
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        // Native macOS 26/27 bordered capsule buttons stay crisp without spawning live Metal refraction passes inside ScrollViews.
        if prominent {
            self.buttonStyle(.borderedProminent)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func translucentWindowBackdrop(onMetricsChange: ((WindowChromeMetrics) -> Void)? = nil) -> some View {
        self.modifier(UnifiedWindowCanvasModifier(onMetricsChange: onMetricsChange))
    }

    @ViewBuilder
    func seamlessWindowToolbar() -> some View {
        if #available(macOS 15.0, *) {
            self.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            self
        }
    }
}

private struct FrostedCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let tint: Color?

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Capsule().fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.065)
                            : Color.black.opacity(0.05)
                    )
                    if let tint {
                        Capsule().fill(tint)
                    }
                }
            }
            .overlay(
                Capsule().strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                    lineWidth: 0.65
                )
            )
    }
}

private struct FrostedRectModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.065)
                            : Color.black.opacity(0.05)
                    )
                    if let tint {
                        shape.fill(tint)
                    }
                }
            }
            .overlay(
                shape.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                    lineWidth: 0.65
                )
            )
    }
}

/// Live macOS window titlebar chrome metrics (public AppKit API) so custom top bars align cleanly with native traffic lights.
struct WindowChromeMetrics: Equatable {
    var trafficLightsTrailingX: CGFloat = 72
    var topBarHeight: CGFloat = 38
    var isFullScreen: Bool = false

    /// Horizontal offset from the leading edge of the window where the sidebar toggle button should begin.
    var sidebarToggleLeadingPadding: CGFloat {
        isFullScreen ? 12 : max(68, min(88, trafficLightsTrailingX + 10))
    }
}

private struct UnifiedWindowCanvasModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var onMetricsChange: ((WindowChromeMetrics) -> Void)?

    func body(content: Content) -> some View {
        let canvas = NativePalette.windowCanvas(for: colorScheme)
        content
            .background(canvas.ignoresSafeArea())
            .background(SeamlessWindowBridge(colorScheme: colorScheme, onMetricsChange: onMetricsChange))
    }
}

/// Configures the hosting `NSWindow` for seamless unified chrome (transparent titlebar, matching window background, live traffic light metrics).
private struct SeamlessWindowBridge: NSViewRepresentable {
    let colorScheme: ColorScheme
    var onMetricsChange: ((WindowChromeMetrics) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onMetricsChange: onMetricsChange)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            context.coordinator.attach(to: view.window, colorScheme: colorScheme)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onMetricsChange = onMetricsChange
        DispatchQueue.main.async {
            context.coordinator.attach(to: nsView.window, colorScheme: colorScheme)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var onMetricsChange: ((WindowChromeMetrics) -> Void)?
        private weak var observedWindow: NSWindow?
        private var lastAppliedColorScheme: ColorScheme?
        private var lastMetrics: WindowChromeMetrics?

        init(onMetricsChange: ((WindowChromeMetrics) -> Void)?) {
            self.onMetricsChange = onMetricsChange
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        func attach(to window: NSWindow?, colorScheme: ColorScheme) {
            guard let window else { return }

            let isNewWindow = (observedWindow !== window)
            if isNewWindow {
                NotificationCenter.default.removeObserver(self)
                observedWindow = window

                // Only configure NSWindow styleMask/titlebar ONCE per window (mutating styleMask on every SwiftUI update forces full window relayout!)
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                if !window.styleMask.contains(.fullSizeContentView) {
                    window.styleMask.insert(.fullSizeContentView)
                }

                // Apply spacious preferred default launch geometry (1340x836, 16:10, clamped to active screen)
                let preferredW: CGFloat = 1340
                let preferredH: CGFloat = 836
                if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                    let targetW = min(preferredW, max(960, floor(visible.width - 48)))
                    let targetH = min(preferredH, max(620, floor(visible.height - 48)))
                    let cur = window.frame
                    if abs(cur.width - targetW) > 12 || abs(cur.height - targetH) > 12 {
                        let originX = floor(visible.minX + (visible.width - targetW) / 2)
                        let originY = floor(visible.minY + (visible.height - targetH) / 2)
                        window.setFrame(
                            NSRect(x: originX, y: originY, width: targetW, height: targetH),
                            display: true,
                            animate: false
                        )
                    }
                }

                let names: [Notification.Name] = [
                    NSWindow.didEnterFullScreenNotification,
                    NSWindow.didExitFullScreenNotification,
                    NSWindow.didResizeNotification
                ]
                for name in names {
                    NotificationCenter.default.addObserver(
                        self,
                        selector: #selector(handleWindowGeometryNotification(_:)),
                        name: name,
                        object: window
                    )
                }
            }

            if isNewWindow || lastAppliedColorScheme != colorScheme {
                lastAppliedColorScheme = colorScheme
                window.backgroundColor = colorScheme == .dark
                    ? NSColor(srgbRed: 0x16 / 255.0, green: 0x17 / 255.0, blue: 0x1C / 255.0, alpha: 1.0)
                    : NSColor(srgbRed: 0xF5 / 255.0, green: 0xF6 / 255.0, blue: 0xFA / 255.0, alpha: 1.0)
            }

            if isNewWindow {
                publishMetrics(for: window)
            }
        }

        @objc private func handleWindowGeometryNotification(_ notification: Notification) {
            guard let window = observedWindow else { return }
            publishMetrics(for: window)
        }

        private func publishMetrics(for window: NSWindow) {
            let isFullScreen = window.styleMask.contains(.fullScreen)
            var trailingX: CGFloat = 72
            var barHeight: CGFloat = 38

            if !isFullScreen, let zoom = window.standardWindowButton(.zoomButton), !zoom.isHidden {
                let rectInWindow = zoom.convert(zoom.bounds, to: nil)
                if rectInWindow.maxX > 20 && rectInWindow.maxX < 140 {
                    trailingX = ceil(rectInWindow.maxX)
                }
                let centerFromTop = window.frame.height - rectInWindow.midY
                if centerFromTop >= 10 && centerFromTop <= 28 {
                    barHeight = max(36, min(44, round(centerFromTop * 2)))
                }
            }

            let metrics = WindowChromeMetrics(
                trafficLightsTrailingX: trailingX,
                topBarHeight: barHeight,
                isFullScreen: isFullScreen
            )
            if metrics != lastMetrics {
                lastMetrics = metrics
                onMetricsChange?(metrics)
            }
        }
    }
}

/// Native window drag surface for custom seamless titlebars (only place in empty spacer slots so it never intercepts button clicks).
struct WindowDragSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> DragRegionNSView {
        DragRegionNSView()
    }

    func updateNSView(_ nsView: DragRegionNSView, context: Context) {}

    final class DragRegionNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

/// Fluid Liquid Glass sliding capsule segmented control (replaces stiff NSSegmentedControl).
struct LiquidSegmentedControl<Item: Hashable & Identifiable>: View {
    @Environment(\.colorScheme) private var colorScheme
    let items: [Item]
    @Binding var selection: Item
    var compact: Bool = false
    var equalWidth: Bool = false
    var showOuterCapsule: Bool = true
    let title: (Item) -> String
    var symbol: ((Item) -> String)? = nil
    var badge: ((Item) -> String?)? = nil

    @Namespace private var thumbNamespace
    @State private var hoveredItem: Item? = nil

    var body: some View {
        if showOuterCapsule {
            HStack(spacing: 2) {
                segmentsContent
            }
            .padding(3)
            .liquidGlassCapsule()
        } else {
            HStack(spacing: 2) {
                segmentsContent
            }
            .padding(.horizontal, 2)
        }
    }

    @ViewBuilder
    private var segmentsContent: some View {
        ForEach(items) { item in
            let isSelected = selection == item
            let isHovered = hoveredItem == item && !isSelected

            Button {
                selection = item
            } label: {
                HStack(spacing: 5) {
                    if let symbolName = symbol?(item) {
                        Image(systemName: symbolName)
                            .font(.system(size: compact ? 10.5 : 11.5, weight: isSelected ? .semibold : .medium))
                            .frame(width: compact ? 12 : 14)
                    }
                    Text(title(item))
                        .font(.system(size: compact ? 11.5 : 12, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if let badgeText = badge?(item), !badgeText.isEmpty {
                        Text(badgeText)
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(isSelected ? Color.primary.opacity(0.82) : Color.secondary.opacity(0.85))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Color.primary.opacity(
                                    isSelected
                                        ? (colorScheme == .dark ? 0.14 : 0.08)
                                        : (colorScheme == .dark ? 0.09 : 0.055)
                                ),
                                in: Capsule()
                            )
                    }
                }
                .foregroundStyle(isSelected ? Color.primary : (isHovered ? Color.primary.opacity(0.88) : Color.secondary))
                .frame(maxWidth: equalWidth ? .infinity : nil)
                .padding(.horizontal, compact ? 10 : 12)
                .padding(.vertical, 4.5)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(
                                colorScheme == .dark
                                    ? Color.white.opacity(0.18)
                                    : Color.white.opacity(0.95)
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        Color.white.opacity(colorScheme == .dark ? 0.24 : 0.95),
                                        lineWidth: 0.65
                                    )
                            )
                    } else if isHovered {
                        Capsule()
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.075 : 0.045))
                    }
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside {
                    hoveredItem = item
                } else if hoveredItem == item {
                    hoveredItem = nil
                }
            }
        }
    }
}

/// Unified time-range selector combining `[今天 | 近 7 天 | 近 30 天 | 全部]` with an interactive Custom Date Range popover.
struct TimeRangeSelectorBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var timeRange: UsageTimeRange
    let customDateRange: CustomDateRange
    var active7DayCycle: (label: String, range: CustomDateRange)? = nil
    let onApplyCustomRange: (CustomDateRange) -> Void

    @State private var showCustomPopover: Bool = false
    @State private var isHoveringCustom: Bool = false
    @State private var draftStart: Date = Date()
    @State private var draftEnd: Date = Date()

    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var isCustomActive: Bool { timeRange == .custom }

    private var draftRange: CustomDateRange {
        CustomDateRange(startDate: draftStart, endDate: draftEnd)
    }

    var body: some View {
        HStack(spacing: 6) {
            LiquidSegmentedControl(
                items: UsageTimeRange.presetCases,
                selection: $timeRange,
                compact: true,
                title: \.label
            )

            Button {
                draftStart = customDateRange.startDate
                draftEnd = customDateRange.endDate
                showCustomPopover.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 10.5, weight: isCustomActive ? .semibold : .medium))
                        .foregroundStyle(isCustomActive ? accentColor : .secondary)

                    Text(isCustomActive ? customDateRange.shortLabel() : "自定义")
                        .font(.system(size: 11.5, weight: isCustomActive ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(
                            isCustomActive
                                ? Color.primary
                                : (isHoveringCustom ? Color.primary.opacity(0.88) : Color.secondary)
                        )
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(isCustomActive ? accentColor.opacity(0.85) : Color.secondary.opacity(0.75))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    Capsule().fill(
                        isCustomActive
                            ? (colorScheme == .dark ? accentColor.opacity(0.22) : accentColor.opacity(0.13))
                            : (
                                isHoveringCustom
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.095 : 0.065)
                                    : (colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.05))
                            )
                    )
                }
                .overlay(
                    Capsule().strokeBorder(
                        isCustomActive
                            ? accentColor.opacity(colorScheme == .dark ? 0.52 : 0.42)
                            : (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)),
                        lineWidth: isCustomActive ? 0.9 : 0.65
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { inside in isHoveringCustom = inside }
            .help(
                isCustomActive
                    ? "当前自定义区间：\(customDateRange.fullLabel())（共 \(customDateRange.dayCount()) 天），点击修改"
                    : "选择任意起止日期统计用量与账单"
            )
            .popover(isPresented: $showCustomPopover, arrowEdge: .bottom) {
                customRangePopover
            }
        }
    }

    private var customRangePopover: some View {
        let now = Date()
        let todayStart = Calendar.current.startOfDay(for: now)
        let days = draftRange.dayCount()

        let presets: [(title: String, range: CustomDateRange)] = [
            ("昨天", CustomDateRange.yesterday(relativeTo: now)),
            ("本周", CustomDateRange.thisWeek(relativeTo: now)),
            ("上周", CustomDateRange.lastWeek(relativeTo: now)),
            ("本月", CustomDateRange.thisMonth(relativeTo: now)),
            ("上月", CustomDateRange.lastMonth(relativeTo: now)),
            ("近 14 天", CustomDateRange.lastNDays(14, relativeTo: now))
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("自定义时间范围", systemImage: "calendar.badge.clock")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(days == 1 ? "单日 · 分时视图" : "共 \(days) 天")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(accentColor.opacity(0.14), in: Capsule())
            }

            // Quick Presets Grid
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6)
                ],
                spacing: 6
            ) {
                ForEach(presets, id: \.title) { preset in
                    let isMatched = isCustomActive && customDateRange == preset.range
                    Button {
                        draftStart = preset.range.startDate
                        draftEnd = preset.range.endDate
                        onApplyCustomRange(preset.range)
                        showCustomPopover = false
                    } label: {
                        Text(preset.title)
                            .font(.system(size: 11.5, weight: isMatched ? .semibold : .medium))
                            .foregroundStyle(isMatched ? accentColor : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        isMatched
                                            ? accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
                                            : Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.045)
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        isMatched ? accentColor.opacity(0.45) : Color.clear,
                                        lineWidth: 0.75
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Optional 1-click official 7-day quota cycle alignment
            if let cycle = active7DayCycle {
                let isMatched = isCustomActive && customDateRange == cycle.range
                Button {
                    draftStart = cycle.range.startDate
                    draftEnd = cycle.range.endDate
                    onApplyCustomRange(cycle.range)
                    showCustomPopover = false
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(accentColor)
                        Text(cycle.label)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(cycle.range.shortLabel(relativeTo: now))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accentColor.opacity(isMatched ? 0.20 : 0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(accentColor.opacity(isMatched ? 0.50 : 0.24), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }

            Divider().opacity(0.4)

            // Native macOS Start / End DatePickers
            VStack(spacing: 8) {
                HStack {
                    Text("开始日期")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    DatePicker(
                        "",
                        selection: Binding(
                            get: { draftStart },
                            set: { newStart in
                                let normalized = min(Calendar.current.startOfDay(for: newStart), todayStart)
                                draftStart = normalized
                                if draftEnd < normalized {
                                    draftEnd = normalized
                                }
                                onApplyCustomRange(CustomDateRange(startDate: draftStart, endDate: draftEnd))
                            }
                        ),
                        in: ...todayStart,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)
                    .labelsHidden()
                }

                HStack {
                    Text("结束日期")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    DatePicker(
                        "",
                        selection: Binding(
                            get: { draftEnd },
                            set: { newEnd in
                                let normalized = min(Calendar.current.startOfDay(for: newEnd), todayStart)
                                draftEnd = normalized
                                if draftStart > normalized {
                                    draftStart = normalized
                                }
                                onApplyCustomRange(CustomDateRange(startDate: draftStart, endDate: draftEnd))
                            }
                        ),
                        in: ...todayStart,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)
                    .labelsHidden()
                }
            }

            Divider().opacity(0.4)

            HStack {
                Text(draftRange.fullLabel())
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(isCustomActive ? "完成" : "应用区间") {
                    onApplyCustomRange(draftRange)
                    showCustomPopover = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 286)
    }
}

/// Unified Liquid Glass search capsule with subtle focus highlight and clear button.
struct GlassSearchField: View {
    @Environment(\.colorScheme) private var colorScheme
    let placeholder: String
    @Binding var text: String
    var compact: Bool = false
    var glassStyle: Bool = true
    var shortcutHint: String? = nil
    var externalFocus: FocusState<Bool>.Binding? = nil

    @FocusState private var internalFocus: Bool

    private var isFocused: Bool {
        externalFocus?.wrappedValue ?? internalFocus
    }

    var body: some View {
        let accent = NativePalette.accent(for: colorScheme)
        let field = TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(compact ? .caption : .callout)

        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(compact ? .caption2 : .caption)
                .foregroundStyle(isFocused ? accent : .secondary)

            if let externalFocus {
                field.focused(externalFocus)
            } else {
                field.focused($internalFocus)
            }

            if !text.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.12)) { text = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(compact ? .caption2 : .caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空搜索")
            } else if let shortcutHint, !isFocused {
                Text(shortcutHint)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(.horizontal, compact ? 9 : 10)
        .padding(.vertical, compact ? 4.5 : 5.5)
        .modifier(GlassSearchFieldSurface(glassStyle: glassStyle, isFocused: isFocused, accent: accent, colorScheme: colorScheme))
    }
}

private struct GlassSearchFieldSurface: ViewModifier {
    let glassStyle: Bool
    let isFocused: Bool
    let accent: Color
    let colorScheme: ColorScheme

    func body(content: Content) -> some View {
        if glassStyle {
            content
                .liquidGlassCapsule()
                .overlay(
                    Capsule()
                        .strokeBorder(isFocused ? accent.opacity(0.55) : Color.clear, lineWidth: 1.2)
                )
        } else {
            content
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.048),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isFocused ? accent.opacity(0.55) : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07),
                            lineWidth: isFocused ? 1.2 : 0.75
                        )
                )
        }
    }
}

/// Sleek macOS-native sidebar row selection surface (soft tinted glass fill + delicate left accent bar).
struct SidebarSelectionBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    let isSelected: Bool
    let isHovered: Bool
    let accentColor: Color
    var cornerRadius: CGFloat = 10

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack(alignment: .leading) {
            if isSelected {
                shape
                    .fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [accentColor.opacity(0.22), accentColor.opacity(0.13)]
                                : [accentColor.opacity(0.15), accentColor.opacity(0.09)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        shape.strokeBorder(accentColor.opacity(colorScheme == .dark ? 0.34 : 0.26), lineWidth: 0.75)
                    )

                Capsule()
                    .fill(accentColor)
                    .frame(width: 3)
                    .padding(.vertical, 8)
                    .padding(.leading, 3)
            } else if isHovered {
                shape
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.048))
            }
        }
    }
}

/// Crisp glowing emerald dot for live-active telemetry indicators (static soft halo — zero 120fps background animation overhead).
struct PulsingLiveDot: View {
    let color: Color
    var size: CGFloat = 6

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.28))
                .frame(width: size * 1.9, height: size * 1.9)
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 1.5, height: size * 1.5)
    }
}

/// Crisp high-contrast floating tooltip surface for GPU Canvas hover/scrub overlays (zero live blur lag).
struct ChartGlassTooltip<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, 11)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color(hex: 0x1D202A).opacity(0.96)
                            : Color.white.opacity(0.97)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark
                            ? Color.white.opacity(0.14)
                            : Color.black.opacity(0.10),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.34 : 0.10), radius: 5, y: 2)
    }
}

struct AgentTag: View {
    let source: AgentSource
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            AgentLogoView(source: source, size: compact ? 12 : 14)
            Text(compact ? source.shortName : source.displayName)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, 3.5)
        .liquidGlassCapsule()
    }
}

/// Clean zero-dot capsule progress bar shared across Usage and Models views.
struct SleekCapsuleBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let progress: Double
    let tint: Color
    var height: CGFloat = 4.5

    var body: some View {
        let clamped = min(1.0, max(0.0, progress))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
                if clamped > 0 {
                    Capsule()
                        .fill(tint.gradient)
                        .frame(width: max(4, geo.size.width * clamped))
                }
            }
        }
        .frame(height: height)
    }
}

/// CPA-inspired luminous quota bar showing:
/// - Vibrant full remaining bar (never muddy!)
/// - Subtle brighter specular core for projected end-of-window surplus when > 0
/// - Crisp vertical hairline tick for linear-time ideal remaining benchmark
struct CPAPaceProgressBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let remainingFraction: Double
    let projectedFraction: Double?
    let expectedFraction: Double?
    let tint: Color
    var height: CGFloat = 6

    var body: some View {
        let rem = min(1.0, max(0.0, remainingFraction))
        let proj = projectedFraction.map { min(rem, max(0.0, $0)) }

        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07))

                if rem > 0 {
                    // Always keep remaining bar clean & luminous (zero muddy brown opacity drop)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.84), tint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, w * rem))

                    // Subtle specular highlight over projected end-of-window surplus
                    if let proj, proj > 0.05, proj < rem - 0.04 {
                        Capsule()
                            .fill(Color.white.opacity(colorScheme == .dark ? 0.20 : 0.28))
                            .frame(width: max(4, w * proj))
                    }
                }

                // Vertical linear-pace benchmark tick
                if let exp = expectedFraction, exp > 0.02, exp < 0.98 {
                    let x = w * min(1.0, max(0.0, exp))
                    RoundedRectangle(cornerRadius: 1)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.85) : Color.black.opacity(0.45))
                        .frame(width: 1.5, height: height + 3)
                        .offset(x: max(0, min(w - 1.5, x - 0.75)))
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: height + 3)
    }
}

// MARK: - Cached Date Formatting
@MainActor
enum DateFormatting {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let timeWithSecondsFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let fullDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private static let fullDateTimeWithSecondsFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let sameYearDateTimeWithSecondsFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    private static let fullDateTimeWithWeekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 EEEE HH:mm:ss"
        return f
    }()

    private static let shortMonthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d"
        return f
    }()

    private static let monthOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月"
        return f
    }()

    private static let fullDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 EEEE"
        return f
    }()

    private static let sameYearDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()

    private static let otherYearDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy/M/d"
        return f
    }()

    static func relativeChinese(_ date: Date, now: Date = Date()) -> String {
        let diff = now.timeIntervalSince(date)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60))m 前" }

        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return timeOnly(date)
        }
        if cal.isDateInYesterday(date) {
            return "昨天 " + timeOnly(date)
        }
        if diff < 86400 * 7 {
            return "\(Int(diff / 86400)) 天前"
        }
        return cal.isDate(date, equalTo: now, toGranularity: .year)
            ? sameYearDateFormatter.string(from: date)
            : otherYearDateFormatter.string(from: date)
    }

    private static let hourOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:00"
        return f
    }()

    private static let compactMDTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f
    }()

    static func compactForecastTime(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) {
            return "今天 " + timeOnly(date)
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: tomorrow) {
            return "明天 " + timeOnly(date)
        }
        return compactMDTimeFormatter.string(from: date)
    }

    static func timeOnly(_ date: Date) -> String { timeFormatter.string(from: date) }
    static func timeWithSeconds(_ date: Date) -> String { timeWithSecondsFormatter.string(from: date) }
    static func hourOnly(_ date: Date) -> String { hourOnlyFormatter.string(from: date) }
    static func fullDateTime(_ date: Date) -> String { fullDateTimeFormatter.string(from: date) }
    static func fullDateTimeWithSeconds(_ date: Date) -> String { fullDateTimeWithSecondsFormatter.string(from: date) }
    static func fullDateTimeWithWeekday(_ date: Date) -> String { fullDateTimeWithWeekdayFormatter.string(from: date) }
    static func compactDateTimeWithSeconds(_ date: Date, now: Date = Date()) -> String {
        if Calendar.current.isDate(date, equalTo: now, toGranularity: .year) {
            return sameYearDateTimeWithSecondsFormatter.string(from: date)
        }
        return fullDateTimeWithSecondsFormatter.string(from: date)
    }
    static func shortMonthDay(_ date: Date) -> String { shortMonthDayFormatter.string(from: date) }
    static func monthOnly(_ date: Date) -> String { monthOnlyFormatter.string(from: date) }
    static func fullDay(_ date: Date) -> String { fullDayFormatter.string(from: date) }
}

// MARK: - Preferred Terminal Options

public enum TerminalAppOption: String, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case ghostty = "com.mitchellh.ghostty"
    case iterm2 = "com.googlecode.iterm2"
    case warp = "dev.warp.Warp-Stable"
    case kitty = "net.kovidgoyal.kitty"
    case wezterm = "com.github.wez.wezterm"
    case appleTerminal = "com.apple.Terminal"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "自动检测（优先第三方终端）"
        case .ghostty: return "Ghostty"
        case .iterm2: return "iTerm2"
        case .warp: return "Warp"
        case .kitty: return "Kitty"
        case .wezterm: return "WezTerm"
        case .appleTerminal: return "终端 (Terminal.app)"
        }
    }

    public static let autoDetectionOrder: [TerminalAppOption] = [
        .ghostty, .iterm2, .warp, .kitty, .wezterm, .appleTerminal
    ]

    @MainActor
    public var appURL: URL? {
        guard self != .auto else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue)
    }

    @MainActor
    public static func installedOptions(including currentBundleId: String? = nil) -> [TerminalAppOption] {
        var result: [TerminalAppOption] = [.auto]
        for opt in autoDetectionOrder {
            if opt.appURL != nil || opt.rawValue == currentBundleId {
                result.append(opt)
            }
        }
        return result
    }
}

// MARK: - System Actions
enum SystemActions {
    @MainActor
    static func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @MainActor
    static func openFile(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.open(url)
    }

    @MainActor
    static func openURL(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Returns the base CLI command (`claude --resume ...` / `codex resume ...` / `agy --resume ...`) without leading `cd`.
    static func resumeBaseCLICommand(for session: SessionSummary) -> String {
        let safeId = shellQuoteIfNeeded(session.sessionId)
        switch session.source {
        case .claudeCode:
            return "claude --resume \(safeId)"
        case .codex:
            return "codex resume \(safeId)"
        case .antigravity:
            return "agy --resume \(safeId)"
        }
    }

    /// Returns a copyable full shell command including `cd '<projectPath>' && ...` when a project path is known.
    static func resumeShellCommand(for session: SessionSummary) -> String {
        let base = resumeBaseCLICommand(for: session)
        if let proj = session.projectPath, !proj.isEmpty {
            let escaped = proj.replacingOccurrences(of: "'", with: "'\\''")
            return "cd '\(escaped)' && \(base)"
        }
        return base
    }

    private static func shellQuoteIfNeeded(_ value: String) -> String {
        let safeSet = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.:/@"))
        if !value.isEmpty && value.unicodeScalars.allSatisfy({ safeSet.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    @MainActor
    static func preferredTerminalTarget(preferredBundleId: String = "auto") -> (option: TerminalAppOption, url: URL)? {
        if preferredBundleId != TerminalAppOption.auto.rawValue,
           let explicit = TerminalAppOption(rawValue: preferredBundleId),
           let url = explicit.appURL {
            return (explicit, url)
        }
        for candidate in TerminalAppOption.autoDetectionOrder {
            if let url = candidate.appURL {
                return (candidate, url)
            }
        }
        return nil
    }

    @MainActor
    static func preferredTerminalAppURL(preferredBundleId: String = "auto") -> URL? {
        preferredTerminalTarget(preferredBundleId: preferredBundleId)?.url
    }

    @MainActor
    static func openTerminalApp(preferredBundleId: String = "auto") {
        let home = NSHomeDirectory()
        openInTerminal(home, preferredBundleId: preferredBundleId)
    }

    @MainActor
    static func openInTerminal(_ directoryPath: String, preferredBundleId: String = "auto") {
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: dirURL.path) else { return }
        if let terminalURL = preferredTerminalAppURL(preferredBundleId: preferredBundleId) {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([dirURL], withApplicationAt: terminalURL, configuration: config)
        } else {
            NSWorkspace.shared.open(dirURL)
        }
    }

    /// Launches an interactive CLI command (e.g. `agy`, `codex resume <id>`, `claude --resume <id>`)
    /// in the user's preferred terminal via a self-cleaning `.command` launcher (zero Automation TCC prompts).
    @MainActor
    static func launchCLICommandInTerminal(
        _ command: String,
        directory: String? = nil,
        preferredBundleId: String = "auto"
    ) {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toki-launchers", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let scriptURL = tmpDir.appendingPathComponent("launch-\(UUID().uuidString.prefix(8)).command")

        let resolvedDir: String = {
            if let dir = directory, !dir.isEmpty {
                let expanded = (dir as NSString).expandingTildeInPath
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                    return expanded
                }
            }
            return NSHomeDirectory()
        }()

        let escapedDir = resolvedDir.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        #!/bin/zsh
        rm -f "$0"
        export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$HOME/.volta/bin:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        cd '\(escapedDir)'
        clear
        \(command)
        exec "${SHELL:-/bin/zsh}" -l
        """

        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

            guard let target = preferredTerminalTarget(preferredBundleId: preferredBundleId) else {
                NSWorkspace.shared.open(scriptURL)
                return
            }

            switch target.option {
            case .appleTerminal, .iterm2, .warp, .auto:
                openCommandScript(scriptURL, withTerminalURL: target.url)
            case .ghostty:
                // Ghostty accepts `-e <script>` cleanly via its bundled CLI or opening `.command` on 1.1+
                let ghosttyBin = target.url.appendingPathComponent("Contents/MacOS/ghostty").path
                if FileManager.default.isExecutableFile(atPath: ghosttyBin),
                   spawnDetachedTerminal(executable: ghosttyBin, arguments: ["--working-directory=\(resolvedDir)", "-e", scriptURL.path]) {
                    return
                }
                openCommandScript(scriptURL, withTerminalURL: target.url)
            case .kitty:
                let kittyBin = target.url.appendingPathComponent("Contents/MacOS/kitty").path
                if FileManager.default.isExecutableFile(atPath: kittyBin),
                   spawnDetachedTerminal(executable: kittyBin, arguments: ["--single-instance", "--directory", resolvedDir, scriptURL.path]) {
                    return
                }
                openCommandScript(scriptURL, withTerminalURL: target.url)
            case .wezterm:
                let wezBin = target.url.appendingPathComponent("Contents/MacOS/wezterm").path
                if FileManager.default.isExecutableFile(atPath: wezBin),
                   spawnDetachedTerminal(executable: wezBin, arguments: ["start", "--cwd", resolvedDir, "--", scriptURL.path]) {
                    return
                }
                openCommandScript(scriptURL, withTerminalURL: target.url)
            }
        } catch {
            openTerminalApp(preferredBundleId: preferredBundleId)
        }
    }

    @MainActor
    private static func openCommandScript(_ scriptURL: URL, withTerminalURL terminalURL: URL) {
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([scriptURL], withApplicationAt: terminalURL, configuration: config) { _, error in
            if error != nil {
                DispatchQueue.main.async {
                    if let fallback = NSWorkspace.shared.urlForApplication(withBundleIdentifier: TerminalAppOption.appleTerminal.rawValue),
                       fallback != terminalURL {
                        NSWorkspace.shared.open([scriptURL], withApplicationAt: fallback, configuration: NSWorkspace.OpenConfiguration())
                    } else {
                        NSWorkspace.shared.open(scriptURL)
                    }
                }
            }
        }
    }

    private static func spawnDetachedTerminal(executable: String, arguments: [String]) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            return true
        } catch {
            return false
        }
    }

    @MainActor
    static func fileIcon(forPath path: String?, fileName: String) -> NSImage {
        if let path, FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        let ext = (fileName as NSString).pathExtension
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
            return NSWorkspace.shared.icon(for: utType)
        }
        return NSWorkspace.shared.icon(for: .data)
    }

    @MainActor
    static func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @MainActor
    static func pickDirectory(title: String = "选择日志目录") -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            return url.path
        }
        return nil
    }

    @MainActor
    @discardableResult
    static func saveTextFile(defaultName: String, content: String, contentType: UTType = .commaSeparatedText) -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }
}
