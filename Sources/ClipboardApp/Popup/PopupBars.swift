import ClipboardCore
import SwiftUI

/// Popup state that the SwiftUI bars show.
@MainActor final class PopupState: ObservableObject {
    struct Failure {
        let error: TransformFailure
        let itemID: Int64
    }

    @Published var pinned = false
    @Published var searching = false
    @Published var busy = false
    @Published var count = 0
    @Published var selectedMime: String?
    @Published var failure: Failure?
    @Published var notice: String?
}

/// Icon button with a large click area that lights up under the mouse.
struct IconButtonStyle: ButtonStyle {
    static let size: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View { IconButton(configuration: configuration) }

    private struct IconButton: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(hovered ? AnyShapeStyle(.primary) : AnyShapeStyle(Color(nsColor: Palette.icon)))
                .frame(width: IconButtonStyle.size, height: IconButtonStyle.size)
                .background(
                    .primary.opacity(configuration.isPressed ? 0.25 : hovered ? 0.14 : 0),
                    in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
                .pointerStyle(.link)
        }
    }
}

struct TopBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PopupState
    let close: () -> Void
    let pickColor: () -> Void
    let toggleSearch: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button(action: close) { Image(systemName: "xmark.circle.fill") }
                .help("Close")
                .accessibilityLabel("Close")
            Button { state.pinned.toggle() } label: {
                Image(systemName: state.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(state.pinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            }
            .help(state.pinned ? "Unpin" : "Keep this window open")
            .accessibilityLabel(state.pinned ? "Unpin" : "Pin")

            // Scrolls only when needed, because a scroll view can't be used to drag the window.
            ViewThatFits(in: .horizontal) {
                switches
                ScrollView(.horizontal, showsIndicators: false) { switches }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if state.busy { ProgressView().controlSize(.small) }

            Button(action: pickColor) { Image(systemName: "eyedropper") }
                .help("Pick a colour from the screen")
                .accessibilityLabel("Pick a colour from the screen")

            Menu {
                Picker("Shown Items", selection: $model.config.typeFilter) {
                    ForEach(TypeFilter.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: filtering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .foregroundStyle(filtering ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Show: \(model.config.typeFilter.label)")
            .accessibilityLabel("Shown items")

            Menu {
                Picker("Sort Order", selection: $model.config.sort) {
                    ForEach(SortOrder.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("Reverse Order", isOn: $model.config.sortReversed)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Sort: \(model.config.sort.label)")
            .accessibilityLabel("Sort order")

            Button(action: toggleSearch) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(state.searching ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            }
            .help("Search (\(model.config.searchShortcut.label))")
            .accessibilityLabel("Search")
        }
        .buttonStyle(IconButtonStyle())
        .menuStyle(.button)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Behind the buttons: on top of them it would turn a slightly moved click into a drag.
        .background(Color(nsColor: Palette.header).contentShape(Rectangle()).gesture(WindowDragGesture()))
    }

    /// Some kinds of items are hidden, the icon of the menu shows it.
    private var filtering: Bool { model.config.typeFilter != .all }

    private var switches: some View {
        HStack(spacing: 14) {
            ForEach($model.config.transformers) { $transformer in
                TransformerSwitch(
                    transformer: $transformer,
                    applies: state.selectedMime.map(transformer.accepts) ?? true,
                    failed: state.failure?.error.transformerID == transformer.id)
            }
        }
        .fixedSize()
    }
}

private struct TransformerSwitch: View {
    @Binding var transformer: Transformer
    let applies: Bool
    let failed: Bool

    var body: some View {
        Toggle(isOn: $transformer.enabled) {
            HStack(spacing: 4) {
                if failed {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                }
                Text(transformer.label.isEmpty ? "Untitled" : transformer.label).lineLimit(1)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .pointerStyle(.link)
        .opacity(applies ? 1 : 0.45)
        .help(help)
    }

    private var help: String {
        let phase = transformer.phase == .paste ? "Runs when pasting from this window" : "Runs when copying"
        return applies ? phase : phase + ". Doesn't apply to the selected item's type."
    }
}

struct FailureBanner: View {
    @ObservedObject var state: PopupState
    let pasteOriginal: (Int64) -> Void
    let details: () -> Void

    var body: some View {
        if let failure = state.failure {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("\(failure.error.label): \(failure.error.reason)", systemImage: "xmark.octagon.fill")
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    Spacer()
                    Button("Paste original") { pasteOriginal(failure.itemID) }
                    Button("Details", action: details)
                    Button("Dismiss") { state.failure = nil }
                }
                .pointerStyle(.link)
                Text(failure.error.stderr.isEmpty ? "Nothing was pasted." : failure.error.stderr)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .controlSize(.small)
            .padding(10)
            .background(.red.opacity(0.22))
        }
    }
}

struct BottomBar: View {
    /// Written into Info.plist by scripts/build-app.sh: the version in released builds,
    /// else the beginning of the commit hash.
    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "ClipboardVersionLabel") as? String ?? "dev"

    private static let homepage = URL(string: "https://github.com/stopsopa/clipboard")!
    /// Copied into the app by scripts/build-app.sh. As a template it takes the colour given to it.
    /// A build without the file (swift run) shows a dashed square instead.
    private static let githubIcon: NSImage = {
        let image = Bundle.main.url(forResource: "GithubIcon", withExtension: "svg")
            .flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "questionmark.square.dashed", accessibilityDescription: nil)
            ?? NSImage()
        image.size = NSSize(width: 14, height: 14)
        image.isTemplate = true
        return image
    }()

    @ObservedObject var model: AppModel
    @ObservedObject var state: PopupState
    let openSettings: () -> Void

    var body: some View {
        HStack {
            // Quit is in Settings > General, reachable from here even when a menu bar manager hides
            // the icon in the menu bar.
            Button(action: openSettings) {
                Image(systemName: "gearshape.fill").font(.system(size: 14))
            }
            // Same style and padding as the close button above, so both share one vertical axis.
            .buttonStyle(IconButtonStyle())
            .fixedSize()
            .help("Settings")
            .accessibilityLabel("Settings")
            Button { NSWorkspace.shared.open(Self.homepage) } label: {
                HStack(spacing: 4) {
                    Image(nsImage: Self.githubIcon)
                    Text("GitHub")
                }
                .foregroundStyle(Color(nsColor: Palette.githubIcon))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .fixedSize()
            .help("Open the homepage: \(Self.homepage.absoluteString)")
            .accessibilityLabel("GitHub homepage")
            Text(Self.version).foregroundStyle(.secondary).fixedSize()
            if let message = model.databaseError ?? model.settingsError ?? state.notice ?? model.captureNotice {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .help(message)
            }
            Spacer()
            Text(state.count == 1 ? "1 item" : "\(state.count) items").foregroundStyle(.secondary)
        }
        .font(.system(size: 11))
        .padding(.leading, 6)
        .padding(.trailing, ResizeGrip.size + 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: Palette.footer))
    }
}
