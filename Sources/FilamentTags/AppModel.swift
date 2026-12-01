import Foundation
import SwiftUI
import AppKit

/// How a write gets onto the card.
enum WriteMode {
    case restore       // Gen4 FUID / CUID — `hf mf restore --force`, incl. UID
    case restoreKeyed  // restore, but the card already carries this dump's keys
    case cload         // Gen1a backdoor load (no seal) — manual override
    case ufuid         // Gen4 UFUID — `cload`, then the UFUID seal sequence
    case block0Only    // fallback: write just block 0 (UID) with the default key
}

/// Which of the two owned-tag groups the sidebar is browsing.
enum OwnedScope: String, Hashable { case shared, cloned }

/// The card currently on the reader.
struct ScanResult {
    var uid: String
    var kind: MagicKind
    var raw: String
}

/// Whether the catalogue reflects the repo's current state.
enum Freshness: Equatable {
    case checking, upToDate, stale, offline
    var label: String {
        switch self {
        case .checking: return "Checking GitHub for new tags…"
        case .upToDate: return "Up to date with GitHub"
        case .stale:    return "Newer tags on GitHub — loading as you browse"
        case .offline:  return "Offline — using the built-in list"
        }
    }
    /// Compact form for the bottom bar.
    var shortLabel: String {
        switch self {
        case .checking: return "Checking GitHub…"
        case .upToDate: return "Up to date"
        case .stale:    return "New tags available"
        case .offline:  return "Offline"
        }
    }
}

/// Tags discovered live, kept on disk and reused while the repo HEAD is unchanged.
private struct LiveCache: Codable {
    var sha: String
    var entries: [Filament]
    var paths: [String]
    var materials: [String]
    var types: [String: [String]]
}

@MainActor
final class AppModel: ObservableObject {

    // MARK: Settings

