import Carbon.HIToolbox

/// Global hotkeys via Carbon RegisterEventHotKey: works while another app (GFN) is
/// frontmost, consumes the key so the game does not also receive it, and needs no
/// extra permission. Requires a running app event loop (NSApplication.run()).
public final class Hotkeys {
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var nextID: UInt32 = 1

    public init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let me = Unmanaged<Hotkeys>.fromOpaque(userData).takeUnretainedValue()
            me.handlers[hotKeyID.id]?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// - Parameters:
    ///   - keyCode: e.g. `kVK_ANSI_C`
    ///   - modifiers: Carbon flags, e.g. `controlKey | optionKey`
    public func register(keyCode: Int, modifiers: Int, _ handler: @escaping () -> Void) {
        let id = EventHotKeyID(signature: OSType(0x484C_4E4B) /* 'HLNK' */, id: nextID)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return }
        handlers[nextID] = handler
        refs.append(ref)
        nextID += 1
    }

    deinit {
        refs.forEach { UnregisterEventHotKey($0) }
    }
}
