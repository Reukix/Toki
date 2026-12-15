import Foundation

// MARK: - CPA-Style Quota History & Forecast Models

/// One persisted point-in-time observation of an official quota window.
public struct QuotaHistorySample: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(windowId)-\(Int(timestamp.timeIntervalSince1970))" }
    public let timestamp: Date
    public let windowId: String
    public let usedPercent: Double
    public let resetsAt: Date?
    /// Matched local tokens consumed in this window's cycle as of `timestamp` (for delta-slope calibration).
    public let observedTokens: Int?
    /// Matched local API-equivalent USD cost consumed in this window's cycle as of `timestamp`.
    public let observedCostUSD: Double?
    /// Matched local turn count consumed in this window's cycle as of `timestamp`.
    public let observedTurnCount: Int?

    public init(
        timestamp: Date,
        windowId: String,
        usedPercent: Double,
        resetsAt: Date? = nil,
        observedTokens: Int? = nil,
        observedCostUSD: Double? = nil,
        observedTurnCount: Int? = nil
    ) {
        self.timestamp = timestamp
        self.windowId = windowId
        self.usedPercent = max(0, min(100, usedPercent))
        self.resetsAt = resetsAt
        self.observedTokens = observedTokens
        self.observedCostUSD = observedCostUSD
        self.observedTurnCount = observedTurnCount
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp, windowId, usedPercent, resetsAt, observedTokens, observedCostUSD, observedTurnCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        windowId = try c.decode(String.self, forKey: .windowId)
        let rawUsed = try c.decode(Double.self, forKey: .usedPercent)
        usedPercent = max(0, min(100, rawUsed))
        resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
        observedTokens = try c.decodeIfPresent(Int.self, forKey: .observedTokens)
        observedCostUSD = try c.decodeIfPresent(Double.self, forKey: .observedCostUSD)
        observedTurnCount = try c.decodeIfPresent(Int.self, forKey: .observedTurnCount)
    }

    public var remainingPercent: Double {
        max(0, min(100, 100.0 - usedPercent))
    }
}

/// Model-level breakdown of local consumption inside a specific quota window cycle.
public struct QuotaCycleModelBreakdown: Codable, Hashable, Sendable, Identifiable {
    public var id: String { model }
    public let model: String
    public let tokens: Int
    public let costUSD: Double
    public let turnCount: Int

    public init(model: String, tokens: Int, costUSD: Double, turnCount: Int) {
        self.model = model
        self.tokens = max(0, tokens)
        self.costUSD = max(0, costUSD)
        self.turnCount = max(0, turnCount)
    }
}

/// Exact local consumption matched to a single quota window cycle `[cycleStart, cycleEnd]`.
public struct QuotaCycleUsage: Codable, Hashable, Sendable {
    public let windowId: String
    public let cycleStart: Date
    public let cycleEnd: Date
    public let totalTokens: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let costUSD: Double
    public let turnCount: Int
    public let topModels: [QuotaCycleModelBreakdown]

    public init(
        windowId: String,
        cycleStart: Date,
        cycleEnd: Date,
        totalTokens: Int,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        costUSD: Double,
        turnCount: Int = 0,
        topModels: [QuotaCycleModelBreakdown] = []
    ) {
        self.windowId = windowId
        self.cycleStart = cycleStart
        self.cycleEnd = cycleEnd
        self.totalTokens = max(0, totalTokens)
        self.inputTokens = max(0, inputTokens)
        self.outputTokens = max(0, outputTokens)
        self.cacheReadTokens = max(0, cacheReadTokens)
        self.cacheWriteTokens = max(0, cacheWriteTokens)
        self.costUSD = max(0, costUSD)
        self.turnCount = max(0, turnCount)
        self.topModels = topModels
    }

    public var nonCachedTokens: Int {
        max(0, inputTokens + outputTokens + cacheWriteTokens)
    }

    public var isEmpty: Bool {
        totalTokens == 0 && costUSD < 0.0001 && turnCount == 0
    }

    public var avgCostPerTurnUSD: Double? {
        guard turnCount > 0, costUSD > 0 else { return nil }
        return costUSD / Double(turnCount)
    }

    public var avgTokensPerTurn: Int? {
        guard turnCount > 0, totalTokens > 0 else { return nil }
        return Int((Double(totalTokens) / Double(turnCount)).rounded())
    }
}

/// Persisted (or locally reconstructed) ledger entry for a completed or active quota cycle.
public struct QuotaCycleRecord: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let source: AgentSource
    public let windowId: String
    public let windowLabel: String
    public let windowMinutes: Int
    public let cycleStart: Date
    public let resetsAt: Date
    /// Highest authoritative official `usedPercent` observed during this cycle (`0` when `isLocalOnly == true`).
    public let peakUsedPercent: Double
    public let lastUsedPercent: Double
    public let lastObservedAt: Date
    public let totalTokens: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let costUSD: Double
    public let turnCount: Int
    /// Inferred 100%-capacity equivalent API USD for this cycle when `peakUsedPercent` & local usage are meaningful.
    public let inferredTotalCostUSD: Double?
    public let inferredTotalTokens: Int?
    /// True when reconstructed purely from local logs prior to official quota tracking (no official % recorded).
    public let isLocalOnly: Bool

    public init(
        id: String? = nil,
        source: AgentSource,
        windowId: String,
        windowLabel: String,
        windowMinutes: Int,
        cycleStart: Date,
        resetsAt: Date,
        peakUsedPercent: Double,
        lastUsedPercent: Double? = nil,
        lastObservedAt: Date,
        totalTokens: Int,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        costUSD: Double,
        turnCount: Int = 0,
        inferredTotalCostUSD: Double? = nil,
        inferredTotalTokens: Int? = nil,
        isLocalOnly: Bool = false
    ) {
        let bucket = Int((resetsAt.timeIntervalSince1970 / 900.0).rounded())
        self.id = id ?? "\(source.rawValue)::\(windowId)::\(bucket)"
        self.source = source
        self.windowId = windowId
        self.windowLabel = windowLabel
        self.windowMinutes = max(1, windowMinutes)
        self.cycleStart = cycleStart
        self.resetsAt = resetsAt
        self.peakUsedPercent = max(0, min(100, peakUsedPercent))
        self.lastUsedPercent = max(0, min(100, lastUsedPercent ?? peakUsedPercent))
        self.lastObservedAt = lastObservedAt
        self.totalTokens = max(0, totalTokens)
        self.inputTokens = max(0, inputTokens)
        self.outputTokens = max(0, outputTokens)
        self.cacheReadTokens = max(0, cacheReadTokens)
        self.cacheWriteTokens = max(0, cacheWriteTokens)
        self.costUSD = max(0, costUSD)
        self.turnCount = max(0, turnCount)
        self.inferredTotalCostUSD = inferredTotalCostUSD
        self.inferredTotalTokens = inferredTotalTokens
        self.isLocalOnly = isLocalOnly
    }

    public func isCompleted(at now: Date = Date()) -> Bool {
        resetsAt <= now
    }

    public var isCalibratedForCapacity: Bool {
        !isLocalOnly && peakUsedPercent >= 8.0 && (inferredTotalCostUSD ?? 0) >= 0.50
    }
}

/// Explains how total 100% cycle capacity was calibrated.
public enum QuotaCapacityCalibrationSource: String, Codable, Hashable, Sendable {
    case blendedWithHistory
    case currentCycle
    case deltaSlope
    case historicalBaseline

    public var label: String {
        switch self {
        case .blendedWithHistory: return "历史+当前校准"
        case .currentCycle: return "本周期实测推算"
        case .deltaSlope: return "跨设备增量校准"
        case .historicalBaseline: return "历史周期参考"
        }
    }
}

