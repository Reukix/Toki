import Foundation

// MARK: - GitHub Activity Models

public enum GitHubCIState: String, Codable, Hashable, Sendable {
    case success
    case failure
    case pending
    case unknown

    public var label: String {
        switch self {
        case .success: return "CI 通过"
        case .failure: return "CI 失败"
        case .pending: return "CI 运行中"
        case .unknown: return ""
        }
    }
}

public enum GitHubPRCategory: String, Codable, Hashable, Sendable {
    case authored
    case reviewRequested
}

public struct GitHubOrganizationItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { login.lowercased() }
    public var login: String
    public var name: String?
    public var avatarURL: String?
    public var url: String

    public init(login: String, name: String? = nil, avatarURL: String? = nil, url: String? = nil) {
        self.login = login
        self.name = name
        self.avatarURL = avatarURL
        self.url = url ?? "https://github.com/\(login)"
    }
}

public struct GitHubRepoItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { nameWithOwner }
    public var nameWithOwner: String
    public var description: String?
    public var url: String
    public var isPrivate: Bool
    public var primaryLanguage: String?
    public var primaryLanguageColorHex: String?
    public var stargazerCount: Int
    public var forkCount: Int
    public var openIssueCount: Int
    public var openPRCount: Int
    public var pushedAt: Date?

    public var ownerLogin: String {
        nameWithOwner.split(separator: "/").first.map(String.init) ?? nameWithOwner
    }

    public var repoShortName: String {
        nameWithOwner.split(separator: "/").dropFirst().first.map(String.init) ?? nameWithOwner
    }

    public init(
        nameWithOwner: String,
        description: String? = nil,
        url: String,
        isPrivate: Bool = false,
        primaryLanguage: String? = nil,
        primaryLanguageColorHex: String? = nil,
        stargazerCount: Int = 0,
        forkCount: Int = 0,
        openIssueCount: Int = 0,
        openPRCount: Int = 0,
        pushedAt: Date? = nil
    ) {
        self.nameWithOwner = nameWithOwner
        self.description = description
        self.url = url
        self.isPrivate = isPrivate
        self.primaryLanguage = primaryLanguage
        self.primaryLanguageColorHex = primaryLanguageColorHex
        self.stargazerCount = stargazerCount
        self.forkCount = forkCount
        self.openIssueCount = openIssueCount
        self.openPRCount = openPRCount
        self.pushedAt = pushedAt
    }
}

public struct GitHubCommitItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(repoNameWithOwner):\(sha)" }
    public var sha: String
    public var message: String
    public var repoNameWithOwner: String
    public var url: String
    public var committedAt: Date
    public var additions: Int?
    public var deletions: Int?
    public var isLocalOnly: Bool
    public var localRepoRoot: String?

    public var shortSha: String { String(sha.prefix(7)) }

    public init(
        sha: String,
        message: String,
        repoNameWithOwner: String,
        url: String,
        committedAt: Date,
        additions: Int? = nil,
        deletions: Int? = nil,
        isLocalOnly: Bool = false,
        localRepoRoot: String? = nil
    ) {
        self.sha = sha
        self.message = message
        self.repoNameWithOwner = repoNameWithOwner
        self.url = url
        self.committedAt = committedAt
        self.additions = additions
        self.deletions = deletions
        self.isLocalOnly = isLocalOnly
        self.localRepoRoot = localRepoRoot
    }
}

public struct GitHubPRItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(repoNameWithOwner)#\(number)" }
    public var number: Int
    public var title: String
    public var repoNameWithOwner: String
    public var url: String
    public var authorLogin: String
    public var isDraft: Bool
    public var updatedAt: Date
    public var reviewDecision: String?
    public var ciState: GitHubCIState
    public var additions: Int
    public var deletions: Int
    public var category: GitHubPRCategory

    public init(
        number: Int,
        title: String,
        repoNameWithOwner: String,
        url: String,
        authorLogin: String,
        isDraft: Bool = false,
        updatedAt: Date,
        reviewDecision: String? = nil,
        ciState: GitHubCIState = .unknown,
        additions: Int = 0,
        deletions: Int = 0,
        category: GitHubPRCategory = .authored
    ) {
        self.number = number
        self.title = title
        self.repoNameWithOwner = repoNameWithOwner
        self.url = url
        self.authorLogin = authorLogin
        self.isDraft = isDraft
        self.updatedAt = updatedAt
        self.reviewDecision = reviewDecision
        self.ciState = ciState
        self.additions = additions
        self.deletions = deletions
        self.category = category
    }
}

public struct GitHubContributionDay: Codable, Hashable, Sendable, Identifiable {
    public var id: String { dateKey }
    /// `yyyy-MM-dd` in local/GitHub calendar date.
    public var dateKey: String
    public var count: Int
    /// GitHub intensity level `0...4`.
    public var level: Int

    public init(dateKey: String, count: Int, level: Int) {
        self.dateKey = dateKey
        self.count = count
        self.level = min(4, max(0, level))
    }
}

public struct GitHubActivitySnapshot: Codable, Hashable, Sendable {
    public var username: String
    public var displayName: String?
    public var avatarURL: String?
    public var bio: String?
    public var followersCount: Int
    public var includesPrivate: Bool
    public var totalContributions: Int
    public var totalCommitContributions: Int
    public var totalPRContributions: Int
    public var totalReviewContributions: Int
    public var totalIssueContributions: Int
    public var currentStreakDays: Int
    public var longestStreakDays: Int
    public var daysByDateKey: [String: GitHubContributionDay]
    public var organizations: [GitHubOrganizationItem]
    public var recentRepos: [GitHubRepoItem]
    public var recentCommits: [GitHubCommitItem]
    public var openPRs: [GitHubPRItem]
    public var reviewRequestedPRs: [GitHubPRItem]
    public var scopeLimited: Bool
    public var fetchedAt: Date

    public init(
        username: String,
        displayName: String? = nil,
        avatarURL: String? = nil,
        bio: String? = nil,
        followersCount: Int = 0,
        includesPrivate: Bool = false,
        totalContributions: Int = 0,
        totalCommitContributions: Int = 0,
        totalPRContributions: Int = 0,
        totalReviewContributions: Int = 0,
        totalIssueContributions: Int = 0,
        currentStreakDays: Int = 0,
        longestStreakDays: Int = 0,
        daysByDateKey: [String: GitHubContributionDay] = [:],
        organizations: [GitHubOrganizationItem] = [],
        recentRepos: [GitHubRepoItem] = [],
        recentCommits: [GitHubCommitItem] = [],
        openPRs: [GitHubPRItem] = [],
        reviewRequestedPRs: [GitHubPRItem] = [],
        scopeLimited: Bool = false,
        fetchedAt: Date = Date()
    ) {
        self.username = username
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.bio = bio
        self.followersCount = followersCount
        self.includesPrivate = includesPrivate
        self.totalContributions = totalContributions
        self.totalCommitContributions = totalCommitContributions
        self.totalPRContributions = totalPRContributions
        self.totalReviewContributions = totalReviewContributions
        self.totalIssueContributions = totalIssueContributions
        self.currentStreakDays = currentStreakDays
        self.longestStreakDays = longestStreakDays
        self.daysByDateKey = daysByDateKey
        self.organizations = organizations
        self.recentRepos = recentRepos
        self.recentCommits = recentCommits
        self.openPRs = openPRs
        self.reviewRequestedPRs = reviewRequestedPRs
        self.scopeLimited = scopeLimited
        self.fetchedAt = fetchedAt
    }

    /// Distinct repo owners present in `recentRepos` (personal user first, followed by organizations).
    public var repoOwners: [String] {
        var seen = Set<String>()
        var result: [String] = []
        if recentRepos.contains(where: { $0.ownerLogin.caseInsensitiveCompare(username) == .orderedSame }) {
            let canonical = recentRepos.first { $0.ownerLogin.caseInsensitiveCompare(username) == .orderedSame }?.ownerLogin ?? username
            seen.insert(canonical.lowercased())
            result.append(canonical)
        }
        for org in organizations {
            let key = org.login.lowercased()
            if !seen.contains(key), recentRepos.contains(where: { $0.ownerLogin.caseInsensitiveCompare(org.login) == .orderedSame }) {
                seen.insert(key)
                result.append(org.login)
            }
        }
        for repo in recentRepos {
            let key = repo.ownerLogin.lowercased()
            if seen.insert(key).inserted {
                result.append(repo.ownerLogin)
            }
        }
        return result
    }

