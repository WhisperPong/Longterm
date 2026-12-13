import Foundation

// The Pi extension separates this turn's editable context from the visible message.
struct PiPrompt: Encodable {
    let text: String
    let plan: Proposal?
    let brief: PlanBrief?
    let proposal: Proposal?
    let previousProposal: Proposal?
    let generate: Bool
}

struct StagePreview: Decodable {
    let title: String
    let lessons: [String]
}

struct PiMessage: Decodable {
    struct Details: Decodable {
        let brief: PlanBrief?
        let proposal: Proposal?
    }

    struct Part: Decodable {
        let type: String
        let text: String?
    }

    let role: String
    let content: [Part]
    let stopReason: String?
    let errorMessage: String?
    let toolName: String?
    let details: Details?

    var displayed: Message? {
        guard role == "user" || role == "assistant" else { return nil }
        let text = content.filter { $0.type == "text" }.compactMap(\.text).joined()
        if text.isEmpty && (stopReason == "toolUse" || stopReason == "stop") { return nil }
        return Message(
            isUser: role == "user", text: text,
            error: stopReason == "error" ? errorMessage ?? localized("生成失败") : nil,
            stopped: stopReason == "aborted")
    }
}

struct PiRecord: Decodable {
    struct Reply: Decodable {
        var models: [Model]?
        var messages: [PiMessage]?
        var cancelled: Bool?
    }

    struct Delta: Decodable {
        let type: String
        let delta: String?
    }

    let type: String
    let id: String?
    let success: Bool?
    let error: String?
    let statusKey: String?
    let statusText: String?
    let data: Reply?
    let message: PiMessage?
    let assistantMessageEvent: Delta?
}

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

@MainActor
final class PiClient {
    private let process: Process
    private let input = Pipe()
    private var reader: Task<Void, Never>?
    private var pending: [String: CheckedContinuation<PiRecord.Reply, Error>] = [:]
    var onEvent: (PiRecord) -> Void = { _ in }
    var onDisconnect: (Error) -> Void = { _ in }

    init(_ process: Process) throws {
        self.process = process
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        let records = Self.read(output.fileHandleForReading)
        reader = Task { [weak self] in
            do {
                for try await record in records {
                    guard !Task.isCancelled else { return }
                    self?.receive(record)
                }
                throw AppError(localized("Pi 已退出，请检查 Pi 和 Node 的安装。"))
            } catch {
                guard !Task.isCancelled else { return }
                self?.close()
                self?.onDisconnect(error)
            }
        }
    }

    // Only LF terminates a Pi record. A single read may contain part of a UTF-8 character.
    private static func read(_ file: FileHandle) -> AsyncThrowingStream<PiRecord, Error> {
        AsyncThrowingStream { stream in
            DispatchQueue.global(qos: .userInitiated).async {
                var buffer = Data()
                let decoder = JSONDecoder()
                do {
                    while true {
                        let bytes = file.availableData
                        if bytes.isEmpty { break }
                        buffer.append(bytes)
                        while let end = buffer.firstIndex(of: 10) {
                            let record = try decoder.decode(PiRecord.self, from: buffer[..<end])
                            stream.yield(record)
                            buffer.removeSubrange(...end)
                        }
                    }
                    stream.finish()
                } catch {
                    stream.finish(throwing: error)
                }
            }
        }
    }

    @discardableResult
    func request(_ name: String, _ fields: [String: String] = [:]) async throws -> PiRecord.Reply {
        let id = UUID().uuidString
        var command = fields
        command["type"] = name
        command["id"] = id
        var data = try JSONEncoder().encode(command)
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
        return try await withCheckedThrowingContinuation { pending[id] = $0 }
    }

    private func receive(_ record: PiRecord) {
        guard record.type == "response" else { return onEvent(record) }
        guard let id = record.id, let request = pending.removeValue(forKey: id) else { return }
        if record.success == true && record.data?.cancelled != true {
            request.resume(returning: record.data ?? PiRecord.Reply())
        } else {
            request.resume(throwing: AppError(record.error ?? localized("Pi 已取消请求。")))
        }
    }

    func close() {
        reader?.cancel()
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        for request in pending.values { request.resume(throwing: CancellationError()) }
        pending.removeAll()
    }
}
