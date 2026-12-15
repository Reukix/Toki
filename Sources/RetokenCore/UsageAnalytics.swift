import Foundation

public struct CustomDateRange: Codable, Hashable, Sendable {
    /// Normalized local start-of-day for the first included calendar day.
    public var startDate: Date
    /// Normalized local start-of-day for the last included calendar day.
    public var endDate: Date

    public init(startDate: Date, endDate: Date, calendar: Calendar = .current) {
        let s = calendar.startOfDay(for: startDate)
        let e = calendar.startOfDay(for: endDate)
        if s <= e {
            self.startDate = s
            self.endDate = e
        } else {
            self.startDate = e
            self.endDate = s
        }
    }

    /// Half-open `[start, exclusiveEnd)` interval covering all timestamps on `startDate...endDate`.
    public func inclusiveInterval(calendar: Calendar = .current) -> (start: Date, exclusiveEnd: Date) {
        let s = calendar.startOfDay(for: min(startDate, endDate))
        let e = calendar.startOfDay(for: max(startDate, endDate))
        let exclusiveEnd = calendar.date(byAdding: .day, value: 1, to: e) ?? e.addingTimeInterval(86_400)
        return (s, exclusiveEnd)
    }

    public func dayCount(calendar: Calendar = .current) -> Int {
        let s = calendar.startOfDay(for: min(startDate, endDate))
        let e = calendar.startOfDay(for: max(startDate, endDate))
        return max(1, (calendar.dateComponents([.day], from: s, to: e).day ?? 0) + 1)
    }

    public func isSingleDay(calendar: Calendar = .current) -> Bool {
        dayCount(calendar: calendar) == 1
    }

    /// Compact range label for toolbar pills (e.g. `12/01–12/07`, `12/13`, or `25/12/28–26/01/03`).
    public func shortLabel(relativeTo referenceDate: Date = Date(), calendar: Calendar = .current) -> String {
        let s = calendar.startOfDay(for: min(startDate, endDate))
        let e = calendar.startOfDay(for: max(startDate, endDate))
        let refYear = calendar.component(.year, from: referenceDate)
        let sComps = calendar.dateComponents([.year, .month, .day], from: s)
        let eComps = calendar.dateComponents([.year, .month, .day], from: e)
        let showYear = sComps.year != refYear || eComps.year != refYear

        if s == e {
            if showYear {
                return String(format: "%04d/%02d/%02d", sComps.year ?? refYear, sComps.month ?? 1, sComps.day ?? 1)
            }
            return String(format: "%02d/%02d", sComps.month ?? 1, sComps.day ?? 1)
        }
        if showYear {
            return String(
                format: "%02d/%02d/%02d–%02d/%02d/%02d",
                (sComps.year ?? refYear) % 100, sComps.month ?? 1, sComps.day ?? 1,
                (eComps.year ?? refYear) % 100, eComps.month ?? 1, eComps.day ?? 1
            )
        }
        return String(
            format: "%02d/%02d–%02d/%02d",
            sComps.month ?? 1, sComps.day ?? 1,
            eComps.month ?? 1, eComps.day ?? 1
        )
    }

    /// Full ISO-style label for exports and tooltips (e.g. `2026-12-01 ~ 2026-12-07`).
    public func fullLabel(calendar: Calendar = .current) -> String {
        let s = Self.isoDayString(for: min(startDate, endDate), calendar: calendar)
        let e = Self.isoDayString(for: max(startDate, endDate), calendar: calendar)
        return s == e ? s : "\(s) ~ \(e)"
    }

    /// Filename-safe date stamp (e.g. `2026-12-01_to_2026-12-07` or `2026-12-13`).
    public func fileStamp(calendar: Calendar = .current) -> String {
        let s = Self.isoDayString(for: min(startDate, endDate), calendar: calendar)
        let e = Self.isoDayString(for: max(startDate, endDate), calendar: calendar)
        return s == e ? s : "\(s)_to_\(e)"
    }

    private static func isoDayString(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    // MARK: - Quick Presets

    public static func defaultRange(relativeTo now: Date = Date(), calendar: Calendar = .current) -> CustomDateRange {
        lastNDays(7, relativeTo: now, calendar: calendar)
    }

    public static func lastNDays(_ days: Int, relativeTo now: Date = Date(), calendar: Calendar = .current) -> CustomDateRange {
        let today = calendar.startOfDay(for: now)
        let offset = -max(0, days - 1)
        let start = calendar.date(byAdding: .day, value: offset, to: today) ?? today
        return CustomDateRange(startDate: start, endDate: today, calendar: calendar)
    }

    public static func yesterday(relativeTo now: Date = Date(), calendar: Calendar = .current) -> CustomDateRange {
        let today = calendar.startOfDay(for: now)
        let y = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        return CustomDateRange(startDate: y, endDate: y, calendar: calendar)
    }

    /// Monday of the current week through `now` (Monday-first week matching Toki's heatmap).
    public static func thisWeek(relativeTo now: Date = Date(), calendar: Calendar = .current) -> CustomDateRange {
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: today) // 1 = Sun, 2 = Mon ... 7 = Sat
        let daysFromMonday = (weekday + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -daysFromMonday, to: today) ?? today
        return CustomDateRange(startDate: monday, endDate: today, calendar: calendar)
    }

    /// Full Monday–Sunday of the previous calendar week.
    public static func lastWeek(relativeTo now: Date = Date(), calendar: Calendar = .current) -> CustomDateRange {
        let current = thisWeek(relativeTo: now, calendar: calendar)
        let prevMonday = calendar.date(byAdding: .day, value: -7, to: current.startDate) ?? current.startDate
        let prevSunday = calendar.date(byAdding: .day, value: -1, to: current.startDate) ?? prevMonday
        return CustomDateRange(startDate: prevMonday, endDate: prevSunday, calendar: calendar)
    }

    /// 1st of the current month through `now`.
    public static func thisMonth(relativeTo now: Date = Date(), calendar: Calendar = .current) -> CustomDateRange {
        let today = calendar.startOfDay(for: now)
        let comps = calendar.dateComponents([.year, .month], from: today)
        let firstDay = calendar.date(from: comps) ?? today
        return CustomDateRange(startDate: firstDay, endDate: today, calendar: calendar)
    }

    /// Full previous calendar month (1st through last day).
    public static func lastMonth(relativeTo now: Date = Date(), calendar: Calendar = .current) -> CustomDateRange {
        let current = thisMonth(relativeTo: now, calendar: calendar)
        let prevStart = calendar.date(byAdding: .month, value: -1, to: current.startDate) ?? current.startDate
        let prevEnd = calendar.date(byAdding: .day, value: -1, to: current.startDate) ?? prevStart
        return CustomDateRange(startDate: prevStart, endDate: prevEnd, calendar: calendar)
    }
}

public enum UsageTimeRange: String, CaseIterable, Identifiable, Sendable {
    case today = "today"
    case last7Days = "7d"
    case last30Days = "30d"
    case allTime = "all"
    case custom = "custom"

    /// Standard quick presets shown inside the segmented control (paired with the Custom Date Range popover button).
    public static let presetCases: [UsageTimeRange] = [.today, .last7Days, .last30Days, .allTime]

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .today: return "今天"
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        case .allTime: return "全部"
        case .custom: return "自定义"
        }
    }

    public func displayLabel(
        customRange: CustomDateRange? = nil,
        calendar: Calendar = .current
    ) -> String {
        if self == .custom, let customRange {
            return customRange.fullLabel(calendar: calendar)
        }
        return label
    }

    public func startDate(
        relativeTo now: Date,
        calendar: Calendar = .current,
        customRange: CustomDateRange? = nil
    ) -> Date? {
        let startOfToday = calendar.startOfDay(for: now)
        switch self {
        case .today:
            return startOfToday
        case .last7Days:
            return calendar.date(byAdding: .day, value: -6, to: startOfToday)
        case .last30Days:
            return calendar.date(byAdding: .day, value: -29, to: startOfToday)
        case .allTime:
            return nil
        case .custom:
            let resolved = customRange ?? CustomDateRange.defaultRange(relativeTo: now, calendar: calendar)
            return resolved.inclusiveInterval(calendar: calendar).start
        }
    }

    /// Exclusive upper bound for timestamp filtering (`nil` only for `.allTime`).
    public func exclusiveEndDate(
        relativeTo now: Date,
        calendar: Calendar = .current,
        customRange: CustomDateRange? = nil
    ) -> Date? {
        switch self {
        case .today, .last7Days, .last30Days:
            let startOfToday = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: 1, to: startOfToday)
        case .allTime:
            return nil
        case .custom:
            let resolved = customRange ?? CustomDateRange.defaultRange(relativeTo: now, calendar: calendar)
            return resolved.inclusiveInterval(calendar: calendar).exclusiveEnd
        }
    }

    /// Start-of-day of the final inclusive calendar day covered by this time range.
    public func inclusiveEndDay(
        relativeTo now: Date,
        calendar: Calendar = .current,
        customRange: CustomDateRange? = nil
    ) -> Date {
        if self == .custom {
            let resolved = customRange ?? CustomDateRange.defaultRange(relativeTo: now, calendar: calendar)
            return calendar.startOfDay(for: max(resolved.startDate, resolved.endDate))
        }
        return calendar.startOfDay(for: now)
    }

    public var previousPeriodLabel: String? {
        switch self {
        case .today: return "较昨日"
        case .last7Days: return "较上 7 天"
        case .last30Days: return "较上 30 天"
        case .allTime: return nil
        case .custom: return "较上期"
        }
    }

    public func previousPeriodLabel(
        customRange: CustomDateRange?,
        calendar: Calendar = .current
    ) -> String? {
        guard self == .custom, let customRange else { return previousPeriodLabel }
        let days = customRange.dayCount(calendar: calendar)
        return days == 1 ? "较前一日" : "较前 \(days) 天"
    }

    /// Previous contiguous window of equal length right before `startDate(relativeTo:)`.
    public func previousPeriodInterval(
        relativeTo now: Date,
        calendar: Calendar = .current,
        customRange: CustomDateRange? = nil
    ) -> (start: Date, end: Date)? {
        guard let currentStart = startDate(relativeTo: now, calendar: calendar, customRange: customRange) else { return nil }
        let spanDays: Int
        switch self {
        case .today: spanDays = 1
        case .last7Days: spanDays = 7
        case .last30Days: spanDays = 30
        case .allTime: return nil
        case .custom:
            let resolved = customRange ?? CustomDateRange.defaultRange(relativeTo: now, calendar: calendar)
            spanDays = resolved.dayCount(calendar: calendar)
        }
        guard let prevStart = calendar.date(byAdding: .day, value: -spanDays, to: currentStart) else { return nil }
        return (prevStart, currentStart)
    }
}

