import Foundation

/// DXVK for macOS (Gcenx/DXVK-macOS): DirectX 9–11 on top of Vulkan/MoltenVK.
public enum DXVK {
    static let repository = "Gcenx/DXVK-macOS"
    static var directory: URL { Paths.components.appendingPathComponent("dxvk", isDirectory: true) }
    static var versionFile: URL { directory.appendingPathComponent("version.txt") }

    public static var installedVersion: String? {
        (try? String(contentsOf: versionFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static var isDownloaded: Bool { installedVersion != nil && folder(bits: 64) != nil }

    static func folder(bits: Int) -> URL? {
        FileManager.default.findDirectory(under: directory, maxDepth: 4) { dir in
            dir.lastPathComponent == "x\(bits)" && FileManager.default.fileExists(atPath: dir.appendingPathComponent("d3d11.dll").path)
        }
    }

    public static func download(progress: @escaping @Sendable (Double) -> Void = { _ in },
                                log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        log("Ищу DXVK в \(repository)…")
        let (release, asset) = try await GitHubReleases.latestAsset(in: repository) { name in
            name.hasSuffix(".tar.gz") || name.hasSuffix(".tar.xz") || name.hasSuffix(".zip")
        }
        log("Скачиваю \(asset.name)…")
        let archive = Paths.downloads.appendingPathComponent(asset.name)
        try await Downloader.download(asset.browser_download_url, to: archive, progress: progress)
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
        try await Archive.extract(archive, into: directory)
        try? fm.removeItem(at: archive)
        guard folder(bits: 64) != nil else { throw PortConnectError.message("В архиве DXVK нет папки x64.") }
        try release.tag_name.write(to: versionFile, atomically: true, encoding: .utf8)
        log("DXVK \(release.tag_name) скачан.")
        return release.tag_name
    }

    /// Copies DXVK's DLLs into the bottle (64-bit into system32, 32-bit into syswow64).
    public static func install(into bottle: Bottle) throws {
        guard let version = installedVersion, let x64 = folder(bits: 64) else {
            throw PortConnectError.message("DXVK ещё не скачан.")
        }
        let marker = bottle.prefix.appendingPathComponent(".portconnect-dxvk")
        if (try? String(contentsOf: marker, encoding: .utf8)) == version { return }
        let windows = bottle.driveC.appendingPathComponent("windows")
        try copyDLLs(from: x64, to: windows.appendingPathComponent("system32"))
        if let x32 = folder(bits: 32) {
            let wow = windows.appendingPathComponent("syswow64")
            if FileManager.default.isDirectory(wow) { try copyDLLs(from: x32, to: wow) }
        }
        try version.write(to: marker, atomically: true, encoding: .utf8)
    }

    static func copyDLLs(from source: URL, to target: URL) throws {
        let fm = FileManager.default
        try Paths.ensure(target)
        for file in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) where file.pathExtension == "dll" {
            let dest = target.appendingPathComponent(file.lastPathComponent)
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.copyItem(at: file, to: dest)
        }
    }
}
