// Run with swift docs/examples/PlanBriefProbe.swift. Local, in-memory fixtures.
// The plan's approved sequence is linear here. No model or sync service runs.
import Foundation

enum Device: String, Codable { case phone, mac }
enum Day: String, Codable { case today, tomorrow }

struct Step: Codable, Equatable {
    let id: String
    let title: String
    let minutes: Int
    let requires: Device?
}

// Only this projection goes to the home screen and the personal agent.
struct Brief: Codable, Equatable {
    let plan: String
    let phase: String
    let completed: Int
    let total: Int
    let next: Step?
    let day: Day
}

struct Plan {
    let name: String
    let phase: String
    let privateNote: String
    let steps: [Step]
    private(set) var done = Set<String>()
    var dates: [String: Day] = [:]

    var brief: Brief {
        let next = steps.first { !done.contains($0.id) }
        return Brief(plan: name, phase: phase, completed: done.count,
                     total: steps.count, next: next,
                     day: next.flatMap { dates[$0.id] } ?? .today)
    }

    // Called after the app has verified completion for this activity.
    mutating func complete(_ id: String) {
        guard steps.contains(where: { $0.id == id }) else { return }
        done.insert(id)
    }
}

struct Proposal {
    let source: [Brief]
    let choices: [Step]
}

// Reuse the user's plan order. Fit at most one ready step per plan.
func suggest(_ briefs: [Brief], on device: Device, minutes: Int) -> Proposal {
    var left = minutes
    var choices: [Step] = []
    for card in briefs {
        guard card.day == .today, let step = card.next,
              step.requires == nil || step.requires == device,
              step.minutes > 0, step.minutes <= left else { continue }
        choices.append(step)
        left -= step.minutes
    }
    return Proposal(source: briefs, choices: choices)
}

// Compare the current projection at approval time. In production, check the
// account, IDs, revisions and available time in the same local write transaction.
func canAccept(_ draft: Proposal, current: [Brief], knownOffline: Bool) -> Bool {
    !knownOffline && draft.source == current
}

let listen = Step(id: "english.listen", title: "听一段对话", minutes: 3, requires: nil)
let retell = Step(id: "english.retell", title: "用自己的话复述", minutes: 10, requires: nil)
let practice = Step(id: "music.compare", title: "比较两版伴奏", minutes: 20, requires: .mac)
var english = Plan(name: "英语", phase: "口语复述", privateNote: "私人回答", steps: [listen, retell])
var music = Plan(name: "编曲", phase: "副歌", privateNote: "旋律原稿", steps: [practice])
english.complete(listen.id)
let initial = [english.brief, music.brief]
let exported = String(decoding: try JSONEncoder().encode(initial), as: UTF8.self)
precondition(!exported.contains(english.privateNote) && !exported.contains(music.privateNote))
let draft = suggest(initial, on: .mac, minutes: 30)
precondition(draft.choices == [retell, practice])
precondition(suggest(initial, on: .phone, minutes: 30).choices == [retell])
precondition(suggest(initial, on: .mac, minutes: 9).choices.isEmpty)
print("PASS · Mac 可安排英语 10 分钟和编曲 20 分钟，手机只显示英语，未传私人笔记")

// A phone completes a step before the Mac has received its update.
var phoneCopy = english
phoneCopy.complete(retell.id)
precondition(english.brief.completed == 1 && phoneCopy.brief.completed == 2)
precondition(!canAccept(draft, current: initial, knownOffline: true))
english.complete(retell.id) // Simulate receiving the same completion twice.
english.complete(retell.id)
let updated = [english.brief, music.brief]
precondition(english.brief.completed == 2 && english.brief.next == nil)
precondition(!canAccept(draft, current: updated, knownOffline: false))
let fresh = suggest(updated, on: .mac, minutes: 30)
precondition(fresh.choices == [practice] && canAccept(fresh, current: updated, knownOffline: false))
print("PASS · 离线只预览，收到完成记录后旧排期失效，重复投递只计一次")

// The user moves the task to tomorrow. Progress and learning order stay put.
music.dates[practice.id] = .tomorrow
let moved = [english.brief, music.brief]
precondition(!canAccept(fresh, current: moved, knownOffline: false))
precondition(suggest(moved, on: .mac, minutes: 30).choices.isEmpty)
precondition(music.brief.completed == 0 && music.brief.next == practice)
print("PASS · 编曲改到明天，今天不再推荐，原任务和进度保留")
