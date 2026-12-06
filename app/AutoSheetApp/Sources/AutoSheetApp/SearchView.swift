import AppKit
import SwiftUI

struct SearchView: View {
    @EnvironmentObject var store: Store
    @State private var source = ""
    @State private var running = false
    @State private var message = ""
    @FocusState private var urlFocused: Bool

    var body: some View {
        VStack(spacing: 20) {
            Text("Transcrire une vidéo YouTube de guitare classique")
                .font(.title2)
            HStack {
                TextField("https://www.youtube.com/watch?v=...", text: $source)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("URL de la vidéo")
                    .focused($urlFocused)
                    .onSubmit(generate)
                Button("Coller", action: paste)
                Button("Générer") { generate() }
                    .buttonStyle(.borderedProminent)
                    .disabled(source.isEmpty || running)
            }
            if running {
                ProgressView()
                Text("Téléchargement, transcription et rendu en cours...")
                    .foregroundStyle(.secondary)
            }
            if !message.isEmpty {
                Text(message)
                    .foregroundStyle(message.hasPrefix("Erreur") ? .red : .secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: 640)
        .defaultFocus($urlFocused, true)
        .task { urlFocused = true }
    }

    private func paste() {
        if let text = NSPasteboard.general.string(forType: .string) {
            source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        urlFocused = true
    }

    private func generate() {
        guard !source.isEmpty, !running else { return }
        running = true
        message = ""
        let dirName = UUID().uuidString
        let outDir = store.generationsDir(for: dirName)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        EngineBridge.generate(enginePath: store.settings.enginePath, source: source, outDir: outDir) { result in
            running = false
            switch result {
            case .success:
                store.addGeneration(dirName: dirName)
                message = ""
            case .failure(let error):
                message = "Erreur : \(error.localizedDescription)"
            }
        }
    }
}