/// Dual-unit (API equivalent USD primary + Tokens & turns secondary) prediction of total & remaining cycle quota.
public struct QuotaCapacityEstimate: Hashable, Sendable {
    public let source: QuotaCapacityCalibrationSource
    public let confidence: ForecastConfidence
    /// Predicted total 100% cycle allowance in API-equivalent USD.
    public let estimatedTotalCostUSD: Double
    /// Conservative–optimistic band reflecting integer-% quantization & multi-cycle variance.
    public let totalCostLowUSD: Double
    public let totalCostHighUSD: Double
    /// Predicted remaining usable allowance in API-equivalent USD.
    public let estimatedRemainingCostUSD: Double
    /// API-equivalent USD consumed per 1% of official quota.
    public let costPerPercentUSD: Double
    /// Predicted total 100% cycle allowance in total tokens.
    public let estimatedTotalTokens: Int?
    /// Predicted remaining usable allowance in total tokens.
    public let estimatedRemainingTokens: Int?
    /// Tokens consumed per 1% of official quota.
    public let tokensPerPercent: Int?
    /// Estimated total turns for 100% of this cycle at current average cost/turn.
    public let estimatedTotalTurns: Int?
    /// Estimated remaining turns at current average cost/turn.
    public let estimatedRemainingTurns: Int?
    /// Number of archived historical cycles contributing to calibration.
    public let historicalCycleCount: Int
    /// True when official quota already had significant usage before local logs started (e.g. another Mac/device).
    public let hasCrossDeviceOffset: Bool
}

/// Pace health status for a quota window, modeled after CPA / CLIProxy pool dashboards.
public enum QuotaPaceStatus: String, Codable, Hashable, Sendable, Comparable {
    case untouched
    case comfortable
    case elevated
    case atRisk
    case exhausted

    private var rank: Int {
        switch self {
        case .untouched: return 0
        case .comfortable: return 1
        case .elevated: return 2
        case .atRisk: return 3
        case .exhausted: return 4
        }
    }

    public static func < (lhs: QuotaPaceStatus, rhs: QuotaPaceStatus) -> Bool {
        lhs.rank < rhs.rank
    }

    public var label: String {
        switch self {
        case .untouched: return "满额待命"
        case .comfortable: return "节奏充裕"
        case .elevated: return "消耗偏快"
        case .atRisk: return "耗尽预警"
        case .exhausted: return "已耗尽"
        }
    }

    public var shortLabel: String {
        switch self {
        case .untouched: return "满额"
        case .comfortable: return "安全"
        case .elevated: return "偏快"
        case .atRisk: return "预警"
        case .exhausted: return "耗尽"
        }
    }

    public var symbolName: String {
        switch self {
        case .untouched: return "checkmark.seal"
        case .comfortable: return "checkmark.circle.fill"
        case .elevated: return "bolt.circle.fill"
        case .atRisk: return "exclamationmark.triangle.fill"
        case .exhausted: return "xmark.octagon.fill"
        }
    }
}

public enum ForecastConfidence: String, Codable, Hashable, Sendable {
    case low
    case medium
    case high

    public var label: String {
        switch self {
        case .high: return "实测斜率"
        case .medium: return "周期均值"
        case .low: return "初步估算"
        }
    }
}

/// One chart point on the remaining-quota trajectory & forecast curve.
public struct QuotaProjectionPoint: Identifiable, Hashable, Sendable {
    public let id: String
    public let timestamp: Date
    public let remainingPercent: Double
    public let isProjected: Bool

    public init(id: String, timestamp: Date, remainingPercent: Double, isProjected: Bool) {
        self.id = id
        self.timestamp = timestamp
        self.remainingPercent = max(0, min(100, remainingPercent))
        self.isProjected = isProjected
    }
}

/// Rich CPA-style forecast for a single official quota window.
public struct QuotaWindowForecast: Hashable, Sendable {
    public let windowId: String
    public let paceStatus: QuotaPaceStatus
    public let confidence: ForecastConfidence
    public let windowStart: Date?
    public let resetsAt: Date?
    public let durationSeconds: TimeInterval
    /// Fraction of the window duration elapsed so far (`0...1`).
    public let elapsedFraction: Double?
    /// Remaining % expected at uniform linear pace (`(1 - elapsedFraction) * 100`).
    public let expectedRemainingPercent: Double?
    /// `actualRemaining - expectedRemaining`: positive = surplus ahead of schedule, negative = burning fast.
    public let paceDeltaPercent: Double?
    /// `actualBurnRate / nominalUniformRate`: `1.0x` = exact sustainable pace, `> 1.0x` = burning faster than budget.
    public let paceRatio: Double?
    public let burnRatePercentPerHour: Double?
    public let burnRateDisplayText: String?
    /// Predicted depletion time ONLY when depletion occurs before `resetsAt` (or within 72h when reset time is absent).
    public let estimatedDepletionDate: Date?
    /// Projected remaining % when the window reaches `resetsAt` at current burn rate (`0...100`).
    public let projectedRemainingAtReset: Double?
    public let safeBudgetPerHour: Double?
    public let safeBudgetPerDay: Double?
    public let safeBudgetDisplayText: String?
    public let matchedWindowTokens: Int
    public let estimatedRemainingTokens: Int?
    public let tokensPerPercent: Int?
    /// Full local usage breakdown matched strictly to this quota window's current cycle.
    public let cycleUsage: QuotaCycleUsage?
    /// Dual-unit prediction of total (100%) and remaining usable allowance for this cycle.
    public let capacityEstimate: QuotaCapacityEstimate?
    /// Completed past cycles for this exact `(source, windowId)`, sorted newest first.
    public let historicalCycles: [QuotaCycleRecord]
    public let summaryText: String
    public let trajectoryPoints: [QuotaProjectionPoint]

    public var isAtRiskOfDepletion: Bool {
        paceStatus == .atRisk || paceStatus == .exhausted
    }
}

/// Cross-provider CPA pool recovery & risk overview.
public struct PoolRecoverySummary: Hashable, Sendable {
    public let connectedCount: Int
    public let totalCount: Int
    public let overallStatus: QuotaPaceStatus
    public let nextRecoverySource: AgentSource?
    public let nextRecoveryWindow: QuotaWindow?
    public let nextRecoveryAt: Date?
    public let earliestDepletionSource: AgentSource?
    public let earliestDepletionWindow: QuotaWindow?
    public let earliestDepletionAt: Date?
    public let tightestSource: AgentSource?
    public let tightestWindow: QuotaWindow?
}

// MARK: - CPA Quota Forecast Engine (Pure, Deterministic, Unit-Testable)

public enum QuotaForecastEngine {

    /// Infers nominal window duration in seconds from explicit `windowMinutes` or Chinese/English window labels.
    public static func inferDurationSeconds(for window: QuotaWindow) -> TimeInterval {
        if let mins = window.windowMinutes, mins > 0 {
            return TimeInterval(mins) * 60.0
        }
        let lower = window.label.lowercased()
        if lower.contains("30") && (lower.contains("天") || lower.contains("day") || lower.contains("月")) {
            return 30 * 86400
        }
        if lower.contains("14") && (lower.contains("天") || lower.contains("day")) {
            return 14 * 86400
        }
        if lower.contains("7") || lower.contains("周") || lower.contains("week") {
            return 7 * 86400
        }
        if lower.contains("24") || lower.contains("日") || lower.contains("day") {
            return 86400
        }
        return 5 * 3600
    }

    /// Matches a local model name to a specific provider quota pool (so Antigravity Gemini & Claude/GPT pools stay isolated).
    public static func modelFamilyMatches(window: QuotaWindow, source: AgentSource, model: String) -> Bool {
        let lowerModel = model.lowercased()
        let lowerLabel = window.label.lowercased()

        switch source {
        case .antigravity:
            if lowerLabel.contains("gemini") {
                return lowerModel.contains("gemini")
            }
            if lowerLabel.contains("claude") || lowerLabel.contains("gpt") {
                return lowerModel.contains("claude")
                    || lowerModel.contains("sonnet")
                    || lowerModel.contains("opus")
                    || lowerModel.contains("haiku")
                    || lowerModel.contains("gpt")
                    || lowerModel.contains("o1")
                    || lowerModel.contains("o3")
                    || lowerModel.contains("o4")
            }
            return true
        case .claudeCode:
            if lowerLabel.contains("sonnet") {
                return lowerModel.contains("sonnet")
            }
            if lowerLabel.contains("opus") {
                return lowerModel.contains("opus")
            }
            return true
        case .codex:
            return true
        }
    }

