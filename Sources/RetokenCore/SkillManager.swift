import Foundation

// MARK: - Installed Extensions (Skills, Plugins, MCP Servers) Models

public enum SkillProvider: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case antigravity = "antigravity"
    case claudeCode = "claude_code"
    case codex = "codex"
    case universal = "universal"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .universal: return "通用 (.agents)"
        }
    }

    public var shortName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claudeCode: return "Claude"
        case .codex: return "Codex"
        case .universal: return "通用"
        }
    }

    public var agentSource: AgentSource? {
        switch self {
        case .antigravity: return .antigravity
        case .claudeCode: return .claudeCode
        case .codex: return .codex
        case .universal: return nil
        }
    }
}

public enum SkillScope: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case userGlobal = "user_global"
    case workspace = "workspace"
    case plugin = "plugin"
    case builtIn = "built_in"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .userGlobal: return "个人全局"
        case .workspace: return "项目工作区"
        case .plugin: return "插件"
        case .builtIn: return "系统内置"
        }
    }

    public var sortRank: Int {
        switch self {
        case .userGlobal: return 0
        case .workspace: return 1
        case .plugin: return 2
        case .builtIn: return 3
        }
    }
}

public struct SkillFileEntry: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public var relativePath: String
    public var path: String
    public var fileSize: Int64

    public init(relativePath: String, path: String, fileSize: Int64) {
        self.relativePath = relativePath
        self.path = path
        self.fileSize = fileSize
    }
}

public struct InstalledSkill: Identifiable, Hashable, Sendable {
    public var id: String { directoryPath }
    public var name: String
    public var folderName: String
    public var description: String
    public var provider: SkillProvider
    public var scope: SkillScope
    public var pluginName: String?
    public var projectName: String?
    /// Directory containing `SKILL.md` (or symlink path if symlinked).
    public var directoryPath: String
    /// Full path to `SKILL.md`.
    public var skillFilePath: String
    public var isSymlink: Bool
    public var symlinkTargetPath: String?
    public var totalSizeBytes: Int64
    public var fileCount: Int
    public var companionFiles: [SkillFileEntry]
    public var modifiedAt: Date
    public var bodyMarkdown: String
    public var rawMarkdown: String

    public var isRemovable: Bool {
        scope != .builtIn
    }

    public init(
        name: String,
        folderName: String,
        description: String,
        provider: SkillProvider,
        scope: SkillScope,
        pluginName: String? = nil,
        projectName: String? = nil,
        directoryPath: String,
        skillFilePath: String,
        isSymlink: Bool = false,
        symlinkTargetPath: String? = nil,
        totalSizeBytes: Int64 = 0,
        fileCount: Int = 1,
        companionFiles: [SkillFileEntry] = [],
        modifiedAt: Date = Date(),
        bodyMarkdown: String = "",
        rawMarkdown: String = ""
    ) {
        self.name = name
        self.folderName = folderName
        self.description = description
        self.provider = provider
        self.scope = scope
        self.pluginName = pluginName
        self.projectName = projectName
        self.directoryPath = directoryPath
        self.skillFilePath = skillFilePath
        self.isSymlink = isSymlink
        self.symlinkTargetPath = symlinkTargetPath
        self.totalSizeBytes = totalSizeBytes
        self.fileCount = fileCount
        self.companionFiles = companionFiles
        self.modifiedAt = modifiedAt
        self.bodyMarkdown = bodyMarkdown
        self.rawMarkdown = rawMarkdown
    }
}

public enum MCPTransportKind: String, Codable, Hashable, Sendable {
    case http
    case stdio

    public var label: String {
        switch self {
        case .http: return "HTTP"
        case .stdio: return "Stdio"
        }
    }
}

public struct InstalledMCPServer: Identifiable, Hashable, Sendable {
    public var id: String { "\(configFilePath)#\(name)" }
    public var name: String
    public var provider: SkillProvider
    public var scope: SkillScope
    public var pluginName: String?
    public var projectName: String?
    public var transport: MCPTransportKind
    /// For HTTP servers: endpoint URL; for Stdio servers: command + args summary.
    public var endpoint: String
    public var command: String?
    public var args: [String]
    public var envKeys: [String]
    public var configFilePath: String
    public var isEnabled: Bool
    /// Only standalone JSON `mcpServers` entries can be directly removed via JSON editing;
    /// plugin-bundled MCPs belong to their parent plugin.
    public var isStandaloneRemovable: Bool

    public init(
        name: String,
        provider: SkillProvider,
        scope: SkillScope,
        pluginName: String? = nil,
        projectName: String? = nil,
        transport: MCPTransportKind,
        endpoint: String,
        command: String? = nil,
        args: [String] = [],
        envKeys: [String] = [],
        configFilePath: String,
        isEnabled: Bool = true,
        isStandaloneRemovable: Bool = false
    ) {
        self.name = name
        self.provider = provider
        self.scope = scope
        self.pluginName = pluginName
        self.projectName = projectName
        self.transport = transport
        self.endpoint = endpoint
        self.command = command
        self.args = args
        self.envKeys = envKeys
        self.configFilePath = configFilePath
        self.isEnabled = isEnabled
        self.isStandaloneRemovable = isStandaloneRemovable
    }
}

public struct InstalledPlugin: Identifiable, Hashable, Sendable {
    public var id: String { directoryPath }
    public var identifier: String
    public var displayName: String
    public var version: String?
    public var description: String
    public var author: String?
    public var homepageURL: String?
    public var repositoryURL: String?
    public var logoImagePath: String?
    public var provider: SkillProvider
    public var scope: SkillScope
    public var projectName: String?
    public var directoryPath: String
    public var manifestPath: String?
    public var isEnabled: Bool
    public var isSymlink: Bool
    public var symlinkTargetPath: String?
    public var skills: [InstalledSkill]
    public var mcpServers: [InstalledMCPServer]
    public var ruleFiles: [SkillFileEntry]
    public var hasHooks: Bool
    public var hasSidecars: Bool
    public var totalSizeBytes: Int64
    public var modifiedAt: Date

    public var isRemovable: Bool {
        scope != .builtIn
    }

    /// True when this plugin folder is purely a packaging wrapper around a single Skill
    /// (e.g. marketplace-installed skills like `ppt-master` that bundle 1 SKILL.md + optional rules).
    public var isSingleSkillPackage: Bool {
        skills.count == 1 && mcpServers.isEmpty && !hasSidecars && !hasHooks
    }

    public var kindLabel: String {
        if isSingleSkillPackage { return "Skill 扩展" }
        if !mcpServers.isEmpty && !skills.isEmpty { return "MCP + Skills" }
        if !mcpServers.isEmpty { return "MCP 插件" }
        if hasSidecars { return "UI 插件" }
        if !skills.isEmpty { return "Skill 套装" }
        return "扩展插件"
    }

