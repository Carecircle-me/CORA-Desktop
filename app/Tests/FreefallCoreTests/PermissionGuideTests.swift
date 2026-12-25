import CoreGraphics
import Testing
@testable import FreefallCore

@Test func permissionGuideCopyNamesTheAppAndTheSwitch() {
    let screen = PermissionGuide.script(pane: "Privacy_ScreenCapture", appName: "CORA Desktop")
    #expect(screen?.title == "Turn on CORA Desktop")
    #expect(screen?.steps.contains(where: { $0.contains("Screen & System Audio Recording") }) == true)
    #expect(screen?.steps.contains(where: { $0.contains("Turn the switch on") }) == true)
    #expect(PermissionGuide.script(pane: "Privacy_Accessibility", appName: "CORA Desktop")?.steps.first?.contains("Accessibility") == true)
    #expect(PermissionGuide.script(pane: "Privacy_Microphone", appName: "CORA Desktop") != nil)
    #expect(PermissionGuide.script(pane: "Privacy_Camera", appName: "CORA Desktop") == nil)
}

@Test func permissionGuideAimsAtTheSwitchOnAKnownRow() {
    let window = CGRect(x: 100, y: 80, width: 760, height: 900)
    let row = CGRect(x: 140, y: 320, width: 680, height: 36)
    let tip = PermissionGuide.tip(window: window, row: row)
    #expect(tip.x == row.maxX - 22)
    #expect(tip.y == row.midY)
}

@Test func permissionGuideFallsBackToTheSwitchColumn() {
    let window = CGRect(x: 100, y: 80, width: 760, height: 900)
    let tip = PermissionGuide.tip(window: window, row: nil)
    #expect(tip.x == window.maxX - 52)
    #expect(tip.y == window.minY + 280)
}

@Test func permissionGuideCardSitsLeftOfSettingsWhenThereIsRoom() {
    let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
    let window = CGRect(x: 500, y: 80, width: 760, height: 800)
    let tip = CGPoint(x: 1200, y: 360)
    let card = CGSize(width: 280, height: 160)
    let origin = PermissionGuide.cardOrigin(window: window, tip: tip, card: card, screen: screen)
    #expect(origin.x == window.minX - card.width - 16)
    #expect(origin.y == tip.y - card.height / 2)
}
