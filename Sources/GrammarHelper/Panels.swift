import AppKit
import GrammarCore
import SwiftUI

/// A floating panel that never activates this app, so the user's input keeps its place.
final class FloatingPanel: NSPanel {
    private let acceptsKeys: Bool
    var onKey: ((NSEvent) -> Bool)?
    var onResign: (() -> Void)?

    init(acceptsKeys: Bool) {
        self.acceptsKeys = acceptsKeys
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        ignoresMouseEvents = !acceptsKeys
    }

    override var canBecomeKey: Bool { acceptsKeys }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }

    func show(_ view: some View, below point: NSPoint) {
        let host = NSHostingView(rootView: view)
        contentView = host
        let size = host.fittingSize
        var origin = NSPoint(x: point.x, y: point.y - size.height - 8)
        if let area = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame {
            if origin.y < area.minY { origin.y = point.y + 28 }
            origin.x = min(max(origin.x, area.minX + 8), area.maxX - size.width - 8)
            origin.y = min(max(origin.y, area.minY + 8), area.maxY - size.height - 8)
        }
        setFrame(NSRect(origin: origin, size: size), display: true)
        if acceptsKeys { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
    }
}

/// Small status bubble: progress, then a result or an error.
@MainActor
final class StatusBubble {
    private let panel = FloatingPanel(acceptsKeys: false)
    private var hiding: Task<Void, Never>?

    func showProgress(_ text: String, at point: NSPoint) {
        hiding?.cancel()
        panel.show(BubbleView(text: text, symbol: nil), below: point)
    }

    func showMessage(_ text: String, symbol: String, at point: NSPoint) {
        hiding?.cancel()
        panel.show(BubbleView(text: text, symbol: symbol), below: point)
        hiding = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { hide() }
        }
    }

    func hide() { panel.orderOut(nil) }
}

private struct BubbleView: View {
    let text: String
    let symbol: String?

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol) } else { ProgressView().controlSize(.small) }
            Text(text).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
    }
}

/// The style overlay. Pick with the mouse, a number key, or the arrows and Return.
@MainActor
final class StylePicker {
    private let panel = FloatingPanel(acceptsKeys: true)
    private let selection = Selection()
    private var completion: CheckedContinuation<RewriteStyle?, Never>?

    @Observable final class Selection { var index = 0 }

    func pick(at point: NSPoint) async -> RewriteStyle? {
        selection.index = 0
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.onResign = { [weak self] in self?.finish(nil) }
        return await withCheckedContinuation { continuation in
            completion = continuation
            panel.show(StyleList(selection: selection) { [weak self] in self?.finish($0) }, below: point)
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let styles = RewriteStyle.overlayStyles
        switch event.keyCode {
        case 53: finish(nil)
        case 36, 76: finish(styles[selection.index])
        case 125: selection.index = (selection.index + 1) % styles.count
        case 126: selection.index = (selection.index + styles.count - 1) % styles.count
        default:
            guard let number = Int(event.charactersIgnoringModifiers ?? ""), styles.indices.contains(number - 1)
            else { return false }
            finish(styles[number - 1])
        }
        return true
    }

    private func finish(_ style: RewriteStyle?) {
        guard let completion else { return }
        self.completion = nil
        panel.orderOut(nil)
        completion.resume(returning: style)
    }
}

private struct StyleList: View {
    let selection: StylePicker.Selection
    let choose: (RewriteStyle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(RewriteStyle.overlayStyles.enumerated()), id: \.element) { index, style in
                Button { choose(style) } label: {
                    HStack {
                        Text(style.title)
                        Spacer()
                        Text("\(index + 1)").foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(selection.index == index ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .onHover { if $0 { selection.index = index } }
            }
        }
        .padding(6)
        .frame(width: 190)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
    }
}
