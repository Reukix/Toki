import Foundation

/// Generates realistic multi-agent sample sessions & transcripts so users can preview Toki
/// immediately even before populating all 3 agents' local directories.
public enum SampleDataGenerator {
    public static func generateSessions(referenceDate: Date = Date()) -> [SessionSummary] {
        let calendar = Calendar.current
        let templates: [(AgentSource, String, String, String, String?, Int, Int, Int, Int, Int)] = [
            (.claudeCode, "重构 SwiftUI 增量索引与缓存层", "Toki", "claude-sonnet-4-6", "main", 0, 48_200, 612_000, 32_400, 14_800),
            (.antigravity, "调研 yetone/magpie 并规划精简版 macOS 架构", "Toki", "gemini-4-neon-xhigh", "main", 0, 34_600, 298_000, 0, 11_400),
            (.codex, "修复 Codex rollout JSONL token_count 增量统计边界", "Toki", "gpt-5.3-codex", "feat/codex-parser", 0, 29_400, 241_500, 0, 8_950),
            (.claudeCode, "排查 Cloudflare Worker D1 连接池超时问题", "edge-api", "claude-opus-4-6", "fix/d1-timeout", 1, 61_500, 892_000, 48_000, 19_200),
            (.codex, "编写 Rust CLI 参数解析与集成测试", "fastgrep", "gpt-5.4", "main", 2, 22_800, 184_000, 0, 7_600),
            (.antigravity, "设计多维度用量热力图与菜单栏状态面板", "Toki", "gemini-3.1-pro", "ui/dashboard", 2, 19_200, 156_000, 0, 6_450),
            (.claudeCode, "迁移 Next.js App Router 中间件认证逻辑", "web-console", "claude-sonnet-4-5", "feat/auth-v2", 3, 41_000, 520_000, 25_000, 12_300),
            (.codex, "优化 SQLite FTS5 全文检索索引速度", "local-notes", "gpt-5.2-codex", "perf/fts5", 4, 18_400, 165_000, 0, 5_900),
            (.antigravity, "梳理 API 速率限制与错误重试退避策略", "edge-api", "gemini-3-flash", "main", 5, 14_900, 112_000, 0, 4_200),
            (.claudeCode, "实现暗黑模式 Design Token 与无障碍对比度校验", "web-console", "claude-sonnet-4-6", "design/tokens", 6, 33_700, 405_000, 18_500, 9_800),
            (.codex, "自动生成 OpenAPI TypeScript 客户端 SDK", "edge-api", "gpt-5-codex", "chore/sdk", 8, 25_100, 210_000, 0, 8_100),
            (.antigravity, "排查 Xcode 打包 notarization 签名配置", "Toki", "gemini-4-neon-xhigh", "release/v1", 10, 27_800, 240_000, 0, 7_900),
            (.claudeCode, "重构 Markdown 表格与代码块流式渲染器", "local-notes", "claude-opus-4-5", "feat/md", 12, 54_200, 760_000, 39_000, 16_400),
            (.codex, "补充 GitHub Actions CI 缓存与并发测试", "fastgrep", "gpt-5.3-codex", "ci/matrix", 15, 16_200, 138_000, 0, 5_100),
            (.claudeCode, "诊断 macOS FSEvents 监听内存泄漏", "Toki", "claude-haiku-4-5", "fix/watcher", 19, 12_400, 145_000, 9_200, 4_600),
            (.antigravity, "评审数据库 Schema 迁移脚本与回滚预案", "edge-api", "gemini-2.5-pro", "db/v4", 24, 21_500, 178_000, 0, 6_300)
        ]

        return templates.enumerated().map { idx, tpl in
            let (source, title, project, model, branch, daysAgo, freshIn, cacheRead, cacheWrite, outTok) = tpl
            let updatedAt: Date
            if idx == 0 {
                updatedAt = referenceDate.addingTimeInterval(-90) // Active 90s ago to demonstrate live speed telemetry
            } else {
                updatedAt = calendar.date(byAdding: .day, value: -daysAgo, to: referenceDate)
                    .flatMap { calendar.date(byAdding: .minute, value: -(idx * 27 + 12), to: $0) } ?? referenceDate
            }
            let startedAt = updatedAt.addingTimeInterval(-Double(420 + idx * 145))

            let turns = max(3, 5 + (idx % 6))
            var events: [UsageEvent] = []
            var total = TokenUsage.zero
            let sessionId = "demo-\(source.rawValue)-\(idx + 1)"

            let baseSpeedTokPerSec: Double = {
                switch source {
                case .antigravity: return model.contains("flash") ? 148.0 : 108.0
                case .codex: return 86.0
                case .claudeCode: return model.contains("haiku") ? 132.0 : (model.contains("opus") ? 54.0 : 74.0)
                }
            }()

            for t in 0..<turns {
                let frac = 1.0 / Double(turns)
                let outCount = Int(Double(outTok) * frac)
                let turnUsage = TokenUsage(
                    inputTokens: Int(Double(freshIn) * frac),
                    cacheReadTokens: Int(Double(cacheRead) * frac),
                    cacheWriteTokens: t == 0 ? cacheWrite : 0,
                    outputTokens: outCount,
                    reasoningTokens: source == .codex ? Int(Double(outTok) * frac * 0.35) : 0
                )
                total += turnUsage
                let ts = startedAt.addingTimeInterval(Double(t + 1) * (updatedAt.timeIntervalSince(startedAt) / Double(turns)))
                let jitter = 0.85 + Double((idx + t) % 5) * 0.08
                let estDecode = max(1.2, Double(outCount) / (baseSpeedTokPerSec * jitter))
                let estTTFT = 2.4 + Double((idx * 3 + t * 7) % 11) * 0.55
                let estDuration = estTTFT + estDecode
                events.append(
                    UsageEvent(
                        id: "\(sessionId)-t\(t)",
                        timestamp: ts,
                        source: source,
                        sessionId: sessionId,
                        model: model,
                        projectName: project,
                        usage: turnUsage,
                        durationSeconds: estDuration,
                        ttftSeconds: estTTFT,
                        reasoningEffort: source == .antigravity ? "xhigh" : (source == .codex ? "high" : nil),
                        status: "success"
                    )
                )
            }

            let demoToolStats: [SessionToolStat] = {
                switch source {
                case .claudeCode:
                    var list = [
                        SessionToolStat(name: "Read", callCount: turns + 3, errorCount: 0),
                        SessionToolStat(name: "Edit", callCount: max(2, turns / 2), errorCount: 0),
                        SessionToolStat(name: "Grep", callCount: 3 + (idx % 3), errorCount: 0),
                        SessionToolStat(name: "Bash", callCount: 2 + (idx % 4), errorCount: idx % 3 == 0 ? 1 : 0)
                    ]
                    if idx % 3 == 0 {
                        list.append(SessionToolStat(name: "mcp__cloudflare__docs", callCount: 2, errorCount: 0))
                    }
                    return list
                case .codex:
                    return [
                        SessionToolStat(name: "shell_command", callCount: turns + 2, errorCount: idx % 2 == 0 ? 1 : 0),
                        SessionToolStat(name: "apply_patch", callCount: max(2, turns - 1), errorCount: 0),
                        SessionToolStat(name: "read_file", callCount: 4, errorCount: 0)
                    ]
                case .antigravity:
                    var list = [
                        SessionToolStat(name: "read_file", callCount: turns + 2, errorCount: 0),
                        SessionToolStat(name: "edit_file", callCount: max(2, turns / 2), errorCount: 0),
                        SessionToolStat(name: "run_command", callCount: 3, errorCount: idx % 4 == 1 ? 1 : 0),
                        SessionToolStat(name: "mcp::cloudflare::docs", callCount: 2 + (idx % 2), errorCount: idx == 1 ? 1 : 0)
                    ]
                    if idx == 1 {
                        list.append(SessionToolStat(name: "invoke_subagent", callCount: 2, errorCount: 0))
                    }
                    return list
                }
            }()

            let demoInvokedSkills: [String] = {
                if idx == 0 || idx == 5 { return ["swiftui-liquid-glass"] }
                if idx == 3 || idx == 8 { return ["workers-best-practices"] }
                return []
            }()

            let demoTouchedFiles: [String] = [
                "/Users/demo/Projects/\(project)/Sources/Core/Engine.swift",
                "/Users/demo/Projects/\(project)/Sources/App/MainView.swift"
            ]

            return SessionSummary(
                id: "\(source.rawValue):\(sessionId)",
                sessionId: sessionId,
                source: source,
                title: title,
                firstPromptPreview: title,
                projectPath: "/Users/demo/Projects/\(project)",
                projectName: project,
                gitBranch: branch,
                filePath: "demo://\(sessionId).jsonl",
                fileSize: Int64(24_000 + idx * 18_500),
                fileModifiedAt: updatedAt,
                startedAt: startedAt,
                updatedAt: updatedAt,
                models: [model],
                primaryModel: model,
                messageCount: turns * 2,
                turnCount: turns,
                toolCallCount: demoToolStats.reduce(0) { $0 + $1.callCount },
                isSubagent: false,
                toolStats: demoToolStats,
                invokedSkills: demoInvokedSkills,
                touchedFiles: demoTouchedFiles,
                totalUsage: total,
                usageEvents: events
            )
        } + [
            SessionSummary(
                id: "antigravity:demo-antigravity-sub-1",
                sessionId: "demo-antigravity-sub-1",
                source: .antigravity,
                title: "[子代理] 调研 SwiftUI Liquid Glass 架构与性能边界",
                firstPromptPreview: "调研 macOS 26 Liquid Glass 在 ScrollView 内的渲染开销",
                projectPath: "/Users/demo/Projects/Toki",
                projectName: "Toki",
                gitBranch: "main",
                filePath: "demo://demo-antigravity-sub-1.jsonl",
                fileSize: 16_400,
                fileModifiedAt: referenceDate.addingTimeInterval(-3200),
                startedAt: referenceDate.addingTimeInterval(-3500),
                updatedAt: referenceDate.addingTimeInterval(-3200),
                models: ["gemini-3-flash"],
                primaryModel: "gemini-3-flash",
                messageCount: 6,
                turnCount: 3,
                toolCallCount: 5,
                isSubagent: true,
                parentSessionId: "demo-antigravity-2",
                toolStats: [
                    SessionToolStat(name: "read_file", callCount: 4, errorCount: 0),
                    SessionToolStat(name: "search_web", callCount: 1, errorCount: 0)
                ],
                invokedSkills: ["swiftui-liquid-glass"],
                touchedFiles: [],
                totalUsage: TokenUsage(inputTokens: 9_400, cacheReadTokens: 42_000, cacheWriteTokens: 0, outputTokens: 2_800),
                usageEvents: [
                    UsageEvent(
                        id: "demo-ag-sub-1-t0",
                        timestamp: referenceDate.addingTimeInterval(-3300),
                        source: .antigravity,
                        sessionId: "demo-antigravity-sub-1",
                        model: "gemini-3-flash",
                        projectName: "Toki",
                        usage: TokenUsage(inputTokens: 9_400, cacheReadTokens: 42_000, cacheWriteTokens: 0, outputTokens: 2_800),
                        durationSeconds: 18.4,
                        ttftSeconds: 1.4
                    )
                ]
            )
        ]
    }

