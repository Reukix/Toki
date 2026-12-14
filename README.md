<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Resources/AppIconSourceDark.png">
  <source media="(prefers-color-scheme: light)" srcset="Resources/AppIconSourceLight.png">
  <img alt="Toki App Icon" src="Resources/AppIconSourceLight.png" width="112" height="112">
</picture>

# Toki

**轻量、纯本地、零第三方依赖的原生 macOS AI Coding 观测台与会话知识库**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://www.swift.org/)
[![Dependencies](https://img.shields.io/badge/Dependencies-Zero-34C759)](#运行与打包)
[![Local Only](https://img.shields.io/badge/Mode-Local%20Read--Only-5E5CE6)](#隐私与数据来源说明)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

**简体中文** · [English](README_EN.md)

</div>

---

**Toki** 使用纯 Swift 6 + SwiftUI 构建（支持 macOS 14+ 及 macOS 26 Liquid Glass），以**零代理、纯本地只读解析**的方式，将 **Antigravity**、**Claude Code**、**Codex** 的本地会话日志、官方订阅额度周期、逐条请求耗时与上下文窗口占用、代码 Diff 审查、GitHub / 本地 Git 产出与 Skills / MCP / 插件管理统一聚合在一个原生桌面与菜单栏应用中。

## 界面预览

### 用量仪表盘与账号周期额度监控
> 总用量与缓存节省、实时输出速率（tok/s）、多工具订阅剩余额度、周期消耗匹配与耗尽速率预测（CPA 趋势）。

<p align="center">
  <img src="docs/screenshots/dashboard.jpg" alt="Toki 用量仪表盘与账号剩余额度" width="100%">
</p>

### 逐条请求台账（Requests Ledger）与实际上下文窗口占用
> 精确到每轮对话的输入/输出 Token、按实际运行上限（如 Gemini 4 Neon 512K / Opus 5.5 1M / Codex 运行时窗口）计算的上下文占比、缓存命中率、费用、首字耗时（TTFT）与生成速度。

<p align="center">
  <img src="docs/screenshots/requests.jpg" alt="Toki 逐条请求台账与上下文占用" width="100%">
</p>

---

## 核心特性

### 1. 用量仪表盘与自定义时间分析
- **多时间维度联动**：支持 `今天`、`近 7 天`、`近 30 天`、`全部` 与**自定义任意起止日期**（内置 `昨天` / `本周` / `上周` / `本月` / `上月` / `近 14 天` / `当前 7 天额度周期` 预设），一键联动仪表盘、请求台账、模型账单、趋势图、本地 Git 提交统计与 CSV / 文本导出。
- **精细化成本核算**：自动拆解新输入 / 缓存读取 / 缓存写入 / 输出 Token 与缓存节省金额，内置 4 档模型定价表，支持一键同步 [`models.dev`](https://models.dev/) 公开费率、自动获取 USD/CNY 实时汇率，以及按模型自定义费率与上下文窗口上限。
- **实时速度与预算提醒**：实时统计当前活跃会话输出速度（tok/s），支持每日 / 每月费用预算阈值及额度低位 / 重置 / 重置卡过期系统通知。

### 2. 账号剩余额度与周期容量预测
- **多工具额度追踪**：
  - **Antigravity**：支持通过官方 `agy usage --json`、`statusLine` 桥接及只读凭证快速查询 Gemini / Claude / GPT 独立池的 5 小时与 7 天剩余额度。
  - **Codex**：通过官方 `codex app-server` JSON-RPC 2.0 读取窗口额度、附加积分与重置卡状态（支持一键兑换重置卡），无网时自动回退本地 rollout 日志。
  - **Claude Code**：支持官方 `statusLine` 零启动实时回传，以及官方 `claude /usage` 查询。
- **周期对齐与容量预测**：按官方额度窗口精确起止边界 `[cycleStart, cycleEnd]` 匹配本地真实消耗，融合历史归档周期（`quota-cycles-v1.json`）与当前斜率预测**周期预计总可用额度**和**预计耗尽时间**。

### 3. 逐条请求台账与真实上下文窗口检测
- **实际运行窗口校准**：优先采用用户自定义上限、日志内运行时窗口（Codex `model_context_window`）、已知 Agent 运行天花板（如 Antigravity 下 Gemini 4 Neon 的 512K、旧版 Claude 200K，同时保留 Claude 5.5 的 1M）及压缩触发点自动校准。
- **单轮性能与成本拆解**：支持按工具、模型、关键词筛选和多列排序，展开任意请求即可查看上下文填充仪表条（缓存读取 / 新增输入 / 剩余空间，≥60% 琥珀提示、≥80% 红色预警）、TTFT、解码耗时与 4 项费用明细，并支持导出 CSV。

### 4. 会话回放、上下文压缩轨迹与本地知识库
- **原生上下文压缩轨迹**：解析 Antigravity `step_type = 23` 检查点、Claude Code `compact_boundary`、Codex `compacted` 事件，并结合同模型家族校验避免跨模型切换误报；清晰展示每轮上下文增长与压缩次数。
- **清晰的消息回放**：支持「精简阅读」与「完整记录」双模式，自动以对应工具账号标识提问者，精确到秒展示完整日期时间（`yyyy-MM-dd HH:mm:ss`），内置图片灯箱预览、文档附件卡片、右侧大纲栏与文件改动清单。
- **改动文件 Unified Diff 审查 & 子代理树**：直接从 `edit_file` / `Edit` / `apply_patch` / `write_file` 工具参数还原 LCS 逐行 Diff，并按父子关系聚合主会话与 Subagent 合并总费用。
- **SQLite FTS5 全文检索 & `⌘K` 全局命令面板**：基于系统原生 `libsqlite3`（零依赖 + CJK 感知分词）毫秒级检索全部对话、工具输出、改动文件与复盘笔记。
- **收藏、标签、笔记与资产提炼**：支持星标、置顶、标签与复盘笔记，可将单轮问答或整场会话一键提炼为结构化 **Prompt 模板** 或带规范 YAML frontmatter 的 **`SKILL.md` 草稿**，并支持在 Ghostty / iTerm2 / Warp / Kitty / WezTerm / Terminal.app 中一键续聊。

### 5. GitHub / 本地 Git 联动与工具扩展画像
- **AI 投入 × 代码产出**：同时展示 GitHub 52 周热力图、PR / CI 状态、仓库语言分布与本地 `.git` 仓库提交行数（`git log --numstat`）。
- **Skills / 插件 / MCP 管理与使用画像**：跨工具扫描已安装扩展，提供工具分类占比、报错率热点排行与「0 调用闲置扩展体检」，支持在应用内安全移除扩展（移至废纸篓或清理软链接）。
- **原生 macOS 常驻体验**：浅色「日出」/ 深色「弦月」双形态自适应图标（含 macOS 26+ `AppIcon.icon` / `Assets.car`），三档 Dock 显示策略（打开窗口时 / 始终显示 / 仅菜单栏），以及多样式状态栏与菜单栏速览弹窗。

---

## 支持的 AI 工具与数据源

| 工具 | 本地只读日志路径 | 额度采集方式 | 上下文窗口 & 压缩识别 |
| :--- | :--- | :--- | :--- |
| **Antigravity** | `~/.gemini/antigravity/brain/<id>/.system_generated/logs/transcript_full.jsonl`（兼容 `transcript.jsonl`、`~/.gemini/antigravity-cli/brain` 及 `conversations/<id>.db` 遥测） | `agy` 快速直连 / 官方 `agy usage --json` / 官方 `statusLine` | `step_type = 23` 原生检查点 + 实际运行上限（如 Neon 512K / Opus 5.5 1M） |
| **Claude Code** | `~/.claude/projects/<project>/*.jsonl`（流式去重 + Subagent） | 官方 `statusLine` 实时快照 / 官方 `claude /usage` | `compact_boundary`（`trigger` & `preTokens`）+ 自动分层校准 |
| **Codex** | `~/.codex/sessions/**/rollout-*.jsonl` 与 `archived_sessions` | 官方 `codex app-server` JSON-RPC 2.0 / 本地 rollout 日志 | `model_context_window` 运行时窗口 + `compacted` / `context_compacted` |

> 可在「设置」中自定义或增删任意扫描路径，也支持一键开启内置**演示数据模式**体验完整界面。

---

## 运行与打包

### 环境要求
- **macOS 14.0+**（在 macOS 26+ 自动启用原生 Liquid Glass 外观与多外观图标）
- **Xcode / Swift 6.0+**（无任何第三方包依赖，纯 Swift 标准库 + Apple 系统框架 + 系统 `libsqlite3`）

### 1. 一键编译打包并运行

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh --open
```

构建产物位于 `dist/Toki.app`。如需直接安装到 `/Applications/Toki.app` 并启动：

```bash
./scripts/build-app.sh --install --open
```

### 2. 使用 Xcode 开发

```bash
open Package.swift
```

### 3. 运行单元测试

```bash
swift test
```

内置 42 项核心单元测试，覆盖三端日志解析、上下文窗口与压缩校准、跨会话去重、周期额度预测、SQLite FTS5 全文检索、LCS Unified Diff 与工具使用画像。

---

## 快捷键速查

| 快捷键 | 功能 |
| :---: | :--- |
| `⌘ K` | 打开全局命令面板 / 跨会话全文搜索 |
| `⌘ 1` – `⌘ 6` | 依次切换：用量 / 请求 / 会话 / GitHub / 模型 / 工具 |
| `⌘ ,` | 打开设置 |
| `⌘ R` | 立即刷新本地日志、额度与 GitHub |
| `⌃ ⌘ S` | 显示 / 隐藏侧边栏 |

---

## 隐私与数据来源说明

- **100% 本地只读解析**：Toki 不启动本地代理、不拦截 API 流量、不修改或上传任何会话记录；所有统计、索引与笔记均保存在本机。
- **可选联网项（均可关闭或按需触发）**：
  - **模型费率**：从公开只读接口 `models.dev/api.json` 同步模型单价与上下文规格。
  - **实时汇率**：从公开免费汇率源（`open.er-api.com` / `frankfurter.dev` / `jsdelivr`）同步 USD → CNY 汇率。
  - **GitHub 看板**：仅在配置用户名或 Token 后调用 GitHub 官方 GraphQL / REST API（Token 仅以 `0600` 权限保存在本机）。
  - **额度监控**：可在「设置」中随时关闭在线额度同步。开启后，Codex 与 Claude Code 通过官方 CLI / `statusLine` 获取额度；Antigravity 会优先尝试只读读取本地 `agy` 钥匙串有效令牌以加速查询（~300ms），失效或被拒绝时自动回退至官方 `agy usage --json` 与 `statusLine`。
- **StatusLine 钩子说明**：接入 Claude Code / Antigravity 官方 `statusLine` 需在应用内手动确认，Toki 会以 `0600` 权限写入本地转发脚本并自动串联保留你原有的 `statusLine` 命令，随时可在「设置」中一键卸载还原。

---

## 本地存储路径

Toki 的缓存、归档与偏好均保存在标准 macOS 本地目录（Bundle ID：`com.toki.app`）：

- **应用数据与归档**：`~/Library/Application Support/Toki/`（额度历史、`quota-cycles-v1.json`、知识库标注 `session-knowledge-v1.json`、模型定价与汇率缓存）
- **索引与搜索缓存**：`~/Library/Caches/Toki/`（二进制增量索引 `session-index-v3.plist`、全文检索库 `session-fts-v1.sqlite`）
- **旧版无损迁移**：从更名前的 `Retoken`（`com.retoken.app`）升级时，首次启动自动只读复制迁移数据与设置，不删除原文件。

---

## 开源协议

本项目基于 [GNU General Public License v3.0 (GPL-3.0)](LICENSE) 开源。你可以自由使用、学习、修改与分发，但任何基于本项目的修改或衍生版本在对外分发时均须同样遵循 GPL-3.0 协议开放源代码，并保留原始版权声明。
