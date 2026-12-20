import Foundation

/// Downloads a file with progress reporting (0…1, or -1 while the size is unknown).
public final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let progress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var movedFile: URL?
    private var moveError: Error?

    private init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    public static let userAgent = "PortConnect/0.1 (macOS)"

    @discardableResult
    public static func download(_ url: URL, to destination: URL,
                                progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        try Paths.ensure(destination.deletingLastPathComponent())
        let delegate = Downloader(destination: destination, progress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.continuation = continuation
                session.downloadTask(with: request).resume()
            }
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                           totalBytesExpectedToWrite: Int64) {
        progress(totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : -1)
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            moveError = PortConnectError.message("Сервер ответил \(http.statusCode) на \(downloadTask.originalRequest?.url?.absoluteString ?? "запрос")")
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: location, to: destination)
            movedFile = destination
        } catch {
            moveError = error
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let continuation else { return }
        self.continuation = nil
        if let error { continuation.resume(throwing: error) }
        else if let moveError { continuation.resume(throwing: moveError) }
        else if let movedFile { continuation.resume(returning: movedFile) }
        else { continuation.resume(throwing: PortConnectError.message("Загрузка не удалась")) }
    }
}

/// Minimal GitHub Releases client used to find Wine / DXVK builds.
public enum GitHubReleases {
    public struct Asset: Decodable, Sendable {
        public let name: String
        public let browser_download_url: URL
        public let size: Int
    }

    public struct Release: Decodable, Sendable {
        public let tag_name: String
        public let name: String?
        public let prerelease: Bool
        public let draft: Bool
        public let assets: [Asset]
    }

    public static func releases(of repo: String) async throws -> [Release] {
        try JSONDecoder().decode([Release].self, from: try await get("repos/\(repo)/releases?per_page=30", what: repo))
    }

    /// Public repository names of a GitHub user (diagnostics).
    public static func repositories(of user: String) async throws -> [String] {
        struct Repo: Decodable { let name: String }
        let data = try await get("users/\(user)/repos?per_page=100&sort=updated", what: user)
        return try JSONDecoder().decode([Repo].self, from: data).map(\.name)
    }

    static func get(_ path: String, what: String) async throws -> Data {
        let url = URL(string: "https://api.github.com/" + path)!
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(Downloader.userAgent, forHTTPHeaderField: "User-Agent")
        if let token = ProcessInfo.processInfo.environment["GITHUB_TOKEN"], !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw PortConnectError.message("GitHub ответил \(http.statusCode) для \(what). Попробуйте позже.")
        }
        return data
    }

    /// The newest non-draft release (stable preferred) that has an asset matching `match`.
    public static func latestAsset(in repo: String, allowPrerelease: Bool = true,
                                   match: (String) -> Bool) async throws -> (Release, Asset) {
        let all = try await releases(of: repo).filter { !$0.draft }
        let ordered = all.filter { !$0.prerelease } + (allowPrerelease ? all.filter { $0.prerelease } : [])
        for release in ordered {
            if let asset = release.assets.first(where: { match($0.name) }) { return (release, asset) }
        }
        throw PortConnectError.message("В релизах \(repo) не нашлось подходящего файла.")
    }
}

public enum Archive {
    /// Extracts .tar.xz / .tar.gz / .zip into `directory` using the system tools.
    public static func extract(_ archive: URL, into directory: URL) async throws {
        try Paths.ensure(directory)
        if archive.pathExtension == "zip" {
            try await Shell.check(Shell.tool("/usr/bin/ditto"), ["-x", "-k", archive.path, directory.path])
        } else {
            try await Shell.check(Shell.tool("/usr/bin/tar"), ["-xf", archive.path, "-C", directory.path])
        }
        // Downloads made by URLSession are not quarantined, but clear it anyway in case
        // the user brought the file in through a browser.
        _ = try? await Shell.run(Shell.tool("/usr/bin/xattr"), ["-dr", "com.apple.quarantine", directory.path])
    }
}
