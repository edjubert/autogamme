import SwiftUI
import UniformTypeIdentifiers

/// Écran 2 : réception d'un morceau depuis l'app macOS, par QR code, par
/// adresse locale ou par archive `.autosheet`.
struct ImportView: View {
    @EnvironmentObject private var imports: ImportService
    @EnvironmentObject private var bundleImports: BundleImportService
    @EnvironmentObject private var guitarPro: GuitarProOpener

    @State private var serverURL = ""
    @State private var token = ""
    @State private var isScanning = false
    @State private var isPickingFile = false
    @State private var isPickingGuitarPro = false
    @State private var fieldError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        isPickingFile = true
                    } label: {
                        Label("Importer une archive .autosheet", systemImage: "doc.zipper")
                    }
                    .accessibilityIdentifier("pickFile")
                } header: {
                    Text("Archive")
                } footer: {
                    Text("Archive reçue par AirDrop ou déposée dans Fichiers. Le fichier s'ouvre aussi directement depuis Fichiers ou Mail.")
                }

                Section {
                    Button {
                        isPickingGuitarPro = true
                    } label: {
                        Label("Ouvrir un fichier Guitar Pro…", systemImage: "guitars")
                    }
                    .accessibilityIdentifier("pickGuitarPro")
                } header: {
                    Text("Guitar Pro")
                } footer: {
                    Text("GP3, GP4, GP5, GPX ou GP7, affiché en lecture seule avec portées et tablature. Ces fichiers ouvrent aussi l'app depuis Fichiers, Mail ou AirDrop.")
                }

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
                    bundleStatus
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
            .fileImporter(
                isPresented: $isPickingFile,
                allowedContentTypes: [ScoreBundleArchive.contentType, .zip],
                allowsMultipleSelection: false
            ) { result in
                handlePickedFile(result)
            }
        }
        // Deux `fileImporter` sur la même vue se marcheraient dessus : celui des
        // partitions est posé sur la navigation, celui des archives à l'intérieur.
        .fileImporter(
            isPresented: $isPickingGuitarPro,
            allowedContentTypes: GuitarProFormat.importables,
            allowsMultipleSelection: false
        ) { result in
            guitarPro.pick(result)
        }
    }

    private func handlePickedFile(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            fieldError = nil
            bundleImports.begin(url)
        case .failure(let error):
            fieldError = error.localizedDescription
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

    @ViewBuilder
    private var bundleStatus: some View {
        switch bundleImports.phase {
        case .idle:
            EmptyView()
        case .importing(let name):
            VStack(alignment: .leading, spacing: 6) {
                Text("Import de « \(name) »…")
                ProgressView()
            }
        case .finished(let title):
            Label("« \(title) » importé depuis l'archive", systemImage: "checkmark.circle")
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
