#if os(macOS)
import Combine

enum SettingsPage: String, Identifiable {
    case general, menuBar, scroll, keyboard, launcher, notes, shortcuts, permissions, migration, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: localized("通用")
        case .menuBar: localized("菜单栏")
        case .scroll: localized("滚动")
        case .keyboard: localized("键盘")
        case .launcher: localized("启动器")
        case .notes: localized("便签")
        case .shortcuts: localized("快捷键")
        case .permissions: localized("权限")
        case .migration: localized("数据与迁移")
        case .about: localized("关于")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .menuBar: "menubar.rectangle"
        case .scroll: "computermouse"
        case .keyboard: "keyboard"
        case .launcher: "square.grid.2x2"
        case .notes: "note.text"
        case .shortcuts: "command"
        case .permissions: "lock.shield"
        case .migration: "arrow.left.arrow.right"
        case .about: "info.circle"
        }
    }
}

@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var selection: SettingsPage?

    init(_ page: SettingsPage) { selection = page }
}
#endif
