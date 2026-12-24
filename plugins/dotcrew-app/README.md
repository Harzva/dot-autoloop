# DotCrew.app · 原生菜单栏总控台、AutoLoop 节奏复盘与反向 MCP App（仅限 macOS 14+）

> **⚠️ 平台限制：本应用仅支持 macOS 14.0+（Universal 2：Apple Silicon / Intel）与官方 macOS `ChatGPT.app`（`com.openai.codex`）。**
> DotCrew 主体的网页指令页、12 个场景库、AutoLoop 规划引擎与 Python 演示工具依然跨平台、零依赖，不受此限制影响。

[返回 DotCrew 首页](../../README.md) · [Agent Skill 规范](SKILL.md) · [实测报告 (`v0.2.4`)](docs/LIVE-TEST-REPORT-v0.2.4.md) · [历史实测 (`v0.2.1`)](docs/LIVE-TEST-REPORT-v0.2.1.md) · [SwiftPM 清单](Package.swift) · [当前版本 (`0.2.4`)](VERSION) · [GitHub Releases 下载预编译版](https://github.com/Harzva/dot-autoloop/releases)

---

## 两种核心模式：AutoLoop 模式 vs As Subagent 模式

**DotCrew.app** 用纯原生 Swift（零 Python / 零 Node 运行时依赖）把围绕 [DotCrew](../../README.md) 的**两种核心模式**收束到同一个轻量级 macOS `.app` 应用包中，共用 SQLite WAL 队列与实测回执体系：

| 对比维度 | AutoLoop 模式（总控与持续推进） | As Subagent 模式（子智能体反向调度） |
| --- | --- | --- |
| **调用方向** | **人 → Dot（总指挥）→ Codex / CodeBuddy / 本地工具** | **Antigravity / Codex / Claude Code → `DotCrew.app` → `ChatGPT.app`** |
| **核心工作流** | 长周期多轮任务断点续跑、事件触发汇报、跨账号接力、**Cadence Audit A / B / C** 节奏复盘 | 原生 Swift AX + stdio MCP 反向调用 Dot / ChatGPT、免费 **`GPT-6.2 Sol (Instant)` 快道（`--sol`）**、0-Token `watch`、`unconfirmed` 防重发、草稿保护 |
| **前台聚焦视图** | 突出 **A 时间轴 + B 24h 点阵 + C 节奏对照表**（含数据源与项目切换） | 突出 **Subagent 通道 / Sol 快道 / 额度锁态总览 + 实时队列与补取区 + 一键接入命令** |
| **协同闭环** | 统筹多项目节奏与独立复核 | 可在跨账号 AutoLoop 阶段完成时把真实回执反向回传给 Dot |

```text
┌──────────────────────────────────────────────────────────────────────────────┐
│  模式一 · AutoLoop 模式（总控与持续推进 · 断点续跑 · Cadence Audit A/B/C）    │
│  你 ──▶ Dot 总指挥 ──▶ 拆解任务 / 事件触发汇报 / 跨账号接力 / 节奏复盘        │
│              ▲                                               │               │
│              │  跨账号里程碑回传 · 共用 SQLite WAL 队列       │ 派发本机任务   │
│              │                                               ▼               │
│  ChatGPT.app (Dot / Sol 快道) ◄── DotCrew.app ◄── Antigravity / Codex / Claude│
│  模式二 · As Subagent 模式（原生 Swift AX + MCP · --sol · 0-Token watch）    │
└──────────────────────────────────────────────────────────────────────────────┘
```

### `v0.2.4` 核心升级（Dot 多气泡真闭环 · 对话内嵌活卡片 · 多实例锁定）
- **Dot 异步多气泡真闭环等待**：实时检测 WebArea 内的输入指示（`正在输入` / `is typing` / `typing…` / `正在思考` / `thinking…` → `typing_indicator_active`），合并同一用户轮次下的连续助手气泡（`\n\n` 分隔并去重，回报 `bubble_count`），并在 `DotCrewScheduler` 中引入静默窗口（默认 `10s`）与短回执宽限期（默认 `28s`，如「收到，我先核对一下…」）持续更新 `partial_answer`；若最终汇报仍晚到，只读 `recover_answer` 可原子补全已 `done` 任务的正文（绝不重发）。同步修复 Dot 任务卡片误污染 `active_model` 与 ChatGPT 代码块 `//` 注释换行丢失问题；
- **双 SEP-1865 MCP App 架构（`ui://dotcrew/card.html` + `ui://dotcrew/panel.html`）**：
  - **`ui://dotcrew/card.html`**（`scrollable: false`、`prefersBorder: false`）：紧凑实时对话活卡片，**仅挂载于派单工具** `submit`、`followup`、`generate_image` 与 `chatgpt_chat`；内置 Bot Studio 级进度环、三步流程条、分段进度条与 **4 套可切换皮肤**（`Studio` / `Kimi` / `紧凑胶囊` / `极客终端`，`set_card_skin` 持久化），运行期每 `1.2s` 自动调用 `dotcrew_ui_action(action: "job_status", job_id)` 轮询进度、流式展示多气泡正文与锁定别名、支持一键复制/展开、只读复核、两步取消与跳转总控台；只读/查询/取消工具（`health_check` / `usage_limits` / `list_jobs` / `status` / `result_by_id` / `recover_answer` / `cancel_job`）仅返回纯净结构化 JSON，**不弹出内嵌卡片**；本地 Web 控制台同步新增 `GET /card?job_id=...&skin=...` 与 `GET /api/job?job_id=...`；
  - **`ui://dotcrew/panel.html`**：`aux_pane` & `global` 双模冷灰观测台（`open_dotcrew_panel` / `cadence_audit`），已与 `card.html` 统一 Bot Studio 深浅色系，Subagent 概览新增已锁定 Profile 徽章；Codex CLI / Claude Code 等非 UI 宿主继续优雅返回完整结构化 JSON；
- **通用多实例 Profile 锁定（Multi-Instance Pinning）**：支持多隔离 `ChatGPT.app` 实例并存场景，通过 `dotcrew instances`、`dotcrew pin <profile_or_pid> --alias <name> [--user-data-dir PATH]`、`dotcrew unpin` 与环境变量 `DOTCREW_TARGET_PROFILE` 跨重启精准路由目标实例，菜单栏与设置页实时显示锁定状态并支持一键解除锁定；
- **单任务账号血缘记录（Per-Job Account Provenance）**：每条新任务在入队与派发时将当时的 `target_profile` / `target_alias` 持久化写入 `queue.sqlite`，多账号任务保留在同一个统一队列面板内，通过克制的来源标签与可选账号筛选器清晰区分（历史旧记录保持未标注，绝不拿当前全局锁定账号回填伪造）；
- **延续 `v0.2.3` 丝滑底座**：保留派单后台自动唤醒 + 零闪烁 `AXValue` 优先直写、平静待机零术语 UI、一键唤醒/授权/清理历史、内置 LaunchAgent 常驻（`dotcrew autostart on|off|status`）与免费 `GPT-6.2 Sol (Instant)` 快道，验收报告见 [v0.2.4](docs/LIVE-TEST-REPORT-v0.2.4.md) 与 [v0.2.1](docs/LIVE-TEST-REPORT-v0.2.1.md)。

---

## 四大核心能力

### 1. 反向 MCP 引擎与零 Token 守望
- **原生 Swift AX 穿透、多气泡合并与多实例路由（[DotAXEngine.swift](Sources/DotCrewCore/DotAXEngine.swift)）**：通过 macOS Accessibility API（`AXUIElementCopyElementAtPosition` 穿透 Chromium `AXGroup` 断层直达 `AXWebArea`）读取与驱动官方 `ChatGPT.app`，不逆向私有协议、不抓 Cookie/Token、不修改客户端二进制；支持 Dot 实时输入指示检测（`typing_indicator_active`）、同轮次连续多气泡合并（`bubble_count`）、代码块换行保留（`//` 单行注释不粘连），以及基于进程参数解析的通用多实例 Profile 锁定（`instances` / `pin` / `unpin` / `DOTCREW_TARGET_PROFILE`）。
- **后台无感、派单自动唤醒与零闪烁直写**：内置 `BackgroundFocusGuard`（操作后自动还原前序焦点）、`PasteboardSnapshot`（无损快照与还原剪贴板）与 `canDrive`（检测真人操作或未发送草稿 `draft_present` 时自动让路，绝不误删草稿）；被动只读检查绝不弹窗，实际派单时自动唤醒或取消最小化 `ChatGPT.app`，并优先使用无闪烁 `AXValue` 后台直写，失败再平滑回退瞬时粘贴。
- **SQLite WAL 队列、Dot 多气泡静默窗与 Commit-Point 防重发铁律（[QueueStore.swift](Sources/DotCrewCore/QueueStore.swift) · [Scheduler.swift](Sources/DotCrewCore/Scheduler.swift)）**：
  - 越过发送提交点后若遇异常或崩溃，任务锁死为 `unconfirmed`，**绝不自动重发**，仅允许只读 `recover_answer` 补取；
  - Dot 模式下结合 `typing_indicator_active`、静默窗与短回执宽限期防止过早结单，并持续写入最新 `partial_answer`；若最终汇总气泡晚到，对已 `done` 的 Dot 任务调用只读 `recover_answer` 会原子刷新更长正文；
  - 每次响应返回结构化 `client_action` 与可选 `target_profile` / `target_alias` / `bubble_count`，超时或取消时保留 `partial_answer` + `incomplete: true`（与已核验完整 `answer` 严格隔离）。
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

### 3. 原生 macOS 菜单栏总控台（`DotCrew.app v0.2.4`）
- 标准 macOS `.app` 应用包（`CFBundleIdentifier: io.github.harzva.dotcrew`，`LSUIElement = true`，不占 Dock 栏），双击启动即自动打开去重单顶栏的观测台窗口并在右上角菜单栏常驻（`--autoloop` / `--subagent` 可直达对应模式，`--background` 可仅菜单栏静默启动）；即使后台已有 `dotcrew mcp` 持有队列锁，GUI 依然以 Companion 模式正常打开并与后台无缝协同。图标由零依赖 CoreGraphics 脚本 [generate-icon.swift](Assets/generate-icon.swift) 在构建期动态生成 `DotCrew.icns`（仓库内不提交二进制图标）。
- **平静待机菜单栏、多实例锁定展示与一键唤醒**：无在途任务且 `ChatGPT.app` 未启动或最小化时显示平静的 `待机 · 自动唤醒`（不再亮起刺眼告警叹号），菜单栏直接提供「唤醒 ChatGPT.app」；如已通过 `dotcrew pin` 锁定目标 Profile，菜单栏与「运行与后台」分页会清晰展示已锁定别名并支持一键「解除锁定」；告警仅保留给真正需要人工介入的状态（`需辅助功能权限`、`草稿阻塞`、`额度耗尽`）。
- **左上角 ChatGPT 风格模式下拉切换器**：观测台原生顶部工具栏与内嵌 `WKWebView` 双向同步提供 `AutoLoop · 持续总控` ↔ `Subagent · 子智能体` 下拉切换（自动记忆上次选择，仅切换前台聚焦视图，后台双引擎始终同步在线），原生窗口自动隐藏重复的网页顶栏。
- **四分页原生设置与 LaunchAgent 常驻**：内置 4 个清晰分页——**运行与后台**（一键开关 LaunchAgent 后台常驻与开机自启 `http://127.0.0.1:3858`、打开 Web 控制台、唤醒 `ChatGPT.app`、已锁定 Profile 管理、轮询与 `report.json`）、**默认模型**、**MCP 接入**、**权限与工具**（一键 `AXIsProcessTrustedWithOptions` 授权引导、安装 CLI、同步技能与打开数据目录）。

### 4. 双 SEP-1865 MCP App 架构（对话内嵌活卡片 + 总控台）+ Codex JSON 优雅降级
- 纯净 JSON-RPC 2.0 Stdio MCP（[MCPServer.swift](Sources/DotCrewCore/MCPServer.swift)，`serverInfo: { name: "dotcrew", version: "0.2.4" }`），不监听网络端口，stdout 严格零杂音。
- 同时宣告 `capabilities.resources`（**2 个资源**）与 `capabilities.tools`（**14 个工具**）：
  - **`ui://dotcrew/card.html`（对话内嵌活卡片）**：MIME `text/html;profile=mcp-app`，`_meta.com.google.antigravity/ui.scrollable = false`、`_meta.ui.prefersBorder = false`，**仅绑定到派单工具 `submit`、`followup`、`generate_image` 与 `chatgpt_chat`**；支持 `Studio` / `Kimi` / `紧凑胶囊` / `极客终端` 4 套皮肤（经 `set_card_skin` 持久化）、进度环/三步条与 `1.2s` 实时轮询 `dotcrew_ui_action(action: "job_status", job_id)`，流式展示多气泡进展与已锁定别名，支持展开/一键复制正文、只读复核、两步确认取消与点击「打开总控台」调用 `open_dotcrew_panel({})`；其余只读/查询/取消工具不绑定 `_meta.ui`（纯 JSON 返回）；
  - **`ui://dotcrew/panel.html`（双模冷灰总控观测台）**：MIME `text/html;profile=mcp-app`，统一 Bot Studio 深浅视觉系统，绑定到 `open_dotcrew_panel`（`aux_pane` 侧栏 + `global` 全局入口）与 `cadence_audit`，Subagent 视图同步展示已锁定 Profile 徽章；
  - **Codex CLI / Claude Code / 通用 stdio 宿主**：自动忽略 UI 渲染元数据，直接获得完整结构化 JSON 负载（含 `view_mode`、`target_profile`、`target_alias`、`bubble_count`、`typing_indicator_active` 等），无报错、无功能缺失。

| MCP 工具 | 用途 | 绑定 MCP App 资源 / 备注 |
| --- | --- | --- |
| `open_dotcrew_panel` | 返回完整仪表盘负载并打开 DotCrew 总控台（支持空参 `{}` 或 `view_mode: "autoloop" \| "subagent"`） | `ui://dotcrew/panel.html`（`aux_pane` + `global`，可由内嵌卡片呼起） |
| `cadence_audit` | 计算 AutoLoop 节奏复盘 A / B / C 报告 | `ui://dotcrew/panel.html` |
| `health_check` | 只读检查辅助功能、ChatGPT 窗口、已锁定实例、草稿、额度与队列（仅在用户明确要求 DotCrew / `ChatGPT.app` 时调用，勿主动探测） | 纯 JSON（无内嵌卡片 · 只读） |
| `submit` | 提交新任务到 Dot / ChatGPT 模式（最小化时自动唤醒，支持 Dot 多气泡等待、免费 `gpt-6.2-sol`、`allow_free_fallback` 与可选 `attachments` 最多 5 个本地图片/PDF），返回 `job_id` 与 `watch_command` | `ui://dotcrew/card.html`（内嵌活卡片） |
| `followup` | 在已完成任务的同一会话中继续追问（支持可选 `attachments` 最多 5 个本地图片/PDF） | `ui://dotcrew/card.html`（内嵌活卡片） |
| `status` | 查看任务当前状态、`bubble_count` 与 `client_action` | 纯 JSON（无内嵌卡片 · 只读） |
| `chatgpt_chat` | 免费 `gpt-6.2-sol` (Instant) 快道对话，支持可选 `project` 自动注入 DevSpace `open_workspace`（`mode="dot"` 仍原生直读本地路径，不注入 DevSpace） | `ui://dotcrew/card.html`（内嵌活卡片） |
| `generate_image` | 调用 ChatGPT 生图（默认 `mode="chatgpt"` 省 Dot 额度，支持 `aspect_ratio`、最多 5 个参考附件与可选 `output_dir` 副本；绝不把 `output_dir` 发给 ChatGPT） | `ui://dotcrew/card.html`（内嵌活卡片） |
| `result_by_id` | 读取已核验完整结果或 `partial_answer`（`incomplete: true`）；生图任务支持 `image_mode="file"\|"preview"\|"inline"\|"none"` | 纯 JSON（无内嵌卡片 · 只读） |
| `recover_answer` | 对 `unconfirmed` 或晚到多气泡的 `done` Dot 任务做只读补取/补全（绝不重发） | 纯 JSON（无内嵌卡片 · 只读） |
| `cancel_job` | 取消排队中或运行中的任务（保留 `partial_answer`） | 纯 JSON（无内嵌卡片） |
| `usage_limits` | 读取缓存或实时额度横幅、可用模型与已锁模型 | 纯 JSON（无内嵌卡片 · 支持 `--refresh`） |
| `list_jobs` | 列出近期队列任务与各状态计数 | 纯 JSON（无内嵌卡片 · 只读） |
| `dotcrew_ui_action` | 面板/卡片内交互动作（`job_status`、`switch_view_mode`、`wake_chatgpt`、`request_accessibility`、刷新、切源、切项目、补取、两步取消、两步清理历史 `clear_history`） | `_meta.ui.visibility = ["app"]` |

---

## 安装与构建（仓库零二进制，按需下载或本地编译）

为保持 `DotCrew` 仓库轻量洁净，Git 仓内**绝不提交**编译产物（`*.app/`、`.build/`、`dist/` 或 `.icns`）。

### 方式 1：一行自动安装 GitHub Releases 预编译 `.app`（最推荐，免编译）
直接运行仓库内的零依赖安装脚本 [scripts/install-macos.sh](scripts/install-macos.sh)（自动下载最新版 Universal 2 `.zip`、校验 `SHA256SUMS.txt`、移除隔离属性、安装到 `/Applications/DotCrew.app`、注册 `~/.local/bin/dotcrew` 并同步 `SKILL.md`）：

```sh
curl -fsSL https://raw.githubusercontent.com/Harzva/dot-autoloop/main/plugins/dotcrew-app/scripts/install-macos.sh | bash
```

或者手动前往 [Releases 页面](https://github.com/Harzva/dot-autoloop/releases) 下载 `DotCrew-<tag>-macos.zip` 与 `SHA256SUMS.txt`：
1. 校验哈希，使用 `ditto` 完整解压 `.app` 并移入 `/Applications/`：
   ```sh
   shasum -a 256 -c SHA256SUMS.txt
   ditto -x -k DotCrew-*-macos.zip ./dotcrew-unpack
   xattr -dr com.apple.quarantine ./dotcrew-unpack/DotCrew.app
   mv ./dotcrew-unpack/DotCrew.app /Applications/DotCrew.app
   # 可选：注册 CLI 软链 ~/.local/bin/dotcrew
   /Applications/DotCrew.app/Contents/MacOS/DotCrew install-cli
   ```
2. 双击 `/Applications/DotCrew.app` 启动菜单栏总控台，或直接运行 `dotcrew web --open` 打开本地 Web 控制台（`http://127.0.0.1:3858`）。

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

1. **Web 控制台 vs 独立应用 / LaunchAgent 辅助功能权限口径（诚实说明）**：
   - **浏览器标签页本身不需要任何系统权限**：访问 `http://127.0.0.1:3858` 只是普通本地网页；
   - **从已授权终端或宿主（如 Terminal / Antigravity / Codex）直接运行 `dotcrew web`**：子进程自动继承宿主 App 的 macOS 辅助功能（TCC）权限，无需重复弹窗；
   - **独立运行 `DotCrew.app` 或启用 `dotcrew autostart on`（LaunchAgent）**：需要一次性授予 `DotCrew.app` 辅助功能权限（首次交互打开会自动调用 `AXIsProcessTrustedWithOptions` 提示，也可在界面点「一键授权」）。若使用 `--sign-identity "Developer ID Application: ..."` 正式签名，该授权在跨版本升级后**永久保留**；若使用 `--ad-hoc` 自签名版升级后开关仍亮却提示缺权限，在系统设置列表点下方 **`-`** 移除旧条目再重新勾选即可。
2. **`ChatGPT.app` 窗口与自动唤醒**：
   - 日常可留在后台被其他窗口遮挡，也可以最小化静默待机；
   - 被动只读检测（`probe` / `health_check`）不会主动唤醒或打扰你；真正派单（`submit` / `followup`）或点击「立即唤醒」时会自动在后台启动/展开 `ChatGPT.app` 并还原你的前序前台窗口。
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
4. **多实例 Profile 锁定、后台常驻（LaunchAgent）、本地 Web 控制台、GUI 启动参数与队列命令**：
   - 多实例 Profile 锁定：
     - `dotcrew instances [--json]`：列出本机全部运行中的 `ChatGPT.app` 实例（PID、窗口标题、Profile 标识与当前锁定状态）
     - `dotcrew pin <profile_or_pid> [--alias NAME] [--user-data-dir PATH] [--json]`：将 DotCrew 跨重启持久锁定至指定实例 Profile（写入 `settings.json`；也可用 `DOTCREW_TARGET_PROFILE=<profile>` 环境变量单次覆盖）
     - `dotcrew unpin [--json]`：清除锁定，恢复自动实例选择
   - LaunchAgent 后台常驻与开机自启：`dotcrew autostart <on|off|status> [--port 3858] [--report FILE] [--json]`（写入 `~/Library/LaunchAgents/io.github.harzva.dotcrew.web.plist`，保持 `http://127.0.0.1:3858` 开机常驻，也可在设置 → `运行与后台` 一键开关）
   - 本地 Web 控制台与内嵌卡预览：`dotcrew web [--port 3858] [--mode autoloop|subagent] [--open]`（仅绑定 `127.0.0.1`，提供 `/` 总控台、`/card?job_id=...` 活卡片视图与防跨站 `Origin` 校验的 `/api/dashboard`、`/api/job`、`/api/action` 接口；`dotcrew card-preview --out <PATH> [--state done|running]` 可导出独立离线卡片 HTML 快照）
   - GUI 启动参数：`DotCrew --autoloop`（直接打开 AutoLoop 复盘视图）、`DotCrew --subagent`（直接打开 Subagent 控制台视图）、`DotCrew --observatory`、`DotCrew --settings`、`DotCrew --background`（仅菜单栏常驻）
   - 队列命令：`dotcrew submit [--sol | --allow-free-fallback] [--devspace] [--attach <path>]...` / `chatgpt-chat [--project <dir>] [--attach <path>]...` / `followup [--attach <path>]...` / `generate-image [--aspect-ratio 16:9] [--output-dir <dir>] [--attach <path>]...` / `status` / `result` / `watch` / `recover` / `cancel` / `history` / `daemon` / `web` / `autostart` / `instances` / `pin` / `unpin` / `mcp`
   - 附件约束（与 `gemini_worker` 对齐）：最多 **5** 个本地文件（`png` / `jpg` / `jpeg` / `webp` / `gif` / `pdf`，单文件 ≤ **25 MB**，`--attachment` 为 `--attach` 别名）；入队前 fail-fast 校验（`invalid_attachment`，拒绝符号链接、缺失/空/目录/不可读文件与敏感文件名），去重保序；粘贴失败直接报错（`attachment_attach_failed`），**绝不静默丢弃附件改为纯文本发送**。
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
- **双向闭环防递归（`Dot <-> AGY` · `DOTCREW_SUBAGENT=1`）**：当 Dot 通过 `agy -p` / `agy-subagent` / `agy acp` 反向拉起子 `agy` 会话时注入 `DOTCREW_SUBAGENT=1`（支持 `1` / `true` / `yes` / `on`），`submit` / `followup` / `generate_image` 会立即快拒返回 `recursion_blocked`（零写库、零 AX 调用），只读查询不受影响。
- **外部输出视为不可信文本**：Dot / ChatGPT 返回内容在执行本机命令或改动代码前仍须由主 Agent 或人工复核。
