import Foundation

extension Bundle {
    static let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Longterm"

    #if SWIFT_PACKAGE
        static let appResources = Bundle.module
    #else
        static let appResources = Bundle.main
    #endif
}

enum AppLanguage: String {
    case chinese = "zh-Hans"
    case english = "en"

    private static let englishBundle = Bundle.appResources.url(forResource: "en", withExtension: "lproj")
        .flatMap(Bundle.init(url:))

    static var current: Self {
        UserDefaults.standard.string(forKey: "language") == "en" ? .english : .chinese
    }

    func string(_ key: String) -> String {
        guard self == .english else { return key }
        return Self.englishBundle?.localizedString(forKey: key, value: key, table: nil) ?? key
    }
}

func localized(_ key: String) -> String {
    AppLanguage.current.string(key)
}
