import Foundation

struct Settings: Codable {
    var enginePath: String
    var defaultTuningId: String
}

struct Chapter: Identifiable, Codable, Hashable {
    var index: Int
    var title: String
    var start: Double
    var end: Double
    var thumbnail: String?

    var id: Int { index }

    var duration: Double { max(0, end - start) }

    var durationLabel: String {
        let total = Int(duration)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct GenerationProgress: Equatable {
    var done: Int
    var total: Int
}
