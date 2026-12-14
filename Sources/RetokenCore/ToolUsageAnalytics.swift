import Foundation

// MARK: - Tool Classification & Analytics Models

public enum ToolCategory: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case fileRead = "file_read"
    case fileEdit = "file_edit"
    case shell = "shell"
    case mcp = "mcp"
    case web = "web"
    case agent = "agent"
    case other = "other"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fileRead: return "读取与搜索"
        case .fileEdit: return "代码修改"
        case .shell: return "终端命令"
        case .mcp: return "MCP 服务"
        case .web: return "联网与浏览器"
        case .agent: return "子代理与技能"
        case .other: return "其他工具"
        }
    }

    public var shortLabel: String {
        switch self {
        case .fileRead: return "读写搜索"
        case .fileEdit: return "编辑写入"
        case .shell: return "终端"
        case .mcp: return "MCP"
        case .web: return "联网"
        case .agent: return "代理/技能"
        case .other: return "其他"
        }
    }

    public var symbolName: String {
        switch self {
        case .fileRead: return "doc.text.magnifyingglass"
        case .fileEdit: return "pencil.and.outline"
        case .shell: return "terminal"
        case .mcp: return "cable.connector"
        case .web: return "globe"
        case .agent: return "sparkles"
        case .other: return "wrench.and.screwdriver"
        }
    }
}

public enum ToolUsageHorizon: String, CaseIterable, Identifiable, Sendable {
    case last7Days = "7d"
    case last30Days = "30d"
    case allTime = "all"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        case .allTime: return "全部历史"
        }
    }

    public func startDate(relativeTo now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .last7Days:
            return calendar.date(byAdding: .day, value: -6, to: today)
        case .last30Days:
            return calendar.date(byAdding: .day, value: -29, to: today)
        case .allTime:
            return nil
        }
    }
}

public struct ToolNameDescriptor: Hashable, Sendable {
    public let canonicalKey: String
    public let displayName: String
    public let category: ToolCategory
    public let mcpServerName: String?
    public let mcpToolName: String?

    public static func classify(_ rawKey: String) -> ToolNameDescriptor {
        var trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("default_api:") {
            trimmed = String(trimmed.dropFirst("default_api:".count))
        }
        guard !trimmed.isEmpty else {
            return ToolNameDescriptor(
                canonicalKey: "tool",
                displayName: "tool",
                category: .other,
                mcpServerName: nil,
                mcpToolName: nil
            )
        }

        // 1. Antigravity canonical MCP format: `mcp::<server>::<tool>`
        if trimmed.hasPrefix("mcp::") {
            let parts = trimmed.dropFirst(5).components(separatedBy: "::")
            let server = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines)
            let tool = parts.count > 1 ? parts.dropFirst().joined(separator: "::") : nil
            let display = [server, tool].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / ")
            return ToolNameDescriptor(
                canonicalKey: trimmed,
                displayName: display.isEmpty ? trimmed : display,
                category: .mcp,
                mcpServerName: server?.isEmpty == false ? server : nil,
                mcpToolName: tool?.isEmpty == false ? tool : nil
            )
        }

        // 2. Claude Code / Codex MCP format: `mcp__<server>__<tool>`
        if trimmed.lowercased().hasPrefix("mcp__") {
            let rest = String(trimmed.dropFirst(5))
            if let sep = rest.range(of: "__") {
                let server = String(rest[..<sep.lowerBound])
                let tool = String(rest[sep.upperBound...])
                let display = tool.isEmpty ? server : "\(server) / \(tool)"
                return ToolNameDescriptor(
                    canonicalKey: trimmed,
                    displayName: display,
                    category: .mcp,
                    mcpServerName: server.isEmpty ? nil : server,
                    mcpToolName: tool.isEmpty ? nil : tool
                )
            }
            return ToolNameDescriptor(
                canonicalKey: trimmed,
                displayName: rest.isEmpty ? trimmed : rest,
                category: .mcp,
                mcpServerName: rest.isEmpty ? nil : rest,
                mcpToolName: nil
            )
        }

