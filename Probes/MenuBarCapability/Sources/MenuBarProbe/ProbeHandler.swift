#if os(macOS)
import ProbeRules

@MainActor
final class ProbeHandler {
    private let reader = MenuBarReader()
    private var session = ProbeSession()

    func inspect(movingID: UInt32?, anchorID: UInt32?) -> String {
        describe(reader.read(movingID: movingID, anchorID: anchorID))
    }

    func check(_ action: ProbeSession.Check, movingID: UInt32?, anchorID: UInt32?) -> String {
        let reading = reader.read(movingID: movingID, anchorID: anchorID)
        let result = session.check(action, pair: reading.fixtures)
        let message = switch result {
        case .startRecorded: "已记录初始顺序。按住 ⌘ 把 M0A 拖到 M0B 另一侧。"
        case .moveVerified: "已核验移动。按住 ⌘ 把 M0A 拖回原来一侧，再核对恢复。"
        case .restorationVerified: "已核验恢复：两项的相对顺序与起点一致。"
        case .unreadable: "无法读取同屏探针。确认 M0A 与 M0B 都可见后重试。"
        case .wrongStep: "请按记录起点、核对移动、核对恢复的顺序操作。"
        case .sameOrder: "尚未跨过锚点，未确认移动。"
        case .differentOrder: "尚未恢复初始顺序。"
        case .invalidated: "探针身份或显示器已变化。请结束本次验证并重新记录。"
        }
        return "\(message)\n\(describe(reading))"
    }

    func inspectPrivateInventory(movingID: UInt32?, anchorID: UInt32?) -> String {
        reader.readPrivateInventory(movingID: movingID, anchorID: anchorID)
    }

    func invalidate() {
        session.invalidate()
    }

    private func describe(_ reading: MenuBarReader.Reading) -> String {
        guard reading.windowListAvailable else { return "CoreGraphics 窗口列表不可用。" }
        let candidates = "显示器 \(reading.screenCount) 台。公开窗口列表的状态层候选 \(reading.candidateCount) 项。"
        guard reading.fixtures != nil else { return "\(candidates) 未匹配有效同屏探针对。" }
        let layerStatus = reading.candidatesContainBothFixtures ? "候选命中 2/2。" : "候选未包含完整探针对。"
        let notch = reading.fixtureDisplayHasNotch == true ? "探针屏幕有顶部安全区。" : "探针屏幕无顶部安全区。"
        return "\(candidates) 已按窗口 ID 核对两探针。\(layerStatus)\(notch)"
    }
}
#endif
