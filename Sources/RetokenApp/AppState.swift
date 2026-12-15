import AppKit
import Foundation
import Observation
import RetokenCore
import ServiceManagement
import SwiftUI

public enum SidebarTab: String, CaseIterable, Identifiable, Sendable {
    case usage
    case requests
    case sessions
    case github
    case skills
    case models
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .usage: return "用量"
        case .requests: return "请求"
        case .sessions: return "会话"
        case .github: return "GitHub"
        case .skills: return "工具"
        case .models: return "模型"
        case .settings: return "设置"
        }
    }

    public var symbolName: String {
        switch self {
        case .usage: return "chart.bar.xaxis"
        case .requests: return "arrow.left.arrow.right"
        case .sessions: return "text.bubble"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .skills: return "wrench.and.screwdriver"
        case .models: return "cpu"
        case .settings: return "gearshape"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .usage: return "⌘1"
        case .requests: return "⌘2"
        case .sessions: return "⌘3"
        case .github: return "⌘4"
        case .models: return "⌘5"
        case .skills: return "⌘6"
        case .settings: return "⌘,"
        }
    }
}

public enum DockVisibilityMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case whenWindowOpen = "when_window_open"
    case always = "always"
    case never = "never"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .whenWindowOpen: return "打开窗口时"
        case .always: return "始终显示"
        case .never: return "仅菜单栏"
        }
    }

    public var symbolName: String {
        switch self {
        case .whenWindowOpen: return "macwindow"
        case .always: return "dock.rectangle"
        case .never: return "menubar.rectangle"
        }
    }

    public var descriptionText: String {
        switch self {
        case .whenWindowOpen:
            return "打开主窗口时在程序坞（Dock）显示图标；点击左上角关闭后自动隐藏 Dock 图标，仅在顶部菜单栏常驻。"
        case .always:
            return "始终在程序坞（Dock）与顶部菜单栏保留图标，关闭主窗口后点击 Dock 图标可随时重新打开。"
        case .never:
            return "始终隐藏 Dock 栏图标，仅在顶部菜单栏常驻运行（仍可随时从菜单栏打开主窗口）。"
        }
    }

    public static func loadFromDefaults(_ defaults: UserDefaults = .standard) -> DockVisibilityMode {
        if let raw = defaults.string(forKey: AppState.dockVisibilityModeDefaultsKey),
           let mode = DockVisibilityMode(rawValue: raw) {
            return mode
        }
        // Migrate legacy boolean toggle: previously-off -> .never; previously-on / fresh install -> .whenWindowOpen
        if let legacyShow = defaults.object(forKey: AppState.showInDockDefaultsKey) as? Bool, !legacyShow {
            return .never
        }
        return .whenWindowOpen
    }
}

public enum MenuBarDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case twoLine = "two_line"
    case quotaAndCost = "quota_cost"
    case iconAndQuota = "icon_quota"
    case iconAndCost = "icon_cost"
    case iconAndTokens = "icon_tokens"
    case iconOnly = "icon_only"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .twoLine: return "双行（用量 + 费用）"
        case .quotaAndCost: return "双行（最低额度 + 费用）"
        case .iconAndQuota: return "单行最低剩余额度"
        case .iconAndCost: return "单行今日费用"
        case .iconAndTokens: return "单行今日用量"
        case .iconOnly: return "仅图标"
        }
    }
}

public struct RecentProjectDirectory: Identifiable, Hashable, Sendable {
    public let name: String
    public let path: String
    public var id: String { path }
}

public enum SessionSortOrder: String, CaseIterable, Identifiable, Sendable {
    case recent = "recent"
    case mostTokens = "tokens"
    case highestCost = "cost"
    case mostMessages = "messages"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .recent: return "最近更新"
        case .mostTokens: return "Token 最多"
        case .highestCost: return "费用最高"
        case .mostMessages: return "消息最多"
        }
    }
}

@MainActor
@Observable
public final class AppState {
    // MARK: - Indexed Data
    public private(set) var liveSessions: [SessionSummary] = []
    public private(set) var demoSessions: [SessionSummary] = []
    public private(set) var sourceStatuses: [SourceScanStatus] = []
    public private(set) var isScanning: Bool = false
    public private(set) var lastScannedAt: Date? = nil
    public private(set) var lastScanSummary: String = "尚未扫描"

    // MARK: - Navigation & Filters
    public var selectedTab: SidebarTab = .usage {
        didSet {
            if selectedTab == .requests {
                ensureRequestsLedgerLoaded()
            }
        }
    }
    public var isSidebarVisible: Bool {
        didSet { UserDefaults.standard.set(isSidebarVisible, forKey: Keys.sidebarVisible) }
    }
    public var timeRange: UsageTimeRange = .last30Days {
        didSet {
            guard oldValue != timeRange else { return }
            isRequestsLedgerStale = true
            if hasComputedBundle, let allAgents = cachedAllAgentsSnapshot(for: timeRange) {
                rangeAllAgentsSnapshot = allAgents
                if sourceFilter == nil {
                    filteredAnalyticsGeneration &+= 1
                    dashboardSnapshot = allAgents
                } else {
                    recomputeFilteredDashboardSnapshot(includeAllAgents: false)
                }
                if selectedTab == .requests || requestsLedgerObserved {
                    recomputeRequestsLedgerOnly()
                }
            } else {
                recomputeFilteredDashboardSnapshot(includeAllAgents: true)
            }
        }
    }
    public var customDateRange: CustomDateRange {
        didSet {
            guard oldValue != customDateRange else { return }
            saveCustomDateRange()
            if timeRange == .custom {
                isRequestsLedgerStale = true
                recomputeFilteredDashboardSnapshot(includeAllAgents: true)
            }
        }
    }
    public var activeCustomDateRange: CustomDateRange? {
        timeRange == .custom ? customDateRange : nil
    }
    public func applyCustomDateRange(_ range: CustomDateRange) {
        let rangeChanged = customDateRange != range
        let modeChanged = timeRange != .custom
        guard rangeChanged || modeChanged else { return }
        if rangeChanged {
            if modeChanged {
                customDateRange = range
                timeRange = .custom
            } else {
                customDateRange = range
            }
        } else {
            timeRange = .custom
        }
    }
    /// Returns the calendar date span of the active 7-day official quota cycle (if any) for quick 1-click alignment.
    public func activePrimary7DayCycleRange(now: Date = Date(), calendar: Calendar = .current) -> (label: String, range: CustomDateRange)? {
        let quotas = activeAccountQuotas
        let orderedSources: [AgentSource] = {
            if let filter = sourceFilter {
                return [filter] + AgentSource.allCases.filter { $0 != filter }
            }
            return AgentSource.allCases
        }()
        for src in orderedSources {
            guard let snap = quotas[src], snap.dataSource.isAuthoritative, !snap.windows.isEmpty else { continue }
            if let weeklyWindow = snap.windows.first(where: { win in
                let bounds = QuotaForecastEngine.computeCycleBounds(for: win, now: now)
                return bounds.duration >= 5 * 86_400
            }) {
                let bounds = QuotaForecastEngine.computeCycleBounds(for: weeklyWindow, now: now)
                let end = min(now, bounds.end)
                let range = CustomDateRange(startDate: bounds.start, endDate: max(bounds.start, end), calendar: calendar)
                return ("\(src.displayName) 当前周期", range)
            }
        }
        return nil
    }
    public var sourceFilter: AgentSource? = nil {
        didSet {
            guard oldValue != sourceFilter else { return }
            if sourceFilter == nil, hasComputedBundle, let allAgents = cachedAllAgentsSnapshot(for: timeRange) {
                filteredAnalyticsGeneration &+= 1
                dashboardSnapshot = allAgents
            } else {
                recomputeFilteredDashboardSnapshot(includeAllAgents: false)
            }
        }
    }
    public var focusedQuotaKey: String? = nil
    public var showQuotaForecastCharts: Bool = false

    // Sessions Explorer state
    public var selectedSessionId: String? = nil
    public var sessionSearchQuery: String = "" {
        didSet { recomputeFilteredSessions() }
    }
    public var sessionSourceFilter: AgentSource? = nil {
        didSet { recomputeFilteredSessions() }
    }
    public var sessionProjectFilter: String? = nil {
        didSet { recomputeFilteredSessions() }
    }
    public var sessionOnlyStarred: Bool = false {
        didSet { recomputeFilteredSessions() }
    }
    public var sessionTagFilter: String? = nil {
        didSet { recomputeFilteredSessions() }
    }
    public var sessionSortOrder: SessionSortOrder = .recent {
        didSet { recomputeFilteredSessions() }
    }
    public var includeSubagents: Bool = false {
        didSet { recomputeFilteredSessions() }
    }
    public var groupSessionsByFolder: Bool = true
    public private(set) var filteredSessions: [SessionSummary] = []
    /// Child subagent sessions grouped by parent `SessionSummary.id` for nested tree rendering & combined billing.
    public private(set) var subagentsByParentId: [String: [SessionSummary]] = [:]

    // Knowledge Base (Full-Text Search, Bookmarks/Tags/Notes & Global ⌘K Command Palette)
    private var liveKnowledgeData: SessionKnowledgeData
    private var demoKnowledgeData: SessionKnowledgeData = SessionKnowledgeData()
    public var knowledgeData: SessionKnowledgeData {
        useDemoData ? demoKnowledgeData : liveKnowledgeData
    }
    public private(set) var searchIndexStatus: SearchIndexStatus = .empty
    public var isCommandPalettePresented: Bool = false
    public var pendingSessionScrollTargetId: String? = nil
    public var pendingSessionScrollTargetSessionId: String? = nil
    public var pendingSessionSearchHighlight: String? = nil
    public private(set) var pendingSessionScrollToken: UInt64 = 0

    // Tool Call & Extension Usage Profile
    public var toolUsageHorizon: ToolUsageHorizon = .last30Days {
        didSet {
            guard oldValue != toolUsageHorizon else { return }
            recomputeToolUsageProfile()
        }
    }
    public var toolUsageSourceFilter: AgentSource? = nil {
        didSet {
            guard oldValue != toolUsageSourceFilter else { return }
            recomputeToolUsageProfile()
        }
    }
    public private(set) var toolUsageProfile: ToolUsageProfileSnapshot = .empty
    public var pendingSkillsJumpCategory: String? = nil
    public var pendingSkillsJumpItemId: String? = nil
    public private(set) var pendingSkillsJumpToken: UInt64 = 0

    // Lazy Transcript cache (24-entry LRU)
    public private(set) var loadedTranscripts: [String: SessionTranscript] = [:]
    private var transcriptAccessOrder: [String] = []
    public private(set) var loadingTranscriptId: String? = nil
    public private(set) var transcriptError: String? = nil

