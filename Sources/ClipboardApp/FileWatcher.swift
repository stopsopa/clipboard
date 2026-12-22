import Foundation

/// Tells when a file was changed, created, replaced or removed, without polling.
///
/// Two kernel event sources are needed, because editors save in two ways:
/// - writing into the existing file: seen on the file itself
/// - writing a new file and renaming it over the old one (vim, VS Code, atomic writes of
///   this app): the old file is gone with its event source, so the folder is watched too,
///   and the source of the file is attached again after every event
/// Several events of one save are reported once, a moment after the last of them.
@MainActor final class FileWatcher {
    private let path: String
    private let onChange: () -> Void
    private var folder: DispatchSourceFileSystemObject?
    private var file: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init(path: String, onChange: @escaping () -> Void) {
        self.path = path
        self.onChange = onChange
    }

    var isRunning: Bool { folder != nil }

    /// False when the folder of the file can't be opened.
    @discardableResult
    func start() -> Bool {
        stop()
        folder = source(for: (path as NSString).deletingLastPathComponent, events: .write)
        attachFile()
        return folder != nil
    }

    func stop() {
        pending?.cancel()
        pending = nil
        folder?.cancel()
        folder = nil
        file?.cancel()
        file = nil
    }

    private func attachFile() {
        file?.cancel()
        file = source(for: path, events: [.write, .extend, .delete, .rename])
    }

    private func source(
        for path: String, events: DispatchSource.FileSystemEvent
    ) -> DispatchSourceFileSystemObject? {
        // O_EVTONLY: the descriptor is only for events, it doesn't keep a volume from unmounting.
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.changed() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isRunning else { return }
                // The file may be a new one now, the old source would stay silent for good.
                self.attachFile()
                self.onChange()
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }
}
