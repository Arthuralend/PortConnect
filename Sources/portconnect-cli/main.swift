import Foundation
import PortConnectCore

let usage = """
    portconnect-cli — управление бутылками PortConnect из терминала

      runtimes                              список сред Wine
      channels                              какие сборки Wine доступны для загрузки
      runtime-install <канал>               скачать Wine (gptk, wine-stable, wine-devel, wine-staging)
      gptk-import <runtime-id> <папка GPTK> добавить D3DMetal из Game Porting Toolkit
      dxvk-download                         скачать DXVK-macOS
      bottles                               список бутылок
      create <имя> [runtime-id] [--no-msync] [--backend=…]  создать бутылку
      set <бутылка> <ключ> <значение>       настройка: backend, windows, msync, retina, hud, runtime
      wine <бутылка> <аргументы…>           выполнить wine в бутылке и дождаться завершения
      run <бутылка> <файл> [аргументы…]     запустить .exe/.msi/.lnk и дождаться завершения
      run-program <бутылка> <id программы>  запустить закреплённую программу (для ярлыков)
      store-install <бутылка> <магазин>     установить steam, egs, gog или battlenet
      programs <бутылка>                    найденные и закреплённые программы
      kill <бутылка>                        завершить все процессы бутылки
      delete <бутылка>                      удалить бутылку
    """

func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
let log: @Sendable (String) -> Void = { FileHandle.standardOutput.write(Data($0.hasSuffix("\n") ? $0.utf8 : ($0 + "\n").utf8)) }

let progressPrinter: @Sendable (Double) -> Void = { value in
    guard value >= 0 else { return }
    let percent = Int(value * 100)
    if percent % 10 == 0 { FileHandle.standardError.write(Data("  \(percent)%\r".utf8)) }
}

func bottle(_ key: String) throws -> Bottle {
    guard let found = BottleStore.find(key) else { throw PortConnectError.message("Нет бутылки «\(key)».") }
    return found
}

func runAndWait(_ launched: LaunchedProgram) -> Int32 {
    say("Журнал: \(launched.logURL.path)")
    launched.process.waitUntilExit()
    return launched.process.terminationStatus
}

func parseBool(_ s: String) -> Bool { ["1", "true", "yes", "on", "да"].contains(s.lowercased()) }

