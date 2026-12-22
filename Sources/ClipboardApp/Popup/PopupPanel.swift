import AppKit

/// A floating window that takes the keyboard without activating the app, so the app the
/// user was working in stays frontmost and receives the paste.
final class PopupPanel: NSPanel {
    /// Returns true when the key was handled.
    var onKey: ((NSEvent) -> Bool)?

    init(content: NSView, resizable: Bool) {
        super.init(
            contentRect: .zero,
            styleMask: resizable ? [.borderless, .nonactivatingPanel, .resizable]
                : [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor.gray.withAlphaComponent(0.5).cgColor
        contentView = background

        let backdrop = ColorView(Palette.list)
        backdrop.frame = background.bounds
        backdrop.autoresizingMask = [.width, .height]
        background.addSubview(backdrop)

        content.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: background.topAnchor),
            content.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
        ])
    }

    override var canBecomeKey: Bool { onKey != nil }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, onKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }
}
