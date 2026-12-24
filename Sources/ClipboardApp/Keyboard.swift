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

    /// The form used in the settings file, e.g. "cmd+shift+v", read back by `init(text:)`.
    var text: String {
        var parts: [String] = []
        if flags.contains(.control) { parts.append("ctrl") }
        if flags.contains(.option) { parts.append("opt") }
        if flags.contains(.shift) { parts.append("shift") }
        if flags.contains(.command) { parts.append("cmd") }
        return (parts + [KeyboardLayout.plainName(of: keyCode)]).joined(separator: "+")
    }

    /// Nil when the text names no key of the current keyboard layout or an unknown modifier.
    init?(text: String) {
        guard let parts = Self.parts(of: text), let keyCode = KeyboardLayout.keyCode(named: parts.key)
        else { return nil }
        self.init(keyCode: Int(keyCode), modifiers: parts.modifiers)
    }

    /// The modifiers and the name of the key of a text such as "cmd+shift+v", nil when a
    /// modifier is not known. Separate from `init(text:)`, because whether the key exists
    /// depends on the keyboard layout in use, and a settings file must not be an error only
    /// because it was written with another layout.
    static func parts(of text: String) -> (modifiers: NSEvent.ModifierFlags, key: String)? {
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // The key "+" itself: "cmd++" splits into "cmd", "", "".
        if parts.count >= 2, parts[parts.count - 1].isEmpty, parts[parts.count - 2].isEmpty {
            parts.removeLast(2)
            parts.append("+")
        }
        guard let key = parts.popLast(), !key.isEmpty else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for part in parts {
            switch part {
            case "cmd", "command", "⌘": flags.insert(.command)
            case "opt", "option", "alt", "⌥": flags.insert(.option)
            case "ctrl", "control", "⌃": flags.insert(.control)
            case "shift", "⇧": flags.insert(.shift)
            default: return nil
            }
        }
        return (flags, key)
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

    /// Names of keys in the settings file which are not a character.
    private static let plainNames: [Int: String] = [
        kVK_Space: "space", kVK_Return: "return", kVK_Tab: "tab", kVK_Delete: "delete", kVK_Escape: "escape",
        kVK_LeftArrow: "left", kVK_RightArrow: "right", kVK_UpArrow: "up", kVK_DownArrow: "down",
    ]

    /// The key as written in the settings file: "f5", "space", "v", or "key93" when it has no name.
    static func plainName(of keyCode: UInt16) -> String {
        if let name = functionKeys[Int(keyCode)]?.lowercased() ?? plainNames[Int(keyCode)] { return name }
        if let character = character(for: keyCode, command: false)?.lowercased(),
           !character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           self.keyCode(ofCharacter: character) == keyCode { return character }
        return "key\(keyCode)"
    }

    static func keyCode(named name: String) -> UInt16? {
        if let code = functionKeys.first(where: { $0.value.lowercased() == name })?.key
            ?? plainNames.first(where: { $0.value == name })?.key { return UInt16(code) }
        if name.hasPrefix("key"), let code = UInt16(name.dropFirst(3)), code < 128 { return code }
        return keyCode(ofCharacter: name)
    }

    /// The first key of the current layout which types this character.
    private static func keyCode(ofCharacter character: String) -> UInt16? {
        (0..<UInt16(128)).first { self.character(for: $0, command: false)?.lowercased() == character }
    }

    static func name(of keyCode: UInt16) -> String {
        functionKeys[Int(keyCode)] ?? specialKeys[Int(keyCode)]
            ?? character(for: keyCode, command: false)?.uppercased() ?? "Key \(keyCode)"
    }

    /// The key that types "e" (opens the image editor from the history window), on any
    /// layout: on Dvorak the key marked E on a US keyboard types ".".
    static var editKey: Int {
        Int((0..<UInt16(128)).first { character(for: $0, command: false)?.lowercased() == "e" }
            ?? UInt16(kVK_ANSI_E))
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

    // The handler holds a pointer to this object which is not counted, so it must not
    // outlive it. Today there is one HotKey for the whole life of the app.
    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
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
