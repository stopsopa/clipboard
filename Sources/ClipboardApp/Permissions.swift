import AppKit
import ServiceManagement

@MainActor enum Permissions {
    static var clipboardAllowed: Bool { NSPasteboard.general.accessBehavior == .alwaysAllow }
    static var accessibilityAllowed: Bool { AXIsProcessTrusted() }
    static var loginItemEnabled: Bool { SMAppService.mainApp.status == .enabled }
    /// Screen Recording, used only while the colour picker is open.
    static var screenCaptureAllowed: Bool { CGPreflightScreenCaptureAccess() }

    static func openClipboardSettings() {
        // The app is listed there only after it has read the clipboard once.
        _ = NSPasteboard.general.string(forType: .string)
        open("Privacy_Pasteboard")
    }

    static func openAccessibilitySettings() {
        // Asking adds the app to the list, so the user only has to flip the switch.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        open("Privacy_Accessibility")
    }

    static func openScreenCaptureSettings() {
        // Asking adds the app to the list, so the user only has to flip the switch.
        CGRequestScreenCaptureAccess()
        open("Privacy_ScreenCapture")
    }

    static func openFilesSettings() { open("Privacy_FilesAndFolders") }

    static func openKeyboardSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }

    private static func open(_ anchor: String) {
        NSWorkspace.shared.open(URL(
            string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)")!)
    }
}
