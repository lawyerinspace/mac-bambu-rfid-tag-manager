import Foundation

enum DownloadError: LocalizedError {
    case badURL
    case http(Int)
    case wrongSize(got: Int, want: String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "Couldn't form the download URL for that tag."
        case .http(let code): return "GitHub returned HTTP \(code) for that file."
        case .wrongSize(let got, let want): return "Downloaded file was \(got) bytes, expected \(want)."
        case .transport(let m): return "Download failed: \(m)"
        }
    }
}

/// Fetches a tag's dump and key from the repo on demand and caches them under a
/// space-free directory, so nothing is stored until you actually write a tag.
enum Downloader {
    /// Where fetched dumps live. No spaces: the client's command parser splits
    /// on them.
    static var cacheDirectory: URL {
        Pm3.homeDirectory.appendingPathComponent("cache", isDirectory: true)
    }

    /// Ensures the dump (and key, if the tag has one) are present locally, then
    /// returns their absolute paths. Re-uses a cached copy of the right size.
    static func ensureFiles(for f: Filament, raw: String) async throws -> (dump: String, key: String?) {
        let fm = FileManager.default
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        let dumpURL = cacheDirectory.appendingPathComponent(f.cacheDumpName)
        if sizeOf(dumpURL) != 1024 {
            let data = try await fetch(repoPath: f.dump, raw: raw)
            guard data.count == 1024 else { throw DownloadError.wrongSize(got: data.count, want: "1024") }
            try data.write(to: dumpURL)
        }

        var keyPath: String?
        if let keyRepoPath = f.key {
            let keyURL = cacheDirectory.appendingPathComponent(f.cacheKeyName)
            if sizeOf(keyURL) == nil {
                let data = try await fetch(repoPath: keyRepoPath, raw: raw)
                // 1K key files are 16 sectors * 2 keys * 6 bytes = 192 bytes.
                guard data.count == 192 else { throw DownloadError.wrongSize(got: data.count, want: "192") }
                try data.write(to: keyURL)
            }
            keyPath = keyURL.path
        }
        return (dumpURL.path, keyPath)
    }

    /// Just the dump (cached), for reading a tag's metadata without its key.
    static func fetchDump(for f: Filament, raw: String) async throws -> Data {
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let url = cacheDirectory.appendingPathComponent(f.cacheDumpName)
        if sizeOf(url) == 1024, let cached = try? Data(contentsOf: url) { return cached }
        let data = try await fetch(repoPath: f.dump, raw: raw)
        guard data.count == 1024 else { throw DownloadError.wrongSize(got: data.count, want: "1024") }
        try data.write(to: url)
        return data
    }

    private static func fetch(repoPath: String, raw: String) async throws -> Data {
        // raw already ends in ".../<branch>/"; append the path, percent-encoding
        // each segment so spaces in folder names survive.
        let segmentAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: " /"))
        let encoded = repoPath.split(separator: "/").map { segment -> String in
            String(segment).addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? String(segment)
        }.joined(separator: "/")
        guard let url = URL(string: raw + encoded) else { throw DownloadError.badURL }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw DownloadError.http(http.statusCode)
            }
            return data
        } catch let e as DownloadError {
            throw e
        } catch {
            throw DownloadError.transport(error.localizedDescription)
        }
    }

    private static func sizeOf(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
    }
}
