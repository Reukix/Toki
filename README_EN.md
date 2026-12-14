<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Resources/AppIconSourceDark.png">
  <source media="(prefers-color-scheme: light)" srcset="Resources/AppIconSourceLight.png">
  <img alt="Toki App Icon" src="Resources/AppIconSourceLight.png" width="112" height="112">
</picture>

# Toki

**A lightweight, local-first, zero-dependency native macOS telemetry & session knowledge hub for AI coding agents.**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://www.swift.org/)
[![Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759)](#build--run)
[![Local Only](https://img.shields.io/badge/Mode-Local%20Read--Only-5E5CE6)](#privacy--data-sources)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

[简体中文](README.md) · **English**

</div>

---

**Toki** is built with pure Swift 6 and SwiftUI (macOS 14+ with native macOS 26 Liquid Glass support). Without any local proxy or traffic interception, it reads local logs from **Antigravity**, **Claude Code**, and **Codex** in read-only mode, unifying usage analytics, subscription quota burn-rate forecasting, per-request latency & context-window auditing, session playback with LCS unified diffs, GitHub/local Git productivity, and Skills / MCP / Plugin management into a fast native app and menu bar companion.

## Screenshots

### Usage Dashboard & Subscription Quota Monitoring
> Total token usage, cache savings, live decode speed (tok/s), multi-provider quota windows, exact cycle spend matching, and burn-rate / total-capacity forecasting.

<p align="center">
  <img src="docs/screenshots/dashboard.jpg" alt="Toki Usage Dashboard and Quota Monitoring" width="100%">
</p>

### Per-Request Ledger & Context Window Fill Auditing
> Turn-by-turn input/output tokens, operational context window fill percentage (e.g., 512K for Gemini 4 Neon in Antigravity, 1M for Claude Opus 5.5, runtime limits from Codex), cache hit rate, cost breakdown, TTFT, and decode speed.

<p align="center">
  <img src="docs/screenshots/requests.jpg" alt="Toki Requests Ledger and Context Window Usage" width="100%">
</p>

---

## Key Features

### 1. Usage Dashboard & Flexible Time Ranges
- **Unified Date Filtering**: Switch between `Today`, `Last 7 Days`, `Last 30 Days`, `All Time`, or any **Custom Date Range** (with quick presets such as `Yesterday`, `This Week`, `Last Week`, `This Month`, `Last Month`, `Last 14 Days`, and `Active 7-Day Quota Cycle`). Filtering propagates across the dashboard, requests ledger, model billing, charts, local Git stats, and CSV/text exports.
- **4-Dimension Pricing & FX**: Breaks down fresh input, cache read, cache write, output tokens, and cache savings. Supports one-click [`models.dev`](https://models.dev/) catalog sync, live USD/CNY exchange rates, and per-model custom pricing & context-window overrides.
- **Live Speed & Budget Alerts**: Tracks active output throughput (tok/s) alongside daily/monthly budget thresholds and quota low/reset/reset-credit expiry notifications.

### 2. Subscription Quota Monitoring & Capacity Forecasting
- **Multi-Provider Quota Tracking**:
  - **Antigravity**: Queries Gemini / Claude / GPT 5-hour and 7-day pools via fast local credential lookup, official `agy usage --json`, or optional `statusLine` bridge.
  - **Codex**: Connects over official `codex app-server` JSON-RPC 2.0 for window quotas, additional credits, and one-click reset credit redemption, with local rollout fallback.
  - **Claude Code**: Supports zero-spawn official `statusLine` snapshots as well as official `claude /usage`.
- **Cycle-Aligned Forecasting**: Matches local session spend against each window's exact `[cycleStart, cycleEnd]` boundaries, persists historical cycle archives (`quota-cycles-v1.json`), and estimates total cycle capacity and time-to-depletion.

### 3. Per-Request Ledger & Operational Context Limits
- **Real Operational Ceilings**: Resolves each turn's actual context ceiling by combining custom overrides, agent-reported runtime limits (Codex `model_context_window`), harness ceilings (e.g., 512K for Gemini 4 Neon in Antigravity, 200K for legacy Claude 3/4, 1M for Claude 5.5), and observed compaction calibration.
- **Per-Turn Diagnostics**: Filter by agent, model, or keyword, sort across 9 telemetry columns, expand any row for a segmented context fill bar (cache read / fresh input / headroom with 60%/80% warnings), TTFT, decode duration, cost breakdown, and CSV export.

### 4. Session Playback, Compaction Trajectory & Local Knowledge Base
- **Native Compaction Tracking**: Detects Antigravity `step_type = 23` checkpoints, Claude Code `compact_boundary` markers, and Codex `compacted` events without false positives on mid-session model switches.
- **Clean Transcript Reader**: Offers Compact Turn-Summary and Full Stream modes, displays each source's signed-in account label and second-precision timestamps (`yyyy-MM-dd HH:mm:ss`), inline image lightbox, attachment cards, right-side turn outline, and changed-files rail.
- **Inline Unified Diff & Subagent Tree**: Reconstructs LCS line-by-line diffs directly from `edit_file` / `Edit` / `apply_patch` / `write_file` tool calls, and groups parent sessions with child subagents for combined cost visibility.
- **SQLite FTS5 Search & `⌘K` Command Palette**: Built directly on macOS `libsqlite3` (zero dependencies, CJK-aware tokenization) for instant full-text search across transcripts, tool outputs, touched files, tags, and notes.
- **Distillation & Terminal Resume**: Bookmark, pin, tag, and annotate sessions; distill single turns or full sessions into reusable **Prompt templates** or **`SKILL.md` drafts**; resume sessions directly in Ghostty, iTerm2, Warp, Kitty, WezTerm, or Terminal.app.

### 5. GitHub / Local Git Correlation & Extensions Audit
- **AI Spend × Code Output**: Combines GitHub 52-week contribution heatmaps, open PRs / CI checks, and repository languages with local `.git` commit & line-change stats (`git log --numstat`).
- **Skills / Plugins / MCP & Tool Usage Profile**: Scans installed extensions across agents, profiles tool categories, surfaces error-prone tool hotspots and dormant (0-call) extensions, and supports safe removal to macOS Trash.
- **Native macOS Polish**: Adaptive light (Sun) / dark (Moon) app icons (including macOS 26+ `AppIcon.icon` / `Assets.car`), three Dock visibility modes, and a multi-tab menu bar popover.

---

## Supported Agents & Data Sources

| Agent | Local Read-Only Log Paths | Quota Source | Context & Compaction |
| :--- | :--- | :--- | :--- |
| **Antigravity** | `~/.gemini/antigravity/brain/<id>/.system_generated/logs/transcript_full.jsonl` (+ `transcript.jsonl`, `~/.gemini/antigravity-cli/brain`, `conversations/<id>.db`) | Fast direct token read / `agy usage --json` / `statusLine` | `step_type = 23` checkpoints + operational caps (e.g., Neon 512K, Opus 5.5 1M) |
| **Claude Code** | `~/.claude/projects/<project>/*.jsonl` | Official `statusLine` snapshot / `claude /usage` | `compact_boundary` (`trigger` & `preTokens`) + auto-tier calibration |
| **Codex** | `~/.codex/sessions/**/rollout-*.jsonl` & `archived_sessions` | Official `codex app-server` JSON-RPC 2.0 / local rollouts | `model_context_window` runtime limit + `compacted` / `context_compacted` |

> All scan directories are configurable in **Settings**, and an offline **Demo Data** mode is built in for instant preview.

---

## Build & Run

### Requirements
- **macOS 14.0+** (native Liquid Glass UI & multi-appearance icons automatically enabled on macOS 26+)
- **Xcode / Swift 6.0+** (zero third-party Swift package dependencies)

### 1. Build & Launch `.app` Bundle

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh --open
```

The release bundle is generated at `dist/Toki.app`. To install into `/Applications/Toki.app` and launch:

```bash
./scripts/build-app.sh --install --open
```

### 2. Open in Xcode

```bash
open Package.swift
```

### 3. Run Unit Tests

```bash
swift test
```

Runs 42 core unit tests covering all three parsers, context-window & compaction calibration, cross-session deduplication, quota forecasting, SQLite FTS5 indexing, LCS unified diffs, and tool usage profiling.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :---: | :--- |
| `⌘ K` | Open Global Command Palette / Full-Text Search |
| `⌘ 1` – `⌘ 6` | Switch tabs: Usage / Requests / Sessions / GitHub / Models / Tools |
| `⌘ ,` | Open Settings |
| `⌘ R` | Refresh local logs, quotas, and GitHub |
| `⌃ ⌘ S` | Toggle sidebar |

---

## Privacy & Data Sources

- **Local Read-Only Log Parsing**: Toki never starts a proxy, never intercepts API requests, and never uploads your transcripts. All indexes, annotations, and archives stay strictly on your Mac.
- **Optional Network Requests** (all controllable in Settings):
  - **Model Pricing**: Fetches public catalog specs from `models.dev/api.json`.
  - **Exchange Rates**: Fetches public USD → CNY rates (`open.er-api.com` / `frankfurter.dev` / `jsdelivr`).
  - **GitHub View**: Uses GitHub's official GraphQL / REST APIs when configured (tokens are stored locally with `0600` permissions).
  - **Quota Sync**: Can be disabled anytime in Settings. Codex uses official `codex app-server` JSON-RPC; Claude Code uses official `statusLine` or `claude /usage`; Antigravity attempts a read-only fast lookup via `agy`'s existing Keychain token (~300ms) and falls back cleanly to official `agy usage --json` and `statusLine`.
- **Reversible StatusLine Bridge**: Enabling Claude Code or Antigravity `statusLine` capture requires explicit confirmation, chains cleanly with any existing `statusLine` command, stores snapshots with `0600` permissions, and can be uninstalled in one click from Settings.

---

## Local Storage

- **Application Support**: `~/Library/Application Support/Toki/` (quota history, `quota-cycles-v1.json`, `session-knowledge-v1.json`, pricing & FX caches)
- **Caches**: `~/Library/Caches/Toki/` (binary plist `session-index-v3.plist`, SQLite FTS5 `session-fts-v1.sqlite`)
- **Legacy Migration**: Automatically copies data and defaults read-only from the former `Retoken` (`com.retoken.app`) paths on first launch without deleting legacy files.

---

## License

This project is licensed under the [GNU General Public License v3.0 (GPL-3.0)](LICENSE). You are free to use, study, modify, and redistribute it, provided that any distributed modifications or derivative works are also released under GPL-3.0 with original copyright notices preserved.
