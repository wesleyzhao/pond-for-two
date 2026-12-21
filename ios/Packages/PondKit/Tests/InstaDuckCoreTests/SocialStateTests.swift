import XCTest
@testable import InstaDuckCore
import PondCore

final class SocialStateTests: XCTestCase {
    private let me: MemberID = "theo"
    private let her: MemberID = "ela"

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func mutation(_ action: PendingMutation.Action, at seconds: TimeInterval = 100) -> PendingMutation {
        PendingMutation(id: UUID(), createdAt: at(seconds), action)
    }

    private func comment(_ id: String, on photo: PhotoKey, by author: MemberID, at seconds: TimeInterval, _ text: String = "hi") -> Comment {
        Comment(id: id, photo: photo, author: author, text: text, createdAt: at(seconds))
    }

    private func like(_ photo: PhotoKey, by member: MemberID, on: Bool = true, at seconds: TimeInterval = 50) -> SocialDelta.Like {
        SocialDelta.Like(photo: photo, member: member, on: on, at: at(seconds))
    }

    // MARK: Optimism

    func testOptimisticLikeShowsImmediatelyAndSurvivesAPullThatDoesNotIncludeIt() {
        var state = SocialState(me: me)
        state.enqueue(mutation(.setLike(photo: "a", on: true)))
        XCTAssertTrue(state.isLiked(["a"]))
        XCTAssertEqual(state.likers(of: ["a"]), [me])

        state.apply(SocialDelta(cursor: 7, likes: [like("a", by: her)]), .full)
        XCTAssertEqual(state.likers(of: ["a"]), [her, me])
        XCTAssertEqual(state.pending.count, 1)
        XCTAssertEqual(state.cursor, 7)
    }

