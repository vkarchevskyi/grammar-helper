import AppKit
import ApplicationServices
import Carbon.HIToolbox
import GrammarCore

/// Reads and changes text in other apps with the Accessibility API and simulated shortcuts.
@MainActor
final class MacDesktop: Desktop {
    private var savedItems: [NSPasteboardItem]?
    private let pasteboard = NSPasteboard.general

    // MARK: Focus

    func focusedInput() async -> FocusedInput? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        var input = FocusedInput(processID: app.processIdentifier, bundleID: app.bundleIdentifier,
                                 kind: .unknown, hasSelection: nil)
        if IsSecureEventInputEnabled() {
            input.kind = .password
            return input
        }
        guard let element = await focusedElement(of: app) else { return input }

        let role = element.string(kAXRoleAttribute)
        let textRoles = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]
        if element.string(kAXSubroleAttribute) == kAXSecureTextFieldSubrole {
            input.kind = .password
        } else if let role, textRoles.contains(role) || element.canSet(kAXSelectedTextRangeAttribute) {
            input.kind = .text
        } else if let role, ["AXWebArea", kAXGroupRole, kAXUnknownRole].contains(role) {
            input.kind = .unknown // Web apps often report a container, not the input.
        } else {
            input.kind = .notText
        }
        if let range = element.selectedRange { input.hasSelection = range.length > 0 }
        return input
    }

    private func focusedElement(of app: NSRunningApplication) async -> AXUIElement? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        if let element = root.element(kAXFocusedUIElementAttribute) { return element }
        // Electron apps only expose their contents once asked.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        try? await Task.sleep(for: .milliseconds(150))
        return root.element(kAXFocusedUIElementAttribute)
    }

    /// Where to show a panel: just under the caret, or at the mouse if the app does not say.
    func anchorPoint() -> NSPoint {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let element = AXUIElementCreateApplication(app.processIdentifier).element(kAXFocusedUIElementAttribute),
              let caret = element.caretBounds, caret.height > 0, let screen = NSScreen.screens.first
        else { return NSEvent.mouseLocation }
        let point = NSPoint(x: caret.minX, y: screen.frame.maxY - caret.maxY)
        return NSScreen.screens.contains { $0.frame.contains(point) } ? point : NSEvent.mouseLocation
    }

    // MARK: Keyboard

    func copy() async -> String? {
        let before = pasteboard.changeCount
        await press(kVK_ANSI_C, .maskCommand)
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(20))
            if pasteboard.changeCount != before { return pasteboard.string(forType: .string) }
        }
        return nil
    }

    func selectAll() async {
        await press(kVK_ANSI_A, .maskCommand)
        try? await Task.sleep(for: .milliseconds(60))
    }

    func moveToEnd() async {
        await press(kVK_RightArrow, [])
    }

    func paste(_ text: String) async {
        write(text, transient: true)
        await press(kVK_ANSI_V, .maskCommand)
        // The app reads the clipboard some time after the shortcut. Restoring it sooner would paste the old contents.
        try? await Task.sleep(for: .milliseconds(500))
    }

    private func press(_ key: Int, _ flags: CGEventFlags) async {
        await waitForModifiersReleased()
        let source = CGEventSource(stateID: .privateState)
        // With access to chosen apps only, events can't go through the system, just straight to the app.
        let canPostToSystem = CGPreflightPostEventAccess()
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: isDown)
            event?.flags = flags
            if canPostToSystem {
                event?.post(tap: .cghidEventTap)
            } else if let target {
                event?.postToPid(target)
            }
        }
    }

    /// The hotkey's own Control and Option would otherwise mix into the simulated shortcut.
    private func waitForModifiersReleased() async {
        let held: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        for _ in 0..<100 {
            if CGEventSource.flagsState(.hidSystemState).isDisjoint(with: held) { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: Clipboard

    func saveClipboard() {
        savedItems = pasteboard.pasteboardItems?.map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    func restoreClipboard() {
        guard let items = savedItems else { return }
        savedItems = nil
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
    }

    func write(_ text: String, transient: Bool) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Tells clipboard managers not to record it.
        if transient { pasteboard.setString("", forType: .init("org.nspasteboard.TransientType")) }
    }
}

private extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success ? value : nil
    }

    func string(_ attribute: String) -> String? { value(attribute) as? String }

    func element(_ attribute: String) -> AXUIElement? {
        guard let value = value(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func canSet(_ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, attribute as CFString, &settable) == .success && settable.boolValue
    }

    var selectedRange: CFRange? {
        guard let value = value(kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    var caretBounds: CGRect? {
        guard let range = value(kAXSelectedTextRangeAttribute) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            self, kAXBoundsForRangeParameterizedAttribute as CFString, range, &result) == .success,
            let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(result as! AXValue, .cgRect, &rect) ? rect : nil
    }
}
