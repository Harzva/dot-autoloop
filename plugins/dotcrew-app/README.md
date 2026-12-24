# DotCrew.app · 原生菜单栏总控台、AutoLoop 节奏复盘与反向 MCP App（仅限 macOS 14+）

> **⚠️ 平台限制：本应用仅支持 macOS 14.0+（Universal 2：Apple Silicon / Intel）与官方 macOS `ChatGPT.app`（`com.openai.codex`）。**
> DotCrew 主体的网页指令页、12 个场景库、AutoLoop 规划引擎与 Python 演示工具依然跨平台、零依赖，不受此限制影响。

[返回 DotCrew 首页](../../README.md) · [Agent Skill 规范](SKILL.md) · [真机实测报告 (`v0.2.1`)](docs/LIVE-TEST-REPORT-v0.2.1.md) · [SwiftPM 清单](Package.swift) · [当前版本 (`0.2.1`)](VERSION) · [GitHub Releases 下载预编译版](https://github.com/Harzva/dot-autoloop/releases)

---

## 为什么做 DotCrew.app？

在标准 [DotCrew](../../README.md) 工作流中，**人 → Dot（总指挥）→ Codex / CodeBuddy / 本地工具** 是自顶向下的；但在长期实战里，还缺三块关键拼图：

1. **反向调度闭环**：让外部的 Antigravity、Codex、Claude Code 或跨账号 AutoLoop 任务能够安全、低开销地反向调用本机 `ChatGPT.app`（Dot / ChatGPT 模式）并回传完成事件；
2. **节奏复盘与观测**：一眼核对多项目跨天连续运行的时间跨度、跨账号接力、深夜（`0–7h`）与日间（`7–24h`）轮次分布与零漏班表现；
3. **宿主内活面板 + 菜单栏常驻**：既能在 macOS 菜单栏随时查看状态与打开本地 Observatory，也能直接在 Antigravity 侧栏以 **SEP-1865 MCP App** 活面板交互，并在 Codex / Claude Code 中优雅输出完整 JSON。

**DotCrew.app** 用纯原生 Swift（零 Python / 零 Node 运行时依赖）把这四套能力统一封装为一个轻量级 macOS `.app` 应用包（内置 CLI、后台守护进程、SQLite WAL 队列与纯净 stdio MCP Server）：

```text
Antigravity (SEP-1865 MCP App 活面板) / Codex / Claude Code / 其他账号脚本
        ▲  │
        │  │  stdio MCP（11+ 工具 + ui://dotcrew/panel.html）/ CLI / 0-Token watch
        │  ▼
  DotCrew.app（macOS 14+ 原生菜单栏总控台 · Swift AX 引擎 · SQLite WAL · Cadence 复盘）
        ▲  │  ├─ 菜单栏常驻状态 + Observatory WKWebView 实时观测台
        │  │  └─ HitTest → AXWebArea 穿透（后台无感、不抢焦点、不删草稿）
        │  ▼
  ChatGPT.app（Dot / ChatGPT 模式） ◄──► DotCrew AutoLoop（持续推进与跨账号接力）
```

---

## 四大核心能力

### 1. 反向 MCP 引擎与零 Token 守望
- **原生 Swift AX 穿透引擎（[DotAXEngine.swift](Sources/DotCrewCore/DotAXEngine.swift)）**：通过 macOS Accessibility API（`AXUIElementCopyElementAtPosition` 穿透 Chromium `AXGroup` 断层直达 `AXWebArea`）读取与驱动官方 `ChatGPT.app`，不逆向私有协议、不抓 Cookie/Token、不修改客户端二进制。
- **后台无感与草稿保护**：内置 `BackgroundFocusGuard`（防止抢焦点）、`PasteboardSnapshot`（无损快照与还原剪贴板）与 `canDrive`（检测真人操作或输入框未发送草稿 `draft_present` 时自动让路，绝不误删草稿）。
- **SQLite WAL 队列与 Commit-Point 防重发铁律（[QueueStore.swift](Sources/DotCrewCore/QueueStore.swift) · [Scheduler.swift](Sources/DotCrewCore/Scheduler.swift)）**：
  - 越过发送提交点后若遇异常或崩溃，任务锁死为 `unconfirmed`，**绝不自动重发**，仅允许只读 `recover_answer` 补取；
  - 每次响应返回结构化 `client_action`，超时或取消时保留 `partial_answer` + `incomplete: true`（与已核验完整 `answer` 严格隔离）。
- **额度墙、模型锁与 `GPT-6.2 Sol (Instant)` 免费快道（[QuotaDetector.swift](Sources/DotCrewCore/QuotaDetector.swift)）**：自动识别中英文额度耗尽横幅（`升级订阅以继续`、`你的使用额度已用尽，将于 ... 恢复。`、`You've reached your usage limit`）与模型锁态（`✓` / `🔒`）；当高级模型（`GPT-6.3 Astra` / `GPT-6.1 Terra`）被锁但 `GPT-6.2 Sol (Instant)` 仍可用且无强制订阅墙时，支持通过 `dotcrew submit --sol` 或 MCP `mode="chatgpt", model="gpt-6.2-sol"` / `allow_free_fallback=true` 零额直通（默认绝不静默降级，`fallback_used` 与 `MODEL_DOWNGRADED` 全程透明可审计）。
- **零 Token 事件守望（[WatchCommand.swift](Sources/DotCrewCore/WatchCommand.swift)）**：`dotcrew watch <job_id...>` 纯本地监听 `queue.sqlite` WAL，等待期间消耗 **0 LLM Token**，任一任务完成、转 `unconfirmed` 或阻塞立即退出并输出紧凑 JSON 唤醒主 Agent。

### 2. AutoLoop 节奏复盘引擎（Cadence Audit · A / B / C 三联视图）
- 由原生引擎 `Sources/DotCrewCore/CadenceAuditEngine.swift` 驱动，支持三类真实数据源并诚实标注来源（`combined` / `live` / `report_json` / `empty`，绝不伪造实时数据）：
  - 本机 `queue.sqlite` WAL 实时队列；
  - DotCrew 实录快照 [evidence/report.json](../../evidence/report.json)；
  - 可选本地 `dotloop.py` 计划文件（`plan.local.json`，通过设置中的 `planPaths` 配置）。
- 一次计算完整三联视图：
  - **A · 多任务持续时间轴**：跨日期多项目持续条带、跨账号接力虚线连线与等宽摘要指标；
  - **B · 轮次时钟点阵（天数 × 24h）**：按项目切换（如 `AAAI` / `Spider` / 实时队列），区分深夜 `0–7h` 与日间 `7–24h` 圆点、长间隔虚线标注、连续满跑天数与首日后零漏班统计；
  - **C · 轮次节奏对照表**：标准 Booktabs 三线表，对比不同任务节奏类型、跨度/轮数、中位间隔与深夜产出。

### 3. 原生 macOS 菜单栏总控台（`DotCrew.app`）
- 标准 macOS `.app` 应用包（`CFBundleIdentifier: io.github.harzva.dotcrew`，`LSUIElement = true`，不占 Dock 栏），双击启动即自动打开 **Cadence 观测台** 窗口并在右上角菜单栏常驻（`--background` 可仅菜单栏静默启动）；即使后台已有 `dotcrew mcp` 持有队列锁，GUI 依然以 Companion 模式正常打开并与后台无缝协同。图标由零依赖 CoreGraphics 脚本 [generate-icon.swift](Assets/generate-icon.swift) 在构建期动态生成 `DotCrew.icns`（仓库内不提交二进制图标）。
- 菜单栏实时显示当前状态（`已就绪` / `运行中 N` / `草稿阻塞` / `窗口最小化` / `额度耗尽`）与队列计数，支持：
  - **打开 Cadence 观测台…**：原生 `NSWindow` + `WKWebView` 渲染纸面编辑风 Observatory（明暗外观自适应、零外链 CDN、支持项目切换与数据源切换）；
  - **设置…**：配置默认 `report.json` 路径、默认模式/模型、轮询间隔，一键复制 Antigravity / Codex / Claude / Cursor MCP 配置；
  - **暂停 / 恢复派单**、**打开数据目录**、**退出 DotCrew**。

### 4. SEP-1865 MCP App 活面板 + Codex JSON 优雅降级
- 纯净 JSON-RPC 2.0 Stdio MCP（[MCPServer.swift](Sources/DotCrewCore/MCPServer.swift)，`serverInfo: { name: "dotcrew", version: "0.2.1" }`），不监听网络端口，stdout 严格零杂音。
- 同时宣告 `capabilities.resources` 与 `capabilities.tools`：
  - **MCP App 资源**：`ui://dotcrew/panel.html`（MIME `text/html;profile=mcp-app`，内含自包含 SEP-1865 `postMessage` 桥与零外链 CSP）；
  - **Antigravity**：调用 `open_dotcrew_panel` 等带 `_meta.ui` 的工具时自动渲染可交互活面板（支持 `aux_pane` 侧栏、会话内嵌与 `global` 全局视图），并通过应用专属工具 `dotcrew_ui_action` 触发刷新、切换数据源/项目、只读补取与二次确认取消；
  - **Codex CLI / Claude Code / 通用 stdio 宿主**：自动忽略 UI 渲染元数据，直接获得完整结构化 JSON 负载，无报错、无功能缺失。

| MCP 工具 | 用途 | UI / 备注 |
| --- | --- | --- |
| `open_dotcrew_panel` | 返回完整仪表盘负载并打开 DotCrew 活面板（支持空参 `{}`） | SEP-1865 `aux_pane` + `global` 入口 |
| `cadence_audit` | 计算 AutoLoop 节奏复盘 A / B / C 报告 | 附 `_meta.ui` |
| `health_check` | 只读检查辅助功能、ChatGPT 窗口、草稿、额度与队列 | 附 `_meta.ui` |
| `submit` | 提交新任务到 Dot / ChatGPT 模式，返回 `job_id` 与 `watch_command` | 附 `_meta.ui` |
| `followup` | 在已完成任务的同一会话中继续追问 | 附 `_meta.ui` |
| `status` | 查看任务当前状态与 `client_action` | 附 `_meta.ui` |
| `result_by_id` | 读取已核验完整结果或 `partial_answer`（`incomplete: true`） | 附 `_meta.ui` |
| `recover_answer` | 对 `unconfirmed` / 已完成任务做只读补取（绝不重发） | 只读 |
| `cancel_job` | 取消排队中或运行中的任务（保留 `partial_answer`） | 支持保留残稿 |
| `usage_limits` | 读取缓存或实时额度横幅、可用模型与已锁模型 | 支持 `--refresh` |
| `list_jobs` | 列出近期队列任务与各状态计数 | 只读 |
| `dotcrew_ui_action` | 面板内交互动作（刷新、切源、切项目、补取、二次确认取消） | `_meta.ui.visibility = ["app"]` |

---

## 安装与构建（仓库零二进制，按需下载或本地编译）

为保持 `DotCrew` 仓库轻量洁净，Git 仓内**绝不提交**编译产物（`*.app/`、`.build/`、`dist/` 或 `.icns`）。

### 方式 1：直接下载 GitHub Releases 预编译 `.app`（推荐，免编译）
1. 打开 [Releases 页面](https://github.com/Harzva/dot-autoloop/releases)，下载最新 `dotcrew-v*` 下的 `DotCrew-<tag>-macos.zip` 与 `SHA256SUMS.txt`（由 GitHub Actions `macos-15` 自动构建 Universal 2 并经 `codesign` 与 `lipo` 核验）。
2. 校验哈希，使用 `ditto` 完整解压 `.app` 并移入 `/Applications/`：
   ```sh
   shasum -a 256 -c SHA256SUMS.txt
   ditto -x -k DotCrew-*-macos.zip ./dotcrew-unpack
   xattr -dr com.apple.quarantine ./dotcrew-unpack/DotCrew.app
   mv ./dotcrew-unpack/DotCrew.app /Applications/DotCrew.app
   # 可选：注册 CLI 软链 ~/.local/bin/dotcrew
   /Applications/DotCrew.app/Contents/MacOS/DotCrew install-cli
   ```
3. 双击 `/Applications/DotCrew.app` 启动菜单栏总控台，或直接使用 `dotcrew` CLI / MCP。

### 方式 2：从源码本地编译（需 macOS 14+ 与 Xcode / Swift 5.9+）
构建脚本为 [scripts/build-app.sh](scripts/build-app.sh)（兼容入口 [scripts/build.sh](scripts/build.sh)）：

```sh
# 1. 运行 SwiftPM 单元测试（0 警告门禁，构建缓存放仓外）
cd plugins/dotcrew-app
swift test -j 4 --scratch-path /tmp/dotcrew-test-build -Xswiftc -warnings-as-errors

# 2. 构建 Universal 2 + ad-hoc 签名的 DotCrew.app（--out 与 --scratch-path 均放仓外）
bash scripts/build-app.sh \
  --universal --ad-hoc \
  --out /tmp/dotcrew-dist \
  --scratch-path /tmp/dotcrew-build

# 仅做编译与自检（不落盘 dist/）：
bash scripts/build-app.sh --check-only --scratch-path /tmp/dotcrew-build
```

常用参数：`--universal`（arm64 + x86_64）、`--ad-hoc`（ad-hoc 签名）、`--out DIR`、`--scratch-path DIR`、`--jobs N`、`--version VER`、`--sign-identity NAME`、`--bundle-id ID`。

---

## 首次权限、窗口要求与常用 CLI

1. **辅助功能权限**：打开 **系统设置 → 隐私与安全性 → 辅助功能**，为 `DotCrew.app`（及调用 `dotcrew` 的终端/宿主机）授予辅助功能权限。
2. **`ChatGPT.app` 窗口要求**：
   - 可留在后台被其他窗口遮挡，无需置顶；
   - **不可最小化到程序坞（Dock）或 `⌘H` 隐藏**，否则安全回报 `chatgpt_window_minimized`。
3. **只读自检与 Cadence 复盘命令（零点击、零发消息）**：
   ```sh
   dotcrew --check
   dotcrew probe --json
   dotcrew usage --refresh --json
   dotcrew health --json
   dotcrew doctor --json

   # 输出 AutoLoop 节奏复盘 JSON（支持 combined | live | report_json）
   dotcrew cadence --report ../../evidence/report.json --source combined --json

   # 导出单文件独立 HTML 观测台（离线可用、支持明暗模式与交互切换）
   dotcrew cadence --report ../../evidence/report.json --export-html /tmp/dotcrew-panel.html
   ```
4. **队列与配置辅助命令**：
   - `dotcrew submit [--sol | --allow-free-fallback]` / `followup` / `status` / `result` / `watch` / `recover` / `cancel` / `history` / `daemon` / `mcp`
   - `dotcrew install-cli`：建立 `~/.local/bin/dotcrew` 软链
   - `dotcrew sync-skills [--target DIR]`：同步内置 `SKILL.md` 到本机 Agent 技能目录
   - `dotcrew connect <agy|codex|claude|cursor> [--write|--remove]`：打印或安全写入/移除 MCP 配置（带 `0600` 备份）

---

## 接入主 Coding Agent（MCP 配置）

假设已将 `DotCrew.app` 安装至 `/Applications/DotCrew.app`（或运行过 `install-cli` 生成 `~/.local/bin/dotcrew`）：

### Antigravity (`agy` · 自动启用 SEP-1865 活面板)
```sh
agy mcp add dotcrew /Applications/DotCrew.app/Contents/MacOS/DotCrew mcp
```

### Codex CLI（优雅结构化 JSON 模式）
```sh
codex mcp add dotcrew -- /Applications/DotCrew.app/Contents/MacOS/DotCrew mcp
```

### Claude Code
```sh
claude mcp add --transport stdio dotcrew -- /Applications/DotCrew.app/Contents/MacOS/DotCrew mcp
```

### Cursor / Windsurf / 通用 stdio MCP JSON
```json
{
  "mcpServers": {
    "dotcrew": {
      "command": "/Applications/DotCrew.app/Contents/MacOS/DotCrew",
      "args": ["mcp"]
    }
  }
}
```

也可直接执行 `dotcrew connect agy --write`（或 `codex` / `claude` / `cursor`）自动预览或写入配置。接入后建议把 [SKILL.md](SKILL.md) 同步给主 Agent，严格遵循 `open_dotcrew_panel` / `cadence_audit` 与 `submit` → 后台 0-Token `watch` → `result_by_id` → 只读 `recover_answer` 协作协议。

---

## 数据目录、旧版迁移与安全边界

- **仓外数据目录与平滑迁移（[Contracts.swift](Sources/DotCrewCore/Contracts.swift)）**：运行期队列与设置统一保存在 `~/Library/Application Support/DotCrew/`（权限 `0700` / `0600`，可用 `DOTCREW_DATA_DIR` 覆盖，向下兼容 `DOT_WORKER_DATA_DIR`）。首次启动时若新目录尚不存在且存在旧版 `~/Library/Application Support/Dot Worker/`，会自动执行一次性平滑迁移。
- **不绕过登录、验证码或付费额度墙**：遇到 `升级订阅以继续`、`你的使用额度已用尽` 或登录态失效时立即快速失败并如实回报。
- **不擅自清草稿**：检测到输入框已有未发送草稿时返回 `draft_present` 与 `client_action: "ask_user_before_clear_blocker"`。
- **绝不重发 `unconfirmed`**：越过发送提交点后的不确定任务仅允许只读 `recover_answer`，绝不自动重发。
- **外部输出视为不可信文本**：Dot / ChatGPT 返回内容在执行本机命令或改动代码前仍须由主 Agent 或人工复核。