    /// Computes exact `(cycleStart, cycleEnd, effectiveDuration)` bounds for a quota window at `now`.
    public static func computeCycleBounds(
        for window: QuotaWindow,
        now: Date = Date()
    ) -> (start: Date, end: Date, duration: TimeInterval) {
        let nominalDuration = inferDurationSeconds(for: window)
        if let reset = window.resetsAt, reset > now {
            let effDuration = max(nominalDuration, reset.timeIntervalSince(now))
            return (reset.addingTimeInterval(-effDuration), reset, effDuration)
        }
        return (now.addingTimeInterval(-nominalDuration), now, nominalDuration)
    }

    /// Computes exact local usage (`tokens`, `input/output/cache`, `costUSD`, `turns`, `topModels`) inside a specific `[cycleStart, cycleEnd]` span.
    public static func computeCycleUsage(
        for source: AgentSource,
        window: QuotaWindow,
        cycleStart: Date,
        cycleEnd: Date,
        orderedSourceSessions: [SessionSummary],
        pricing: PricingCatalog,
        now: Date = Date()
    ) -> QuotaCycleUsage {
        let upperBound = min(cycleEnd, now.addingTimeInterval(60))
        var totalTokens = 0
        var inputTokens = 0
        var outputTokens = 0
        var cacheReadTokens = 0
        var cacheWriteTokens = 0
        var costUSD = 0.0
        var turnCount = 0
        var byModel: [String: (tokens: Int, cost: Double, turns: Int)] = [:]
        var seenResponseKeys = Set<UsageAnalyticsEngine.ResponseDedupKey>()

        for session in orderedSourceSessions {
            guard session.updatedAt >= cycleStart else { continue }
            guard session.startedAt <= upperBound else { continue }
            for ev in session.usageEvents where ev.timestamp >= cycleStart && ev.timestamp <= upperBound {
                if let rid = ev.responseId, !rid.isEmpty {
                    if !seenResponseKeys.insert(.init(source: ev.source, responseId: rid)).inserted {
                        continue
                    }
                }
                guard modelFamilyMatches(window: window, source: source, model: ev.model) else { continue }
                let tok = ev.usage.totalTokens
                let evCost = pricing.estimateCostUSD(model: ev.model, usage: ev.usage)
                totalTokens += tok
                inputTokens += ev.usage.inputTokens
                outputTokens += ev.usage.outputTokens
                cacheReadTokens += ev.usage.cacheReadTokens
                cacheWriteTokens += ev.usage.cacheWriteTokens
                costUSD += evCost
                turnCount += 1

                var m = byModel[ev.model] ?? (0, 0, 0)
                m.tokens += tok
                m.cost += evCost
                m.turns += 1
                byModel[ev.model] = m
            }
        }

        let topModels = byModel
            .map { QuotaCycleModelBreakdown(model: $0.key, tokens: $0.value.tokens, costUSD: $0.value.cost, turnCount: $0.value.turns) }
            .sorted { lhs, rhs in
                if abs(lhs.costUSD - rhs.costUSD) > 0.001 {
                    return lhs.costUSD > rhs.costUSD
                }
                return lhs.tokens > rhs.tokens
            }

        return QuotaCycleUsage(
            windowId: window.id,
            cycleStart: cycleStart,
            cycleEnd: cycleEnd,
            totalTokens: totalTokens,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheReadTokens,
            cacheWriteTokens: cacheWriteTokens,
            costUSD: costUSD,
            turnCount: turnCount,
            topModels: Array(topModels.prefix(4))
        )
    }

    /// Computes exact per-window cycle usage breakdowns for all active windows of a provider.
    public static func computeWindowCycleUsages(
        for source: AgentSource,
        windows: [QuotaWindow],
        sessions: [SessionSummary],
        pricing: PricingCatalog,
        now: Date = Date()
    ) -> [String: QuotaCycleUsage] {
        guard !windows.isEmpty else { return [:] }
        let orderedSessions = UsageAnalyticsEngine.orderedForDeduplication(sessions.filter { $0.source == source })
        var result: [String: QuotaCycleUsage] = [:]
        for win in windows {
            let bounds = computeCycleBounds(for: win, now: now)
            result[win.id] = computeCycleUsage(
                for: source,
                window: win,
                cycleStart: bounds.start,
                cycleEnd: bounds.end,
                orderedSourceSessions: orderedSessions,
                pricing: pricing,
                now: now
            )
        }
        return result
    }

    /// Computes local tokens consumed inside each active quota window's cycle, matching model family where applicable.
    public static func computeMatchedWindowTokens(
        for source: AgentSource,
        windows: [QuotaWindow],
        sessions: [SessionSummary],
        now: Date = Date()
    ) -> [String: Int] {
        let usages = computeWindowCycleUsages(
            for: source,
            windows: windows,
            sessions: sessions,
            pricing: .defaultCatalog,
            now: now
        )
        var result: [String: Int] = [:]
        for (id, usage) in usages where usage.totalTokens > 0 {
            result[id] = usage.totalTokens
        }
        return result
    }

