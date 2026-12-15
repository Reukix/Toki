import Foundation
import RetokenCore
import UserNotifications

/// Sends deduplicated macOS local notifications for budget limits, low quota warnings, full quota resets, and expiring reset cards.
@MainActor
final class BudgetNotifier {
    private let sentKeysKey = "toki.budget.sentNotifications.v1"
    private let lowWindowsKey = "toki.quota.lowWindows.v1"
    private var sentTimestamps: [String: TimeInterval]
    private var previouslyLowWindows: Set<String>

    init() {
        if let dict = UserDefaults.standard.dictionary(forKey: sentKeysKey) as? [String: Double] {
            self.sentTimestamps = dict
        } else if let legacy = UserDefaults.standard.stringArray(forKey: sentKeysKey) {
            let now = Date().timeIntervalSince1970
            var migrated: [String: TimeInterval] = [:]
            for key in legacy { migrated[key] = now }
            self.sentTimestamps = migrated
        } else {
            self.sentTimestamps = [:]
        }
        let storedLow = UserDefaults.standard.stringArray(forKey: lowWindowsKey) ?? []
        self.previouslyLowWindows = Set(storedLow)
    }

    private var canUseUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func requestPermissionIfNeeded() {
        guard canUseUserNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func checkAndNotify(
        evaluation: BudgetEvaluation,
        settings: BudgetSettings,
        pricing: PricingCatalog,
        referenceDate: Date = Date()
    ) {
        guard canUseUserNotifications, settings.hasActiveLimit, settings.notifyOnThreshold else { return }

        let dayKey = GitHubActivitySnapshot.dateKey(for: referenceDate)
        let monthKey = String(dayKey.prefix(7)) // yyyy-MM

        if evaluation.daily.isConfigured && evaluation.daily.level != .normal {
            let levelTag = evaluation.daily.level == .exceeded ? "exceeded" : "warning"
            let dedupKey = "daily:\(dayKey):\(levelTag)"
            if sentTimestamps[dedupKey] == nil {
                let pct = Int((evaluation.daily.ratio * 100).rounded())
                let title = evaluation.daily.level == .exceeded
                    ? "Toki：今日 AI 费用已超预算"
                    : "Toki：今日 AI 费用已达 \(pct)%"
                let body = "今日已消费 \(pricing.formatCost(usd: evaluation.daily.spentUSD)) / 预算 \(pricing.formatCost(usd: evaluation.daily.limitUSD))"
                deliver(identifier: dedupKey, title: title, body: body)
                recordSent(dedupKey, now: referenceDate)
            }
        }

        if evaluation.monthly.isConfigured && evaluation.monthly.level != .normal {
            let levelTag = evaluation.monthly.level == .exceeded ? "exceeded" : "warning"
            let dedupKey = "monthly:\(monthKey):\(levelTag)"
            if sentTimestamps[dedupKey] == nil {
                let pct = Int((evaluation.monthly.ratio * 100).rounded())
                let title = evaluation.monthly.level == .exceeded
                    ? "Toki：本月 AI 费用已超预算"
                    : "Toki：本月 AI 费用已达 \(pct)%"
                let body = "本月累计 \(pricing.formatCost(usd: evaluation.monthly.spentUSD)) / 预算 \(pricing.formatCost(usd: evaluation.monthly.limitUSD))"
                deliver(identifier: dedupKey, title: title, body: body)
                recordSent(dedupKey, now: referenceDate)
            }
        }
    }

    func checkQuotaAndResetCardNotifications(
        snapshots: [AgentSource: AccountQuotaSnapshot],
        enabled: Bool,
        referenceDate: Date = Date()
    ) {
        guard canUseUserNotifications, enabled else { return }
        let dayKey = GitHubActivitySnapshot.dateKey(for: referenceDate)
        var lowSetChanged = false

        for src in AgentSource.allCases {
            guard let snap = snapshots[src], snap.dataSource.isAuthoritative else { continue }
            let forecasts = QuotaForecastEngine.forecastsByWindow(for: snap, now: referenceDate)

            for win in snap.windows {
                let winKey = "\(src.rawValue)::\(win.id)"
                let rem = win.effectiveRemainingPercent(at: referenceDate)
                let remInt = Int(rem.rounded())
                let fc = forecasts[win.id]
                let cycleTag = win.resetsAt.map { "\(Int($0.timeIntervalSince1970 / 1800))" } ?? dayKey

                // 1. Track windows that drop below 40% so we can notify once they fully reset to 100%
                if rem <= 40.0 {
                    if previouslyLowWindows.insert(winKey).inserted {
                        lowSetChanged = true
                    }
                } else if rem >= 98.0 && previouslyLowWindows.contains(winKey) {
                    previouslyLowWindows.remove(winKey)
                    lowSetChanged = true
                    let recoverKey = "quota-reset:\(winKey):\(cycleTag)"
                    if sentTimestamps[recoverKey] == nil {
                        deliver(
                            identifier: recoverKey,
                            title: "Toki：\(src.displayName) 额度已满血恢复",
                            body: "\(win.label) 已重置至 \(remInt)%，可以继续安心使用。"
                        )
                        recordSent(recoverKey, now: referenceDate)
                    }
                }

                // 2. Low quota / imminent depletion alert (deduplicated per window reset cycle; never fire on expired/reset windows)
                let expired = win.isExpired(at: referenceDate)
                let isCritical = !expired && (rem <= 20.0 || fc?.paceStatus == .exhausted)
                let isUrgentDepletion = !expired && (fc?.paceStatus == .atRisk && rem <= 35.0)
                if isCritical || isUrgentDepletion {
                    let levelTag = rem <= 1.0 ? "exhausted" : "low"
                    let alertKey = "quota-low:\(winKey):\(cycleTag):\(levelTag)"
                    if sentTimestamps[alertKey] == nil {
                        let title = rem <= 1.0
                            ? "Toki：\(src.displayName) \(win.label) 已耗尽"
                            : "Toki：\(src.displayName) \(win.label) 仅剩 \(remInt)%"
                        let resetDesc = win.resetsAt.flatMap { TokenFormatter.resetCountdown(until: $0, now: referenceDate) }
                        let body: String
                        if let dep = fc?.estimatedDepletionDate, rem > 1.0 {
                            let eta = TokenFormatter.shortDuration(seconds: max(60, dep.timeIntervalSince(referenceDate)))
                            body = "按当前速率预计 \(eta) 后耗尽\(resetDesc.map { " · \($0)" } ?? "")。"
                        } else {
                            body = resetDesc.map { "当前剩余 \(remInt)% · \($0)。" } ?? "当前剩余 \(remInt)%，请注意控制调用节奏。"
                        }
                        deliver(identifier: alertKey, title: title, body: body)
                        recordSent(alertKey, now: referenceDate)
                    }
                }
            }

            // 3. Reset card expiring within 24h alert (deduplicated per credit ID)
            if let credits = snap.credits {
                for card in credits.availableResetCredits(at: referenceDate) {
                    guard card.isExpiringSoon(within: 24 * 3600, at: referenceDate),
                          let exp = card.expiresAt else { continue }
                    let expKey = "reset-card-exp:\(card.id)"
                    if sentTimestamps[expKey] == nil {
                        let eta = TokenFormatter.shortDuration(seconds: max(60, exp.timeIntervalSince(referenceDate)))
                        deliver(
                            identifier: expKey,
                            title: "Toki：\(src.displayName) 重置卡即将过期",
                            body: "「\(card.displayTitle)」将在 \(eta) 后过期（\(DateFormatting.compactForecastTime(exp, now: referenceDate))），别忘了按需使用。"
                        )
                        recordSent(expKey, now: referenceDate)
                    }
                }
            }
        }

        if lowSetChanged {
            UserDefaults.standard.set(Array(previouslyLowWindows), forKey: lowWindowsKey)
        }
    }

    func sendTestNotification(pricing: PricingCatalog, todayCostUSD: Double) {
        guard canUseUserNotifications else { return }
        requestPermissionIfNeeded()
        deliver(
            identifier: "toki-test-\(UUID().uuidString)",
            title: "Toki 提醒测试",
            body: "通知通道正常 · 今日当前估算费用 \(pricing.formatCost(usd: todayCostUSD))。"
        )
    }

    private func deliver(identifier: String, title: String, body: String) {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            var allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            if settings.authorizationStatus == .notDetermined {
                allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            }
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            try? await center.add(request)
        }
    }

    private func recordSent(_ key: String, now: Date = Date()) {
        let nowEpoch = now.timeIntervalSince1970
        sentTimestamps[key] = nowEpoch
        let cutoff = nowEpoch - 60 * 86_400
        sentTimestamps = sentTimestamps.filter { $0.value >= cutoff }
        if sentTimestamps.count > 256 {
            let newest = sentTimestamps.sorted { $0.value > $1.value }.prefix(256)
            sentTimestamps = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(sentTimestamps, forKey: sentKeysKey)
    }
}
