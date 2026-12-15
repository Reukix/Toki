import RetokenCore
import SwiftUI

// MARK: - Magpie-Style Independent Provider Quota Card (Symmetric Bento Layout)

struct MagpieQuotaProviderCard: View {
    let snapshot: AccountQuotaSnapshot
    let forecasts: [String: QuotaWindowForecast]
    let pricing: PricingCatalog
    let accentColor: Color
    let costColor: Color
    let colorScheme: ColorScheme
    let now: Date
    let focusedQuotaKey: String?
    let isSyncing: Bool
    let isConsumingResetCredit: Bool
    let onSelectWindow: (String) -> Void
    let onRefresh: () -> Void
    let onInstallBridge: () -> Void
    let onRedeemResetCredit: (QuotaResetCreditItem?) -> Void

    @State private var isCardHovered: Bool = false
    @State private var copiedInstallCmd: Bool = false

    private var muted: Color { NativePalette.mutedCaption(for: colorScheme) }
    private var subtle: Color { NativePalette.subtleCaption(for: colorScheme) }

    private var officialInstallCommand: String? {
        switch snapshot.source {
        case .antigravity: return "curl -fsSL https://antigravity.google/cli/install.sh | bash"
        case .claudeCode: return "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex: return "npm i -g @openai/codex"
        }
    }

    private func isWindowSelected(_ win: QuotaWindow) -> Bool {
        focusedQuotaKey == "\(snapshot.source.rawValue)::\(win.id)"
    }