        // 3. Colon MCP format: `mcp:<server>:<tool>`
        if trimmed.lowercased().hasPrefix("mcp:") {
            let parts = trimmed.dropFirst(4).split(separator: ":", maxSplits: 1).map(String.init)
            let server = parts.first
            let tool = parts.count > 1 ? parts[1] : nil
            let display = [server, tool].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / ")
            return ToolNameDescriptor(
                canonicalKey: trimmed,
                displayName: display.isEmpty ? trimmed : display,
                category: .mcp,
                mcpServerName: server,
                mcpToolName: tool
            )
        }

        let lower = trimmed.lowercased()
        let baseToken = lower.components(separatedBy: ":").last?.components(separatedBy: ".").last ?? lower

        let mcpTools: Set<String> = [
            "call_mcp_tool", "read_resource", "list_resources", "list_mcp_resources", "read_mcp_resource"
        ]
        if mcpTools.contains(baseToken) {
            return ToolNameDescriptor(
                canonicalKey: trimmed,
                displayName: trimmed,
                category: .mcp,
                mcpServerName: nil,
                mcpToolName: trimmed
            )
        }

        let fileEditTools: Set<String> = [
            "edit", "edit_file", "multiedit", "multi_edit",
            "write", "write_file", "write_to_file", "create_file", "save_file",
            "replace_file_content", "multi_replace_file_content",
            "str_replace", "str_replace_editor", "str_replace_based_edit_tool",
            "apply_patch", "patch_file", "apply_diff",
            "notebookedit", "notebook_edit", "delete_file", "remove_file"
        ]
        if fileEditTools.contains(baseToken) || baseToken.contains("apply_patch") {
            return ToolNameDescriptor(canonicalKey: trimmed, displayName: trimmed, category: .fileEdit, mcpServerName: nil, mcpToolName: nil)
        }

        let fileReadTools: Set<String> = [
            "read", "read_file", "view_file", "view_file_outline", "view_code_item",
            "glob", "grep", "grep_search", "find_by_name", "list_dir", "ls", "ripgrep",
            "codebase_search", "file_search", "read_notebook"
        ]
        if fileReadTools.contains(baseToken) {
            return ToolNameDescriptor(canonicalKey: trimmed, displayName: trimmed, category: .fileRead, mcpServerName: nil, mcpToolName: nil)
        }

        let shellTools: Set<String> = [
            "bash", "shell", "shell_command", "run_command", "exec_command",
            "command_status", "send_command_input", "write_stdin", "manage_task",
            "terminal", "kill_shell", "bashoutput"
        ]
        if shellTools.contains(baseToken) {
            return ToolNameDescriptor(canonicalKey: trimmed, displayName: trimmed, category: .shell, mcpServerName: nil, mcpToolName: nil)
        }

        let webTools: Set<String> = [
            "websearch", "web_search", "search_web", "webfetch", "web_fetch",
            "read_url_content", "fetch_url", "browser", "open_url", "search_marketplace"
        ]
        if webTools.contains(baseToken) || baseToken.hasPrefix("browser_") {
            return ToolNameDescriptor(canonicalKey: trimmed, displayName: trimmed, category: .web, mcpServerName: nil, mcpToolName: nil)
        }

        let agentTools: Set<String> = [
            "agent", "task", "invoke_subagent", "define_subagent", "manage_subagents",
            "send_message", "spawn_agent", "swarm", "skill", "use_skill", "load_skill",
            "run_workflow", "todowrite", "todo_write", "update_steps", "update_focus",
            "ask_question", "askuserquestion", "enterplanmode", "exitplanmode"
        ]
        if agentTools.contains(baseToken) {
            return ToolNameDescriptor(canonicalKey: trimmed, displayName: trimmed, category: .agent, mcpServerName: nil, mcpToolName: nil)
        }

        return ToolNameDescriptor(canonicalKey: trimmed, displayName: trimmed, category: .other, mcpServerName: nil, mcpToolName: nil)
    }
}

public struct ToolCategoryStat: Identifiable, Hashable, Sendable {
    public var id: ToolCategory { category }
    public let category: ToolCategory
    public let callCount: Int
    public let errorCount: Int
    public let share: Double

