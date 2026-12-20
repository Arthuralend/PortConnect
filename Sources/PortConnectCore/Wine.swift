import Foundation

/// Everything needed to run Wine in one bottle.
public struct WineContext: Sendable {
    public let bottle: Bottle
    public let runtime: WineRuntime

    public init(bottle: Bottle, runtime: WineRuntime) {
        self.bottle = bottle
        self.runtime = runtime
    }

    /// Resolves the runtime of a bottle and checks that its graphics backend can work.
    public static func make(for bottle: Bottle) throws -> WineContext {
        let runtime = RuntimeStore.runtime(id: bottle.runtimeID) ?? RuntimeStore.defaultRuntime()
        guard let runtime else {
            throw PortConnectError.message("Нет ни одной среды Wine. Скачайте её во вкладке «Среды Wine».")
        }
        if bottle.settings.backend == .d3dmetal && !runtime.hasD3DMetal {
            throw PortConnectError.message("""
                Для D3DMetal нужна среда с импортированным Game Porting Toolkit, а у «\(runtime.name)» его нет. \
                Импортируйте GPTK во вкладке «Среды Wine» и выберите получившуюся среду в настройках бутылки.
                """)
        }
        if bottle.settings.backend == .dxvk && !DXVK.isDownloaded {
            throw PortConnectError.message("DXVK ещё не скачан: загрузите его во вкладке «Среды Wine».")
        }
        return WineContext(bottle: bottle, runtime: runtime)
    }

    static let directXDLLs = ["d3d9", "d3d10core", "d3d11", "dxgi"]

    /// WINEDLLOVERRIDES for the chosen backend plus the user's own overrides.
    public var dllOverrides: String {
        var parts: [String] = []
        switch bottle.settings.backend {
        case .dxvk:
            // DXVK's DLLs are copied into system32; prefer them over Wine's.
            parts.append(Self.directXDLLs.joined(separator: ",") + "=n,b")
        case .wined3d, .d3dmetal:
            // Use Wine's (or GPTK's) builtin DLLs even if DXVK's are present in system32.
            parts.append(Self.directXDLLs.joined(separator: ",") + "=b")
        }
        let extra = bottle.settings.dllOverrides.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { parts.append(extra) }
        return parts.joined(separator: ";")
    }

    public func environment(extra: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let s = bottle.settings
        env["WINEPREFIX"] = bottle.prefix.path
        env["WINEDEBUG"] = s.wineDebug
        env["PATH"] = runtime.bin.path + ":" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        env["WINEDLLOVERRIDES"] = dllOverrides
        // Bundled libraries (MoltenVK, freetype, …) and, for GPTK, D3DMetal.framework.
        let external = runtime.lib.appendingPathComponent("external").path
        env["DYLD_FALLBACK_LIBRARY_PATH"] = [runtime.lib.path, external, "/usr/lib"].joined(separator: ":")
        env["DYLD_FALLBACK_FRAMEWORK_PATH"] = [external, "/System/Library/Frameworks"].joined(separator: ":")
        env["MVK_CONFIG_RESUME_LOST_DEVICE"] = "1"
        env["MVK_CONFIG_LOG_LEVEL"] = env["MVK_CONFIG_LOG_LEVEL"] ?? "1"  // errors only
        if s.msync { env["WINEMSYNC"] = "1" }
        if s.esync { env["WINEESYNC"] = "1" }
        if s.metalHUD { env["MTL_HUD_ENABLED"] = "1" }
        if s.advertiseAVX { env["ROSETTA_ADVERTISE_AVX"] = "1" }
        if s.backend == .dxvk {
            if s.dxvkHUD { env["DXVK_HUD"] = "fps,devinfo" }
            if s.dxvkAsync { env["DXVK_ASYNC"] = "1" }
            env["DXVK_LOG_LEVEL"] = "warn"
        }
        for (key, value) in s.environment { env[key] = value }
        for (key, value) in extra { env[key] = value }
        return env
    }

    /// Runs wine with `arguments` and waits for it to exit.
    @discardableResult
    public func run(_ arguments: [String], extraEnvironment: [String: String] = [:],
                    currentDirectory: URL? = nil, timeout: TimeInterval? = nil,
                    onOutput: (@Sendable (String) -> Void)? = nil) async throws -> ProcessResult {
        let fallback = FileManager.default.isDirectory(bottle.driveC) ? bottle.driveC : bottle.directory
        return try await Shell.run(runtime.wine, arguments, environment: environment(extra: extraEnvironment),
                                   currentDirectory: currentDirectory ?? fallback, timeout: timeout, onOutput: onOutput)
    }

    @discardableResult
    public func check(_ arguments: [String], timeout: TimeInterval = 120,
                      onOutput: (@Sendable (String) -> Void)? = nil) async throws -> ProcessResult {
        let result = try await run(arguments, timeout: timeout, onOutput: onOutput)
        guard result.succeeded else {
            throw PortConnectError.commandFailed("wine " + arguments.joined(separator: " "), result.status, result.output)
        }
        return result
    }

    /// Waits until every Windows process of the bottle has exited (at most `timeout` seconds).
    public func waitForWineserver(timeout: TimeInterval = 90) async {
        _ = try? await Shell.run(runtime.wineserver, ["-w"], environment: environment(), timeout: timeout)
    }

    /// Kills every Windows process of the bottle.
    public func killAll() async {
        _ = try? await Shell.run(runtime.wineserver, ["-k"], environment: environment(), timeout: 30)
    }

    /// Wine arguments that open `path` in the right way for its type.
    public static func arguments(forTarget path: String, arguments: [String] = []) -> [String] {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "msi":
            return ["msiexec", "/i", path] + arguments
        case "lnk", "bat", "cmd", "url":
            return ["start", "/wait", "/unix", path] + arguments
        default:
            return [path] + arguments
        }
    }

    /// Starts a program without waiting; its output goes to a log file.
    public func launch(path: String, arguments: [String], extraEnvironment: [String: String] = [:]) throws -> LaunchedProgram {
        if bottle.settings.backend == .dxvk { try DXVK.install(into: bottle) }
        try Paths.ensure(Paths.logs)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.slug
        let logURL = Paths.logs.appendingPathComponent("\(bottle.id)-\(name)-\(stamp).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: logURL)

        let args = Self.arguments(forTarget: path, arguments: arguments)
        let header = """
            PortConnect: \(bottle.name) · \(runtime.name) · \(bottle.settings.backend.title)
            wine \(args.joined(separator: " "))
            WINEDLLOVERRIDES=\(dllOverrides)

            """
        handle.write(Data(header.utf8))

        let process = Process()
        process.executableURL = runtime.wine
        process.arguments = args
        process.environment = environment(extra: extraEnvironment)
        let target = URL(fileURLWithPath: path)
        let folder = target.deletingLastPathComponent()
        process.currentDirectoryURL = FileManager.default.isDirectory(folder) ? folder : bottle.driveC
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = handle
        process.terminationHandler = { _ in try? handle.close() }
        try process.run()
        return LaunchedProgram(process: process, logURL: logURL, title: target.deletingPathExtension().lastPathComponent)
    }
}

public struct LaunchedProgram: @unchecked Sendable {
    public let process: Process
    public let logURL: URL
    public let title: String
}
