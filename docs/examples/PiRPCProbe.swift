// macOS, Pi 0.84.1. Run with: swift docs/examples/PiRPCProbe.swift "$(command -v pi)" "$(command -v node)"
// Only scripted providers are loaded in a temporary home. No API keys or real model calls.
import Darwin
import Foundation

private typealias Record = [String: Any]
private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private let providers = #"""
import { fauxProvider, fauxAssistantMessage } from "@earendil-works/pi-ai";
export default function (pi) {
  for (const provider of ["local-a", "local-b"]) {
    const f = fauxProvider({
      provider, api: provider, models: [{ id: "test" }],
      tokensPerSecond: 120, tokenSize: { min: 1, max: 1 }
    });
    f.setResponses(Array.from({length: 6}, () => ctx => {
      if (ctx.messages.at(-1)?.content?.[0]?.text === "停止测试") {
        return fauxAssistantMessage("streaming ".repeat(100));
      }
      const count = ctx.messages.filter(m => m.role === "user").length;
      return fauxAssistantMessage(provider + " · 第" + count + "问");
    }));
    pi.registerProvider(f.provider);
  }
}
"""#

// Requests are serialized. A prompt response acknowledges acceptance, not completion.
private final class Pi {
    private let process = Process(), input = Pipe(), output = Pipe()
    private var buffer = Data()

    init(executable: URL, node: URL, home: URL) throws {
        let fixture = home.appendingPathComponent("offline.ts")
        try providers.write(to: fixture, atomically: true, encoding: .utf8)
        process.executableURL = executable
        process.currentDirectoryURL = home
        process.environment = [
            "PATH": node.deletingLastPathComponent().path + ":/usr/bin:/bin",
            "HOME": home.path, "PI_CODING_AGENT_DIR": home.appendingPathComponent("agent").path,
            "PI_OFFLINE": "1", "PI_TELEMETRY": "0"
        ]
        process.arguments = [
            "--mode", "rpc", "--offline", "--no-approve", "--no-tools", "--no-extensions",
            "--no-skills", "--no-context-files", "--no-prompt-templates", "--no-themes",
            "-e", fixture.path, "--model", "local-a/test"
        ]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
    }

    func close() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    private func next(until deadline: Date) throws -> Record {
        while buffer.firstIndex(of: 10) == nil {
            let remaining = deadline.timeIntervalSinceNow
            let file = output.fileHandleForReading
            var fd = pollfd(fd: file.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard remaining > 0, poll(&fd, 1, Int32(remaining * 1000)) > 0 else {
                throw Failure("No RPC response before timeout")
            }
            let chunk = file.availableData
            guard !chunk.isEmpty else { throw Failure("Pi closed its output") }
            buffer.append(chunk)
        }
        guard let end = buffer.firstIndex(of: 10),
              let event = try JSONSerialization.jsonObject(with: buffer[..<end]) as? Record else {
            throw Failure("Expected one JSON object per LF-delimited record")
        }
        buffer.removeSubrange(...end)
        return event
    }

    private func send(_ name: String, _ fields: Record = [:]) throws -> String {
        let id = UUID().uuidString
        var command = fields
        command["id"] = id
        command["type"] = name
        var bytes = try JSONSerialization.data(withJSONObject: command)
        bytes.append(10)
        try input.fileHandleForWriting.write(contentsOf: bytes)
        return id
    }

    @discardableResult
    func request(_ name: String, _ fields: Record = [:], expect reply: String? = nil,
                 stopAfterFirstDelta: Bool = false) throws -> Record {
        let id = try send(name, fields)
        let deadline = Date().addingTimeInterval(20)
        var result: Record?, settled = false, text = "", finalText = "", chunks = 0
        var abortID: String?, abortAccepted = false, aborted = false
        while result == nil || (name == "prompt" && !settled) || (abortID != nil && !abortAccepted) {
            guard Date() < deadline else { throw Failure("Timeout during \(name)") }
            let event = try next(until: deadline)
            switch event["type"] as? String {
            case "response":
                if let abortID, event["id"] as? String == abortID {
                    guard event["success"] as? Bool == true else { throw Failure("Abort failed") }
                    abortAccepted = true
                    continue
                }
                guard event["id"] as? String == id, event["success"] as? Bool == true else {
                    throw Failure("\(name) failed: \(event["error"] ?? "unexpected request id")")
                }
                result = event["data"] as? Record ?? [:]
                if result?["cancelled"] as? Bool == true { throw Failure("\(name) cancelled") }
            case "message_update":
                if let delta = event["assistantMessageEvent"] as? Record,
                   delta["type"] as? String == "text_delta", let piece = delta["delta"] as? String {
                    text += piece
                    chunks += 1
                    if stopAfterFirstDelta && chunks == 1 { abortID = try send("abort") }
                }
            case "message_end":
                if let msg = event["message"] as? Record, msg["role"] as? String == "assistant",
                   let blocks = msg["content"] as? [Record] {
                    finalText = blocks.compactMap { $0["text"] as? String }.joined()
                    aborted = msg["stopReason"] as? String == "aborted"
                }
            case "agent_settled": settled = true
            case "extension_error": throw Failure("Offline provider failed to load")
            default: break
            }
        }
        if stopAfterFirstDelta {
            guard abortAccepted && aborted else { throw Failure("Expected a cancelled assistant message") }
            print("  stop accepted, assistant message aborted, session settled")
        }
        if let reply {
            guard chunks > 1, text == reply, finalText == reply else {
                throw Failure("Streaming mismatch, expected \(reply), got \(text) / \(finalText)")
            }
            print("  \(text), \(chunks) text deltas")
        }
        return result ?? [:]
    }
}

private func run() throws {
    let args = CommandLine.arguments
    guard args.count == 3 else { throw Failure("Expected paths to pi and node") }
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false,
                                           attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: home) }
    func start() throws -> Pi {
        try Pi(executable: URL(fileURLWithPath: args[1]), node: URL(fileURLWithPath: args[2]), home: home)
    }
    let session: String
    do {
        let pi = try start()
        defer { pi.close() }
        let catalog = try pi.request("get_available_models")["models"] as? [Record] ?? []
        let ids = catalog.compactMap { $0["provider"] as? String }
        guard ids.contains("local-a"), ids.contains("local-b") else { throw Failure("Missing test providers") }
        print("Model discovery, streaming and provider switch")
        try pi.request("set_model", ["provider": "local-a", "modelId": "test"])
        try pi.request("prompt", ["message": "解释注意力机制"], expect: "local-a · 第1问")
        guard let path = try pi.request("get_state")["sessionFile"] as? String else {
            throw Failure("Missing first session")
        }
        session = path
        try pi.request("set_model", ["provider": "local-b", "modelId": "test"])
        try pi.request("prompt", ["message": "再往下推导"], expect: "local-b · 第2问")
        print("Separate conversation")
        try pi.request("new_session")
        try pi.request("set_model", ["provider": "local-b", "modelId": "test"])
        try pi.request("prompt", ["message": "接着写木管声部"], expect: "local-b · 第1问")
        guard let second = try pi.request("get_state")["sessionFile"] as? String, second != session else {
            throw Failure("Expected distinct conversation files")
        }
    }
    print("Restart and resume original conversation")
    let restored = try start()
    defer { restored.close() }
    try restored.request("switch_session", ["sessionPath": session])
    let messages = try restored.request("get_messages")["messages"] as? [Record] ?? []
    let userTexts = messages.filter { $0["role"] as? String == "user" }.flatMap {
        ($0["content"] as? [Record] ?? []).compactMap { $0["text"] as? String }
    }
    guard userTexts == ["解释注意力机制", "再往下推导"] else { throw Failure("Wrong restored history") }
    try restored.request("set_model", ["provider": "local-a", "modelId": "test"])
    try restored.request("prompt", ["message": "继续"], expect: "local-a · 第3问")
    try restored.request("prompt", ["message": "停止测试"], stopAfterFirstDelta: true)
    print("PASS — real Pi RPC, simulated providers, no external inference")
}

do { try run() } catch {
    FileHandle.standardError.write(Data("FAIL: \(error)\n".utf8))
    exit(1)
}