public struct DailyUsagePoint: Identifiable, Hashable, Sendable {
    public var id: Date { date }
    public var date: Date
    public var usage: TokenUsage
    public var costUSD: Double
    public var tokensBySource: [AgentSource: Int]
    public var costBySource: [AgentSource: Double]
    public var turnCount: Int
    public var sessionCount: Int

    public init(
        date: Date,
        usage: TokenUsage = .zero,
        costUSD: Double = 0,
        tokensBySource: [AgentSource: Int] = [:],
        costBySource: [AgentSource: Double] = [:],
        turnCount: Int = 0,
        sessionCount: Int = 0
    ) {
        self.date = date
        self.usage = usage
        self.costUSD = costUSD
        self.tokensBySource = tokensBySource
        self.costBySource = costBySource
        self.turnCount = turnCount
        self.sessionCount = sessionCount
    }
}

public struct HeatmapCell: Identifiable, Hashable, Sendable {
    public var id: Date { date }
    public var date: Date
    public var weekIndex: Int
    public var weekdayIndex: Int // 0 = Mon ... 6 = Sun
    public var totalTokens: Int
    public var costUSD: Double
    public var intensityLevel: Int // 0...4

    public init(
        date: Date,
        weekIndex: Int,
        weekdayIndex: Int,
        totalTokens: Int,
        costUSD: Double,
        intensityLevel: Int
    ) {
        self.date = date
        self.weekIndex = weekIndex
        self.weekdayIndex = weekdayIndex
        self.totalTokens = totalTokens
        self.costUSD = costUSD
        self.intensityLevel = intensityLevel
    }
}

public struct AgentUsageRow: Identifiable, Hashable, Sendable {
    public var id: AgentSource { source }
    public var source: AgentSource
    public var sessionCount: Int
    public var turnCount: Int
    public var usage: TokenUsage
    public var costUSD: Double
    public var tokenShare: Double
    public var costShare: Double

    public init(
        source: AgentSource,
        sessionCount: Int,
        turnCount: Int,
        usage: TokenUsage,
        costUSD: Double,
        tokenShare: Double,
        costShare: Double
    ) {
        self.source = source
        self.sessionCount = sessionCount
        self.turnCount = turnCount
        self.usage = usage
        self.costUSD = costUSD
        self.tokenShare = tokenShare
        self.costShare = costShare
    }
}

public struct ModelUsageRow: Identifiable, Hashable, Sendable {
    public var id: String { model }
    public var model: String
    public var sources: [AgentSource]
    public var turnCount: Int
    public var usage: TokenUsage
    public var costUSD: Double
    public var tokenShare: Double
    public var costShare: Double
    public var averageOutputTokPerSec: Double?

    public init(
        model: String,
        sources: [AgentSource],
        turnCount: Int,
        usage: TokenUsage,
        costUSD: Double,
        tokenShare: Double,
        costShare: Double,
        averageOutputTokPerSec: Double? = nil
    ) {
        self.model = model
        self.sources = sources
        self.turnCount = turnCount
        self.usage = usage
        self.costUSD = costUSD
        self.tokenShare = tokenShare
        self.costShare = costShare
        self.averageOutputTokPerSec = averageOutputTokPerSec
    }
}

public struct ProjectUsageRow: Identifiable, Hashable, Sendable {
    public var id: String { projectName }
    public var projectName: String
    public var projectPath: String?
    public var sources: [AgentSource]
    public var sessionCount: Int
    public var turnCount: Int
    public var usage: TokenUsage
    public var costUSD: Double
    public var tokenShare: Double

    public init(
        projectName: String,
        projectPath: String?,
        sources: [AgentSource],
        sessionCount: Int,
        turnCount: Int,
        usage: TokenUsage,
        costUSD: Double,
        tokenShare: Double
    ) {
        self.projectName = projectName
        self.projectPath = projectPath
        self.sources = sources
        self.sessionCount = sessionCount
        self.turnCount = turnCount
        self.usage = usage
        self.costUSD = costUSD
        self.tokenShare = tokenShare
    }
}

public struct TokenSpeedStats: Hashable, Sendable {
    public var averageOutputTokPerSec: Double?
    public var peakOutputTokPerSec: Double?
    public var measuredTurnCount: Int
    public var liveTurnCount: Int
    public var liveTokensPerMin: Double
    public var liveOutputTokPerSec: Double?
    public var recentHourCostUSD: Double
    public var recentHourTokens: Int

    public var isLiveActive: Bool { liveTurnCount > 0 }

    public static let empty = TokenSpeedStats(
        averageOutputTokPerSec: nil,
        peakOutputTokPerSec: nil,
        measuredTurnCount: 0,
        liveTurnCount: 0,
        liveTokensPerMin: 0,
        liveOutputTokPerSec: nil,
        recentHourCostUSD: 0,
        recentHourTokens: 0
    )

    public init(
        averageOutputTokPerSec: Double?,
        peakOutputTokPerSec: Double?,
        measuredTurnCount: Int,
        liveTurnCount: Int,
        liveTokensPerMin: Double,
        liveOutputTokPerSec: Double?,
        recentHourCostUSD: Double,
        recentHourTokens: Int
    ) {
        self.averageOutputTokPerSec = averageOutputTokPerSec
        self.peakOutputTokPerSec = peakOutputTokPerSec
        self.measuredTurnCount = measuredTurnCount
        self.liveTurnCount = liveTurnCount
        self.liveTokensPerMin = liveTokensPerMin
        self.liveOutputTokPerSec = liveOutputTokPerSec
        self.recentHourCostUSD = recentHourCostUSD
        self.recentHourTokens = recentHourTokens
    }
}

public struct AnalyticsSnapshot: Sendable {
    public var totalUsage: TokenUsage
    public var totalCostUSD: Double
    public var cacheSavingsUSD: Double
    public var previousPeriodCostUSD: Double
    public var previousPeriodTokens: Int
    public var speedStats: TokenSpeedStats
    public var sessionCount: Int
    public var turnCount: Int
    public var activeDays: Int
    public var dailySeries: [DailyUsagePoint]
    /// 24 hourly buckets (00:00...23:00) populated when `timeRange == .today`.
    public var hourlySeries: [DailyUsagePoint]
    public var heatmapCells: [HeatmapCell]
    public var byAgent: [AgentUsageRow]
    public var byModel: [ModelUsageRow]
    public var byProject: [ProjectUsageRow]

    public var costDeltaRatio: Double? {
        guard previousPeriodCostUSD >= 0.01 else { return nil }
        return (totalCostUSD - previousPeriodCostUSD) / previousPeriodCostUSD
    }

    public var averageDailyCostUSD: Double {
        guard activeDays > 0 else { return 0 }
        return totalCostUSD / Double(activeDays)
    }

    public static let empty = AnalyticsSnapshot(
        totalUsage: .zero,
        totalCostUSD: 0,
        cacheSavingsUSD: 0,
        previousPeriodCostUSD: 0,
        previousPeriodTokens: 0,
        speedStats: .empty,
        sessionCount: 0,
        turnCount: 0,
        activeDays: 0,
        dailySeries: [],
        hourlySeries: [],
        heatmapCells: [],
        byAgent: [],
        byModel: [],
        byProject: []
    )