    public init(
        identifier: String,
        displayName: String,
        version: String? = nil,
        description: String = "",
        author: String? = nil,
        homepageURL: String? = nil,
        repositoryURL: String? = nil,
        logoImagePath: String? = nil,
        provider: SkillProvider,
        scope: SkillScope = .plugin,
        projectName: String? = nil,
        directoryPath: String,
        manifestPath: String? = nil,
        isEnabled: Bool = true,
        isSymlink: Bool = false,
        symlinkTargetPath: String? = nil,
        skills: [InstalledSkill] = [],
        mcpServers: [InstalledMCPServer] = [],
        ruleFiles: [SkillFileEntry] = [],
        hasHooks: Bool = false,
        hasSidecars: Bool = false,
        totalSizeBytes: Int64 = 0,
        modifiedAt: Date = Date()
    ) {
        self.identifier = identifier
        self.displayName = displayName
        self.version = version
        self.description = description
        self.author = author
        self.homepageURL = homepageURL
        self.repositoryURL = repositoryURL
        self.logoImagePath = logoImagePath
        self.provider = provider
        self.scope = scope
        self.projectName = projectName
        self.directoryPath = directoryPath
        self.manifestPath = manifestPath
        self.isEnabled = isEnabled
        self.isSymlink = isSymlink
        self.symlinkTargetPath = symlinkTargetPath
        self.skills = skills
        self.mcpServers = mcpServers
        self.ruleFiles = ruleFiles
        self.hasHooks = hasHooks
        self.hasSidecars = hasSidecars
        self.totalSizeBytes = totalSizeBytes
        self.modifiedAt = modifiedAt
    }
}

public struct ExtensionsInventory: Hashable, Sendable {
    public var plugins: [InstalledPlugin]
    /// Standalone skills installed outside plugins (personal global + workspace)
    public var standaloneSkills: [InstalledSkill]
    /// Built-in system skills (read-only)
    public var builtInSkills: [InstalledSkill]
    /// All MCP servers (standalone configs + plugin-bundled MCP servers)
    public var mcpServers: [InstalledMCPServer]
    public var scannedAt: Date

    public static let empty = ExtensionsInventory(
        plugins: [],
        standaloneSkills: [],
        builtInSkills: [],
        mcpServers: [],
        scannedAt: .distantPast
    )

    /// Flat list of all skills (standalone + plugin skills + built-in) for unified search or legacy consumers.
    public var allSkills: [InstalledSkill] {
        let pluginSkills = plugins.flatMap(\.skills)
        return standaloneSkills + pluginSkills + builtInSkills
    }

    public var userInstalledSkillCount: Int {
        standaloneSkills.count + plugins.reduce(0) { $0 + $1.skills.count }
    }

    public init(
        plugins: [InstalledPlugin] = [],
        standaloneSkills: [InstalledSkill] = [],
        builtInSkills: [InstalledSkill] = [],
        mcpServers: [InstalledMCPServer] = [],
        scannedAt: Date = Date()
    ) {
        self.plugins = plugins
        self.standaloneSkills = standaloneSkills
        self.builtInSkills = builtInSkills
        self.mcpServers = mcpServers
        self.scannedAt = scannedAt
    }
}

public enum SkillManagerError: LocalizedError, Sendable {
    case builtInProtected
    case pathNotFound(String)
    case unsafeTarget(String)
    case removalFailed(String)

    public var errorDescription: String? {
        switch self {
        case .builtInProtected:
            return "系统内置项目受保护，无法直接移除。"
        case .pathNotFound(let p):
            return "目标路径不存在：\(p)"
        case .unsafeTarget(let p):
            return "安全校验未通过，拒绝删除路径：\(p)"
        case .removalFailed(let msg):
            return "移除失败：\(msg)"
        }
    }
}

public struct SkillSearchRoot: Hashable, Sendable {
    public var path: String
    public var provider: SkillProvider
    public var scope: SkillScope
    public var pluginName: String?
    public var projectName: String?

    public init(
        path: String,
        provider: SkillProvider,
        scope: SkillScope,
        pluginName: String? = nil,
        projectName: String? = nil
    ) {
        self.path = path
        self.provider = provider
        self.scope = scope
        self.pluginName = pluginName
        self.projectName = projectName
    }
}

// MARK: - Unified Extensions Scanner (Plugins, Skills, MCP) & Safe Remover

public enum SkillManager {
    public struct ParsedSkillDocument: Hashable, Sendable {
        public var name: String?
        public var description: String?
        public var bodyMarkdown: String
        public var rawMarkdown: String

        public init(name: String?, description: String?, bodyMarkdown: String, rawMarkdown: String) {
            self.name = name
            self.description = description
            self.bodyMarkdown = bodyMarkdown
            self.rawMarkdown = rawMarkdown
        }
    }

    /// Scans all installed Plugins, standalone Skills, built-in Skills, and MCP Servers
    /// across Antigravity, Claude Code, Codex, `~/.agents`, Cursor, and local workspaces.
    public static func scanInventory(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        workspacePaths: [String] = []
    ) async -> ExtensionsInventory {
        await Task.detached(priority: .utility) {
            scanInventorySync(
                homeDirectory: homeDirectory,
                environment: environment,
                workspacePaths: workspacePaths
            )
        }.value
    }

    public static func scanInventorySync(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        workspacePaths: [String] = []
    ) -> ExtensionsInventory {
        let fm = FileManager.default
        let pluginOverrides = loadAntigravityPluginEnabledMap(homeDirectory: homeDirectory)

        // 1. Discover installed Plugins (Antigravity, Claude Code, Workspace)
        var plugins: [InstalledPlugin] = []
        var seenPluginDirs = Set<String>()

        func scanPluginsDir(
            _ baseDir: String,
            provider: SkillProvider,
            scope: SkillScope = .plugin,
            projectName: String? = nil
        ) {
            let normBase = (baseDir as NSString).standardizingPath
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: normBase, isDirectory: &isDir), isDir.boolValue,
                  let entries = try? fm.contentsOfDirectory(atPath: normBase) else { return }

            for entry in entries.sorted() where !entry.hasPrefix(".") {
                let candidateDir = (normBase as NSString).appendingPathComponent(entry)
                guard seenPluginDirs.insert(candidateDir).inserted else { continue }
                let scopedOverrides = (provider == .antigravity && scope == .plugin) ? pluginOverrides : [:]
                if let plugin = parsePluginDirectory(
                    dirPath: candidateDir,
                    folderName: entry,
                    provider: provider,
                    scope: scope,
                    projectName: projectName,
                    enabledOverrides: scopedOverrides
                ) {
                    plugins.append(plugin)
                } else if provider == .claudeCode {
                    // Claude Code plugin cache can be nested: ~/.claude/plugins/<marketplace>/<plugin>
                    var nestedDir: ObjCBool = false
                    if fm.fileExists(atPath: candidateDir, isDirectory: &nestedDir), nestedDir.boolValue,
                       let children = try? fm.contentsOfDirectory(atPath: candidateDir) {
                        for sub in children.sorted() where !sub.hasPrefix(".") {
                            let subPath = (candidateDir as NSString).appendingPathComponent(sub)
                            guard seenPluginDirs.insert(subPath).inserted else { continue }
                            if let subPlugin = parsePluginDirectory(
                                dirPath: subPath,
                                folderName: sub,
                                provider: provider,
                                scope: scope,
                                projectName: projectName,
                                enabledOverrides: [:]
                            ) {
                                plugins.append(subPlugin)
                            }
                        }
                    }
                }
            }
        }

