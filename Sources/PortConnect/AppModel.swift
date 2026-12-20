import AppKit
import Foundation
import PortConnectCore

enum SidebarItem: Hashable {
    case bottle(String)
    case runtimes
}

/// A long operation shown in the activity bar (downloads, installs, prefix creation).
struct Activity: Identifiable {
    let id = UUID()
    var title: String
    var progress: Double?   // nil: indeterminate
    var lastLine: String = ""
}

struct RunningProgram: Identifiable {
    let id = UUID()
    let bottleID: String
    let title: String
    let logURL: URL
    let process: Process
}

@MainActor
final class AppModel: ObservableObject {
    @Published var bottles: [Bottle] = []
    @Published var runtimes: [WineRuntime] = []
    @Published var selection: SidebarItem?
    @Published var activities: [Activity] = []
    @Published var running: [RunningProgram] = []
    @Published var errorMessage: String?
    @Published var dxvkVersion: String?
    @Published var rosettaMissing = false
    /// Windows files opened from Finder, waiting for the user to pick a bottle.
    @Published var pendingOpen: [URL] = []
    /// Last log file per bottle, shown in the Journal tab.
    @Published var lastLog: [String: URL] = [:]

    init() {
        reload()
        if selection == nil {
            selection = bottles.first.map { .bottle($0.id) } ?? .runtimes
        }
    }

    func reload() {
        bottles = BottleStore.all()
        runtimes = RuntimeStore.all()
        dxvkVersion = DXVK.installedVersion
        rosettaMissing = Rosetta.isNeeded && !Rosetta.isInstalled
    }

    func bottle(_ id: String) -> Bottle? { bottles.first { $0.id == id } }

    func runtimeName(for bottle: Bottle) -> String {
        if let id = bottle.runtimeID, let runtime = runtimes.first(where: { $0.id == id }) { return runtime.name }
        return RuntimeStore.defaultRuntime().map { "\($0.name) (по умолчанию)" } ?? "нет среды"
    }

    // MARK: - Activities

    /// Runs `work` while an activity is visible; reports errors as an alert.
    func perform(_ title: String, determinate: Bool = false,
                 _ work: @escaping (_ progress: @escaping @Sendable (Double) -> Void,
                                    _ log: @escaping @Sendable (String) -> Void) async throws -> Void) {
        let activity = Activity(title: title, progress: determinate ? 0 : nil)
        activities.append(activity)
        let id = activity.id
        let progress: @Sendable (Double) -> Void = { value in
            Task { @MainActor [weak self] in self?.update(id) { $0.progress = value >= 0 ? value : nil } }
        }
        let log: @Sendable (String) -> Void = { text in
            let line = text.split(separator: "\n").last.map(String.init) ?? ""
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            Task { @MainActor [weak self] in self?.update(id) { $0.lastLine = line } }
        }
        Task {
            do {
                try await work(progress, log)
            } catch {
                errorMessage = error.localizedDescription
            }
            activities.removeAll { $0.id == id }
            reload()
        }
    }

    private func update(_ id: UUID, _ change: (inout Activity) -> Void) {
        guard let index = activities.firstIndex(where: { $0.id == id }) else { return }
        change(&activities[index])
    }

    // MARK: - Runtimes

    func installRuntime(_ channel: RuntimeChannel) {
        perform("Загрузка \(channel.title)", determinate: true) { progress, log in
            _ = try await RuntimeStore.install(channel, progress: progress, log: log)
        }
    }

    func removeRuntime(_ runtime: WineRuntime) {
        do { try RuntimeStore.remove(runtime) } catch { errorMessage = error.localizedDescription }
        reload()
    }