    /// Generates a clean UTF-8 CSV report covering daily/hourly series and per-model breakdown.
    public func exportCSV(
        pricing: PricingCatalog,
        timeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        calendar: Calendar = .current
    ) -> String {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withFullDate]
        df.timeZone = calendar.timeZone
        let hf = DateFormatter()
        hf.locale = Locale(identifier: "en_US_POSIX")
        hf.timeZone = calendar.timeZone
        hf.dateFormat = "yyyy-MM-dd HH:00"

        var lines: [String] = []
        let rangeTitle = timeRange.displayLabel(customRange: customRange, calendar: calendar)
        lines.append("# Toki Usage Export (\(rangeTitle))")
        lines.append("Section,Key,Turns,InputTokens,CacheReadTokens,CacheWriteTokens,OutputTokens,TotalTokens,Cost(\(pricing.currency.rawValue))")

        let useHourly = !hourlySeries.isEmpty
        let series = useHourly ? hourlySeries : dailySeries
        let sectionName = useHourly ? "Hourly" : "Daily"
        for point in series where !point.usage.isZero || point.turnCount > 0 {
            let key = sectionName == "Hourly" ? hf.string(from: point.date) : df.string(from: point.date)
            let cost = String(format: "%.4f", pricing.convertFromUSD(point.costUSD))
            lines.append("\(sectionName),\(Self.csvEscape(key)),\(point.turnCount),\(point.usage.inputTokens),\(point.usage.cacheReadTokens),\(point.usage.cacheWriteTokens),\(point.usage.outputTokens),\(point.usage.totalTokens),\(cost)")
        }

        for row in byModel {
            let cost = String(format: "%.4f", pricing.convertFromUSD(row.costUSD))
            lines.append("Model,\(Self.csvEscape(row.model)),\(row.turnCount),\(row.usage.inputTokens),\(row.usage.cacheReadTokens),\(row.usage.cacheWriteTokens),\(row.usage.outputTokens),\(row.usage.totalTokens),\(cost)")
        }