    /// Builds a clean, deduplicated list of past completed cycles for one `(source, window)`, combining:
    /// 1. Archived `QuotaCycleRecord`s persisted across resets,
    /// 2. Historical cycles recovered from retained `QuotaHistorySample` entries with earlier `resetsAt`, and
    /// 3. Up to 3 prior aligned cycles reconstructed from local session logs (marked `isLocalOnly = true`).
    public static func buildHistoricalCycles(
        for source: AgentSource,
        window: QuotaWindow,
        archivedCycles: [QuotaCycleRecord],
        historySamples: [QuotaHistorySample],
        orderedSourceSessions: [SessionSummary]?,
        pricing: PricingCatalog?,
        maxCycles: Int = 6,
        now: Date = Date()
    ) -> [QuotaCycleRecord] {
        let bounds = computeCycleBounds(for: window, now: now)
        let duration = bounds.duration
        let windowMinutes = window.windowMinutes ?? max(1, Int((duration / 60.0).rounded()))
        let currentReset = (window.resetsAt != nil && !window.isExpired(at: now)) ? window.resetsAt : nil

        func isSameReset(_ a: Date, _ b: Date) -> Bool {
            abs(a.timeIntervalSince(b)) <= 15 * 60
        }

        func isIdleZeroArchived(_ rec: QuotaCycleRecord) -> Bool {
            !rec.isLocalOnly && rec.peakUsedPercent < 0.05 && rec.totalTokens == 0 && rec.costUSD < 0.005 && rec.turnCount == 0
        }

        // Start with archived completed cycles (excluding the currently active cycle & idle 0% rolling ghosts)
        var records: [QuotaCycleRecord] = []
        for rec in archivedCycles where rec.windowId == window.id {
            if let cur = currentReset, isSameReset(rec.resetsAt, cur) {
                continue
            }
            guard rec.resetsAt <= now.addingTimeInterval(60) else { continue }
            guard !isIdleZeroArchived(rec) else { continue }
            // Refresh local usage from live sessions/pricing if available (taking max to preserve pruned history)
            if let ordered = orderedSourceSessions, let cat = pricing {
                let live = computeCycleUsage(
                    for: source,
                    window: window,
                    cycleStart: rec.cycleStart,
                    cycleEnd: rec.resetsAt,
                    orderedSourceSessions: ordered,
                    pricing: cat,
                    now: now
                )
                let bestTokens = max(rec.totalTokens, live.totalTokens)
                let bestCost = max(rec.costUSD, live.costUSD)
                let bestTurns = max(rec.turnCount, live.turnCount)
                let inferredCost: Double? = {
                    if !rec.isLocalOnly && rec.peakUsedPercent >= 8.0 && bestCost >= 0.05 {
                        return bestCost / (rec.peakUsedPercent / 100.0)
                    }
                    return rec.inferredTotalCostUSD
                }()
                let inferredTok: Int? = {
                    if !rec.isLocalOnly && rec.peakUsedPercent >= 8.0 && bestTokens >= 10_000 {
                        return Int((Double(bestTokens) / (rec.peakUsedPercent / 100.0)).rounded())
                    }
                    return rec.inferredTotalTokens
                }()
                records.append(
                    QuotaCycleRecord(
                        id: rec.id,
                        source: rec.source,
                        windowId: rec.windowId,
                        windowLabel: rec.windowLabel,
                        windowMinutes: rec.windowMinutes,
                        cycleStart: rec.cycleStart,
                        resetsAt: rec.resetsAt,
                        peakUsedPercent: rec.peakUsedPercent,
                        lastUsedPercent: rec.lastUsedPercent,
                        lastObservedAt: rec.lastObservedAt,
                        totalTokens: bestTokens,
                        inputTokens: live.totalTokens >= rec.totalTokens ? live.inputTokens : rec.inputTokens,
                        outputTokens: live.totalTokens >= rec.totalTokens ? live.outputTokens : rec.outputTokens,
                        cacheReadTokens: live.totalTokens >= rec.totalTokens ? live.cacheReadTokens : rec.cacheReadTokens,
                        cacheWriteTokens: live.totalTokens >= rec.totalTokens ? live.cacheWriteTokens : rec.cacheWriteTokens,
                        costUSD: bestCost,
                        turnCount: bestTurns,
                        inferredTotalCostUSD: inferredCost,
                        inferredTotalTokens: inferredTok,
                        isLocalOnly: rec.isLocalOnly
                    )
                )
            } else {
                records.append(rec)
            }
        }

        // Recover any earlier completed cycles present in retained QuotaHistorySample entries
        var sampleGroups: [(resetsAt: Date, samples: [QuotaHistorySample])] = []
        for s in historySamples where s.windowId == window.id {
            guard let sReset = s.resetsAt, sReset <= now.addingTimeInterval(60) else { continue }
            if let cur = currentReset, isSameReset(sReset, cur) { continue }
            if records.contains(where: { isSameReset($0.resetsAt, sReset) }) { continue }
            if let idx = sampleGroups.firstIndex(where: { isSameReset($0.resetsAt, sReset) }) {
                sampleGroups[idx].samples.append(s)
            } else {
                sampleGroups.append((sReset, [s]))
            }
        }

        for group in sampleGroups {
            let sorted = group.samples.sorted { $0.timestamp < $1.timestamp }
            guard let last = sorted.last else { continue }
            let peak = sorted.map(\.usedPercent).max() ?? last.usedPercent
            let sampleTok = sorted.compactMap(\.observedTokens).max() ?? 0
            let sampleCost = sorted.compactMap(\.observedCostUSD).max() ?? 0
            let sampleTurns = sorted.compactMap(\.observedTurnCount).max() ?? 0
            // Skip untouched idle 0% rolling-window placeholders
            guard peak >= 0.05 || sampleTok > 0 || sampleCost >= 0.005 || sampleTurns > 0 else { continue }
            let cStart = group.resetsAt.addingTimeInterval(-duration)
            let liveUsage: QuotaCycleUsage? = {
                guard let ordered = orderedSourceSessions, let cat = pricing else { return nil }
                return computeCycleUsage(
                    for: source,
                    window: window,
                    cycleStart: cStart,
                    cycleEnd: group.resetsAt,
                    orderedSourceSessions: ordered,
                    pricing: cat,
                    now: now
                )
            }()
            let tok = max(liveUsage?.totalTokens ?? 0, sampleTok)
            let cost = max(liveUsage?.costUSD ?? 0, sampleCost)
            let turns = max(liveUsage?.turnCount ?? 0, sampleTurns)
            let infCost = (peak >= 8.0 && cost >= 0.05) ? (cost / (peak / 100.0)) : nil
            let infTok = (peak >= 8.0 && tok >= 10_000) ? Int((Double(tok) / (peak / 100.0)).rounded()) : nil
            records.append(
                QuotaCycleRecord(
                    source: source,
                    windowId: window.id,
                    windowLabel: window.label,
                    windowMinutes: windowMinutes,
                    cycleStart: cStart,
                    resetsAt: group.resetsAt,
                    peakUsedPercent: peak,
                    lastUsedPercent: last.usedPercent,
                    lastObservedAt: last.timestamp,
                    totalTokens: tok,
                    inputTokens: liveUsage?.inputTokens ?? 0,
                    outputTokens: liveUsage?.outputTokens ?? 0,
                    cacheReadTokens: liveUsage?.cacheReadTokens ?? 0,
                    cacheWriteTokens: liveUsage?.cacheWriteTokens ?? 0,
                    costUSD: cost,
                    turnCount: turns,
                    inferredTotalCostUSD: infCost,
                    inferredTotalTokens: infTok,
                    isLocalOnly: false
                )
            )
        }

        // Drop any residual <0.05% official record that overlaps a real cycle or active window
        let realOfficial = records.filter { !$0.isLocalOnly && $0.peakUsedPercent >= 0.05 }
        let currentHasUsage = currentReset != nil && window.effectiveUsedPercent(at: now) >= 0.05
        records = records.filter { rec in
            if rec.isLocalOnly || rec.peakUsedPercent >= 0.05 { return true }
            if realOfficial.contains(where: { min(rec.resetsAt, $0.resetsAt).timeIntervalSince(max(rec.cycleStart, $0.cycleStart)) > 60 }) {
                return false
            }
            if currentHasUsage && min(rec.resetsAt, bounds.end).timeIntervalSince(max(rec.cycleStart, bounds.start)) > 60 {
                return false
            }
            return true
        }

        // Backfill up to 3 aligned prior cycles purely from local logs (so Day-1 users immediately see past weekly/5h cycles)
        if let ordered = orderedSourceSessions, let cat = pricing, !ordered.isEmpty, duration >= 3600 {
            let earliestLogDate = ordered.map(\.startedAt).min() ?? now
            for step in 1...3 {
                let prevEnd = bounds.start.addingTimeInterval(-TimeInterval(step - 1) * duration)
                let prevStart = prevEnd.addingTimeInterval(-duration)
                guard prevEnd > earliestLogDate else { break }
                let overlapsExisting = records.contains { existing in
                    if isSameReset(existing.resetsAt, prevEnd) { return true }
                    let overlapStart = max(existing.cycleStart, prevStart)
                    let overlapEnd = min(existing.resetsAt, prevEnd)
                    return overlapEnd.timeIntervalSince(overlapStart) > duration * 0.25
                }
                if overlapsExisting { continue }
                let usage = computeCycleUsage(
                    for: source,
                    window: window,
                    cycleStart: prevStart,
                    cycleEnd: prevEnd,
                    orderedSourceSessions: ordered,
                    pricing: cat,
                    now: now
                )
                guard !usage.isEmpty else { continue }
                records.append(
                    QuotaCycleRecord(
                        source: source,
                        windowId: window.id,
                        windowLabel: window.label,
                        windowMinutes: windowMinutes,
                        cycleStart: prevStart,
                        resetsAt: prevEnd,
                        peakUsedPercent: 0,
                        lastUsedPercent: 0,
                        lastObservedAt: prevEnd,
                        totalTokens: usage.totalTokens,
                        inputTokens: usage.inputTokens,
                        outputTokens: usage.outputTokens,
                        cacheReadTokens: usage.cacheReadTokens,
                        cacheWriteTokens: usage.cacheWriteTokens,
                        costUSD: usage.costUSD,
                        turnCount: usage.turnCount,
                        inferredTotalCostUSD: nil,
                        inferredTotalTokens: nil,
                        isLocalOnly: true
                    )
                )
            }
        }

        return records
            .sorted { $0.resetsAt > $1.resetsAt }
            .prefix(maxCycles)
            .map { $0 }
    }

