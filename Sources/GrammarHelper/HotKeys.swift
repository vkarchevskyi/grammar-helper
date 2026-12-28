import Carbon.HIToolbox

/// System-wide hotkeys. These need no permission, unlike watching the keyboard.
@MainActor
final class HotKeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var handlerInstalled = false

    /// Returns false if another app already owns the shortcut.
    @discardableResult
    static func register(key: Int, modifiers: Int, action: @escaping () -> Void) -> Bool {
        installHandler()
        let id = UInt32(actions.count + 1)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: 0x4752_4D48, id: id),
                                         GetApplicationEventTarget(), 0, &reference)
        actions[id] = action
        return status == noErr
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            MainActor.assumeIsolated { HotKeys.actions[id.id]?() }
            return noErr
        }, 1, &type, nil, nil)
    }
}
