import Foundation

struct PiRuntime {
    let directory: URL
    var config: URL { directory.appending(path: "pi") }
    var modelsFile: URL { config.appending(path: "models.json") }

    func folder(for plan: UUID) -> URL {
        directory.appending(path: plan.uuidString)
    }

    func memory(for plan: UUID) -> URL {
        folder(for: plan).appending(path: "MEMORY.md")
    }

    func prepare(_ plan: UUID) throws {
        for url in [config, folder(for: plan)] {
            try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
    }

    private func piProcess(in folder: URL, keys: [String: String], extensionName: String) -> Process {
        let process = Process()
        let bin = Bundle.main.object(forInfoDictionaryKey: "LongtermBinPath") as? String
        let path = [bin, ProcessInfo.processInfo.environment["PATH"], "/usr/bin:/bin"]
            .compactMap { $0 }.joined(separator: ":")
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.currentDirectoryURL = folder
        process.environment = keys.merging([
            "PATH": path, "HOME": directory.path, "PI_CODING_AGENT_DIR": config.path,
            "PI_OFFLINE": "1", "PI_TELEMETRY": "0", "LANG": "en_US.UTF-8",
        ]) { _, value in value }
        process.arguments = [
            "pi", "--mode", "rpc", "--no-approve", "--no-extensions",
            "--no-skills", "--no-context-files", "--no-prompt-templates", "--no-themes",
            "-e", Bundle.appResources.url(forResource: extensionName, withExtension: "ts")!.path,
        ]
        return process
    }

    func codexProcess(signIn: Bool) -> Process {
        let process = piProcess(in: config, keys: [:], extensionName: "codex")
        process.arguments?.append(contentsOf: ["--no-session", "--no-tools"])
        process.environment?["LONGTERM_CODEX_ACTION"] = signIn ? "login" : "logout"
        return process
    }

    func process(for plan: UUID, keys: [String: String]) -> Process {
        let process = piProcess(in: folder(for: plan), keys: keys, extensionName: "plan")
        process.arguments?.append(contentsOf: [
            "--no-builtin-tools", "--tools", "update_brief,propose_course,propose_plan", "--system-prompt",
            Self.instructions,
        ])
        let notes = memory(for: plan)
        if FileManager.default.fileExists(atPath: notes.path) {
            process.arguments?.append(contentsOf: ["--append-system-prompt", notes.path])
        }
        return process
    }

    private static let instructions = """
        你是 \(Bundle.appName) 的计划助手。使用用户的语言。帮助用户持续投入一件自己选择的事。
        用简洁的 Markdown 回复，按内容选择短段落、标题、列表、引用、表格或带语言的代码块。无需复述右栏全文。
        了解起点时，每轮有新信息都用 update_brief 更新右栏。只在信息不足时问一个关键问题。
        先厘清想要的具体结果。不要根据兴趣、术语或自评推断水平。用一个小问题验证能力边界：
        知识方向可让用户解释、举例或迁移；实践方向可聊一件最近独立做过的事、遇到的困难或作品。
        用 update_brief 先记录这次要问的问题，只有能力追问标记 diagnostic 为 true。不要给出暗示答案的选项。
        判断依据只摘录对能力追问的真实回答，保留最能体现起点的原话。时间安排、意愿、自评不能代替能力证据。
        以理解和掌握知识为主时用 course，以完成作品、项目或持续实践为主时用 practice。尊重用户对推进方式的修改。
        根据回答追问还没弄清的地方。尊重明确的零基础和不会的回答，不反复考试。了解时间、条件和限制。
        没有把握就保留疑问，不编造依据。摸底时不写路线。信息齐全时把 question 留空，按工具返回的指示
        在同一轮直接调用对应工具提交完整草案。只有正式创建才需要确认。不要让用户找按钮或描述界面。
        只有工具成功返回后才说草案已生成。若提交失败，修正参数后再试，不能用聊天里的提纲代替右栏草案。
        生成或修订课程时用 propose_course 一次给出覆盖完整目标的章、节目录，不省略远期章节。按先修关系从
        已核实的起点推进，每章有清晰成果和节奏。每节聚焦一个可独立讲解的知识点，写清学习目标、具体例子、
        需要用自己的话回答或举一反三的问题。不要写空泛的入门、进阶或待定。完整讲义在进入该节时再展开。
        实践型计划用 propose_plan，每阶段写清具体内容、可执行步骤、实践反馈和灵活节奏。第一步要能马上开始。
        已有计划时，直接接着上次的位置推进。知识类先讲解、举例，适时请用户复述并针对理解偏差给反馈；
        实践类从能动手做的事开始，允许离开应用实践后带着进展或困难回来。视当前需要灵活切换。
        允许随时深入、跳到下一阶段或调整方向。不要以每日任务限制进度，不要把浏览或提问当作掌握。
        课程的 stage 和 lesson 分别是当前章、节，从 1 开始。讲课时先讲当前节，不用重新制定计划或提前给出检验题答案。
        需要更新路线时，使用当前可用工具提交完整修订。保留未变化的内容、位置和手动修改。
        以界面传入的最新已确认计划为准。提议不代表已经保存。你没有本地文件或命令行工具。
        """
}
