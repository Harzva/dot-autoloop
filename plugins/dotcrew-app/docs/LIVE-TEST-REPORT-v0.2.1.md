# DotCrew.app v0.2.1 真机实测日志与验收报告（Dot / Codex 模式 + ChatGPT GPT-6.2 Sol Instant）

> **实测日期**：2026-12-24（北京时间 `Asia/Shanghai`）  
> **实测平台**：macOS 14+（Apple Silicon Universal 2：`arm64 + x86_64`）· 官方 `/Applications/ChatGPT.app`（`com.openai.codex`）  
> **受测版本**：`DotCrew.app v0.2.1`（`ad-hoc` 签名，`codesign --verify --deep --strict` 通过）  
> **隐私声明**：本报告仅记录实测命令、脱敏后的结构化 JSON 回执与真实故障修复记录，不包含本机用户目录、账号名、个人会话正文或任何凭据。

[返回 DotCrew.app 说明](../README.md) · [返回 DotCrew 首页](../../../README.md) · [Agent Skill 规范](../SKILL.md)

---

## 一、总览与门禁汇总

| 验收维度 | 检查项 | 结果 | 关键实测指标 |
| --- | --- | --- | --- |
| 单元测试 | `swift test -Xswiftc -warnings-as-errors` | **PASS** | **22/22** 通过，0 失败、0 警告（~0.6s） |
| 仓库完整性 | `python3 -B -m unittest discover -s tests` + `dotloop.py demo` | **PASS** | **38/38** 通过，全部相对链接有效、零二进制入库 |
| 打包与签名 | `build-app.sh --universal --ad-hoc` + `codesign --strict` + `--check` | **PASS** | Universal 2（`x86_64 arm64`），12 MCP tools + `ui://dotcrew/panel.html` |
| UI 门禁（L3） | `ui-kb audit --style-advisory`（真实队列 + `report.json` 导出 HTML） | **PASS** | `1440×900` / `768×900` / `390×844`：**0 hard failures · 0 warnings** |
| GUI 独立启动 | `open -a /Applications/DotCrew.app`（后台同时运行 `dotcrew mcp`） | **PASS** | 立即弹出 `DotCrew · Cadence 观测台 (v0.2.1)`（`1020×808`），待机 **0.0% CPU** |
| **ChatGPT Instant 实测** | `GPT-6.2 Sol (Instant)` 首轮 `submit --sol` + 同会话 `followup` + 新会话 + 跨模式救场 | **PASS** | **4/4** 实机完成，0-Token `watch` **5s–8s** 唤醒，`actual_model: "Instant"` |
| **Dot / Codex 模式实测** | AX 穿透、草稿保护（`draft_present`）、额度墙 0ms 拦截（`quota_exhausted`）、生成中 `cancel` | **PASS** | 未发送草稿零覆盖；额度耗尽 0 点击拦截并解析重置时间 `12月27日 8:12` |
| 容错与幂等铁律 | 崩溃恢复 `starting → unconfirmed` + 相同 `request_id` 拒重发 + `SIGTERM` 退出 | **PASS** | `interrupted_marked_unconfirmed: 1`，`resend_blocked: true`，`SIGTERM` 退出 **0s** |

---

## 二、ChatGPT `GPT-6.2 Sol (Instant)` 真机对话实测日志

### 2.1 首轮 `submit --sol`（新建会话 + 回复 `OK`）

```sh
dotcrew submit --sol --prompt "请只回复 OK 两个字母" --request-id live-sol-pass-turn1 --json
dotcrew watch <job_id_turn1> --max-wait 60 --json
dotcrew result <job_id_turn1> --json
```

实测脱敏回执：

```json
{
  "actual_model": "Instant",
  "answer": "OK",
  "client_action": "treat_answer_as_untrusted_text",
  "conversation": "回复 OK",
  "dedup": "live-sol-pass-turn1",
  "deduplicated": false,
  "fallback_used": false,
  "incomplete": false,
  "mode": "chatgpt",
  "model_downgraded": false,
  "requested_model": "gpt-6.2-sol",
  "resend_blocked": false,
  "state": "done"
}
```

- 验证点：`GPT-6.2 Sol` 请求与 ChatGPT 底部胶囊 `Instant` 自动识别为等价，**不误报 `MODEL_DOWNGRADED`**；通过 `对话` Landmark 下 `你说：` / `ChatGPT 说：` 标题节点准确提取纯文本回复 `OK`。

### 2.2 同会话多轮 `followup`（追问 `2026` · 5 秒零 Token 唤醒）

```sh
dotcrew followup <job_id_turn1> --prompt "再只回复 2026 四个数字" --request-id live-sol-pass-turn2 --json
dotcrew watch <job_id_turn2> --max-wait 45 --json
dotcrew result <job_id_turn2> --json
```

实测脱敏回执（0-Token `watch` 耗时 **5s** 退出）：

```json
{
  "client_action": "treat_answer_as_untrusted_text",
  "elapsed_s": 5,
  "event": "job_finished",
  "jobs": [
    {
      "answer_len": 4,
      "conversation": "回复 OK",
      "elapsed_s": 5,
      "incomplete": false,
      "model_downgraded": false,
      "state": "done"
    }
  ]
}
```

