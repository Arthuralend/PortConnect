import PortConnectCore
import SwiftUI

struct NewBottleSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Игры"
    @State private var runtimeID = ""
    @State private var settings = BottleSettings()

    private var usableRuntimes: [WineRuntime] { model.runtimes.filter(\.isUsable) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Новая бутылка").font(.title2.bold())
            Form {
                TextField("Название", text: $name)
                Picker("Среда Wine", selection: $runtimeID) {
                    ForEach(usableRuntimes) { runtime in
                        Text(runtime.hasD3DMetal ? "\(runtime.name)  ·  D3DMetal" : runtime.name).tag(runtime.id)
                    }
                }
                Picker("Версия Windows", selection: $settings.windowsVersion) {
                    ForEach(WindowsVersion.allCases) { Text($0.title).tag($0) }
                }
                Picker("Графика", selection: $settings.backend) {
                    ForEach(GraphicsBackend.allCases) { Text($0.title).tag($0) }
                }
                Text(settings.backend.hint).font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            if usableRuntimes.isEmpty {
                Label("Нет рабочей среды Wine: скачайте её в «Средах Wine».", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Создать") {
                    model.createBottle(name: name, runtimeID: runtimeID.isEmpty ? nil : runtimeID, settings: settings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || usableRuntimes.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            let preferred = usableRuntimes.first(where: \.hasD3DMetal) ?? usableRuntimes.first
            runtimeID = preferred?.id ?? ""
            if preferred?.hasD3DMetal == true { settings.backend = .d3dmetal }
        }
    }
}
