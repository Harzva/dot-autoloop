# 实录数据如何核对

[查看图谱](https://harzva.github.io/dot-autoloop/story.html) · [数据快照](report.json) · [统计脚本](audit.py) · [账号交接](../docs/handoff.md)

这份实录对应 2026 年 12 月的历史任务，时区为北京时间（UTC+8）。公开的材料有用户提供的 Dot 界面截图节选、一次汇报的文字转写，以及本机记录的时间、数量和文件摘要。截图上的消息时间是 05:36，正文写的是“截至 05:37”，项目数按正文引用。

## 从哪看出 6 个项目、7 条 AutoLoop？

[12 月 17 日汇报](../docs/screens/dot-summary.png)点名六个项目，WeMediaBot 占两条。对照[18 日的活动列表](../docs/screens/dot-day18.png)，能看到内容发布和正式版验收两个任务。这里统计的是任务清单，无法证明七条任务在某一秒同时占用算力。

| 项目 | 能核对的结果 | 核对范围 |
| --- | --- | --- |
| AAAI 2027 | 10 日 08:50 至 18 日 16:49 有 100 个时间点，跨度 11,999 分钟。17 日 04:53 [第 93 篇](../docs/screens/dot-report.png)，18 日 16:50 [第 110 篇](../docs/screens/dot-paper.png) | 本机清单登记 110 篇未发布的中文解读。每篇 Markdown、HTML 都存在且非空，每种格式各有 110 个不同文件摘要。清单声明的 PDF 摘要也有 110 个，未逐篇重验原 PDF、译文或录用信息。文件检查点和活动页的时间相差 1 分钟 |
| 小蜘蛛 | 17 日 05:17:30 至 18 日 17:45:12 取 48 条记录。目录卡增加 1,587 张，已查首层的目录增加 990 个 | `spider` 每行依次为时间、目录卡总数和已检查目录数。折线按时间排列，滑块逐条选择。仅统计这段观察窗口 |
| BotStudio | 15 日的验收索引逐项比对了 17 个证据文件的 SHA-256，16 项通过，1 项阻塞 | 第 17 项登录受阻及未生成视频见 17、18 日截图。未据此认定原生会话记忆有效 |
| 音频知识库 | 12 至 15 日分别为 31、31、3、2 条符合条件的草稿回执。17 日另有 32 条素材哈希匹配，正式入库 0 条 | 只计不同任务、成功退出、已验证提供方、回答模型 `hy4-flash-free`、用量模型 `hy4flash-free` 且报告费用为零的 CodeBuddy 合成草稿。排除未确认记录。[两轮续跑截图](../docs/screens/runs.png)未显示日期，未纳入每日计数 |
| PaperFigure | 17 日 TIMO 图 3(b) 通过 11 项检查，18 日 PiFi 图 2 的 7 条连线方向均正确 | 两个图例分别看两天的截图。GPT-6.3 Astra 来自 17 日聊天自述，persistent 为推理模式，未取得逐次账单 |
| WeMediaBot | 接口检查、缺失的回执、隔离环境修复和正式版验收进度 | 依据两天的截图。109 个测试文件的指纹未变不能当作 109 项测试通过。正式版未更新 |

`report.json` 中的 SHA-256 可用于复核同版本文件。仅凭哈希无法还原草稿或独立证明工作质量。原草稿、完整运行日志、绝对路径、账号配置及登录凭据均不随仓库分发。

## 两个输入长度对照

| 交接材料 | 原文 | 摘要 | 首轮少读 |
| --- | ---: | ---: | ---: |
| [05:37 汇报转写](chat.txt) → [精简版](short.txt) | 406 | 185 | 221（54.4%） |
| 100 个检查点的本机原始文件 → [交接摘要](brief.txt) | 10,902 | 182 | 10,720（98.3%） |

这是把两种文本分别当作首次输入的对照。转写保留汇报正文和项目符号，换行按段落整理。摘要专为交接编写，省略了过程细节。每次对 UTF-8 文本去掉首尾空白，用 `o200k_base` 的 `encode_ordinary` 计数。对照只含文字，未计图片、系统指令、输出、缓存或后续补读。两组结果不可相加，也无法据此计算账号累计节省的 Token 或金额。

## 怎么复算

直接打开 `story.html` 无需 Python。想复算第一组，可在 Python 3.12 的独立环境里执行以下命令。首次加载分词表可能需要网络。

```sh
python3 -m pip install tiktoken==0.14.0
python3 -B evidence/audit.py --tokens
```

第二组需要持有同版 `dot_aaai_checkpoint.md` 和配套项目文件。原始数据持有者可在本机指定相应项目根，只读重算需要的部分。不提供目录时不会扫描本机。

```sh
python3 -B evidence/audit.py --aaai "$AAAI_ROOT" --tokens
python3 -B evidence/audit.py --spider "$SPIDER_ROOT"
python3 -B evidence/audit.py --drills "$DRILLS_ROOT"
python3 -B evidence/audit.py --audio "$AUDIO_AUDIT_ROOT"
```

脚本针对本次归档的日期与文件格式。`report.json` 是拷贝出的审定结果，网页读取其精简版 [view.js](view.js)，可在仓库根执行 `python3 -B evidence/snapshot.py` 同步。执行 `python3 -B -m unittest discover -s tests` 可离线检查公开快照、数字、文本哈希和页面数据的一致性。
