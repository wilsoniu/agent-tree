<div align="center">
  <img src="Artwork/preview.png" width="92" alt="Agent Tree 图标">
  <h1>Agent Tree</h1>
  <p><strong>一眼看清 Codex 里谁派了谁，双击直达需要你处理的对话。</strong></p>
  <p><a href="https://github.com/wilsoniu/agent-tree/releases/latest">下载 Apple 芯片版</a> · <a href="https://github.com/wilsoniu/agent-tree/releases">Windows x64 测试版</a> · <a href="README.md">English</a> · <a href="CONTRIBUTING.md">参与开发</a></p>
</div>

![Codex 主任务和各层子任务的关系图](docs/images/tree.png)

让 Codex 开发一个功能，界面 Agent 又派了测试 Agent，后端已经完成，第三层有个检查失败了。该去哪条对话看原因？

Agent Tree 把本地 Codex 会话还原成实时更新的树。沿着连线找到那张卡片，单击查看最近活动，双击打开对应的 Codex 对话。

## 任务再多，也能找到刚才那一行

- 悬停追溯上级，点箭头收起已经看完的分支。颜色和符号区分运行、完成、失败、中断和长时间没有进展的任务。
- 活跃会话保留原来的相对顺序，新会话排在末尾。鼠标停在侧栏时，状态继续更新，行位置保持不动。
- 按 **⌘2** 换到带缩进的表格。点列名只在同级内排序，按 **⌘1** 回到画板。

![按真实父子关系缩进的指标表](docs/images/list.png)

表格可以比较各分支的运行时长、Token、输出速度和上下文占用。线程可能继承共同历史，直接相加会重复计数。速度取最近 60 秒的平均值，包含等待时间。上下文用最后一次调用的记录估算，缺失数据用横线表示。这些数据适合排查问题，不能直接当作账单。

## Windows 测试版

在 [Releases](https://github.com/wilsoniu/agent-tree/releases) 下载 Windows x64 Beta，完整解压后运行 AgentTree.exe，请保留同目录的 _internal 文件夹。此版未签名。支持本机会话、任务树与指标表。双击跳转需要系统关联 codex://。界面与 Mac 版不同，暂不包含并发配置向导。[Windows 使用说明](windows/README.md)

两个平台首次启动都会跟随系统语言，中文环境显示简体中文，其他语言默认英文，也可手动切换。

**由 [Wilson](https://github.com/wilsoniu) 开发。** 如果帮你找回了那条对话，欢迎给项目[点个 Star](https://github.com/wilsoniu/agent-tree)，或在分享时[注明出处](CREDITS.md)。

## 在 Mac 上第一次使用

1. 使用 **macOS 26 或更新系统及 M1 或更新的 Apple 芯片**。从 [Releases](https://github.com/wilsoniu/agent-tree/releases/latest) 下载 ZIP，解压后将应用拖入「应用程序」。测试包使用本地临时签名，尚未经过 Apple 公证。若系统拦截，可按下方步骤从源码构建。
2. 在引导或工具栏菜单中可以切换语言。可以跳过配置，在本机 Codex 新会话中试试下面的提示词。

   > 请派三个子 Agent 分别只读检查项目结构、构建步骤和测试覆盖情况。请汇总发现并附上文件路径。

3. 按 **⌘K** 找到会话，**⌘F** 查找 Agent。双指捏合缩放，拖动画布平移，**⌘0** 适应窗口，**⌘9** 恢复原大。

<div align="center"><img src="docs/images/welcome.png" width="530" alt="可自定义并发上限的首次引导"></div>

引导会读取全局配置，并检查是否已有主动分工指令。可按工作类型选建议值，也可以填写自己的上限。点「填入 Codex」会打开一份未发送的草稿，核对后自行决定是否发送。并发越多，用量可能越高。建议值和实际可用名额可能不同。[Codex 官方配置说明](https://learn.chatgpt.com/docs/agent-configuration/subagents)

## 隐私和兼容性

应用只读启动时的 `CODEX_HOME` 或默认的 `~/.codex` 中的 SQLite 记录、配置和近期日志，按派生关系和父线程元数据重建层级。无需额外账号或服务器，不上传会话数据。打开对话和预填草稿时会交给本机 Codex 处理。

没有写入本机的会话无法显示，Codex 存储格式变化也可能影响兼容性。文档截图全部使用模拟数据，自己分享截图时记得检查标题、路径和任务内容。

## 从源码构建

安装带 macOS 26 或新版 SDK 的 Xcode，然后运行以下命令。

```sh
git clone https://github.com/wilsoniu/agent-tree.git
cd agent-tree
./build.sh
open "build/Agent Tree.app"
```

[Wilson](https://github.com/wilsoniu) 个人独立项目，与 OpenAI 无隶属关系。采用 [MIT 许可证](LICENSE)。[私密报告安全问题](SECURITY.md)