    // MARK: - GitHub & Local Git Productivity
    public var githubUsername: String {
        didSet {
            UserDefaults.standard.set(githubUsername, forKey: Keys.githubUsername)
            if !githubUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                UserDefaults.standard.set(false, forKey: Keys.githubAutoImportSuppressed)
            }
        }
    }
    public private(set) var hasGitHubToken: Bool = false
    public private(set) var githubActivity: GitHubActivitySnapshot? = nil
    public private(set) var demoGitHubActivity: GitHubActivitySnapshot? = nil
    public private(set) var demoLocalGitSummary: LocalGitSummary = .empty
    public private(set) var isSyncingGitHub: Bool = false
    public private(set) var githubError: String? = nil
    public private(set) var localGitSummary: LocalGitSummary = .empty

    public var activeGitHubActivity: GitHubActivitySnapshot? {
        useDemoData ? demoGitHubActivity : githubActivity
    }

    public var activeLocalGitSummary: LocalGitSummary {
        useDemoData ? demoLocalGitSummary : localGitSummary
    }

    // MARK: - Installed Extensions (Plugins, Skills & MCP Servers)
    public private(set) var extensionsInventory: ExtensionsInventory = .empty
    public private(set) var demoExtensionsInventory: ExtensionsInventory = .empty
    public private(set) var isScanningSkills: Bool = false
    public private(set) var skillActionError: String? = nil
    public private(set) var skillActionNotice: String? = nil

    public var activeExtensionsInventory: ExtensionsInventory {
        useDemoData ? demoExtensionsInventory : extensionsInventory
    }

    // MARK: - Account Quota Monitoring (Claude Code, Codex, Antigravity)
    public private(set) var accountQuotas: [AgentSource: AccountQuotaSnapshot] = [:] {
        didSet { recomputeQuotaDerivedState() }
    }
    public private(set) var demoAccountQuotas: [AgentSource: AccountQuotaSnapshot] = [:] {
        didSet {
            if useDemoData { recomputeQuotaDerivedState() }
        }
    }
    public private(set) var syncingQuotaSources: Set<AgentSource> = []
    public var isSyncingQuotas: Bool { !syncingQuotaSources.isEmpty }
    public func isSyncingQuota(for source: AgentSource) -> Bool {
        syncingQuotaSources.contains(source)
    }
    public private(set) var isConsumingResetCredit: Bool = false
    public private(set) var quotaActionNotice: String? = nil
    public private(set) var quotaActionError: String? = nil
    public var enableOnlineQuotaSync: Bool {
        didSet {
            UserDefaults.standard.set(enableOnlineQuotaSync, forKey: Keys.enableOnlineQuotaSync)
            Task { await refreshAccountQuotas(force: true) }
        }
    }
    public var enableQuotaNotifications: Bool {
        didSet {
            UserDefaults.standard.set(enableQuotaNotifications, forKey: Keys.enableQuotaNotifications)
            if enableQuotaNotifications {
                budgetNotifier.requestPermissionIfNeeded()
            }
        }
    }

    public var activeAccountQuotas: [AgentSource: AccountQuotaSnapshot] {
        useDemoData ? demoAccountQuotas : accountQuotas
    }

    /// Returns the active signed-in account label (e.g. email or org) for a given agent source, if known.
    public func accountLabel(for source: AgentSource) -> String? {
        guard let raw = activeAccountQuotas[source]?.accountLabel else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // Precomputed quota forecast caches (updated only when snapshots change, NEVER inside SwiftUI hover frames!)
    public private(set) var cachedQuotaForecasts: [AgentSource: [String: QuotaWindowForecast]] = [:]
    public private(set) var quotaPoolSummary: PoolRecoverySummary = QuotaForecastEngine.poolSummary(snapshots: [:])
    public private(set) var mostUrgentQuotaAlert: (source: AgentSource, window: QuotaWindow, forecast: QuotaWindowForecast)? = nil
    public private(set) var lowestRemainingQuotaPercent: Int? = nil

    public func focusQuotaWindow(source: AgentSource, windowId: String) {
        focusedQuotaKey = "\(source.rawValue)::\(windowId)"
        showQuotaForecastCharts = true
        selectedTab = .usage
    }

    public func recomputeQuotaDerivedState(now: Date = Date()) {
        let quotas = activeAccountQuotas
        var bySource: [AgentSource: [String: QuotaWindowForecast]] = [:]
        var lowest: Double? = nil
        var best: (source: AgentSource, window: QuotaWindow, forecast: QuotaWindowForecast, score: Double)? = nil

        let sessionsForQuota: [SessionSummary]? = useDemoData ? nil : activeSessions
        let catalogForQuota: PricingCatalog? = useDemoData ? nil : pricing

        for src in AgentSource.allCases {
            guard let snap = quotas[src],
                  snap.dataSource.isAuthoritative,
                  !snap.windows.isEmpty else {
                continue
            }
            let forecasts = QuotaForecastEngine.forecastsByWindow(
                for: snap,
                sessions: sessionsForQuota,
                pricing: catalogForQuota,
                now: now
            )
            bySource[src] = forecasts

            for win in snap.windows {
                let rem = win.effectiveRemainingPercent(at: now)
                if lowest == nil || rem < lowest! {
                    lowest = rem
                }
                guard let fc = forecasts[win.id], !win.isExpired(at: now) else { continue }
                let isLow = win.severity(at: now) >= .warning
                let isUrgentRisk = fc.paceStatus >= .atRisk
                guard isLow || isUrgentRisk else { continue }

                let score: Double
                if fc.paceStatus == .exhausted || rem <= 0.5 {
                    score = -1000
                } else if let dep = fc.estimatedDepletionDate {
                    let hoursToDeplete = max(0, dep.timeIntervalSince(now) / 3600.0)
                    score = min(rem, hoursToDeplete * 2.0)
                } else {
                    score = rem
                }

                if best == nil || score < best!.score {
                    best = (src, win, fc, score)
                }
            }
        }

        cachedQuotaForecasts = bySource
        quotaPoolSummary = QuotaForecastEngine.poolSummary(snapshots: quotas, now: now)
        mostUrgentQuotaAlert = best.map { ($0.source, $0.window, $0.forecast) }
        lowestRemainingQuotaPercent = lowest.map { Int($0.rounded()) }
        lastQuotaRecomputeAt = now
    }

    // MARK: - Live Exchange Rate (USD -> CNY)
    public var autoUpdateExchangeRate: Bool {
        didSet {
            UserDefaults.standard.set(autoUpdateExchangeRate, forKey: Keys.autoUpdateExchangeRate)
            if autoUpdateExchangeRate {
                Task { await refreshExchangeRate(force: false) }
            }
        }
    }
    public private(set) var exchangeRateSnapshot: ExchangeRateSnapshot? = nil
    public private(set) var isSyncingExchangeRate: Bool = false
    public private(set) var exchangeRateError: String? = nil

    // MARK: - Online Model Pricing Sync (models.dev)
    public private(set) var isSyncingPricingCatalog: Bool = false
    public private(set) var pricingSyncNotice: String? = nil
    public private(set) var pricingSyncError: String? = nil

    // MARK: - Budget Tracking & Alerts
    public var budgetSettings: BudgetSettings {
        didSet {
            saveBudgetSettings()
            if budgetSettings.isEnabled && budgetSettings.notifyOnThreshold {
                budgetNotifier.requestPermissionIfNeeded()
            }
            recomputeBudget(notify: false)
        }
    }
    public private(set) var budgetEvaluation: BudgetEvaluation = .inactive

    // MARK: - Precomputed Analytics Snapshots
    public private(set) var dashboardSnapshot: AnalyticsSnapshot = .empty
    /// Unfiltered by agent (for the 3 top Agent summary cards on the Usage page).
    public private(set) var rangeAllAgentsSnapshot: AnalyticsSnapshot = .empty
    /// Precomputed per-request ledger for the active time range (Magpie-style Requests view).
    public private(set) var requestsLedger: RequestsLedgerSnapshot = .empty
    public private(set) var requestsLedgerVersion: UInt64 = 0
    public private(set) var isRequestsLedgerLoading: Bool = false

    public var isRequestsLedgerReadyForCurrentRange: Bool {
        !isRequestsLedgerStale
            && !isRequestsLedgerLoading
            && requestsLedgerTimeRange == timeRange
            && requestsLedgerCustomRange == activeCustomDateRange
    }
    /// Precomputed USD cost per session ID so SessionsView / MenuBarPopover never re-iterate thousands of usageEvents on the main thread.
    public private(set) var sessionCostsUSD: [String: Double] = [:]
    public private(set) var todaySnapshot: AnalyticsSnapshot = .empty
    public private(set) var last7DaysSnapshot: AnalyticsSnapshot = .empty
    public private(set) var last30DaysSnapshot: AnalyticsSnapshot = .empty
    public private(set) var allTimeSnapshot: AnalyticsSnapshot = .empty

    /// Cross-page drilldown hints consumed by RequestsView when jumping from Usage / Models / MenuBar.
    public var pendingRequestsModelFilter: String? = nil
    public var pendingRequestsAgentFilter: AgentSource? = nil
    public var pendingRequestsResetToken: UInt64 = 0

    public func estimatedCostUSD(for session: SessionSummary) -> Double {
        sessionCostsUSD[session.id] ?? pricing.estimateCostUSD(for: session)
    }

    // MARK: - Persistent Settings
    public var sourceConfigs: [SourceConfiguration] {
        didSet {
            saveSourceConfigs()
            armDirectoryWatcher()
        }
    }
    public var pricing: PricingCatalog {
        didSet {
            guard !isHydratingInitialCaches else { return }
            let persistedChanged = oldValue.customRates != pricing.customRates
                || oldValue.currency != pricing.currency
                || oldValue.usdToCnyRate != pricing.usdToCnyRate
            if persistedChanged {
                savePricing()
            }
            if !activeSessions.isEmpty {
                recomputeFilteredSessions()
                recomputeSnapshots()
            }
        }
    }
    public var menuBarDisplayMode: MenuBarDisplayMode {
        didSet { UserDefaults.standard.set(menuBarDisplayMode.rawValue, forKey: Keys.menuBarMode) }
    }
    public var appearance: AppearancePreference {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance)
            applyAppAppearance()
        }
    }
    public var autoRefreshIntervalSeconds: Int {
        didSet {
            UserDefaults.standard.set(autoRefreshIntervalSeconds, forKey: Keys.autoRefreshSeconds)
            restartAutoRefreshLoop()
        }
    }
    /// Bundle ID of user's preferred terminal app for one-click CLI resume (`"auto"` picks installed terminal automatically).
    public var preferredTerminalBundleId: String {
        didSet {
            UserDefaults.standard.set(preferredTerminalBundleId, forKey: Keys.preferredTerminalBundleId)
        }
    }
    public var useDemoData: Bool = false {
        didSet {
            if useDemoData {
                if demoSessions.isEmpty {
                    demoSessions = SampleDataGenerator.generateSessions()
                }
                if demoGitHubActivity == nil {
                    let demoGH = SampleDataGenerator.generateGitHubDemo()
                    demoGitHubActivity = demoGH.github
                    demoLocalGitSummary = demoGH.localGit
                }
                if demoExtensionsInventory.plugins.isEmpty && demoExtensionsInventory.standaloneSkills.isEmpty {
                    demoExtensionsInventory = SampleDataGenerator.generateExtensionsDemo()
                }
                if demoAccountQuotas.isEmpty {
                    demoAccountQuotas = SampleDataGenerator.generateAccountQuotasDemo()
                }
            }
            recomputeAvailableProjects()
            recomputeSubagentMap()
            recomputeFilteredSessions()
            recomputeQuotaDerivedState()
            recomputeSnapshots()
            recomputeToolUsageProfile()
            ensureValidSelection()
        }
    }
    public nonisolated static let showInDockDefaultsKey = "toki.showInDock.v1"
    public nonisolated static let dockVisibilityModeDefaultsKey = "toki.dockVisibilityMode.v1"

    public var dockVisibilityMode: DockVisibilityMode {
        didSet {
            UserDefaults.standard.set(dockVisibilityMode.rawValue, forKey: Self.dockVisibilityModeDefaultsKey)
            UserDefaults.standard.set(dockVisibilityMode != .never, forKey: Self.showInDockDefaultsKey)
            applyDockVisibility(keepCurrentWindowVisible: true)
        }
    }
    public private(set) var launchAtLogin: Bool = false
    public private(set) var launchAtLoginError: String? = nil

    private actor KnowledgeSaveQueue {
        func persist(_ data: SessionKnowledgeData) {
            SessionKnowledgeStore.save(data)
        }
    }

    private let store: SessionIndexStore
    private let searchIndex = SessionSearchIndex()
    private let knowledgeSaveQueue = KnowledgeSaveQueue()
    private let githubClient = GitHubClient()
    private let exchangeRateClient = ExchangeRateClient()
    private let modelsDevClient = ModelsDevPricingClient()
    private let quotaClient = AccountQuotaClient()
    private let budgetNotifier: BudgetNotifier
    private let directoryWatcher = DirectoryWatcher()
    private var cachedGitHubToken: String? = nil
    private var autoRefreshTask: Task<Void, Never>?
    private var searchIndexTask: Task<Void, Never>?
    private var knowledgePersistTask: Task<Void, Never>?
    private var pendingFTSAnnotationSessionIds: Set<String> = []
    private var isScanInFlight: Bool = false
    private var needsRescanAfterCurrent: Bool = false
    private var pendingRescanNonSilent: Bool = false
    private var scanGeneration: UInt64 = 0
    private var searchIndexSyncGeneration: UInt64 = 0
    private var githubSyncGeneration: UInt64 = 0
    private var lastLocalGitScanAt: Date = .distantPast
    private var lastQuotaAutoRefreshAt: Date = .distantPast
    private var lastQuotaRecomputeAt: Date = .distantPast
    private var expiredQuotaRefreshAt: [AgentSource: Date] = [:]
    private var lastAnalyticsDayKey: String = ""
    private var lastSessionsSignature: Int = 0
    private var cachedMonthCostUSD: Double = 0.0
    private var fullAnalyticsGeneration: UInt64 = 0
    private var filteredAnalyticsGeneration: UInt64 = 0
    private var ledgerGeneration: UInt64 = 0
    private var toolProfileGeneration: UInt64 = 0
    private var hasComputedBundle: Bool = false
    private var isHydratingInitialCaches: Bool = false
    private var isRequestsLedgerStale: Bool = true
    private var requestsLedgerObserved: Bool = false
    private var requestsLedgerTimeRange: UsageTimeRange? = nil
    private var requestsLedgerCustomRange: CustomDateRange? = nil
    private var cachedCustomSnapshot: AnalyticsSnapshot? = nil
    private var cachedCustomRange: CustomDateRange? = nil
    @ObservationIgnored private var effectiveAppearanceObservation: NSKeyValueObservation? = nil
    @ObservationIgnored private var systemThemeObserver: NSObjectProtocol? = nil
    @ObservationIgnored private var appliedDockIconIsDark: Bool? = nil
    @ObservationIgnored private var windowCloseObserver: NSObjectProtocol? = nil
    @ObservationIgnored private var windowKeyObserver: NSObjectProtocol? = nil
    @ObservationIgnored private var openMainWindowHandler: (() -> Void)? = nil

    private static var didRunLegacyMigration = false

    private enum Keys {
        static let migratedFromRetoken = "toki.migratedFromRetoken.v1"
        static let sourceConfigs = "toki.sourceConfigs.v1"
        static let pricing = "toki.pricing.v1"
        static let menuBarMode = "toki.menuBarDisplayMode.v2"
        static let appearance = "toki.appearance.v1"
        static let autoRefreshSeconds = "toki.autoRefreshSeconds.v1"
        static let preferredTerminalBundleId = "toki.terminal.preferredBundleId.v1"
        static let githubUsername = "toki.github.username.v1"
        static let githubAutoImportSuppressed = "toki.github.autoImportSuppressed.v1"
        static let budgetSettings = "toki.budget.settings.v1"
        static let autoUpdateExchangeRate = "toki.fx.autoUpdate.v1"
        static let enableOnlineQuotaSync = "toki.quota.onlineSync.v1"
        static let enableQuotaNotifications = "toki.quota.notifications.v1"
        static let sidebarVisible = "toki.ui.sidebarVisible.v1"
        static let customDateRange = "toki.customDateRange.v1"
    }

    /// One-time, idempotent migration from legacy `Retoken` (`com.retoken.app`) UserDefaults and
    /// Application Support / Caches directories into `Toki` (`com.toki.app`), preserving all settings.
    public static func migrateLegacyStorageAndDefaultsIfNeeded() {
        guard !didRunLegacyMigration else { return }
        didRunLegacyMigration = true

        _ = AppStoragePaths.migrateLegacyDirectoriesIfNeeded()

        let std = UserDefaults.standard
        guard !std.bool(forKey: Keys.migratedFromRetoken) else { return }

        let legacySuite = UserDefaults(suiteName: AppIdentity.legacyBundleIdentifier)
        let keyMapping: [(old: String, new: String)] = [
            ("retoken.showInDock.v1", Self.showInDockDefaultsKey),
            ("retoken.sourceConfigs.v1", Keys.sourceConfigs),
            ("retoken.pricing.v1", Keys.pricing),
            ("retoken.menuBarDisplayMode.v2", Keys.menuBarMode),
            ("retoken.appearance.v1", Keys.appearance),
            ("retoken.autoRefreshSeconds.v1", Keys.autoRefreshSeconds),
            ("retoken.terminal.preferredBundleId.v1", Keys.preferredTerminalBundleId),
            ("retoken.github.username.v1", Keys.githubUsername),
            ("retoken.budget.settings.v1", Keys.budgetSettings),
            ("retoken.fx.autoUpdate.v1", Keys.autoUpdateExchangeRate),
            ("retoken.quota.onlineSync.v1", Keys.enableOnlineQuotaSync),
            ("retoken.quota.notifications.v1", Keys.enableQuotaNotifications),
            ("retoken.ui.sidebarVisible.v1", Keys.sidebarVisible),
            ("retoken.budget.sentNotifications.v1", "toki.budget.sentNotifications.v1"),
            ("retoken.quota.lowWindows.v1", "toki.quota.lowWindows.v1")
        ]

        for pair in keyMapping {
            guard std.object(forKey: pair.new) == nil else { continue }
            if let value = legacySuite?.object(forKey: pair.old) ?? std.object(forKey: pair.old) {
                std.set(value, forKey: pair.new)
            }
        }
        std.set(true, forKey: Keys.migratedFromRetoken)
    }

    public init(store: SessionIndexStore = SessionIndexStore()) {
        Self.migrateLegacyStorageAndDefaultsIfNeeded()
        self.store = store
        self.budgetNotifier = BudgetNotifier()
        self.liveKnowledgeData = SessionKnowledgeStore.load()
        self.sourceConfigs = Self.loadSourceConfigs()
        self.pricing = Self.loadPricing()
        self.githubUsername = UserDefaults.standard.string(forKey: Keys.githubUsername) ?? ""
        let initialToken = KeychainTokenStore.loadToken()
        self.cachedGitHubToken = initialToken
        self.hasGitHubToken = !(initialToken ?? "").isEmpty
        let storedAutoFX = UserDefaults.standard.object(forKey: Keys.autoUpdateExchangeRate) as? Bool
        self.autoUpdateExchangeRate = storedAutoFX ?? true
        let storedQuotaSync = UserDefaults.standard.object(forKey: Keys.enableOnlineQuotaSync) as? Bool
        self.enableOnlineQuotaSync = storedQuotaSync ?? true
        let storedQuotaNotify = UserDefaults.standard.object(forKey: Keys.enableQuotaNotifications) as? Bool
        self.enableQuotaNotifications = storedQuotaNotify ?? true
        self.dockVisibilityMode = DockVisibilityMode.loadFromDefaults()
        let storedSidebar = UserDefaults.standard.object(forKey: Keys.sidebarVisible) as? Bool
        self.isSidebarVisible = storedSidebar ?? true
        self.customDateRange = Self.loadCustomDateRange()
        self.budgetSettings = Self.loadBudgetSettings()

        if let rawMode = UserDefaults.standard.string(forKey: Keys.menuBarMode),
           let mode = MenuBarDisplayMode(rawValue: rawMode) {
            self.menuBarDisplayMode = mode
        } else {
            self.menuBarDisplayMode = .twoLine
        }

        if let rawApp = UserDefaults.standard.string(forKey: Keys.appearance),
           let pref = AppearancePreference(rawValue: rawApp) {
            self.appearance = pref
        } else {
            self.appearance = .system
        }

        let storedInterval = UserDefaults.standard.object(forKey: Keys.autoRefreshSeconds) as? Int
        self.autoRefreshIntervalSeconds = storedInterval ?? 30
        self.preferredTerminalBundleId = UserDefaults.standard.string(forKey: Keys.preferredTerminalBundleId) ?? "auto"

        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)

        Task {
            applyAppAppearance()

            // Hydrate all 4 local disk caches in parallel and batch-apply pricing once (avoids 3 redundant startup recomputes).
            async let fxTask = exchangeRateClient.loadCached()
            async let pricingTask = modelsDevClient.loadCached()
            async let ghTask = githubClient.loadCachedSnapshot()
            async let quotasTask = quotaClient.loadCachedSnapshots()

            let (cachedFX, cachedPricing, cachedGH, cachedQ) = await (fxTask, pricingTask, ghTask, quotasTask)

            isHydratingInitialCaches = true
            var updatedPricing = self.pricing
            var pricingDirty = false
            if let cachedFX {
                self.exchangeRateSnapshot = cachedFX
                if self.autoUpdateExchangeRate {
                    updatedPricing.usdToCnyRate = (cachedFX.usdToCny * 10000).rounded() / 10000
                    pricingDirty = true
                }
            }
            if let cachedPricing {
                updatedPricing.syncedRates = cachedPricing.rates
                updatedPricing.lastModelsDevSyncAt = cachedPricing.syncedAt
                pricingDirty = true
            }
            if pricingDirty {
                self.pricing = updatedPricing
            }
            isHydratingInitialCaches = false

            if let cachedGH {
                self.githubActivity = cachedGH
                if self.githubUsername.isEmpty {
                    self.githubUsername = cachedGH.username
                }
            }
            if !cachedQ.isEmpty {
                self.accountQuotas = cachedQ
            }

            await refresh()
            armDirectoryWatcher()
            Task { await self.refreshAccountQuotas(force: false) }
            Task { await self.refreshSkills() }
            if self.autoUpdateExchangeRate {
                Task { await self.refreshExchangeRate(force: false) }
            }
            Task { await self.autoSyncModelsDevPricingIfStale() }
            await refreshGitHub(force: false)
            restartAutoRefreshLoop()
        }
    }

    public func refreshLaunchAtLoginStatus() {
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchAtLoginError = "无法更改自启状态：\(error.localizedDescription)"
        }
    }

    public func applyAppAppearance() {
        guard let app = NSApp else { return }
        switch appearance {
        case .system:
            app.appearance = nil
        case .light:
            app.appearance = NSAppearance(named: .aqua)
        case .dark:
            app.appearance = NSAppearance(named: .darkAqua)
        }
        startObservingSystemAppearanceIfNeeded(for: app)
        syncDockIconToEffectiveAppearance()
    }

    private func startObservingSystemAppearanceIfNeeded(for app: NSApplication) {
        if effectiveAppearanceObservation == nil {
            effectiveAppearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.syncDockIconToEffectiveAppearance()
                }
            }
        }
        if systemThemeObserver == nil {
            systemThemeObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.syncDockIconToEffectiveAppearance(force: true)
                    }
                }
            }
        }
    }

    public func syncDockIconToEffectiveAppearance(force: Bool = false) {
        guard let app = NSApp else { return }
        let isDark: Bool
        switch appearance {
        case .dark:
            isDark = true
        case .light:
            isDark = false
        case .system:
            isDark = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        guard force || appliedDockIconIsDark != isDark else { return }
        if let icon = AgentIconCache.dockIconImage(isDark: isDark) {
            app.applicationIconImage = icon
            appliedDockIconIsDark = isDark
        }
    }

    /// Distinguishes Toki's main desktop window from MenuBarExtra popovers, status bar windows, and panels.
    public static func isMainAppWindow(_ window: NSWindow) -> Bool {
        if window is NSPanel { return false }
        let className = NSStringFromClass(type(of: window))
        if className.contains("StatusBar") || className.contains("MenuBarExtra") || className.contains("Popover") {
            return false
        }
        if let rawId = window.identifier?.rawValue, rawId == "main" || rawId.hasPrefix("main-") {
            return true
        }
        return window.title == "Toki" && window.styleMask.contains(.closable) && window.canBecomeMain
    }

    public func hasOpenMainWindow(excluding closingWindow: NSWindow? = nil) -> Bool {
        guard let app = NSApp else { return false }
        return app.windows.contains { win in
            guard win !== closingWindow, Self.isMainAppWindow(win) else { return false }
            return win.isVisible || win.isMiniaturized
        }
    }

    public func registerMainWindowOpener(_ opener: @escaping () -> Void) {
        openMainWindowHandler = opener
        startObservingWindowLifecycleIfNeeded()
    }

    private func startObservingWindowLifecycleIfNeeded() {
        guard windowCloseObserver == nil else { return }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Wait one runloop tick so AppKit completes the close animation before re-evaluating open main windows.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.applyDockVisibility(keepCurrentWindowVisible: false)
                }
            }
        }

        windowKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let keyWindow = NSApp?.keyWindow, Self.isMainAppWindow(keyWindow) else { return }
                if self.dockVisibilityMode == .whenWindowOpen {
                    self.applyDockVisibility(keepCurrentWindowVisible: false, assumeMainWindowOpen: true)
                }
            }
        }
    }

    /// Ensures the Dock icon & activation policy are prepared immediately before opening or focusing the main window.
    public func prepareForShowingMainWindow() {
        guard let app = NSApp else { return }
        startObservingWindowLifecycleIfNeeded()
        let shouldShowDock = dockVisibilityMode != .never
        if shouldShowDock && app.activationPolicy() != .regular {
            app.setActivationPolicy(.regular)
            syncDockIconToEffectiveAppearance(force: true)
            DispatchQueue.main.async { [weak self] in
                self?.syncDockIconToEffectiveAppearance(force: true)
            }
        }
    }

    /// Reopens and focuses the main window (used by Menu Bar popover and `applicationShouldHandleReopen`).
    public func reopenMainWindow() {
        prepareForShowingMainWindow()
        if let openHandler = openMainWindowHandler {
            openHandler()
        }
        guard let app = NSApp else { return }
        app.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in
            guard let self, let app = NSApp else { return }
            app.activate(ignoringOtherApps: true)
            if let win = app.windows.first(where: { Self.isMainAppWindow($0) }) {
                if win.isMiniaturized {
                    win.deminiaturize(nil)
                }
                win.makeKeyAndOrderFront(nil)
            }
            if self.dockVisibilityMode != .never {
                self.syncDockIconToEffectiveAppearance(force: true)
            }
        }
    }

    public func applyDockVisibility(keepCurrentWindowVisible: Bool = false, assumeMainWindowOpen: Bool = false) {
        guard let app = NSApp else { return }
        startObservingWindowLifecycleIfNeeded()

        let shouldShowDock: Bool
        switch dockVisibilityMode {
        case .always:
            shouldShowDock = true
        case .never:
            shouldShowDock = false
        case .whenWindowOpen:
            shouldShowDock = assumeMainWindowOpen || hasOpenMainWindow()
        }

        let target: NSApplication.ActivationPolicy = shouldShowDock ? .regular : .accessory
        if app.activationPolicy() != target {
            let activeWin = app.keyWindow ?? app.windows.first(where: { Self.isMainAppWindow($0) && $0.isVisible })
            app.setActivationPolicy(target)
            if target == .regular {
                // Re-apply adaptive Sun/Moon Dock icon because switching `.accessory -> .regular` can reload static `.icns`.
                syncDockIconToEffectiveAppearance(force: true)
                DispatchQueue.main.async { [weak self] in
                    self?.syncDockIconToEffectiveAppearance(force: true)
                }
            }
            if keepCurrentWindowVisible {
                DispatchQueue.main.async {
                    app.activate(ignoringOtherApps: true)
                    activeWin?.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    // MARK: - Active Session Collection
    public var activeSessions: [SessionSummary] {
        useDemoData ? demoSessions : liveSessions
    }

    /// Cached sorted unique project names (recomputed only when `activeSessions` changes, never per SwiftUI view render).
    public private(set) var availableProjects: [String] = []

    private func recomputeAvailableProjects() {
        let names = Set(activeSessions.map(\.projectName))
        availableProjects = names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Precomputed recent existing project directories (populated off the main thread so menu-bar context menus never call stat() synchronously).
    public private(set) var recentProjectDirectories: [RecentProjectDirectory] = []

    public func sessionCount(for source: AgentSource?) -> Int {
        activeSessions.filter { session in
            if !includeSubagents && session.isSubagent { return false }
            if let source, session.source != source { return false }
            return true
        }.count
    }

    private func recomputeSubagentMap() {
        let sessions = activeSessions
        var summaryIdByRawId: [String: String] = [:]
        for s in sessions where !s.isSubagent {
            summaryIdByRawId["\(s.source.rawValue):\(s.sessionId)"] = s.id
        }
        var children: [String: [SessionSummary]] = [:]
        for s in sessions where s.isSubagent {
            guard let parentRaw = s.parentSessionId, !parentRaw.isEmpty else { continue }
            let lookupKey = "\(s.source.rawValue):\(parentRaw)"
            if let parentId = summaryIdByRawId[lookupKey], parentId != s.id {
                children[parentId, default: []].append(s)
            }
        }
        for key in children.keys {
            children[key]?.sort { $0.startedAt < $1.startedAt }
        }
        subagentsByParentId = children
    }

    public func childSubagents(for session: SessionSummary) -> [SessionSummary] {
        subagentsByParentId[session.id] ?? []
    }

    public func combinedCostUSD(for session: SessionSummary) -> Double {
        let base = estimatedCostUSD(for: session)
        guard let kids = subagentsByParentId[session.id], !kids.isEmpty else { return base }
        return kids.reduce(base) { $0 + estimatedCostUSD(for: $1) }
    }

    public func combinedTotalTokens(for session: SessionSummary) -> Int {
        let base = session.totalUsage.totalTokens
        guard let kids = subagentsByParentId[session.id], !kids.isEmpty else { return base }
        return kids.reduce(base) { $0 + $1.totalUsage.totalTokens }
    }

    private func recomputeFilteredSessions() {
        let query = sessionSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let annotations = knowledgeData.annotations
        let tagFilterLower = sessionTagFilter?.lowercased()

        let filtered = activeSessions.filter { session in
            if !includeSubagents && session.isSubagent { return false }
            if let src = sessionSourceFilter, session.source != src { return false }
            if let proj = sessionProjectFilter, session.projectName != proj { return false }
            let ann = annotations[session.id]
            if sessionOnlyStarred && !(ann?.isStarred ?? false) { return false }
            if let tagFilterLower {
                let hasTag = ann?.tags.contains(where: { $0.lowercased() == tagFilterLower }) ?? false
                if !hasTag { return false }
            }
            if !query.isEmpty {
                let matched = session.title.localizedCaseInsensitiveContains(query)
                    || session.projectName.localizedCaseInsensitiveContains(query)
                    || (session.projectPath?.localizedCaseInsensitiveContains(query) ?? false)
                    || session.primaryModel.localizedCaseInsensitiveContains(query)
                    || (session.gitBranch?.localizedCaseInsensitiveContains(query) ?? false)
                    || session.firstPromptPreview.localizedCaseInsensitiveContains(query)
                    || session.sessionId.localizedCaseInsensitiveContains(query)
                    || session.source.displayName.localizedCaseInsensitiveContains(query)
                    || session.touchedFiles.contains(where: { $0.localizedCaseInsensitiveContains(query) })
                    || (ann?.tags.contains(where: { $0.localizedCaseInsensitiveContains(query) }) ?? false)
                    || (ann?.note.localizedCaseInsensitiveContains(query) ?? false)
                if !matched {
                    return false
                }
            }
            return true
        }

        let pinnedIds = knowledgeData.pinnedSessionIds
        let costs = sessionCostsUSD
        let catalog = pricing
        let order = sessionSortOrder

        filteredSessions = filtered.sorted { lhs, rhs in
            let lPin = pinnedIds.contains(lhs.id)
            let rPin = pinnedIds.contains(rhs.id)
            if lPin != rPin { return lPin }
            switch order {
            case .recent:
                return lhs.updatedAt > rhs.updatedAt
            case .mostTokens:
                return lhs.totalUsage.totalTokens > rhs.totalUsage.totalTokens
            case .highestCost:
                let lCost = costs[lhs.id] ?? catalog.estimateCostUSD(for: lhs)
                let rCost = costs[rhs.id] ?? catalog.estimateCostUSD(for: rhs)
                return lCost > rCost
            case .mostMessages:
                return lhs.messageCount > rhs.messageCount
            }
        }
    }

    public var selectedSession: SessionSummary? {
        guard let id = selectedSessionId else { return nil }
        return activeSessions.first { $0.id == id }
    }

    public var menuBarImage: NSImage {
        let level: BudgetAlertLevel = budgetSettings.highlightMenuBar ? budgetEvaluation.overallLevel : .normal
        let quotaStr = lowestRemainingQuotaPercent.map { "\($0)%" } ?? "--"
        return MenuBarImageRenderer.render(
            mode: menuBarDisplayMode,
            tokensText: TokenFormatter.compact(todaySnapshot.totalUsage.totalTokens),
            costText: pricing.formatCost(usd: todaySnapshot.totalCostUSD, compact: true),
            quotaText: quotaStr,
            alertLevel: level
        )
    }

    public func cycleAppearance() {
        switch appearance {
        case .system: appearance = .dark
        case .dark: appearance = .light
        case .light: appearance = .system
        }
    }

    // MARK: - Actions
    public func refresh(silent: Bool = false) async {
        if isScanInFlight {
            needsRescanAfterCurrent = true
            if !silent {
                pendingRescanNonSilent = true
            }
            return
        }
        isScanInFlight = true
        if !silent {
            isScanning = true
        }
        defer {
            isScanInFlight = false
            if isScanning {
                isScanning = false
            }
            if needsRescanAfterCurrent {
                let nextSilent = !pendingRescanNonSilent
                needsRescanAfterCurrent = false
                pendingRescanNonSilent = false
                Task { await self.refresh(silent: nextSilent) }
            }
        }

        let myScanGen = scanGeneration
        let configs = sourceConfigs
        let result = await store.scan(configurations: configs)
        guard scanGeneration == myScanGen else {
            needsRescanAfterCurrent = true
            return
        }
        let now = Date()
        let currentDayKey = Self.localDayKey(for: now)
        let dayRolledOver = !lastAnalyticsDayKey.isEmpty && lastAnalyticsDayKey != currentDayKey
        let newSignature = Self.sessionsSignature(for: result.sessions)

        // O(1) change check + signature guard so file swaps with equal count & midnight rollovers are never missed.
        let sessionsChanged = lastScannedAt == nil
            || result.parsedFileCount > 0
            || result.sessions.count != liveSessions.count
            || newSignature != lastSessionsSignature
        let statusesChanged = result.statuses != sourceStatuses

        if statusesChanged {
            sourceStatuses = result.statuses
        }
        if sessionsChanged || lastScannedAt == nil {
            lastScannedAt = result.scannedAt
        }

        if result.parsedFileCount == 0 && result.cacheHitCount > 0 {
            lastScanSummary = "命中缓存 \(result.cacheHitCount) 个会话"
        } else {
            lastScanSummary = "更新 \(result.parsedFileCount) 个 · 缓存 \(result.cacheHitCount) 个"
        }

        checkExpiredQuotaWindowsIfNeeded(now: now)

        let hadLiveActivity = todaySnapshot.speedStats.isLiveActive
        guard sessionsChanged || hadLiveActivity || dayRolledOver else { return }
        if !sessionsChanged && (hadLiveActivity || dayRolledOver) {
            recomputeSnapshots()
            return
        }

        let previousById = Dictionary(
            liveSessions.map { ($0.id, $0) },
            uniquingKeysWith: { lhs, rhs in lhs.updatedAt >= rhs.updatedAt ? lhs : rhs }
        )
        liveSessions = result.sessions
        lastSessionsSignature = newSignature
        recomputeAvailableProjects()
        recomputeSubagentMap()
        recomputeFilteredSessions()

        var selectedNeedsHotReload: SessionSummary? = nil
        if result.parsedFileCount > 0 || result.sessions.count != previousById.count || sessionsChanged {
            let liveById = Dictionary(
                liveSessions.map { ($0.id, $0) },
                uniquingKeysWith: { lhs, rhs in lhs.updatedAt >= rhs.updatedAt ? lhs : rhs }
            )
            for key in Array(loadedTranscripts.keys) {
                guard let updated = liveById[key] else {
                    evictTranscript(forKey: key)
                    continue
                }
                if let prev = previousById[key],
                   (prev.fileSize != updated.fileSize
                    || abs(prev.fileModifiedAt.timeIntervalSince(updated.fileModifiedAt)) >= 0.5
                    || prev.auxiliaryFingerprint != updated.auxiliaryFingerprint) {
                    evictTranscript(forKey: key)
                    if selectedSessionId == key {
                        selectedNeedsHotReload = updated
                    }
                }
            }
        }

        recomputeSnapshots()
        recomputeToolUsageProfile()
        scheduleSearchIndexSync()
        ensureValidSelection()

        if let toReload = selectedNeedsHotReload {
            Task { await self.loadTranscriptIfNeeded(for: toReload) }
        }

        // Refresh local .git productivity stats at most once per 90s
        if Date().timeIntervalSince(lastLocalGitScanAt) >= 90 {
            Task { await self.refreshLocalGit() }
        }
        // Strictly throttle background quota refreshes to at most once every 90s (never spawn CLIs on every 3s log write!)
        if Date().timeIntervalSince(lastQuotaAutoRefreshAt) >= 90 {
            Task { await self.refreshAccountQuotas(force: false) }
        }
    }

    // MARK: - GitHub & Local Git Actions
    public func refreshLocalGit(force: Bool = false) async {
        if !force && Date().timeIntervalSince(lastLocalGitScanAt) < 15 { return }
        lastLocalGitScanAt = Date()
        let paths = liveSessions.compactMap(\.projectPath)
        let summary = await LocalGitScanner.scan(projectPaths: paths, daysBack: 365)
        self.localGitSummary = summary
    }

    public func refreshGitHub(force: Bool = false) async {
        guard !isSyncingGitHub else { return }
        let syncGen = githubSyncGeneration
        isSyncingGitHub = true
        githubError = nil
        defer { isSyncingGitHub = false }

        // Automatically inherit local `gh` CLI OAuth token (saved 0600 locally, zero Retoken Keychain prompts)
        // when no private token is configured yet — unless the user explicitly disconnected GitHub.
        let autoImportSuppressed = UserDefaults.standard.bool(forKey: Keys.githubAutoImportSuppressed)
        if (cachedGitHubToken ?? "").isEmpty && !autoImportSuppressed {
            let detectedToken = await Task.detached(priority: .utility) {
                GitHubClient.detectGHCLIToken()
            }.value
            guard githubSyncGeneration == syncGen else { return }
            if let detectedToken, !detectedToken.isEmpty {
                _ = KeychainTokenStore.saveToken(detectedToken)
                cachedGitHubToken = detectedToken
                hasGitHubToken = true
            }
        }

        let token = cachedGitHubToken
        let hasCreds = !githubUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !(token ?? "").isEmpty
        guard hasCreds else { return }

        if !force, let existing = githubActivity,
           Date().timeIntervalSince(existing.fetchedAt) < 600,
           (token == nil || existing.includesPrivate) {
            return
        }

        do {
            let snapshot = try await githubClient.fetchActivity(username: githubUsername, token: token)
            guard githubSyncGeneration == syncGen else { return }
            self.githubActivity = snapshot
            if self.githubUsername.isEmpty {
                self.githubUsername = snapshot.username
            }
        } catch {
            guard githubSyncGeneration == syncGen else { return }
            self.githubError = error.localizedDescription
        }
    }

    public func saveGitHubToken(_ rawToken: String) async {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            KeychainTokenStore.deleteToken()
            cachedGitHubToken = nil
            hasGitHubToken = false
        } else {
            UserDefaults.standard.set(false, forKey: Keys.githubAutoImportSuppressed)
            _ = KeychainTokenStore.saveToken(trimmed)
            cachedGitHubToken = trimmed
            hasGitHubToken = true
        }
        await refreshGitHub(force: true)
    }

    @discardableResult
    public func importTokenFromGHCLI() async -> Bool {
        UserDefaults.standard.set(false, forKey: Keys.githubAutoImportSuppressed)
        githubError = nil
        let syncGen = githubSyncGeneration
        isSyncingGitHub = true
        let projectPaths = liveSessions.compactMap(\.projectPath)
        let detected = await Task.detached(priority: .userInitiated) {
            GitHubClient.detectLocalAuth(knownProjectPaths: projectPaths)
        }.value
        isSyncingGitHub = false
        guard githubSyncGeneration == syncGen else { return false }

        if let token = detected.token, !token.isEmpty {
            _ = KeychainTokenStore.saveToken(token)
            cachedGitHubToken = token
            hasGitHubToken = true
            if let user = detected.username, !user.isEmpty, githubUsername.isEmpty {
                githubUsername = user
            }
            await refreshGitHub(force: true)
            return githubError == nil
        }

        if let user = detected.username, !user.isEmpty {
            githubUsername = user
            await refreshGitHub(force: true)
            if githubError == nil {
                githubError = "本机未安装 gh CLI 且无 Git HTTPS Token，已自动识别 @\(user) 同步公开贡献；如需包含私有仓库，请点击「创建只读 Token」。"
            }
            return githubError == nil
        }

        githubError = "本机未检测到 gh CLI 或 Git HTTPS 凭证（浏览器登录状态 macOS 应用无法直接读取）。可直接填用户名看公开贡献，或点「创建只读 Token」5 秒同步私有仓库。"
        return false
    }

    public func disconnectGitHub() async {
        githubSyncGeneration &+= 1
        UserDefaults.standard.set(true, forKey: Keys.githubAutoImportSuppressed)
        KeychainTokenStore.deleteToken()
        cachedGitHubToken = nil
        hasGitHubToken = false
        githubUsername = ""
        githubActivity = nil
        githubError = nil
        await githubClient.clearCache()
    }

    // MARK: - Live Exchange Rate Actions
    public func refreshExchangeRate(force: Bool = false) async {
        guard !isSyncingExchangeRate else { return }
        if !force, let existing = exchangeRateSnapshot, Date().timeIntervalSince(existing.fetchedAt) < 6 * 3600 {
            return
        }
        isSyncingExchangeRate = true
        exchangeRateError = nil
        defer { isSyncingExchangeRate = false }

        do {
            let snap = try await exchangeRateClient.fetchLatestUSDToCNY()
            exchangeRateSnapshot = snap
            pricing.usdToCnyRate = (snap.usdToCny * 10000).rounded() / 10000
        } catch {
            exchangeRateError = error.localizedDescription
        }
    }

    public func setManualExchangeRate(_ rate: Double) {
        let clamped = min(20.0, max(3.0, rate))
        autoUpdateExchangeRate = false
        pricing.usdToCnyRate = (clamped * 10000).rounded() / 10000
    }

    // MARK: - Installed Extensions (Plugins, Skills & MCP) Actions
    public func refreshSkills() async {
        guard !isScanningSkills else { return }
        isScanningSkills = true
        defer { isScanningSkills = false }

        let workspaces = liveSessions.compactMap(\.projectPath)
        let scanned = await SkillManager.scanInventory(workspacePaths: workspaces)
        extensionsInventory = scanned
        recomputeToolUsageProfile()
    }

    // MARK: - Tool Call & Extension Usage Profile
    public func recomputeToolUsageProfile() {
        toolProfileGeneration &+= 1
        let gen = toolProfileGeneration
        let sessions = activeSessions
        let inventory = activeExtensionsInventory
        let horizon = toolUsageHorizon
        let srcFilter = toolUsageSourceFilter
        let now = Date()

        Task.detached(priority: .userInitiated) { [weak self] in
            let profile = ToolUsageAnalyticsEngine.compute(
                sessions: sessions,
                inventory: inventory,
                horizon: horizon,
                sourceFilter: srcFilter,
                referenceDate: now
            )
            await MainActor.run {
                guard let self, self.toolProfileGeneration == gen else { return }
                self.toolUsageProfile = profile
            }
        }
    }

    public func jumpToExtension(category: String, itemId: String) {
        pendingSkillsJumpCategory = category
        pendingSkillsJumpItemId = itemId
        pendingSkillsJumpToken &+= 1
        selectedTab = .skills
    }

    // MARK: - Knowledge Base (Bookmarks, Tags, Notes, FTS5 Full-Text Search & Distillation)
    public func annotation(for sessionId: String) -> SessionAnnotation {
        knowledgeData.annotations[sessionId] ?? SessionAnnotation(sessionId: sessionId)
    }

    public func isStarred(_ sessionId: String) -> Bool {
        knowledgeData.annotations[sessionId]?.isStarred ?? false
    }

    public func isPinned(_ sessionId: String) -> Bool {
        knowledgeData.annotations[sessionId]?.isPinned ?? false
    }

    public func toggleStar(for sessionId: String) {
        mutateAnnotation(for: sessionId) { $0.isStarred.toggle() }
    }

    public func togglePin(for sessionId: String) {
        mutateAnnotation(for: sessionId) { $0.isPinned.toggle() }
    }

    public func addTag(_ tag: String, to sessionId: String) {
        mutateAnnotation(for: sessionId) { ann in
            ann.tags = SessionAnnotation.normalizeTags(ann.tags + [tag])
        }
    }

    public func removeTag(_ tag: String, from sessionId: String) {
        let lower = tag.lowercased()
        mutateAnnotation(for: sessionId) { ann in
            ann.tags.removeAll { $0.lowercased() == lower }
        }
    }

    public func updateNote(_ note: String, for sessionId: String) {
        mutateAnnotation(for: sessionId, debounceMs: 300) { ann in
            ann.note = note
        }
    }

    private func mutateAnnotation(
        for sessionId: String,
        debounceMs: Int = 0,
        _ mutate: (inout SessionAnnotation) -> Void
    ) {
        let base = useDemoData ? demoKnowledgeData : liveKnowledgeData
        var ann = base.annotations[sessionId] ?? SessionAnnotation(sessionId: sessionId)
        mutate(&ann)
        ann.updatedAt = Date()
        var next = base
        if ann.isEmpty {
            next.annotations.removeValue(forKey: sessionId)
        } else {
            next.annotations[sessionId] = ann
        }
        if useDemoData {
            demoKnowledgeData = next
            recomputeFilteredSessions()
            return
        }

        liveKnowledgeData = next
        recomputeFilteredSessions()
        pendingFTSAnnotationSessionIds.insert(sessionId)

        knowledgePersistTask?.cancel()
        let saveQueue = knowledgeSaveQueue
        let idx = searchIndex
        knowledgePersistTask = Task { @MainActor [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMs))
            }
            guard !Task.isCancelled, let self else { return }
            let snapshotToSave = self.liveKnowledgeData
            let dirtyIds = self.pendingFTSAnnotationSessionIds
            self.pendingFTSAnnotationSessionIds.removeAll()
            let annotationsById = snapshotToSave.annotations
            await saveQueue.persist(snapshotToSave)
            for sid in dirtyIds {
                await idx.updateAnnotation(sessionId: sid, annotation: annotationsById[sid])
            }
        }
    }

    public func saveDistilledSkill(slug: String, markdown: String, overwrite: Bool = false) async throws -> URL {
        let url = try await Task.detached(priority: .userInitiated) {
            try SessionKnowledgeDistiller.saveSkillDraft(slug: slug, markdown: markdown, overwrite: overwrite)
        }.value
        await refreshSkills()
        return url
    }

    public func scheduleSearchIndexSync() {
        guard !useDemoData else { return }
        searchIndexTask?.cancel()
        searchIndexSyncGeneration &+= 1
        let syncGen = searchIndexSyncGeneration
        let sessions = liveSessions
        let annotations = liveKnowledgeData.annotations
        let idx = searchIndex
        searchIndexTask = Task.detached(priority: .utility) { [weak self] in
            let progressHandler: @Sendable (SearchIndexStatus) -> Void = { [weak self] status in
                Task { @MainActor in
                    guard let self, self.searchIndexSyncGeneration == syncGen else { return }
                    self.searchIndexStatus = status
                }
            }
            let finalStatus = await idx.syncIndex(
                sessions: sessions,
                annotations: annotations,
                onProgress: progressHandler
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.searchIndexSyncGeneration == syncGen else { return }
                self.searchIndexStatus = finalStatus
            }
        }
    }

    public func searchKnowledgeBase(
        query: String,
        sourceFilter: AgentSource? = nil,
        projectFilter: String? = nil,
        scope: SearchScopeFilter = .all,
        onlyStarred: Bool = false,
        tagFilter: String? = nil,
        limit: Int = 50
    ) async -> [SessionSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var allowedIds: Set<String>? = nil
        if onlyStarred || tagFilter != nil {
            let tagLower = tagFilter?.lowercased()
            let matching = activeSessions.filter { s in
                let ann = knowledgeData.annotations[s.id]
                if onlyStarred && !(ann?.isStarred ?? false) { return false }
                if let tagLower, !(ann?.tags.contains(where: { $0.lowercased() == tagLower }) ?? false) {
                    return false
                }
                return true
            }.map(\.id)
            allowedIds = Set(matching)
            if allowedIds?.isEmpty == true { return [] }
        }

        if useDemoData {
            let sessions = demoSessions
            var transcripts: [String: SessionTranscript] = [:]
            for s in sessions {
                transcripts[s.id] = loadedTranscripts[s.id] ?? SampleDataGenerator.generateTranscript(for: s)
            }
            return SessionSearchIndex.searchInMemory(
                query: trimmed,
                sessions: sessions,
                transcripts: transcripts,
                annotations: knowledgeData.annotations,
                sourceFilter: sourceFilter,
                projectFilter: projectFilter,
                scope: scope,
                allowedSessionIds: allowedIds,
                limit: limit
            )
        }

        return await searchIndex.search(
            query: trimmed,
            sourceFilter: sourceFilter,
            projectFilter: projectFilter,
            scope: scope,
            allowedSessionIds: allowedIds,
            limit: limit
        )
    }

    public func removeInstalledSkill(_ skill: InstalledSkill) async {
        skillActionError = nil
        skillActionNotice = nil

        if useDemoData {
            guard skill.isRemovable else {
                skillActionError = SkillManagerError.builtInProtected.localizedDescription
                return
            }
            demoExtensionsInventory.standaloneSkills.removeAll { $0.id == skill.id }
            for idx in demoExtensionsInventory.plugins.indices {
                demoExtensionsInventory.plugins[idx].skills.removeAll { $0.id == skill.id }
            }
            skillActionNotice = "演示模式：已移除技能「\(skill.name)」"
            recomputeToolUsageProfile()
            return
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                try SkillManager.removeSkill(skill, moveToTrash: true)
            }.value
            await refreshSkills()
            skillActionNotice = skill.isSymlink
                ? "已移除软链接技能「\(skill.name)」（原目录未受影响）"
                : "已将技能「\(skill.name)」移至废纸篓，如需恢复可在废纸篓中放回"
        } catch {
            skillActionError = error.localizedDescription
        }
    }

    public func removeInstalledPlugin(_ plugin: InstalledPlugin) async {
        skillActionError = nil
        skillActionNotice = nil

        if useDemoData {
            guard plugin.isRemovable else {
                skillActionError = SkillManagerError.builtInProtected.localizedDescription
                return
            }
            demoExtensionsInventory.plugins.removeAll { $0.id == plugin.id }
            demoExtensionsInventory.mcpServers.removeAll { $0.pluginName == plugin.displayName }
            skillActionNotice = "演示模式：已移除插件「\(plugin.displayName)」"
            recomputeToolUsageProfile()
            return
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                try SkillManager.removePlugin(plugin, moveToTrash: true)
            }.value
            await refreshSkills()
            skillActionNotice = plugin.isSymlink
                ? "已移除软链接插件「\(plugin.displayName)」"
                : "已将插件「\(plugin.displayName)」整体移至废纸篓，如需恢复可在废纸篓中放回"
        } catch {
            skillActionError = error.localizedDescription
        }
    }

    public func removeStandaloneMCPServer(_ server: InstalledMCPServer) async {
        skillActionError = nil
        skillActionNotice = nil

        if useDemoData {
            guard server.isStandaloneRemovable else {
                skillActionError = "该 MCP 服务隶属于插件，请在「插件」标签中管理或移除对应插件。"
                return
            }
            demoExtensionsInventory.mcpServers.removeAll { $0.id == server.id }
            skillActionNotice = "演示模式：已从配置移除 MCP「\(server.name)」"
            recomputeToolUsageProfile()
            return
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                try SkillManager.removeStandaloneMCPServer(server)
            }.value
            await refreshSkills()
            skillActionNotice = "已从配置文件移除 MCP 服务「\(server.name)」"
        } catch {
            skillActionError = error.localizedDescription
        }
    }

    public func clearSkillBanner() {
        skillActionError = nil
        skillActionNotice = nil
    }

    // MARK: - Account Quota Actions
    public func refreshAccountQuotas(force: Bool = false, targetSource: AgentSource? = nil) async {
        if useDemoData {
            demoAccountQuotas = SampleDataGenerator.generateAccountQuotasDemo()
            return
        }
        let targets = targetSource.map { [$0] } ?? AgentSource.allCases
        let pending = targets.filter { !syncingQuotaSources.contains($0) }
        guard !pending.isEmpty else { return }

        for src in pending {
            syncingQuotaSources.insert(src)
        }
        lastQuotaAutoRefreshAt = Date()
        defer {
            for src in pending {
                syncingQuotaSources.remove(src)
            }
        }

        let sessions = liveSessions
        let configs = sourceConfigs
        let catalog = pricing
        let allowNet = enableOnlineQuotaSync

        // Stream each provider result onto MainActor the moment its CLI finishes (~1s for Codex, no waiting for slower CLIs!)
        let updated = await quotaClient.fetchAll(
            sessions: sessions,
            sourceConfigs: configs,
            pricing: catalog,
            allowCLIProbe: allowNet,
            force: force,
            targetSources: pending,
            onProviderUpdated: { [weak self] src, snap in
                await MainActor.run {
                    guard let self else { return }
                    self.accountQuotas[src] = snap
                    self.syncingQuotaSources.remove(src)
                }
            }
        )
        for src in pending {
            if let snap = updated[src] {
                accountQuotas[src] = snap
            }
        }
        budgetNotifier.checkQuotaAndResetCardNotifications(
            snapshots: accountQuotas,
            enabled: enableQuotaNotifications
        )
    }

    public func consumeCodexResetCredit(_ credit: QuotaResetCreditItem? = nil) async {
        guard !isConsumingResetCredit else { return }
        quotaActionError = nil
        quotaActionNotice = nil

        if useDemoData {
            if let existing = demoAccountQuotas[.codex] {
                let resetWindows = existing.windows.map {
                    QuotaWindow(
                        id: $0.id,
                        label: $0.label,
                        usedPercent: 0,
                        windowMinutes: $0.windowMinutes,
                        resetsAt: $0.resetsAt,
                        detail: $0.detail,
                        isModelPool: $0.isModelPool
                    )
                }
                let remainingCards = (existing.credits?.resetCredits ?? []).filter { $0.id != credit?.id }
                let updatedCredits = existing.credits.map {
                    QuotaCreditInfo(
                        hasCredits: $0.hasCredits,
                        unlimited: $0.unlimited,
                        balanceText: $0.balanceText,
                        monthlyLimitUSD: $0.monthlyLimitUSD,
                        usedUSD: $0.usedUSD,
                        resetCreditsAvailable: remainingCards.count,
                        resetCredits: remainingCards
                    )
                }
                demoAccountQuotas[.codex] = AccountQuotaSnapshot(
                    source: .codex,
                    accountLabel: existing.accountLabel,
                    planTier: existing.planTier,
                    dataSource: existing.dataSource,
                    sourceComponentLabel: existing.sourceComponentLabel,
                    detectedCLIPath: existing.detectedCLIPath,
                    desktopAppInstalled: existing.desktopAppInstalled,
                    windows: resetWindows,
                    credits: updatedCredits,
                    rolling5hTokens: existing.rolling5hTokens,
                    rolling5hCostUSD: existing.rolling5hCostUSD,
                    rolling7dTokens: existing.rolling7dTokens,
                    rolling7dCostUSD: existing.rolling7dCostUSD,
                    lastUpdatedAt: Date(),
                    statusMessage: nil,
                    supportsStatusLineBridge: existing.supportsStatusLineBridge,
                    statusLineBridgeInstalled: existing.statusLineBridgeInstalled,
                    historySamples: existing.historySamples,
                    matchedWindowTokens: existing.matchedWindowTokens,
                    matchedWindowUsages: existing.matchedWindowUsages,
                    archivedCycles: existing.archivedCycles
                )
            }
            quotaActionNotice = "演示模式：已使用 Codex 重置卡，限额窗口已恢复至 100%。"
            return
        }

        isConsumingResetCredit = true
        defer { isConsumingResetCredit = false }

        do {
            let outcome = try await quotaClient.consumeCodexResetCredit(creditId: credit?.id)
            if outcome.isSuccess {
                quotaActionNotice = outcome.localizedSummary
            } else {
                quotaActionError = outcome.localizedSummary
            }
            await refreshAccountQuotas(force: true, targetSource: .codex)
        } catch {
            quotaActionError = error.localizedDescription
        }
    }

    public func installStatusLineBridge(for source: AgentSource) async {
        quotaActionError = nil
        quotaActionNotice = nil
        if useDemoData {
            quotaActionNotice = "演示模式：已启用 \(source.displayName) StatusLine 实时额度采集"
            return
        }
        do {
            _ = try await Task.detached(priority: .userInitiated) {
                try StatusLineBridgeManager.install(for: source)
            }.value
            quotaActionNotice = "已成功接入 \(source.displayName) 官方 StatusLine 实时额度采集，下次在终端对话后将自动回传剩余百分比（已有自定义 statusLine 已自动保留串联）。"
            await refreshAccountQuotas(force: true, targetSource: source)
        } catch {
            quotaActionError = error.localizedDescription
        }
    }

    public func uninstallStatusLineBridge(for source: AgentSource) async {
        quotaActionError = nil
        quotaActionNotice = nil
        if useDemoData {
            quotaActionNotice = "演示模式：已移除 \(source.displayName) StatusLine 采集"
            return
        }
        do {
            try await Task.detached(priority: .userInitiated) {
                try StatusLineBridgeManager.uninstall(for: source)
            }.value
            quotaActionNotice = "已移除 \(source.displayName) 的 Toki StatusLine 桥接并恢复原有配置。"
            await refreshAccountQuotas(force: true, targetSource: source)
        } catch {
            quotaActionError = error.localizedDescription
        }
    }

    public func clearQuotaBanner() {
        quotaActionError = nil
        quotaActionNotice = nil
    }

    public func clearQuotaHistory() async {
        await quotaClient.clearHistory()
        quotaActionNotice = "已清空本地额度历史采样缓存，下次刷新将重新记录消耗斜率。"
        await refreshAccountQuotas(force: true)
    }

    public func refreshActiveContext() async {
        await refresh()
        if selectedTab == .github {
            await refreshGitHub(force: true)
            await refreshLocalGit(force: true)
        } else if selectedTab == .skills {
            await refreshSkills()
        } else if selectedTab == .models {
            if autoUpdateExchangeRate {
                await refreshExchangeRate(force: true)
            }
        } else {
            await refreshAccountQuotas(force: true)
            await refreshLocalGit(force: false)
        }
    }

    public func sendTestBudgetNotification() {
        budgetNotifier.sendTestNotification(pricing: pricing, todayCostUSD: todaySnapshot.totalCostUSD)
    }

    public func rebuildIndexFromScratch() async {
        scanGeneration &+= 1
        searchIndexSyncGeneration &+= 1
        searchIndexTask?.cancel()
        searchIndexTask = nil
        await store.clearCache()
        await searchIndex.clearAll()
        searchIndexStatus = .empty
        loadedTranscripts.removeAll()
        transcriptAccessOrder.removeAll()
        lastSessionsSignature = 0
        await refresh()
    }

    public func loadTranscriptIfNeeded(for session: SessionSummary) async {
        transcriptError = nil
        if loadedTranscripts[session.id] != nil {
            touchTranscriptLRU(session.id)
            return
        }
        loadingTranscriptId = session.id
        defer {
            if loadingTranscriptId == session.id {
                loadingTranscriptId = nil
            }
        }

        if useDemoData || session.filePath.hasPrefix("demo://") {
            storeTranscriptInLRU(SampleDataGenerator.generateTranscript(for: session), forKey: session.id)
            return
        }

        do {
            let transcript = try await store.loadTranscript(for: session)
            storeTranscriptInLRU(transcript, forKey: session.id)
        } catch {
            if selectedSessionId == session.id {
                transcriptError = "无法读取日志文件：\(error.localizedDescription)"
            }
        }
    }

    public func reloadTranscript(for session: SessionSummary) async {
        evictTranscript(forKey: session.id)
        await loadTranscriptIfNeeded(for: session)
    }

    private func touchTranscriptLRU(_ key: String) {
        if let idx = transcriptAccessOrder.firstIndex(of: key) {
            transcriptAccessOrder.remove(at: idx)
        }
        transcriptAccessOrder.append(key)
    }

    private func storeTranscriptInLRU(_ transcript: SessionTranscript, forKey key: String) {
        loadedTranscripts[key] = transcript
        touchTranscriptLRU(key)
        let maxEntries = 24
        while transcriptAccessOrder.count > maxEntries {
            let oldest = transcriptAccessOrder.removeFirst()
            if oldest != key {
                loadedTranscripts.removeValue(forKey: oldest)
            }
        }
    }

    private func evictTranscript(forKey key: String) {
        loadedTranscripts.removeValue(forKey: key)
        if let idx = transcriptAccessOrder.firstIndex(of: key) {
            transcriptAccessOrder.remove(at: idx)
        }
    }

    public func jumpToProjectSessions(_ projectName: String) {
        sessionProjectFilter = projectName
        sessionSourceFilter = sourceFilter
        sessionSearchQuery = ""
        selectedTab = .sessions
        if let first = filteredSessions.first {
            selectedSessionId = first.id
        }
    }

    public func jumpToModelSessions(_ model: String) {
        sessionProjectFilter = nil
        sessionSourceFilter = nil
        sessionSearchQuery = model
        selectedTab = .sessions
        if let first = filteredSessions.first {
            selectedSessionId = first.id
        }
    }

    public func jumpToSession(_ session: SessionSummary) {
        selectedTab = .sessions
        sessionProjectFilter = nil
        sessionSourceFilter = nil
        selectedSessionId = session.id
    }

    public func jumpToSession(
        bySummaryId summaryId: String,
        scrollToMessageId: String? = nil,
        highlightQuery: String? = nil
    ) {
        selectedTab = .sessions
        sessionProjectFilter = nil
        sessionSourceFilter = nil
        sessionOnlyStarred = false
        sessionTagFilter = nil
        sessionSearchQuery = ""
        if let target = activeSessions.first(where: { $0.id == summaryId }), target.isSubagent {
            includeSubagents = true
        }
        selectedSessionId = summaryId
        if let scrollToMessageId, !scrollToMessageId.isEmpty {
            pendingSessionScrollTargetId = scrollToMessageId
            pendingSessionScrollTargetSessionId = summaryId
            pendingSessionSearchHighlight = highlightQuery
            pendingSessionScrollToken &+= 1
        } else {
            pendingSessionScrollTargetId = nil
            pendingSessionScrollTargetSessionId = nil
            pendingSessionSearchHighlight = nil
        }
    }

    public func jumpToRequests(agent: AgentSource? = nil, model: String? = nil) {
        pendingRequestsAgentFilter = agent
        pendingRequestsModelFilter = model
        pendingRequestsResetToken &+= 1
        selectedTab = .requests
    }

    public func jumpToModelRequests(_ model: String) {
        jumpToRequests(agent: sourceFilter, model: model)
    }

    public func toggleSourceFilter(_ source: AgentSource) {
        if sourceFilter == source {
            sourceFilter = nil
        } else {
            sourceFilter = source
        }
    }

    public func updateSourceConfig(_ config: SourceConfiguration) {
        if let idx = sourceConfigs.firstIndex(where: { $0.source == config.source }) {
            scanGeneration &+= 1
            sourceConfigs[idx] = config
        }
    }

    public func resetSourcePaths(for source: AgentSource) {
        if let idx = sourceConfigs.firstIndex(where: { $0.source == source }) {
            scanGeneration &+= 1
            sourceConfigs[idx].customPaths = []
        }
    }

    public func setCustomModelRate(_ rate: ModelRate) {
        var custom = rate
        custom.source = .custom
        pricing.customRates[rate.pattern.lowercased()] = custom
    }

    public func removeCustomModelRate(pattern: String) {
        pricing.customRates.removeValue(forKey: pattern.lowercased())
        pricing.customRates.removeValue(forKey: pattern)
    }

    public func resetAllCustomRates() {
        pricing.customRates.removeAll()
    }

    public func syncModelsDevPricing() async {
        guard !isSyncingPricingCatalog else { return }
        isSyncingPricingCatalog = true
        pricingSyncError = nil
        pricingSyncNotice = nil
        defer { isSyncingPricingCatalog = false }

        do {
            let snap = try await modelsDevClient.fetchLatest()
            var next = pricing
            next.syncedRates = snap.rates
            next.lastModelsDevSyncAt = snap.syncedAt
            pricing = next
            pricingSyncNotice = "已从 models.dev 同步 \(snap.rates.count) 个官方模型定价，账单费用已实时重算。"
        } catch {
            pricingSyncError = error.localizedDescription
        }
    }

    public func clearPricingBanner() {
        pricingSyncNotice = nil
        pricingSyncError = nil
    }

    private func autoSyncModelsDevPricingIfStale() async {
        let staleThreshold: TimeInterval = 7 * 86400
        if let last = pricing.lastModelsDevSyncAt,
           Date().timeIntervalSince(last) < staleThreshold,
           !pricing.syncedRates.isEmpty {
            return
        }
        guard !isSyncingPricingCatalog else { return }
        if let snap = try? await modelsDevClient.fetchLatest() {
            var next = pricing
            next.syncedRates = snap.rates
            next.lastModelsDevSyncAt = snap.syncedAt
            pricing = next
        }
    }

    // MARK: - On-Demand Requests Ledger
    public func ensureRequestsLedgerLoaded() {
        requestsLedgerObserved = true
        let currentCustom = activeCustomDateRange
        guard isRequestsLedgerStale
            || requestsLedgerTimeRange != timeRange
            || requestsLedgerCustomRange != currentCustom else { return }
        recomputeRequestsLedgerOnly()
    }

    private func cachedAllAgentsSnapshot(for range: UsageTimeRange) -> AnalyticsSnapshot? {
        switch range {
        case .today: return todaySnapshot
        case .last7Days: return last7DaysSnapshot
        case .last30Days: return last30DaysSnapshot
        case .allTime: return allTimeSnapshot
        case .custom:
            return (cachedCustomRange == customDateRange) ? cachedCustomSnapshot : nil
        }
    }

    private func recomputeRequestsLedgerOnly() {
        ledgerGeneration &+= 1
        let gen = ledgerGeneration
        isRequestsLedgerLoading = true
        let sessions = activeSessions
        let range = timeRange
        let custom = activeCustomDateRange
        let catalog = pricing
        let now = Date()

        Task.detached(priority: .userInitiated) { [weak self] in
            let ledger = UsageAnalyticsEngine.buildRequestsLedger(
                sessions: sessions,
                timeRange: range,
                customRange: custom,
                pricing: catalog,
                referenceDate: now
            )
            await MainActor.run {
                guard let self, self.ledgerGeneration == gen else { return }
                self.requestsLedger = ledger
                self.requestsLedgerVersion &+= 1
                self.isRequestsLedgerStale = false
                self.isRequestsLedgerLoading = false
                self.requestsLedgerTimeRange = range
                self.requestsLedgerCustomRange = custom
            }
        }
    }

    // MARK: - Private Helpers
    private func armDirectoryWatcher() {
        let paths = sourceConfigs
            .filter(\.isEnabled)
            .flatMap(\.effectivePaths)
        directoryWatcher.updateWatchedDirectories(paths, debounceSeconds: 6.0) { [weak self] in
            guard let self, !self.useDemoData else { return }
            Task { await self.refresh(silent: true) }
        }
    }

    private func recomputeFilteredDashboardSnapshot(includeAllAgents: Bool = true) {
        filteredAnalyticsGeneration &+= 1
        let gen = filteredAnalyticsGeneration
        let sessions = activeSessions
        let range = timeRange
        let custom = activeCustomDateRange
        let filter = sourceFilter
        let catalog = pricing
        let cachedAll = hasComputedBundle ? cachedAllAgentsSnapshot(for: range) : nil
        let existingAllAgents = cachedAll ?? rangeAllAgentsSnapshot
        let needsAllAgentsRecompute = cachedAll == nil && (includeAllAgents || range == .custom || existingAllAgents.totalUsage.isZero)
        let shouldBuildLedger = includeAllAgents && (selectedTab == .requests || requestsLedgerObserved)
        if shouldBuildLedger {
            ledgerGeneration &+= 1
            isRequestsLedgerLoading = true
        }
        let ledgerGen = ledgerGeneration
        let now = Date()

        Task.detached(priority: .userInitiated) { [weak self] in
            let allAgents: AnalyticsSnapshot
            if let cachedAll {
                allAgents = cachedAll
            } else if needsAllAgentsRecompute {
                allAgents = UsageAnalyticsEngine.compute(
                    sessions: sessions,
                    timeRange: range,
                    customRange: custom,
                    sourceFilter: nil,
                    pricing: catalog,
                    referenceDate: now,
                    heatmapWeeks: 0
                )
            } else {
                allAgents = existingAllAgents
            }

            let dashboard: AnalyticsSnapshot
            if filter == nil {
                dashboard = allAgents
            } else {
                dashboard = UsageAnalyticsEngine.compute(
                    sessions: sessions,
                    timeRange: range,
                    customRange: custom,
                    sourceFilter: filter,
                    pricing: catalog,
                    referenceDate: now,
                    heatmapWeeks: 0
                )
            }

            let ledger: RequestsLedgerSnapshot? = shouldBuildLedger
                ? UsageAnalyticsEngine.buildRequestsLedger(
                    sessions: sessions,
                    timeRange: range,
                    customRange: custom,
                    pricing: catalog,
                    referenceDate: now
                )
                : nil

            await MainActor.run {
                guard let self, self.filteredAnalyticsGeneration == gen else { return }
                if range == .custom, let custom {
                    self.cachedCustomSnapshot = allAgents
                    self.cachedCustomRange = custom
                }
                self.rangeAllAgentsSnapshot = allAgents
                self.dashboardSnapshot = dashboard
                if let ledger, self.ledgerGeneration == ledgerGen {
                    self.requestsLedger = ledger
                    self.requestsLedgerVersion &+= 1
                    self.isRequestsLedgerStale = false
                    self.isRequestsLedgerLoading = false
                    self.requestsLedgerTimeRange = range
                    self.requestsLedgerCustomRange = custom
                } else if ledger == nil && includeAllAgents && self.ledgerGeneration == ledgerGen {
                    self.isRequestsLedgerStale = true
                }
            }
        }
    }

    private func recomputeSnapshots() {
        fullAnalyticsGeneration &+= 1
        filteredAnalyticsGeneration &+= 1
        ledgerGeneration &+= 1
        let fullGen = fullAnalyticsGeneration
        let filteredGen = filteredAnalyticsGeneration
        let ledgerGen = ledgerGeneration
        let sessions = activeSessions
        let range = timeRange
        let custom = activeCustomDateRange
        let filter = sourceFilter
        let catalog = pricing
        let budgetCfg = budgetSettings
        let shouldNotify = !useDemoData
        let shouldBuildLedger = (selectedTab == .requests || requestsLedgerObserved)
        if shouldBuildLedger {
            isRequestsLedgerLoading = true
        }
        let now = Date()

        Task.detached(priority: .userInitiated) { [weak self] in
            let recentDirs: [RecentProjectDirectory] = {
                let fm = FileManager.default
                var seen = Set<String>()
                var list: [RecentProjectDirectory] = []
                for session in sessions.sorted(by: { $0.updatedAt > $1.updatedAt }) {
                    guard let rawPath = session.projectPath, !rawPath.isEmpty else { continue }
                    let expanded = (rawPath as NSString).expandingTildeInPath
                    guard seen.insert(expanded).inserted else { continue }
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                        list.append(RecentProjectDirectory(name: session.projectName, path: expanded))
                        if list.count >= 5 { break }
                    }
                }
                return list
            }()

            // Single unified pass computes today, 7d, 30d (+ 52w heatmap), allTime, optional custom range,
            // filtered active range, per-session costs, and calendar-month spend simultaneously (~5x fewer event scans).
            let bundle = UsageAnalyticsEngine.computeDashboardBundle(
                sessions: sessions,
                activeRange: range,
                customRange: custom,
                sourceFilter: filter,
                pricing: catalog,
                referenceDate: now,
                heatmapWeeks: 52
            )

            let allAgents = bundle.allAgentsSnapshot(for: range)
            let dashboard = bundle.filtered ?? allAgents

            let ledger: RequestsLedgerSnapshot? = shouldBuildLedger
                ? UsageAnalyticsEngine.buildRequestsLedger(
                    sessions: sessions,
                    timeRange: range,
                    customRange: custom,
                    pricing: catalog,
                    referenceDate: now
                )
                : nil

            let budgetEval = BudgetEvaluator.evaluate(
                todayCostUSD: bundle.today.totalCostUSD,
                monthCostUSD: bundle.calendarMonthCostUSD,
                settings: budgetCfg
            )
            let dayKey = Self.localDayKey(for: now)

            await MainActor.run {
                guard let self, self.fullAnalyticsGeneration == fullGen else { return }
                self.lastAnalyticsDayKey = dayKey
                self.cachedMonthCostUSD = bundle.calendarMonthCostUSD
                self.recentProjectDirectories = recentDirs
                self.sessionCostsUSD = bundle.sessionCostsUSD
                if self.sessionSortOrder == .highestCost {
                    self.recomputeFilteredSessions()
                }
                self.todaySnapshot = bundle.today
                self.last7DaysSnapshot = bundle.last7Days
                self.last30DaysSnapshot = bundle.last30Days
                self.allTimeSnapshot = bundle.allTime
                if range == .custom, let custom, let customSnap = bundle.custom {
                    self.cachedCustomSnapshot = customSnap
                    self.cachedCustomRange = custom
                } else {
                    self.cachedCustomSnapshot = nil
                    self.cachedCustomRange = nil
                }
                self.hasComputedBundle = true
                if self.filteredAnalyticsGeneration == filteredGen {
                    self.rangeAllAgentsSnapshot = allAgents
                    self.dashboardSnapshot = dashboard
                }
                if let ledger, self.ledgerGeneration == ledgerGen {
                    self.requestsLedger = ledger
                    self.requestsLedgerVersion &+= 1
                    self.isRequestsLedgerStale = false
                    self.isRequestsLedgerLoading = false
                    self.requestsLedgerTimeRange = range
                    self.requestsLedgerCustomRange = custom
                } else if ledger == nil && self.ledgerGeneration == ledgerGen {
                    self.isRequestsLedgerStale = true
                }
                self.budgetEvaluation = budgetEval
                self.recomputeQuotaDerivedState(now: now)
                if shouldNotify {
                    self.budgetNotifier.checkAndNotify(
                        evaluation: budgetEval,
                        settings: budgetCfg,
                        pricing: catalog
                    )
                }
            }
        }
    }

    private func recomputeBudget(notify: Bool) {
        let eval = BudgetEvaluator.evaluate(
            todayCostUSD: todaySnapshot.totalCostUSD,
            monthCostUSD: cachedMonthCostUSD,
            settings: budgetSettings
        )
        budgetEvaluation = eval
        if notify {
            budgetNotifier.checkAndNotify(
                evaluation: eval,
                settings: budgetSettings,
                pricing: pricing
            )
        }
    }

    private func checkExpiredQuotaWindowsIfNeeded(now: Date = Date()) {
        let quotas = activeAccountQuotas
        var needsRecompute = now.timeIntervalSince(lastQuotaRecomputeAt) >= 60
        var sourcesToRefresh: [AgentSource] = []

        for src in AgentSource.allCases {
            guard let snap = quotas[src],
                  snap.dataSource.isAuthoritative,
                  !snap.windows.isEmpty else {
                continue
            }
            for win in snap.windows {
                guard let resetsAt = win.resetsAt, resetsAt <= now else { continue }
                if win.usedPercent > 0.5 {
                    needsRecompute = true
                }
                if !useDemoData && enableOnlineQuotaSync && resetsAt > snap.lastUpdatedAt {
                    let lastReq = expiredQuotaRefreshAt[src] ?? .distantPast
                    if now.timeIntervalSince(lastReq) >= 180 {
                        sourcesToRefresh.append(src)
                        break
                    }
                }
            }
        }

        if needsRecompute {
            recomputeQuotaDerivedState(now: now)
        }
        for src in sourcesToRefresh {
            expiredQuotaRefreshAt[src] = now
            Task { await self.refreshAccountQuotas(force: true, targetSource: src) }
        }
    }

    private nonisolated static func localDayKey(for date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)"
    }

    private static func sessionsSignature(for sessions: [SessionSummary]) -> Int {
        var hasher = Hasher()
        hasher.combine(sessions.count)
        for session in sessions {
            hasher.combine(session.id)
            hasher.combine(session.fileSize)
            hasher.combine(Int(session.fileModifiedAt.timeIntervalSince1970))
            hasher.combine(session.auxiliaryFingerprint)
        }
        return hasher.finalize()
    }

    private func ensureValidSelection() {
        if let current = selectedSessionId, activeSessions.contains(where: { $0.id == current }) {
            return
        }
        selectedSessionId = filteredSessions.first?.id
    }

    private func restartAutoRefreshLoop() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
        let interval = autoRefreshIntervalSeconds
        guard interval > 0 else { return }

        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                guard let self else { continue }
                if self.useDemoData {
                    self.checkExpiredQuotaWindowsIfNeeded()
                    continue
                }
                await self.refresh(silent: true)
            }
        }
    }

    private static func loadSourceConfigs() -> [SourceConfiguration] {
        if let data = UserDefaults.standard.data(forKey: Keys.sourceConfigs),
           let decoded = try? JSONDecoder().decode([SourceConfiguration].self, from: data),
           !decoded.isEmpty {
            var result = decoded
            for src in AgentSource.allCases where !result.contains(where: { $0.source == src }) {
                result.append(SourceConfiguration(source: src))
            }
            return result
        }
        return AgentSource.allCases.map { SourceConfiguration(source: $0) }
    }

    private func saveSourceConfigs() {
        if let data = try? JSONEncoder().encode(sourceConfigs) {
            UserDefaults.standard.set(data, forKey: Keys.sourceConfigs)
        }
    }

    private static func loadPricing() -> PricingCatalog {
        if let data = UserDefaults.standard.data(forKey: Keys.pricing),
           let decoded = try? JSONDecoder().decode(PricingCatalog.self, from: data) {
            return decoded
        }
        return .defaultCatalog
    }

    private func savePricing() {
        if let data = try? JSONEncoder().encode(pricing) {
            UserDefaults.standard.set(data, forKey: Keys.pricing)
        }
    }

    private static func loadBudgetSettings() -> BudgetSettings {
        if let data = UserDefaults.standard.data(forKey: Keys.budgetSettings),
           let decoded = try? JSONDecoder().decode(BudgetSettings.self, from: data) {
            return decoded
        }
        return .default
    }

    private func saveBudgetSettings() {
        if let data = try? JSONEncoder().encode(budgetSettings) {
            UserDefaults.standard.set(data, forKey: Keys.budgetSettings)
        }
    }

    private static func loadCustomDateRange() -> CustomDateRange {
        if let data = UserDefaults.standard.data(forKey: Keys.customDateRange),
           let decoded = try? JSONDecoder().decode(CustomDateRange.self, from: data) {
            return decoded
        }
        return CustomDateRange.defaultRange()
    }

    private func saveCustomDateRange() {
        if let data = try? JSONEncoder().encode(customDateRange) {
            UserDefaults.standard.set(data, forKey: Keys.customDateRange)
        }
    }
}