    public struct LanguageShare: Hashable, Sendable, Identifiable {
        public var id: String { language }
        public let language: String
        public let colorHex: String
        public let repoCount: Int
        public let share: Double

        public init(language: String, colorHex: String, repoCount: Int, share: Double) {
            self.language = language
            self.colorHex = colorHex
            self.repoCount = repoCount
            self.share = share
        }
    }

    public func languageBreakdown(ownerFilter: String? = nil) -> [LanguageShare] {
        var counts: [String: (count: Int, color: String)] = [:]
        var total = 0
        for repo in recentRepos {
            if let ownerFilter, repo.ownerLogin.caseInsensitiveCompare(ownerFilter) != .orderedSame {
                continue
            }
            guard let lang = repo.primaryLanguage, !lang.isEmpty else { continue }
            let color = repo.primaryLanguageColorHex ?? "#6366F1"
            let prev = counts[lang]?.count ?? 0
            counts[lang] = (prev + 1, color)
            total += 1
        }
        guard total > 0 else { return [] }
        return counts.map { lang, info in
            LanguageShare(
                language: lang,
                colorHex: info.color,
                repoCount: info.count,
                share: Double(info.count) / Double(total)
            )
        }.sorted { lhs, rhs in
            if lhs.repoCount != rhs.repoCount { return lhs.repoCount > rhs.repoCount }
            return lhs.language < rhs.language
        }
    }

    public func contribution(for date: Date, calendar: Calendar = .current) -> GitHubContributionDay? {
        daysByDateKey[Self.dateKey(for: date, calendar: calendar)]
    }

    public func contributionsCount(
        in timeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        guard let start = timeRange.startDate(relativeTo: referenceDate, calendar: calendar, customRange: customRange) else {
            return totalContributions
        }
        let end = timeRange.inclusiveEndDay(relativeTo: referenceDate, calendar: calendar, customRange: customRange)
        let startKey = Self.dateKey(for: start, calendar: calendar)
        let endKey = Self.dateKey(for: end, calendar: calendar)
        return daysByDateKey.values
            .filter { $0.dateKey >= startKey && $0.dateKey <= endKey }
            .reduce(0) { $0 + $1.count }
    }

    public static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// Computes `(currentStreak, longestStreak)` from sorted `yyyy-MM-dd` contribution days.
    public static func computeStreaks(
        daysByDateKey: [String: GitHubContributionDay],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (current: Int, longest: Int) {
        let sorted = daysByDateKey.values.sorted { $0.dateKey < $1.dateKey }
        guard !sorted.isEmpty else { return (0, 0) }

        var longest = 0
        var run = 0
        for day in sorted {
            if day.count > 0 {
                run += 1
                if run > longest { longest = run }
            } else {
                run = 0
            }
        }

        // Current streak: walk backwards from today (allowing today to be 0 if yesterday was active)
        let today = calendar.startOfDay(for: referenceDate)
        var current = 0
        var offset = 0
        let todayKey = dateKey(for: today, calendar: calendar)
        if (daysByDateKey[todayKey]?.count ?? 0) == 0 {
            offset = -1
        }
        while let d = calendar.date(byAdding: .day, value: offset, to: today) {
            let key = dateKey(for: d, calendar: calendar)
            if (daysByDateKey[key]?.count ?? 0) > 0 {
                current += 1
                offset -= 1
            } else {
                break
            }
            if current > 400 { break }
        }
        return (current, longest)
    }
}

// MARK: - Local Git Productivity Models

public struct LocalGitDayStats: Codable, Hashable, Sendable {
    public var dateKey: String
    public var commits: Int
    public var additions: Int
    public var deletions: Int

    public init(dateKey: String, commits: Int = 0, additions: Int = 0, deletions: Int = 0) {
        self.dateKey = dateKey
        self.commits = commits
        self.additions = additions
        self.deletions = deletions
    }

    public var changedLines: Int { additions + deletions }

    public static func += (lhs: inout LocalGitDayStats, rhs: LocalGitDayStats) {
        lhs.commits += rhs.commits
        lhs.additions += rhs.additions
        lhs.deletions += rhs.deletions
    }
}

public struct LocalGitProjectStats: Codable, Hashable, Sendable, Identifiable {
    public var id: String { repoRoot }
    public var projectName: String
    public var repoRoot: String
    public var currentBranch: String?
    public var dirtyFileCount: Int
    public var remoteGitHubURL: String?
    public var remoteRepoSlug: String?
    public var daysByDateKey: [String: LocalGitDayStats]
    public var recentCommits: [GitHubCommitItem]

    public init(
        projectName: String,
        repoRoot: String,
        currentBranch: String? = nil,
        dirtyFileCount: Int = 0,
        remoteGitHubURL: String? = nil,
        remoteRepoSlug: String? = nil,
        daysByDateKey: [String: LocalGitDayStats] = [:],
        recentCommits: [GitHubCommitItem] = []
    ) {
        self.projectName = projectName
        self.repoRoot = repoRoot
        self.currentBranch = currentBranch
        self.dirtyFileCount = dirtyFileCount
        self.remoteGitHubURL = remoteGitHubURL
        self.remoteRepoSlug = remoteRepoSlug
        self.daysByDateKey = daysByDateKey
        self.recentCommits = recentCommits
    }

    public func totals(
        in timeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> LocalGitDayStats {
        let startKey = timeRange.startDate(relativeTo: referenceDate, calendar: calendar, customRange: customRange)
            .map { GitHubActivitySnapshot.dateKey(for: $0, calendar: calendar) }
        let endDay = timeRange.inclusiveEndDay(relativeTo: referenceDate, calendar: calendar, customRange: customRange)
        let endKey = GitHubActivitySnapshot.dateKey(for: endDay, calendar: calendar)

        var total = LocalGitDayStats(dateKey: "")
        for day in daysByDateKey.values {
            if let startKey, day.dateKey < startKey { continue }
            if day.dateKey > endKey { continue }
            total += day
        }
        return total
    }
}

public struct LocalGitSummary: Codable, Hashable, Sendable {
    public var projectsByName: [String: LocalGitProjectStats]
    public var daysByDateKey: [String: LocalGitDayStats]
    public var recentCommits: [GitHubCommitItem]
    public var scannedRepoCount: Int
    public var scannedAt: Date

    public static let empty = LocalGitSummary(
        projectsByName: [:],
        daysByDateKey: [:],
        recentCommits: [],
        scannedRepoCount: 0,
        scannedAt: .distantPast
    )

    public init(
        projectsByName: [String: LocalGitProjectStats],
        daysByDateKey: [String: LocalGitDayStats],
        recentCommits: [GitHubCommitItem] = [],
        scannedRepoCount: Int,
        scannedAt: Date = Date()
    ) {
        self.projectsByName = projectsByName
        self.daysByDateKey = daysByDateKey
        self.recentCommits = recentCommits
        self.scannedRepoCount = scannedRepoCount
        self.scannedAt = scannedAt
    }

    public func stats(for date: Date, calendar: Calendar = .current) -> LocalGitDayStats? {
        daysByDateKey[GitHubActivitySnapshot.dateKey(for: date, calendar: calendar)]
    }

    /// Resolves the matching local git repository preferring exact `repoRoot` path containment
    /// before falling back to `projectsByName` lookup (handles multiple repos sharing a directory basename).
    public func project(matchingProjectPath path: String?, projectName: String) -> LocalGitProjectStats? {
        if let rawPath = path, !rawPath.isEmpty {
            let normPath = (rawPath as NSString).standardizingPath
            var bestMatch: LocalGitProjectStats? = nil
            for proj in projectsByName.values {
                let normRoot = (proj.repoRoot as NSString).standardizingPath
                if normPath == normRoot || normPath.hasPrefix(normRoot + "/") {
                    if bestMatch == nil || normRoot.count > bestMatch!.repoRoot.count {
                        bestMatch = proj
                    }
                }
            }
            if let bestMatch { return bestMatch }
        }
        if let direct = projectsByName[projectName] {
            return direct
        }
        return projectsByName.values.first {
            URL(fileURLWithPath: $0.repoRoot).lastPathComponent == projectName
        }
    }

