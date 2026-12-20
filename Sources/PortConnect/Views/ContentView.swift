import AppKit
import PortConnectCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var showingNewBottle = false

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                Section("Бутылки") {
                    ForEach(model.bottles) { bottle in
                        Label(bottle.name, systemImage: "shippingbox")
                            .badge(model.running.filter { $0.bottleID == bottle.id }.count)
                            .tag(SidebarItem.bottle(bottle.id))
                    }
                    if model.bottles.isEmpty {
                        Text("Пока нет ни одной").foregroundStyle(.secondary)
                    }
                }
                Section("Система") {
                    Label("Среды Wine", systemImage: "cpu").tag(SidebarItem.runtimes)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .toolbar {
                ToolbarItem {
                    Button { showingNewBottle = true } label: { Label("Новая бутылка", systemImage: "plus") }
                        .help("Создать бутылку (отдельный префикс Wine)")
                }
            }
        } detail: {
            VStack(spacing: 0) {
                SetupBanner()
                Group {
                    switch model.selection {
                    case let .bottle(id):
                        if let bottle = model.bottle(id) {
                            BottleView(bottle: bottle).id(bottle.id)
                        } else {
                            EmptyState(showingNewBottle: $showingNewBottle)
                        }
                    case .runtimes:
                        RuntimesView()
                    case nil:
                        EmptyState(showingNewBottle: $showingNewBottle)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                ActivityBar()
            }
        }
        .sheet(isPresented: $showingNewBottle) { NewBottleSheet() }
        .sheet(isPresented: Binding(get: { !model.pendingOpen.isEmpty },
                                    set: { if !$0 { model.pendingOpen = [] } })) {
            OpenWithSheet()
        }
        .alert("Что-то пошло не так", isPresented: Binding(get: { model.errorMessage != nil },
                                                          set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct EmptyState: View {
    @EnvironmentObject var model: AppModel
    @Binding var showingNewBottle: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller").font(.system(size: 52)).foregroundStyle(.secondary)
            Text("Windows-игры на Mac").font(.title2.bold())
            Text("Бутылка — отдельная «Windows» со своими настройками и программами.\nСоздайте бутылку, затем установите Steam или запустите .exe.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Создать бутылку") { showingNewBottle = true }
                .buttonStyle(.borderedProminent)
                .disabled(model.runtimes.isEmpty)
            if model.runtimes.isEmpty {
                Text("Сначала скачайте Wine во вкладке «Среды Wine».").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(40)
    }
}

/// First-run problems: no Rosetta, no Wine.
struct SetupBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if model.rosettaMissing {
                banner(icon: "exclamationmark.triangle.fill", color: .orange,
                       text: "Wine для Mac — программа для Intel. На Apple Silicon ей нужна Rosetta 2.",
                       button: "Установить Rosetta") { model.installRosetta() }
            }
            if model.runtimes.isEmpty {
                banner(icon: "arrow.down.circle.fill", color: .blue,
                       text: "Нет ни одной среды Wine. Рекомендуем сборку Game Porting Toolkit (Wine CrossOver).",
                       button: "Скачать Wine") {
                    if let channel = RuntimeChannel.named("gptk") { model.installRuntime(channel) }
                }
            }
        }
    }

    private func banner(icon: String, color: Color, text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(color)
            Text(text)
            Spacer()
            Button(button, action: action)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(color.opacity(0.12))
    }
}

struct ActivityBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if !model.activities.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.activities) { activity in
                    HStack(spacing: 10) {
                        if let progress = activity.progress {
                            ProgressView(value: progress).frame(width: 120)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Text(activity.title).bold()
                        Text(activity.lastLine).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.bar)
        }
    }
}

/// Shown when a Windows file was opened from Finder or dragged on the Dock icon.
struct OpenWithSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var bottleID: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Запустить в бутылке").font(.title3.bold())
            ForEach(model.pendingOpen, id: \.self) { url in
                Label(url.lastPathComponent, systemImage: "doc")
            }
            if model.bottles.isEmpty {
                Text("Сначала создайте бутылку.").foregroundStyle(.secondary)
            } else {
                Picker("Бутылка", selection: $bottleID) {
                    ForEach(model.bottles) { Text($0.name).tag($0.id) }
                }
            }
            HStack {
                Spacer()
                Button("Отмена") { model.pendingOpen = []; dismiss() }
                Button("Запустить") {
                    if let bottle = model.bottle(bottleID) {
                        for url in model.pendingOpen { model.run(path: url.path, in: bottle) }
                    }
                    model.pendingOpen = []
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.bottle(bottleID) == nil)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { bottleID = model.bottles.first?.id ?? "" }
    }
}
