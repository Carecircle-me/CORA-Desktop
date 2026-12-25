import CoreGraphics
import Foundation

/// Onboarding and Settings: when a macOS privacy pane is open, the guide
/// points at this app's switch and says what to turn on. Pure copy and
/// placement; the overlay lives in the app.
public enum PermissionGuide {
    public struct Script: Equatable, Sendable {
        public let pane: String
        public let title: String
        public let steps: [String]

        public init(pane: String, title: String, steps: [String]) {
            self.pane = pane
            self.title = title
            self.steps = steps
        }
    }

    public static func script(pane: String, appName: String) -> Script? {
        switch pane {
        case "Privacy_Accessibility":
            return Script(
                pane: pane,
                title: "Turn on \(appName)",
                steps: [
                    "System Settings is open on \(ControlPermission.page()).",
                    "Find \(appName) in the list.",
                    "Turn the switch on. If macOS asks, confirm with your password or Touch ID.",
                ]
            )
        case "Privacy_ScreenCapture":
            return Script(
                pane: pane,
                title: "Turn on \(appName)",
                steps: [
                    "System Settings is open on Screen & System Audio Recording.",
                    "Find \(appName) in the list.",
                    "Turn the switch on. If macOS asks to quit and reopen, allow it.",
                ]
            )
        case "Privacy_Microphone":
            return Script(
                pane: pane,
                title: "Turn on \(appName)",
                steps: [
                    "System Settings is open on Microphone.",
                    "Find \(appName) in the list.",
                    "Turn the switch on.",
                ]
            )
        default:
            return nil
        }
    }

    /// The row to outline, or the switch column when the app row is not readable yet.
    public static func highlight(window: CGRect, row: CGRect?) -> CGRect {
        if let row, row.width > 8, row.height > 8 {
            return row.insetBy(dx: -6, dy: -4)
        }
        let tip = tip(window: window, row: nil)
        return CGRect(x: tip.x - 28, y: tip.y - 16, width: 56, height: 32)
    }

    /// Pointer hotspot in the same global points as `window` and `row`.
    /// A known row aims at its switch. Otherwise aim at the switch column.
    public static func tip(window: CGRect, row: CGRect?) -> CGPoint {
        if let row, row.width > 8, row.height > 8 {
            return CGPoint(x: row.maxX - 22, y: row.midY)
        }
        return CGPoint(x: window.maxX - 52, y: window.minY + min(window.height * 0.42, 280))
    }

    /// Card sits beside the Settings window when there is room, else inside
    /// the screen above or below the pointer.
    public static func cardOrigin(window: CGRect, tip: CGPoint, card: CGSize, screen: CGRect) -> CGPoint {
        let gap: CGFloat = 16
        let left = window.minX - card.width - gap
        if left >= screen.minX + 8 {
            let y = clamp(tip.y - card.height / 2, screen.minY + 8, screen.maxY - card.height - 8)
            return CGPoint(x: left, y: y)
        }
        let right = window.maxX + gap
        if right + card.width <= screen.maxX - 8 {
            let y = clamp(tip.y - card.height / 2, screen.minY + 8, screen.maxY - card.height - 8)
            return CGPoint(x: right, y: y)
        }
        let x = clamp(tip.x - card.width / 2, screen.minX + 8, screen.maxX - card.width - 8)
        let above = tip.y - card.height - 28
        if above >= screen.minY + 8 { return CGPoint(x: x, y: above) }
        return CGPoint(x: x, y: clamp(tip.y + 28, screen.minY + 8, screen.maxY - card.height - 8))
    }

    private static func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        min(max(v, lo), max(lo, hi))
    }
}