    public static func generateTranscript(for session: SessionSummary) -> SessionTranscript {
        let messages: [TranscriptMessage] = [
            TranscriptMessage(
                id: "\(session.id)-m0",
                role: .user,
                timestamp: session.startedAt,
                text: "\(session.title)\n\n请先检查相关实现文件，定位关键路径后给出最小改动的落地方案并运行测试验证。"
            ),
            TranscriptMessage(
                id: "\(session.id)-m1",
                role: .assistant,
                timestamp: session.startedAt.addingTimeInterval(14),
                model: session.primaryModel,
                text: "好的，我先扫描项目目录结构并定位核心模块，再检查边界情况。",
                thinking: "先确认受影响的文件范围与现有测试覆盖情况，优先复用已有的抽象层，避免引入多余依赖。",
                toolCalls: [
                    ToolCallItem(
                        id: "\(session.id)-tc1",
                        name: session.source == .codex ? "shell_command" : "read_file",
                        argumentsPreview: "{\"path\": \"\(session.projectPath ?? "/workspace")/Sources\"}",
                        rawArguments: "{\n  \"path\": \"\(session.projectPath ?? "/workspace")/Sources\",\n  \"mode\": \"read_only\"\n}"
                    ),
                    ToolCallItem(
                        id: "\(session.id)-tc2",
                        name: session.source == .claudeCode ? "Edit" : "edit_file",
                        argumentsPreview: "{\"Path\": \"\(session.projectPath ?? "/workspace")/Sources/Core/Engine.swift\"}",
                        rawArguments: """
                        {
                          "Path": "\(session.projectPath ?? "/workspace")/Sources/Core/Engine.swift",
                          "Target": "func scanAllFiles() -> [SessionSummary] {\\n    return files.compactMap { parse($0) }\\n}",
                          "Replacement": "func scanAllFiles() -> [SessionSummary] {\\n    // Incremental cache check by fileSize + mtime before re-parsing JSONL\\n    return files.compactMap { cachedIfUnchanged($0) ?? parse($0) }\\n}"
                        }
                        """
                    )
                ],
                usage: session.usageEvents.first?.usage,
                durationSeconds: session.usageEvents.first?.durationSeconds
            ),
            TranscriptMessage(
                id: "\(session.id)-m2",
                role: .tool,
                timestamp: session.startedAt.addingTimeInterval(17),
                toolResult: ToolResultItem(
                    callId: "\(session.id)-tc1",
                    toolName: session.source == .codex ? "shell_command" : "read_file",
                    output: "Found 8 source files (0 warnings). Ready for incremental diff inspection.",
                    isError: false
                )
            ),
            TranscriptMessage(
                id: "\(session.id)-m3",
                role: .assistant,
                timestamp: session.updatedAt,
                model: session.primaryModel,
                text: """
                已完成核心修改并通过测试验证：

                1. **增量解析优化**：仅对 `mtime` 或 `fileSize` 变化的文件重新解析，冷启动直接复用本地缓存。
                2. **Token 统计口径统一**：区分 `Fresh Input`、`Cache Read`、`Cache Write` 与 `Output`，避免流式重复累加。
                3. **验证结果**：单元测试全部通过，内存占用稳定在较低水平。
                """,
                usage: session.usageEvents.last?.usage
            )
        ]
        return SessionTranscript(sessionId: session.sessionId, source: session.source, messages: messages)
    }

