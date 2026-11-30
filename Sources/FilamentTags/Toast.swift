import Foundation

/// A transient message shown at the bottom-right of the window.
struct Toast: Identifiable {
    enum Kind { case ok, error, info }
    let id = UUID()
    var kind: Kind
    var title: String
    var message: String
    var showLogLink: Bool = false
}

/// One proxmark3 command and its result, kept for the log window.
struct CommandLog: Identifiable {
    let id = UUID()
    let time: Date
    let label: String        // what the app was doing, e.g. "Writing PETG HF · Black"
    let command: String
    let output: String
    let ok: Bool

    /// A plain-English hint for the common failures, shown under the output.
    var hint: String? {
        let o = output.lowercased()
        if o.contains("multiple tags detected") || o.contains("collision") {
            return "Two tags were in range — keep only the one card on the antenna, away from the real spool."
        }
        if o.contains("can't select card") || o.contains("no card") {
            return "No card was found. Place one flat and centred on the HF antenna."
        }
        if o.contains("version") && o.contains("mismatch") || o.contains("not the one expected") {
            return "The client and firmware versions don't match. Reflash or reinstall so they're the same build."
        }
        if o.contains("strict readonly") && o.contains("skipping") {
            return "The write skipped read-only blocks — this build needs --force (the app adds it automatically)."
        }
        if o.contains("auth error") && ok == false {
            return "Authentication failed. For a fresh magic card use default keys; the card may not be the type detected."
        }
        return nil
    }
}

/// A fixed-size ring of the most recent commands.
final class LogStore: ObservableObject {
    @Published private(set) var entries: [CommandLog] = []
    private let limit = 60

    func add(_ entry: CommandLog) {
        entries.append(entry)
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }

    func clear() { entries = [] }

    var plainText: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        return entries.map { e in
            "[\(fmt.string(from: e.time))] \(e.ok ? "ok" : "FAIL")  \(e.command)\n\(e.output)"
        }.joined(separator: "\n\n")
    }
}
