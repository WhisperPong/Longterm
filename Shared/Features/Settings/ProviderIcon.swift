import SwiftUI

struct ProviderIcon: View {
    let provider: Provider
    var size: CGFloat = 20

    var body: some View {
        Group {
            #if os(iOS)
                if provider == .compatible {
                    Image(systemName: "network").resizable().scaledToFit()
                } else {
                    Image("provider-" + provider.iconName)
                        .renderingMode(provider.isTemplate ? .template : .original)
                        .resizable().scaledToFit()
                }
            #else
                if let image = Self.icons[provider] {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "network").resizable().scaledToFit()
                }
            #endif
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    #if os(macOS)
        private static let icons: [Provider: NSImage] = {
            var images = [Provider: NSImage]()
            for provider in Provider.allCases where provider != .compatible {
                let image = appIcon(provider.iconName)
                image?.isTemplate = provider.isTemplate
                images[provider] = image
            }
            return images
        }()
    #endif
}

extension Provider {
    fileprivate var iconName: String {
        switch self {
        case .google: "gemini"
        case .codex: "codex"
        default: rawValue
        }
    }

    fileprivate var isTemplate: Bool { [.openai, .anthropic, .openrouter].contains(self) }
}

#if os(macOS)
    func appIcon(_ name: String) -> NSImage? {
        Bundle.appResources.url(forResource: name, withExtension: "svg", subdirectory: "Icons")
            .flatMap(NSImage.init(contentsOf:))
    }
#endif
