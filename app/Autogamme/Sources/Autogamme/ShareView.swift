import AppKit
import AutogammeCore
import CoreImage
import SwiftUI

/// QR code du payload de partage, rendu par CoreImage.
enum ShareQRCode {
    /// Image du QR code encodant `payload`, nil si la génération échoue.
    static func image(for payload: String, scale: CGFloat = 8) -> CGImage? {
        guard let message = payload.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(message, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
              !output.extent.isEmpty else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// Présente le panneau de partage natif (AirDrop, Messages, Mail…) sur un
/// fichier, et signale la fin du partage pour libérer l'archive temporaire.
private struct SharingServicePicker: NSViewRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        context.coordinator.present(url: url, from: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Coordinator: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
        private let onFinish: () -> Void
        /// Retient le panneau tant qu'il est ouvert.
        private var picker: NSSharingServicePicker?
        private var isFinished = false

        init(onFinish: @escaping () -> Void) {
            self.onFinish = onFinish
        }

        func present(url: URL, from view: NSView) {
            guard picker == nil else { return }
            let picker = NSSharingServicePicker(items: [url])
            picker.delegate = self
            self.picker = picker
            // L'ancre n'a de fenêtre qu'une fois la vue installée par SwiftUI.
            DispatchQueue.main.async {
                picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
            }
        }

        func sharingServicePicker(
            _ picker: NSSharingServicePicker,
            delegateFor sharingService: NSSharingService
        ) -> NSSharingServiceDelegate? {
            self
        }

        func sharingService(_ service: NSSharingService, didShareItems items: [Any]) {
            finish()
        }

        func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: Error) {
            finish()
        }

        private func finish() {
            guard !isFinished else { return }
            isFinished = true
            picker = nil
            onFinish()
        }
    }
}

/// Feuille de partage d'une génération vers l'app iPhone : démarre un serveur
/// HTTP local, affiche le QR code, l'URL à joindre et l'état du transfert.
@MainActor
struct ShareView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var server: ShareServer
    private let title: String
    private let directory: URL
    private let enginePath: String

    /// Progression de la préparation de l'archive `.autogamme`.
    private enum BundleState: Equatable {
        case idle
        case preparing
        case ready
        case failed(String)
    }

    @State private var bundle: BundleState = .idle
    @State private var archiveURL: URL?

    init(generation: Generation, directory: URL, enginePath: String) {
        title = generation.manifest.title
        self.directory = directory
        self.enginePath = enginePath
        _server = StateObject(wrappedValue: ShareServer(directory: directory))
    }

    private var payload: String? {
        guard let baseURL = server.baseURL else { return nil }
        return ShareProtocol.payload(base: baseURL, token: server.token)
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("Partager vers iPhone")
                    .font(.title2)
                Text(title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            qrCode

            if let baseURL = server.baseURL {
                VStack(spacing: 4) {
                    Text(baseURL.absoluteString)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    Text("Scanne le QR code depuis l’app iPhone, sur le même réseau Wi-Fi.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }

            stateRow

            Divider()

            shareSection

            HStack {
                Button("Arrêter") { server.stop() }
                    .disabled(!server.state.isActive)
                Button("Fermer") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .task {
            // Un échec est déjà porté par l'état affiché par la feuille.
            _ = try? await server.start()
        }
        .onDisappear {
            discardArchive()
            server.stop()
        }
    }

    /// Archive `.autogamme` de la génération, partagée par AirDrop.
    private var shareSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Partage natif")
                .font(.headline)
            Text("Archive .autogamme de la génération, à envoyer par AirDrop ou Messages.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    Task { await prepareArchive() }
                } label: {
                    Label("Partager par AirDrop", systemImage: "square.and.arrow.up")
                }
                .disabled(bundle == .preparing)
                .background(alignment: .center) {
                    if let archiveURL {
                        SharingServicePicker(url: archiveURL) {
                            // Le panneau appelle ce retour depuis son propre
                            // delegate : on retire la vue au tour suivant.
                            DispatchQueue.main.async {
                                discardArchive()
                                bundle = .idle
                            }
                        }
                        .frame(width: 1, height: 1)
                    }
                }
                if bundle == .preparing {
                    ProgressView()
                        .controlSize(.small)
                    Text("Création de l’archive…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if case .failed(let message) = bundle {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Crée l'archive temporaire, puis laisse le panneau de partage s'ouvrir.
    private func prepareArchive() async {
        guard bundle != .preparing else { return }
        discardArchive()
        bundle = .preparing
        do {
            archiveURL = try await ShareBundle.create(
                enginePath: enginePath,
                generationDirectory: directory,
                title: title
            )
            bundle = .ready
        } catch {
            bundle = .failed(error.localizedDescription)
        }
    }

    /// Retire l'archive temporaire et son dossier.
    private func discardArchive() {
        guard let archiveURL else { return }
        ShareBundle.remove(archiveURL)
        self.archiveURL = nil
    }

    @ViewBuilder
    private var qrCode: some View {
        if let payload, let image = ShareQRCode.image(for: payload) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 240, height: 240)
                .padding(12)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("QR code de partage vers l’app iPhone")
        } else {
            RoundedRectangle(cornerRadius: 12)
                .fill(.quaternary)
                .frame(width: 264, height: 264)
                .overlay { ProgressView() }
        }
    }

    private var stateRow: some View {
        HStack(spacing: 8) {
            switch server.state {
            case .idle, .transferring:
                ProgressView()
                    .controlSize(.small)
            case .waiting:
                Image(systemName: "dot.radiowaves.left.and.right")
            case .finished:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .stopped:
                Image(systemName: "stop.circle")
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            Text(server.state.label)
            Spacer()
        }
        .font(.callout)
    }
}
