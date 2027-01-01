#if os(macOS)
import Foundation
import MacToolsCore

/// Resolves text from the installed app's string catalogs.
func localized(_ key: String, _ arguments: CVarArg...) -> String {
    let text = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !arguments.isEmpty else { return text }
    return String(format: text, locale: .current, arguments: arguments)
}

extension Shortcut {
    var displayDescription: String {
        let label: String
        if keyCode == 49 {
            label = localized("空格")
        } else if keyLabel == "键\(keyCode)" || keyLabel == "键 \(keyCode)" {
            label = localized("键 %@", keyCode.formatted())
        } else {
            return description
        }
        return String(description.dropLast(keyLabel.count)) + label
    }
}
#endif
