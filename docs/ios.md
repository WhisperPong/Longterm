# Longterm · Mac、iPhone 和 iPad

在 Mac 上安装 Xcode 26 或更高版本和 Node.js 22.19 或更高版本。首次打开工程前，在仓库根目录运行以下命令。

```sh
Scripts/prepare-agent.sh
open Longterm.xcodeproj
```

选择 Longterm 和目标设备。要在 iPhone 或 iPad 上运行，请在 Signing & Capabilities 选择自己的 Team。macOS、iOS 和 iPadOS 的最低版本均为 26。各端使用独立的应用标识、钥匙串和本地工作区。

修改 `Agent/` 后重新运行 `Scripts/prepare-agent.sh`。Node.js 只用于构建，设备运行时使用系统 JavaScriptCore。[共享核心和上下文管理](architecture.md)说明了数据和执行边界。

## 设备同步

同步默认关闭。用同一 Apple 账户在 iCloud Drive 建一个私人文件夹，在每台设备的「设置 → 通用 → 设备同步」中选中它。选择本机文件夹只会读写本机文件。首次连接合并各端已有计划。修改后会自动同步，应用回到前台时也会检查更新，可点「立即同步」手动刷新。

文件夹中保存可读的计划、草案、进度、完整对话、计划记忆和每日安排。请勿使用公开或多人共享的目录。私人笔记、未发送输入、账号、密钥和模型授权留在本机。同步时间表示本机与文件夹完成交换，其他设备仍要等待 iCloud Drive 传输。

移除单个计划会同步删除。停止同步会保留本机和文件夹中的内容。移动端清空本机数据会先断开同步，重新连接时可从文件夹取回已同步的数据。

## 连接模型

- ChatGPT 使用[本机授权](https://developers.openai.com/siwc/token-sharing-open-source/sign-in)。Mac 打开默认浏览器，移动端使用系统浏览器视图。登录后根据授权范围读取[可用模型](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference)。
- 在「设置 → 模型服务商」可以分别配置 OpenAI、Anthropic、Google Gemini、DeepSeek 和 OpenRouter 的 API 密钥。
- OpenAI 兼容服务填写 HTTPS 基础地址和密钥。模型 ID 可选，适用于手动补充模型或服务没有提供列表接口的情况。服务需支持流式 Chat Completions 和工具调用。Mac 上的本机回环地址也可使用 HTTP。

保存密钥、登录或启动应用时自动读取模型列表。打开模型选择器时，距离上次请求超过 30 分钟会再次刷新。也可在选择器里刷新所有服务商，或在服务商设置中单独刷新。获取目录不会发送对话。请求失败时沿用本机最近一次成功的目录，首次离线时可使用内置列表或手填 ID。

## 本地验证

```sh
Scripts/test.sh
Scripts/package.sh
xcodebuild -project Longterm.xcodeproj -scheme Longterm -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

共享测试在 Mac 上运行，使用模拟的模型事件、临时密钥和本机回环，不调用真实账户。打包脚本输出本机临时签名的 `dist/Longterm.app`。最后一条命令仅构建设备版，真机安装和分发需要另行签名。

公开发行前应核对 [ChatGPT 授权范围](https://developers.openai.com/siwc/token-sharing-open-source)和 [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)，按实际发行方式准备服务授权、隐私说明及审核体验路径。
