import Foundation
import PondCore

/// Turns the library into the rows the feed shows. A pure function: the same library, mode and
/// context always give the same feed, so it never reshuffles under the reader's thumb.
public enum FeedEngine {
    public static func feed(library: PhotoLibrary, mode: FeedMode, context: FeedContext) -> [FeedEntry] {
        switch mode {
        case .latest: return library.timeline.reversed().map(FeedEntry.post)
        case .oldest: return library.timeline.map(FeedEntry.post)
        case .forYou: return ForYou(library: library, context: context).entries()
        }
    }

    /// This many photos arriving at once is an import, not news.
    static let bulkImportSize = 60
}

/// One build of the For You feed, seeded by (viewer's local date, part of day, refresh count).
private struct ForYou {
    static let newLimit = 5
    static let onThisDayLimit = 3
    static let thisWeekLimit = 2
    static let thisWeekRadius = 3
    static let mixSize = 12
    static let heroShare = 0.25
    static let collectionLimit = 2
    static let collectionPhotos = 8
    static let collectionMinPhotos = 12
    static let collectionMinDays = 3
    static let day: TimeInterval = 86400

    let library: PhotoLibrary
    let context: FeedContext
    let clock: ViewerClock
    /// Where each timeline post lands in today's weighted shuffle (higher is earlier), parallel
    /// to `library.timeline`. Every section takes its posts in this order.
    let priority: [Double]

    init(library: PhotoLibrary, context: FeedContext) {
        let clock = ViewerClock(now: context.now, timeZone: context.timeZone)
        self.library = library
        self.context = context
        self.clock = clock
        self.priority = library.timeline.map { post in
            let weight = ForYou.weight(of: post, takenOn: library.localDay(of: post.photos[0]), today: clock.today, context: context)
            // The same key as `weightedSample` (Efraimidis-Spirakis), but from a draw that belongs
            // to the post rather than to its position in a candidate list: when a post arrives or
            // gets liked, it moves and every other post keeps its place.
            var rng = SeededRandom(clock.today, clock.part.rawValue, context.refreshCount, post.id)
            return log(max(rng.unit(), 1e-12)) / weight
        }
    }

    func entries() -> [FeedEntry] {
        let timeline = library.timeline
        guard !timeline.isEmpty else { return [] }
        // Timeline indices already placed; a timeline post appears once per feed.
        var shown = Set<Int>()
        var top: [Post] = []

        for index in newPosts() {
            top.append(labelled(timeline[index], .new))
            shown.insert(index)
        }
        for memory in memories(excluding: shown) {
            top.append(labelled(timeline[memory.index], memory.reason))
            shown.insert(memory.index)
        }
        top += dailyMix(shown: &shown, usedPhotos: Set(top.flatMap(\.photos).map(\.key)))

        let rest = shuffled(timeline.indices.filter { !shown.contains($0) }).map { timeline[$0] }
        return top.map(FeedEntry.post) + [.caughtUp] + spread(rest).map(FeedEntry.post)
    }

    // MARK: Sections

    /// Timeline posts holding photos added since the last visit, newest first.
    private func newPosts() -> [Int] {
        guard let lastVisit = context.lastVisit else { return [] }
        let added = library.photos.filter { $0.addedAt > lastVisit }
        guard added.count < FeedEngine.bulkImportSize else { return [] }
        let posts = Set(added.compactMap { library.timelineIndex(containing: $0.key) })
        return Array(posts.sorted(by: >).prefix(ForYou.newLimit))
    }

    /// Posts from this calendar day in earlier years, or failing that from the days around it.
    private func memories(excluding shown: Set<Int>) -> [(index: Int, reason: Post.Reason)] {
        var exact: [(index: Int, reason: Post.Reason)] = []
        var near: [(index: Int, reason: Post.Reason)] = []
        for (index, post) in library.timeline.enumerated() where !shown.contains(index) {
            let memory = library.localDay(of: post.photos[0]).anniversary(seenOn: clock.today)
            // Last week is within three days of today's date too, but it is not a memory.
            guard memory.yearsAgo >= 1 else { continue }
            switch memory.daysOff {
            case 0: exact.append((index, .onThisDay(yearsAgo: memory.yearsAgo)))
            case 1...ForYou.thisWeekRadius: near.append((index, .thisWeek(yearsAgo: memory.yearsAgo)))
            default: break
            }
        }
        let (pool, limit) = exact.isEmpty ? (near, ForYou.thisWeekLimit) : (exact, ForYou.onThisDayLimit)
        let chosen = Set(shuffled(pool.map(\.index)).prefix(limit))
        return pool.filter { chosen.contains($0.index) }.reversed()
    }

