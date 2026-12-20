import AppKit
import PortConnectCore
import SwiftUI
import UniformTypeIdentifiers

struct BottleView: View {
    @EnvironmentObject var model: AppModel
    let bottle: Bottle
    @State private var tab = 0
    @State private var confirmDelete = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            TabView(selection: $tab) {
                ProgramsTab(bottle: bottle).tabItem { Text("Программы") }.tag(0)
                StoresTab(bottle: bottle).tabItem { Text("Магазины") }.tag(1)
                SettingsTab(bottle: bottle).tabItem { Text("Настройки") }.tag(2)
                LogTab(bottle: bottle).tabItem { Text("Журнал") }.tag(3)
            }
            .padding(12)
        }
        .navigationTitle(bottle.name)
        .dropDestination(for: URL.self) { urls, _ in
            for url in urls { model.run(path: url.path, in: bottle) }
            return !urls.isEmpty
        }
        .confirmationDialog("Удалить бутылку «\(bottle.name)» со всеми установленными в ней играми?",
                            isPresented: $confirmDelete) {
            Button("Удалить", role: .destructive) { model.deleteBottle(bottle) }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(bottle.name).font(.title2.bold())
                Text("\(model.runtimeName(for: bottle)) · \(bottle.settings.windowsVersion.title) · \(bottle.settings.backend.title)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.chooseAndRun(in: bottle) } label: { Label("Запустить .exe…", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
            Menu {
                Button("Открыть диск C: в Finder") { model.openDriveC(bottle) }
                Divider()
                Button("Настройка Wine (winecfg)") { model.tool("winecfg", in: bottle) }
                Button("Редактор реестра") { model.tool("regedit", in: bottle) }
                Button("Диспетчер задач") { model.tool("taskmgr", in: bottle) }
                Button("Проводник") { model.tool("explorer", in: bottle) }
                Button("Командная строка") { model.tool("wineconsole", in: bottle) }
                Divider()
                Button("Завершить все процессы") { model.killAll(in: bottle) }
                Button("Удалить бутылку…", role: .destructive) { confirmDelete = true }
            } label: {
                Label("Инструменты", systemImage: "wrench.and.screwdriver")
            }
            .fixedSize()
        }
        .padding(16)
    }
}

// MARK: - Programs

struct ProgramsTab: View {
    @EnvironmentObject var model: AppModel
    let bottle: Bottle
    @State private var discovered: [Program] = []
    @State private var editing: Program?

    private var running: [RunningProgram] { model.running.filter { $0.bottleID == bottle.id } }
    private var unpinned: [Program] {
        discovered.filter { found in
            !bottle.programs.contains { $0.path == found.path || $0.name.caseInsensitiveCompare(found.name) == .orderedSame }
        }
    }

