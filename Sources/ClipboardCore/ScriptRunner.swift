import Foundation

/// Why a script did not produce usable output.
public struct ScriptFailure: Error, Equatable, Sendable {
    public let reason: String
    public let exitCode: Int32?
    public let stderr: String
}

/// Runs one script: content on stdin, result on stdout.
public enum ScriptRunner {
    public static let defaultPath =
        "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    private static let maxOutput = 200 * 1024 * 1024
    private static let maxStderr = 64 * 1024

    /// Blocks until the script ends or `timeout` seconds pass, so call it off the main thread.
    public static func run(
        script: String, input: Data, environment: [String: String], timeout: Double
    ) throws -> Data {
        let path = (script as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw ScriptFailure(reason: "script not found: \(path)", exitCode: nil, stderr: "")
        }

        let process = Process()
        if runsDirectly(path) {
            process.executableURL = URL(fileURLWithPath: path)
        } else {
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [path]
        }
        process.currentDirectoryURL = URL(fileURLWithPath: path).deletingLastPathComponent()
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            throw ScriptFailure(
                reason: "cannot start: \(error.localizedDescription)", exitCode: nil, stderr: "")
        }

        // All three pipes are served at once; otherwise a full pipe would block the script.
        let output = Collector(limit: maxOutput), errors = Collector(limit: maxStderr)
        let readers = DispatchGroup()
        Thread.detachNewThread { feed(input, to: stdin.fileHandleForWriting) }
        for (pipe, collector, closesWhenFull) in [(stdout, output, true), (stderr, errors, false)] {
            readers.enter()
            Thread.detachNewThread {
                drain(pipe.fileHandleForReading, into: collector, stopWhenFull: closesWhenFull)
                readers.leave()
            }
        }

        let deadline = DispatchTime.now() + timeout
        let timedOut = exited.wait(timeout: deadline) == .timedOut
            // A background child can keep stdout open after the script itself has ended.
            || readers.wait(timeout: max(deadline, .now() + 0.2)) == .timedOut
        if timedOut {
            kill(process)
            throw ScriptFailure(
                reason: "timed out after \(timeout.formatted()) s", exitCode: nil, stderr: errors.text)
        }
        if output.overflowed {
            throw ScriptFailure(reason: "output is too large", exitCode: nil, stderr: errors.text)
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let code = process.terminationStatus
            let reason = process.terminationReason == .exit
                ? "exit code \(code)" : "killed by signal \(code)"
            throw ScriptFailure(reason: reason, exitCode: code, stderr: errors.text)
        }
        return output.data
    }

    /// Executable files with a shebang, and binaries, run directly. Anything else goes to bash.
    private static func runsDirectly(_ path: String) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path),
              let file = FileHandle(forReadingAtPath: path),
              let head = try? file.read(upToCount: 4) else { return false }
        let machO: [[UInt8]] = [[0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe]]
        return head.starts(with: Data("#!".utf8)) || machO.contains(Array(head))
    }

    private static func feed(_ input: Data, to handle: FileHandle) {
        let fd = handle.fileDescriptor
        // Without this, a script that ignores stdin would kill the app with SIGPIPE.
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        input.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, min(buffer.count - offset, 65536))
                if written < 0 && errno == EINTR { continue }
                if written <= 0 { break }
                offset += written
            }
        }
        try? handle.close()
    }

    private static func drain(_ handle: FileHandle, into collector: Collector, stopWhenFull: Bool) {
        while let chunk = try? handle.read(upToCount: 65536), !chunk.isEmpty {
            if !collector.append(chunk) && stopWhenFull { break }
        }
        try? handle.close()
    }

    private static func kill(_ process: Process) {
        let pid = process.processIdentifier
        // Include the script's children when it has its own process group.
        let target = getpgid(pid) == pid ? -pid : pid
        Darwin.kill(target, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            if process.isRunning { Darwin.kill(target, SIGKILL) }
        }
    }
}

private final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var bytes = Data()
    private var full = false

    init(limit: Int) { self.limit = limit }

    /// Returns false once the limit is reached.
    func append(_ chunk: Data) -> Bool {
        lock.withLock {
            if bytes.count + chunk.count > limit { full = true } else { bytes.append(chunk) }
            return !full
        }
    }

    var data: Data { lock.withLock { bytes } }
    var overflowed: Bool { lock.withLock { full } }
    var text: String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
