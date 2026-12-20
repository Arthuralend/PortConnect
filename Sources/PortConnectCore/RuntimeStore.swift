import Foundation

/// A downloadable Wine build.
public struct RuntimeChannel: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let repository: String
    public let assetPrefixes: [String]

    func matches(_ asset: String) -> Bool {
        let name = asset.lowercased()
        guard name.hasSuffix(".tar.xz") || name.hasSuffix(".tar.gz") else { return false }
        guard name.contains("osx") || name.contains("macos") else { return false }
        return assetPrefixes.contains { name.hasPrefix($0) }
    }

    /// Builds of Wine for macOS by Gcenx (the maintainer behind the Homebrew wine casks).
    public static let all: [RuntimeChannel] = [
        RuntimeChannel(
            id: "wine-crossover", title: "Wine CrossOver",
            summary: "Wine с исходниками CrossOver (MSync, MoltenVK). Рекомендуется: с ним работает D3DMetal из GPTK.",
            repository: "Gcenx/macOS_Wine_builds", assetPrefixes: ["wine-crossover", "wine-cx"]),
        RuntimeChannel(
            id: "wine-stable", title: "Wine Stable",
            summary: "Стабильный Wine от WineHQ, собранный для macOS.",
            repository: "Gcenx/macOS_Wine_builds", assetPrefixes: ["wine-stable"]),
        RuntimeChannel(
            id: "wine-devel", title: "Wine Devel",
            summary: "Свежая ветка разработки Wine: новые исправления, иногда регрессии.",
            repository: "Gcenx/macOS_Wine_builds", assetPrefixes: ["wine-devel"]),
        RuntimeChannel(
            id: "wine-staging", title: "Wine Staging",
            summary: "Wine Devel с экспериментальными патчами Staging.",
            repository: "Gcenx/macOS_Wine_builds", assetPrefixes: ["wine-staging"]),
    ]

    public static func named(_ id: String) -> RuntimeChannel? { all.first { $0.id == id } }

    /// Which release asset would be installed (without downloading it).
    public func resolve() async throws -> (version: String, asset: GitHubReleases.Asset) {
        let (release, asset) = try await GitHubReleases.latestAsset(in: repository) { matches($0) }
        return (release.tag_name, asset)
    }
}

public enum RuntimeStore {
    static let metadataName = "runtime.json"

    /// Downloaded runtimes plus Wine installations found on the system.
    public static func all() -> [WineRuntime] {
        managed() + detected()
    }

