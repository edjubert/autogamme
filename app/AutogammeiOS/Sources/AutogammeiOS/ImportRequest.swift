import Foundation

/// Adresse du serveur de transfert lancé par l'app macOS et jeton associé.
///
/// Payload du QR code, aussi accepté comme lien profond :
/// `autogamme://import?base=http://<ip>:<port>&token=<uuid>`
/// L'ancien schéma `autosheet://` reste accepté pour les QR codes déjà affichés.
struct ImportRequest: Equatable {
    static let scheme = "autogamme"
    static let legacyScheme = "autosheet"
    static let tokenHeader = "X-Autogamme-Token"

    let baseURL: URL
    let token: String

    init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    /// Payload complet (`autogamme://import?...`).
    init?(payload: String) {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              [Self.scheme, Self.legacyScheme].contains(url.scheme?.lowercased() ?? "") else {
            return nil
        }
        self.init(url: url)
    }

    /// Lien profond reçu par l'app.
    init?(url: URL) {
        guard [Self.scheme, Self.legacyScheme].contains(url.scheme?.lowercased() ?? ""),
              url.host?.lowercased() == "import",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let base = components.queryItems?.first(where: { $0.name == "base" })?.value,
              let token = components.queryItems?.first(where: { $0.name == "token" })?.value,
              let baseURL = Self.normalizedBase(base),
              let token = Self.normalizedToken(token) else {
            return nil
        }
        self.init(baseURL: baseURL, token: token)
    }

    /// Saisie manuelle : adresse du serveur et jeton dans deux champs, ou le
    /// payload complet collé dans le champ d'adresse.
    init?(serverURL: String, token: String) {
        if let request = ImportRequest(payload: serverURL) {
            self = request
            return
        }
        guard let baseURL = Self.normalizedBase(serverURL),
              let token = Self.normalizedToken(token) else {
            return nil
        }
        self.init(baseURL: baseURL, token: token)
    }

    /// `http://192.168.1.20:8123` : schéma http ou https, hôte présent, pas
    /// d'identifiants embarqués, ni requête ni fragment. Une adresse saisie
    /// sans schéma (`192.168.1.20:8123`) est lue en http.
    static func normalizedBase(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "http://" + trimmed
        }
        guard var components = URLComponents(string: trimmed) else { return nil }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else {
            return nil
        }
        components.scheme = scheme
        components.query = nil
        components.fragment = nil
        return components.url
    }

    static func normalizedToken(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: trimmed) != nil else { return nil }
        return trimmed
    }
}
