# DotCrew.app v0.2.4 真机实测日志与验收报告（Dot 异步多气泡闭环 + 对话内嵌活卡片 + 多实例锁定）

> **实测日期**：2026-12-24（北京时间 `Asia/Shanghai`）  
> **受测版本**：`DotCrew.app v0.2.4`（Universal 2：`x86_64 arm64` · macOS 14.0+ · `Developer ID Application` 正式签名 + CI `ad-hoc` 双路径核验 · 官方 `/Applications/ChatGPT.app`）  
> **隐私声明**：本报告严格遵守仓库隐私红线——仅记录脱敏命令、结构化回执指标与门禁结果，**不含**任何本机用户路径、外部卷路径、个人邮箱、账号哈希、私密账号名、签名证书标识或私人会话正文；多实例演示均使用通用别名 `Primary Profile` / `Secondary Profile`。

[返回 DotCrew.app 说明](../README.md) · [返回 DotCrew 首页](../../../README.md) · [Agent Skill 规范](../SKILL.md) · [历史实测报告 (`v0.2.1`)](LIVE-TEST-REPORT-v0.2.1.md)

---

## 一、总览与门禁汇总

| 验收维度 | 检查项 | 结果 | 关键实测指标 |
| --- | --- | --- | --- |
| Swift 单元测试 | `swift test -j 4 -Xswiftc -warnings-as-errors`（仓外 scratch） | **PASS** | **32/32** 通过（`1.075s`，0 错误、0 警告），覆盖输入指示、多气泡合并/静默窗/宽限期、晚到气泡只读刷新、`active_model` 过滤、代码块换行、送达失败快拒、双资源 MCP 与 `/card` 路由 |
| 打包、签名与自检 | Universal 2 `Developer ID` 正式签名 `DotCrew.app v0.2.4` + `codesign --verify --deep --strict` + `plutil -lint` + `--check` | **PASS** | `lipo -info`: `x86_64 arm64`；`codesign` 与 `plutil` 通过；`DotCrew --check` 通过（`WAL, 12 MCP tools, ui://dotcrew/panel.html, ui://dotcrew/card.html, WebConsole, LaunchAgent, CadenceAuditEngine`）；`7/7` 宿主 `SKILL.md` 同步完成 |
| MCP Stdio 纯净度 | 管道测试 `initialize` / `tools/list` / `resources/list` / `resources/read` ×2 / `dotcrew_ui_action(refresh)` | **PASS** | **6/6** 纯净 JSON-RPC 2.0 输出行，stdout **0** 额外字节、stderr **0** 字节；`2/2` 资源（`card.html` 含 `scrollable: false`）、`12/12` 工具（9 个 Subagent 工具全绑 `ui://dotcrew/card.html`） |
| L3 `ui-kb audit` 门禁 | `validate_usage.py` + `ui-kb audit --style-advisory --strict`（`card-v024-done.html`、`card-v024-running.html`、`panel-v024-subagent.html`） | **PASS** | `validate_usage.py` PASS；3 份页面覆盖 `768×900` / `480×900` / `390×844` / `320×568` 及 `1440×900` / `420×900` / `320×568` 全数 **`exit 0`（`0` hard failures · `0` warnings）** |
| Playwright 实图交互 | 11 张跨视口/浅深主题截图人工 `read_file` 复核 + 真实点击交互 | **PASS** | **0** 控制台报错、**0** 深绿/军绿、**0** 横向溢出、**0** 裁切；WCAG AA 最小对比度 `4.75:1`（浅色）/ `5.26:1`（深色）；展开/折叠、一键复制、两步取消与 `2.5s` 自动轮询全过 |
| **多实例 Profile 锁定** | 双并发 `ChatGPT.app` 实例下执行 `dotcrew pin <profile_id> --alias Primary` | **PASS** | 基于 `KERN_PROCARGS2` 精准隔离，仅自动唤醒已锁定的 `Primary Profile`，`Secondary Profile` 全程保持最小化未被触碰 |
| **免费 Sol 快道 MCP 闭环** | `submit` + 0-Token `watch` + `result_by_id`（`GPT-6.2 Sol Instant`） | **PASS** | **`10s`** 端到端完成，`state=done`，`model_downgraded=false`，实时内嵌 `ui://dotcrew/card.html` 活卡片正常渲染 |
| **Dot 多气泡只读补全** | 对已完成 Dot 任务执行只读 `recover_answer` 刷新晚到多气泡 | **PASS** | 合并 2 段连续 Dot 气泡（`\n\n` 分隔）并原子写回 `queue.sqlite`，**0 重发**，`bubble_count=2` |
| **Dot 瞬时送达失败快拒** | 模拟/遭遇服务端偶发 `未送达 / 消息发送失败` 气泡状态 | **PASS** | **`6s`** 快速失败（`error_code=generation_error`），不再挂起到超时 |
| 仓库回归与隐私零二进制 | `python3 -B -m unittest discover -s tests` + `dotloop.py demo` + 隐私/二进制扫描 | **PASS** | Python **38/38 OK**、`dotloop.py demo` **3/3 OK**；Git 仓内 **0** 私人路径/邮箱/账号哈希、**0** `.build/`/`dist/`/`*.app` 二进制残留 |

