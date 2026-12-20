import Foundation

/// Game stores that can be installed into a bottle with one click.
public struct StoreLauncher: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let installerURL: URL
    public let installerFileName: String
    /// Arguments for an unattended install; nil means the installer is interactive.
    public let silentArguments: [String]?
    /// Where the launcher ends up, relative to drive_c.
    public let executable: String
    public let defaultArguments: String
    public let recommendedWindows: WindowsVersion
    public let note: String

    public static let all: [StoreLauncher] = [
        StoreLauncher(
            id: "steam", name: "Steam",
            installerURL: URL(string: "https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe")!,
            installerFileName: "SteamSetup.exe", silentArguments: ["/S"],
            executable: "Program Files (x86)/Steam/steam.exe",
            // Steam's Chromium UI renders black under Wine on macOS with GPU acceleration on.
            defaultArguments: "-cef-disable-gpu -cef-disable-gpu-compositing -cef-disable-sandbox",
            recommendedWindows: .win10,
            note: "Установка без вопросов. Первый запуск дольше обычного: Steam обновляет себя."),
        StoreLauncher(
            id: "egs", name: "Epic Games Store",
            installerURL: URL(string: "https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncherInstaller.msi")!,
            installerFileName: "EpicGamesLauncherInstaller.msi", silentArguments: ["/qn"],
            executable: "Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
            defaultArguments: "-SkipBuildPatchPrereq",
            recommendedWindows: .win10,
            note: "Установка без вопросов (MSI)."),
        StoreLauncher(
            id: "gog", name: "GOG Galaxy",
            installerURL: URL(string: "https://webinstallers.gog-statics.com/download/GOG_Galaxy_2.0.exe")!,
            installerFileName: "GOG_Galaxy_2.0.exe", silentArguments: nil,
            executable: "Program Files (x86)/GOG Galaxy/GalaxyClient.exe",
            defaultArguments: "",
            recommendedWindows: .win10,
            note: "Откроется обычный установщик: пройдите его шаги."),
        StoreLauncher(
            id: "battlenet", name: "Battle.net",
            installerURL: URL(string: "https://www.battle.net/download/getInstallerForGame?os=win&gameProgram=BATTLENET_APP&version=Live")!,
            installerFileName: "Battle.net-Setup.exe", silentArguments: nil,
            executable: "Program Files (x86)/Battle.net/Battle.net Launcher.exe",
            defaultArguments: "",
            recommendedWindows: .win10,
            note: "Откроется обычный установщик. Игры с анти-читом уровня ядра под Wine не запустятся."),
    ]

    public static func named(_ id: String) -> StoreLauncher? { all.first { $0.id == id } }

    public func executableURL(in bottle: Bottle) -> URL { bottle.driveC.appendingPathComponent(executable) }

    public func isInstalled(in bottle: Bottle) -> Bool {
        FileManager.default.fileExists(atPath: executableURL(in: bottle).path)
    }

    /// Downloads the installer, runs it in the bottle and pins the launcher as a program.
    public func install(into bottle: Bottle,
                        progress: @escaping @Sendable (Double) -> Void = { _ in },
                        log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Bottle {
        let context = try WineContext.make(for: bottle)
        log("Скачиваю установщик \(name)…")
        let installer = Paths.downloads.appendingPathComponent(installerFileName)
        try await Downloader.download(installerURL, to: installer, progress: progress)
        log(silentArguments == nil ? "Запускаю установщик \(name): пройдите его шаги." : "Устанавливаю \(name)…")
        let args = WineContext.arguments(forTarget: installer.path, arguments: silentArguments ?? [])
        // Silent installers get 15 minutes; interactive ones wait for the user.
        let result = try await context.run(args, timeout: silentArguments == nil ? nil : 900, onOutput: nil)
        // Installers often hand over to a child process and exit early; give it time to finish.
        for _ in 0..<120 where !isInstalled(in: bottle) {
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        try? FileManager.default.removeItem(at: installer)
        guard isInstalled(in: bottle) else {
            throw PortConnectError.message("\(name) не установился (код \(result.status)). Посмотрите журнал бутылки или запустите установщик вручную.")
        }
        var updated = BottleStore.find(bottle.id) ?? bottle
        let path = executableURL(in: bottle).path
        if !updated.programs.contains(where: { $0.path == path }) {
            updated.programs.append(Program(name: name, path: path, arguments: defaultArguments))
            try BottleStore.save(updated)
        }
        log("\(name) установлен.")
        return updated
    }
}