    public static func generateGitHubDemo(referenceDate: Date = Date()) -> (github: GitHubActivitySnapshot, localGit: LocalGitSummary) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: referenceDate)

        var ghDays: [String: GitHubContributionDay] = [:]
        var localDays: [String: LocalGitDayStats] = [:]
        var totalContrib = 0

        for dayOffset in 0..<365 {
            guard let date = cal.date(byAdding: .day, value: -dayOffset, to: today) else { continue }
            let key = GitHubActivitySnapshot.dateKey(for: date, calendar: cal)
            let seed = (dayOffset * 37 + 13) % 19
            let count: Int
            let level: Int
            if dayOffset <= 5 {
                count = [6, 11, 8, 4, 14, 7][dayOffset]
                level = count >= 12 ? 4 : (count >= 8 ? 3 : 2)
            } else if seed < 5 {
                count = 0
                level = 0
            } else if seed < 10 {
                count = seed - 3
                level = 1
            } else if seed < 14 {
                count = seed - 4
                level = 2
            } else if seed < 17 {
                count = seed - 3
                level = 3
            } else {
                count = seed - 1
                level = 4
            }
            totalContrib += count
            ghDays[key] = GitHubContributionDay(dateKey: key, count: count, level: level)
            if dayOffset < 60 && count > 0 {
                let commits = max(1, count / 2)
                localDays[key] = LocalGitDayStats(
                    dateKey: key,
                    commits: commits,
                    additions: commits * 145,
                    deletions: commits * 42
                )
            }
        }

        let streaks = GitHubActivitySnapshot.computeStreaks(daysByDateKey: ghDays, referenceDate: referenceDate, calendar: cal)

        let repos: [GitHubRepoItem] = [
            GitHubRepoItem(
                nameWithOwner: "demo/Toki",
                description: "轻量原生 macOS AI Token 统计与会话回放工具（Liquid Glass）",
                url: "https://github.com/demo/Toki",
                isPrivate: false,
                primaryLanguage: "Swift",
                primaryLanguageColorHex: "#F05138",
                stargazerCount: 342,
                forkCount: 28,
                openIssueCount: 4,
                openPRCount: 2,
                pushedAt: referenceDate.addingTimeInterval(-1400)
            ),
            GitHubRepoItem(
                nameWithOwner: "open-agents/agent-gateway",
                description: "TypeScript edge router with streaming telemetry and token budgets",
                url: "https://github.com/open-agents/agent-gateway",
                isPrivate: true,
                primaryLanguage: "TypeScript",
                primaryLanguageColorHex: "#3178C6",
                stargazerCount: 89,
                forkCount: 7,
                openIssueCount: 3,
                openPRCount: 1,
                pushedAt: referenceDate.addingTimeInterval(-18_000)
            ),
            GitHubRepoItem(
                nameWithOwner: "demo/prompt-bench",
                description: "Automated evaluation suite for coding agents and context caching",
                url: "https://github.com/demo/prompt-bench",
                isPrivate: false,
                primaryLanguage: "Python",
                primaryLanguageColorHex: "#3572A5",
                stargazerCount: 156,
                forkCount: 19,
                openIssueCount: 6,
                openPRCount: 1,
                pushedAt: referenceDate.addingTimeInterval(-86_400)
            ),
            GitHubRepoItem(
                nameWithOwner: "demo/jsonl-fast",
                description: "Zero-copy streaming JSONL parser in Rust & Swift",
                url: "https://github.com/demo/jsonl-fast",
                isPrivate: false,
                primaryLanguage: "Rust",
                primaryLanguageColorHex: "#DEA584",
                stargazerCount: 214,
                forkCount: 15,
                openIssueCount: 2,
                openPRCount: 0,
                pushedAt: referenceDate.addingTimeInterval(-210_000)
            )
        ]

        let commits: [GitHubCommitItem] = [
            GitHubCommitItem(sha: "a91f4c2b8d", message: "feat(github): add 30-day AI vs GitHub dual chart & language bar", repoNameWithOwner: "demo/Toki", url: "https://github.com/demo/Toki", committedAt: referenceDate.addingTimeInterval(-1400), additions: 412, deletions: 68),
            GitHubCommitItem(sha: "7d3e9b10f4", message: "fix(menubar): lock popover height and sync NSApp.appearance", repoNameWithOwner: "demo/Toki", url: "https://github.com/demo/Toki", committedAt: referenceDate.addingTimeInterval(-7200), additions: 96, deletions: 41),
            GitHubCommitItem(sha: "5c2a80e911", message: "perf(parser): avoid 64KB pipe deadlock in concurrent git numstat scan", repoNameWithOwner: "open-agents/agent-gateway", url: "https://github.com/open-agents/agent-gateway", committedAt: referenceDate.addingTimeInterval(-19_000), additions: 138, deletions: 27),
            GitHubCommitItem(sha: "2b841cf76a", message: "test: add cache-savings and hourly bucketing regression tests", repoNameWithOwner: "demo/prompt-bench", url: "https://github.com/demo/prompt-bench", committedAt: referenceDate.addingTimeInterval(-86_400), additions: 224, deletions: 15)
        ]

        let openPRs: [GitHubPRItem] = [
            GitHubPRItem(
                number: 48,
                title: "feat: add macOS Liquid Glass GitHub dashboard & budget alerts",
                repoNameWithOwner: "demo/Toki",
                url: "https://github.com/demo/Toki",
                authorLogin: "demo-dev",
                isDraft: false,
                updatedAt: referenceDate.addingTimeInterval(-2400),
                reviewDecision: "APPROVED",
                ciState: .success,
                additions: 842,
                deletions: 95,
                category: .authored
            ),
            GitHubPRItem(
                number: 112,
                title: "perf: stream cache hits in incremental JSONL indexer",
                repoNameWithOwner: "open-agents/agent-gateway",
                url: "https://github.com/open-agents/agent-gateway",
                authorLogin: "demo-dev",
                isDraft: true,
                updatedAt: referenceDate.addingTimeInterval(-15_000),
                reviewDecision: "REVIEW_REQUIRED",
                ciState: .pending,
                additions: 215,
                deletions: 64,
                category: .authored
            )
        ]

        let reviewPRs: [GitHubPRItem] = [
            GitHubPRItem(
                number: 95,
                title: "fix: normalize cached_input_tokens delta on Codex rollouts",
                repoNameWithOwner: "demo/prompt-bench",
                url: "https://github.com/demo/prompt-bench",
                authorLogin: "linus-ai",
                isDraft: false,
                updatedAt: referenceDate.addingTimeInterval(-5400),
                reviewDecision: "REVIEW_REQUIRED",
                ciState: .failure,
                additions: 63,
                deletions: 19,
                category: .reviewRequested
            )
        ]

        let ghSnapshot = GitHubActivitySnapshot(
            username: "demo-dev",
            displayName: "Toki Demo",
            avatarURL: nil,
            bio: "Building native macOS AI developer tools with SwiftUI & Liquid Glass",
            followersCount: 418,
            includesPrivate: true,
            totalContributions: totalContrib,
            totalCommitContributions: Int(Double(totalContrib) * 0.82),
            totalPRContributions: 46,
            totalReviewContributions: 31,
            totalIssueContributions: 19,
            currentStreakDays: streaks.current,
            longestStreakDays: streaks.longest,
            daysByDateKey: ghDays,
            organizations: [
                GitHubOrganizationItem(login: "open-agents", name: "Open Agents", url: "https://github.com/open-agents")
            ],
            recentRepos: repos,
            recentCommits: commits,
            openPRs: openPRs,
            reviewRequestedPRs: reviewPRs,
            fetchedAt: referenceDate
        )

        let localProj = LocalGitProjectStats(
            projectName: "Toki",
            repoRoot: "/Users/demo/Projects/Toki",
            currentBranch: "main",
            dirtyFileCount: 2,
            remoteGitHubURL: "https://github.com/demo/Toki",
            remoteRepoSlug: "demo/Toki",
            daysByDateKey: localDays,
            recentCommits: commits
        )
        let localSummary = LocalGitSummary(
            projectsByName: ["Toki": localProj],
            daysByDateKey: localDays,
            recentCommits: commits,
            scannedRepoCount: 3,
            scannedAt: referenceDate
        )

        return (ghSnapshot, localSummary)
    }

    public static func generateExtensionsDemo(referenceDate: Date = Date()) -> ExtensionsInventory {
        let pptSkill = InstalledSkill(
            name: "ppt-master",
            folderName: "ppt-master",
            description: "AI-driven presentation workflow for generating editable PPTX decks, templates, charts, animations, and narration.",
            provider: .antigravity,
            scope: .plugin,
            pluginName: "PPT Master",
            directoryPath: "/Users/demo/.gemini/config/plugins/ppt-master/skills/ppt-master",
            skillFilePath: "/Users/demo/.gemini/config/plugins/ppt-master/skills/ppt-master/SKILL.md",
            totalSizeBytes: 38_400,
            fileCount: 6,
            companionFiles: [
                SkillFileEntry(relativePath: "workflows/routing.md", path: "/Users/demo/.gemini/config/plugins/ppt-master/skills/ppt-master/workflows/routing.md", fileSize: 9_120),
                SkillFileEntry(relativePath: "scripts/svg_to_pptx.py", path: "/Users/demo/.gemini/config/plugins/ppt-master/skills/ppt-master/scripts/svg_to_pptx.py", fileSize: 14_200)
            ],
            modifiedAt: referenceDate.addingTimeInterval(-3600 * 5),
            bodyMarkdown: "# PPT Master Skill\n\nGenerate natively editable PPTX slides from documents, images, or topics.\n\n- Native shapes, charts & tables\n- Reusable brand & layout workspaces",
            rawMarkdown: "---\nname: ppt-master\ndescription: AI-driven presentation workflow.\n---\n\n# PPT Master Skill"
        )

        let cfSkill = InstalledSkill(
            name: "workers-best-practices",
            folderName: "workers-best-practices",
            description: "Cloudflare Workers production best practices for routing, caching, bindings, and observability.",
            provider: .antigravity,
            scope: .plugin,
            pluginName: "Cloudflare",
            directoryPath: "/Users/demo/.gemini/config/plugins/cloudflare/skills/workers-best-practices",
            skillFilePath: "/Users/demo/.gemini/config/plugins/cloudflare/skills/workers-best-practices/SKILL.md",
            totalSizeBytes: 22_400,
            fileCount: 2,
            modifiedAt: referenceDate.addingTimeInterval(-86_400 * 2),
            bodyMarkdown: "# Cloudflare Workers Best Practices\n\n> Always validate bindings and keep cold starts lean.\n\n| Area | Recommendation |\n| --- | --- |\n| Bindings | Use typed `Env` interfaces |\n| Caching | Leverage Cache API & R2 |",
            rawMarkdown: "---\nname: workers-best-practices\ndescription: Cloudflare Workers production best practices.\n---\n\n# Cloudflare Workers Best Practices"
        )

        let cfMCP = InstalledMCPServer(
            name: "cloudflare",
            provider: .antigravity,
            scope: .plugin,
            pluginName: "Cloudflare",
            transport: .http,
            endpoint: "https://mcp.cloudflare.com/mcp",
            configFilePath: "/Users/demo/.gemini/config/plugins/cloudflare/mcp_config.json",
            isEnabled: true,
            isStandaloneRemovable: false
        )

        let standaloneMCP = InstalledMCPServer(
            name: "sqlite-local",
            provider: .claudeCode,
            scope: .userGlobal,
            transport: .stdio,
            endpoint: "npx -y @modelcontextprotocol/server-sqlite ~/data.db",
            command: "npx",
            args: ["-y", "@modelcontextprotocol/server-sqlite", "~/data.db"],
            envKeys: ["SQLITE_READONLY"],
            configFilePath: "/Users/demo/.claude.json",
            isEnabled: true,
            isStandaloneRemovable: true
        )

        let plugins: [InstalledPlugin] = [
            InstalledPlugin(
                identifier: "ppt-master",
                displayName: "PPT Master",
                version: "6.11.0",
                description: "AI-driven presentation workflow for generating natively editable PPTX decks from documents, templates, or topics.",
                author: "Hugo He",
                homepageURL: "https://github.com/hugohe3/ppt-master",
                repositoryURL: "https://github.com/hugohe3/ppt-master",
                provider: .antigravity,
                directoryPath: "/Users/demo/.gemini/config/plugins/ppt-master",
                manifestPath: "/Users/demo/.gemini/config/plugins/ppt-master/plugin.json",
                isEnabled: true,
                skills: [pptSkill],
                ruleFiles: [SkillFileEntry(relativePath: "rules/AGENTS.md", path: "/Users/demo/.gemini/config/plugins/ppt-master/rules/AGENTS.md", fileSize: 512)],
                totalSizeBytes: 98_200,
                modifiedAt: referenceDate.addingTimeInterval(-3600 * 5)
            ),
            InstalledPlugin(
                identifier: "cloudflare",
                displayName: "Cloudflare",
                version: "1.0.4",
                description: "Build, deploy and manage apps on Cloudflare Workers, storage and AI, with platform skills and the Cloudflare API through one MCP server.",
                author: "Cloudflare",
                homepageURL: "https://developers.cloudflare.com/",
                repositoryURL: "https://github.com/cloudflare/skills",
                provider: .antigravity,
                directoryPath: "/Users/demo/.gemini/config/plugins/cloudflare",
                manifestPath: "/Users/demo/.gemini/config/plugins/cloudflare/plugin.json",
                isEnabled: true,
                skills: [cfSkill],
                mcpServers: [cfMCP],
                ruleFiles: [SkillFileEntry(relativePath: "rules/workers.md", path: "/Users/demo/.gemini/config/plugins/cloudflare/rules/workers.md", fileSize: 1200)],
                totalSizeBytes: 245_000,
                modifiedAt: referenceDate.addingTimeInterval(-86_400 * 2)
            ),
            InstalledPlugin(
                identifier: "obsidian-prism",
                displayName: "Obsidian Prism",
                version: "1.0.9",
                description: "Optical UI & Motion Suite for Antigravity — unified 4-tier spring choreography and crystal themes.",
                provider: .antigravity,
                directoryPath: "/Users/demo/.gemini/config/plugins/obsidian-prism",
                manifestPath: "/Users/demo/.gemini/config/plugins/obsidian-prism/plugin.json",
                isEnabled: true,
                hasSidecars: true,
                totalSizeBytes: 1_840_000,
                modifiedAt: referenceDate.addingTimeInterval(-86_400 * 1)
            )
        ]

        let standaloneSkills: [InstalledSkill] = [
            InstalledSkill(
                name: "swiftui-liquid-glass",
                folderName: "swiftui-liquid-glass",
                description: "Design and audit native macOS 26/27 Liquid Glass SwiftUI interfaces, avoiding NSOutlineView/AttributeGraph crashes.",
                provider: .universal,
                scope: .userGlobal,
                directoryPath: "/Users/demo/.agents/skills/swiftui-liquid-glass",
                skillFilePath: "/Users/demo/.agents/skills/swiftui-liquid-glass/SKILL.md",
                totalSizeBytes: 14_820,
                fileCount: 3,
                companionFiles: [
                    SkillFileEntry(relativePath: "references/glass-checklist.md", path: "/Users/demo/.agents/skills/swiftui-liquid-glass/references/glass-checklist.md", fileSize: 6_210),
                    SkillFileEntry(relativePath: "scripts/verify-views.sh", path: "/Users/demo/.agents/skills/swiftui-liquid-glass/scripts/verify-views.sh", fileSize: 1_940)
                ],
                modifiedAt: referenceDate.addingTimeInterval(-3600),
                bodyMarkdown: "# SwiftUI Liquid Glass Guide\n\nUse native `glassEffect` + `GlassEffectContainer` for floating chrome and `LazyVStack` for dynamic trees.\n\n```swift\nGlassEffectContainer(spacing: 8) {\n    content()\n}\n```",
                rawMarkdown: "---\nname: swiftui-liquid-glass\ndescription: Design and audit native macOS 26/27 Liquid Glass SwiftUI interfaces.\n---\n\n# SwiftUI Liquid Glass Guide"
            ),
            InstalledSkill(
                name: "commit-review",
                folderName: "commit-review",
                description: "Structured diff review workflow checking regressions, edge cases, and test coverage before opening PRs.",
                provider: .claudeCode,
                scope: .userGlobal,
                directoryPath: "/Users/demo/.claude/skills/commit-review",
                skillFilePath: "/Users/demo/.claude/skills/commit-review/SKILL.md",
                isSymlink: true,
                symlinkTargetPath: "/Users/demo/.agents/skills/commit-review",
                totalSizeBytes: 8_420,
                fileCount: 1,
                modifiedAt: referenceDate.addingTimeInterval(-86_400 * 6),
                bodyMarkdown: "# Commit Review\n\n1. Inspect `git diff --stat`\n2. Verify unit tests pass with zero warnings",
                rawMarkdown: "---\nname: commit-review\ndescription: Structured diff review workflow.\n---\n\n# Commit Review"
            )
        ]

        let builtInSkills: [InstalledSkill] = [
            InstalledSkill(
                name: "agy-customizations",
                folderName: "agy-customizations",
                description: "Built-in guide for Antigravity skills, rules, plugins, hooks, and MCP servers.",
                provider: .antigravity,
                scope: .builtIn,
                directoryPath: "/Users/demo/.gemini/antigravity/builtin/skills/agy-customizations",
                skillFilePath: "/Users/demo/.gemini/antigravity/builtin/skills/agy-customizations/SKILL.md",
                totalSizeBytes: 18_900,
                fileCount: 5,
                modifiedAt: referenceDate.addingTimeInterval(-86_400 * 14),
                bodyMarkdown: "# Antigravity Customization System\n\nSystem built-in reference skill (read-only).",
                rawMarkdown: "---\nname: agy-customizations\ndescription: Built-in guide.\n---\n\n# Antigravity Customization System"
            )
        ]

        return ExtensionsInventory(
            plugins: plugins,
            standaloneSkills: standaloneSkills,
            builtInSkills: builtInSkills,
            mcpServers: [standaloneMCP, cfMCP],
            scannedAt: referenceDate
        )
    }

    public static func generateAccountQuotasDemo(referenceDate: Date = Date()) -> [AgentSource: AccountQuotaSnapshot] {
        let claude = AccountQuotaSnapshot(
            source: .claudeCode,
            accountLabel: "dev@toki.app",
            planTier: "Max 5x",
            dataSource: .officialCLI,
            sourceComponentLabel: "claude /usage",
            detectedCLIPath: "/Users/demo/.local/bin/claude",
            windows: [
                QuotaWindow(
                    id: "claude-5h",
                    label: "5 小时窗口",
                    usedPercent: 38,
                    windowMinutes: 300,
                    resetsAt: referenceDate.addingTimeInterval(2 * 3600 + 42 * 60)
                ),
                QuotaWindow(
                    id: "claude-7d",
                    label: "7 天窗口",
                    usedPercent: 24,
                    windowMinutes: 10080,
                    resetsAt: referenceDate.addingTimeInterval(4 * 86400 + 6 * 3600)
                ),
                QuotaWindow(
                    id: "claude-7d-sonnet",
                    label: "Sonnet 7天池",
                    usedPercent: 12,
                    windowMinutes: 10080,
                    resetsAt: referenceDate.addingTimeInterval(4 * 86400 + 6 * 3600),
                    isModelPool: true
                )
            ],
            credits: QuotaCreditInfo(
                hasCredits: true,
                unlimited: false,
                balanceText: "$4.20 / $50",
                monthlyLimitUSD: 50,
                usedUSD: 4.2
            ),
            rolling5hTokens: 1_248_000,
            rolling5hCostUSD: 4.85,
            rolling7dTokens: 9_640_000,
            rolling7dCostUSD: 34.20,
            lastUpdatedAt: referenceDate.addingTimeInterval(-90),
            statusMessage: nil,
            supportsStatusLineBridge: true,
            statusLineBridgeInstalled: true,
            historySamples: [
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-2.5 * 3600), windowId: "claude-5h", usedPercent: 6, resetsAt: referenceDate.addingTimeInterval(2 * 3600 + 14 * 60)),
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-1.5 * 3600), windowId: "claude-5h", usedPercent: 20, resetsAt: referenceDate.addingTimeInterval(2 * 3600 + 14 * 60)),
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-0.6 * 3600), windowId: "claude-5h", usedPercent: 31, resetsAt: referenceDate.addingTimeInterval(2 * 3600 + 14 * 60))
            ],
            matchedWindowTokens: [
                "claude-5h": 1_248_000,
                "claude-7d": 9_640_000
            ],
            matchedWindowUsages: [
                "claude-5h": QuotaCycleUsage(
                    windowId: "claude-5h",
                    cycleStart: referenceDate.addingTimeInterval(-2 * 3600 - 18 * 60),
                    cycleEnd: referenceDate.addingTimeInterval(2 * 3600 + 42 * 60),
                    totalTokens: 1_248_000,
                    inputTokens: 142_000,
                    outputTokens: 38_000,
                    cacheReadTokens: 1_012_000,
                    cacheWriteTokens: 56_000,
                    costUSD: 4.85,
                    turnCount: 38,
                    topModels: [
                        QuotaCycleModelBreakdown(model: "claude-sonnet-4-6", tokens: 890_000, costUSD: 2.95, turnCount: 28),
                        QuotaCycleModelBreakdown(model: "claude-opus-4-6", tokens: 358_000, costUSD: 1.90, turnCount: 10)
                    ]
                ),
                "claude-7d": QuotaCycleUsage(
                    windowId: "claude-7d",
                    cycleStart: referenceDate.addingTimeInterval(-2 * 86400 - 18 * 3600),
                    cycleEnd: referenceDate.addingTimeInterval(4 * 86400 + 6 * 3600),
                    totalTokens: 9_640_000,
                    inputTokens: 1_080_000,
                    outputTokens: 312_000,
                    cacheReadTokens: 7_840_000,
                    cacheWriteTokens: 408_000,
                    costUSD: 34.20,
                    turnCount: 286,
                    topModels: [
                        QuotaCycleModelBreakdown(model: "claude-opus-4-6", tokens: 3_420_000, costUSD: 19.60, turnCount: 94),
                        QuotaCycleModelBreakdown(model: "claude-sonnet-4-6", tokens: 6_220_000, costUSD: 14.60, turnCount: 192)
                    ]
                )
            ],
            archivedCycles: [
                "claude-7d": [
                    QuotaCycleRecord(
                        source: .claudeCode,
                        windowId: "claude-7d",
                        windowLabel: "7 天窗口",
                        windowMinutes: 10080,
                        cycleStart: referenceDate.addingTimeInterval(-9 * 86400 - 18 * 3600),
                        resetsAt: referenceDate.addingTimeInterval(-2 * 86400 - 18 * 3600),
                        peakUsedPercent: 86,
                        lastUsedPercent: 86,
                        lastObservedAt: referenceDate.addingTimeInterval(-2 * 86400 - 20 * 3600),
                        totalTokens: 33_800_000,
                        costUSD: 122.40,
                        turnCount: 940,
                        inferredTotalCostUSD: 142.33,
                        inferredTotalTokens: 39_302_326
                    ),
                    QuotaCycleRecord(
                        source: .claudeCode,
                        windowId: "claude-7d",
                        windowLabel: "7 天窗口",
                        windowMinutes: 10080,
                        cycleStart: referenceDate.addingTimeInterval(-16 * 86400 - 18 * 3600),
                        resetsAt: referenceDate.addingTimeInterval(-9 * 86400 - 18 * 3600),
                        peakUsedPercent: 94,
                        lastUsedPercent: 94,
                        lastObservedAt: referenceDate.addingTimeInterval(-9 * 86400 - 19 * 3600),
                        totalTokens: 36_400_000,
                        costUSD: 131.80,
                        turnCount: 1012,
                        inferredTotalCostUSD: 140.21,
                        inferredTotalTokens: 38_723_404
                    )
                ]
            ]
        )

        let codex = AccountQuotaSnapshot(
            source: .codex,
            accountLabel: "dev@toki.app",
            planTier: "Pro",
            dataSource: .officialCLI,
            sourceComponentLabel: "codex app-server",
            detectedCLIPath: "/opt/homebrew/bin/codex",
            windows: [
                QuotaWindow(
                    id: "codex-primary",
                    label: "5 小时窗口",
                    usedPercent: 64,
                    windowMinutes: 300,
                    resetsAt: referenceDate.addingTimeInterval(1 * 3600 + 35 * 60)
                ),
                QuotaWindow(
                    id: "codex-secondary",
                    label: "7 天窗口",
                    usedPercent: 29,
                    windowMinutes: 10080,
                    resetsAt: referenceDate.addingTimeInterval(5 * 86400 + 2 * 3600)
                )
            ],
            credits: QuotaCreditInfo(
                hasCredits: true,
                unlimited: false,
                balanceText: "1,796.50 Credits",
                resetCreditsAvailable: 1,
                resetCredits: [
                    QuotaResetCreditItem(
                        id: "demo-reset-card-1",
                        title: "Full reset (Monthly)",
                        description: "官方赠送的月度限额全额重置卡，可在额度吃紧时手动使用并立即恢复满额。",
                        status: "available",
                        resetType: "codexRateLimits",
                        grantedAt: referenceDate.addingTimeInterval(-28 * 86400),
                        expiresAt: referenceDate.addingTimeInterval(31 * 3600)
                    )
                ]
            ),
            rolling5hTokens: 865_000,
            rolling5hCostUSD: 2.90,
            rolling7dTokens: 5_420_000,
            rolling7dCostUSD: 16.40,
            lastUpdatedAt: referenceDate.addingTimeInterval(-45),
            statusMessage: nil,
            supportsStatusLineBridge: false,
            statusLineBridgeInstalled: false,
            historySamples: [
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-2.8 * 3600), windowId: "codex-primary", usedPercent: 12, resetsAt: referenceDate.addingTimeInterval(1 * 3600 + 35 * 60)),
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-1.7 * 3600), windowId: "codex-primary", usedPercent: 34, resetsAt: referenceDate.addingTimeInterval(1 * 3600 + 35 * 60)),
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-0.7 * 3600), windowId: "codex-primary", usedPercent: 52, resetsAt: referenceDate.addingTimeInterval(1 * 3600 + 35 * 60))
            ],
            matchedWindowTokens: [
                "codex-primary": 865_000,
                "codex-secondary": 5_420_000
            ],
            matchedWindowUsages: [
                "codex-primary": QuotaCycleUsage(
                    windowId: "codex-primary",
                    cycleStart: referenceDate.addingTimeInterval(-3 * 3600 - 25 * 60),
                    cycleEnd: referenceDate.addingTimeInterval(1 * 3600 + 35 * 60),
                    totalTokens: 865_000,
                    inputTokens: 98_000,
                    outputTokens: 41_000,
                    cacheReadTokens: 726_000,
                    costUSD: 2.90,
                    turnCount: 44,
                    topModels: [
                        QuotaCycleModelBreakdown(model: "gpt-5.4", tokens: 865_000, costUSD: 2.90, turnCount: 44)
                    ]
                ),
                "codex-secondary": QuotaCycleUsage(
                    windowId: "codex-secondary",
                    cycleStart: referenceDate.addingTimeInterval(-1 * 86400 - 22 * 3600),
                    cycleEnd: referenceDate.addingTimeInterval(5 * 86400 + 2 * 3600),
                    totalTokens: 5_420_000,
                    inputTokens: 612_000,
                    outputTokens: 215_000,
                    cacheReadTokens: 4_593_000,
                    costUSD: 16.40,
                    turnCount: 248,
                    topModels: [
                        QuotaCycleModelBreakdown(model: "gpt-5.4", tokens: 5_420_000, costUSD: 16.40, turnCount: 248)
                    ]
                )
            ],
            archivedCycles: [
                "codex-secondary": [
                    QuotaCycleRecord(
                        source: .codex,
                        windowId: "codex-secondary",
                        windowLabel: "7 天窗口",
                        windowMinutes: 10080,
                        cycleStart: referenceDate.addingTimeInterval(-8 * 86400 - 22 * 3600),
                        resetsAt: referenceDate.addingTimeInterval(-1 * 86400 - 22 * 3600),
                        peakUsedPercent: 78,
                        lastUsedPercent: 78,
                        lastObservedAt: referenceDate.addingTimeInterval(-1 * 86400 - 23 * 3600),
                        totalTokens: 14_900_000,
                        costUSD: 44.80,
                        turnCount: 682,
                        inferredTotalCostUSD: 57.44,
                        inferredTotalTokens: 19_102_564
                    )
                ]
            ]
        )

        let antigravity = AccountQuotaSnapshot(
            source: .antigravity,
            accountLabel: "dev@gmail.com",
            planTier: "AI Pro",
            dataSource: .officialCLI,
            sourceComponentLabel: "agy CLI",
            detectedCLIPath: "/Users/demo/.local/bin/agy",
            windows: [
                QuotaWindow(
                    id: "gemini-5h",
                    label: "Gemini · 5 小时",
                    usedPercent: 24,
                    windowMinutes: 300,
                    resetsAt: referenceDate.addingTimeInterval(3 * 3600 + 18 * 60),
                    isModelPool: true
                ),
                QuotaWindow(
                    id: "gemini-weekly",
                    label: "Gemini · 7 天",
                    usedPercent: 14,
                    windowMinutes: 10080,
                    resetsAt: referenceDate.addingTimeInterval(5 * 86400 + 4 * 3600),
                    isModelPool: true
                ),
                QuotaWindow(
                    id: "claude-5h",
                    label: "Claude / GPT · 5 小时",
                    usedPercent: 82,
                    windowMinutes: 300,
                    resetsAt: referenceDate.addingTimeInterval(52 * 60),
                    isModelPool: true
                ),
                QuotaWindow(
                    id: "claude-weekly",
                    label: "Claude / GPT · 7 天",
                    usedPercent: 41,
                    windowMinutes: 10080,
                    resetsAt: referenceDate.addingTimeInterval(5 * 86400 + 4 * 3600),
                    isModelPool: true
                )
            ],
            credits: nil,
            rolling5hTokens: 2_310_000,
            rolling5hCostUSD: 6.15,
            rolling7dTokens: 14_820_000,
            rolling7dCostUSD: 38.90,
            lastUpdatedAt: referenceDate.addingTimeInterval(-30),
            statusMessage: nil,
            supportsStatusLineBridge: true,
            statusLineBridgeInstalled: true,
            historySamples: [
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-3.5 * 3600), windowId: "claude-5h", usedPercent: 14, resetsAt: referenceDate.addingTimeInterval(52 * 60)),
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-2.2 * 3600), windowId: "claude-5h", usedPercent: 41, resetsAt: referenceDate.addingTimeInterval(52 * 60)),
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-1.1 * 3600), windowId: "claude-5h", usedPercent: 64, resetsAt: referenceDate.addingTimeInterval(52 * 60)),
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-1.4 * 3600), windowId: "gemini-5h", usedPercent: 8, resetsAt: referenceDate.addingTimeInterval(3 * 3600 + 18 * 60)),
                QuotaHistorySample(timestamp: referenceDate.addingTimeInterval(-0.6 * 3600), windowId: "gemini-5h", usedPercent: 17, resetsAt: referenceDate.addingTimeInterval(3 * 3600 + 18 * 60))
            ],
            matchedWindowTokens: [
                "gemini-5h": 1_520_000,
                "gemini-weekly": 9_400_000,
                "claude-5h": 790_000,
                "claude-weekly": 5_420_000
            ],
            matchedWindowUsages: [
                "gemini-5h": QuotaCycleUsage(
                    windowId: "gemini-5h",
                    cycleStart: referenceDate.addingTimeInterval(-1 * 3600 - 42 * 60),
                    cycleEnd: referenceDate.addingTimeInterval(3 * 3600 + 18 * 60),
                    totalTokens: 1_520_000,
                    inputTokens: 185_000,
                    outputTokens: 64_000,
                    cacheReadTokens: 1_271_000,
                    costUSD: 2.85,
                    turnCount: 52,
                    topModels: [
                        QuotaCycleModelBreakdown(model: "gemini-2.5-pro", tokens: 1_520_000, costUSD: 2.85, turnCount: 52)
                    ]
                ),
                "gemini-weekly": QuotaCycleUsage(
                    windowId: "gemini-weekly",
                    cycleStart: referenceDate.addingTimeInterval(-1 * 86400 - 20 * 3600),
                    cycleEnd: referenceDate.addingTimeInterval(5 * 86400 + 4 * 3600),
                    totalTokens: 9_400_000,
                    inputTokens: 1_120_000,
                    outputTokens: 380_000,
                    cacheReadTokens: 7_900_000,
                    costUSD: 14.90,
                    turnCount: 310,
                    topModels: [
                        QuotaCycleModelBreakdown(model: "gemini-2.5-pro", tokens: 9_400_000, costUSD: 14.90, turnCount: 310)
                    ]
                ),
                "claude-5h": QuotaCycleUsage(
                    windowId: "claude-5h",
                    cycleStart: referenceDate.addingTimeInterval(-4 * 3600 - 8 * 60),
                    cycleEnd: referenceDate.addingTimeInterval(52 * 60),
                    totalTokens: 790_000,
                    inputTokens: 105_000,
                    outputTokens: 48_000,
                    cacheReadTokens: 637_000,
                    costUSD: 3.30,
                    turnCount: 29,
                    topModels: [
                        QuotaCycleModelBreakdown(model: "claude-opus-4-6", tokens: 790_000, costUSD: 3.30, turnCount: 29)
                    ]
                ),
                "claude-weekly": QuotaCycleUsage(
                    windowId: "claude-weekly",
                    cycleStart: referenceDate.addingTimeInterval(-1 * 86400 - 20 * 3600),
                    cycleEnd: referenceDate.addingTimeInterval(5 * 86400 + 4 * 3600),
                    totalTokens: 5_420_000,
                    inputTokens: 640_000,
                    outputTokens: 295_000,
                    cacheReadTokens: 4_485_000,
                    costUSD: 24.00,
                    turnCount: 184,
                    topModels: [
                        QuotaCycleModelBreakdown(model: "claude-opus-4-6", tokens: 3_620_000, costUSD: 18.20, turnCount: 112),
                        QuotaCycleModelBreakdown(model: "claude-sonnet-4-6", tokens: 1_800_000, costUSD: 5.80, turnCount: 72)
                    ]
                )
            ],
            archivedCycles: [
                "claude-weekly": [
                    QuotaCycleRecord(
                        source: .antigravity,
                        windowId: "claude-weekly",
                        windowLabel: "Claude / GPT · 7 天",
                        windowMinutes: 10080,
                        cycleStart: referenceDate.addingTimeInterval(-8 * 86400 - 20 * 3600),
                        resetsAt: referenceDate.addingTimeInterval(-1 * 86400 - 20 * 3600),
                        peakUsedPercent: 92,
                        lastUsedPercent: 92,
                        lastObservedAt: referenceDate.addingTimeInterval(-1 * 86400 - 21 * 3600),
                        totalTokens: 12_150_000,
                        costUSD: 53.80,
                        turnCount: 412,
                        inferredTotalCostUSD: 58.48,
                        inferredTotalTokens: 13_206_522
                    )
                ]
            ]
        )

        return [
            .claudeCode: claude,
            .codex: codex,
            .antigravity: antigravity
        ]
    }
}
