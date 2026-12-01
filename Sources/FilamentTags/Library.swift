import Foundation

/// One filament tag in the catalogue. From the bundled `index.json` (no dump
/// data), optionally augmented by entries discovered live from GitHub. The dump
/// and key are fetched from GitHub only when you write a tag.
struct Filament: Codable, Identifiable, Hashable {
    var uid: String
    var category: String
    var type: String
    var color: String
    var note: String
    var grams: Int?
    var made: String?        // production date, ISO yyyy-MM-dd
    var rgb: String?         // swatch colour, hex "rrggbb"
    var name: String
    var dump: String         // repo-relative path to the .bin
    var key: String?         // repo-relative path to the -key.bin

    var id: String { dump }

    var materialLabel: String { nonEmpty(category) ?? nonEmpty(type) ?? "Other" }
    var typeLabel: String { nonEmpty(type) ?? nonEmpty(category) ?? "Other" }
    var colorLabel: String {
        let c = nonEmpty(color) ?? "—"
        return note.isEmpty ? c : "\(c) (\(note))"
    }
    var colorKey: String { "\(color)|\(note)" }

    /// Always-safe, per-entry names for the local cached copies. The path hash
    /// keeps entries apart that share a UID but hold different data (a dozen do
    /// in the repo); naming by UID alone would serve one variant's dump for the
    /// other.
    var cacheDumpName: String { "hf-mf-\(uidSafe)-\(pathHash)-dump.bin" }
    var cacheKeyName: String { "hf-mf-\(uidSafe)-\(pathHash)-dump-keys.bin" }
    private var uidSafe: String { uid.filter { $0.isHexDigit }.uppercased() }
    /// Deterministic FNV-1a of the repo path (Swift's hashValue is randomised per
    /// launch, so it can't name files that must survive restarts).
    private var pathHash: String {
        var h: UInt32 = 0x811C9DC5
        for byte in dump.utf8 { h = (h ^ UInt32(byte)) &* 0x01000193 }
        return String(format: "%08x", h)
    }

    /// The same entry with UID, colour, weight and production date read from the
    /// dump itself — authoritative, and used to fill in tags discovered live.
    func withDumpMetadata(_ data: Data) -> Filament {
        let b = [UInt8](data)
        guard b.count >= 208 else { return self }
        var f = self
        f.uid = b[0..<4].map { String(format: "%02X", $0) }.joined()
        let grams = Int(b[84]) | (Int(b[85]) << 8)
        if grams > 0 { f.grams = grams }
        f.rgb = b[80..<83].map { String(format: "%02x", $0) }.joined()
        // Block 12 holds the production date as ASCII, e.g. "2025_03_12_13_29".
        let raw = String(decoding: b[192..<208].prefix(while: { $0 != 0 }), as: UTF8.self)
        let p = raw.split(separator: "_").map(String.init)
        let digits = { (s: String) in !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber } }
        if p.count >= 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
           digits(p[0]), digits(p[1]), digits(p[2]) {
            f.made = "\(p[0])-\(p[1])-\(p[2])"
        }
        return f
    }

    private func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s
    }
}

/// The bundled catalogue index.
struct Catalog: Codable {
    var repo: String
    var branch: String
    var builtSha: String?         // repo HEAD the bundled index was built from
    var raw: String               // https://raw.githubusercontent.com/.../main/
    var api: String?              // https://api.github.com/repos/.../
    var count: Int
    var entries: [Filament]

    static func load() -> Catalog? {
        for url in candidateURLs() {
            if let data = try? Data(contentsOf: url),
               let catalog = try? JSONDecoder().decode(Catalog.self, from: data) {
                return catalog
            }
        }
        return nil
    }

    private static func candidateURLs() -> [URL] {
        var urls: [URL] = []
        if let u = Bundle.main.url(forResource: "index", withExtension: "json") { urls.append(u) }
        let exe = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
            .resolvingSymlinksInPath().deletingLastPathComponent()
        let rb = "FilamentTags_FilamentTags.bundle"
        urls.append(exe.appendingPathComponent("\(rb)/Contents/Resources/index.json"))
        urls.append(exe.appendingPathComponent("\(rb)/index.json"))
        urls.append(exe.appendingPathComponent("index.json"))
        urls.append(exe.appendingPathComponent("../Resources/index.json"))
        urls.append(Pm3.homeDirectory.appendingPathComponent("index.json"))
        return urls
    }
}

/// A type under a material, for the sidebar. `full` is "PETG CF"; `short` is the
/// label shown under the material ("CF"). Both names are repo folder names, so
/// neither contains "/", which keeps the id unambiguous.
struct TypeItem: Identifiable, Hashable {
    let material: String
    let full: String
    let short: String
    var id: String { "\(material)/\(full)" }

    /// Rebuilds a TypeItem from its id without recomputing the whole sidebar.
    init?(id: String) {
        guard let slash = id.firstIndex(of: "/") else { return nil }
        let m = String(id[..<slash]), t = String(id[id.index(after: slash)...])
        self.init(material: m, full: t, short: Catalogue.shortType(material: m, type: t))
    }
    init(material: String, full: String, short: String) {
        self.material = material; self.full = full; self.short = short
    }
}

/// A material and its types, for one sidebar section.
struct MaterialSection: Identifiable {
    let material: String
    var types: [TypeItem]
    var id: String { material }
}

/// A colour tile in the grid: all tags of one material+type+colour.
struct ColorGroup: Identifiable, Hashable {
    let material: String
    let type: String
    let color: String
    let note: String
    var tags: [Filament]          // newest production date first
    var rgb: String?

    var id: String { "\(material)|\(type)|\(color)|\(note)" }
    var displayColor: String { note.isEmpty ? color : "\(color) (\(note))" }

