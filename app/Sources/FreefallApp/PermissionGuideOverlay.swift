import AppKit
import ApplicationServices
import AVFoundation
import FreefallCore
import SwiftUI

/// Skydive-style onboarding guide: a click-through pointer and a card that
/// tell the user which System Settings switch to turn on. The real pointer
/// never moves.
@MainActor
final class PermissionGuideController {
    static let shared = PermissionGuideController()

    private var pane: String?
    private var granted: (() -> Bool)?
    private var timer: Timer?
    private var panel: NSPanel?
    private let model = PermissionGuideModel()

    func follow(pane: String, granted: @escaping () -> Bool) {
        guard PermissionGuide.script(pane: pane, appName: CoraProduct.name) != nil else { return }
        self.pane = pane
        self.granted = granted
        tick()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pane = nil
        granted = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func tick() {
        guard let pane, let granted else { return stop() }
        if granted() { return stop() }
        guard let window = PermissionGuideLocator.settingsWindow() else {
            panel?.orderOut(nil)
            return
        }
        guard let script = PermissionGuide.script(pane: pane, appName: CoraProduct.name) else { return stop() }
        let row = PermissionGuideLocator.row(named: CoraProduct.name)
        let tip = PermissionGuide.tip(window: window, row: row)
        let highlight = PermissionGuide.highlight(window: window, row: row)
        let screen = PermissionGuideLocator.screen(containing: window)
        let card = CGSize(width: 300, height: row == nil ? 168 : 148)
        let cardOrigin = PermissionGuide.cardOrigin(window: window, tip: tip, card: card, screen: screen)
        model.script = script
        model.foundRow = row != nil
        model.tip = tip
        model.highlight = highlight
        model.cardOrigin = cardOrigin
        model.cardSize = card
        model.screen = screen
        show(on: screen)
    }

    private func show(on screen: CGRect) {
        if panel == nil {
            let p = NSPanel(contentRect: screen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.contentView = NSHostingView(rootView: PermissionGuideView(model: model))
            panel = p
        }
        panel?.setFrame(screen, display: true)
        panel?.orderFrontRegardless()
    }
}

@MainActor
final class PermissionGuideModel: ObservableObject {
    @Published var script = PermissionGuide.Script(pane: "", title: "", steps: [])
    @Published var foundRow = false
    @Published var tip = CGPoint.zero
    @Published var highlight = CGRect.zero
    @Published var cardOrigin = CGPoint.zero
    @Published var cardSize = CGSize(width: 300, height: 148)
    @Published var screen = CGRect.zero
}

struct PermissionGuideView: View {
    @ObservedObject var model: PermissionGuideModel
    @ViewState private var fly = false

    var body: some View {
        let localTip = local(model.tip)
        let localCard = local(model.cardOrigin)
        let localHighlight = localRect(model.highlight)
        ZStack(alignment: .topLeading) {
            Color.clear
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.accentColor, lineWidth: 3)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.18)))
                .frame(width: localHighlight.width, height: localHighlight.height)
                .offset(x: localHighlight.minX, y: localHighlight.minY)
            card(script: model.script, foundRow: model.foundRow)
                .frame(width: model.cardSize.width, height: model.cardSize.height, alignment: .topLeading)
                .offset(x: localCard.x, y: localCard.y)
            pointer
                .offset(x: (fly ? localTip.x : localCard.x + model.cardSize.width - 18) - 3,
                        y: (fly ? localTip.y : localCard.y + 18) - 3)
                .animation(.spring(response: 0.7, dampingFraction: 0.82), value: fly)
                .animation(.spring(response: 0.55, dampingFraction: 0.86), value: model.tip)
        }
        .frame(width: model.screen.width, height: model.screen.height)
        .onAppear { fly = true }
        .onChange(of: model.tip) { _, _ in fly = true }
        .allowsHitTesting(false)
    }

    func card(script: PermissionGuide.Script, foundRow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(script.title).font(.system(size: 16, weight: .semibold))
            ForEach(Array(script.steps.enumerated()), id: \.offset) { i, step in
                Text("\(i + 1). \(step)").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
            if !foundRow {
                Text("If \(CoraProduct.name) is missing, scroll the list or drag the app icon into it.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.7), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    }

    var pointer: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.22)).frame(width: 34, height: 34)
            Image(systemName: "cursorarrow.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .shadow(color: .white, radius: 1)
        }
        .frame(width: 36, height: 36)
    }

    /// Global AppKit points to this panel's top-left local points.
    func local(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - model.screen.minX, y: model.screen.maxY - p.y)
    }

    func localRect(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - model.screen.minX, y: model.screen.maxY - r.maxY, width: r.width, height: r.height)
    }
}

enum PermissionGuideLocator {
    static func settingsWindow() -> CGRect? {
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return nil }
        var best: CGRect?
        for w in info {
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            guard owner == "System Settings" || owner == "System Preferences" else { continue }
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0, let box = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let quartz = CGRect(x: box["X"] ?? 0, y: box["Y"] ?? 0, width: box["Width"] ?? 0, height: box["Height"] ?? 0)
            guard quartz.width > 400, quartz.height > 300 else { continue }
            let appKit = appKitRect(fromQuartz: quartz)
            if best == nil || appKit.width * appKit.height > best!.width * best!.height { best = appKit }
        }
        return best
    }

    static func row(named appName: String) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.systempreferences"
        }) else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var match: CGRect?
        walk(root, depth: 0) { el in
            guard match == nil else { return }
            let labels = [string(el, kAXTitleAttribute), string(el, kAXDescriptionAttribute), string(el, kAXValueAttribute)]
            guard labels.contains(where: { $0?.localizedCaseInsensitiveContains(appName) == true }) else { return }
            if let frame = frame(el), frame.width > 8, frame.height > 8 {
                match = appKitRect(fromQuartz: frame)
            }
        }
        return match
    }

    static func screen(containing window: CGRect) -> CGRect {
        let screens = NSScreen.screens.map(\.frame)
        return screens.first(where: { $0.intersects(window) }) ?? NSScreen.main?.frame ?? window
    }

    static func granted(_ pane: String) -> Bool {
        switch pane {
        case "Privacy_ScreenCapture": return CGPreflightScreenCaptureAccess()
        case "Privacy_Accessibility": return AXIsProcessTrusted()
        case "Privacy_Microphone": return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        default: return true
        }
    }

    private static func appKitRect(fromQuartz r: CGRect) -> CGRect {
        let top = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY
            ?? NSScreen.main?.frame.maxY ?? 0
        return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
    }

    private static func walk(_ el: AXUIElement, depth: Int, visit: (AXUIElement) -> Void) {
        guard depth < 14 else { return }
        visit(el)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &value) == .success,
              let kids = value as? [AXUIElement] else { return }
        for kid in kids { walk(kid, depth: depth + 1, visit: visit) }
    }

    private static func string(_ el: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func frame(_ el: AXUIElement) -> CGRect? {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posValue, let sizeValue else { return nil }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: pos, size: size)
    }
}
