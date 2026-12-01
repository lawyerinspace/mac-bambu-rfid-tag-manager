import Foundation

/// A record that a tag UID has been written to a card, or a genuine tag you own
/// (e.g. one you've shared to the library).
struct WrittenEntry: Codable, Hashable {
    var uid: String
    var filament: String   // name at the time, for display
    var date: String       // ISO-8601 when written
    var rgb: String?       // swatch colour, so My tags shows it even off-library
    var shared: Bool = false   // true = a genuine tag you own/submitted, not a clone
    var category: String?  // material, so the sidebar can group it even off-library
    var type: String?      // full type label, same
}

/// Persists which library UIDs you've written, so the app can pick the newest
/// unused one and show "N unused" per filament. Stored as JSON next to the
/// dumps cache. Kept small — one entry per UID.
final class WrittenLog {
    private(set) var map: [String: WrittenEntry]

    static var fileURL: URL {
        Pm3.homeDirectory.appendingPathComponent("written-log.json")
    }

    init() {
        if let data = try? Data(contentsOf: WrittenLog.fileURL),
           let decoded = try? JSONDecoder().decode([String: WrittenEntry].self, from: data) {
            map = decoded
        } else {
            map = [:]
        }
    }

    var uids: Set<String> { Set(map.keys) }

    /// Every written tag, newest first (ISO-8601 dates sort chronologically).
    var all: [WrittenEntry] { map.values.sorted { $0.date > $1.date } }

    func contains(_ uid: String) -> Bool { map[uid] != nil }

    func entry(_ uid: String) -> WrittenEntry? { map[uid] }

    func mark(_ f: Filament) {
        map[f.uid] = WrittenEntry(uid: f.uid, filament: f.name,
                                  date: ISO8601DateFormatter().string(from: Date()),
                                  rgb: f.rgb, shared: false,
                                  category: f.materialLabel, type: f.typeLabel)
        save()
    }

    /// Record a genuine tag you own (e.g. one you've just submitted), so it shows
    /// under Shared and the library won't treat it as still needing a clone. Doesn't
    /// overwrite an existing clone record for the same UID.
    func markShared(uid: String, filament: String, rgb: String?, category: String?, type: String?) {
        guard map[uid] == nil else { return }
        map[uid] = WrittenEntry(uid: uid, filament: filament,
                                date: ISO8601DateFormatter().string(from: Date()),
                                rgb: rgb, shared: true, category: category, type: type)
        save()
    }

    func unmark(_ uid: String) {
        map[uid] = nil
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Pm3.homeDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        if let data = try? encoder.encode(map) { try? data.write(to: WrittenLog.fileURL) }
    }
}