        scanPluginsDir("\(homeDirectory)/.gemini/config/plugins", provider: .antigravity)
        scanPluginsDir("\(homeDirectory)/.gemini/antigravity/plugins", provider: .antigravity)
        scanPluginsDir("\(homeDirectory)/.gemini/antigravity/extensions", provider: .antigravity)
        scanPluginsDir("\(homeDirectory)/.gemini/extensions", provider: .antigravity)
        scanPluginsDir("\(homeDirectory)/.claude/plugins", provider: .claudeCode)

        // Deduplicate workspace paths
        var cleanWorkspaces: [String] = []
        var seenWS = Set<String>()
        for rawWS in workspacePaths {
            let clean = (rawWS as NSString).standardizingPath
            var isDir: ObjCBool = false
            if !clean.isEmpty, seenWS.insert(clean).inserted,
               fm.fileExists(atPath: clean, isDirectory: &isDir), isDir.boolValue {
                cleanWorkspaces.append(clean)
            }
        }

        for ws in cleanWorkspaces {
            let proj = ParserUtilities.projectName(from: ws)
            scanPluginsDir((ws as NSString).appendingPathComponent(".agents/plugins"), provider: .universal, scope: .workspace, projectName: proj)
            scanPluginsDir((ws as NSString).appendingPathComponent(".agent/plugins"), provider: .antigravity, scope: .workspace, projectName: proj)
        }

        plugins.sort { lhs, rhs in
            if lhs.isEnabled != rhs.isEnabled { return lhs.isEnabled && !rhs.isEnabled }
            if lhs.provider != rhs.provider { return lhs.provider.displayName < rhs.provider.displayName }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        // 2. Discover standalone Skills (Personal Global + Workspace) & Built-in Skills separately
        let standaloneRoots = defaultStandaloneSkillRoots(
            homeDirectory: homeDirectory,
            environment: environment,
            workspacePaths: cleanWorkspaces
        )
        let standaloneSkills = scanSync(roots: standaloneRoots)

        let builtInRoots = [
            SkillSearchRoot(
                path: "\(homeDirectory)/.gemini/antigravity/builtin/skills",
                provider: .antigravity,
                scope: .builtIn
            )
        ]
        let builtInSkills = scanSync(roots: builtInRoots)

        // 3. Discover MCP Servers (Standalone JSON/TOML configs + Plugin-bundled MCPs)
        var mcpServers: [InstalledMCPServer] = []
        var seenMCPIds = Set<String>()

        func appendMCP(_ item: InstalledMCPServer) {
            if seenMCPIds.insert(item.id).inserted {
                mcpServers.append(item)
            }
        }

        // Standalone Antigravity / Gemini MCP JSON configs
        for path in [
            "\(homeDirectory)/.gemini/config/mcp_config.json",
            "\(homeDirectory)/.gemini/antigravity/mcp_config.json",
            "\(homeDirectory)/.gemini/settings.json"
        ] {
            for srv in parseJSONMCPConfigFile(
                at: path,
                provider: .antigravity,
                scope: .userGlobal,
                isStandaloneRemovable: true
            ) {
                appendMCP(srv)
            }
        }

        // Standalone Claude Code MCP JSON configs
        let claudeConfigPaths: [String] = {
            var list = ["\(homeDirectory)/.claude.json", "\(homeDirectory)/.claude/settings.json"]
            if let custom = environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
                list.insert((custom as NSString).appendingPathComponent("settings.json"), at: 0)
            }
            return list
        }()
        for path in claudeConfigPaths {
            for srv in parseJSONMCPConfigFile(
                at: path,
                provider: .claudeCode,
                scope: .userGlobal,
                isStandaloneRemovable: true
            ) {
                appendMCP(srv)
            }
        }

        // Standalone Codex MCP TOML config
        let codexConfigPath: String = {
            if let custom = environment["CODEX_HOME"], !custom.isEmpty {
                return (custom as NSString).appendingPathComponent("config.toml")
            }
            return "\(homeDirectory)/.codex/config.toml"
        }()
        for srv in parseCodexTOMLMCPConfigFile(at: codexConfigPath) {
            appendMCP(srv)
        }

        // Workspace MCP configs
        for ws in cleanWorkspaces {
            let proj = ParserUtilities.projectName(from: ws)
            let wsMCPFiles: [(String, SkillProvider)] = [
                (".mcp.json", .claudeCode),
                (".agents/mcp_config.json", .universal),
                (".gemini/mcp_config.json", .antigravity)
            ]
            for (rel, prov) in wsMCPFiles {
                let p = (ws as NSString).appendingPathComponent(rel)
                for srv in parseJSONMCPConfigFile(
                    at: p,
                    provider: prov,
                    scope: .workspace,
                    projectName: proj,
                    isStandaloneRemovable: true
                ) {
                    appendMCP(srv)
                }
            }
        }

        // Plugin-bundled MCP servers
        for plugin in plugins {
            for srv in plugin.mcpServers {
                appendMCP(srv)
            }
        }

        mcpServers.sort { lhs, rhs in
            if lhs.scope.sortRank != rhs.scope.sortRank { return lhs.scope.sortRank < rhs.scope.sortRank }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return ExtensionsInventory(
            plugins: plugins,
            standaloneSkills: standaloneSkills,
            builtInSkills: builtInSkills,
            mcpServers: mcpServers,
            scannedAt: Date()
        )
    }