    func importGPTK(into runtime: WineRuntime) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Выберите смонтированный образ Game Porting Toolkit (том «Evaluation environment for Windows games»)"
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        perform("Импорт D3DMetal") { _, log in
            _ = try await RuntimeStore.importGPTK(from: folder, into: runtime, log: log)
        }
    }

    func downloadDXVK() {
        perform("Загрузка DXVK", determinate: true) { progress, log in
            _ = try await DXVK.download(progress: progress, log: log)
        }
    }

    func installRosetta() {
        perform("Установка Rosetta 2") { _, _ in try await Rosetta.install() }
    }

    // MARK: - Bottles

    func createBottle(name: String, runtimeID: String?, settings: BottleSettings) {
        perform("Создание бутылки «\(name)»") { [weak self] _, log in
            let bottle = try await BottleStore.create(name: name, runtimeID: runtimeID, settings: settings, log: log)
            await MainActor.run { self?.reload(); self?.selection = .bottle(bottle.id) }
        }
    }

    func deleteBottle(_ bottle: Bottle) {
        perform("Удаление «\(bottle.name)»") { [weak self] _, _ in
            try await BottleStore.delete(bottle)
            await MainActor.run {
                self?.reload()
                self?.selection = self?.bottles.first.map { .bottle($0.id) } ?? .runtimes
            }
        }
    }

    /// Saves settings; re-applies the registry part when it changed.
    func save(_ bottle: Bottle) {
        let old = self.bottle(bottle.id)
        do { try BottleStore.save(bottle) } catch { errorMessage = error.localizedDescription; return }
        reload()
        guard let old else { return }
        let o = old.settings, n = bottle.settings
        if o.windowsVersion != n.windowsVersion || o.retina != n.retina || o.commandIsCtrl != n.commandIsCtrl {
            perform("Применение настроек «\(bottle.name)»") { _, log in try await BottleStore.apply(bottle, log: log) }
        }
    }

    // MARK: - Running programs

    func run(path: String, arguments: String = "", environment: [String: String] = [:], in bottle: Bottle) {
        do {
            let context = try WineContext.make(for: bottle)
            let launched = try context.launch(path: path, arguments: ArgumentSplitter.split(arguments),
                                              extraEnvironment: environment)
            let item = RunningProgram(bottleID: bottle.id, title: launched.title, logURL: launched.logURL, process: launched.process)
            running.append(item)
            lastLog[bottle.id] = launched.logURL
            let id = item.id
            Task.detached { [weak self] in
                launched.process.waitUntilExit()
                await MainActor.run { _ = self?.running.removeAll { $0.id == id } }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func run(_ program: Program, in bottle: Bottle) {
        run(path: program.path, arguments: program.arguments, environment: program.environment, in: bottle)
    }

    func chooseAndRun(in bottle: Bottle) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.message = "Выберите .exe, .msi, .bat или .lnk"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run(path: url.path, in: bottle)
    }

    /// Runs a built-in Wine tool (winecfg, regedit, taskmgr, explorer…).
    func tool(_ name: String, in bottle: Bottle) {
        run(path: name, in: bottle)
    }

    func killAll(in bottle: Bottle) {
        Task {
            if let context = try? WineContext.make(for: bottle) { await context.killAll() }
        }
    }

    func openDriveC(_ bottle: Bottle) {
        NSWorkspace.shared.open(bottle.driveC)
    }

    func pin(_ program: Program, in bottle: Bottle) {
        var updated = bottle
        guard !updated.programs.contains(where: { $0.path == program.path }) else { return }
        updated.programs.append(program)
        save(updated)
    }

    func pin(url: URL, in bottle: Bottle) {
        pin(Program(name: url.deletingPathExtension().lastPathComponent, path: url.path), in: bottle)
    }

    func unpin(_ program: Program, in bottle: Bottle) {
        var updated = bottle
        updated.programs.removeAll { $0.id == program.id }
        save(updated)
    }

    func update(_ program: Program, in bottle: Bottle) {
        var updated = bottle
        guard let index = updated.programs.firstIndex(where: { $0.id == program.id }) else { return }
        updated.programs[index] = program
        save(updated)
    }

    func createShortcut(for program: Program, in bottle: Bottle) {
        var target = bottle
        var pinned = program
        if let existing = target.programs.first(where: { $0.path == program.path }) {
            pinned = existing
        } else {
            target.programs.append(program)
            save(target)
        }
        let cli = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/portconnect-cli")
        do {
            let app = try Shortcuts.create(for: pinned, in: target, cli: cli)
            NSWorkspace.shared.activateFileViewerSelecting([app])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func installStore(_ store: StoreLauncher, in bottle: Bottle) {
        perform("Установка \(store.name) в «\(bottle.name)»", determinate: true) { progress, log in
            _ = try await store.install(into: bottle, progress: progress, log: log)
        }
    }
}
