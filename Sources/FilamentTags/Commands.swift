import Foundation

/// Builds the `hf mf` command strings and parses the client's replies.
///
/// WHICH MAGIC CARDS WORK (per the Bambu RFID Tag Guide, WriteTags.md)
/// ------------------------------------------------------------------
/// - Gen 4 FUID (write-once UID): WORKS. Written with `hf mf restore --force`.
///   Block 0 can be written only ONCE, then the UID locks.
/// - Gen 4 UFUID (sealable UID): WORKS. Written with `hf mf cload`, then the tag
///   must be SEALED (see `ufuidSeal`) or the AMS ignores it.
/// - Gen 2 CUID: UNRELIABLE. The AMS overwrites block 0 ("winky face") and can
///   brick the tag. Still writable with `restore`, but not recommended.
/// - Gen 1: NOT COMPATIBLE (the AMS rejects it with the 0x40 unlock check).
/// - Gen 3: untested.
/// A genuine tag reports no magic capabilities and can't be rewritten.
enum MagicKind: Equatable {
    case fuid      // Gen 4 FUID (write-once UID) — works, `restore`
    case ufuid     // Gen 4 UFUID (sealable) — works, `cload` then seal
    case cuid      // Gen 2 CUID, no Gen 4 — unreliable (AMS may brick it)
    case gen1      // Gen 1, no Gen 4 — not compatible with the AMS
    case plain     // no magic capabilities — a genuine tag, or a locked card
    case unknown   // couldn't tell from the scan

    var label: String {
        switch self {
        case .fuid:    return "Gen4 FUID"
        case .ufuid:   return "Gen4 UFUID"
        case .cuid:    return "Gen2 CUID (unreliable)"
        case .gen1:    return "Gen1 (not compatible)"
        case .plain:   return "no magic"
        case .unknown: return "unknown"
        }
    }

    /// Whether a filament tag can be cloned onto this card.
    var isWritable: Bool { self == .fuid || self == .ufuid || self == .cuid }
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

    /// The UFUID "seal" sequence (from WriteTags.md). After `cload`, these raw
    /// commands lock a UFUID so it stops answering Gen1 magic commands — until
    /// sealed, the AMS identifies it as a magic card and ignores it. Run as one
    /// batch so the RF field (`-k`) stays up across the four commands.
    static let ufuidSeal: [String] = [
        "hf 14a raw -a -k -b 7 40",
        "hf 14a raw -k 43",
        "hf 14a raw -k -c e100",
        "hf 14a raw -c 85000000000000000000000000000008",
    ]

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
    /// right write method. Magic cards can advertise several capabilities at
    /// once, so what matters is the combination:
    ///   - a Gen 4 (GDM / USCUID) marker distinguishes a usable FUID/UFUID from a
    ///     plain Gen 1 / Gen 2 card;
    ///   - "write once" / "FUID" ⇒ FUID; Gen 4 + Gen 1a ⇒ UFUID.
    static func magicKind(_ output: String) -> MagicKind {
        let full = output.lowercased()
        // Lines that actually talk about magic capabilities; fall back to all.
        let magicLines = output.split(separator: "\n").map { $0.lowercased() }
            .filter { $0.contains("magic") || $0.contains("gen ") || $0.contains("fuid")
                      || $0.contains("cuid") || $0.contains("gdm") || $0.contains("uscuid") }
        let scope = magicLines.isEmpty ? full : magicLines.joined(separator: " ")

        func has(_ s: String) -> Bool { scope.contains(s) }
        func regex(_ p: String) -> Bool { scope.range(of: p, options: .regularExpression) != nil }

        let gen4 = has("gen 4") || has("gen4") || has("gdm") || has("uscuid")
        let ufuidWord = has("ufuid")
        let writeOnce = has("write once") || has("write-once") || regex("(?<![a-z])fuid")  // FUID, not UFUID
        let gen1 = has("gen 1") || has("gen1")
        let cuid = regex("(?<!us)cuid")                                                    // CUID, not USCUID
        let gen2 = has("gen 2") || has("gen2") || cuid

        if ufuidWord { return .ufuid }
        if writeOnce { return .fuid }
        if gen4 && gen1 { return .ufuid }      // Gen 1a + Gen 4 GDM/USCUID = UFUID
        if gen4 && gen2 { return .fuid }       // Gen 2/CUID + Gen 4 = FUID
        if gen4 { return .fuid }               // Gen 4 alone — treat as FUID (restore)
        if gen2 { return .cuid }               // CUID without Gen 4 — unreliable
        if gen1 { return .gen1 }               // Gen 1 without Gen 4 — not compatible
        return .plain                          // no magic capabilities
    }
}