    var body: some View {
        List {
            if !running.isEmpty {
                Section("Запущено") {
                    ForEach(running) { item in
                        HStack {
                            Image(systemName: "circle.fill").foregroundStyle(.green).font(.caption2)
                            Text(item.title)
                            Spacer()
                            Button("Остановить") { item.process.terminate() }
                        }
                    }
                }
            }
            Section("Закреплённые") {
                if bottle.programs.isEmpty {
                    Text("Закрепите программу ниже, установите магазин или перетащите сюда .exe.")
                        .foregroundStyle(.secondary)
                }
                ForEach(bottle.programs) { program in
                    ProgramRow(program: program, pinned: true,
                               onRun: { model.run(program, in: bottle) },
                               onPin: { model.unpin(program, in: bottle) },
                               onEdit: { editing = program },
                               onShortcut: { model.createShortcut(for: program, in: bottle) })
                }
            }
            Section {
                ForEach(unpinned) { program in
                    ProgramRow(program: program, pinned: false,
                               onRun: { model.run(program, in: bottle) },
                               onPin: { model.pin(program, in: bottle) },
                               onEdit: nil,
                               onShortcut: { model.createShortcut(for: program, in: bottle) })
                }
                if unpinned.isEmpty {
                    Text("Ярлыки из меню «Пуск» появятся здесь после установки программ.").foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Найдено в меню «Пуск»")
                    Spacer()
                    Button("Обновить") { refresh() }.buttonStyle(.link)
                    Button("Закрепить .exe…") { pickAndPin() }.buttonStyle(.link)
                }
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: model.activities.count) { _, _ in refresh() }
        .onChange(of: model.running.count) { _, _ in refresh() }
        .sheet(item: $editing) { program in
            ProgramEditor(program: program) { model.update($0, in: bottle) }
        }
    }

    private func refresh() { discovered = BottleStore.discoverPrograms(in: bottle) }

    private func pickAndPin() {
        let panel = NSOpenPanel()
        panel.directoryURL = bottle.driveC
        panel.allowedContentTypes = [UTType(filenameExtension: "exe"), UTType(filenameExtension: "lnk"),
                                     UTType(filenameExtension: "bat")].compactMap { $0 }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.pin(url: url, in: bottle)
    }
}

struct ProgramRow: View {
    let program: Program
    let pinned: Bool
    let onRun: () -> Void
    let onPin: () -> Void
    let onEdit: (() -> Void)?
    let onShortcut: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: program.path.lowercased().hasSuffix(".lnk") ? "link" : "app")
                .frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(program.name)
                if !program.arguments.isEmpty {
                    Text(program.arguments).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button(action: onRun) { Image(systemName: "play.fill") }.help("Запустить")
            Menu {
                Button(pinned ? "Открепить" : "Закрепить", action: onPin)
                if let onEdit { Button("Аргументы и переменные…", action: onEdit) }
                Button("Ярлык в Программах (Launchpad)", action: onShortcut)
                Button("Показать в Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([program.url])
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .fixedSize()
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onRun)
    }
}

struct ProgramEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var program: Program
    @State private var environmentText = ""
    let onSave: (Program) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(program.name).font(.title3.bold())
            Form {
                TextField("Название", text: $program.name)
                TextField("Аргументы запуска", text: $program.arguments)
                VStack(alignment: .leading) {
                    Text("Переменные окружения (КЛЮЧ=значение, по одной на строку)")
                    TextEditor(text: $environmentText).font(.body.monospaced()).frame(height: 90)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Сохранить") {
                    program.environment = EnvironmentText.parse(environmentText)
                    onSave(program)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { environmentText = EnvironmentText.format(program.environment) }
    }
}

enum EnvironmentText {
    static func parse(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            let key = parts.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            guard !key.isEmpty, parts.count == 2 else { continue }
            result[key] = String(parts[1]).trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    static func format(_ env: [String: String]) -> String {
        env.keys.sorted().map { "\($0)=\(env[$0] ?? "")" }.joined(separator: "\n")
    }
}

// MARK: - Stores

struct StoresTab: View {
    @EnvironmentObject var model: AppModel
    let bottle: Bottle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Установите магазин, войдите в аккаунт и ставьте игры как на Windows.")
                    .foregroundStyle(.secondary)
                ForEach(StoreLauncher.all) { store in
                    let installed = store.isInstalled(in: bottle)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(store.name).font(.headline)
                            Text(store.note).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if installed {
                            Button("Запустить") {
                                let path = store.executableURL(in: bottle).path
                                let program = bottle.programs.first { $0.path == path }
                                    ?? Program(name: store.name, path: path, arguments: store.defaultArguments)
                                model.run(program, in: bottle)
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button("Установить") { model.installStore(store, in: bottle) }
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
                }
            }
            .padding(8)
        }
    }
}

// MARK: - Settings

struct SettingsTab: View {
    @EnvironmentObject var model: AppModel
    let bottle: Bottle
    @State private var draft: Bottle
    @State private var environmentText: String

    init(bottle: Bottle) {
        self.bottle = bottle
        _draft = State(initialValue: bottle)
        _environmentText = State(initialValue: EnvironmentText.format(bottle.settings.environment))
    }

    private var runtime: WineRuntime? {
        model.runtimes.first { $0.id == draft.runtimeID } ?? RuntimeStore.defaultRuntime()
    }