    public var errorRate: Double {
        guard callCount > 0 else { return 0 }
        return min(1.0, Double(errorCount) / Double(callCount))
    }

    public init(category: ToolCategory, callCount: Int, errorCount: Int, share: Double) {
        self.category = category
        self.callCount = callCount
        self.errorCount = errorCount
        self.share = share
    }
}

public struct ToolCallRankingRow: Identifiable, Hashable, Sendable {
    public var id: String { canonicalKey }
    public let canonicalKey: String
    public let displayName: String
    public let category: ToolCategory
    public let mcpServerName: String?
    public let totalCalls: Int
    public let errorCount: Int
    public let sessionCount: Int
    public let sources: [AgentSource]
    public let lastUsedAt: Date?
    /// Most recent session IDs (up to 6) where this tool was called.
    public let recentSessionIds: [String]

    public var errorRate: Double {
        guard totalCalls > 0 else { return 0 }
        return min(1.0, Double(errorCount) / Double(totalCalls))
    }

    public init(
        canonicalKey: String,
        displayName: String,
        category: ToolCategory,
        mcpServerName: String?,
        totalCalls: Int,
        errorCount: Int,
        sessionCount: Int,
        sources: [AgentSource],
        lastUsedAt: Date?,
        recentSessionIds: [String]
    ) {
        self.canonicalKey = canonicalKey
        self.displayName = displayName
        self.category = category
        self.mcpServerName = mcpServerName
        self.totalCalls = totalCalls
        self.errorCount = errorCount
        self.sessionCount = sessionCount
        self.sources = sources
        self.lastUsedAt = lastUsedAt
        self.recentSessionIds = recentSessionIds
    }
}

public enum ExtensionActivityStatus: String, Hashable, Sendable {
    case active
    case occasional
    case unused

    public var label: String {
        switch self {
        case .active: return "活跃"
        case .occasional: return "低频"
        case .unused: return "未使用"
        }
    }
}

public struct ExtensionUsageStat: Hashable, Sendable {
    public let callCount: Int
    public let errorCount: Int
    public let sessionCount: Int
    public let lastUsedAt: Date?
    public let sources: [AgentSource]
    public let recentSessionIds: [String]
    public let status: ExtensionActivityStatus

    public var errorRate: Double {
        guard callCount > 0 else { return 0 }
        return min(1.0, Double(errorCount) / Double(callCount))
    }

    public static let unused = ExtensionUsageStat(
        callCount: 0,
        errorCount: 0,
        sessionCount: 0,
        lastUsedAt: nil,
        sources: [],
        recentSessionIds: [],
        status: .unused
    )

    public init(
        callCount: Int,
        errorCount: Int = 0,
        sessionCount: Int,
        lastUsedAt: Date?,
        sources: [AgentSource],
        recentSessionIds: [String],
        status: ExtensionActivityStatus
    ) {
        self.callCount = callCount
        self.errorCount = errorCount
        self.sessionCount = sessionCount
        self.lastUsedAt = lastUsedAt
        self.sources = sources
        self.recentSessionIds = recentSessionIds
        self.status = status
    }
}

public struct SkillUsageAuditRow: Identifiable, Hashable, Sendable {
    public var id: String { skill.id }
    public let skill: InstalledSkill
    public let usage: ExtensionUsageStat

    public init(skill: InstalledSkill, usage: ExtensionUsageStat) {
        self.skill = skill
        self.usage = usage
    }
}

public struct MCPUsageAuditRow: Identifiable, Hashable, Sendable {
    public var id: String { server.id }
    public let server: InstalledMCPServer
    public let usage: ExtensionUsageStat

    public init(server: InstalledMCPServer, usage: ExtensionUsageStat) {
        self.server = server
        self.usage = usage
    }
}

public struct PluginUsageAuditRow: Identifiable, Hashable, Sendable {
    public var id: String { plugin.id }
    public let plugin: InstalledPlugin
    public let usage: ExtensionUsageStat

    public init(plugin: InstalledPlugin, usage: ExtensionUsageStat) {
        self.plugin = plugin
        self.usage = usage
    }
}

