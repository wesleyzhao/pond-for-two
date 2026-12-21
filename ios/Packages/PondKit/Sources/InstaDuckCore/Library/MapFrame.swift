import Foundation
import PondCore

/// The part of the world a map opens on.
public struct MapFrame: Hashable, Sendable {
    public let center: Coordinate
    /// Degrees of latitude and longitude the map should show.
    public let latitudeSpan: Double
    public let longitudeSpan: Double

    public init(center: Coordinate, latitudeSpan: Double, longitudeSpan: Double) {
        self.center = center
        self.latitudeSpan = latitudeSpan
        self.longitudeSpan = longitudeSpan
    }
}

extension MapFrame {
    /// How far apart two places can be, in kilometres, and still be one area: a city, its
    /// suburbs and the day trips around it.
    static let neighbourhood = 150.0
    /// A lone pin still gets a town's worth of map around it.
    static let smallestSpan = 0.2
    static let margin = 1.5

    /// Frames the area with the most photos: the place whose neighbours hold the most photos
    /// together, and those neighbours. That is home for most libraries, even when one city far
    /// away has more photos than any single town around home. Photos from around the world
    /// would otherwise open on a map of the whole planet, which shows nothing; the far pins
    /// are still there to pan to.
    ///
    /// - Parameter places: most photographed first, as `PhotoLibrary.places` lists them.
    public static func opening(on places: [PlaceSummary]) -> MapFrame? {
        let located = places.compactMap { place in
            place.centroid.map { (point: $0, photos: place.photoCount) }
        }
        guard var anchor = located.first?.point else { return nil }
        // Between areas with as many photos, the one around the more photographed place wins.
        var most = 0
        for candidate in located {
            let photos = located.reduce(0) { sum, other in
                candidate.point.distance(to: other.point) <= neighbourhood ? sum + other.photos : sum
            }
            if photos > most {
                most = photos
                anchor = candidate.point
            }
        }
        let near = located.map(\.point).filter { anchor.distance(to: $0) <= neighbourhood }

        // Longitudes are measured from the anchor, so a neighbourhood that straddles the
        // antimeridian is as narrow as it looks on a globe.
        let offsets = near.map { wrapped($0.longitude - anchor.longitude) }
        let latitudes = near.map(\.latitude)
        guard let west = offsets.min(), let east = offsets.max(),
              let south = latitudes.min(), let north = latitudes.max() else { return nil }

        return MapFrame(
            center: Coordinate(
                latitude: (south + north) / 2,
                longitude: wrapped(anchor.longitude + (west + east) / 2)
            ),
            latitudeSpan: min(max((north - south) * margin, smallestSpan), 120),
            longitudeSpan: min(max((east - west) * margin, smallestSpan), 180)
        )
    }

    /// Sorts `points` into piles of pins that would sit on top of each other on a map drawn
    /// at this scale. In the order given, a point starts a pile when it is at least `gap`
    /// screen points from every point that already started one; otherwise it joins the
    /// nearest of those. Drawing only the first of each pile keeps every pin readable, and
    /// the rest appear as the map is zoomed in.
    ///
    /// - Parameters:
    ///   - points: the most important first; the first of a pile is the one to draw.
    ///   - pointsPerDegree: screen points per degree of longitude, with north up.
    ///   - gap: the closest two drawn pins may be, in screen points.
    /// - Returns: indices into `points`, one array per pile, in the order the piles started.
    public static func piles(of points: [Coordinate], pointsPerDegree: Double, gap: Double) -> [[Int]] {
        guard pointsPerDegree > 0, pointsPerDegree.isFinite, gap > 0 else {
            return points.indices.map { [$0] }
        }
        // A map stretches latitude towards the poles; this is how far up one it draws a
        // latitude, in the degrees its longitudes are drawn in.
        func height(_ latitude: Double) -> Double {
            let clamped = min(max(latitude, -85), 85)
            return log(tan(.pi / 4 + clamped * .pi / 360)) * 180 / .pi
        }
        var tops: [(x: Double, y: Double)] = []
        var piles: [[Int]] = []
        for (index, point) in points.enumerated() {
            let x = point.longitude, y = height(point.latitude)
            var nearest: (pile: Int, distance: Double)?
            for (pile, top) in tops.enumerated() {
                let dx = wrapped(x - top.x), dy = y - top.y
                let distance = (dx * dx + dy * dy).squareRoot() * pointsPerDegree
                if distance < gap, distance < nearest?.distance ?? .infinity {
                    nearest = (pile, distance)
                }
            }
            if let nearest {
                piles[nearest.pile].append(index)
            } else {
                tops.append((x, y))
                piles.append([index])
            }
        }
        return piles
    }

    /// A longitude, or a difference of two, brought into -180...180.
    private static func wrapped(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value < -180 { value += 360 }
        return value
    }
}

extension PhotoLibrary {
    /// A handful of a place's photos to show beside its pin, newest first. The newest photos
    /// of a place are often takes of one scene, so one take of each shot is kept and every
    /// day gives a photo before any day gives a second; the newest days come first.
    public func glimpse(ofPlace name: String, limit: Int) -> [Photo] {
        let shots = removingBurstDuplicates(from: photos(inPlace: name))
        guard shots.count > limit else { return shots.reversed() }

        // Oldest first, like the photos in them.
        var days: [[Photo]] = []
        var lastDay: DayStamp?
        for photo in shots {
            let day = localDay(of: photo)
            if day == lastDay {
                days[days.count - 1].append(photo)
            } else {
                days.append([photo])
                lastDay = day
            }
        }

        var quota = [Int](repeating: 0, count: days.count)
        var left = max(limit, 0)
        while left > 0 {
            for day in days.indices.reversed() where left > 0 && quota[day] < days[day].count {
                quota[day] += 1
                left -= 1
            }
        }

        // What a day gives is spread over the day: one photo is its middle, the main event
        // more often than the arrival.
        var picked: [Photo] = []
        for (day, taken) in days.enumerated() {
            for slot in 0..<quota[day] {
                picked.append(taken[(2 * slot + 1) * taken.count / (2 * quota[day])])
            }
        }
        return picked.reversed()
    }
}
