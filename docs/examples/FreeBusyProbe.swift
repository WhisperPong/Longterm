// 在 macOS 上运行 swift docs/examples/FreeBusyProbe.swift
// 示例只在内存里组装请求，使用模拟响应。没有 OAuth 登录、网络访问或写日历操作。
import Foundation

struct Slot: Equatable {
    let start: Date
    let end: Date
}

enum CalendarError: Error, Equatable {
    case notGranted, invalidInput, reconnect, unavailable
}

private struct FreeBusyQuery: Encodable {
    let timeMin: Date
    let timeMax: Date
    let items = [["id": "primary"]]
}

private struct FreeBusyResponse: Decodable {
    struct CalendarData: Decodable {
        struct Busy: Decodable { let start, end: String }
        struct Issue: Decodable { let reason: String? }
        let busy: [Busy]?
        let errors: [Issue]?
    }
    let calendars: [String: CalendarData]
}

// App 绑定用户、可用时间范围和该计划的权限。模型唯一能指定的参数是所需分钟数。
struct AvailabilityTool {
    let window: Slot
    let granted: Bool
    let accessToken: () throws -> String
    let send: (URLRequest) throws -> (status: Int, body: Data)

    func firstFree(minutes: Int) throws -> Slot? {
        guard granted else { throw CalendarError.notGranted }
        guard (1...180).contains(minutes), window.start < window.end else {
            throw CalendarError.invalidInput
        }
        let token = try accessToken()
        guard !token.isEmpty else { throw CalendarError.reconnect }
        let endpoint = URL(string: "https://www.googleapis.com/calendar/v3/freeBusy")!
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(FreeBusyQuery(timeMin: window.start, timeMax: window.end))
        let response = try send(request)
        if response.status == 401 { throw CalendarError.reconnect }
        guard response.status == 200,
              let decoded = try? JSONDecoder().decode(FreeBusyResponse.self, from: response.body),
              let primary = decoded.calendars["primary"],
              primary.errors?.isEmpty != false, let busy = primary.busy
        else { throw CalendarError.unavailable }

        let iso = ISO8601DateFormatter()
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func parse(_ value: String) -> Date? { precise.date(from: value) ?? iso.date(from: value) }
        let intervals = try busy.map { entry -> Slot in
            guard let start = parse(entry.start), let end = parse(entry.end), start < end else {
                throw CalendarError.unavailable
            }
            return Slot(start: start, end: end)
        }.sorted { $0.start < $1.start }

        var cursor = window.start
        let duration = TimeInterval(minutes * 60)
        for interval in intervals where interval.start < window.end && interval.end > window.start {
            if cursor.addingTimeInterval(duration) <= interval.start { break }
            cursor = max(cursor, interval.end)
        }
        let end = cursor.addingTimeInterval(duration)
        return end <= window.end ? Slot(start: cursor, end: end) : nil
    }
}

// 故意让两段忙时重叠且顺序颠倒，同时覆盖带毫秒和时区的响应。
let fixture = """
{"calendars":{"primary":{"busy":[
    {"start":"2026-12-13T19:15:00+08:00","end":"2026-12-13T19:45:00+08:00"},
    {"start":"2026-12-13T11:00:00.000Z","end":"2026-12-13T11:30:00.000Z"}
]}}}
"""
func instant(_ hhmm: String) -> Date {
    ISO8601DateFormatter().date(from: "2026-12-13T" + hhmm + ":00+08:00")!
}
func probe(_ body: String, status: Int = 200, granted: Bool = true) -> AvailabilityTool {
    AvailabilityTool(window: Slot(start: instant("19:00"), end: instant("21:00")),
        granted: granted, accessToken: {
            precondition(granted, "未获授权时不应取凭证")
            return "example-only"
        }, send: { request in
            precondition(request.httpMethod == "POST")
            precondition(request.url?.absoluteString == "https://www.googleapis.com/calendar/v3/freeBusy")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer example-only")
            let object = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:Any]
            precondition(Set(object.keys) == ["timeMin", "timeMax", "items"])
            precondition(object["items"] as? [[String:String]] == [["id":"primary"]])
            return (status, Data(body.utf8))
        })
}
func expect(_ error: CalendarError, _ tool: AvailabilityTool, minutes: Int = 30) throws {
    do {
        _ = try tool.firstFree(minutes: minutes)
        preconditionFailure("失败响应不能推断有空或无空")
    } catch let value as CalendarError {
        precondition(value == error)
    }
}
let slot = try probe(fixture).firstFree(minutes: 30)
precondition(slot == Slot(start: instant("19:45"), end: instant("20:15")))
let full = try probe(fixture).firstFree(minutes: 90)
precondition(full == nil)
let empty = try probe(#"{"calendars":{"primary":{"busy":[]}}}"#).firstFree(minutes: 30)
precondition(empty?.start == instant("19:00"))
try expect(.notGranted, probe(fixture, granted: false))
try expect(.invalidInput, probe(fixture), minutes: 0)
try expect(.reconnect, probe("{}", status: 401))
try expect(.unavailable, probe("{}", status: 429))
try expect(.unavailable, probe(#"{"calendars":{"primary":{"busy":[],"errors":[{"reason":"notFound"}]}}}"#))
try expect(.unavailable, probe(#"{"calendars":{"primary":{}}}"#))
try expect(.unavailable, probe(#"{"calendars":{"primary":{"busy":[{"start":"bad","end":"bad"}]}}}"#))
print("PASS · 模拟主日历，首个 30 分钟空档为 19:45–20:15")
print("PASS · 无合适时段、完全空闲、未授权、参数无效、过期、限流和异常响应")
