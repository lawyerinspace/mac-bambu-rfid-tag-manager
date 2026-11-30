import Foundation

/// Builds the `hf mf` command strings and parses the client's replies.
///
/// WRITING BLOCK 0 (the UID) WITHOUT THE GEN1A BACKDOOR
/// ----------------------------------------------------
/// A CUID or FUID card is a "Gen2" magic card: block 0 is writable with an
/// ordinary authenticated write, no backdoor. So `hf mf restore` writes the
/// whole dump, block 0 included. (`hf mf cload`, the Gen1a path, is NOT used
/// anywhere here.) On a blank magic card every sector still has the factory
/// default key FFFFFFFFFFFF, so we authenticate with default keys and let the
/// restore write the dump's own keys into the trailers.
///
/// FUID note: block 0 on an FUID can be written only ONCE. CUID block 0 can be
/// rewritten any number of times.
/// What kind of magic card is on the reader, which decides how to write it.
enum MagicKind: Equatable {
    case gen1a     // backdoor card — write the whole dump with `cload`
    case gen2      // CUID / FUID / UID-changeable — block 0 writable via `restore`
    case plain     // not a magic card — block 0 can't be written at all
    case unknown   // couldn't tell from the scan

    var label: String {
        switch self {
        case .gen1a:   return "Gen1a (backdoor)"
        case .gen2:    return "Gen2 / CUID (block 0 writable)"
        case .plain:   return "not a magic card"
        case .unknown: return "unknown"
        }
    }
}

enum MfCommand {

    /// Identify the card on the antenna and whether it is a magic/Gen2 card.
    /// `hf mf info` reports the UID and, for magic cards, their generation.
    static let info = "hf mf info"

    /// Load a full dump onto a Gen1a card through its backdoor. Writes every
    /// block including block 0, ignoring keys and access conditions — the only
    /// way to set the UID on a Gen1a (`restore` can't). No keys, no `--force`.
    static func loadGen1a(dumpPath: String) -> String {
        "hf mf cload -f \(quote(dumpPath))"
    }

    /// Write a full 1K dump to a BLANK magic card (sectors still on default
    /// keys). Writes block 0 too, which is the point on a CUID/FUID.
    ///
    /// `--force` is required for Bambu tags: their sector trailers set the data
    /// blocks read-only, and without it the client skips every such block
    /// (block 0 included), leaving an incomplete clone. On a magic card we want
    /// those access bits written, so the clone matches the original.
    static func restoreToBlankCard(dumpPath: String, keyPath: String) -> String {
        "hf mf restore --1k --force -f \(quote(dumpPath)) -k \(quote(keyPath))"
    }

    /// Write a full 1K dump to a card that ALREADY carries this dump's keys
    /// (e.g. re-flashing a card you cloned before). `--ka` authenticates with
    /// the key file instead of the defaults.
    static func restoreToKeyedCard(dumpPath: String, keyPath: String) -> String {
        "hf mf restore --1k --force -f \(quote(dumpPath)) -k \(quote(keyPath)) --ka"
    }

    /// Fallback for a BLANK magic card whose data took but whose block 0 (UID)
    /// did not: write block 0 directly with the default key. `data` is the 32
    /// hex characters (16 bytes) of block 0 from the dump.
    static func writeBlock0(data: String) -> String {
        "hf mf wrbl --blk 0 -a -k FFFFFFFFFFFF -d \(data)"
    }

    /// Read a whole Classic card and recover its keys, saving dump + key files
    /// into the working directory. Used to add a real tag to the library.
    static let autopwn = "hf mf autopwn"

    /// Dump a whole 1K card using a key file we already have (the Bambu keys
    /// derived from the UID). Writes hf-mf-<UID>-dump.bin and -dump.json into the
    /// working directory. This is the fast path for sharing a genuine tag — no
    /// key cracking, just an authenticated read.
    static func dumpWithKeys(keyPath: String) -> String {
        // No size flag: the client detects the 1K card itself, which avoids any
        // option-parsing difference between firmware builds.
        "hf mf dump -k \(quote(keyPath))"
    }

    private static func quote(_ path: String) -> String {
        // The client's parser splits on spaces; our paths live under a
        // space-free directory, but quote defensively anyway.
        "\"\(path)\""
    }

    // MARK: Parsing

    /// Pulls a UID out of `hf mf info` / `hf 14a info` output. Returns upper-case
    /// hex with no separators, e.g. "4BF165FC", or nil if none was found.
    static func parseUID(_ output: String) -> String? {
        let hexRun = try! NSRegularExpression(
            pattern: #"([0-9A-Fa-f]{2}[ :]){3,9}[0-9A-Fa-f]{2}"#)
        for raw in output.split(separator: "\n") {
            let line = String(raw)
            guard line.range(of: "uid", options: .caseInsensitive) != nil else { continue }
            if line.range(of: "uid len", options: .caseInsensitive) != nil { continue }
            let ns = line as NSString
            if let m = hexRun.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let found = ns.substring(with: m.range)
                return found.replacingOccurrences(of: " ", with: "")
                    .replacingOccurrences(of: ":", with: "")
                    .uppercased()
            }
        }
        return nil
    }

    /// Classifies the card from `hf mf info` output so the app can pick the
    /// right write method.
    static func magicKind(_ output: String) -> MagicKind {
        let text = output.lowercased()
        // Prefer the dedicated "Magic capabilities..." line when present.
        let capLine = output.split(separator: "\n")
            .map { $0.lowercased() }
            .first { $0.contains("magic capab") }
        let scope = capLine ?? text

        if scope.contains("gen 1") || scope.contains("gen1") { return .gen1a }
        if scope.contains("gen 2") || scope.contains("gen2")
            || scope.contains("cuid") || scope.contains("fuid")
            || scope.contains("uscuid") || scope.contains("gdm")
            || scope.contains("gen 3") || scope.contains("gen 4") { return .gen2 }
        if capLine != nil { return .plain }                 // line present, no magic keyword
        if text.contains("magic tag information") { return .plain }
        return .unknown
    }
}
