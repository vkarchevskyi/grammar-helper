import Testing
@testable import GrammarCore

@MainActor
private final class FakeDesktop: Desktop {
    var input: FocusedInput? = FocusedInput(processID: 1, bundleID: "app", kind: .text, hasSelection: false)
    var text = "helo wrld"
    var selection = ""
    var clipboard = "old clipboard"
    private var saved = ""

    func focusedInput() async -> FocusedInput? { input }
    func copy() async -> String? {
        guard !selection.isEmpty else { return nil }
        clipboard = selection
        return selection
    }
    func selectAll() async { selection = text }
    func moveToEnd() async { selection = "" }
    func paste(_ new: String) async {
        text = text.replacing(selection, with: new, maxReplacements: 1)
        selection = ""
    }
    func saveClipboard() { saved = clipboard }
    func restoreClipboard() { clipboard = saved }
}

@MainActor
struct TextEditorTests {
    private let desktop = FakeDesktop()
    private var editor: TextEditor { TextEditor(desktop: desktop) }

    @Test func replacesWholeInputAndKeepsClipboard() async throws {
        let captured = try await editor.capture()
        #expect(captured.text == "helo wrld")
        #expect(desktop.selection.isEmpty)
        #expect(desktop.clipboard == "old clipboard")
        try await editor.replace(captured, with: "Hello world")
        #expect(desktop.text == "Hello world")
        #expect(desktop.clipboard == "old clipboard")
    }

    @Test(arguments: [true, nil]) func replacesOnlyTheSelection(reported: Bool?) async throws {
        desktop.selection = "wrld"
        desktop.input?.hasSelection = reported
        let captured = try await editor.capture()
        try await editor.replace(captured, with: "world")
        #expect(desktop.text == "helo world")
    }

    @Test func leavesTextAloneIfUserKeptTyping() async throws {
        let captured = try await editor.capture()
        desktop.text += " and more"
        await #expect(throws: TextEditorError.changed) { try await editor.replace(captured, with: "Hello world") }
        #expect(desktop.text == "helo wrld and more")
        #expect(desktop.selection.isEmpty)
        #expect(desktop.clipboard == "old clipboard")
    }

    @Test func leavesTextAloneIfUserSwitchedApps() async throws {
        let captured = try await editor.capture()
        desktop.input?.processID = 2
        await #expect(throws: TextEditorError.changed) { try await editor.replace(captured, with: "Hello world") }
        #expect(desktop.text == "helo wrld")
    }

    @Test func refusesUnsafeInputs() async {
        let cases: [(String, FocusedInput.Kind, TextEditorError)] = [
            ("app", .password, .password), ("app", .notText, .noInput),
            ("com.apple.finder", .unknown, .noInput), ("com.apple.Terminal", .text, .terminal),
        ]
        for (bundleID, kind, error) in cases {
            desktop.input = FocusedInput(processID: 1, bundleID: bundleID, kind: kind, hasSelection: nil)
            await #expect(throws: error) { try await editor.capture() }
            #expect(desktop.selection.isEmpty)
        }
    }

    @Test func refusesEmptyAndHugeText() async {
        desktop.text = " \n"
        await #expect(throws: TextEditorError.empty) { try await editor.capture() }
        desktop.text = String(repeating: "a", count: TextEditor.maximumLength + 1)
        await #expect(throws: TextEditorError.tooLong) { try await editor.capture() }
    }
}