    /// Predicts total (100%) and remaining usable quota capacity in both API-equivalent USD (primary) and Tokens/turns (secondary),
    /// with cross-device delta-slope protection and multi-cycle historical Bayesian calibration.
    public static func estimateCapacity(
        used: Double,
        remaining: Double,
        cycleUsage: QuotaCycleUsage?,
        cycleHistory: [QuotaHistorySample],
        historicalCycles: [QuotaCycleRecord]
    ) -> QuotaCapacityEstimate? {
        // 1. Historical multi-cycle recency- and coverage-weighted baseline
        let calibratedHistory = historicalCycles
            .filter(\.isCalibratedForCapacity)
            .sorted { $0.resetsAt > $1.resetsAt }
            .prefix(8)
        let histCount = calibratedHistory.count

        var histCostPerPct: Double? = nil
        var histTokPerPct: Double? = nil
        var histCostLowTotal: Double? = nil
        var histCostHighTotal: Double? = nil

        if histCount > 0 {
            var wSumCost = 0.0, wTotCost = 0.0
            var wSumTok = 0.0, wTotTok = 0.0
            var totals: [Double] = []
            for (idx, rec) in calibratedHistory.enumerated() {
                let recencyWeight = pow(0.72, Double(idx))
                let coverageWeight = min(1.0, max(0.20, rec.peakUsedPercent / 40.0))
                let w = recencyWeight * coverageWeight
                if let totalCost = rec.inferredTotalCostUSD, totalCost > 0 {
                    wSumCost += (totalCost / 100.0) * w
                    wTotCost += w
                    totals.append(totalCost)
                }
                if let totalTok = rec.inferredTotalTokens, totalTok > 0 {
                    wSumTok += (Double(totalTok) / 100.0) * w
                    wTotTok += w
                }
            }
            if wTotCost > 0 {
                histCostPerPct = wSumCost / wTotCost
            }
            if wTotTok > 0 {
                histTokPerPct = wSumTok / wTotTok
            }
            if totals.count >= 2, let lo = totals.min(), let hi = totals.max() {
                histCostLowTotal = lo
                histCostHighTotal = hi
            }
        }

        // 2. Intra-cycle observed delta slope (handles cross-device usage or mid-cycle Toki installation!)
        let curCost = cycleUsage?.costUSD ?? 0
        let curTokens = cycleUsage?.totalTokens ?? 0
        let curTurns = cycleUsage?.turnCount ?? 0

        let samplesWithCost = cycleHistory.filter { $0.observedCostUSD != nil }
        var slopeCostPerPct: Double? = nil
        var slopeTokPerPct: Double? = nil
        var slopeDeltaUsed: Double = 0
        var hasCrossDeviceOffset = false

        if let earliest = samplesWithCost.first, let earliestCost = earliest.observedCostUSD {
            let deltaUsed = used - earliest.usedPercent
            let deltaCost = curCost - earliestCost
            if deltaUsed >= 5.0 && deltaCost >= 0.05 {
                let sCost = deltaCost / deltaUsed
                slopeCostPerPct = sCost
                slopeDeltaUsed = deltaUsed
                if let earliestTok = earliest.observedTokens {
                    let deltaTok = curTokens - earliestTok
                    if deltaTok >= 5_000 {
                        slopeTokPerPct = Double(deltaTok) / deltaUsed
                    }
                }
                // Detect cross-device offset:
                // (a) cycle already had >=12% used when local logs were essentially zero, OR
                // (b) cumulative local cost/pct is < 55% of the live observed slope on this Mac.
                let cumCostPerPctCheck = used >= 4.0 ? (curCost / used) : 0
                if (earliest.usedPercent >= 12.0 && earliestCost <= 0.02)
                    || (used >= 12.0 && cumCostPerPctCheck < sCost * 0.55) {
                    hasCrossDeviceOffset = true
                }
            }
        }

        // 3. Cumulative current-cycle ratio
        let hasMeaningfulCurrent = used >= 4.0 && (curCost >= 0.05 || curTokens >= 10_000)
        let cumCostPerPct: Double? = (used >= 4.0 && curCost >= 0.05) ? (curCost / used) : nil
        let cumTokPerPct: Double? = (used >= 4.0 && curTokens >= 10_000) ? (Double(curTokens) / used) : nil

        // 4. Select & blend calibration source
        let source: QuotaCapacityCalibrationSource
        let finalCostPerPct: Double
        let finalTokPerPct: Double?
        let confidence: ForecastConfidence
        let relUncertainty: Double

        if hasCrossDeviceOffset, let sCost = slopeCostPerPct {
            source = .deltaSlope
            if let hCost = histCostPerPct, slopeDeltaUsed < 25.0 {
                let w = min(1.0, max(0.35, slopeDeltaUsed / 25.0))
                finalCostPerPct = sCost * w + hCost * (1.0 - w)
                if let sTok = slopeTokPerPct, let hTok = histTokPerPct {
                    finalTokPerPct = sTok * w + hTok * (1.0 - w)
                } else {
                    finalTokPerPct = slopeTokPerPct ?? histTokPerPct
                }
            } else {
                finalCostPerPct = sCost
                finalTokPerPct = slopeTokPerPct ?? histTokPerPct
            }
            confidence = slopeDeltaUsed >= 15.0 ? .high : (slopeDeltaUsed >= 8.0 ? .medium : .low)
            relUncertainty = min(0.32, max(0.08, 1.5 / max(5.0, slopeDeltaUsed)))
        } else if let cCost = cumCostPerPct {
            if let hCost = histCostPerPct, used < 40.0 {
                // Smooth Bayesian blend: early cycle borrows stability from historical cycles, converges to 100% live by 40% used
                let w = min(1.0, max(0.25, used / 40.0))
                source = .blendedWithHistory
                finalCostPerPct = cCost * w + hCost * (1.0 - w)
                if let cTok = cumTokPerPct, let hTok = histTokPerPct {
                    finalTokPerPct = cTok * w + hTok * (1.0 - w)
                } else {
                    finalTokPerPct = cumTokPerPct ?? histTokPerPct
                }
                confidence = (used >= 15.0 || histCount >= 2) ? .high : .medium
                relUncertainty = min(0.22, max(0.06, 0.9 / max(5.0, used + Double(histCount) * 8.0)))
            } else {
                source = .currentCycle
                finalCostPerPct = cCost
                finalTokPerPct = cumTokPerPct ?? histTokPerPct
                confidence = used >= 25.0 ? .high : (used >= 10.0 ? .medium : .low)
                // Reflect ±1% integer quantization on `used`
                relUncertainty = min(0.30, max(0.05, 1.0 / max(4.0, used)))
            }
        } else if let hCost = histCostPerPct {
            source = .historicalBaseline
            finalCostPerPct = hCost
            finalTokPerPct = histTokPerPct
            confidence = histCount >= 2 ? .medium : .low
            relUncertainty = histCount >= 2 ? 0.14 : 0.22
        } else if hasMeaningfulCurrent, let cTok = cumTokPerPct {
            // Zero-cost / free-tier model with meaningful token count only
            let totalTok = Int((cTok * 100.0).rounded())
            let remTok = Int((cTok * remaining).rounded())
            let avgTokPerTurn = (curTurns >= 3 && curTokens > 0) ? (Double(curTokens) / Double(curTurns)) : nil
            return QuotaCapacityEstimate(
                source: .currentCycle,
                confidence: used >= 25.0 ? .high : (used >= 10.0 ? .medium : .low),
                estimatedTotalCostUSD: 0,
                totalCostLowUSD: 0,
                totalCostHighUSD: 0,
                estimatedRemainingCostUSD: 0,
                costPerPercentUSD: 0,
                estimatedTotalTokens: totalTok,
                estimatedRemainingTokens: remTok,
                tokensPerPercent: Int(cTok.rounded()),
                estimatedTotalTurns: avgTokPerTurn.map { Int((Double(totalTok) / $0).rounded()) },
                estimatedRemainingTurns: avgTokPerTurn.map { Int((Double(remTok) / $0).rounded()) },
                historicalCycleCount: histCount,
                hasCrossDeviceOffset: false
            )
        } else {
            return nil
        }

        let totalCost = finalCostPerPct * 100.0
        let remainingCost = max(0, finalCostPerPct * remaining)
        var lowCost = max(curCost, totalCost * (1.0 - relUncertainty))
        var highCost = totalCost * (1.0 + relUncertainty)
        if let hLo = histCostLowTotal, let hHi = histCostHighTotal, source != .currentCycle {
            lowCost = min(lowCost, max(curCost, hLo))
            highCost = max(highCost, hHi)
        }
        if lowCost > totalCost { lowCost = totalCost }
        if highCost < totalCost { highCost = totalCost }

        let totalTok = finalTokPerPct.map { Int(($0 * 100.0).rounded()) }
        let remTok = finalTokPerPct.map { Int(max(0, ($0 * remaining).rounded())) }
        let tokPerPct = finalTokPerPct.map { Int($0.rounded()) }

        // Estimate remaining & total request turns using current cycle's average cost per turn
        let estRemTurns: Int?
        let estTotalTurns: Int?
        if curTurns >= 3 && curCost >= 0.02 {
            let avgCostPerTurn = curCost / Double(curTurns)
            estRemTurns = Int(max(0, (remainingCost / avgCostPerTurn).rounded()))
            estTotalTurns = Int(max(Double(curTurns), (totalCost / avgCostPerTurn).rounded()))
        } else {
            estRemTurns = nil
            estTotalTurns = nil
        }

        return QuotaCapacityEstimate(
            source: source,
            confidence: confidence,
            estimatedTotalCostUSD: totalCost,
            totalCostLowUSD: lowCost,
            totalCostHighUSD: highCost,
            estimatedRemainingCostUSD: remainingCost,
            costPerPercentUSD: finalCostPerPct,
            estimatedTotalTokens: totalTok,
            estimatedRemainingTokens: remTok,
            tokensPerPercent: tokPerPct,
            estimatedTotalTurns: estTotalTurns,
            estimatedRemainingTurns: estRemTurns,
            historicalCycleCount: histCount,
            hasCrossDeviceOffset: hasCrossDeviceOffset
        )
    }