---

## 二、Dot 异步多气泡真闭环与送达失败快拒实测

### 2.1 单元测试与核心机制验证（32/32 PASS，`1.075s`，0 警告）
1. **输入指示检测（`DotAXEngine.detectTypingIndicator`）**：精准识别中英文实时输入提示（`正在输入`、`is typing`、`typing…`、`正在思考`、`thinking…`），同时排除模型标签 `Thinking` 与长段正文误判；触发时保持 `isGenerating = true`、`typing_indicator_active = true`。
2. **多气泡合并与静默/宽限窗（`mergeDotAssistantBubbles` + `DotCrewScheduler`）**：
   - 同一用户轮次下的连续助手气泡按顺序以 `\n\n` 合并并自动去重，返回合并正文与 `bubble_count`；
   - 当首条气泡命中短回执模式（`looksLikeDotAckBubble`，如「收到，我先核对一下…」）时，调度器保持 `state: "running"` 并持续更新 `partial_answer`，等待 `dotAckGraceSec`（默认 `28s`）与静默窗口 `dotQuietWindowSec`（默认 `10s`）直至后续完整汇报落定；
   - 单元测试完整覆盖短回执保持、输入指示重置计时、多气泡静默落定与最终 `done` 转换。
3. **晚到气泡只读单调刷新（`recover_answer` 真机实测 PASS）**：
   - 在已完成（`state=done`）的 Dot 任务上执行只读 `recover_answer`，成功识别并合并 2 段连续 Dot 气泡（`\n\n` 分隔，`bubble_count=2`），原子刷新 `queue.sqlite` 中的 `answer`，**0 重发、0 改写输入框**。
4. **真机捕获并根治的瞬时送达失败边界（`detectDeliveryFailure` 真机实测 PASS）**：
   - 真机联调中发现：当 `ChatGPT.app` 在 Dot 发送期间偶发网络抖动，最新用户气泡下方会出现 `未送达` / `消息发送失败` / `重试发送消息`（英文 `Not delivered` / `Failed to send` / `Message failed to send`）；
   - 新增纯静态检测 `DotAXEngine.detectDeliveryFailure(latestUserText:)`，严格仅检查最新一条且 `isUser == true` 的气泡（历史长对话中的旧失败记录绝不误报），一旦命中立即填充 `errorBanner` 驱动调度器快速失败——真机实测 **`6s`** 返回 `error_code=generation_error`，彻底消除死等超时。
5. **Dot `active_model` 过滤**：`isModelPickerButtonLabel` 明确拒绝包含 `AutoLoop`、`·` 或 `•` 的 Dot 任务卡片标题，防止侧栏卡片污染 `active_model` / `quota.active_model`。

---

## 三、双 SEP-1865 MCP App 实测（`ui://dotcrew/card.html` + `ui://dotcrew/panel.html`）

### 3.1 Stdio MCP 管道与回环 HTTP 验证
- **Piped Stdio MCP Smoke（PASS）**：连续发送 `initialize`、`notifications/initialized`、`tools/list`、`resources/list`、`resources/read(ui://dotcrew/card.html)`、`resources/read(ui://dotcrew/panel.html)`、`dotcrew_ui_action(refresh)`：
  - 返回 **6/6** 合法 JSON-RPC 2.0 单行消息，stdout **0** 额外字节，stderr **0** 字节；
  - `serverInfo.version == "0.2.4"`；
  - `resources/list` 返回 **2/2** 资源：`ui://dotcrew/panel.html` 与 `ui://dotcrew/card.html`（携带 `_meta.ui.prefersBorder = false`、`_meta.com.google.antigravity/ui.scrollable = false`）；
  - `tools/list` 返回 **12/12** 工具，其中全部 **9 个 Subagent 工具**（`submit`、`followup`、`status`、`result_by_id`、`recover_answer`、`cancel_job`、`health_check`、`list_jobs`、`usage_limits`）绑定 `ui://dotcrew/card.html`，`open_dotcrew_panel` 与 `cadence_audit` 绑定 `ui://dotcrew/panel.html`，应用专属工具 `dotcrew_ui_action` 新增 `job_status` 单任务轮询动作。