        for row in byProject {
            let cost = String(format: "%.4f", pricing.convertFromUSD(row.costUSD))
            lines.append("Project,\(Self.csvEscape(row.projectName)),\(row.turnCount),\(row.usage.inputTokens),\(row.usage.cacheReadTokens),\(row.usage.cacheWriteTokens),\(row.usage.outputTokens),\(row.usage.totalTokens),\(cost)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Generates a concise Markdown/text summary suitable for clipboard sharing.
    public func exportSummaryText(
        pricing: PricingCatalog,
        timeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        calendar: Calendar = .current
    ) -> String {
        let rangeTitle = timeRange.displayLabel(customRange: customRange, calendar: calendar)
        var lines: [String] = [
            "Toki 用量摘要（\(rangeTitle)）",
            "总费用：\(pricing.formatCost(usd: totalCostUSD))（缓存已省 \(pricing.formatCost(usd: cacheSavingsUSD))）",
            "总 Tokens：\(TokenFormatter.compact(totalUsage.totalTokens))（输入 \(TokenFormatter.compact(totalUsage.inputTokens)) · 缓存读 \(TokenFormatter.compact(totalUsage.cacheReadTokens)) · 输出 \(TokenFormatter.compact(totalUsage.outputTokens)) · 缓存命中 \(TokenFormatter.percent(totalUsage.cacheHitRate))）",
            "活跃统计：\(sessionCount) 会话 · \(turnCount) 轮调用 · \(activeDays) 活跃天"
        ]
        if !byAgent.isEmpty {
            lines.append("")
            lines.append("按工具：")
            for row in byAgent {
                lines.append("- \(row.source.displayName)：\(TokenFormatter.compact(row.usage.totalTokens)) · \(pricing.formatCost(usd: row.costUSD))（\(row.turnCount) 轮）")
            }
        }
        if !byModel.isEmpty {
            lines.append("")
            lines.append("Top 模型：")
            for row in byModel.prefix(5) {
                lines.append("- \(row.model)：\(TokenFormatter.compact(row.usage.totalTokens)) · \(pricing.formatCost(usd: row.costUSD))")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func csvEscape(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
            return "\"\(raw.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return raw
    }
}

/// Combined result produced in a single pass over all sessions for the Usage dashboard,
/// menu bar popover, budget progress strip, and per-session cost table.
public struct DashboardAnalyticsBundle: Sendable {
    public var today: AnalyticsSnapshot
    public var last7Days: AnalyticsSnapshot
    public var last30Days: AnalyticsSnapshot
    public var allTime: AnalyticsSnapshot
    /// Populated when `activeRange == .custom` (all agents combined).
    public var custom: AnalyticsSnapshot?
    /// Populated only when a non-nil `sourceFilter` is requested for `activeRange`.
    public var filtered: AnalyticsSnapshot?
    public var sessionCostsUSD: [String: Double]
    public var calendarMonthCostUSD: Double

    public func allAgentsSnapshot(for range: UsageTimeRange) -> AnalyticsSnapshot {
        switch range {
        case .today: return today
        case .last7Days: return last7Days
        case .last30Days: return last30Days
        case .allTime: return allTime
        case .custom: return custom ?? .empty
        }
    }
}

public enum UsageAnalyticsEngine {
    struct ResponseDedupKey: Hashable {
        let source: AgentSource
        let responseId: String
    }

    private struct FastDayStartCache {
        let calendar: Calendar
        private var cachedStart: Date = .distantFuture
        private var cachedEnd: Date = .distantPast

        init(calendar: Calendar) {
            self.calendar = calendar
        }

        @inline(__always)
        mutating func startOfDay(for date: Date) -> Date {
            if date >= cachedStart && date < cachedEnd {
                return cachedStart
            }
            let start = calendar.startOfDay(for: date)
            if let next = calendar.date(byAdding: .day, value: 1, to: start) {
                cachedStart = start
                cachedEnd = next
            } else {
                cachedStart = .distantFuture
                cachedEnd = .distantPast
            }
            return start
        }
    }

    private struct DayBucket {
        var usage = TokenUsage.zero
        var costUSD = 0.0
        var tokensBySource: [AgentSource: Int] = [:]
        var costBySource: [AgentSource: Double] = [:]
        var turnCount = 0
        var sessionIds = Set<String>()
    }

    private struct AgentAcc {
        var usage = TokenUsage.zero
        var costUSD = 0.0
        var turnCount = 0
        var sessionIds = Set<String>()
    }

    private struct ModelAcc {
        var usage = TokenUsage.zero
        var costUSD = 0.0
        var turnCount = 0
        var sources = Set<AgentSource>()
        var measuredOutputTokens = 0
        var measuredDurationSec = 0.0
    }

    private struct ProjectAcc {
        var projectPath: String?
        var usage = TokenUsage.zero
        var costUSD = 0.0
        var turnCount = 0
        var sessionIds = Set<String>()
        var sources = Set<AgentSource>()
    }

    private struct HorizonAccumulator {
        let timeRange: UsageTimeRange
        let customRange: CustomDateRange?
        let rangeStart: Date?
        let rangeEnd: Date?
        let prevPeriod: (start: Date, end: Date)?
        let liveCutoff: Date
        let hourCutoff: Date
        let liveUpperBound: Date
        let hourlyBaseDayStart: Date?
        let trackHourly: Bool

        var totalUsage = TokenUsage.zero
        var totalCostUSD = 0.0
        var cacheSavingsUSD = 0.0
        var prevPeriodCostUSD = 0.0
        var prevPeriodTokens = 0
        var totalTurns = 0
        var matchingSessionIds = Set<String>()

        var measuredOutputTokens = 0
        var measuredDurationSec = 0.0
        var measuredTurnCount = 0
        var peakTokPerSec = 0.0
        var liveTurnCount = 0
        var liveTotalTokens = 0
        var liveMeasuredOutput = 0
        var liveMeasuredDuration = 0.0
        var liveEarliestTS: Date? = nil
        var recentHourCostUSD = 0.0
        var recentHourTokens = 0

        var dayBuckets: [Date: DayBucket] = [:]
        var hourBuckets: [Date: DayBucket] = [:]
        var agentAcc: [AgentSource: AgentAcc] = [:]
        var modelAcc: [String: ModelAcc] = [:]
        var projectAcc: [String: ProjectAcc] = [:]

        init(
            timeRange: UsageTimeRange,
            customRange: CustomDateRange? = nil,
            referenceDate: Date,
            calendar: Calendar
        ) {
            self.timeRange = timeRange
            let resolvedCustom = (timeRange == .custom)
                ? (customRange ?? CustomDateRange.defaultRange(relativeTo: referenceDate, calendar: calendar))
                : nil
            self.customRange = resolvedCustom
            let start = timeRange.startDate(relativeTo: referenceDate, calendar: calendar, customRange: resolvedCustom)
            let end = timeRange.exclusiveEndDate(relativeTo: referenceDate, calendar: calendar, customRange: resolvedCustom)
            self.rangeStart = start
            self.rangeEnd = end
            self.prevPeriod = timeRange.previousPeriodInterval(relativeTo: referenceDate, calendar: calendar, customRange: resolvedCustom)
            self.liveCutoff = referenceDate.addingTimeInterval(-5 * 60)
            self.hourCutoff = referenceDate.addingTimeInterval(-60 * 60)
            self.liveUpperBound = referenceDate.addingTimeInterval(60)
            if timeRange == .today {
                self.hourlyBaseDayStart = start ?? calendar.startOfDay(for: referenceDate)
                self.trackHourly = true
            } else if let resolvedCustom, resolvedCustom.isSingleDay(calendar: calendar) {
                self.hourlyBaseDayStart = start
                self.trackHourly = true
            } else {
                self.hourlyBaseDayStart = nil
                self.trackHourly = false
            }
        }

        @inline(__always)
        func isInRange(_ timestamp: Date) -> Bool {
            if let start = rangeStart, timestamp < start { return false }
            if let end = rangeEnd, timestamp >= end { return false }
            return true
        }

        @inline(__always)
        mutating func addEmptySession(_ session: SessionSummary) {
            guard !session.isSubagent, isInRange(session.updatedAt) else { return }
            matchingSessionIds.insert(session.id)
            agentAcc[session.source, default: AgentAcc()].sessionIds.insert(session.id)
            var proj = projectAcc[session.projectName] ?? ProjectAcc(projectPath: session.projectPath)
            proj.sessionIds.insert(session.id)
            proj.sources.insert(session.source)
            projectAcc[session.projectName] = proj
        }

        @inline(__always)
        func needsEvent(at timestamp: Date) -> Bool {
            if isInRange(timestamp) { return true }
            if let prev = prevPeriod, timestamp >= prev.start && timestamp < prev.end { return true }
            if timestamp >= hourCutoff && timestamp <= liveUpperBound { return true }
            return false
        }

        @inline(__always)
        mutating func addEvent(
            _ event: UsageEvent,
            session: SessionSummary,
            cost: Double,
            savings: Double,
            day: Date,
            hourStart: Date?,
            speed: Double?,
            decodeOrDuration: Double?
        ) {
            let ts = event.timestamp
            if ts >= hourCutoff && ts <= liveUpperBound {
                recentHourCostUSD += cost
                recentHourTokens += event.usage.totalTokens
            }
            if ts >= liveCutoff && ts <= liveUpperBound {
                liveTurnCount += 1
                liveTotalTokens += event.usage.totalTokens
                if liveEarliestTS == nil || ts < liveEarliestTS! {
                    liveEarliestTS = ts
                }
                if speed != nil, let d = decodeOrDuration {
                    liveMeasuredOutput += event.usage.outputTokens
                    liveMeasuredDuration += d
                }
            }
            if let prev = prevPeriod, ts >= prev.start && ts < prev.end {
                prevPeriodCostUSD += cost
                prevPeriodTokens += event.usage.totalTokens
            }

            guard isInRange(ts) else { return }

            if let spd = speed, let d = decodeOrDuration {
                measuredOutputTokens += event.usage.outputTokens
                measuredDurationSec += d
                measuredTurnCount += 1
                if spd > peakTokPerSec { peakTokPerSec = spd }
            }

            totalUsage += event.usage
            totalCostUSD += cost
            cacheSavingsUSD += savings
            totalTurns += 1
            if !session.isSubagent {
                matchingSessionIds.insert(session.id)
            }

            var dBucket = dayBuckets[day] ?? DayBucket()
            dBucket.usage += event.usage
            dBucket.costUSD += cost
            dBucket.tokensBySource[event.source, default: 0] += event.usage.totalTokens
            dBucket.costBySource[event.source, default: 0] += cost
            dBucket.turnCount += 1
            if !session.isSubagent {
                dBucket.sessionIds.insert(session.id)
            }
            dayBuckets[day] = dBucket

            if trackHourly, let hourStart {
                var hBucket = hourBuckets[hourStart] ?? DayBucket()
                hBucket.usage += event.usage
                hBucket.costUSD += cost
                hBucket.tokensBySource[event.source, default: 0] += event.usage.totalTokens
                hBucket.costBySource[event.source, default: 0] += cost
                hBucket.turnCount += 1
                if !session.isSubagent {
                    hBucket.sessionIds.insert(session.id)
                }
                hourBuckets[hourStart] = hBucket
            }

            var aAcc = agentAcc[event.source] ?? AgentAcc()
            aAcc.usage += event.usage
            aAcc.costUSD += cost
            aAcc.turnCount += 1
            if !session.isSubagent {
                aAcc.sessionIds.insert(session.id)
            }
            agentAcc[event.source] = aAcc

            var mAcc = modelAcc[event.model] ?? ModelAcc()
            mAcc.usage += event.usage
            mAcc.costUSD += cost
            mAcc.turnCount += 1
            mAcc.sources.insert(event.source)
            if speed != nil, let d = decodeOrDuration {
                mAcc.measuredOutputTokens += event.usage.outputTokens
                mAcc.measuredDurationSec += d
            }
            modelAcc[event.model] = mAcc

            var pAcc = projectAcc[session.projectName] ?? ProjectAcc(projectPath: session.projectPath)
            if pAcc.projectPath == nil { pAcc.projectPath = session.projectPath }
            pAcc.usage += event.usage
            pAcc.costUSD += cost
            pAcc.turnCount += 1
            if !session.isSubagent {
                pAcc.sessionIds.insert(session.id)
            }
            pAcc.sources.insert(event.source)
            projectAcc[session.projectName] = pAcc
        }

        func finalize(
            referenceDate: Date,
            calendar: Calendar,
            heatmapCells: [HeatmapCell]
        ) -> AnalyticsSnapshot {
            let dailySeries = UsageAnalyticsEngine.buildDailySeries(
                dayBuckets: dayBuckets.mapValues { bucket in
                    DailyUsagePoint(
                        date: .distantPast,
                        usage: bucket.usage,
                        costUSD: bucket.costUSD,
                        tokensBySource: bucket.tokensBySource,
                        costBySource: bucket.costBySource,
                        turnCount: bucket.turnCount,
                        sessionCount: bucket.sessionIds.count
                    )
                },
                timeRange: timeRange,
                customRange: customRange,
                referenceDate: referenceDate,
                calendar: calendar
            )

            let hourlySeries: [DailyUsagePoint]
            if trackHourly {
                let baseDay = hourlyBaseDayStart ?? calendar.startOfDay(for: referenceDate)
                let nextDay = calendar.date(byAdding: .day, value: 1, to: baseDay) ?? baseDay.addingTimeInterval(86_400)
                var points: [DailyUsagePoint] = []
                points.reserveCapacity(25)
                var cursor = baseDay
                while cursor < nextDay && points.count < 26 {
                    let interval = calendar.dateInterval(of: .hour, for: cursor)
                    let slotStart = interval?.start ?? cursor
                    if let bucket = hourBuckets[slotStart] {
                        points.append(DailyUsagePoint(
                            date: slotStart,
                            usage: bucket.usage,
                            costUSD: bucket.costUSD,
                            tokensBySource: bucket.tokensBySource,
                            costBySource: bucket.costBySource,
                            turnCount: bucket.turnCount,
                            sessionCount: bucket.sessionIds.count
                        ))
                    } else {
                        points.append(DailyUsagePoint(date: slotStart))
                    }
                    if let nextHour = interval?.end, nextHour > cursor {
                        cursor = nextHour
                    } else {
                        cursor = cursor.addingTimeInterval(3600)
                    }
                }
                hourlySeries = points
            } else {
                hourlySeries = []
            }

            let totalTokensD = max(1.0, Double(totalUsage.totalTokens))
            let totalCostD = max(0.000001, totalCostUSD)

            let byAgent = AgentSource.allCases.compactMap { src -> AgentUsageRow? in
                guard let acc = agentAcc[src], (!acc.usage.isZero || !acc.sessionIds.isEmpty) else { return nil }
                return AgentUsageRow(
                    source: src,
                    sessionCount: acc.sessionIds.count,
                    turnCount: acc.turnCount,
                    usage: acc.usage,
                    costUSD: acc.costUSD,
                    tokenShare: Double(acc.usage.totalTokens) / totalTokensD,
                    costShare: totalCostUSD > 0 ? acc.costUSD / totalCostD : 0
                )
            }.sorted { $0.usage.totalTokens > $1.usage.totalTokens }

            let byModel = modelAcc.map { model, acc in
                ModelUsageRow(
                    model: model,
                    sources: Array(acc.sources).sorted { $0.rawValue < $1.rawValue },
                    turnCount: acc.turnCount,
                    usage: acc.usage,
                    costUSD: acc.costUSD,
                    tokenShare: Double(acc.usage.totalTokens) / totalTokensD,
                    costShare: totalCostUSD > 0 ? acc.costUSD / totalCostD : 0,
                    averageOutputTokPerSec: acc.measuredDurationSec >= 0.4
                        ? Double(acc.measuredOutputTokens) / acc.measuredDurationSec
                        : nil
                )
            }.sorted { $0.costUSD != $1.costUSD ? $0.costUSD > $1.costUSD : $0.usage.totalTokens > $1.usage.totalTokens }

            let byProject = projectAcc.map { name, acc in
                ProjectUsageRow(
                    projectName: name,
                    projectPath: acc.projectPath,
                    sources: Array(acc.sources).sorted { $0.rawValue < $1.rawValue },
                    sessionCount: acc.sessionIds.count,
                    turnCount: acc.turnCount,
                    usage: acc.usage,
                    costUSD: acc.costUSD,
                    tokenShare: Double(acc.usage.totalTokens) / totalTokensD
                )
            }.sorted { $0.usage.totalTokens > $1.usage.totalTokens }

            let liveSpanMin: Double = {
                guard liveTurnCount > 0, let earliest = liveEarliestTS else { return 5.0 }
                let elapsedMin = referenceDate.timeIntervalSince(earliest) / 60.0
                return min(5.0, max(1.0, elapsedMin))
            }()
            let speedStats = TokenSpeedStats(
                averageOutputTokPerSec: measuredDurationSec >= 0.4 ? Double(measuredOutputTokens) / measuredDurationSec : nil,
                peakOutputTokPerSec: peakTokPerSec > 0 ? peakTokPerSec : nil,
                measuredTurnCount: measuredTurnCount,
                liveTurnCount: liveTurnCount,
                liveTokensPerMin: liveTurnCount > 0 ? Double(liveTotalTokens) / liveSpanMin : 0,
                liveOutputTokPerSec: liveMeasuredDuration >= 0.4 ? Double(liveMeasuredOutput) / liveMeasuredDuration : nil,
                recentHourCostUSD: recentHourCostUSD,
                recentHourTokens: recentHourTokens
            )

            return AnalyticsSnapshot(
                totalUsage: totalUsage,
                totalCostUSD: totalCostUSD,
                cacheSavingsUSD: cacheSavingsUSD,
                previousPeriodCostUSD: prevPeriodCostUSD,
                previousPeriodTokens: prevPeriodTokens,
                speedStats: speedStats,
                sessionCount: matchingSessionIds.count,
                turnCount: totalTurns,
                activeDays: dayBuckets.count,
                dailySeries: dailySeries,
                hourlySeries: hourlySeries,
                heatmapCells: heatmapCells,
                byAgent: byAgent,
                byModel: byModel,
                byProject: byProject
            )
        }
    }

    /// Canonical ordering for deterministic cross-session response-ID deduplication:
    /// main sessions precede subagents, and earlier-started (original) sessions precede forked copies.
    static func orderedForDeduplication(_ sessions: [SessionSummary]) -> [SessionSummary] {
        sessions.sorted { lhs, rhs in
            if lhs.isSubagent != rhs.isSubagent {
                return !lhs.isSubagent
            }
            if lhs.startedAt != rhs.startedAt {
                return lhs.startedAt < rhs.startedAt
            }
            return lhs.id < rhs.id
        }
    }

    /// Computes today, 7d, 30d (+ 52-week heatmap), allTime, optional custom range, optional agent-filtered active range,
    /// per-session costs, and calendar-month spend in a single unified pass over `sessions`.
    public static func computeDashboardBundle(
        sessions: [SessionSummary],
        activeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        sourceFilter: AgentSource? = nil,
        pricing: PricingCatalog,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        heatmapWeeks: Int = 52
    ) -> DashboardAnalyticsBundle {
        let orderedSessions = Self.orderedForDeduplication(sessions)
        var seenResponseKeys = Set<ResponseDedupKey>()
        var rateCache: [String: ModelRate] = [:]
        @inline(__always)
        func rateForModel(_ model: String) -> ModelRate {
            if let cached = rateCache[model] { return cached }
            let resolved = pricing.rate(for: model)
            rateCache[model] = resolved
            return resolved
        }

        var dayCache = FastDayStartCache(calendar: calendar)
        var todayAcc = HorizonAccumulator(timeRange: .today, referenceDate: referenceDate, calendar: calendar)
        var last7Acc = HorizonAccumulator(timeRange: .last7Days, referenceDate: referenceDate, calendar: calendar)
        var last30Acc = HorizonAccumulator(timeRange: .last30Days, referenceDate: referenceDate, calendar: calendar)
        var allTimeAcc = HorizonAccumulator(timeRange: .allTime, referenceDate: referenceDate, calendar: calendar)
        var customAcc: HorizonAccumulator? = activeRange == .custom
            ? HorizonAccumulator(timeRange: .custom, customRange: customRange, referenceDate: referenceDate, calendar: calendar)
            : nil
        var filteredAcc: HorizonAccumulator? = sourceFilter != nil
            ? HorizonAccumulator(
                timeRange: activeRange,
                customRange: activeRange == .custom ? customRange : nil,
                referenceDate: referenceDate,
                calendar: calendar
            )
            : nil

        let computeHeatmap = heatmapWeeks > 0
        var heatmapBuckets: [Date: (tokens: Int, cost: Double)] = [:]
        let monthComps = calendar.dateComponents([.year, .month], from: referenceDate)
        let monthStart = calendar.date(from: monthComps)
        var calendarMonthCostUSD = 0.0

        var sessionCostsUSD: [String: Double] = [:]
        sessionCostsUSD.reserveCapacity(orderedSessions.count)

        for session in orderedSessions {
            let matchesFilter = sourceFilter.map { session.source == $0 } ?? false
            let events: [UsageEvent]
            if !session.usageEvents.isEmpty {
                events = session.usageEvents
            } else if !session.totalUsage.isZero {
                events = [
                    UsageEvent(
                        id: session.id,
                        timestamp: session.updatedAt,
                        source: session.source,
                        sessionId: session.sessionId,
                        model: session.primaryModel,
                        projectName: session.projectName,
                        usage: session.totalUsage
                    )
                ]
            } else {
                sessionCostsUSD[session.id] = 0
                todayAcc.addEmptySession(session)
                last7Acc.addEmptySession(session)
                last30Acc.addEmptySession(session)
                allTimeAcc.addEmptySession(session)
                customAcc?.addEmptySession(session)
                if matchesFilter {
                    filteredAcc?.addEmptySession(session)
                }
                continue
            }

            var thisSessionCost = 0.0
            for event in events {
                let resolvedRate = rateForModel(event.model)
                let cost = resolvedRate.costUSD(for: event.usage)
                // Individual session cost always reflects that session's own turns (matching estimateCostUSD(for: session))
                thisSessionCost += cost

                if let rid = event.responseId, !rid.isEmpty {
                    if !seenResponseKeys.insert(ResponseDedupKey(source: event.source, responseId: rid)).inserted {
                        continue
                    }
                }

                let savings = resolvedRate.cacheSavingsUSD(for: event.usage)
                let day = dayCache.startOfDay(for: event.timestamp)
                let speed = event.outputTokensPerSecond
                let decodeOrDur: Double? = speed != nil ? (event.decodeDurationSeconds ?? event.durationSeconds) : nil
                let needsTodayHour = todayAcc.isInRange(event.timestamp)
                let needsCustomHour = customAcc?.trackHourly == true && customAcc?.isInRange(event.timestamp) == true
                let needsFilteredHour = matchesFilter && filteredAcc?.trackHourly == true && filteredAcc?.isInRange(event.timestamp) == true
                let hourStart: Date? = (needsTodayHour || needsCustomHour || needsFilteredHour)
                    ? calendar.dateInterval(of: .hour, for: event.timestamp)?.start
                    : nil

                if computeHeatmap {
                    var hm = heatmapBuckets[day] ?? (0, 0.0)
                    hm.tokens += event.usage.totalTokens
                    hm.cost += cost
                    heatmapBuckets[day] = hm
                }
                if let monthStart, event.timestamp >= monthStart {
                    calendarMonthCostUSD += cost
                }

                if todayAcc.needsEvent(at: event.timestamp) {
                    todayAcc.addEvent(event, session: session, cost: cost, savings: savings, day: day, hourStart: needsTodayHour ? hourStart : nil, speed: speed, decodeOrDuration: decodeOrDur)
                }
                if last7Acc.needsEvent(at: event.timestamp) {
                    last7Acc.addEvent(event, session: session, cost: cost, savings: savings, day: day, hourStart: nil, speed: speed, decodeOrDuration: decodeOrDur)
                }
                if last30Acc.needsEvent(at: event.timestamp) {
                    last30Acc.addEvent(event, session: session, cost: cost, savings: savings, day: day, hourStart: nil, speed: speed, decodeOrDuration: decodeOrDur)
                }
                allTimeAcc.addEvent(event, session: session, cost: cost, savings: savings, day: day, hourStart: nil, speed: speed, decodeOrDuration: decodeOrDur)
                if customAcc?.needsEvent(at: event.timestamp) == true {
                    customAcc?.addEvent(event, session: session, cost: cost, savings: savings, day: day, hourStart: needsCustomHour ? hourStart : nil, speed: speed, decodeOrDuration: decodeOrDur)
                }
                if matchesFilter, filteredAcc?.needsEvent(at: event.timestamp) == true {
                    filteredAcc?.addEvent(event, session: session, cost: cost, savings: savings, day: day, hourStart: needsFilteredHour ? hourStart : nil, speed: speed, decodeOrDuration: decodeOrDur)
                }
            }
            sessionCostsUSD[session.id] = thisSessionCost
        }

        let heatmapCells: [HeatmapCell] = computeHeatmap
            ? buildHeatmap(
                buckets: heatmapBuckets,
                weeks: heatmapWeeks,
                referenceDate: referenceDate,
                calendar: calendar
            )
            : []

        return DashboardAnalyticsBundle(
            today: todayAcc.finalize(referenceDate: referenceDate, calendar: calendar, heatmapCells: []),
            last7Days: last7Acc.finalize(referenceDate: referenceDate, calendar: calendar, heatmapCells: []),
            last30Days: last30Acc.finalize(referenceDate: referenceDate, calendar: calendar, heatmapCells: heatmapCells),
            allTime: allTimeAcc.finalize(referenceDate: referenceDate, calendar: calendar, heatmapCells: []),
            custom: customAcc?.finalize(referenceDate: referenceDate, calendar: calendar, heatmapCells: []),
            filtered: filteredAcc?.finalize(referenceDate: referenceDate, calendar: calendar, heatmapCells: []),
            sessionCostsUSD: sessionCostsUSD,
            calendarMonthCostUSD: calendarMonthCostUSD
        )
    }

    public static func compute(
        sessions: [SessionSummary],
        timeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        sourceFilter: AgentSource? = nil,
        pricing: PricingCatalog,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        heatmapWeeks: Int = 52
    ) -> AnalyticsSnapshot {
        let filteredSessions = Self.orderedForDeduplication(
            sessions.filter { session in
                if let sourceFilter, session.source != sourceFilter { return false }
                return true
            }
        )
        var seenResponseKeys = Set<ResponseDedupKey>()
        let computeHeatmap = heatmapWeeks > 0
        var heatmapBuckets: [Date: (tokens: Int, cost: Double)] = [:]
        var rateCache: [String: ModelRate] = [:]
        @inline(__always)
        func rateForModel(_ model: String) -> ModelRate {
            if let cached = rateCache[model] { return cached }
            let resolved = pricing.rate(for: model)
            rateCache[model] = resolved
            return resolved
        }

        var dayCache = FastDayStartCache(calendar: calendar)
        var acc = HorizonAccumulator(
            timeRange: timeRange,
            customRange: timeRange == .custom ? customRange : nil,
            referenceDate: referenceDate,
            calendar: calendar
        )

        for session in filteredSessions {
            let events: [UsageEvent]
            if !session.usageEvents.isEmpty {
                events = session.usageEvents
            } else if !session.totalUsage.isZero {
                events = [
                    UsageEvent(
                        id: session.id,
                        timestamp: session.updatedAt,
                        source: session.source,
                        sessionId: session.sessionId,
                        model: session.primaryModel,
                        projectName: session.projectName,
                        usage: session.totalUsage
                    )
                ]
            } else {
                acc.addEmptySession(session)
                continue
            }

            for event in events {
                if let rid = event.responseId, !rid.isEmpty {
                    if !seenResponseKeys.insert(ResponseDedupKey(source: event.source, responseId: rid)).inserted {
                        continue
                    }
                }
                let needed = acc.needsEvent(at: event.timestamp)
                if !computeHeatmap && !needed {
                    continue
                }

                let resolvedRate = rateForModel(event.model)
                let cost = resolvedRate.costUSD(for: event.usage)
                let inRange = acc.isInRange(event.timestamp)
                let day = (computeHeatmap || inRange) ? dayCache.startOfDay(for: event.timestamp) : event.timestamp

                if computeHeatmap {
                    var hm = heatmapBuckets[day] ?? (0, 0.0)
                    hm.tokens += event.usage.totalTokens
                    hm.cost += cost
                    heatmapBuckets[day] = hm
                }

                if needed {
                    let savings = inRange ? resolvedRate.cacheSavingsUSD(for: event.usage) : 0
                    let speed = event.outputTokensPerSecond
                    let decodeOrDur: Double? = speed != nil ? (event.decodeDurationSeconds ?? event.durationSeconds) : nil
                    let hourStart: Date? = (acc.trackHourly && inRange)
                        ? calendar.dateInterval(of: .hour, for: event.timestamp)?.start
                        : nil
                    acc.addEvent(event, session: session, cost: cost, savings: savings, day: day, hourStart: hourStart, speed: speed, decodeOrDuration: decodeOrDur)
                }
            }
        }

        let heatmapCells: [HeatmapCell] = computeHeatmap
            ? buildHeatmap(
                buckets: heatmapBuckets,
                weeks: heatmapWeeks,
                referenceDate: referenceDate,
                calendar: calendar
            )
            : []

        return acc.finalize(referenceDate: referenceDate, calendar: calendar, heatmapCells: heatmapCells)
    }

    private static func buildDailySeries(
        dayBuckets: [Date: DailyUsagePoint],
        timeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        referenceDate: Date,
        calendar: Calendar
    ) -> [DailyUsagePoint] {
        let today = calendar.startOfDay(for: referenceDate)
        let startDay: Date
        let endDay: Date
        switch timeRange {
        case .today:
            startDay = today
            endDay = today
        case .last7Days:
            startDay = calendar.date(byAdding: .day, value: -6, to: today) ?? today
            endDay = today
        case .last30Days:
            startDay = calendar.date(byAdding: .day, value: -29, to: today) ?? today
            endDay = today
        case .allTime:
            endDay = today
            if let minDate = dayBuckets.keys.min() {
                // Cap contiguous backfill to at most 90 days if sparse ancient data exists
                let cap = calendar.date(byAdding: .day, value: -89, to: today) ?? minDate
                startDay = max(minDate, cap)
            } else {
                startDay = calendar.date(byAdding: .day, value: -13, to: today) ?? today
            }
        case .custom:
            let resolved = customRange ?? CustomDateRange.defaultRange(relativeTo: referenceDate, calendar: calendar)
            let rawStart = calendar.startOfDay(for: min(resolved.startDate, resolved.endDate))
            let rawEnd = calendar.startOfDay(for: max(resolved.startDate, resolved.endDate))
            let span = (calendar.dateComponents([.day], from: rawStart, to: rawEnd).day ?? 0) + 1
            if span > 730 {
                // Guard against multi-year ranges generating thousands of empty chart bars.
                return dayBuckets.keys.sorted().compactMap { day -> DailyUsagePoint? in
                    guard var point = dayBuckets[day] else { return nil }
                    point.date = day
                    return point
                }
            }
            startDay = rawStart
            endDay = rawEnd
        }

        var result: [DailyUsagePoint] = []
        var cursor = startDay
        while cursor <= endDay {
            if var existing = dayBuckets[cursor] {
                existing.date = cursor
                result.append(existing)
            } else {
                result.append(DailyUsagePoint(date: cursor))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    private static func buildHeatmap(
        buckets: [Date: (tokens: Int, cost: Double)],
        weeks: Int,
        referenceDate: Date,
        calendar: Calendar
    ) -> [HeatmapCell] {
        let today = calendar.startOfDay(for: referenceDate)
        // Monday-based weekday index: Mon = 0 ... Sun = 6
        let rawWeekday = calendar.component(.weekday, from: today) // Sun = 1, Mon = 2 ... Sat = 7
        let todayWeekdayIdx = (rawWeekday + 5) % 7
        guard let currentWeekMonday = calendar.date(byAdding: .day, value: -todayWeekdayIdx, to: today),
              let gridStartMonday = calendar.date(byAdding: .day, value: -(weeks - 1) * 7, to: currentWeekMonday) else {
            return []
        }

        var rawDays: [(date: Date, week: Int, weekday: Int, tokens: Int, cost: Double)] = []
        var nonZeroTokens: [Int] = []

        for week in 0..<weeks {
            for weekday in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: week * 7 + weekday, to: gridStartMonday),
                      day <= today else { continue }
                let stats = buckets[day] ?? (0, 0.0)
                if stats.tokens > 0 { nonZeroTokens.append(stats.tokens) }
                rawDays.append((day, week, weekday, stats.tokens, stats.cost))
            }
        }

        // Quantile thresholds for balanced visual contrast
        let sortedNonZero = nonZeroTokens.sorted()
        let q1 = sortedNonZero.isEmpty ? 1 : sortedNonZero[sortedNonZero.count / 4]
        let q2 = sortedNonZero.isEmpty ? 2 : sortedNonZero[sortedNonZero.count / 2]
        let q3 = sortedNonZero.isEmpty ? 3 : sortedNonZero[(sortedNonZero.count * 3) / 4]

        return rawDays.map { entry in
            let level: Int
            if entry.tokens == 0 {
                level = 0
            } else if entry.tokens <= q1 {
                level = 1
            } else if entry.tokens <= q2 {
                level = 2
            } else if entry.tokens <= q3 {
                level = 3
            } else {
                level = 4
            }
            return HeatmapCell(
                date: entry.date,
                weekIndex: entry.week,
                weekdayIndex: entry.weekday,
                totalTokens: entry.tokens,
                costUSD: entry.cost,
                intensityLevel: level
            )
        }
    }
}

// MARK: - Per-Request Ledger (Magpie-Style Requests Inspector)

public struct RequestLogRecord: Identifiable, Hashable, Sendable {
    public var id: String
    public var timestamp: Date
    public var source: AgentSource
    public var sessionSummaryId: String
    public var sessionId: String
    public var sessionTitle: String
    public var projectName: String
    public var projectPath: String?
    public var isSubagent: Bool
    public var rawModel: String
    public var displayModel: String
    public var reasoningEffort: String?
    public var usage: TokenUsage
    public var costUSD: Double
    public var cacheSavingsUSD: Double
    public var inputCostUSD: Double
    public var cacheReadCostUSD: Double
    public var cacheWriteCostUSD: Double
    public var outputCostUSD: Double
    public var ttftSeconds: Double?
    public var durationSeconds: Double?
    public var decodeDurationSeconds: Double?
    public var outputTokensPerSecond: Double?
    public var contextWindowLimit: Int?
    public var status: String

    public init(
        id: String,
        timestamp: Date,
        source: AgentSource,
        sessionSummaryId: String,
        sessionId: String,
        sessionTitle: String,
        projectName: String,
        projectPath: String?,
        isSubagent: Bool,
        rawModel: String,
        displayModel: String,
        reasoningEffort: String?,
        usage: TokenUsage,
        costUSD: Double,
        cacheSavingsUSD: Double,
        inputCostUSD: Double,
        cacheReadCostUSD: Double,
        cacheWriteCostUSD: Double,
        outputCostUSD: Double,
        ttftSeconds: Double?,
        durationSeconds: Double?,
        decodeDurationSeconds: Double?,
        outputTokensPerSecond: Double?,
        contextWindowLimit: Int? = nil,
        status: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.sessionSummaryId = sessionSummaryId
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.projectName = projectName
        self.projectPath = projectPath
        self.isSubagent = isSubagent
        self.rawModel = rawModel
        self.displayModel = displayModel
        self.reasoningEffort = reasoningEffort
        self.usage = usage
        self.costUSD = costUSD
        self.cacheSavingsUSD = cacheSavingsUSD
        self.inputCostUSD = inputCostUSD
        self.cacheReadCostUSD = cacheReadCostUSD
        self.cacheWriteCostUSD = cacheWriteCostUSD
        self.outputCostUSD = outputCostUSD
        self.ttftSeconds = ttftSeconds
        self.durationSeconds = durationSeconds
        self.decodeDurationSeconds = decodeDurationSeconds
        self.outputTokensPerSecond = outputTokensPerSecond
        self.contextWindowLimit = contextWindowLimit.flatMap { $0 > 0 ? $0 : nil }
        self.status = status
    }

    public var isSuccess: Bool {
        status == "success"
    }

    /// Context window fill ratio (`totalInputTokens / contextWindowLimit`), or `nil` when limit is unknown.
    public var contextFillRatio: Double? {
        guard let limit = contextWindowLimit, limit > 0, usage.totalInputTokens > 0 else { return nil }
        return Double(usage.totalInputTokens) / Double(limit)
    }
}

public struct RequestAgentTabSummary: Identifiable, Hashable, Sendable {
    public var id: AgentSource { source }
    public var source: AgentSource
    public var requestCount: Int
    public var totalTokens: Int
    public var totalCostUSD: Double

    public init(source: AgentSource, requestCount: Int, totalTokens: Int, totalCostUSD: Double) {
        self.source = source
        self.requestCount = requestCount
        self.totalTokens = totalTokens
        self.totalCostUSD = totalCostUSD
    }
}

public struct RequestsLedgerSnapshot: Sendable {
    public var records: [RequestLogRecord]
    public var totalUsage: TokenUsage
    public var totalCostUSD: Double
    public var averageTTFTSeconds: Double?
    public var averageDurationSeconds: Double?
    public var averageSpeedTokPerSec: Double?
    public var byAgent: [RequestAgentTabSummary]
    public var availableModels: [String]

    public static let empty = RequestsLedgerSnapshot(
        records: [],
        totalUsage: .zero,
        totalCostUSD: 0,
        averageTTFTSeconds: nil,
        averageDurationSeconds: nil,
        averageSpeedTokPerSec: nil,
        byAgent: [],
        availableModels: []
    )

    public init(
        records: [RequestLogRecord],
        totalUsage: TokenUsage,
        totalCostUSD: Double,
        averageTTFTSeconds: Double?,
        averageDurationSeconds: Double?,
        averageSpeedTokPerSec: Double?,
        byAgent: [RequestAgentTabSummary],
        availableModels: [String]
    ) {
        self.records = records
        self.totalUsage = totalUsage
        self.totalCostUSD = totalCostUSD
        self.averageTTFTSeconds = averageTTFTSeconds
        self.averageDurationSeconds = averageDurationSeconds
        self.averageSpeedTokPerSec = averageSpeedTokPerSec
        self.byAgent = byAgent
        self.availableModels = availableModels
    }

    public static func exportCSV(records: [RequestLogRecord], pricing: PricingCatalog) -> String {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withInternetDateTime]

        var lines: [String] = []
        lines.append("Timestamp,Agent,Model,Effort,Project,TotalInput,FreshInput,CacheRead,CacheWrite,Output,Reasoning,CacheHitRate,ContextLimit,ContextFillRate,Cost(\(pricing.currency.rawValue)),TTFT(s),Duration(s),Speed(tok/s),Status")
        for r in records {
            let costVal = pricing.currency == .cny ? r.costUSD * pricing.usdToCnyRate : r.costUSD
            let ctxLimitStr = r.contextWindowLimit.map(String.init) ?? ""
            let ctxFillStr = r.contextFillRatio.map { String(format: "%.4f", $0) } ?? ""
            let ttftStr = r.ttftSeconds.map { String(format: "%.2f", $0) } ?? ""
            let durStr = r.durationSeconds.map { String(format: "%.2f", $0) } ?? ""
            let spdStr = r.outputTokensPerSecond.map { String(format: "%.1f", $0) } ?? ""
            let escapedProject = r.projectName.replacingOccurrences(of: "\"", with: "\"\"")
            let escapedModel = r.displayModel.replacingOccurrences(of: "\"", with: "\"\"")
            lines.append("\(df.string(from: r.timestamp)),\(r.source.displayName),\"\(escapedModel)\",\(r.reasoningEffort ?? ""),\"\(escapedProject)\",\(r.usage.totalInputTokens),\(r.usage.inputTokens),\(r.usage.cacheReadTokens),\(r.usage.cacheWriteTokens),\(r.usage.outputTokens),\(r.usage.reasoningTokens),\(String(format: "%.4f", r.usage.cacheHitRate)),\(ctxLimitStr),\(ctxFillStr),\(String(format: "%.4f", costVal)),\(ttftStr),\(durStr),\(spdStr),\(r.status)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension UsageAnalyticsEngine {
    /// Precomputes estimated USD cost per session ID using a per-model rate cache (O(1) UI lookup for SessionsView & MenuBarPopover).
    public static func computeSessionCosts(
        sessions: [SessionSummary],
        pricing: PricingCatalog
    ) -> [String: Double] {
        var rateCache: [String: ModelRate] = [:]
        @inline(__always)
        func rateForModel(_ model: String) -> ModelRate {
            if let cached = rateCache[model] { return cached }
            let resolved = pricing.rate(for: model)
            rateCache[model] = resolved
            return resolved
        }

        var result: [String: Double] = [:]
        result.reserveCapacity(sessions.count)
        for session in sessions {
            if session.usageEvents.isEmpty {
                result[session.id] = rateForModel(session.primaryModel).costUSD(for: session.totalUsage)
            } else {
                var total = 0.0
                for event in session.usageEvents {
                    total += rateForModel(event.model).costUSD(for: event.usage)
                }
                result[session.id] = total
            }
        }
        return result
    }

    public static func buildRequestsLedger(
        sessions: [SessionSummary],
        timeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        pricing: PricingCatalog,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> RequestsLedgerSnapshot {
        let rangeStart = timeRange.startDate(relativeTo: referenceDate, calendar: calendar, customRange: customRange)
        let rangeEnd = timeRange.exclusiveEndDate(relativeTo: referenceDate, calendar: calendar, customRange: customRange)
        var records: [RequestLogRecord] = []
        var totalUsage = TokenUsage.zero
        var totalCostUSD = 0.0

        var ttftSum = 0.0
        var ttftCount = 0
        var durSum = 0.0
        var durCount = 0
        var speedWeightedTokens = 0.0
        var speedWeightedSeconds = 0.0

        struct ContextLimitCacheKey: Hashable {
            let source: AgentSource
            let model: String
        }

        var agentCounts: [AgentSource: Int] = [:]
        var agentTokens: [AgentSource: Int] = [:]
        var agentCosts: [AgentSource: Double] = [:]
        var modelCounts: [String: Int] = [:]
        var rateCache: [String: ModelRate] = [:]
        var contextLimitCache: [ContextLimitCacheKey: Int] = [:]
        var contextLimitMissing = Set<ContextLimitCacheKey>()
        var customContextOverrideCache: [String: Int] = [:]
        var customContextOverrideMissing = Set<String>()
        let hasCustomRates = !pricing.customRates.isEmpty
        var seenResponseKeys = Set<ResponseDedupKey>()

        for session in Self.orderedForDeduplication(sessions) {
            var sessionPeakByModel: [String: Int] = [:]
            var sessionNeedsCalibration = false
            var prevIn = 0
            for ev in session.usageEvents {
                let tin = ev.usage.totalInputTokens
                if tin > (sessionPeakByModel[ev.model] ?? 0) {
                    sessionPeakByModel[ev.model] = tin
                }
                if ev.isCompactionCheckpoint || ev.didCompactBefore
                    || (prevIn >= 20_000 && tin > 0 && Double(tin) < Double(prevIn) * 0.65) {
                    sessionNeedsCalibration = true
                }
                if tin > 0 {
                    prevIn = tin
                }
            }
            let calibratedLimits: [String: Int]? = sessionNeedsCalibration
                ? SessionContextTrajectory.calibratedContextLimitsByModel(for: session, pricing: pricing)
                : nil

            for event in session.usageEvents {
                guard !event.usage.isZero else { continue }
                if let rid = event.responseId, !rid.isEmpty {
                    if !seenResponseKeys.insert(ResponseDedupKey(source: event.source, responseId: rid)).inserted {
                        continue
                    }
                }
                if let start = rangeStart, event.timestamp < start { continue }
                if let end = rangeEnd, event.timestamp >= end { continue }

                let rate: ModelRate
                if let cached = rateCache[event.model] {
                    rate = cached
                } else {
                    let resolved = pricing.rate(for: event.model)
                    rateCache[event.model] = resolved
                    rate = resolved
                }

                let customOverride: Int?
                if !hasCustomRates {
                    customOverride = nil
                } else if let cachedOverride = customContextOverrideCache[event.model] {
                    customOverride = cachedOverride
                } else if customContextOverrideMissing.contains(event.model) {
                    customOverride = nil
                } else if let resolvedOverride = pricing.customContextWindowOverride(for: event.model) {
                    customContextOverrideCache[event.model] = resolvedOverride
                    customOverride = resolvedOverride
                } else {
                    customContextOverrideMissing.insert(event.model)
                    customOverride = nil
                }

                let contextLimit: Int?
                if let customOverride {
                    contextLimit = customOverride
                } else if let runtimeLimit = event.contextWindowLimit, runtimeLimit > 0 {
                    contextLimit = runtimeLimit
                } else if let calibrated = calibratedLimits?[event.model] {
                    contextLimit = calibrated
                } else {
                    let key = ContextLimitCacheKey(source: event.source, model: event.model)
                    let observedPeak = sessionPeakByModel[event.model] ?? event.usage.totalInputTokens
                    if let cachedLimit = contextLimitCache[key] {
                        if observedPeak > Int(Double(cachedLimit) * 1.15) {
                            contextLimit = pricing.effectiveContextWindowLimit(
                                for: event.model,
                                source: event.source,
                                runtimeLimit: nil,
                                observedPeakTokens: observedPeak
                            )
                        } else {
                            contextLimit = cachedLimit
                        }
                    } else if contextLimitMissing.contains(key) {
                        contextLimit = nil
                    } else if let baseResolved = pricing.effectiveContextWindowLimit(
                        for: event.model,
                        source: event.source,
                        runtimeLimit: nil,
                        observedPeakTokens: 0
                    ) {
                        contextLimitCache[key] = baseResolved
                        if observedPeak > Int(Double(baseResolved) * 1.15) {
                            contextLimit = pricing.effectiveContextWindowLimit(
                                for: event.model,
                                source: event.source,
                                runtimeLimit: nil,
                                observedPeakTokens: observedPeak
                            )
                        } else {
                            contextLimit = baseResolved
                        }
                    } else {
                        contextLimitMissing.insert(key)
                        contextLimit = nil
                    }
                }
                let million = 1_000_000.0
                let inputCost = (Double(event.usage.inputTokens) / million) * rate.inputPerMillion
                let cacheReadCost = (Double(event.usage.cacheReadTokens) / million) * rate.cacheReadPerMillion
                let cacheWriteCost = (Double(event.usage.cacheWriteTokens) / million) * rate.cacheWritePerMillion
                let outputCost = (Double(event.usage.outputTokens) / million) * rate.outputPerMillion
                let costUSD = inputCost + cacheReadCost + cacheWriteCost + outputCost
                let cacheSavingsUSD = rate.cacheSavingsUSD(for: event.usage)

                let displayModel = event.displayModelName
                let effort = event.effectiveReasoningEffort
                let decodeDuration = event.decodeDurationSeconds
                let speed = event.outputTokensPerSecond

                let record = RequestLogRecord(
                    id: event.id,
                    timestamp: event.timestamp,
                    source: event.source,
                    sessionSummaryId: session.id,
                    sessionId: event.sessionId,
                    sessionTitle: session.title,
                    projectName: event.projectName,
                    projectPath: session.projectPath,
                    isSubagent: session.isSubagent,
                    rawModel: event.model,
                    displayModel: displayModel,
                    reasoningEffort: effort,
                    usage: event.usage,
                    costUSD: costUSD,
                    cacheSavingsUSD: cacheSavingsUSD,
                    inputCostUSD: inputCost,
                    cacheReadCostUSD: cacheReadCost,
                    cacheWriteCostUSD: cacheWriteCost,
                    outputCostUSD: outputCost,
                    ttftSeconds: event.ttftSeconds,
                    durationSeconds: event.durationSeconds,
                    decodeDurationSeconds: decodeDuration,
                    outputTokensPerSecond: speed,
                    contextWindowLimit: contextLimit,
                    status: event.status
                )
                records.append(record)

                totalUsage += event.usage
                totalCostUSD += costUSD

                if let t = event.ttftSeconds {
                    ttftSum += t
                    ttftCount += 1
                }
                if let d = event.durationSeconds {
                    durSum += d
                    durCount += 1
                }
                if speed != nil {
                    let denom = decodeDuration ?? event.durationSeconds ?? 0
                    if denom > 0 {
                        speedWeightedTokens += Double(event.usage.outputTokens)
                        speedWeightedSeconds += denom
                    }
                }

                agentCounts[event.source, default: 0] += 1
                agentTokens[event.source, default: 0] += event.usage.totalTokens
                agentCosts[event.source, default: 0] += costUSD
                modelCounts[displayModel, default: 0] += 1
            }
        }

        records.sort { lhs, rhs in
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp > rhs.timestamp }
            return lhs.id > rhs.id
        }

        let byAgent = AgentSource.allCases
            .compactMap { src -> RequestAgentTabSummary? in
                let count = agentCounts[src] ?? 0
                guard count > 0 else { return nil }
                return RequestAgentTabSummary(
                    source: src,
                    requestCount: count,
                    totalTokens: agentTokens[src] ?? 0,
                    totalCostUSD: agentCosts[src] ?? 0
                )
            }
            .sorted { lhs, rhs in
                if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
                return lhs.requestCount > rhs.requestCount
            }

        let availableModels = modelCounts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .map(\.key)

        return RequestsLedgerSnapshot(
            records: records,
            totalUsage: totalUsage,
            totalCostUSD: totalCostUSD,
            averageTTFTSeconds: ttftCount > 0 ? ttftSum / Double(ttftCount) : nil,
            averageDurationSeconds: durCount > 0 ? durSum / Double(durCount) : nil,
            averageSpeedTokPerSec: speedWeightedSeconds > 0 ? speedWeightedTokens / speedWeightedSeconds : nil,
            byAgent: byAgent,
            availableModels: availableModels
        )
    }
}
