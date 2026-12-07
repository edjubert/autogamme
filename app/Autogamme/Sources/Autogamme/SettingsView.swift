import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var enginePath: String = ""

    var body: some View {
        Form {
            Section("Moteur") {
                TextField("Chemin du CLI autogamme", text: $enginePath)
                    .textFieldStyle(.roundedBorder)
                Text("Chemin détecté depuis le dossier de travail ou depuis l’application, dans rust/target/release/autogamme.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Enregistrer") {
                    var updated = store.settings
                    updated.enginePath = enginePath.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.updateSettings(updated)
                }
            }
            Section("Accordage par défaut") {
                Picker("Accordage", selection: Binding(
                    get: { store.settings.defaultTuningId },
                    set: { id in
                        var updated = store.settings
                        updated.defaultTuningId = id
                        store.updateSettings(updated)
                    }
                )) {
                    ForEach(store.tunings) { tuning in
                        Text(tuning.name).tag(tuning.id)
                    }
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
