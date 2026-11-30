import Foundation

/// Live freshness against the GitHub repo, layered on top of the bundled index.
///
/// On launch the app compares the repo's HEAD sha with the sha the bundled index
/// was built from. If they match, nothing more is fetched. If they differ:
///  - expanding a material lists its type folders (one small non-recursive call)
///    so brand-new types show up in the sidebar;
///  - selecting a type fetches just that type's subtree (recursive) and merges
///    tags the bundle doesn't have.
/// Fetching per type rather than per material matters: the PLA subtree alone is
/// ~7MB, over GitHub's truncation limit; the largest single type is ~3MB.
/// Every call is best-effort — on failure the app keeps using the bundle.
enum GitHub {

    /// Current HEAD sha of the branch, or nil if unreachable.
    static func headSha(api: String, branch: String, token: String?) async -> String? {
        guard let url = URL(string: "\(api)commits/\(branch)"),
              let data = try? await get(url, token: token),
              let commit = try? JSONDecoder().decode(GHCommit.self, from: data) else { return nil }
        return commit.sha
    }

    /// Names of the immediate subfolders at a repo path like "PETG".
    static func subfolders(atPath path: String, api: String, branch: String, token: String?) async -> [String]? {
        guard let sha = await treeSha(forPath: path, api: api, branch: branch, token: token),
              let entries = await listing(sha: sha, api: api, token: token) else { return nil }
        return entries.filter { $0.type == "tree" }.map(\.path)
    }

    /// Tags under a repo folder (e.g. "PLA/PLA Basic") that aren't already known.
    /// Returns nil on any failure, including a truncated response, so a partial
    /// listing is never mistaken for a complete one.
    static func newEntries(underPath path: String, api: String, branch: String, token: String?,
                           knownPaths: Set<String>, knownUIDs: Set<String>) async -> [Filament]? {
        guard let sha = await treeSha(forPath: path, api: api, branch: branch, token: token),
              let enc = sha.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(api)git/trees/\(enc)?recursive=1"),
              let data = try? await get(url, token: token),
              let tree = try? JSONDecoder().decode(GHTree.self, from: data),
              tree.truncated != true else { return nil }

        // Key file per folder, from the same listing.
        var keyInDir: [String: String] = [:]
        for e in tree.tree where e.type == "blob" && e.path.hasSuffix("-key.bin") {
            keyInDir[(e.path as NSString).deletingLastPathComponent] = e.path
        }

        var out: [Filament] = []
        var seen = Set<String>()
        for e in tree.tree where e.type == "blob" && e.path.hasSuffix("-dump.bin") {
            let full = "\(path)/\(e.path)"
            if knownPaths.contains(full) { continue }

            // Read levels by position from the repo root — Material/Type/Colour/
            // <UID folder>/file — as the index builder does. Don't infer the UID
            // folder from its name: some have typos (e.g. "55002230D"), and one
            // tag sits directly in its colour folder with no UID folder at all.
            let c = full.split(separator: "/").map(String.init)
            let n = c.count
            guard n >= 4 else { continue }
            let uidFolder = n >= 5 ? c[3] : ""
            let uid = uidFrom(file: c[n - 1], folder: uidFolder)
            guard !uid.isEmpty, !knownUIDs.contains(uid), seen.insert(uid).inserted else { continue }

            let note = uidFolder.isEmpty ? "" : noteFrom(folder: uidFolder)
            let category = c[0], type = c[1], color = c[2]
            let relDir = (e.path as NSString).deletingLastPathComponent
            out.append(Filament(
                uid: uid, category: category, type: type, color: color, note: note,
                grams: nil, made: nil, rgb: nil,
                name: labelName(type: type, color: color, note: note),
                dump: full,
                key: keyInDir[relDir].map { "\(path)/\($0)" }
            ))
        }
        return out
    }

    /// Forget cached folder listings, so a manual refresh re-reads the repo.
    static func clearCache() async { await cache.clear() }

    /// The GitHub login the token belongs to, or nil if the token is missing or
    /// invalid. Used to show sign-in status in the share queue.
    static func login(token: String?) async -> String? {
        guard let token, !token.isEmpty,
              let url = URL(string: "https://api.github.com/user"),
              let data = try? await get(url, token: token),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let login = j["login"] as? String else { return nil }
        return login
    }

    // MARK: internals

    private static let cache = ListingCache()

    /// Walks from the branch root to `path`, one cached non-recursive listing per
    /// level, and returns that folder's tree sha.
    private static func treeSha(forPath path: String, api: String, branch: String, token: String?) async -> String? {
        var sha = branch                                  // the root tree is addressable by branch name
        for component in path.split(separator: "/").map(String.init) {
            guard let entries = await listing(sha: sha, api: api, token: token),
                  let next = entries.first(where: { $0.type == "tree" && $0.path == component }) else { return nil }
            sha = next.sha
        }
        return sha
    }

    /// Non-recursive listing of one tree, cached for the session.
    private static func listing(sha: String, api: String, token: String?) async -> [GHEntry]? {
        if let hit = await cache.get(sha) { return hit }
        guard let enc = sha.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(api)git/trees/\(enc)"),
              let data = try? await get(url, token: token),
              let tree = try? JSONDecoder().decode(GHTree.self, from: data),
              tree.truncated != true else { return nil }
        await cache.set(sha, tree.tree)
        return tree.tree
    }

    private static func get(_ url: URL, token: String?) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("FilamentTags", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    /// UID from the client's filename convention (hf-mf-<UID>-dump.bin) first,
    /// because some folder names are malformed; the folder name is the fallback.
    private static func uidFrom(file: String, folder: String) -> String {
        if let r = file.range(of: #"^hf-mf-([0-9A-Fa-f]{8}|[0-9A-Fa-f]{14})-dump\.bin$"#, options: .regularExpression) {
            let name = String(file[r])
            return String(name.dropFirst("hf-mf-".count).dropLast("-dump.bin".count)).uppercased()
        }
        let head = folder.components(separatedBy: " - ").first ?? folder
        return head.filter { $0.isHexDigit }.uppercased()
    }

    private static func noteFrom(folder: String) -> String {
        let parts = folder.components(separatedBy: " - ")
        return parts.count > 1 ? parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces) : ""
    }

    private static func labelName(type: String, color: String, note: String) -> String {
        var s = [type, color].filter { !$0.isEmpty }.joined(separator: " · ")
        if !note.isEmpty { s += " (\(note))" }
        return s
    }
}

// MARK: - Decoding + cache

private struct GHCommit: Decodable { let sha: String }

private struct GHTree: Decodable {
    let tree: [GHEntry]
    let truncated: Bool?
}

struct GHEntry: Decodable, Sendable {
    let path: String
    let type: String
    let sha: String
}

private actor ListingCache {
    private var listings: [String: [GHEntry]] = [:]
    func get(_ sha: String) -> [GHEntry]? { listings[sha] }
    func set(_ sha: String, _ entries: [GHEntry]) { listings[sha] = entries }
    func clear() { listings = [:] }
}
