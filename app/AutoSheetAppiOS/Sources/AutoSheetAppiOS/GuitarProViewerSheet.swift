import AVFoundation
import SwiftUI

/// Visualiseur Guitar Pro : portées + tablature rendues par alphaTab, lecture
/// par soundfont, sélection de piste et fermeture. Lecture seule.
struct GuitarProViewerSheet: View {
    let file: GuitarProFile

    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = GuitarProSession()
    @StateObject private var bridge = AlphaTabBridge()

    var body: some View {
        NavigationStack {
            ZStack {
                Color(white: 0.98)
                AlphaTabWebView(file: file, session: session, bridge: bridge)
                    .opacity(session.error == nil ? 1 : 0)
                if let error = session.error {
                    GuitarProErrorView(message: error, name: file.url.lastPathComponent)
                } else if session.isRendering {
                    ProgressView("Rendu de la tablature…")
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .safeAreaInset(edge: .bottom) { playbackBar }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(titre)
                            .font(.headline)
                            .lineLimit(1)
                        Text(sousTitre)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .accessibilityIdentifier("guitarProClose")
                }
            }
            .task {
                // Filet : un fichier qu'alphaTab n'arrive pas à lire ne produit
                // ni rendu ni erreur explicite, la feuille resterait sur
                // « Rendu… ».
                try? await Task.sleep(for: .seconds(20))
                if session.isRendering, session.error == nil {
                    session.error = "Le fichier n'a pas pu être lu : aucun rendu après 20 secondes."
                }
            }
            .onAppear(perform: preparerSessionAudio)
        }
    }

    private var titre: String {
        session.title.isEmpty ? file.url.lastPathComponent : session.title
    }

    /// Artiste, nom du fichier et nombre de mesures : ce que le fichier dit de
    /// lui-même, sans rien inventer.
    private var sousTitre: String {
        var morceaux: [String] = []
        if !session.artist.isEmpty { morceaux.append(session.artist) }
        morceaux.append(file.url.lastPathComponent)
        if session.measures > 0 { morceaux.append("\(session.measures) mesure(s)") }
        return morceaux.joined(separator: " · ")
    }

    /// WKWebView sort par défaut en catégorie « ambient » : le son serait coupé
    /// par le commutateur silencieux de l'iPhone.
    private func preparerSessionAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    private var playbackBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button {
                    bridge.togglePlayback()
                } label: {
                    Label(session.isPlaying ? "Pause" : "Lecture",
                          systemImage: session.isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.error != nil || !session.isPlayerReady)
                .accessibilityIdentifier("guitarProPlay")

                trackSelector

                Spacer(minLength: 0)

                if session.error == nil {
                    if session.isPlayerReady {
                        Text("Lecture seule")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            if session.audioBlocked {
                Text("Son bloqué par iOS : appuie sur « Activer le son » sur la partition.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
    }

    @ViewBuilder
    private var trackSelector: some View {
        if session.tracks.count > 1 {
            Menu {
                ForEach(Array(session.tracks.enumerated()), id: \.offset) { index, nom in
                    Button {
                        session.trackIndex = index
                    } label: {
                        if index == session.trackIndex {
                            Label(nom, systemImage: "checkmark")
                        } else {
                            Text(nom)
                        }
                    }
                }
            } label: {
                Label(nomPiste, systemImage: "guitars")
                    .lineLimit(1)
            }
            .accessibilityIdentifier("guitarProTrack")
        } else if let nom = session.tracks.first {
            Text(nom)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var nomPiste: String {
        guard session.tracks.indices.contains(session.trackIndex) else { return "Piste" }
        return session.tracks[session.trackIndex]
    }
}

/// Message affiché quand alphaTab ne sait pas lire le fichier.
private struct GuitarProErrorView: View {
    let message: String
    let name: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            Text("Fichier illisible")
                .font(.headline)
            Text(name)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text("Formats acceptés : \(GuitarProFormat.acceptedExtensions).")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(24)
        .accessibilityIdentifier("guitarProError")
    }
}
