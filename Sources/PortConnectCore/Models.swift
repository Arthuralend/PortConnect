import Foundation

public enum GraphicsBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    case wined3d, dxvk, d3dmetal
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .wined3d: return "WineD3D (OpenGL)"
        case .dxvk: return "DXVK → MoltenVK (DX9–11)"
        case .d3dmetal: return "D3DMetal (DX11/12, GPTK)"
        }
    }
    public var hint: String {
        switch self {
        case .wined3d: return "Встроенный в Wine. Самый совместимый, но медленный. Для старых игр и лаунчеров."
        case .dxvk: return "Перевод DirectX 9–11 в Vulkan через MoltenVK. Нужна загрузка DXVK во вкладке «Среды»."
        case .d3dmetal: return "Слой Apple из Game Porting Toolkit. Лучший выбор для DX11/DX12. Нужна среда с импортированным GPTK."
        }
    }
}

public enum WindowsVersion: String, Codable, CaseIterable, Identifiable, Sendable {
    case win11, win10, win81, win7, winxp
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .win11: return "Windows 11"
        case .win10: return "Windows 10"
        case .win81: return "Windows 8.1"
        case .win7: return "Windows 7"
        case .winxp: return "Windows XP"
        }
    }
}

public struct BottleSettings: Codable, Equatable, Sendable {
    public var windowsVersion: WindowsVersion = .win10
    public var backend: GraphicsBackend = .wined3d
    /// Mach-semaphore sync (CrossOver/Gcenx builds). Faster than esync on macOS.
    public var msync: Bool = true
    public var esync: Bool = false
    /// Full-resolution rendering on Retina displays.
    public var retina: Bool = false
    /// Map Command to Ctrl, so Cmd+C / Cmd+V work in Windows programs.
    public var commandIsCtrl: Bool = true
    public var metalHUD: Bool = false
    public var dxvkHUD: Bool = false
    public var dxvkAsync: Bool = true
    /// Tell Windows programs under Rosetta that the CPU supports AVX (macOS 15+).
    public var advertiseAVX: Bool = true
    public var wineDebug: String = "-all"
    /// Extra WINEDLLOVERRIDES entries, e.g. "dinput8=n,b".
    public var dllOverrides: String = ""
    public var environment: [String: String] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BottleSettings()
        windowsVersion = try c.decodeIfPresent(WindowsVersion.self, forKey: .windowsVersion) ?? d.windowsVersion
        backend = try c.decodeIfPresent(GraphicsBackend.self, forKey: .backend) ?? d.backend
        msync = try c.decodeIfPresent(Bool.self, forKey: .msync) ?? d.msync
        esync = try c.decodeIfPresent(Bool.self, forKey: .esync) ?? d.esync
        retina = try c.decodeIfPresent(Bool.self, forKey: .retina) ?? d.retina
        commandIsCtrl = try c.decodeIfPresent(Bool.self, forKey: .commandIsCtrl) ?? d.commandIsCtrl
        metalHUD = try c.decodeIfPresent(Bool.self, forKey: .metalHUD) ?? d.metalHUD
        dxvkHUD = try c.decodeIfPresent(Bool.self, forKey: .dxvkHUD) ?? d.dxvkHUD
        dxvkAsync = try c.decodeIfPresent(Bool.self, forKey: .dxvkAsync) ?? d.dxvkAsync
        advertiseAVX = try c.decodeIfPresent(Bool.self, forKey: .advertiseAVX) ?? d.advertiseAVX
        wineDebug = try c.decodeIfPresent(String.self, forKey: .wineDebug) ?? d.wineDebug
        dllOverrides = try c.decodeIfPresent(String.self, forKey: .dllOverrides) ?? d.dllOverrides
        environment = try c.decodeIfPresent([String: String].self, forKey: .environment) ?? d.environment
    }
}

/// A program the user pinned (or a store launcher installed) in a bottle.
public struct Program: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Absolute Unix path to the .exe / .lnk / .msi / .bat.
    public var path: String
    public var arguments: String
    public var environment: [String: String]

    public init(id: UUID = UUID(), name: String, path: String, arguments: String = "", environment: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.path = path
        self.arguments = arguments
        self.environment = environment
    }

    public var url: URL { URL(fileURLWithPath: path) }
}

/// A Wine prefix with its own settings ("bottle", like in CrossOver).
public struct Bottle: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var runtimeID: String?
    public var created: Date
    public var settings: BottleSettings
    public var programs: [Program]

    public init(id: String, name: String, runtimeID: String?, settings: BottleSettings = BottleSettings()) {
        self.id = id
        self.name = name
        self.runtimeID = runtimeID
        self.created = Date()
        self.settings = settings
        self.programs = []
    }

    public var directory: URL { Paths.bottles.appendingPathComponent(id, isDirectory: true) }
    public var prefix: URL { directory.appendingPathComponent("prefix", isDirectory: true) }
    public var driveC: URL { prefix.appendingPathComponent("drive_c", isDirectory: true) }
    public var metadataURL: URL { directory.appendingPathComponent("bottle.json") }
    public var isInitialized: Bool { FileManager.default.fileExists(atPath: prefix.appendingPathComponent("system.reg").path) }

    public static func == (lhs: Bottle, rhs: Bottle) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.runtimeID == rhs.runtimeID
            && lhs.settings == rhs.settings && lhs.programs == rhs.programs
    }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A Wine build: a directory with bin/wine (or bin/wine64), bin/wineserver and lib/.
public struct WineRuntime: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var version: String
    /// Directory that contains bin/ and lib/.
    public var rootPath: String
    /// true: downloaded into PortConnect's folder and removable from the app.
    public var managed: Bool

    public init(id: String, name: String, version: String, rootPath: String, managed: Bool) {
        self.id = id
        self.name = name
        self.version = version
        self.rootPath = rootPath
        self.managed = managed
    }

    public var root: URL { URL(fileURLWithPath: rootPath, isDirectory: true) }
    public var bin: URL { root.appendingPathComponent("bin", isDirectory: true) }
    public var lib: URL { root.appendingPathComponent("lib", isDirectory: true) }

    /// Wine ≥ 9 ships a single `wine` loader (WoW64); older and GPTK builds use `wine64`.
    public var wine: URL {
        let wine64 = bin.appendingPathComponent("wine64")
        return FileManager.default.isExecutableFile(atPath: wine64.path) ? wine64 : bin.appendingPathComponent("wine")
    }
    public var wineserver: URL { bin.appendingPathComponent("wineserver") }

    public var hasD3DMetal: Bool {
        FileManager.default.fileExists(atPath: lib.appendingPathComponent("external/D3DMetal.framework").path)
    }

    public var isUsable: Bool {
        FileManager.default.isExecutableFile(atPath: wine.path)
            && FileManager.default.isExecutableFile(atPath: wineserver.path)
    }
}
