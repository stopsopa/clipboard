import AppKit
import Carbon.HIToolbox

/// A key combination chosen in Settings.
struct Shortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt

    static let relevant: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = UInt16(keyCode)
        self.modifiers = modifiers.intersection(Self.relevant).rawValue
    }

    init(event: NSEvent) {
        self.init(keyCode: Int(event.keyCode), modifiers: event.modifierFlags)
    }

    var flags: NSEvent.ModifierFlags { .init(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var result = 0
        if flags.contains(.command) { result |= cmdKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.control) { result |= controlKey }
        if flags.contains(.shift) { result |= shiftKey }
        return UInt32(result)
    }

    var label: String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text + KeyboardLayout.name(of: keyCode)
    }

    /// Function keys work alone; anything else needs a modifier to not block typing.
    var isUsable: Bool {
        !flags.intersection([.command, .option, .control]).isEmpty
            || KeyboardLayout.functionKeys[Int(keyCode)] != nil
    }
}

enum KeyboardLayout {
    static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
    ]

    static func name(of keyCode: UInt16) -> String {
        functionKeys[Int(keyCode)] ?? specialKeys[Int(keyCode)]
            ?? character(for: keyCode, command: false)?.uppercased() ?? "Key \(keyCode)"
    }

    /// The key that types "v" while ⌘ is held. It differs on layouts such as Dvorak.
    static var pasteKey: CGKeyCode {
        (0..<128).first { character(for: $0, command: true) == "v" } ?? CGKeyCode(kVK_ANSI_V)
    }

    private static func character(for keyCode: UInt16, command: Bool) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { buffer in
            UCKeyTranslate(
                buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress!, keyCode,
                UInt16(kUCKeyActionDisplay), command ? UInt32(cmdKey >> 8) & 0xff : 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeys, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}

/// One system-wide shortcut. Uses Carbon because it needs no permission.
@MainActor final class HotKey {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            let hotKey = Unmanaged<HotKey>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Returns a message when the shortcut may not work.
    func register(_ shortcut: Shortcut) -> String? {
        unregister()
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), shortcut.carbonModifiers,
            EventHotKeyID(signature: 0x434C_4950, id: 1), GetApplicationEventTarget(), 0, &reference)
        if status != noErr {
            return "\(shortcut.label) could not be registered (error \(status)). Choose another shortcut."
        }
        if Self.isUsedBySystem(shortcut) {
            return "\(shortcut.label) is also a macOS shortcut. Turn that one off in Keyboard settings."
        }
        return nil
    }

    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
    }

    private static func isUsedBySystem(_ shortcut: Shortcut) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains { key in
            key[kHISymbolicHotKeyEnabled] as? Bool == true
                && key[kHISymbolicHotKeyCode] as? Int == Int(shortcut.keyCode)
                && (key[kHISymbolicHotKeyModifiers] as? Int ?? 0) & 0x1f00 == Int(shortcut.carbonModifiers)
        }
    }
}
