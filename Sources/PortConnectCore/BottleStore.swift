import Foundation

public enum BottleStore {
    public static func all() -> [Bottle] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Paths.bottles, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("bottle.json")) else { return nil }
            return try? decoder.decode(Bottle.self, from: data)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Finds a bottle by id or (case-insensitive) name.
    public static func find(_ key: String) -> Bottle? {
        let list = all()
        return list.first { $0.id == key } ?? list.first { $0.name.caseInsensitiveCompare(key) == .orderedSame }
    }

    public static func save(_ bottle: Bottle) throws {
        try Paths.ensure(bottle.directory)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(bottle).write(to: bottle.metadataURL, options: .atomic)
    }

    static func uniqueID(for name: String) -> String {
        let base = name.slug
        var id = base
        var n = 2
        while FileManager.default.fileExists(atPath: Paths.bottles.appendingPathComponent(id).path) {
            id = "\(base)-\(n)"
            n += 1
        }
        return id
    }

    /// Creates the bottle and initialises its Wine prefix.
    public static func create(name: String, runtimeID: String?, settings: BottleSettings = BottleSettings(),
                              log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Bottle {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PortConnectError.message("Введите название бутылки.") }
        var bottle = Bottle(id: uniqueID(for: trimmed), name: trimmed, runtimeID: runtimeID, settings: settings)
        if bottle.runtimeID == nil { bottle.runtimeID = RuntimeStore.defaultRuntime()?.id }
        try save(bottle)
        do {
            try await initialize(bottle, log: log)
        } catch {
            try? FileManager.default.removeItem(at: bottle.directory)
            throw error
        }
        return bottle
    }

    /// Runs `wineboot --init` and applies the bottle's settings to the registry.
    public static func initialize(_ bottle: Bottle, log: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        var plain = bottle
        plain.settings.backend = .wined3d  // backend checks are irrelevant while creating the prefix
        let context = try WineContext.make(for: plain)
        try Paths.ensure(bottle.prefix)
        log("Создаю префикс Wine (\(context.runtime.name))… Первый раз это занимает минуту-две.")
        // Skip the Mono/Gecko download prompts: they block an unattended setup.
        let result = try await context.run(["wineboot", "--init"],
                                           extraEnvironment: ["WINEDLLOVERRIDES": "mscoree,mshtml="],
                                           timeout: 600, onOutput: log)
        await context.waitForWineserver()
        guard bottle.isInitialized else {
            throw PortConnectError.commandFailed("wineboot --init", result.status, result.output)
        }
        try await apply(bottle, log: log)
        log("Бутылка «\(bottle.name)» готова.")
    }

    /// Writes Windows version and Mac driver options into the prefix.
    public static func apply(_ bottle: Bottle, log: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        var plain = bottle
        plain.settings.backend = .wined3d
        let context = try WineContext.make(for: plain)
        let s = bottle.settings
        log("Применяю настройки: \(s.windowsVersion.title)…")
        try await context.check(["winecfg", "-v", s.windowsVersion.rawValue])
        let macDriver = #"HKCU\Software\Wine\Mac Driver"#
        try await context.check(["reg", "add", macDriver, "/v", "RetinaMode", "/t", "REG_SZ", "/d", s.retina ? "y" : "n", "/f"])
        for key in ["LeftCommandIsCtrl", "RightCommandIsCtrl"] {
            try await context.check(["reg", "add", macDriver, "/v", key, "/t", "REG_SZ", "/d", s.commandIsCtrl ? "y" : "n", "/f"])
        }
        // Retina doubles the pixel count; raise DPI so text stays readable.
        try await context.check(["reg", "add", #"HKCU\Control Panel\Desktop"#, "/v", "LogPixels", "/t", "REG_DWORD",
                                 "/d", s.retina ? "192" : "96", "/f"])
        await context.waitForWineserver()
    }

    public static func delete(_ bottle: Bottle) async throws {
        if let context = try? WineContext.make(for: bottle) { await context.killAll() }
        try FileManager.default.removeItem(at: bottle.directory)
    }

    /// Programs found in the bottle's Start menu and on its desktops (uninstallers skipped).
    public static func discoverPrograms(in bottle: Bottle) -> [Program] {
        let fm = FileManager.default
        let driveC = bottle.driveC
        var roots = [driveC.appendingPathComponent("ProgramData/Microsoft/Windows/Start Menu/Programs")]
        let users = (try? fm.contentsOfDirectory(at: driveC.appendingPathComponent("users"), includingPropertiesForKeys: nil)) ?? []
        for user in users {
            roots.append(user.appendingPathComponent("AppData/Roaming/Microsoft/Windows/Start Menu/Programs"))
            roots.append(user.appendingPathComponent("Desktop"))
        }
        let skip = ["uninstall", "удал", "readme", "help", "manual", "website", "support"]
        var seen = Set<String>()
        var found: [Program] = []
        for root in roots {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension.lowercased() == "lnk" {
                let name = url.deletingPathExtension().lastPathComponent
                let lower = name.lowercased()
                if skip.contains(where: { lower.contains($0) }) { continue }
                if !seen.insert(lower).inserted { continue }
                found.append(Program(name: name, path: url.path))
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
