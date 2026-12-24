# 可选的本地检查

在解压后的仓库目录运行以下命令。只需 Python 3.9 或更新版本的标准库。无需账号、服务或联网。

## 确认读取来自本机

```sh
python3 -B probe.py
```

脚本在当前项目创建临时测试文件，文件名和内容分别随机生成。按提示把路径占位符换成当前项目绝对路径，将问题发给 Dot，保持终端打开。不要把答案发给它。将返回的一行粘贴回终端，回车比较。

返回码 0 表示内容一致，1 表示未匹配，2 表示取消、出错或文件变化。正常结束时仅清理本次创建且未改变的文件。强制退出可能留下 `dot-probe-*.txt`。匹配只说明本轮能返回该文件内容，不能证明其他目录、写权限或后续可用性。

## 演练步骤衔接

```sh
python3 -B dotloop.py demo
python3 -B dotloop.py next examples/interrupted.json
```

第一条命令在本机检查 README 和技能文件，然后再次读取并核对摘要。每一步通过后才会进入下一步。第二条命令演示断线后如何选择候选任务。示例中 `build` 状态不明，不能再写同一目录，独立的 `docs` 可以继续。

## 在页面查看自己的快照

以 [plan.json](../examples/plan.json) 或 [interrupted.json](../examples/interrupted.json) 为模板，根据真实任务记录填写自己的 `plan.local.json`。仓库不会自动读取 Dot 的会话。执行下列命令，再打开 `index.html`，选择「看进度 → 导入 JSON 快照」。

```sh
python3 -B dotloop.py next plan.local.json --json > progress.local.json
```

![进度页面展示的中断示例](screens/progress.png)

- `host` 填 `chat`，`max_parallel_tasks` 为 1–8。通常一个写入者就够了。每个任务有唯一 `id`、`state` 和非空 `resources`。可选 `title`、`deps`、整数 `priority` 和 `provider`。声明执行端后要在 `provider_capacity` 中给出已知容量。
- 依赖的步骤要全部通过。共用或重叠目录应使用同一个资源名，访问模式为 `read` 或 `write`。这些名称只是计划约定，不能锁住实际文件。
- 等待中的任务填 `pending`。核验后填 `verified` 和非空的 `evidence` 摘要。预检只检查字段，实际证据由执行者核对。暂停、失败、受阻的步骤不会自动重试。
- 已提交、运行中或结果不确定的步骤保留原 `request_id`。例如 `uncertain` 会继续占用原资源。先核对原结果，不能靠改 ID 重试。
- `next` 只计算候选，不执行命令、不启动模型、不修改任务。快照省略证据、请求标识和命令，但保留标题、任务及执行端名称。命名时不要填入隐私。导入仅在本页显示，不能证明任务已完成。
- 已在本机安装兼容 AutoLoop 的用户可追加 `--canonical`，与 `autoloop chatgpt plan-ready` 比较。该选项将调度字段放入本机临时文件，遇到缺失或结果不一致就报错。

运行单元测试可用 `python3 -B -m unittest discover -s tests`。

## 可选原生菜单栏应用与反向 MCP 引擎：DotCrew.app（仅限 macOS 14+）

如需在 macOS 14+ 上运行原生菜单栏总控台、生成 **AutoLoop 节奏复盘（Cadence Audit · A / B / C 三联视图）**（如 `dotcrew cadence --report evidence/report.json --export-html /tmp/dotcrew-panel.html`），或从 Antigravity（支持 SEP-1865 MCP App 活面板 `ui://dotcrew/panel.html`）、Codex 与 Claude Code 反向通过 MCP 调用本机 `ChatGPT.app`（Dot / ChatGPT 模式），可使用仓库内置的原生 Swift 应用 [DotCrew.app](../plugins/dotcrew-app/README.md)（配套 Agent 规范见 [SKILL.md](../plugins/dotcrew-app/SKILL.md)）。仓库仅维护纯净 Swift 源码与构建脚本（零二进制入库），Universal 2 预编译包 `DotCrew-<tag>-macos.zip` 与 `SHA256SUMS.txt` 由 GitHub Actions 自动构建并发布至 [Releases](https://github.com/Harzva/dot-autoloop/releases)。
