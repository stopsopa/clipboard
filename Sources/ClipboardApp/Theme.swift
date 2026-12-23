import AppKit

/// Look of the whole app, chosen in Settings.
enum Theme: String, Codable, CaseIterable {
    case system, light, dark

    var label: String {
        switch self {
        case .system: "Same as macOS"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// Set on NSApp, so it covers the popup, the preview and Settings at once.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Colours of the popup. The dark ones are taken from Copy 'Em, which this app replaces; the
/// light ones let the translucent macOS background through. They follow the theme by themselves.
enum Palette {
    static let header = color(light: .clear, dark: rgb(34, 33, 30))
    static let list = color(light: .clear, dark: rgb(57, 57, 57))
    static let footer = color(light: .clear, dark: rgb(61, 61, 61))
    static let text = color(light: .labelColor, dark: rgb(239, 239, 239))
    static let icon = color(light: .labelColor, dark: rgb(176, 176, 176))
    /// The link to the homepage in the footer.
    static let githubIcon = color(light: rgb(64, 64, 64), dark: .white)
    /// The "x" of a row while the mouse is elsewhere.
    static let faintIcon = color(light: .black.withAlphaComponent(0.35), dark: rgb(125, 125, 125))
    /// Two thin lines, dark above light, make rows look slightly raised in the dark theme.
    static let separatorTop = color(light: .black.withAlphaComponent(0.15), dark: rgb(26, 26, 26))
    static let separatorBottom = color(light: .clear, dark: rgb(89, 89, 89))
    static let selectionFrame = color(light: .controlAccentColor, dark: rgb(80, 158, 235))
    static let selectionFill = color(light: .controlAccentColor.withAlphaComponent(0.18), dark: .clear)

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }

    private static func color(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}

/// A plain coloured view. Unlike a layer colour it is redrawn when the theme changes.
final class ColorView: NSView {
    private let color: NSColor

    init(_ color: NSColor) {
        self.color = color
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        // Not dirtyRect: it can be larger than the view and would paint over its neighbours.
        bounds.fill(using: .sourceOver)
    }
}
