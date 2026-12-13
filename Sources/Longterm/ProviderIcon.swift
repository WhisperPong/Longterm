import SwiftUI

struct ProviderIcon: View {
    let provider: Provider
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let image = Self.icons[provider] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "network").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let icons: [Provider: NSImage] = {
        var images = [Provider: NSImage]()
        for provider in Provider.allCases where provider != .compatible {
            let name =
                switch provider {
                case .google: "gemini"
                case .codex: "codex"
                default: provider.rawValue
                }
            let image = appIcon(name)
            image?.isTemplate = [.openai, .anthropic, .openrouter].contains(provider)
            images[provider] = image
        }
        return images
    }()
}

func appIcon(_ name: String) -> NSImage? {
    Bundle.appResources.url(forResource: name, withExtension: "svg", subdirectory: "Icons")
        .flatMap(NSImage.init(contentsOf:))
}
