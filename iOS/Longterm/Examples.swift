import Foundation

enum Examples {
    static var course: Proposal {
        let axes = Lesson(
            title: localized("纵轴从哪里开始"), objective: localized("用实际数值判断变化有多大。"),
            example: localized("一张柱状图的纵轴从 90 开始。两根柱子分别代表 95 和 100，看起来第二根是第一根的两倍。实际只增加了 5，约为 5.3%。"),
            check: localized("如果两根柱子代表 96 和 102，纵轴仍从 90 开始，你会怎样向朋友解释这张图？"))
        let rates = Lesson(
            title: localized("百分比和百分点"), objective: localized("区分相对变化和直接相减。"),
            example: localized("占比从 20% 变到 25%，相差 5 个百分点，相对增长是 5 ÷ 20，也就是 25%。"),
            check: localized("占比从 40% 变到 50%，两种说法各是多少？"))
        let typical = Lesson(
            title: localized("谁能代表大多数人"), objective: localized("判断平均数是否受到极端值影响。"),
            example: localized("五个人的通勤时间分别是 8、9、10、13 和 80 分钟。平均数是 24 分钟，中位数是 10 分钟。"),
            check: localized("如果最后一个人搬家，通勤变成 130 分钟，哪一个数更稳定？"))
        let sample = Lesson(
            title: localized("图里缺了谁"), objective: localized("找到样本与结论之间的距离。"),
            example: localized("一家书店问周末到店的读者是否喜欢纸质书。即使大部分人回答喜欢，也很难代表全城居民。"),
            check: localized("如果你想了解全城居民的阅读习惯，会在哪里补充样本？"))
        let pace = localized("按自己的节奏")
        return Proposal(
            name: localized("读懂图表"),
            route: Route(
                goal: localized("看清一张图能说明什么，以及哪些结论还缺证据。"),
                stages: [
                    PlanStage(
                        title: localized("尺度与变化"), outcome: localized("用数值核对视觉印象。"), pace: pace,
                        lessons: [axes, rates]),
                    PlanStage(
                        title: localized("样本与结论"), outcome: localized("检查数据是否具有代表性。"), pace: pace,
                        lessons: [typical, sample]),
                ], next: axes.objective, lesson: 1))
    }

    static var practice: Proposal {
        let first = PlanStage(
            title: localized("找到一束侧光"), outcome: localized("拍下同一个物体在两种光线中的样子。"),
            steps: [localized("选一只杯子放到窗边，先顺着光拍一张。"), localized("光线不变，绕到侧面再拍一张，比较杯沿和阴影。")],
            checkpoint: localized("哪张照片更有立体感？用一句话记下你看到的差别。"), pace: localized("一次短尝试"))
        let second = PlanStage(
            title: localized("让阴影成为主体"), outcome: localized("用三张照片连成一段光影变化。"),
            steps: [localized("在同一地点换三个时间拍，尽量保持构图不变。"), localized("按阴影长度排列照片，挑出最想保留的一张。")],
            checkpoint: localized("哪一处留白最能传达你想要的感觉？"), pace: localized("分几次完成"))
        return Proposal(
            name: localized("光影摄影"),
            route: Route(
                goal: localized("用日常物品拍出一组有层次的照片。"), stages: [first, second], next: first.steps[0]))
    }
}