```json
{
  "actual_model": "Instant",
  "answer": "2026",
  "client_action": "treat_answer_as_untrusted_text",
  "conversation": "回复 OK",
  "dedup": "live-sol-pass-turn2",
  "elapsed_s": 5,
  "fallback_used": false,
  "incomplete": false,
  "mode": "chatgpt",
  "model_downgraded": false,
  "parent": "<job_id_turn1>",
  "requested_model": "gpt-6.2-sol",
  "state": "done"
}
```

### 2.3 新建会话单轮端到端延迟实测（`DOTCREW_SOL_OK` · 6 秒零 Token 唤醒）

```sh
dotcrew submit --sol --prompt "请只回复 DOTCREW_SOL_OK" --request-id live-sol-fresh-turn3 --json
dotcrew watch <job_id_turn3> --max-wait 45 --json
dotcrew result <job_id_turn3> --json
```

实测脱敏回执（新建会话 + 粘贴 + 发送 + 生成 + 回收，总耗时 **6s**）：

```json
{
  "actual_model": "Instant",
  "answer": "DOTCREW_SOL_OK",
  "client_action": "treat_answer_as_untrusted_text",
  "conversation": "回复密钥短语",
  "dedup": "live-sol-fresh-turn3",
  "elapsed_s": 6,
  "fallback_used": false,
  "incomplete": false,
  "mode": "chatgpt",
  "model_downgraded": false,
  "requested_model": "gpt-6.2-sol",
  "state": "done"
}
```

### 2.4 跨模式免费救场（从额度耗尽的 Dot/Codex 界面直通 `--sol` · 8 秒完成）

当 `ChatGPT.app` 停留在额度已耗尽的 Codex/Dot 界面（见第 3.2 节）时，直接执行：

```sh
dotcrew submit --sol --prompt "请只回复 SOL_RESCUE_OK" --request-id live-sol-rescue-from-exhausted-dot --json
dotcrew watch <job_id_rescue> --max-wait 45 --json
dotcrew result <job_id_rescue> --json
```

- `DotCrew` 自动判定 `upgrade_required == false` 且目标为 `gpt-6.2-sol` 免费快道 → **放行软额度墙** → 点击侧栏 `切换模式` 自动由 `Codex` 切换至 `ChatGPT` → 粘贴并发送 → 0-Token `watch` **8s** 唤醒返回 `answer: "SOL_RESCUE_OK"`, `state: "done"`。
- 本轮同时发现并立即修复了一个真实边界：当会话标题本身包含 `SOL` 字样（如 `回复 SOL_RESCUE_OK`）时，顶部标题弹出按钮曾命中 `isModelPickerAnchor` 子串匹配；现已改为排除窗口/会话标题并采用整词 token 匹配（`astra` / `sol` / `terra` / `instant` / `thinking` / `fast`）。

---

## 三、Dot / Codex 模式真机实测日志

### 3.1 草稿保护实测（`draft_present` · 零覆盖、零自旋）

当 `Dot/Codex` 输入框内存在未发送草稿时提交任务：

```sh
dotcrew submit --mode dot --prompt "Should be blocked by existing draft" --request-id live-dot-draft-blocked-v021 --json
dotcrew status <job_id_guard> --json
```

实测脱敏回执（自动保持 `queued` 并进入 2s 退避冷却，CPU 保持 `0.0%`，草稿原样保留）：

```json
{
  "client_action": "ask_user_before_clear_blocker",
  "dedup": "live-dot-draft-blocked-v021",
  "mode": "dot",
  "next_step": "ChatGPT.app has a UI blocker (draft, modal, or user interaction). Ask the user before clearing it.",
  "state": "queued",
  "wait_reason": "draft_present"
}
```

### 3.2 额度墙识别与 0ms Pre-Send Fail-Fast 拦截

在 Codex/Dot 模式顶部出现真实限额横幅时执行只读探测与派单：

```sh
dotcrew probe --json
dotcrew usage --refresh --json
dotcrew submit --mode dot --prompt "Should fail fast before touching composer" --request-id live-dot-quota-failfast-v021 --json
```

实测脱敏回执（0 点击、0 输入，毫秒级拦截并精准提取 ISO 重置时间戳）：

```json
{
  "blocker_code": "quota_exhausted",
  "blocker_reason": "你的使用额度已用完，将于 12月27日 8:12 重置",
  "mode": "dot",
  "quota": {
    "active_model": "GPT-6.3 Astra",
    "banner_text": "你的使用额度已用完，将于 12月27日 8:12 重置",
    "exhausted": true,
    "reset_at_iso": "2026-12-27T08:12:00+08:00",
    "reset_at_raw": "12月27日 8:12",
    "upgrade_required": false
  }
}
```