    /// About a dozen posts sampled by weight: mostly whole timeline posts, some cut down to one
    /// hero photo, and up to two place collections.
    private func dailyMix(shown: inout Set<Int>, usedPhotos: Set<PhotoKey>) -> [Post] {
        let timeline = library.timeline
        var rng = SeededRandom(clock.today, clock.part.rawValue, context.refreshCount, "mix")
        var usedPhotos = usedPhotos
        var picks: [(post: Post, timelineIndex: Int?)] = []
        let sampled = shuffled(timeline.indices.filter { !shown.contains($0) }).prefix(ForYou.mixSize)
        // A fixed share rather than a coin flip per post, so no feed ends up mostly single photos.
        let carousels = sampled.filter { timeline[$0].photos.count > 1 }
        let heroes = Set(carousels.weightedSample(
            Int((Double(carousels.count) * ForYou.heroShare).rounded()), using: &rng, weight: { _ in 1 }
        ))
        for index in sampled {
            let post = timeline[index]
            if heroes.contains(index) {
                // The rest of the moment is not lost: its timeline post still shows below the divider.
                let hero = favourite(among: post.photos, using: &rng)
                picks.append((Post(kind: .single, photos: [hero], place: library.place(for: hero)), nil))
                usedPhotos.insert(hero.key)
            } else {
                picks.append((post, index))
                usedPhotos.formUnion(post.photos.map(\.key))
            }
        }
        let collections = self.collections(avoiding: usedPhotos, using: &rng)
        var mix: [Post] = []
        for pick in picks.prefix(ForYou.mixSize - collections.count) {
            mix.append(pick.post)
            if let index = pick.timelineIndex { shown.insert(index) }
        }
        for collection in collections {
            mix.insert(collection, at: Int(rng.unit() * Double(mix.count + 1)))
        }
        return spread(mix)
    }

    /// One photo per day from a place the couple keeps coming back to.
    private func collections(avoiding usedPhotos: Set<PhotoKey>, using rng: inout SeededRandom) -> [Post] {
        var usedPhotos = usedPhotos
        var collections: [Post] = []
        let regulars = library.places.filter {
            $0.photoCount >= ForYou.collectionMinPhotos && $0.dayCount >= ForYou.collectionMinDays
        }
        for place in regulars.weightedSample(regulars.count, using: &rng, weight: { _ in 1 }) {
            if collections.count == ForYou.collectionLimit { break }
            let free = library.removingBurstDuplicates(from: library.photos(inPlace: place.name))
                .filter { !usedPhotos.contains($0.key) }
            let byDay = Dictionary(grouping: free) { library.localDay(of: $0) }
            guard byDay.count >= ForYou.collectionMinDays else { continue }
            // Sorted before sampling: dictionary order differs between launches.
            let days = byDay.keys.sorted()
                .weightedSample(ForYou.collectionPhotos, using: &rng, weight: { _ in 1 })
                .sorted()
            let photos = days.map { favourite(among: byDay[$0]!, using: &rng) }
            usedPhotos.formUnion(photos.map(\.key))
            collections.append(Post(kind: .collection, photos: photos, place: place.name))
        }
        return collections
    }

    // MARK: Ranking

    private static func weight(of post: Post, takenOn day: DayStamp, today: DayStamp, context: FeedContext) -> Double {
        var weight = 1.0
        // "This time of year, a year or more ago": the same month or a neighbouring one. Counting
        // whole months rather than comparing year numbers keeps last December from reading as
        // nostalgia in January.
        let monthsAgo = (today.year - day.year) * 12 + today.month - day.month
        if monthsAgo >= 11, [0, 1, 11].contains(monthsAgo % 12) { weight *= 1.6 }

        let age = context.now.timeIntervalSince(post.date)
        if age <= 30 * ForYou.day { weight *= 1.5 } else if age <= 90 * ForYou.day { weight *= 1.2 }

        if post.photos.count > 1 { weight *= 1.15 }
        if post.photos.contains(where: { context.likedKeys.contains($0.key) }) { weight *= 1.3 }

        if let lastSeen = context.impressions[post.id]?.lastSeen {
            switch context.now.timeIntervalSince(lastSeen) {
            case ...ForYou.day: weight *= 0.15
            case ...(3 * ForYou.day): weight *= 0.4
            case ...(7 * ForYou.day): weight *= 0.7
            default: break
            }
        } else {
            weight *= 1.25
        }
        return weight
    }

    /// Greedy re-rank: each slot takes the earliest remaining post that shares neither a place nor
    /// a local day with the post before it, or simply the earliest when every remaining one does.
    private func spread(_ posts: [Post]) -> [Post] {
        // A collection spans days, so it clashes with nothing on that count.
        let days = posts.map { $0.kind == .collection ? nil : library.localDay(of: $0.photos[0]) }
        var remaining = Array(posts.indices)
        var order: [Int] = []
        order.reserveCapacity(posts.count)
        while !remaining.isEmpty {
            let position = remaining.firstIndex { candidate in
                guard let previous = order.last else { return true }
                let samePlace = posts[candidate].place != nil && posts[candidate].place == posts[previous].place
                let sameDay = days[candidate] != nil && days[candidate] == days[previous]
                return !samePlace && !sameDay
            }
            order.append(remaining.remove(at: position ?? 0))
        }
        return order.map { posts[$0] }
    }

    /// A liked photo when there is one, otherwise any.
    private func favourite(among photos: [Photo], using rng: inout SeededRandom) -> Photo {
        let liked = photos.filter { context.likedKeys.contains($0.key) }
        let pool = liked.isEmpty ? photos : liked
        return pool[min(pool.count - 1, Int(rng.unit() * Double(pool.count)))]
    }

    private func labelled(_ post: Post, _ reason: Post.Reason) -> Post {
        var post = post
        post.reason = reason
        return post
    }

    /// Timeline indices in today's weighted shuffle.
    private func shuffled(_ indices: [Int]) -> [Int] {
        indices.sorted { priority[$0] > priority[$1] }
    }
}
