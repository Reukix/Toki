import Foundation
import SQLite3
import Testing
@testable import RetokenCore

@Suite("RetokenCore Parser, Pricing & Analytics Tests")
struct RetokenCoreTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("retoken-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Claude Code parser deduplicates streaming chunks and keeps final token counts")
    func testClaudeCodeParser() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectDir = root.appendingPathComponent("-Users-dev-MyApp", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let sessionURL = projectDir.appendingPathComponent("sess-claude-001.jsonl")

        let lines = [
            #"{"type":"user","sessionId":"sess-claude-001","cwd":"/Users/dev/MyApp","gitBranch":"feat/perf","timestamp":"2026-12-10T10:00:00.000Z","message":{"role":"user","content":"<system-reminder>hidden</system-reminder>\nOptimize JSONL scanner performance"}}"#,
            // First streaming chunk with placeholder output_tokens: 1
            #"{"type":"assistant","sessionId":"sess-claude-001","requestId":"req_1","timestamp":"2026-12-10T10:00:02.000Z","message":{"id":"msg_1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"thinking","thinking":"Inspecting file IO"}],"usage":{"input_tokens":120,"cache_creation_input_tokens":5000,"cache_read_input_tokens":12000,"output_tokens":1}}}"#,
            // Final streaming chunk with real output_tokens: 420
            #"{"type":"assistant","sessionId":"sess-claude-001","requestId":"req_1","timestamp":"2026-12-10T10:00:05.000Z","message":{"id":"msg_1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"Let me check the parser file."},{"type":"tool_use","id":"tu_1","name":"Read","input":{"file_path":"/Users/dev/MyApp/Scanner.swift"}}],"usage":{"input_tokens":120,"cache_creation_input_tokens":5000,"cache_read_input_tokens":12000,"output_tokens":420}}}"#,
            // Tool result
            #"{"type":"user","sessionId":"sess-claude-001","timestamp":"2026-12-10T10:00:06.000Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu_1","content":"struct Scanner {}"}]}}"#,
            // Synthetic entry should be ignored for usage
            #"{"type":"assistant","sessionId":"sess-claude-001","requestId":"req_syn","timestamp":"2026-12-10T10:00:07.000Z","message":{"id":"msg_syn","role":"assistant","model":"<synthetic>","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":999,"output_tokens":999}}}"#,
            // Summary line
            #"{"type":"summary","summary":"Optimize JSONL Scanner","timestamp":"2026-12-10T10:00:08.000Z"}"#
        ].joined(separator: "\n")

        try lines.write(to: sessionURL, atomically: true, encoding: .utf8)

        let parser = ClaudeCodeParser()
        let discovered = parser.discoverSessionFiles(in: [root.path])
        #expect(discovered.count == 1)

        let summary = try #require(try parser.parseSummary(file: discovered[0]))
        #expect(summary.source == .claudeCode)
        #expect(summary.title == "Optimize JSONL Scanner")
        #expect(summary.projectName == "MyApp")
        #expect(summary.gitBranch == "feat/perf")
        #expect(summary.primaryModel == "claude-sonnet-4-6")
        #expect(summary.turnCount == 1)
        #expect(summary.toolCallCount == 1)
        #expect(summary.totalUsage.inputTokens == 120)
        #expect(summary.totalUsage.cacheWriteTokens == 5000)
        #expect(summary.totalUsage.cacheReadTokens == 12000)
        #expect(summary.totalUsage.outputTokens == 420)
        #expect(summary.totalUsage.totalTokens == 17540)

        let transcript = try parser.parseTranscript(filePath: sessionURL.path, sessionId: summary.sessionId)
        #expect(transcript.messages.count == 3) // user + merged assistant + tool_result
        #expect(transcript.messages[0].text == "Optimize JSONL scanner performance")
        #expect(transcript.messages[1].thinking == "Inspecting file IO")
        #expect(transcript.messages[1].toolCalls.count == 1)
        #expect(transcript.messages[1].usage?.outputTokens == 420)
        #expect(transcript.messages[2].toolResult?.toolName == "Read")
    }

    @Test("Codex parser diffs cumulative token_count, skips heartbeats, and separates cached input")
    func testCodexParser() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dayDir = root.appendingPathComponent("2026/12/10", isDirectory: true)
        try FileManager.default.createDirectory(at: dayDir, withIntermediateDirectories: true)
        let rolloutURL = dayDir.appendingPathComponent("rollout-2026-12-10-sess-codex-1.jsonl")

        let lines = [
            #"{"timestamp":"2026-12-10T12:00:00Z","type":"session_meta","payload":{"id":"codex-001","cwd":"/Users/dev/Retoken","git":{"branch":"main"}}}"#,
            #"{"timestamp":"2026-12-10T12:00:01Z","type":"turn_context","payload":{"model":"gpt-5.3-codex","cwd":"/Users/dev/Retoken"}}"#,
            #"{"timestamp":"2026-12-10T12:00:02Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Add unit tests for pricing"}]}}"#,
            #"{"timestamp":"2026-12-10T12:00:05Z","type":"response_item","payload":{"type":"function_call","name":"shell","call_id":"call_1","arguments":"{\"cmd\":\"swift test\"}"}}"#,
            #"{"timestamp":"2026-12-10T12:00:06Z","type":"response_item","payload":{"type":"function_call_output","call_id":"call_1","output":"Test run passed."}}"#,
            // Turn 1 cumulative token_count (cached 10,000 is subset of input 15,000)
            #"{"timestamp":"2026-12-10T12:00:07Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":15000,"cached_input_tokens":10000,"output_tokens":500,"reasoning_output_tokens":200,"total_tokens":15500}}}}"#,
            // Duplicate heartbeat with identical total_token_usage -> must be ignored!
            #"{"timestamp":"2026-12-10T12:00:08Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":15000,"cached_input_tokens":10000,"output_tokens":500,"reasoning_output_tokens":200,"total_tokens":15500}}}}"#,
            // Turn 2 cumulative token_count (delta input 20,000, delta cached 18,000, delta output 300)
            #"{"timestamp":"2026-12-10T12:00:12Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":35000,"cached_input_tokens":28000,"output_tokens":800,"reasoning_output_tokens":300,"total_tokens":35800}}}}"#,
            #"{"timestamp":"2026-12-10T12:00:13Z","type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"All pricing tests pass."}]}}"#
        ].joined(separator: "\n")

        try lines.write(to: rolloutURL, atomically: true, encoding: .utf8)

        let parser = CodexParser()
        let discovered = parser.discoverSessionFiles(in: [root.path])
        #expect(discovered.count == 1)

        let summary = try #require(try parser.parseSummary(file: discovered[0]))
        #expect(summary.source == .codex)
        #expect(summary.sessionId == "codex-001")
        #expect(summary.projectName == "Retoken")
        #expect(summary.gitBranch == "main")
        #expect(summary.primaryModel == "gpt-5.3-codex")
        #expect(summary.turnCount == 2)
        #expect(summary.toolCallCount == 1)
        // Fresh input = (15000 - 10000) + (20000 - 18000) = 5000 + 2000 = 7000
        #expect(summary.totalUsage.inputTokens == 7000)
        // Cached = 10000 + 18000 = 28000
        #expect(summary.totalUsage.cacheReadTokens == 28000)
        #expect(summary.totalUsage.outputTokens == 800)
        #expect(summary.totalUsage.reasoningTokens == 300)
        // Total = 7000 + 28000 + 800 = 35800 (matches Codex total_tokens exactly without double counting reasoning)
        #expect(summary.totalUsage.totalTokens == 35800)

        let transcript = try parser.parseTranscript(filePath: rolloutURL.path, sessionId: summary.sessionId)
        #expect(transcript.messages.count == 4)
        #expect(transcript.messages[0].role == .user)
        #expect(transcript.messages[1].toolCalls.first?.name == "shell")
        #expect(transcript.messages[2].toolResult?.toolName == "shell")
        #expect(transcript.messages[3].text == "All pricing tests pass.")
    }

    @Test("Antigravity parser parses transcript_full.jsonl, strips tags, and aggregates planner steps")
    func testAntigravityParser() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logsDir = root.appendingPathComponent("conv-ag-42/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let fullURL = logsDir.appendingPathComponent("transcript_full.jsonl")

        let lines = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-10T18:50:46Z","content":"<USER_REQUEST>\nBuild Retoken macOS app\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\ntime\n</ADDITIONAL_METADATA>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-10T18:50:47Z","model":"gemini-4-neon-xhigh","input_tokens":16500,"cache_read_tokens":0,"output_tokens":350,"thinking":"Planning SwiftUI architecture","tool_calls":[{"name":"run_command","args":{"CommandLine":"ls -la"}}]}"#,
            #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-10T18:50:49Z","content":"Command exited with code 0."}"#,
            #"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-10T18:50:52Z","model":"gemini-4-neon-xhigh","input_tokens":2500,"cache_read_tokens":16500,"output_tokens":450,"content":"Architecture is ready."}"#
        ].joined(separator: "\n")

        try lines.write(to: fullURL, atomically: true, encoding: .utf8)

        let parser = AntigravityParser()
        let discovered = parser.discoverSessionFiles(in: [root.path])
        #expect(discovered.count == 1)

        let summary = try #require(try parser.parseSummary(file: discovered[0]))
        #expect(summary.source == .antigravity)
        #expect(summary.sessionId == "conv-ag-42")
        #expect(summary.title == "Build Retoken macOS app")
        #expect(summary.primaryModel == "gemini-4-neon-xhigh")
        #expect(summary.turnCount == 2)
        #expect(summary.toolCallCount == 1)
        #expect(summary.totalUsage.inputTokens == 19000)
        #expect(summary.totalUsage.cacheReadTokens == 16500)
        #expect(summary.totalUsage.outputTokens == 800)
        #expect(summary.totalUsage.totalTokens == 36300)

        let transcript = try parser.parseTranscript(filePath: fullURL.path, sessionId: summary.sessionId)
        #expect(transcript.messages.count == 4)
        #expect(transcript.messages[0].text == "Build Retoken macOS app")
        #expect(transcript.messages[1].thinking == "Planning SwiftUI architecture")
        #expect(transcript.messages[2].toolResult?.toolName == "run_command")
        #expect(transcript.messages[3].text == "Architecture is ready.")
    }

    @Test("Pricing catalog calculates cost, cache savings, and custom overrides")
    func testPricingAndAnalytics() throws {
        var catalog = PricingCatalog.defaultCatalog
        let usage = TokenUsage(inputTokens: 100_000, cacheReadTokens: 1_000_000, cacheWriteTokens: 100_000, outputTokens: 50_000)

        // claude-sonnet-4-6: input $3/M, cacheRead $0.3/M, cacheWrite $3.75/M, output $15/M
        // Cost = 0.30 + 0.30 + 0.375 + 0.75 = $1.725
        let cost = catalog.estimateCostUSD(model: "claude-sonnet-4-6-20260515", usage: usage)
        #expect(abs(cost - 1.725) < 0.0001)

        // Cache savings = 1M * ($3.0 - $0.3) = $2.70
        let savings = catalog.estimateCacheSavingsUSD(model: "claude-sonnet-4-6", usage: usage)
        #expect(abs(savings - 2.70) < 0.0001)

        // Custom override takes precedence
        catalog.customRates["claude-sonnet-4-6"] = ModelRate(
            pattern: "claude-sonnet-4-6",
            displayName: "Custom Sonnet",
            inputPerMillion: 10.0,
            cacheReadPerMillion: 1.0,
            cacheWritePerMillion: 10.0,
            outputPerMillion: 20.0
        )
        let customCost = catalog.estimateCostUSD(model: "claude-sonnet-4-6", usage: usage)
        // 1.0 + 1.0 + 1.0 + 1.0 = $4.0
        #expect(abs(customCost - 4.0) < 0.0001)

        // Analytics snapshot check on sample data
        let refDate = Date()
        let sample = SampleDataGenerator.generateSessions(referenceDate: refDate)
        let snapshot = UsageAnalyticsEngine.compute(
            sessions: sample,
            timeRange: .last30Days,
            sourceFilter: nil,
            pricing: .defaultCatalog,
            referenceDate: refDate
        )
        #expect(snapshot.sessionCount == sample.filter { !$0.isSubagent }.count)
        #expect(snapshot.totalUsage.totalTokens > 0)
        #expect(snapshot.totalCostUSD > 0)
        #expect(snapshot.dailySeries.count == 30)
        #expect(snapshot.byAgent.count == 3)
        #expect(!snapshot.heatmapCells.isEmpty)
    }

    @Test("SessionIndexStore incrementally caches unchanged files and reparses modified files")
    func testIncrementalIndexStore() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let claudeRoot = root.appendingPathComponent("claude", isDirectory: true)
        let proj = claudeRoot.appendingPathComponent("-Users-dev-TestProj", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)

        let fileA = proj.appendingPathComponent("a.jsonl")
        let line1 = #"{"type":"user","sessionId":"a","cwd":"/Users/dev/TestProj","timestamp":"2026-12-10T10:00:00Z","message":{"role":"user","content":"Hello A"}}"#
        let line2 = #"{"type":"assistant","sessionId":"a","requestId":"r1","timestamp":"2026-12-10T10:00:02Z","message":{"id":"m1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"Hi"}],"usage":{"input_tokens":100,"output_tokens":50}}}"#
        try "\(line1)\n\(line2)\n".write(to: fileA, atomically: true, encoding: .utf8)

        let cacheURL = root.appendingPathComponent("cache.json")
        let store = SessionIndexStore(cacheURL: cacheURL)
        let configs = [
            SourceConfiguration(source: .claudeCode, isEnabled: true, customPaths: [claudeRoot.path]),
            SourceConfiguration(source: .codex, isEnabled: false),
            SourceConfiguration(source: .antigravity, isEnabled: false)
        ]

        // First scan parses 1 file
        let first = await store.scan(configurations: configs)
        #expect(first.sessions.count == 1)
        #expect(first.parsedFileCount == 1)
        #expect(first.cacheHitCount == 0)

        // Second scan hits cache completely
        let second = await store.scan(configurations: configs)
        #expect(second.sessions.count == 1)
        #expect(second.parsedFileCount == 0)
        #expect(second.cacheHitCount == 1)

        // Append a new turn to fileA -> should re-parse
        let line3 = #"{"type":"assistant","sessionId":"a","requestId":"r2","timestamp":"2026-12-10T10:01:00Z","message":{"id":"m2","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"More"}],"usage":{"input_tokens":200,"output_tokens":80}}}"#
        try "\(line1)\n\(line2)\n\(line3)\n".write(to: fileA, atomically: true, encoding: .utf8)

        let third = await store.scan(configurations: configs)
        #expect(third.parsedFileCount == 1)
        #expect(third.cacheHitCount == 0)
        #expect(third.sessions.first?.totalUsage.inputTokens == 300)
        #expect(third.sessions.first?.totalUsage.outputTokens == 130)
    }

    @Test("Parsers tolerate truncated active lines and Antigravity falls back to transcript.jsonl")
    func testEdgeCasesAndTruncatedLines() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logsDir = root.appendingPathComponent("conv-fallback/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let compactURL = logsDir.appendingPathComponent("transcript.jsonl")

        let content = [
            #"{"step_index":0,"type":"USER_INPUT","created_at":"2026-12-10T20:00:00Z","content":"Quick check"}"#,
            #"{"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-12-10T20:00:02Z","model":"gemini-3-flash","input_tokens":500,"cache_read_tokens":200,"output_tokens":90,"content":"Done"}"#,
            // Simulated half-written line of an active session currently flushing to disk
            #"{"step_index":2,"type":"PLANNER_RESPONSE","input_tok"#
        ].joined(separator: "\n")

        try content.write(to: compactURL, atomically: true, encoding: .utf8)

        let parser = AntigravityParser()
        let discovered = parser.discoverSessionFiles(in: [root.path])
        #expect(discovered.count == 1)
        #expect(discovered[0].filePath.hasSuffix("transcript.jsonl"))

        let summary = try #require(try parser.parseSummary(file: discovered[0]))
        #expect(summary.totalUsage.inputTokens == 500)
        #expect(summary.totalUsage.cacheReadTokens == 200)
        #expect(summary.totalUsage.outputTokens == 90)
    }

    @Test("Antigravity parser extracts image media and uploaded document attachments without duplicates")
    func testAntigravityAttachmentsParsing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logsDir = root.appendingPathComponent("conv-attach/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let fullURL = logsDir.appendingPathComponent("transcript_full.jsonl")

        let lines = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-11T05:10:00Z","content":"<USER_REQUEST>\n根据三个文档和两张图生成PPT\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe user has uploaded 2 image(s):\n- /tmp/slide_style_1.jpg\n- /tmp/slide_style_2.png\n\nThe user has uploaded 2 file(s):\n- /tmp/结案报告.docx\n- /tmp/数据汇总.pdf\n</ADDITIONAL_METADATA>","media":[{"mime_type":"image/png","uri":"/tmp/slide_style_1.jpg"},{"mime_type":"image/png","uri":"/tmp/slide_style_2.png"}]}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T05:10:05Z","model":"gemini-4-neon-xhigh","input_tokens":1200,"cache_read_tokens":0,"output_tokens":150,"content":"收到，开始处理文档与图片。"}"#
        ].joined(separator: "\n")

        try lines.write(to: fullURL, atomically: true, encoding: .utf8)

        let parser = AntigravityParser()
        let transcript = try parser.parseTranscript(filePath: fullURL.path, sessionId: "conv-attach")
        #expect(transcript.messages.count == 2)
        let userMsg = transcript.messages[0]
        #expect(userMsg.attachments.count == 4) // 2 deduplicated images + 2 uploaded documents
        #expect(userMsg.attachments.filter { $0.kind == .image }.count == 2)
        #expect(userMsg.attachments.filter { $0.kind == .document }.count == 2)
        #expect(userMsg.attachments.contains { $0.title == "结案报告.docx" })
        #expect(userMsg.attachments.contains { $0.title == "数据汇总.pdf" })
    }

    @Test("Antigravity parser classifies subagent transcripts, formats title, and excludes them from session count while keeping token usage")
    func testAntigravitySubagentClassification() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let parentLogs = root.appendingPathComponent("parent-conv-1/.system_generated/logs", isDirectory: true)
        let subLogs = root.appendingPathComponent("d1ed68f0-7df7-4b1c-a128-dee7e5791a94/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: parentLogs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subLogs, withIntermediateDirectories: true)

        let parentLines = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-11T06:00:00Z","content":"<USER_REQUEST>\n优化应用图标\n</USER_REQUEST>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T06:00:05Z","model":"gemini-4-neon-xhigh","input_tokens":5000,"cache_read_tokens":0,"output_tokens":300,"content":"好的"}"#
        ].joined(separator: "\n")
        try parentLines.write(to: parentLogs.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let subLines = [
            #"{"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-11T06:08:07Z","content":"The following is a <SYSTEM_MESSAGE>...\n<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-11T06:08:07Z sender=parent-conv-1 priority=MESSAGE_PRIORITY_HIGH content=Generate cute minimalist cat app icon\n</SYSTEM_MESSAGE>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T06:08:10Z","model":"gemini-4-hydrogen-tiered-high","input_tokens":2000,"cache_read_tokens":1000,"output_tokens":400,"tool_calls":[{"name":"send_message","args":{"Recipient":"parent-conv-1"}}]}"#
        ].joined(separator: "\n")
        try subLines.write(to: subLogs.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let parser = AntigravityParser()
        let discovered = parser.discoverSessionFiles(in: [root.path])
        let summaries = try discovered.compactMap { try parser.parseSummary(file: $0) }
        #expect(summaries.count == 2)

        let parent = try #require(summaries.first { $0.sessionId == "parent-conv-1" })
        let sub = try #require(summaries.first { $0.sessionId == "d1ed68f0-7df7-4b1c-a128-dee7e5791a94" })
        #expect(parent.isSubagent == false)
        #expect(sub.isSubagent == true)
        #expect(sub.title.hasPrefix("[子代理]"))
        #expect(sub.title.contains("Generate cute minimalist cat app icon"))

        // Subagent transcript includes kickoff system message
        let subTranscript = try parser.parseTranscript(filePath: sub.filePath, sessionId: sub.sessionId)
        #expect(subTranscript.messages.first?.role == .system)
        #expect(subTranscript.messages.first?.text?.contains("Generate cute minimalist cat app icon") == true)

        // Analytics keeps subagent token usage & cost, but counts only 1 real user session
        let refDate = ParserUtilities.parseDate("2026-12-11T07:00:00Z") ?? Date()
        let snap = UsageAnalyticsEngine.compute(
            sessions: summaries,
            timeRange: .today,
            pricing: .defaultCatalog,
            referenceDate: refDate
        )
        #expect(snap.sessionCount == 1)
        #expect(snap.totalUsage.totalTokens == (5000 + 300) + (2000 + 1000 + 400))
    }

    @Test("Today analytics produces 24-hour series, clean rate strings, and CSV/text reports")
    func testHourlyTodaySeriesAndExport() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let startOfDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 0, minute: 0))!
        let h09 = cal.date(byAdding: .hour, value: 9, to: startOfDay)!
        let h14 = cal.date(byAdding: .hour, value: 14, to: startOfDay)!
        let ref = cal.date(byAdding: .hour, value: 15, to: startOfDay)!

        let ev1 = UsageEvent(
            id: "e1",
            timestamp: h09,
            source: .antigravity,
            sessionId: "s1",
            model: "gemini-4-neon-xhigh",
            projectName: "Retoken",
            usage: TokenUsage(inputTokens: 10_000, cacheReadTokens: 40_000, outputTokens: 2_000)
        )
        let ev2 = UsageEvent(
            id: "e2",
            timestamp: h14,
            source: .codex,
            sessionId: "s2",
            model: "gpt-5.3-codex",
            projectName: "Retoken",
            usage: TokenUsage(inputTokens: 5_000, cacheReadTokens: 15_000, outputTokens: 1_000)
        )

        let sessions = [
            SessionSummary(
                id: "ag:s1", sessionId: "s1", source: .antigravity, title: "Morning",
                firstPromptPreview: "", projectName: "Retoken", filePath: "/tmp/s1",
                fileSize: 100, fileModifiedAt: h09, startedAt: h09, updatedAt: h09,
                models: ["gemini-4-neon-xhigh"], primaryModel: "gemini-4-neon-xhigh",
                messageCount: 2, turnCount: 1, toolCallCount: 0, totalUsage: ev1.usage, usageEvents: [ev1]
            ),
            SessionSummary(
                id: "cx:s2", sessionId: "s2", source: .codex, title: "Afternoon",
                firstPromptPreview: "", projectName: "Retoken", filePath: "/tmp/s2",
                fileSize: 100, fileModifiedAt: h14, startedAt: h14, updatedAt: h14,
                models: ["gpt-5.3-codex"], primaryModel: "gpt-5.3-codex",
                messageCount: 2, turnCount: 1, toolCallCount: 0, totalUsage: ev2.usage, usageEvents: [ev2]
            )
        ]

        let snap = UsageAnalyticsEngine.compute(
            sessions: sessions,
            timeRange: .today,
            pricing: .defaultCatalog,
            referenceDate: ref,
            calendar: cal
        )
        #expect(snap.hourlySeries.count == 24)
        #expect(snap.hourlySeries[9].usage.totalTokens == 52_000)
        #expect(snap.hourlySeries[14].usage.totalTokens == 21_000)
        #expect(snap.hourlySeries[0].usage.isZero)

        #expect(PricingCatalog.formatRateUSD(1.75) == "$1.75")
        #expect(PricingCatalog.formatRateUSD(14.0) == "$14")
        #expect(PricingCatalog.formatRateUSD(0.125) == "$0.125")
        #expect(PricingCatalog.formatRateUSD(0.20) == "$0.2")

        let csv = snap.exportCSV(pricing: .defaultCatalog, timeRange: .today)
        #expect(csv.contains("Hourly,"))
        #expect(csv.contains("Model,gemini-4-neon-xhigh"))
        #expect(csv.contains("Project,Retoken"))

        let summary = snap.exportSummaryText(pricing: .defaultCatalog, timeRange: .today)
        #expect(summary.contains("Toki 用量摘要（今天）"))
        #expect(summary.contains("Antigravity"))
    }

    @Test("GitHub GraphQL and public HTML parsers extract contributions and compute streaks accurately")
    func testGitHubParsersAndStreaks() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!

        let graphqlJSON = """
        {
          "data": {
            "viewer": {
              "login": "reukix",
              "name": "Reukix",
              "contributionsCollection": {
                "totalCommitContributions": 140,
                "totalPullRequestContributions": 18,
                "totalPullRequestReviewContributions": 9,
                "totalIssueContributions": 4,
                "contributionCalendar": {
                  "totalContributions": 171,
                  "weeks": [
                    {
                      "contributionDays": [
                        { "date": "2026-12-08", "contributionCount": 0, "contributionLevel": "NONE" },
                        { "date": "2026-12-09", "contributionCount": 3, "contributionLevel": "FIRST_QUARTILE" },
                        { "date": "2026-12-10", "contributionCount": 8, "contributionLevel": "THIRD_QUARTILE" },
                        { "date": "2026-12-11", "contributionCount": 5, "contributionLevel": "SECOND_QUARTILE" }
                      ]
                    }
                  ]
                }
              }
            }
          }
        }
        """.data(using: .utf8)!

        let gh = try GitHubClient.parseGraphQLResponse(graphqlJSON, referenceDate: ref)
        #expect(gh.username == "reukix")
        #expect(gh.includesPrivate == true)
        #expect(gh.totalContributions == 171)
        #expect(gh.totalPRContributions == 18)
        #expect(gh.daysByDateKey["2026-12-10"]?.count == 8)
        #expect(gh.daysByDateKey["2026-12-10"]?.level == 3)
        #expect(gh.longestStreakDays == 3)

        let html = """
        <table>
          <td id="c-0" data-date="2026-12-10" data-level="2"></td>
          <td id="c-1" data-date="2026-12-11" data-level="4"></td>
        </table>
        <tool-tip for="c-0">4 contributions on December 10th.</tool-tip>
        <tool-tip for="c-1">15 contributions on December 11th.</tool-tip>
        """
        let pub = try GitHubClient.parsePublicContributionsHTML(html, username: "demo", referenceDate: ref)
        #expect(pub.includesPrivate == false)
        #expect(pub.totalContributions == 19)
        #expect(pub.daysByDateKey["2026-12-11"]?.count == 15)
        #expect(pub.daysByDateKey["2026-12-11"]?.level == 4)
    }

    @Test("Local Git scanner parses SSH/HTTPS GitHub remotes and numstat line changes")
    func testLocalGitParsers() throws {
        let ssh = try #require(LocalGitScanner.parseGitHubRemote("git@github.com:yetone/magpie.git"))
        #expect(ssh.slug == "yetone/magpie")
        #expect(ssh.url == "https://github.com/yetone/magpie")

        let https = try #require(LocalGitScanner.parseGitHubRemote("https://github.com/reukix/Retoken.git"))
        #expect(https.slug == "reukix/Retoken")
        #expect(https.url == "https://github.com/reukix/Retoken")

        let log = """
        __COMMIT__2026-12-11
        120\t35\tSources/App.swift
        -\t-\tResources/AppIcon.icns
        __COMMIT__2026-12-11
        40\t10\tTests/Tests.swift
        __COMMIT__2026-12-10
        15\t5\tREADME.md
        """
        let parsed = LocalGitScanner.parseNumstatLog(log)
        #expect(parsed["2026-12-11"]?.commits == 2)
        #expect(parsed["2026-12-11"]?.additions == 160)
        #expect(parsed["2026-12-11"]?.deletions == 45)
        #expect(parsed["2026-12-10"]?.commits == 1)

        let ghHosts = """
        github.com:
            git_protocol: https
            oauth_token: gho_example123456
            user: reukix
        """
        let parsedHosts = GitHubClient.parseGHHostsYAML(ghHosts)
        #expect(parsedHosts.username == "reukix")
        #expect(parsedHosts.token == "gho_example123456")

        let credOut = "protocol=https\nhost=github.com\nusername=reukix\npassword=ghp_secret999\n"
        let parsedCred = GitHubClient.parseGitCredentialOutput(credOut)
        #expect(parsedCred.username == "reukix")
        #expect(parsedCred.password == "ghp_secret999")
    }

    @Test("BudgetEvaluator tracks daily and calendar-month thresholds accurately")
    func testBudgetEvaluation() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let thisMonth = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 10))!
        let prevMonth = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 10))!

        // claude-sonnet-4-6 output = $15 / 1M -> 2M output = $30
        let decEvent = UsageEvent(
            id: "dec", timestamp: thisMonth, source: .claudeCode, sessionId: "s1",
            model: "claude-sonnet-4-6", projectName: "App",
            usage: TokenUsage(outputTokens: 2_000_000)
        )
        let novEvent = UsageEvent(
            id: "nov", timestamp: prevMonth, source: .claudeCode, sessionId: "s0",
            model: "claude-sonnet-4-6", projectName: "App",
            usage: TokenUsage(outputTokens: 10_000_000)
        )
        let session = SessionSummary(
            id: "cc:s1", sessionId: "s1", source: .claudeCode, title: "Work",
            projectName: "App", filePath: "/tmp/a", fileSize: 100,
            fileModifiedAt: thisMonth, startedAt: prevMonth, updatedAt: thisMonth,
            models: ["claude-sonnet-4-6"], primaryModel: "claude-sonnet-4-6",
            messageCount: 2, turnCount: 2, toolCallCount: 0,
            totalUsage: decEvent.usage + novEvent.usage,
            usageEvents: [novEvent, decEvent]
        )

        let settings = BudgetSettings(isEnabled: true, dailyLimitUSD: 25, monthlyLimitUSD: 40, warningThreshold: 0.75)
        let eval = BudgetEvaluator.evaluate(
            sessions: [session],
            todayCostUSD: 30,
            pricing: .defaultCatalog,
            settings: settings,
            referenceDate: thisMonth,
            calendar: cal
        )
        #expect(eval.daily.level == .exceeded)
        #expect(abs(eval.monthly.spentUSD - 30.0) < 0.01) // Excludes November $150 spend!
        #expect(eval.monthly.level == .warning) // 30 / 40 = 0.75 >= 0.75
        #expect(eval.overallLevel == .exceeded)
    }

    @Test("GitHub parsers decode repositories, commits, PRs, CI status, and public REST payloads")
    func testGitHubDashboardPayloads() throws {
        let prSearchJSON = """
        {
          "data": {
            "authored": {
              "nodes": [
                {
                  "number": 42,
                  "title": "Add Liquid Glass GitHub tab",
                  "url": "https://github.com/reukix/Retoken/pull/42",
                  "isDraft": false,
                  "updatedAt": "2026-12-11T07:00:00Z",
                  "reviewDecision": "APPROVED",
                  "additions": 480,
                  "deletions": 35,
                  "author": { "login": "reukix" },
                  "repository": { "nameWithOwner": "reukix/Retoken" },
                  "commits": { "nodes": [{ "commit": { "statusCheckRollup": { "state": "SUCCESS" } } }] }
                }
              ]
            },
            "reviewRequested": {
              "nodes": [
                {
                  "number": 19,
                  "title": "Fix parser edge case",
                  "url": "https://github.com/team/app/pull/19",
                  "isDraft": true,
                  "updatedAt": "2026-12-11T06:30:00Z",
                  "reviewDecision": "REVIEW_REQUIRED",
                  "additions": 24,
                  "deletions": 12,
                  "author": { "login": "alice" },
                  "repository": { "nameWithOwner": "team/app" },
                  "commits": { "nodes": [{ "commit": { "statusCheckRollup": { "state": "FAILURE" } } }] }
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let prs = GitHubClient.parseGraphQLPRSearchResponse(prSearchJSON)
        #expect(prs.authored.count == 1)
        #expect(prs.authored[0].ciState == .success)
        #expect(prs.authored[0].reviewDecision == "APPROVED")
        #expect(prs.reviewRequested.count == 1)
        #expect(prs.reviewRequested[0].ciState == .failure)
        #expect(prs.reviewRequested[0].isDraft == true)
        #expect(prs.reviewRequested[0].authorLogin == "alice")

        let reposJSON = """
        [
          {
            "full_name": "reukix/Retoken",
            "description": "Native macOS AI usage monitor",
            "html_url": "https://github.com/reukix/Retoken",
            "private": false,
            "language": "Swift",
            "stargazers_count": 128,
            "forks_count": 12,
            "open_issues_count": 3,
            "pushed_at": "2026-12-11T07:05:00Z"
          }
        ]
        """.data(using: .utf8)!
        let repos = GitHubClient.parsePublicReposJSON(reposJSON)
        #expect(repos.count == 1)
        #expect(repos[0].primaryLanguage == "Swift")
        #expect(repos[0].primaryLanguageColorHex == "#F05138")
        #expect(repos[0].stargazerCount == 128)

        let eventsJSON = """
        [
          {
            "type": "PushEvent",
            "repo": { "name": "reukix/Retoken" },
            "created_at": "2026-12-11T07:05:00Z",
            "payload": {
              "commits": [
                { "sha": "abcdef1234567890", "message": "Add GitHub tab\\n\\nDetailed body" }
              ]
            }
          }
        ]
        """.data(using: .utf8)!
        let commits = GitHubClient.parsePublicPushEventsJSON(eventsJSON)
        #expect(commits.count == 1)
        #expect(commits[0].shortSha == "abcdef1")
        #expect(commits[0].message == "Add GitHub tab")

        let localLog = "__META__1122334455667788\u{1F}2026-12-11T07:10:00Z\u{1F}Initial commit\n80\t12\tSources/App.swift\n"
        let localCommits = LocalGitScanner.parseRecentCommitsLog(
            localLog,
            repoLabel: "reukix/Retoken",
            remoteGitHubURL: "https://github.com/reukix/Retoken",
            repoRoot: "/tmp/Retoken"
        )
        #expect(localCommits.count == 1)
        #expect(localCommits[0].additions == 80)
        #expect(localCommits[0].deletions == 12)

        let demo = SampleDataGenerator.generateGitHubDemo()
        #expect(demo.github.recentRepos.count >= 4)
        #expect(!demo.github.organizations.isEmpty)
        #expect(demo.github.repoOwners.count >= 2)
        #expect(!demo.github.openPRs.isEmpty)
        #expect(!demo.github.reviewRequestedPRs.isEmpty)
        let langs = demo.github.languageBreakdown()
        #expect(langs.count >= 4)
        #expect(abs(langs.reduce(0) { $0 + $1.share } - 1.0) < 0.001)
        let orgLangs = demo.github.languageBreakdown(ownerFilter: "open-agents")
        #expect(orgLangs.count == 1)
        #expect(orgLangs[0].language == "TypeScript")
    }

    @Test("GitHub parsers decode organizations, org repos, contributed repos, and owner-filtered language breakdowns")
    func testGitHubOrganizationsAndOrgRepos() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!

        let graphqlWithOrgs = """
        {
          "data": {
            "viewer": {
              "login": "Reukix",
              "name": "Reukix",
              "contributionsCollection": {
                "totalCommitContributions": 50,
                "totalPullRequestContributions": 6,
                "totalPullRequestReviewContributions": 4,
                "totalIssueContributions": 2,
                "contributionCalendar": {
                  "totalContributions": 62,
                  "weeks": [
                    { "contributionDays": [{ "date": "2026-12-11", "contributionCount": 5, "contributionLevel": "SECOND_QUARTILE" }] }
                  ]
                }
              },
              "organizations": {
                "nodes": [
                  {
                    "login": "acme-labs",
                    "name": "Acme Labs",
                    "avatarUrl": "https://avatars.githubusercontent.com/u/1",
                    "url": "https://github.com/acme-labs",
                    "repositories": {
                      "nodes": [
                        {
                          "nameWithOwner": "acme-labs/core-sdk",
                          "description": "Shared SDK",
                          "url": "https://github.com/acme-labs/core-sdk",
                          "isPrivate": true,
                          "stargazerCount": 12,
                          "forkCount": 2,
                          "pushedAt": "2026-12-11T10:00:00Z",
                          "owner": { "__typename": "Organization", "login": "acme-labs", "url": "https://github.com/acme-labs" },
                          "primaryLanguage": { "name": "Rust", "color": "#DEA584" },
                          "issues": { "totalCount": 1 },
                          "pullRequests": { "totalCount": 2 },
                          "defaultBranchRef": {
                            "target": {
                              "history": {
                                "nodes": [
                                  {
                                    "oid": "orgcommit123456",
                                    "messageHeadline": "feat: add org telemetry",
                                    "committedDate": "2026-12-11T09:50:00Z",
                                    "additions": 90,
                                    "deletions": 15,
                                    "commitUrl": "https://github.com/acme-labs/core-sdk/commit/orgcommit123456",
                                    "author": { "user": { "login": "Reukix" } }
                                  }
                                ]
                              }
                            }
                          }
                        }
                      ]
                    }
                  }
                ]
              },
              "repositories": {
                "nodes": [
                  {
                    "nameWithOwner": "Reukix/Retoken",
                    "description": "macOS app",
                    "url": "https://github.com/Reukix/Retoken",
                    "isPrivate": false,
                    "stargazerCount": 100,
                    "forkCount": 10,
                    "pushedAt": "2026-12-11T11:00:00Z",
                    "owner": { "__typename": "User", "login": "Reukix", "url": "https://github.com/Reukix" },
                    "primaryLanguage": { "name": "Swift", "color": "#F05138" },
                    "issues": { "totalCount": 0 },
                    "pullRequests": { "totalCount": 1 }
                  },
                  {
                    "nameWithOwner": "stealth-org/gateway",
                    "description": "Hidden membership org repo",
                    "url": "https://github.com/stealth-org/gateway",
                    "isPrivate": true,
                    "stargazerCount": 4,
                    "forkCount": 0,
                    "pushedAt": "2026-12-11T08:00:00Z",
                    "owner": { "__typename": "Organization", "login": "stealth-org", "url": "https://github.com/stealth-org" },
                    "primaryLanguage": { "name": "Go", "color": "#00ADD8" },
                    "issues": { "totalCount": 0 },
                    "pullRequests": { "totalCount": 0 }
                  }
                ]
              },
              "repositoriesContributedTo": {
                "nodes": [
                  {
                    "nameWithOwner": "acme-labs/core-sdk",
                    "description": "Duplicate should deduplicate",
                    "url": "https://github.com/acme-labs/core-sdk",
                    "isPrivate": true,
                    "stargazerCount": 12,
                    "forkCount": 2,
                    "pushedAt": "2026-12-11T10:00:00Z",
                    "primaryLanguage": { "name": "Rust", "color": "#DEA584" }
                  }
                ]
              }
            }
          }
        }
        """.data(using: .utf8)!

        let snap = try GitHubClient.parseGraphQLResponse(graphqlWithOrgs, referenceDate: ref)
        #expect(snap.organizations.count == 2) // acme-labs + stealth-org discovered via owner.__typename
        #expect(snap.organizations.map(\.login) == ["acme-labs", "stealth-org"])
        #expect(snap.recentRepos.count == 3) // deduplicated!
        #expect(snap.recentRepos[0].nameWithOwner == "Reukix/Retoken")
        #expect(snap.recentRepos[1].nameWithOwner == "acme-labs/core-sdk")
        #expect(snap.recentRepos[2].nameWithOwner == "stealth-org/gateway")
        #expect(snap.recentCommits.count == 1)
        #expect(snap.recentCommits[0].repoNameWithOwner == "acme-labs/core-sdk")
        #expect(snap.repoOwners == ["Reukix", "acme-labs", "stealth-org"])

        let acmeLangs = snap.languageBreakdown(ownerFilter: "acme-labs")
        #expect(acmeLangs.count == 1)
        #expect(acmeLangs[0].language == "Rust")

        let publicOrgsJSON = """
        [
          { "login": "acme-labs", "avatar_url": "https://avatars.githubusercontent.com/u/1" },
          { "login": "swift-tools", "avatar_url": "https://avatars.githubusercontent.com/u/2" }
        ]
        """.data(using: .utf8)!
        let parsedOrgs = GitHubClient.parsePublicOrgsJSON(publicOrgsJSON)
        #expect(parsedOrgs.count == 2)
        #expect(parsedOrgs[0].url == "https://github.com/acme-labs")

        let restReposWithOrgOwner = """
        [
          {
            "full_name": "hidden-team/api",
            "html_url": "https://github.com/hidden-team/api",
            "private": true,
            "owner": { "login": "hidden-team", "type": "Organization", "avatar_url": "https://avatars.githubusercontent.com/u/9", "html_url": "https://github.com/hidden-team" }
          },
          {
            "full_name": "Reukix/Retoken",
            "html_url": "https://github.com/Reukix/Retoken",
            "private": false,
            "owner": { "login": "Reukix", "type": "User" }
          }
        ]
        """.data(using: .utf8)!
        let extractedOrgs = GitHubClient.extractOrganizationsFromReposJSON(restReposWithOrgOwner)
        #expect(extractedOrgs.count == 1)
        #expect(extractedOrgs[0].login == "hidden-team")

        // Local 0600 token storage roundtrip (zero macOS Login Keychain prompts)
        let tmpDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let tokenFile = tmpDir.appendingPathComponent("Retoken/github-token")
        #expect(KeychainTokenStore.loadToken(from: tokenFile) == nil)
        #expect(KeychainTokenStore.saveToken("  ghp_local_test_token_123  ", to: tokenFile) == true)
        #expect(KeychainTokenStore.loadToken(from: tokenFile) == "ghp_local_test_token_123")
        let attrs = try FileManager.default.attributesOfItem(atPath: tokenFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)
        #expect(KeychainTokenStore.deleteToken(at: tokenFile) == true)
        #expect(KeychainTokenStore.loadToken(from: tokenFile) == nil)
    }

    @Test("ExchangeRateClient parses multi-provider FX JSON and UsageAnalytics computes tok/s speed & period deltas")
    func testExchangeRateAndTokenSpeedAnalytics() throws {
        // 1. Real-time FX parsers
        let erJSON = #"{"result":"success","base_code":"USD","rates":{"CNY":7.1842,"EUR":0.92}}"#.data(using: .utf8)!
        let erSnap = try #require(ExchangeRateClient.parseOpenERAPIJSON(erJSON))
        #expect(abs(erSnap.usdToCny - 7.1842) < 0.0001)

        let frankJSON = #"{"amount":1.0,"base":"USD","date":"2026-12-11","rates":{"CNY":7.2105}}"#.data(using: .utf8)!
        let frankSnap = try #require(ExchangeRateClient.parseFrankfurterJSON(frankJSON))
        #expect(abs(frankSnap.usdToCny - 7.2105) < 0.0001)

        let mirrorJSON = #"{"date":"2026-12-11","usd":{"cny":7.198}}"#.data(using: .utf8)!
        let mirrorSnap = try #require(ExchangeRateClient.parseCurrencyAPIMirrorJSON(mirrorJSON))
        #expect(abs(mirrorSnap.usdToCny - 7.198) < 0.0001)

        let invalidFX = #"{"rates":{"CNY":0.01}}"#.data(using: .utf8)!
        #expect(ExchangeRateClient.parseOpenERAPIJSON(invalidFX) == nil)

        // 2. Antigravity parser extracts per-turn duration & tok/s from PLANNER_RESPONSE -> GENERIC timestamp delta
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let logsDir = root.appendingPathComponent("conv-speed/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let logFile = logsDir.appendingPathComponent("transcript.jsonl")
        let lines = [
            #"{"step_index":0,"type":"USER_INPUT","created_at":"2026-12-11T10:00:00Z","content":"Run build"}"#,
            #"{"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-12-11T10:00:00Z","model":"gemini-4-neon-xhigh","input_tokens":4000,"cache_read_tokens":10000,"output_tokens":400,"tool_calls":[{"name":"run_command"}]}"#,
            #"{"step_index":2,"type":"GENERIC","created_at":"2026-12-11T10:00:05Z","content":"ok"}"#,
            #"{"step_index":3,"type":"PLANNER_RESPONSE","created_at":"2026-12-11T10:00:06Z","model":"gemini-4-neon-xhigh","input_tokens":500,"cache_read_tokens":14000,"output_tokens":200,"content":"All set"}"#,
            #"{"step_index":4,"type":"USER_INPUT","created_at":"2026-12-11T10:20:00Z","content":"User came back 20m later"}"#
        ].joined(separator: "\n")
        try lines.write(to: logFile, atomically: true, encoding: .utf8)

        let parser = AntigravityParser()
        let discovered = parser.discoverSessionFiles(in: [root.path])
        let summary = try #require(try parser.parseSummary(file: discovered[0]))
        #expect(summary.usageEvents.count == 2)
        // Step 1 -> Step 2 is 5.0s -> 400 / 5 = 80.0 tok/s
        #expect(abs((summary.usageEvents[0].durationSeconds ?? 0) - 5.0) < 0.01)
        #expect(abs((summary.usageEvents[0].outputTokensPerSecond ?? 0) - 80.0) < 0.01)
        // Step 3 -> Step 4 (USER_INPUT) must NOT count user idle time as generation duration!
        #expect(summary.usageEvents[1].durationSeconds == nil)

        // 3. Speed telemetry + previous-period comparison in UsageAnalyticsEngine
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 10, minute: 3))!
        let yesterday = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 10, minute: 0))!

        let yEvent = UsageEvent(
            id: "y1", timestamp: yesterday, source: .antigravity, sessionId: "sy",
            model: "gemini-4-neon-xhigh", projectName: "Retoken",
            usage: TokenUsage(inputTokens: 1_000_000, outputTokens: 100_000),
            durationSeconds: 1000
        )
        let tEvent = UsageEvent(
            id: "t1", timestamp: ref.addingTimeInterval(-60), source: .antigravity, sessionId: "st",
            model: "gemini-4-neon-xhigh", projectName: "Retoken",
            usage: TokenUsage(inputTokens: 500_000, outputTokens: 50_000),
            durationSeconds: 500
        )
        let sessions = [
            SessionSummary(
                id: "ag:sy", sessionId: "sy", source: .antigravity, title: "Yesterday",
                projectName: "Retoken", filePath: "/tmp/sy", fileSize: 10,
                fileModifiedAt: yesterday, startedAt: yesterday, updatedAt: yesterday,
                models: ["gemini-4-neon-xhigh"], primaryModel: "gemini-4-neon-xhigh",
                messageCount: 2, turnCount: 1, toolCallCount: 0, totalUsage: yEvent.usage, usageEvents: [yEvent]
            ),
            SessionSummary(
                id: "ag:st", sessionId: "st", source: .antigravity, title: "Today",
                projectName: "Retoken", filePath: "/tmp/st", fileSize: 10,
                fileModifiedAt: ref, startedAt: ref.addingTimeInterval(-120), updatedAt: ref.addingTimeInterval(-60),
                models: ["gemini-4-neon-xhigh"], primaryModel: "gemini-4-neon-xhigh",
                messageCount: 2, turnCount: 1, toolCallCount: 0, totalUsage: tEvent.usage, usageEvents: [tEvent]
            )
        ]

        let snap = UsageAnalyticsEngine.compute(
            sessions: sessions,
            timeRange: .today,
            pricing: .defaultCatalog,
            referenceDate: ref,
            calendar: cal
        )
        #expect(snap.speedStats.isLiveActive == true)
        #expect(abs((snap.speedStats.averageOutputTokPerSec ?? 0) - 100.0) < 0.1)
        #expect(abs((snap.byModel.first?.averageOutputTokPerSec ?? 0) - 100.0) < 0.1)
        // Today's cost is half of yesterday's -> delta ratio = -0.5
        #expect(abs((snap.costDeltaRatio ?? 0) - (-0.5)) < 0.01)
        #expect(TokenFormatter.speed(84.56) == "84.6 tok/s")
        #expect(TokenFormatter.speed(142.4) == "142 tok/s")
    }

    @Test("SkillManager parses YAML frontmatter, scans multi-provider & symlinked skills, and safely removes removable skills")
    func testSkillManagerScanAndSafeRemoval() throws {
        // 1. Multi-line folded YAML frontmatter parsing
        let foldedMD = """
        ---
        name: agy-customizations
        description: >-
          Comprehensive guide for Antigravity
          skills and plugins.
        ---

        # Overview
        Details here.
        """
        let parsed = SkillManager.parseSkillMarkdown(foldedMD)
        #expect(parsed.name == "agy-customizations")
        #expect(parsed.description == "Comprehensive guide for Antigravity skills and plugins.")
        #expect(parsed.bodyMarkdown.hasPrefix("# Overview"))

        // 2. Real directory layout with universal, symlinked Claude skill, plugin skill, and protected built-in skill
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default

        let agentsSkill = root.appendingPathComponent(".agents/skills/my-skill", isDirectory: true)
        let agentsDocs = agentsSkill.appendingPathComponent("docs", isDirectory: true)
        try fm.createDirectory(at: agentsDocs, withIntermediateDirectories: true)
        try "---\nname: my-skill\ndescription: \"Reusable helper skill\"\n---\n\n# My Skill\nBody."
            .write(to: agentsSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "reference".write(to: agentsDocs.appendingPathComponent("guide.md"), atomically: true, encoding: .utf8)

        // Symlinked Claude skill pointing to ~/.agents/skills/my-skill
        let claudeSkillsDir = root.appendingPathComponent(".claude/skills", isDirectory: true)
        try fm.createDirectory(at: claudeSkillsDir, withIntermediateDirectories: true)
        let claudeSymlink = claudeSkillsDir.appendingPathComponent("my-skill")
        try fm.createSymbolicLink(at: claudeSymlink, withDestinationURL: agentsSkill)

        // Built-in skill (protected)
        let builtInSkill = root.appendingPathComponent(".gemini/antigravity/builtin/skills/core-guide", isDirectory: true)
        try fm.createDirectory(at: builtInSkill, withIntermediateDirectories: true)
        try "---\nname: core-guide\ndescription: Built-in\n---\n\n# Core"
            .write(to: builtInSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let roots = [
            SkillSearchRoot(path: root.appendingPathComponent(".agents/skills").path, provider: .universal, scope: .userGlobal),
            SkillSearchRoot(path: claudeSkillsDir.path, provider: .claudeCode, scope: .userGlobal),
            SkillSearchRoot(path: root.appendingPathComponent(".gemini/antigravity/builtin/skills").path, provider: .antigravity, scope: .builtIn)
        ]

        let found = SkillManager.scanSync(roots: roots)
        #expect(found.count == 3)

        let universal = try #require(found.first { $0.provider == .universal })
        #expect(universal.name == "my-skill")
        #expect(universal.description == "Reusable helper skill")
        #expect(universal.companionFiles.count == 1)
        #expect(universal.companionFiles[0].relativePath == "docs/guide.md")
        #expect(universal.isSymlink == false)
        #expect(universal.isRemovable == true)

        let symlinked = try #require(found.first { $0.provider == .claudeCode })
        #expect(symlinked.isSymlink == true)
        #expect(symlinked.companionFiles.count == 1)

        let builtIn = try #require(found.first { $0.scope == .builtIn })
        #expect(builtIn.isRemovable == false)

        // 3. Built-in protection refuses deletion
        #expect(throws: SkillManagerError.self) {
            try SkillManager.removeSkill(builtIn, moveToTrash: false)
        }
        #expect(fm.fileExists(atPath: builtInSkill.path) == true)

        // 4. Removing symlink deletes ONLY the symlink, preserving the target directory!
        try SkillManager.removeSkill(symlinked, moveToTrash: false)
        #expect(fm.fileExists(atPath: claudeSymlink.path) == false)
        #expect(fm.fileExists(atPath: agentsSkill.path) == true)

        // 5. Removing real user skill removes its folder cleanly
        try SkillManager.removeSkill(universal, moveToTrash: false)
        #expect(fm.fileExists(atPath: agentsSkill.path) == false)

        // 6. Full ExtensionsInventory scan: Plugins (PPT Master, Cloudflare + MCP dedup, UI plugin),
        // standalone JSON & Codex TOML MCP servers, nested standalone skills, and surgical removal!
        let fakeHome = try makeTempDir()
        defer { try? fm.removeItem(at: fakeHome) }

        // Plugin 1: ppt-master
        let pptDir = fakeHome.appendingPathComponent(".gemini/config/plugins/ppt-master", isDirectory: true)
        try fm.createDirectory(at: pptDir.appendingPathComponent("skills/ppt-master"), withIntermediateDirectories: true)
        try fm.createDirectory(at: pptDir.appendingPathComponent("rules"), withIntermediateDirectories: true)
        try #"{"name":"ppt-master","displayName":"PPT Master","version":"6.11.0","description":"Slides workflow"}"#
            .write(to: pptDir.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
        try "---\nname: ppt-master\ndescription: Make PPTX\n---\n\n# PPT Master"
            .write(to: pptDir.appendingPathComponent("skills/ppt-master/SKILL.md"), atomically: true, encoding: .utf8)
        try "# Rules".write(to: pptDir.appendingPathComponent("rules/AGENTS.md"), atomically: true, encoding: .utf8)

        // Plugin 2: cloudflare (with BOTH mcp.json and mcp_config.json -> must deduplicate to 1 MCP!)
        let cfDir = fakeHome.appendingPathComponent(".gemini/config/plugins/cloudflare", isDirectory: true)
        try fm.createDirectory(at: cfDir.appendingPathComponent("skills/wrangler"), withIntermediateDirectories: true)
        try #"{"name":"cloudflare","displayName":"Cloudflare","version":"1.0.4"}"#
            .write(to: cfDir.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
        try #"{"mcpServers":{"cloudflare":{"serverUrl":"https://mcp.cloudflare.com/mcp"}}}"#
            .write(to: cfDir.appendingPathComponent("mcp_config.json"), atomically: true, encoding: .utf8)
        try #"{"mcpServers":{"cloudflare":{"type":"streamable-http","url":"https://mcp.cloudflare.com/mcp"}}}"#
            .write(to: cfDir.appendingPathComponent("mcp.json"), atomically: true, encoding: .utf8)
        try "---\nname: wrangler\ndescription: Wrangler CLI\n---\n\n# Wrangler"
            .write(to: cfDir.appendingPathComponent("skills/wrangler/SKILL.md"), atomically: true, encoding: .utf8)

        // Plugin 3: UI plugin without skills/ or mcp (obsidian-prism)
        let uiDir = fakeHome.appendingPathComponent(".gemini/config/plugins/obsidian-prism", isDirectory: true)
        try fm.createDirectory(at: uiDir.appendingPathComponent("sidecars"), withIntermediateDirectories: true)
        try #"{"name":"obsidian-prism","displayName":"Obsidian Prism","version":"1.0.9"}"#
            .write(to: uiDir.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)

        // Standalone JSON MCP config with 2 servers
        let globalMCPFile = fakeHome.appendingPathComponent(".gemini/config/mcp_config.json")
        try #"{"mcpServers":{"sqlite":{"command":"npx","args":["-y","sqlite-mcp"],"env":{"DB_KEY":"secret"}},"keep-me":{"url":"https://example.com/mcp"}}}"#
            .write(to: globalMCPFile, atomically: true, encoding: .utf8)

        // Codex TOML MCP config
        let codexDir = fakeHome.appendingPathComponent(".codex", isDirectory: true)
        try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
        try """
        [mcp_servers.docs]
        command = "npx"
        args = ["-y", "docs-mcp"]
        """.write(to: codexDir.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        // Standalone nested skill under ~/.gemini/antigravity/global_skills/pack/custom-tool
        let nestedSkillDir = fakeHome.appendingPathComponent(".gemini/antigravity/global_skills/pack/custom-tool", isDirectory: true)
        try fm.createDirectory(at: nestedSkillDir, withIntermediateDirectories: true)
        try "---\nname: custom-tool\ndescription: Nested standalone skill\n---\n\n# Custom"
            .write(to: nestedSkillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let inv = SkillManager.scanInventorySync(homeDirectory: fakeHome.path, environment: [:])
        #expect(inv.plugins.count == 3)
        let pptPlugin = try #require(inv.plugins.first { $0.identifier == "ppt-master" })
        #expect(pptPlugin.displayName == "PPT Master")
        #expect(pptPlugin.skills.count == 1)
        #expect(pptPlugin.ruleFiles.count == 1)
        #expect(pptPlugin.isSingleSkillPackage == true)
        #expect(pptPlugin.kindLabel == "Skill 扩展")

        let cfPlugin = try #require(inv.plugins.first { $0.identifier == "cloudflare" })
        #expect(cfPlugin.mcpServers.count == 1) // deduplicated!
        #expect(cfPlugin.mcpServers[0].transport == .http)
        #expect(cfPlugin.isSingleSkillPackage == false)
        #expect(cfPlugin.kindLabel == "MCP + Skills")

        let uiPlugin = try #require(inv.plugins.first { $0.identifier == "obsidian-prism" })
        #expect(uiPlugin.hasSidecars == true)
        #expect(uiPlugin.kindLabel == "UI 插件")

        #expect(inv.standaloneSkills.count == 1)
        #expect(inv.standaloneSkills[0].name == "custom-tool")
        // 2 global JSON MCPs + 1 Codex TOML MCP + 1 Cloudflare plugin MCP = 4
        #expect(inv.mcpServers.count == 4)

        // Surgically remove standalone JSON MCP `sqlite` while preserving `keep-me`
        let sqliteMCP = try #require(inv.mcpServers.first { $0.name == "sqlite" })
        #expect(sqliteMCP.isStandaloneRemovable == true)
        #expect(sqliteMCP.envKeys == ["DB_KEY"])
        try SkillManager.removeStandaloneMCPServer(sqliteMCP)
        let afterMCP = SkillManager.parseJSONMCPConfigFile(at: globalMCPFile.path, provider: .antigravity, scope: .userGlobal)
        #expect(afterMCP.map(\.name) == ["keep-me"])

        // Remove entire PPT Master plugin safely
        try SkillManager.removePlugin(pptPlugin, moveToTrash: false)
        #expect(fm.fileExists(atPath: pptDir.path) == false)
    }

    @Test("AccountQuotaMonitor parses official agy usage --json, codex app-server RPC, claude /usage PTY output, and installs StatusLine bridges safely")
    func testAccountQuotaParsingAndStatusLineBridge() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let futureReset = Int(now.timeIntervalSince1970) + 7200
        let pastReset = Int(now.timeIntervalSince1970) - 600

        // 1. Official `agy usage --json` (`command.data.groups[].buckets[]`, untouched 1970 epoch, Proto3 exhausted zero)
        let agyCLIJSON = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "description": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.86,
                      "reset_time": "2027-01-20T06:00:00Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 1.0,
                      "reset_time": "1970-01-01T00:00:00Z"
                    }
                  ]
                },
                {
                  "name": "Claude / GPT Models",
                  "buckets": [
                    {
                      "id": "claude-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "reset_time": "2027-01-16T08:00:00Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!
        let agyParsed = try #require(QuotaPayloadParser.parseAgyUsageCLIJSON(agyCLIJSON, now: now))
        #expect(agyParsed.windows.count == 3)
        // 5h ordered before weekly within group, and 1970-01-01 placeholder must become nil (NOT expired!)
        #expect(agyParsed.windows[0].label == "Gemini · 5 小时")
        #expect(agyParsed.windows[0].effectiveRemainingPercent(at: now) == 100)
        #expect(agyParsed.windows[0].resetsAt == nil)
        #expect(agyParsed.windows[1].label == "Gemini · 7 天")
        #expect(abs(agyParsed.windows[1].effectiveRemainingPercent(at: now) - 86.0) < 0.01)
        // Omitted remaining_fraction with future reset_time -> exhausted (0% remaining / critical!)
        #expect(agyParsed.windows[2].label == "Claude / GPT · 5 小时")
        #expect(agyParsed.windows[2].effectiveRemainingPercent(at: now) == 0)
        #expect(agyParsed.windows[2].severity(at: now) == .critical)

        // 2. Official `codex app-server` JSON-RPC 2.0 (`account/read` + `account/rateLimits/read`)
        let acctRes: [String: Any] = [
            "account": [
                "type": "chatgpt",
                "email": "coder@example.com",
                "planType": "pro"
            ]
        ]
        let rlRes: [String: Any] = [
            "rateLimits": [
                "limitId": "codex",
                "primary": [
                    "usedPercent": 42,
                    "windowDurationMins": 300,
                    "resetsAt": futureReset
                ],
                "secondary": [
                    "usedPercent": 19,
                    "windowDurationMins": 10080,
                    "resetsAt": futureReset + 400000
                ],
                "credits": [
                    "hasCredits": true,
                    "unlimited": false,
                    "balance": "$15.00"
                ]
            ]
        ]
        let codexRPCParsed = try #require(QuotaPayloadParser.parseCodexAppServerResults(accountResult: acctRes, rateLimitsResult: rlRes, now: now))
        #expect(codexRPCParsed.accountLabel == "coder@example.com")
        #expect(codexRPCParsed.planTier == "Pro")
        #expect(codexRPCParsed.windows.count == 2)
        #expect(codexRPCParsed.windows[0].label == "5 小时窗口")
        #expect(codexRPCParsed.windows[0].effectiveRemainingPercent(at: now) == 58)
        #expect(codexRPCParsed.credits?.balanceText == "$15.00")

        // 3. Official Codex rollout JSONL fallback with expired primary window + active secondary window
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let rolloutURL = tempDir.appendingPathComponent("rollout-test.jsonl")
        let rolloutLine = #"{"timestamp":"2026-12-11T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"plan_type":"plus","primary":{"used_percent":88.0,"window_minutes":300,"resets_at":\#(pastReset)},"secondary":{"used_percent":35.0,"window_minutes":10080,"resets_at":\#(futureReset)}}}}"#
        try rolloutLine.write(to: rolloutURL, atomically: true, encoding: .utf8)
        let rolloutParsed = try #require(QuotaPayloadParser.parseCodexRolloutRateLimits(atPath: rolloutURL.path, now: now))
        #expect(rolloutParsed.planTier == "Plus")
        #expect(rolloutParsed.windows[0].isExpired(at: now) == true)
        #expect(rolloutParsed.windows[0].effectiveRemainingPercent(at: now) == 100)
        #expect(rolloutParsed.windows[1].effectiveRemainingPercent(at: now) == 65)

        // 4. Official `claude` CLI `/usage` ANSI PTY output + official `statusLine` JSON
        let ansiClaudeOutput = """
        \u{1B}[1mPlan usage limits\u{1B}[0m
        Current\u{1B}[1Csession
          \u{1B}[32m████████░░\u{1B}[0m 78% used
          Resets in 2h 15m

        Current week (all models)
          ███░░░░░░░ 82% left
          Resets Dec 18, 9am (Asia/Shanghai)

        Current week (Sonnet only)
          █░░░░░░░░░ 9% used
          Resets Dec 18, 9am

        Extra usage
          $4.25 / $50.00 spent
        """
        let claudePTYParsed = try #require(QuotaPayloadParser.parseClaudeUsageTerminalOutput(ansiClaudeOutput, now: now))
        #expect(claudePTYParsed.windows.count == 3)
        #expect(claudePTYParsed.windows[0].label == "5 小时窗口")
        #expect(claudePTYParsed.windows[0].effectiveRemainingPercent(at: now) == 22)
        #expect(claudePTYParsed.windows[0].severity(at: now) == .warning)
        #expect(claudePTYParsed.windows[0].resetDisplayText(at: now) == "2h 15m 后重置")
        // `% left` converted cleanly to remaining 82%
        #expect(claudePTYParsed.windows[1].label == "7 天窗口")
        #expect(claudePTYParsed.windows[1].effectiveRemainingPercent(at: now) == 82)
        #expect(claudePTYParsed.windows[1].resetDisplayText(at: now)?.contains("Dec 18") == true)
        #expect(claudePTYParsed.windows[2].label == "Sonnet 7天池")
        #expect(claudePTYParsed.windows[2].effectiveRemainingPercent(at: now) == 91)
        #expect(claudePTYParsed.credits?.balanceText == "$4.25 / $50")

        let claudeSL = """
        {
          "rate_limits": {
            "five_hour": { "used_percentage": 96, "resets_at": \(futureReset) },
            "seven_day": { "used_percentage": 14, "resets_at": \(futureReset + 300000) }
          }
        }
        """.data(using: .utf8)!
        let claudeSLParsed = try #require(QuotaPayloadParser.parseClaudeStatusLineJSON(claudeSL, fallbackDate: now))
        #expect(claudeSLParsed.windows[0].severity(at: now) == .critical)
        #expect(claudeSLParsed.windows[0].effectiveRemainingPercent(at: now) == 4)

        // 5. Countdown formatter & JWT decoder
        #expect(TokenFormatter.resetCountdown(until: now.addingTimeInterval(2 * 3600 + 15 * 60), now: now) == "2h 15m 后重置")
        #expect(TokenFormatter.resetCountdown(until: now.addingTimeInterval(-10), now: now) == "窗口已重置")
        let payloadJSON = #"{"email":"jwt@example.com","https://api.openai.com/auth":{"chatgpt_plan_type":"prolite"}}"#
        let b64 = Data(payloadJSON.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let claims = try #require(QuotaPayloadParser.decodeJWTClaims("hdr.\(b64).sig"))
        #expect(claims["email"] as? String == "jwt@example.com")

        // 6. Non-destructive StatusLineBridgeManager install, execution, chaining & uninstall restoration
        let fakeHome = tempDir.appendingPathComponent("home", isDirectory: true)
        let fakeSupport = tempDir.appendingPathComponent("support", isDirectory: true)
        let agSettingsDir = fakeHome.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        try FileManager.default.createDirectory(at: agSettingsDir, withIntermediateDirectories: true)
        let agSettingsURL = agSettingsDir.appendingPathComponent("settings.json")
        try #"{"statusLine":{"type":"command","command":"echo existing-ok"},"usageIndicators":["quota"]}"#
            .write(to: agSettingsURL, atomically: true, encoding: .utf8)

        let scriptURL = try StatusLineBridgeManager.install(for: .antigravity, homeDirectory: fakeHome.path, appSupport: fakeSupport)
        #expect(StatusLineBridgeManager.isInstalled(for: .antigravity, homeDirectory: fakeHome.path, appSupport: fakeSupport) == true)

        let installedSettingsData = try Data(contentsOf: agSettingsURL)
        let installedObj = try #require(try JSONSerialization.jsonObject(with: installedSettingsData) as? [String: Any])
        let installedSL = try #require(installedObj["statusLine"] as? [String: Any])
        #expect(installedSL["stack_with_default"] as? Bool == true)
        #expect(installedSL["command"] as? String == scriptURL.path)

        let proc = Process()
        proc.executableURL = scriptURL
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        try proc.run()
        inPipe.fileHandleForWriting.write(agyCLIJSON)
        inPipe.fileHandleForWriting.closeFile()
        proc.waitUntilExit()
        let chainedOut = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(chainedOut.contains("existing-ok"))

        let snapshotURL = StatusLineBridgeManager.snapshotFileURL(for: .antigravity, root: fakeSupport)
        let savedSnapData = try Data(contentsOf: snapshotURL)
        let reparsedSnap = try #require(QuotaPayloadParser.parseAgyUsageCLIJSON(savedSnapData, now: now))
        #expect(reparsedSnap.windows.count == 3)

        try StatusLineBridgeManager.uninstall(for: .antigravity, homeDirectory: fakeHome.path, appSupport: fakeSupport)
        #expect(StatusLineBridgeManager.isInstalled(for: .antigravity, homeDirectory: fakeHome.path, appSupport: fakeSupport) == false)
        let restoredData = try Data(contentsOf: agSettingsURL)
        let restoredObj = try #require(try JSONSerialization.jsonObject(with: restoredData) as? [String: Any])
        let restoredSL = try #require(restoredObj["statusLine"] as? [String: Any])
        #expect(restoredSL["command"] as? String == "echo existing-ok")
    }

    @Test("Codex 30-day window, formatted credits, reset credits, and CPA quota forecasting engine")
    func testCodex30DayAndCPAForecastEngine() throws {
        let now = ParserUtilities.parseDate("2026-12-11T12:00:00Z")!

        // 1. Real-world Codex Free 30-day window + 10-decimal credits balance + free reset credit
        let codexFreeAcct: [String: Any] = [
            "account": ["type": "chatgpt", "email": "dev@example.com", "planType": "free"]
        ]
        let codexFreeRL: [String: Any] = [
            "rateLimits": [
                "planType": "free",
                "primary": [
                    "usedPercent": 5,
                    "windowDurationMins": 43200,
                    "resetsAt": Int(now.addingTimeInterval(13.7 * 86400).timeIntervalSince1970)
                ],
                "credits": [
                    "hasCredits": true,
                    "unlimited": false,
                    "balance": "1796.4976286250"
                ]
            ],
            "rateLimitResetCredits": [
                "availableCount": 2,
                "credits": [
                    [
                        "id": "rc-later",
                        "resetType": "codexRateLimits",
                        "status": "available",
                        "grantedAt": Int(now.addingTimeInterval(-10 * 86400).timeIntervalSince1970),
                        "expiresAt": Int(now.addingTimeInterval(12 * 86400).timeIntervalSince1970),
                        "title": "Full reset",
                        "description": "Bonus reset"
                    ],
                    [
                        "id": "rc-soon",
                        "resetType": "codexRateLimits",
                        "status": "available",
                        "grantedAt": Int(now.addingTimeInterval(-28 * 86400).timeIntervalSince1970),
                        "expiresAt": Int(now.addingTimeInterval(20 * 3600).timeIntervalSince1970),
                        "title": "Full reset (Monthly)",
                        "description": "Thanks for using Codex!"
                    ]
                ]
            ]
        ]
        let parsedCodex = try #require(
            QuotaPayloadParser.parseCodexAppServerResults(accountResult: codexFreeAcct, rateLimitsResult: codexFreeRL, now: now)
        )
        #expect(parsedCodex.windows.count == 1)
        #expect(parsedCodex.windows[0].label == "30 天窗口")
        #expect(parsedCodex.windows[0].effectiveRemainingPercent(at: now) == 95)
        #expect(parsedCodex.credits?.balanceText == "1,796.50 Credits")
        #expect(parsedCodex.credits?.resetCreditsAvailable == 2)
        #expect(parsedCodex.credits?.effectiveResetCount(at: now) == 2)
        let soonest = try #require(parsedCodex.credits?.soonestExpiringResetCredit(at: now))
        #expect(soonest.id == "rc-soon")
        #expect(soonest.displayTitle == "月度全额重置卡")
        #expect(soonest.isExpiringSoon(within: 24 * 3600, at: now) == true)

        // Verify consume RPC response decoding & legacy QuotaCreditInfo Codable compatibility
        #expect(QuotaPayloadParser.parseCodexConsumeResetCreditResult(["outcome": "reset"]) == .reset)
        #expect(QuotaPayloadParser.parseCodexConsumeResetCreditResult(["outcome": "nothingToReset"]) == .nothingToReset)
        #expect(QuotaPayloadParser.parseCodexConsumeResetCreditResult(["outcome": "noCredit"]) == .noCredit)
        #expect(QuotaPayloadParser.parseCodexConsumeResetCreditResult(["outcome": "alreadyRedeemed"]) == .alreadyRedeemed)

        let legacyCreditJSON = #"{"hasCredits":true,"unlimited":false,"balanceText":"1,796.50 Credits","resetCreditsAvailable":1}"#.data(using: .utf8)!
        let decodedLegacyCredit = try JSONDecoder().decode(QuotaCreditInfo.self, from: legacyCreditJSON)
        #expect(decodedLegacyCredit.resetCredits.isEmpty)
        #expect(decodedLegacyCredit.effectiveResetCount(at: now) == 1)

        // Forecast on Codex 30-day window (5% used over ~16.3 days -> comfortable, high projected surplus)
        let codexForecast = QuotaForecastEngine.forecast(for: parsedCodex.windows[0], now: now)
        #expect(codexForecast.paceStatus == .comfortable)
        #expect(codexForecast.estimatedDepletionDate == nil)
        #expect((codexForecast.projectedRemainingAtReset ?? 0) > 85)
        #expect((codexForecast.safeBudgetPerDay ?? 0) > 6.0)
        #expect(codexForecast.trajectoryPoints.contains { $0.isProjected })

        // 2. High-remaining fast weekly pool (50% left, >24h to depletion) classifies calmly as `.elevated`, NOT alarming `.atRisk`
        let weeklyReset = now.addingTimeInterval(5.6 * 86400)
        let claudeWeekly = QuotaWindow(
            id: "claude-7d",
            label: "Claude / GPT · 7天",
            usedPercent: 50,
            windowMinutes: 10080,
            resetsAt: weeklyReset,
            isModelPool: true
        )
        let elevatedForecast = QuotaForecastEngine.forecast(for: claudeWeekly, matchedWindowTokens: 20_000_000, now: now)
        #expect(elevatedForecast.paceStatus == .elevated)
        #expect(elevatedForecast.estimatedDepletionDate != nil)
        #expect(elevatedForecast.estimatedDepletionDate! < weeklyReset)
        #expect((elevatedForecast.projectedRemainingAtReset ?? 99) <= 1.0)
        #expect((elevatedForecast.paceRatio ?? 0) > 2.0)
        #expect(elevatedForecast.estimatedRemainingTokens == 20_000_000)
        #expect(elevatedForecast.tokensPerPercent == 400_000)

        // 2b. Anti-quantization regression: a 6-minute 1% integer tick on a 5-day-old 7-day window MUST NOT trigger a 10x spike
        let geminiWeeklyReset = now.addingTimeInterval(2.0 * 86400)
        let geminiWeekly = QuotaWindow(
            id: "gemini-7d",
            label: "Gemini · 7天",
            usedPercent: 26,
            windowMinutes: 10080,
            resetsAt: geminiWeeklyReset,
            isModelPool: true
        )
        let noisyShortTickHistory = [
            QuotaHistorySample(timestamp: now.addingTimeInterval(-6 * 60), windowId: "gemini-7d", usedPercent: 25, resetsAt: geminiWeeklyReset)
        ]
        let antiSpikeForecast = QuotaForecastEngine.forecast(for: geminiWeekly, history: noisyShortTickHistory, now: now)
        #expect(antiSpikeForecast.paceStatus == .comfortable)
        #expect(antiSpikeForecast.estimatedDepletionDate == nil)
        #expect((antiSpikeForecast.projectedRemainingAtReset ?? 0) > 60)
        #expect((antiSpikeForecast.paceRatio ?? 99) < 0.6)

        // 2c. Genuine urgent depletion (18% left on 5h window, 2h remaining -> depletes in ~39m) triggers `.atRisk`
        let urgent5hReset = now.addingTimeInterval(2 * 3600)
        let urgentClaude5h = QuotaWindow(
            id: "claude-5h-urgent",
            label: "Claude / GPT · 5h",
            usedPercent: 82,
            windowMinutes: 300,
            resetsAt: urgent5hReset,
            isModelPool: true
        )
        let urgentForecast = QuotaForecastEngine.forecast(for: urgentClaude5h, now: now)
        #expect(urgentForecast.paceStatus == .atRisk)
        #expect(urgentForecast.estimatedDepletionDate != nil)

        // 3. Multi-point observed history slope raises confidence to `.high`
        let fiveHourReset = now.addingTimeInterval(2 * 3600)
        let gemini5h = QuotaWindow(
            id: "gemini-5h",
            label: "Gemini · 5h",
            usedPercent: 18,
            windowMinutes: 300,
            resetsAt: fiveHourReset,
            isModelPool: true
        )
        let history = [
            QuotaHistorySample(timestamp: now.addingTimeInterval(-2 * 3600), windowId: "gemini-5h", usedPercent: 4, resetsAt: fiveHourReset),
            QuotaHistorySample(timestamp: now.addingTimeInterval(-1 * 3600), windowId: "gemini-5h", usedPercent: 11, resetsAt: fiveHourReset)
        ]
        let observedForecast = QuotaForecastEngine.forecast(
            for: gemini5h,
            history: history,
            matchedWindowTokens: 36_000_000,
            now: now
        )
        #expect(observedForecast.confidence == .high)
        #expect(observedForecast.paceStatus == .comfortable)
        #expect(observedForecast.estimatedDepletionDate == nil)
        #expect(observedForecast.trajectoryPoints.filter { !$0.isProjected }.count >= 4)

        // 4. Model-family isolation for Antigravity pools
        #expect(QuotaForecastEngine.modelFamilyMatches(window: gemini5h, source: .antigravity, model: "gemini-4-neon-xhigh") == true)
        #expect(QuotaForecastEngine.modelFamilyMatches(window: gemini5h, source: .antigravity, model: "claude-opus-4-6") == false)
        #expect(QuotaForecastEngine.modelFamilyMatches(window: claudeWeekly, source: .antigravity, model: "claude-opus-4-6") == true)
        #expect(QuotaForecastEngine.modelFamilyMatches(window: claudeWeekly, source: .antigravity, model: "gemini-4-pro") == false)

        // 5. Cross-provider CPA pool summary picks earliest recovery and genuine earliest `.atRisk` depletion
        let agSnap = AccountQuotaSnapshot(
            source: .antigravity,
            dataSource: .officialCLI,
            windows: [gemini5h, geminiWeekly, urgentClaude5h, claudeWeekly],
            historySamples: history + noisyShortTickHistory
        )
        let codexSnap = AccountQuotaSnapshot(
            source: .codex,
            dataSource: .officialCLI,
            windows: parsedCodex.windows,
            credits: parsedCodex.credits
        )
        let claudeOffline = AccountQuotaSnapshot(source: .claudeCode, dataSource: .unavailable)
        let pool = QuotaForecastEngine.poolSummary(
            snapshots: [.antigravity: agSnap, .codex: codexSnap, .claudeCode: claudeOffline],
            now: now
        )
        #expect(pool.connectedCount == 2)
        #expect(pool.overallStatus == .atRisk)
        #expect(pool.nextRecoverySource == .antigravity)
        #expect(pool.nextRecoveryWindow?.id == "gemini-5h")
        #expect(pool.earliestDepletionSource == .antigravity)
        #expect(pool.earliestDepletionWindow?.id == "claude-5h-urgent")
    }

    @Test("ModelsDevPricingClient parses models.dev api.json, supports 4-decimal sub-cent rates, and catalog precedence")
    func testModelsDevPricingAndPrecedence() throws {
        let sampleJSON = """
        {
          "anthropic": {
            "name": "Anthropic",
            "models": {
              "claude-sonnet-4-6": {
                "name": "Claude Sonnet 4.6",
                "cost": { "input": 3.0, "output": 15.0, "cache_read": 0.3, "cache_write": 3.75 }
              }
            }
          },
          "deepseek": {
            "name": "DeepSeek",
            "models": {
              "deepseek-v3.2": {
                "name": "DeepSeek V3.2",
                "cost": { "input": 0.028, "output": 0.11, "cache_read": 0.0028 }
              }
            }
          },
          "openai": {
            "name": "OpenAI",
            "models": {
              "text-embedding-3-large": {
                "name": "Embedding",
                "cost": { "input": 0.13, "output": 0.0 }
              },
              "gpt-5.4-pro": {
                "name": "GPT-5.4 Pro",
                "cost": { "input": 2.5, "output": 15.0, "cache_read": 0.25 }
              }
            }
          },
          "openrouter": {
            "name": "OpenRouter",
            "models": {
              "anthropic/claude-sonnet-4-6": {
                "name": "Duplicate Clone",
                "cost": { "input": 99.0, "output": 99.0 }
              }
            }
          }
        }
        """.data(using: .utf8)!

        let synced = try ModelsDevPricingClient.parseAPIJSON(sampleJSON)
        #expect(synced.rates.count == 3)
        #expect(synced.rates["text-embedding-3-large"] == nil)
        #expect(synced.rates["anthropic/claude-sonnet-4-6"] == nil)

        let ds = try #require(synced.rates["deepseek-v3.2"])
        #expect(ds.provider == .deepseek)
        #expect(ds.source == .modelsDev)
        #expect(ds.cacheReadPerMillion == 0.0028)
        #expect(ds.cacheWritePerMillion == 0.028)
        #expect(PricingCatalog.formatRateUSD(ds.cacheReadPerMillion) == "$0.0028")
        #expect(PricingCatalog.formatRateUSD(0.005) == "$0.005")
        #expect(PricingCatalog.formatRateUSD(1.75) == "$1.75")

        // Precedence: custom override beats synced `models.dev` which beats built-in
        var catalog = PricingCatalog.defaultCatalog
        catalog.syncedRates = synced.rates

        let usage = TokenUsage(inputTokens: 1_000_000, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 1_000_000)
        // GPT-5.4 Pro from models.dev: $2.5 + $15.0 = $17.50
        let syncedCost = catalog.estimateCostUSD(model: "gpt-5.4-pro", usage: usage)
        #expect(abs(syncedCost - 17.50) < 0.001)

        // Custom override replaces synced official rate
        catalog.customRates["gpt-5.4-pro"] = ModelRate(
            pattern: "gpt-5.4-pro",
            displayName: "Custom GPT-5.4 Pro",
            inputPerMillion: 1.0,
            cacheReadPerMillion: 0.1,
            cacheWritePerMillion: 1.0,
            outputPerMillion: 5.0,
            source: .custom
        )
        let customCost = catalog.estimateCostUSD(model: "gpt-5.4-pro", usage: usage)
        #expect(abs(customCost - 6.0) < 0.001)

        let allEntries = catalog.allCatalogEntries()
        #expect(allEntries.contains { $0.pattern == "gpt-5.4-pro" && $0.source == .custom })
        #expect(allEntries.contains { $0.pattern == "deepseek-v3.2" && $0.source == .modelsDev })

        // Backward-compatible legacy JSON decoding (both missing new keys and ignoring obsolete multiplier keys)
        let legacyJSON = #"{"customRates":{"my-model":{"pattern":"my-model","displayName":"My Model","inputPerMillion":1,"cacheReadPerMillion":0.1,"cacheWritePerMillion":1,"outputPerMillion":4,"costMultiplier":0.5}},"currency":"CNY","usdToCnyRate":6.7,"globalCostMultiplier":0.5}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PricingCatalog.self, from: legacyJSON)
        #expect(decoded.currency == .cny)
        #expect(abs(decoded.usdToCnyRate - 6.7) < 0.001)
        #expect(decoded.customRates["my-model"]?.inputPerMillion == 1.0)
        #expect(decoded.customRates["my-model"]?.outputPerMillion == 4.0)
    }

    @Test("OfficialCLIRunners.runBlockingProcess handles SIGTERM-ignoring timed-out processes without crashing")
    func testBlockingProcessTimeoutNeverCrashesOnTerminationStatus() {
        // Reproduces exact crash scenario: subprocess traps SIGTERM and stays alive after timeout
        let res = OfficialCLIRunners.runBlockingProcess(
            executablePath: "/bin/sh",
            arguments: ["-c", "trap '' TERM; sleep 5"],
            environment: [:],
            timeout: 0.15
        )
        #expect(res.timedOut == true)
        #expect(res.exitCode != 0)
    }

    @Test("QuotaPayloadParser parses official agy login --status active email and logged-out states")
    func testAgyLoginStatusParsing() throws {
        let signedIn = try #require(
            QuotaPayloadParser.parseAgyLoginStatusOutput("Signed in as dev@example.com (Google OAuth).\n")
        )
        #expect(signedIn.loggedIn == true)
        #expect(signedIn.email == "dev@example.com")
        #expect(signedIn.authProvider == "Google OAuth")

        let signedOut = try #require(
            QuotaPayloadParser.parseAgyLoginStatusOutput("Error: not signed in; run 'agy login' to sign in\n")
        )
        #expect(signedOut.loggedIn == false)
        #expect(signedOut.email == nil)
    }

    @Test("AntigravityTelemetryReader decodes protobuf TTFT/duration/reasoning and RequestsLedger aggregates per-request metrics")
    func testAntigravityTelemetryAndRequestsLedger() throws {
        // Minimal protobuf wire encoder helper for test payload construction
        func encodeVarint(_ value: UInt64) -> [UInt8] {
            var v = value
            var out: [UInt8] = []
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                out.append(byte)
            } while v != 0
            return out
        }
        func fieldVarint(_ field: Int, _ val: UInt64) -> [UInt8] {
            encodeVarint(UInt64((field << 3) | 0)) + encodeVarint(val)
        }
        func fieldBytes(_ field: Int, _ payload: [UInt8]) -> [UInt8] {
            encodeVarint(UInt64((field << 3) | 2)) + encodeVarint(UInt64(payload.count)) + payload
        }
        func timestampBlob(seconds: UInt64, nanos: UInt64) -> [UInt8] {
            fieldVarint(1, seconds) + fieldVarint(2, nanos)
        }

        // Start = 1796990000.000s, First chunk = +5.800s, End = +7.258s -> decode = 1.458s
        let startSec: UInt64 = 1_796_990_000
        let usageSub =
            fieldVarint(2, 2255)
            + fieldVarint(3, 210)
            + fieldVarint(4, 0)
            + fieldVarint(5, 138_404)
            + fieldVarint(9, 120)
            + fieldVarint(10, 90)
        let metadataBlob = Data(
            fieldBytes(1, timestampBlob(seconds: startSec, nanos: 0))
            + fieldBytes(6, timestampBlob(seconds: startSec + 5, nanos: 800_000_000))
            + fieldBytes(7, timestampBlob(seconds: startSec + 7, nanos: 258_000_000))
            + fieldBytes(9, usageSub)
        )

        let decoded = try #require(AntigravityTelemetryReader.decodeStepMetadata(metadataBlob, stepIndex: 42))
        #expect(decoded.stepIndex == 42)
        #expect(abs((decoded.ttftSeconds ?? 0) - 5.8) < 0.01)
        #expect(abs((decoded.durationSeconds ?? 0) - 7.258) < 0.01)
        #expect(decoded.reasoningTokens == 120)
        #expect(decoded.cacheReadTokens == 138_404)

        // Verify `gen_metadata` fallback decoder (`1.11` TTFT + `1.12` decode Duration)
        let genInner =
            fieldBytes(11, timestampBlob(seconds: 4, nanos: 500_000_000))
            + fieldBytes(12, timestampBlob(seconds: 2, nanos: 250_000_000))
        let genBlob = Data(fieldBytes(1, genInner))
        let genTimings = try #require(AntigravityTelemetryReader.decodeGenMetadataTimings(genBlob))
        #expect(abs((genTimings.ttft ?? 0) - 4.5) < 0.01)
        #expect(abs((genTimings.decode ?? 0) - 2.25) < 0.01)

        // Verify UsageEvent model/effort splitting & decode speed vs <0.9s short burst suppression
        let now = Date()
        let fastEvent = UsageEvent(
            id: "ev-fast",
            timestamp: now,
            source: .antigravity,
            sessionId: "sess-1",
            model: "gemini-4-neon-xhigh",
            projectName: "Retoken",
            usage: TokenUsage(inputTokens: 2255, cacheReadTokens: 138_404, cacheWriteTokens: 0, outputTokens: 210, reasoningTokens: 120),
            durationSeconds: 7.258,
            ttftSeconds: 5.800,
            reasoningEffort: nil,
            status: "success"
        )
        #expect(fastEvent.displayModelName == "gemini-4-neon")
        #expect(fastEvent.effectiveReasoningEffort == "xhigh")
        let speed = try #require(fastEvent.outputTokensPerSecond)
        #expect(abs(speed - 144.0) < 1.5)

        let shortBurstEvent = UsageEvent(
            id: "ev-short",
            timestamp: now.addingTimeInterval(-10),
            source: .antigravity,
            sessionId: "sess-1",
            model: "gemini-4-neon-xhigh",
            projectName: "Retoken",
            usage: TokenUsage(inputTokens: 2000, cacheReadTokens: 130_000, outputTokens: 135),
            durationSeconds: 5.4,
            ttftSeconds: 4.8,
            status: "success"
        )
        #expect(shortBurstEvent.outputTokensPerSecond == nil)

        let session = SessionSummary(
            id: "antigravity:sess-1",
            sessionId: "sess-1",
            source: .antigravity,
            title: "优化请求视图",
            projectPath: "/tmp/Retoken",
            projectName: "Retoken",
            filePath: "/tmp/transcript.jsonl",
            fileSize: 1024,
            fileModifiedAt: now,
            startedAt: now.addingTimeInterval(-60),
            updatedAt: now,
            models: ["gemini-4-neon-xhigh"],
            primaryModel: "gemini-4-neon-xhigh",
            messageCount: 4,
            turnCount: 2,
            toolCallCount: 1,
            totalUsage: fastEvent.usage + shortBurstEvent.usage,
            usageEvents: [shortBurstEvent, fastEvent]
        )

        let ledger = UsageAnalyticsEngine.buildRequestsLedger(
            sessions: [session],
            timeRange: .today,
            pricing: .defaultCatalog,
            referenceDate: now
        )
        #expect(ledger.records.count == 2)
        #expect(ledger.records.first?.id == "ev-fast")
        #expect(ledger.records.first?.displayModel == "gemini-4-neon")
        #expect(ledger.records.first?.reasoningEffort == "xhigh")
        #expect(ledger.byAgent.count == 1)
        #expect(ledger.byAgent.first?.source == .antigravity)
        #expect(ledger.averageTTFTSeconds != nil)
        #expect(ledger.averageSpeedTokPerSec != nil)

        let csv = RequestsLedgerSnapshot.exportCSV(records: ledger.records, pricing: .defaultCatalog)
        #expect(csv.contains("Timestamp,Agent,Model,Effort"))
        #expect(csv.contains("gemini-4-neon"))
    }

    @Test("Performance benchmark: analytics and requests ledger stay fast under 2,500-event real-world load")
    func testHighVolumeAnalyticsAndLedgerPerformance() {
        let now = Date()
        var sessions: [SessionSummary] = []
        sessions.reserveCapacity(25)

        // Generate 25 sessions x 100 turns = 2,500 realistic usage events
        for sIdx in 0..<25 {
            var events: [UsageEvent] = []
            events.reserveCapacity(100)
            var total = TokenUsage.zero
            let src: AgentSource = (sIdx % 3 == 0) ? .antigravity : ((sIdx % 3 == 1) ? .codex : .claudeCode)
            let model = (src == .antigravity) ? "gemini-4-neon-xhigh" : ((src == .codex) ? "gpt-5.3-codex" : "claude-sonnet-4-5")

            for t in 0..<100 {
                let ts = now.addingTimeInterval(-Double(sIdx * 3600 + t * 25))
                let u = TokenUsage(inputTokens: 2100, cacheReadTokens: 185_000, cacheWriteTokens: 0, outputTokens: 280, reasoningTokens: 90)
                total += u
                events.append(
                    UsageEvent(
                        id: "bench-\(sIdx)-\(t)",
                        timestamp: ts,
                        source: src,
                        sessionId: "sess-\(sIdx)",
                        model: model,
                        projectName: "Retoken",
                        usage: u,
                        durationSeconds: 7.4,
                        ttftSeconds: 5.5,
                        reasoningEffort: "xhigh",
                        status: "success"
                    )
                )
            }

            sessions.append(
                SessionSummary(
                    id: "\(src.rawValue):sess-\(sIdx)",
                    sessionId: "sess-\(sIdx)",
                    source: src,
                    title: "性能压测会话 #\(sIdx)",
                    projectPath: "/tmp/Retoken",
                    projectName: "Retoken",
                    filePath: "/tmp/bench-\(sIdx).jsonl",
                    fileSize: 512_000,
                    fileModifiedAt: now,
                    startedAt: now.addingTimeInterval(-Double(sIdx * 3600 + 2500)),
                    updatedAt: now.addingTimeInterval(-Double(sIdx * 3600)),
                    models: [model],
                    primaryModel: model,
                    messageCount: 200,
                    turnCount: 100,
                    toolCallCount: 60,
                    totalUsage: total,
                    usageEvents: events
                )
            )
        }

        let start = CFAbsoluteTimeGetCurrent()
        let analytics = UsageAnalyticsEngine.compute(
            sessions: sessions,
            timeRange: .last30Days,
            sourceFilter: nil,
            pricing: .defaultCatalog,
            referenceDate: now,
            heatmapWeeks: 52
        )
        let afterAnalytics = CFAbsoluteTimeGetCurrent()
        let ledger = UsageAnalyticsEngine.buildRequestsLedger(
            sessions: sessions,
            timeRange: .last30Days,
            pricing: .defaultCatalog,
            referenceDate: now
        )
        let afterLedger = CFAbsoluteTimeGetCurrent()

        let analyticsMs = (afterAnalytics - start) * 1000.0
        let ledgerMs = (afterLedger - afterAnalytics) * 1000.0

        #expect(analytics.turnCount == 2500)
        #expect(ledger.records.count == 2500)
        #expect(ledger.byAgent.count == 3)
        // Even in unoptimized Debug builds, 2,500 events must compute well under 600ms (typically <40ms in Release)
        #expect(analyticsMs < 600.0)
        #expect(ledgerMs < 600.0)

        // Verify heatmapWeeks: 0 skips heatmap generation while preserving exact totals,
        // and computeSessionCosts matches per-session PricingCatalog.estimateCostUSD accurately.
        let noHeatmap = UsageAnalyticsEngine.compute(
            sessions: sessions,
            timeRange: .last30Days,
            sourceFilter: nil,
            pricing: .defaultCatalog,
            referenceDate: now,
            heatmapWeeks: 0
        )
        #expect(noHeatmap.heatmapCells.isEmpty)
        #expect(noHeatmap.turnCount == analytics.turnCount)
        #expect(abs(noHeatmap.totalCostUSD - analytics.totalCostUSD) < 0.0001)

        let precomputedCosts = UsageAnalyticsEngine.computeSessionCosts(
            sessions: sessions,
            pricing: .defaultCatalog
        )
        #expect(precomputedCosts.count == sessions.count)
        for sample in sessions.prefix(5) {
            let expected = PricingCatalog.defaultCatalog.estimateCostUSD(for: sample)
            #expect(abs((precomputedCosts[sample.id] ?? -1) - expected) < 0.0001)
        }
    }

    @Test("Session title extraction skips leading standalone URL line when descriptive text follows")
    func testTitleSkipsLeadingURLLine() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("retoken-url-title-\(UUID().uuidString)", isDirectory: true)
        let convDir = tmpDir.appendingPathComponent("conv-url", isDirectory: true)
        let logsDir = convDir.appendingPathComponent(".system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let logFile = logsDir.appendingPathComponent("transcript_full.jsonl")
        let sample = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-11T10:00:00Z","content":"<USER_REQUEST>\nhttps://github.com/yetone/magpie\n我想做一个类似于magpie的macos应用\n</USER_REQUEST>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T10:00:05Z","model":"gemini-4-neon","input_tokens":1000,"cache_read_tokens":0,"output_tokens":200,"content":"好的，我们来设计 Retoken。"}"#
        ].joined(separator: "\n")
        try sample.write(to: logFile, atomically: true, encoding: .utf8)

        let parser = AntigravityParser()
        let discovered = parser.discoverSessionFiles(in: [tmpDir.path])
        #expect(discovered.count == 1)
        let parsedSummary = try parser.parseSummary(file: discovered[0])
        let summary = try #require(parsedSummary)
        #expect(summary.title == "我想做一个类似于magpie的macos应用")
    }

    @Test("ClaudeCodeParser deduplicates repeated tool_use blocks across streaming chunks")
    func testClaudeToolUseStreamingDeduplication() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("retoken-claude-dedup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let logFile = tmpDir.appendingPathComponent("sess-dedup.jsonl")
        let lines = [
            #"{"type":"user","timestamp":"2026-12-12T10:00:00Z","cwd":"/Users/test/App","message":{"role":"user","content":"Fix the bug"}}"#,
            #"{"type":"assistant","timestamp":"2026-12-12T10:00:02Z","message":{"id":"msg_1","model":"claude-sonnet-4-6","content":[{"type":"tool_use","id":"toolu_abc","name":"Edit","input":{"file_path":"/Users/test/App/main.swift"}}],"usage":{"input_tokens":100,"cache_read_input_tokens":2000,"output_tokens":50}}}"#,
            #"{"type":"assistant","timestamp":"2026-12-12T10:00:03Z","message":{"id":"msg_1","model":"claude-sonnet-4-6","content":[{"type":"tool_use","id":"toolu_abc","name":"Edit","input":{"file_path":"/Users/test/App/main.swift"}},{"type":"tool_use","id":"toolu_def","name":"Read","input":{"file_path":"/Users/test/App/helper.swift"}}],"usage":{"input_tokens":100,"cache_read_input_tokens":2000,"output_tokens":120}}}"#
        ].joined(separator: "\n")
        try lines.write(to: logFile, atomically: true, encoding: .utf8)

        let parser = ClaudeCodeParser()
        let discovered = parser.discoverSessionFiles(in: [tmpDir.path])
        #expect(discovered.count == 1)
        let summary = try #require(try parser.parseSummary(file: discovered[0]))
        #expect(summary.toolCallCount == 2) // toolu_abc counted once + toolu_def once
        #expect(summary.totalUsage.outputTokens == 120)
    }

    @Test("SessionIndexStore deduplicates identical session IDs and invalidates cache on Antigravity sibling db change")
    func testSessionIndexStoreDedupAndAuxiliaryFingerprint() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("retoken-idx-aux-\(UUID().uuidString)", isDirectory: true)
        let rootA = tmpDir.appendingPathComponent("rootA", isDirectory: true)
        let rootB = tmpDir.appendingPathComponent("rootB", isDirectory: true)
        let cacheURL = tmpDir.appendingPathComponent("cache.json")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Duplicate Claude session ID across two roots -> should deduplicate to 1 summary
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        let olderFile = rootA.appendingPathComponent("dup-session.jsonl")
        let newerFile = rootB.appendingPathComponent("dup-session.jsonl")
        try #"{"type":"user","timestamp":"2026-12-11T08:00:00Z","message":{"role":"user","content":"Old"}}"#.write(to: olderFile, atomically: true, encoding: .utf8)
        try #"{"type":"user","timestamp":"2026-12-12T09:00:00Z","message":{"role":"user","content":"New"}}"#.write(to: newerFile, atomically: true, encoding: .utf8)

        // Antigravity session with sibling conversations/<id>.db
        let agBase = tmpDir.appendingPathComponent("ag", isDirectory: true)
        let brainDir = agBase.appendingPathComponent("brain", isDirectory: true)
        let convLogs = brainDir.appendingPathComponent("conv-aux/.system_generated/logs", isDirectory: true)
        let convDbDir = agBase.appendingPathComponent("conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: convLogs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: convDbDir, withIntermediateDirectories: true)
        let agLog = convLogs.appendingPathComponent("transcript_full.jsonl")
        try #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-12T10:00:00Z","content":"Hello AG"}"#.write(to: agLog, atomically: true, encoding: .utf8)
        let siblingDb = convDbDir.appendingPathComponent("conv-aux.db")
        try Data("v1".utf8).write(to: siblingDb)

        let store = SessionIndexStore(cacheURL: cacheURL)
        let configs = [
            SourceConfiguration(source: .claudeCode, isEnabled: true, customPaths: [rootA.path, rootB.path]),
            SourceConfiguration(source: .antigravity, isEnabled: true, customPaths: [brainDir.path])
        ]

        let firstScan = await store.scan(configurations: configs)
        let claudeSessions = firstScan.sessions.filter { $0.source == .claudeCode }
        #expect(claudeSessions.count == 1)
        #expect(claudeSessions[0].title == "New")

        let secondScan = await store.scan(configurations: configs)
        #expect(secondScan.parsedFileCount == 0)
        #expect(secondScan.cacheHitCount >= 2)

        // Mutate sibling conversations/conv-aux.db -> must invalidate Antigravity cache entry even though transcript_full.jsonl is untouched
        try Data("v2-longer-content".utf8).write(to: siblingDb)
        let thirdScan = await store.scan(configurations: configs)
        #expect(thirdScan.parsedFileCount == 1)
    }

    @Test("PricingCatalog parses models.dev context limits, uses pre-sorted lookup, and populates RequestLogRecord contextFillRatio")
    func testPricingContextLimitsAndModelsDevParsing() throws {
        let json = """
        {
          "anthropic": {
            "models": {
              "claude-opus-4-6": {
                "name": "Claude Opus 4.6",
                "cost": { "input": 5.0, "output": 25.0, "cache_read": 0.5, "cache_write": 6.25 },
                "limit": { "context": 1000000, "output": 128000 }
              }
            }
          },
          "openai": {
            "models": {
              "gpt-5.4": {
                "name": "GPT-5.4",
                "cost": { "input": 2.5, "output": 15.0, "cache_read": 0.25 },
                "limit": { "context": 400000, "output": 128000 }
              }
            }
          }
        }
        """.data(using: .utf8)!

        let synced = try ModelsDevPricingClient.parseAPIJSON(json)
        #expect(synced.rates["claude-opus-4-6"]?.contextWindowTokens == 1_000_000)
        #expect(synced.rates["claude-opus-4-6"]?.maxOutputTokens == 128_000)
        #expect(synced.rates["gpt-5.4"]?.contextWindowTokens == 400_000)

        #expect(TokenFormatter.contextWindow(1_048_576) == "1M")
        #expect(TokenFormatter.contextWindow(400_000) == "400K")
        #expect(TokenFormatter.contextWindow(200_000) == "200K")

        // Custom rate without contextWindowTokens still resolves underlying context limit & obeys longest-pattern precedence
        var catalog = PricingCatalog(
            customRates: [
                "gpt-5": ModelRate(pattern: "gpt-5", displayName: "Short", inputPerMillion: 1, cacheReadPerMillion: 0.1, cacheWritePerMillion: 1, outputPerMillion: 2, source: .custom),
                "gpt-5.4": ModelRate(pattern: "gpt-5.4", displayName: "Longer", inputPerMillion: 9, cacheReadPerMillion: 0.9, cacheWritePerMillion: 9, outputPerMillion: 18, source: .custom)
            ],
            syncedRates: synced.rates
        )
        #expect(catalog.rate(for: "gpt-5.4-preview").displayName == "Longer")
        #expect(catalog.contextWindowLimit(for: "gpt-5.4-preview") == 400_000)
        catalog.customRates.removeAll()
        #expect(catalog.rate(for: "claude-opus-4-6").contextWindowTokens == 1_000_000)

        let now = Date()
        let ev = UsageEvent(
            id: "e1",
            timestamp: now,
            source: .codex,
            sessionId: "s1",
            model: "gpt-5.4",
            projectName: "Retoken",
            usage: TokenUsage(inputTokens: 20_000, cacheReadTokens: 180_000, cacheWriteTokens: 0, outputTokens: 2_000)
        )
        let session = SessionSummary(
            id: "codex:s1", sessionId: "s1", source: .codex, title: "Ctx test",
            projectName: "Retoken", filePath: "/tmp/s1", fileSize: 100,
            fileModifiedAt: now, startedAt: now, updatedAt: now,
            models: ["gpt-5.4"], primaryModel: "gpt-5.4",
            messageCount: 2, turnCount: 1, toolCallCount: 0,
            totalUsage: ev.usage, usageEvents: [ev]
        )
        let ledger = UsageAnalyticsEngine.buildRequestsLedger(sessions: [session], timeRange: .allTime, pricing: catalog, referenceDate: now)
        let rec = try #require(ledger.records.first)
        #expect(rec.contextWindowLimit == 400_000)
        #expect(abs((rec.contextFillRatio ?? 0) - 0.5) < 0.001)

        let csv = RequestsLedgerSnapshot.exportCSV(records: ledger.records, pricing: catalog)
        #expect(csv.contains("ContextLimit,ContextFillRate"))
        #expect(csv.contains(",400000,0.5000,"))

        // O(1) BudgetEvaluator overload matches exact thresholds
        let bSettings = BudgetSettings(isEnabled: true, dailyLimitUSD: 10, monthlyLimitUSD: 100, warningThreshold: 0.8)
        let bEval = BudgetEvaluator.evaluate(todayCostUSD: 8.5, monthCostUSD: 105.0, settings: bSettings)
        #expect(bEval.daily.level == .warning)
        #expect(bEval.monthly.level == .exceeded)
        #expect(bEval.overallLevel == .exceeded)
    }

    @Test("Codex rollout rate-limit parser tail-reads large files and falls back when rate_limits is near the beginning")
    func testCodexRolloutTailReadLargeFile() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("retoken-tail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let paddingLine = #"{"type":"response_item","payload":{"type":"message","text":""# + String(repeating: "x", count: 4096) + #""}}"#
        let paddingChunk = Array(repeating: paddingLine, count: 90).joined(separator: "\n") // > 360 KB

        // Case 1: old rate_limit at top, fresh rate_limit at tail (>360KB later) -> tail read gets 72%
        let tailFile = tmpDir.appendingPathComponent("rollout-tail.jsonl")
        let oldRL = #"{"timestamp":"2026-12-12T08:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"plan_type":"plus","primary":{"used_percent":12,"window_minutes":300,"resets_at":1797100000}}}}"#
        let newRL = #"{"timestamp":"2026-12-12T09:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"plan_type":"pro","primary":{"used_percent":72,"window_minutes":300,"resets_at":1797103600}}}}"#
        try [oldRL, paddingChunk, newRL].joined(separator: "\n").write(to: tailFile, atomically: true, encoding: .utf8)

        let parsedTail = try #require(QuotaPayloadParser.parseCodexRolloutRateLimits(atPath: tailFile.path))
        #expect(parsedTail.planTier == "Pro")
        #expect(parsedTail.windows.first?.usedPercent == 72)

        // Case 2: rate_limit ONLY at byte 0 followed by >360KB padding -> falls back cleanly to full scan
        let headOnlyFile = tmpDir.appendingPathComponent("rollout-head.jsonl")
        try [oldRL, paddingChunk].joined(separator: "\n").write(to: headOnlyFile, atomically: true, encoding: .utf8)

        let parsedFallback = try #require(QuotaPayloadParser.parseCodexRolloutRateLimits(atPath: headOnlyFile.path))
        #expect(parsedFallback.planTier == "Plus")
        #expect(parsedFallback.windows.first?.usedPercent == 12)
    }

    @Test("SessionReaderModel groups turns, extracts changed files across tools/apply_patch, and detects context compaction")
    func testSessionReaderModelAndContextTrajectory() throws {
        let now = Date()
        let messages: [TranscriptMessage] = [
            TranscriptMessage(id: "u1", role: .user, timestamp: now, text: "Refactor AppState and add tests"),
            TranscriptMessage(
                id: "a1",
                role: .assistant,
                timestamp: now.addingTimeInterval(2),
                model: "claude-sonnet-4-6",
                thinking: "Let me inspect AppState first.",
                toolCalls: [
                    ToolCallItem(id: "tc1", name: "edit_file", argumentsPreview: "AppState.swift", rawArguments: #"{"Path":"/Users/dev/Retoken/Sources/AppState.swift"}"#),
                    ToolCallItem(id: "tc2", name: "apply_patch", argumentsPreview: "patch", rawArguments: "*** Begin Patch\n*** Update File: Sources/Models.swift\n*** Add File: Tests/NewTest.swift\n*** End Patch")
                ],
                usage: TokenUsage(inputTokens: 5_000, cacheReadTokens: 45_000, outputTokens: 300)
            ),
            TranscriptMessage(
                id: "t1",
                role: .tool,
                timestamp: now.addingTimeInterval(3),
                toolResult: ToolResultItem(toolName: "swift_test", output: "compile error", isError: true)
            ),
            TranscriptMessage(
                id: "a2",
                role: .assistant,
                timestamp: now.addingTimeInterval(5),
                model: "claude-sonnet-4-6",
                text: "Done! Refactored AppState and updated tests.",
                toolCalls: [
                    ToolCallItem(id: "tc3", name: "Edit", argumentsPreview: "AppState.swift", rawArguments: #"{"file_path":"/Users/dev/Retoken/Sources/AppState.swift"}"#)
                ],
                usage: TokenUsage(inputTokens: 2_000, cacheReadTokens: 50_000, outputTokens: 400)
            ),
            TranscriptMessage(id: "u2", role: .user, timestamp: now.addingTimeInterval(15), text: "Looks great, ship it"),
            TranscriptMessage(id: "a3", role: .assistant, timestamp: now.addingTimeInterval(18), model: "claude-sonnet-4-6", text: "Shipped!")
        ]

        let reader = SessionReaderModel.build(from: messages, projectPath: "/Users/dev/Retoken")
        #expect(reader.turns.count == 2)
        #expect(reader.outline.count == 2)
        #expect(reader.turns[0].summary.thinkingCount == 1)
        #expect(reader.turns[0].summary.toolCallCount == 3)
        #expect(reader.turns[0].summary.errorCount == 1)
        #expect(reader.turns[0].finalAssistantMessage?.id == "a2")
        #expect(reader.turns[0].copyableQAMarkdown().contains("Refactor AppState"))
        #expect(reader.turns[0].copyableQAMarkdown().contains("Done! Refactored AppState"))

        // Changed files deduplicated with editCount sorted descending (AppState.swift touched twice)
        #expect(reader.changedFiles.count == 3)
        #expect(reader.changedFiles[0].fileName == "AppState.swift")
        #expect(reader.changedFiles[0].editCount == 2)
        #expect(reader.changedFiles[0].displayPath == "Sources/AppState.swift")
        let names = Set(reader.changedFiles.map(\.fileName))
        #expect(names.contains("Models.swift"))
        #expect(names.contains("NewTest.swift"))

        // Context trajectory & compaction drop detection (>35% drop after >=20K input)
        let events = [
            UsageEvent(id: "e1", timestamp: now, source: .claudeCode, sessionId: "s", model: "claude-sonnet-4-6", projectName: "Retoken", usage: TokenUsage(inputTokens: 10_000, cacheReadTokens: 50_000, outputTokens: 500)),
            UsageEvent(id: "e2", timestamp: now.addingTimeInterval(10), source: .claudeCode, sessionId: "s", model: "claude-sonnet-4-6", projectName: "Retoken", usage: TokenUsage(inputTokens: 15_000, cacheReadTokens: 125_000, outputTokens: 800)),
            UsageEvent(id: "e3", timestamp: now.addingTimeInterval(20), source: .claudeCode, sessionId: "s", model: "claude-sonnet-4-6", projectName: "Retoken", usage: TokenUsage(inputTokens: 8_000, cacheReadTokens: 32_000, outputTokens: 400))
        ]
        let summary = SessionSummary(
            id: "cc:s", sessionId: "s", source: .claudeCode, title: "Compact",
            projectName: "Retoken", filePath: "/tmp/s", fileSize: 100,
            fileModifiedAt: now, startedAt: now, updatedAt: now,
            models: ["claude-sonnet-4-6"], primaryModel: "claude-sonnet-4-6",
            messageCount: 6, turnCount: 3, toolCallCount: 3,
            totalUsage: events.reduce(.zero) { $0 + $1.usage }, usageEvents: events
        )
        let traj = SessionContextTrajectory.build(from: summary, pricing: .defaultCatalog)
        #expect(traj.points.count == 3)
        #expect(traj.primaryContextLimit == 200_000)
        #expect(traj.peakInputTokens == 140_000)
        #expect(abs((traj.peakFillRatio ?? 0) - 0.70) < 0.001)
        #expect(traj.compactionCount == 1)
        #expect(traj.points[2].isCompactionDrop == true)
    }

    @Test("QuotaPayloadParser decodes agy Keychain payloads (JSON, go-keyring-base64, hex) and direct quota responses")
    func testAgyKeychainPayloadAndDirectQuotaParsing() throws {
        let now = try #require(QuotaPayloadParser.parseRFC3339Flexible("2026-12-12T10:00:00Z"))
        let plainJSON = """
        {"token":{"access_token":"ya29.test-token","token_type":"Bearer","expiry":"2026-12-12T11:00:00.123456789Z"},"auth_method":"consumer","id_token_email":"dev@example.com"}
        """

        // 1. Plain JSON with 9-digit nanosecond Go RFC3339 timestamp
        let slot1 = try #require(QuotaPayloadParser.decodeAgyKeychainPayload(plainJSON))
        #expect(slot1.accessToken == "ya29.test-token")
        #expect(slot1.email == "dev@example.com")
        #expect(slot1.isFresh(at: now) == true)
        #expect(slot1.isFresh(at: now.addingTimeInterval(3580), minimumRemainingSeconds: 60) == false)

        // 2. go-keyring-base64: prefix
        let b64 = "go-keyring-base64:" + Data(plainJSON.utf8).base64EncodedString()
        let slot2 = try #require(QuotaPayloadParser.decodeAgyKeychainPayload(b64))
        #expect(slot2.accessToken == "ya29.test-token")
        #expect(slot2.email == "dev@example.com")

        // 3. Hex-encoded output from `/usr/bin/security -w` wrapping go-keyring-base64
        let hex = Data(b64.utf8).map { String(format: "%02x", $0) }.joined()
        let slot3 = try #require(QuotaPayloadParser.decodeAgyKeychainPayload(hex))
        #expect(slot3.accessToken == "ya29.test-token")
        #expect(slot3.email == "dev@example.com")

        // 4. Direct retrieveUserQuotaSummary + loadCodeAssist response (including proto3 omitted 0.0 remainingFraction)
        let quotaData = """
        {
          "groups": [
            {
              "displayName": "Gemini Pro Models",
              "buckets": [
                { "bucketId": "g-week", "window": "WEEKLY", "resetTime": "2026-12-19T00:00:00Z", "remainingFraction": 0.85 },
                { "bucketId": "g-5h", "window": "FIVE_HOUR", "resetTime": "2026-12-12T14:30:00.500000000Z", "remainingFraction": 0.40 }
              ]
            },
            {
              "displayName": "Claude and GPT Models",
              "buckets": [
                { "bucketId": "cg-5h", "window": "FIVE_HOUR", "resetTime": "2026-12-12T13:00:00Z" }
              ]
            }
          ]
        }
        """.data(using: .utf8)!
        let assistData = """
        {
          "currentTier": { "id": "free", "name": "Free" },
          "paidTier": { "id": "google_ai_ultra", "name": "Google AI Ultra" }
        }
        """.data(using: .utf8)!

        let parsed = try #require(
            QuotaPayloadParser.parseAgyDirectQuotaResponse(
                quotaData: quotaData,
                loadCodeAssistData: assistData,
                fallbackEmail: "dev@example.com",
                now: now
            )
        )
        #expect(parsed.accountLabel == "dev@example.com")
        #expect(parsed.planTier == "AI Ultra")
        #expect(parsed.windows.count == 3)
        // 5h ordered before weekly inside Gemini Pro group
        #expect(parsed.windows[0].id == "g-5h")
        #expect(abs(parsed.windows[0].usedPercent - 60.0) < 0.01)
        #expect(parsed.windows[1].id == "g-week")
        #expect(abs(parsed.windows[1].usedPercent - 15.0) < 0.01)
        // Omitted remainingFraction in proto3 treated as exhausted (100% used)
        #expect(parsed.windows[2].id == "cg-5h")
        #expect(abs(parsed.windows[2].usedPercent - 100.0) < 0.01)

        // Distinguish Google AI Ultra 5x (`g1-ultra-lite-tier`) vs 20x (`g1-ultra-tier`) vs AI Pro (`g1-pro-tier`)
        let ultra5xAssist = """
        {
          "currentTier": { "id": "free-tier", "name": "Antigravity" },
          "paidTier": {
            "id": "g1-ultra-lite-tier",
            "name": "Google AI Ultra",
            "upgradeSubscriptionText": "You can upgrade to a higher Google AI Ultra plan to receive the highest rate limits."
          }
        }
        """.data(using: .utf8)!
        let parsed5x = try #require(
            QuotaPayloadParser.parseAgyDirectQuotaResponse(quotaData: quotaData, loadCodeAssistData: ultra5xAssist, now: now)
        )
        #expect(parsed5x.planTier == "AI Ultra 5x")

        let ultra20xAssist = """
        {
          "currentTier": { "id": "free-tier", "name": "Antigravity" },
          "paidTier": { "id": "g1-ultra-tier", "name": "Google AI Ultra" }
        }
        """.data(using: .utf8)!
        let parsed20x = try #require(
            QuotaPayloadParser.parseAgyDirectQuotaResponse(quotaData: quotaData, loadCodeAssistData: ultra20xAssist, now: now)
        )
        #expect(parsed20x.planTier == "AI Ultra 20x")
        #expect(QuotaPayloadParser.normalizePlanTier("g1-pro-tier") == "AI Pro")
        #expect(QuotaPayloadParser.normalizePlanTier("google_ai_ultra_5x") == "AI Ultra 5x")
        #expect(QuotaPayloadParser.normalizePlanTier("google_ai_ultra_20x") == "AI Ultra 20x")
    }

    @Test("Synced models.dev rates beat built-in rates for suffixed models while preserving longer pattern specificity")
    func testSyncedPricingBeatsBuiltInForSuffixedModelsAndRespectsSpecificity() {
        let synced: [String: ModelRate] = [
            "gemini-4-neon": ModelRate(
                pattern: "gemini-4-neon",
                displayName: "Gemini 4 Neon (Live)",
                provider: .google,
                inputPerMillion: 3.5,
                cacheReadPerMillion: 0.12,
                cacheWritePerMillion: 3.5,
                outputPerMillion: 16.0,
                source: .modelsDev
            ),
            "gemini-4-hydrogen": ModelRate(
                pattern: "gemini-4-hydrogen",
                displayName: "Gemini 4 Hydrogen (Live)",
                provider: .google,
                inputPerMillion: 1.4,
                cacheReadPerMillion: 0.07,
                cacheWritePerMillion: 1.4,
                outputPerMillion: 7.0,
                source: .modelsDev
            ),
            "claude-opus-5-5": ModelRate(
                pattern: "claude-opus-5-5",
                displayName: "Claude Opus 5.5 (Live)",
                provider: .anthropic,
                inputPerMillion: 4.2,
                cacheReadPerMillion: 0.21,
                cacheWritePerMillion: 5.25,
                outputPerMillion: 21.0,
                source: .modelsDev
            ),
            "claude-sonnet-4-6": ModelRate(
                pattern: "claude-sonnet-4-6",
                displayName: "Claude Sonnet 4.6 (Live)",
                provider: .anthropic,
                inputPerMillion: 2.8,
                cacheReadPerMillion: 0.28,
                cacheWritePerMillion: 3.5,
                outputPerMillion: 14.0,
                source: .modelsDev
            ),
            "gpt-5": ModelRate(
                pattern: "gpt-5",
                displayName: "GPT-5 (Live)",
                provider: .openai,
                inputPerMillion: 1.25,
                cacheReadPerMillion: 0.125,
                cacheWritePerMillion: 1.25,
                outputPerMillion: 10.0,
                source: .modelsDev
            )
        ]

        var catalog = PricingCatalog(syncedRates: synced)

        // Effort/tier suffixes must match synced models.dev rates, never shadowed by builtInRates
        let neon = catalog.rate(for: "gemini-4-neon-xhigh")
        #expect(neon.source == .modelsDev)
        #expect(abs(neon.inputPerMillion - 3.5) < 0.0001)
        #expect(abs(neon.cacheReadPerMillion - 0.12) < 0.0001)

        let hydrogen = catalog.rate(for: "gemini-4-hydrogen-tiered-high")
        #expect(hydrogen.source == .modelsDev)
        #expect(abs(hydrogen.inputPerMillion - 1.4) < 0.0001)

        let opus55 = catalog.rate(for: "claude-opus-5-5-high")
        #expect(opus55.source == .modelsDev)
        #expect(abs(opus55.inputPerMillion - 4.2) < 0.0001)

        // Dated snapshot suffix must also prefer synced models.dev over equal-length built-in rule
        let sonnetDated = catalog.rate(for: "claude-sonnet-4-6-20260515")
        #expect(sonnetDated.source == .modelsDev)
        #expect(abs(sonnetDated.inputPerMillion - 2.8) < 0.0001)

        // Longer, more specific built-in rule (`gpt-5.3-codex`) must still beat shorter synced rule (`gpt-5`)
        let codex = catalog.rate(for: "gpt-5.3-codex")
        #expect(codex.source == .builtIn)
        #expect(codex.pattern == "gpt-5.3-codex")

        // Custom override still takes top priority
        catalog.customRates["gemini-4-neon"] = ModelRate(
            pattern: "gemini-4-neon",
            displayName: "Custom Neon",
            inputPerMillion: 9.0,
            cacheReadPerMillion: 0.9,
            cacheWritePerMillion: 9.0,
            outputPerMillion: 30.0,
            source: .custom
        )
        #expect(catalog.rate(for: "gemini-4-neon-xhigh").source == .custom)
        #expect(abs(catalog.rate(for: "gemini-4-neon-xhigh").inputPerMillion - 9.0) < 0.0001)
    }

    @Test("AntigravityParser parses DB-only step_type=23 usage and UsageAnalytics deduplicates forked responseIds across sessions")
    func testAntigravityDBOnlyStepsAndCrossSessionResponseDedup() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        func encodeVarint(_ value: UInt64) -> [UInt8] {
            var v = value
            var out: [UInt8] = []
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                out.append(byte)
            } while v != 0
            return out
        }
        func fieldVarint(_ field: Int, _ val: UInt64) -> [UInt8] {
            encodeVarint(UInt64((field << 3) | 0)) + encodeVarint(val)
        }
        func fieldBytes(_ field: Int, _ payload: [UInt8]) -> [UInt8] {
            encodeVarint(UInt64((field << 3) | 2)) + encodeVarint(UInt64(payload.count)) + payload
        }
        func timestampBlob(seconds: UInt64, nanos: UInt64 = 0) -> [UInt8] {
            fieldVarint(1, seconds) + fieldVarint(2, nanos)
        }
        func buildStepMeta(
            startSec: UInt64,
            firstOffsetSec: UInt64? = nil,
            endOffsetSec: UInt64? = nil,
            modelEnum: UInt64 = 1535,
            input: UInt64,
            output: UInt64,
            cacheRead: UInt64,
            reasoning: UInt64 = 0,
            responseId: String
        ) -> Data {
            var usageSub = fieldVarint(1, modelEnum)
                + fieldVarint(2, input)
                + fieldVarint(3, output)
                + fieldVarint(5, cacheRead)
                + fieldBytes(7, Array(responseId.utf8))
            if reasoning > 0 {
                usageSub += fieldVarint(9, reasoning)
            }
            var blob = fieldBytes(1, timestampBlob(seconds: startSec))
            if let fo = firstOffsetSec {
                blob += fieldBytes(6, timestampBlob(seconds: startSec + fo))
            }
            if let eo = endOffsetSec {
                blob += fieldBytes(7, timestampBlob(seconds: startSec + eo))
            }
            blob += fieldBytes(9, usageSub)
            return Data(blob)
        }
        func writeConvDB(at dbPath: String, rows: [(idx: Int, stepType: Int, status: Int, meta: Data)], genRows: [(idx: Int, data: Data)] = []) throws {
            var db: OpaquePointer?
            #expect(sqlite3_open(dbPath, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            let schema = """
            CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER NOT NULL DEFAULT 0, status INTEGER NOT NULL DEFAULT 0, metadata BLOB);
            CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);
            """
            #expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)

            var stmt: OpaquePointer?
            #expect(sqlite3_prepare_v2(db, "INSERT INTO steps (idx, step_type, status, metadata) VALUES (?, ?, ?, ?)", -1, &stmt, nil) == SQLITE_OK)
            for row in rows {
                sqlite3_reset(stmt)
                sqlite3_bind_int64(stmt, 1, Int64(row.idx))
                sqlite3_bind_int64(stmt, 2, Int64(row.stepType))
                sqlite3_bind_int64(stmt, 3, Int64(row.status))
                row.meta.withUnsafeBytes { ptr in
                    _ = sqlite3_bind_blob(stmt, 4, ptr.baseAddress, Int32(row.meta.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }
                #expect(sqlite3_step(stmt) == SQLITE_DONE)
            }
            sqlite3_finalize(stmt)

            if !genRows.isEmpty {
                var gStmt: OpaquePointer?
                #expect(sqlite3_prepare_v2(db, "INSERT INTO gen_metadata (idx, data) VALUES (?, ?)", -1, &gStmt, nil) == SQLITE_OK)
                for row in genRows {
                    sqlite3_reset(gStmt)
                    sqlite3_bind_int64(gStmt, 1, Int64(row.idx))
                    row.data.withUnsafeBytes { ptr in
                        _ = sqlite3_bind_blob(gStmt, 2, ptr.baseAddress, Int32(row.data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    }
                    #expect(sqlite3_step(gStmt) == SQLITE_DONE)
                }
                sqlite3_finalize(gStmt)
            }
        }

        let agRoot = root.appendingPathComponent("ag", isDirectory: true)
        let brainDir = agRoot.appendingPathComponent("brain", isDirectory: true)
        let convsDir = agRoot.appendingPathComponent("conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: convsDir, withIntermediateDirectories: true)

        let baseSec: UInt64 = 1_796_990_000
        let sharedMeta = buildStepMeta(
            startSec: baseSec, firstOffsetSec: 5, endOffsetSec: 8,
            modelEnum: 1535, input: 3_000, output: 400, cacheRead: 100_000, reasoning: 100,
            responseId: "resp_shared_fork_01"
        )
        let compactionMeta = buildStepMeta(
            startSec: baseSec + 60, firstOffsetSec: nil, endOffsetSec: nil,
            modelEnum: 1535, input: 10_000, output: 5_000, cacheRead: 400_000, reasoning: 200,
            responseId: "resp_compaction_23"
        )
        let forkOnlyMeta = buildStepMeta(
            startSec: baseSec + 120, firstOffsetSec: 4, endOffsetSec: 7,
            modelEnum: 1535, input: 2_000, output: 300, cacheRead: 120_000, reasoning: 50,
            responseId: "resp_fork_only_02"
        )
        // Decoy gen_metadata row at idx=2 must NOT stamp bogus TTFT/duration onto step_type=23
        let decoyGen = Data(fieldBytes(1, fieldBytes(11, timestampBlob(seconds: 9)) + fieldBytes(12, timestampBlob(seconds: 3))))

        // Parent conversation: step 1 (planner in JSONL) + step 2 (DB-only step_type=23 compaction)
        let parentLogs = brainDir.appendingPathComponent("conv-parent/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: parentLogs, withIntermediateDirectories: true)
        let parentJSONL = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-11T10:00:00Z","content":"Parent task"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T10:00:05Z","model":"gemini-4-neon-xhigh","input_tokens":3000,"cache_read_tokens":100000,"output_tokens":400,"content":"Working"}"#
        ].joined(separator: "\n")
        try parentJSONL.write(to: parentLogs.appendingPathComponent("transcript_full.jsonl"), atomically: true, encoding: .utf8)
        try writeConvDB(
            at: convsDir.appendingPathComponent("conv-parent.db").path,
            rows: [
                (1, 15, 3, sharedMeta),
                (2, 23, 3, compactionMeta)
            ],
            genRows: [(2, decoyGen)]
        )

        // Forked conversation: repeats step 1 (same responseId) + adds step 3 (unique to fork)
        let forkLogs = brainDir.appendingPathComponent("conv-fork/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: forkLogs, withIntermediateDirectories: true)
        let forkJSONL = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-11T10:00:01Z","content":"Fork task"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T10:00:05Z","model":"gemini-4-neon-xhigh","input_tokens":3000,"cache_read_tokens":100000,"output_tokens":400,"content":"Working"}"#,
            #"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T10:02:00Z","model":"gemini-4-neon-xhigh","input_tokens":2000,"cache_read_tokens":120000,"output_tokens":300,"content":"Fork continuation"}"#
        ].joined(separator: "\n")
        try forkJSONL.write(to: forkLogs.appendingPathComponent("transcript_full.jsonl"), atomically: true, encoding: .utf8)
        try writeConvDB(
            at: convsDir.appendingPathComponent("conv-fork.db").path,
            rows: [
                (1, 15, 3, sharedMeta),
                (3, 15, 3, forkOnlyMeta)
            ]
        )

        let parser = AntigravityParser()
        let discovered = parser.discoverSessionFiles(in: [brainDir.path])
        #expect(discovered.count == 2)

        let summaries = try discovered.compactMap { try parser.parseSummary(file: $0) }
        let parent = try #require(summaries.first { $0.sessionId == "conv-parent" })
        let fork = try #require(summaries.first { $0.sessionId == "conv-fork" })

        // Parent includes both planner step (1) and DB-only compaction step (2)
        #expect(parent.usageEvents.count == 2)
        let compactionEv = try #require(parent.usageEvents.first { $0.responseId == "resp_compaction_23" })
        #expect(compactionEv.model == "gemini-4-neon-xhigh")
        #expect(compactionEv.usage.inputTokens == 10_000)
        #expect(compactionEv.usage.cacheReadTokens == 400_000)
        #expect(compactionEv.usage.outputTokens == 5_000)
        #expect(compactionEv.ttftSeconds == nil)
        #expect(compactionEv.durationSeconds == nil)

        // Fork has its 2 local events (1 shared + 1 unique)
        #expect(fork.usageEvents.count == 2)
        #expect(fork.usageEvents.first?.responseId == "resp_shared_fork_01")

        // Cross-session analytics & ledger must deduplicate `resp_shared_fork_01` regardless of array order -> 3 unique turns
        let refDate = Date(timeIntervalSince1970: Double(baseSec + 300))
        let snapAB = UsageAnalyticsEngine.compute(sessions: [parent, fork], timeRange: .allTime, pricing: .defaultCatalog, referenceDate: refDate)
        let snapBA = UsageAnalyticsEngine.compute(sessions: [fork, parent], timeRange: .allTime, pricing: .defaultCatalog, referenceDate: refDate)
        #expect(snapAB.turnCount == 3)
        #expect(snapBA.turnCount == 3)
        #expect(snapAB.totalUsage.inputTokens == 15_000)
        #expect(snapAB.totalUsage.cacheReadTokens == 620_000)
        #expect(snapAB.totalUsage.outputTokens == 5_700)
        #expect(snapAB.totalUsage == snapBA.totalUsage)

        let ledgerAB = UsageAnalyticsEngine.buildRequestsLedger(sessions: [parent, fork], timeRange: .allTime, pricing: .defaultCatalog, referenceDate: refDate)
        let ledgerBA = UsageAnalyticsEngine.buildRequestsLedger(sessions: [fork, parent], timeRange: .allTime, pricing: .defaultCatalog, referenceDate: refDate)
        #expect(ledgerAB.records.count == 3)
        #expect(ledgerBA.records.count == 3)
        #expect(ledgerAB.totalUsage == snapAB.totalUsage)
        #expect(abs(ledgerAB.totalCostUSD - snapAB.totalCostUSD) < 0.0001)
        // Shared response is deterministically owned by parent (earlier startedAt)
        let sharedRec = try #require(ledgerBA.records.first { $0.usage.cacheReadTokens == 100_000 })
        #expect(sharedRec.sessionId == "conv-parent")

        // Quota matched window tokens must also deduplicate shared responses
        let win = QuotaWindow(
            id: "gemini-5h",
            label: "Gemini Pro Models · 5h",
            usedPercent: 10,
            windowMinutes: 300,
            resetsAt: refDate.addingTimeInterval(3600),
            isModelPool: true
        )
        let matched = QuotaForecastEngine.computeMatchedWindowTokens(
            for: .antigravity,
            windows: [win],
            sessions: [fork, parent],
            now: refDate
        )
        #expect(matched["gemini-5h"] == 15_000 + 620_000 + 5_700)
    }

    @Test("AppStoragePaths migrates legacy Retoken files to Toki preserving 0600 permissions without overwriting existing files")
    func testLegacyRetokenToTokiMigrationPreservesFilesAndPermissions() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let appSupportBase = tmp.appendingPathComponent("AppSupport", isDirectory: true)
        let cachesBase = tmp.appendingPathComponent("Caches", isDirectory: true)

        let legacyAS = appSupportBase.appendingPathComponent("Retoken", isDirectory: true)
        let legacyQuotas = legacyAS.appendingPathComponent("quotas", isDirectory: true)
        let legacyCaches = cachesBase.appendingPathComponent("Retoken", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyQuotas, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyCaches, withIntermediateDirectories: true)

        let legacyToken = legacyAS.appendingPathComponent("github-token")
        try "ghp_legacy_secret".write(to: legacyToken, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: legacyToken.path)

        let legacyPricing = legacyAS.appendingPathComponent("models-dev-pricing-v2.json")
        try #"{"rates":{}}"#.write(to: legacyPricing, atomically: true, encoding: .utf8)

        let legacyQuotaFile = legacyQuotas.appendingPathComponent("claude_code-statusline.json")
        try #"{"ok":true}"#.write(to: legacyQuotaFile, atomically: true, encoding: .utf8)

        let legacyFX = legacyCaches.appendingPathComponent("exchange-rate-v1.json")
        try #"{"usdToCny":7.1}"#.write(to: legacyFX, atomically: true, encoding: .utf8)

        let legacyOldIndex = legacyCaches.appendingPathComponent("session-index-v2.json")
        try #"{"version":6,"entries":{}}"#.write(to: legacyOldIndex, atomically: true, encoding: .utf8)

        // Pre-create one file in Toki to verify migration never clobbers newer user data
        let tokiAS = appSupportBase.appendingPathComponent("Toki", isDirectory: true)
        try FileManager.default.createDirectory(at: tokiAS, withIntermediateDirectories: true)
        let existingPricing = tokiAS.appendingPathComponent("models-dev-pricing-v2.json")
        try #"{"rates":{"kept":true}}"#.write(to: existingPricing, atomically: true, encoding: .utf8)

        let copied = AppStoragePaths.migrateLegacyDirectoriesIfNeeded(appSupportBase: appSupportBase, cachesBase: cachesBase)
        #expect(copied == 3) // github-token + claude_code-statusline.json + exchange-rate-v1.json

        let migratedToken = tokiAS.appendingPathComponent("github-token")
        #expect(try String(contentsOf: migratedToken, encoding: .utf8) == "ghp_legacy_secret")
        let tokenPerms = (try FileManager.default.attributesOfItem(atPath: migratedToken.path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(tokenPerms == 0o600)

        // Existing destination file preserved intact
        #expect(try String(contentsOf: existingPricing, encoding: .utf8) == #"{"rates":{"kept":true}}"#)
        // Obsolete JSON session index skipped
        let tokiCaches = cachesBase.appendingPathComponent("Toki", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: tokiCaches.appendingPathComponent("session-index-v2.json").path))
        #expect(FileManager.default.fileExists(atPath: tokiCaches.appendingPathComponent("exchange-rate-v1.json").path))
        // Legacy source files remain untouched for safe rollback
        #expect(FileManager.default.fileExists(atPath: legacyToken.path))

        // Second run is a clean idempotent no-op
        #expect(AppStoragePaths.migrateLegacyDirectoriesIfNeeded(appSupportBase: appSupportBase, cachesBase: cachesBase) == 0)
    }

    @Test("Single-pass computeDashboardBundle matches individual compute calls and SessionIndexStore persists binary plist")
    func testSinglePassDashboardBundleParityAndBinaryPlistCache() async throws {
        let now = Date()
        var sessions = SampleDataGenerator.generateSessions(referenceDate: now)
        // Add a forked duplicate event to verify dedup parity across all horizons and calendar-month cost
        if let firstAG = sessions.first(where: { $0.source == .antigravity }),
           let firstEv = firstAG.usageEvents.first {
            let sharedEv = UsageEvent(
                id: "dup-fork-1",
                timestamp: firstEv.timestamp,
                source: .antigravity,
                sessionId: "forked-ag",
                model: firstEv.model,
                projectName: firstEv.projectName,
                usage: firstEv.usage,
                responseId: "shared_rid_999"
            )
            var patchedFirst = firstAG
            patchedFirst.usageEvents[0].responseId = "shared_rid_999"
            sessions[sessions.firstIndex(where: { $0.id == firstAG.id })!] = patchedFirst
            sessions.append(
                SessionSummary(
                    id: "antigravity:forked-ag",
                    sessionId: "forked-ag",
                    source: .antigravity,
                    title: "Forked Copy",
                    projectName: firstAG.projectName,
                    filePath: "/tmp/forked.jsonl",
                    fileSize: 128,
                    fileModifiedAt: now,
                    startedAt: firstAG.startedAt.addingTimeInterval(30),
                    updatedAt: now,
                    models: firstAG.models,
                    primaryModel: firstAG.primaryModel,
                    messageCount: 2,
                    turnCount: 1,
                    toolCallCount: 0,
                    totalUsage: sharedEv.usage,
                    usageEvents: [sharedEv]
                )
            )
        }

        let catalog = PricingCatalog.defaultCatalog
        let bundle = UsageAnalyticsEngine.computeDashboardBundle(
            sessions: sessions,
            activeRange: .last30Days,
            sourceFilter: .antigravity,
            pricing: catalog,
            referenceDate: now,
            heatmapWeeks: 52
        )

        let expectedToday = UsageAnalyticsEngine.compute(sessions: sessions, timeRange: .today, sourceFilter: nil, pricing: catalog, referenceDate: now, heatmapWeeks: 0)
        let expected7d = UsageAnalyticsEngine.compute(sessions: sessions, timeRange: .last7Days, sourceFilter: nil, pricing: catalog, referenceDate: now, heatmapWeeks: 0)
        let expected30d = UsageAnalyticsEngine.compute(sessions: sessions, timeRange: .last30Days, sourceFilter: nil, pricing: catalog, referenceDate: now, heatmapWeeks: 52)
        let expectedAll = UsageAnalyticsEngine.compute(sessions: sessions, timeRange: .allTime, sourceFilter: nil, pricing: catalog, referenceDate: now, heatmapWeeks: 0)
        let expectedFiltered = UsageAnalyticsEngine.compute(sessions: sessions, timeRange: .last30Days, sourceFilter: .antigravity, pricing: catalog, referenceDate: now, heatmapWeeks: 0)
        let expectedCosts = UsageAnalyticsEngine.computeSessionCosts(sessions: sessions, pricing: catalog)
        let expectedMonthCost = BudgetEvaluator.calendarMonthCostUSD(sessions: sessions, pricing: catalog, referenceDate: now)

        #expect(bundle.today.totalUsage == expectedToday.totalUsage)
        #expect(abs(bundle.today.totalCostUSD - expectedToday.totalCostUSD) < 0.0001)
        #expect(bundle.today.hourlySeries == expectedToday.hourlySeries)

        #expect(bundle.last7Days.totalUsage == expected7d.totalUsage)
        #expect(abs(bundle.last7Days.totalCostUSD - expected7d.totalCostUSD) < 0.0001)

        #expect(bundle.last30Days.totalUsage == expected30d.totalUsage)
        #expect(abs(bundle.last30Days.totalCostUSD - expected30d.totalCostUSD) < 0.0001)
        #expect(bundle.last30Days.heatmapCells == expected30d.heatmapCells)

        #expect(bundle.allTime.totalUsage == expectedAll.totalUsage)
        #expect(abs(bundle.allTime.totalCostUSD - expectedAll.totalCostUSD) < 0.0001)

        let filtered = try #require(bundle.filtered)
        #expect(filtered.totalUsage == expectedFiltered.totalUsage)
        #expect(abs(filtered.totalCostUSD - expectedFiltered.totalCostUSD) < 0.0001)

        #expect(bundle.sessionCostsUSD.count == expectedCosts.count)
        for (k, v) in expectedCosts {
            #expect(abs((bundle.sessionCostsUSD[k] ?? -1) - v) < 0.0001)
        }
        #expect(abs(bundle.calendarMonthCostUSD - expectedMonthCost) < 0.0001)

        // Verify SessionIndexStore persists binary PropertyList (`bplist00`) and reloads seamlessly
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let claudeProj = tmp.appendingPathComponent("claude/-Users-dev-Toki", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let logFile = claudeProj.appendingPathComponent("s1.jsonl")
        try #"{"type":"assistant","sessionId":"s1","timestamp":"2026-12-12T10:00:00Z","message":{"id":"m1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"Hi"}],"usage":{"input_tokens":500,"output_tokens":100}}}"#
            .write(to: logFile, atomically: true, encoding: .utf8)

        let cacheURL = tmp.appendingPathComponent("session-index-v3.plist")
        let cfg = [SourceConfiguration(source: .claudeCode, isEnabled: true, customPaths: [tmp.appendingPathComponent("claude").path])]
        let store1 = SessionIndexStore(cacheURL: cacheURL)
        let first = await store1.scan(configurations: cfg)
        #expect(first.parsedFileCount == 1)

        let rawCache = try Data(contentsOf: cacheURL)
        #expect(String(data: rawCache.prefix(6), encoding: .ascii) == "bplist")

        let store2 = SessionIndexStore(cacheURL: cacheURL)
        let second = await store2.scan(configurations: cfg)
        #expect(second.parsedFileCount == 0)
        #expect(second.cacheHitCount == 1)
        #expect(second.sessions.first?.totalUsage.inputTokens == 500)
    }

    @Test("QuotaForecastEngine tracks exact 7-day cycle usage, isolates pools, backfills historical cycles, and predicts total quota across calibration modes")
    func testQuotaCycleUsageAndTotalCapacityPrediction() throws {
        let now = Date(timeIntervalSince1970: 1_765_700_000)
        let resetsAt = now.addingTimeInterval(3 * 86400) // 4 days elapsed in a 7-day cycle
        let cycleStart = resetsAt.addingTimeInterval(-7 * 86400)
        let catalog = PricingCatalog.defaultCatalog

        let claudeWeekly = QuotaWindow(
            id: "claude-weekly",
            label: "Claude / GPT · 7 天",
            usedPercent: 25,
            windowMinutes: 10080,
            resetsAt: resetsAt,
            isModelPool: true
        )
        let geminiWeekly = QuotaWindow(
            id: "gemini-weekly",
            label: "Gemini · 7 天",
            usedPercent: 10,
            windowMinutes: 10080,
            resetsAt: resetsAt,
            isModelPool: true
        )

        // Build events:
        // - 2 in-cycle Claude events + 1 forked duplicate responseId (must be deduped!)
        // - 1 in-cycle Gemini event (must stay isolated to gemini-weekly!)
        // - 1 previous-cycle Claude event (must be excluded from current cycle AND backfilled into historicalCycles!)
        let claudeUsage1 = TokenUsage(inputTokens: 1_000_000, cacheReadTokens: 10_000_000, cacheWriteTokens: 0, outputTokens: 200_000)
        let claudeUsage2 = TokenUsage(inputTokens: 500_000, cacheReadTokens: 5_000_000, cacheWriteTokens: 0, outputTokens: 100_000)
        let geminiUsage = TokenUsage(inputTokens: 800_000, cacheReadTokens: 2_000_000, cacheWriteTokens: 0, outputTokens: 100_000)
        let prevCycleUsage = TokenUsage(inputTokens: 2_000_000, cacheReadTokens: 20_000_000, cacheWriteTokens: 0, outputTokens: 400_000)

        let evClaude1 = UsageEvent(id: "e1", timestamp: cycleStart.addingTimeInterval(86400), source: .antigravity, sessionId: "s1", model: "claude-opus-4-6", projectName: "Toki", usage: claudeUsage1, responseId: "rid-c1")
        let evClaude2 = UsageEvent(id: "e2", timestamp: cycleStart.addingTimeInterval(2 * 86400), source: .antigravity, sessionId: "s1", model: "claude-sonnet-4-6", projectName: "Toki", usage: claudeUsage2, responseId: "rid-c2")
        let evClaudeDup = UsageEvent(id: "e3", timestamp: cycleStart.addingTimeInterval(86400 + 5), source: .antigravity, sessionId: "s2", model: "claude-opus-4-6", projectName: "Toki", usage: claudeUsage1, responseId: "rid-c1")
        let evGemini = UsageEvent(id: "e4", timestamp: cycleStart.addingTimeInterval(2 * 86400), source: .antigravity, sessionId: "s1", model: "gemini-2.5-pro", projectName: "Toki", usage: geminiUsage, responseId: "rid-g1")
        let evPrevWeek = UsageEvent(id: "e5", timestamp: cycleStart.addingTimeInterval(-2 * 86400), source: .antigravity, sessionId: "s0", model: "claude-opus-4-6", projectName: "Toki", usage: prevCycleUsage, responseId: "rid-prev")

        let sessions = [
            SessionSummary(
                id: "antigravity:s0", sessionId: "s0", source: .antigravity, title: "Prev Week",
                projectName: "Toki", filePath: "/tmp/s0", fileSize: 100, fileModifiedAt: cycleStart.addingTimeInterval(-2 * 86400),
                startedAt: cycleStart.addingTimeInterval(-2 * 86400), updatedAt: cycleStart.addingTimeInterval(-2 * 86400),
                models: ["claude-opus-4-6"], primaryModel: "claude-opus-4-6", messageCount: 2, turnCount: 1, toolCallCount: 0,
                totalUsage: prevCycleUsage, usageEvents: [evPrevWeek]
            ),
            SessionSummary(
                id: "antigravity:s1", sessionId: "s1", source: .antigravity, title: "Current Week",
                projectName: "Toki", filePath: "/tmp/s1", fileSize: 200, fileModifiedAt: now,
                startedAt: cycleStart.addingTimeInterval(86400), updatedAt: now,
                models: ["claude-opus-4-6", "claude-sonnet-4-6", "gemini-2.5-pro"], primaryModel: "claude-opus-4-6", messageCount: 6, turnCount: 3, toolCallCount: 0,
                totalUsage: claudeUsage1 + claudeUsage2 + geminiUsage, usageEvents: [evClaude1, evClaude2, evGemini]
            ),
            SessionSummary(
                id: "antigravity:s2", sessionId: "s2", source: .antigravity, title: "Forked",
                projectName: "Toki", filePath: "/tmp/s2", fileSize: 100, fileModifiedAt: now,
                startedAt: cycleStart.addingTimeInterval(86400 + 5), updatedAt: now,
                models: ["claude-opus-4-6"], primaryModel: "claude-opus-4-6", messageCount: 2, turnCount: 1, toolCallCount: 0,
                totalUsage: claudeUsage1, usageEvents: [evClaudeDup]
            )
        ]

        // 1. Exact per-cycle usage with pool isolation + responseId dedup
        let usages = QuotaForecastEngine.computeWindowCycleUsages(
            for: .antigravity,
            windows: [claudeWeekly, geminiWeekly],
            sessions: sessions,
            pricing: catalog,
            now: now
        )
        let cUsage = try #require(usages["claude-weekly"])
        let gUsage = try #require(usages["gemini-weekly"])
        let expectedClaudeTokens = claudeUsage1.totalTokens + claudeUsage2.totalTokens
        let expectedClaudeCost = catalog.estimateCostUSD(model: "claude-opus-4-6", usage: claudeUsage1)
            + catalog.estimateCostUSD(model: "claude-sonnet-4-6", usage: claudeUsage2)
        #expect(cUsage.totalTokens == expectedClaudeTokens)
        #expect(cUsage.turnCount == 2)
        #expect(abs(cUsage.costUSD - expectedClaudeCost) < 0.001)
        #expect(cUsage.topModels.count == 2)
        #expect(gUsage.totalTokens == geminiUsage.totalTokens)
        #expect(gUsage.turnCount == 1)

        // 2. Current-cycle total capacity prediction (25% used -> 4x total, 3x remaining)
        let snap = AccountQuotaSnapshot(
            source: .antigravity,
            dataSource: .officialCLI,
            windows: [claudeWeekly, geminiWeekly]
        )
        let forecasts = QuotaForecastEngine.forecastsByWindow(for: snap, sessions: sessions, pricing: catalog, now: now)
        let claudeForecast = try #require(forecasts["claude-weekly"])
        let cap = try #require(claudeForecast.capacityEstimate)
        #expect(cap.source == .currentCycle)
        #expect(cap.confidence == .high)
        #expect(abs(cap.estimatedTotalCostUSD - expectedClaudeCost * 4.0) < 0.01)
        #expect(abs(cap.estimatedRemainingCostUSD - expectedClaudeCost * 3.0) < 0.01)
        #expect(cap.estimatedTotalTokens == expectedClaudeTokens * 4)
        #expect(cap.estimatedRemainingTokens == expectedClaudeTokens * 3)
        #expect(cap.totalCostLowUSD <= cap.estimatedTotalCostUSD)
        #expect(cap.totalCostHighUSD >= cap.estimatedTotalCostUSD)

        // Verify previous 7-day cycle was automatically backfilled from local logs
        #expect(claudeForecast.historicalCycles.count == 1)
        #expect(claudeForecast.historicalCycles[0].isLocalOnly == true)
        #expect(claudeForecast.historicalCycles[0].totalTokens == prevCycleUsage.totalTokens)

        // 3. Multi-cycle historical baseline (0% untouched new cycle still predicts total capacity!)
        let archived1 = QuotaCycleRecord(
            source: .antigravity, windowId: "claude-weekly", windowLabel: "Claude / GPT · 7 天",
            windowMinutes: 10080, cycleStart: cycleStart.addingTimeInterval(-7 * 86400), resetsAt: cycleStart,
            peakUsedPercent: 80, lastUsedPercent: 80, lastObservedAt: cycleStart.addingTimeInterval(-3600),
            totalTokens: 40_000_000, costUSD: 160.0, turnCount: 400,
            inferredTotalCostUSD: 200.0, inferredTotalTokens: 50_000_000
        )
        let archived2 = QuotaCycleRecord(
            source: .antigravity, windowId: "claude-weekly", windowLabel: "Claude / GPT · 7 天",
            windowMinutes: 10080, cycleStart: cycleStart.addingTimeInterval(-14 * 86400), resetsAt: cycleStart.addingTimeInterval(-7 * 86400),
            peakUsedPercent: 90, lastUsedPercent: 90, lastObservedAt: cycleStart.addingTimeInterval(-7 * 86400 - 3600),
            totalTokens: 46_800_000, costUSD: 189.0, turnCount: 450,
            inferredTotalCostUSD: 210.0, inferredTotalTokens: 52_000_000
        )
        let freshWindow = QuotaWindow(id: "claude-weekly", label: "Claude / GPT · 7 天", usedPercent: 0, windowMinutes: 10080, resetsAt: resetsAt, isModelPool: true)
        let freshForecast = QuotaForecastEngine.forecast(
            for: freshWindow,
            history: [],
            cycleUsage: nil,
            historicalCycles: [archived1, archived2],
            now: now
        )
        let freshCap = try #require(freshForecast.capacityEstimate)
        #expect(freshCap.source == .historicalBaseline)
        #expect(freshCap.historicalCycleCount == 2)
        #expect(freshCap.estimatedTotalCostUSD > 199.0 && freshCap.estimatedTotalCostUSD < 211.0)
        #expect(abs(freshCap.estimatedRemainingCostUSD - freshCap.estimatedTotalCostUSD) < 0.01)

        // 4. Early-cycle Bayesian blend (10% used blends current cycle with historical baseline)
        let earlyWindow = QuotaWindow(id: "claude-weekly", label: "Claude / GPT · 7 天", usedPercent: 10, windowMinutes: 10080, resetsAt: resetsAt, isModelPool: true)
        let earlyUsage = QuotaCycleUsage(windowId: "claude-weekly", cycleStart: cycleStart, cycleEnd: resetsAt, totalTokens: 6_000_000, costUSD: 26.0, turnCount: 60)
        let earlyForecast = QuotaForecastEngine.forecast(
            for: earlyWindow,
            history: [],
            cycleUsage: earlyUsage,
            historicalCycles: [archived1, archived2],
            now: now
        )
        let earlyCap = try #require(earlyForecast.capacityEstimate)
        #expect(earlyCap.source == .blendedWithHistory)
        // Current implies $260, history implies ~$204 -> blended at w=0.25 should sit smoothly between $210 and $228
        #expect(earlyCap.estimatedTotalCostUSD > 208.0 && earlyCap.estimatedTotalCostUSD < 235.0)

        // 5. Cross-device offset protection (delta slope calibration)
        // Official window started at 40% used with $0 local cost, then moved to 55% (+15%) after $45 local spend -> $3/1% => ~$300 total (NOT biased $45/0.55 = $82!)
        let crossWindow = QuotaWindow(id: "claude-weekly", label: "Claude / GPT · 7 天", usedPercent: 55, windowMinutes: 10080, resetsAt: resetsAt, isModelPool: true)
        let crossUsage = QuotaCycleUsage(windowId: "claude-weekly", cycleStart: cycleStart, cycleEnd: resetsAt, totalTokens: 15_000_000, costUSD: 45.0, turnCount: 90)
        let crossHistory = [
            QuotaHistorySample(
                timestamp: now.addingTimeInterval(-12 * 3600),
                windowId: "claude-weekly",
                usedPercent: 40,
                resetsAt: resetsAt,
                observedTokens: 0,
                observedCostUSD: 0.0,
                observedTurnCount: 0
            )
        ]
        let crossForecast = QuotaForecastEngine.forecast(
            for: crossWindow,
            history: crossHistory,
            cycleUsage: crossUsage,
            historicalCycles: [],
            now: now
        )
        let crossCap = try #require(crossForecast.capacityEstimate)
        #expect(crossCap.source == .deltaSlope)
        #expect(crossCap.hasCrossDeviceOffset == true)
        #expect(abs(crossCap.estimatedTotalCostUSD - 300.0) < 0.5)
        #expect(abs(crossCap.estimatedRemainingCostUSD - 135.0) < 0.5)
        #expect(crossCap.estimatedRemainingTurns == 270)
    }

    @Test("CustomDateRange filters analytics, previous period delta, single-day hourly series, requests ledger, Git totals, and exports")
    func testCustomDateRangeAnalyticsAndGit() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: 0, second: 0))!
        }

        let now = utc(2026, 12, 14, 15) // Monday Dec 14, 2026
        let catalog = PricingCatalog.defaultCatalog

        // 1. Normalization & Presets
        let reversed = CustomDateRange(startDate: utc(2026, 12, 5, 22), endDate: utc(2026, 12, 3, 4), calendar: cal)
        #expect(reversed.dayCount(calendar: cal) == 3)
        #expect(reversed.isSingleDay(calendar: cal) == false)
        #expect(reversed.fullLabel(calendar: cal) == "2026-12-03 ~ 2026-12-05")
        #expect(reversed.shortLabel(relativeTo: now, calendar: cal) == "12/03–12/05")
        #expect(reversed.fileStamp(calendar: cal) == "2026-12-03_to_2026-12-05")
        #expect(UsageTimeRange.custom.previousPeriodLabel(customRange: reversed, calendar: cal) == "较前 3 天")

        let yest = CustomDateRange.yesterday(relativeTo: now, calendar: cal)
        #expect(yest.isSingleDay(calendar: cal) == true)
        #expect(yest.fullLabel(calendar: cal) == "2026-12-13")
        #expect(UsageTimeRange.custom.previousPeriodLabel(customRange: yest, calendar: cal) == "较前一日")

        let lastWk = CustomDateRange.lastWeek(relativeTo: now, calendar: cal)
        #expect(lastWk.fullLabel(calendar: cal) == "2026-12-07 ~ 2026-12-13")
        #expect(lastWk.dayCount(calendar: cal) == 7)

        let lastMo = CustomDateRange.lastMonth(relativeTo: now, calendar: cal)
        #expect(lastMo.fullLabel(calendar: cal) == "2026-11-01 ~ 2026-11-30")
        #expect(lastMo.dayCount(calendar: cal) == 30)

        // 2. Build multi-day events spanning Nov 30 (prev period), Dec 3 & Dec 5 (inside), Dec 6 & Dec 13 & Dec 14 (outside)
        let uPrev = TokenUsage(inputTokens: 100_000, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 20_000)
        let uIn1 = TokenUsage(inputTokens: 200_000, cacheReadTokens: 50_000, cacheWriteTokens: 0, outputTokens: 40_000)
        let uIn2 = TokenUsage(inputTokens: 150_000, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 30_000)
        let uAfter = TokenUsage(inputTokens: 500_000, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 100_000)
        let uYest = TokenUsage(inputTokens: 80_000, cacheReadTokens: 20_000, cacheWriteTokens: 0, outputTokens: 10_000)

        let events: [UsageEvent] = [
            UsageEvent(id: "e-old", timestamp: utc(2026, 11, 20, 9), source: .claudeCode, sessionId: "s1", model: "claude-sonnet-4-6", projectName: "Toki", usage: uAfter),
            UsageEvent(id: "e-prev", timestamp: utc(2026, 12, 1, 11), source: .claudeCode, sessionId: "s1", model: "claude-sonnet-4-6", projectName: "Toki", usage: uPrev),
            UsageEvent(id: "e-in1", timestamp: utc(2026, 12, 3, 9), source: .claudeCode, sessionId: "s1", model: "claude-sonnet-4-6", projectName: "Toki", usage: uIn1),
            UsageEvent(id: "e-in2", timestamp: utc(2026, 12, 5, 23), source: .codex, sessionId: "s2", model: "gpt-5.4", projectName: "Toki", usage: uIn2),
            UsageEvent(id: "e-after", timestamp: utc(2026, 12, 6, 0), source: .codex, sessionId: "s2", model: "gpt-5.4", projectName: "Toki", usage: uAfter),
            UsageEvent(id: "e-yest", timestamp: utc(2026, 12, 13, 14), source: .antigravity, sessionId: "s3", model: "gemini-3-pro", projectName: "Toki", usage: uYest),
            UsageEvent(id: "e-today", timestamp: utc(2026, 12, 14, 10), source: .antigravity, sessionId: "s3", model: "gemini-3-pro", projectName: "Toki", usage: uAfter)
        ]

        let sessions = [
            SessionSummary(
                id: "s1", sessionId: "s1", source: .claudeCode, title: "Claude",
                projectPath: "/tmp/toki", projectName: "Toki",
                filePath: "/tmp/s1.jsonl", fileSize: 1024, fileModifiedAt: utc(2026, 12, 3, 9),
                startedAt: utc(2026, 11, 20, 9), updatedAt: utc(2026, 12, 3, 9),
                models: ["claude-sonnet-4-6"], primaryModel: "claude-sonnet-4-6",
                messageCount: 6, turnCount: 3, toolCallCount: 0,
                totalUsage: uAfter + uPrev + uIn1,
                usageEvents: [events[0], events[1], events[2]]
            ),
            SessionSummary(
                id: "s2", sessionId: "s2", source: .codex, title: "Codex",
                projectPath: "/tmp/toki", projectName: "Toki",
                filePath: "/tmp/s2.jsonl", fileSize: 1024, fileModifiedAt: utc(2026, 12, 6, 0),
                startedAt: utc(2026, 12, 5, 23), updatedAt: utc(2026, 12, 6, 0),
                models: ["gpt-5.4"], primaryModel: "gpt-5.4",
                messageCount: 4, turnCount: 2, toolCallCount: 0,
                totalUsage: uIn2 + uAfter,
                usageEvents: [events[3], events[4]]
            ),
            SessionSummary(
                id: "s3", sessionId: "s3", source: .antigravity, title: "AG",
                projectPath: "/tmp/toki", projectName: "Toki",
                filePath: "/tmp/s3.jsonl", fileSize: 1024, fileModifiedAt: utc(2026, 12, 14, 10),
                startedAt: utc(2026, 12, 13, 14), updatedAt: utc(2026, 12, 14, 10),
                models: ["gemini-3-pro"], primaryModel: "gemini-3-pro",
                messageCount: 4, turnCount: 2, toolCallCount: 0,
                totalUsage: uYest + uAfter,
                usageEvents: [events[5], events[6]]
            )
        ]

        // 3. Multi-day custom range [Dec 3, Dec 5]: strict lower & upper bounds + equal-length previous period [Nov 30, Dec 2]
        let customSnap = UsageAnalyticsEngine.compute(
            sessions: sessions,
            timeRange: .custom,
            customRange: reversed,
            pricing: catalog,
            referenceDate: now,
            calendar: cal,
            heatmapWeeks: 0
        )
        #expect(customSnap.turnCount == 2)
        #expect(customSnap.totalUsage == (uIn1 + uIn2))
        #expect(customSnap.previousPeriodTokens == uPrev.totalTokens)
        let expectedPrevCost = catalog.estimateCostUSD(model: "claude-sonnet-4-6", usage: uPrev)
        #expect(abs(customSnap.previousPeriodCostUSD - expectedPrevCost) < 0.0001)
        #expect(customSnap.dailySeries.count == 3)
        #expect(customSnap.dailySeries[0].usage == uIn1)
        #expect(customSnap.dailySeries[1].usage.isZero)
        #expect(customSnap.dailySeries[2].usage == uIn2)
        #expect(customSnap.hourlySeries.isEmpty)

        // Bundle parity check
        let bundle = UsageAnalyticsEngine.computeDashboardBundle(
            sessions: sessions,
            activeRange: .custom,
            customRange: reversed,
            sourceFilter: .codex,
            pricing: catalog,
            referenceDate: now,
            calendar: cal,
            heatmapWeeks: 0
        )
        #expect(bundle.allAgentsSnapshot(for: .custom).totalUsage == customSnap.totalUsage)
        #expect(bundle.filtered?.totalUsage == uIn2)
        #expect(bundle.filtered?.turnCount == 1)

        // Requests ledger honors both lower & upper bounds
        let ledger = UsageAnalyticsEngine.buildRequestsLedger(
            sessions: sessions,
            timeRange: .custom,
            customRange: reversed,
            pricing: catalog,
            referenceDate: now,
            calendar: cal
        )
        #expect(ledger.records.count == 2)
        #expect(Set(ledger.records.map(\.id)) == Set(["e-in1", "e-in2"]))

        // Exports include exact custom date range label
        let csv = customSnap.exportCSV(pricing: catalog, timeRange: .custom, customRange: reversed, calendar: cal)
        #expect(csv.contains("# Toki Usage Export (2026-12-03 ~ 2026-12-05)"))
        #expect(csv.contains("Daily,2026-12-03,"))
        #expect(csv.contains("Daily,2026-12-05,"))
        #expect(!csv.contains("2026-12-06"))
        let summaryText = customSnap.exportSummaryText(pricing: catalog, timeRange: .custom, customRange: reversed, calendar: cal)
        #expect(summaryText.contains("Toki 用量摘要（2026-12-03 ~ 2026-12-05）"))

        // 4. Single-day custom range (`yesterday` = Dec 13) populates 24h hourly series & hourly CSV
        let yestSnap = UsageAnalyticsEngine.compute(
            sessions: sessions,
            timeRange: .custom,
            customRange: yest,
            pricing: catalog,
            referenceDate: now,
            calendar: cal,
            heatmapWeeks: 0
        )
        #expect(yestSnap.turnCount == 1)
        #expect(yestSnap.totalUsage == uYest)
        #expect(yestSnap.dailySeries.count == 1)
        #expect(yestSnap.hourlySeries.count == 24)
        #expect(yestSnap.hourlySeries[14].usage == uYest)
        #expect(yestSnap.hourlySeries[10].usage.isZero)
        let yestCSV = yestSnap.exportCSV(pricing: catalog, timeRange: .custom, customRange: yest, calendar: cal)
        #expect(yestCSV.contains("Hourly,2026-12-13 "))

        // 5. Local Git & GitHub contributions honor custom date bounds (excluding both earlier & later days)
        let projectGit = LocalGitProjectStats(
            projectName: "Toki",
            repoRoot: "/tmp/toki",
            daysByDateKey: [
                "2026-12-02": LocalGitDayStats(dateKey: "2026-12-02", commits: 5, additions: 100, deletions: 10),
                "2026-12-03": LocalGitDayStats(dateKey: "2026-12-03", commits: 2, additions: 40, deletions: 5),
                "2026-12-05": LocalGitDayStats(dateKey: "2026-12-05", commits: 3, additions: 60, deletions: 15),
                "2026-12-06": LocalGitDayStats(dateKey: "2026-12-06", commits: 9, additions: 300, deletions: 20)
            ]
        )
        let gitTotals = projectGit.totals(in: .custom, customRange: reversed, referenceDate: now, calendar: cal)
        #expect(gitTotals.commits == 5)
        #expect(gitTotals.additions == 100)
        #expect(gitTotals.deletions == 20)

        let ghSnap = GitHubActivitySnapshot(
            username: "tester",
            totalContributions: 19,
            daysByDateKey: [
                "2026-12-02": GitHubContributionDay(dateKey: "2026-12-02", count: 5, level: 2),
                "2026-12-03": GitHubContributionDay(dateKey: "2026-12-03", count: 4, level: 2),
                "2026-12-05": GitHubContributionDay(dateKey: "2026-12-05", count: 6, level: 3),
                "2026-12-06": GitHubContributionDay(dateKey: "2026-12-06", count: 4, level: 2)
            ]
        )
        #expect(ghSnap.contributionsCount(in: .custom, customRange: reversed, referenceDate: now, calendar: cal) == 10)
    }

    @Test("Parsers extract toolStats, errors, MCP servers, invoked skills, touched files, and subagent parent IDs")
    func testParsersToolSkillFileAndSubagentTelemetry() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Claude Code subagent with MCP tool, Skill call, Edit, and tool_result error
        let claudeSubDir = root.appendingPathComponent("claude/-Users-dev-App/parent-sess-99/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeSubDir, withIntermediateDirectories: true)
        let claudeFile = claudeSubDir.appendingPathComponent("agent-sub-1.jsonl")
        let claudeLines = [
            #"{"type":"user","sessionId":"parent-sess-99","cwd":"/Users/dev/App","timestamp":"2026-12-12T10:00:00Z","message":{"role":"user","content":"Check Cloudflare docs and edit AppState"}}"#,
            #"{"type":"assistant","sessionId":"parent-sess-99","requestId":"r1","timestamp":"2026-12-12T10:00:02Z","message":{"id":"m1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"tool_use","id":"c1","name":"Skill","input":{"skill":"workers-best-practices"}},{"type":"tool_use","id":"c2","name":"mcp__cloudflare__docs","input":{"query":"D1"}},{"type":"tool_use","id":"c3","name":"Edit","input":{"file_path":"/Users/dev/App/Sources/AppState.swift","old_string":"let a = 1","new_string":"let a = 2"}},{"type":"tool_use","id":"c4","name":"Bash","input":{"command":"swift test"}}],"usage":{"input_tokens":500,"output_tokens":120}}}"#,
            #"{"type":"user","sessionId":"parent-sess-99","timestamp":"2026-12-12T10:00:05Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"c4","is_error":true,"content":"Command exited with code 1"}]}}"#
        ].joined(separator: "\n")
        try claudeLines.write(to: claudeFile, atomically: true, encoding: .utf8)

        let claudeParser = ClaudeCodeParser()
        let claudeDisc = claudeParser.discoverSessionFiles(in: [root.appendingPathComponent("claude").path])
        let claudeSum = try #require(try claudeParser.parseSummary(file: claudeDisc[0]))
        #expect(claudeSum.isSubagent == true)
        #expect(claudeSum.parentSessionId == "parent-sess-99")
        #expect(claudeSum.invokedSkills.contains("workers-best-practices"))
        #expect(claudeSum.touchedFiles.contains("/Users/dev/App/Sources/AppState.swift"))
        #expect(claudeSum.toolStats.first(where: { $0.name == "Bash" })?.errorCount == 1)
        #expect(claudeSum.toolStats.first(where: { $0.name == "mcp__cloudflare__docs" })?.callCount == 1)

        // 2. Antigravity subagent with lazy call_mcp_tool, SKILL.md read, edit_file, and GENERIC error
        let agLogs = root.appendingPathComponent("ag/conv-sub-7/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: agLogs, withIntermediateDirectories: true)
        let agFile = agLogs.appendingPathComponent("transcript_full.jsonl")
        let agLines = [
            #"{"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-12T11:00:00Z","content":"<SYSTEM_MESSAGE>[Message] sender=conv-parent-123 content=Inspect workers skill</SYSTEM_MESSAGE>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-12T11:00:02Z","model":"gemini-4-neon-xhigh","input_tokens":1000,"output_tokens":200,"tool_calls":[{"name":"default_api:read_file","args":{"Path":"/Users/dev/.agents/skills/swiftui-liquid-glass/SKILL.md"}},{"name":"default_api:call_mcp_tool","args":{"ServerName":"cloudflare_cloudflare","ToolName":"docs","Arguments":{"q":"kv"}}},{"name":"default_api:run_command","args":{"CommandLine":"swift build"}}]}"#,
            #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-12T11:00:03Z","content":"SKILL content ok"}"#,
            #"{"step_index":3,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-12T11:00:04Z","content":"Docs ok"}"#,
            #"{"step_index":4,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-12T11:00:05Z","content":"Command exited with code 1\nerror: build failed"}"#
        ].joined(separator: "\n")
        try agLines.write(to: agFile, atomically: true, encoding: .utf8)

        let agParser = AntigravityParser()
        let agDisc = agParser.discoverSessionFiles(in: [root.appendingPathComponent("ag").path])
        let agSum = try #require(try agParser.parseSummary(file: agDisc[0]))
        #expect(agSum.isSubagent == true)
        #expect(agSum.parentSessionId == "conv-parent-123")
        #expect(agSum.invokedSkills.contains("swiftui-liquid-glass"))
        #expect(agSum.toolStats.first(where: { $0.name == "mcp::cloudflare_cloudflare::docs" })?.callCount == 1)
        #expect(agSum.toolStats.first(where: { $0.name == "run_command" })?.errorCount == 1)
        #expect(agSum.toolStats.first(where: { $0.name == "read_file" })?.errorCount == 0)

        // 3. Codex rollout with subagent parent_thread_id, apply_patch, and shell error
        let cxDir = root.appendingPathComponent("codex/2026/12/12", isDirectory: true)
        try FileManager.default.createDirectory(at: cxDir, withIntermediateDirectories: true)
        let cxFile = cxDir.appendingPathComponent("rollout-sub-1.jsonl")
        let cxLines = [
            #"{"timestamp":"2026-12-12T12:00:00Z","type":"session_meta","payload":{"id":"cx-sub-1","cwd":"/Users/dev/App","source":{"subagent":{"thread_spawn":{"parent_thread_id":"cx-parent-88"}}}}}"#,
            #"{"timestamp":"2026-12-12T12:00:02Z","type":"response_item","payload":{"type":"function_call","name":"apply_patch","call_id":"fc1","arguments":"*** Begin Patch\n*** Update File: Sources/Core.swift\n@@\n-old\n+new\n*** End Patch"}}"#,
            #"{"timestamp":"2026-12-12T12:00:03Z","type":"response_item","payload":{"type":"function_call","name":"shell","call_id":"fc2","arguments":"{\"cmd\":\"swift test\"}"}}"#,
            #"{"timestamp":"2026-12-12T12:00:04Z","type":"response_item","payload":{"type":"function_call_output","call_id":"fc2","output":"Exit code: 2\nTests failed"}}"#,
            #"{"timestamp":"2026-12-12T12:00:05Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":800,"cached_input_tokens":200,"output_tokens":100}}}}"#
        ].joined(separator: "\n")
        try cxLines.write(to: cxFile, atomically: true, encoding: .utf8)

        let cxParser = CodexParser()
        let cxDisc = cxParser.discoverSessionFiles(in: [root.appendingPathComponent("codex").path])
        let cxSum = try #require(try cxParser.parseSummary(file: cxDisc[0]))
        #expect(cxSum.isSubagent == true)
        #expect(cxSum.parentSessionId == "cx-parent-88")
        #expect(cxSum.touchedFiles.contains("Sources/Core.swift"))
        #expect(cxSum.toolStats.first(where: { $0.name == "apply_patch" })?.callCount == 1)
        #expect(cxSum.toolStats.first(where: { $0.name == "shell" })?.errorCount == 1)
    }

    @Test("ToolUsageAnalyticsEngine profiles categories, error hotspots, and active vs dormant Skills/MCP/Plugins")
    func testToolUsageAnalyticsEngine() {
        let now = Date()
        let usedSkill = InstalledSkill(
            name: "swiftui-liquid-glass",
            folderName: "swiftui-liquid-glass",
            description: "Glass UI",
            provider: .universal,
            scope: .userGlobal,
            directoryPath: "/tmp/skills/swiftui-liquid-glass",
            skillFilePath: "/tmp/skills/swiftui-liquid-glass/SKILL.md"
        )
        let dormantSkill = InstalledSkill(
            name: "legacy-unused-skill",
            folderName: "legacy-unused-skill",
            description: "Never called",
            provider: .claudeCode,
            scope: .userGlobal,
            directoryPath: "/tmp/skills/legacy-unused-skill",
            skillFilePath: "/tmp/skills/legacy-unused-skill/SKILL.md"
        )
        let cfMCP = InstalledMCPServer(
            name: "cloudflare",
            provider: .antigravity,
            scope: .plugin,
            pluginName: "Cloudflare",
            transport: .http,
            endpoint: "https://mcp.cloudflare.com",
            configFilePath: "/tmp/mcp.json"
        )
        let dormantMCP = InstalledMCPServer(
            name: "unused-jira",
            provider: .claudeCode,
            scope: .userGlobal,
            transport: .stdio,
            endpoint: "npx jira-mcp",
            configFilePath: "/tmp/claude.json"
        )
        let cfPlugin = InstalledPlugin(
            identifier: "cloudflare",
            displayName: "Cloudflare",
            provider: .antigravity,
            directoryPath: "/tmp/plugins/cloudflare",
            mcpServers: [cfMCP]
        )

        let inventory = ExtensionsInventory(
            plugins: [cfPlugin],
            standaloneSkills: [usedSkill, dormantSkill],
            builtInSkills: [],
            mcpServers: [cfMCP, dormantMCP],
            scannedAt: now
        )

        let s1 = SessionSummary(
            id: "antigravity:s1",
            sessionId: "s1",
            source: .antigravity,
            title: "Build dashboard",
            projectName: "Toki",
            filePath: "/tmp/s1.jsonl",
            fileSize: 1000,
            fileModifiedAt: now,
            startedAt: now.addingTimeInterval(-600),
            updatedAt: now,
            models: ["gemini-4-neon-xhigh"],
            primaryModel: "gemini-4-neon-xhigh",
            messageCount: 4,
            turnCount: 2,
            toolCallCount: 12,
            toolStats: [
                SessionToolStat(name: "read_file", callCount: 5, errorCount: 0),
                SessionToolStat(name: "edit_file", callCount: 3, errorCount: 0),
                SessionToolStat(name: "run_command", callCount: 2, errorCount: 1),
                SessionToolStat(name: "mcp::cloudflare_cloudflare::docs", callCount: 2, errorCount: 1)
            ],
            invokedSkills: ["swiftui_liquid_glass"], // underscore variant must match hyphenated skill!
            touchedFiles: ["/tmp/A.swift"],
            totalUsage: TokenUsage(inputTokens: 1000, outputTokens: 200),
            usageEvents: []
        )

        let profile = ToolUsageAnalyticsEngine.compute(
            sessions: [s1],
            inventory: inventory,
            horizon: .last30Days,
            referenceDate: now
        )

        #expect(profile.totalCalls == 12)
        #expect(profile.totalErrors == 2)
        #expect(profile.activeSkillCount == 1)
        #expect(profile.unusedSkillCount == 1)
        #expect(profile.activeMCPCount == 1)
        #expect(profile.unusedMCPCount == 1)
        #expect(profile.skillUsageById[usedSkill.id]?.callCount == 1)
        #expect(profile.skillUsageById[dormantSkill.id]?.status == .unused)
        #expect(profile.mcpUsageById[cfMCP.id]?.callCount == 2)
        #expect(profile.mcpUsageById[cfMCP.id]?.errorCount == 1)
        #expect(profile.mcpUsageById[dormantMCP.id]?.status == .unused)
        #expect(profile.pluginUsageById[cfPlugin.id]?.callCount == 2)
        #expect(profile.errorProneTools.count == 2)
        #expect(profile.categoryBreakdown.first(where: { $0.category == .fileRead })?.callCount == 5)
        #expect(profile.categoryBreakdown.first(where: { $0.category == .mcp })?.callCount == 2)
    }

    @Test("SessionSearchIndex SQLite FTS5 indexes CJK, code identifiers, files, and notes with incremental updates")
    func testSessionSearchIndexFTS5() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let projDir = root.appendingPathComponent("claude/-Users-dev-Toki", isDirectory: true)
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
        let sessionURL = projDir.appendingPathComponent("fts-sess-1.jsonl")

        let lines = [
            #"{"type":"user","sessionId":"fts-sess-1","cwd":"/Users/dev/Toki","timestamp":"2026-12-13T09:00:00Z","message":{"role":"user","content":"排查 SQLite FTS5 中文全文检索和缓存失效问题"}}"#,
            #"{"type":"assistant","sessionId":"fts-sess-1","requestId":"r1","timestamp":"2026-12-13T09:00:03Z","message":{"id":"m1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"建议对 CJK 字符插入空格再交给 unicode61 分词器，同时保留 SessionSearchIndex.swift 的增量事务写入。"},{"type":"tool_use","id":"tc1","name":"Edit","input":{"file_path":"/Users/dev/Toki/Sources/SessionSearchIndex.swift","old_string":"a","new_string":"b"}}],"usage":{"input_tokens":300,"output_tokens":100}}}"#,
            #"{"type":"user","sessionId":"fts-sess-1","timestamp":"2026-12-13T09:00:05Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tc1","is_error":true,"content":"SQLITE_BUSY: database is locked"}]}}"#
        ].joined(separator: "\n")
        try lines.write(to: sessionURL, atomically: true, encoding: .utf8)

        let parser = ClaudeCodeParser()
        let disc = parser.discoverSessionFiles(in: [root.appendingPathComponent("claude").path])
        let summary = try #require(try parser.parseSummary(file: disc[0]))

        let dbURL = root.appendingPathComponent("test-fts.sqlite")
        let index = SessionSearchIndex(databaseURL: dbURL)

        let status1 = await index.syncIndex(sessions: [summary])
        #expect(status1.indexedSessionCount == 1)
        #expect(status1.indexedDocumentCount >= 4)

        // 1. 2-character Chinese phrase query
        let cjkHits = await index.search(query: "全文检索")
        #expect(cjkHits.count == 1)
        #expect(cjkHits[0].sessionId == summary.id)
        #expect(cjkHits[0].snippet.contains("全文检索"))

        // 2. Code / identifier prefix query
        let codeHits = await index.search(query: "unicode61")
        #expect(codeHits.count == 1)
        #expect(codeHits[0].role == .assistant)

        // 3. Touched file scope query
        let fileHits = await index.search(query: "SessionSearchIndex.swift", scope: .files)
        #expect(fileHits.count == 1)
        #expect(fileHits[0].role == .file)

        // 4. Tool error output scope query
        let errHits = await index.search(query: "SQLITE_BUSY", scope: .tools)
        #expect(errHits.count == 1)
        #expect(errHits[0].role == .tool)

        // 5. Dynamic user annotation (tag & note) update without reparsing JSONL
        let ann = SessionAnnotation(sessionId: summary.id, isStarred: true, tags: ["踩坑记录"], note: "WAL 模式配 busy_timeout 解决锁库")
        await index.updateAnnotation(sessionId: summary.id, annotation: ann)
        let noteHits = await index.search(query: "busy_timeout", scope: .notes)
        #expect(noteHits.count == 1)
        #expect(noteHits[0].role == .note)
        #expect(noteHits[0].messageId == "__note__")

        // 6. Stale session cleanup
        let statusEmpty = await index.syncIndex(sessions: [])
        #expect(statusEmpty.indexedSessionCount == 0)
        let afterDelete = await index.search(query: "全文检索")
        #expect(afterDelete.isEmpty)
    }

    @Test("SessionKnowledgeStore persists annotations and SessionKnowledgeDistiller produces Prompt & SKILL.md safely")
    func testSessionKnowledgeStoreAndDistiller() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("knowledge.json")
        let ann = SessionAnnotation(
            sessionId: "claude_code:s1",
            isStarred: true,
            isPinned: true,
            tags: [" #架构方案 ", "架构方案", "踩坑记录"],
            note: "增量索引必须校验 auxiliaryFingerprint"
        )
        #expect(ann.tags == ["架构方案", "踩坑记录"])

        let saved = SessionKnowledgeData(annotations: [ann.sessionId: ann])
        SessionKnowledgeStore.save(saved, to: storeURL)
        let loaded = SessionKnowledgeStore.load(from: storeURL)
        #expect(loaded.starredSessionIds == Set(["claude_code:s1"]))
        #expect(loaded.pinnedSessionIds == Set(["claude_code:s1"]))
        #expect(loaded.allTagCounts.count == 2)

        let now = Date()
        let session = SessionSummary(
            id: "claude_code:s1",
            sessionId: "s1",
            source: .claudeCode,
            title: "Optimize SQLite Index Cache",
            projectPath: "/Users/dev/Toki",
            projectName: "Toki",
            gitBranch: "feat/fts",
            filePath: "/tmp/s1.jsonl",
            fileSize: 2048,
            fileModifiedAt: now,
            startedAt: now,
            updatedAt: now,
            models: ["claude-sonnet-4-6"],
            primaryModel: "claude-sonnet-4-6",
            messageCount: 2,
            turnCount: 1,
            toolCallCount: 1,
            totalUsage: .zero,
            usageEvents: []
        )
        let messages: [TranscriptMessage] = [
            TranscriptMessage(id: "u1", role: .user, text: "帮我优化本地 FTS5 索引速度"),
            TranscriptMessage(
                id: "a1",
                role: .assistant,
                text: "已启用 WAL 模式与批量事务，冷启动提速 5 倍。",
                toolCalls: [
                    ToolCallItem(
                        id: "tc1",
                        name: "Edit",
                        argumentsPreview: "SessionSearchIndex.swift",
                        rawArguments: #"{"file_path":"/Users/dev/Toki/Sources/SessionSearchIndex.swift","old_string":"a","new_string":"b"}"#
                    )
                ]
            )
        ]
        let reader = SessionReaderModel.build(from: messages, projectPath: session.projectPath)

        let prompt = SessionKnowledgeDistiller.distillPromptTemplate(session: session, readerModel: reader, annotation: ann)
        #expect(prompt.contains("# 任务目标"))
        #expect(prompt.contains("Sources/SessionSearchIndex.swift"))
        #expect(prompt.contains("auxiliaryFingerprint"))

        let draft = SessionKnowledgeDistiller.distillSkillDraft(session: session, readerModel: reader, annotation: ann)
        #expect(draft.slug == "optimize-sqlite-index-cache")
        #expect(draft.markdown.hasPrefix("---\nname: optimize-sqlite-index-cache\n"))

        let skillsRoot = root.appendingPathComponent("skills", isDirectory: true)
        let writtenURL = try SessionKnowledgeDistiller.saveSkillDraft(slug: draft.slug, markdown: draft.markdown, rootDirectory: skillsRoot.path)
        #expect(FileManager.default.fileExists(atPath: writtenURL.path))
        // Second save without overwrite must fail safely
        #expect(throws: Error.self) {
            _ = try SessionKnowledgeDistiller.saveSkillDraft(slug: draft.slug, markdown: draft.markdown, rootDirectory: skillsRoot.path, overwrite: false)
        }
    }

    @Test("SessionDiffBuilder extracts unified diffs across Edit, edit_file, apply_patch, and write_file")
    func testSessionDiffBuilder() {
        let projectPath = "/Users/dev/Toki"
        let messages: [TranscriptMessage] = [
            TranscriptMessage(id: "u1", role: .user, text: "Refactor caching and add helper"),
            TranscriptMessage(
                id: "a1",
                role: .assistant,
                toolCalls: [
                    ToolCallItem(
                        id: "c1",
                        name: "edit_file",
                        argumentsPreview: "Engine.swift",
                        rawArguments: #"{"Path":"/Users/dev/Toki/Sources/Engine.swift","Target":"let v = 1\nlet x = 2\nlet y = 3","Replacement":"let v = 1\nlet x = 42\nlet z = 99\nlet y = 3"}"#
                    ),
                    ToolCallItem(
                        id: "c2",
                        name: "apply_patch",
                        argumentsPreview: "patch",
                        rawArguments: "*** Begin Patch\n*** Update File: Sources/Helper.swift\n@@\n func run() {\n-    print(\"old\")\n+    print(\"new\")\n }\n*** End Patch"
                    ),
                    ToolCallItem(
                        id: "c3",
                        name: "write_file",
                        argumentsPreview: "NewFile.swift",
                        rawArguments: #"{"Path":"/Users/dev/Toki/Sources/NewFile.swift","Content":"import Foundation\n\nstruct NewFile {}\n"}"#
                    )
                ]
            )
        ]

        let diffs = SessionDiffBuilder.buildDiffs(from: messages, projectPath: projectPath)
        #expect(diffs.count == 3)

        let engineDiff = diffs["/Users/dev/Toki/Sources/Engine.swift"]
        #expect(engineDiff != nil)
        #expect(engineDiff?.totalAdded == 2)
        #expect(engineDiff?.totalRemoved == 1)
        #expect(engineDiff?.hunks.first?.lines.contains(where: { $0.kind == .removed && $0.text == "let x = 2" }) == true)
        #expect(engineDiff?.hunks.first?.lines.contains(where: { $0.kind == .added && $0.text == "let x = 42" }) == true)

        let helperDiff = diffs["/Users/dev/Toki/Sources/Helper.swift"]
        #expect(helperDiff?.totalAdded == 1)
        #expect(helperDiff?.totalRemoved == 1)

        let newFileDiff = diffs["/Users/dev/Toki/Sources/NewFile.swift"]
        #expect(newFileDiff?.totalAdded == 4)
        #expect(newFileDiff?.totalRemoved == 0)
    }

    @Test("Actual context window & compaction calibration across Antigravity (Neon 512K), Codex runtime limits, and Claude Code compact_boundary")
    func testActualContextWindowAndNativeCompactionCalibration() throws {
        // 1. Binary context formatting & parser
        #expect(TokenFormatter.contextWindow(524_288) == "512K")
        #expect(TokenFormatter.contextWindow(262_144) == "256K")
        #expect(TokenFormatter.contextWindow(131_072) == "128K")
        #expect(TokenFormatter.contextWindow(258_400) == "258K")
        #expect(TokenFormatter.contextWindow(1_048_576) == "1M")
        #expect(TokenFormatter.contextWindow(2_097_152) == "2M")
        #expect(PricingCatalog.parseContextWindowInput("512K") == 524_288)
        #expect(PricingCatalog.parseContextWindowInput("256k") == 262_144)
        #expect(PricingCatalog.parseContextWindowInput("1M") == 1_048_576)
        #expect(PricingCatalog.parseContextWindowInput("400K") == 400_000)
        #expect(PricingCatalog.parseContextWindowInput("300,000") == 300_000)

        // 2. Antigravity Gemini 4 Neon = 512K (524,288) even when models.dev reports raw API 1M
        let syncedRaw1M: [String: ModelRate] = [
            "gemini-4-neon": ModelRate(
                pattern: "gemini-4-neon",
                displayName: "Gemini 4 Neon",
                provider: .google,
                inputPerMillion: 3.0,
                cacheReadPerMillion: 0.15,
                cacheWritePerMillion: 3.0,
                outputPerMillion: 15.0,
                source: .modelsDev,
                contextWindowTokens: 1_048_576,
                maxOutputTokens: 65_536
            ),
            "claude-opus-4-6": ModelRate(
                pattern: "claude-opus-4-6",
                displayName: "Claude Opus 4.6",
                provider: .anthropic,
                inputPerMillion: 5.0,
                cacheReadPerMillion: 0.5,
                cacheWritePerMillion: 6.25,
                outputPerMillion: 25.0,
                source: .modelsDev,
                contextWindowTokens: 1_000_000,
                maxOutputTokens: 128_000
            )
        ]
        var catalog = PricingCatalog(syncedRates: syncedRaw1M)
        #expect(catalog.effectiveContextWindowLimit(for: "gemini-4-neon-xhigh", source: .antigravity) == 524_288)
        #expect(catalog.effectiveContextWindowLimit(for: "claude-opus-4-6", source: .antigravity) == 200_000)
        // Claude 5.5 in Antigravity runs with its full 1M context window (never falsely capped at 200K)
        #expect(catalog.effectiveContextWindowLimit(for: "claude-opus-5-5-high", source: .antigravity) == 1_000_000)
        #expect(PricingCatalog.defaultCatalog.effectiveContextWindowLimit(for: "claude-opus-5-5-high", source: .antigravity) == 1_000_000)
        // Self-adapting guard promotes back to 1M if a session genuinely exceeds cap * 1.15
        #expect(catalog.effectiveContextWindowLimit(for: "gemini-4-neon-xhigh", source: .antigravity, observedPeakTokens: 700_000) == 1_048_576)
        #expect(catalog.effectiveContextWindowLimit(for: "claude-opus-4-6", source: .antigravity, observedPeakTokens: 320_000) == 1_000_000)

        // Switching models mid-session (Claude Opus 5.5 -> Gemini 4 Neon) causes a tokenizer count drop and must NOT count as compaction
        let now = Date()
        let switchEvents = [
            UsageEvent(
                id: "ag:sw:1", timestamp: now, source: .antigravity, sessionId: "sw",
                model: "claude-opus-5-5-high", projectName: "Retoken",
                usage: TokenUsage(inputTokens: 1_506, cacheReadTokens: 93_000, outputTokens: 400)
            ),
            UsageEvent(
                id: "ag:sw:2", timestamp: now.addingTimeInterval(15), source: .antigravity, sessionId: "sw",
                model: "gemini-4-neon-xhigh", projectName: "Retoken",
                usage: TokenUsage(inputTokens: 58_759, cacheReadTokens: 0, outputTokens: 500)
            )
        ]
        let switchSession = SessionSummary(
            id: "antigravity:sw", sessionId: "sw", source: .antigravity, title: "Model Switch",
            projectName: "Retoken", filePath: "/tmp/ag-sw", fileSize: 100,
            fileModifiedAt: now, startedAt: now, updatedAt: now.addingTimeInterval(15),
            models: ["gemini-4-neon-xhigh", "claude-opus-5-5-high"], primaryModel: "gemini-4-neon-xhigh",
            messageCount: 4, turnCount: 2, toolCallCount: 0,
            totalUsage: switchEvents.reduce(.zero) { $0 + $1.usage }, usageEvents: switchEvents
        )
        let switchTraj = SessionContextTrajectory.build(from: switchSession, pricing: catalog)
        #expect(switchTraj.compactionCount == 0)
        #expect(switchTraj.points[0].contextWindowLimit == 1_000_000)
        #expect(switchTraj.points[1].contextWindowLimit == 524_288)

        // Antigravity Neon session hitting 521.2K on step_type=23 checkpoint then dropping to 18K -> 1 compaction (not 2) & 99% of 512K
        let neonEvents = [
            UsageEvent(
                id: "ag:s1:1", timestamp: now, source: .antigravity, sessionId: "s1",
                model: "gemini-4-neon-xhigh", projectName: "Retoken",
                usage: TokenUsage(inputTokens: 10_000, cacheReadTokens: 480_000, outputTokens: 800)
            ),
            UsageEvent(
                id: "ag:s1:2", timestamp: now.addingTimeInterval(10), source: .antigravity, sessionId: "s1",
                model: "gemini-4-neon-xhigh", projectName: "Retoken",
                usage: TokenUsage(inputTokens: 26_200, cacheReadTokens: 495_000, outputTokens: 4_200),
                isCompactionCheckpoint: true,
                compactionTrigger: "auto"
            ),
            UsageEvent(
                id: "ag:s1:3", timestamp: now.addingTimeInterval(20), source: .antigravity, sessionId: "s1",
                model: "gemini-4-neon-xhigh", projectName: "Retoken",
                usage: TokenUsage(inputTokens: 5_000, cacheReadTokens: 13_000, outputTokens: 500)
            )
        ]
        let neonSession = SessionSummary(
            id: "antigravity:s1", sessionId: "s1", source: .antigravity, title: "Neon 512K",
            projectName: "Retoken", filePath: "/tmp/ag-s1", fileSize: 100,
            fileModifiedAt: now, startedAt: now, updatedAt: now.addingTimeInterval(20),
            models: ["gemini-4-neon-xhigh"], primaryModel: "gemini-4-neon-xhigh",
            messageCount: 6, turnCount: 3, toolCallCount: 0,
            totalUsage: neonEvents.reduce(.zero) { $0 + $1.usage }, usageEvents: neonEvents
        )
        let neonTraj = SessionContextTrajectory.build(from: neonSession, pricing: catalog)
        #expect(neonTraj.primaryContextLimit == 524_288)
        #expect(neonTraj.compactionCount == 1)
        #expect(neonTraj.points[1].isCompactionCheckpoint == true)
        #expect(neonTraj.points[1].isCompactionDrop == false)
        #expect(neonTraj.points[2].isCompactionDrop == true)
        #expect(abs((neonTraj.points[1].fillRatio ?? 0) - (521_200.0 / 524_288.0)) < 0.001)

        // Requests ledger matches 512K for the exact same Antigravity Neon session
        let neonLedger = UsageAnalyticsEngine.buildRequestsLedger(sessions: [neonSession], timeRange: .allTime, pricing: catalog, referenceDate: now.addingTimeInterval(30))
        #expect(neonLedger.records.allSatisfy { $0.contextWindowLimit == 524_288 })

        // Custom contextWindowTokens override always takes top precedence
        catalog.customRates["gemini-4-neon"] = ModelRate(
            pattern: "gemini-4-neon", displayName: "Neon Custom", provider: .google,
            inputPerMillion: 3.0, cacheReadPerMillion: 0.15, cacheWritePerMillion: 3.0, outputPerMillion: 15.0,
            source: .custom, contextWindowTokens: 300_000
        )
        #expect(SessionContextTrajectory.build(from: neonSession, pricing: catalog).primaryContextLimit == 300_000)
        catalog.customRates.removeAll()

        // 3. Antigravity 1M model (gemini-3.1-pro) compacting at ~256K calibrates to 262,144; manual compact at 110K stays 1M
        let ag256Events = [
            UsageEvent(id: "ag:s2:1", timestamp: now, source: .antigravity, sessionId: "s2", model: "gemini-3.1-pro", projectName: "P", usage: TokenUsage(inputTokens: 15_000, cacheReadTokens: 240_000, outputTokens: 500), isCompactionCheckpoint: true, compactionTrigger: "auto"),
            UsageEvent(id: "ag:s2:2", timestamp: now.addingTimeInterval(10), source: .antigravity, sessionId: "s2", model: "gemini-3.1-pro", projectName: "P", usage: TokenUsage(inputTokens: 5_000, cacheReadTokens: 20_000, outputTokens: 400))
        ]
        let ag256Session = SessionSummary(
            id: "antigravity:s2", sessionId: "s2", source: .antigravity, title: "AG 256K",
            projectName: "P", filePath: "/tmp/ag-s2", fileSize: 100, fileModifiedAt: now, startedAt: now, updatedAt: now,
            models: ["gemini-3.1-pro"], primaryModel: "gemini-3.1-pro", messageCount: 2, turnCount: 2, toolCallCount: 0,
            totalUsage: ag256Events.reduce(.zero) { $0 + $1.usage }, usageEvents: ag256Events
        )
        #expect(SessionContextTrajectory.build(from: ag256Session, pricing: catalog).primaryContextLimit == 262_144)

        let agManualEvents = [
            UsageEvent(id: "ag:s3:1", timestamp: now, source: .antigravity, sessionId: "s3", model: "gemini-4-hydrogen", projectName: "P", usage: TokenUsage(inputTokens: 10_000, cacheReadTokens: 100_000, outputTokens: 400)),
            UsageEvent(id: "ag:s3:2", timestamp: now.addingTimeInterval(10), source: .antigravity, sessionId: "s3", model: "gemini-4-hydrogen", projectName: "P", usage: TokenUsage(inputTokens: 5_000, cacheReadTokens: 15_000, outputTokens: 300))
        ]
        let agManualSession = SessionSummary(
            id: "antigravity:s3", sessionId: "s3", source: .antigravity, title: "AG Manual",
            projectName: "P", filePath: "/tmp/ag-s3", fileSize: 100, fileModifiedAt: now, startedAt: now, updatedAt: now,
            models: ["gemini-4-hydrogen"], primaryModel: "gemini-4-hydrogen", messageCount: 2, turnCount: 2, toolCallCount: 0,
            totalUsage: agManualEvents.reduce(.zero) { $0 + $1.usage }, usageEvents: agManualEvents
        )
        #expect(SessionContextTrajectory.build(from: agManualSession, pricing: catalog).primaryContextLimit == 1_048_576)

        // 4. Codex parser captures runtime `model_context_window` and `compacted`/`context_compacted` without double-counting
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let codexFile = root.appendingPathComponent("rollout-ctx.jsonl")
        let codexLines = [
            #"{"timestamp":"2026-12-12T10:00:00Z","type":"session_meta","payload":{"id":"codex-ctx-1","cwd":"/Users/dev/Retoken","model":"gpt-5.3-codex"}}"#,
            #"{"timestamp":"2026-12-12T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":258400,"total_token_usage":{"input_tokens":220000,"cached_input_tokens":200000,"output_tokens":1000}}}}"#,
            #"{"timestamp":"2026-12-12T10:00:05Z","type":"compacted","payload":{"message":"compacted"}}"#,
            #"{"timestamp":"2026-12-12T10:00:05Z","type":"event_msg","payload":{"type":"context_compacted"}}"#,
            #"{"timestamp":"2026-12-12T10:00:10Z","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":258400,"total_token_usage":{"input_tokens":400000,"cached_input_tokens":360000,"output_tokens":1800}}}}"#
        ].joined(separator: "\n")
        try codexLines.write(to: codexFile, atomically: true, encoding: .utf8)

        let codexParser = CodexParser()
        let codexAttrs = try #require(ParserUtilities.fileAttributes(at: codexFile.path))
        let codexSummary = try #require(try codexParser.parseSummary(file: DiscoveredSessionFile(
            source: .codex, filePath: codexFile.path, fileSize: codexAttrs.size, modifiedAt: codexAttrs.modifiedAt, sessionIdHint: "codex-ctx-1"
        )))
        #expect(codexSummary.usageEvents.count == 2)
        #expect(codexSummary.usageEvents[0].contextWindowLimit == 258_400)
        #expect(codexSummary.usageEvents[1].contextWindowLimit == 258_400)
        #expect(codexSummary.usageEvents[1].didCompactBefore == true)

        // Note: Turn 2 delta input is 180K (only an 18% drop from 220K), yet native marker still detects compaction accurately!
        let codexTraj = SessionContextTrajectory.build(from: codexSummary, pricing: catalog)
        #expect(codexTraj.primaryContextLimit == 258_400)
        #expect(codexTraj.compactionCount == 1)
        #expect(codexTraj.points[1].isCompactionDrop == true)

        let codexLedger = UsageAnalyticsEngine.buildRequestsLedger(sessions: [codexSummary], timeRange: .allTime, pricing: catalog, referenceDate: Date())
        #expect(codexLedger.records.allSatisfy { $0.contextWindowLimit == 258_400 })

        // 5. Claude Code parser captures `system/compact_boundary` (`trigger` + `preTokens`) and calibrates auto vs manual
        let ccAuto200File = root.appendingPathComponent("cc-auto-200k.jsonl")
        let ccAuto200Lines = [
            #"{"type":"user","timestamp":"2026-12-12T11:00:00Z","sessionId":"cc-200","cwd":"/Users/dev/Retoken","message":{"role":"user","content":"Analyze codebase"}}"#,
            #"{"type":"assistant","timestamp":"2026-12-12T11:00:05Z","sessionId":"cc-200","requestId":"r1","message":{"id":"m1","model":"claude-opus-4-6","content":[{"type":"text","text":"Working"}],"usage":{"input_tokens":8000,"cache_read_input_tokens":160000,"cache_creation_input_tokens":0,"output_tokens":600}}}"#,
            #"{"type":"system","subtype":"compact_boundary","timestamp":"2026-12-12T11:00:10Z","sessionId":"cc-200","compactMetadata":{"trigger":"auto","preTokens":168000}}"#,
            #"{"type":"assistant","timestamp":"2026-12-12T11:00:15Z","sessionId":"cc-200","requestId":"r2","message":{"id":"m2","model":"claude-opus-4-6","content":[{"type":"text","text":"Continued"}],"usage":{"input_tokens":4000,"cache_read_input_tokens":28000,"cache_creation_input_tokens":0,"output_tokens":400}}}"#
        ].joined(separator: "\n")
        try ccAuto200Lines.write(to: ccAuto200File, atomically: true, encoding: .utf8)

        let ccParser = ClaudeCodeParser()
        let cc200Attrs = try #require(ParserUtilities.fileAttributes(at: ccAuto200File.path))
        let cc200Summary = try #require(try ccParser.parseSummary(file: DiscoveredSessionFile(
            source: .claudeCode, filePath: ccAuto200File.path, fileSize: cc200Attrs.size, modifiedAt: cc200Attrs.modifiedAt, sessionIdHint: "cc-200"
        )))
        #expect(cc200Summary.usageEvents.count == 2)
        #expect(cc200Summary.usageEvents[1].didCompactBefore == true)
        #expect(cc200Summary.usageEvents[1].compactionTrigger == "auto")
        #expect(cc200Summary.usageEvents[1].preCompactionTokens == 168_000)

        // Even with models.dev reporting 1M for claude-opus-4-6, auto-compact at 168K calibrates this session to 200K
        let cc200Traj = SessionContextTrajectory.build(from: cc200Summary, pricing: catalog)
        #expect(cc200Traj.primaryContextLimit == 200_000)
        #expect(cc200Traj.compactionCount == 1)
        #expect(cc200Traj.points[1].isCompactionDrop == true)

        // Manual `/compact` at 168K must NOT shrink a 1M Claude Code session
        let ccManualFile = root.appendingPathComponent("cc-manual-1m.jsonl")
        let ccManualLines = ccAuto200Lines.replacingOccurrences(of: #""trigger":"auto""#, with: #""trigger":"manual""#)
        try ccManualLines.write(to: ccManualFile, atomically: true, encoding: .utf8)
        let ccManualAttrs = try #require(ParserUtilities.fileAttributes(at: ccManualFile.path))
        let ccManualSummary = try #require(try ccParser.parseSummary(file: DiscoveredSessionFile(
            source: .claudeCode, filePath: ccManualFile.path, fileSize: ccManualAttrs.size, modifiedAt: ccManualAttrs.modifiedAt, sessionIdHint: "cc-manual"
        )))
        let ccManualTraj = SessionContextTrajectory.build(from: ccManualSummary, pricing: catalog)
        #expect(ccManualTraj.primaryContextLimit == 1_000_000)
        #expect(ccManualTraj.compactionCount == 1)
        #expect(ccManualTraj.points[1].compactionTrigger == "manual")

        // Auto-compact at 372K on 1M Claude Code model calibrates to 400K auto-compact ceiling
        let ccAuto400File = root.appendingPathComponent("cc-auto-400k.jsonl")
        let ccAuto400Lines = ccAuto200Lines
            .replacingOccurrences(of: #""cache_read_input_tokens":160000"#, with: #""cache_read_input_tokens":364000"#)
            .replacingOccurrences(of: #""preTokens":168000"#, with: #""preTokens":372000"#)
        try ccAuto400Lines.write(to: ccAuto400File, atomically: true, encoding: .utf8)
        let cc400Attrs = try #require(ParserUtilities.fileAttributes(at: ccAuto400File.path))
        let cc400Summary = try #require(try ccParser.parseSummary(file: DiscoveredSessionFile(
            source: .claudeCode, filePath: ccAuto400File.path, fileSize: cc400Attrs.size, modifiedAt: cc400Attrs.modifiedAt, sessionIdHint: "cc-400"
        )))
        #expect(SessionContextTrajectory.build(from: cc400Summary, pricing: catalog).primaryContextLimit == 400_000)
    }

    @Test("Quota cycle archival merges legacy unscoped history, harvests completed cycles permanently, bounds per window, and filters idle 0% ghosts")
    func testQuotaHistoryRetentionAndCycleArchivalRecovery() throws {
        let catalog = PricingCatalog.defaultCatalog
        let prevReset = Date(timeIntervalSince1970: 1_797_169_237) // 2026-12-13T13:40:37Z
        let curReset = prevReset.addingTimeInterval(7 * 86400)   // 2026-12-20T13:40:37Z
        let now = prevReset.addingTimeInterval(42 * 3600)        // ~1.75 days into new cycle

        let geminiWeekly = QuotaWindow(
            id: "gemini-weekly",
            label: "Gemini · 7 天",
            usedPercent: 32.77,
            windowMinutes: 10080,
            resetsAt: curReset,
            isModelPool: true
        )
        let gemini5hIdle = QuotaWindow(
            id: "gemini-5h",
            label: "Gemini · 5 小时",
            usedPercent: 0,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(5 * 3600),
            isModelPool: true
        )
        let thirdParty5h = QuotaWindow(
            id: "3p-5h",
            label: "Claude / GPT · 5 小时",
            usedPercent: 0,
            windowMinutes: 300,
            resetsAt: nil,
            isModelPool: true
        )

        // Build sessions in both previous weekly cycle and current weekly cycle
        let prevUsage = TokenUsage(inputTokens: 4_000_000, cacheReadTokens: 100_000_000, cacheWriteTokens: 0, outputTokens: 800_000)
        let curUsage = TokenUsage(inputTokens: 2_000_000, cacheReadTokens: 50_000_000, cacheWriteTokens: 0, outputTokens: 400_000)
        let evPrev = UsageEvent(
            id: "ev-prev-g",
            timestamp: prevReset.addingTimeInterval(-2 * 86400),
            source: .antigravity,
            sessionId: "s-prev",
            model: "gemini-2.5-pro",
            projectName: "Retoken",
            usage: prevUsage
        )
        let evCur = UsageEvent(
            id: "ev-cur-g",
            timestamp: prevReset.addingTimeInterval(10 * 3600),
            source: .antigravity,
            sessionId: "s-cur",
            model: "gemini-2.5-pro",
            projectName: "Retoken",
            usage: curUsage
        )
        let sessions = [
            SessionSummary(
                id: "ag-prev", sessionId: "s-prev", source: .antigravity, title: "Prev",
                projectName: "Retoken", filePath: "/tmp/ag-prev", fileSize: 100, fileModifiedAt: prevReset.addingTimeInterval(-2 * 86400),
                startedAt: prevReset.addingTimeInterval(-2 * 86400), updatedAt: prevReset.addingTimeInterval(-2 * 86400),
                models: ["gemini-2.5-pro"], primaryModel: "gemini-2.5-pro", messageCount: 2, turnCount: 1, toolCallCount: 0,
                totalUsage: prevUsage, usageEvents: [evPrev]
            ),
            SessionSummary(
                id: "ag-cur", sessionId: "s-cur", source: .antigravity, title: "Cur",
                projectName: "Retoken", filePath: "/tmp/ag-cur", fileSize: 100, fileModifiedAt: now,
                startedAt: prevReset.addingTimeInterval(10 * 3600), updatedAt: now,
                models: ["gemini-2.5-pro"], primaryModel: "gemini-2.5-pro", messageCount: 2, turnCount: 1, toolCallCount: 0,
                totalUsage: curUsage, usageEvents: [evCur]
            )
        ]

        // 1. Legacy unscoped `"antigravity"` still holds previous-cycle peak (62.15%) + early current-cycle samples,
        //    while scoped `"antigravity::dev@example.com"` already exists and was flooded by 220 noisy `3p-5h` samples.
        var historyStore: [String: [QuotaHistorySample]] = [
            "antigravity": [
                QuotaHistorySample(timestamp: prevReset.addingTimeInterval(-4 * 3600), windowId: "gemini-weekly", usedPercent: 58.67, resetsAt: prevReset),
                QuotaHistorySample(timestamp: prevReset.addingTimeInterval(-12 * 60), windowId: "gemini-weekly", usedPercent: 62.15, resetsAt: prevReset),
                QuotaHistorySample(timestamp: prevReset.addingTimeInterval(-4 * 60), windowId: "gemini-weekly", usedPercent: 62.11, resetsAt: prevReset),
                QuotaHistorySample(timestamp: prevReset.addingTimeInterval(3600), windowId: "gemini-weekly", usedPercent: 4.88, resetsAt: curReset)
            ],
            "antigravity::dev@example.com": (0..<220).map { i in
                QuotaHistorySample(
                    timestamp: now.addingTimeInterval(-Double(220 - i) * 300),
                    windowId: "3p-5h",
                    usedPercent: 0,
                    resetsAt: nil
                )
            } + [
                QuotaHistorySample(timestamp: now.addingTimeInterval(-3600), windowId: "gemini-weekly", usedPercent: 31.12, resetsAt: curReset)
            ]
        ]

        // Pre-existing cycle archive with a real 5h cycle AND an overlapping idle 0% ghost 5h cycle
        let real5hReset = now.addingTimeInterval(-6 * 3600)
        let real5hStart = real5hReset.addingTimeInterval(-5 * 3600)
        let ghost5hReset = real5hReset.addingTimeInterval(-67 * 60)
        let ghost5hStart = ghost5hReset.addingTimeInterval(-5 * 3600)
        var cycleStore: [String: [QuotaCycleRecord]] = [
            "antigravity::dev@example.com": [
                QuotaCycleRecord(
                    source: .antigravity, windowId: "gemini-5h", windowLabel: "Gemini · 5 小时",
                    windowMinutes: 300, cycleStart: real5hStart, resetsAt: real5hReset,
                    peakUsedPercent: 17.33, lastUsedPercent: 17.33, lastObservedAt: real5hReset.addingTimeInterval(-180),
                    totalTokens: 57_000_000, costUSD: 20.0, turnCount: 300,
                    inferredTotalCostUSD: 115.4, inferredTotalTokens: 328_909_405, isLocalOnly: false
                ),
                QuotaCycleRecord(
                    source: .antigravity, windowId: "gemini-5h", windowLabel: "Gemini · 5 小时",
                    windowMinutes: 300, cycleStart: ghost5hStart, resetsAt: ghost5hReset,
                    peakUsedPercent: 0, lastUsedPercent: 0, lastObservedAt: ghost5hStart.addingTimeInterval(1500),
                    totalTokens: 0, costUSD: 0, turnCount: 0,
                    inferredTotalCostUSD: nil, inferredTotalTokens: nil, isLocalOnly: false
                )
            ]
        ]

        let matchedUsages = QuotaForecastEngine.computeWindowCycleUsages(
            for: .antigravity,
            windows: [geminiWeekly, gemini5hIdle, thirdParty5h],
            sessions: sessions,
            pricing: catalog,
            now: now
        )

        let historyUpdate = AccountQuotaClient.recordHistorySamples(
            for: .antigravity,
            accountLabel: "dev@example.com",
            windows: [geminiWeekly, gemini5hIdle, thirdParty5h],
            matchedUsages: matchedUsages,
            observedAt: now,
            in: &historyStore
        )

        // Legacy key must be merged & consumed when only one scoped account exists
        #expect(historyStore["antigravity"] == nil)
        let retainedWeekly = historyUpdate.retained.filter { $0.windowId == "gemini-weekly" }
        // 220 noisy `3p-5h` samples must NOT evict `gemini-weekly` samples!
        #expect(retainedWeekly.contains { abs($0.usedPercent - 62.15) < 0.01 })
        #expect(retainedWeekly.contains { abs($0.usedPercent - 4.88) < 0.01 })
        #expect(retainedWeekly.contains { abs($0.usedPercent - 32.77) < 0.01 })

        let groupedCycles = AccountQuotaClient.recordCycleArchive(
            for: .antigravity,
            accountLabel: "dev@example.com",
            windows: [geminiWeekly, gemini5hIdle, thirdParty5h],
            matchedUsages: matchedUsages,
            providerHistory: historyUpdate.unpruned,
            sessions: sessions,
            pricing: catalog,
            observedAt: now,
            in: &cycleStore
        )

        // Previous weekly cycle MUST now be permanently persisted in `cycleStore` with official peak 62.15%
        let weeklyRecords = try #require(groupedCycles["gemini-weekly"])
        let archivedPrev = try #require(weeklyRecords.first { abs($0.resetsAt.timeIntervalSince(prevReset)) <= 900 })
        #expect(archivedPrev.isLocalOnly == false)
        #expect(abs(archivedPrev.peakUsedPercent - 62.15) < 0.01)
        #expect(archivedPrev.totalTokens == prevUsage.totalTokens)
        let expectedPrevCost = catalog.estimateCostUSD(model: "gemini-2.5-pro", usage: prevUsage)
        #expect(abs(archivedPrev.costUSD - expectedPrevCost) < 0.01)
        let inferred = try #require(archivedPrev.inferredTotalCostUSD)
        #expect(abs(inferred - (expectedPrevCost / 0.6215)) < 0.1)

        // Even if historySamples is completely empty later, buildHistoricalCycles STILL shows official `已结束` (NOT `仅本地`!)
        let historicalWithoutSamples = QuotaForecastEngine.buildHistoricalCycles(
            for: .antigravity,
            window: geminiWeekly,
            archivedCycles: weeklyRecords,
            historySamples: [],
            orderedSourceSessions: sessions,
            pricing: catalog,
            now: now
        )
        #expect(historicalWithoutSamples.count == 1)
        #expect(historicalWithoutSamples[0].isLocalOnly == false)
        #expect(abs(historicalWithoutSamples[0].peakUsedPercent - 62.15) < 0.01)

        // Idle 0% `gemini-5h` window must NOT create a new ghost cycle, AND pre-existing 0% ghost must be pruned!
        let fiveHourRecords = try #require(groupedCycles["gemini-5h"])
        #expect(fiveHourRecords.count == 1)
        #expect(abs(fiveHourRecords[0].peakUsedPercent - 17.33) < 0.01)

        // Rolling 5h local backfill must NOT fabricate an overlapping `仅本地` cycle on top of an official 5h cycle
        let active5hStart = real5hReset.addingTimeInterval(2 * 3600) // shifted 2h gap after previous 5h cycle
        let active5hReset = active5hStart.addingTimeInterval(5 * 3600)
        let active5hNow = active5hStart.addingTimeInterval(1800)
        let active5hWin = QuotaWindow(
            id: "gemini-5h",
            label: "Gemini · 5 小时",
            usedPercent: 4.0,
            windowMinutes: 300,
            resetsAt: active5hReset,
            isModelPool: true
        )
        let evInsideReal5h = UsageEvent(
            id: "ev-real-5h",
            timestamp: real5hStart.addingTimeInterval(2 * 3600),
            source: .antigravity,
            sessionId: "s-5h",
            model: "gemini-2.5-pro",
            projectName: "Retoken",
            usage: curUsage
        )
        let fiveHourSession = SessionSummary(
            id: "ag-5h", sessionId: "s-5h", source: .antigravity, title: "5h",
            projectName: "Retoken", filePath: "/tmp/ag-5h", fileSize: 100, fileModifiedAt: real5hStart.addingTimeInterval(2 * 3600),
            startedAt: real5hStart.addingTimeInterval(2 * 3600), updatedAt: real5hStart.addingTimeInterval(2 * 3600),
            models: ["gemini-2.5-pro"], primaryModel: "gemini-2.5-pro", messageCount: 2, turnCount: 1, toolCallCount: 0,
            totalUsage: curUsage, usageEvents: [evInsideReal5h]
        )
        let fiveHourHistorical = QuotaForecastEngine.buildHistoricalCycles(
            for: .antigravity,
            window: active5hWin,
            archivedCycles: fiveHourRecords,
            historySamples: [],
            orderedSourceSessions: [fiveHourSession],
            pricing: catalog,
            now: active5hNow
        )
        #expect(fiveHourHistorical.count == 1)
        #expect(fiveHourHistorical[0].isLocalOnly == false)
        #expect(abs(fiveHourHistorical[0].peakUsedPercent - 17.33) < 0.01)

        // 2. Multi-account safety: if two scoped accounts exist, legacy unscoped key must NOT be merged into either
        var multiStore: [String: [QuotaHistorySample]] = [
            "antigravity": [
                QuotaHistorySample(timestamp: prevReset.addingTimeInterval(-3600), windowId: "gemini-weekly", usedPercent: 55, resetsAt: prevReset)
            ],
            "antigravity::a@example.com": [],
            "antigravity::b@example.com": []
        ]
        let multiResult = AccountQuotaClient.recordHistorySamples(
            for: .antigravity,
            accountLabel: "b@example.com",
            windows: [geminiWeekly],
            matchedUsages: matchedUsages,
            observedAt: now,
            in: &multiStore
        )
        #expect(multiStore["antigravity"] != nil)
        #expect(!multiResult.retained.contains { abs($0.usedPercent - 55) < 0.01 })

        // 3. Single-window compaction (400 samples across 2 cycles) caps at 240 while keeping cycle start, peak, and recent tail
        var denseSamples: [QuotaHistorySample] = []
        for i in 0..<200 {
            let pct = Double(i) * 0.3 // 0 -> 59.7
            denseSamples.append(
                QuotaHistorySample(
                    timestamp: prevReset.addingTimeInterval(-Double(200 - i) * 1800),
                    windowId: "gemini-weekly",
                    usedPercent: pct,
                    resetsAt: prevReset,
                    observedTokens: i == 10 ? 100_000 : nil,
                    observedCostUSD: i == 10 ? 1.5 : nil
                )
            )
        }
        for i in 0..<200 {
            let pct = Double(i) * 0.15 // 0 -> 29.85
            denseSamples.append(
                QuotaHistorySample(
                    timestamp: prevReset.addingTimeInterval(Double(i + 1) * 720),
                    windowId: "gemini-weekly",
                    usedPercent: pct,
                    resetsAt: curReset,
                    observedTokens: i == 0 ? 50_000 : nil,
                    observedCostUSD: i == 0 ? 0.5 : nil
                )
            )
        }
        var denseStore: [String: [QuotaHistorySample]] = ["antigravity::dev@example.com": denseSamples]
        let denseUpdate = AccountQuotaClient.recordHistorySamples(
            for: .antigravity,
            accountLabel: "dev@example.com",
            windows: [geminiWeekly],
            matchedUsages: matchedUsages,
            observedAt: now,
            in: &denseStore
        )
        let compactedWeekly = denseUpdate.retained.filter { $0.windowId == "gemini-weekly" }
        #expect(compactedWeekly.count <= 240)
        // Earliest sample of cycle 1, peak of cycle 1, and earliest cost anchor of cycle 2 must all survive compaction
        #expect(compactedWeekly.first?.timestamp == denseSamples.first?.timestamp)
        #expect(compactedWeekly.contains { $0.resetsAt == prevReset && abs($0.usedPercent - 59.7) < 0.01 })
        #expect(compactedWeekly.contains { $0.resetsAt == curReset && $0.observedCostUSD == 0.5 })
    }

    @Test("PricingCatalog normalizes dot versions, anchors short model tokens, aligns contextWindow precedence, and rejects non-finite inputs")
    func testPricingDotVersionMatchingBoundariesAndContextWindowSafety() {
        var catalog = PricingCatalog.defaultCatalog

        // Dot-versioned Claude IDs must resolve to specific 4.6/4.5 rates ($5/M) instead of generic claude-opus ($15/M)
        let opus46 = catalog.rate(for: "claude-opus-4.6")
        #expect(opus46.pattern == "claude-opus-4-6")
        #expect(opus46.inputPerMillion == 5.0)
        let opus45 = catalog.rate(for: "claude-opus-4.5")
        #expect(opus45.pattern == "claude-opus-4-5")
        #expect(opus45.inputPerMillion == 5.0)
        let sonnet45 = catalog.rate(for: "claude-sonnet-4.5")
        #expect(sonnet45.pattern == "claude-sonnet-4-5")

        // Short patterns like `o3`/`o1` must respect token boundaries (no false hit on `gemini-pro3` or `demo1-chat`)
        let pro3Rate = catalog.rate(for: "gemini-pro3")
        #expect(pro3Rate.pattern != "o3")
        let demo1Rate = catalog.rate(for: "demo1-chat")
        #expect(demo1Rate.pattern != "o1")
        #expect(catalog.rate(for: "o3").pattern == "o3")
        #expect(catalog.rate(for: "openai/o3-mini").pattern == "o3-mini")

        // `contextWindowLimit(for:)` must honor longest-match precedence between synced and built-in rules
        catalog.syncedRates = [
            "claude-sonnet-4-6-extended": ModelRate(
                pattern: "claude-sonnet-4-6-extended",
                displayName: "Claude Sonnet 4.6 Extended",
                provider: .anthropic,
                inputPerMillion: 3.0,
                cacheReadPerMillion: 0.3,
                cacheWritePerMillion: 3.75,
                outputPerMillion: 15.0,
                source: .modelsDev,
                contextWindowTokens: 500_000
            )
        ]
        #expect(catalog.contextWindowLimit(for: "claude-sonnet-4-6-extended") == 500_000)

        // Safe context window input parsing: never crash on infinity/overflow and never return 0
        #expect(PricingCatalog.parseContextWindowInput("1e309") == nil)
        #expect(PricingCatalog.parseContextWindowInput("inf") == nil)
        #expect(PricingCatalog.parseContextWindowInput("NaN") == nil)
        #expect(PricingCatalog.parseContextWindowInput("-500") == nil)
        #expect(PricingCatalog.parseContextWindowInput("0.0001k") == nil)
        #expect(PricingCatalog.parseContextWindowInput("99999999999999999999k") == nil)
        #expect(PricingCatalog.parseContextWindowInput("200k") == 200_000)
        #expect(PricingCatalog.parseContextWindowInput("1m") == 1_048_576)
        #expect(PricingCatalog.parseContextWindowInput("512K") == 524_288)
    }

    @Test("AntigravityTelemetryReader safely rejects overflowing protobuf lengths and invalid wire types")
    func testProtobufOverflowAndMaliciousLengthDelimitedSafety() {
        // Field 1, wireType 2 (tag = 0x0A), followed by huge varint length (Int64.max) that would overflow offset + len
        let overflowingBytes = Data([0x0A, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F, 0x01, 0x02])
        #expect(AntigravityTelemetryReader.decodeStepMetadata(overflowingBytes, stepIndex: 1) == nil)

        // Field 1, invalid wireType 7 (tag = 0x0F): skipField fails and outer loop must break cleanly instead of spinning
        let invalidWireBytes = Data([0x0F, 0x01, 0x02, 0x03])
        #expect(AntigravityTelemetryReader.decodeStepMetadata(invalidWireBytes, stepIndex: 2) == nil)
    }

    @Test("UsageAnalytics exports local-timezone CSV, bounds future timestamps, and handles DST 23h/25h hourly series")
    func testAnalyticsTimezoneCSVAndDSTHourlyAndFutureCutoff() throws {
        // 1. UTC+8 CSV date formatting must NOT shift midnight back by 1 day
        var shanghaiCal = Calendar(identifier: .gregorian)
        shanghaiCal.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let dayStart = try #require(shanghaiCal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 0, minute: 0)))
        let eventInDay = try #require(shanghaiCal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9, minute: 30)))
        let futureTomorrow = try #require(shanghaiCal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12, minute: 0)))

        let usage1 = TokenUsage(inputTokens: 1000, outputTokens: 200)
        let usageFuture = TokenUsage(inputTokens: 9999, outputTokens: 999)
        let ev1 = UsageEvent(id: "e1", timestamp: eventInDay, source: .codex, sessionId: "s1", model: "gpt-5", projectName: "Toki", usage: usage1)
        let evFuture = UsageEvent(id: "e2", timestamp: futureTomorrow, source: .codex, sessionId: "s1", model: "gpt-5", projectName: "Toki", usage: usageFuture)
        let session = SessionSummary(
            id: "codex:s1", sessionId: "s1", source: .codex, title: "TZ Test", projectName: "Toki",
            filePath: "/tmp/tz.jsonl", fileSize: 100, fileModifiedAt: eventInDay,
            startedAt: eventInDay, updatedAt: eventInDay, models: ["gpt-5"], primaryModel: "gpt-5",
            messageCount: 2, turnCount: 2, toolCallCount: 0, totalUsage: usage1 + usageFuture,
            usageEvents: [ev1, evFuture]
        )

        // `.last7Days` must exclude tomorrow's future event and export local date `2026-12-15` (not `2026-12-14`)
        let snap7 = UsageAnalyticsEngine.compute(
            sessions: [session],
            timeRange: .last7Days,
            pricing: .defaultCatalog,
            referenceDate: eventInDay,
            calendar: shanghaiCal,
            heatmapWeeks: 0
        )
        #expect(snap7.totalUsage == usage1)
        #expect(snap7.activeDays == 1)
        let csv7 = snap7.exportCSV(pricing: .defaultCatalog, timeRange: .last7Days, calendar: shanghaiCal)
        #expect(csv7.contains("Daily,2026-12-15,"))
        #expect(!csv7.contains("Daily,2026-12-14,"))
        #expect(dayStart <= eventInDay)

        // 2. DST Spring-Forward (America/Los_Angeles 2026-03-08 has 23 hours; 02:00 does not exist)
        var laCal = Calendar(identifier: .gregorian)
        laCal.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let dstSpringRef = try #require(laCal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 15, minute: 0)))
        let dstSpring930 = try #require(laCal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 9, minute: 30)))
        let springSession = SessionSummary(
            id: "claude:spring", sessionId: "spring", source: .claudeCode, title: "DST Spring", projectName: "Toki",
            filePath: "/tmp/spring.jsonl", fileSize: 50, fileModifiedAt: dstSpring930,
            startedAt: dstSpring930, updatedAt: dstSpring930, models: ["claude-sonnet-4-6"], primaryModel: "claude-sonnet-4-6",
            messageCount: 1, turnCount: 1, toolCallCount: 0, totalUsage: usage1,
            usageEvents: [UsageEvent(id: "sp1", timestamp: dstSpring930, source: .claudeCode, sessionId: "spring", model: "claude-sonnet-4-6", projectName: "Toki", usage: usage1)]
        )
        let springSnap = UsageAnalyticsEngine.compute(
            sessions: [springSession], timeRange: .today, pricing: .defaultCatalog,
            referenceDate: dstSpringRef, calendar: laCal, heatmapWeeks: 0
        )
        #expect(springSnap.hourlySeries.count == 23)
        let nonZeroSpring = springSnap.hourlySeries.filter { !$0.usage.isZero }
        #expect(nonZeroSpring.count == 1)
        #expect(laCal.component(.hour, from: nonZeroSpring[0].date) == 9)

        // 3. DST Fall-Back (America/Los_Angeles 2026-11-01 has 25 hours; two distinct 01:00 hours)
        let dstFallStart = try #require(laCal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 0, minute: 0)))
        let first1AM = dstFallStart.addingTimeInterval(3600 + 600)   // 01:10 PDT
        let second1AM = dstFallStart.addingTimeInterval(7200 + 600)  // 01:10 PST
        let fallRef = dstFallStart.addingTimeInterval(12 * 3600)
        let fallUsageA = TokenUsage(inputTokens: 111, outputTokens: 11)
        let fallUsageB = TokenUsage(inputTokens: 222, outputTokens: 22)
        let fallSession = SessionSummary(
            id: "claude:fall", sessionId: "fall", source: .claudeCode, title: "DST Fall", projectName: "Toki",
            filePath: "/tmp/fall.jsonl", fileSize: 50, fileModifiedAt: second1AM,
            startedAt: first1AM, updatedAt: second1AM, models: ["claude-sonnet-4-6"], primaryModel: "claude-sonnet-4-6",
            messageCount: 2, turnCount: 2, toolCallCount: 0, totalUsage: fallUsageA + fallUsageB,
            usageEvents: [
                UsageEvent(id: "f1", timestamp: first1AM, source: .claudeCode, sessionId: "fall", model: "claude-sonnet-4-6", projectName: "Toki", usage: fallUsageA),
                UsageEvent(id: "f2", timestamp: second1AM, source: .claudeCode, sessionId: "fall", model: "claude-sonnet-4-6", projectName: "Toki", usage: fallUsageB)
            ]
        )
        let fallSnap = UsageAnalyticsEngine.compute(
            sessions: [fallSession], timeRange: .today, pricing: .defaultCatalog,
            referenceDate: fallRef, calendar: laCal, heatmapWeeks: 0
        )
        #expect(fallSnap.hourlySeries.count == 25)
        let nonZeroFall = fallSnap.hourlySeries.filter { !$0.usage.isZero }
        #expect(nonZeroFall.count == 2)
        #expect(nonZeroFall[0].usage == fallUsageA)
        #expect(nonZeroFall[1].usage == fallUsageB)
    }

    @Test("Parsers isolate colliding Claude subagent filenames, deduplicate Antigravity duplicate step_index, and handle Codex structured errors & resets")
    func testParsersSubagentKeysDuplicateStepIndexAndCodexResets() throws {
        let fm = FileManager.default
        let root = try makeTempDir()
        defer { try? fm.removeItem(at: root) }

        // 1. ClaudeCodeParser: two subagents with identical filename under different parent sessions must not collide
        let subA = root.appendingPathComponent("projA/parent-a/subagents/agent-worker.jsonl")
        let subB = root.appendingPathComponent("projA/parent-b/subagents/agent-worker.jsonl")
        try fm.createDirectory(at: subA.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: subB.deletingLastPathComponent(), withIntermediateDirectories: true)
        let claudeLineA = #"{"type":"assistant","isSidechain":true,"sessionId":"parent-a","requestId":"ra1","timestamp":"2026-12-14T10:00:00Z","message":{"id":"ma1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"Task A"}],"usage":{"input_tokens":100,"output_tokens":50}}}"#
        let claudeLineB = #"{"type":"assistant","isSidechain":true,"sessionId":"parent-b","requestId":"rb1","timestamp":"2026-12-14T10:01:00Z","message":{"id":"mb1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"Task B"}],"usage":{"input_tokens":200,"output_tokens":60}}}"#
        try (claudeLineA + "\n").write(to: subA, atomically: true, encoding: .utf8)
        try (claudeLineB + "\n").write(to: subB, atomically: true, encoding: .utf8)

        let claudeParser = ClaudeCodeParser()
        // Verify trailing slash on root path still discovers files
        let discovered = claudeParser.discoverSessionFiles(in: [root.path + "/"])
        #expect(discovered.count == 2)
        let fileA = try #require(discovered.first { $0.filePath.contains("parent-a") })
        let fileB = try #require(discovered.first { $0.filePath.contains("parent-b") })
        let sumA = try #require(try claudeParser.parseSummary(file: fileA))
        let sumB = try #require(try claudeParser.parseSummary(file: fileB))
        #expect(sumA.id != sumB.id)
        #expect(sumA.sessionId != sumB.sessionId)
        #expect(sumA.parentSessionId == "parent-a")
        #expect(sumB.parentSessionId == "parent-b")
        #expect(sumA.usageEvents.first?.sessionId == sumA.sessionId)
        #expect(sumB.usageEvents.first?.sessionId == sumB.sessionId)

        // 2. AntigravityParser: duplicate step_index (RUNNING -> DONE) must not double-count messages/tools or create duplicate IDs
        let agFile = root.appendingPathComponent("ag-dup/.system_generated/logs/transcript_full.jsonl")
        try fm.createDirectory(at: agFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let agLines = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-14T10:00:00Z","content":"Run git status"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"RUNNING","created_at":"2026-12-14T10:00:01Z","model":"gemini-3-pro","input_tokens":500,"cache_read_tokens":0,"output_tokens":50,"content":"Working...","tool_calls":[{"name":"run_command","args":{"CommandLine":"git status"}}]}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-14T10:00:03Z","model":"gemini-3-pro","input_tokens":500,"cache_read_tokens":0,"output_tokens":120,"content":"Done.","tool_calls":[{"name":"run_command","args":{"CommandLine":"git status"}}]}"#,
            #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-14T10:00:04Z","content":"fatal: not a git repository"}"#
        ].joined(separator: "\n") + "\n"
        try agLines.write(to: agFile, atomically: true, encoding: .utf8)

        let agParser = AntigravityParser()
        let agDiscovered = try #require(agParser.discoverSessionFiles(in: [root.path]).first)
        let agSum = try #require(try agParser.parseSummary(file: agDiscovered))
        #expect(agSum.messageCount == 2) // 1 user + 1 deduplicated planner step
        #expect(agSum.toolCallCount == 1)
        let rcStat = try #require(agSum.toolStats.first { $0.name == "run_command" })
        #expect(rcStat.callCount == 1)
        #expect(rcStat.errorCount == 1) // `fatal:` caught by broadened ASCII filter
        let agTranscript = try agParser.parseTranscript(filePath: agFile.path, sessionId: agSum.sessionId)
        let uniqueMsgIds = Set(agTranscript.messages.map(\.id))
        #expect(uniqueMsgIds.count == agTranscript.messages.count)
        #expect(agTranscript.messages.first(where: { $0.id == "ag-a-1" })?.text == "Done.")

        // 3. CodexParser: structured JSON tool error output & cumulative reset without last_token_usage
        let codexFile = root.appendingPathComponent("rollout-2026-12-14.jsonl")
        let codexLines = [
            #"{"timestamp":"2026-12-14T11:00:00Z","type":"session_meta","payload":{"id":"codex-reset","cwd":"/tmp/demo"}}"#,
            #"{"timestamp":"2026-12-14T11:00:01Z","type":"turn_context","payload":{"model":"gpt-5-codex"}}"#,
            #"{"timestamp":"2026-12-14T11:00:02Z","type":"response_item","payload":{"type":"function_call","call_id":"fc1","name":"shell","arguments":"{\"cmd\":\"false\"}"}}"#,
            #"{"timestamp":"2026-12-14T11:00:03Z","type":"response_item","payload":{"type":"function_call_output","call_id":"fc1","output":{"exit_code":1,"stderr":"boom"}}}"#,
            #"{"timestamp":"2026-12-14T11:00:04Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":0,"output_tokens":200}}}}"#,
            // Counter drops to 300/50 without last_token_usage (cumulative reset)
            #"{"timestamp":"2026-12-14T11:00:10Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":300,"cached_input_tokens":0,"output_tokens":50}}}}"#
        ].joined(separator: "\n") + "\n"
        try codexLines.write(to: codexFile, atomically: true, encoding: .utf8)

        let codexParser = CodexParser()
        let codexDisc = try #require(codexParser.discoverSessionFiles(in: [root.path]).first { $0.filePath.contains("rollout-2026-12-14") })
        let codexSum = try #require(try codexParser.parseSummary(file: codexDisc))
        #expect(codexSum.totalUsage.inputTokens == 1300)
        #expect(codexSum.totalUsage.outputTokens == 250)
        #expect(codexSum.toolStats.first(where: { $0.name == "shell" })?.errorCount == 1)
        let codexTranscript = try codexParser.parseTranscript(filePath: codexFile.path, sessionId: codexSum.sessionId)
        let transcriptOut = codexTranscript.messages.compactMap(\.usage).reduce(0) { $0 + $1.outputTokens }
        #expect(transcriptOut == 250)
    }

    @Test("SessionDiffBuilder aligns leading turns, handles /dev/null and Delete File patches, and preserves large fallback line counts")
    func testSessionDiffBuilderDeletionsTurnAlignmentAndLargeFallback() {
        let unifiedDeletePatch = """
        diff --git a/Sources/Keep.swift b/Sources/Keep.swift
        --- a/Sources/Keep.swift
        +++ b/Sources/Keep.swift
        @@ -1 +1 @@
        -let a = 1
        +let a = 2
        diff --git a/Sources/Removed.swift b/Sources/Removed.swift
        --- a/Sources/Removed.swift
        +++ /dev/null
        @@ -1,2 +0,0 @@
        -let dead1 = true
        -let dead2 = false
        """
        let applyPatchDeleteAndMove = """
        *** Begin Patch
        *** Delete File: Sources/Gone.swift
        *** Update File: Sources/OldName.swift
        *** Move to: Sources/NewName.swift
        @@
        -old
        +new
        *** End Patch
        """
        let messages = [
            TranscriptMessage(id: "sys-0", role: .system, text: "Init"),
            TranscriptMessage(
                id: "asst-0",
                role: .assistant,
                toolCalls: [
                    ToolCallItem(id: "tc0", name: "apply_patch", argumentsPreview: "patch", rawArguments: unifiedDeletePatch)
                ]
            ),
            TranscriptMessage(id: "user-1", role: .user, text: "Now clean up"),
            TranscriptMessage(
                id: "asst-1",
                role: .assistant,
                toolCalls: [
                    ToolCallItem(id: "tc1", name: "apply_patch", argumentsPreview: "patch", rawArguments: applyPatchDeleteAndMove)
                ]
            )
        ]

        let diffs = SessionDiffBuilder.buildDiffs(from: messages, projectPath: "/repo")
        let keep = diffs.values.first { $0.fileName == "Keep.swift" }
        let removed = diffs.values.first { $0.fileName == "Removed.swift" }
        let gone = diffs.values.first { $0.fileName == "Gone.swift" }
        let renamed = diffs.values.first { $0.fileName == "NewName.swift" }

        #expect(keep?.totalAdded == 1 && keep?.totalRemoved == 1)
        #expect(keep?.hunks.first?.turnIndex == 1)
        #expect(removed?.hunks.first?.action == "删除")
        #expect(removed?.totalRemoved == 2)
        #expect(gone?.hunks.first?.action == "删除")
        #expect(gone?.hunks.first?.turnIndex == 2) // First `.user` after leading non-user starts Turn 2!
        #expect(renamed?.hunks.first?.action == "重命名")
        #expect(renamed?.totalAdded == 1 && renamed?.totalRemoved == 1)

        // Large-edit fallback (500 x 500 > 160,000) reports true added/removed counts and an omission header
        let oldBig = (0..<500).map { "old-line-\($0)" }.joined(separator: "\n")
        let newBig = (0..<450).map { "new-line-\($0)" }.joined(separator: "\n")
        let bigDiff = SessionDiffBuilder.computeLineDiff(oldText: oldBig, newText: newBig)
        #expect(bigDiff.removed == 500)
        #expect(bigDiff.added == 450)
        #expect(bigDiff.lines.contains { $0.kind == .hunkHeader && $0.text.contains("省略") })
    }

    @Test("SessionIndexStore negatively caches empty files and SessionSearchIndex pushes allowedSessionIds to SQL, ignores operators, and syncs annotations")
    func testSessionIndexStoreNegativeCachingAndSearchIndexFixes() async throws {
        let fm = FileManager.default
        let root = try makeTempDir()
        defer { try? fm.removeItem(at: root) }

        // 1. Negative caching of metadata-only `.jsonl` file where parseSummary returns nil
        let metaOnlyFile = root.appendingPathComponent("meta-only.jsonl")
        try #"{"type":"summary","summary":"snapshot only"}"#.appending("\n").write(to: metaOnlyFile, atomically: true, encoding: .utf8)
        let cacheURL = root.appendingPathComponent("index.plist")
        let store = SessionIndexStore(cacheURL: cacheURL)
        let configs = [SourceConfiguration(source: .claudeCode, isEnabled: true, customPaths: [root.path])]

        let firstScan = await store.scan(configurations: configs)
        #expect(firstScan.parsedFileCount == 1)
        #expect(firstScan.sessions.isEmpty)
        let secondScan = await store.scan(configurations: configs)
        #expect(secondScan.parsedFileCount == 0)
        #expect(secondScan.cacheHitCount == 1)

        // 2. FTS5 search fixes: punctuation operators, SQL allowedSessionIds pushdown past 240 rows, and annotation sync
        let prolificFile = root.appendingPathComponent("prolific.jsonl")
        let starredFile = root.appendingPathComponent("starred.jsonl")
        var prolificLines: [String] = []
        for i in 0..<260 {
            prolificLines.append(#"{"type":"assistant","sessionId":"prolific-s","requestId":"p\#(i)","timestamp":"2026-12-14T12:00:00Z","message":{"id":"pm\#(i)","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"needle = 1 repeated block \#(i)"}],"usage":{"input_tokens":10,"output_tokens":5}}}"#)
        }
        try (prolificLines.joined(separator: "\n") + "\n").write(to: prolificFile, atomically: true, encoding: .utf8)
        try (#"{"type":"assistant","sessionId":"starred-s","requestId":"st1","timestamp":"2026-12-10T08:00:00Z","message":{"id":"sm1","role":"assistant","model":"claude-sonnet-4-6","content":[{"type":"text","text":"needle = 1 inside starred session"}],"usage":{"input_tokens":10,"output_tokens":5}}}"# + "\n").write(to: starredFile, atomically: true, encoding: .utf8)

        let parser = ClaudeCodeParser()
        let files = parser.discoverSessionFiles(in: [root.path])
        let summaries = files.compactMap { try? parser.parseSummary(file: $0) }
        let starredSummary = try #require(summaries.first { $0.sessionId == "starred-s" })

        let dbURL = root.appendingPathComponent("fts.sqlite")
        let searchIndex = SessionSearchIndex(databaseURL: dbURL)
        _ = await searchIndex.syncIndex(sessions: summaries)

        // Operator query `"needle = 1"` must ignore standalone `=` and still match both sessions
        let opHits = await searchIndex.search(query: "needle = 1", limit: 10)
        #expect(opHits.count == 2)

        // Filtering to only the older starred session must NOT be dropped even though `prolific-s` has 260 docs > 240
        let starredOnlyHits = await searchIndex.search(query: "needle", allowedSessionIds: [starredSummary.id], limit: 10)
        #expect(starredOnlyHits.count == 1)
        #expect(starredOnlyHits[0].sessionId == starredSummary.id)

        // Re-running syncIndex with a new annotation on an unchanged file must index the annotation
        let ann = SessionAnnotation(sessionId: starredSummary.id, isStarred: true, tags: ["architecture"], note: "quantum-cache-fix")
        _ = await searchIndex.syncIndex(sessions: summaries, annotations: [starredSummary.id: ann])
        let noteHits = await searchIndex.search(query: "quantum-cache-fix", scope: .notes)
        #expect(noteHits.count == 1)
        #expect(noteHits[0].sessionId == starredSummary.id)
    }

    @Test("ToolUsageAnalytics filters inventory by sourceFilter, avoids MCP prefix/plugin cross-attribution, and keeps true plugin sessionCount > 8")
    func testToolUsageAnalyticsSourceFilterMCPAttributionAndPluginSessionCount() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let agSkill = InstalledSkill(
            name: "ag-only-skill", folderName: "ag-only-skill", description: "",
            provider: .antigravity, scope: .userGlobal,
            directoryPath: "/tmp/.gemini/skills/ag-only-skill", skillFilePath: "/tmp/.gemini/skills/ag-only-skill/SKILL.md",
            isSymlink: false, totalSizeBytes: 10, fileCount: 1, modifiedAt: now, bodyMarkdown: ""
        )
        let codexSkill = InstalledSkill(
            name: "codex-skill", folderName: "codex-skill", description: "",
            provider: .codex, scope: .plugin, pluginName: "acme",
            directoryPath: "/tmp/.codex/plugins/acme/skills/codex-skill", skillFilePath: "/tmp/.codex/plugins/acme/skills/codex-skill/SKILL.md",
            isSymlink: false, totalSizeBytes: 10, fileCount: 1, modifiedAt: now, bodyMarkdown: ""
        )
        let gitMCP = InstalledMCPServer(
            name: "git", provider: .codex, scope: .userGlobal, transport: .stdio,
            endpoint: "git-mcp", configFilePath: "/tmp/codex.toml"
        )
        let acmeDocsMCP = InstalledMCPServer(
            name: "docs", provider: .codex, scope: .plugin, pluginName: "acme",
            transport: .stdio, endpoint: "acme-docs", configFilePath: "/tmp/acme/mcp.json"
        )
        let acmeDbMCP = InstalledMCPServer(
            name: "db", provider: .codex, scope: .plugin, pluginName: "acme",
            transport: .stdio, endpoint: "acme-db", configFilePath: "/tmp/acme/mcp.json"
        )
        let acmePlugin = InstalledPlugin(
            identifier: "acme", displayName: "acme", description: "",
            provider: .codex, scope: .plugin, directoryPath: "/tmp/.codex/plugins/acme",
            isEnabled: true, isSymlink: false,
            skills: [codexSkill], mcpServers: [acmeDocsMCP, acmeDbMCP],
            totalSizeBytes: 100, modifiedAt: now
        )
        let inventory = ExtensionsInventory(
            plugins: [acmePlugin],
            standaloneSkills: [agSkill],
            builtInSkills: [],
            mcpServers: [gitMCP, acmeDocsMCP, acmeDbMCP],
            scannedAt: now
        )

        // 12 distinct Codex sessions calling `codex-skill`, `mcp__acme_docs__search`, and `mcp__github__list_prs`
        var sessions: [SessionSummary] = []
        for i in 0..<12 {
            let ts = now.addingTimeInterval(-Double(i) * 3600)
            sessions.append(SessionSummary(
                id: "codex:s-\(i)", sessionId: "s-\(i)", source: .codex, title: "Session \(i)", projectName: "Toki",
                filePath: "/tmp/s-\(i).jsonl", fileSize: 100, fileModifiedAt: ts,
                startedAt: ts, updatedAt: ts, models: ["gpt-5"], primaryModel: "gpt-5",
                messageCount: 2, turnCount: 1, toolCallCount: 2,
                toolStats: [
                    SessionToolStat(name: "mcp__acme_docs__search", callCount: 1, errorCount: 0),
                    SessionToolStat(name: "mcp__github__list_prs", callCount: 1, errorCount: 0)
                ],
                invokedSkills: ["codex-skill"],
                totalUsage: .zero,
                usageEvents: []
            ))
        }

        let profile = ToolUsageAnalyticsEngine.compute(
            sessions: sessions, inventory: inventory, horizon: .last30Days,
            sourceFilter: .codex, referenceDate: now
        )

        // Antigravity-only skill must be excluded when filtering to `.codex`
        #expect(!profile.skillAudits.contains { $0.skill.name == "ag-only-skill" })
        // `mcp__github__list_prs` must NOT falsely match `git`, and `mcp__acme_docs__search` must match ONLY `docs`, not `db`
        #expect(profile.mcpUsageById[gitMCP.id]?.callCount == 0)
        #expect(profile.mcpUsageById[acmeDocsMCP.id]?.callCount == 12)
        #expect(profile.mcpUsageById[acmeDbMCP.id]?.callCount == 0)
        // Plugin sessionCount must preserve exact 12 sessions (not capped at 8!)
        #expect(profile.pluginUsageById[acmePlugin.id]?.sessionCount == 12)
    }

    @Test("SkillManager TOML parser, plugin override isolation, safe removal guards, YAML escaping, StatusLine corrupt JSON protection, and LocalGit basename disambiguation")
    func testSkillManagerTOMLParsingOverrideIsolationAndSafetyGuards() throws {
        let fm = FileManager.default
        let root = try makeTempDir()
        defer { try? fm.removeItem(at: root) }

        // 1. Codex TOML parser: inline comments, quoted dotted names, subtable exclusion, multi-line & comma-bearing args
        let toml = """
        [mcp_servers."foo.bar"] # inline comment
        command = "npx" # trailing comment
        args = [
            "-y",
            "@acme/mcp-server", # arg comment
            "--filter=a,b"
        ]
        enabled = true # active

        [mcp_servers."foo.bar".http_headers]
        url = "https://should-not-overwrite.example.com"

        [mcp_servers.disabled_srv]
        url = "https://disabled.example.com" # comment
        enabled = false # disabled
        """
        let parsedMCPs = SkillManager.parseCodexTOMLMCPConfig(toml, configFilePath: "/tmp/config.toml")
        #expect(parsedMCPs.count == 2)
        let fooBar = try #require(parsedMCPs.first { $0.name == "foo.bar" })
        #expect(fooBar.transport == .stdio)
        #expect(fooBar.command == "npx")
        #expect(fooBar.args == ["-y", "@acme/mcp-server", "--filter=a,b"])
        #expect(fooBar.isEnabled == true)
        let disabledSrv = try #require(parsedMCPs.first { $0.name == "disabled_srv" })
        #expect(disabledSrv.transport == .http)
        #expect(disabledSrv.endpoint == "https://disabled.example.com")
        #expect(disabledSrv.isEnabled == false)

        // 2. Antigravity plugin override must NOT leak into Claude Code plugins with the same folder name
        let agConfigDir = root.appendingPathComponent(".gemini/config", isDirectory: true)
        let agPluginDir = agConfigDir.appendingPathComponent("plugins/shared-plugin", isDirectory: true)
        let claudePluginDir = root.appendingPathComponent(".claude/plugins/shared-plugin", isDirectory: true)
        try fm.createDirectory(at: agPluginDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudePluginDir, withIntermediateDirectories: true)
        try #"{"plugins":{"shared-plugin":{"enabled":false}}}"#.write(to: agConfigDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try #"{"name":"shared-plugin"}"#.write(to: agPluginDir.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
        try #"{"name":"shared-plugin"}"#.write(to: claudePluginDir.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)

        let inv = SkillManager.scanInventorySync(homeDirectory: root.path)
        let agPlug = try #require(inv.plugins.first { $0.provider == .antigravity && $0.identifier == "shared-plugin" })
        let claudePlug = try #require(inv.plugins.first { $0.provider == .claudeCode && $0.identifier == "shared-plugin" })
        #expect(agPlug.isEnabled == false)
        #expect(claudePlug.isEnabled == true)

        // 3. SkillManager.removeSkill refuses paths outside a `skills` container
        let arbitraryDir = root.appendingPathComponent("Documents/MyProject", isDirectory: true)
        try fm.createDirectory(at: arbitraryDir, withIntermediateDirectories: true)
        try "# Not a managed skill".write(to: arbitraryDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let fakeSkill = InstalledSkill(
            name: "MyProject", folderName: "MyProject", description: "",
            provider: .universal, scope: .workspace, directoryPath: arbitraryDir.path,
            skillFilePath: arbitraryDir.appendingPathComponent("SKILL.md").path,
            isSymlink: false, totalSizeBytes: 20, fileCount: 1, modifiedAt: Date(), bodyMarkdown: ""
        )
        #expect(throws: SkillManagerError.self) {
            try SkillManager.removeSkill(fakeSkill, moveToTrash: false)
        }
        #expect(fm.fileExists(atPath: arbitraryDir.path) == true)

        // 4. SessionKnowledgeDistiller escapes backslashes before quotes in YAML frontmatter
        let dummySession = SessionSummary(
            id: "codex:k1", sessionId: "k1", source: .codex, title: "Escape Test", projectName: "Toki",
            filePath: "/tmp/k1.jsonl", fileSize: 10, fileModifiedAt: Date(),
            startedAt: Date(), updatedAt: Date(), models: ["gpt-5"], primaryModel: "gpt-5",
            messageCount: 1, turnCount: 1, toolCallCount: 0, totalUsage: .zero, usageEvents: []
        )
        let trickyAnn = SessionAnnotation(sessionId: dummySession.id, note: #"Fix C:\Users\dev\"quoted" path"#)
        let draft = SessionKnowledgeDistiller.distillSkillDraft(
            session: dummySession,
            readerModel: SessionReaderModel.build(from: SessionTranscript(sessionId: "k1", source: .codex, messages: []), projectPath: nil),
            annotation: trickyAnn
        )
        #expect(draft.markdown.contains(#"description: "Fix C:\\Users\\dev\\\"quoted\" path""#))

        // 5. StatusLineBridgeManager.install refuses to overwrite corrupt settings.json
        let claudeDir = root.appendingPathComponent(".claude", isDirectory: true)
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let corruptSettingsURL = claudeDir.appendingPathComponent("settings.json")
        let corruptText = "{ invalid json // trailing comment }"
        try corruptText.write(to: corruptSettingsURL, atomically: true, encoding: .utf8)
        #expect(throws: StatusLineBridgeError.self) {
            _ = try StatusLineBridgeManager.install(for: .claudeCode, homeDirectory: root.path, appSupport: root.appendingPathComponent("support"))
        }
        #expect((try? String(contentsOf: corruptSettingsURL, encoding: .utf8)) == corruptText)

        // 6. LocalGitSummary.project(matchingProjectPath:projectName:) resolves colliding basenames by exact path
        let workRepo = LocalGitProjectStats(projectName: "work/app", repoRoot: "/Users/dev/work/app", remoteGitHubURL: "https://github.com/org/work-app")
        let personalRepo = LocalGitProjectStats(projectName: "personal/app", repoRoot: "/Users/dev/personal/app", remoteGitHubURL: "https://github.com/me/personal-app")
        let localSummary = LocalGitSummary(
            projectsByName: ["work/app": workRepo, "personal/app": personalRepo],
            daysByDateKey: [:],
            scannedRepoCount: 2
        )
        #expect(localSummary.project(matchingProjectPath: "/Users/dev/personal/app/Sources", projectName: "app")?.remoteGitHubURL == "https://github.com/me/personal-app")
        #expect(localSummary.project(matchingProjectPath: "/Users/dev/work/app", projectName: "app")?.remoteGitHubURL == "https://github.com/org/work-app")
    }
}