func main() async -> Int32 {
    var args = Array(CommandLine.arguments.dropFirst())
    guard !args.isEmpty else { say(usage); return 0 }
    let command = args.removeFirst()
    do {
        switch command {
        case "runtimes":
            for r in RuntimeStore.all() {
                say("\(r.id)\t\(r.name)\t\(r.isUsable ? "ok" : "не работает")\(r.hasD3DMetal ? "\tD3DMetal" : "")\t\(r.rootPath)")
            }
        case "channels":
            for channel in RuntimeChannel.all {
                do {
                    let (version, asset) = try await channel.resolve()
                    say("\(channel.id)\t\(version)\t\(asset.name)")
                } catch {
                    say("\(channel.id)\tОШИБКА: \(error.localizedDescription)")
                }
            }
        case "runtime-install":
            guard let id = args.first, let channel = RuntimeChannel.named(id) else { throw PortConnectError.message(usage) }
            let runtime = try await RuntimeStore.install(channel, progress: progressPrinter, log: log)
            say("\(runtime.id)\t\(runtime.wine.path)")
        case "gptk-import":
            guard args.count == 2, let runtime = RuntimeStore.runtime(id: args[0]) else { throw PortConnectError.message(usage) }
            let result = try await RuntimeStore.importGPTK(from: URL(fileURLWithPath: args[1]), into: runtime, log: log)
            say(result.id)
        case "dxvk-download":
            say(try await DXVK.download(progress: progressPrinter, log: log))
        case "bottles":
            for b in BottleStore.all() {
                say("\(b.id)\t\(b.name)\t\(b.runtimeID ?? "-")\t\(b.settings.backend.rawValue)\t\(b.prefix.path)")
            }
        case "create":
            guard let name = args.first else { throw PortConnectError.message(usage) }
            var settings = BottleSettings()
            var runtimeID: String?
            for option in args.dropFirst() {
                if option == "--no-msync" { settings.msync = false }
                else if option.hasPrefix("--backend="), let v = GraphicsBackend(rawValue: String(option.dropFirst(10))) { settings.backend = v }
                else { runtimeID = option.hasPrefix("--runtime=") ? String(option.dropFirst(10)) : option }
            }
            let created = try await BottleStore.create(name: name, runtimeID: runtimeID, settings: settings, log: log)
            say(created.id)
        case "set":
            guard args.count == 3 else { throw PortConnectError.message(usage) }
            var b = try bottle(args[0])
            let value = args[2]
            switch args[1] {
            case "backend":
                guard let v = GraphicsBackend(rawValue: value) else { throw PortConnectError.message("wined3d, dxvk или d3dmetal") }
                b.settings.backend = v
            case "windows":
                guard let v = WindowsVersion(rawValue: value) else { throw PortConnectError.message("win11, win10, win81, win7, winxp") }
                b.settings.windowsVersion = v
            case "msync": b.settings.msync = parseBool(value)
            case "retina": b.settings.retina = parseBool(value)
            case "hud": b.settings.metalHUD = parseBool(value); b.settings.dxvkHUD = parseBool(value)
            case "runtime": b.runtimeID = value
            default: throw PortConnectError.message("Неизвестная настройка \(args[1])")
            }
            try BottleStore.save(b)
            if ["windows", "retina"].contains(args[1]) { try await BottleStore.apply(b, log: log) }
        case "wine":
            guard args.count >= 2 else { throw PortConnectError.message(usage) }
            let context = try WineContext.make(for: try bottle(args[0]))
            let result = try await context.run(Array(args.dropFirst()), onOutput: log)
            await context.waitForWineserver()
            return result.status
        case "run":
            guard args.count >= 2 else { throw PortConnectError.message(usage) }
            let context = try WineContext.make(for: try bottle(args[0]))
            return runAndWait(try context.launch(path: args[1], arguments: Array(args.dropFirst(2))))
        case "run-program":
            guard args.count == 2 else { throw PortConnectError.message(usage) }
            let b = try bottle(args[0])
            guard let program = b.programs.first(where: { $0.id.uuidString == args[1] }) else {
                throw PortConnectError.message("В бутылке «\(b.name)» нет такой программы.")
            }
            let context = try WineContext.make(for: b)
            return runAndWait(try context.launch(path: program.path, arguments: ArgumentSplitter.split(program.arguments),
                                                 extraEnvironment: program.environment))
        case "store-install":
            guard args.count == 2, let store = StoreLauncher.named(args[1]) else { throw PortConnectError.message(usage) }
            let updated = try await store.install(into: try bottle(args[0]), progress: progressPrinter, log: log)
            if let context = try? WineContext.make(for: updated) { await context.killAll() }
            say(store.executableURL(in: updated).path)
        case "programs":
            let b = try bottle(args.first ?? "")
            for p in b.programs { say("закреплена\t\(p.id.uuidString)\t\(p.name)\t\(p.path)") }
            for p in BottleStore.discoverPrograms(in: b) { say("найдена\t\(p.name)\t\(p.path)") }
        case "kill":
            let context = try WineContext.make(for: try bottle(args.first ?? ""))
            await context.killAll()
        case "delete":
            try await BottleStore.delete(try bottle(args.first ?? ""))
        case "releases":
            // Diagnostics: asset names of a GitHub repository's recent releases.
            guard let repo = args.first else { throw PortConnectError.message(usage) }
            for release in try await GitHubReleases.releases(of: repo).prefix(8) {
                say("\(release.tag_name)\(release.prerelease ? " (pre)" : "")")
                for asset in release.assets { say("    \(asset.name)") }
            }
        case "repos":
            guard let user = args.first else { throw PortConnectError.message(usage) }
            for name in try await GitHubReleases.repositories(of: user) { say(name) }
        case "help", "-h", "--help":
            say(usage)
        default:
            say(usage)
            return 2
        }
        return 0
    } catch {
        FileHandle.standardError.write(Data("Ошибка: \(error.localizedDescription)\n".utf8))
        return 1
    }
}

exit(await main())
