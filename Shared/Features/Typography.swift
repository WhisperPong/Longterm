import SwiftUI

typealias ViewState<Value> = SwiftUI.State<Value>

enum Typography {
    #if os(iOS)
        static let pageTitle = Font.title.weight(.regular)
        static let interface = Font.callout
        static let section = Font.headline.weight(.medium)
        static let panelTitle = Font.body.weight(.medium)
        static let welcome = Font.largeTitle.weight(.regular)
        static let caption = Font.footnote
        static let messageSize: CGFloat = 13.5
        static let message = Font.body
        static let code = Font.callout.monospaced()
    #else
        static let interface = Font.system(size: 12.5, weight: .light)
        static let detailSpacing: CGFloat = 5.5
        static let caption = Font.system(size: 11.5, weight: .regular)
        static let section = Font.system(size: 13.5, weight: .regular)
        static let panelTitle = Font.system(size: 16, weight: .regular)
        static let pageTitle = Font.system(size: 19, weight: .light)
        static let welcome = Font.system(size: 22, weight: .light)

        static let messageSize: CGFloat = 13.5
        static let message = Font.system(size: messageSize, weight: .light)
        static let code = Font.system(size: 12, weight: .regular, design: .monospaced)
    #endif
}

extension View {
    func messageTypography() -> some View {
        font(Typography.message).tracking(0.2).lineSpacing(8)
    }
}

struct ConfirmationLabel: View {
    let message: String

    var body: some View {
        Label {
            Text(message).foregroundStyle(.primary)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
        }
        .accessibilityElement(children: .combine)
    }
}