public struct ToolUsageProfileSnapshot: Sendable {
    public let horizon: ToolUsageHorizon
    public let sourceFilter: AgentSource?
    public let totalCalls: Int
    public let totalErrors: Int
    public let activeSessionCount: Int
    public let uniqueToolCount: Int
    public let categoryBreakdown: [ToolCategoryStat]
    public let topTools: [ToolCallRankingRow]
    public let errorProneTools: [ToolCallRankingRow]
    public let skillAudits: [SkillUsageAuditRow]
    public let mcpAudits: [MCPUsageAuditRow]
    public let pluginAudits: [PluginUsageAuditRow]
    public let skillUsageById: [String: ExtensionUsageStat]
    public let mcpUsageById: [String: ExtensionUsageStat]
    public let pluginUsageById: [String: ExtensionUsageStat]
    /// Skills invoked in logs that were not found in current installed inventory (e.g. removed or project-local).
    public let unmatchedInvokedSkills: [(name: String, stat: ExtensionUsageStat)]

    public var errorRate: Double {
        guard totalCalls > 0 else { return 0 }
        return min(1.0, Double(totalErrors) / Double(totalCalls))
    }

    public var activeSkillCount: Int {
        skillAudits.filter { $0.usage.callCount > 0 }.count
    }

    public var unusedSkillCount: Int {
        skillAudits.filter { $0.usage.callCount == 0 }.count
    }

    public var activeMCPCount: Int {
        mcpAudits.filter { $0.usage.callCount > 0 }.count
    }

    public var unusedMCPCount: Int {
        mcpAudits.filter { $0.usage.callCount == 0 }.count
    }

    public var activePluginCount: Int {
        pluginAudits.filter { $0.usage.callCount > 0 }.count
    }

    public var unusedPluginCount: Int {
        pluginAudits.filter { $0.usage.callCount == 0 }.count
    }

    public static let empty = ToolUsageProfileSnapshot(
        horizon: .last30Days,
        sourceFilter: nil,
        totalCalls: 0,
        totalErrors: 0,
        activeSessionCount: 0,
        uniqueToolCount: 0,
        categoryBreakdown: [],
        topTools: [],
        errorProneTools: [],
        skillAudits: [],
        mcpAudits: [],
        pluginAudits: [],
        skillUsageById: [:],
        mcpUsageById: [:],
        pluginUsageById: [:],
        unmatchedInvokedSkills: []
    )

    public init(
        horizon: ToolUsageHorizon,
        sourceFilter: AgentSource?,
        totalCalls: Int,
        totalErrors: Int,
        activeSessionCount: Int,
        uniqueToolCount: Int,
        categoryBreakdown: [ToolCategoryStat],
        topTools: [ToolCallRankingRow],
        errorProneTools: [ToolCallRankingRow],
        skillAudits: [SkillUsageAuditRow],
        mcpAudits: [MCPUsageAuditRow],
        pluginAudits: [PluginUsageAuditRow],
        skillUsageById: [String: ExtensionUsageStat],
        mcpUsageById: [String: ExtensionUsageStat],
        pluginUsageById: [String: ExtensionUsageStat],
        unmatchedInvokedSkills: [(name: String, stat: ExtensionUsageStat)]
    ) {
        self.horizon = horizon
        self.sourceFilter = sourceFilter
        self.totalCalls = totalCalls
        self.totalErrors = totalErrors
        self.activeSessionCount = activeSessionCount
        self.uniqueToolCount = uniqueToolCount
        self.categoryBreakdown = categoryBreakdown
        self.topTools = topTools
        self.errorProneTools = errorProneTools
        self.skillAudits = skillAudits
        self.mcpAudits = mcpAudits
        self.pluginAudits = pluginAudits
        self.skillUsageById = skillUsageById
        self.mcpUsageById = mcpUsageById
        self.pluginUsageById = pluginUsageById
        self.unmatchedInvokedSkills = unmatchedInvokedSkills
    }
}

// MARK: - Tool & Extension Usage Analytics Engine

