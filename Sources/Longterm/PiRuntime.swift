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
            PiPrompt.instructions,
        ])
        let notes = memory(for: plan)
        if FileManager.default.fileExists(atPath: notes.path) {
            process.arguments?.append(contentsOf: ["--append-system-prompt", notes.path])
        }
        return process
    }
}