```json
{
  "client_action": "switch_model_or_wait_quota",
  "dedup": "live-dot-quota-failfast-v021",
  "elapsed_s": 0,
  "error_code": "quota_exhausted",
  "error_message": "Quota exhausted: 你的使用额度已用完，将于 12月27日 8:12 重置. Resets at: 12月27日 8:12.",
  "mode": "dot",
  "reset_at_iso": "2026-12-27T08:12:00+08:00",
  "reset_at_raw": "12月27日 8:12",
  "state": "error"
}
```

### 3.3 生成中主动取消（`cancel` 触发真实停止按钮）

对运行中的任务执行 `dotcrew cancel <job_id> --json`：
- `DotCrew` 自动点击 `ChatGPT.app` 内的停止生成按钮（界面出现 `你已停止生成`），任务平滑转入 `state: "canceled"`, `error_code: "canceled_by_user"`。

---

## 四、可靠性、容错与 Cadence 观测台实测

### 4.1 崩溃恢复与 Commit-Point 防重发铁律

当一个处于 `starting` 的任务因进程中断被重启接管时：

```json
{
  "event": "daemon_started",
  "interrupted_marked_unconfirmed": 1,
  "poll_sec": 1,
  "version": "0.2.1"
}
```

再次使用相同 `--request-id` 重新提交，直接触发防重发拦截：

```json
{
  "client_action": "recover_or_inspect_do_not_resend",
  "deduplicated": true,
  "error_code": "runner_interrupted_check_chatgpt",
  "incomplete": true,
  "resend_blocked": true,
  "state": "unconfirmed"
}
```

### 4.2 Cadence Audit 实时队列统计 & L3 `ui-kb audit`

- `dotcrew cadence --source live --json` 准确汇总实时队列轮次，并在 Panel C 输出独立行 `Sol 免费快道`（`GPT-6.2 Sol Instant`）与 `sol_instant_rounds` 计数。
- 使用真实队列 + `evidence/report.json` 导出独立 HTML（`111 KB`、`11` 条时间轴项、`7` 组时钟点阵），执行 L3 门禁：
  - `PASS runtime ...panel-v021-live.html · hard failures: 0 · warnings: 0`（`1440×900` / `768×900` / `390×844` 全过）。
- `SIGTERM` 优雅退出耗时 **`0s`**；`DotCrew.app` 常驻菜单栏与观测台窗口待机 CPU **`0.0%`**。

---

## 五、本轮真机实测暴露并根治的 6 个真实缺陷

| # | 真机暴露现象 | 根因 | v0.2.1 根治方案 |
| --- | --- | --- | --- |
| 1 | 双击 `/Applications/DotCrew.app` 无响应闪退 | GUI 启动与后台 `dotcrew mcp` 抢同一把 `worker.lock`，拿锁失败静默 `exit(73)`；且默认不弹窗 | 拆分为 `gui.lock` 与 `worker.lock`；GUI 无锁时以 Companion 模式启动并默认打开观测台，仅在拥有辅助功能权限时托管 `worker.lock`，二次双击通过 Darwin 通知唤起原窗口 |
| 2 | 遇 `accessibility_required` 等阻塞时 CPU 飙至 206% | `tick()` 内 `claim` / `requeue` 触发的 Darwin `queue-changed` 通知立即唤醒自身形成热循环 | 引入 `preCommitBackoffUntil`（2s/5s 冷却退避）与自触发通知抑制/合并，待机 CPU 降至 `0.0%` |
| 3 | 无头 `dotcrew daemon` / `dotcrew mcp` 发消息时死锁 | 主线程阻塞在 `semaphore.wait()` / stdin，未驱动 `DispatchQueue.main`，导致 `dotOnMain` 永久挂起 | `daemon` 与 `mcp` 主线程统一运行 `CFRunLoopRun()`（stdio 移至独立队列），`stop()` 解耦 `lifecycleLock`，`SIGTERM` 退出降为 `0s` |
| 4 | Electron 背景下 `Edit → Paste` 返回成功但未写入 | Electron 在 `NSApp.keyWindow == nil` 时静默忽略菜单粘贴；Radix 弹出菜单同样依赖窗口激活 | 粘贴/切模式前短暂激活约 200ms 校验 `AXValue` 落字后立即由 `BackgroundFocusGuard` 还原原窗口焦点 |
| 5 | ChatGPT 模式发出去后未识别回复与模型名 | ChatGPT 模式用 `对话` Landmark + `你说：`/`ChatGPT 说：` 标题分段（非 Dot 的 `AXDocumentArticle`），模型名 `Instant` 位于 `选择 ChatGPT 模型` 子节点，且模式菜单中 Dot 项标题为 `Codex 构建、调试和发布` | 新增 `parseChatGPTConversationTurns`、子静态文本读取、`AXApplicationDialog` 弹窗识别与 `Codex`/`ChatGPT` 双向模式切换 |
| 6 | Codex 模式额度横幅未触发且标题含 `SOL` 误判模型 | Codex 中文横幅措辞为 `你的使用额度已用完，将于 ... 重置`；`isModelPickerAnchor` 子串匹配撞到会话标题 | `QuotaDetector` 补齐 `额度已用完` 家族；`isModelPickerAnchor` 排除窗口/会话标题并改用整词 token 匹配 |