    /// Evaluates CPA pace, burn rate, depletion ETA, safe daily/hourly budget, cycle usage, total quota capacity, and chart trajectory for one window.
    public static func forecast(
        for window: QuotaWindow,
        history: [QuotaHistorySample] = [],
        matchedWindowTokens: Int = 0,
        cycleUsage: QuotaCycleUsage? = nil,
        historicalCycles: [QuotaCycleRecord] = [],
        now: Date = Date()
    ) -> QuotaWindowForecast {
        let nominalDuration = inferDurationSeconds(for: window)
        let isExpired = window.isExpired(at: now)
        let used = window.effectiveUsedPercent(at: now)
        let remaining = window.effectiveRemainingPercent(at: now)

        // Compute cycle timing geometry if reset timestamp is in the future
        let futureReset: Date? = (window.resetsAt != nil && !isExpired) ? window.resetsAt : nil
        let timeLeft: TimeInterval? = futureReset.map { max(0, $0.timeIntervalSince(now)) }
        let effectiveDuration: TimeInterval = {
            if let left = timeLeft {
                return max(nominalDuration, left)
            }
            return nominalDuration
        }()
        let windowStart: Date? = futureReset.map { $0.addingTimeInterval(-effectiveDuration) }
        let elapsed: TimeInterval? = windowStart.map { max(0, now.timeIntervalSince($0)) }
        let elapsedFraction: Double? = elapsed.map { max(0, min(1, $0 / max(1, effectiveDuration))) }
        let expectedRemaining: Double? = elapsedFraction.map { max(0, min(100, (1.0 - $0) * 100.0)) }
        let paceDelta: Double? = expectedRemaining.map { remaining - $0 }

        // Safe sustainable allowance for the remaining time in this window
        let isMultiDay = effectiveDuration >= 86400 * 1.5
        let safePerHour: Double? = {
            guard let left = timeLeft, left > 0, !isMultiDay else { return nil }
            let hours = max(0.25, left / 3600.0)
            return min(100.0, remaining / hours)
        }()
        let safePerDay: Double? = {
            guard let left = timeLeft, left > 0, isMultiDay else { return nil }
            let days = max(0.25, left / 86400.0)
            return min(100.0, remaining / days)
        }()
        let safeBudgetText: String? = {
            if let perDay = safePerDay {
                return "日均可用 \(formatRateNumber(perDay))%"
            }
            if let perHour = safePerHour {
                return "每小时可用 \(formatRateNumber(perHour))%"
            }
            return nil
        }()

        let effectiveMatchedTokens = max(matchedWindowTokens, cycleUsage?.totalTokens ?? 0)

        // Filter history samples belonging to this exact window & reset cycle
        let cycleHistory = filterCycleHistory(
            history: history,
            windowId: window.id,
            windowStart: windowStart,
            resetsAt: futureReset,
            now: now
        )

        let capacityEstimate = estimateCapacity(
            used: isExpired ? 0 : used,
            remaining: isExpired ? 100 : remaining,
            cycleUsage: isExpired ? nil : cycleUsage,
            cycleHistory: isExpired ? [] : cycleHistory,
            historicalCycles: historicalCycles
        )

        // Case 1: Window already reset / expired
        if isExpired {
            let pts = [
                QuotaProjectionPoint(id: "obs-0", timestamp: now.addingTimeInterval(-3600), remainingPercent: 100, isProjected: false),
                QuotaProjectionPoint(id: "obs-1", timestamp: now, remainingPercent: 100, isProjected: false)
            ]
            return QuotaWindowForecast(
                windowId: window.id,
                paceStatus: .untouched,
                confidence: .medium,
                windowStart: nil,
                resetsAt: window.resetsAt,
                durationSeconds: effectiveDuration,
                elapsedFraction: 0,
                expectedRemainingPercent: 100,
                paceDeltaPercent: 0,
                paceRatio: 0,
                burnRatePercentPerHour: 0,
                burnRateDisplayText: nil,
                estimatedDepletionDate: nil,
                projectedRemainingAtReset: 100,
                safeBudgetPerHour: nil,
                safeBudgetPerDay: nil,
                safeBudgetDisplayText: nil,
                matchedWindowTokens: 0,
                estimatedRemainingTokens: capacityEstimate?.estimatedRemainingTokens,
                tokensPerPercent: capacityEstimate?.tokensPerPercent,
                cycleUsage: nil,
                capacityEstimate: capacityEstimate,
                historicalCycles: historicalCycles,
                summaryText: "窗口已重置 · 刷新获取新周期",
                trajectoryPoints: pts
            )
        }

        // Case 2: Untouched / 100% remaining
        if used < 0.5 {
            let pts = buildTrajectoryPoints(
                windowStart: windowStart,
                cycleHistory: cycleHistory,
                now: now,
                currentRemaining: 100,
                resetsAt: futureReset,
                depletionDate: nil,
                projectedRemainingAtReset: 100
            )
            let summary: String
            if let safe = safeBudgetText {
                summary = "满额待命 · \(safe)"
            } else {
                summary = "满额待命 · 使用后自动追踪速率"
            }
            return QuotaWindowForecast(
                windowId: window.id,
                paceStatus: .untouched,
                confidence: .low,
                windowStart: windowStart,
                resetsAt: futureReset,
                durationSeconds: effectiveDuration,
                elapsedFraction: elapsedFraction,
                expectedRemainingPercent: expectedRemaining,
                paceDeltaPercent: paceDelta,
                paceRatio: 0,
                burnRatePercentPerHour: 0,
                burnRateDisplayText: nil,
                estimatedDepletionDate: nil,
                projectedRemainingAtReset: 100,
                safeBudgetPerHour: safePerHour,
                safeBudgetPerDay: safePerDay,
                safeBudgetDisplayText: safeBudgetText,
                matchedWindowTokens: effectiveMatchedTokens,
                estimatedRemainingTokens: capacityEstimate?.estimatedRemainingTokens,
                tokensPerPercent: capacityEstimate?.tokensPerPercent,
                cycleUsage: cycleUsage,
                capacityEstimate: capacityEstimate,
                historicalCycles: historicalCycles,
                summaryText: summary,
                trajectoryPoints: pts
            )
        }

        // Case 3: Exhausted (0% remaining)
        if remaining <= 0.5 {
            let pts = buildTrajectoryPoints(
                windowStart: windowStart,
                cycleHistory: cycleHistory,
                now: now,
                currentRemaining: 0,
                resetsAt: futureReset,
                depletionDate: nil,
                projectedRemainingAtReset: 0
            )
            let summary: String
            if let left = timeLeft, left > 0 {
                summary = "额度已耗尽 · \(TokenFormatter.shortDuration(seconds: left)) 后恢复"
            } else {
                summary = "额度已耗尽 · 等待窗口重置"
            }
            return QuotaWindowForecast(
                windowId: window.id,
                paceStatus: .exhausted,
                confidence: .high,
                windowStart: windowStart,
                resetsAt: futureReset,
                durationSeconds: effectiveDuration,
                elapsedFraction: elapsedFraction,
                expectedRemainingPercent: expectedRemaining,
                paceDeltaPercent: paceDelta,
                paceRatio: nil,
                burnRatePercentPerHour: nil,
                burnRateDisplayText: nil,
                estimatedDepletionDate: nil,
                projectedRemainingAtReset: 0,
                safeBudgetPerHour: 0,
                safeBudgetPerDay: 0,
                safeBudgetDisplayText: nil,
                matchedWindowTokens: effectiveMatchedTokens,
                estimatedRemainingTokens: 0,
                tokensPerPercent: capacityEstimate?.tokensPerPercent ?? (effectiveMatchedTokens > 0 ? Int((Double(effectiveMatchedTokens) / max(1, used)).rounded()) : nil),
                cycleUsage: cycleUsage,
                capacityEstimate: capacityEstimate,
                historicalCycles: historicalCycles,
                summaryText: summary,
                trajectoryPoints: pts
            )
        }

        // Case 4: Active partially-consumed window -> compute quantization-safe observed + cycle-average burn rate
        let observed = computeObservedHistoryRate(
            cycleHistory: cycleHistory,
            currentUsed: used,
            now: now,
            isMultiDay: isMultiDay
        )

        let minWindowAvgElapsed: TimeInterval = isMultiDay ? 2 * 3600 : 15 * 60
        let windowAvgRate: Double? = {
            guard let el = elapsed, el >= minWindowAvgElapsed, used >= 1.0 else { return nil }
            return used / (el / 3600.0)
        }()

        let nominalRatePerHour = 100.0 / max(1.0, effectiveDuration / 3600.0)

        let burnRatePerHour: Double?
        let confidence: ForecastConfidence
        if let obs = observed {
            if let avg = windowAvgRate {
                // Smoothly weight recent observed slope by its observation span so short bursts never hijack multi-day cycles
                let weight: Double = isMultiDay
                    ? min(0.45, max(0.15, obs.spanSeconds / (48.0 * 3600.0)))
                    : min(0.55, max(0.20, obs.spanSeconds / (2.0 * 3600.0)))
                let cappedObs = isMultiDay ? min(obs.rate, max(avg * 2.5, nominalRatePerHour * 4.0)) : obs.rate
                burnRatePerHour = cappedObs * weight + avg * (1.0 - weight)
            } else {
                burnRatePerHour = obs.rate
            }
            confidence = .high
        } else if let avg = windowAvgRate {
            burnRatePerHour = avg
            let mediumThreshold: TimeInterval = isMultiDay ? 12 * 3600 : 30 * 60
            confidence = (elapsed ?? 0) >= mediumThreshold ? .medium : .low
        } else {
            burnRatePerHour = nil
            confidence = .low
        }

        let paceRatio: Double? = {
            if let rate = burnRatePerHour, nominalRatePerHour > 0 {
                return rate / nominalRatePerHour
            }
            if let ef = elapsedFraction, ef >= 0.05 {
                return (used / 100.0) / ef
            }
            return nil
        }()

        let burnRateDisplay: String? = burnRatePerHour.map { rate in
            if isMultiDay {
                return "\(formatRateNumber(rate * 24.0))%/天"
            }
            return "\(formatRateNumber(rate))%/时"
        }

        // Project depletion time & end-of-window surplus
        var estimatedDepletionDate: Date? = nil
        var projectedRemainingAtReset: Double? = nil

        if let rate = burnRatePerHour, rate > 0.005 {
            let hoursToEmpty = remaining / rate
            let rawDepletion = now.addingTimeInterval(hoursToEmpty * 3600.0)
            if let reset = futureReset, let left = timeLeft {
                let hoursLeft = left / 3600.0
                let projected = max(0, min(100, remaining - rate * hoursLeft))
                projectedRemainingAtReset = projected
                if rawDepletion < reset && projected <= 1.0 {
                    estimatedDepletionDate = rawDepletion
                }
            } else if hoursToEmpty <= 72 {
                estimatedDepletionDate = rawDepletion
            }
        } else if futureReset != nil {
            projectedRemainingAtReset = remaining
        }

        // Determine CPA Pace Status (avoid false alarms when plenty of quota remains and depletion is far off)
        let paceStatus: QuotaPaceStatus = {
            if let dep = estimatedDepletionDate {
                let etaSeconds = dep.timeIntervalSince(now)
                let urgentHorizon: TimeInterval = isMultiDay ? 24 * 3600 : 2 * 3600
                if remaining <= 25.0 || etaSeconds <= urgentHorizon {
                    return .atRisk
                }
                return .elevated
            }
            if let proj = projectedRemainingAtReset, proj <= 12.0 {
                return .elevated
            }
            if let ratio = paceRatio, ratio >= 1.35 {
                return .elevated
            }
            if remaining <= 25.0 {
                return .elevated
            }
            return .comfortable
        }()

        // Estimate remaining token capacity (preferring calibrated capacityEstimate, with legacy fallback when only matchedWindowTokens is provided)
        let tokensPerPct: Int?
        let estimatedRemTokens: Int?
        if let cap = capacityEstimate, let tpp = cap.tokensPerPercent {
            tokensPerPct = tpp
            estimatedRemTokens = cap.estimatedRemainingTokens
        } else if used >= 4.0 && effectiveMatchedTokens >= 10_000 {
            let perPct = Double(effectiveMatchedTokens) / used
            tokensPerPct = Int(perPct.rounded())
            estimatedRemTokens = Int((perPct * remaining).rounded())
        } else {
            tokensPerPct = nil
            estimatedRemTokens = nil
        }

        // Concise, actionable Chinese prediction summary
        let summaryText: String = {
            if let deplete = estimatedDepletionDate {
                let eta = TokenFormatter.shortDuration(seconds: max(60, deplete.timeIntervalSince(now)))
                if futureReset != nil {
                    return "预计 \(eta) 后耗尽（早于重置）"
                }
                return "按当前速率预计 \(eta) 后耗尽"
            }
            if let proj = projectedRemainingAtReset {
                let projInt = Int(proj.rounded())
                if paceStatus == .elevated {
                    return "消耗偏快 · 重置前预计剩 \(projInt)%"
                }
                return "节奏充裕 · 重置前预计剩 \(projInt)%"
            }
            if let safe = safeBudgetText {
                return "\(paceStatus.label) · \(safe)"
            }
            return paceStatus.label
        }()

        let pts = buildTrajectoryPoints(
            windowStart: windowStart,
            cycleHistory: cycleHistory,
            now: now,
            currentRemaining: remaining,
            resetsAt: futureReset,
            depletionDate: estimatedDepletionDate,
            projectedRemainingAtReset: projectedRemainingAtReset
        )

        return QuotaWindowForecast(
            windowId: window.id,
            paceStatus: paceStatus,
            confidence: confidence,
            windowStart: windowStart,
            resetsAt: futureReset,
            durationSeconds: effectiveDuration,
            elapsedFraction: elapsedFraction,
            expectedRemainingPercent: expectedRemaining,
            paceDeltaPercent: paceDelta,
            paceRatio: paceRatio,
            burnRatePercentPerHour: burnRatePerHour,
            burnRateDisplayText: burnRateDisplay,
            estimatedDepletionDate: estimatedDepletionDate,
            projectedRemainingAtReset: projectedRemainingAtReset,
            safeBudgetPerHour: safePerHour,
            safeBudgetPerDay: safePerDay,
            safeBudgetDisplayText: safeBudgetText,
            matchedWindowTokens: effectiveMatchedTokens,
            estimatedRemainingTokens: estimatedRemTokens,
            tokensPerPercent: tokensPerPct,
            cycleUsage: cycleUsage,
            capacityEstimate: capacityEstimate,
            historicalCycles: historicalCycles,
            summaryText: summaryText,
            trajectoryPoints: pts
        )
    }

