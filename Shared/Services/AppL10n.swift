import Foundation

/// Lightweight cross-target localization helper for Main App, Broadcast Extension, Widget Extension, and Live Activity.
/// Displays Simplified Chinese for Chinese locales (`zh*`) and crisp English globally for all other regions.
public enum AppL10n {
    public static var isChinese: Bool {
        if let preferred = Locale.preferredLanguages.first?.lowercased() {
            return preferred.hasPrefix("zh")
        }
        return Locale.current.language.languageCode?.identifier.lowercased().hasPrefix("zh") ?? false
    }
    
    @inline(__always)
    public static func t(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }
}
