import Foundation

struct CommandResult {
    var status: Int32
    var out: Data
    var err: String
    var text: String { String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Runs a program with fixed arguments: no shell, nothing on stdin, and a time limit.
enum Command {
    static func find(_ name: String) -> String? {
        let path = Summarizer.find(name) ?? "/usr/bin/\(name)"
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// The variables a tool needs to run, reach the network and find its sign-in. Not the whole
    /// environment: a GIT_DIR from somewhere else would point git at the wrong repository.
    private static func environment(_ extra: [String: String]) -> [String: String] {
        let keep: Set<String> = ["HOME", "PATH", "USER", "LOGNAME", "TMPDIR", "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY",
                                 "SSL_CERT_FILE", "SSL_CERT_DIR", "GITHUB_TOKEN"]
        var env = ProcessInfo.processInfo.environment.filter { key, _ in
            keep.contains(key.uppercased()) || key.hasPrefix("GH_") || key.hasPrefix("XDG_")
        }
        env["LC_ALL"] = "C"   // messages are matched in English
        return env.merging(extra) { $1 }
    }

    /// Collects what one pipe delivers. Written by one reader, read after it is done.
    private final class Sink: @unchecked Sendable { var data = Data() }

    /// Blocking; call off the main thread. Nil when the program could not start or ran out of time.
    static func run(_ path: String, _ args: [String], timeout: TimeInterval, extraEnv: [String: String] = [:]) -> CommandResult? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.environment = environment(extraEnv)
        let pipes = [Pipe(), Pipe()]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipes[0]
        p.standardError = pipes[1]
        do { try p.run() } catch { return nil }

        // Both pipes are read at the same time: a program that fills one while we wait for the
        // other would never finish.
        let sinks = [Sink(), Sink()]
        let done = DispatchGroup()
        for (pipe, sink) in zip(pipes, sinks) {
            DispatchQueue.global(qos: .utility).async(group: done) {
                sink.data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            }
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
            return nil
        }
        p.waitUntilExit()
        return CommandResult(status: p.terminationStatus, out: sinks[0].data, err: String(decoding: sinks[1].data, as: UTF8.self))
    }
}