    /// Standalone (non-plugin) user & workspace skill roots across all common macOS AI coding tools.
    public static func defaultStandaloneSkillRoots(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        workspacePaths: [String] = []
    ) -> [SkillSearchRoot] {
        let fm = FileManager.default
        var roots: [SkillSearchRoot] = []
        var seenPaths = Set<String>()

        func appendRoot(_ root: SkillSearchRoot) {
            let normalized = (root.path as NSString).standardizingPath
            guard seenPaths.insert(normalized).inserted else { return }
            roots.append(
                SkillSearchRoot(
                    path: normalized,
                    provider: root.provider,
                    scope: root.scope,
                    pluginName: root.pluginName,
                    projectName: root.projectName
                )
            )
        }

        // Universal cross-agent skills
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.agents/skills", provider: .universal, scope: .userGlobal))
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.agent/skills", provider: .universal, scope: .userGlobal))
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.cursor/skills", provider: .universal, scope: .userGlobal))

        // Antigravity / Gemini CLI user global skills
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.gemini/config/skills", provider: .antigravity, scope: .userGlobal))
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.gemini/antigravity/skills", provider: .antigravity, scope: .userGlobal))
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.gemini/antigravity/global_skills", provider: .antigravity, scope: .userGlobal))
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.gemini/antigravity-cli/skills", provider: .antigravity, scope: .userGlobal))
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.gemini/skills", provider: .antigravity, scope: .userGlobal))

        // Claude Code user global skills
        if let customClaude = environment["CLAUDE_CONFIG_DIR"], !customClaude.isEmpty {
            appendRoot(SkillSearchRoot(path: (customClaude as NSString).appendingPathComponent("skills"), provider: .claudeCode, scope: .userGlobal))
        }
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.claude/skills", provider: .claudeCode, scope: .userGlobal))

        // Codex user global skills
        if let codexHome = environment["CODEX_HOME"], !codexHome.isEmpty {
            appendRoot(SkillSearchRoot(path: (codexHome as NSString).appendingPathComponent("skills"), provider: .codex, scope: .userGlobal))
        }
        appendRoot(SkillSearchRoot(path: "\(homeDirectory)/.codex/skills", provider: .codex, scope: .userGlobal))

        // Workspace/project-scoped skills
        var seenProjects = Set<String>()
        for rawPath in workspacePaths {
            let clean = (rawPath as NSString).standardizingPath
            guard !clean.isEmpty, seenProjects.insert(clean).inserted else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: clean, isDirectory: &isDir), isDir.boolValue else { continue }
            let projName = ParserUtilities.projectName(from: clean)
            let projectCandidates: [(String, SkillProvider)] = [
                (".agents/skills", .universal),
                (".agent/skills", .antigravity),
                (".gemini/skills", .antigravity),
                (".claude/skills", .claudeCode),
                (".codex/skills", .codex),
                (".cursor/skills", .universal)
            ]
            for (rel, prov) in projectCandidates {
                let candidate = (clean as NSString).appendingPathComponent(rel)
                var cDir: ObjCBool = false
                if fm.fileExists(atPath: candidate, isDirectory: &cDir), cDir.boolValue {
                    appendRoot(SkillSearchRoot(path: candidate, provider: prov, scope: .workspace, projectName: projName))
                }
            }
        }