    var body: some View {
        Form {
            Section("Основное") {
                TextField("Название", text: $draft.name)
                Picker("Среда Wine", selection: Binding(get: { draft.runtimeID ?? "" },
                                                        set: { draft.runtimeID = $0.isEmpty ? nil : $0 })) {
                    Text("По умолчанию").tag("")
                    ForEach(model.runtimes.filter(\.isUsable)) { runtime in
                        Text(runtime.hasD3DMetal ? "\(runtime.name)  ·  D3DMetal" : runtime.name).tag(runtime.id)
                    }
                }
                Picker("Версия Windows", selection: $draft.settings.windowsVersion) {
                    ForEach(WindowsVersion.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Графика") {
                Picker("DirectX", selection: $draft.settings.backend) {
                    ForEach(GraphicsBackend.allCases) { Text($0.title).tag($0) }
                }
                Text(draft.settings.backend.hint).font(.caption).foregroundStyle(.secondary)
                if draft.settings.backend == .d3dmetal && runtime?.hasD3DMetal != true {
                    Label("У выбранной среды нет D3DMetal. Импортируйте GPTK в «Средах Wine».", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if draft.settings.backend == .dxvk {
                    if model.dxvkVersion == nil {
                        Label("DXVK не скачан: скачайте его в «Средах Wine».", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    Toggle("Асинхронная компиляция шейдеров (меньше фризов)", isOn: $draft.settings.dxvkAsync)
                    Toggle("HUD DXVK (FPS)", isOn: $draft.settings.dxvkHUD)
                }
                Toggle("Metal HUD (FPS, кадр, GPU)", isOn: $draft.settings.metalHUD)
                Toggle("Режим Retina (полное разрешение)", isOn: $draft.settings.retina)
            }
            Section("Производительность и ввод") {
                Toggle("MSync (быстрая синхронизация, для сборок CrossOver)", isOn: $draft.settings.msync)
                Toggle("ESync", isOn: $draft.settings.esync)
                Toggle("Сообщать играм о поддержке AVX (Rosetta, macOS 15+)", isOn: $draft.settings.advertiseAVX)
                Toggle("⌘ работает как Ctrl", isOn: $draft.settings.commandIsCtrl)
            }
            Section("Для опытных") {
                TextField("DLL overrides (например dinput8=n,b)", text: $draft.settings.dllOverrides)
                TextField("WINEDEBUG", text: $draft.settings.wineDebug)
                VStack(alignment: .leading) {
                    Text("Переменные окружения (КЛЮЧ=значение)")
                    TextEditor(text: $environmentText).font(.body.monospaced()).frame(height: 80)
                }
            }
            HStack {
                Spacer()
                Button("Сбросить") {
                    draft = bottle
                    environmentText = EnvironmentText.format(bottle.settings.environment)
                }
                .disabled(!isChanged)
                Button("Сохранить") {
                    draft.settings.environment = EnvironmentText.parse(environmentText)
                    model.save(draft)
                }
                .keyboardShortcut("s")
                .buttonStyle(.borderedProminent)
                .disabled(!isChanged)
            }
        }
        .formStyle(.grouped)
    }

    private var isChanged: Bool {
        var current = draft
        current.settings.environment = EnvironmentText.parse(environmentText)
        return current != bottle
    }
}

// MARK: - Log

struct LogTab: View {
    @EnvironmentObject var model: AppModel
    let bottle: Bottle
    @State private var text = ""
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var logURL: URL? {
        if let url = model.lastLog[bottle.id] { return url }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Paths.logs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(bottle.id + "-") }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da < db
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(logURL?.lastPathComponent ?? "Журнала пока нет: запустите программу.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let url = logURL {
                    Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.05)))
        }
        .onAppear(perform: load)
        .onReceive(timer) { _ in load() }
    }

    private func load() {
        guard let url = logURL, let data = try? Data(contentsOf: url) else { text = ""; return }
        // Show the last 200 KB at most.
        let tail = data.count > 200_000 ? data.suffix(200_000) : data
        text = String(decoding: tail, as: UTF8.self)
    }
}
