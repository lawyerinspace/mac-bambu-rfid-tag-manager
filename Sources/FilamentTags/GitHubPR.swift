import Foundation

/// Opens a pull request against the library repo: fork → branch → add files →
/// PR, using the user's token. Every step reports a clear error; nothing here
/// touches the repo without the user pressing the button.
enum GitHubPR {
    struct PRError: LocalizedError {
        let step: String
        let detail: String
        var errorDescription: String? { "\(step) failed: \(detail)" }
    }

    struct Result { let url: String; let branch: String }

    /// upstream is "owner/repo"; files are (repo-relative path, bytes).
    static func submit(upstream: String, files: [(path: String, data: Data)],
                       title: String, body: String, token: String) async throws -> Result {
        guard !token.isEmpty else { throw PRError(step: "Sign-in", detail: "no GitHub token set in Settings") }
        let repoName = upstream.split(separator: "/").last.map(String.init) ?? "Bambu-Lab-RFID-Library"

        let login = try await whoami(token)
        try await ensureFork(upstream: upstream, login: login, repo: repoName, token: token)
        let base = try await defaultBranchSha(owner: login, repo: repoName, token: token)
        let branch = "tag-\(files.first?.path.split(separator: "/").dropLast().last.map(String.init) ?? "add")-\(Int(Date().timeIntervalSince1970))"
            .replacingOccurrences(of: " ", with: "-")
        try await createBranch(owner: login, repo: repoName, branch: branch, sha: base, token: token)
        for f in files {
            try await putFile(owner: login, repo: repoName, path: f.path, data: f.data,
                              branch: branch, message: "Add \(f.path)", token: token)
        }
        let url = try await openPR(upstream: upstream, head: "\(login):\(branch)", base: "main",
                                   title: title, body: body, token: token)
        return Result(url: url, branch: branch)
    }

    // MARK: steps

    private static func whoami(_ token: String) async throws -> String {
        let (code, data) = try await request("GET", "https://api.github.com/user", token: token)
        guard code == 200, let j = json(data), let login = j["login"] as? String else {
            throw PRError(step: "Sign-in", detail: apiMessage(data) ?? "HTTP \(code) — check the token")
        }
        return login
    }

    private static func ensureFork(upstream: String, login: String, repo: String, token: String) async throws {
        // Already forked?
        let (code, _) = try await request("GET", "https://api.github.com/repos/\(login)/\(repo)", token: token)
        if code == 200 { return }
        _ = try await request("POST", "https://api.github.com/repos/\(upstream)/forks", token: token)
        // Forking is asynchronous on GitHub's side — wait for it to appear.
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let (c, _) = try await request("GET", "https://api.github.com/repos/\(login)/\(repo)", token: token)
            if c == 200 { return }
        }
        throw PRError(step: "Fork", detail: "the fork didn't become ready in time — try again in a minute")
    }

    private static func defaultBranchSha(owner: String, repo: String, token: String) async throws -> String {
        let (code, data) = try await request("GET",
            "https://api.github.com/repos/\(owner)/\(repo)/git/ref/heads/main", token: token)
        guard code == 200, let j = json(data), let obj = j["object"] as? [String: Any],
              let sha = obj["sha"] as? String else {
            throw PRError(step: "Read branch", detail: apiMessage(data) ?? "HTTP \(code)")
        }
        return sha
    }

    private static func createBranch(owner: String, repo: String, branch: String, sha: String, token: String) async throws {
        let body: [String: Any] = ["ref": "refs/heads/\(branch)", "sha": sha]
        let (code, data) = try await request("POST",
            "https://api.github.com/repos/\(owner)/\(repo)/git/refs", token: token, body: body)
        guard code == 201 || code == 200 else {
            throw PRError(step: "Create branch", detail: apiMessage(data) ?? "HTTP \(code)")
        }
    }

    private static func putFile(owner: String, repo: String, path: String, data: Data,
                                branch: String, message: String, token: String) async throws {
        let enc = path.split(separator: "/").map { seg -> String in
            String(seg).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed
                .subtracting(CharacterSet(charactersIn: " /"))) ?? String(seg)
        }.joined(separator: "/")
        let body: [String: Any] = [
            "message": message,
            "content": data.base64EncodedString(),
            "branch": branch,
        ]
        let (code, resp) = try await request("PUT",
            "https://api.github.com/repos/\(owner)/\(repo)/contents/\(enc)", token: token, body: body)
        guard code == 201 || code == 200 else {
            throw PRError(step: "Add \(path)", detail: apiMessage(resp) ?? "HTTP \(code)")
        }
    }

    private static func openPR(upstream: String, head: String, base: String,
                              title: String, body: String, token: String) async throws -> String {
        let payload: [String: Any] = ["title": title, "head": head, "base": base, "body": body,
                                      "maintainer_can_modify": true]
        let (code, data) = try await request("POST",
            "https://api.github.com/repos/\(upstream)/pulls", token: token, body: payload)
        guard code == 201, let j = json(data), let url = j["html_url"] as? String else {
            throw PRError(step: "Open PR", detail: apiMessage(data) ?? "HTTP \(code)")
        }
        return url
    }

    // MARK: request helper

    private static func request(_ method: String, _ urlString: String, token: String,
                                body: [String: Any]? = nil) async throws -> (Int, Data) {
        guard let url = URL(string: urlString) else { throw PRError(step: method, detail: "bad URL") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("FilamentTags", forHTTPHeaderField: "User-Agent")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (code, data)
        } catch {
            throw PRError(step: method, detail: error.localizedDescription)
        }
    }

    private static func json(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func apiMessage(_ data: Data) -> String? {
        (json(data)?["message"] as? String)
    }
}