    var body: some View {
        let worstPace: QuotaPaceStatus = snapshot.windows.compactMap { win in
            win.isExpired(at: now) ? nil : forecasts[win.id]?.paceStatus
        }.max() ?? .untouched
        let worstPaceTint = NativePalette.paceColor(for: worstPace, scheme: colorScheme)

        ContentSurfaceCard(cornerRadius: 16, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                // Magpie-clean card header: icon + title + clear active account label + hover refresh + single status dot
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(snapshot.source.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.11))
                        AgentLogoView(source: snapshot.source, size: 16)
                    }
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(snapshot.source.displayName)
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                            if let tier = snapshot.planTier {
                                Text(tier)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(muted)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(NativePalette.innerTileFill(for: colorScheme), in: Capsule())
                                    .overlay(
                                        Capsule().strokeBorder(NativePalette.innerTileBorder(for: colorScheme), lineWidth: 0.5)
                                    )
                            }
                        }
                        HStack(spacing: 5) {
                            if let acct = snapshot.accountLabel, !acct.isEmpty {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(snapshot.source.accentColor.opacity(0.85))
                                Text(acct)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.76) : Color.black.opacity(0.72))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("·")
                                    .foregroundStyle(subtle)
                            }
                            Text(
                                snapshot.dataSource.isAuthoritative
                                    ? "\(snapshot.badgeText) · \(DateFormatting.timeOnly(snapshot.lastUpdatedAt))"
                                    : "本地只读统计"
                            )
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(muted)
                            .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 6)

                    // Hover-revealed single-card refresh button (signature Magpie interaction)
                    Button(action: onRefresh) {
                        Group {
                            if isSyncing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(muted)
                            }
                        }
                        .frame(width: 24, height: 24)
                        .background(
                            NativePalette.innerTileFill(for: colorScheme),
                            in: Circle()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncing)
                    .opacity(isCardHovered || isSyncing ? 1 : 0.01)
                    .animation(.easeOut(duration: 0.14), value: isCardHovered)
                    .help("刷新 \(snapshot.source.displayName) 额度")

                    if !snapshot.windows.isEmpty {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(worstPaceTint)
                                .frame(width: 6, height: 6)
                            Text(worstPace.shortLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(worstPace >= .elevated ? worstPaceTint : muted)
                        }
                    }
                }

                // Symmetric Bento Body
                if snapshot.windows.count >= 3 {
                    // 2x2 Grid for multi-pool tools (e.g. Antigravity's Gemini + Claude/GPT 5h & 7d pools)
                    let list = Array(snapshot.windows.prefix(4))
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            MagpieQuotaTile(
                                window: list[0],
                                forecast: forecasts[list[0].id],
                                pricing: pricing,
                                isSelected: isWindowSelected(list[0]),
                                compact: true,
                                accentColor: accentColor,
                                costColor: costColor,
                                colorScheme: colorScheme,
                                now: now
                            ) { onSelectWindow(list[0].id) }

                            if list.count > 1 {
                                MagpieQuotaTile(
                                    window: list[1],
                                    forecast: forecasts[list[1].id],
                                    pricing: pricing,
                                    isSelected: isWindowSelected(list[1]),
                                    compact: true,
                                    accentColor: accentColor,
                                    costColor: costColor,
                                    colorScheme: colorScheme,
                                    now: now
                                ) { onSelectWindow(list[1].id) }
                            }
                        }

                        if list.count > 2 {
                            HStack(spacing: 8) {
                                MagpieQuotaTile(
                                    window: list[2],
                                    forecast: forecasts[list[2].id],
                                    pricing: pricing,
                                    isSelected: isWindowSelected(list[2]),
                                    compact: true,
                                    accentColor: accentColor,
                                    costColor: costColor,
                                    colorScheme: colorScheme,
                                    now: now
                                ) { onSelectWindow(list[2].id) }

                                if list.count > 3 {
                                    MagpieQuotaTile(
                                        window: list[3],
                                        forecast: forecasts[list[3].id],
                                        pricing: pricing,
                                        isSelected: isWindowSelected(list[3]),
                                        compact: true,
                                        accentColor: accentColor,
                                        costColor: costColor,
                                        colorScheme: colorScheme,
                                        now: now
                                    ) { onSelectWindow(list[3].id) }
                                }
                            }
                        }
                    }
                } else if snapshot.windows.count == 2 {
                    // 2 full-width stacked tiles (same total height as 2x2 grid!)
                    let resetCount = snapshot.credits?.effectiveResetCount(at: now) ?? 0
                    let soonestCard = snapshot.credits?.soonestExpiringResetCredit(at: now)
                    VStack(spacing: 8) {
                        ForEach(snapshot.windows) { win in
                            MagpieQuotaTile(
                                window: win,
                                forecast: forecasts[win.id],
                                pricing: pricing,
                                isSelected: isWindowSelected(win),
                                compact: false,
                                accentColor: accentColor,
                                costColor: costColor,
                                colorScheme: colorScheme,
                                now: now
                            ) { onSelectWindow(win.id) }
                        }

                        if resetCount > 0 {
                            resetCardInlineStrip(count: resetCount, card: soonestCard)
                        }
                    }
                } else if let primary = snapshot.windows.first {
                    // Single-window provider (e.g. Codex Free 30-day): Row 1 primary bar + Row 2 companion KPI tiles
                    let fc = forecasts[primary.id]
                    let resetCount = snapshot.credits?.effectiveResetCount(at: now) ?? 0
                    let soonestCard = snapshot.credits?.soonestExpiringResetCredit(at: now)
                    VStack(spacing: 8) {
                        MagpieQuotaTile(
                            window: primary,
                            forecast: fc,
                            pricing: pricing,
                            isSelected: isWindowSelected(primary),
                            compact: false,
                            accentColor: accentColor,
                            costColor: costColor,
                            colorScheme: colorScheme,
                            now: now
                        ) { onSelectWindow(primary.id) }

                        HStack(spacing: 8) {
                            if let bal = snapshot.credits?.balanceText {
                                let cleanNum = bal.replacingOccurrences(of: " Credits", with: "")
                                companionMetricTile(
                                    label: "附加额度",
                                    value: cleanNum,
                                    valueColor: costColor,
                                    caption: bal.contains("Credits") ? "可用积分余额" : "附加额度可用"
                                )
                            } else {
                                companionMetricTile(
                                    label: "当前消耗速率",
                                    value: fc?.burnRateDisplayText ?? "0%/天",
                                    valueColor: .primary,
                                    caption: fc?.paceRatio.map { String(format: "%.1f× 基准节奏", $0) } ?? "暂无消耗波动"
                                )
                            }

                            if resetCount > 0 {
                                resetCardCompanionTile(count: resetCount, card: soonestCard)
                            } else if let safe = fc?.safeBudgetDisplayText {
                                let cleanSafe = safe
                                    .replacingOccurrences(of: "日均可用 ", with: "")
                                    .replacingOccurrences(of: "每小时可用 ", with: "")
                                companionMetricTile(
                                    label: fc?.safeBudgetPerDay != nil ? "日均安全预算" : "每小时安全预算",
                                    value: cleanSafe,
                                    valueColor: .primary,
                                    caption: "保持至重置不触顶"
                                )
                            } else {
                                companionMetricTile(
                                    label: "重置预计结余",
                                    value: fc?.projectedRemainingAtReset.map { "\(Int($0.rounded()))%" } ?? "—",
                                    valueColor: costColor,
                                    caption: "按当前速率推算"
                                )
                            }
                        }
                    }
                } else {
                    // Disconnected / unsubscribed expanded onboarding state
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            companionMetricTile(
                                label: "近 5 小时",
                                value: snapshot.rolling5hTokens > 0 ? TokenFormatter.compact(snapshot.rolling5hTokens) : "0",
                                valueColor: snapshot.rolling5hTokens > 0 ? .primary : muted,
                                caption: snapshot.rolling5hCostUSD > 0 ? pricing.formatCost(usd: snapshot.rolling5hCostUSD, compact: true) : "暂无消耗"
                            )
                            companionMetricTile(
                                label: "近 7 天",
                                value: snapshot.rolling7dTokens > 0 ? TokenFormatter.compact(snapshot.rolling7dTokens) : "0",
                                valueColor: snapshot.rolling7dTokens > 0 ? .primary : muted,
                                caption: snapshot.rolling7dCostUSD > 0 ? pricing.formatCost(usd: snapshot.rolling7dCostUSD, compact: true) : "暂无消耗"
                            )
                        }

                        if let msg = snapshot.statusMessage, !msg.isEmpty {
                            Text(msg)
                                .font(.caption2)
                                .foregroundStyle(muted)
                                .lineLimit(2)
                        }

                        if snapshot.detectedCLIPath == nil, let cmd = officialInstallCommand {
                            Button {
                                SystemActions.copyToPasteboard(cmd)
                                withAnimation(.easeOut(duration: 0.14)) { copiedInstallCmd = true }
                                Task {
                                    try? await Task.sleep(for: .seconds(1.8))
                                    withAnimation(.easeOut(duration: 0.16)) { copiedInstallCmd = false }
                                }
                            } label: {
                                let binName = snapshot.source == .antigravity ? "agy" : (snapshot.source == .codex ? "codex" : "claude")
                                Label(copiedInstallCmd ? "已复制安装命令" : "复制官方 \(binName) 安装命令", systemImage: copiedInstallCmd ? "checkmark" : "terminal")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedInstallCmd ? costColor : .primary)
                            }
                            .glassButton()
                            .controlSize(.mini)
                        } else if snapshot.supportsStatusLineBridge && !snapshot.statusLineBridgeInstalled {
                            Button(action: onInstallBridge) {
                                Label("接入官方 StatusLine", systemImage: "bolt.horizontal.circle")
                                    .font(.caption2.weight(.semibold))
                            }
                            .glassButton()
                            .controlSize(.mini)
                        }
                    }
                }

                Spacer(minLength: 0)

                // Clean legible card footer: aligned active cycle usage + predicted full-cycle allowance
                if !snapshot.windows.isEmpty {
                    Divider().opacity(0.32)
                    providerCycleFooter
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity)
        .onHover { isCardHovered = $0 }
    }

    @ViewBuilder
    private var providerCycleFooter: some View {
        // Prefer multi-day quota cycles (7d / 30d); avoid double-counting when an aggregate window coexists with subset model pools.
        let multiDayWindows = snapshot.windows.filter { QuotaForecastEngine.inferDurationSeconds(for: $0) >= 86400 * 1.5 }
        let footerWindows: [QuotaWindow] = {
            if !multiDayWindows.isEmpty {
                let aggregate = multiDayWindows.filter { !$0.isModelPool }
                return aggregate.isEmpty ? multiDayWindows : [aggregate[0]]
            }
            let aggregate = snapshot.windows.filter { !$0.isModelPool }
            return aggregate.isEmpty ? snapshot.windows : [aggregate[0]]
        }()

        let cycleTokens = footerWindows.reduce(0) { sum, win in
            sum + (forecasts[win.id]?.cycleUsage?.totalTokens ?? 0)
        }
        let cycleCostUSD = footerWindows.reduce(0.0) { sum, win in
            sum + (forecasts[win.id]?.cycleUsage?.costUSD ?? 0)
        }
        let estimatedTotalCosts: [Double] = footerWindows.compactMap { win in
            guard let cap = forecasts[win.id]?.capacityEstimate, cap.estimatedTotalCostUSD > 0 else { return nil }
            return cap.estimatedTotalCostUSD
        }
        let estimatedTotalCostUSD: Double? = estimatedTotalCosts.isEmpty ? nil : estimatedTotalCosts.reduce(0, +)
        let cycleTag: String = {
            guard let first = footerWindows.first else { return "本周期" }
            let days = Int((QuotaForecastEngine.inferDurationSeconds(for: first) / 86400.0).rounded())
            if days >= 28 { return "30天周期" }
            if days >= 6 { return "7天周期" }
            return "本周期"
        }()

        HStack(spacing: 6) {
            if cycleTokens > 0 || cycleCostUSD > 0.005 {
                Text("\(cycleTag)已用 \(pricing.formatCost(usd: cycleCostUSD, compact: true))")
                    .foregroundStyle(.primary.opacity(0.84))
                Text("(\(TokenFormatter.compact(cycleTokens)))")
                    .foregroundStyle(subtle)
            } else {
                Text("近 5 小时 \(TokenFormatter.compact(snapshot.rolling5hTokens))")
                if snapshot.rolling5hCostUSD > 0.01 {
                    Text("(\(pricing.formatCost(usd: snapshot.rolling5hCostUSD, compact: true)))")
                        .foregroundStyle(subtle)
                }
            }
            if snapshot.windows.count >= 2, let bal = snapshot.credits?.balanceText {
                Text("· \(bal)")
                    .foregroundStyle(costColor)
            }
            Spacer(minLength: 4)
            if let totalCap = estimatedTotalCostUSD {
                let isPartialPools = footerWindows.count > 1 && estimatedTotalCosts.count < footerWindows.count
                Text("\(isPartialPools ? "已校准池总额" : "预计满额") ≈\(pricing.formatCost(usd: totalCap, compact: true))")
                    .foregroundStyle(costColor)
                    .fontWeight(.medium)
            } else {
                Text("近 7 天 \(pricing.formatCost(usd: snapshot.rolling7dCostUSD, compact: true))")
            }
        }
        .font(.system(size: 10.5).monospacedDigit())
        .foregroundStyle(muted)
        .lineLimit(1)
    }

    private func resetCardCompanionTile(count: Int, card: QuotaResetCreditItem?) -> some View {
        let expiringSoon = card?.isExpiringSoon(within: 48 * 3600, at: now) ?? false
        let goldColor = NativePalette.paceColor(for: .elevated, scheme: colorScheme)
        let captionText: String = {
            if let exp = card?.expiresAt {
                let sec = exp.timeIntervalSince(now)
                if sec <= 60 {
                    return "即将过期"
                }
                let eta = TokenFormatter.shortDuration(seconds: sec)
                return "\(eta) 后过期"
            }
            return card?.displayTitle ?? "月度限额重置可用"
        }()

        let tooltipText: String = {
            var parts = ["\(card?.displayTitle ?? "Codex 重置卡")（剩余 \(count) 张）"]
            if let exp = card?.expiresAt {
                parts.append("到期时间：\(DateFormatting.compactForecastTime(exp, now: now))")
            }
            if let desc = card?.description, !desc.isEmpty {
                parts.append(desc)
            }
            parts.append("点击可通过官方 codex app-server 使用")
            return parts.joined(separator: " · ")
        }()

        return Button {
            onRedeemResetCredit(card)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text("重置卡")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(expiringSoon ? goldColor : muted)
                        .lineLimit(1)

                    if expiringSoon {
                        Text("快过期")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(goldColor)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(goldColor.opacity(0.15), in: Capsule())
                    }

                    Spacer(minLength: 2)

                    if isConsumingResetCredit {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("使用")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(accentColor.opacity(colorScheme == .dark ? 0.16 : 0.12), in: Capsule())
                    }
                }

                Text("\(count) 张")
                    .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(expiringSoon ? goldColor : .primary)
                    .lineLimit(1)

                Text(captionText)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(expiringSoon ? goldColor : muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9.5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                expiringSoon ? goldColor.opacity(colorScheme == .dark ? 0.08 : 0.06) : NativePalette.innerTileFill(for: colorScheme),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        expiringSoon ? goldColor.opacity(0.42) : NativePalette.innerTileBorder(for: colorScheme),
                        lineWidth: expiringSoon ? 0.9 : 0.65
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isConsumingResetCredit)
        .help(tooltipText)
    }

    private func resetCardInlineStrip(count: Int, card: QuotaResetCreditItem?) -> some View {
        let expiringSoon = card?.isExpiringSoon(within: 48 * 3600, at: now) ?? false
        let goldColor = NativePalette.paceColor(for: .elevated, scheme: colorScheme)
        let expiryDesc: String? = card?.expiresAt.map { exp in
            let eta = TokenFormatter.shortDuration(seconds: max(60, exp.timeIntervalSince(now)))
            return "\(eta) 后过期"
        }

        return HStack(spacing: 8) {
            Image(systemName: "ticket.fill")
                .font(.caption2)
                .foregroundStyle(expiringSoon ? goldColor : accentColor)
            Text("重置卡 · \(count) 张可用")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.primary)
            if let expiryDesc {
                Text("· \(expiryDesc)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(expiringSoon ? goldColor : muted)
            }
            Spacer()
            Button {
                onRedeemResetCredit(card)
            } label: {
                if isConsumingResetCredit {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("使用重置卡")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentColor)
                }
            }
            .buttonStyle(.plain)
            .disabled(isConsumingResetCredit)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            expiringSoon ? goldColor.opacity(colorScheme == .dark ? 0.08 : 0.06) : NativePalette.innerTileFill(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    expiringSoon ? goldColor.opacity(0.38) : NativePalette.innerTileBorder(for: colorScheme),
                    lineWidth: 0.65
                )
        )
    }

    private func companionMetricTile(
        label: String,
        value: String,
        valueColor: Color,
        caption: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(muted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(caption)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(muted)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            NativePalette.innerTileFill(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(NativePalette.innerTileBorder(for: colorScheme), lineWidth: 0.65)
        )
    }
}