    public func totals(
        in timeRange: UsageTimeRange,
        customRange: CustomDateRange? = nil,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> LocalGitDayStats {
        let startKey = timeRange.startDate(relativeTo: referenceDate, calendar: calendar, customRange: customRange)
            .map { GitHubActivitySnapshot.dateKey(for: $0, calendar: calendar) }
        let endDay = timeRange.inclusiveEndDay(relativeTo: referenceDate, calendar: calendar, customRange: customRange)
        let endKey = GitHubActivitySnapshot.dateKey(for: endDay, calendar: calendar)

        var total = LocalGitDayStats(dateKey: "")
        for day in daysByDateKey.values {
            if let startKey, day.dateKey < startKey { continue }
            if day.dateKey > endKey { continue }
            total += day
        }
        return total
    }
}

// MARK: - Local Git Scanner

public enum LocalGitScanner {
    /// Scans unique `.git` repositories associated with the user's indexed sessions over the past 365 days.
    public static func scan(projectPaths: [String], daysBack: Int = 365) async -> LocalGitSummary {
        let uniqueRoots = discoverGitRoots(from: projectPaths)
        guard !uniqueRoots.isEmpty else { return .empty }

        let scannedProjects: [LocalGitProjectStats] = await withTaskGroup(of: LocalGitProjectStats?.self) { group in
            for root in uniqueRoots {
                group.addTask {
                    scanRepository(at: root, daysBack: daysBack)
                }
            }
            var items: [LocalGitProjectStats] = []
            for await item in group {
                if let item { items.append(item) }
            }
            return items
        }

        var projectsByName: [String: LocalGitProjectStats] = [:]
        var mergedDays: [String: LocalGitDayStats] = [:]
        var allRecentCommits: [GitHubCommitItem] = []

        // Detect repos sharing the same directory basename (e.g. ~/work/app vs ~/personal/app)
        // and disambiguate keys as `<parent>/<basename>` (or full path) so no scanned repo is dropped.
        var nameCounts: [String: Int] = [:]
        for proj in scannedProjects {
            nameCounts[proj.projectName, default: 0] += 1
        }

        for var proj in scannedProjects.sorted(by: { $0.repoRoot < $1.repoRoot }) {
            var key = proj.projectName
            if (nameCounts[proj.projectName] ?? 0) > 1 {
                let parent = URL(fileURLWithPath: proj.repoRoot).deletingLastPathComponent().lastPathComponent
                let candidate = parent.isEmpty || parent == "/" ? proj.repoRoot : "\(parent)/\(proj.projectName)"
                key = projectsByName[candidate] == nil ? candidate : proj.repoRoot
                proj.projectName = key
            }
            projectsByName[key] = proj
            allRecentCommits.append(contentsOf: proj.recentCommits)
            for (dateKey, day) in proj.daysByDateKey {
                var acc = mergedDays[dateKey] ?? LocalGitDayStats(dateKey: dateKey)
                acc += day
                mergedDays[dateKey] = acc
            }
        }
        allRecentCommits.sort { $0.committedAt > $1.committedAt }

        return LocalGitSummary(
            projectsByName: projectsByName,
            daysByDateKey: mergedDays,
            recentCommits: Array(allRecentCommits.prefix(30)),
            scannedRepoCount: scannedProjects.count,
            scannedAt: Date()
        )
    }

    public static func discoverGitRoots(from projectPaths: [String]) -> [String] {
        let fm = FileManager.default
        var roots = Set<String>()
        for raw in projectPaths {
            guard !raw.isEmpty else { continue }
            var current = URL(fileURLWithPath: raw)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: current.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue { current = current.deletingLastPathComponent() }

            for _ in 0..<5 {
                let p = current.path
                if p == "/" || p == "/Users" || p == NSHomeDirectory() { break }
                if fm.fileExists(atPath: current.appendingPathComponent(".git").path) {
                    roots.insert(p)
                    break
                }
                let parent = current.deletingLastPathComponent()
                if parent.path == p { break }
                current = parent
            }
        }
        return Array(roots).sorted()
    }

    /// Parses a git remote URL (SSH or HTTPS) into `(httpsURL, "owner/repo")`.
    public static func parseGitHubRemote(_ raw: String) -> (url: String, slug: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var pathPart: String?
        if trimmed.hasPrefix("git@github.com:") {
            pathPart = String(trimmed.dropFirst("git@github.com:".count))
        } else if let range = trimmed.range(of: "github.com/") {
            pathPart = String(trimmed[range.upperBound...])
        } else if let range = trimmed.range(of: "github.com:") {
            pathPart = String(trimmed[range.upperBound...])
        }
        guard var slug = pathPart else { return nil }
        if slug.hasSuffix(".git") {
            slug = String(slug.dropLast(4))
        }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = slug.split(separator: "/")
        guard parts.count >= 2 else { return nil }
        let normalizedSlug = "\(parts[0])/\(parts[1])"
        return ("https://github.com/\(normalizedSlug)", normalizedSlug)
    }

    /// Parses output of `git log --format=__COMMIT__%ad --date=short --numstat`.
    public static func parseNumstatLog(_ output: String) -> [String: LocalGitDayStats] {
        var result: [String: LocalGitDayStats] = [:]
        var currentDateKey: String? = nil

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("__COMMIT__") {
                let dateKey = String(line.dropFirst("__COMMIT__".count)).trimmingCharacters(in: .whitespaces)
                if dateKey.count == 10 {
                    currentDateKey = dateKey
                    var entry = result[dateKey] ?? LocalGitDayStats(dateKey: dateKey)
                    entry.commits += 1
                    result[dateKey] = entry
                } else {
                    currentDateKey = nil
                }
                continue
            }
            guard let dateKey = currentDateKey else { continue }
            let cols = line.split(separator: "\t")
            guard cols.count >= 2,
                  let added = Int(cols[0]),
                  let deleted = Int(cols[1]) else { continue }
            var entry = result[dateKey] ?? LocalGitDayStats(dateKey: dateKey)
            entry.additions += added
            entry.deletions += deleted
            result[dateKey] = entry
        }
        return result
    }

    private static func scanRepository(at root: String, daysBack: Int) -> LocalGitProjectStats? {
        let projectName = ParserUtilities.projectName(from: root)
        let branch = runProcess("/usr/bin/git", args: ["-C", root, "rev-parse", "--abbrev-ref", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let statusOut = runProcess("/usr/bin/git", args: ["-C", root, "status", "--porcelain"], timeoutSeconds: 3.0) ?? ""
        let dirtyCount = statusOut.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        let remoteRaw = runProcess("/usr/bin/git", args: ["-C", root, "remote", "get-url", "origin"])
        let parsedRemote = remoteRaw.flatMap { parseGitHubRemote($0) }

        let logOutput = runProcess(
            "/usr/bin/git",
            args: [
                "-C", root,
                "log",
                "--since=\(daysBack).days.ago",
                "--no-merges",
                "--date=short",
                "--format=__COMMIT__%ad",
                "--numstat"
            ]
        ) ?? ""
        let days = parseNumstatLog(logOutput)

        let recentOut = runProcess(
            "/usr/bin/git",
            args: [
                "-C", root,
                "log",
                "-n", "12",
                "--no-merges",
                "--format=__META__%H\u{1F}%aI\u{1F}%s",
                "--numstat"
            ]
        ) ?? ""
        let recentCommits = parseRecentCommitsLog(
            recentOut,
            repoLabel: parsedRemote?.slug ?? projectName,
            remoteGitHubURL: parsedRemote?.url,
            repoRoot: root
        )

        return LocalGitProjectStats(
            projectName: projectName,
            repoRoot: root,
            currentBranch: (branch?.isEmpty == false && branch != "HEAD") ? branch : nil,
            dirtyFileCount: dirtyCount,
            remoteGitHubURL: parsedRemote?.url,
            remoteRepoSlug: parsedRemote?.slug,
            daysByDateKey: days,
            recentCommits: recentCommits
        )
    }

    public static func parseRecentCommitsLog(
        _ output: String,
        repoLabel: String,
        remoteGitHubURL: String?,
        repoRoot: String
    ) -> [GitHubCommitItem] {
        var items: [GitHubCommitItem] = []
        var current: GitHubCommitItem? = nil

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("__META__") {
                if let prev = current { items.append(prev) }
                let payload = String(line.dropFirst("__META__".count))
                let parts = payload.split(separator: "\u{1F}", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count >= 3 else {
                    current = nil
                    continue
                }
                let sha = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let date = ParserUtilities.parseDate(String(parts[1])) ?? Date()
                let msg = String(parts[2]).trimmingCharacters(in: .whitespaces)
                let url = remoteGitHubURL.map { "\($0)/commit/\(sha)" } ?? ""
                current = GitHubCommitItem(
                    sha: sha,
                    message: msg,
                    repoNameWithOwner: repoLabel,
                    url: url,
                    committedAt: date,
                    additions: 0,
                    deletions: 0,
                    isLocalOnly: remoteGitHubURL == nil,
                    localRepoRoot: repoRoot
                )
            } else if var active = current {
                let cols = line.split(separator: "\t")
                if cols.count >= 2, let a = Int(cols[0]), let d = Int(cols[1]) {
                    active.additions = (active.additions ?? 0) + a
                    active.deletions = (active.deletions ?? 0) + d
                    current = active
                }
            }
        }
        if let last = current { items.append(last) }
        return items
    }

    fileprivate static func runProcess(
        _ executable: String,
        args: [String],
        stdinText: String? = nil,
        extraEnv: [String: String] = [:],
        timeoutSeconds: Double = 5.0
    ) -> String? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args

        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "\(NSHomeDirectory())/.local/bin"]
        var pathParts = basePath.split(separator: ":").map(String.init)
        for p in extraPaths where !pathParts.contains(p) {
            pathParts.insert(p, at: 0)
        }
        env["PATH"] = pathParts.joined(separator: ":")
        for (k, v) in extraEnv { env[k] = v }
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        if let stdinText {
            let inPipe = Pipe()
            proc.standardInput = inPipe
            do {
                try proc.run()
            } catch {
                return nil
            }
            if let data = stdinText.data(using: .utf8) {
                try? inPipe.fileHandleForWriting.write(contentsOf: data)
            }
            try? inPipe.fileHandleForWriting.close()
        } else {
            do {
                try proc.run()
            } catch {
                return nil
            }
        }

        // Drain stdout & stderr concurrently to prevent 64KB pipe buffer deadlocks on large repos
        final class DataBox: @unchecked Sendable { var data = Data() }
        let outBox = DataBox()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            _ = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let waitSem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            proc.waitUntilExit()
            group.wait()
            waitSem.signal()
        }

