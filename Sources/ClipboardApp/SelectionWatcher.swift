import AppKit
import ApplicationServices
import ClipboardCore

/// Experimental and off by default: when a `cpavif_` text is selected in another app, reports
/// its image, so it can be shown without copying.
///
/// macOS has no event "text was selected", so after every release of the mouse button the
/// selected text of the frontmost app is read through Accessibility (the permission the app
/// already has for pasting). Only apps which expose their selection work, for example iTerm2;
/// Electron and Chromium apps mostly don't. Nothing that is read is stored.
@MainActor final class SelectionWatcher {
    private let onImage: (ClipContent, NSPoint) -> Void
    private let queue = DispatchQueue(label: "clipboard.selection", qos: .utility)
    private var monitor: Any?

    init(onImage: @escaping (ClipContent, NSPoint) -> Void) { self.onImage = onImage }

    func setEnabled(_ enabled: Bool) {
        if enabled && monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
                MainActor.assumeIsolated { self?.mouseReleased() }
            }
        } else if !enabled, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func mouseReleased() {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let pid = app.processIdentifier, mouse = NSEvent.mouseLocation
        // The other app needs a moment to update its selection after the click.
        queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let text = Self.selectedText(of: pid), let image = CpavifToken.decode(text) else { return }
            DispatchQueue.main.async { self?.onImage(image, mouse) }
        }
    }

    nonisolated private static func selectedText(of pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        // A hung app must not hold this queue.
        AXUIElementSetMessagingTimeout(app, 0.5)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        var text: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &text) == .success else { return nil }
        return text as? String
    }
}
