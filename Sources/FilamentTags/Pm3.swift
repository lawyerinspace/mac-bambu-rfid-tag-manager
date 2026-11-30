import Foundation

/// The result of one run of the `proxmark3` client.
struct Pm3Result: Sendable {
    let output: String
    let status: Int32
    let timedOut: Bool
    var succeeded: Bool { status == 0 && !timedOut }
}

/// A thread-safe one-way flag, set from the timeout work item.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false
    func set() { lock.lock(); isSet = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return isSet }
}

/// Finds the client binary and the serial ports a Proxmark3 can appear on, and
/// runs single command batches against it.
///
/// The invocation here mirrors the one the ProxmarkUI app uses, which is known
/// to work: a fresh client process per batch, commands joined with "; ", and a
/// HOME pointed at a space-free directory (the client's command parser splits
/// on spaces, so a dump path with a space in it would break).
enum Pm3 {

    // MARK: Locating things

    /// Directory the client uses as HOME and as its working directory. It has
    /// no spaces, and it is where ProxmarkUI already keeps dumps, so the two
    /// apps share one library.
    static var homeDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".proxmark3/ui", isDirectory: true)
    }

    static var dumpsDirectory: URL {
        homeDirectory.appendingPathComponent("dumps", isDirectory: true)
    }

    /// Candidate locations for the `proxmark3` binary, best first. A value in
    /// the PM3_CLIENT environment variable, or one the user typed in the app,
    /// always wins.
    static func clientCandidates(custom: String?) -> [URL] {
        var list: [URL] = []
        if let custom, !custom.isEmpty { list.append(URL(fileURLWithPath: custom)) }
        if let env = ProcessInfo.processInfo.environment["PM3_CLIENT"], !env.isEmpty {
            list.append(URL(fileURLWithPath: env))
        }
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"] {
            list.append(URL(fileURLWithPath: dir).appendingPathComponent("proxmark3"))
        }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in path.split(separator: ":") {
            list.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("proxmark3"))
        }
        return list
    }

    static func locateClient(custom: String?) -> URL? {
        clientCandidates(custom: custom).first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// USB serial ports a Proxmark3 shows up on. `cu.` rather than `tty.`: it
    /// doesn't block waiting for carrier detect.
    static func ports() -> [String] {
        let dev = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        return dev
            .filter { $0.hasPrefix("cu.usbmodem") || $0.hasPrefix("cu.usbserial") }
            .sorted()
            .map { "/dev/" + $0 }
    }

    // MARK: Running

    /// Strips ANSI colour codes and carriage returns the client sometimes emits
    /// even through a pipe.
    private static func clean(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r", with: "")
    }

    /// Runs one batch of client commands and returns everything it printed.
    /// `commands` empty with `extraArguments: ["--version"]` queries the client
    /// without needing a device.
    static func run(
        client: URL,
        port: String?,
        commands: [String],
        extraArguments: [String] = [],
        timeout: TimeInterval = 180
    ) -> Pm3Result {
        var args = ["--incognito", "-f"]
        if let port, !port.isEmpty { args += ["-p", port] }
        if !commands.isEmpty { args += ["-c", commands.joined(separator: "; ")] }
        args += extraArguments

        let process = Process()
        process.executableURL = client
        process.arguments = args
        let cwd = homeDirectory
        try? FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        process.currentDirectoryURL = cwd

        var env = ProcessInfo.processInfo.environment
        env["HOME"] = cwd.path       // Iceman uses HOME as its dump path, even incognito.
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return Pm3Result(output: "Could not start the client: \(error.localizedDescription)",
                             status: -1, timedOut: false)
        }

        // Kill the run if it overruns the timeout, so a wedged device can't hang
        // the app. The flag is a locked box rather than a captured `var`: newer
        // SDKs mark Dispatch work items @Sendable, and mutating a captured var
        // from one is a compile error.
        let timedOut = Flag()
        let killer = DispatchWorkItem {
            if process.isRunning { timedOut.set(); process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()

        return Pm3Result(
            output: clean(String(data: data, encoding: .utf8) ?? ""),
            status: process.terminationStatus,
            timedOut: timedOut.value
        )
    }

    /// The client version line, or nil if the binary couldn't be run.
    static func version(client: URL) -> String? {
        let r = run(client: client, port: nil, commands: [], extraArguments: ["--version"], timeout: 15)
        return r.output
            .split(separator: "\n")
            .map(String.init)
            .first { $0.localizedCaseInsensitiveContains("iceman") || $0.localizedCaseInsensitiveContains("proxmark") }
    }
}
