import Foundation

/// What a genuine tag read off the reader looks like, before it's shared.
struct TagRead {
    var uid: String
    var category: String        // repo top folder, e.g. "PETG"  (tag block 2)
    var type: String            // repo type folder, e.g. "PETG HF"  (tag block 4)
    var rgb: String             // "rrggbb"
    var grams: Int?
    var made: String?
    var dumpPath: URL           // files the client wrote during the read
    var keyPath: URL
    var jsonPath: URL?
    var atqa: String = "0004"
    var sak: String = "08"

    /// Colour names already in the library whose swatch matches this tag's RGB —
    /// offered as suggestions so names stay consistent.
    var suggestedNames: [String] = []
}

/// A tag captured and waiting in the share queue. Holds the actual dump/key/json
/// bytes (not just file paths) so the queue survives restarts and later reads of
/// other tags, and so a batch can be submitted without touching disk again.
struct QueuedTag: Identifiable, Codable, Hashable {
    var id = UUID()
    var uid: String
    var category: String
    var type: String
    var rgb: String
    var grams: Int?
    var made: String?
    var colour: String
    var suggestedNames: [String]
    var dumpData: Data
    var keyData: Data
    var jsonData: Data?
    var atqa: String = "0004"
    var sak: String = "08"
}

/// Builds the repo's file set for a tag and opens a pull request.
enum Contribute {

    static let upstream = "queengooborg/Bambu-Lab-RFID-Library"

    /// Reads the metadata the repo needs from a 1K dump. Colour NAME isn't on the
    /// tag, so it's chosen separately.
    static func parse(uid: String, dump: Data, jsonPath: URL?, dumpPath: URL, keyPath: URL,
                      allEntries: [Filament]) -> TagRead {
        let b = [UInt8](dump)
        func ascii(_ range: Range<Int>) -> String {
            guard dump.count >= range.upperBound else { return "" }
            return String(decoding: b[range].prefix(while: { $0 != 0 }), as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
        }
        let category = ascii(32..<48)          // block 2
        let type = ascii(64..<80)              // block 4
        var rgb = "cccccc"; var grams: Int?; var made: String?
        if dump.count >= 208 {
            rgb = b[80..<83].map { String(format: "%02x", $0) }.joined()
            let g = Int(b[84]) | (Int(b[85]) << 8); if g > 0 { grams = g }
            let raw = String(decoding: b[192..<208].prefix(while: { $0 != 0 }), as: UTF8.self)
            let p = raw.split(separator: "_").map(String.init)
            if p.count >= 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
               p.prefix(3).allSatisfy({ $0.allSatisfy(\.isNumber) }) {
                made = "\(p[0])-\(p[1])-\(p[2])"
            }
        }
        let names = Array(Set(allEntries.filter { $0.rgb == rgb && !$0.color.isEmpty }.map(\.color)))
            .sorted()
        return TagRead(uid: uid, category: category, type: type, rgb: rgb, grams: grams, made: made,
                       dumpPath: dumpPath, keyPath: keyPath, jsonPath: jsonPath,
                       suggestedNames: names)
    }

    /// The repo-relative folder for this tag, e.g. "PETG/PETG HF/Lake Blue/4BF165FC".
    static func folder(_ t: TagRead, colour: String) -> String {
        "\(t.category)/\(t.type)/\(colour)/\(t.uid)"
    }

    /// The repo file set for a queued tag, built from its stored bytes (no disk
    /// reads). Used when submitting the whole share queue as one pull request.
    static func files(for q: QueuedTag) -> [(path: String, data: Data)] {
        let dir = "\(q.category)/\(q.type)/\(q.colour)/\(q.uid)"
        let stem = "hf-mf-\(q.uid)"
        var out: [(String, Data)] = []
        out.append(("\(dir)/\(stem)-dump.bin", q.dumpData))
        out.append(("\(dir)/\(stem)-key.bin", q.keyData))
        if let jd = q.jsonData { out.append(("\(dir)/\(stem)-dump.json", jd)) }
        out.append(("\(dir)/\(stem).nfc",
                    Data(flipperNFC(uid: q.uid, dump: q.dumpData, atqa: q.atqa, sak: q.sak).utf8)))
        return out
    }

    /// The four files the repo keeps per tag, as (repo path, bytes).
    static func files(_ t: TagRead, colour: String) throws -> [(path: String, data: Data)] {
        let dir = folder(t, colour: colour)
        let stem = "hf-mf-\(t.uid)"
        var out: [(String, Data)] = []
        out.append(("\(dir)/\(stem)-dump.bin", try Data(contentsOf: t.dumpPath)))
        out.append(("\(dir)/\(stem)-key.bin", try Data(contentsOf: t.keyPath)))
        if let jp = t.jsonPath, let jd = try? Data(contentsOf: jp) {
            out.append(("\(dir)/\(stem)-dump.json", jd))
        }
        let nfc = flipperNFC(uid: t.uid, dump: try Data(contentsOf: t.dumpPath), atqa: t.atqa, sak: t.sak)
        out.append(("\(dir)/\(stem).nfc", Data(nfc.utf8)))
        return out
    }

    /// The Flipper NFC text format the repo stores alongside each dump.
    static func flipperNFC(uid: String, dump: Data, atqa: String, sak: String) -> String {
        let b = [UInt8](dump)
        func hexSpaced(_ bytes: ArraySlice<UInt8>) -> String {
            bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        }
        var lines = [
            "Filetype: Flipper NFC device",
            "Version: 4",
            "# Device type can be ISO14443-3A, ISO14443-3B, ISO14443-4A, ISO14443-4B, ISO15693-3, FeliCa, NTAG/Ultralight, Mifare Classic, Mifare Plus, Mifare DESFire, SLIX, ST25TB, EMV",
            "Device type: Mifare Classic",
            "# UID is common for all formats",
            "UID: " + hexSpaced(b[0..<4]),
            "# ISO14443-3A specific data",
            "ATQA: " + hexSpaced(ArraySlice(hexBytes(atqa))),
            "SAK: " + hexSpaced(ArraySlice(hexBytes(sak))),
            "# Mifare Classic specific data",
            "Mifare Classic type: 1K",
            "Data format version: 2",
            "# Mifare Classic blocks, '??' means unknown data",
        ]
        for blk in 0..<64 {
            lines.append("Block \(blk): " + hexSpaced(b[(blk * 16)..<(blk * 16 + 16)]))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func hexBytes(_ s: String) -> [UInt8] {
        var out: [UInt8] = []; var i = s.startIndex
        while i < s.endIndex, let j = s.index(i, offsetBy: 2, limitedBy: s.endIndex) {
            if let v = UInt8(s[i..<j], radix: 16) { out.append(v) }
            i = j
        }
        return out
    }
}
