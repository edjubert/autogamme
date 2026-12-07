import Foundation

enum ScoreFolder {
    static func slug(_ title: String) -> String {
        let folded = title
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
        var slug = ""
        var lastWasDash = false
        for character in folded {
            if character.isASCII, character.isLetter || character.isNumber {
                slug.append(character)
                lastWasDash = false
            } else if !lastWasDash, !slug.isEmpty {
                slug.append("-")
                lastWasDash = true
            }
            if slug.count >= 40 { break }
        }
        while slug.hasSuffix("-") {
            slug.removeLast()
        }
        return slug.isEmpty ? "morceau" : slug
    }

    static func reserve(in root: URL, title: String, date: Date = Date()) -> URL {
        let slug = slug(title)
        let stamp = Self.stampFormatter.string(from: date)
        var candidate = root.appendingPathComponent("\(slug)-\(stamp)", isDirectory: true)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(slug)-\(stamp)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
