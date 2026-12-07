import SwiftUI

/// Écran 2 : réception d'un morceau depuis l'app macOS.
struct ImportView: View {
    @EnvironmentObject private var imports: ImportService

    @State private var serverURL = ""
    @State private var token = ""
    @State private var isScanning = false
    @State private var fieldError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("QR code") {
                    Button {
                        isScanning = true
                    } label: {
                        Label("Scanner un QR", systemImage: "qrcode.viewfinder")
                    }
                }

                Section {
                    TextField("http://192.168.1.20:8000", text: $serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("serverURL")
                    TextField("Jeton (UUID)", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("token")
                    Button("Télécharger") {
                        start()
                    }
                    .disabled(imports.isRunning)
                    .accessibilityIdentifier("download")
                    if let fieldError {
                        Text(fieldError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Adresse manuelle")
                } footer: {
                    Text("Utile dans le simulateur : adresse du serveur macOS et jeton du QR code, ou le payload complet autosheet://import?base=…&token=…")
                }

                Section("État") {
                    status
                    if imports.isRunning {
                        Button("Annuler", role: .destructive) {
                            imports.cancel()
                        }
                    }
                }
            }
            .navigationTitle("Importer")
            .fullScreenCover(isPresented: $isScanning) {
                scannerSheet
            }
        }
    }

    private var scannerSheet: some View {
        NavigationStack {
            QRScannerView { code in
                isScanning = false
                fieldError = nil
                if let request = ImportRequest(payload: code) {
                    imports.begin(request)
                } else {
                    fieldError = "QR code non reconnu : payload autosheet://import attendu."
                }
            }
            .ignoresSafeArea()
            .navigationTitle("Scanner un QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Fermer") {
                    isScanning = false
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch imports.phase {
        case .idle:
            Text("En attente d'un transfert.")
                .foregroundStyle(.secondary)
        case .downloading(let message, let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                ProgressView(value: min(max(progress, 0), 1))
            }
        case .finished(let title):
            Label("« \(title) » importé", systemImage: "checkmark.circle")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func start() {
        guard let request = ImportRequest(serverURL: serverURL, token: token) else {
            fieldError = "Adresse ou jeton invalide. Le jeton doit être un UUID."
            return
        }
        fieldError = nil
        imports.begin(request)
    }
}
