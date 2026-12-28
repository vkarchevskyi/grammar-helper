/// The input the user is typing in, as seen from outside its app.
public struct FocusedInput: Equatable, Sendable {
    public enum Kind: Sendable { case text, password, notText, unknown }

    public var processID: Int32
    public var bundleID: String?
    public var kind: Kind
    /// nil when the app does not say.
    public var hasSelection: Bool?

    public init(processID: Int32, bundleID: String?, kind: Kind, hasSelection: Bool?) {
        self.processID = processID
        self.bundleID = bundleID
        self.kind = kind
        self.hasSelection = hasSelection
    }
}

/// The keyboard and clipboard actions needed to read and replace text in any app.
@MainActor
public protocol Desktop: AnyObject {
    func focusedInput() async -> FocusedInput?
    /// Presses Copy. Returns nil if nothing was copied.
    func copy() async -> String?
    func selectAll() async
    func moveToEnd() async
    func paste(_ text: String) async
    func saveClipboard()
    func restoreClipboard()
}

public struct CapturedText: Sendable {
    public let text: String
    let input: FocusedInput
    let isWholeInput: Bool
}

public enum TextEditorError: Error, Equatable {
    case noInput, password, terminal, empty, tooLong
    /// The user moved on or kept typing, so replacing the text would lose something.
    case changed
}

/// Reads the selected text, or the whole input if nothing is selected, and later replaces it.
@MainActor
public final class TextEditor {
    public static let maximumLength = 10_000

    /// Select All would grab the whole scrollback here, and Paste would not replace it.
    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
        "com.github.wez.wezterm", "org.alacritty", "dev.warp.Warp-Stable",
    ]
    /// Select All plus Paste in Finder would act on files.
    static let withoutInputs: Set<String> = ["com.apple.finder"]

    private let desktop: Desktop

    public init(desktop: Desktop) { self.desktop = desktop }

    public func capture() async throws -> CapturedText {
        guard let input = await desktop.focusedInput() else { throw TextEditorError.noInput }
        let bundleID = input.bundleID ?? ""
        if Self.terminals.contains(bundleID) { throw TextEditorError.terminal }
        switch input.kind {
        case .password: throw TextEditorError.password
        case .notText: throw TextEditorError.noInput
        case .unknown where Self.withoutInputs.contains(bundleID): throw TextEditorError.noInput
        case .text, .unknown: break
        }

        desktop.saveClipboard()
        defer { desktop.restoreClipboard() }

        // With no selection some editors copy the current line, so only try when there may be one.
        if input.hasSelection != false, let text = await desktop.copy(), !text.isBlank {
            return try checked(CapturedText(text: text, input: input, isWholeInput: false))
        }
        let text = await copyWholeInput()
        guard let text, !text.isBlank else { throw TextEditorError.empty }
        return try checked(CapturedText(text: text, input: input, isWholeInput: true))
    }

    public func replace(_ captured: CapturedText, with text: String) async throws {
        guard let input = await desktop.focusedInput(), input.processID == captured.input.processID,
              input.kind == captured.input.kind else { throw TextEditorError.changed }

        desktop.saveClipboard()
        defer { desktop.restoreClipboard() }

        if captured.isWholeInput { await desktop.selectAll() }
        guard await desktop.copy() == captured.text else {
            if captured.isWholeInput { await desktop.moveToEnd() }
            throw TextEditorError.changed
        }
        await desktop.paste(text)
    }

    private func copyWholeInput() async -> String? {
        await desktop.selectAll()
        let text = await desktop.copy()
        // Don't leave everything selected: the next key the user types would erase it.
        await desktop.moveToEnd()
        return text
    }

    private func checked(_ captured: CapturedText) throws -> CapturedText {
        guard captured.text.count <= Self.maximumLength else { throw TextEditorError.tooLong }
        return captured
    }
}

private extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
