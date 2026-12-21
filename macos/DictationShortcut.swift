import AppKit
import Carbon

struct DictationShortcut: Codable {
    let keyCode: UInt32
    let modifiers: UInt32
    private let keyName: String

    private static let functionNames: [UInt32: String] = [
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3",
        UInt32(kVK_F4): "F4", UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6",
        UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8", UInt32(kVK_F9): "F9",
        UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15",
        UInt32(kVK_F16): "F16", UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18",
        UInt32(kVK_F19): "F19", UInt32(kVK_F20): "F20"
    ]

    private static let specialKeyNames: [UInt32: String] = [
        UInt32(kVK_Space): "Space", UInt32(kVK_Return): "Return", UInt32(kVK_Tab): "Tab",
        UInt32(kVK_Escape): "Esc", UInt32(kVK_Delete): "Delete", UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓"
    ]

    static let presets = [
        DictationShortcut(keyCode: UInt32(kVK_F8), modifiers: 0, keyName: "F8"),
        DictationShortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), keyName: "Space"),
        DictationShortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), keyName: "Space")
    ]

    var label: String {
        var symbols = ""
        if modifiers & UInt32(controlKey) != 0 { symbols += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { symbols += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { symbols += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { symbols += "⌘" }
        return symbols + keyName
    }

    func matches(_ other: Self) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    private init(keyCode: UInt32, modifiers: UInt32, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }

    init?(event: NSEvent) {
        let code = UInt32(event.keyCode)
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }

        if let functionName = Self.functionNames[code] {
            self.init(keyCode: code, modifiers: modifiers, keyName: functionName)
            return
        }

        guard modifiers & UInt32(controlKey | optionKey | cmdKey) != 0 else { return nil }
        if let keyName = Self.specialKeyNames[code] {
            self.init(keyCode: code, modifiers: modifiers, keyName: keyName)
            return
        }
        guard let characters = event.charactersIgnoringModifiers,
              characters.count == 1,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        self.init(keyCode: code, modifiers: modifiers, keyName: characters.uppercased())
    }
}

final class GlobalShortcut {
    private static let signature: OSType = 0x444B5456
    private var handler: EventHandlerRef?
    private var shortcut: EventHotKeyRef?
    private let action: (Bool) -> Void

    init(action: @escaping (Bool) -> Void) {
        self.action = action
    }

    func install(_ selection: DictationShortcut) -> Bool {
        if shortcut != nil { return true }
        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let target = GetApplicationEventTarget()
        let status = InstallEventHandler(target, { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(
                event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
            ) == noErr, identifier.signature == GlobalShortcut.signature, identifier.id == 1 else {
                return OSStatus(eventNotHandledErr)
            }
            let instance = Unmanaged<GlobalShortcut>.fromOpaque(data).takeUnretainedValue()
            instance.action(GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }

        let result = RegisterEventHotKey(
            selection.keyCode, selection.modifiers, EventHotKeyID(signature: Self.signature, id: 1),
            target, OptionBits(kEventHotKeyExclusive), &shortcut
        )
        if result != noErr { uninstall() }
        return result == noErr
    }

    func uninstall() {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        if let handler { RemoveEventHandler(handler) }
        shortcut = nil
        handler = nil
    }

    deinit { uninstall() }
}
