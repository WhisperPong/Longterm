# Longterm for iPhone and iPad

iOS / iPadOS 26 起可用。每台设备独立保存计划、对话和进度，本版没有跨端同步。Mac 版继续使用原来的 Swift 包。

## 运行

在 Mac 安装 Xcode 26 或更新版本、Node.js 22.19 或更新版本。在仓库根目录执行以下命令。

```sh
npm ci --prefix iOS/Agent --ignore-scripts
npm --prefix iOS/Agent run build
open iOS/Longterm.xcodeproj
```

选择 Longterm，在 Signing & Capabilities 选自己的 Team，必要时改用唯一的 Bundle Identifier。选已配对、已启用开发者模式的设备并运行。无需在设备上安装 Node 或 Pi。修改 `iOS/Agent` 或共享的 `plan.ts` 后重新打包脚本。

打开「今日」可查看时间轴和各计划的当前进度。选择「新建计划」开始对话，确认草案后，当前章节或阶段会自动出现在今天的安排里。可设置优先级、指定时间或手动排序。标记今日完成只影响当天，浏览和跳转不会标记掌握。

在「今日」点「继续」回到计划对话。顶部可以切换章、节或实践阶段。点「讲解本节」会请助手举例讲解，再用自己的话回答，直接在同一对话里追问或请它纠错。课程目录中可以展开每节的目标、例子和理解检验。只有发送消息或请求讲解才会调用模型。

## 连接模型

- ChatGPT 使用 [本机授权](https://developers.openai.com/siwc/token-sharing-open-source/sign-in)。从系统浏览器视图返回时只接受本机临时端口上的回调。在钥匙串保存凭据，校验 ID 令牌后按授权范围读取[账户可用模型](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference)。请保持本机免费使用。对外商业发行前重新核对 [OpenAI 的授权范围](https://developers.openai.com/siwc/token-sharing-open-source)。
- 在「设置 → 模型服务商」分别配置 OpenAI、Anthropic、Google Gemini、DeepSeek 或 OpenRouter 的个人密钥。预设模型来自构建时的 Pi 目录，实际权限取决于服务商账号。可在输入框下方按名称搜索和切换模型。
- OpenAI 兼容服务需要 HTTPS 基础地址、个人密钥和模型 ID。模型需支持流式 Chat Completions 及工具调用。

本机计划和笔记无需账户。用户允许后，发送当前输入、起点、当前计划及草案、计划记忆和最多 20 条近期对话。其他计划和本机笔记不会自动进入请求。退出账户和删除本机数据是独立操作。

## 端上执行

SwiftUI 复用 Mac 的数据结构、提示词、Markdown 渲染及计划工具。构建时把固定版本的 Pi agent loop 和工具打包进 App，JavaScriptCore 每轮只加载包内脚本。Swift 负责网络、授权、落盘及最终确认。模型只能提供文本和三种工具的 JSON 参数。没有 Shell、任意文件工具、远程脚本、云端沙箱或后台常驻服务。

提审前按实际发行配置核对 [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) 中的 2.5.2、3.1、4.8 和 5.1，准备公开隐私政策、第三方服务授权说明、隐私标签与审核体验路径。应用内隐私说明和隐私清单不能替代这些步骤。

## 验证

```sh
Scripts/test-ios.sh
Scripts/test.sh
xcodebuild -project iOS/Longterm.xcodeproj -scheme Longterm -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

移动端脚本在 Mac 的 JavaScriptCore 和 Swift 上执行真实 Pi 循环，用固定模型事件验证课程、实践、流中断和工具权限。授权测试使用临时 RSA 密钥和本机回环，不访问真实账户。最后一条命令只验证设备构建，安装还需要 Xcode 签名。
