import AppKit
import SwiftUI

struct SearchView: View {
    @EnvironmentObject var store: Store
    @FocusState private var urlFocused: Bool
    @State private var showsChapters = false

    var body: some View {
        VStack(spacing: 20) {
            Text("Transcrire une vidéo YouTube de guitare classique")
                .font(.title2)
            HStack {
                TextField("https://www.youtube.com/watch?v=...", text: $store.searchSource)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("URL de la vidéo")
                    .focused($urlFocused)
                    .onSubmit(generate)
                Button("Coller", action: paste)
                Button("Générer") { generate() }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.searchSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isGenerating)
                Button("Chapitres") { showsChapters = true }
                    .disabled(store.searchSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isGenerating)
                    .help("Choisir les chapitres à transcrire")
            }
            if store.isGenerating {
                progress
            }
            if let error = store.generationError {
                Text(error)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: 640)
        .defaultFocus($urlFocused, true)
        .task { urlFocused = true }
        .sheet(isPresented: $showsChapters) {
            ChapterSheet()
                .environmentObject(store)
        }
    }

    @ViewBuilder
    private var progress: some View {
        if let progress = store.generationProgress {
            ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                .frame(maxWidth: 320)
            Text("\(progress.done) / \(progress.total) chapitres transcrits")
                .foregroundStyle(.secondary)
        } else {
            ProgressView()
            Text("Téléchargement, transcription et rendu en cours...")
                .foregroundStyle(.secondary)
        }
    }

    private func paste() {
        if let text = NSPasteboard.general.string(forType: .string) {
            store.searchSource = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        urlFocused = true
    }

    private func generate() {
        Task { await store.generate(chapters: store.chapterSelection.generationArgument) }
    }
}