    func unusedCount(_ written: Set<String>) -> Int {
        tags.reduce(0) { $0 + (written.contains($1.uid) ? 0 : 1) }
    }
    func clonedCount(_ written: Set<String>) -> Int {
        tags.reduce(0) { $0 + (written.contains($1.uid) ? 1 : 0) }
    }
    /// Newest tag not yet written, else newest overall.
    func pick(_ written: Set<String>) -> Filament? {
        tags.first { !written.contains($0.uid) } ?? tags.first
    }
}

/// A type tile shown when a material is selected but no specific type is: a few
/// colour swatches, the colour count, and how many of its tags you've cloned.
struct TypeOverview: Identifiable, Hashable {
    let material: String
    let type: String
    let short: String
    let colourCount: Int
    let clonedCount: Int
    let swatches: [String]            // up to 6 rgb hexes
    var id: String { "\(material)/\(type)" }
}

/// Pure builders turning the flat entry list into the sidebar + grid shapes.
enum Catalogue {
    /// Materials with their types, filtered by the 1kg toggle and search text.
    static func materials(_ entries: [Filament], onlyFull: Bool, query: String) -> [MaterialSection] {
        let matched = filter(entries, onlyFull: onlyFull, query: query)
        var byMaterial: [String: Set<String>] = [:]      // material -> set of full type names
        for f in matched { byMaterial[f.materialLabel, default: []].insert(f.typeLabel) }

        return byMaterial.keys.sorted(by: caseless).map { material in
            let types = byMaterial[material]!.sorted(by: caseless).map {
                TypeItem(material: material, full: $0, short: shortType(material: material, type: $0))
            }
            return MaterialSection(material: material, types: types)
        }
    }

    /// Colour groups matching a search, across every material and type.
    static func searchGroups(_ entries: [Filament], onlyFull: Bool, query: String) -> [ColorGroup] {
        let matched = filter(entries, onlyFull: onlyFull, query: query)
        var byKey: [String: [Filament]] = [:]
        for f in matched { byKey["\(f.materialLabel)|\(f.typeLabel)|\(f.colorKey)", default: []].append(f) }
        return byKey.values.compactMap { tags -> ColorGroup? in
            guard let first = tags.first else { return nil }
            let sorted = tags.sorted { ($0.made ?? "") > ($1.made ?? "") }
            return ColorGroup(material: first.materialLabel, type: first.typeLabel, color: first.color,
                              note: first.note, tags: sorted, rgb: first.rgb)
        }
        .sorted { caseless("\($0.type) \($0.displayColor)", "\($1.type) \($1.displayColor)") }
    }

    /// Colour groups for one material+type.
    static func colorGroups(_ entries: [Filament], material: String, type: String,
                            onlyFull: Bool, query: String) -> [ColorGroup] {
        let matched = filter(entries, onlyFull: onlyFull, query: query)
            .filter { $0.materialLabel == material && $0.typeLabel == type }

        var byColor: [String: [Filament]] = [:]
        for f in matched { byColor[f.colorKey, default: []].append(f) }

        return byColor.values.compactMap { tags -> ColorGroup? in
            guard let first = tags.first else { return nil }
            let sorted = tags.sorted { ($0.made ?? "") > ($1.made ?? "") }   // ISO sorts chronologically
            return ColorGroup(material: material, type: type, color: first.color,
                              note: first.note, tags: sorted, rgb: first.rgb)
        }
        .sorted { caseless($0.displayColor, $1.displayColor) }
    }

    /// Type tiles for a material: one per type, with colour previews and counts.
    static func typeOverview(_ entries: [Filament], material: String, onlyFull: Bool,
                             query: String, written: Set<String>, clonedOnly: Bool) -> [TypeOverview] {
        let matched = filter(entries, onlyFull: onlyFull, query: query)
            .filter { $0.materialLabel == material }
        var byType: [String: [Filament]] = [:]
        for f in matched { byType[f.typeLabel, default: []].append(f) }

        return byType.keys.sorted(by: caseless).compactMap { type -> TypeOverview? in
            let tags = byType[type]!
            let cloned = tags.reduce(0) { $0 + (written.contains($1.uid) ? 1 : 0) }
            if clonedOnly && cloned == 0 { return nil }
            // One swatch per colour, in colour order, up to six.
            var seen = Set<String>(); var swatches: [String] = []
            for f in tags.sorted(by: { caseless($0.colorLabel, $1.colorLabel) }) {
                if seen.insert(f.colorKey).inserted, let rgb = f.rgb, swatches.count < 6 { swatches.append(rgb) }
            }
            return TypeOverview(material: material, type: type,
                                short: shortType(material: material, type: type),
                                colourCount: seen.count, clonedCount: cloned, swatches: swatches)
        }
    }

    // MARK: helpers

    static func filter(_ entries: [Filament], onlyFull: Bool, query: String) -> [Filament] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return entries.filter { f in
            if onlyFull, let g = f.grams, g != 1000 { return false }   // unknown grams pass
            if q.isEmpty { return true }
            return [f.name, f.uid, f.materialLabel, f.typeLabel, f.colorLabel]
                .contains { $0.lowercased().contains(q) }
        }
    }

    /// "PETG CF" under material "PETG" becomes "CF"; falls back to the full name.
    static func shortType(material: String, type: String) -> String {
        if type == material { return "Standard" }
        if type.hasPrefix(material + " ") {
            let s = String(type.dropFirst(material.count + 1))
            return s.isEmpty ? type : s
        }
        return type
    }

    static func caseless(_ a: String, _ b: String) -> Bool {
        a.localizedCaseInsensitiveCompare(b) == .orderedAscending
    }
}