        if waitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            if proc.isRunning {
                proc.terminate()
                let pid = proc.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                    if proc.isRunning {
                        kill(pid, SIGKILL)
                    }
                }
            }
            return nil
        }

        guard !proc.isRunning && proc.terminationStatus == 0 else { return nil }
        return String(data: outBox.data, encoding: .utf8)
    }
}

// MARK: - Local Private Token Storage (0600, Zero Keychain Prompts)

/// Stores the GitHub Personal Access Token in a user-private (`0600`) file inside
/// `~/Library/Application Support/Retoken/`, avoiding macOS Login Keychain ACL
/// password prompts triggered whenever an ad-hoc signed local build is recompiled.
public enum KeychainTokenStore {
    public static var defaultTokenURL: URL {
        AppStoragePaths.appSupportDirectory()
            .appendingPathComponent("github-token")
    }

    @discardableResult
    public static func saveToken(_ token: String, to fileURL: URL? = nil) -> Bool {
        let url = fileURL ?? defaultTokenURL
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteToken(at: url)
        }
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            guard let data = trimmed.data(using: .utf8) else { return false }
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    public static func loadToken(from fileURL: URL? = nil) -> String? {
        let url = fileURL ?? defaultTokenURL
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    public static func deleteToken(at fileURL: URL? = nil) -> Bool {
        let url = fileURL ?? defaultTokenURL
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - GitHub API & Public Contributions Client

public enum GitHubClientError: LocalizedError, Sendable {
    case missingCredentials
    case unauthorized
    case userNotFound(String)
    case networkError(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "请先填写 GitHub 用户名或导入 Token"
        case .unauthorized:
            return "GitHub Token 无效或缺少 read:user 权限"
        case .userNotFound(let name):
            return "未找到 GitHub 用户「\(name)」"
        case .networkError(let msg):
            return "网络请求失败：\(msg)"
        case .invalidResponse:
            return "无法解析 GitHub 返回的贡献数据"
        }
    }
}

public actor GitHubClient {
    private let cacheURL: URL

    public init(cacheURL: URL? = nil) {
        if let cacheURL {
            self.cacheURL = cacheURL
        } else {
            self.cacheURL = AppStoragePaths.cachesDirectory()
                .appendingPathComponent("github-activity-v4.json")
        }
    }

    public func loadCachedSnapshot() -> GitHubActivitySnapshot? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GitHubActivitySnapshot.self, from: data)
    }

    public func clearCache() {
        try? FileManager.default.removeItem(at: cacheURL)
    }

