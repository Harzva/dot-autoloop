# Harzva → Otis，如何交接 7 条 AutoLoop

[查看交接图谱](https://harzva.github.io/dot-autoloop/story.html#handoff) · [打开指令生成器](https://harzva.github.io/dot-autoloop/) · [查看一份交接摘要](../evidence/brief.txt)

**先让 Harzva 停止写入，再让 Otis 只读核对。确认无冲突后，逐条恢复。** 2026 年 12 月 24 日已实测完成 **2 条任务（PaperFigure、Spider）** 从 Harzva 到 Otis 的断点接力与独立复核；其余 5 条任务仍按历史记录演示，待逐条试接。

[切换账号](https://help.openai.com/en/articles/20001068-using-multiple-chatgpt-accounts-on-web-and-mobile)不会合并聊天、文件或记忆。交接时保留项目产物、已验证的进度和下一步。新账号需要独立授权。在上述官方说明中，尚未找到把 Dot 身份、内部记忆和运行状态整体搬到另一个账号的操作。

## 1　Harzva 端先核对七条任务

在「活动」里打开原任务，记录任务名、执行电脑、最近一次结果、写入范围、时区和下次运行时间。逐条核对「定时任务」、Work、Codex 和本机进程。**仅暂停 Dot 后，独立任务仍可能运行。** [官方暂停说明](https://help.openai.com/en/articles/20001530-getting-started-with-your-dot)

```text
请停止向这七条任务派发新步骤，暂停关联排程，保留原任务和成果。
逐条列出最后已核验结果、证据文件、仍在运行的操作、待确认问题和下一步。
标明哪些已确认停写，哪些状态不明。不能核实的不要重派或强制终止。
```

以下是 [12 月 17 日的六项目记录](../evidence/chat.txt)及 [18 日活动记录](screens/dot-day18.png)。WeMediaBot 的两条任务分别核对内容发布和版本验收。交接时以最新记录为准。

| 任务 | Otis 先核对什么 | 继续前的约束 |
| --- | --- | --- |
| 1 · PaperFigure | TIMO 图 3(b) 的 SVG 和 11 项检查，F000605 左图的 4 条连线 | **12 月 24 日已实测接力**：Otis 端 F003030 通过，GPT-6.2-Astra 推进 F003527 原图配准（0.99387） |
| 2 · AAAI 2027 | 12 月 17 日到第 93 篇，18 日清单已到第 110 篇 | 以最新清单和稿件为准，禁止重复写稿或发布（待试接） |
| 3 · 小蜘蛛 | 目录卡从 43,756 增至 45,343，已查首层的目录从 19,247 增至 20,237 | **12 月 24 日已实测接力**：Otis 从 45,343 卡断点派 GPT-6.2-Astra 续跑守护批次并独立复核，与 PaperFigure 各自独占写入 |
| 4 · Wemedia Auto Loop | 两条 WatchPaw 记录的公开回执 | 缺少回执时先查原结果，避免重复发布 |
| 5 · WemediaBot 全量验收后更新正式版 | 隔离环境修复、回滚测试和全量验收结果 | 未通过前不更新正式版 |
| 6 · 音频知识库 | 32 份素材的哈希和授权状态 | 哈希匹配后仍需核实授权才能入库 |
| 7 · BotStudio | 第 17 轮登录阻塞、视频产物和会话记忆测试 | 等本人完成认证，核对原请求后再试 |

### 12 月 24 日实测接力对照（已接力 PaperFigure 与 Spider）

- **旧端停写**：12 月 24 日 10:07 Harzva 端活动页显示原 7 条 AutoLoop 均停留在 12 月 18 日断点。
- **新端并行与复核**：Otis 端同时运行两条 `GPT-6.2-Astra` AutoLoop（PaperFigure 与 Spider 各自独占写入），两条任务均已出现在 Otis 活动页「已完成」列表。

![12 月 24 日 10:07 Harzva 端 Dot 活动页仍停在 12 月 18 日断点](screens/harzva-day24.jpg)

![Otis 端双 GPT-6.2-Astra 并行调度 PaperFigure 与 Spider](screens/dot-parallel-astra.jpg)

![Otis 活动页已完成列表中的 Spider 与 PaperFigure](screens/otis-activity.png)

## 2　Otis 端只读试接

登录目标账号，在目标电脑的 ChatGPT 桌面端确认工作区和 Dot 的电脑访问权限。先按[本机试读方法](native.md)验证一份非敏感文件，再把下面的目录占位符替换为实际路径。

```text
请在已连接的电脑上只读「[AAAI 项目目录]」，先不要写入、发布或创建排程。
读 dot_aaai_checkpoint.md 末条和 dot_fulltext_manifest.json，核对 drafts 内对应的 Markdown 与 HTML。
项目历史记录截至 12 月 18 日 16:49（北京时间），清单 110 篇，末篇 SLA。
请报告最新编号、标题、证据、差异和下一篇候选。缺件、冲突或原任务仍在运行时停止。
```

需要共享上下文时，可新建[仅限受邀者的项目](https://help.openai.com/en/articles/10169521-projects-in-chatgpt)，只放脱敏摘要和必要文件。[导出的聊天记录](https://help.openai.com/en/articles/9106926-transfer-exported-conversations-between-chatgpt-accounts)可供新对话参考，不能恢复原侧栏、记忆或任务状态。不要把私人聊天归档、凭据、完整路径或分享链接放进公开仓库。

## 3　逐条启用，保留回执和回退点

先选择一条低风险任务。确认 Harzva 已停写、原进程无未决操作、Otis 核对结果一致，再授权 Otis 做一步可逆操作并检查产物。通过后才恢复该条排程。两条任务写同一目录时，始终只允许一个执行者写入。

符合条件的[定时任务可以分享](https://help.openai.com/en/articles/7925741-sharing-conversations-and-scheduled-tasks-in-chatgpt)。接收方启用的是新副本，原执行结果和授权不会随之转移。仅在电脑上运行的任务需要在新账号按原指令重建。核对时区、频率、截止条件和下一次时间，再检查首次运行结果。

```text
任务名 [ ]　旧端停写证据 [ ]　原进程状态 [ ]
目标端试读结果 [ ]　唯一写入者 [ ]　首轮产物与验收 [ ]
排程与下次运行时间 [ ]　回退用的最后有效版本 [ ]　未决事项 [ ]
```

**回退**时，先暂停 Otis 的对应排程并核对在途写入。保留两端的差异，找出最后通过验收的版本。确认无冲突后，只恢复 Harzva 的这一条任务。状态不明时两端都保持只读。