    public static func forecastsByWindow(
        for snapshot: AccountQuotaSnapshot,
        sessions: [SessionSummary]? = nil,
        pricing: PricingCatalog? = nil,
        now: Date = Date()
    ) -> [String: QuotaWindowForecast] {
        let orderedSourceSessions: [SessionSummary]? = sessions.map {
            UsageAnalyticsEngine.orderedForDeduplication($0.filter { $0.source == snapshot.source })
        }
        var map: [String: QuotaWindowForecast] = [:]
        for win in snapshot.windows {
            let liveUsage: QuotaCycleUsage?
            if let ordered = orderedSourceSessions, let cat = pricing {
                let bounds = computeCycleBounds(for: win, now: now)
                liveUsage = computeCycleUsage(
                    for: snapshot.source,
                    window: win,
                    cycleStart: bounds.start,
                    cycleEnd: bounds.end,
                    orderedSourceSessions: ordered,
                    pricing: cat,
                    now: now
                )
            } else {
                liveUsage = snapshot.matchedWindowUsages[win.id]
            }

            let historical = buildHistoricalCycles(
                for: snapshot.source,
                window: win,
                archivedCycles: snapshot.archivedCycles[win.id] ?? [],
                historySamples: snapshot.historySamples,
                orderedSourceSessions: orderedSourceSessions,
                pricing: pricing,
                now: now
            )

            let matchedTok = liveUsage?.totalTokens ?? (snapshot.matchedWindowTokens[win.id] ?? 0)
            map[win.id] = forecast(
                for: win,
                history: snapshot.historySamples,
                matchedWindowTokens: matchedTok,
                cycleUsage: liveUsage,
                historicalCycles: historical,
                now: now
            )
        }
        return map
    }

