import SwiftUI

struct DayRuler: View {
    let date: Date
    let schedule: DailySchedule
    let plans: [Plan]
    let place: (Int) -> Void
    let edit: (DailyTask) -> Void

    private var now: Int {
        Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
    }

    var body: some View {
        let tracks = schedule.tracks
        let flexible = schedule.tasks.filter { $0.startMinute == nil }.count
        let duration = schedule.tasks.reduce(0) { $0 + ($1.interval?.count ?? 0) }
        VStack(spacing: 20) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "clock").foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        summary(duration, flexible: flexible, inline: true)
                    }.fixedSize()
                    VStack(alignment: .leading, spacing: 4) {
                        summary(duration, flexible: flexible)
                    }
                }
                Spacer(minLength: 0)
                Text(DailyTask.clock(now)).monospacedDigit()
                    .padding(.leading, 13)
                    .overlay(alignment: .leading) { Circle().fill(.orange).frame(width: 7, height: 7) }
                    .fixedSize()
            }
            .font(Typography.interface)
            GeometryReader { proxy in
                let width = proxy.size.width
                let height = proxy.size.height - 28
                ZStack(alignment: .topLeading) {
                    ticks(width: width, height: height)
                    ForEach(tracks.indices, id: \.self) { row in
                        ForEach(tracks[row]) { block in
                            if let plan = plans.first(where: { $0.id == block.task.planID }) {
                                Button {
                                    edit(block.task)
                                } label: {
                                    Capsule().fill(plan.color.opacity(block.task.done ? 0.38 : 0.88))
                                        .frame(
                                            width: max(4, width * CGFloat(block.range.count) / 1440), height: 13
                                        )
                                        .padding(.vertical, 3).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .help(block.task.timeLabel + "  " + block.task.headline(in: plan))
                                .accessibilityLabel(block.task.timeLabel + "  " + block.task.headline(in: plan))
                                .offset(
                                    x: width * CGFloat(block.range.lowerBound) / 1440, y: CGFloat(row * 20) + 9)
                            }
                        }
                    }
                    Rectangle().fill(.orange)
                        .frame(width: 1.5, height: height + 6)
                        .overlay(alignment: .top) { Circle().fill(.orange).frame(width: 7, height: 7) }
                        .offset(x: width * CGFloat(now) / 1440, y: -6)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: CGFloat(max(1, tracks.count) * 20 + 46))
        }
        .padding(.horizontal, 22).padding(.vertical, 19)
        .background(.background.opacity(0.64), in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.07)) }
    }

    @ViewBuilder
    private func summary(_ duration: Int, flexible: Int, inline: Bool = false) -> some View {
        if plans.isEmpty {
            Text(localized("今天还没有安排")).foregroundStyle(.secondary)
        } else if duration == 0 {
            Text(localized("点按时间轴安排时间"))
        } else {
            Text(String(format: localized("已安排 %d 分钟"), duration)).monospacedDigit()
        }
        if flexible > 0 {
            if inline { Text("·").foregroundStyle(.tertiary) }
            Text(String(format: localized("%d 项时间待定"), flexible)).foregroundStyle(.secondary)
        }
    }

    private func ticks(width: CGFloat, height: CGFloat) -> some View {
        let stride = width > 530 ? 3 : 6
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                for index in 0...96 {
                    let x = width * CGFloat(index) / 96
                    let major = index.isMultiple(of: stride * 4)
                    let lineHeight = major ? height : index.isMultiple(of: 4) ? 14.0 : 7.0
                    let rect = CGRect(x: x, y: height - lineHeight, width: 1, height: lineHeight)
                    context.fill(Path(rect), with: .color(.primary.opacity(major ? 0.18 : 0.12)))
                }
            }
            ForEach(0...(24 / stride), id: \.self) { i in
                let hour = i * stride
                Text(String(format: "%02d", hour)).font(Typography.caption.monospacedDigit())
                    .foregroundStyle(.secondary).position(x: width * CGFloat(hour) / 24, y: height + 18)
            }
        }
        .contentShape(.rect)
        .onTapGesture { point in
            let quarter = Int((point.x / width * 96).rounded())
            place(min(94, max(0, quarter)) * 15)
        }
        .allowsHitTesting(!plans.isEmpty)
        .help(plans.isEmpty ? "" : localized("点按时间轴安排时间"))
    }
}
