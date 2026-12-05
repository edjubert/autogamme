import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var enginePath: String = ""

    var body: some View {
        Form {
            Section("Moteur") {
                TextField("Chemin du CLI auto_sheet", text: $enginePath)
                    .textFieldStyle(.roundedBorder)
                Text("Par défaut : .venv311/bin/auto_sheet trouvé depuis le dépôt du projet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Enregistrer") {
                    store.settings.enginePath = enginePath
                    store.saveSettings()
                }
            }
            Section("Accordage par défaut") {
                Picker("Accordage", selection: $store.settings.defaultTuningId) {
                    ForEach(store.tunings) { tuning in
                        Text(tuning.name).tag(tuning.id)
                    }
                }
                .onChange(of: store.settings.defaultTuningId) {
                    store.saveSettings()
                }
            }
            Section("Historique") {
                Button("Vider l'historique", role: .destructive) {
                    store.clearHistory()
                }
            }
        }
        .formStyle(.grouped)
        .padding(32)
        .frame(maxWidth: 640)
        .navigationTitle("Réglages")
        .onAppear {
            enginePath = store.settings.enginePath
        }
    }
}
