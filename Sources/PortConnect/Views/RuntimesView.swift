import PortConnectCore
import SwiftUI

struct RuntimesView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmRemove: WineRuntime?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("Установленные среды") {
                    if model.runtimes.isEmpty {
                        Text("Пока ничего. Скачайте сборку ниже: рекомендуем Game Porting Toolkit.").foregroundStyle(.secondary)
                    }
                    ForEach(model.runtimes) { runtime in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(runtime.name).bold()
                                    if runtime.hasD3DMetal { tag("D3DMetal", .green) }
                                    if !runtime.managed { tag("системная", .gray) }
                                    if !runtime.isUsable { tag("не запускается", .red) }
                                }
                                Text(runtime.rootPath).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            Spacer()
                            if runtime.managed && !runtime.hasD3DMetal {
                                Button("Добавить D3DMetal…") { model.importGPTK(into: runtime) }
                                    .help("Импортировать D3DMetal из Game Porting Toolkit")
                            }
                            if runtime.managed {
                                Button(role: .destructive) { confirmRemove = runtime } label: { Image(systemName: "trash") }
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
                    }
                }

                section("Скачать Wine") {
                    ForEach(RuntimeChannel.all) { channel in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(channel.title).bold()
                                Text(channel.summary).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Скачать") { model.installRuntime(channel) }
                        }
                    }
                    Text("Сборки Wine для macOS от Gcenx (они же в Homebrew), берутся с GitHub.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                section("D3DMetal (DirectX 11/12 → Metal)") {
                    Text("""
                        D3DMetal — часть Apple Game Porting Toolkit. Apple не разрешает распространять его вместе \
                        с другими программами, поэтому скачайте образ сами: developer.apple.com → Downloads → \
                        «Game Porting Toolkit» (нужен бесплатный Apple ID). Откройте .dmg и нажмите \
                        «Добавить D3DMetal…» у скачанной среды Game Porting Toolkit. Появится её копия с D3DMetal.
                        """)
                    .foregroundStyle(.secondary)
                    Link("Открыть страницу загрузок Apple", destination: URL(string: "https://developer.apple.com/download/all/?q=game%20porting%20toolkit")!)
                }

                section("DXVK (DirectX 9–11 → Vulkan → Metal)") {
                    HStack {
                        Text(model.dxvkVersion.map { "Установлен \($0)" } ?? "Не установлен")
                            .foregroundStyle(model.dxvkVersion == nil ? .secondary : .primary)
                        Spacer()
                        Button(model.dxvkVersion == nil ? "Скачать DXVK" : "Обновить") { model.downloadDXVK() }
                    }
                    Text("DXVK-macOS от Gcenx. Включается в настройках бутылки: «Графика → DXVK».")
                        .font(.caption).foregroundStyle(.secondary)
                }

                section("Rosetta 2") {
                    HStack {
                        if !Rosetta.isNeeded {
                            Text("Не нужна: это Mac на Intel.")
                        } else if model.rosettaMissing {
                            Text("Не установлена").foregroundStyle(.orange)
                            Spacer()
                            Button("Установить") { model.installRosetta() }
                        } else {
                            Label("Установлена", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .navigationTitle("Среды Wine")
        .confirmationDialog("Удалить среду «\(confirmRemove?.name ?? "")»?", isPresented: Binding(
            get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button("Удалить", role: .destructive) {
                if let runtime = confirmRemove { model.removeRuntime(runtime) }
                confirmRemove = nil
            }
        } message: {
            Text("Бутылки останутся, но им нужно будет выбрать другую среду.")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold())
            content()
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.2)))
            .foregroundStyle(color)
    }
}