// MARK: - Interactive Quota Bento Tile

private struct MagpieQuotaTile: View {
    let window: QuotaWindow
    let forecast: QuotaWindowForecast?
    let pricing: PricingCatalog
    let isSelected: Bool
    let compact: Bool
    let accentColor: Color
    let costColor: Color
    let colorScheme: ColorScheme
    let now: Date
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    private var muted: Color { NativePalette.mutedCaption(for: colorScheme) }
    private var subtle: Color { NativePalette.subtleCaption(for: colorScheme) }

    var body: some View {
        let expired = window.isExpired(at: now)
        let remaining = window.effectiveRemainingPercent(at: now)
        let remInt = Int(remaining.rounded())
        let pace: QuotaPaceStatus = expired ? .untouched : (forecast?.paceStatus ?? .comfortable)
        let barColor: Color = {
            if expired {
                return NativePalette.quotaColor(for: .normal, scheme: colorScheme)
            }
            if pace >= .elevated {
                return NativePalette.paceColor(for: pace, scheme: colorScheme)
            }
            return NativePalette.quotaColor(for: window.severity(at: now), scheme: colorScheme)
        }()

        let cycleUsage = forecast?.cycleUsage
        let capacity = forecast?.capacityEstimate

        let resetLabel: String = {
            if expired {
                return "窗口已重置 · 待刷新"
            }
            if let reset = window.resetsAt {
                if !compact {
                    let cd = TokenFormatter.resetCountdown(until: reset, now: now) ?? ""
                    return "重置于 \(DateFormatting.compactForecastTime(reset, now: now)) · \(cd)"
                }
                return TokenFormatter.resetCountdown(until: reset, now: now) ?? "待激活"
            }
            return window.detail ?? "待激活"
        }()

        let rightInsight: (text: String, tint: Color) = {
            if expired {
                return ("已重置", NativePalette.quotaColor(for: .normal, scheme: colorScheme))
            }
            if let dep = forecast?.estimatedDepletionDate {
                let eta = TokenFormatter.shortDuration(seconds: max(60, dep.timeIntervalSince(now)))
                    .replacingOccurrences(of: " ", with: "")
                if pace >= .atRisk {
                    return ("⚠ 约 \(eta) 耗尽", NativePalette.paceColor(for: .atRisk, scheme: colorScheme))
                }
                return ("按现速约 \(eta)", NativePalette.paceColor(for: .elevated, scheme: colorScheme))
            }
            if pace == .exhausted {
                return ("已耗尽", NativePalette.paceColor(for: .exhausted, scheme: colorScheme))
            }
            if pace == .untouched {
                return ("满额待命", muted)
            }
            if let proj = forecast?.projectedRemainingAtReset {
                let pInt = Int(proj.rounded())
                if !compact, let safe = forecast?.safeBudgetDisplayText {
                    return ("预计剩 \(pInt)% · \(safe)", muted)
                }
                return ("预计剩 \(pInt)%", muted)
            }
            return (pace.label, muted)
        }()

        let hasCycleLine = (cycleUsage != nil && !(cycleUsage!.isEmpty)) || capacity != nil

        let tooltipText: String = {
            var parts: [String] = ["\(window.label)：当前剩余 \(remInt)%"]
            if let usage = cycleUsage, !usage.isEmpty {
                let startStr = DateFormatting.compactForecastTime(usage.cycleStart, now: now)
                let endStr = DateFormatting.compactForecastTime(usage.cycleEnd, now: now)
                parts.append("本周期(\(startStr)–\(endStr))已用 \(pricing.formatCost(usd: usage.costUSD)) / \(TokenFormatter.compact(usage.totalTokens)) Tokens / \(usage.turnCount) 轮")
            }
            if let cap = capacity {
                if cap.estimatedTotalCostUSD > 0 {
                    parts.append("预测本周期满额 ≈\(pricing.formatCost(usd: cap.estimatedTotalCostUSD, compact: true))（区间 \(pricing.formatCost(usd: cap.totalCostLowUSD, compact: true))–\(pricing.formatCost(usd: cap.totalCostHighUSD, compact: true))，\(cap.source.label)）")
                    parts.append("预计还可用 ≈\(pricing.formatCost(usd: cap.estimatedRemainingCostUSD, compact: true))")
                }
                if let estTotTok = cap.estimatedTotalTokens, estTotTok > 0 {
                    parts.append("Token 总容量 ≈\(TokenFormatter.compact(estTotTok))")
                }
            }
            if let rate = forecast?.burnRateDisplayText {
                if let ratio = forecast?.paceRatio {
                    parts.append(String(format: "当前速率 %@（%.1f×）", rate, ratio))
                } else {
                    parts.append("当前速率 \(rate)")
                }
            }
            return parts.joined(separator: " · ") + "（点击在下方查看周期账本与预测曲线）"
        }()

        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(window.label)
                        .font(.system(size: compact ? 11.5 : 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(window.isExpired(at: now) ? "100%" : "\(remInt)%")
                        .font(.system(size: compact ? 16 : 18, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(barColor)
                        .contentTransition(.numericText())
                }

                CPAPaceProgressBar(
                    remainingFraction: remaining / 100.0,
                    projectedFraction: expired ? nil : forecast?.projectedRemainingAtReset.map { $0 / 100.0 },
                    expectedFraction: expired ? nil : forecast?.expectedRemainingPercent.map { $0 / 100.0 },
                    tint: barColor,
                    height: 5.5
                )

                HStack(spacing: 5) {
                    Text(resetLabel)
                        .foregroundStyle(muted)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(rightInsight.text)
                        .fontWeight(pace >= .atRisk ? .semibold : .regular)
                        .foregroundStyle(rightInsight.tint)
                        .lineLimit(1)
                }
                .font(.system(size: 10).monospacedDigit())

                if hasCycleLine {
                    HStack(spacing: 4) {
                        if let usage = cycleUsage, !usage.isEmpty {
                            if compact {
                                Text(usage.costUSD >= 0.01 ? "已用 \(pricing.formatCost(usd: usage.costUSD, compact: true))" : "已用 \(TokenFormatter.compact(usage.totalTokens))")
                                    .foregroundStyle(muted)
                            } else {
                                let costStr = usage.costUSD >= 0.01 ? "\(pricing.formatCost(usd: usage.costUSD, compact: true)) · " : ""
                                Text("本周期已用 \(costStr)\(TokenFormatter.compact(usage.totalTokens))")
                                    .foregroundStyle(muted)
                            }
                        } else {
                            Text(compact ? "已用 0" : "本周期暂无消耗")
                                .foregroundStyle(subtle)
                        }

                        Spacer(minLength: 4)

                        if let cap = capacity {
                            if cap.estimatedTotalCostUSD > 0 {
                                Text("\(compact ? "总额" : "预计总额") ≈\(pricing.formatCost(usd: cap.estimatedTotalCostUSD, compact: true))")
                                    .foregroundStyle(costColor)
                                    .fontWeight(.medium)
                            } else if let totTok = cap.estimatedTotalTokens, totTok > 0 {
                                Text("\(compact ? "总额" : "预计总额") ≈\(TokenFormatter.compact(totTok))")
                                    .foregroundStyle(costColor)
                                    .fontWeight(.medium)
                            }
                        } else if !compact {
                            Text("待校准总额")
                                .foregroundStyle(subtle)
                        }
                    }
                    .font(.system(size: 9.5).monospacedDigit())
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        isSelected
                            ? (colorScheme == .dark ? Color.white.opacity(0.075) : accentColor.opacity(0.075))
                            : (isHovered
                                ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045)
                                : NativePalette.innerTileFill(for: colorScheme))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? accentColor.opacity(colorScheme == .dark ? 0.65 : 0.55)
                            : NativePalette.innerTileBorder(for: colorScheme),
                        lineWidth: isSelected ? 1.1 : 0.65
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tooltipText)
    }
}

// MARK: - Unified Full-Width CPA Forecast Panel (Clean Wide Chart + 2x2 Metrics)

struct CPAUnifiedForecastCard: View {
    let source: AgentSource
    let snapshot: AccountQuotaSnapshot
    let window: QuotaWindow
    let forecast: QuotaWindowForecast
    let pricing: PricingCatalog
    let colorScheme: ColorScheme
    let costColor: Color
    let now: Date

    private var muted: Color { NativePalette.mutedCaption(for: colorScheme) }
    private var subtle: Color { NativePalette.subtleCaption(for: colorScheme) }

    @State private var hoverFraction: Double? = nil

    private struct HoverSample {
        let timestamp: Date
        let remainingPercent: Double
        let isProjected: Bool
    }

    private func timeDomain(allPoints: [QuotaProjectionPoint]) -> (start: TimeInterval, end: TimeInterval) {
        var times = allPoints.map(\.timestamp.timeIntervalSince1970)
        times.append(now.timeIntervalSince1970)
        if let dep = forecast.estimatedDepletionDate { times.append(dep.timeIntervalSince1970) }
        if let reset = forecast.resetsAt { times.append(reset.timeIntervalSince1970) }
        let minT = times.min() ?? now.timeIntervalSince1970
        let maxT = max(minT + 60, times.max() ?? (minT + 3600))
        return (minT, maxT)
    }

    private func interpolateSample(at targetT: TimeInterval, sortedPoints: [QuotaProjectionPoint]) -> HoverSample? {
        guard !sortedPoints.isEmpty else { return nil }
        if targetT <= sortedPoints[0].timestamp.timeIntervalSince1970 {
            let p = sortedPoints[0]
            return HoverSample(timestamp: Date(timeIntervalSince1970: targetT), remainingPercent: p.remainingPercent, isProjected: p.isProjected)
        }
        if let last = sortedPoints.last, targetT >= last.timestamp.timeIntervalSince1970 {
            return HoverSample(timestamp: Date(timeIntervalSince1970: targetT), remainingPercent: last.remainingPercent, isProjected: last.isProjected)
        }
        for i in 0..<(sortedPoints.count - 1) {
            let a = sortedPoints[i]
            let b = sortedPoints[i + 1]
            let ta = a.timestamp.timeIntervalSince1970
            let tb = b.timestamp.timeIntervalSince1970
            if targetT >= ta && targetT <= tb {
                let span = max(0.001, tb - ta)
                let t = (targetT - ta) / span
                let pct = a.remainingPercent + (b.remainingPercent - a.remainingPercent) * t
                return HoverSample(
                    timestamp: Date(timeIntervalSince1970: targetT),
                    remainingPercent: min(100, max(0, pct)),
                    isProjected: targetT > now.timeIntervalSince1970 || b.isProjected
                )
            }
        }
        return nil
    }

    var body: some View {
        let observedTint = NativePalette.accent(for: colorScheme)
        let projTint = NativePalette.paceColor(for: forecast.paceStatus, scheme: colorScheme)
        let sortedAll = forecast.trajectoryPoints.sorted { $0.timestamp < $1.timestamp }
        let observed = sortedAll.filter { !$0.isProjected }
        let projected = sortedAll.filter { $0.isProjected }
        let remaining = window.effectiveRemainingPercent(at: now)
        let domain = timeDomain(allPoints: sortedAll)
        let hoveredSample: HoverSample? = hoverFraction.flatMap { frac in
            let targetT = domain.start + (domain.end - domain.start) * min(1, max(0, frac))
            return interpolateSample(at: targetT, sortedPoints: sortedAll)
        }

        ContentSurfaceCard(cornerRadius: 16, padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 18) {
                    // Left (~58%): Single-pass interactive GPU Canvas trajectory & dashed projection curve
                    VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        AgentLogoView(source: source, size: 15)
                        Text("\(source.displayName) · \(window.label)")
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)

                        if let sample = hoveredSample {
                            let badgeColor = sample.isProjected ? projTint : observedTint
                            Text("\(DateFormatting.compactForecastTime(sample.timestamp, now: now)) · \(sample.isProjected ? "预测" : "已观测") \(Int(sample.remainingPercent.rounded()))%")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(badgeColor)
                                .lineLimit(1)
                        } else if let ratio = forecast.paceRatio, ratio > 0.05 {
                            Text(String(format: "%.1f× 速率 · %@", ratio, forecast.confidence.label))
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(forecast.paceStatus >= .elevated ? projTint : muted)
                        } else {
                            Text(forecast.confidence.label)
                                .font(.caption2)
                                .foregroundStyle(muted)
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 10) {
                            HStack(spacing: 4) {
                                Capsule()
                                    .fill(observedTint)
                                    .frame(width: 12, height: 2)
                                Text("已观测")
                            }
                            HStack(spacing: 4) {
                                Rectangle()
                                    .stroke(projTint.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                                    .frame(width: 12, height: 2)
                                Text("预测轨迹")
                            }
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(muted)
                    }

                    HStack(alignment: .center, spacing: 6) {
                        VStack(alignment: .trailing) {
                            Text("100%")
                            Spacer()
                            Text("50%")
                            Spacer()
                            Text("0%")
                        }
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(muted)
                        .frame(width: 30, height: 96, alignment: .trailing)

                        GeometryReader { geo in
                            let w = max(1, geo.size.width)
                            let h = max(1, geo.size.height)
                            let padY: CGFloat = 6
                            let plotH = max(1, h - padY * 2)
                            let span = max(1.0, domain.end - domain.start)

                            let xFor: (TimeInterval) -> CGFloat = { t in
                                CGFloat(min(1, max(0, (t - domain.start) / span))) * w
                            }
                            let yFor: (Double) -> CGFloat = { pct in
                                let clamped = min(100, max(0, pct))
                                return padY + plotH * CGFloat(1.0 - clamped / 100.0)
                            }

                            ZStack(alignment: .topLeading) {
                                Canvas { ctx, size in
                                    let gridColor = Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.08)
                                    for pct in [0.0, 50.0, 100.0] {
                                        let y = yFor(pct)
                                        var line = Path()
                                        line.move(to: CGPoint(x: 0, y: y))
                                        line.addLine(to: CGPoint(x: size.width, y: y))
                                        ctx.stroke(line, with: .color(gridColor), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                                    }

                                    // Observed area + solid line
                                    if observed.count >= 2 {
                                        var linePath = Path()
                                        var areaPath = Path()
                                        let firstPt = CGPoint(x: xFor(observed[0].timestamp.timeIntervalSince1970), y: yFor(observed[0].remainingPercent))
                                        linePath.move(to: firstPt)
                                        areaPath.move(to: CGPoint(x: firstPt.x, y: yFor(0)))
                                        areaPath.addLine(to: firstPt)

                                        for pt in observed.dropFirst() {
                                            let cg = CGPoint(x: xFor(pt.timestamp.timeIntervalSince1970), y: yFor(pt.remainingPercent))
                                            linePath.addLine(to: cg)
                                            areaPath.addLine(to: cg)
                                        }
                                        if let lastObs = observed.last {
                                            areaPath.addLine(to: CGPoint(x: xFor(lastObs.timestamp.timeIntervalSince1970), y: yFor(0)))
                                            areaPath.closeSubpath()
                                        }
                                        let grad = Gradient(colors: [
                                            observedTint.opacity(colorScheme == .dark ? 0.22 : 0.17),
                                            observedTint.opacity(0.01)
                                        ])
                                        ctx.fill(
                                            areaPath,
                                            with: .linearGradient(grad, startPoint: CGPoint(x: 0, y: padY), endPoint: CGPoint(x: 0, y: yFor(0)))
                                        )
                                        ctx.stroke(
                                            linePath,
                                            with: .color(observedTint),
                                            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                                        )
                                    }

                                    // Projected dashed trajectory
                                    if projected.count >= 2 {
                                        var projPath = Path()
                                        let p0 = CGPoint(x: xFor(projected[0].timestamp.timeIntervalSince1970), y: yFor(projected[0].remainingPercent))
                                        projPath.move(to: p0)
                                        for pt in projected.dropFirst() {
                                            projPath.addLine(to: CGPoint(x: xFor(pt.timestamp.timeIntervalSince1970), y: yFor(pt.remainingPercent)))
                                        }
                                        ctx.stroke(
                                            projPath,
                                            with: .color(projTint.opacity(0.90)),
                                            style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round, dash: [5, 3.5])
                                        )
                                    }

                                    // Depletion marker
                                    if let dep = forecast.estimatedDepletionDate {
                                        let dx = xFor(dep.timeIntervalSince1970)
                                        var rule = Path()
                                        rule.move(to: CGPoint(x: dx, y: padY))
                                        rule.addLine(to: CGPoint(x: dx, y: yFor(0)))
                                        ctx.stroke(rule, with: .color(projTint.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                                        let dotRect = CGRect(x: dx - 3.2, y: yFor(0) - 3.2, width: 6.4, height: 6.4)
                                        ctx.fill(Path(ellipseIn: dotRect), with: .color(projTint))
                                    }

                                    // Reset marker
                                    if let reset = forecast.resetsAt {
                                        let rx = xFor(reset.timeIntervalSince1970)
                                        var rule = Path()
                                        rule.move(to: CGPoint(x: rx, y: padY))
                                        rule.addLine(to: CGPoint(x: rx, y: yFor(0)))
                                        ctx.stroke(
                                            rule,
                                            with: .color(NativePalette.quotaColor(for: .normal, scheme: colorScheme).opacity(0.48)),
                                            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                                        )
                                    }

                                    // Current moment glowing dot
                                    let nowPt = CGPoint(x: xFor(now.timeIntervalSince1970), y: yFor(remaining))
                                    ctx.fill(
                                        Path(ellipseIn: CGRect(x: nowPt.x - 6, y: nowPt.y - 6, width: 12, height: 12)),
                                        with: .color(observedTint.opacity(0.22))
                                    )
                                    ctx.fill(
                                        Path(ellipseIn: CGRect(x: nowPt.x - 3.3, y: nowPt.y - 3.3, width: 6.6, height: 6.6)),
                                        with: .color(observedTint)
                                    )

                                    // Hover scrub crosshair + highlighted point
                                    if let sample = hoveredSample {
                                        let hx = xFor(sample.timestamp.timeIntervalSince1970)
                                        let hy = yFor(sample.remainingPercent)
                                        let hColor = sample.isProjected ? projTint : observedTint
                                        var guide = Path()
                                        guide.move(to: CGPoint(x: hx, y: padY))
                                        guide.addLine(to: CGPoint(x: hx, y: yFor(0)))
                                        ctx.stroke(guide, with: .color(hColor.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5]))

                                        ctx.fill(
                                            Path(ellipseIn: CGRect(x: hx - 4.2, y: hy - 4.2, width: 8.4, height: 8.4)),
                                            with: .color(hColor)
                                        )
                                        ctx.stroke(
                                            Path(ellipseIn: CGRect(x: hx - 4.2, y: hy - 4.2, width: 8.4, height: 8.4)),
                                            with: .color(colorScheme == .dark ? Color.black.opacity(0.6) : Color.white),
                                            lineWidth: 1.4
                                        )
                                    }
                                }
                                .contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let loc):
                                        let frac = min(1, max(0, Double(loc.x / max(1, w))))
                                        hoverFraction = frac
                                    case .ended:
                                        hoverFraction = nil
                                    }
                                }
                            }
                        }
                        .frame(height: 108)
                    }

                    // Crisp timeline legend underneath
                    HStack(spacing: 10) {
                        if let start = forecast.windowStart {
                            Text("周期起点 \(DateFormatting.compactForecastTime(start, now: now))")
                                .foregroundStyle(muted)
                        }
                        Spacer()
                        Text("当前 \(Int(remaining.rounded()))%")
                            .foregroundStyle(.primary)
                            .fontWeight(.medium)
                        if let dep = forecast.estimatedDepletionDate {
                            Text("·")
                                .foregroundStyle(subtle)
                            Text("按现速约 \(DateFormatting.compactForecastTime(dep, now: now)) 用完")
                                .fontWeight(.semibold)
                                .foregroundStyle(projTint)
                        } else if let proj = forecast.projectedRemainingAtReset {
                            Text("·")
                                .foregroundStyle(subtle)
                            Text("重置前预计剩 \(Int(proj.rounded()))%")
                                .foregroundStyle(NativePalette.quotaColor(for: .normal, scheme: colorScheme))
                        }
                        if let reset = forecast.resetsAt {
                            Text("·")
                                .foregroundStyle(subtle)
                            Text("重置 \(DateFormatting.compactForecastTime(reset, now: now))")
                                .foregroundStyle(NativePalette.quotaColor(for: .normal, scheme: colorScheme))
                        }
                    }
                    .font(.system(size: 10.5).monospacedDigit())
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity)

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 4)

                // Right (~42%): 2x2 Cycle Usage, Predicted Total Quota, Remaining Runway & Pace Grid
                VStack(spacing: 8) {
                    let usage = forecast.cycleUsage
                    let cap = forecast.capacityEstimate

                    HStack(spacing: 8) {
                        // Cell 1: Exact Usage in This Cycle
                        let usedCostText: String = {
                            guard let u = usage, !u.isEmpty else { return "0" }
                            if u.costUSD >= 0.005 {
                                return pricing.formatCost(usd: u.costUSD, compact: true)
                            }
                            return TokenFormatter.compact(u.totalTokens)
                        }()
                        let usedCaption: String = {
                            guard let u = usage, !u.isEmpty else { return "本周期尚无本地调用" }
                            if u.costUSD >= 0.005 {
                                return "\(TokenFormatter.compact(u.totalTokens)) · \(u.turnCount) 轮"
                            }
                            return "\(u.turnCount) 轮调用"
                        }()
                        let usedTooltip: String = {
                            guard let u = usage, !u.isEmpty else { return "仅统计当前额度周期内匹配该模型池的本地调用记录" }
                            let startStr = DateFormatting.compactForecastTime(u.cycleStart, now: now)
                            let endStr = DateFormatting.compactForecastTime(u.cycleEnd, now: now)
                            return "周期 \(startStr) → \(endStr)\n总计 \(TokenFormatter.compact(u.totalTokens)) Tokens（输入 \(TokenFormatter.compact(u.inputTokens)) · 输出 \(TokenFormatter.compact(u.outputTokens)) · 缓存读取 \(TokenFormatter.compact(u.cacheReadTokens))）\nAPI 等效费用 \(pricing.formatCost(usd: u.costUSD)) · \(u.turnCount) 轮"
                        }()
                        forecastMetricCell(
                            label: "本周期已用",
                            value: usedCostText,
                            valueColor: (usage?.isEmpty == false) ? .primary : muted,
                            caption: usedCaption
                        )
                        .help(usedTooltip)

                        // Cell 2: Predicted Total Quota Capacity (100%)
                        let totalCapValue: String = {
                            guard let cap else { return "待校准" }
                            if cap.estimatedTotalCostUSD > 0 {
                                return "≈\(pricing.formatCost(usd: cap.estimatedTotalCostUSD, compact: true))"
                            }
                            if let totTok = cap.estimatedTotalTokens, totTok > 0 {
                                return "≈\(TokenFormatter.compact(totTok))"
                            }
                            return "待校准"
                        }()
                        let totalCapCaption: String = {
                            guard let cap else { return "消耗 ≥4% 后自动推算" }
                            if let totTok = cap.estimatedTotalTokens, totTok > 0, cap.estimatedTotalCostUSD > 0 {
                                return "≈\(TokenFormatter.compact(totTok)) · \(cap.source.label)"
                            }
                            if cap.costPerPercentUSD > 0 {
                                return "1% ≈ \(pricing.formatCost(usd: cap.costPerPercentUSD, compact: true)) · \(cap.source.label)"
                            }
                            return cap.source.label
                        }()
                        let totalCapTooltip: String = {
                            guard let cap else { return "需在本周期内消耗达到 4% 或积累历史周期数据后，按 API 等效费用与 Token 双口径推算 100% 总容量" }
                            var lines: [String] = []
                            if cap.estimatedTotalCostUSD > 0 {
                                lines.append("预测满额总容量：≈\(pricing.formatCost(usd: cap.estimatedTotalCostUSD))（估算区间 \(pricing.formatCost(usd: cap.totalCostLowUSD, compact: true)) – \(pricing.formatCost(usd: cap.totalCostHighUSD, compact: true))）")
                                lines.append("每 1% 官方额度 ≈ \(pricing.formatCost(usd: cap.costPerPercentUSD))")
                            }
                            if let totTok = cap.estimatedTotalTokens, let perPct = cap.tokensPerPercent {
                                lines.append("Token 总容量：≈\(TokenFormatter.compact(totTok))（每 1% ≈ \(TokenFormatter.compact(perPct))）")
                            }
                            if let totTurns = cap.estimatedTotalTurns {
                                lines.append("按当前平均单轮消耗，满额约可调用 \(totTurns) 轮")
                            }
                            lines.append("校准方式：\(cap.source.label)（置信度：\(cap.confidence.label)\(cap.historicalCycleCount > 0 ? " · 已参考 \(cap.historicalCycleCount) 个历史周期" : "")）")
                            if cap.hasCrossDeviceOffset {
                                lines.append("已检测到跨设备或中途开始统计，自动改用增量斜率校准以避免偏低估算")
                            }
                            return lines.joined(separator: "\n")
                        }()
                        forecastMetricCell(
                            label: "预计周期总额度",
                            value: totalCapValue,
                            valueColor: cap != nil ? costColor : muted,
                            caption: totalCapCaption
                        )
                        .help(totalCapTooltip)
                    }

                    HStack(spacing: 8) {
                        // Cell 3: Predicted Remaining Usable Allowance (Cost + Tokens + Turns)
                        let remCapValue: String = {
                            if forecast.paceStatus == .exhausted { return "0" }
                            guard let cap else {
                                if let estTok = forecast.estimatedRemainingTokens, estTok > 0 {
                                    return "≈\(TokenFormatter.compact(estTok))"
                                }
                                return "—"
                            }
                            if cap.estimatedRemainingCostUSD > 0 {
                                return "≈\(pricing.formatCost(usd: cap.estimatedRemainingCostUSD, compact: true))"
                            }
                            if let remTok = cap.estimatedRemainingTokens, remTok > 0 {
                                return "≈\(TokenFormatter.compact(remTok))"
                            }
                            return "—"
                        }()
                        let remCapCaption: String = {
                            if forecast.paceStatus == .exhausted { return "等待窗口恢复" }
                            guard let cap else { return "校准后显示剩余容量" }
                            var bits: [String] = []
                            if let remTok = cap.estimatedRemainingTokens, remTok > 0, cap.estimatedRemainingCostUSD > 0 {
                                bits.append("≈\(TokenFormatter.compact(remTok))")
                            }
                            if let remTurns = cap.estimatedRemainingTurns, remTurns > 0 {
                                bits.append("约 \(remTurns) 轮")
                            }
                            if bits.isEmpty, let safe = forecast.safeBudgetDisplayText {
                                return safe
                            }
                            return bits.isEmpty ? "剩余 \(Int(remaining.rounded()))% 折算" : bits.joined(separator: " · ")
                        }()
                        forecastMetricCell(
                            label: "预计剩余可用",
                            value: remCapValue,
                            valueColor: forecast.paceStatus == .exhausted ? projTint : .primary,
                            caption: remCapCaption
                        )

                        // Cell 4: Pace / Depletion ETA / Safe Budget
                        if let dep = forecast.estimatedDepletionDate {
                            let eta = TokenFormatter.shortDuration(seconds: max(60, dep.timeIntervalSince(now)))
                            let sub = [forecast.burnRateDisplayText, forecast.safeBudgetDisplayText]
                                .compactMap { $0 }
                                .joined(separator: " · ")
                            forecastMetricCell(
                                label: forecast.paceStatus >= .atRisk ? "预计耗尽时间" : "按现速可持续",
                                value: "\(eta) 后",
                                valueColor: projTint,
                                caption: sub.isEmpty ? "\(DateFormatting.compactForecastTime(dep, now: now)) · 早于重置" : sub
                            )
                        } else {
                            let safeShort: String? = {
                                if let perDay = forecast.safeBudgetPerDay {
                                    let num = perDay >= 10 ? String(format: "%.0f%%", perDay) : String(format: "%.1f%%", perDay)
                                    return "安全 \(num)/天"
                                }
                                if let perHr = forecast.safeBudgetPerHour {
                                    let num = perHr >= 10 ? String(format: "%.0f%%", perHr) : String(format: "%.1f%%", perHr)
                                    return "安全 \(num)/时"
                                }
                                return nil
                            }()
                            let projStr = forecast.projectedRemainingAtReset.map { "预计剩 \(Int($0.rounded()))%" }
                            let capText = [projStr, safeShort].compactMap { $0 }.joined(separator: " · ")
                            forecastMetricCell(
                                label: "消耗速率与结余",
                                value: forecast.burnRateDisplayText ?? "待测算",
                                valueColor: forecast.paceStatus >= .elevated ? projTint : .primary,
                                caption: capText.isEmpty ? "满额或刚启动" : capText
                            )
                        }
                    }
                }
                .frame(width: 356)
                }
                .fixedSize(horizontal: false, vertical: true)

                // Bottom Ledger Strip: Current Cycle + Archived / Reconstructed Historical Cycles + Top Models
                if forecast.cycleUsage != nil || !forecast.historicalCycles.isEmpty {
                    Divider().opacity(0.32)
                    cycleLedgerSection(remaining: remaining)
                }
            }
        }
    }

    @ViewBuilder
    private func cycleLedgerSection(remaining: Double) -> some View {
        let currentUsage = forecast.cycleUsage
        let currentUsedPct = window.effectiveUsedPercent(at: now)
        let cap = forecast.capacityEstimate
        let historySlice = Array(forecast.historicalCycles.prefix(4))

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("周期用量账本")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                if let u = currentUsage, !u.topModels.isEmpty {
                    Text("·")
                        .foregroundStyle(subtle)
                    let totalM = max(0.0001, u.costUSD > 0 ? u.costUSD : Double(max(1, u.totalTokens)))
                    HStack(spacing: 8) {
                        ForEach(u.topModels.prefix(3)) { m in
                            let share = (u.costUSD > 0 ? m.costUSD : Double(m.tokens)) / totalM
                            let pct = Int((share * 100).rounded())
                            Text("\(shortModelName(m.model)) \(pct)%")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(muted)
                        }
                    }
                    .lineLimit(1)
                }

                Spacer()

                Text("官方占比 · 实测消耗 · 推算 100% 满额")
                    .font(.system(size: 10))
                    .foregroundStyle(subtle)
            }

            VStack(spacing: 5) {
                // Row 0: Current Active Cycle
                if let u = currentUsage {
                    cycleLedgerRow(
                        rangeText: formatCycleRange(start: u.cycleStart, end: u.cycleEnd),
                        badgeText: "当前",
                        badgeTint: NativePalette.accent(for: colorScheme),
                        usedPctText: "\(Int(currentUsedPct.rounded()))%",
                        costText: u.costUSD >= 0.005 ? pricing.formatCost(usd: u.costUSD, compact: true) : "—",
                        tokensText: TokenFormatter.compact(u.totalTokens),
                        turnsText: "\(u.turnCount) 轮",
                        inferredCostText: cap.flatMap { $0.estimatedTotalCostUSD > 0 ? "≈\(pricing.formatCost(usd: $0.estimatedTotalCostUSD, compact: true))" : nil },
                        inferredTokensText: cap?.estimatedTotalTokens.map { "≈\(TokenFormatter.compact($0))" },
                        emptyInferenceText: "消耗 ≥4% 后推算",
                        isCurrent: true
                    )
                }

                // Historical Cycles (Archived + Reconstructed)
                ForEach(historySlice) { rec in
                    cycleLedgerRow(
                        rangeText: formatCycleRange(start: rec.cycleStart, end: rec.resetsAt),
                        badgeText: rec.isLocalOnly ? "仅本地" : "已结束",
                        badgeTint: muted,
                        usedPctText: rec.isLocalOnly ? "—" : "\(Int(rec.peakUsedPercent.rounded()))%",
                        costText: rec.costUSD >= 0.005 ? pricing.formatCost(usd: rec.costUSD, compact: true) : "—",
                        tokensText: TokenFormatter.compact(rec.totalTokens),
                        turnsText: "\(rec.turnCount) 轮",
                        inferredCostText: rec.inferredTotalCostUSD.map { "≈\(pricing.formatCost(usd: $0, compact: true))" },
                        inferredTokensText: rec.inferredTotalTokens.map { "≈\(TokenFormatter.compact($0))" },
                        emptyInferenceText: rec.isLocalOnly ? "未记录官方占比" : "用量不足推算",
                        isCurrent: false
                    )
                }
            }
        }
    }

    private func cycleLedgerRow(
        rangeText: String,
        badgeText: String,
        badgeTint: Color,
        usedPctText: String,
        costText: String,
        tokensText: String,
        turnsText: String,
        inferredCostText: String?,
        inferredTokensText: String?,
        emptyInferenceText: String,
        isCurrent: Bool
    ) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(rangeText)
                    .font(.system(size: 11, weight: isCurrent ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(isCurrent ? .primary : muted)
                Text(badgeText)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(badgeTint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(badgeTint.opacity(colorScheme == .dark ? 0.16 : 0.11), in: Capsule())
            }
            .frame(minWidth: 165, alignment: .leading)

            Text("已耗 \(usedPctText)")
                .font(.system(size: 11, weight: isCurrent ? .medium : .regular).monospacedDigit())
                .foregroundStyle(isCurrent ? .primary : muted)
                .frame(width: 68, alignment: .leading)

            HStack(spacing: 6) {
                Text(costText)
                    .fontWeight(isCurrent ? .semibold : .medium)
                    .foregroundStyle(isCurrent ? .primary : muted)
                Text("·")
                    .foregroundStyle(subtle)
                Text(tokensText)
                    .foregroundStyle(muted)
                Text("·")
                    .foregroundStyle(subtle)
                Text(turnsText)
                    .foregroundStyle(subtle)
            }
            .font(.system(size: 11).monospacedDigit())

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                if let infCost = inferredCostText {
                    Text("满额 \(infCost)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isCurrent ? costColor : costColor.opacity(0.85))
                    if let infTok = inferredTokensText {
                        Text("(\(infTok))")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(subtle)
                    }
                } else if let infTok = inferredTokensText {
                    Text("满额 \(infTok)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isCurrent ? costColor : costColor.opacity(0.85))
                } else {
                    Text(emptyInferenceText)
                        .font(.system(size: 10))
                        .foregroundStyle(subtle)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            isCurrent ? NativePalette.innerTileFill(for: colorScheme) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isCurrent ? NativePalette.innerTileBorder(for: colorScheme) : Color.clear, lineWidth: 0.6)
        )
    }

    private func formatCycleRange(start: Date, end: Date) -> String {
        let span = end.timeIntervalSince(start)
        if span >= 86400 * 1.5 {
            return "\(DateFormatting.shortMonthDay(start)) – \(DateFormatting.shortMonthDay(end))"
        }
        return "\(DateFormatting.timeOnly(start)) – \(DateFormatting.timeOnly(end))"
    }

    private func shortModelName(_ raw: String) -> String {
        var name = raw
        if let slash = name.lastIndex(of: "/") {
            name = String(name[name.index(after: slash)...])
        }
        return name
    }

    private func forecastMetricCell(
        label: String,
        value: String,
        valueColor: Color,
        caption: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3.5) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(muted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 16.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            Text(caption)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(muted)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            NativePalette.innerTileFill(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(NativePalette.innerTileBorder(for: colorScheme), lineWidth: 0.65)
        )
    }
}