    private func saveCache(_ snapshot: GitHubActivitySnapshot) {
        let dir = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    public struct DetectedLocalAuth: Hashable, Sendable {
        public var token: String?
        public var username: String?
        public var sourceName: String?

        public init(token: String? = nil, username: String? = nil, sourceName: String? = nil) {
            self.token = token
            self.username = username
            self.sourceName = sourceName
        }
    }

    /// Detects GitHub authentication from local developer tools in priority order:
    /// 1. GitHub CLI (`gh auth token`, searching common paths + login shell PATH)
    /// 2. `~/.config/gh/hosts.yml`
    /// 3. Native macOS Git Credential Keychain (`git credential fill` for `github.com`, non-interactive)
    /// 4. Fallback username hint from `git config --global github.user` or local Git repo GitHub remotes
    public static func detectLocalAuth(knownProjectPaths: [String] = []) -> DetectedLocalAuth {
        // 1. Try gh CLI directly
        if let token = detectGHCLIToken() {
            let user = parseGHHostsYAML(loadGHHostsYAML() ?? "").username
            return DetectedLocalAuth(token: token, username: user, sourceName: "gh CLI")
        }

        // 2. Try ~/.config/gh/hosts.yml (may hold oauth_token or at least username)
        var fallbackUser: String? = nil
        if let yaml = loadGHHostsYAML() {
            let parsed = parseGHHostsYAML(yaml)
            if let token = parsed.token, !token.isEmpty {
                return DetectedLocalAuth(token: token, username: parsed.username, sourceName: "gh 配置文件")
            }
            if let u = parsed.username, !u.isEmpty {
                fallbackUser = u
            }
        }

        // 3. Try macOS Git Credential Helper (git-credential-osxkeychain) without prompting
        if let credOutput = LocalGitScanner.runProcess(
            "/usr/bin/git",
            args: ["credential", "fill"],
            stdinText: "protocol=https\nhost=github.com\n\n",
            extraEnv: ["GIT_TERMINAL_PROMPT": "0", "GCM_INTERACTIVE": "never"],
            timeoutSeconds: 4.0
        ) {
            let parsed = parseGitCredentialOutput(credOutput)
            if let password = parsed.password, !password.isEmpty {
                return DetectedLocalAuth(token: password, username: parsed.username ?? fallbackUser, sourceName: "本机 Git Keychain 凭证")
            }
            if fallbackUser == nil, let u = parsed.username, !u.isEmpty {
                fallbackUser = u
            }
        }

        // 4. Fallback: infer GitHub username from git config or local project remotes (works for public contributions!)
        if fallbackUser == nil,
           let cfgUser = LocalGitScanner.runProcess("/usr/bin/git", args: ["config", "--global", "github.user"])?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !cfgUser.isEmpty {
            fallbackUser = cfgUser
        }

        if fallbackUser == nil {
            let roots = LocalGitScanner.discoverGitRoots(from: knownProjectPaths)
            var ownerCounts: [String: Int] = [:]
            for root in roots {
                if let remote = LocalGitScanner.runProcess("/usr/bin/git", args: ["-C", root, "remote", "get-url", "origin"]),
                   let parsed = LocalGitScanner.parseGitHubRemote(remote),
                   let owner = parsed.slug.split(separator: "/").first {
                    ownerCounts[String(owner), default: 0] += 1
                }
            }
            if let topOwner = ownerCounts.max(by: { $0.value < $1.value })?.key {
                fallbackUser = topOwner
            }
        }

        if let fallbackUser {
            return DetectedLocalAuth(token: nil, username: fallbackUser, sourceName: "本地 Git 配置")
        }
        return DetectedLocalAuth()
    }

    /// Reads the active auth token from locally installed GitHub CLI (`gh auth token`), if available.
    public static func detectGHCLIToken() -> String? {
        var candidates = [
            "/opt/homebrew/bin/gh",
            "/usr/local/bin/gh",
            "/usr/bin/gh",
            "/opt/local/bin/gh",
            "\(NSHomeDirectory())/.local/bin/gh",
            "\(NSHomeDirectory())/.nix-profile/bin/gh"
        ]
        if let shellPath = LocalGitScanner.runProcess("/bin/zsh", args: ["-lc", "command -v gh"], timeoutSeconds: 3.0)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !shellPath.isEmpty,
           !candidates.contains(shellPath) {
            candidates.insert(shellPath, at: 0)
        }
        for bin in candidates where FileManager.default.isExecutableFile(atPath: bin) {
            if let out = LocalGitScanner.runProcess(bin, args: ["auth", "token"], timeoutSeconds: 4.0) {
                let token = out.trimmingCharacters(in: .whitespacesAndNewlines)
                if !token.isEmpty { return token }
            }
        }
        return nil
    }

    private static func loadGHHostsYAML() -> String? {
        let paths = [
            "\(NSHomeDirectory())/.config/gh/hosts.yml",
            "\(NSHomeDirectory())/Library/Application Support/gh/hosts.yml"
        ]
        for p in paths {
            if let content = try? String(contentsOfFile: p, encoding: .utf8), !content.isEmpty {
                return content
            }
        }
        return nil
    }

    public static func parseGHHostsYAML(_ yaml: String) -> (username: String?, token: String?) {
        var inGitHubSection = false
        var username: String? = nil
        var token: String? = nil
        for rawLine in yaml.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                inGitHubSection = trimmed.hasPrefix("github.com:")
                continue
            }
            guard inGitHubSection else { continue }
            if trimmed.hasPrefix("user:") {
                let val = String(trimmed.dropFirst("user:".count)).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !val.isEmpty { username = val }
            } else if trimmed.hasPrefix("oauth_token:") {
                let val = String(trimmed.dropFirst("oauth_token:".count)).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !val.isEmpty { token = val }
            }
        }
        return (username, token)
    }

    public static func parseGitCredentialOutput(_ output: String) -> (username: String?, password: String?) {
        var username: String? = nil
        var password: String? = nil
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("username=") {
                let v = String(line.dropFirst("username=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { username = v }
            } else if line.hasPrefix("password=") {
                let v = String(line.dropFirst("password=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { password = v }
            }
        }
        return (username, password)
    }

    /// Fetches 52-week GitHub contribution calendar:
    /// - Uses official GitHub GraphQL API when `token` is provided (supports private contributions + exact PR/Commit/Review stats).
    /// - Falls back to GitHub public contributions endpoint when only `username` is provided.
    public func fetchActivity(username: String, token: String?) async throws -> GitHubActivitySnapshot {
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanToken = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let snapshot: GitHubActivitySnapshot
        if !cleanToken.isEmpty {
            snapshot = try await fetchViaGraphQL(username: cleanUser.isEmpty ? nil : cleanUser, token: cleanToken)
        } else if !cleanUser.isEmpty {
            snapshot = try await fetchPublicContributions(username: cleanUser)
        } else {
            throw GitHubClientError.missingCredentials
        }

        saveCache(snapshot)
        return snapshot
    }

    private func fetchViaGraphQL(username: String?, token: String) async throws -> GitHubActivitySnapshot {
        let now = Date()
        let cal = Calendar.current
        let fromDate = cal.date(byAdding: .day, value: -365, to: now) ?? now
        let iso = ISO8601DateFormatter()
        let fromISO = iso.string(from: fromDate)
        let toISO = iso.string(from: now)

        let repoNodeFields = """
        nameWithOwner
        description
        url
        isPrivate
        stargazerCount
        forkCount
        pushedAt
        owner {
          __typename
          login
          avatarUrl
          url
        }
        primaryLanguage { name color }
        issues(states: OPEN) { totalCount }
        pullRequests(states: OPEN) { totalCount }
        defaultBranchRef {
          target {
            ... on Commit {
              history(first: 4) {
                nodes {
                  oid
                  messageHeadline
                  committedDate
                  additions
                  deletions
                  commitUrl
                  author { user { login } }
                }
              }
            }
          }
        }
        """

        let userFields = """
        login
        name
        avatarUrl
        bio
        followers { totalCount }
        contributionsCollection(from: $from, to: $to) {
          totalCommitContributions
          totalPullRequestContributions
          totalPullRequestReviewContributions
          totalIssueContributions
          restrictedContributionsCount
          contributionCalendar {
            totalContributions
            weeks {
              contributionDays {
                date
                contributionCount
                contributionLevel
              }
            }
          }
        }
        organizations(first: 15) {
          nodes {
            login
            name
            avatarUrl
            url
            repositories(first: 8, orderBy: {field: PUSHED_AT, direction: DESC}) {
              nodes {
                \(repoNodeFields)
              }
            }
          }
        }
        repositories(first: 20, orderBy: {field: PUSHED_AT, direction: DESC}, affiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER]) {
          nodes {
            \(repoNodeFields)
          }
        }
        repositoriesContributedTo(first: 10, orderBy: {field: PUSHED_AT, direction: DESC}, contributionTypes: [COMMIT, PULL_REQUEST, REPOSITORY], includeUserRepositories: true) {
          nodes {
            \(repoNodeFields)
          }
        }
        """

        // Always try `viewer` first when a Token is present so private organizations & org memberships are unlocked;
        // if the user explicitly requested a DIFFERENT login than viewer, query `user(login:)`.
        var variables: [String: Any] = ["from": fromISO, "to": toISO]
        let viewerQuery = """
        query($from: DateTime!, $to: DateTime!) {
          viewer {
            \(userFields)
          }
        }
        """

        var snapshot: GitHubActivitySnapshot
        var isViewerQuery = true
        if let viewerData = try? await executeGraphQL(query: viewerQuery, variables: variables, token: token),
           let viewerSnap = try? Self.parseGraphQLResponse(viewerData, requestedUsername: username) {
            if let requested = username, !requested.isEmpty,
               requested.caseInsensitiveCompare(viewerSnap.username) != .orderedSame {
                isViewerQuery = false
                variables["login"] = requested
                let userQuery = """
                query($login: String!, $from: DateTime!, $to: DateTime!) {
                  user(login: $login) {
                    \(userFields)
                  }
                }
                """
                let uData = try await executeGraphQL(query: userQuery, variables: variables, token: token)
                snapshot = try Self.parseGraphQLResponse(uData, requestedUsername: requested, includesPrivate: false)
            } else {
                snapshot = viewerSnap
            }
        } else {
            // Lean core GraphQL fallback for minimal `read:user` tokens without repo/org scopes
            let coreFields = """
            login
            name
            avatarUrl
            bio
            followers { totalCount }
            contributionsCollection(from: $from, to: $to) {
              totalCommitContributions
              totalPullRequestContributions
              totalPullRequestReviewContributions
              totalIssueContributions
              restrictedContributionsCount
              contributionCalendar {
                totalContributions
                weeks {
                  contributionDays {
                    date
                    contributionCount
                    contributionLevel
                  }
                }
              }
            }
            """
            let leanQuery: String
            if let username, !username.isEmpty {
                isViewerQuery = false
                variables["login"] = username
                leanQuery = "query($login: String!, $from: DateTime!, $to: DateTime!) { user(login: $login) { \(coreFields) } }"
            } else {
                isViewerQuery = true
                leanQuery = "query($from: DateTime!, $to: DateTime!) { viewer { \(coreFields) } }"
            }
            let leanData = try await executeGraphQL(query: leanQuery, variables: variables, token: token)
            snapshot = try Self.parseGraphQLResponse(leanData, requestedUsername: username, includesPrivate: isViewerQuery)
            snapshot.scopeLimited = true
        }

        // Always ensure organization repos are enriched via REST whenever orgs are missing, scope-limited,
        // or any discovered organization has 0 repos present in `recentRepos` (common when GraphQL omits org repo edges).
        let orgsMissingRepos = snapshot.organizations.contains { org in
            !snapshot.recentRepos.contains { $0.ownerLogin.caseInsensitiveCompare(org.login) == .orderedSame }
        }
        if snapshot.organizations.isEmpty || snapshot.scopeLimited || orgsMissingRepos {
            await enrichWithOrgsAndReposREST(snapshot: &snapshot, token: token, isViewer: isViewerQuery)
        }

        // Secondary resilient query for Open PRs + Review-Requested PRs with CI status
        if let prBundle = try? await fetchPRsViaGraphQL(login: snapshot.username, token: token) {
            snapshot.openPRs = prBundle.authored
            snapshot.reviewRequestedPRs = prBundle.reviewRequested
        }
        return snapshot
    }

    private func fetchPRsViaGraphQL(login: String, token: String) async throws -> (authored: [GitHubPRItem], reviewRequested: [GitHubPRItem]) {
        let prFields = """
        ... on PullRequest {
          number
          title
          url
          isDraft
          updatedAt
          reviewDecision
          additions
          deletions
          author { login }
          repository { nameWithOwner }
          commits(last: 1) {
            nodes {
              commit {
                statusCheckRollup { state }
              }
            }
          }
        }
        """
        let query = """
        query($authoredQ: String!, $reviewQ: String!) {
          authored: search(query: $authoredQ, type: ISSUE, first: 15) {
            nodes { \(prFields) }
          }
          reviewRequested: search(query: $reviewQ, type: ISSUE, first: 15) {
            nodes { \(prFields) }
          }
        }
        """
        let variables: [String: Any] = [
            "authoredQ": "is:pr is:open author:\(login) sort:updated-desc",
            "reviewQ": "is:pr is:open review-requested:\(login) sort:updated-desc"
        ]
        let data = try await executeGraphQL(query: query, variables: variables, token: token)
        return Self.parseGraphQLPRSearchResponse(data)
    }

    private func executeGraphQL(query: String, variables: [String: Any], token: String) async throws -> Data {
        var req = URLRequest(url: URL(string: "https://api.github.com/graphql")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw GitHubClientError.networkError(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw GitHubClientError.unauthorized
            }
            guard (200..<300).contains(http.statusCode) else {
                throw GitHubClientError.networkError("HTTP \(http.statusCode)")
            }
        }
        return data
    }

    public static func parseGraphQLResponse(
        _ data: Data,
        requestedUsername: String? = nil,
        includesPrivate: Bool = true,
        referenceDate: Date = Date()
    ) throws -> GitHubActivitySnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any] else {
            throw GitHubClientError.invalidResponse
        }

        let userObj = (dataObj["user"] as? [String: Any]) ?? (dataObj["viewer"] as? [String: Any])
        guard let userObj else {
            throw GitHubClientError.userNotFound(requestedUsername ?? "")
        }

        let login = (userObj["login"] as? String) ?? (requestedUsername ?? "GitHub")
        let name = userObj["name"] as? String
        let avatarURL = userObj["avatarUrl"] as? String
        let bio = userObj["bio"] as? String
        let followers = (userObj["followers"] as? [String: Any]).map { ParserUtilities.intValue($0["totalCount"]) } ?? 0

        guard let collection = userObj["contributionsCollection"] as? [String: Any],
              let calendarObj = collection["contributionCalendar"] as? [String: Any],
              let weeks = calendarObj["weeks"] as? [[String: Any]] else {
            throw GitHubClientError.invalidResponse
        }

        var days: [String: GitHubContributionDay] = [:]
        for week in weeks {
            guard let weekDays = week["contributionDays"] as? [[String: Any]] else { continue }
            for day in weekDays {
                guard let dateKey = day["date"] as? String else { continue }
                let count = ParserUtilities.intValue(day["contributionCount"])
                let levelStr = (day["contributionLevel"] as? String) ?? "NONE"
                let level: Int
                switch levelStr {
                case "FIRST_QUARTILE": level = 1
                case "SECOND_QUARTILE": level = 2
                case "THIRD_QUARTILE": level = 3
                case "FOURTH_QUARTILE": level = 4
                default: level = count > 0 ? 1 : 0
                }
                days[dateKey] = GitHubContributionDay(dateKey: dateKey, count: count, level: level)
            }
        }

        // Parse organizations, personal repos, contributed repos, and org repos (deduplicated & sorted by push date)
        var orgsByKey: [String: GitHubOrganizationItem] = [:]
        var reposByKey: [String: GitHubRepoItem] = [:]
        var commits: [GitHubCommitItem] = []
        var seenCommitShas = Set<String>()

        func ingestRepoNode(_ r: [String: Any], recordOwnerOrg: Bool = true) {
            guard let nwo = r["nameWithOwner"] as? String,
                  let url = r["url"] as? String else { return }
            let key = nwo.lowercased()
            let langObj = r["primaryLanguage"] as? [String: Any]
            let openIssues = (r["issues"] as? [String: Any]).map { ParserUtilities.intValue($0["totalCount"]) } ?? 0
            let openPRs = (r["pullRequests"] as? [String: Any]).map { ParserUtilities.intValue($0["totalCount"]) } ?? 0

            if recordOwnerOrg,
               let ownerObj = r["owner"] as? [String: Any],
               (ownerObj["__typename"] as? String) == "Organization",
               let orgLogin = ownerObj["login"] as? String,
               orgsByKey[orgLogin.lowercased()] == nil {
                orgsByKey[orgLogin.lowercased()] = GitHubOrganizationItem(
                    login: orgLogin,
                    name: nil,
                    avatarURL: ownerObj["avatarUrl"] as? String,
                    url: (ownerObj["url"] as? String) ?? "https://github.com/\(orgLogin)"
                )
            }

            if reposByKey[key] == nil {
                reposByKey[key] = GitHubRepoItem(
                    nameWithOwner: nwo,
                    description: r["description"] as? String,
                    url: url,
                    isPrivate: (r["isPrivate"] as? Bool) ?? false,
                    primaryLanguage: langObj?["name"] as? String,
                    primaryLanguageColorHex: langObj?["color"] as? String,
                    stargazerCount: ParserUtilities.intValue(r["stargazerCount"]),
                    forkCount: ParserUtilities.intValue(r["forkCount"]),
                    openIssueCount: openIssues,
                    openPRCount: openPRs,
                    pushedAt: ParserUtilities.parseDate(r["pushedAt"])
                )
            }

            if let branchRef = r["defaultBranchRef"] as? [String: Any],
               let target = branchRef["target"] as? [String: Any],
               let history = target["history"] as? [String: Any],
               let commitNodes = history["nodes"] as? [[String: Any]] {
                for c in commitNodes {
                    guard let oid = c["oid"] as? String,
                          let headline = c["messageHeadline"] as? String,
                          !seenCommitShas.contains(oid) else { continue }
                    if let authorObj = c["author"] as? [String: Any],
                       let authorUser = authorObj["user"] as? [String: Any],
                       let authorLogin = authorUser["login"] as? String,
                       authorLogin.caseInsensitiveCompare(login) != .orderedSame {
                        continue
                    }
                    seenCommitShas.insert(oid)
                    commits.append(
                        GitHubCommitItem(
                            sha: oid,
                            message: headline,
                            repoNameWithOwner: nwo,
                            url: (c["commitUrl"] as? String) ?? "\(url)/commit/\(oid)",
                            committedAt: ParserUtilities.parseDate(c["committedDate"]) ?? referenceDate,
                            additions: c["additions"].map { ParserUtilities.intValue($0) },
                            deletions: c["deletions"].map { ParserUtilities.intValue($0) },
                            isLocalOnly: false
                        )
                    )
                }
            }
        }

        if let orgsObj = userObj["organizations"] as? [String: Any],
           let orgNodes = orgsObj["nodes"] as? [[String: Any]] {
            for org in orgNodes {
                guard let orgLogin = org["login"] as? String else { continue }
                orgsByKey[orgLogin.lowercased()] = GitHubOrganizationItem(
                    login: orgLogin,
                    name: org["name"] as? String,
                    avatarURL: org["avatarUrl"] as? String,
                    url: (org["url"] as? String) ?? "https://github.com/\(orgLogin)"
                )
                if let orgReposObj = org["repositories"] as? [String: Any],
                   let orgRepoNodes = orgReposObj["nodes"] as? [[String: Any]] {
                    for r in orgRepoNodes { ingestRepoNode(r, recordOwnerOrg: true) }
                }
            }
        }
        if let reposObj = userObj["repositories"] as? [String: Any],
           let repoNodes = reposObj["nodes"] as? [[String: Any]] {
            for r in repoNodes { ingestRepoNode(r, recordOwnerOrg: true) }
        }
        if let contribObj = userObj["repositoriesContributedTo"] as? [String: Any],
           let contribNodes = contribObj["nodes"] as? [[String: Any]] {
            for r in contribNodes { ingestRepoNode(r, recordOwnerOrg: false) }
        }

        let organizations = Array(orgsByKey.values).sorted {
            $0.login.localizedCaseInsensitiveCompare($1.login) == .orderedAscending
        }

        let repos = reposByKey.values.sorted { lhs, rhs in
            (lhs.pushedAt ?? .distantPast) > (rhs.pushedAt ?? .distantPast)
        }
        commits.sort { $0.committedAt > $1.committedAt }

        let total = ParserUtilities.intValue(calendarObj["totalContributions"])
        let commitTotal = ParserUtilities.intValue(collection["totalCommitContributions"])
        let prs = ParserUtilities.intValue(collection["totalPullRequestContributions"])
        let reviews = ParserUtilities.intValue(collection["totalPullRequestReviewContributions"])
        let issues = ParserUtilities.intValue(collection["totalIssueContributions"])
        let streaks = GitHubActivitySnapshot.computeStreaks(daysByDateKey: days, referenceDate: referenceDate)

        return GitHubActivitySnapshot(
            username: login,
            displayName: name,
            avatarURL: avatarURL,
            bio: bio,
            followersCount: followers,
            includesPrivate: includesPrivate,
            totalContributions: total,
            totalCommitContributions: commitTotal,
            totalPRContributions: prs,
            totalReviewContributions: reviews,
            totalIssueContributions: issues,
            currentStreakDays: streaks.current,
            longestStreakDays: streaks.longest,
            daysByDateKey: days,
            organizations: organizations,
            recentRepos: Array(repos.prefix(48)),
            recentCommits: Array(commits.prefix(30)),
            fetchedAt: referenceDate
        )
    }

    public static func parseGraphQLPRSearchResponse(_ data: Data) -> (authored: [GitHubPRItem], reviewRequested: [GitHubPRItem]) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any] else {
            return ([], [])
        }

        func decodeNodes(_ key: String, category: GitHubPRCategory) -> [GitHubPRItem] {
            guard let block = dataObj[key] as? [String: Any],
                  let nodes = block["nodes"] as? [[String: Any]] else { return [] }
            return nodes.compactMap { pr in
                guard let number = pr["number"] as? Int,
                      let title = pr["title"] as? String,
                      let url = pr["url"] as? String,
                      let repoObj = pr["repository"] as? [String: Any],
                      let nwo = repoObj["nameWithOwner"] as? String else { return nil }
                let authorLogin = ((pr["author"] as? [String: Any])?["login"] as? String) ?? "unknown"
                let isDraft = (pr["isDraft"] as? Bool) ?? false
                let updatedAt = ParserUtilities.parseDate(pr["updatedAt"]) ?? Date()
                let reviewDecision = pr["reviewDecision"] as? String
                let additions = ParserUtilities.intValue(pr["additions"])
                let deletions = ParserUtilities.intValue(pr["deletions"])

                var ciState: GitHubCIState = .unknown
                if let commitsObj = pr["commits"] as? [String: Any],
                   let commitNodes = commitsObj["nodes"] as? [[String: Any]],
                   let lastCommit = commitNodes.first?["commit"] as? [String: Any],
                   let rollup = lastCommit["statusCheckRollup"] as? [String: Any],
                   let rawState = (rollup["state"] as? String)?.uppercased() {
                    switch rawState {
                    case "SUCCESS": ciState = .success
                    case "FAILURE", "ERROR": ciState = .failure
                    case "PENDING", "EXPECTED": ciState = .pending
                    default: ciState = .unknown
                    }
                }

                return GitHubPRItem(
                    number: number,
                    title: title,
                    repoNameWithOwner: nwo,
                    url: url,
                    authorLogin: authorLogin,
                    isDraft: isDraft,
                    updatedAt: updatedAt,
                    reviewDecision: reviewDecision,
                    ciState: ciState,
                    additions: additions,
                    deletions: deletions,
                    category: category
                )
            }
        }

        return (
            decodeNodes("authored", category: .authored),
            decodeNodes("reviewRequested", category: .reviewRequested)
        )
    }

    private func fetchPublicContributions(username: String) async throws -> GitHubActivitySnapshot {
        guard let encoded = username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://github.com/users/\(encoded)/contributions") else {
            throw GitHubClientError.userNotFound(username)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw GitHubClientError.networkError(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 {
                throw GitHubClientError.userNotFound(username)
            }
            guard (200..<300).contains(http.statusCode) else {
                throw GitHubClientError.networkError("HTTP \(http.statusCode)")
            }
        }

        guard let html = String(data: data, encoding: .utf8) else {
            throw GitHubClientError.invalidResponse
        }
        var snapshot = try Self.parsePublicContributionsHTML(html, username: username)

        // Opportunistically enrich with public REST profile, personal + organization repos, push events, and open PRs
        async let profileData = fetchRESTJSON("https://api.github.com/users/\(encoded)")
        async let eventsData = fetchRESTJSON("https://api.github.com/users/\(encoded)/events/public?per_page=30")
        async let prsData = fetchRESTJSON("https://api.github.com/search/issues?q=is:pr+is:open+author:\(encoded)&per_page=10")

        if let pData = await profileData,
           let obj = try? JSONSerialization.jsonObject(with: pData) as? [String: Any] {
            snapshot.displayName = obj["name"] as? String
            snapshot.avatarURL = obj["avatar_url"] as? String
            snapshot.bio = obj["bio"] as? String
            snapshot.followersCount = ParserUtilities.intValue(obj["followers"])
        }
        if let eData = await eventsData {
            snapshot.recentCommits = Self.parsePublicPushEventsJSON(eData)
        }
        if let prData = await prsData {
            snapshot.openPRs = Self.parsePublicPRSearchJSON(prData, defaultAuthor: username)
        }
        await enrichWithOrgsAndReposREST(snapshot: &snapshot, token: nil, isViewer: false)
        return snapshot
    }

    private func enrichWithOrgsAndReposREST(snapshot: inout GitHubActivitySnapshot, token: String?, isViewer: Bool) async {
        guard let encoded = snapshot.username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return }

        let useViewerEndpoints = (token != nil && isViewer)
        let reposEndpoint = useViewerEndpoints
            ? "https://api.github.com/user/repos?affiliation=owner,collaborator,organization_member&sort=pushed&per_page=50"
            : "https://api.github.com/users/\(encoded)/repos?sort=pushed&per_page=20"
        let orgsEndpoint = useViewerEndpoints
            ? "https://api.github.com/user/orgs?per_page=20"
            : "https://api.github.com/users/\(encoded)/orgs?per_page=20"

        async let userReposData = fetchRESTJSON(reposEndpoint, token: token)
        async let orgsData = fetchRESTJSON(orgsEndpoint, token: token)

        var orgMap = Dictionary(uniqueKeysWithValues: snapshot.organizations.map { ($0.login.lowercased(), $0) })

        // Fallback to public `/users/<login>/orgs` if `/user/orgs` failed or returned empty (e.g., missing `read:org`)
        var fetchedOrgs: [GitHubOrganizationItem] = []
        if let oData = await orgsData {
            fetchedOrgs = Self.parsePublicOrgsJSON(oData)
        }
        if fetchedOrgs.isEmpty && useViewerEndpoints,
           let pubOrgsData = await fetchRESTJSON("https://api.github.com/users/\(encoded)/orgs?per_page=15", token: token) {
            fetchedOrgs = Self.parsePublicOrgsJSON(pubOrgsData)
        }
        for org in fetchedOrgs where orgMap[org.login.lowercased()] == nil {
            orgMap[org.login.lowercased()] = org
        }

        // Also parse repos from `/user/repos` (or `/users/<login>/repos`) and extract Organization owners
        var repoMap = Dictionary(uniqueKeysWithValues: snapshot.recentRepos.map { ($0.nameWithOwner.lowercased(), $0) })
        if let uData = await userReposData {
            for r in Self.parsePublicReposJSON(uData) where repoMap[r.nameWithOwner.lowercased()] == nil {
                repoMap[r.nameWithOwner.lowercased()] = r
            }
            for org in Self.extractOrganizationsFromReposJSON(uData) where orgMap[org.login.lowercased()] == nil {
                orgMap[org.login.lowercased()] = org
            }
        }

        snapshot.organizations = Array(orgMap.values).sorted { $0.login.localizedCaseInsensitiveCompare($1.login) == .orderedAscending }

        // Fetch recently pushed repos for up to 8 organizations concurrently
        let orgLogins = Array(snapshot.organizations.prefix(8).map(\.login))
        let orgRepoLists: [[GitHubRepoItem]] = await withTaskGroup(of: [GitHubRepoItem].self) { group in
            for orgLogin in orgLogins {
                group.addTask {
                    guard let encOrg = orgLogin.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                          let data = await self.fetchRESTJSON("https://api.github.com/orgs/\(encOrg)/repos?sort=pushed&per_page=12", token: token) else {
                        return []
                    }
                    return Self.parsePublicReposJSON(data)
                }
            }
            var lists: [[GitHubRepoItem]] = []
            for await items in group {
                lists.append(items)
            }
            return lists
        }

        for list in orgRepoLists {
            for r in list where repoMap[r.nameWithOwner.lowercased()] == nil {
                repoMap[r.nameWithOwner.lowercased()] = r
            }
        }

        snapshot.recentRepos = Array(
            repoMap.values
                .sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
                .prefix(48)
        )

        if snapshot.recentCommits.isEmpty,
           let eData = await fetchRESTJSON("https://api.github.com/users/\(encoded)/events/public?per_page=30", token: token) {
            snapshot.recentCommits = Self.parsePublicPushEventsJSON(eData)
        }
    }

    private func fetchRESTJSON(_ urlString: String, token: String? = nil) async -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    public static func parsePublicOrgsJSON(_ data: Data) -> [GitHubOrganizationItem] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { o in
            guard let login = o["login"] as? String, !login.isEmpty else { return nil }
            return GitHubOrganizationItem(
                login: login,
                name: nil,
                avatarURL: o["avatar_url"] as? String,
                url: "https://github.com/\(login)"
            )
        }
    }

    public static func extractOrganizationsFromReposJSON(_ data: Data) -> [GitHubOrganizationItem] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var result: [GitHubOrganizationItem] = []
        for r in list {
            guard let owner = r["owner"] as? [String: Any],
                  (owner["type"] as? String) == "Organization",
                  let login = owner["login"] as? String, !login.isEmpty,
                  seen.insert(login.lowercased()).inserted else { continue }
            result.append(
                GitHubOrganizationItem(
                    login: login,
                    name: nil,
                    avatarURL: owner["avatar_url"] as? String,
                    url: (owner["html_url"] as? String) ?? "https://github.com/\(login)"
                )
            )
        }
        return result
    }

    public static func parsePublicReposJSON(_ data: Data) -> [GitHubRepoItem] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { r in
            guard let fullName = r["full_name"] as? String,
                  let htmlURL = r["html_url"] as? String else { return nil }
            let lang = r["language"] as? String
            return GitHubRepoItem(
                nameWithOwner: fullName,
                description: r["description"] as? String,
                url: htmlURL,
                isPrivate: (r["private"] as? Bool) ?? false,
                primaryLanguage: lang,
                primaryLanguageColorHex: lang.flatMap { Self.defaultLanguageColorHex($0) },
                stargazerCount: ParserUtilities.intValue(r["stargazers_count"]),
                forkCount: ParserUtilities.intValue(r["forks_count"]),
                openIssueCount: ParserUtilities.intValue(r["open_issues_count"]),
                openPRCount: 0,
                pushedAt: ParserUtilities.parseDate(r["pushed_at"])
            )
        }
    }

    public static func parsePublicPushEventsJSON(_ data: Data) -> [GitHubCommitItem] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var commits: [GitHubCommitItem] = []
        var seen = Set<String>()
        for ev in list {
            guard (ev["type"] as? String) == "PushEvent",
                  let repoObj = ev["repo"] as? [String: Any],
                  let repoName = repoObj["name"] as? String,
                  let payload = ev["payload"] as? [String: Any],
                  let evCommits = payload["commits"] as? [[String: Any]] else { continue }
            let createdAt = ParserUtilities.parseDate(ev["created_at"]) ?? Date()
            for c in evCommits.reversed() {
                guard let sha = c["sha"] as? String,
                      let rawMsg = c["message"] as? String,
                      !seen.contains(sha) else { continue }
                seen.insert(sha)
                let headline = rawMsg.split(whereSeparator: \.isNewline).first.map(String.init) ?? rawMsg
                commits.append(
                    GitHubCommitItem(
                        sha: sha,
                        message: headline,
                        repoNameWithOwner: repoName,
                        url: "https://github.com/\(repoName)/commit/\(sha)",
                        committedAt: createdAt
                    )
                )
            }
        }
        return Array(commits.prefix(25))
    }

    public static func parsePublicPRSearchJSON(_ data: Data, defaultAuthor: String) -> [GitHubPRItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { pr in
            guard let number = pr["number"] as? Int,
                  let title = pr["title"] as? String,
                  let htmlURL = pr["html_url"] as? String else { return nil }
            let repoURL = (pr["repository_url"] as? String) ?? ""
            let nwo: String
            if let range = repoURL.range(of: "/repos/") {
                nwo = String(repoURL[range.upperBound...])
            } else {
                nwo = "GitHub"
            }
            let author = ((pr["user"] as? [String: Any])?["login"] as? String) ?? defaultAuthor
            return GitHubPRItem(
                number: number,
                title: title,
                repoNameWithOwner: nwo,
                url: htmlURL,
                authorLogin: author,
                isDraft: (pr["draft"] as? Bool) ?? false,
                updatedAt: ParserUtilities.parseDate(pr["updated_at"]) ?? Date(),
                ciState: .unknown,
                category: .authored
            )
        }
    }

    private static func defaultLanguageColorHex(_ lang: String) -> String? {
        switch lang.lowercased() {
        case "swift": return "#F05138"
        case "typescript": return "#3178C6"
        case "javascript": return "#F1E05A"
        case "python": return "#3572A5"
        case "rust": return "#DEA584"
        case "go": return "#00ADD8"
        case "java": return "#B07219"
        case "kotlin": return "#A97BFF"
        case "c++": return "#F34B7D"
        case "c": return "#555555"
        case "shell": return "#89E051"
        case "html": return "#E34C26"
        case "css": return "#563D7C"
        default: return nil
        }
    }

    /// Parses GitHub's public `/users/<login>/contributions` HTML fragment into a 52-week snapshot.
    public static func parsePublicContributionsHTML(_ html: String, username: String, referenceDate: Date = Date()) throws -> GitHubActivitySnapshot {
        // Map cell id -> (dateKey, level) from <td ... id="contribution-day-component-0-0" data-date="2026-01-01" data-level="2">
        let tdRegex = try NSRegularExpression(pattern: #"<td\b[^>]*data-date="(\d{4}-\d{2}-\d{2})"[^>]*>"#, options: [])
        let idRegex = try NSRegularExpression(pattern: #"\bid="([^"]+)""#, options: [])
        let levelRegex = try NSRegularExpression(pattern: #"\bdata-level="(\d)""#, options: [])
        let tooltipRegex = try NSRegularExpression(pattern: #"<tool-tip\b[^>]*for="([^"]+)"[^>]*>([^<]+)</tool-tip>"#, options: [])

        let nsHTML = html as NSString
        let fullRange = NSRange(location: 0, length: nsHTML.length)

        var idToDate: [String: String] = [:]
        var days: [String: GitHubContributionDay] = [:]

        for match in tdRegex.matches(in: html, range: fullRange) {
            let tag = nsHTML.substring(with: match.range)
            let dateKey = nsHTML.substring(with: match.range(at: 1))
            let nsTag = tag as NSString
            let tagRange = NSRange(location: 0, length: nsTag.length)

            let level: Int
            if let lm = levelRegex.firstMatch(in: tag, range: tagRange),
               let parsed = Int(nsTag.substring(with: lm.range(at: 1))) {
                level = parsed
            } else {
                level = 0
            }

            if let im = idRegex.firstMatch(in: tag, range: tagRange) {
                let id = nsTag.substring(with: im.range(at: 1))
                idToDate[id] = dateKey
            }

            days[dateKey] = GitHubContributionDay(dateKey: dateKey, count: level > 0 ? level : 0, level: level)
        }

        // Fill exact daily counts from <tool-tip for="...">12 contributions on December 10th.</tool-tip>
        let countNumRegex = try NSRegularExpression(pattern: #"^(\d+)\s+contribution"#, options: [.caseInsensitive])
        for match in tooltipRegex.matches(in: html, range: fullRange) {
            let targetId = nsHTML.substring(with: match.range(at: 1))
            let text = nsHTML.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let dateKey = idToDate[targetId], var day = days[dateKey] else { continue }
            if text.lowercased().hasPrefix("no contributions") {
                day.count = 0
            } else if let cm = countNumRegex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
                      let exact = Int((text as NSString).substring(with: cm.range(at: 1))) {
                day.count = exact
            }
            days[dateKey] = day
        }

        guard !days.isEmpty else {
            throw GitHubClientError.invalidResponse
        }

        let total = days.values.reduce(0) { $0 + $1.count }
        let streaks = GitHubActivitySnapshot.computeStreaks(daysByDateKey: days, referenceDate: referenceDate)

        return GitHubActivitySnapshot(
            username: username,
            displayName: nil,
            includesPrivate: false,
            totalContributions: total,
            totalCommitContributions: total,
            totalPRContributions: 0,
            totalReviewContributions: 0,
            totalIssueContributions: 0,
            currentStreakDays: streaks.current,
            longestStreakDays: streaks.longest,
            daysByDateKey: days,
            fetchedAt: referenceDate
        )
    }
}
