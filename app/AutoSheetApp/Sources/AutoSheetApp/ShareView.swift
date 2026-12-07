import AutoSheetCore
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

/// Feuille de partage d'une génération vers l'app iPhone : démarre un serveur
/// HTTP local, affiche le QR code, l'URL à joindre et l'état du transfert.
@MainActor
struct ShareView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var server: ShareServer
    private let title: String

    init(generation: Generation, directory: URL) {
        title = generation.manifest.title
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

            HStack {
                Button("Arrêter") { server.stop() }
                    .disabled(!server.state.isActive)
                Button("Fermer") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 380)
        .task {
            // Un échec est déjà porté par l'état affiché par la feuille.
            _ = try? await server.start()
        }
        .onDisappear {
            server.stop()
        }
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
