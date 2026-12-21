import XCTest
@testable import InstaDuckCore
import PondCore

final class DemoTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    /// 2026-12-19 10:30 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_676_200)

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        Photo.utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func library() -> [Photo] {
        DemoContent.manifest(now: now, timeZone: utc).photos
    }

    // MARK: Library

    func testManifestIsAPureFunctionOfNowAndTimeZone() {
        XCTAssertEqual(DemoContent.manifest(now: now, timeZone: utc), DemoContent.manifest(now: now, timeZone: utc))
        XCTAssertNotEqual(
            DemoContent.manifest(now: now, timeZone: utc).photos.map(\.takenAt),
            DemoContent.manifest(now: now.addingTimeInterval(86_400), timeZone: utc).photos.map(\.takenAt),
            "the library moves with the calendar so it always has recent and on-this-day photos"
        )
    }

    func testLibraryIsAboutNinetyUniquePhotosSortedByTime() {
        let manifest = DemoContent.manifest(now: now, timeZone: utc)
        let photos = manifest.photos
        XCTAssertTrue((85...95).contains(photos.count), "\(photos.count) photos")
        XCTAssertEqual(Set(photos.map(\.key)).count, photos.count)
        XCTAssertEqual(Set(photos.map(\.baseURL)).count, photos.count)
        XCTAssertEqual(photos.map(\.takenAt), photos.map(\.takenAt).sorted())
        XCTAssertEqual(manifest.albums.map(\.count), [photos.count])
        XCTAssertEqual(manifest.version, "demo-20261219")
    }

    func testEightPlacesOnThreeContinentsAndSomePhotosWithoutLocation() {
        let photos = library()
        let places = Set(photos.compactMap(\.place))
        XCTAssertEqual(places.count, 8)
        let continents = Set(photos.compactMap(\.coordinate).map { coordinate -> String in
            switch coordinate.longitude {
            case ..<(-30): return "North America"
            case ..<60: return "Europe"
            default: return "Asia"
            }
        })
        XCTAssertEqual(continents, ["North America", "Europe", "Asia"])

        let unlocated = photos.filter { $0.coordinate == nil }
        XCTAssertGreaterThanOrEqual(unlocated.count, 5)
        XCTAssertTrue(unlocated.allSatisfy { $0.place == nil })
        XCTAssertTrue(photos.filter { $0.coordinate != nil }.allSatisfy { $0.place != nil })
    }

    func testSixDayTripOnConsecutiveDays() {
        let days = Set(library().filter { $0.place?.hasSuffix("Japan") == true }.map(\.localDay)).sorted()
        XCTAssertEqual(days.count, 6)
        let first = date(days[0].year, days[0].month, days[0].day)
        let expected = (0..<6).map { offset -> DayStamp in
            let c = Photo.utcCalendar.dateComponents([.year, .month, .day], from: first.addingTimeInterval(86_400 * Double(offset)))
            return DayStamp(year: c.year!, month: c.month!, day: c.day!)
        }
        XCTAssertEqual(days, expected)
    }

    func testBurstsAndMomentsLongerThanOnePost() {
        let photos = library()
        let gaps = zip(photos, photos.dropFirst()).map { $1.takenAt.timeIntervalSince($0.takenAt) }
        XCTAssertGreaterThanOrEqual(gaps.filter { $0 <= 3 }.count, 6, "bursts are photos seconds apart")

        // Moments as the feed defines them: split on a gap over 3 hours or a move over 20 km.
        var moments: [[Photo]] = []
        for photo in photos {
            if let last = moments.last?.last, photo.takenAt.timeIntervalSince(last.takenAt) <= 3 * 3600,
               last.coordinate.flatMap({ a in photo.coordinate.map { a.distance(to: $0) } }) ?? 0 <= 20 {
                moments[moments.count - 1].append(photo)
            } else {
                moments.append([photo])
            }
        }
        XCTAssertGreaterThanOrEqual(moments.filter { $0.count > 10 }.count, 2)
        XCTAssertTrue(moments.contains { $0.count == 1 })
        XCTAssertGreaterThanOrEqual(moments.count, 20)
    }

    func testMixedOrientationsAndSomeLivePhotos() {
        let photos = library()
        XCTAssertTrue(photos.contains { $0.height > $0.width })
        XCTAssertTrue(photos.contains { $0.width > $0.height })
        XCTAssertTrue(photos.contains { $0.width == $0.height })
        XCTAssertTrue(photos.contains { $0.liveDurationMs != nil })
        XCTAssertTrue(photos.contains { $0.liveDurationMs == nil })
    }

    func testPhotoURLsFollowTheDemoSchemeAndWorkWithImageURL() throws {
        for photo in library() {
            let components = try XCTUnwrap(URLComponents(string: photo.baseURL), photo.baseURL)
            XCTAssertEqual(components.scheme, "demo")
            XCTAssertEqual(components.host, "photo")
            XCTAssertNotNil(Int(components.path.dropFirst()), photo.baseURL)
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(Set(query.keys), ["hue", "label"])
            XCTAssertTrue((0..<360).contains(try XCTUnwrap(Int(query["hue"] ?? ""))), photo.baseURL)
            XCTAssertEqual(query["label"], photo.place ?? "At home")
            XCTAssertFalse(photo.baseURL.contains(" ") || photo.baseURL.contains(","), "the label is percent-encoded")

            let rendition = try XCTUnwrap(ImageURL.url(for: photo, .fit(width: 300)))
            XCTAssertTrue(rendition.absoluteString.hasSuffix("fit=360"))
        }
    }

    func testHasOnThisDayPhotosAndNothingFromTheFutureWhereverTheDeviceIs() {
        let moments: [(now: Date, zone: TimeZone, today: DayStamp)] = [
            (now, utc, DayStamp(year: 2026, month: 12, day: 19)),
            // Just after midnight far east of UTC: the device's date is already the 20th.
            (date(2026, 12, 19, hour: 10).addingTimeInterval(1800), TimeZone(secondsFromGMT: 14 * 3600)!, DayStamp(year: 2026, month: 12, day: 20)),
            // Late evening far west of UTC: the device's date is still the 18th.
            (date(2026, 12, 19, hour: 7), TimeZone(secondsFromGMT: -8 * 3600)!, DayStamp(year: 2026, month: 12, day: 18)),
            (date(2027, 1, 1, hour: 0), utc, DayStamp(year: 2027, month: 1, day: 1)),
            (date(2028, 2, 29), utc, DayStamp(year: 2028, month: 2, day: 29)),
        ]
        for (now, zone, today) in moments {
            let photos = DemoContent.manifest(now: now, timeZone: zone).photos
            for yearsAgo in [1, 2] {
                let matches = photos.filter { $0.localDay.year == today.year - yearsAgo && $0.localDay.dayOfYear == today.dayOfYear }
                XCTAssertGreaterThanOrEqual(matches.count, 3, "\(today) minus \(yearsAgo) years")
            }
            XCTAssertTrue(photos.allSatisfy { $0.takenAt < now && $0.addedAt <= now }, "\(today) in \(zone)")
            XCTAssertTrue(photos.contains { now.timeIntervalSince($0.takenAt) < 4 * 86_400 }, "something recent for \(today)")
        }
    }

    func testSpaceHasTheTwoDemoMembersWithAvatarsFromTheLibrary() {
        let keys = Set(library().map(\.key))
        let space = DemoContent.space(now: now)
        XCTAssertEqual(space.members.map(\.id), [DemoContent.me, DemoContent.partner])
        XCTAssertEqual(space.others(than: DemoContent.me).map(\.id), [DemoContent.partner])
        XCTAssertEqual(space.id, DemoContent.session.invite.spaceID)
        XCTAssertEqual(DemoContent.session.me, DemoContent.me)
        let avatars = [space.avatarKey] + space.members.map(\.avatarKey)
        XCTAssertTrue(avatars.allSatisfy { $0.map(keys.contains) == true })
        XCTAssertEqual(space.anniversary, DayStamp(year: 2022, month: 3, day: 9))
    }

    // MARK: In-memory backend

    func testEveryScreenHasContentBeforeTheMemberDoesAnything() async throws {
        let api: any APIClient = DemoAPIClient(now: now, timeZone: utc)
        let photos = library()
        var state = SocialState(me: DemoContent.me)
        state.apply(try await api.social(since: 0), .full)

        let keys = photos.map(\.key)
        XCTAssertTrue(state.likers(of: keys).contains(DemoContent.partner))
        XCTAssertTrue(state.isLiked(keys))
        XCTAssertFalse(state.savedPhotos.isEmpty)
        XCTAssertGreaterThanOrEqual(state.commentCount(for: keys), 10)
        XCTAssertNotNil(state.caption(for: keys))
        XCTAssertTrue(state.comments(for: keys).contains { !state.commentLikers(of: $0.id).isEmpty })
        XCTAssertTrue(state.comments(for: keys).allSatisfy { comment in
            photos.contains { $0.key == comment.photo && $0.takenAt < comment.createdAt } && comment.createdAt < now
        }, "comments come after their photo and before now")

        let activity = state.activity()
        XCTAssertGreaterThanOrEqual(activity.count, 30)
        XCTAssertTrue(activity.contains { $0.kind == .like })
        XCTAssertTrue(activity.contains { if case .comment = $0.kind { return true } else { return false } })
        XCTAssertTrue(activity.allSatisfy { $0.member == DemoContent.partner && $0.at < now && keys.contains($0.photo) })
        XCTAssertEqual(state.unreadActivityCount(since: now.addingTimeInterval(-3600)), 2, "a like and a comment in the last hour")

        let again: any APIClient = DemoAPIClient(now: now, timeZone: utc)
        let first = try await api.social(since: 0), second = try await again.social(since: 0)
        XCTAssertEqual(first, second)
    }

    func testWritesComeBackInTheNextIncrementalPull() async throws {
        let api: any APIClient = DemoAPIClient(now: now, timeZone: utc)
        let cursor = try await api.social(since: 0).cursor
        let photo = library()[0].key
        let mine = Comment(id: "mine-1", photo: photo, author: DemoContent.me, text: "hello", createdAt: now)

        try await api.setLike(photo: photo, on: true)
        try await api.setSave(photo: photo, on: true)
        try await api.putComment(mine)
        try await api.setCommentLike(comment: mine.id, on: true)
        try await api.setCaption(photo: photo, text: "first")
        let delta = try await api.social(since: cursor)
        XCTAssertEqual(delta, SocialDelta(
            cursor: cursor + 5,
            likes: [.init(photo: photo, member: DemoContent.me, on: true, at: now)],
            saves: [.init(photo: photo, on: true, at: now)],
            comments: [.put(mine)],
            commentLikes: [.init(comment: mine.id, member: DemoContent.me, on: true)],
            captions: [.init(photo: photo, text: "first")]
        ))

        try await api.setLike(photo: photo, on: false)
        try await api.deleteComment(id: mine.id)
        try await api.deleteComment(id: mine.id)
        try await api.setCaption(photo: photo, text: "")
        let undone = try await api.social(since: delta.cursor)
        XCTAssertEqual(undone.likes, [.init(photo: photo, member: DemoContent.me, on: false, at: now)])
        XCTAssertEqual(undone.comments, [.deleted(id: mine.id)])
        XCTAssertEqual(undone.captions, [.init(photo: photo, text: "")])
        XCTAssertEqual(undone.cursor, delta.cursor + 3, "deleting twice writes once")

        let upToDate = try await api.social(since: undone.cursor)
        XCTAssertEqual(upToDate, SocialDelta(cursor: undone.cursor))
    }

    func testRefusesWhatTheRealServerRefuses() async throws {
        let api: any APIClient = DemoAPIClient(now: now, timeZone: utc)
        let theirs = try await api.social(since: 0).comments.compactMap { change -> Comment? in
            if case .put(let comment) = change, comment.author == DemoContent.partner { return comment }
            return nil
        }
        let partnerComment = try XCTUnwrap(theirs.first)
        do {
            try await api.deleteComment(id: partnerComment.id)
            XCTFail("only the author can delete a comment")
        } catch {
            XCTAssertEqual((error as? APIError)?.isRejection, true)
        }
        await assertThrows(.notFound) { try await api.setCommentLike(comment: "no-such-comment", on: true) }
        await assertThrows(.notFound) { try await api.updateMember("nobody", MemberPatch(name: "X")) }
        do {
            try await api.putComment(Comment(id: "empty", photo: partnerComment.photo, author: DemoContent.me, text: "", createdAt: now))
            XCTFail("an empty comment is invalid")
        } catch {
            XCTAssertEqual((error as? APIError)?.isRejection, true)
        }
    }

    func testManifestRevalidatesAndChangesWhenAnAlbumIsAdded() async throws {
        let api: any APIClient = DemoAPIClient(now: now, timeZone: utc)
        guard case .manifest(let manifest, let etag) = try await api.manifest(ifNoneMatch: nil) else {
            return XCTFail("expected a manifest")
        }
        XCTAssertEqual(manifest, DemoContent.manifest(now: now, timeZone: utc))
        let unchanged = try await api.manifest(ifNoneMatch: etag)
        XCTAssertEqual(unchanged, .notModified)

        try await api.addAlbum(url: "https://photos.example.test/share/more")
        guard case .manifest(let grown, let newETag) = try await api.manifest(ifNoneMatch: etag) else {
            return XCTFail("adding an album changes the manifest")
        }
        XCTAssertEqual(grown.albums.count, 2)
        XCTAssertEqual(grown.photos, manifest.photos)
        XCTAssertNotEqual(newETag, etag)

        try await api.removeAlbum(id: grown.albums[1].id)
        guard case .manifest(let shrunk, _) = try await api.manifest(ifNoneMatch: newETag) else {
            return XCTFail("removing an album changes the manifest")
        }
        XCTAssertEqual(shrunk.albums, manifest.albums)
        XCTAssertEqual(shrunk.photos, manifest.photos)
        let version = try await api.refreshManifest()
        XCTAssertEqual(version, shrunk.version)
    }

    func testProfileEditsStick() async throws {
        let api: any APIClient = DemoAPIClient(now: now, timeZone: utc)
        let before = try await api.space()
        XCTAssertEqual(before, DemoContent.space(now: now))

        try await api.updateSpace(SpacePatch(bio: "New bio", anniversary: DayStamp(year: 2020, month: 2, day: 2)))
        try await api.updateMember(DemoContent.me, MemberPatch(handle: "june"))
        let created = try await api.createSpace(SpaceDraft(name: "Ada & Bo", memberNames: ["Ada", "Bo"], albumURLs: []))
        let after = try await api.space()
        XCTAssertEqual(after, created.space)
        XCTAssertEqual(after.name, "Ada & Bo")
        XCTAssertEqual(after.bio, "New bio")
        XCTAssertEqual(after.handle, before.handle)
        XCTAssertEqual(after.anniversary, DayStamp(year: 2020, month: 2, day: 2))
        XCTAssertEqual(after.members.map(\.name), ["Ada", "Bo"])
        XCTAssertEqual(after.member(DemoContent.me)?.handle, "june")
        XCTAssertEqual(created.invite, DemoContent.session.invite)

        try await api.updateSpace(SpacePatch(name: "Ada and Bo"))
        let renamed = try await api.space()
        XCTAssertEqual(renamed.anniversary, DayStamp(year: 2020, month: 2, day: 2), "a patch that does not mention the date keeps it")
        try await api.updateSpace(SpacePatch(clearsAnniversary: true))
        let cleared = try await api.space()
        XCTAssertNil(cleared.anniversary)
        XCTAssertEqual(cleared.name, "Ada and Bo")
    }

    func testSyncEngineRunsAgainstTheDemoBackendAndWritesSurviveAColdStart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("InstaDuckDemoTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let api: any APIClient = DemoAPIClient(now: now, timeZone: utc)
        let fixedNow = now
        let photo = try XCTUnwrap(library().first { $0.place == "Sintra, Portugal" }).key

        let engine = SyncEngine(me: DemoContent.me, api: api, store: Store(directory: directory), now: { fixedNow })
        try await engine.sync()
        let before = await engine.state
        let commentsBefore = before.commentCount(for: [photo])
        let wasLiked = before.isLiked([photo])

        await engine.enqueue(before.likeActions(for: [photo], on: !wasLiked))
        await engine.enqueue([.putComment(Comment(id: "MINE-2", photo: photo, author: DemoContent.me, text: "again please", createdAt: fixedNow))])
        try await engine.sync()
        let synced = await engine.state
        XCTAssertTrue(synced.pending.isEmpty)

        // A fresh install: nothing on disk, everything comes from the backend.
        let fresh = SyncEngine(me: DemoContent.me, api: api, store: Store(directory: directory.appendingPathComponent("fresh")), now: { fixedNow })
        try await fresh.sync()
        let state = await fresh.state
        XCTAssertEqual(state.isLiked([photo]), !wasLiked)
        XCTAssertEqual(state.commentCount(for: [photo]), commentsBefore + 1)
        XCTAssertEqual(state.comments(for: [photo]).last?.text, "again please")
        XCTAssertEqual(state.likers(of: [photo]), synced.likers(of: [photo]))
    }
}
