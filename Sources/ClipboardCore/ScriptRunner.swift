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

        // Started with posix_spawn and not with `Process`: only so the script can lead its own
        // process group, which lets a time limit stop the script together with everything it
        // started (see `spawn` and `kill`).
        let child: Child
        do {
            child = try spawn(
                runsDirectly(path) ? [path] : ["/bin/bash", path],
                environment: ProcessInfo.processInfo.environment.merging(environment) { $1 },
                directory: (path as NSString).deletingLastPathComponent)
        } catch let error as SpawnFailure {
            throw ScriptFailure(reason: "cannot start: \(error.message)", exitCode: nil, stderr: "")
        }

        let exited = DispatchSemaphore(value: 0)
        let status = ExitStatus()
        Thread.detachNewThread {
            var raw: Int32 = 0
            while waitpid(child.pid, &raw, 0) < 0 && errno == EINTR {}
            status.set(raw)
            exited.signal()
        }

        // All three pipes are served at once; otherwise a full pipe would block the script.
        let output = Collector(limit: maxOutput), errors = Collector(limit: maxStderr)
        let readers = DispatchGroup()
        Thread.detachNewThread { feed(input, to: child.stdin) }
        for (descriptor, collector, closesWhenFull) in [(child.stdout, output, true), (child.stderr, errors, false)] {
            readers.enter()
            Thread.detachNewThread {
                drain(descriptor, into: collector, stopWhenFull: closesWhenFull)
                readers.leave()
            }
        }

        let deadline = DispatchTime.now() + timeout
        let timedOut = exited.wait(timeout: deadline) == .timedOut
            // A background child can keep stdout open after the script itself has ended.
            || readers.wait(timeout: max(deadline, .now() + 0.2)) == .timedOut
        if timedOut {
            kill(group: child.pid)
            throw ScriptFailure(
                reason: "timed out after \(timeout.formatted()) s", exitCode: nil, stderr: errors.text)
        }
        if output.overflowed {
            throw ScriptFailure(reason: "output is too large", exitCode: nil, stderr: errors.text)
        }
        let (code, byExit) = status.value
        guard byExit, code == 0 else {
            let reason = byExit ? "exit code \(code)" : "killed by signal \(code)"
            throw ScriptFailure(reason: reason, exitCode: code, stderr: errors.text)
        }
        return output.data
    }

    /// A started script: its process and the ends of its three pipes which this app holds.
    private struct Child {
        let pid: pid_t
        let stdin: Int32
        let stdout: Int32
        let stderr: Int32
    }

    private struct SpawnFailure: Error {
        let message: String

        init(_ code: Int32) { message = String(cString: strerror(code)) }
    }

    /// Starts `arguments` in `directory` with pipes on stdin, stdout and stderr.
    /// The process becomes the leader of a new process group, so a signal to the group
    /// reaches everything the script starts. It gets no other open file of this app, and
    /// the default handling of every signal.
    private static func spawn(
        _ arguments: [String], environment: [String: String], directory: String
    ) throws -> Child {
        // Each pipe: [the end which reads, the end which writes].
        var input: [Int32] = [-1, -1], output: [Int32] = [-1, -1], errors: [Int32] = [-1, -1]
        func closeAll() { for descriptor in input + output + errors where descriptor >= 0 { close(descriptor) } }
        guard pipe(&input) == 0, pipe(&output) == 0, pipe(&errors) == 0 else {
            let code = errno
            closeAll()
            throw SpawnFailure(code)
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input[0], 0)
        posix_spawn_file_actions_adddup2(&actions, output[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errors[1], 2)
        posix_spawn_file_actions_addchdir_np(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var noSignals = sigset_t(), allSignals = sigset_t()
        sigemptyset(&noSignals)
        sigfillset(&allSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        posix_spawnattr_setsigdefault(&attributes, &allSignals)
        // Group 0 = a new group with the id of the process.
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(
            POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for pointer in argv + envp { free(pointer) } }

        var pid: pid_t = 0
        let code = posix_spawn(&pid, arguments[0], &actions, &attributes, argv, envp)
        guard code == 0 else {
            closeAll()
            throw SpawnFailure(code)
        }
        // The ends of the script are its own now. Kept open here, a pipe would never end.
        close(input[0])
        close(output[1])
        close(errors[1])
        return Child(pid: pid, stdin: input[1], stdout: output[0], stderr: errors[0])
    }

    /// Executable files with a shebang, and binaries, run directly. Anything else goes to bash.
    private static func runsDirectly(_ path: String) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path),
              let file = FileHandle(forReadingAtPath: path),
              let head = try? file.read(upToCount: 4) else { return false }
        let machO: [[UInt8]] = [[0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe]]
        return head.starts(with: Data("#!".utf8)) || machO.contains(Array(head))
    }

    private static func feed(_ input: Data, to descriptor: Int32) {
        // Without this, a script that ignores stdin would kill the app with SIGPIPE.
        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
        input.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(descriptor, buffer.baseAddress! + offset, min(buffer.count - offset, 65536))
                if written < 0 && errno == EINTR { continue }
                if written <= 0 { break }
                offset += written
            }
        }
        close(descriptor)
    }

    private static func drain(_ descriptor: Int32, into collector: Collector, stopWhenFull: Bool) {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            if count <= 0 { break }
            if !collector.append(Data(buffer[..<count])) && stopWhenFull { break }
        }
        close(descriptor)
    }

    /// Stops the script and everything it started: the script leads its own process group
    /// (see `spawn`), and a negative id sends the signal to the whole group. Also to a
    /// child which outlived the script and still holds its stdout.
    private static func kill(group pid: pid_t) {
        Darwin.kill(-pid, SIGTERM)
        // For those which ignore SIGTERM. Nothing happens when the group is gone already.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { Darwin.kill(-pid, SIGKILL) }
    }
}

/// How the script ended, written by the thread which waits for it.
private final class ExitStatus: @unchecked Sendable {
    private let lock = NSLock()
    private var raw: Int32 = 0

    func set(_ status: Int32) { lock.withLock { raw = status } }

    /// The exit code when the script ended by itself (`byExit`), else the number of the
    /// signal which ended it. The same reading as the macros WIFEXITED and WEXITSTATUS of C.
    var value: (code: Int32, byExit: Bool) {
        let status = lock.withLock { raw }
        let signal = status & 0x7f
        return signal == 0 ? ((status >> 8) & 0xff, true) : (signal, false)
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
