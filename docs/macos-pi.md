# Longterm · macOS 原生客户端与 Pi

2026 年 12 月 13 日 · 本机开发版

客户端使用 SwiftUI 和 AppKit，由本地 Pi 处理模型调用和会话。第一版使用已安装的 Pi，无需租服务器、开放本地 HTTP 端口或运行云端沙箱。使用远程模型时，所选上下文仍会发送给对应的模型服务商。

## Codex 桌面端里值得借鉴的部分

[OpenAI 的架构说明](https://openai.com/index/unlocking-the-codex-harness/)介绍了桌面客户端如何启动随应用分发的 Codex App Server，利用标准输入输出上的双向 JSON-RPC 提交请求、接收增量事件，以及在执行中向用户征求确认。公开的 [App Server 协议](https://developers.openai.com/codex/app-server/)提供会话、交互轮次和消息或工具条目的生命周期。

本机桌面应用版本为 26.1209.22210，应用包标识为 `com.openai.codex`，内部包名为 `openai-codex-electron`，包含 Chromium 资源和独立的 Codex CLI 0.177.1。通过随附 CLI 离线生成的协议描述，能核对下表的 Codex 方法和事件。这些信息只用于判断分层，不能确定每个界面控件的具体实现。

| 用户看到的动作 | Codex App Server | Pi 0.84.1 RPC |
| --- | --- | --- |
| 新建或恢复对话 | `thread/start`、`thread/resume` | `new_session`、`switch_session`，用 `get_messages` 恢复时间线 |
| 发送一次请求 | `turn/start` | `prompt`，收到成功响应只表示已受理 |
| 流式显示 | `item/agentMessage/delta`、`item/completed` | `message_update` 中的 `text_delta`、`message_end` |
| 停止生成 | `turn/interrupt` | `abort`，等待最终状态 |
| 本次交互结束 | `turn/completed` | 在没有排队追问的串行模式下等 `agent_settled`。单个 `turn_end` 后仍可能继续调用模型 |

这是按用户动作做的映射。两套协议的报文不兼容。Codex 的审批请求也需要独立设计，不能从 Pi 的工具开始事件推断已获得授权。详见 [Pi RPC 文档](https://github.com/earendil-works/pi/blob/v0.84.1/packages/coding-agent/docs/rpc.md)。

## 第一版怎么搭

1. **原生界面。** 用 [NavigationSplitView](https://developer.apple.com/documentation/swiftui/navigationsplitview) 展示「今日」、计划创建入口和已确认的计划。主区排版对话和当前进度，右栏展示可编辑的起点、草案和可跳转的课程目录。底部放输入框和模型菜单。设置在主窗口内打开。
2. **本地通信。** Swift 用 [Process](https://developer.apple.com/documentation/foundation/process) 和两个 Pipe 启动 `pi --mode rpc`。引入一个小的 Swift 接口，集中处理请求编号、逐行解码、错误和取消。界面只消费整理后的事件。对话记录由 Pi 保存，应用负责计划、阶段、会话引用、草稿和用户确认过的记忆。
3. **会话隔离。** 第一版允许一个正在运行的请求。切换侧栏只切视图，输出始终归到发起请求的会话。待 Pi 空闲后再恢复另一条会话。如果将来要并行，再为同时运行的会话分配独立进程。Pi 常规事件未必携带请求 ID，不能以当前选中的侧栏项目决定写入位置。
4. **多 Provider。** 通过 `get_available_models` 读取已配置模型，按 Provider 分组，用 `set_model` 切换。稳定标识用 Provider 与模型 ID 的组合。自定义地址参考 [Pi 模型配置](https://github.com/earendil-works/pi/blob/v0.84.1/packages/coding-agent/docs/models.md)。跨服务商切换时说明哪些历史会随下一问发出，提供仅携带计划和记忆的选择。对话正文和应用日志不保存密钥。
5. **Codex 模型目录。** 登录后由 [Pi 扩展](../Sources/Longterm/Resources/codex-models.ts)使用本应用的授权读取 [Codex 目录](https://github.com/openai/codex/blob/main/codex-rs/codex-api/src/endpoint/models.rs)。兼容版本参数为 `0.177.1`。仅显示 `visibility=list` 的条目，按 `priority` 排序并按模型 ID 去重。每次 `switch_session` 都会重建 Pi 的模型注册表，扩展在 `session_start` 重新注册目录，保留 Pi 原有的鉴权和请求实现。应用只在内存中缓存目录，手动刷新或切换账号会清空缓存。
6. **工具边界。** 应用关闭内置工具和扩展自动发现。新计划先只开放 [`update_brief`](../Sources/Longterm/Resources/plan.ts)，水平依据必须来自用户对能力追问的回复。目标、能力、依据、时间条件和推进方式齐全且没有待回答的问题时，Pi 在同一轮切换到 `propose_course` 或 `propose_plan`。右栏先预览标题，再展示可编辑的完整草案。用户确认后才创建计划。已完成摸底的旧会话和中断的草案可从右栏顶部发起生成，打开会话本身不会触发推理。

## 为什么先选 Pi RPC

Pi CLI 已提供模型切换、会话文件和恢复接口。直接调用能先验证桌面体验。等到需要完全自定义工具权限、消息持久化或多个会话的路由时，再评估用 [pi-agent-core 和 pi-ai](https://github.com/earendil-works/pi) 编写自己的本地进程。保留同一套 Swift 接口即可避免把 Pi 的报文格式写进所有视图。

每个计划的本地目录保存 Pi 会话和用户编辑的 MEMORY.md。发送时，应用将当前计划、已选章节和待确认的右栏内容作为本轮上下文交给 Pi，用户消息只保存正文。切换章节只更新位置，不会自动发送请求或标记为已掌握。

「今日」左侧的进度树显示每个已确认计划所在的章节或实践阶段。右键点计划可以安排今天的时间和优先级，同一计划也可以安排多次。留空的标题会跟随当前进度，标记今日完成时会保留当时的章节名。时间、优先级、手动顺序和完成状态按本机日期存入 `library.json`，不会改动长期计划的顺序或进度。

## 本地数据和构建

计划、记忆和对话存放在 `~/Library/Application Support/Longterm/`。手动输入的 API 密钥存入 macOS 钥匙串。[Codex 登录](https://developers.openai.com/codex/auth/)由应用专用的 Pi 配置接收浏览器回调。目录下的 `pi/auth.json` 含有登录凭据，请勿共享。发送消息时，所选服务商会收到问题、计划、记忆和需要带上的对话历史。

构建需要 macOS 26+、Swift 6.2+、Node.js 和 [Pi](https://github.com/earendil-works/pi)。在仓库根目录运行 `Scripts/package.sh`，然后打开 `dist/Longterm.app`。

打包脚本使用本机 SDK 构建并临时签名，将 Pi 和 Node.js 所在路径写入应用配置。移动运行时后需要重新打包。用 `Scripts/test.sh` 运行离线测试。服务商图标来自 [Lobe Icons](https://github.com/lobehub/lobe-icons)，应用内随附 [MIT 许可](../Sources/Longterm/Resources/Icons/LobeIcons-LICENSE.txt)。

## 本机验证与边界

在 Apple 芯片 Mac 上，用 Swift 和真实 Pi 0.84.1 运行了[离线通信实验](examples/PiRPCProbe.swift)。实验创建临时目录，使用 Pi 自带的两个模拟 Provider，不读取用户的 Pi 会话或 API 密钥。可从仓库根目录复跑。

```sh
swift docs/examples/PiRPCProbe.swift "$(command -v pi)" "$(command -v node)"
```

已验证模型枚举、切换 Provider 后保留前文、独立会话、文本增量与最终回复一致、进程退出后恢复原会话，以及在首段输出后中断。两个模拟 Provider 故意使用相同的模型 ID。另一个独立的 SwiftUI 样例已编译通过，覆盖侧栏、文本输入和模型选择器。当前命令行工具缺少 SwiftUI 的 State 宏插件，样例使用 StateObject。

界面已接入 Pi RPC。[应用测试](../Tests/LongtermTests/ChatTests.swift)覆盖模拟模型、草案确认、会话恢复、计划隔离和语言资源。Codex 目录用已登录账号在打包版中验证过加载、搜索和手动刷新。离线测试使用临时凭据和模拟响应，核对可见性、去重、切换会话后的模型注册、请求体中的模型 ID 和授权失效提示。没有使用真实账号发送推理请求。

当前版本没有通用工具执行、并行生成或跨设备同步。发布前需处理 Pi 运行时打包、分发签名及沙盒权限。Mac 的 Process 启动方式仅用于桌面端。
