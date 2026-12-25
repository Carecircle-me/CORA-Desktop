import Foundation

/// Staff-facing product name. CORA Desktop.app sets this in Info.plist.
/// Tests and Freefall.app keep the Freefall fallback.
public enum CoraProduct {
    public static var name: String { isDesktop ? "CORA Desktop" : (bundleName ?? "Freefall") }

    public static var isDesktop: Bool {
        if Bundle.main.bundleIdentifier == "me.carecircle.cora.desktop" { return true }
        if bundleName == "CORA Desktop" { return true }
        if Bundle.main.bundleURL.lastPathComponent == "CORA Desktop.app" { return true }
        let exe = Bundle.main.executableURL?.lastPathComponent
            ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "").lastPathComponent
        return exe == "CORA Desktop"
    }

    private static var bundleName: String? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
    }
}
