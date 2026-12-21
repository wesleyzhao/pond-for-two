import Foundation
import PondCore

/// Finds where the couple lives and which stretches of the library were spent away from there.
enum TripDetector {
    static let homeRadiusKm = 60.0
    static let awayDistanceKm = 80.0
    static let legDistanceKm = 1000.0
    static let maxGap: TimeInterval = 3 * 86400
    static let minDays = 2
    static let minPhotos = 8

    /// Home is the centre of the 60 km cluster photographed on the most distinct days.
    /// `days[i]` holds the local days of `moments[i]`.
    static func home(of moments: [Moment], days: [Set<DayStamp>]) -> Coordinate? {
        // Moments are pooled into ~11 km cells first; comparing every moment with every other
        // would cost a million distance computations on a library that mostly sits at home.
        struct Cell {
            var coordinates: [Coordinate] = []
            var days = Set<DayStamp>()
        }
        var cells: [[Int]: Cell] = [:]
        for (moment, days) in zip(moments, days) {
            guard let centroid = moment.centroid else { continue }
            let key = [Int((centroid.latitude * 10).rounded(.down)), Int((centroid.longitude * 10).rounded(.down))]
            cells[key, default: Cell()].coordinates.append(centroid)
            cells[key, default: Cell()].days.formUnion(days)
        }
        // Sorted so ties resolve the same way on every launch (dictionary order is random), and
        // by latitude row first so that a cluster is a short stretch of this array.
        let pooled = cells.sorted { $0.key.lexicographicallyPrecedes($1.key) }
        // The search below walks plain numbers; dragging each cell's arrays through it is what
        // costs the time.
        let spots = pooled.enumerated().compactMap { index, entry in
            entry.value.coordinates.centroid.map { (index: index, row: entry.key[0], column: entry.key[1], centre: $0) }
        }
        // Only cells a few rows and columns away can be within the radius. Measuring every cell
        // against every other instead takes over a second once a few thousand moments are all
        // in different towns.
        let rows = Int(homeRadiusKm / 11.1) + 1
        var best: (dayCount: Int, members: [Coordinate])?
        var first = 0
        for candidate in spots {
            while spots[first].row < candidate.row - rows { first += 1 }
            let columns = columnReach(row: candidate.row, rows: rows)
            let cluster = spots[first...].prefix { $0.row <= candidate.row + rows }.filter { other in
                let apart = abs(other.column - candidate.column)
                // Columns wrap around at the antimeridian, 3,600 tenths of a degree later.
                return min(apart, 3600 - apart) <= columns && other.centre.distance(to: candidate.centre) <= homeRadiusKm
            }
            let dayCount = cluster.reduce(into: Set<DayStamp>()) { $0.formUnion(pooled[$1.index].value.days) }.count
            if dayCount > (best?.dayCount ?? 0) {
                best = (dayCount, cluster.flatMap { pooled[$0.index].value.coordinates })
            }
        }
        return best?.members.centroid
    }

    /// How many columns of cells (tenths of a degree of longitude) the home radius can span for
    /// cells within `rows` rows of `row`. Meridians close in towards the poles, so it grows with
    /// latitude; at the pole itself every column is near.
    private static func columnReach(row: Int, rows: Int) -> Int {
        let furthestLatitude = Double(abs(row) + rows + 1) / 10 * .pi / 180
        // From the haversine formula: sin(Δlongitude / 2) <= sin(distance / 2R) / cos(latitude).
        let earthRadiusKm = 6371.0
        let halfSine = sin(homeRadiusKm / 2 / earthRadiusKm) / cos(furthestLatitude)
        guard furthestLatitude < .pi / 2, halfSine < 1 else { return .max }
        return Int(2 * asin(halfSine) * 180 / .pi * 10) + 1
    }

    /// Runs of moments spent away from `home`, as ranges of moment indices. A run ends when the
    /// couple is back home, when nothing was photographed for three days, or when they jump over
    /// 1,000 km: Lisbon, then São Paulo, then Seoul on one journey are three trips, not one.
    ///
    /// Moments without a location ride along when they sit between two away moments; they never
    /// start or end a run because nothing says where they were taken.
    static func runs(of moments: [Moment], home: Coordinate) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var current: Range<Int>?
        for (index, moment) in moments.enumerated() {
            guard let centroid = moment.centroid else { continue }
            let away = centroid.distance(to: home) > awayDistanceKm
            if away, let open = current {
                let previous = moments[open.upperBound - 1]
                let sameLeg = previous.centroid.map { $0.distance(to: centroid) <= legDistanceKm } ?? true
                if sameLeg, moment.start.timeIntervalSince(previous.end) <= maxGap {
                    current = open.lowerBound..<(index + 1)
                    continue
                }
            }
            if let open = current { runs.append(open) }
            current = away ? index..<(index + 1) : nil
        }
        if let open = current { runs.append(open) }
        return runs
    }

    /// Names a trip from the place names of its photos (one entry per photo that has a place).
    ///
    /// Mostly one city gives "Lisbon"; several in one country or state give "Portugal" or
    /// "Texas"; a trip without a dominant region is named after its most photographed stop.
    /// A stray layover must not rename the trip, so "dominant" is three quarters of the photos, not all.
    static func name(places: [String], start: DayStamp) -> String {
        guard let mostCommon = places.mostCommon else { return start.monthTitle }
        let byRegion = Dictionary(grouping: places, by: region)
        let dominant = byRegion.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!
        guard dominant.value.count * 4 >= places.count * 3 else { return mostCommon.placeCity }
        // A place without a comma is a bare region ("Texas"), not a city.
        let cities = dominant.value.filter { $0.contains(",") }.map(\.placeCity)
        let onlyCity = Set(cities).count == 1 && cities.count * 2 >= dominant.value.count
        return onlyCity ? cities[0] : dominant.key
    }

    /// "Portugal" for "Lisbon, Portugal", "Texas" for "Austin, TX".
    static func region(of place: String) -> String {
        let last = place.split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? place
        return usStates[last] ?? last
    }

    // Google abbreviates US states after a city ("Austin, TX") but spells them out when the
    // state is all it knows ("Texas"). Both must count as one region, and "TX" is no trip title.
    private static let usStates: [String: String] = [
        "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California",
        "CO": "Colorado", "CT": "Connecticut", "DE": "Delaware", "DC": "Washington, D.C.", "FL": "Florida",
        "GA": "Georgia", "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois", "IN": "Indiana",
        "IA": "Iowa", "KS": "Kansas", "KY": "Kentucky", "LA": "Louisiana", "ME": "Maine",
        "MD": "Maryland", "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota", "MS": "Mississippi",
        "MO": "Missouri", "MT": "Montana", "NE": "Nebraska", "NV": "Nevada", "NH": "New Hampshire",
        "NJ": "New Jersey", "NM": "New Mexico", "NY": "New York", "NC": "North Carolina", "ND": "North Dakota",
        "OH": "Ohio", "OK": "Oklahoma", "OR": "Oregon", "PA": "Pennsylvania", "RI": "Rhode Island",
        "SC": "South Carolina", "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas", "UT": "Utah",
        "VT": "Vermont", "VA": "Virginia", "WA": "Washington", "WV": "West Virginia", "WI": "Wisconsin",
        "WY": "Wyoming",
    ]
}
