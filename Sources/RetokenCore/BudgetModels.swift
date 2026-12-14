import Foundation

public enum BudgetAlertLevel: Int, Codable, Hashable, Comparable, Sendable {
    case normal = 0
    case warning = 1
    case exceeded = 2

    public static func < (lhs: BudgetAlertLevel, rhs: BudgetAlertLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct BudgetSettings: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    /// Daily limit in USD (`0` disables daily tracking).
    public var dailyLimitUSD: Double
    /// Calendar-month limit in USD (`0` disables monthly tracking).
    public var monthlyLimitUSD: Double
    /// Fraction between `0.5` and `0.95` triggering the amber warning state.
    public var warningThreshold: Double
    public var notifyOnThreshold: Bool
    public var highlightMenuBar: Bool

    public static let `default` = BudgetSettings(
        isEnabled: false,
        dailyLimitUSD: 25.0,
        monthlyLimitUSD: 300.0,
        warningThreshold: 0.80,
        notifyOnThreshold: true,
        highlightMenuBar: true
    )

    public init(
        isEnabled: Bool = false,
        dailyLimitUSD: Double = 25.0,
        monthlyLimitUSD: Double = 300.0,
        warningThreshold: Double = 0.80,
        notifyOnThreshold: Bool = true,
        highlightMenuBar: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.dailyLimitUSD = max(0, dailyLimitUSD)
        self.monthlyLimitUSD = max(0, monthlyLimitUSD)
        self.warningThreshold = min(0.95, max(0.50, warningThreshold))
        self.notifyOnThreshold = notifyOnThreshold
        self.highlightMenuBar = highlightMenuBar
    }

    public var hasActiveLimit: Bool {
        isEnabled && (dailyLimitUSD > 0 || monthlyLimitUSD > 0)
    }
}

public struct BudgetProgressItem: Hashable, Sendable {
    public var spentUSD: Double
    public var limitUSD: Double
    public var ratio: Double
    public var remainingUSD: Double
    public var level: BudgetAlertLevel

    public init(spentUSD: Double, limitUSD: Double, warningThreshold: Double) {
        self.spentUSD = spentUSD
        self.limitUSD = limitUSD
        if limitUSD > 0 {
            let r = spentUSD / limitUSD
            self.ratio = r
            self.remainingUSD = max(0, limitUSD - spentUSD)
            if r >= 1.0 {
                self.level = .exceeded
            } else if r >= warningThreshold {
                self.level = .warning
            } else {
                self.level = .normal
            }
        } else {
            self.ratio = 0
            self.remainingUSD = 0
            self.level = .normal
        }
    }

    public var isConfigured: Bool { limitUSD > 0 }
}

public struct BudgetEvaluation: Hashable, Sendable {
    public var daily: BudgetProgressItem
    public var monthly: BudgetProgressItem
    public var overallLevel: BudgetAlertLevel

    public static let inactive = BudgetEvaluation(
        daily: BudgetProgressItem(spentUSD: 0, limitUSD: 0, warningThreshold: 0.8),
        monthly: BudgetProgressItem(spentUSD: 0, limitUSD: 0, warningThreshold: 0.8),
        overallLevel: .normal
    )
}

public enum BudgetEvaluator {
    /// O(1) evaluation using precomputed today & calendar-month USD totals (safe for interactive Settings sliders).
    public static func evaluate(
        todayCostUSD: Double,
        monthCostUSD: Double,
        settings: BudgetSettings
    ) -> BudgetEvaluation {
        guard settings.hasActiveLimit else { return .inactive }

        let daily = BudgetProgressItem(
            spentUSD: todayCostUSD,
            limitUSD: settings.dailyLimitUSD,
            warningThreshold: settings.warningThreshold
        )
        let monthly = BudgetProgressItem(
            spentUSD: monthCostUSD,
            limitUSD: settings.monthlyLimitUSD,
            warningThreshold: settings.warningThreshold
        )
        let overall = max(daily.isConfigured ? daily.level : .normal, monthly.isConfigured ? monthly.level : .normal)
        return BudgetEvaluation(daily: daily, monthly: monthly, overallLevel: overall)
    }

    /// Computes exact calendar-month spend (from 1st of current month 00:00) and evaluates daily/monthly budget levels.
    public static func evaluate(
        sessions: [SessionSummary],
        todayCostUSD: Double,
        pricing: PricingCatalog,
        settings: BudgetSettings,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> BudgetEvaluation {
        guard settings.hasActiveLimit else { return .inactive }

        let monthCostUSD = calendarMonthCostUSD(
            sessions: sessions,
            pricing: pricing,
            referenceDate: referenceDate,
            calendar: calendar
        )
        return evaluate(todayCostUSD: todayCostUSD, monthCostUSD: monthCostUSD, settings: settings)
    }

    public static func calendarMonthCostUSD(
        sessions: [SessionSummary],
        pricing: PricingCatalog,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Double {
        let comps = calendar.dateComponents([.year, .month], from: referenceDate)
        guard let monthStart = calendar.date(from: comps) else { return 0 }

        var rateCache: [String: ModelRate] = [:]
        func cost(model: String, usage: TokenUsage) -> Double {
            if let cached = rateCache[model] {
                return cached.costUSD(for: usage)
            }
            let r = pricing.rate(for: model)
            rateCache[model] = r
            return r.costUSD(for: usage)
        }

        var sum = 0.0
        var seenResponseKeys = Set<UsageAnalyticsEngine.ResponseDedupKey>()
        for session in UsageAnalyticsEngine.orderedForDeduplication(sessions) {
            if !session.usageEvents.isEmpty {
                for event in session.usageEvents {
                    if let rid = event.responseId, !rid.isEmpty {
                        if !seenResponseKeys.insert(.init(source: event.source, responseId: rid)).inserted {
                            continue
                        }
                    }
                    if event.timestamp >= monthStart {
                        sum += cost(model: event.model, usage: event.usage)
                    }
                }
            } else if !session.totalUsage.isZero, session.updatedAt >= monthStart {
                sum += cost(model: session.primaryModel, usage: session.totalUsage)
            }
        }
        return sum
    }
}