public enum ToolUsageAnalyticsEngine {
    private struct ToolAcc {
        var descriptor: ToolNameDescriptor
        var calls: Int = 0
        var errors: Int = 0
        var sessionIds: Set<String> = []
        var sources: Set<AgentSource> = []
        var lastUsedAt: Date? = nil
        var recentSessions: [(id: String, date: Date)] = []
    }

    private struct ExtAcc {
        var calls: Int = 0
        var errors: Int = 0
        var sessionIds: Set<String> = []
        var sources: Set<AgentSource> = []
        var lastUsedAt: Date? = nil
        var recentSessions: [(id: String, date: Date)] = []

        mutating func merge(calls: Int, errors: Int, sessionId: String, source: AgentSource, date: Date) {
            self.calls += calls
            self.errors += errors
            self.sources.insert(source)
            if self.lastUsedAt == nil || date > self.lastUsedAt! {
                self.lastUsedAt = date
            }
            if self.sessionIds.insert(sessionId).inserted {
                self.recentSessions.append((sessionId, date))
            }
        }

        func toStat(now: Date) -> ExtensionUsageStat {
            guard calls > 0 else { return .unused }
            let recentIds = recentSessions
                .sorted { $0.date > $1.date }
                .prefix(8)
                .map(\.id)
            let isRecent = lastUsedAt.map { now.timeIntervalSince($0) <= 14 * 86_400 } ?? false
            let status: ExtensionActivityStatus = (isRecent || calls >= 3) ? .active : .occasional
            return ExtensionUsageStat(
                callCount: calls,
                errorCount: errors,
                sessionCount: sessionIds.count,
                lastUsedAt: lastUsedAt,
                sources: AgentSource.allCases.filter { sources.contains($0) },
                recentSessionIds: recentIds,
                status: status
            )
        }
    }