    @Published var clientPath: String = UserDefaults.standard.string(forKey: "clientPath") ?? "" {
        didSet { UserDefaults.standard.set(clientPath, forKey: "clientPath"); refreshClient(); startPolling() }
    }
    // Token is held in memory for the session and only read from / written to the
    // Keychain when actually needed (saving one, or submitting) — never at launch,
    // so an unsigned local build doesn't prompt for Keychain access every time.
    @Published var githubToken: String = "" {
        didSet { Task { await checkGitHubLogin() } }
    }
    @Published var hasSavedToken: Bool = UserDefaults.standard.bool(forKey: "hasGitHubToken")
    @Published var showGitHubConnect = false
    private var tokenLoaded = false
    @Published var templatePath: String = UserDefaults.standard.string(forKey: "templatePath") ?? "" {
        didSet { UserDefaults.standard.set(templatePath, forKey: "templatePath") }
    }
    @Published var onlyFullSpools: Bool = UserDefaults.standard.object(forKey: "onlyFullSpools") as? Bool ?? true {
        didSet { UserDefaults.standard.set(onlyFullSpools, forKey: "onlyFullSpools") }
    }
    @Published var pollingEnabled: Bool = UserDefaults.standard.object(forKey: "pollingEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(pollingEnabled, forKey: "pollingEnabled"); startPolling() }
    }
    @Published var pollSeconds: Int = UserDefaults.standard.object(forKey: "pollSeconds") as? Int ?? 5 {
        didSet { UserDefaults.standard.set(pollSeconds, forKey: "pollSeconds"); startPolling() }
    }
    @Published var favouriteMaterials: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "favouriteMaterials") ?? []) {
        didSet { UserDefaults.standard.set(favouriteMaterials.sorted(), forKey: "favouriteMaterials") }
    }

    // MARK: Catalogue

    @Published private(set) var catalog: Catalog? = nil
    @Published private(set) var entries: [Filament] = []
    @Published var query = ""
    @Published var clonedOnly = false

    @Published var selectedMaterial: String? = nil { didSet { if selectedMaterial != oldValue { materialSelected() } } }
    @Published var selectedTypeID: TypeItem.ID? = nil { didSet { if selectedTypeID != oldValue { typeSelected() } } }
    @Published var selectedColorID: ColorGroup.ID? = nil { didSet { if selectedColorID != oldValue { colorSelected() } } }
    @Published var chosenTagID: Filament.ID? = nil

    // Owned-tag browse: Shared / Cloned drill down material → type → tags, in
    // parallel with the catalogue browse above. While a scope is active,
    // selectedMaterial is nil so the catalogue rails show nothing selected.
    @Published var ownedScope: OwnedScope? = nil
    @Published var ownedMaterial: String? = nil
    @Published var ownedType: String? = nil
    private var enteringOwned = false

    @Published private(set) var freshness: Freshness = .checking
    @Published private(set) var liveTypes: [String: Set<String>] = [:]
    @Published private(set) var loadingPath: String? = nil
    private var headSha: String?
    private var refreshedPaths: Set<String> = []
    private var refreshedMaterials: Set<String> = []
    private var liveAdditions: [Filament] = []

    // MARK: Device

    @Published var ports: [String] = []
    @Published var port = "" { didSet { if port != oldValue { startPolling() } } }
    @Published private(set) var clientURL: URL? = nil
    @Published private(set) var scan: ScanResult? = nil
    @Published private(set) var busy = false
    @Published var status = ""

    let logStore = LogStore()
    @Published var toasts: [Toast] = []
    @Published var showLog = false

    private let written = WrittenLog()
    @Published private(set) var writtenUIDs: Set<String> = []

    private var pollTask: Task<Void, Never>?
    private var clientInFlight = false

    // MARK: Share queue state

    @Published var shareQueue: [QueuedTag] = [] { didSet { saveQueue() } }
    @Published var showShareDrawer = false
    @Published var capturing = false
    @Published var captureStatus = ""
    @Published var submitting = false

    /// GitHub sign-in, shown in the share queue. nil = no token or not valid.
    @Published var githubLogin: String? = nil
    @Published var githubChecking = false

    // MARK: Derived — sidebar

    private var filteredSections: [MaterialSection] {
        var sections = Catalogue.materials(entries, onlyFull: onlyFullSpools, query: query)
        if query.isEmpty {
            for (material, names) in liveTypes {
                guard let i = sections.firstIndex(where: { $0.material == material }) else { continue }
                let have = Set(sections[i].types.map(\.full))
                let extra = names.subtracting(have).sorted(by: Catalogue.caseless).map {
                    TypeItem(material: material, full: $0, short: Catalogue.shortType(material: material, type: $0))
                }
                sections[i].types += extra
            }
        }
        return sections
    }

    /// Materials rail, split into favourites (top) and the rest.
    var materialRail: (favourites: [MaterialSection], others: [MaterialSection]) {
        let all = filteredSections
        return (all.filter { favouriteMaterials.contains($0.material) },
                all.filter { !favouriteMaterials.contains($0.material) })
    }

    /// Types rail for the selected material.
    var typesRail: [TypeItem] {
        guard let m = selectedMaterial else { return [] }
        return filteredSections.first { $0.material == m }?.types ?? []
    }

    func isFavourite(_ material: String) -> Bool { favouriteMaterials.contains(material) }
    func toggleFavourite(_ material: String) {
        if favouriteMaterials.contains(material) { favouriteMaterials.remove(material) }
        else { favouriteMaterials.insert(material) }
    }

    var selectedType: TypeItem? { selectedTypeID.flatMap(TypeItem.init(id:)) }

    // MARK: Derived — content

    /// Type tiles shown when a material is chosen but no type.
    var typeOverview: [TypeOverview] {
        guard let m = selectedMaterial else { return [] }
        return Catalogue.typeOverview(entries, material: m, onlyFull: onlyFullSpools,
                                      query: query, written: writtenUIDs, clonedOnly: clonedOnly)
    }

    var colorGroups: [ColorGroup] {
        guard let t = selectedType else { return [] }
        let groups = Catalogue.colorGroups(entries, material: t.material, type: t.full,
                                           onlyFull: onlyFullSpools, query: query)
        return clonedOnly ? groups.filter { $0.clonedCount(writtenUIDs) > 0 } : groups
    }

    /// True while there's search text — the content area shows global results.
    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Colour groups matching the search across every material and type.
    var searchResults: [ColorGroup] {
        guard isSearching else { return [] }
        return Catalogue.searchGroups(entries, onlyFull: onlyFullSpools, query: query)
    }

    /// Jump to a search result: navigate the sidebar to its material + type and
    /// select the colour, then clear the search so the normal grid takes over.
    func openSearchResult(_ g: ColorGroup) {
        let targetID = "\(g.material)|\(g.type)|\(g.color)|\(g.note)"
        query = ""
        selectedMaterial = g.material            // resets type + colour via didSet
        selectedTypeID = "\(g.material)/\(g.type)"
        selectedColorID = targetID
    }

    var selectedGroup: ColorGroup? { colorGroups.first { $0.id == selectedColorID } }

    var target: Filament? {
        guard let g = selectedGroup else { return nil }
        if let id = chosenTagID, let chosen = g.tags.first(where: { $0.id == id }) { return chosen }
        return g.pick(writtenUIDs)
    }

    var isLoadingSelection: Bool {
        guard let t = selectedType, let p = loadingPath else { return false }
        return p == repoPath(for: t)
    }

    // MARK: Derived — card + drawer

    /// What the card on the reader is, looked up in the library.
    var cardMatch: (name: String, isClone: Bool)? {
        guard let uid = scan?.uid else { return nil }
        if let e = entries.first(where: { $0.uid.caseInsensitiveCompare(uid) == .orderedSame }) {
            return (e.name, written.contains(uid))
        }
        if let w = written.entry(uid) { return (w.filament, true) }
        return nil
    }

    var myTags: [WrittenEntry] { written.all }
    func rgbForUID(_ uid: String) -> String? { entries.first { $0.uid == uid }?.rgb ?? written.entry(uid)?.rgb }

    /// The owned tags in one scope (shared vs cloned), newest first.
    private func scopeTags(_ scope: OwnedScope) -> [WrittenEntry] {
        written.all.filter { $0.shared == (scope == .shared) }
    }

    /// An owned tag's material + full type — from the library where the UID is
    /// known, else from the fields recorded when it was written, else recovered
    /// from the stored name ("<type> · <colour>", e.g. "PETG HF · White") for
    /// older records, else "Other".
    func ownedMaterialType(_ e: WrittenEntry) -> (material: String, type: String) {
        if let f = entries.first(where: { $0.uid.caseInsensitiveCompare(e.uid) == .orderedSame }) {
            return (f.materialLabel, f.typeLabel)
        }
        // Type: the stored field, else the part before " · " in the recorded name.
        let type: String = {
            if let t = e.type, !t.isEmpty { return t }
            return e.filament.components(separatedBy: " · ").first?
                .trimmingCharacters(in: .whitespaces) ?? ""
        }()
        guard !type.isEmpty else { return ("Other", "Other") }
        // Material: the stored field, else the first word of the type (PETG, PLA…).
        let material: String = {
            if let c = e.category, !c.isEmpty { return c }
            return type.split(separator: " ").first.map(String.init) ?? type
        }()
        return (material, type)
    }

    /// Materials that have at least one tag in this scope — the sidebar rows under
    /// Shared / Cloned.
    func ownedMaterials(_ scope: OwnedScope) -> [String] {
        var set = Set<String>()
        for e in scopeTags(scope) { set.insert(ownedMaterialType(e).material) }
        return set.sorted(by: Catalogue.caseless)
    }

    /// Full type labels under a material that have tags in this scope — the second
    /// column once a material is picked.
    func ownedTypes(_ scope: OwnedScope, material: String) -> [String] {
        var set = Set<String>()
        for e in scopeTags(scope) where ownedMaterialType(e).material == material {
            set.insert(ownedMaterialType(e).type)
        }
        return set.sorted(by: Catalogue.caseless)
    }

    /// The actual tags for a scope + material + type — the grid.
    func ownedTags(_ scope: OwnedScope, material: String, type: String) -> [WrittenEntry] {
        scopeTags(scope).filter {
            let mt = ownedMaterialType($0); return mt.material == material && mt.type == type
        }
    }

    func ownedTagCount(_ scope: OwnedScope, material: String) -> Int {
        scopeTags(scope).reduce(0) { ownedMaterialType($1).material == material ? $0 + 1 : $0 }
    }

    /// Colour label for an owned tag tile, from the library where possible.
    func ownedColour(_ e: WrittenEntry) -> String {
        entries.first(where: { $0.uid.caseInsensitiveCompare(e.uid) == .orderedSame })?.colorLabel ?? e.filament
    }

    /// Enter owned-browse at a material: clear the catalogue selection (so its rails
    /// show nothing) and show this scope's types in the second column.
    func selectOwnedMaterial(_ scope: OwnedScope, _ material: String) {
        query = ""
        enteringOwned = true
        selectedMaterial = nil          // didSet is guarded by enteringOwned
        enteringOwned = false
        ownedScope = scope
        ownedMaterial = material
        ownedType = nil
    }

    func selectOwnedType(_ material: String, _ type: String) {
        ownedMaterial = material
        ownedType = type
    }

    /// Select a catalogue material (and leave owned-browse). Handles the re-click
    /// case where selectedMaterial is already this one but we're in owned-browse.
    func selectMaterial(_ m: String) {
        if selectedMaterial == m {
            ownedScope = nil; ownedMaterial = nil; ownedType = nil
        } else {
            selectedMaterial = m    // materialSelected() resets type/colour + owned
        }
    }

    /// Open an owned tag in the catalogue grid by navigating to its colour, if it's
    /// in the loaded library (this also leaves owned-browse).
    func openOwnedTag(_ e: WrittenEntry) {
        guard let f = entries.first(where: { $0.uid.caseInsensitiveCompare(e.uid) == .orderedSame }) else {
            toast(.info, "Not in the loaded library", "\(e.filament) isn't in the catalogue yet, so there's no tile to open.")
            return
        }
        query = ""
        selectedMaterial = f.materialLabel
        selectedTypeID = "\(f.materialLabel)/\(f.typeLabel)"
        selectedColorID = "\(f.materialLabel)|\(f.typeLabel)|\(f.color)|\(f.note)"
    }

    var autoMethod: WriteMode? { methodFor(scan?.kind) }
    private func methodFor(_ kind: MagicKind?) -> WriteMode? {
        switch kind {
        case .fuid, .cuid: return .restore
        case .ufuid:       return .ufuid
        case .gen1, .plain, .unknown, .none: return nil
        }
    }
    var autoMethodLabel: String? {
        switch autoMethod {
        case .restore?: return "restore --force"
        case .ufuid?:   return "cload + UFUID seal"
        default: return nil
        }
    }

    /// Write is allowed as soon as a colour is chosen — the card is detected at
    /// write time, so no manual Scan is needed.
    var canWrite: Bool { !busy && target != nil }

    private var token: String? { githubToken.isEmpty ? nil : githubToken }

    // MARK: Lifecycle

    func onAppear() {
        guard catalog == nil else { return }
        refreshClient()
        refreshPorts()
        catalog = Catalog.load()
        entries = catalog?.entries ?? []
        writtenUIDs = written.uids
        if catalog == nil { status = "Couldn't load the built-in catalogue." }
        let rail = materialRail
        if let first = (rail.favourites + rail.others).first {
            selectedMaterial = first.material
            selectedTypeID = first.types.first?.id
        }
        loadQueue()
        startPolling()
        Task { await checkFreshness() }
        // GitHub sign-in is checked lazily (when the token is first needed), not
        // at launch — so there's no Keychain prompt on startup.
    }

    func refreshClient() { clientURL = Pm3.locateClient(custom: clientPath) }

    func refreshPorts() {
        ports = Pm3.ports()
        if port.isEmpty || !ports.contains(port) { port = ports.first ?? "" }
    }

    // MARK: Polling

    func startPolling() {
        pollTask?.cancel()
        guard pollingEnabled, clientURL != nil, !port.isEmpty else { scan = nil; return }
        let seconds = UInt64(max(2, pollSeconds))
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollOnce()
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            }
        }
    }

    private func pollOnce() async {
        // Polling pauses during a capture (busy) and while a client run is in
        // flight, but otherwise keeps running so the bottom-bar UID is a live
        // reading, not a frozen last value.
        guard pollingEnabled, !busy, !clientInFlight,
              let client = clientURL, !port.isEmpty else { return }
        let r = await clientRun(label: "Checking reader", client: client, port: port,
                                [MfCommand.info], timeout: 20, logIt: false)
        if let uid = MfCommand.parseUID(r.output) {
            scan = ScanResult(uid: uid, kind: MfCommand.magicKind(r.output), raw: r.output)
        } else if r.succeeded {
            scan = nil
        }
    }

    // MARK: Sidebar interaction

    private func materialSelected() {
        selectedTypeID = nil
        selectedColorID = nil
        // Picking a catalogue material leaves owned-browse (unless we're the one
        // clearing the selection to enter it).
        if !enteringOwned { ownedScope = nil; ownedMaterial = nil; ownedType = nil }
        if let m = selectedMaterial { Task { await refreshMaterial(m) } }
    }

    private func typeSelected() {
        selectedColorID = nil
        chosenTagID = nil
        if let t = selectedType {
            if selectedMaterial != t.material { selectedMaterial = t.material }
            Task { await refreshType(t) }
        }
    }

    private func colorSelected() {
        chosenTagID = nil
        if let g = selectedGroup { Task { await fillMetadata(g) } }
    }

    /// Open a type's colours from the overview grid.
    func openType(_ o: TypeOverview) {
        selectedTypeID = TypeItem(material: o.material, full: o.type, short: o.short).id
    }

    func unmark(_ uid: String) {
        written.unmark(uid)
        writtenUIDs = written.uids
    }

    // MARK: Freshness (unchanged behaviour)

    func checkFreshness() async {
        freshness = .checking
        guard let cat = catalog, let api = cat.api else { freshness = .offline; return }
        guard let sha = await GitHub.headSha(api: api, branch: cat.branch, token: token) else {
            freshness = .offline; return
        }
        headSha = sha
        if sha == cat.builtSha { freshness = .upToDate; return }
        freshness = .stale
        restoreLiveCache(sha: sha)
        if let m = selectedMaterial { await refreshMaterial(m) }
        if let t = selectedType { await refreshType(t) }
    }

    func refreshCatalogue() {
        Task {
            await GitHub.clearCache()
            refreshedPaths = []; refreshedMaterials = []
            await checkFreshness()
        }
    }

    private func refreshMaterial(_ material: String) async {
        guard freshness == .stale, !refreshedMaterials.contains(material),
              let cat = catalog, let api = cat.api else { return }
        guard let names = await GitHub.subfolders(atPath: material, api: api,
                                                  branch: cat.branch, token: token) else { return }
        let known = Set(entries.filter { $0.materialLabel == material }.map(\.typeLabel))
        let extra = Set(names).subtracting(known)
        if !extra.isEmpty { liveTypes[material, default: []].formUnion(extra) }
        refreshedMaterials.insert(material)
        saveLiveCache()
    }

    private func refreshType(_ t: TypeItem) async {
        guard freshness == .stale, let cat = catalog, let api = cat.api else { return }
        let path = repoPath(for: t)
        guard !refreshedPaths.contains(path), loadingPath != path else { return }
        loadingPath = path
        defer { if loadingPath == path { loadingPath = nil } }
        guard let found = await GitHub.newEntries(
            underPath: path, api: api, branch: cat.branch, token: token,
            knownPaths: Set(entries.map(\.dump)), knownUIDs: Set(entries.map(\.uid))
        ) else { return }
        refreshedPaths.insert(path)
        if !found.isEmpty { entries += found; liveAdditions += found }
        saveLiveCache()
    }

    private func repoPath(for t: TypeItem) -> String { "\(t.material)/\(t.full)" }

    private func fillMetadata(_ g: ColorGroup) async {
        guard let cat = catalog else { return }
        let missing = g.tags.filter { $0.made == nil || $0.rgb == nil }
        guard !missing.isEmpty else { return }
        for tag in missing {
            guard let data = try? await Downloader.fetchDump(for: tag, raw: cat.raw) else { continue }
            let updated = tag.withDumpMetadata(data)
            if let i = entries.firstIndex(where: { $0.id == tag.id }) { entries[i] = updated }
            if let j = liveAdditions.firstIndex(where: { $0.id == tag.id }) { liveAdditions[j] = updated }
        }
        saveLiveCache()
    }

    private var liveCacheURL: URL { Pm3.homeDirectory.appendingPathComponent("live-cache.json") }

    private func saveLiveCache() {
        guard let sha = headSha else { return }
        let cache = LiveCache(sha: sha, entries: liveAdditions,
                              paths: Array(refreshedPaths), materials: Array(refreshedMaterials),
                              types: liveTypes.mapValues { Array($0) })
        try? FileManager.default.createDirectory(at: Pm3.homeDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cache) { try? data.write(to: liveCacheURL) }
    }

    private func restoreLiveCache(sha: String) {
        guard let data = try? Data(contentsOf: liveCacheURL),
              let cache = try? JSONDecoder().decode(LiveCache.self, from: data),
              cache.sha == sha else { return }
        let known = Set(entries.map(\.dump))
        entries += cache.entries.filter { !known.contains($0.dump) }
        liveAdditions = cache.entries
        refreshedPaths = Set(cache.paths)
        refreshedMaterials = Set(cache.materials)
        liveTypes = cache.types.mapValues { Set($0) }
    }

    // MARK: Toasts + log

    func toast(_ kind: Toast.Kind, _ title: String, _ message: String = "", log: Bool = false) {
        let t = Toast(kind: kind, title: title, message: message, showLogLink: log)
        toasts.append(t)
        if kind != .error {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                self?.toasts.removeAll { $0.id == t.id }
            }
        }
    }
    func dismiss(_ toast: Toast) { toasts.removeAll { $0.id == toast.id } }

    // MARK: Manual scan (still available)

    func scanCard() {
        run(label: "Scanning card…") { client, port in
            let r = await self.clientRun(label: "Scan", client: client, port: port, [MfCommand.info], timeout: 30)
            if let uid = MfCommand.parseUID(r.output) {
                self.scan = ScanResult(uid: uid, kind: MfCommand.magicKind(r.output), raw: r.output)
                self.toast(.info, "Card \(uid)", MfCommand.magicKind(r.output).label)
            } else {
                self.scan = nil
                self.toast(r.succeeded ? .info : .error,
                           r.succeeded ? "No card on the antenna" : "Scan failed",
                           r.succeeded ? "Place a card flat on the HF antenna." : "See the log for details.",
                           log: !r.succeeded)
            }
        }
    }

    // MARK: Write (no manual scan needed)

    func writeAuto() { performWrite(forced: nil) }
    func write(_ mode: WriteMode) { performWrite(forced: mode) }

    private func performWrite(forced: WriteMode?) {
        guard let tag = target, let cat = catalog else { toast(.error, "Pick a colour first"); return }
        run(label: "Writing \(tag.name)…") { client, port in
            // 1. Detect the card now, so no manual Scan is needed.
            let info = await self.clientRun(label: "Detect card", client: client, port: port, [MfCommand.info], timeout: 30)
            guard let cardUID = MfCommand.parseUID(info.output) else {
                self.scan = nil
                self.toast(.error, "No card on the antenna", "Place one card flat on the HF antenna and try again.", log: true)
                return
            }
            let kind = MfCommand.magicKind(info.output)
            self.scan = ScanResult(uid: cardUID, kind: kind, raw: info.output)

            let mode = forced ?? self.methodFor(kind)
            guard let mode else {
                let why = kind == .gen1
                    ? "Gen 1 magic cards aren't compatible — the AMS rejects them. Use a Gen4 FUID or UFUID."
                    : kind == .plain
                    ? "This card has no magic capabilities, so its UID can't be changed. Use a Gen4 FUID or UFUID."
                    : "Couldn't identify a writable magic card. Use a Gen4 FUID or UFUID."
                self.toast(.error, "Can't clone onto this card (\(kind.label))", why)
                return
            }
            // CUID is writable but unreliable — warn on the automatic path.
            if forced == nil && kind == .cuid {
                self.toast(.info, "CUID is unreliable",
                           "The AMS can overwrite block 0 and brick a CUID. A Gen4 FUID or UFUID is recommended.")
            }

            // 2. Fetch files and build the write command(s).
            let files: (dump: String, key: String?)
            do { files = try await Downloader.ensureFiles(for: tag, raw: cat.raw) }
            catch { self.toast(.error, "Couldn't fetch the tag", error.localizedDescription); return }

            let writeCommands: [String]
            switch mode {
            case .cload, .ufuid:
                writeCommands = [MfCommand.loadGen1a(dumpPath: files.dump)]
            case .restore, .restoreKeyed:
                guard let keyPath = files.key else {
                    self.toast(.error, "No key file", "This tag has no key file in the library, so it can't be restored.")
                    return
                }
                writeCommands = [mode == .restoreKeyed
                    ? MfCommand.restoreToKeyedCard(dumpPath: files.dump, keyPath: keyPath)
                    : MfCommand.restoreToBlankCard(dumpPath: files.dump, keyPath: keyPath)]
            case .block0Only:
                guard let hex = self.block0Hex(dumpPath: files.dump) else {
                    self.toast(.error, "Couldn't read block 0 from the dump"); return
                }
                writeCommands = [MfCommand.writeBlock0(data: hex)]
            }

            // 3. Write.
            self.status = "Writing \(tag.name) (\(tag.uid))…"
            let w = await self.clientRun(label: "Write \(tag.name)", client: client, port: port, writeCommands, timeout: 180)
            guard w.succeeded else { self.toast(.error, "Write failed", "\(tag.name) was not written.", log: true); return }

            // 4. Verify the UID took.
            let v = await self.clientRun(label: "Verify", client: client, port: port, [MfCommand.info], timeout: 30)
            let uid = MfCommand.parseUID(v.output)
            if let uid { self.scan = ScanResult(uid: uid, kind: MfCommand.magicKind(v.output), raw: v.output) }
            guard let uid, uid.caseInsensitiveCompare(tag.uid) == .orderedSame else {
                self.toast(.error, "Write finished but didn't verify",
                           "The card reads \(uid ?? "nothing") instead of \(tag.uid). Not marked as used.", log: true)
                return
            }

            // 5. UFUID must be sealed, or the AMS ignores it.
            if mode == .ufuid {
                self.status = "Sealing UFUID…"
                let s = await self.clientRun(label: "Seal UFUID", client: client, port: port,
                                             MfCommand.ufuidSeal, timeout: 60)
                if !s.succeeded {
                    self.written.mark(tag)
                    self.writtenUIDs = self.written.uids
                    self.chosenTagID = nil
                    self.toast(.error, "Written but not sealed",
                               "\(tag.name) was written, but sealing failed — the AMS may ignore it until it's sealed. See the log.", log: true)
                    return
                }
            }

            // 6. Mark the UID used.
            self.written.mark(tag)
            self.writtenUIDs = self.written.uids
            self.chosenTagID = nil
            self.toast(.ok, "Written and verified",
                       mode == .ufuid ? "\(tag.name): written and sealed; the card reads \(tag.uid)."
                                      : "\(tag.name): the card now reads \(tag.uid).")
        }
    }

    // MARK: Print holder

    func printHolder() {
        guard let tag = target else { toast(.error, "Pick a colour first"); return }
        do {
            try Holder.open(for: tag, templatePath: templatePath)
            toast(.ok, "Opened in Bambu Studio",
                  "Double-click the label text and paste (⌘V): \(tag.typeLabel) · \(tag.colorLabel).")
        } catch {
            toast(.error, "Couldn't print the holder", error.localizedDescription)
        }
    }

    // MARK: Share queue

    /// GitHub sign-in check behind the share queue's status line.
    func checkGitHubLogin() async {
        guard token != nil else { githubLogin = nil; return }
        githubChecking = true
        githubLogin = await GitHub.login(token: token)
        githubChecking = false
    }

    /// Read the saved token from the Keychain the first time it's actually needed
    /// (submitting), not at launch. A missing item reads back empty with no prompt.
    func ensureGitHubToken() {
        guard !tokenLoaded else { return }
        tokenLoaded = true
        let t = Keychain.load()
        if !t.isEmpty { githubToken = t }   // didSet verifies sign-in
    }

    /// Save a token the user just entered (the deliberate add/change moment).
    func setGitHubToken(_ raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.save(t)
        tokenLoaded = true
        hasSavedToken = !t.isEmpty
        UserDefaults.standard.set(hasSavedToken, forKey: "hasGitHubToken")
        githubToken = t   // didSet verifies sign-in
    }

    func clearGitHubToken() {
        Keychain.clear()
        hasSavedToken = false
        UserDefaults.standard.set(false, forKey: "hasGitHubToken")
        githubToken = ""
        githubLogin = nil
    }

    /// Open GitHub's "new token" page, pre-filled for this app's needs.
    func openTokenPage() {
        if let url = URL(string: "https://github.com/settings/tokens/new?scopes=public_repo&description=Filament%20Tags") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Open the share queue and capture whatever tag is on the reader now.
    func beginShare() {
        showShareDrawer = true
        captureTag()
    }

    /// Colour names already used for this material + type, offered in the queue's
    /// colour dropdown so names stay consistent. Falls back to the whole material
    /// if the exact type has none yet; the field stays editable for new colours.
    func colourOptions(category: String, type: String) -> [String] {
        let cat = category.lowercased(), typ = type.lowercased()
        var set = Set<String>()
        for e in entries where !e.color.isEmpty
            && e.materialLabel.lowercased() == cat && e.typeLabel.lowercased() == typ { set.insert(e.color) }
        if set.isEmpty {
            for e in entries where !e.color.isEmpty && e.materialLabel.lowercased() == cat { set.insert(e.color) }
        }
        return set.sorted { Catalogue.caseless($0, $1) }
    }

    /// The library colour name whose swatch matches this tag's RGB, for this exact
    /// material + type. Returns a name only when it's unambiguous (one colour has
    /// that RGB); a genuinely new or ambiguous colour returns nil so the user picks.
    func colourName(category: String, type: String, rgb: String?) -> String? {
        guard let rgb, !rgb.isEmpty else { return nil }
        let want = rgb.lowercased(), cat = category.lowercased(), typ = type.lowercased()
        func names(_ matchType: Bool) -> Set<String> {
            var s = Set<String>()
            for e in entries where !e.color.isEmpty
                && e.rgb?.lowercased() == want
                && e.materialLabel.lowercased() == cat
                && (!matchType || e.typeLabel.lowercased() == typ) {
                s.insert(e.color)
            }
            return s
        }
        let inType = names(true)
        if inType.count == 1 { return inType.first }
        if inType.count > 1 { return nil }          // same RGB, several names — ambiguous
        let inMaterial = names(false)
        return inMaterial.count == 1 ? inMaterial.first : nil
    }

    func removeFromQueue(_ id: QueuedTag.ID) { shareQueue.removeAll { $0.id == id } }

    /// Capture one genuine Bambu tag using the fast path — derive its keys from
    /// the UID, authenticate, and dump every block (~5 s) — then add it to the
    /// queue. No key cracking: a tag whose keys don't derive just reports an error.
    func captureTag() {
        guard !capturing else { return }
        run(label: "Reading tag…") { client, port in
            self.capturing = true
            defer { self.capturing = false; self.captureStatus = "" }

            self.captureStatus = "Detecting tag…"
            // Retry the detect: a weakly-coupled tag often isn't seen on the first
            // quick read but shows up a moment later.
            var uid: String? = nil
            var detectOut = ""
            for attempt in 1...3 {
                let info = await self.clientRun(label: "Detect card (try \(attempt))", client: client, port: port, [MfCommand.info], timeout: 30)
                detectOut = info.output
                if let u = MfCommand.parseUID(info.output) { uid = u; break }
                if attempt < 3 { try? await Task.sleep(nanoseconds: 300_000_000) }
            }
            guard let uid else {
                let multi = detectOut.lowercased().contains("multiple tags") || detectOut.lowercased().contains("collision")
                self.toast(.error,
                           multi ? "More than one tag in range" : "No tag on the reader",
                           multi ? "The reader sees more than one tag — move any others away (including queued tags near the reader), leaving just this one flat on the antenna."
                                 : "Place a genuine Bambu tag flat and centred on the antenna.", log: true)
                return
            }
            if MfCommand.magicKind(detectOut) != .plain {
                self.toast(.error, "That's a magic card", "Place a genuine Bambu tag — clones can't be shared."); return
            }
            if self.shareQueue.contains(where: { $0.uid.caseInsensitiveCompare(uid) == .orderedSame }) {
                self.toast(.info, "Already in the queue", "UID \(uid) is already waiting to be shared."); return
            }

            // Fast path: derive the sector keys, write a key file, dump with them.
            guard let keyData = BambuKeys.keyFile(uid: uid) else {
                self.toast(.error, "Couldn't derive keys", "\(uid) isn't a 4-byte Bambu UID."); return
            }
            let dir = Pm3.homeDirectory
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            let keyURL = dir.appendingPathComponent("hf-mf-\(uid)-key.bin")
            try? keyData.write(to: keyURL)
            let dumpURL = dir.appendingPathComponent("hf-mf-\(uid)-dump.bin")
            let jsonURL = dir.appendingPathComponent("hf-mf-\(uid)-dump.json")

            // A dump is good only if it actually carries this tag's UID and its key
            // data blocks (material, type, colour); collision chatter in the log
            // doesn't matter if the data came through.
            func isComplete(_ d: Data) -> Bool {
                guard d.count == 1024 else { return false }
                let block0 = Array(d.prefix(4)).map { String(format: "%02X", $0) }.joined()
                guard block0.caseInsensitiveCompare(uid) == .orderedSame else { return false }
                let hasData: (Int) -> Bool = { off in d.subdata(in: off..<(off + 16)).contains { $0 != 0 } }
                return hasData(32) && hasData(64) && hasData(80)   // material, type, colour+weight
            }

            // Retry a couple of times: a flaky/weakly-coupled tag often completes
            // on a second pass. Stops as soon as a full dump comes through, so a
            // clean tag adds no extra time.
            var data: Data? = nil
            var lastCollided = false
            for attempt in 1...3 {
                self.captureStatus = attempt == 1 ? "Reading \(uid)…" : "Reading \(uid) — try \(attempt)…"
                // Clear stale dump files so the client writes the exact name we read
                // back (it appends -001, -002… when one already exists).
                if let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
                    for n in names where n.hasPrefix("hf-mf-\(uid)-dump")
                        && (n.hasSuffix(".bin") || n.hasSuffix(".json") || n.hasSuffix(".eml")) {
                        try? FileManager.default.removeItem(at: dir.appendingPathComponent(n))
                    }
                }
                let dumpRun = await self.clientRun(label: "Dump \(uid) (try \(attempt))", client: client, port: port,
                                                   [MfCommand.dumpWithKeys(keyPath: keyURL.path)], timeout: 60)
                lastCollided = dumpRun.output.lowercased().contains("multiple tags")
                    || dumpRun.output.lowercased().contains("collision")
                if let d = try? Data(contentsOf: dumpURL), isComplete(d) { data = d; break }
                if attempt < 3 { try? await Task.sleep(nanoseconds: 300_000_000) }
            }
            guard let data else {
                self.toast(.error,
                           lastCollided ? "More than one tag in range" : "Read came back incomplete",
                           lastCollided
                             ? "The reader sees more than one tag — move any others away (including queued tags near the reader), leaving just this one flat on the antenna."
                             : "The tag isn't coupling well — some blocks wouldn't read after a few tries. Lay it flat and dead-centre on the antenna (not angled or on the edge) and try again.",
                           log: true)
                return
            }

            self.captureStatus = "Finalising…"
            let read = Contribute.parse(uid: uid, dump: data,
                                        jsonPath: FileManager.default.fileExists(atPath: jsonURL.path) ? jsonURL : nil,
                                        dumpPath: dumpURL, keyPath: keyURL, allEntries: self.entries)
            let jsonData = try? Data(contentsOf: jsonURL)
            let item = QueuedTag(uid: uid, category: read.category, type: read.type, rgb: read.rgb,
                                 grams: read.grams, made: read.made,
                                 // Auto-name only on an exact RGB match for this type; else blank.
                                 colour: self.colourName(category: read.category, type: read.type, rgb: read.rgb) ?? "",
                                 suggestedNames: read.suggestedNames,
                                 dumpData: data, keyData: keyData, jsonData: jsonData)
            self.shareQueue.append(item)
            self.toast(.ok, "Added to the share queue", "\(read.category) · \(read.type) — you can remove the tag now.")
        }
    }

    /// Submit the whole queue as one pull request. Loads the token lazily, and if
    /// there's none saved, opens the Connect-GitHub sheet instead of failing.
    func submitQueue() {
        guard !shareQueue.isEmpty else { return }
        if let unnamed = shareQueue.first(where: { $0.colour.trimmingCharacters(in: .whitespaces).isEmpty }) {
            toast(.error, "Name every colour", "UID \(unnamed.uid) still needs a colour name."); return
        }
        ensureGitHubToken()                       // first Keychain read, in context
        guard token != nil else { showGitHubConnect = true; return }
        performSubmit()
    }

    /// Save the token the user just entered in the Connect sheet, then submit.
    func saveTokenAndSubmit(_ raw: String) {
        setGitHubToken(raw)
        showGitHubConnect = false
        guard token != nil else { toast(.error, "No token entered"); return }
        performSubmit()
    }

    private func performSubmit() {
        guard let token, !shareQueue.isEmpty else { return }
        submitting = true
        Task {
            do {
                var files: [(path: String, data: Data)] = []
                for q in shareQueue { files += Contribute.files(for: q) }
                let n = shareQueue.count
                let title = n == 1
                    ? "Add \(shareQueue[0].type) · \(shareQueue[0].colour) (\(shareQueue[0].uid))"
                    : "Add \(n) Bambu filament tags"
                let body = "Tags scanned with Filament Tags.\n\n"
                    + shareQueue.map { "- \($0.category) · \($0.type) · \($0.colour) — UID \($0.uid)" }.joined(separator: "\n")
                let result = try await GitHubPR.submit(upstream: Contribute.upstream, files: files,
                                                       title: title, body: body, token: token)
                // Keep the tags we own in My tags so there's no need to re-clone them.
                for q in self.shareQueue {
                    self.written.markShared(uid: q.uid,
                                            filament: "\(q.type) · \(q.colour)", rgb: q.rgb,
                                            category: q.category, type: q.type)
                }
                self.writtenUIDs = self.written.uids
                self.submitting = false
                self.shareQueue.removeAll()
                self.showShareDrawer = false
                self.toast(.ok, "Pull request opened", "Thanks for contributing! \(result.url)")
            } catch {
                self.submitting = false
                self.toast(.error, "Couldn't open the pull request", error.localizedDescription)
            }
        }
    }

    // MARK: Share queue persistence

    private var queueURL: URL { Pm3.homeDirectory.appendingPathComponent("share-queue.json") }

    private func saveQueue() {
        try? FileManager.default.createDirectory(at: Pm3.homeDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(shareQueue) { try? data.write(to: queueURL) }
    }

    private func loadQueue() {
        guard let data = try? Data(contentsOf: queueURL),
              let q = try? JSONDecoder().decode([QueuedTag].self, from: data) else { return }
        shareQueue = q
    }

    // MARK: Client plumbing

    private func run(label: String, _ body: @escaping @MainActor (URL, String) async -> Void) {
        guard !busy else { return }
        guard let client = clientURL else { toast(.error, "No proxmark3 client found", "Set its path in Settings."); return }
        guard !port.isEmpty else { toast(.error, "No Proxmark3 port selected", "Plug in the device, then pick its port."); return }
        busy = true
        status = label
        Task {
            await body(client, port)
            self.busy = false
            self.status = ""
        }
    }

    /// Serialises all client access (only one process can own the device) and,
    /// unless told otherwise, records the command in the log.
    @discardableResult
    private func clientRun(label: String, client: URL, port: String, _ commands: [String],
                           timeout: TimeInterval, logIt: Bool = true) async -> Pm3Result {
        while clientInFlight { try? await Task.sleep(nanoseconds: 60_000_000) }
        clientInFlight = true
        defer { clientInFlight = false }
        let r = await Task.detached { Pm3.run(client: client, port: port, commands: commands, timeout: timeout) }.value
        if logIt {
            logStore.add(CommandLog(time: Date(), label: label,
                                    command: commands.joined(separator: "; "), output: r.output, ok: r.succeeded))
        }
        return r
    }

    private func block0Hex(dumpPath: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: dumpPath)), data.count >= 16 else { return nil }
        return data.prefix(16).map { String(format: "%02X", $0) }.joined()
    }
}
