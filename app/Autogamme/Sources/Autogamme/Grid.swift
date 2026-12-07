import Foundation

/// Conversion temps -> case de tablature, alignée sur la carte de beats du
/// manifeste (tempo local) ou sur la durée de case moyenne en repli.
enum TabGrid {
    static let cellsPerBeat = 4

    static func cell(for time: Double, beats: [Double]?, cellMs: Double) -> Int? {
        guard time.isFinite else { return nil }
        if let beats, beats.count >= 2 {
            if time <= beats[0] {
                let interval = beats[1] - beats[0]
                guard interval > 0 else { return 0 }
                return Int(((time - beats[0]) / interval * Double(cellsPerBeat)).rounded(.toNearestOrEven))
            }
            var low = 0
            var high = beats.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if beats[mid] <= time { low = mid } else { high = mid - 1 }
            }
            if low >= beats.count - 1 {
                let interval = beats[beats.count - 1] - beats[beats.count - 2]
                guard interval > 0 else { return (beats.count - 1) * cellsPerBeat }
                let position = Double(beats.count - 1) + (time - beats[beats.count - 1]) / interval
                return Int((position * Double(cellsPerBeat)).rounded(.toNearestOrEven))
            }
            let interval = beats[low + 1] - beats[low]
            let fraction = interval > 0 ? (time - beats[low]) / interval : 0
            let position = Double(low) + fraction
            return Int((position * Double(cellsPerBeat)).rounded(.toNearestOrEven))
        }
        let width = max(cellMs, 1)
        return Int((time * 1000 / width).rounded(.toNearestOrEven))
    }
}