    public static func compute(
        sessions: [SessionSummary],
        inventory: ExtensionsInventory,
        horizon: ToolUsageHorizon = .last30Days,
        sourceFilter: AgentSource? = nil,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> ToolUsageProfileSnapshot {
        let cutoff = horizon.startDate(relativeTo: referenceDate, calendar: calendar)

        var toolMap: [String: ToolAcc] = [:]
        var categoryCounts: [ToolCategory: (calls: Int, errors: Int)] = [:]
        var mcpServerAcc: [String: ExtAcc] = [:] // keyed by normalized server name
        var skillAcc: [String: ExtAcc] = [:]     // keyed by normalized skill token
        var rawSkillDisplayByKey: [String: String] = [:]

        var totalCalls = 0
        var totalErrors = 0
        var activeSessions = Set<String>()

        for session in sessions {
            if let sourceFilter, session.source != sourceFilter { continue }
            if let cutoff, session.updatedAt < cutoff { continue }

            let hasTools = !session.toolStats.isEmpty
            let hasSkills = !session.invokedSkills.isEmpty
            if !hasTools && !hasSkills { continue }

            activeSessions.insert(session.id)

            for stat in session.toolStats where stat.callCount > 0 {
                let desc = ToolNameDescriptor.classify(stat.name)
                totalCalls += stat.callCount
                totalErrors += stat.errorCount

                var catEntry = categoryCounts[desc.category] ?? (0, 0)
                catEntry.calls += stat.callCount
                catEntry.errors += stat.errorCount
                categoryCounts[desc.category] = catEntry

                if var acc = toolMap[desc.canonicalKey] {
                    acc.calls += stat.callCount
                    acc.errors += stat.errorCount
                    acc.sources.insert(session.source)
                    if acc.lastUsedAt == nil || session.updatedAt > acc.lastUsedAt! {
                        acc.lastUsedAt = session.updatedAt
                    }
                    if acc.sessionIds.insert(session.id).inserted {
                        acc.recentSessions.append((session.id, session.updatedAt))
                    }
                    toolMap[desc.canonicalKey] = acc
                } else {
                    var acc = ToolAcc(descriptor: desc)
                    acc.calls = stat.callCount
                    acc.errors = stat.errorCount
                    acc.sources.insert(session.source)
                    acc.lastUsedAt = session.updatedAt
                    acc.sessionIds.insert(session.id)
                    acc.recentSessions.append((session.id, session.updatedAt))
                    toolMap[desc.canonicalKey] = acc
                }

                if desc.category == .mcp, let srvName = desc.mcpServerName, !srvName.isEmpty {
                    let normServer = normalizeExtensionToken(srvName)
                    var sAcc = mcpServerAcc[normServer] ?? ExtAcc()
                    sAcc.merge(calls: stat.callCount, errors: stat.errorCount, sessionId: session.id, source: session.source, date: session.updatedAt)
                    mcpServerAcc[normServer] = sAcc
                }
            }

            for rawSkill in session.invokedSkills {
                let norm = normalizeExtensionToken(rawSkill)
                guard !norm.isEmpty else { continue }
                if rawSkillDisplayByKey[norm] == nil {
                    rawSkillDisplayByKey[norm] = rawSkill
                }
                var sAcc = skillAcc[norm] ?? ExtAcc()
                sAcc.merge(calls: 1, errors: 0, sessionId: session.id, source: session.source, date: session.updatedAt)
                skillAcc[norm] = sAcc
            }
        }

        // Category distribution sorted by call volume descending
        let categoryBreakdown: [ToolCategoryStat] = ToolCategory.allCases.compactMap { cat in
            guard let counts = categoryCounts[cat], counts.calls > 0 else { return nil }
            let share = totalCalls > 0 ? Double(counts.calls) / Double(totalCalls) : 0
            return ToolCategoryStat(category: cat, callCount: counts.calls, errorCount: counts.errors, share: share)
        }.sorted { $0.callCount > $1.callCount }

        // Tool ranking rows
        let allToolRows: [ToolCallRankingRow] = toolMap.values.map { acc in
            let recentIds = acc.recentSessions
                .sorted { $0.date > $1.date }
                .prefix(8)
                .map(\.id)
            return ToolCallRankingRow(
                canonicalKey: acc.descriptor.canonicalKey,
                displayName: acc.descriptor.displayName,
                category: acc.descriptor.category,
                mcpServerName: acc.descriptor.mcpServerName,
                totalCalls: acc.calls,
                errorCount: acc.errors,
                sessionCount: acc.sessionIds.count,
                sources: AgentSource.allCases.filter { acc.sources.contains($0) },
                lastUsedAt: acc.lastUsedAt,
                recentSessionIds: recentIds
            )
        }

        let topTools = allToolRows.sorted { lhs, rhs in
            if lhs.totalCalls != rhs.totalCalls { return lhs.totalCalls > rhs.totalCalls }
            return lhs.displayName < rhs.displayName
        }

        let errorProneTools = allToolRows
            .filter { $0.errorCount > 0 }
            .sorted { lhs, rhs in
                if lhs.errorCount != rhs.errorCount { return lhs.errorCount > rhs.errorCount }
                if lhs.errorRate != rhs.errorRate { return lhs.errorRate > rhs.errorRate }
                return lhs.totalCalls > rhs.totalCalls
            }

        // Match Installed Skills (standalone + plugin skills + built-in skills)
        var matchedSkillTokens = Set<String>()
        var skillUsageById: [String: ExtensionUsageStat] = [:]

        func resolveSkillStat(for skill: InstalledSkill) -> ExtensionUsageStat {
            let candidates = candidateSkillTokens(for: skill)
            var merged = ExtAcc()
            for (obsKey, acc) in skillAcc {
                if skillTokenMatches(observed: obsKey, candidates: candidates) {
                    matchedSkillTokens.insert(obsKey)
                    for (sid, dt) in acc.recentSessions {
                        merged.merge(calls: 0, errors: 0, sessionId: sid, source: acc.sources.first ?? .antigravity, date: dt)
                    }
                    merged.calls += acc.calls
                    merged.errors += acc.errors
                    merged.sources.formUnion(acc.sources)
                    if let d = acc.lastUsedAt, merged.lastUsedAt == nil || d > merged.lastUsedAt! {
                        merged.lastUsedAt = d
                    }
                }
            }
            return merged.toStat(now: referenceDate)
        }

        let userSkills: [InstalledSkill] = inventory.standaloneSkills + inventory.plugins.flatMap(\.skills)
        var skillAudits: [SkillUsageAuditRow] = []
        for skill in userSkills {
            let stat = resolveSkillStat(for: skill)
            skillUsageById[skill.id] = stat
            skillAudits.append(SkillUsageAuditRow(skill: skill, usage: stat))
        }
        for builtIn in inventory.builtInSkills {
            let stat = resolveSkillStat(for: builtIn)
            skillUsageById[builtIn.id] = stat
        }

        skillAudits.sort { lhs, rhs in
            if lhs.usage.callCount != rhs.usage.callCount { return lhs.usage.callCount > rhs.usage.callCount }
            return lhs.skill.name.localizedCaseInsensitiveCompare(rhs.skill.name) == .orderedAscending
        }

        // Match Installed MCP Servers
        var mcpUsageById: [String: ExtensionUsageStat] = [:]
        var mcpAudits: [MCPUsageAuditRow] = []
        for server in inventory.mcpServers {
            let candidates = candidateMCPTokens(for: server)
            var merged = ExtAcc()
            for (obsKey, acc) in mcpServerAcc {
                if mcpTokenMatches(observed: obsKey, candidates: candidates) {
                    for (sid, dt) in acc.recentSessions {
                        merged.merge(calls: 0, errors: 0, sessionId: sid, source: acc.sources.first ?? .antigravity, date: dt)
                    }
                    merged.calls += acc.calls
                    merged.errors += acc.errors
                    merged.sources.formUnion(acc.sources)
                    if let d = acc.lastUsedAt, merged.lastUsedAt == nil || d > merged.lastUsedAt! {
                        merged.lastUsedAt = d
                    }
                }
            }
            let stat = merged.toStat(now: referenceDate)
            mcpUsageById[server.id] = stat
            mcpAudits.append(MCPUsageAuditRow(server: server, usage: stat))
        }

        mcpAudits.sort { lhs, rhs in
            if lhs.usage.callCount != rhs.usage.callCount { return lhs.usage.callCount > rhs.usage.callCount }
            return lhs.server.name.localizedCaseInsensitiveCompare(rhs.server.name) == .orderedAscending
        }

        // Aggregate Plugin Usage across its Skills & MCP servers
        var pluginUsageById: [String: ExtensionUsageStat] = [:]
        var pluginAudits: [PluginUsageAuditRow] = []
        for plugin in inventory.plugins {
            var calls = 0
            var errors = 0
            var sessionIds = Set<String>()
            var sources = Set<AgentSource>()
            var lastUsed: Date? = nil
            var recentOrdered: [String] = []

            for sk in plugin.skills {
                if let st = skillUsageById[sk.id], st.callCount > 0 {
                    calls += st.callCount
                    errors += st.errorCount
                    sources.formUnion(st.sources)
                    if let d = st.lastUsedAt, lastUsed == nil || d > lastUsed! { lastUsed = d }
                    for sid in st.recentSessionIds where sessionIds.insert(sid).inserted {
                        recentOrdered.append(sid)
                    }
                }
            }
            for srv in plugin.mcpServers {
                if let st = mcpUsageById[srv.id], st.callCount > 0 {
                    calls += st.callCount
                    errors += st.errorCount
                    sources.formUnion(st.sources)
                    if let d = st.lastUsedAt, lastUsed == nil || d > lastUsed! { lastUsed = d }
                    for sid in st.recentSessionIds where sessionIds.insert(sid).inserted {
                        recentOrdered.append(sid)
                    }
                }
            }

            let stat: ExtensionUsageStat
            if calls > 0 {
                let isRecent = lastUsed.map { referenceDate.timeIntervalSince($0) <= 14 * 86_400 } ?? false
                stat = ExtensionUsageStat(
                    callCount: calls,
                    errorCount: errors,
                    sessionCount: max(sessionIds.count, 1),
                    lastUsedAt: lastUsed,
                    sources: AgentSource.allCases.filter { sources.contains($0) },
                    recentSessionIds: Array(recentOrdered.prefix(8)),
                    status: (isRecent || calls >= 3) ? .active : .occasional
                )
            } else {
                stat = .unused
            }
            pluginUsageById[plugin.id] = stat
            pluginAudits.append(PluginUsageAuditRow(plugin: plugin, usage: stat))
        }

        pluginAudits.sort { lhs, rhs in
            if lhs.usage.callCount != rhs.usage.callCount { return lhs.usage.callCount > rhs.usage.callCount }
            return lhs.plugin.displayName.localizedCaseInsensitiveCompare(rhs.plugin.displayName) == .orderedAscending
        }

        let unmatchedInvokedSkills: [(name: String, stat: ExtensionUsageStat)] = skillAcc
            .filter { !matchedSkillTokens.contains($0.key) }
            .map { (name: rawSkillDisplayByKey[$0.key] ?? $0.key, stat: $0.value.toStat(now: referenceDate)) }
            .sorted { $0.stat.callCount > $1.stat.callCount }

        return ToolUsageProfileSnapshot(
            horizon: horizon,
            sourceFilter: sourceFilter,
            totalCalls: totalCalls,
            totalErrors: totalErrors,
            activeSessionCount: activeSessions.count,
            uniqueToolCount: allToolRows.count,
            categoryBreakdown: categoryBreakdown,
            topTools: topTools,
            errorProneTools: errorProneTools,
            skillAudits: skillAudits,
            mcpAudits: mcpAudits,
            pluginAudits: pluginAudits,
            skillUsageById: skillUsageById,
            mcpUsageById: mcpUsageById,
            pluginUsageById: pluginUsageById,
            unmatchedInvokedSkills: unmatchedInvokedSkills
        )
    }

    // MARK: - Token Normalization & Matching Helpers

    public static func normalizeExtensionToken(_ raw: String) -> String {
        let lower = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return lower
    }

    private static func candidateSkillTokens(for skill: InstalledSkill) -> Set<String> {
        var set = Set<String>()
        let n1 = normalizeExtensionToken(skill.name)
        let n2 = normalizeExtensionToken(skill.folderName)
        if !n1.isEmpty { set.insert(n1) }
        if !n2.isEmpty { set.insert(n2) }
        if let pn = skill.pluginName, !pn.isEmpty {
            let pNorm = normalizeExtensionToken(pn)
            if !n1.isEmpty { set.insert("\(pNorm):\(n1)") }
            if !n2.isEmpty { set.insert("\(pNorm):\(n2)") }
        }
        return set
    }

    private static func skillTokenMatches(observed: String, candidates: Set<String>) -> Bool {
        if candidates.contains(observed) { return true }
        // Strip namespace prefix like `plugin:skill_name` -> `skill_name`
        if let colon = observed.lastIndex(of: ":") {
            let tail = String(observed[observed.index(after: colon)...])
            if candidates.contains(tail) { return true }
        }
        return false
    }

    private static func candidateMCPTokens(for server: InstalledMCPServer) -> Set<String> {
        var set = Set<String>()
        let sName = normalizeExtensionToken(server.name)
        if !sName.isEmpty { set.insert(sName) }
        if let pn = server.pluginName, !pn.isEmpty {
            let pNorm = normalizeExtensionToken(pn)
            if !pNorm.isEmpty {
                set.insert(pNorm)
                set.insert("\(pNorm)_\(sName)")
                set.insert("plugin_\(pNorm)_\(sName)")
            }
        }
        return set
    }

    private static func mcpTokenMatches(observed: String, candidates: Set<String>) -> Bool {
        if candidates.contains(observed) { return true }
        // Handle Antigravity `<plugin>_<server>` (e.g. `cloudflare_cloudflare`) or Claude `plugin_<p>_<s>`
        for cand in candidates where cand.count >= 3 {
            if observed == "\(cand)_\(cand)" { return true }
            if observed.hasPrefix("plugin_") && observed.hasSuffix("_\(cand)") { return true }
            if observed.hasPrefix("\(cand)_") && observed.count <= cand.count * 2 + 4 { return true }
        }
        return false
    }
}
