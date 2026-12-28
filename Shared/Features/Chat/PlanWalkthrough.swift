import SwiftUI

// The examples are local illustrations. They never become conversations or model instructions.
struct GoalExample: Hashable, CaseIterable {
    let title: String
    let symbol: String
    let tint: Color
    let goal: String
    let question: String
    let firstStep: String
    let nextStep: String
    let action: String

    static var allCases: [Self] { [.learn, .create, .habit] }

    static var learn: Self {
        Self(
            title: localized("学懂大模型"),
            symbol: "book",
            tint: .indigo,
            goal: localized("我想从零了解大语言模型，弄懂它怎样生成回答，以及什么时候需要核对。"),
            question: localized("你输入一段话，直到看到第一句回复，你觉得模型内部发生了什么？"),
            firstStep: localized("一句话是怎样变成输入的"),
            nextStep: localized("模型如何预测下一个词元"),
            action: localized("点「讲解本节」看例子，再用「学习活动」做一次小测。"))
    }

    static var create: Self {
        Self(
            title: localized("画速写日记"),
            symbol: "pencil.tip",
            tint: .teal,
            goal: localized("我想用速写记录每天遇到的小事，但不知道怎么下笔。"),
            question: localized("如果今天只画一页，你最想留住哪个瞬间？"),
            firstStep: localized("用线条记下今天的早餐"),
            nextStep: localized("给画面加上明暗和一句话"),
            action: localized("花五分钟画出轮廓。在对话里说说哪里最难，让助手帮你调整练法。"))
    }

    static var habit: Self {
        Self(
            title: localized("坚持散步"),
            symbol: "figure.walk",
            tint: .orange,
            goal: localized("我想把散步变成下班后的习惯，忙的时候也能坚持。"),
            question: localized("回想最近一次想出门却没去成的晚上，当时发生了什么？"),
            firstStep: localized("下班后从家门口走到路口"),
            nextStep: localized("试一条适合忙碌日子的短路线"),
            action: localized("走完后，在对话里说说哪一步最难坚持，一起调整明天的做法。"))
    }
}

struct WalkthroughButton: View {
    let useExample: ((String) -> Void)?
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Label(localized("看示例，了解用法"), systemImage: "play.circle")
                .labelStyle(.titleAndIcon).font(Typography.interface.weight(.medium))
                #if os(iOS)
                    .frame(minHeight: 44)
                #else
                    .frame(minHeight: 28)
                #endif
                .contentShape(.rect)
        }
        .buttonStyle(.plain).foregroundStyle(.tint)
        .sheet(isPresented: $showing) { PlanWalkthrough(useExample: useExample) }
    }
}

struct PlanWalkthrough: View {
    let useExample: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var example = GoalExample.learn
    @State private var step = Step.goal

    private enum Step: Int, CaseIterable {
        case goal, proposal, today

        var title: String {
            switch self {
            case .goal: localized("说说目标")
            case .proposal: localized("确认草案")
            case .today: localized("今天开始")
            }
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(localized("Longterm 使用示例")).font(Typography.panelTitle.weight(.medium))
                Spacer()
                Button(localized("关闭"), systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                    .keyboardShortcut(.cancelAction)
            }
            Text(localized("本地演示，无需登录，不会发送消息或创建计划。"))
                .foregroundStyle(.secondary).font(Typography.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker(localized("示例目标"), selection: $example) {
                ForEach(GoalExample.allCases, id: \.self) { item in Text(item.title).tag(item) }
            }
            .pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 6) {
                        ForEach(Step.allCases, id: \.self) { item in
                            if item != .goal {
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            }
                            Button(item.title) { step = item }
                                .font(Typography.interface.weight(item == step ? .semibold : .regular))
                                .foregroundStyle(item == step ? Color.primary : .secondary)
                                .buttonStyle(.plain).accessibilityAddTraits(item == step ? .isSelected : [])
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                    }
                    switch step {
                    case .goal:
                        Text(example.goal).padding(13)
                            .background(example.tint.opacity(0.11), in: .rect(cornerRadius: 14))
                            .padding(.leading, 30).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(example.question).padding(.trailing, 20)
                        tip(localized("真实对话会根据你的回答继续追问。不知道也可以直接说，聊清楚后再生成草案。"))
                    case .proposal:
                        Text(localized("草案节选")).font(Typography.caption).foregroundStyle(.secondary)
                        sampleRow(example.firstStep, "1.circle")
                        sampleRow(example.nextStep, "2.circle")
                        tip(localized("不合适就直接在对话里说，比如「每次只有 15 分钟，帮我拆小一点」。点「确认创建」后才会加入「今日」。"))
                    case .today:
                        sampleRow(example.firstStep, "sun.max")
                        Text(example.action)
                        tip(localized("可以直接开始，也可以点「安排时间」。勾选「完成今日」只结束今天的安排，不会跳到下一节或下一阶段。"))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(step).scrollBounceBehavior(.basedOnSize)
            if step == .today && useExample != nil {
                Text(localized("只填入示例目标。你可以先修改，连接模型后再发送。"))
                    .font(Typography.caption).foregroundStyle(.secondary)
            }
            HStack {
                if step != .goal {
                    Button(localized("上一步")) { step = step == .today ? .proposal : .goal }
                        .buttonStyle(.glass)
                }
                Spacer()
                Group {
                    switch step {
                    case .goal: Button(localized("看看示例草案")) { step = .proposal }
                    case .proposal: Button(localized("预览「今日」")) { step = .today }
                    case .today:
                        if let useExample {
                            Button(localized("填入这个目标")) {
                                dismiss()
                                useExample(example.goal)
                            }
                        } else {
                            Button(localized("返回对话")) { dismiss() }
                        }
                    }
                }
                .buttonStyle(.glassProminent)
            }.controlSize(.large)
        }
        .font(Typography.message).lineSpacing(4).padding(22)
        #if os(macOS)
            .frame(width: 490, height: 475)
        #endif
    }

    private func sampleRow(_ text: String, _ icon: String) -> some View {
        Label {
            Text(text).font(Typography.panelTitle)
        } icon: {
            Image(systemName: icon).foregroundStyle(example.tint)
        }
    }

    private func tip(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).font(Typography.interface)
            .padding(.top, 8)
    }
}
