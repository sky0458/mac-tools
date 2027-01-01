#if os(macOS)
import Foundation

/// Resolves text from the app bundle for both AppKit and SwiftUI.
func localized(_ key: String, _ arguments: CVarArg...) -> String {
    let text = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !arguments.isEmpty else { return text }
    return String(format: text, locale: .current, arguments: arguments)
}
#endif
