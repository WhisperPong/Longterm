import SwiftUI

extension DailySchedule.Order {
    var label: String {
        switch self {
        case .priority: localized("按优先级")
        case .time: localized("按时间")
        case .manual: localized("手动排序")
        }
    }
}

extension DailyTask.Priority {
    var label: String {
        switch self {
        case .high: localized("优先")
        case .normal: localized("普通")
        case .low: localized("稍后")
        }
    }

    var color: Color {
        switch self {
        case .high: .orange
        case .normal: .secondary
        case .low: .teal
        }
    }
}

extension DailyTask {
    var timeLabel: String {
        guard let interval else { return localized("安排时间") }
        return Self.clock(interval.lowerBound) + " – " + Self.clock(interval.upperBound)
    }
}

struct TaskEditor: View {
    @ViewState var task: DailyTask
    let plans: [Plan]
    @Binding var schedule: DailySchedule
    @Environment(\.dismiss) private var dismiss

    private var new: Bool { !schedule.tasks.contains { $0.id == task.id } }
    private var selected: Plan? { plans.first { $0.id == task.planID } }

    var body: some View {
        #if os(iOS)
            ScrollView {
                editor.frame(maxWidth: 430).frame(maxWidth: .infinity)
            }
            .frame(idealWidth: 400, idealHeight: 490)
            .presentationDetents([.height(490), .large])
            .presentationDragIndicator(.visible)
        #else
            editor.frame(width: 350)
        #endif
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(new ? localized("添加安排") : localized("编辑安排")).font(Typography.panelTitle)
            if new && plans.count > 1 {
                Picker(localized("长期计划"), selection: $task.planID) {
                    ForEach(plans) { Text($0.name).tag($0.id) }
                }
            } else {
                Text(selected?.name ?? "").foregroundStyle(.secondary).lineLimit(2)
            }
            TextField(localized("留空则跟随当前进度"), text: $task.title, axis: .vertical)
                .lineLimit(1...3).textFieldStyle(.plain).padding(11).settingsGroup()
            Picker(localized("优先级"), selection: $task.priority) {
                ForEach(DailyTask.Priority.allCases, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.menu)
            Divider()
            Toggle(localized("指定时间"), isOn: scheduled).toggleStyle(.switch)
            if task.startMinute != nil {
                #if os(iOS)
                    DatePicker(localized("开始"), selection: startTime, displayedComponents: [.hourAndMinute])
                    duration
                #else
                    HStack {
                        DatePicker(localized("开始"), selection: startTime, displayedComponents: [.hourAndMinute])
                            .datePickerStyle(.stepperField)
                        Spacer()
                        duration
                    }
                #endif
                if task.endsAfterMidnight {
                    Text(localized("结束时间不能超过今天午夜。")).foregroundStyle(.red)
                } else {
                    HStack {
                        Text(task.timeLabel).monospacedDigit().foregroundStyle(.secondary)
                        if schedule.overlaps(task) { Text(localized("与其他安排重叠")).foregroundStyle(.orange) }
                    }.font(Typography.caption)
                }
            }
            HStack {
                Button(localized("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(localized("保存")) {
                    task.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    schedule.save(task)
                    dismiss()
                }
                .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                .disabled(task.endsAfterMidnight || selected == nil)
            }.buttonStyle(.glass).controlSize(.large)
        }
        .font(Typography.interface).padding(22).deferSyncWhileEditing()
    }

    private var duration: some View {
        Stepper(
            String(format: localized("%d 分钟"), task.duration),
            value: $task.duration, in: 5...1440, step: 5
        ).monospacedDigit()
    }

    private var scheduled: Binding<Bool> {
        Binding(
            get: { task.startMinute != nil },
            set: { enabled in
                let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
                let minutes = (now.hour ?? 0) * 60 + (now.minute ?? 0)
                task.startMinute = enabled ? min(1440 - task.duration, (minutes + 14) / 15 * 15) : nil
            })
    }

    private var startTime: Binding<Date> {
        Binding(
            get: {
                let minutes = task.startMinute ?? 0
                return Calendar.current.date(
                    bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date())
                    ?? Date()
            },
            set: { date in
                let time = Calendar.current.dateComponents([.hour, .minute], from: date)
                task.startMinute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            })
    }
}