    public static func managed() -> [WineRuntime] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: Paths.runtimes, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir -> WineRuntime? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(metadataName)),
                  let runtime = try? JSONDecoder().decode(WineRuntime.self, from: data) else { return nil }
            return runtime
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Wine already installed on the Mac: Homebrew casks (wine-stable etc.) and the GPTK formula.
    public static func detected() -> [WineRuntime] {
        let candidates: [(String, String)] = [
            ("/Applications/Wine Stable.app/Contents/Resources/wine", "Wine Stable (Homebrew)"),
            ("/Applications/Wine Devel.app/Contents/Resources/wine", "Wine Devel (Homebrew)"),
            ("/Applications/Wine Staging.app/Contents/Resources/wine", "Wine Staging (Homebrew)"),
            ("/usr/local/opt/game-porting-toolkit", "Game Porting Toolkit (Homebrew)"),
        ]
        return candidates.compactMap { path, name in
            let runtime = WineRuntime(id: "system-" + name.slug, name: name, version: "", rootPath: path, managed: false)
            return runtime.isUsable ? runtime : nil
        }
    }

    public static func runtime(id: String?) -> WineRuntime? {
        let list = all().filter(\.isUsable)
        if let id, let match = list.first(where: { $0.id == id }) { return match }
        return nil
    }

    /// The runtime used when a bottle does not name one (prefers one with D3DMetal).
    public static func defaultRuntime() -> WineRuntime? {
        let list = all().filter(\.isUsable)
        return list.first(where: \.hasD3DMetal) ?? list.first
    }

    /// Downloads and unpacks a Wine build.
    public static func install(_ channel: RuntimeChannel,
                               progress: @escaping @Sendable (Double) -> Void = { _ in },
                               log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> WineRuntime {
        log("Ищу последнюю сборку \(channel.title) в \(channel.repository)…")
        let (version, asset) = try await channel.resolve()
        log("Скачиваю \(asset.name) (\(asset.size / 1_048_576) МБ)…")
        let archive = Paths.downloads.appendingPathComponent(asset.name)
        try await Downloader.download(asset.browser_download_url, to: archive, progress: progress)

        let id = "\(channel.id)-\(version)".slug
        let dir = Paths.runtimes.appendingPathComponent(id, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
        log("Распаковываю…")
        try await Archive.extract(archive, into: dir)
        try? fm.removeItem(at: archive)

        guard let root = fm.findDirectory(under: dir, maxDepth: 6, where: { candidate in
            fm.isExecutableFile(atPath: candidate.appendingPathComponent("bin/wineserver").path)
        }) else {
            throw PortConnectError.message("В архиве \(asset.name) не нашёлся bin/wineserver.")
        }
        let runtime = WineRuntime(id: id, name: "\(channel.title) \(version)", version: version,
                                  rootPath: root.path, managed: true)
        try save(runtime, in: dir)
        log("Готово: \(runtime.name)")
        return runtime
    }

    static func save(_ runtime: WineRuntime, in dir: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(runtime).write(to: dir.appendingPathComponent(metadataName))
    }

    static func directory(of runtime: WineRuntime) -> URL? {
        guard runtime.managed else { return nil }
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Paths.runtimes, includingPropertiesForKeys: nil)) ?? []
        return dirs.first { runtime.rootPath.hasPrefix($0.path + "/") || runtime.rootPath == $0.path }
    }

    public static func remove(_ runtime: WineRuntime) throws {
        guard let dir = directory(of: runtime) else {
            throw PortConnectError.message("Эта среда установлена не через PortConnect: удалите её там, откуда ставили.")
        }
        try FileManager.default.removeItem(at: dir)
    }

    /// Makes a copy of `runtime` with Apple's D3DMetal (from a Game Porting Toolkit disk image the
    /// user downloaded from developer.apple.com) merged into its lib/ folder.
    ///
    /// D3DMetal may not be redistributed, so PortConnect never downloads it itself.
    public static func importGPTK(from source: URL, into runtime: WineRuntime,
                                  log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> WineRuntime {
        let fm = FileManager.default
        guard let external = fm.findDirectory(under: source, maxDepth: 6, where: { dir in
            dir.lastPathComponent == "external"
                && fm.fileExists(atPath: dir.appendingPathComponent("D3DMetal.framework").path)
        }) else {
            throw PortConnectError.message("""
                В выбранной папке нет D3DMetal.framework. Откройте образ «Evaluation environment for Windows games» \
                (Game Porting Toolkit с developer.apple.com) и выберите его том или папку redist.
                """)
        }
        let gptkLib = external.deletingLastPathComponent()
        guard let sourceDir = directory(of: runtime) else {
            throw PortConnectError.message("D3DMetal можно добавить только в среду, скачанную через PortConnect.")
        }

        let id = (runtime.id + "-d3dmetal").slug
        let target = Paths.runtimes.appendingPathComponent(id, isDirectory: true)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        log("Копирую среду \(runtime.name)…")
        // -c: APFS clone, so the copy costs almost no disk space.
        let copy = try await Shell.run(Shell.tool("/bin/cp"), ["-Rc", sourceDir.path, target.path])
        if !copy.succeeded {
            try await Shell.check(Shell.tool("/usr/bin/ditto"), [sourceDir.path, target.path])
        }
        let relative = String(runtime.rootPath.dropFirst(sourceDir.path.count))
        let newRoot = URL(fileURLWithPath: target.path + relative, isDirectory: true)

        log("Добавляю D3DMetal из \(gptkLib.path)…")
        // ditto merges directory trees, replacing files that exist in both.
        try await Shell.check(Shell.tool("/usr/bin/ditto"), [gptkLib.path, newRoot.appendingPathComponent("lib").path])
        _ = try? await Shell.run(Shell.tool("/usr/bin/xattr"), ["-dr", "com.apple.quarantine", target.path])

        let result = WineRuntime(id: id, name: runtime.name + " + D3DMetal", version: runtime.version,
                                 rootPath: newRoot.path, managed: true)
        guard result.hasD3DMetal else { throw PortConnectError.message("D3DMetal не скопировался.") }
        try save(result, in: target)
        log("Готово: \(result.name)")
        return result
    }
}
