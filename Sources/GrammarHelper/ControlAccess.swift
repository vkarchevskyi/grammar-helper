import AppKit
import ApplicationServices

/// The permission to read and change text in other apps.
///
/// From macOS 27.3 it is no longer called Accessibility, macOS shows no prompt for it, and the user can allow
/// either chosen apps or the whole Mac.
@MainActor
enum ControlAccess {
    /// True if at least one app is allowed.
    static var isGranted: Bool { AXIsProcessTrusted() }

    /// Whether this app may control `bundleID`. If the user chose "Ask First" for it, this makes macOS ask.
    static func isGranted(for bundleID: String?) -> Bool {
        guard #available(macOS 27.3, *), let bundleID else { return isGranted }
        return check([kAXTrustedCheckOptionTargetBundleIdentifier as String: bundleID])
    }

    /// Explains what to allow, then opens the right page of System Settings.
    static func askUser() {
        // Also lists this app under Recently Requested in Settings, or shows the prompt on older versions.
        _ = check([:])
        guard #available(macOS 27.3, *) else { return }

        let alert = NSAlert()
        alert.messageText = "Allow Grammar Helper to edit text in other apps"
        alert.informativeText = """
        In System & App Protection Override:

        1. Click + and pick Grammar Helper under Recently Requested. If it isn't there, click Choose App…
        2. Click Choose Apps and select the apps you write in.

        Override System Protections allows every app instead, but also lets Grammar Helper control your whole Mac.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }

    /// Despite its name, this link leads to System & App Protection Override from macOS 27.3.
    private static func openSettings() {
        let link = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    private static func check(_ options: [String: Any]) -> Bool {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        return AXIsProcessTrustedWithOptions(options.merging(prompt) { $1 } as CFDictionary)
    }
}