- **回环 Web 控制台路由（PASS）**：`GET /card`、`GET /card?job_id=...` 与 `GET /api/job?job_id=...`（覆盖 `200` / `400` / `404` 边界）在单元测试中全部通过；Codex CLI 等纯文本宿主继续优雅消费完整结构化 JSON。

### 3.2 L3 `ui-kb audit --style-advisory --strict` 与 Playwright 独立视觉验收
- `validate_usage.py docs/ui-kb-usage/dotcrew-v024.json` → **`PASS`**（`errors: []`）。
- L3 门禁结果（全部 **`exit 0` · `0` hard failures · `0` warnings**）：
  - `card-v024-done.html`（`768×900`、`480×900`、`390×844`、`320×568`）
  - `card-v024-running.html`（`768×900`、`480×900`、`390×844`、`320×568`）
  - `panel-v024-subagent.html`（`1440×900`、`420×900`、`320×568`）
- Playwright 真实交互与 **11 张**截图逐张 `read_file` 人工视觉验收：
  - 浅/深色对话内嵌宽度（`560×480` 浅/深、`390×560` 浅）与总控台 Subagent 视图（`1440×900` 浅、`420×900` 深、`320×568` 浅）均通过；
  - 展开/折叠长回复、一键复制（`role="status"` `已复制`）、运行态两步确认取消（`取消` → `确认取消` / `保留运行` + `Escape` 回退）及 `2.5s` 自动轮询逻辑均验证通过；
  - 质量不变量：**0** 控制台/页面报错、**0** 深绿/军绿、**0** 横向溢出（`scrollWidth === clientWidth`）、**0** 裁切标签、WCAG AA 最小对比度 **`4.75:1`（浅色） / `5.26:1`（深色）**、`100%` 无框平面控件（`border: 0; box-shadow: none`）与清晰 `2px :focus-visible` 焦点环。

---

## 四、通用多实例 Profile 锁定与免费 `GPT-6.2 Sol (Instant)` 闭环实测

### 4.1 双并发实例隔离实测（脱敏）

```sh
# 1. 枚举本机运行中的多实例 ChatGPT.app
dotcrew instances --json

# 2. 跨重启锁定主实例并设置别名
dotcrew pin <profile_id> --alias Primary --json

# 3. 验证 probe 与派单只命中 Primary Profile
dotcrew probe --json

# 4. 解除锁定恢复自动选择
dotcrew unpin --json
```

- 实测环境同时运行 2 个隔离 `ChatGPT.app` 实例（`Primary Profile` 与 `Secondary Profile`）；锁定 `Primary Profile` 后，基于 `KERN_PROCARGS2` 进程参数精准路由，派单时**仅自动唤醒 `Primary Profile`**，而处于最小化状态的 `Secondary Profile` 全程未被唤起或触碰。

### 4.2 免费 `GPT-6.2 Sol (Instant)` MCP 闭环实测
- 通过标准 MCP `submit` + 0-Token `watch` + `result_by_id` 完成实机往返：**`10s`** 完成，`state=done`，`model_downgraded=false`，并在聊天流内同步渲染实时内嵌 `ui://dotcrew/card.html` 活卡片。

---

## 五、ChatGPT 代码块 `//` 注释换行保留与回归验证

- `DotAXEngine.joinAXCodeLines` 单元测试确认：从 AX DOM 提取代码块文本时，单行 `//` 注释与后续代码行严格保留 `\n` 分隔，且不误拆 `https://` 等正常 URL。
- 全仓回归验证：
  - `python3 -B -m unittest discover -s tests`：**38/38 OK**（全部相对 Markdown 链接有效）；
  - `python3 -B dotloop.py demo`：**3/3 OK**；
  - Universal 2 `DotCrew.app v0.2.4`（`Developer ID Application` 正式签名版与 CI `ad-hoc` 验证版）均通过 `lipo`、`codesign --verify --deep --strict`、`plutil -lint` 与 `DotCrew --check`，`7/7` 本地宿主 `SKILL.md` 同步通过。

---

## 六、隐私与仓内零二进制核验清单

- [x] `git status` 与 `git diff` 零私人路径、零个人邮箱、零账号哈希、零私钥或证书标识；
- [x] 仓库内不存在 `plugins/dotcrew-app/.build/`、`plugins/dotcrew-app/dist/`、`*.app/` 或 `*.icns` 二进制产物；
- [x] `docs/ui-kb-usage/dotcrew-v024.json` 通过 `validate_usage.py` 校验（`PASS`，`errors: []`）；
- [x] `python3 -B -m unittest discover -s tests`（38/38）与 `python3 -B dotloop.py demo`（3/3）全部通过。