        return roots
    }

    /// Scans a list of skill search roots (supporting both direct `<root>/<skill>/SKILL.md`
    /// and 2-level nested `<root>/<group>/<skill>/SKILL.md`).
    public static func scan(roots: [SkillSearchRoot]) async -> [InstalledSkill] {
        await Task.detached(priority: .utility) {
            scanSync(roots: roots)
        }.value
    }

    public static func scanSync(roots: [SkillSearchRoot]) -> [InstalledSkill] {
        let fm = FileManager.default
        var results: [InstalledSkill] = []
        var seenDirs = Set<String>()

        func tryIngestSkillDir(_ dirPath: String, folderName: String, root: SkillSearchRoot) -> Bool {
            let normDir = (dirPath as NSString).standardizingPath
            guard !seenDirs.contains(normDir) else { return true }

            let lstatAttrs = try? fm.attributesOfItem(atPath: normDir)
            let isSymlink = (lstatAttrs?[.type] as? FileAttributeType) == .typeSymbolicLink
            let symlinkTarget: String? = isSymlink ? (try? fm.destinationOfSymbolicLink(atPath: normDir)) : nil

            var childIsDir: ObjCBool = false
            guard fm.fileExists(atPath: normDir, isDirectory: &childIsDir), childIsDir.boolValue else {
                return false
            }

            let skillFileCandidates = ["SKILL.md", "skill.md"]
            guard let skillFilePath = skillFileCandidates
                .map({ (normDir as NSString).appendingPathComponent($0) })
                .first(where: { fm.fileExists(atPath: $0) }) else {
                return false
            }

            seenDirs.insert(normDir)
            let rawMarkdown = (try? String(contentsOfFile: skillFilePath, encoding: .utf8)) ?? ""
            let parsed = parseSkillMarkdown(rawMarkdown)
            let (totalBytes, fileCount, companions, latestMod) = inspectSkillDirectory(
                dirPath: normDir,
                skillFilePath: skillFilePath
            )

            let displayName = (parsed.name?.isEmpty == false) ? parsed.name! : folderName
            let desc = (parsed.description?.isEmpty == false) ? parsed.description! : "暂无技能描述"

            results.append(
                InstalledSkill(
                    name: displayName,
                    folderName: folderName,
                    description: desc,
                    provider: root.provider,
                    scope: root.scope,
                    pluginName: root.pluginName,
                    projectName: root.projectName,
                    directoryPath: normDir,
                    skillFilePath: skillFilePath,
                    isSymlink: isSymlink,
                    symlinkTargetPath: symlinkTarget,
                    totalSizeBytes: totalBytes,
                    fileCount: fileCount,
                    companionFiles: companions,
                    modifiedAt: latestMod,
                    bodyMarkdown: parsed.bodyMarkdown,
                    rawMarkdown: parsed.rawMarkdown
                )
            )
            return true
        }

        for root in roots {
            var rootIsDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &rootIsDir), rootIsDir.boolValue else {
                continue
            }
            guard let children = try? fm.contentsOfDirectory(atPath: root.path) else {
                continue
            }

            for child in children.sorted() where !child.hasPrefix(".") {
                let dirPath = (root.path as NSString).appendingPathComponent(child)
                if tryIngestSkillDir(dirPath, folderName: child, root: root) {
                    continue
                }
                // Check depth 2 (e.g. skills/<collection>/<skill-name>/SKILL.md)
                var subIsDir: ObjCBool = false
                if fm.fileExists(atPath: dirPath, isDirectory: &subIsDir), subIsDir.boolValue,
                   let grandChildren = try? fm.contentsOfDirectory(atPath: dirPath) {
                    for gc in grandChildren.sorted() where !gc.hasPrefix(".") {
                        let gcPath = (dirPath as NSString).appendingPathComponent(gc)
                        _ = tryIngestSkillDir(gcPath, folderName: gc, root: root)
                    }
                }
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.scope.sortRank != rhs.scope.sortRank {
                return lhs.scope.sortRank < rhs.scope.sortRank
            }
            if lhs.provider != rhs.provider {
                return lhs.provider.displayName < rhs.provider.displayName
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Plugin Parsing

    private static func loadAntigravityPluginEnabledMap(homeDirectory: String) -> [String: Bool] {
        let cfgPath = "\(homeDirectory)/.gemini/config/config.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: cfgPath)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pluginsObj = root["plugins"] as? [String: Any] else {
            return [:]
        }
        var map: [String: Bool] = [:]
        for (key, value) in pluginsObj {
            if let dict = value as? [String: Any], let enabled = dict["enabled"] as? Bool {
                map[key] = enabled
            }
        }
        return map
    }

    private static func parsePluginDirectory(
        dirPath: String,
        folderName: String,
        provider: SkillProvider,
        scope: SkillScope,
        projectName: String?,
        enabledOverrides: [String: Bool]
    ) -> InstalledPlugin? {
        let fm = FileManager.default
        let normDir = (dirPath as NSString).standardizingPath
        let lstatAttrs = try? fm.attributesOfItem(atPath: normDir)
        let isSymlink = (lstatAttrs?[.type] as? FileAttributeType) == .typeSymbolicLink
        let symlinkTarget: String? = isSymlink ? (try? fm.destinationOfSymbolicLink(atPath: normDir)) : nil

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: normDir, isDirectory: &isDir), isDir.boolValue else { return nil }

        let manifestCandidates = [
            "plugin.json",
            ".antigravity-plugin/plugin.json",
            ".gemini-plugin/plugin.json",
            ".claude-plugin/plugin.json",
            "gemini-extension.json"
        ]
        let manifestPath = manifestCandidates
            .map { (normDir as NSString).appendingPathComponent($0) }
            .first { fm.fileExists(atPath: $0) }

        let skillsDir = (normDir as NSString).appendingPathComponent("skills")
        let hasSkillsDir = fm.fileExists(atPath: skillsDir)
        let mcpConfigPath = (normDir as NSString).appendingPathComponent("mcp_config.json")
        let mcpAltPath = (normDir as NSString).appendingPathComponent("mcp.json")
        let hasMCP = fm.fileExists(atPath: mcpConfigPath) || fm.fileExists(atPath: mcpAltPath)

        // Must have a manifest, skills/, or mcp config to qualify as an installed plugin
        guard manifestPath != nil || hasSkillsDir || hasMCP else { return nil }

        var displayName = folderName
        var version: String? = nil
        var desc = ""
        var author: String? = nil
        var homepageURL: String? = nil
        var repositoryURL: String? = nil
        var logoImagePath: String? = nil
        var manifestDisabled = false

        if let mPath = manifestPath,
           let data = try? Data(contentsOf: URL(fileURLWithPath: mPath)),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let dn = obj["displayName"] as? String, !dn.isEmpty {
                displayName = dn
            } else if let n = obj["name"] as? String, !n.isEmpty {
                displayName = n
            }
            if let v = obj["version"] as? String, !v.isEmpty { version = v }
            if let d = obj["description"] as? String { desc = d }
            if let a = obj["author"] as? String, !a.isEmpty {
                author = a
            } else if let aDict = obj["author"] as? [String: Any], let aName = aDict["name"] as? String, !aName.isEmpty {
                author = aName
            }
            if let hp = obj["homepage"] as? String, !hp.isEmpty { homepageURL = hp }
            if let repo = obj["repository"] as? String, !repo.isEmpty {
                repositoryURL = repo
            } else if let rDict = obj["repository"] as? [String: Any], let u = rDict["url"] as? String, !u.isEmpty {
                repositoryURL = u
            }
            if let disabled = obj["disabled"] as? Bool { manifestDisabled = disabled }
            if let logoRel = obj["logo"] as? String, !logoRel.isEmpty {
                let candidate = (normDir as NSString).appendingPathComponent(logoRel)
                let ext = (candidate as NSString).pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "icns", "webp"].contains(ext), fm.fileExists(atPath: candidate) {
                    logoImagePath = candidate
                }
            }
        }

        // Also check common icon.png fallback if manifest didn't specify a raster logo
        if logoImagePath == nil {
            for fallbackIcon in ["icon.png", "assets/icon.png", "logo.png", "assets/logo.png"] {
                let candidate = (normDir as NSString).appendingPathComponent(fallbackIcon)
                if fm.fileExists(atPath: candidate) {
                    logoImagePath = candidate
                    break
                }
            }
        }

        let isEnabled = enabledOverrides[folderName] ?? !manifestDisabled

        // Scan skills bundled in this plugin
        let skills: [InstalledSkill] = hasSkillsDir
            ? scanSync(roots: [
                SkillSearchRoot(
                    path: skillsDir,
                    provider: provider,
                    scope: .plugin,
                    pluginName: displayName,
                    projectName: projectName
                )
            ])
            : []

        // Parse MCP servers bundled in this plugin (deduplicated by server name, preferring mcp_config.json over mcp.json)
        var mcpMap: [String: InstalledMCPServer] = [:]
        for p in [mcpConfigPath, mcpAltPath] where fm.fileExists(atPath: p) {
            for srv in parseJSONMCPConfigFile(
                at: p,
                provider: provider,
                scope: .plugin,
                pluginName: displayName,
                projectName: projectName,
                isEnabled: isEnabled,
                isStandaloneRemovable: false
            ) where mcpMap[srv.name.lowercased()] == nil {
                mcpMap[srv.name.lowercased()] = srv
            }
        }
        let mcpServers = mcpMap.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        // Scan rules/*.md
        var ruleFiles: [SkillFileEntry] = []
        let rulesDir = (normDir as NSString).appendingPathComponent("rules")
        if let ruleEntries = try? fm.contentsOfDirectory(atPath: rulesDir) {
            for r in ruleEntries.sorted() where !r.hasPrefix(".") {
                let rp = (rulesDir as NSString).appendingPathComponent(r)
                let attrs = try? fm.attributesOfItem(atPath: rp)
                let sz = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                ruleFiles.append(SkillFileEntry(relativePath: "rules/\(r)", path: rp, fileSize: sz))
            }
        }

        let hasHooks = fm.fileExists(atPath: (normDir as NSString).appendingPathComponent("hooks.json"))
        let hasSidecars = fm.fileExists(atPath: (normDir as NSString).appendingPathComponent("sidecars"))

        let (totalBytes, latestMod) = measureDirectorySize(normDir)

        if desc.isEmpty, let firstSkillDesc = skills.first?.description {
            desc = firstSkillDesc
        }

        return InstalledPlugin(
            identifier: folderName,
            displayName: displayName,
            version: version,
            description: desc.isEmpty ? "已安装的扩展插件" : desc,
            author: author,
            homepageURL: homepageURL,
            repositoryURL: repositoryURL,
            logoImagePath: logoImagePath,
            provider: provider,
            scope: scope,
            projectName: projectName,
            directoryPath: normDir,
            manifestPath: manifestPath,
            isEnabled: isEnabled,
            isSymlink: isSymlink,
            symlinkTargetPath: symlinkTarget,
            skills: skills,
            mcpServers: mcpServers,
            ruleFiles: ruleFiles,
            hasHooks: hasHooks,
            hasSidecars: hasSidecars,
            totalSizeBytes: totalBytes,
            modifiedAt: latestMod
        )
    }

    // MARK: - MCP Config Parsers (JSON + Codex TOML)

    public static func parseJSONMCPConfigFile(
        at path: String,
        provider: SkillProvider,
        scope: SkillScope,
        pluginName: String? = nil,
        projectName: String? = nil,
        isEnabled: Bool = true,
        isStandaloneRemovable: Bool = false
    ) -> [InstalledMCPServer] {
        let normPath = (path as NSString).standardizingPath
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: normPath)), !data.isEmpty else { return [] }
        return parseJSONMCPConfigData(
            data,
            configFilePath: normPath,
            provider: provider,
            scope: scope,
            pluginName: pluginName,
            projectName: projectName,
            isEnabled: isEnabled,
            isStandaloneRemovable: isStandaloneRemovable
        )
    }

    public static func parseJSONMCPConfigData(
        _ data: Data,
        configFilePath: String,
        provider: SkillProvider,
        scope: SkillScope,
        pluginName: String? = nil,
        projectName: String? = nil,
        isEnabled: Bool = true,
        isStandaloneRemovable: Bool = false
    ) -> [InstalledMCPServer] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let serversObj = root["mcpServers"] as? [String: Any] else {
            return []
        }

        var results: [InstalledMCPServer] = []
        for (name, rawVal) in serversObj {
            guard let cfg = rawVal as? [String: Any] else { continue }
            let disabled = (cfg["disabled"] as? Bool) ?? false
            let url = (cfg["url"] as? String) ?? (cfg["serverUrl"] as? String)
            let command = cfg["command"] as? String
            let args = (cfg["args"] as? [String]) ?? []
            let envKeys = (cfg["env"] as? [String: Any]).map { Array($0.keys).sorted() } ?? []

            let transport: MCPTransportKind
            let endpoint: String
            if let url, !url.isEmpty {
                transport = .http
                endpoint = url
            } else if let command, !command.isEmpty {
                transport = .stdio
                endpoint = ([command] + args).joined(separator: " ")
            } else {
                continue
            }

            results.append(
                InstalledMCPServer(
                    name: name,
                    provider: provider,
                    scope: scope,
                    pluginName: pluginName,
                    projectName: projectName,
                    transport: transport,
                    endpoint: endpoint,
                    command: command,
                    args: args,
                    envKeys: envKeys,
                    configFilePath: configFilePath,
                    isEnabled: isEnabled && !disabled,
                    isStandaloneRemovable: isStandaloneRemovable
                )
            )
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func parseCodexTOMLMCPConfigFile(at path: String) -> [InstalledMCPServer] {
        let normPath = (path as NSString).standardizingPath
        guard let raw = try? String(contentsOfFile: normPath, encoding: .utf8), !raw.isEmpty else { return [] }
        return parseCodexTOMLMCPConfig(raw, configFilePath: normPath)
    }

    /// Lightweight TOML parser for Codex `[mcp_servers.<name>]` blocks.
    /// Handles inline `#` comments, quoted dotted server names (`[mcp_servers."foo.bar"]`),
    /// multi-line & quote-aware `args = [...]` arrays, and skips all 3+ segment subtables (`.env`, `.http_headers`, etc.).
    public static func parseCodexTOMLMCPConfig(_ toml: String, configFilePath: String) -> [InstalledMCPServer] {
        var blocks: [String: (command: String?, args: [String], url: String?, enabled: Bool)] = [:]
        var currentServer: String? = nil
        var pendingArgsServer: String? = nil
        var pendingArgsBuffer = ""

        for rawLine in toml.components(separatedBy: .newlines) {
            let stripped = stripTOMLInlineComment(rawLine).trimmingCharacters(in: .whitespaces)
            if stripped.isEmpty { continue }

            // Continue accumulating a multi-line `args = [ ... ]` value
            if let argsServer = pendingArgsServer {
                pendingArgsBuffer += " " + stripped
                if tomlArrayHasClosingBracket(pendingArgsBuffer) {
                    if var entry = blocks[argsServer] {
                        entry.args = parseTOMLStringArray(pendingArgsBuffer)
                        blocks[argsServer] = entry
                    }
                    pendingArgsServer = nil
                    pendingArgsBuffer = ""
                }
                continue
            }

            if stripped.hasPrefix("[") && stripped.hasSuffix("]") && !stripped.hasPrefix("[[") {
                let header = String(stripped.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                let segments = parseTOMLDottedHeader(header)
                if segments.count == 2 && segments[0] == "mcp_servers" && !segments[1].isEmpty {
                    let cleanName = segments[1]
                    currentServer = cleanName
                    if blocks[cleanName] == nil {
                        blocks[cleanName] = (nil, [], nil, true)
                    }
                } else {
                    // Any other section or 3+ segment subtable (`[mcp_servers.foo.env]`, `.http_headers`, etc.)
                    currentServer = nil
                }
                continue
            }

            guard let name = currentServer, var entry = blocks[name],
                  let eqIdx = stripped.firstIndex(of: "=") else { continue }
            let key = String(stripped[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            let val = String(stripped[stripped.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)

            switch key {
            case "command":
                entry.command = stripYAMLQuotes(val)
            case "url":
                entry.url = stripYAMLQuotes(val)
            case "enabled":
                entry.enabled = (val.lowercased() != "false")
            case "args":
                if val.hasPrefix("[") {
                    if tomlArrayHasClosingBracket(val) {
                        entry.args = parseTOMLStringArray(val)
                    } else {
                        pendingArgsServer = name
                        pendingArgsBuffer = val
                    }
                }
            default:
                break
            }
            blocks[name] = entry
        }

        return blocks.compactMap { name, entry in
            if let url = entry.url, !url.isEmpty {
                return InstalledMCPServer(
                    name: name,
                    provider: .codex,
                    scope: .userGlobal,
                    transport: .http,
                    endpoint: url,
                    configFilePath: configFilePath,
                    isEnabled: entry.enabled,
                    isStandaloneRemovable: false
                )
            } else if let cmd = entry.command, !cmd.isEmpty {
                return InstalledMCPServer(
                    name: name,
                    provider: .codex,
                    scope: .userGlobal,
                    transport: .stdio,
                    endpoint: ([cmd] + entry.args).joined(separator: " "),
                    command: cmd,
                    args: entry.args,
                    configFilePath: configFilePath,
                    isEnabled: entry.enabled,
                    isStandaloneRemovable: false
                )
            }
            return nil
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func stripTOMLInlineComment(_ line: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        for idx in line.indices {
            let ch = line[idx]
            if inDouble {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDouble = false
                }
            } else if inSingle {
                if ch == "'" {
                    inSingle = false
                }
            } else {
                if ch == "\"" {
                    inDouble = true
                } else if ch == "'" {
                    inSingle = true
                } else if ch == "#" {
                    return String(line[..<idx])
                }
            }
        }
        return line
    }

    private static func parseTOMLDottedHeader(_ header: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var inDouble = false
        var inSingle = false
        var escaped = false

        for ch in header {
            if inDouble {
                if escaped {
                    current.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDouble = false
                } else {
                    current.append(ch)
                }
            } else if inSingle {
                if ch == "'" {
                    inSingle = false
                } else {
                    current.append(ch)
                }
            } else {
                if ch == "\"" {
                    inDouble = true
                } else if ch == "'" {
                    inSingle = true
                } else if ch == "." {
                    let trimmed = current.trimmingCharacters(in: .whitespaces)
                    segments.append(trimmed)
                    current = ""
                } else {
                    current.append(ch)
                }
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty || !segments.isEmpty {
            segments.append(tail)
        }
        return segments
    }

    private static func tomlArrayHasClosingBracket(_ text: String) -> Bool {
        var inDouble = false
        var inSingle = false
        var escaped = false
        var depth = 0
        for ch in text {
            if inDouble {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else {
                if ch == "\"" { inDouble = true }
                else if ch == "'" { inSingle = true }
                else if ch == "[" { depth += 1 }
                else if ch == "]" {
                    depth -= 1
                    if depth == 0 { return true }
                }
            }
        }
        return false
    }

    private static func parseTOMLStringArray(_ text: String) -> [String] {
        guard let openIdx = text.firstIndex(of: "[") else { return [] }
        var items: [String] = []
        var current = ""
        var inDouble = false
        var inSingle = false
        var escaped = false
        var sawQuote = false
        var finishedQuote = false

        var idx = text.index(after: openIdx)
        while idx < text.endIndex {
            let ch = text[idx]
            if inDouble {
                if escaped {
                    current.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDouble = false
                    finishedQuote = true
                } else {
                    current.append(ch)
                }
            } else if inSingle {
                if ch == "'" {
                    inSingle = false
                    finishedQuote = true
                } else {
                    current.append(ch)
                }
            } else {
                if ch == "\"" {
                    inDouble = true
                    if !sawQuote {
                        current = ""
                        sawQuote = true
                    }
                } else if ch == "'" {
                    inSingle = true
                    if !sawQuote {
                        current = ""
                        sawQuote = true
                    }
                } else if ch == "," || ch == "]" {
                    let val = sawQuote ? current : current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty || sawQuote {
                        if !val.isEmpty {
                            items.append(val)
                        }
                    }
                    current = ""
                    sawQuote = false
                    finishedQuote = false
                    if ch == "]" { break }
                } else if !finishedQuote {
                    current.append(ch)
                }
            }
            idx = text.index(after: idx)
        }
        return items
    }

    // MARK: - Safe Removal Actions (Trash for Directories, Surgical JSON Edit for Standalone MCP)

    /// Safely removes a user/workspace/plugin skill by moving it to the macOS Trash (reversible!).
    /// - For symlinked skills, removes only the symlink itself without deleting the target folder.
    /// - Refuses to delete built-in skills or paths that do not look like a real skill directory.
    public static func removeSkill(_ skill: InstalledSkill, moveToTrash: Bool = true) throws {
        guard skill.isRemovable else {
            throw SkillManagerError.builtInProtected
        }
        try removeManagedDirectory(
            at: skill.directoryPath,
            moveToTrash: moveToTrash,
            requiredMarkerFiles: ["SKILL.md", "skill.md"],
            allowedContainerNames: ["skills"]
        )
    }

    /// Safely removes an entire installed plugin directory by moving it to the macOS Trash.
    public static func removePlugin(_ plugin: InstalledPlugin, moveToTrash: Bool = true) throws {
        guard plugin.isRemovable else {
            throw SkillManagerError.builtInProtected
        }
        try removeManagedDirectory(
            at: plugin.directoryPath,
            moveToTrash: moveToTrash,
            requiredMarkerFiles: [
                "plugin.json",
                ".antigravity-plugin/plugin.json",
                ".gemini-plugin/plugin.json",
                ".claude-plugin/plugin.json",
                "gemini-extension.json",
                "skills",
                "mcp_config.json",
                "mcp.json"
            ],
            allowedContainerNames: ["plugins", "extensions"]
        )
    }

    /// Safely removes a standalone MCP server entry from its JSON config file (`mcpServers.<name>`),
    /// preserving all other keys and MCP servers untouched.
    public static func removeStandaloneMCPServer(_ server: InstalledMCPServer) throws {
        guard server.isStandaloneRemovable else {
            throw SkillManagerError.unsafeTarget(server.configFilePath)
        }
        let url = URL(fileURLWithPath: server.configFilePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SkillManagerError.pathNotFound(url.path)
        }
        do {
            let data = try Data(contentsOf: url)
            guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  var servers = root["mcpServers"] as? [String: Any] else {
                throw SkillManagerError.unsafeTarget(url.path)
            }
            guard servers.removeValue(forKey: server.name) != nil else {
                throw SkillManagerError.pathNotFound(server.name)
            }
            root["mcpServers"] = servers
            let updated = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try updated.write(to: url, options: .atomic)
        } catch let err as SkillManagerError {
            throw err
        } catch {
            throw SkillManagerError.removalFailed(error.localizedDescription)
        }
    }

    private static func removeManagedDirectory(
        at rawPath: String,
        moveToTrash: Bool,
        requiredMarkerFiles: [String],
        allowedContainerNames: Set<String>
    ) throws {
        let fm = FileManager.default
        let targetPath = (rawPath as NSString).standardizingPath
        let targetURL = URL(fileURLWithPath: targetPath)

        let lstatAttrs = try? fm.attributesOfItem(atPath: targetPath)
        guard lstatAttrs != nil else {
            throw SkillManagerError.pathNotFound(targetPath)
        }
        let isSymlink = (lstatAttrs?[.type] as? FileAttributeType) == .typeSymbolicLink

        // Resolve parent path canonically (without resolving the final symlink target itself)
        // and verify the item lives strictly inside a managed skills/plugins/extensions root, never built-in.
        let resolvedParent = targetURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let parentComponents = resolvedParent.pathComponents.filter { $0 != "/" }
        let pathComponents = targetURL.pathComponents.filter { $0 != "/" }
        guard pathComponents.count >= 3,
              !parentComponents.contains(where: { $0.lowercased() == "builtin" }),
              parentComponents.contains(where: { allowedContainerNames.contains($0.lowercased()) }) else {
            throw SkillManagerError.unsafeTarget(targetPath)
        }

        if !isSymlink {
            let hasMarker = requiredMarkerFiles.contains { rel in
                fm.fileExists(atPath: (targetPath as NSString).appendingPathComponent(rel))
            }
            guard hasMarker else {
                throw SkillManagerError.unsafeTarget(targetPath)
            }
        }

        do {
            if isSymlink || !moveToTrash {
                try fm.removeItem(at: targetURL)
            } else {
                // Never silently escalate a failed Trash move into permanent deletion (`removeItem`).
                try fm.trashItem(at: targetURL, resultingItemURL: nil)
            }
        } catch {
            throw SkillManagerError.removalFailed(error.localizedDescription)
        }
    }

    // MARK: - SKILL.md YAML Frontmatter Parsing

    /// Parses YAML frontmatter (`name`, `description` including single-line, quoted, and `>`/`|` block scalars)
    /// and separates the Markdown body.
    public static func parseSkillMarkdown(_ raw: String) -> ParsedSkillDocument {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var name: String? = nil
        var description: String? = nil
        var bodyStartIndex = 0

        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var closingIndex: Int? = nil
            for idx in 1..<lines.count {
                let t = lines[idx].trimmingCharacters(in: .whitespaces)
                if t == "---" || t == "..." {
                    closingIndex = idx
                    break
                }
            }

            if let endIdx = closingIndex {
                let fmLines = Array(lines[1..<endIdx])
                let fields = parseSimpleYAMLFrontmatter(fmLines)
                name = fields["name"]
                description = fields["description"]
                bodyStartIndex = endIdx + 1
            }
        }

        let body = lines[bodyStartIndex...]
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if description == nil || description?.isEmpty == true {
            for line in body.components(separatedBy: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("#") || t.hasPrefix("---") || t.hasPrefix("```") {
                    continue
                }
                description = t
                break
            }
        }

        return ParsedSkillDocument(
            name: name?.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description?.trimmingCharacters(in: .whitespacesAndNewlines),
            bodyMarkdown: body,
            rawMarkdown: normalized
        )
    }

    private static func parseSimpleYAMLFrontmatter(_ lines: [String]) -> [String: String] {
        var result: [String: String] = [:]
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || line.hasPrefix(" ") || line.hasPrefix("\t") {
                i += 1
                continue
            }
            guard let colonIdx = line.firstIndex(of: ":") else {
                i += 1
                continue
            }
            let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces).lowercased()
            let afterColon = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)

            if afterColon == ">" || afterColon == ">-" || afterColon == ">+" ||
               afterColon == "|" || afterColon == "|-" || afterColon == "|+" ||
               afterColon.isEmpty {
                let isLiteral = afterColon.hasPrefix("|")
                var blockLines: [String] = []
                i += 1
                while i < lines.count {
                    let next = lines[i]
                    if next.trimmingCharacters(in: .whitespaces).isEmpty {
                        blockLines.append("")
                        i += 1
                        continue
                    }
                    if next.hasPrefix(" ") || next.hasPrefix("\t") {
                        blockLines.append(next.trimmingCharacters(in: .whitespaces))
                        i += 1
                    } else {
                        break
                    }
                }
                let joined = isLiteral
                    ? blockLines.joined(separator: "\n")
                    : blockLines.filter { !$0.isEmpty }.joined(separator: " ")
                if !joined.isEmpty {
                    result[key] = stripYAMLQuotes(joined)
                }
            } else {
                result[key] = stripYAMLQuotes(afterColon)
                i += 1
            }
        }
        return result
    }

    private static func stripYAMLQuotes(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2 && ((s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'"))) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    private static func measureDirectorySize(_ dirPath: String) -> (totalBytes: Int64, latestMod: Date) {
        let fm = FileManager.default
        let resolvedURL = URL(fileURLWithPath: dirPath).resolvingSymlinksInPath()
        var totalBytes: Int64 = 0
        var latestMod = (try? fm.attributesOfItem(atPath: resolvedURL.path)[.modificationDate] as? Date) ?? Date()

        if let enumerator = fm.enumerator(
            at: resolvedURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
                guard vals?.isRegularFile == true else { continue }
                totalBytes += Int64(vals?.fileSize ?? 0)
                if let mod = vals?.contentModificationDate, mod > latestMod {
                    latestMod = mod
                }
            }
        }
        return (totalBytes, latestMod)
    }

    private static func inspectSkillDirectory(
        dirPath: String,
        skillFilePath: String
    ) -> (totalBytes: Int64, fileCount: Int, companions: [SkillFileEntry], latestMod: Date) {
        let fm = FileManager.default
        let resolvedRootURL = URL(fileURLWithPath: dirPath).resolvingSymlinksInPath()
        var totalBytes: Int64 = 0
        var fileCount = 0
        var companions: [SkillFileEntry] = []
        let resolvedSkillPath = URL(fileURLWithPath: skillFilePath).resolvingSymlinksInPath().path
        var latestMod = (try? fm.attributesOfItem(atPath: resolvedSkillPath)[.modificationDate] as? Date) ?? Date()

        let normalizedSkillMD = (resolvedSkillPath as NSString).standardizingPath
        let prefixWithSlash = (resolvedRootURL.path as NSString).standardizingPath + "/"

        if let enumerator = fm.enumerator(
            at: resolvedRootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
                guard vals?.isRegularFile == true else { continue }
                let size = Int64(vals?.fileSize ?? 0)
                totalBytes += size
                fileCount += 1
                if let mod = vals?.contentModificationDate, mod > latestMod {
                    latestMod = mod
                }
                let path = (url.path as NSString).standardizingPath
                if path != normalizedSkillMD {
                    let rel = path.hasPrefix(prefixWithSlash) ? String(path.dropFirst(prefixWithSlash.count)) : url.lastPathComponent
                    companions.append(SkillFileEntry(relativePath: rel, path: path, fileSize: size))
                }
            }
        }

        companions.sort { $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending }
        return (totalBytes, max(1, fileCount), Array(companions.prefix(40)), latestMod)
    }
}
