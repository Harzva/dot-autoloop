# DotCrew

围绕 Dot 搭建的本机智能体协作班底——以 **Dot AutoLoop** 作为持续执行引擎，让 Dot 读取你授权的本机项目，既能当**总指挥**调度本机工具与其他智能体，也能自带模型直接下场当**执行者**，按真实回执持续推进、跨账号交接与独立复核。

> 品牌升级为 **DotCrew**，GitHub 仓库与 Pages 地址保持 `Harzva/dot-autoloop` 不变，原有链接全部兼容。

**[浏览 12 个场景](https://harzva.github.io/dot-autoloop/scenes.html) · [打开交互图谱](https://harzva.github.io/dot-autoloop/story.html) · [在线写指令](https://harzva.github.io/dot-autoloop/) · [下载离线 ZIP](https://github.com/Harzva/dot-autoloop/archive/refs/heads/main.zip)**

## 两种核心模式：AutoLoop 模式 vs As Subagent 模式

**DotCrew** 把围绕 Dot 的本地协同收束为互补的**两种核心模式**——可单独启用，也可在 `DotCrew.app` 中同时在线，共享同一套本地 SQLite WAL 状态与回执口径：

| 对比维度 | AutoLoop 模式（总控与持续推进） | As Subagent 模式（子智能体反向调度） |
| --- | --- | --- |
| **主导关系** | **你 → Dot（总指挥）→ 本地工具 / Codex / CodeBuddy** | **Antigravity / Codex / Claude Code → `DotCrew.app` → `ChatGPT.app`** |
| **核心能力** | 长周期多轮任务拆解、断点续跑、事件触发汇报、跨账号接力、**Cadence Audit A / B / C** 节奏复盘 | 原生 Swift AX + stdio MCP 反向调用 Dot / ChatGPT、免费 **`GPT-6.2 Sol (Instant)` 快道（`--sol`）**、0-Token `watch`、`unconfirmed` 绝不重发、草稿保护 |
| **协同闭环** | 盯住多项目跨天进度与独立复核验收 | 可将跨账号 AutoLoop 阶段里程碑与完成事件反向回传给 Dot |
| **平台与入口** | 跨平台（离线网页 + Python 标准库）；macOS 可在 `DotCrew.app` 查看复盘观测台 | 仅限 macOS 14+（`DotCrew.app` 菜单栏 + CLI + SEP-1865 MCP App） |

```text
┌──────────────────────────────────────────────────────────────────────────────┐
│  模式一 · AutoLoop 模式（总控与持续推进）                                     │
│  你 ──▶ Dot 总指挥 ──▶ 断点续跑 / 事件触发汇报 / 跨账号接力 / Cadence 复盘     │
│              ▲                                               │               │
│              │  跨账号完成事件回传 · 统一落库 (SQLite WAL)    │ 派发本机任务   │
│              │                                               ▼               │
│  ChatGPT.app (Dot / Sol 快道) ◄── DotCrew.app ◄── Antigravity / Codex / Claude│
│  模式二 · As Subagent 模式（子智能体反向调度 · 0-Token watch · 草稿与防重发） │
└──────────────────────────────────────────────────────────────────────────────┘
```

> 在 **`DotCrew.app v0.2.4`** 中，窗口左上角提供 **ChatGPT 风格模式下拉切换器**（`AutoLoop · 持续总控` ↔ `Subagent · 子智能体`）：切换仅改变前台视图焦点，**后台 AutoLoop 与 Subagent 双引擎共用同一份 SQLite WAL 并始终同步在线**；支持 **Dot 异步多气泡真闭环等待**、**对话内嵌活卡片（`ui://dotcrew/card.html`，仅绑定 `submit` / `followup`）+ 总控台（`ui://dotcrew/panel.html`）双 MCP App**、**原生附件（`attachments` / `--attach`，最多 5 个本地 PNG/JPEG/WebP/GIF/PDF）**、**逐任务账号来源标记（`target_profile` / `target_alias`）与统一队列筛选**、**多实例 Profile 跨重启锁定**，以及派单时后台自动唤醒 `ChatGPT.app`。

## 给 Agent 的提示词（直接复制发送）

把下面这段直接发给 **Dot**，或任意支持本机目录的 Agent（Codex / Claude Code / Antigravity 等），即可在本机装好并按仓库规范完成离线验收：

```text
请在我已授权的本机环境安装并试用 Dot AutoLoop（官方仓库：https://github.com/Harzva/dot-autoloop）。

1. 确认存放位置：先核对目标电脑和保存目录；若我未指定目录，只问我要放在哪里。若目标位置已有同名项目，先核对来源与本地改动，不要覆盖；否则把公开仓库克隆或下载到新文件夹 dot-autoloop。
2. 先读规范与技能：阅读仓库里的 README.md、docs/tools.md 与 .agents/skills/dot-autoloop/SKILL.md，检查脚本用途。仅在项目目录内操作，不改系统设置、不装全局依赖、不申请额外账号权限。
3. 离线演示验收：打开本地 index.html 或 scenes.html；若本机已有 Python 3.9+，在仓库根目录运行 python3 -B dotloop.py demo 并核对结果。没有 Python 也可以先试用静态页面。若你只能访问网页、无法读写本机，请明确说明“尚未装到本机”，不要假装已安装。
4. 如实回报并停在演示态：告诉我实际下载的版本、如何再次打开、哪项检查通过、哪项未验证，并推荐一个适合新手的场景。先停在演示状态，不扫描私人目录，不创建定时任务。

之后我交给你真实项目任务时，请按 .agents/skills/dot-autoloop/SKILL.md 持续推进：先只读核对断点再动手；每步按真实回执验收后再进入下一步；默认开启事件触发汇报（停用固定分钟定时轮询，在阶段推进、完成、验收失败或关键阻塞时立即汇报，不等固定时间；若存在其他账号独立运行的本机任务且尚未接入 Dot 事件通知，请如实说明边界）；如需指定任务执行模型（例如当前账号实测可用的 GPT-6.2-Astra 等），先以真实派单回执验证可用性并由主调度盯住断点、资源门禁与独立复核，失败或额度耗尽时如实汇报、不偷偷换模型；状态不明不重复派发；需要我决策时给出选项并停在安全断点等待确认。
```

> **使用边界**：只想挑场景或生成指令，直接打开在线[场景库](https://harzva.github.io/dot-autoloop/scenes.html)或[指令页](https://harzva.github.io/dot-autoloop/)即可，无需安装；本机演示仅需 Python 3.9+ 标准库；定时排程仅在你明确指定时间、时区、频率和截止条件后，由 Dot 确认开启。

## DotCrew 架构与双角色分工

**AutoLoop** 是持续执行引擎，**DotCrew** 统领围绕 Dot 的整套实战班底：

```text
DotCrew
├── AutoLoop       持续执行引擎
├── Agents         本地智能体调度
│   ├── Dot 自身    自带任务执行模型（如实测可用的 GPT-6.2-Astra）
│   ├── CodeBuddy  批量任务
│   ├── Codex      编程开发
│   └── 其他智能体适配
├── Plugins        插件生态
│   ├── Spider      小蜘蛛知识地图（独立仓库 Harzva/spidermap；轻量版内置 plugins/spider/）
│   └── DotCrew.app macOS 14+ 原生菜单栏总控台 + AutoLoop 节奏复盘 + 反向 MCP App（内置 plugins/dotcrew-app/）
├── Scenarios      12 个可复用场景库
├── Handoff        跨账号交接
├── Observatory    可视化观测
└── Evidence       真实运行记录
```

在 DotCrew 中，**Dot 既是总指挥，也可以直接当执行者**：它不仅能调用本机 Codex、CodeBuddy 与 Python 工具，自身可用的任务执行模型也能直接下场干活与复核——即使本机 Codex 账号已提示「用量已用尽」，Dot 依然可以顶上执行者位置继续推进 AutoLoop。

```text
                  你
                  │
            Dot · 总指挥
                  │
             AutoLoop
         拆解任务 / 持续推进 / 验收
                  │
  ┌───────────────┼───────────────┬───────────────┐
  │               │               │               │
Dot 自身执行    CodeBuddy        Codex         本地工具
(如 GPT-6.2-Astra) 批量任务        编程开发       Python / 插件
  │               │               │               │
  └───────────────┴───────────────┴───────────────┘
                  │
           Dot 汇总、复查、交付
```

## DotCrew.app v0.2.4（仅限 macOS 14+）：Dot 多气泡真闭环、对话内嵌活卡片与多实例锁定

> **平台说明**：`DotCrew.app` 仅限 **macOS 14.0+**（Universal 2：Apple Silicon + Intel）与官方 macOS `ChatGPT.app`；DotCrew 网页指令页、12 个场景库与 Python 离线规划工具依然跨平台、零依赖。仓库仅保存纯净 Swift 源码，零二进制入库，Universal 2 `.app` 由 GitHub Actions 自动编译并发布至 [GitHub Releases](https://github.com/Harzva/dot-autoloop/releases)。

```text
Antigravity (内嵌活卡片 ui://dotcrew/card.html + 总控台 ui://dotcrew/panel.html) / Codex / Claude Code
        ▲  │
        │  │  stdio MCP（12 工具 + 双 SEP-1865 资源）/ CLI（instances · pin · unpin）/ 0-Token watch
        │  ▼
  DotCrew.app v0.2.4（双模式切换：AutoLoop · 持续总控 ↔ Subagent · 子智能体 · Profile 跨重启锁定）
        ▲  │  ├─ 菜单栏静默待机 + Observatory 去重顶栏 + LaunchAgent 常驻 Web 控制台 (:3858 & /card)
        │  │  └─ Dot 异步多气泡真闭环（正在输入检测 + 静默窗 + 气泡合并）+ 派单自动唤醒 + 零闪烁直写
        │  ▼
  ChatGPT.app（Dot / ChatGPT · 支持多隔离实例锁定 & 免费 GPT-6.2 Sol Instant 快道） ◄──► DotCrew AutoLoop
```

1. **`v0.2.4` 真闭环 Dot 异步多气泡等待与精准解析**：
   - 实时识别 Dot WebArea 中的输入中指示（`正在输入` / `is typing` / `正在思考`），自动将同一用户轮次下的连续多条助手气泡合并为完整正文（`\n\n` 分隔并去重），并在流式生成期间持续更新 `partial_answer`；
   - 针对 Dot 先回「收到，我先核对一下…」再后台补发正式报告的异步习惯，内置**静默窗口 + 短回执宽限期**，绝不把短确认气泡误判为最终完成；若后续气泡仍晚到，只读 `recover_answer` 也可安全补全已 `done` 任务的正文（绝不重发）；同步修复 Dot 任务卡片误污染 `active_model` 与 ChatGPT 代码块 `//` 单行注释丢失换行。
2. **双 SEP-1865 MCP App 架构（内嵌活卡片仅绑 `submit` / `followup` / `generate_image` / `chatgpt_chat` + 总控台）+ Codex JSON 优雅降级**：
   - **`ui://dotcrew/card.html`（对话内嵌活卡片，`scrollable: false`）**：**仅**绑定在 `submit`、`followup`、`generate_image` 与 `chatgpt_chat` 上。其余 7 个只读/查询/取消工具（`health_check`、`usage_limits`、`list_jobs`、`status`、`result_by_id`、`recover_answer`、`cancel_job`）返回纯结构化 JSON、不挂内嵌卡片，且模型不会主动调用 `health_check`。冷灰暗/亮活卡片对齐 Bot Studio 视觉，支持透明 iframe 嵌入、**4 套可切换皮肤（`Studio` / `Kimi` / `紧凑胶囊` / `极客终端`）**、进度环与三步流程条、生图预览/路径复制、`ChatGPT · DevSpace` 工作区标识、可点击复制的短任务 ID（零抖动原位反馈）、静默附件元数据、刷新同步时间戳、每 `1.2s` 自动轮询 `job_status`、只读复核、两步取消与一键打开总控台；
   - **`ui://dotcrew/panel.html`（`aux_pane` 侧栏 & `global` 冷灰总控台）**：由 `open_dotcrew_panel` 与 `cadence_audit` 打开，统一 Bot Studio 冷灰深浅色系，展示 **AutoLoop 节奏复盘 A / B / C 三联视图**与 Subagent 锁定态总览；在 Codex CLI / Claude Code 等纯文本宿主上自动优雅降级为完整结构化 JSON。
3. **原生附件支持（`attachments` / `--attach`）与安全硬拦截**：
   - `submit`、`followup` 与 `generate_image` 支持附带最多 **5 个本地 PNG / JPEG / WebP / GIF / PDF 文件**（单文件 ≤ 25 MB，CLI 支持重复 `--attach` / `--attachment`），在入队前严格拒绝符号链接、目录、空文件、越界路径与敏感文件名，失败时诚实报错、**绝不**静默退回纯文本发送。`generate_image`（CLI `dotcrew generate-image`）默认走 `mode="chatgpt"` 省 Dot 额度，支持 `aspect_ratio` 与可选 `output_dir` 本地副本（绝不传给 ChatGPT），并可通过 `result_by_id(image_mode="file"|"preview"|"inline"|"none")` 返回元数据或 `<=768px`/原图 MCP 图片块。
4. **通用多实例 Profile 锁定与逐任务账号来源标记（Mixed-Account Provenance）**：
   - 本机同时运行多个隔离 `ChatGPT.app` 实例时，可用 `dotcrew instances` 列出所有实例与 Profile，用 `dotcrew pin <profile_or_pid> --alias <name>` 跨重启持久锁定目标实例（或通过 `DOTCREW_TARGET_PROFILE` 环境变量单次覆盖），随时 `dotcrew unpin` 解除。
   - AutoLoop 与 Subagent 共享同一引擎与统一队列；每条新任务在入队与派发时记录真实的 `target_profile` / `target_alias`，混账号任务同队列展示克制来源标签并提供可选按账号筛选（历史旧记录保持未标记，绝不按当前全局锁定态反推篡改）。
5. **丝滑后台体验、免费快道与常驻 Web 控制台**：
   - 延续 `v0.2.3` 派单自动后台唤醒 + 零闪烁 `AXValue` 优先直写、平静待机菜单栏与零术语界面、免费 **`GPT-6.2 Sol (Instant)` 快道（`dotcrew submit --sol`）**、0-Token `watch`、`unconfirmed` 绝不重发、草稿保护，以及内置 LaunchAgent 后台常驻（`dotcrew autostart on|off|status`，回环 Web 控制台 `http://127.0.0.1:3858` 与 `/card`）。
6. **双向闭环协作（`Dot <-> AGY`）与防递归保护（`DOTCREW_SUBAGENT=1`）**：
   - 外部 Agent 经 `DotCrew` 调用 Dot/ChatGPT（新增 `chatgpt_chat` 快道支持可选 DevSpace `open_workspace` 透传，`mode="dot"` 保持原生本地直读不注入 DevSpace），Dot 亦可经 `agy -p` / `agy-subagent` / `agy acp` 反向调度本地 AGY 执行工程任务；子会话设置 `DOTCREW_SUBAGENT=1` 后，`submit` / `followup` / `generate_image` / `chatgpt_chat` 自动快拒返回 `recursion_blocked`（只读查询不受影响），彻底阻断无限互调。

> **权限口径说明**：浏览器打开 `http://127.0.0.1:3858` 本身无需任何权限；在已授权终端/宿主内运行 `dotcrew web` 直接继承宿主辅助功能权限；独立运行 `DotCrew.app` 或开启 `dotcrew autostart on`（LaunchAgent）则需一次性授予 `DotCrew.app` 辅助功能权限（使用 `--sign-identity "Developer ID Application: ..."` 正式签名后跨版本升级永久有效）。

**三步上手**（完整说明与 MCP 工具表见 [plugins/dotcrew-app/README.md](plugins/dotcrew-app/README.md) · Agent 协作规范见 [SKILL.md](plugins/dotcrew-app/SKILL.md) · 实测报告见 [v0.2.4](plugins/dotcrew-app/docs/LIVE-TEST-REPORT-v0.2.4.md) / [v0.2.1](plugins/dotcrew-app/docs/LIVE-TEST-REPORT-v0.2.1.md)）：

```sh
# 1. 一行自动安装最新版 DotCrew.app（自动校验 SHA-256、安装到 /Applications/、注册 CLI 与 Skill）：
curl -fsSL https://raw.githubusercontent.com/Harzva/dot-autoloop/main/plugins/dotcrew-app/scripts/install-macos.sh | bash
# 2. 一行接入 Antigravity / Codex / Claude Code / Cursor（自动写入配置并留 0600 备份）：
dotcrew connect agy --write      # 或 codex / claude / cursor
# 3. 可选：多实例按 Profile 锁定、开启后台 Web 常驻（127.0.0.1:3858），或走免费 GPT-6.2 Sol Instant 快道派单：
dotcrew instances && dotcrew pin <profile_or_pid> --alias work
dotcrew autostart on && dotcrew submit --sol --attach ./diagram.png --prompt "用三句话总结当前仓库架构"
```

## 先挑一件小事交给 Dot

想找一份素材，却忘记藏在哪一层？试试 [Spider 小蜘蛛](https://harzva.github.io/dot-autoloop/scenes.html#spider)。指定一个项目，让 Dot 只看两层文件夹，画出目录树，把没查过的分支留给下一轮。

[![场景库首页，Spider 文件夹示例和四类使用场景](docs/screens/scenes.png)](https://harzva.github.io/dot-autoloop/scenes.html)

**选场景 → 看示例 → 复制指令发给 Dot。** 每个场景都可以先试一轮、接着上次做，或指定时间复查。网页只生成指令，实际访问和排程由 Dot 确认。

| 用途 | 场景一 | 场景二 | 场景三 |
| --- | --- | --- | --- |
| 资料整理 | [Spider 文件夹地图](https://harzva.github.io/dot-autoloop/scenes.html#spider) | [旅行相册归档](https://harzva.github.io/dot-autoloop/scenes.html#photos) | [音频素材查重](https://harzva.github.io/dot-autoloop/scenes.html#audio) |
| 学习研究 | [逐篇读论文](https://harzva.github.io/dot-autoloop/scenes.html#papers) | [错题变练习](https://harzva.github.io/dot-autoloop/scenes.html#notes) | [图表逐项核对](https://harzva.github.io/dot-autoloop/scenes.html#figures) |
| 内容创作 | [公众号选题会](https://harzva.github.io/dot-autoloop/scenes.html#wechat) | [播客切片清单](https://harzva.github.io/dot-autoloop/scenes.html#clips) | [发布回执核对](https://harzva.github.io/dot-autoloop/scenes.html#receipts) |
| 团队协作 | [从记录写周报](https://harzva.github.io/dot-autoloop/scenes.html#weekly) | [验收清单复查](https://harzva.github.io/dot-autoloop/scenes.html#review) | [换账号接着做](https://harzva.github.io/dot-autoloop/scenes.html#handoff) |

- **自己做一个场景。** 点[自建场景](https://harzva.github.io/dot-autoloop/scenes.html#create)，填四项就能下载并分享模板。也可以把现有场景改成自己的。[看贡献指南](scenes/README.md)
- **想看自己的目录树。** 小蜘蛛已独立开源在 [Harzva/spidermap](https://github.com/Harzva/spidermap)（多目录分批建图 + 轨迹验真，不含私人目录数据）；本仓库 [plugins/spider](plugins/spider/README.md) 仍保留单文件轻量版供离线快照试用，直接复制指令不需要装 Python。
- **想在 macOS 上用菜单栏总控台、AutoLoop 节奏复盘并让外部 Agent 反向调用 Dot（仅限 macOS 14+）。** 使用内置原生应用 [DotCrew.app](plugins/dotcrew-app/README.md)（菜单栏 Observatory + AutoLoop Cadence Audit + 反向 Swift AX MCP + SEP-1865 活面板），详情见上方「DotCrew.app」章节与 [GitHub Releases](https://github.com/Harzva/dot-autoloop/releases)。

## 真实项目实录

[![Harzva 的六项目图谱，点开查看每个项目的原始截图和检查点](docs/screens/atlas.png)](https://harzva.github.io/dot-autoloop/story.html)

### 从第 93 篇到第 110 篇，Dot 中间做了什么？

12 月 17 日 04:53，Harzva 的 Dot 在对话里报回第 93 篇中文解读。次日 16:50，活动页显示已经写到第 110 篇。打开本机清单，110 篇未发布稿件各有一份 Markdown 和一份 HTML。

这个项目留下了 **100 个检查点，首尾相隔 199 小时 59 分**。两次记录的典型间隔是 2 小时，中间包含等待。点开[时间线](https://harzva.github.io/dot-autoloop/story.html#timeline)，能查到每一天的记录时间。

同一轮汇报还列出了另外五个项目。WeMediaBot 分成发布核对和版本验收两条线，所以合计 **6 个项目、7 条 AutoLoop**。小蜘蛛在约 36 小时内新增 1,587 张目录卡。BotStudio 通过 16 项验收，第 17 项卡在登录。

<details>
<summary>看聊天和活动原图，核对两天的变化</summary>

![12 月 17 日的消息，从第 93 篇到第 95 篇及六项目汇报](docs/screens/dot-report.png)

![12 月 18 日活动列表中的七条任务](docs/screens/dot-day18.png)

![AAAI 任务更新至第 110 篇](docs/screens/dot-paper.png)

</details>

### 模型与 Token

PaperFigure 的聊天记录提到 GPT-6.3 Astra 与 GPT-6.2-Astra。音频库另有 67 条 CodeBuddy 合成草稿回执，回答模型标识为 `hy4-flash-free`。其他项目的底层模型未确认。[查看模型依据与两组对照](https://harzva.github.io/dot-autoloop/story.html#tokens)

下面两组 `PaperFigure · AutoLoop` 实机对话展示了**任务执行模型核验与分工**（这里指定的是任务执行器，不是切换 Dot 主对话本身的模型）：

1. **派单失败时不偷偷换模型、保住原断点**：询问能否改用 `GPT-6.3-Astra` 后，Dot 先说明无法查询主对话模型版本；收到「原生 `GPT-6.3-Astra` 派单被账号拒绝」与「本机 Codex 账号额度耗尽」的真实回执后，主动撤回此前过早的确认、拒绝私自换模型，将 `F003030` 批次安全停在 `2/3` 断点未重复执行，并给出两个选项由用户确认后继续。

![PaperFigure AutoLoop 实机对话：核验 GPT-6.3-Astra 派单回执、不偷偷换模型，安全停在 F003030 的 2/3 断点并提供续跑选项](docs/screens/dot-model-check.jpg)

2. **在本机 Codex 提示「用量已用尽」的情况下，Dot 自身调通 `GPT-6.2-Astra` 顶上执行与复核**：本机 Codex 账号额度耗尽后，Dot 端并未停摆，实测调通 `GPT-6.2-Astra` 完成 PaperFigure 验收文件的独立复核（`10/10` 连线匹配、工程验收通过、文件哈希一致），随后由 `Astra 6.2` 接着处理下一个未验收样本，Dot 负责盯住 AutoLoop 断点、资源门禁和真实验收。（实际可用型号、调用路径与额度上限以账号及当前版本实时回执为准，截图本身不构成官方无限量承诺。）

![本机 Codex 桌面端侧栏提示「用量已用尽」，但 Dot 端依然可以继续调度与执行](docs/screens/codex-quota-exhausted.png)

![PaperFigure AutoLoop 实机对话：GPT-6.2-Astra 实际调用成功并完成独立复核，后续样本交由 Astra 6.2 执行、Dot 负责 AutoLoop 调度与验收](docs/screens/dot-astra-62.png)

把[六项目汇报](evidence/chat.txt)改写成[交接摘要](evidence/short.txt)，首条输入从 406 缩到 185 Token，少读 **54.4%**。论文项目的 100 个检查点全文为 10,902 Token，[交接摘要](evidence/brief.txt)为 182 Token，少读 **98.3%**。摘要省略了细节，后续补读需另计。缺少完整账单，无法推算实际累计节省量。[数据和复算方法](evidence/README.md)

### Harzva 如何交给 Otis？

旧账号先停写，新账号重新授权并试读，核对最新进度后再逐条恢复。这里提供[七条任务的交接清单和回退办法](docs/handoff.md)，也能[直接复制一份交接摘要](https://harzva.github.io/dot-autoloop/story.html#handoff)。

**12 月 24 日实测回执（7 条任务中已实跑接力 2 条，其余 5 条待逐条试接）：**

1. **旧账号（Harzva · `Dot`）保持停写**：12 月 24 日 10:07 的活动页显示，原 7 条 AutoLoop（含 `PaperFigure` 12 月 18 日 17:10、`Spider` 12 月 18 日 17:42 累计 45,343 张目录卡）仍停留在 12 月 18 日断点，没有继续写入。

![12 月 24 日 10:07 Harzva 端 Dot 活动页：原 7 条 AutoLoop 仍停留在 12 月 18 日断点](docs/screens/harzva-day24.jpg)

2. **新账号（`otis`）完成接力并双任务并行**：Otis 沿用 `45,343 张目录卡` 等原断点，先后接手 `PaperFigure · AutoLoop` 与 `Spider · Astra 6.2 AutoLoop`；两条任务同时调用 `GPT-6.2-Astra`、各自独占写入避免抢占磁盘，由 Otis 统一调度并独立复核验收（`PaperFigure` 的 `F003030` 通过且 `F003527` 官方原图配准 `0.99387`；`Spider` 守护批次通过复核），均已出现在 `otis` 的「已完成」列表。

![Otis 端双 GPT-6.2-Astra 并行调度实机对话：PaperFigure F003527 配准 0.99387 与 Spider 45,343 卡断点续跑各自独占写入](docs/screens/dot-parallel-astra.jpg)

![Otis 账号活动页：已完成列表显示 Spider · Astra 6.2 AutoLoop 与 PaperFigure · AutoLoop 均通过独立复核](docs/screens/otis-activity.png)

3. **默认开启事件触发汇报（停用固定分钟定时轮询）**：12 月 24 日 11:36 实测，已让 Dot 停掉每 15 分钟检查日志的定时轮询，改用任务回传事件触发汇报——只要有阶段推进、完成、验收失败或关键阻塞就立即汇报，不等固定时间。**当前唯一边界**：其他账号独立运行的本机任务目前尚未原生接入 Dot 事件通知（macOS 14+ 用户可通过内置原生应用 [DotCrew.app](plugins/dotcrew-app/README.md) 反向桥接回 Dot）。本仓库的指令页、`scenes.html`、`SKILL.md` 与 `docs/prompts.md` 已全部将**事件触发汇报**设为默认开启。

![Dot 实测：停掉 15 分钟定时轮询，改用任务回传事件触发汇报并说明跨账号边界](docs/screens/dot-event-driven.jpg)

## 第一次用

[直接复制指令](docs/prompts.md) · [本机访问与定时任务](docs/native.md) · [可选的本地工具](docs/tools.md)

![Dot 个人页的活动、文件和自定义入口，取自真实界面](docs/screens/activity.png)


1. **连接电脑。** 在目标电脑打开 ChatGPT 桌面端，点 Dot 头像，找到「电脑 → 你的电脑 → 允许访问」，核对后确认。让电脑在线、桌面端保持打开。[官方设置说明](https://help.openai.com/en/articles/20001530-getting-started-with-your-dot)
2. **试读一个文件。** 打开[指令页](https://harzva.github.io/dot-autoloop/)，或解压 ZIP 后双击 `index.html`。选「试读」，填入项目路径，复制指令发给 Dot。也可以直接把下面的目录换成自己的。
3. **继续做事。** 切到「推进」，写清任务和通过标准。反馈节奏**默认选中「事件触发（默认）」**（停用固定分钟轮询，有阶段推进、完成、失败或阻塞立即汇报）。需要跨时段复查才切到「定时」，在 Dot 的活动页确认安排。

> 请在我已连接的电脑上打开「~/Projects/dot-autoloop」，只读 README.md 前三行，告诉我标题后停止。若读不到，请说明原因。

**想确认它真的读到了本机？** 在项目目录里运行 `python3 -B probe.py`。它会临时生成一行不会出现在问题里的随机文字，收到 Dot 的回答后在本地比对。普通使用不需要 Python。

## 一段可以直接用的工作习惯

```text
在授权范围内，每做完一步就核对结果并继续下一步，不要停在计划或进度汇报。
遇到阻塞先做独立的部分，恢复时先查原任务和文件，别重复启动。
默认开启事件触发汇报（停掉固定分钟定时轮询）：有阶段推进、完成、验收失败或关键阻塞时立即汇报，不等固定时间。
用简短清单列出已验证的结果、正在做的事和下一步。有成果时附真实文件或预览。
全部通过、我叫停、预算用尽或确实无法继续时，交付结果和剩余问题。
```

这段文字可以直接发给 Dot。反馈间隔是偏好，实际消息和通知由产品决定。长期工作需要确认原生任务或定时安排已经建立。

## 看得见的进度

下面是 Dot 原生任务的实机截图节选。点开「活动」里的任务，可以核对定时安排和进度。创建成功只说明已经安排，仍要查看每轮结果。

![Dot 原生任务的进度和定时任务记录](docs/screens/timeline.png)

这组历史记录里，09:23 和 11:23 的任务都有各自的结果。对照下方的创建记录，就能区分「已安排」和「这轮做完了」。

![Dot 中的分轮执行结果和创建记录](docs/screens/runs.png)

下图是本仓库的离线指令生成器。它只生成可复制的文字，发送给 Dot 之后才开始工作。

![离线指令生成器的推进模式](docs/screens/composer.png)

| 操作 | 用途 |
| --- | --- |
| 试读 | 核对工作电脑和目录 |
| 推进 | 每步完成后继续，按选定节奏汇报 |
| 恢复 | 先核对原任务，跳过已完成项 |
| 定时 | 指定时区、频率、截止条件，核对下次运行时间 |
| 暂停 | 停止派发新步骤，确认是否还有在途操作 |

项目内可复用的[技能文件](.agents/skills/dot-autoloop/SKILL.md)和[进度快照](docs/tools.md)供需要更复杂流程的人使用。仓库不含账号配置，也不会自行接管电脑或创建定时任务。

解压后保留目录结构，打开 `story.html` 即可离线查看图谱。打开 `scenes.html` 可以试用场景库，网页均可离线使用。
