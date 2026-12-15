import RetokenCore
import SwiftUI

private enum PRListFilter: String, CaseIterable, Identifiable {
    case authored = "我创建的 PR"
    case reviewRequested = "待我评审"
    var id: String { rawValue }
}

private enum CommitSourceFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case remote = "GitHub"
    case local = "本地 Git"
    var id: String { rawValue }
}

private enum RepoListMode: String, CaseIterable, Identifiable {
    case remote = "GitHub"
    case local = "本地仓库"
    var id: String { rawValue }
}

private struct DualDayPoint: Identifiable {
    var id: Date { date }
    let date: Date
    let aiTokens: Int
    let aiCostUSD: Double
    let ghCount: Int
    let localCommits: Int
    let localAdditions: Int
    let localDeletions: Int
    let aiNorm: Double
    let ghNorm: Double
}

struct GitHubView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var prFilter: PRListFilter = .authored
    @State private var commitFilter: CommitSourceFilter = .all
    @State private var repoMode: RepoListMode = .remote
    @State private var selectedRepoOwner: String? = nil
    @State private var repoSearch: String = ""
    @State private var showAllRepos: Bool = false
    @State private var commitSearch: String = ""
    @State private var usernameDraft: String = ""
    @FocusState private var isRepoSearchFocused: Bool

    private var ghGreen: Color { NativePalette.githubHeatmapColor(level: 3, scheme: colorScheme) }
    private var accentColor: Color { NativePalette.accent(for: colorScheme) }
    private var costColor: Color { NativePalette.costGreen(for: colorScheme) }

    private var activeGH: GitHubActivitySnapshot? { appState.activeGitHubActivity }
    private var activeLocalGit: LocalGitSummary { appState.activeLocalGitSummary }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let gh = activeGH {
                    profileHeroCard(gh)
                    unifiedKPIStrip(gh)
                    GitHubDualTrendChartCard(
                        gh: gh,
                        last30DaysSnapshot: appState.last30DaysSnapshot,
                        localGit: activeLocalGit,
                        pricing: appState.pricing,
                        ghGreen: ghGreen,
                        accentColor: accentColor,
                        costColor: costColor,
                        colorScheme: colorScheme
                    )
                    GitHubHeatmapCard(
                        gh: gh,
                        cells: appState.last30DaysSnapshot.heatmapCells,
                        localGit: activeLocalGit,
                        pricing: appState.pricing,
                        ghGreen: ghGreen,
                        accentColor: accentColor,
                        colorScheme: colorScheme
                    )
                    pullRequestsCard(gh)
                    bottomSplitSection(gh)
                } else {
                    connectOnboardingCard
                    if !activeLocalGit.projectsByName.isEmpty || !activeLocalGit.recentCommits.isEmpty {
                        localOnlyWorkspaceSection
                    }
                }
            }
            .frame(maxWidth: 1080)
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .background {
            Button("") {
                guard appState.selectedTab == .github else { return }
                repoMode = .remote
                isRepoSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
        }
        .onChange(of: activeGH?.username) { _, _ in
            selectedRepoOwner = nil
            repoSearch = ""
            showAllRepos = false
        }
        .onAppear {
            if usernameDraft.isEmpty {
                usernameDraft = appState.githubUsername
            }
            if !appState.useDemoData {
                Task {
                    await appState.refreshLocalGit(force: false)
                    await appState.refreshGitHub(force: false)
                }
            }
        }
    }

    // MARK: - Onboarding Card (When Not Connected)
    private var connectOnboardingCard: some View {
        LiquidGlassCard(cornerRadius: 18, padding: 24, tint: ghGreen.opacity(0.08)) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(ghGreen.opacity(0.18))
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(ghGreen)
                    }
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("连接你的 GitHub 研发看板")
                            .font(.title3.weight(.semibold))
                        Text("同步 52 周贡献绿格子、近 30 天 AI ↔ GitHub 联动趋势、活跃仓库与语言占比、进行中 PR / 待评审与 CI 状态。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "person.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("输入 GitHub 用户名（免 Token 即可查看公开数据）", text: $usernameDraft)
                            .textFieldStyle(.plain)
                            .font(.callout)
                            .onSubmit { connectWithUsername() }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 350)
                    .liquidGlassCapsule()

                    Button {
                        connectWithUsername()
                    } label: {
                        Label(appState.isSyncingGitHub ? "同步中…" : "拉取公开数据", systemImage: "arrow.down.circle")
                    }
                    .glassButton(prominent: true)
                    .disabled(appState.isSyncingGitHub || usernameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        Task { _ = await appState.importTokenFromGHCLI() }
                    } label: {
                        Label("自动读取本机登录", systemImage: "key.horizontal")
                    }
                    .glassButton()
                    .disabled(appState.isSyncingGitHub)

                    Button {
                        appState.selectedTab = .settings
                    } label: {
                        Label("粘贴 Token", systemImage: "lock.shield")
                    }
                    .glassButton()
                }

                if let err = appState.githubError, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func connectWithUsername() {
        let trimmed = usernameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.githubUsername = trimmed
        Task { await appState.refreshGitHub(force: true) }
    }

    // MARK: - Profile Hero Bar
    private func profileHeroCard(_ gh: GitHubActivitySnapshot) -> some View {
        let totalStars = gh.recentRepos.reduce(0) { $0 + $1.stargazerCount }

        return LiquidGlassCard(cornerRadius: 16, padding: 16, tint: ghGreen.opacity(0.06)) {
            HStack(spacing: 14) {
                avatarView(urlString: gh.avatarURL, login: gh.username)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(gh.displayName?.isEmpty == false ? gh.displayName! : gh.username)
                            .font(.headline)
                        Text("@\(gh.username)")
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)

                        Label(
                            gh.includesPrivate ? (gh.scopeLimited ? "含私有贡献 · 仅公开仓库" : "含私有仓库") : "公开模式",
                            systemImage: gh.includesPrivate ? "lock.fill" : "globe"
                        )
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(gh.includesPrivate ? ghGreen : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .liquidGlassCapsule(tint: gh.includesPrivate ? ghGreen.opacity(0.14) : nil)

                        if gh.currentStreakDays > 0 {
                            Label("连续 \(gh.currentStreakDays) 天", systemImage: "flame.fill")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .liquidGlassCapsule(tint: .orange.opacity(0.15))
                        }

                        if appState.useDemoData {
                            Text("演示数据")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .liquidGlassCapsule(tint: .orange.opacity(0.18))
                        }
                    }

                    HStack(spacing: 12) {
                        if let bio = gh.bio, !bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(bio)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if gh.followersCount > 0 {
                            Label("\(TokenFormatter.exact(gh.followersCount)) 关注者", systemImage: "person.2")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        if totalStars > 0 {
                            Label("近期仓库 ★ \(TokenFormatter.exact(totalStars))", systemImage: "star")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        Text("同步于 \(DateFormatting.timeOnly(gh.fetchedAt))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    if !gh.organizations.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                Label("组织", systemImage: "building.2")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.tertiary)
                                ForEach(gh.organizations) { org in
                                    let isSelected = selectedRepoOwner?.caseInsensitiveCompare(org.login) == .orderedSame
                                    Button {
                                        withAnimation(.snappy(duration: 0.2)) {
                                            if isSelected {
                                                selectedRepoOwner = nil
                                            } else {
                                                selectedRepoOwner = org.login
                                                repoMode = .remote
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            orgMiniAvatar(urlString: org.avatarURL)
                                            Text(org.login)
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(isSelected ? ghGreen : .primary)
                                        }
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(
                                            isSelected ? ghGreen.opacity(0.16) : Color.primary.opacity(0.05),
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(
                                                    isSelected ? ghGreen.opacity(0.45) : Color.primary.opacity(0.08),
                                                    lineWidth: 0.75
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("筛选 \(org.login) 的仓库") {
                                            selectedRepoOwner = org.login
                                            repoMode = .remote
                                        }
                                        Button("在浏览器打开组织主页") {
                                            SystemActions.openURL(org.url)
                                        }
                                    }
                                    .help("点击筛选 \(org.login) 的仓库 · 右键打开组织主页")
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer()

                LiquidGlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        if !appState.useDemoData {
                            Button {
                                Task {
                                    await appState.refreshGitHub(force: true)
                                    await appState.refreshLocalGit(force: true)
                                }
                            } label: {
                                if appState.isSyncingGitHub {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Label("同步", systemImage: "arrow.clockwise")
                                }
                            }
                            .glassButton()
                            .controlSize(.small)
                            .disabled(appState.isSyncingGitHub)
                        }

                        Button {
                            SystemActions.openURL("https://github.com/\(gh.username)")
                        } label: {
                            Label("主页", systemImage: "arrow.up.right.square")
                        }
                        .glassButton()
                        .controlSize(.small)

                        Button {
                            appState.selectedTab = .settings
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .glassButton()
                        .controlSize(.small)
                        .help("管理 GitHub 连接与 Token")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func orgMiniAvatar(urlString: String?) -> some View {
        CachedRemoteAvatarView(urlString: urlString, size: 13, cornerRadius: 3.5) {
            Image(systemName: "building.2.fill")
                .font(.system(size: 8.5))
                .foregroundStyle(.secondary)
                .frame(width: 13, height: 13)
        }
    }

    @ViewBuilder
    private func avatarView(urlString: String?, login: String) -> some View {
        CachedRemoteAvatarView(urlString: urlString, size: 42, cornerRadius: nil) {
            ZStack {
                Circle().fill(ghGreen.opacity(0.2))
                Text(String(login.prefix(1)).uppercased())
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ghGreen)
            }
        }
        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
    }

    // MARK: - 4-Cell KPI Strip
    private func unifiedKPIStrip(_ gh: GitHubActivitySnapshot) -> some View {
        let last30GH = gh.contributionsCount(in: .last30Days)
        let local30 = activeLocalGit.totals(in: .last30Days)
        let reviewCount = gh.reviewRequestedPRs.count
        let dirtyTotal = activeLocalGit.projectsByName.values.reduce(0) { $0 + $1.dirtyFileCount }
        let totalStars = gh.recentRepos.reduce(0) { $0 + $1.stargazerCount }

        return ContentSurfaceCard(cornerRadius: 16, padding: 0) {
            HStack(spacing: 0) {
                kpiCell(
                    icon: "square.grid.3x3.fill",
                    iconColor: ghGreen,
                    value: TokenFormatter.exact(gh.totalContributions),
                    label: "年度贡献",
                    caption: "近 30 天 \(TokenFormatter.exact(last30GH)) · 最长连续 \(gh.longestStreakDays) 天",
                    tint: ghGreen
                )
                Divider().opacity(0.45).padding(.vertical, 14)
                kpiCell(
                    icon: "arrow.triangle.pull",
                    iconColor: reviewCount > 0 ? .orange : accentColor,
                    value: "\(gh.openPRs.count)",
                    label: "进行中 PR",
                    caption: reviewCount > 0 ? "待我评审 \(reviewCount) 个" : "年度 PR \(gh.totalPRContributions) · 评审 \(gh.totalReviewContributions)",
                    tint: reviewCount > 0 ? .orange : .primary
                )
                Divider().opacity(0.45).padding(.vertical, 14)
                kpiCell(
                    icon: "books.vertical.fill",
                    iconColor: Color(hex: 0x38BDF8),
                    value: "\(gh.recentRepos.count)",
                    label: "近期活跃仓库",
                    caption: {
                        let orgPart = gh.organizations.isEmpty ? nil : "含 \(gh.organizations.count) 个组织"
                        let localPart = dirtyTotal > 0
                            ? "本地 \(activeLocalGit.scannedRepoCount) 仓库 · \(dirtyTotal) 未提交"
                            : "本地已关联 \(activeLocalGit.scannedRepoCount) 个仓库"
                        return [orgPart, localPart].compactMap { $0 }.joined(separator: " · ")
                    }()
                )
                Divider().opacity(0.45).padding(.vertical, 14)
                if local30.changedLines > 0 {
                    kpiCell(
                        icon: "chevron.left.forwardslash.chevron.right",
                        iconColor: costColor,
                        value: "+\(TokenFormatter.compact(local30.additions))",
                        label: "近 30 天代码新增",
                        caption: "删除 \(TokenFormatter.compact(local30.deletions)) 行 · 本地 \(local30.commits) 次提交",
                        tint: costColor
                    )
                } else {
                    kpiCell(
                        icon: "flame.fill",
                        iconColor: NativePalette.paceColor(for: .elevated, scheme: colorScheme),
                        value: gh.currentStreakDays > 0 ? "\(gh.currentStreakDays) 天" : "\(TokenFormatter.exact(totalStars))",
                        label: gh.currentStreakDays > 0 ? "当前连续提交" : "活跃仓库星标",
                        caption: gh.currentStreakDays > 0
                            ? "历史最长连续 \(gh.longestStreakDays) 天"
                            : "共统计 \(gh.recentRepos.count) 个近期仓库",
                        tint: gh.currentStreakDays > 0 ? NativePalette.paceColor(for: .elevated, scheme: colorScheme) : .primary
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func kpiCell(
        icon: String,
        iconColor: Color,
        value: String,
        label: String,
        caption: String,
        tint: Color = .primary
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(iconColor)
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 23, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(caption)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Pull Requests & Code Review Card (with CI Status)
    private func pullRequestsCard(_ gh: GitHubActivitySnapshot) -> some View {
        let activePRs = prFilter == .authored ? gh.openPRs : gh.reviewRequestedPRs
        let ciSuccess = activePRs.filter { $0.ciState == .success }.count
        let ciFail = activePRs.filter { $0.ciState == .failure }.count
        let ciPending = activePRs.filter { $0.ciState == .pending }.count

        return ContentSurfaceCard(cornerRadius: 16, padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Pull Requests & Review")
                        .font(.headline)

                    LiquidSegmentedControl(
                        items: PRListFilter.allCases,
                        selection: $prFilter,
                        compact: true,
                        title: \.rawValue,
                        badge: { item in
                            switch item {
                            case .authored: return "\(gh.openPRs.count)"
                            case .reviewRequested: return "\(gh.reviewRequestedPRs.count)"
                            }
                        }
                    )

                    Spacer()

                    if !activePRs.isEmpty && (ciSuccess + ciFail + ciPending > 0) {
                        HStack(spacing: 8) {
                            if ciSuccess > 0 {
                                Label("\(ciSuccess)", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(costColor)
                            }
                            if ciFail > 0 {
                                Label("\(ciFail)", systemImage: "xmark.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            if ciPending > 0 {
                                Label("\(ciPending)", systemImage: "clock.fill")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .liquidGlassCapsule()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 13)

                Divider().opacity(0.45)

                if activePRs.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal")
                            .foregroundStyle(.secondary)
                        Text(
                            prFilter == .authored
                                ? "当前没有未合并的 PR"
                                : (gh.includesPrivate && !gh.scopeLimited ? "太棒了，当前没有等待你评审的 PR" : "待评审列表需要带 repo 权限的 Token 才能同步")
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Spacer()
                        if (!gh.includesPrivate || gh.scopeLimited) && prFilter == .reviewRequested {
                            Button("前往设置 Token") {
                                appState.selectedTab = .settings
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 22)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(activePRs.enumerated()), id: \.element.id) { idx, pr in
                            GitHubPRRowView(pr: pr, showAuthor: prFilter == .reviewRequested, costColor: costColor)
                            if idx < activePRs.count - 1 {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bottom 2-Column Split: Active Repos + Recent Commits
    private func bottomSplitSection(_ gh: GitHubActivitySnapshot) -> some View {
        HStack(alignment: .top, spacing: 14) {
            activeReposCard(gh)
                .frame(maxWidth: .infinity)
            recentCommitsCard(gh)
                .frame(maxWidth: .infinity)
        }
    }

    private func activeReposCard(_ gh: GitHubActivitySnapshot) -> some View {
        let filterOwners: [String] = {
            var list = gh.repoOwners
            var seen = Set(list.map { $0.lowercased() })
            for org in gh.organizations where seen.insert(org.login.lowercased()).inserted {
                list.append(org.login)
            }
            return list
        }()
        let effectiveOwner: String? = {
            guard let sel = selectedRepoOwner else { return nil }
            return filterOwners.first { $0.caseInsensitiveCompare(sel) == .orderedSame }
        }()
        let repoQuery = repoSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredRepos: [GitHubRepoItem] = {
            let byOwner: [GitHubRepoItem]
            if let owner = effectiveOwner {
                byOwner = gh.recentRepos.filter { $0.ownerLogin.caseInsensitiveCompare(owner) == .orderedSame }
            } else {
                byOwner = gh.recentRepos
            }
            guard !repoQuery.isEmpty else { return byOwner }
            return byOwner.filter {
                $0.nameWithOwner.lowercased().contains(repoQuery)
                    || ($0.description?.lowercased().contains(repoQuery) ?? false)
                    || ($0.primaryLanguage?.lowercased().contains(repoQuery) ?? false)
            }
        }()
        let orgLoginsLower = Set(gh.organizations.map { $0.login.lowercased() })
        let localBySlug: [String: LocalGitProjectStats] = {
            var map: [String: LocalGitProjectStats] = [:]
            for proj in activeLocalGit.projectsByName.values {
                if let slug = proj.remoteRepoSlug?.lowercased() {
                    map[slug] = proj
                }
            }
            return map
        }()
        let langs = gh.languageBreakdown(ownerFilter: effectiveOwner)
        let localRepos = activeLocalGit.projectsByName.values.sorted {
            $0.totals(in: .last30Days).commits > $1.totals(in: .last30Days).commits
        }
        let repoLimit = showAllRepos ? filteredRepos.count : 10
        let visibleRepos = Array(filteredRepos.prefix(repoLimit))

        return ContentSurfaceCard(cornerRadius: 16, padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("近期活跃仓库")
                        .font(.headline)
                    Spacer()
                    if !localRepos.isEmpty {
                        LiquidSegmentedControl(
                            items: RepoListMode.allCases,
                            selection: $repoMode,
                            compact: true,
                            title: \.rawValue
                        )
                    } else {
                        Text("按最近 Push 排序")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)

                if repoMode == .remote && (filterOwners.count > 1 || !gh.organizations.isEmpty) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ownerFilterChip(
                                title: "全部",
                                count: gh.recentRepos.count,
                                icon: nil,
                                isSelected: effectiveOwner == nil
                            ) {
                                withAnimation(.snappy(duration: 0.2)) {
                                    selectedRepoOwner = nil
                                }
                            }

                            ForEach(filterOwners, id: \.self) { owner in
                                let isSelf = owner.caseInsensitiveCompare(gh.username) == .orderedSame
                                let isOrg = !isSelf && orgLoginsLower.contains(owner.lowercased())
                                let count = gh.recentRepos.filter { $0.ownerLogin.caseInsensitiveCompare(owner) == .orderedSame }.count
                                ownerFilterChip(
                                    title: owner,
                                    count: count,
                                    icon: isSelf ? "person.fill" : (isOrg ? "building.2.fill" : "person.2.fill"),
                                    isSelected: effectiveOwner?.caseInsensitiveCompare(owner) == .orderedSame
                                ) {
                                    withAnimation(.snappy(duration: 0.2)) {
                                        selectedRepoOwner = owner
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                    .padding(.bottom, 8)
                }

                if repoMode == .remote && (gh.recentRepos.count > 4 || !repoSearch.isEmpty || isRepoSearchFocused) {
                    GlassSearchField(
                        placeholder: "搜索仓库、组织或语言…",
                        text: $repoSearch,
                        compact: true,
                        glassStyle: false,
                        shortcutHint: "⌘F",
                        externalFocus: $isRepoSearchFocused
                    )
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                }

                if repoMode == .remote && !langs.isEmpty {
                    languageDistributionBar(langs)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 10)
                }

                Divider().opacity(0.45)

                if repoMode == .local {
                    if localRepos.isEmpty {
                        Text("未发现本地 .git 仓库")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(localRepos.prefix(10).enumerated()), id: \.element.id) { idx, proj in
                                LocalGitRepoRowView(project: proj, costColor: costColor) {
                                    appState.jumpToProjectSessions(proj.projectName)
                                }
                                if idx < min(10, localRepos.count) - 1 {
                                    Divider().opacity(0.35)
                                }
                            }
                        }
                    }
                } else if filteredRepos.isEmpty {
                    VStack(spacing: 6) {
                        Text(effectiveOwner != nil ? "未在 \(effectiveOwner!) 下发现公开或已授权的仓库" : "暂无公开或已授权的仓库记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if effectiveOwner != nil && (!gh.includesPrivate || gh.scopeLimited) {
                            Text("若该组织仅包含私有仓库，请在设置中配置含 repo 与 read:org 权限的 Token")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(visibleRepos.enumerated()), id: \.element.id) { idx, repo in
                            let matchingLocal = localBySlug[repo.nameWithOwner.lowercased()]
                            let isOrgRepo = repo.ownerLogin.caseInsensitiveCompare(gh.username) != .orderedSame
                            let isKnownOrg = isOrgRepo && orgLoginsLower.contains(repo.ownerLogin.lowercased())
                            GitHubRepoRowView(
                                repo: repo,
                                localInfo: matchingLocal,
                                isOrgRepo: isOrgRepo,
                                isKnownOrg: isKnownOrg
                            )
                            if idx < visibleRepos.count - 1 {
                                Divider().opacity(0.35)
                            }
                        }
                    }

                    if filteredRepos.count > 10 {
                        Divider().opacity(0.35)
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                showAllRepos.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(showAllRepos ? "收起仓库列表" : "展开其余 \(filteredRepos.count - 10) 个仓库")
                                Image(systemName: showAllRepos ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func ownerFilterChip(
        title: String,
        count: Int,
        icon: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 9.5))
                }
                Text(title)
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(isSelected ? ghGreen.opacity(0.85) : .secondary)
            }
            .foregroundStyle(isSelected ? ghGreen : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                isSelected ? ghGreen.opacity(0.15) : Color.primary.opacity(0.05),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? ghGreen.opacity(0.45) : Color.primary.opacity(0.08),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func languageDistributionBar(_ langs: [GitHubActivitySnapshot.LanguageShare]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(langs) { item in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color(hexString: item.colorHex) ?? accentColor)
                            .frame(width: max(6, (geo.size.width - CGFloat(max(0, langs.count - 1)) * 2) * item.share))
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 10) {
                ForEach(langs.prefix(5)) { item in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(hexString: item.colorHex) ?? accentColor)
                            .frame(width: 6, height: 6)
                        Text(item.language)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("\(Int((item.share * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
            }
        }
    }

    private func mergedCommits(_ gh: GitHubActivitySnapshot) -> [GitHubCommitItem] {
        let base: [GitHubCommitItem]
        switch commitFilter {
        case .remote:
            base = gh.recentCommits
        case .local:
            base = activeLocalGit.recentCommits
        case .all:
            var seen = Set<String>()
            var combined: [GitHubCommitItem] = []
            for item in gh.recentCommits {
                if seen.insert(item.sha).inserted {
                    combined.append(item)
                }
            }
            for item in activeLocalGit.recentCommits {
                if seen.insert(item.sha).inserted {
                    combined.append(item)
                }
            }
            combined.sort { $0.committedAt > $1.committedAt }
            base = combined
        }

        let q = commitSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(base.prefix(25)) }
        return base.filter {
            $0.message.lowercased().contains(q)
                || $0.repoNameWithOwner.lowercased().contains(q)
                || $0.shortSha.lowercased().contains(q)
        }
    }

    private func recentCommitsCard(_ gh: GitHubActivitySnapshot) -> some View {
        let commits = mergedCommits(gh)

        return ContentSurfaceCard(cornerRadius: 16, padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("最近 Commits")
                        .font(.headline)
                    Spacer()
                    LiquidSegmentedControl(
                        items: CommitSourceFilter.allCases,
                        selection: $commitFilter,
                        compact: true,
                        title: \.rawValue
                    )
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)

                GlassSearchField(
                    placeholder: "搜索 Commit、仓库或 SHA…",
                    text: $commitSearch,
                    compact: true,
                    glassStyle: false
                )
                .padding(.horizontal, 18)
                .padding(.bottom, 10)

                Divider().opacity(0.45)

                if commits.isEmpty {
                    Text(commitSearch.isEmpty ? "暂无最近提交记录" : "未找到包含「\(commitSearch)」的提交")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(commits.prefix(12).enumerated()), id: \.element.id) { idx, commit in
                            GitHubCommitRowView(commit: commit, costColor: costColor)
                            if idx < min(12, commits.count) - 1 {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                }
            }
        }
    }

    private var localOnlyWorkspaceSection: some View {
        let localRepos = activeLocalGit.projectsByName.values.sorted {
            $0.totals(in: .last30Days).commits > $1.totals(in: .last30Days).commits
        }
        return HStack(alignment: .top, spacing: 14) {
            ContentSurfaceCard(cornerRadius: 16, padding: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Text("本地 Git 仓库")
                            .font(.headline)
                        Spacer()
                        Text("\(localRepos.count) 个仓库")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    Divider().opacity(0.45)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(localRepos.prefix(8).enumerated()), id: \.element.id) { idx, proj in
                            LocalGitRepoRowView(project: proj, costColor: costColor) {
                                appState.jumpToProjectSessions(proj.projectName)
                            }
                            if idx < min(8, localRepos.count) - 1 {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            ContentSurfaceCard(cornerRadius: 16, padding: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Text("本地最近 Commits")
                            .font(.headline)
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    Divider().opacity(0.45)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(activeLocalGit.recentCommits.prefix(10).enumerated()), id: \.element.id) { idx, commit in
                            GitHubCommitRowView(commit: commit, costColor: costColor)
                            if idx < min(10, activeLocalGit.recentCommits.count) - 1 {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Subcomponents

private struct GitHubDualTrendChartCard: View {
    let gh: GitHubActivitySnapshot
    let last30DaysSnapshot: AnalyticsSnapshot
    let localGit: LocalGitSummary
    let pricing: PricingCatalog
    let ghGreen: Color
    let accentColor: Color
    let costColor: Color
    let colorScheme: ColorScheme

    @State private var hoveredIndex: Int? = nil
    @State private var cachedPoints: [DualDayPoint] = []
    @State private var cachedTotalGH30: Int = 0

    private var dataSignature: String {
        let costCents = Int((last30DaysSnapshot.totalCostUSD * 100).rounded())
        return "\(gh.fetchedAt.timeIntervalSinceReferenceDate)|\(last30DaysSnapshot.totalUsage.totalTokens)|\(costCents)|\(pricing.currency.rawValue)|\(pricing.usdToCnyRate)|\(localGit.scannedAt.timeIntervalSinceReferenceDate)"
    }

    private func recomputePoints() {
        let daily = last30DaysSnapshot.dailySeries
        let maxTokens = max(1, daily.map(\.usage.totalTokens).max() ?? 1)
        let rawGHCounts = daily.map { day -> Int in
            let ghC = gh.contribution(for: day.date)?.count ?? 0
            let locC = localGit.stats(for: day.date)?.commits ?? 0
            return max(ghC, locC)
        }
        let maxGH = max(1, rawGHCounts.max() ?? 1)

        cachedPoints = zip(daily, rawGHCounts).map { day, ghC in
            let local = localGit.stats(for: day.date)
            return DualDayPoint(
                date: day.date,
                aiTokens: day.usage.totalTokens,
                aiCostUSD: day.costUSD,
                ghCount: ghC,
                localCommits: local?.commits ?? 0,
                localAdditions: local?.additions ?? 0,
                localDeletions: local?.deletions ?? 0,
                aiNorm: Double(day.usage.totalTokens) / Double(maxTokens),
                ghNorm: Double(ghC) / Double(maxGH)
            )
        }
        cachedTotalGH30 = gh.contributionsCount(in: .last30Days)
    }

    var body: some View {
        let points = cachedPoints
        let selected: DualDayPoint? = hoveredIndex.flatMap { idx in
            (idx >= 0 && idx < points.count) ? points[idx] : nil
        }
        let totalGH30 = cachedTotalGH30
        let totalAICost30 = last30DaysSnapshot.totalCostUSD

        ContentSurfaceCard(cornerRadius: 16, padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("近 30 天 AI 消耗 ↔ GitHub 产出")
                        .font(.headline)

                    if let sel = selected {
                        HStack(spacing: 6) {
                            Text(DateFormatting.shortMonthDay(sel.date))
                                .foregroundStyle(.primary)
                            Text("·")
                            Text("AI \(TokenFormatter.compact(sel.aiTokens)) (\(pricing.formatCost(usd: sel.aiCostUSD)))")
                                .foregroundStyle(accentColor)
                            Text("↔")
                            Text("\(sel.ghCount) 贡献")
                                .foregroundStyle(ghGreen)
                            if sel.localCommits > 0 {
                                Text("· +\(sel.localAdditions)/-\(sel.localDeletions)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    } else {
                        Text("归一化双轨对比，悬停查看当日双边精确明细")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            Circle().fill(accentColor.opacity(0.75)).frame(width: 6, height: 6)
                            Text("AI \(pricing.formatCost(usd: totalAICost30, compact: true))")
                        }
                        HStack(spacing: 4) {
                            Circle().fill(ghGreen).frame(width: 6, height: 6)
                            Text("GitHub \(totalGH30) 贡献")
                        }
                    }
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                if points.isEmpty {
                    Text("暂无近 30 天数据")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140)
                } else {
                    // Single-pass GPU Canvas bar chart (eliminates 60-BarMark Swift Charts scroll hitch -> locked 120Hz!)
                    VStack(spacing: 6) {
                        GeometryReader { geo in
                            let w = max(1, geo.size.width)
                            let h = max(1, geo.size.height)
                            let count = points.count
                            let slotW = w / CGFloat(max(1, count))
                            let barPairW = max(4, min(22, slotW * 0.72))
                            let singleBarW = max(2, (barPairW - 2) / 2)
                            let gridColor = colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06)
                            let hoverBandColor = colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.045)
                            let aiFill = accentColor.opacity(0.68)
                            let ghFill = ghGreen

                            Canvas { context, size in
                                // 3 subtle horizontal guide lines
                                for frac in [0.25, 0.5, 0.75] {
                                    let y = size.height * (1.0 - frac)
                                    var line = Path()
                                    line.move(to: CGPoint(x: 0, y: y))
                                    line.addLine(to: CGPoint(x: size.width, y: y))
                                    context.stroke(line, with: .color(gridColor), style: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
                                }

                                // Baseline
                                var baseLine = Path()
                                baseLine.move(to: CGPoint(x: 0, y: size.height - 0.5))
                                baseLine.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
                                context.stroke(baseLine, with: .color(gridColor), lineWidth: 1)

                                // Hover slot highlight band
                                if let hi = hoveredIndex, hi >= 0, hi < count {
                                    let bandRect = CGRect(x: CGFloat(hi) * slotW + 1, y: 0, width: max(2, slotW - 2), height: size.height)
                                    context.fill(Path(roundedRect: bandRect, cornerRadius: 5, style: .continuous), with: .color(hoverBandColor))
                                }

                                // Dual bars
                                let usableH = size.height - 8
                                for (i, pt) in points.enumerated() {
                                    let slotCenterX = (CGFloat(i) + 0.5) * slotW
                                    let pairStartX = slotCenterX - barPairW / 2

                                    if pt.aiTokens > 0 {
                                        let barH = max(3, CGFloat(min(1.0, pt.aiNorm)) * usableH)
                                        let rect = CGRect(x: pairStartX, y: size.height - barH, width: singleBarW, height: barH)
                                        context.fill(Path(roundedRect: rect, cornerRadius: 2.5, style: .continuous), with: .color(aiFill))
                                    }

                                    if pt.ghCount > 0 {
                                        let barH = max(3, CGFloat(min(1.0, pt.ghNorm)) * usableH)
                                        let rect = CGRect(x: pairStartX + singleBarW + 2, y: size.height - barH, width: singleBarW, height: barH)
                                        context.fill(Path(roundedRect: rect, cornerRadius: 2.5, style: .continuous), with: .color(ghFill))
                                    }
                                }
                            }
                            .frame(width: w, height: h)
                            .onContinuousHover(coordinateSpace: .local) { phase in
                                switch phase {
                                case .active(let loc):
                                    let idx = Int(floor(loc.x / slotW))
                                    if idx >= 0 && idx < count {
                                        if hoveredIndex != idx { hoveredIndex = idx }
                                    } else if hoveredIndex != nil {
                                        hoveredIndex = nil
                                    }
                                case .ended:
                                    if hoveredIndex != nil { hoveredIndex = nil }
                                }
                            }
                        }
                        .frame(height: 132)

                        // Clean evenly spaced X-axis date ticks (6 labels)
                        HStack {
                            let strideStep = max(1, (points.count - 1) / 5)
                            ForEach(Array(stride(from: 0, to: points.count, by: strideStep)), id: \.self) { idx in
                                Text(DateFormatting.shortMonthDay(points[idx].date))
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                if idx + strideStep < points.count {
                                    Spacer(minLength: 4)
                                }
                            }
                            if let last = points.last, points.count > 1 {
                                let strideStep = max(1, (points.count - 1) / 5)
                                if (points.count - 1) % strideStep != 0 {
                                    Spacer(minLength: 4)
                                    Text(DateFormatting.shortMonthDay(last.date))
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .frame(height: 155)
                }
            }
        }
        .onAppear { recomputePoints() }
        .onChange(of: dataSignature) { _, _ in recomputePoints() }
    }
}

private struct PrecomputedHeatmapColumn {
    let weekIndex: Int
    /// Fixed 7-slot weekday array (`0 = Mon ... 6 = Sun`) for O(1) GPU Canvas drawing & hover hit-testing.
    let slots: [PrecomputedHeatmapSlot?]
}

private struct PrecomputedHeatmapSlot {
    let date: Date
    let ghLevel: Int
    let ghCount: Int
    let aiTokens: Int
    let aiCostUSD: Double
    let localAdditions: Int
    let localDeletions: Int
    let localCommits: Int
}

private struct GitHubHeatmapCard: View {
    let gh: GitHubActivitySnapshot
    let cells: [HeatmapCell]
    let localGit: LocalGitSummary
    let pricing: PricingCatalog
    let ghGreen: Color
    let accentColor: Color
    let colorScheme: ColorScheme

    @State private var hoveredCoord: (col: Int, row: Int)? = nil
    @State private var columns: [PrecomputedHeatmapColumn] = []
    @State private var monthTicks: [(colIndex: Int, label: String)] = []

    private var dataSignature: String {
        let totalTokens = cells.reduce(0) { $0 + $1.totalTokens }
        let totalCostCents = Int((cells.reduce(0.0) { $0 + $1.costUSD } * 100).rounded())
        return "\(gh.fetchedAt.timeIntervalSinceReferenceDate)|\(cells.count)|\(totalTokens)|\(totalCostCents)|\(pricing.currency.rawValue)|\(localGit.scannedAt.timeIntervalSinceReferenceDate)"
    }

    private func rebuildGrid() {
        let grouped = Dictionary(grouping: cells, by: \.weekIndex)
        let sortedWeeks = grouped.keys.sorted()
        let cal = Calendar.current

        var ticks: [(colIndex: Int, label: String)] = []
        var lastMonth = -1
        var builtCols: [PrecomputedHeatmapColumn] = []
        builtCols.reserveCapacity(sortedWeeks.count)

        for (colIdx, w) in sortedWeeks.enumerated() {
            let weekCells = grouped[w] ?? []
            if let firstCell = weekCells.min(by: { $0.date < $1.date }) {
                let m = cal.component(.month, from: firstCell.date)
                if m != lastMonth {
                    ticks.append((colIdx, DateFormatting.monthOnly(firstCell.date)))
                    lastMonth = m
                }
            }

            var slots: [PrecomputedHeatmapSlot?] = Array(repeating: nil, count: 7)
            for cell in weekCells where cell.weekdayIndex >= 0 && cell.weekdayIndex < 7 {
                let ghDay = gh.contribution(for: cell.date)
                let locDay = localGit.stats(for: cell.date)
                slots[cell.weekdayIndex] = PrecomputedHeatmapSlot(
                    date: cell.date,
                    ghLevel: ghDay?.level ?? 0,
                    ghCount: ghDay?.count ?? 0,
                    aiTokens: cell.totalTokens,
                    aiCostUSD: cell.costUSD,
                    localAdditions: locDay?.additions ?? 0,
                    localDeletions: locDay?.deletions ?? 0,
                    localCommits: locDay?.commits ?? 0
                )
            }
            builtCols.append(PrecomputedHeatmapColumn(weekIndex: w, slots: slots))
        }

        columns = builtCols
        monthTicks = ticks
    }

    private var hoveredSlot: PrecomputedHeatmapSlot? {
        guard let coord = hoveredCoord,
              coord.col >= 0, coord.col < columns.count,
              coord.row >= 0, coord.row < 7 else {
            return nil
        }
        return columns[coord.col].slots[coord.row]
    }

    var body: some View {
        let weekdayLabels = ["一", "", "三", "", "五", "", ""]

        ContentSurfaceCard(cornerRadius: 16, padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("贡献热力图")
                        .font(.headline)

                    if let slot = hoveredSlot {
                        HStack(spacing: 6) {
                            Text(DateFormatting.fullDay(slot.date))
                            Text("·")
                            Text("\(slot.ghCount) 贡献")
                                .foregroundStyle(ghGreen)
                            if slot.aiTokens > 0 {
                                Text("↔ AI \(TokenFormatter.compact(slot.aiTokens)) (\(pricing.formatCost(usd: slot.aiCostUSD)))")
                                    .foregroundStyle(accentColor)
                            }
                            if slot.localCommits > 0 {
                                Text("· +\(slot.localAdditions)/-\(slot.localDeletions)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    } else {
                        Text("近 52 周 GitHub 贡献 · 悬停同步显示当日 AI 消耗")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    HStack(spacing: 3) {
                        Text("少").font(.caption2).foregroundStyle(.tertiary)
                        ForEach(0..<5, id: \.self) { level in
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(NativePalette.githubHeatmapColor(level: level, scheme: colorScheme))
                                .frame(width: 10, height: 10)
                        }
                        Text("多").font(.caption2).foregroundStyle(.tertiary)
                    }
                }

                GitHubResponsiveHeatmap(
                    columns: columns,
                    monthTicks: monthTicks,
                    weekdayLabels: weekdayLabels,
                    colorScheme: colorScheme,
                    hoveredCoord: $hoveredCoord
                )
            }
        }
        .onAppear { rebuildGrid() }
        .onChange(of: dataSignature) { _, _ in rebuildGrid() }
    }
}

private struct GitHubPRRowView: View {
    let pr: GitHubPRItem
    let showAuthor: Bool
    let costColor: Color

    @State private var isHovered = false

    var body: some View {
        Button {
            SystemActions.openURL(pr.url)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: pr.isDraft ? "doc.plaintext" : "arrow.triangle.pull")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(pr.isDraft ? Color.secondary : costColor)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("\(pr.repoNameWithOwner) #\(pr.number)")
                            .font(.caption2.monospaced().weight(.medium))
                            .foregroundStyle(.secondary)
                        if pr.isDraft {
                            Text("Draft")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.quaternary.opacity(0.7), in: Capsule())
                        }
                        if showAuthor {
                            Text("by @\(pr.authorLogin)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Text(pr.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if pr.additions > 0 || pr.deletions > 0 {
                    HStack(spacing: 4) {
                        Text("+\(pr.additions)")
                            .foregroundStyle(costColor)
                        Text("-\(pr.deletions)")
                            .foregroundStyle(.red.opacity(0.85))
                    }
                    .font(.caption2.monospacedDigit())
                }

                if let reviewBadge = reviewDecisionBadge(pr.reviewDecision) {
                    Text(reviewBadge.label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(reviewBadge.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(reviewBadge.color.opacity(0.14), in: Capsule())
                }

                if pr.ciState != .unknown {
                    ciBadge(pr.ciState)
                }

                Text(DateFormatting.relativeChinese(pr.updatedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 54, alignment: .trailing)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(isHovered ? Color.primary.opacity(0.05) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("在浏览器打开 PR") { SystemActions.openURL(pr.url) }
            Button("复制 PR 链接") { SystemActions.copyToPasteboard(pr.url) }
            Button("复制 PR 标题") { SystemActions.copyToPasteboard(pr.title) }
        }
        .help("在浏览器打开 PR #\(pr.number)")
    }

    @ViewBuilder
    private func ciBadge(_ state: GitHubCIState) -> some View {
        let (icon, color): (String, Color) = {
            switch state {
            case .success: return ("checkmark.circle.fill", costColor)
            case .failure: return ("xmark.circle.fill", .red)
            case .pending: return ("clock.fill", .orange)
            case .unknown: return ("questionmark.circle", .secondary)
            }
        }()
        Label(state.label, systemImage: icon)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func reviewDecisionBadge(_ raw: String?) -> (label: String, color: Color)? {
        switch raw?.uppercased() {
        case "APPROVED": return ("已批准", costColor)
        case "CHANGES_REQUESTED": return ("需修改", .orange)
        case "REVIEW_REQUIRED": return ("待评审", .secondary)
        default: return nil
        }
    }
}

private struct GitHubRepoRowView: View {
    let repo: GitHubRepoItem
    let localInfo: LocalGitProjectStats?
    let isOrgRepo: Bool
    let isKnownOrg: Bool
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                SystemActions.openURL(repo.url)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: repo.isPrivate ? "lock.fill" : (isKnownOrg ? "building.2.fill" : "book.closed.fill"))
                            .font(.caption)
                            .foregroundStyle(repo.isPrivate ? .orange : (isKnownOrg ? Color.accentColor : .secondary))
                        HStack(spacing: 0) {
                            Text("\(repo.ownerLogin)/")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(repo.repoShortName)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        .lineLimit(1)

                        if isOrgRepo {
                            Text(isKnownOrg ? "组织" : "协作")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(isKnownOrg ? Color.accentColor : .secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    (isKnownOrg ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.14)),
                                    in: Capsule()
                                )
                        }
                        if let branch = localInfo?.currentBranch {
                            Label(branch, systemImage: "arrow.triangle.branch")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.quaternary.opacity(0.65), in: Capsule())
                        }
                        if let dirty = localInfo?.dirtyFileCount, dirty > 0 {
                            Text("\(dirty) 未提交")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                        Spacer()
                        if let pushed = repo.pushedAt {
                            Text(DateFormatting.relativeChinese(pushed))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }

                    if let desc = repo.description, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(desc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                Button {
                    SystemActions.openURL(repo.url)
                } label: {
                    HStack(spacing: 12) {
                        if let lang = repo.primaryLanguage {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(repo.primaryLanguageColorHex.flatMap { Color(hexString: $0) } ?? Color.accentColor)
                                    .frame(width: 7, height: 7)
                                Text(lang)
                            }
                        }
                        if repo.stargazerCount > 0 {
                            Label("\(repo.stargazerCount)", systemImage: "star")
                        }
                        if repo.forkCount > 0 {
                            Label("\(repo.forkCount)", systemImage: "tuningfork")
                        }
                        if repo.openPRCount > 0 {
                            Label("\(repo.openPRCount) PR", systemImage: "arrow.triangle.pull")
                        }
                        if repo.openIssueCount > 0 {
                            Label("\(repo.openIssueCount) Issue", systemImage: "exclamationmark.circle")
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isHovered {
                    HStack(spacing: 8) {
                        quickRepoLink("PR", url: "\(repo.url)/pulls")
                        quickRepoLink("Issues", url: "\(repo.url)/issues")
                        quickRepoLink("Actions", url: "\(repo.url)/actions")
                    }
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(isHovered ? Color.primary.opacity(0.05) : .clear)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("打开仓库主页") { SystemActions.openURL(repo.url) }
            if isOrgRepo {
                Button("打开组织主页 (\(repo.ownerLogin))") { SystemActions.openURL("https://github.com/\(repo.ownerLogin)") }
            }
            Button("打开 Pull Requests") { SystemActions.openURL("\(repo.url)/pulls") }
            Button("打开 Issues") { SystemActions.openURL("\(repo.url)/issues") }
            Button("打开 GitHub Actions (CI)") { SystemActions.openURL("\(repo.url)/actions") }
            Divider()
            Button("复制 git clone 命令") { SystemActions.copyToPasteboard("git clone \(repo.url).git") }
            if let localRoot = localInfo?.repoRoot {
                Button("在 Finder 中打开本地目录") { SystemActions.revealInFinder(localRoot) }
            }
        }
        .help("点击打开仓库 · 右键更多快捷入口")
    }

    private func quickRepoLink(_ title: String, url: String) -> some View {
        Button(title) {
            SystemActions.openURL(url)
        }
        .buttonStyle(.plain)
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(.quaternary.opacity(0.65), in: Capsule())
    }
}

private struct LocalGitRepoRowView: View {
    let project: LocalGitProjectStats
    let costColor: Color
    let onJumpSessions: () -> Void
    @State private var isHovered = false

    private func openRepoOrFinder() {
        if let ghURL = project.remoteGitHubURL {
            SystemActions.openURL(ghURL)
        } else {
            SystemActions.revealInFinder(project.repoRoot)
        }
    }

    var body: some View {
        let stats30 = project.totals(in: .last30Days)

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button(action: openRepoOrFinder) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(project.remoteRepoSlug ?? project.projectName)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let branch = project.currentBranch {
                            Label(branch, systemImage: "arrow.triangle.branch")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.quaternary.opacity(0.65), in: Capsule())
                        }
                        if project.dirtyFileCount > 0 {
                            Text("\(project.dirtyFileCount) 未提交")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isHovered {
                    Button {
                        onJumpSessions()
                    } label: {
                        Label("会话", systemImage: "text.bubble")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("查看 \(project.projectName) 对应的 AI 会话")
                }
            }

            Button(action: openRepoOrFinder) {
                HStack(spacing: 10) {
                    Text("近 30 天 \(stats30.commits) 次提交")
                    if stats30.changedLines > 0 {
                        Text("+\(TokenFormatter.compact(stats30.additions))")
                            .foregroundStyle(costColor)
                        Text("-\(TokenFormatter.compact(stats30.deletions))")
                            .foregroundStyle(.red.opacity(0.85))
                    }
                    Spacer()
                    Text(project.repoRoot)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(isHovered ? Color.primary.opacity(0.05) : .clear)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("查看该项目 AI 会话", action: onJumpSessions)
            Divider()
            Button("在 Finder 中打开目录") { SystemActions.revealInFinder(project.repoRoot) }
            if let ghURL = project.remoteGitHubURL {
                Button("在浏览器打开 GitHub 仓库") { SystemActions.openURL(ghURL) }
            }
            Button("复制本地路径") { SystemActions.copyToPasteboard(project.repoRoot) }
        }
    }
}

private struct GitHubCommitRowView: View {
    let commit: GitHubCommitItem
    let costColor: Color
    @State private var isHovered = false

    var body: some View {
        Button {
            if !commit.url.isEmpty {
                SystemActions.openURL(commit.url)
            } else if let root = commit.localRepoRoot {
                SystemActions.revealInFinder(root)
            }
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Text(commit.shortSha)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(commit.message)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(commit.repoNameWithOwner)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if commit.isLocalOnly {
                            Text("本地")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 0.5)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                        if let add = commit.additions, let del = commit.deletions, (add > 0 || del > 0) {
                            HStack(spacing: 3) {
                                Text("+\(add)").foregroundStyle(costColor)
                                Text("-\(del)").foregroundStyle(.red.opacity(0.85))
                            }
                            .font(.caption2.monospacedDigit())
                        }
                    }
                }

                Spacer(minLength: 6)

                Text(DateFormatting.relativeChinese(commit.committedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(isHovered ? Color.primary.opacity(0.05) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            if !commit.url.isEmpty {
                Button("在浏览器查看 Commit") { SystemActions.openURL(commit.url) }
                Button("复制 Commit 链接") { SystemActions.copyToPasteboard(commit.url) }
            }
            Button("复制 SHA (\(commit.shortSha))") { SystemActions.copyToPasteboard(commit.sha) }
            Button("复制提交信息") { SystemActions.copyToPasteboard(commit.message) }
            if let root = commit.localRepoRoot {
                Button("在 Finder 中打开仓库") { SystemActions.revealInFinder(root) }
            }
        }
        .help(commit.url.isEmpty ? "在 Finder 中打开本地仓库" : "点击打开 Commit · 右键复制 SHA/链接")
    }
}

/// Single-pass GPU Canvas heatmap replacing 742 SwiftUI shape views + 371 AppKit NSTrackingAreas -> locked 120Hz scrolling.
private struct GitHubResponsiveHeatmap: View {
    let columns: [PrecomputedHeatmapColumn]
    let monthTicks: [(colIndex: Int, label: String)]
    let weekdayLabels: [String]
    let colorScheme: ColorScheme
    @Binding var hoveredCoord: (col: Int, row: Int)?

    private let weekdayColWidth: CGFloat = 16
    private let gap: CGFloat = 3
    private let monthRowHeight: CGFloat = 15

    var body: some View {
        let weekCount = max(1, columns.count)

        GeometryReader { geo in
            let availGridWidth = max(200, geo.size.width - weekdayColWidth - 6)
            let rawCell = floor((availGridWidth - gap * CGFloat(weekCount - 1)) / CGFloat(weekCount))
            let cellSize = max(10, min(15, rawCell))
            let step = cellSize + gap
            let gridWidth = CGFloat(weekCount) * cellSize + CGFloat(max(0, weekCount - 1)) * gap
            let gridHeight = 7 * cellSize + 6 * gap
            let needsScroll = gridWidth > availGridWidth + 1
            let cornerR = max(2.5, cellSize * 0.22)

            let palette: [Color] = (0..<5).map { NativePalette.githubHeatmapColor(level: $0, scheme: colorScheme) }
            let hoverStrokeColor = Color.primary.opacity(0.78)

            let gridBody = VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .leading) {
                    Color.clear.frame(width: gridWidth, height: monthRowHeight)
                    ForEach(visibleMonthTicks(step: step), id: \.colIndex) { tick in
                        Text(tick.label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                            .offset(x: CGFloat(tick.colIndex) * step)
                    }
                }
                .frame(width: gridWidth, height: monthRowHeight, alignment: .leading)

                Canvas { context, _ in
                    for colIdx in 0..<columns.count {
                        let col = columns[colIdx]
                        let x = CGFloat(colIdx) * step
                        for rowIdx in 0..<7 {
                            guard let slot = col.slots[rowIdx] else { continue }
                            let y = CGFloat(rowIdx) * step
                            let rect = CGRect(x: x, y: y, width: cellSize, height: cellSize)
                            let path = Path(roundedRect: rect, cornerRadius: cornerR, style: .continuous)
                            let level = max(0, min(4, slot.ghLevel))
                            context.fill(path, with: .color(palette[level]))

                            if let h = hoveredCoord, h.col == colIdx && h.row == rowIdx {
                                context.stroke(path, with: .color(hoverStrokeColor), lineWidth: 1.25)
                            }
                        }
                    }
                }
                .frame(width: gridWidth, height: gridHeight)
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let pt):
                        let col = Int(floor(pt.x / step))
                        let row = Int(floor(pt.y / step))
                        let localX = pt.x - CGFloat(col) * step
                        let localY = pt.y - CGFloat(row) * step
                        if col >= 0, col < columns.count,
                           row >= 0, row < 7,
                           localX >= 0, localX <= cellSize,
                           localY >= 0, localY <= cellSize,
                           columns[col].slots[row] != nil {
                            if hoveredCoord?.col != col || hoveredCoord?.row != row {
                                hoveredCoord = (col, row)
                            }
                        } else if hoveredCoord != nil {
                            hoveredCoord = nil
                        }
                    case .ended:
                        if hoveredCoord != nil {
                            hoveredCoord = nil
                        }
                    }
                }
            }

            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .trailing, spacing: gap) {
                    Color.clear.frame(height: monthRowHeight + 1)
                    ForEach(0..<7, id: \.self) { row in
                        Text(weekdayLabels[row])
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .frame(width: weekdayColWidth, height: cellSize)
                    }
                }

                if needsScroll {
                    if #available(macOS 15.0, *) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            gridBody
                        }
                        .defaultScrollAnchor(.trailing)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            gridBody
                        }
                    }
                } else {
                    gridBody
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 146)
    }

    private func visibleMonthTicks(step: CGFloat) -> [(colIndex: Int, label: String)] {
        var result: [(colIndex: Int, label: String)] = []
        var lastX: CGFloat = -100
        for tick in monthTicks {
            let x = CGFloat(tick.colIndex) * step
            if x - lastX >= 30 {
                result.append(tick)
                lastX = x
            }
        }
        return result
    }
}
