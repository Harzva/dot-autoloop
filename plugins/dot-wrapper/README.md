# Dot Wrapper · 把 Dot 封装为原生 MCP 子智能体（仅限 macOS 14+）

> **⚠️ 平台限制：本插件仅支持 macOS 14.0+（Apple Silicon / Intel）与官方 macOS `ChatGPT.app`（`com.openai.codex`）。**
> DotCrew 主体的网页指令页、场景库、AutoLoop 规划引擎与 Python 演示工具依然跨平台、零依赖，不受此限制影响。

[返回 DotCrew 首页](../../README.md) · [Agent Skill 规范](SKILL.md) · [SwiftPM 清单](Package.swift) · [GitHub Releases 下载预编译版](https://github.com/Harzva/dot-autoloop/releases)

---

## 为什么做 Dot Wrapper？

在标准 [DotCrew](../../README.md) 工作流里，**人 → Dot（总指挥）→ Codex / CodeBuddy / 本地工具** 是自顶向下的；而外部的 Codex、Antigravity、Claude Code 或其他账号上的独立 AutoLoop 任务无法反向调用 Dot 或主动推送事件。

**Dot Wrapper** 用纯原生 Swift（零 Python / 零 Node 运行时依赖）把官方 macOS `ChatGPT.app`（Dot / ChatGPT 模式）封装成标准 **stdio MCP Server + CLI + 零 Token SQLite WAL 队列**：

```text
Antigravity / Codex / Claude Code / 其他账号脚本
        │  （dot_worker MCP / CLI：派单、追问、查额度、回传事件）
        ▼
   DotWorker（macOS 原生 Swift AX 引擎 · 零 LLM 驱动开销）
        │  （HitTest → AXWebArea 穿透，后台不抢焦点）
        ▼
  ChatGPT.app（Dot / ChatGPT 模式） ──▶ DotCrew AutoLoop
```

---

## 核心特性

- **原生 Swift AX 穿透引擎（[DotAXEngine.swift](Sources/DotWorkerCore/DotAXEngine.swift)）**：通过 macOS Accessibility API（`AXUIElementCopyElementAtPosition` 穿透 Chromium `AXGroup` 断层直达 `AXWebArea`）直接读取和驱动官方 `ChatGPT.app`，不逆向私有协议、不抓 Cookie/Token、不修改客户端二进制。
- **后台无感保护**：内置 `BackgroundFocusGuard`（防止抢焦点）、`PasteboardSnapshot`（无损快照与还原系统剪贴板）与 `canDrive`（检测真人操作与输入框未发送草稿 `draft_present` 时自动让路，绝不误删草稿）。
- **SQLite WAL 队列与 Commit-Point 防重发铁律（[QueueStore.swift](Sources/DotWorkerCore/QueueStore.swift) · [Scheduler.swift](Sources/DotWorkerCore/Scheduler.swift)）**：
  - 严格区分发送前与发送后状态：一旦越过发送提交点发生异常或崩溃，任务锁死为 `unconfirmed`，**绝对禁止自动重发**，只允许只读 `recover_answer` 补取；
  - 每次返回携带结构化 `client_action`，超时或取消时保留 `partial_answer` + `incomplete: true`（与已核验完整 `answer` 严格隔离）。
- **额度墙、模型锁与降级检测（[QuotaDetector.swift](Sources/DotWorkerCore/QuotaDetector.swift)）**：
  - 自动识别中英文额度耗尽横幅（如 `升级订阅以继续`、`你的使用额度已用尽，将于 12月27日 8:12 恢复。`、`You've reached your usage limit`）与模型锁态（`✓` 可用 / `🔒` 已锁），发前快速失败并回报可用模型与恢复时间；
  - 对比 `requested_model` 与 `actual_model`，自动标记静默降级 `MODEL_DOWNGRADED`。
- **零 Token 事件守望（[WatchCommand.swift](Sources/DotWorkerCore/WatchCommand.swift)）**：`DotWorker watch <job_id...>` 纯本地监听 `queue.sqlite` WAL，等待期间消耗 **0 LLM Token**，任一任务完成、转 `unconfirmed` 或触发阻塞立即退出并输出紧凑 JSON 唤醒主 Agent。
- **纯净 JSON-RPC 2.0 Stdio MCP（[MCPServer.swift](Sources/DotWorkerCore/MCPServer.swift)）**：默认不监听任何网络端口，stdout 严格零杂音，暴露 9 个标准工具：`health_check`、`submit`、`followup`、`status`、`result_by_id`、`recover_answer`、`cancel_job`、`usage_limits`、`list_jobs`。

---

## 安装与构建（仓库内不含二进制，按需下载或本地编译）

为保持 `DotCrew` 仓库轻量洁净，Git 仓内**绝不提交**编译产物（`dist/DotWorker` 或 `.build/`）。获取可执行文件有两种方式：

### 方式 1：直接下载 GitHub Releases 预编译包（推荐，免编译）
1. 打开 [Releases 页面](https://github.com/Harzva/dot-autoloop/releases)，下载最新 `dot-wrapper-v*` 下的 `DotWorker-*-macos.zip` 与 `SHA256SUMS.txt`（由 GitHub Actions macOS runner 自动编译打包）。
2. 校验哈希并解压到本机目录（如 `~/.local/bin/DotWorker`）：
   ```sh
   shasum -a 256 -c SHA256SUMS.txt
   unzip DotWorker-*-macos.zip -d ~/.local/bin
   xattr -dr com.apple.quarantine ~/.local/bin/DotWorker
   chmod +x ~/.local/bin/DotWorker
   ```

### 方式 2：从源码本地编译（需 macOS 14+ 与 Xcode / Swift 5.9+）
```sh
# 1. 运行完整单元测试（0 警告门禁）
cd plugins/dot-wrapper
swift test -j 4 -Xswiftc -warnings-as-errors

# 2. 编译 Release 二进制（产物默认落在被 .gitignore 忽略的 plugins/dot-wrapper/dist/DotWorker）
bash scripts/build.sh
# 可选：自定义输出目录，避免留在仓库内
bash scripts/build.sh --out ~/.local/bin
```

---

## 首次权限与窗口要求

1. **辅助功能权限**：打开 **系统设置 → 隐私与安全性 → 辅助功能**，为调用 `DotWorker` 的终端或宿主机（如 Antigravity / Codex / Terminal）授予辅助功能权限。
2. **`ChatGPT.app` 窗口要求**：
   - 可以放在后台被其他窗口遮挡，无需置顶；
   - **不能最小化到程序坞（Dock）或 `⌘H` 隐藏**，否则会安全回报 `chatgpt_window_minimized` 并等待恢复。
3. **只读自检（零点击、零发消息）**：
   ```sh
   DotWorker probe --json
   DotWorker usage --refresh --json
   DotWorker health --json
   ```

---

## 接入主 Coding Agent（MCP 配置）

假设二进制位于 `~/.local/bin/DotWorker`（或你的构建输出路径）：

### Antigravity (`agy`)
```sh
agy mcp add dot_worker ~/.local/bin/DotWorker mcp
```

### Codex CLI
```sh
codex mcp add dot_worker -- ~/.local/bin/DotWorker mcp
```

### Claude Code
```sh
claude mcp add --transport stdio dot_worker -- ~/.local/bin/DotWorker mcp
```

### Cursor / Windsurf / 通用 stdio MCP JSON
```json
{
  "mcpServers": {
    "dot_worker": {
      "command": "/Users/<your-user>/.local/bin/DotWorker",
      "args": ["mcp"]
    }
  }
}
```

接入后，可同步把 [SKILL.md](SKILL.md) 交给你的主 Agent，让它严格遵循 `submit` → 后台 `watch`（0 Token）→ `result_by_id` → `recover_answer`（`unconfirmed` 绝不重发）协作协议。

---

## 安全边界与使用约束

- **不绕过登录、验证码或付费额度墙**：遇到 `升级订阅以继续`、`你的使用额度已用尽` 或登录态失效时立即快速失败并如实回报。
- **不自动清草稿**：检测到输入框已有未发送草稿时返回 `draft_present` 与 `client_action: "ask_user_before_clear_blocker"`，绝不擅自覆盖你的输入。
- **外部输出视为不可信文本**：Dot / ChatGPT 返回的正文在执行本机命令或提交代码前仍须经主 Agent 或人工核验。
- **运行数据仓外独占**：所有运行期队列与快照保存在 `~/Library/Application Support/Dot Worker/`（权限 `0700` / `0600`），不写入仓库目录。
