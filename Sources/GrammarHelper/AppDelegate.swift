import AppKit
import Carbon.HIToolbox
import GrammarCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let desktop = MacDesktop()
    private lazy var editor = TextEditor(desktop: desktop)
    private let bubble = StatusBubble()
    private let picker = StylePicker()
    private var provider = Settings.makeProvider()
    private var statusItem: NSStatusItem?
    private var isBusy = false
    private var hotKeysWork = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "text.badge.checkmark", accessibilityDescription: "Grammar Helper")
        item.menu = NSMenu()
        item.menu?.delegate = self
        statusItem = item

        let grammar = HotKeys.register(key: kVK_ANSI_G, modifiers: controlKey | optionKey) { [weak self] in self?.start(.grammar) }
        let style = HotKeys.register(key: kVK_ANSI_S, modifiers: controlKey | optionKey) { [weak self] in self?.start(nil) }
        hotKeysWork = grammar && style

        Task { await provider.warmUp() }
        if !ControlAccess.isGranted { Task { ControlAccess.askUser() } }
    }

    // MARK: Rewriting

    /// Rewrites the current input. With no style, asks for one first.
    private func start(_ style: RewriteStyle?) {
        guard !isBusy else { return NSSound.beep() }
        guard ControlAccess.isGranted else { return ControlAccess.askUser() }
        let app = NSWorkspace.shared.frontmostApplication
        guard ControlAccess.isGranted(for: app?.bundleIdentifier) else {
            return bubble.showMessage("Allow \(app?.localizedName ?? "this app") for Grammar Helper in System Settings",
                                      symbol: "lock", at: NSEvent.mouseLocation)
        }
        isBusy = true
        Task {
            await run(style)
            isBusy = false
        }
    }

    private func run(_ requested: RewriteStyle?) async {
        let point = desktop.anchorPoint()
        var rewritten: String?
        do {
            let captured = try await editor.capture()
            var style = requested
            if style == nil {
                style = await picker.pick(at: point)
                // Give the keyboard back to the user's app before going on.
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let style else { return }

            bubble.showProgress(style == .grammar ? "Fixing…" : "Rewriting…", at: point)
            let result = try await provider.rewrite(captured.text, style: style)
            guard result != captured.text else {
                return bubble.showMessage("Nothing to change", symbol: "checkmark.circle", at: point)
            }
            rewritten = result
            try await editor.replace(captured, with: result)
            bubble.hide()
        } catch {
            var message = Self.message(for: error)
            if let rewritten, error as? TextEditorError == .changed {
                desktop.write(rewritten, transient: false)
                message = "The text changed. The new version is on your clipboard"
            }
            bubble.showMessage(message, symbol: "exclamationmark.triangle", at: point)
        }
    }

    private static func message(for error: Error) -> String {
        switch error as? TextEditorError {
        case .noInput: "Click into a text input first"
        case .password: "Password inputs are skipped"
        case .terminal: "Terminals aren't supported"
        case .empty: "There is no text to rewrite"
        case .tooLong: "The text is too long. Select a part of it"
        case .changed: "The text changed, so it was left alone"
        case nil: error.localizedDescription
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let access = ControlAccess.isGranted ? "Choose Allowed Apps…" : "Allow Editing in Other Apps…"
        menu.addItem(item(access, #selector(openPermission)))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Fix Grammar: ⌃⌥G", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Change Style: ⌃⌥S", action: nil, keyEquivalent: "")
        if !hotKeysWork { menu.addItem(withTitle: "Another app uses one of these shortcuts", action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        for kind in ProviderKind.allCases {
            let entry = item(kind.title, #selector(chooseProvider))
            entry.representedObject = kind.rawValue
            entry.state = Settings.provider == kind ? .on : .off
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let fast = item("Grok Fast Mode", #selector(toggleFast))
        fast.state = Settings.grokFast ? .on : .off
        menu.addItem(fast)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Grammar Helper", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openPermission() { ControlAccess.askUser() }

    @objc private func chooseProvider(_ sender: NSMenuItem) {
        guard let kind = (sender.representedObject as? String).flatMap(ProviderKind.init) else { return }
        Settings.provider = kind
        reloadProvider()
    }

    @objc private func toggleFast() {
        Settings.grokFast.toggle()
        reloadProvider()
    }

    private func reloadProvider() {
        let old = provider
        provider = Settings.makeProvider()
        Task { [provider] in
            await old.shutDown()
            await provider.warmUp()
        }
    }
}
