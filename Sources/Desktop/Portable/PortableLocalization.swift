import Foundation

// Portable stand-in for `Sources/Core/AppLocalization.swift` and
// `AppLanguage.swift`, which depend on Apple-only Foundation API
// (`LocalizedStringResource`, `String(localized:)`, Combine).
//
// The SwiftPM desktop build compiles this file instead of those two. Strings
// render in their English source form. A later step can load
// `Resources/Localizable.xcstrings` (plain JSON) to translate literal keys.
public enum AppLocalization {
    static func string(_ value: String) -> String { value }

    static func localizedStringWithFormat(
        _ format: String,
        locale: Locale? = nil,
        _ arguments: CVarArg...
    ) -> String {
        String(format: format, locale: locale ?? effectiveLocale, arguments: arguments)
    }

    /// Language from `LC_ALL` / `LC_MESSAGES` / `LANG` (POSIX) or the
    /// Foundation preferred languages (Windows), e.g. `es_ES.UTF-8` → `es-ES`.
    static let effectiveLanguageIdentifier: String = {
        let env = ProcessInfo.processInfo.environment
        let raw = ["LC_ALL", "LC_MESSAGES", "LANG"]
            .compactMap { env[$0] }
            .first { !$0.isEmpty && $0 != "C" && $0 != "POSIX" }
            ?? Locale.preferredLanguages.first
            ?? "en"
        let trimmed = raw.split(separator: ".").first.map(String.init) ?? raw
        return trimmed.replacingOccurrences(of: "_", with: "-")
    }()

    /// Ordered fallbacks: `zh-Hans-CN` → `zh-Hans-CN, zh-Hans, zh, en`.
    static var effectiveLanguageIdentifiers: [String] {
        var parts = effectiveLanguageIdentifier.split(separator: "-").map(String.init)
        var identifiers: [String] = []
        while !parts.isEmpty {
            identifiers.append(parts.joined(separator: "-"))
            parts.removeLast()
        }
        if !identifiers.contains("en") { identifiers.append("en") }
        return identifiers
    }

    static var effectiveLocale: Locale {
        Locale(identifier: effectiveLanguageIdentifier)
    }

    static func resolveEffectiveLanguageIdentifier(bundle: Bundle = .main) -> String {
        effectiveLanguageIdentifiers.first ?? "en"
    }

    static func resolveEffectiveLocale(bundle: Bundle = .main, regionLocale: Locale = .current) -> Locale {
        effectiveLocale
    }
}
