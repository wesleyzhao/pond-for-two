import Foundation

/// The rules that cut a sorted photo stream into moments, bursts and posts.
enum Grouping {
    static let momentGap: TimeInterval = 3 * 3600
    static let momentDistanceKm = 20.0
    static let burstGap: TimeInterval = 8

    /// Index ranges of the moments in `photos`, which must be sorted by `takenAt`.
    static func moments(in photos: [Photo]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        // Distance is measured from the last located photo, so a photo without GPS between two
        // far-apart ones cannot glue them into one moment.
        var lastLocated: Coordinate?
        for index in photos.indices {
            let photo = photos[index]
            if index > start {
                let gap = photo.takenAt.timeIntervalSince(photos[index - 1].takenAt)
                var moved = false
                if let lastLocated, let location = photo.location {
                    moved = lastLocated.distance(to: location) > momentDistanceKm
                }
                if gap > momentGap || moved {
                    ranges.append(start..<index)
                    start = index
                    lastLocated = nil
                }
            }
            lastLocated = photo.location ?? lastLocated
        }
        if start < photos.count { ranges.append(start..<photos.count) }
        return ranges
    }

    /// Index ranges of the bursts in one moment's photos.
    static func bursts(in photos: [Photo]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        for index in photos.indices.dropFirst()
        where photos[index].takenAt.timeIntervalSince(photos[index - 1].takenAt) > burstGap {
            ranges.append(start..<index)
            start = index
        }
        if start < photos.count { ranges.append(start..<photos.count) }
        return ranges
    }

    /// Sizes of the posts a moment is cut into, given the time gaps between its consecutive photos.
    ///
    /// A moment of up to 10 photos stays whole. A larger one becomes `ceil(n / 10)` posts, cut
    /// where the pauses are longest. "Balanced" means no post is under half the average size:
    /// tighter than that and natural pauses lose to arithmetic. Cutting inside a burst is the
    /// last resort; the balance is given up first.
    static func postSizes(gaps: [TimeInterval]) -> [Int] {
        let count = gaps.count + 1
        guard count > Post.maxPhotos else { return [count] }
        let parts = (count + Post.maxPhotos - 1) / Post.maxPhotos
        let balanced = partition(gaps: gaps, parts: parts, sizes: max(1, count / parts / 2)...Post.maxPhotos)
        if balanced.score.burstCuts == 0 { return balanced.sizes }
        let free = partition(gaps: gaps, parts: parts, sizes: 1...Post.maxPhotos)
        return free.score.burstCuts < balanced.score.burstCuts ? free.sizes : balanced.sizes
    }

    private struct CutScore {
        var burstCuts = 0
        var gapTotal: TimeInterval = 0
        var squaredSizes = 0

        func beats(_ other: CutScore) -> Bool {
            if burstCuts != other.burstCuts { return burstCuts < other.burstCuts }
            if gapTotal != other.gapTotal { return gapTotal > other.gapTotal }
            return squaredSizes < other.squaredSizes
        }
    }

    /// Best split of `gaps.count + 1` photos into exactly `parts` runs with sizes in `sizes`.
    /// The caller guarantees one exists (`parts * sizes.lowerBound <= count <= parts * sizes.upperBound`).
    private static func partition(gaps: [TimeInterval], parts: Int, sizes: ClosedRange<Int>) -> (sizes: [Int], score: CutScore) {
        let count = gaps.count + 1
        // Where the first `part` runs can end so that the remaining ones still fit. With
        // ceil(n / 10) runs of at most 10 this window is under ten photos wide; looking only
        // there keeps the pass linear, where trying every end made a 5,000-photo moment
        // cost a hundred megabytes.
        func ends(after part: Int) -> ClosedRange<Int> {
            let remaining = parts - part
            return max(part * sizes.lowerBound, count - remaining * sizes.upperBound)
                ... min(part * sizes.upperBound, count - remaining * sizes.lowerBound)
        }
        // best[p][i - ends(after: p).lowerBound]: the best way to cut the first i photos into p
        // runs, and the size of the last run.
        var best: [[(score: CutScore, last: Int)?]] = [[(CutScore(), 0)]]
        for part in 1...parts {
            let window = ends(after: part), previous = ends(after: part - 1)
            var row = [(score: CutScore, last: Int)?](repeating: nil, count: window.count)
            for end in window {
                for size in sizes where previous.contains(end - size) {
                    guard var score = best[part - 1][end - size - previous.lowerBound]?.score else { continue }
                    score.squaredSizes += size * size
                    if end < count {
                        score.gapTotal += gaps[end - 1]
                        if gaps[end - 1] <= burstGap { score.burstCuts += 1 }
                    }
                    if row[end - window.lowerBound].map({ score.beats($0.score) }) ?? true {
                        row[end - window.lowerBound] = (score, size)
                    }
                }
            }
            best.append(row)
        }
        var result: [Int] = []
        var end = count
        for part in stride(from: parts, to: 0, by: -1) {
            let size = best[part][end - ends(after: part).lowerBound]!.last
            result.append(size)
            end -= size
        }
        return (result.reversed(), best[parts][0]!.score)
    }
}

extension Photo {
    /// Where the photo was taken, when the manifest gives a position that exists. The manifest
    /// is decoded as the server sent it, and a latitude of 1e300 is valid JSON: it must cost
    /// one photo its location, not the app its launch.
    var location: Coordinate? {
        guard let coordinate, abs(coordinate.latitude) <= 90, abs(coordinate.longitude) <= 180 else { return nil }
        return coordinate
    }
}

extension Collection where Element == Coordinate {
    /// Mean position, or nil when empty. Longitudes are unwrapped around the first element so a
    /// cluster straddling the antimeridian does not average out to the far side of the planet.
    var centroid: Coordinate? {
        guard let first else { return nil }
        var latitude = 0.0, offset = 0.0
        for coordinate in self {
            latitude += coordinate.latitude
            offset += Self.wrap(coordinate.longitude - first.longitude)
        }
        let n = Double(count)
        return Coordinate(latitude: latitude / n, longitude: Self.wrap(first.longitude + offset / n))
    }

    private static func wrap(_ longitude: Double) -> Double {
        longitude > 180 ? longitude - 360 : longitude < -180 ? longitude + 360 : longitude
    }
}

extension Sequence where Element: Hashable {
    /// The most frequent element; ties go to the one seen first, so the answer is deterministic.
    var mostCommon: Element? {
        var counts: [Element: (count: Int, order: Int)] = [:]
        for (order, element) in enumerated() {
            counts[element, default: (0, order)].count += 1
        }
        return counts.max { ($0.value.count, -$0.value.order) < ($1.value.count, -$1.value.order) }?.key
    }
}
