#if os(macOS)
import Foundation

/// Resolves text from the installed app's string catalogs.
func localized(_ key: String, _ arguments: CVarArg...) -> String {
    let text = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !arguments.isEmpty else { return text }
    return String(format: text, locale: .current, arguments: arguments)
}
#endif
