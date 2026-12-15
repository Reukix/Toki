import RetokenCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var tokenDraft: String = ""
    @State private var tokenSavedHint: Bool = false
    @State private var showAdvancedQuotaSources: Bool = false
    @State private var existingDirectoryPaths: Set<String> = []

    private var watchedPathsSignature: String {
        appState.sourceConfigs.flatMap(\.effectivePaths).joined(separator: "|")
    }

    private var currencyRate: Double {
        appState.pricing.currency == .cny ? max(0.01, appState.pricing.usdToCnyRate) : 1.0
    }

    var body: some View {
        @Bindable var state = appState

        Form {
            Section {
                ForEach(appState.sourceConfigs) { config in
                    sourceSettingBlock(config)
                }
            } header: {
                Label("本地数据源（纯只读解析，零代理、不修改配置）", systemImage: "externaldrive.connected.to.line.below")
            }

            accountQuotaSection
            githubSection
            budgetSection

            Section {
                LabeledContent("显示货币") {
                    LiquidSegmentedControl(
                        items: CurrencyCode.allCases,
                        selection: $state.pricing.currency,
                        compact: true,
                        title: { "\($0.rawValue) \($0.symbol)" }
                    )
                }

                Toggle(isOn: $state.autoUpdateExchangeRate) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动同步实时汇率（USD → CNY）")
                        if let fx = appState.exchangeRateSnapshot {
                            Text("当前 1 USD = ¥\(String(format: "%.4f", appState.pricing.usdToCnyRate)) · \(fx.sourceName) · 更新于 \(DateFormatting.timeOnly(fx.fetchedAt))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("启动及每 6 小时自动拉取最新公开汇率，断网自动保留上次汇率。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                LabeledContent("当前 USD → CNY 汇率") {
                    HStack(spacing: 8) {
                        if appState.autoUpdateExchangeRate {
                            Text("1 USD = ¥\(String(format: "%.4f", appState.pricing.usdToCnyRate))")
                                .font(.callout.weight(.medium).monospacedDigit())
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
                            .textFieldStyle(.roundedBorder)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 84)
                        }

                        Button {
                            appState.autoUpdateExchangeRate = true
                            Task { await appState.refreshExchangeRate(force: true) }
                        } label: {
                            if appState.isSyncingExchangeRate {
                                ProgressView().controlSize(.mini)
                            } else {
                                Label("立即同步", systemImage: "arrow.clockwise")
                            }
                        }
                        .glassButton()
                        .controlSize(.small)
                        .disabled(appState.isSyncingExchangeRate)
                    }
                }

                if let err = appState.exchangeRateError, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Label("汇率与费用货币", systemImage: "dollarsign.arrow.circlepath")
            }

            Section {
                LabeledContent("界面外观") {
                    LiquidSegmentedControl(
                        items: AppearancePreference.allCases,
                        selection: $state.appearance,
                        compact: true,
                        title: \.label,
                        symbol: \.symbolName
                    )
                }

                Picker("菜单栏显示样式", selection: $state.menuBarDisplayMode) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                LabeledContent("菜单栏实时预览") {
                    Image(nsImage: appState.menuBarImage)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .liquidGlassCapsule()
                }

                Picker("默认启动与续聊终端", selection: $state.preferredTerminalBundleId) {
                    ForEach(TerminalAppOption.installedOptions(including: appState.preferredTerminalBundleId)) { option in
                        Text(option.displayName).tag(option.rawValue)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("程序坞（Dock）图标") {
                        LiquidSegmentedControl(
                            items: DockVisibilityMode.allCases,
                            selection: $state.dockVisibilityMode,
                            compact: true,
                            title: \.label,
                            symbol: \.symbolName
                        )
                    }
                    Text(appState.dockVisibilityMode.descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle(isOn: Binding(
                    get: { appState.launchAtLogin },
                    set: { appState.setLaunchAtLogin($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("登录 macOS 时自动启动")
                        if let err = appState.launchAtLoginError {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            Text("开机后自动驻留顶部菜单栏，持续静默统计本地用量。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Label("外观与菜单栏", systemImage: "macwindow.on.rectangle")
            }

            Section {
                Picker("兜底定时刷新频率", selection: $state.autoRefreshIntervalSeconds) {
                    Text("每 15 秒").tag(15)
                    Text("每 30 秒").tag(30)
                    Text("每 60 秒").tag(60)
                    Text("仅实时监听与手动").tag(0)
                }

                LabeledContent("实时文件监听") {
                    HStack(spacing: 6) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("已启用 FSEvents（AI 对话后 ~6 秒自动增量同步）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                LabeledContent("索引缓存状态") {
                    HStack(spacing: 10) {
                        Text(appState.lastScanSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("立即刷新") {
                            Task { await appState.refresh() }
                        }
                        .glassButton()
                        .controlSize(.small)
                        .disabled(appState.isScanning)
                        Button("重建缓存") {
                            Task { await appState.rebuildIndexFromScratch() }
                        }
                        .glassButton()
                        .controlSize(.small)
                        .disabled(appState.isScanning)
                    }
                }

                Toggle(isOn: $state.useDemoData) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("演示数据模式")
                        Text("使用内置的多工具模拟会话预览仪表盘与回放体验，不影响本地缓存。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Label("增量同步与索引缓存", systemImage: "arrow.triangle.2.circlepath")
            }

            Section {
                HStack(spacing: 12) {
                    TokiGlyph(size: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Toki")
                                .font(.callout.weight(.semibold))
                            Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0")")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text("轻量原生 macOS AI 用量统计与会话回放工具 · 本地日志纯只读解析，GitHub Token 仅存本机私有目录（0600 权限）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)
            } header: {
                Label("关于 Toki", systemImage: "info.circle")
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            appState.refreshLaunchAtLoginStatus()
        }
        .task(id: watchedPathsSignature) {
            let paths = appState.sourceConfigs.flatMap(\.effectivePaths)
            let found = await Task.detached(priority: .utility) {
                let fm = FileManager.default
                return Set(paths.filter { fm.fileExists(atPath: $0) })
            }.value
            existingDirectoryPaths = found
        }
    }

    // MARK: - Account Quota Detection Section
    private var accountQuotaSection: some View {
        @Bindable var state = appState
        let quotas = appState.activeAccountQuotas
        let activeSources = AgentSource.allCases.filter { src in
            guard let snap = quotas[src] else { return false }
            return snap.dataSource.isAuthoritative && !snap.windows.isEmpty
        }
        let inactiveSources = activeSources.isEmpty ? [] : AgentSource.allCases.filter { !activeSources.contains($0) }
        let primarySources = activeSources.isEmpty ? AgentSource.allCases : activeSources

        return Section {
            Toggle(isOn: $state.enableOnlineQuotaSync) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("通过官方 CLI 组件自动检测账号剩余额度")
                    Text("优先复用 agy 本地有效凭证直连官方接口（~300ms），失效时自动回退 agy usage --json；Codex 走 codex app-server (JSON-RPC)，Claude 走 claude /usage 或 StatusLine。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $state.enableQuotaNotifications) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("账号额度预警、满额恢复与重置卡过期提醒")
                    Text("剩余额度低于 20%、窗口重置回满至 100% 或重置卡 24 小时内即将过期时发送去重系统通知。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(primarySources) { src in
                quotaProviderSettingsRow(src, snap: quotas[src], showBridgeButton: activeSources.isEmpty)
            }

            let totalSamples = appState.activeAccountQuotas.values.reduce(0) { $0 + $1.historySamples.count }
            if !inactiveSources.isEmpty || activeSources.contains(.antigravity) || totalSamples > 0 {
                DisclosureGroup(inactiveSources.isEmpty ? "高级配置" : "未接入工具与高级配置", isExpanded: $showAdvancedQuotaSources) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(inactiveSources) { src in
                            quotaProviderSettingsRow(src, snap: quotas[src], showBridgeButton: true)
                        }

                        if activeSources.contains(.antigravity) {
                            let agSnap = quotas[.antigravity]
                            let agInstalled = agSnap?.statusLineBridgeInstalled ?? false
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Antigravity StatusLine 辅助桥接")
                                        .font(.caption.weight(.medium))
                                    Text("已通过官方 agy CLI 直出精确额度，通常无需开启 StatusLine。")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if agInstalled {
                                    Button("移除 StatusLine", role: .destructive) {
                                        Task { await appState.uninstallStatusLineBridge(for: .antigravity) }
                                    }
                                    .glassButton()
                                    .controlSize(.small)
                                } else {
                                    Button("接入 StatusLine") {
                                        Task { await appState.installStatusLineBridge(for: .antigravity) }
                                    }
                                    .glassButton()
                                    .controlSize(.small)
                                }
                            }
                            .padding(.top, 2)
                        }

                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("消耗预测本地采样历史")
                                    .font(.caption.weight(.medium))
                                Text("已记录 \(totalSamples) 条官方额度采样点（保留最近 14 天，用于计算消耗速率与耗尽预测曲线）")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("清空采样历史") {
                                Task { await appState.clearQuotaHistory() }
                            }
                            .glassButton()
                            .controlSize(.small)
                            .disabled(totalSamples == 0 || appState.isSyncingQuotas)
                        }
                        .padding(.top, 2)
                    }
                    .padding(.top, 6)
                }
            }

            if let err = appState.quotaActionError, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let notice = appState.quotaActionNotice, !notice.isEmpty {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        } header: {
            Label("账号剩余额度检测（官方组件）", systemImage: "gauge.with.dots.needle.33percent")
        }
    }

    private func quotaProviderSettingsRow(
        _ src: AgentSource,
        snap: AccountQuotaSnapshot?,
        showBridgeButton: Bool
    ) -> some View {
        let installed = snap?.statusLineBridgeInstalled ?? false
        let resetCards = snap?.credits?.effectiveResetCount() ?? 0
        return HStack(spacing: 10) {
            AgentLogoView(source: src, size: 18)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(src.displayName)
                        .font(.callout.weight(.medium))
                    if let tier = snap?.planTier {
                        Text(tier)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(src.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(src.accentColor.opacity(0.13), in: Capsule())
                    }
                    if let snap {
                        Text(snap.badgeText)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(snap.dataSource.isAuthoritative ? Color.green : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background((snap.dataSource.isAuthoritative ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
                    }
                    if resetCards > 0 {
                        Text("重置卡 \(resetCards) 张")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }

                if let cliPath = snap?.detectedCLIPath {
                    HStack(spacing: 5) {
                        Circle().fill(Color.green).frame(width: 5.5, height: 5.5)
                        Text(cliPath)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let acct = snap?.accountLabel, !acct.isEmpty {
                            Text("· \(acct)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                } else if let msg = snap?.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    let expectedBin = src == .antigravity ? "agy" : (src == .codex ? "codex" : "claude")
                    Text("待检测官方 \(expectedBin) CLI")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if showBridgeButton && (src == .claudeCode || src == .antigravity) && (snap?.detectedCLIPath != nil || installed) {
                if installed {
                    Button("移除 StatusLine", role: .destructive) {
                        Task { await appState.uninstallStatusLineBridge(for: src) }
                    }
                    .glassButton()
                    .controlSize(.small)
                } else {
                    Button("接入 StatusLine") {
                        Task { await appState.installStatusLineBridge(for: src) }
                    }
                    .glassButton()
                    .controlSize(.small)
                    .help("在官方 settings.json 接入只读 StatusLine 脚本以本地采集实时额度，并自动串联保留原有配置")
                }
            } else if src == .antigravity && snap?.detectedCLIPath == nil {
                Button("复制 agy 安装命令") {
                    SystemActions.copyToPasteboard("curl -fsSL https://antigravity.google/cli/install.sh | bash")
                }
                .glassButton()
                .controlSize(.small)
                .help("curl -fsSL https://antigravity.google/cli/install.sh | bash")
            }

            Button {
                Task { await appState.refreshAccountQuotas(force: true, targetSource: src) }
            } label: {
                if appState.isSyncingQuota(for: src) {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("检测")
                }
            }
            .glassButton()
            .controlSize(.small)
            .disabled(appState.isSyncingQuota(for: src))
        }
        .padding(.vertical, 2)
    }

    // MARK: - GitHub Integration Section
    private var githubSection: some View {
        @Bindable var state = appState
        return Section {
            HStack(spacing: 10) {
                Circle()
                    .fill(appState.githubActivity != nil ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 2) {
                    if let gh = appState.githubActivity {
                        Text("已连接 @\(gh.username) · 近一年 \(TokenFormatter.exact(gh.totalContributions)) 次贡献")
                            .font(.callout.weight(.medium))
                        Text("\(gh.includesPrivate ? "GraphQL 模式（含私有仓库）" : "公开主页模式（仅公开贡献）") · 连续 \(gh.currentStreakDays) 天 · 更新于 \(DateFormatting.timeOnly(gh.fetchedAt))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("尚未连接 GitHub")
                            .font(.callout.weight(.medium))
                        Text("填写用户名即可拉取公开热力图；自动读取本机 gh / Git 凭证，或点下方「创建只读 Token」（存本机 0600 私有文件，免钥匙串弹窗）即可同步私有仓库与组织。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if appState.githubActivity != nil || appState.hasGitHubToken {
                    Button {
                        Task { await appState.refreshGitHub(force: true) }
                    } label: {
                        if appState.isSyncingGitHub {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text("同步")
                        }
                    }
                    .glassButton()
                    .controlSize(.small)
                    .disabled(appState.isSyncingGitHub)

                    Button("断开", role: .destructive) {
                        tokenDraft = ""
                        Task { await appState.disconnectGitHub() }
                    }
                    .glassButton()
                    .controlSize(.small)
                    .disabled(appState.isSyncingGitHub)
                }
            }

            HStack(spacing: 10) {
                TextField("GitHub 用户名（例如 yetone）", text: $state.githubUsername)
                    .textFieldStyle(.roundedBorder)
                Button("同步贡献") {
                    Task { await appState.refreshGitHub(force: true) }
                }
                .glassButton()
                .controlSize(.small)
                .disabled(appState.isSyncingGitHub || (appState.githubUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !appState.hasGitHubToken))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SecureField(
                        appState.hasGitHubToken ? "已保存在本机私有凭证（留空不修改，输入新值覆盖）" : "粘贴 GitHub PAT (read:user, repo, read:org)，仅存本机 0600 私有文件",
                        text: $tokenDraft
                    )
                    .textFieldStyle(.roundedBorder)

                    Button(tokenSavedHint ? "已保存" : "保存 Token") {
                        let toSave = tokenDraft
                        tokenDraft = ""
                        Task {
                            await appState.saveGitHubToken(toSave)
                            guard appState.githubError == nil else { return }
                            tokenSavedHint = true
                            try? await Task.sleep(for: .seconds(1.5))
                            tokenSavedHint = false
                        }
                    }
                    .glassButton()
                    .controlSize(.small)
                    .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.isSyncingGitHub)
                }

                HStack(spacing: 8) {
                    Button {
                        Task { _ = await appState.importTokenFromGHCLI() }
                    } label: {
                        Label("自动读取本机凭证", systemImage: "key.horizontal")
                    }
                    .glassButton(prominent: !appState.hasGitHubToken)
                    .controlSize(.small)
                    .disabled(appState.isSyncingGitHub)

                    Button {
                        SystemActions.openURL("https://github.com/settings/tokens/new?description=Toki&scopes=read:user,repo,read:org")
                    } label: {
                        Label("创建只读 Token", systemImage: "arrow.up.right.square")
                    }
                    .glassButton()
                    .controlSize(.small)
                    .help("在浏览器打开 GitHub 创建 Token（read:user 同步私有贡献，repo 查看私有仓库/PR/CI，read:org 同步所属组织与组织私有仓库）")

                    Spacer()

                    if appState.hasGitHubToken {
                        Label("本机 0600 私有存储", systemImage: "lock.shield.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 2)

            if let err = appState.githubError, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            LabeledContent("本地 Git 仓库扫描") {
                HStack(spacing: 10) {
                    Text(appState.localGitSummary.scannedRepoCount > 0
                         ? "已关联 \(appState.localGitSummary.scannedRepoCount) 个本地仓库"
                         : "自动识别会话目录中的 .git 仓库")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("重新扫描 Git") {
                        Task { await appState.refreshLocalGit(force: true) }
                    }
                    .glassButton()
                    .controlSize(.small)
                }
            }
        } header: {
            Label("GitHub 与本地 Git 联动", systemImage: "chevron.left.forwardslash.chevron.right")
        }
    }

    // MARK: - Budget & Alerts Section
    private var budgetSection: some View {
        @Bindable var state = appState
        let sym = appState.pricing.currency.symbol
        let rate = currencyRate

        return Section {
            Toggle(isOn: $state.budgetSettings.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用每日 / 每月费用预算监控")
                    Text("在「用量」页与菜单栏弹窗展示预算进度条，达到阈值时自动温和提醒。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if appState.budgetSettings.isEnabled {
                LabeledContent("每日预算上限（\(appState.pricing.currency.rawValue)，0 为不限）") {
                    HStack(spacing: 4) {
                        Text(sym).foregroundStyle(.secondary)
                        TextField(
                            "25",
                            value: Binding(
                                get: { (appState.budgetSettings.dailyLimitUSD * rate * 100).rounded() / 100 },
                                set: { appState.budgetSettings.dailyLimitUSD = max(0, $0 / rate) }
                            ),
                            format: .number.precision(.fractionLength(0...2))
                        )
                        .id("daily-\(appState.pricing.currency.rawValue)-\(rate)")
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 96)
                    }
                }

                LabeledContent("本月预算上限（\(appState.pricing.currency.rawValue)，0 为不限）") {
                    HStack(spacing: 4) {
                        Text(sym).foregroundStyle(.secondary)
                        TextField(
                            "300",
                            value: Binding(
                                get: { (appState.budgetSettings.monthlyLimitUSD * rate * 100).rounded() / 100 },
                                set: { appState.budgetSettings.monthlyLimitUSD = max(0, $0 / rate) }
                            ),
                            format: .number.precision(.fractionLength(0...2))
                        )
                        .id("monthly-\(appState.pricing.currency.rawValue)-\(rate)")
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 96)
                    }
                }

                LabeledContent("预警阈值（\(Int((appState.budgetSettings.warningThreshold * 100).rounded()))%）") {
                    Slider(value: $state.budgetSettings.warningThreshold, in: 0.50...0.95, step: 0.05)
                        .frame(width: 180)
                }

                Toggle("超额 / 达到预警时在菜单栏标记提示", isOn: $state.budgetSettings.highlightMenuBar)

                HStack {
                    Toggle("达到阈值或超额时发送 macOS 系统通知（每日/每月仅提醒一次）", isOn: $state.budgetSettings.notifyOnThreshold)
                    Spacer()
                    Button("测试通知") {
                        appState.sendTestBudgetNotification()
                    }
                    .glassButton()
                    .controlSize(.small)
                }
            }
        } header: {
            Label("费用预算与超额提醒", systemImage: "gauge.with.dots.needle.67percent")
        }
    }

    private func sourceSettingBlock(_ config: SourceConfiguration) -> some View {
        let status = appState.sourceStatuses.first { $0.source == config.source }
        let hasExisting = !(status?.existingPaths.isEmpty ?? true)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AgentLogoView(source: config.source, size: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(config.source.displayName)
                        .font(.callout.weight(.semibold))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(!config.isEnabled ? Color.secondary.opacity(0.4) : (hasExisting ? Color.green : Color.secondary))
                            .frame(width: 6, height: 6)
                        if !config.isEnabled {
                            Text("已停用")
                        } else if let status, hasExisting {
                            Text("已发现 \(status.discoveredFileCount) 个文件 · 已索引 \(status.indexedSessionCount) 个会话")
                        } else {
                            Text("默认目录下未检测到日志文件")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button("添加目录…") {
                    if let picked = SystemActions.pickDirectory(title: "选择 \(config.source.displayName) 日志目录") {
                        var updated = config
                        if updated.customPaths.isEmpty {
                            updated.customPaths = config.effectivePaths
                        }
                        if !updated.customPaths.contains(picked) {
                            updated.customPaths.append(picked)
                        }
                        appState.updateSourceConfig(updated)
                        Task { await appState.refresh() }
                    }
                }
                .glassButton()
                .controlSize(.small)

                if !config.customPaths.isEmpty {
                    Button("恢复默认") {
                        appState.resetSourcePaths(for: config.source)
                        Task { await appState.refresh() }
                    }
                    .glassButton()
                    .controlSize(.small)
                }

                Toggle("启用", isOn: Binding(
                    get: { config.isEnabled },
                    set: { enabled in
                        var updated = config
                        updated.isEnabled = enabled
                        appState.updateSourceConfig(updated)
                        Task { await appState.refresh() }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            VStack(spacing: 4) {
                ForEach(config.effectivePaths, id: \.self) { path in
                    let exists = existingDirectoryPaths.contains(path) || (status?.existingPaths.contains(path) ?? false)
                    HStack(spacing: 7) {
                        Image(systemName: exists ? "folder.fill" : "folder")
                            .font(.caption)
                            .foregroundStyle(exists ? config.source.accentColor : .secondary)
                        Text(path)
                            .font(.caption.monospaced())
                            .foregroundStyle(exists ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        if exists {
                            Button {
                                SystemActions.revealInFinder(path)
                            } label: {
                                Image(systemName: "arrow.up.forward.square")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("在 Finder 中查看")
                        }
                        if !config.customPaths.isEmpty {
                            let isLastPath = config.effectivePaths.count <= 1
                            Button {
                                guard !isLastPath else { return }
                                var updated = config
                                updated.customPaths.removeAll { ($0 as NSString).expandingTildeInPath == path }
                                appState.updateSourceConfig(updated)
                                Task { await appState.refresh() }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(isLastPath ? Color.secondary : Color.red)
                            }
                            .buttonStyle(.borderless)
                            .disabled(isLastPath)
                            .help(isLastPath ? "至少保留一个日志目录（如需重置默认目录请点击「恢复默认」）" : "移除此目录")
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
        .padding(.vertical, 4)
    }
}