    func testPullThatIncludesTheLikePlusAcknowledgeLeavesExactlyOneLike() {
        var state = SocialState(me: me)
        let liked = mutation(.setLike(photo: "a", on: true))
        state.enqueue(liked)
        state.apply(SocialDelta(cursor: 3, likes: [like("a", by: me)]), .incremental)
        state.acknowledge(liked.id)
        XCTAssertEqual(state.likers(of: ["a"]), [me])
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testAcknowledgedLikeStaysVisibleUntilThePullConfirmsIt() {
        var state = SocialState(me: me)
        let liked = mutation(.setLike(photo: "a", on: true))
        state.enqueue(liked)
        state.acknowledge(liked.id)
        XCTAssertTrue(state.isLiked(["a"]), "the heart must not flicker off between the write and the next pull")
        state.apply(SocialDelta(cursor: 1, likes: [like("a", by: me)]), .incremental)
        XCTAssertEqual(state.likers(of: ["a"]), [me])
    }

    func testDiscardUndoesTheOptimisticEffect() {
        var state = SocialState(me: me)
        let posted = mutation(.putComment(comment("c1", on: "a", by: me, at: 10)))
        state.enqueue(posted)
        XCTAssertEqual(state.commentCount(for: ["a"]), 1)
        state.discard(posted.id)
        XCTAssertEqual(state.commentCount(for: ["a"]), 0)
        XCTAssertTrue(state.pending.isEmpty)
    }

    /// In the engine a successful pull redraws the view anyway; while the server keeps failing
    /// nothing else does, so parking itself has to take the write's effect off the screen.
    func testParkingUndoesTheOptimisticEffectWithoutAPull() {
        var state = SocialState(me: me)
        let saved = mutation(.setSave(photo: "b", on: true))
        state.enqueue(saved)
        state.enqueue(mutation(.setLike(photo: "c", on: true)))
        XCTAssertTrue(state.isSaved(["b"]))
        state.park(saved.id)
        XCTAssertFalse(state.isSaved(["b"]), "a parked write no longer shows as done")
        XCTAssertTrue(state.isLiked(["c"]), "the write behind it still does")
        XCTAssertEqual(state.parked.map(\.id), [saved.id])
    }

    // MARK: Collapsing

    func testLikeThenUnlikeSendsNothingWhenTheServerAlreadyAgrees() {
        var state = SocialState(me: me)
        state.enqueue(mutation(.setLike(photo: "a", on: true)))
        state.enqueue(mutation(.setLike(photo: "a", on: false)))
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertFalse(state.isLiked(["a"]))
    }

    func testUnlikeThenLikeSendsNothingWhenTheServerAlreadyHasTheLike() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(cursor: 1, likes: [like("a", by: me)]), .full)
        state.enqueue(mutation(.setLike(photo: "a", on: false)))
        XCTAssertEqual(state.pending.map(\.action), [.setLike(photo: "a", on: false)])
        state.enqueue(mutation(.setLike(photo: "a", on: true)))
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertTrue(state.isLiked(["a"]))
    }

    func testRepeatedActionIsQueuedOnce() {
        var state = SocialState(me: me)
        state.enqueue(mutation(.setSave(photo: "a", on: true)))
        state.enqueue(mutation(.setSave(photo: "a", on: true)))
        XCTAssertEqual(state.pending.count, 1)
    }

    func testCollapsingOnlyTouchesTheSameTarget() {
        var state = SocialState(me: me)
        state.enqueue(mutation(.setLike(photo: "a", on: true)))
        state.enqueue(mutation(.setSave(photo: "a", on: true)))
        state.enqueue(mutation(.setLike(photo: "b", on: true)))
        state.enqueue(mutation(.setLike(photo: "a", on: false)))
        XCTAssertEqual(state.pending.map(\.action), [.setSave(photo: "a", on: true), .setLike(photo: "b", on: true)])
    }

    func testUnlikeAfterALikeThatMayHaveReachedTheServerIsStillSent() {
        var state = SocialState(me: me)
        let liked = mutation(.setLike(photo: "a", on: true))
        state.enqueue(liked)
        state.markAttempted(liked.id)
        state.enqueue(mutation(.setLike(photo: "a", on: false)))
        XCTAssertEqual(
            state.pending.map(\.action), [.setLike(photo: "a", on: true), .setLike(photo: "a", on: false)],
            "cancelling silently would leave the like on the server if the first request arrived"
        )
        XCTAssertFalse(state.isLiked(["a"]))
    }

    func testCommentWrittenAndDeletedBeforeSendingNeverLeavesTheDevice() {
        var state = SocialState(me: me)
        state.enqueue(mutation(.putComment(comment("c1", on: "a", by: me, at: 10))))
        state.enqueue(mutation(.deleteComment(id: "c1")))
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertTrue(state.comments(for: ["a"]).isEmpty)
    }

    func testEditingAnUnsentCommentKeepsItAheadOfTheLikeQueuedBehindIt() {
        var state = SocialState(me: me)
        state.enqueue(mutation(.putComment(comment("c1", on: "a", by: me, at: 10, "frist"))))
        state.enqueue(mutation(.setLike(photo: "b", on: true)))
        state.enqueue(mutation(.setCommentLike(comment: "c1", on: true)))
        let edited = comment("c1", on: "a", by: me, at: 10, "first")
        state.enqueue(mutation(.putComment(edited)))
        XCTAssertEqual(
            state.pending.map(\.action),
            [.putComment(edited), .setLike(photo: "b", on: true), .setCommentLike(comment: "c1", on: true)],
            "sent the other way round, the server refuses the like because the comment does not exist yet"
        )
        XCTAssertEqual(state.comments(for: ["a"]), [edited])
        XCTAssertTrue(state.isCommentLiked("c1"))
    }

    func testDeletingACommentAlsoDropsTheUnsentLikeOnIt() {
        var state = SocialState(me: me)
        state.enqueue(mutation(.putComment(comment("c1", on: "a", by: me, at: 10))))
        state.enqueue(mutation(.setCommentLike(comment: "c1", on: true)))
        state.enqueue(mutation(.deleteComment(id: "c1")))
        XCTAssertEqual(state.pending.map(\.action), [], "nothing about a comment the server never saw leaves the device")

        state.apply(SocialDelta(cursor: 1, comments: [.put(comment("c2", on: "a", by: me, at: 20)), .put(comment("c3", on: "a", by: her, at: 30))]), .full)
        state.enqueue(mutation(.setCommentLike(comment: "c2", on: true)))
        state.enqueue(mutation(.setCommentLike(comment: "c3", on: true)))
        state.enqueue(mutation(.deleteComment(id: "c2")))
        XCTAssertEqual(state.pending.map(\.action), [.setCommentLike(comment: "c3", on: true), .deleteComment(id: "c2")])
        XCTAssertEqual(state.comments(for: ["a"]).map(\.id), ["c3"])
    }

    func testCaptionEditsCollapseToTheLastTextAndEmptyClears() {
        var state = SocialState(me: me)
        state.enqueue(mutation(.setCaption(photo: "a", text: "draft")))
        state.enqueue(mutation(.setCaption(photo: "a", text: "final")))
        XCTAssertEqual(state.pending.map(\.action), [.setCaption(photo: "a", text: "final")])
        XCTAssertEqual(state.caption(for: ["b", "a"]), "final")
        state.enqueue(mutation(.setCaption(photo: "a", text: "")))
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertNil(state.caption(for: ["a"]))
    }

    // MARK: Pulls

    func testFullPullReplacesServerTruthWhileIncrementalMerges() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(cursor: 5, likes: [like("a", by: her)], captions: [.init(photo: "a", text: "old")]), .full)
        state.apply(SocialDelta(cursor: 9, likes: [like("b", by: her)]), .incremental)
        XCTAssertEqual(state.likers(of: ["a", "b"]), [her])
        XCTAssertTrue(state.likers(of: ["a"]).contains(her), "incremental pulls keep what was already known")
        XCTAssertEqual(state.cursor, 9)

        state.apply(SocialDelta(cursor: 4, likes: [like("c", by: her)]), .full)
        XCTAssertTrue(state.likers(of: ["a", "b"]).isEmpty)
        XCTAssertNil(state.caption(for: ["a"]))
        XCTAssertEqual(state.likers(of: ["c"]), [her])
        XCTAssertEqual(state.cursor, 4, "a full pull is authoritative even when the server's sequence restarted")
    }

    func testIncrementalCursorNeverMovesBackwards() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(cursor: 9), .full)
        state.apply(SocialDelta(cursor: 6), .incremental)
        XCTAssertEqual(state.cursor, 9)
    }

    func testOffRowsRemoveLikesSavesCommentLikesAndCaptions() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(
            cursor: 1,
            likes: [like("a", by: her), like("a", by: me)],
            saves: [.init(photo: "a", on: true, at: at(5))],
            comments: [.put(comment("c1", on: "a", by: her, at: 10))],
            commentLikes: [.init(comment: "c1", member: me, on: true)],
            captions: [.init(photo: "a", text: "sunset")]
        ), .full)
        XCTAssertTrue(state.isSaved(["a"]))
        XCTAssertTrue(state.isCommentLiked("c1"))

        state.apply(SocialDelta(
            cursor: 2,
            likes: [like("a", by: her, on: false)],
            saves: [.init(photo: "a", on: false, at: at(6))],
            commentLikes: [.init(comment: "c1", member: me, on: false)],
            captions: [.init(photo: "a", text: "")]
        ), .incremental)
        XCTAssertEqual(state.likers(of: ["a"]), [me])
        XCTAssertFalse(state.isSaved(["a"]))
        XCTAssertTrue(state.commentLikers(of: "c1").isEmpty)
        XCTAssertNil(state.caption(for: ["a"]))
    }

    func testDeletedCommentsVanishWithTheirLikes() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(
            cursor: 1,
            comments: [.put(comment("c1", on: "a", by: her, at: 10)), .put(comment("c2", on: "a", by: me, at: 20))],
            commentLikes: [.init(comment: "c1", member: me, on: true)]
        ), .full)
        state.apply(SocialDelta(cursor: 2, comments: [.deleted(id: "c1")]), .incremental)
        XCTAssertEqual(state.comments(for: ["a"]).map(\.id), ["c2"])
        XCTAssertTrue(state.commentLikers(of: "c1").isEmpty)
        XCTAssertTrue(state.activity().isEmpty)
    }

    func testFullPullThatCarriesATombstoneAndItsLikeDropsBoth() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(
            cursor: 3, comments: [.deleted(id: "c1")], commentLikes: [.init(comment: "c1", member: her, on: true)]
        ), .full)
        XCTAssertTrue(state.commentLikers(of: "c1").isEmpty)
        XCTAssertEqual(state, { var empty = SocialState(me: me); empty.apply(SocialDelta(cursor: 3), .full); return empty }())
    }

    func testMyPendingDeleteHidesACommentTheServerStillHas() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(cursor: 1, comments: [.put(comment("c1", on: "a", by: me, at: 10))]), .full)
        state.enqueue(mutation(.deleteComment(id: "c1")))
        XCTAssertEqual(state.commentCount(for: ["a"]), 0)
        XCTAssertEqual(state.pending.count, 1)
    }

    // MARK: Posts

    func testPostIsLikedWhenAnyPhotoIsAndUnlikingClearsEveryPhoto() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(cursor: 1, likes: [like("a", by: me), like("c", by: me), like("b", by: her)]), .full)
        let post: [PhotoKey] = ["a", "b", "c"]
        XCTAssertTrue(state.isLiked(post))
        XCTAssertFalse(state.isLiked(["b"]))

        let unlike = state.likeActions(for: post, on: false)
        XCTAssertEqual(unlike, [.setLike(photo: "a", on: false), .setLike(photo: "c", on: false)])
        for action in unlike { state.enqueue(mutation(action)) }
        XCTAssertFalse(state.isLiked(post))
        XCTAssertEqual(state.likers(of: post), [her])
    }

    func testLikingAPostLikesTheTappedPhotoOrTheFirstAndNeverTwice() {
        var state = SocialState(me: me)
        let post: [PhotoKey] = ["a", "b", "c"]
        XCTAssertEqual(state.likeActions(for: post, on: true), [.setLike(photo: "a", on: true)])
        XCTAssertEqual(state.likeActions(for: post, on: true, tapped: "b"), [.setLike(photo: "b", on: true)])
        state.enqueue(mutation(.setLike(photo: "b", on: true)))
        XCTAssertEqual(state.likeActions(for: post, on: true, tapped: "c"), [], "a double tap on a liked post changes nothing")
        XCTAssertEqual(state.likeActions(for: [], on: true), [])
    }

    func testSavingAPostMirrorsLikingAndSavedPhotosAreNewestFirst() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(cursor: 1, saves: [.init(photo: "x", on: true, at: at(10)), .init(photo: "y", on: true, at: at(30))]), .full)
        XCTAssertEqual(state.saveActions(for: ["a", "b"], on: true), [.setSave(photo: "a", on: true)])
        state.enqueue(mutation(.setSave(photo: "a", on: true), at: 20))
        XCTAssertEqual(state.savedPhotos, ["y", "a", "x"])
        XCTAssertEqual(state.saveActions(for: ["a", "b"], on: true), [])
        XCTAssertEqual(state.saveActions(for: ["a", "b", "x"], on: false), [.setSave(photo: "a", on: false), .setSave(photo: "x", on: false)])
    }

    // MARK: Comments and activity

    func testCommentsForAPostAreSortedByTimeAcrossServerAndPending() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(cursor: 1, comments: [
            .put(comment("c3", on: "b", by: her, at: 30)),
            .put(comment("c1", on: "a", by: her, at: 10)),
            .put(comment("zz", on: "other", by: her, at: 5)),
        ]), .full)
        state.enqueue(mutation(.putComment(comment("c2", on: "a", by: me, at: 20))))
        XCTAssertEqual(state.comments(for: ["a", "b"]).map(\.id), ["c1", "c2", "c3"])
        XCTAssertEqual(state.commentCount(for: ["a", "b"]), 3)
        XCTAssertEqual(state.commentCount(for: ["a"]), 2)
    }

    func testReadingEveryPostOfALargeLibraryDoesNotRescanEveryCommentPerPost() {
        let photos = (0..<5_000).map { PhotoKey("photo-\($0)") }
        var state = SocialState(me: me)
        state.apply(SocialDelta(cursor: 1, comments: photos.enumerated().map { index, photo in
            .put(comment("c\(index)", on: photo, by: her, at: TimeInterval(index)))
        }), .full)

        let started = Date()
        var total = 0
        for photo in photos {
            total += state.commentCount(for: [photo]) + state.comments(for: [photo]).count
        }
        XCTAssertEqual(total, 10_000)
        // A scan of all 5,000 comments for each of 5,000 posts takes several seconds; a lookup takes milliseconds.
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testCommentIDsAreCaseInsensitiveSoTheServerCopyReplacesThePendingOne() {
        var state = SocialState(me: me)
        let posted = mutation(.putComment(comment("ABCD-EF", on: "a", by: me, at: 20)))
        state.enqueue(posted)
        state.acknowledge(posted.id)
        state.apply(SocialDelta(cursor: 2, comments: [.put(comment("abcd-ef", on: "a", by: me, at: 21))]), .incremental)
        XCTAssertEqual(state.comments(for: ["a"]).map(\.id), ["abcd-ef"])
    }

    func testActivityListsOnlyTheOtherMembersLikesAndCommentsNewestFirst() {
        var state = SocialState(me: me)
        state.apply(SocialDelta(
            cursor: 1,
            likes: [like("a", by: her, at: 100), like("b", by: her, at: 300), like("a", by: me, at: 400)],
            comments: [.put(comment("c1", on: "c", by: her, at: 200)), .put(comment("c2", on: "c", by: me, at: 500))]
        ), .full)
        state.enqueue(mutation(.setLike(photo: "z", on: true), at: 600))

        let activity = state.activity()
        XCTAssertEqual(activity.map(\.photo), ["b", "c", "a"])
        XCTAssertEqual(activity.map(\.at), [at(300), at(200), at(100)])
        XCTAssertEqual(activity.map(\.kind), [.like, .comment(comment("c1", on: "c", by: her, at: 200)), .like])
        XCTAssertTrue(activity.allSatisfy { $0.member == her })
        XCTAssertEqual(Set(activity.map(\.id)).count, 3)

        XCTAssertEqual(state.unreadActivityCount(since: nil), 3)
        XCTAssertEqual(state.unreadActivityCount(since: at(150)), 2)
        XCTAssertEqual(state.unreadActivityCount(since: at(300)), 0)
    }

    func testLikersOrderDoesNotDependOnWhoLikedFirst() {
        var early = SocialState(me: me), late = SocialState(me: me)
        early.apply(SocialDelta(cursor: 1, likes: [like("a", by: me, at: 1), like("b", by: her, at: 2)]), .full)
        late.apply(SocialDelta(cursor: 1, likes: [like("b", by: her, at: 1), like("a", by: me, at: 2)]), .full)
        XCTAssertEqual(early.likers(of: ["a", "b"]), [her, me])
        XCTAssertEqual(late.likers(of: ["b", "a"]), [her, me])
    }

    // MARK: Persistence and wire format

    func testCodableRoundTripKeepsServerTruthOutboxAndDeliveryMarks() throws {
        var state = SocialState(me: me)
        state.apply(SocialDelta(
            cursor: 12,
            likes: [like("a", by: her)],
            saves: [.init(photo: "s", on: true, at: at(5))],
            comments: [.put(comment("c1", on: "a", by: her, at: 10))],
            commentLikes: [.init(comment: "c1", member: me, on: true)],
            captions: [.init(photo: "a", text: "sunset")]
        ), .full)
        let sent = mutation(.setLike(photo: "a", on: true))
        state.enqueue(sent)
        state.markAttempted(sent.id)
        state.enqueue(mutation(.putComment(comment("c2", on: "a", by: me, at: 20))))
        state.enqueue(mutation(.deleteComment(id: "c9")))
        state.enqueue(mutation(.setCommentLike(comment: "c1", on: false)))
        state.enqueue(mutation(.setCaption(photo: "b", text: "new")))
        state.enqueue(mutation(.setSave(photo: "s", on: false)))

        let restored = try JSONDecoder().decode(SocialState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored, state)
        XCTAssertEqual(restored.pending.map(\.delivery), [.attempted, .queued, .queued, .queued, .queued])
        XCTAssertEqual(restored.likers(of: ["a"]), [her, me])
        XCTAssertEqual(restored.cursor, 12)
    }

    func testDeltaDecodesTheDocumentedWireFormatAndSkipsRowsItCannotRead() throws {
        let json = #"""
        {
          "cursor": 1042,
          "likes": [{ "photo": "k-1_a", "member": "m1", "on": true, "at": 1797700000000 }, { "photo": "broken" }],
          "saves": [{ "photo": "k2", "on": false, "at": 1797700001000 }],
          "comments": [
            { "id": "0B5E2C1A-0000-4000-8000-000000000001", "photo": "k1", "member": "m2", "text": "wow", "at": 1797700002500, "deleted": false },
            { "id": "0b5e2c1a-0000-4000-8000-000000000002", "deleted": true }
          ],
          "commentLikes": [{ "comment": "0B5E2C1A-0000-4000-8000-000000000001", "member": "m1", "on": true }],
          "captions": [{ "photo": "k1", "text": "Rome", "member": "m2", "at": 1797700003000 }]
        }
        """#
        let delta = try JSONDecoder().decode(SocialDelta.self, from: Data(json.utf8))
        XCTAssertEqual(delta, SocialDelta(
            cursor: 1042,
            likes: [.init(photo: "k-1_a", member: "m1", on: true, at: at(1_797_700_000))],
            saves: [.init(photo: "k2", on: false, at: at(1_797_700_001))],
            comments: [
                .put(Comment(id: "0b5e2c1a-0000-4000-8000-000000000001", photo: "k1", author: "m2", text: "wow", createdAt: at(1_797_700_002.5))),
                .deleted(id: "0b5e2c1a-0000-4000-8000-000000000002"),
            ],
            commentLikes: [.init(comment: "0b5e2c1a-0000-4000-8000-000000000001", member: "m1", on: true)],
            captions: [.init(photo: "k1", text: "Rome")]
        ))
        XCTAssertEqual(try JSONDecoder().decode(SocialDelta.self, from: Data(#"{"cursor":3}"#.utf8)), SocialDelta(cursor: 3))
        XCTAssertThrowsError(try JSONDecoder().decode(SocialDelta.self, from: Data(#"{"likes":[]}"#.utf8)))
    }
}
