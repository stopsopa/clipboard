import AppKit
import ClipboardCore

/// Records everything that is copied. macOS has no "copied" event, so the pasteboard's
/// change counter is checked several times a second.
@MainActor final class PasteboardMonitor {
    /// Marks content written by this app, so that pasting doesn't record it again.
    nonisolated static let ownContent = NSPasteboard.PasteboardType("com.stopsopa.clipboard.own")

    private let model: AppModel
    private let queue = DispatchQueue(label: "clipboard.capture", qos: .userInitiated)
    private var changeCount = NSPasteboard.general.changeCount
    private var timer: Timer?

    init(model: AppModel) { self.model = model }

    func start() {
        let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func check() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != changeCount else { return }
        changeCount = pasteboard.changeCount
        guard let store = model.store,
              pasteboard.types?.contains(Self.ownContent) != true,
              !TypeDetector.isConfidential(pasteboard),
              let raw = TypeDetector.read(pasteboard) else { return }

        // SQLite would keep writing to a deleted file without any error.
        guard FileManager.default.fileExists(atPath: store.path) else {
            model.databaseFailed(StoreError.fileMissing(store.path))
            return
        }

        let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let pipeline = model.pipeline, limit = model.config.itemLimit
        queue.async { [weak self] in
            guard var content = TypeDetector.resolve(raw) else { return }
            // A copied "cpavif_..." text arrives here already as the image it stands for.
            let fromToken: ClipContent? = if case .text = raw, !content.isText { content } else { nil }
            var failure: TransformFailure?
            do {
                content = try pipeline.run(content, phase: .copy, sourceApp: source)
            } catch {
                failure = error as? TransformFailure
            }
            let result = Result {
                // The text of an image which is in the history already: that item goes to the
                // top, instead of a second copy of the image.
                if let fromToken, let known = try store.useExisting(tokenImage: fromToken) { return known }
                return try store.add(
                    content, sourceApp: source, transformError: failure?.localizedDescription, limit: limit)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if let failure { self.model.record(failure, unseen: true) }
                if case .failure(let error) = result, self.model.store === store {
                    self.model.databaseFailed(error)
                }
                if let fromToken, case .success = result { self.model.onTokenCopied?(fromToken) }
                self.model.onHistoryChange?()
            }
        }
    }
}