    /// Aggregates CPA-style cross-provider health, earliest recovery countdown, and earliest depletion alert.
    public static func poolSummary(
        snapshots: [AgentSource: AccountQuotaSnapshot],
        now: Date = Date()
    ) -> PoolRecoverySummary {
        var connected = 0
        var worstPace: QuotaPaceStatus = .untouched

        var nextRec: (source: AgentSource, window: QuotaWindow, date: Date)? = nil
        var earliestDep: (source: AgentSource, window: QuotaWindow, date: Date)? = nil
        var tightest: (source: AgentSource, window: QuotaWindow, rem: Double)? = nil

        for src in AgentSource.allCases {
            guard let snap = snapshots[src], snap.dataSource.isAuthoritative, !snap.windows.isEmpty else {
                continue
            }
            connected += 1
            let forecasts = forecastsByWindow(for: snap, now: now)

            for win in snap.windows {
                let f = forecasts[win.id]
                if let status = f?.paceStatus, status > worstPace {
                    worstPace = status
                }
                let rem = win.effectiveRemainingPercent(at: now)
                if tightest == nil || rem < tightest!.rem {
                    tightest = (src, win, rem)
                }
                // Next recovery: earliest future reset timestamp among windows that actually consumed >0%
                if let reset = win.resetsAt, reset > now, win.effectiveUsedPercent(at: now) >= 0.5 {
                    if nextRec == nil || reset < nextRec!.date {
                        nextRec = (src, win, reset)
                    }
                }
                // Earliest genuinely at-risk depletion before reset (never cry wolf on healthy high-remaining pools)
                if let f, f.paceStatus == .atRisk, let dep = f.estimatedDepletionDate, dep > now {
                    if earliestDep == nil || dep < earliestDep!.date {
                        earliestDep = (src, win, dep)
                    }
                }
            }
        }

        // Fallback next recovery even if all active windows are untouched
        if nextRec == nil {
            for src in AgentSource.allCases {
                guard let snap = snapshots[src], snap.dataSource.isAuthoritative else { continue }
                for win in snap.windows {
                    if let reset = win.resetsAt, reset > now {
                        if nextRec == nil || reset < nextRec!.date {
                            nextRec = (src, win, reset)
                        }
                    }
                }
            }
        }

        return PoolRecoverySummary(
            connectedCount: connected,
            totalCount: AgentSource.allCases.count,
            overallStatus: connected > 0 ? worstPace : .untouched,
            nextRecoverySource: nextRec?.source,
            nextRecoveryWindow: nextRec?.window,
            nextRecoveryAt: nextRec?.date,
            earliestDepletionSource: earliestDep?.source,
            earliestDepletionWindow: earliestDep?.window,
            earliestDepletionAt: earliestDep?.date,
            tightestSource: tightest?.source,
            tightestWindow: tightest?.window
        )
    }

    // MARK: - Internal Helpers

    private static func filterCycleHistory(
        history: [QuotaHistorySample],
        windowId: String,
        windowStart: Date?,
        resetsAt: Date?,
        now: Date
    ) -> [QuotaHistorySample] {
        history
            .filter { sample in
                guard sample.windowId == windowId, sample.timestamp <= now else { return false }
                if let reset = resetsAt, let sReset = sample.resetsAt {
                    // Same reset cycle within ±15 min jitter tolerance
                    return abs(sReset.timeIntervalSince(reset)) <= 15 * 60
                }
                if let start = windowStart {
                    return sample.timestamp >= start.addingTimeInterval(-300)
                }
                return now.timeIntervalSince(sample.timestamp) <= 24 * 3600
            }
            .sorted { $0.timestamp < $1.timestamp }
    }

    private static func computeObservedHistoryRate(
        cycleHistory: [QuotaHistorySample],
        currentUsed: Double,
        now: Date,
        isMultiDay: Bool
    ) -> (rate: Double, spanSeconds: TimeInterval)? {
        guard !cycleHistory.isEmpty else { return nil }
        // Guard against 1% integer quantization spikes: require meaningful elapsed time & multi-percent delta
        let lookback: TimeInterval = isMultiDay ? 72 * 3600 : 3 * 3600
        let minSpan: TimeInterval = isMultiDay ? 6 * 3600 : 20 * 60
        let minDelta: Double = isMultiDay ? 4.0 : 3.0
        let cutoff = now.addingTimeInterval(-lookback)

        let eligible = cycleHistory.filter { sample in
            let dt = now.timeIntervalSince(sample.timestamp)
            return sample.timestamp >= cutoff && dt >= minSpan && (currentUsed - sample.usedPercent) >= minDelta
        }
        guard let anchor = eligible.first else { return nil }
        let spanSeconds = now.timeIntervalSince(anchor.timestamp)
        let dtHours = spanSeconds / 3600.0
        guard dtHours > 0.25 else { return nil }
        let rate = (currentUsed - anchor.usedPercent) / dtHours
        return (rate: min(rate, 100.0), spanSeconds: spanSeconds)
    }

    private static func buildTrajectoryPoints(
        windowStart: Date?,
        cycleHistory: [QuotaHistorySample],
        now: Date,
        currentRemaining: Double,
        resetsAt: Date?,
        depletionDate: Date?,
        projectedRemainingAtReset: Double?
    ) -> [QuotaProjectionPoint] {
        var observed: [(Date, Double)] = []

        if let start = windowStart, start < now.addingTimeInterval(-60) {
            let hasNearStart = cycleHistory.first.map { abs($0.timestamp.timeIntervalSince(start)) < 600 } ?? false
            if !hasNearStart {
                observed.append((start, 100.0))
            }
        }

        for sample in cycleHistory {
            guard sample.timestamp < now.addingTimeInterval(-30) else { continue }
            if let last = observed.last, abs(sample.timestamp.timeIntervalSince(last.0)) < 60 {
                continue
            }
            observed.append((sample.timestamp, sample.remainingPercent))
        }

        if observed.isEmpty {
            observed.append((now.addingTimeInterval(-3600), max(currentRemaining, 100.0)))
        }
        observed.append((now, currentRemaining))

        var points: [QuotaProjectionPoint] = observed.enumerated().map { idx, item in
            QuotaProjectionPoint(
                id: "obs-\(idx)",
                timestamp: item.0,
                remainingPercent: item.1,
                isProjected: false
            )
        }

        // Dashed projection curve starting at exact `now` point
        var projected: [(Date, Double)] = [(now, currentRemaining)]
        if let deplete = depletionDate, deplete > now {
            projected.append((deplete, 0.0))
            if let reset = resetsAt, reset > deplete.addingTimeInterval(60) {
                projected.append((reset, 0.0))
            }
        } else if let reset = resetsAt, reset > now {
            projected.append((reset, projectedRemainingAtReset ?? currentRemaining))
        }

        if projected.count >= 2 {
            for (idx, item) in projected.enumerated() {
                points.append(
                    QuotaProjectionPoint(
                        id: "proj-\(idx)",
                        timestamp: item.0,
                        remainingPercent: item.1,
                        isProjected: true
                    )
                )
            }
        }

        return points
    }

    private static func formatRateNumber(_ value: Double) -> String {
        if value >= 10 {
            return String(format: "%.0f", value)
        }
        if value >= 1 {
            return String(format: "%.1f", value)
        }
        return String(format: "%.2f", value)
    }
}
