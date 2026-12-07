import AppKit
import SwiftUI

/// Feuille « Chapitres » : mosaïque de vignettes, sélection multiple et
/// lancement de la transcription des chapitres retenus.
struct ChapterSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 16)]

    private var chapterIndices: [Int] { store.chapters.map(\.index) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
            Divider()
            actionBar
        }
        .frame(minWidth: 760, minHeight: 520)
        .task { await store.loadChapters() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Chapitres")
                .font(.title2)
            Text(store.searchSource.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(20)
    }

    @ViewBuilder
    private var content: some View {
        if store.isLoadingChapters && store.chapters.isEmpty {
            ProgressView("Lecture des chapitres...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.chapters.isEmpty {
            VStack(spacing: 8) {
                Text("Aucun chapitre détecté pour cette vidéo.")
                Text("La vidéo entière reste transcriptible depuis la recherche.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ChapterCard(
                        chapter: nil,
                        selected: store.chapterSelection.includesWholeSong
                    ) {
                        store.chapterSelection.toggleWholeSong()
                    }
                    ForEach(store.chapters) { chapter in
                        ChapterCard(
                            chapter: chapter,
                            selected: store.chapterSelection.chapterIndices.contains(chapter.index)
                        ) {
                            store.chapterSelection.toggle(chapter: chapter.index)
                        }
                    }
                }
                .padding(20)
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button(
                store.chapterSelection.selectsAll(chapterIndices)
                    ? "Tout désélectionner"
                    : "Tout sélectionner"
            ) {
                if store.chapterSelection.selectsAll(chapterIndices) {
                    store.chapterSelection.deselectAll()
                } else {
                    store.chapterSelection.selectAll(chapterIndices)
                }
            }
            .disabled(store.chapters.isEmpty)
            Spacer()
            Button("Fermer") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Transcrire la sélection") {
                let selection = store.chapterSelection.generationArgument
                dismiss()
                Task { await store.generate(chapters: selection) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.chapterSelection.isEmpty || store.isGenerating)
        }
        .padding(20)
    }
}

/// Carte de la mosaïque : vignette, titre et durée. `chapter` à `nil` donne la
/// carte « Tout le morceau ».
private struct ChapterCard: View {
    let chapter: Chapter?
    let selected: Bool
    let action: () -> Void

    private var title: String {
        guard let chapter else { return "Tout le morceau" }
        let trimmed = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Chapitre \(chapter.index)" : trimmed
    }

    private var subtitle: String {
        guard let chapter else { return "Vidéo entière" }
        return "Chapitre \(chapter.index) · \(chapter.durationLabel)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChapterThumbnail(
                path: chapter?.thumbnail,
                systemImage: chapter == nil ? "rectangle.stack" : "music.note"
            )
            .frame(height: 101)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(selected ? 0.12 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    selected ? Color.accentColor : Color.white.opacity(0.15),
                    lineWidth: selected ? 3 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// Vignette JPEG du chapitre, avec un placeholder quand le fichier manque ou
/// que le CLI n'a pas pu l'écrire.
private struct ChapterThumbnail: View {
    let path: String?
    let systemImage: String

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.black.opacity(0.45))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: path) {
            guard let path, !path.isEmpty else {
                image = nil
                return
            }
            image = NSImage(contentsOfFile: path)
        }
    }
}
