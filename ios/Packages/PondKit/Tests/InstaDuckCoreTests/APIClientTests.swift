import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import InstaDuckCore
@testable import PondCore

final class APIClientTests: XCTestCase {
    private let session = Session(baseURL: FakeTransport.base, invite: Invite("sp1.s3cret")!, me: "m1")
    private let manifestJSON = #"{"version":"v7","generatedAt":1797700000000,"albums":[],"photos":[{"key":"a","url":"u","w":4,"h":3,"t":1000,"tz":0}]}"#

    private func client(_ transport: FakeTransport) -> HTTPAPIClient {
        HTTPAPIClient(session: session, transport: transport)
    }

    private func ok() -> FakeTransport {
        FakeTransport { _ in .json("{}") }
    }

    // MARK: Requests

    func testEveryRequestCarriesTheInviteTheMemberAndTheTimeout() async throws {
        let transport = ok()
        try await client(transport).setLike(photo: "a", on: true)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.headers["Authorization"], "Bearer sp1.s3cret")
        XCTAssertEqual(request.headers["X-Member"], "m1")
        XCTAssertEqual(request.headers["Accept"], "application/json")
        XCTAssertEqual(request.timeout, 20)
        XCTAssertNil(request.body)
        XCTAssertNil(request.headers["Content-Type"])
    }

    func testAnonymousAndInviteOnlyClientsSendOnlyWhatTheyHave() async throws {
        let transport = FakeTransport { _ in
            .json(#"{"id":"sp1","name":"A & B","handle":"ab","bio":"","members":[{"id":"m1","name":"A","handle":"a"}]}"#)
        }
        let joining = HTTPAPIClient(baseURL: FakeTransport.base, auth: .invite(Invite("sp1.s3cret")!), transport: transport)
        let space = try await joining.space()
        XCTAssertEqual(space.members.map(\.id), ["m1"])
        XCTAssertEqual(transport.requests[0].headers["Authorization"], "Bearer sp1.s3cret")
        XCTAssertNil(transport.requests[0].headers["X-Member"])

        let anonymous = HTTPAPIClient(baseURL: FakeTransport.base, auth: .anonymous, transport: transport)
        _ = try await anonymous.space()
        XCTAssertNil(transport.requests[1].headers["Authorization"])
        XCTAssertNil(transport.requests[1].headers["X-Member"])
    }

    func testWritesUseTheDocumentedMethodsAndPaths() async throws {
        let transport = ok()
        let api = client(transport)
        let comment = Comment(id: "C0FFEE00-0000-4000-8000-000000000001", photo: "k-1_x", author: "m1", text: "so \"good\" ❤️", createdAt: Date())
        try await api.setLike(photo: "k-1_x", on: true)
        try await api.setLike(photo: "k-1_x", on: false)
        try await api.setSave(photo: "k-1_x", on: true)
        try await api.setSave(photo: "k-1_x", on: false)
        try await api.putComment(comment)
        try await api.deleteComment(id: comment.id)
        try await api.setCommentLike(comment: comment.id, on: true)
        try await api.setCommentLike(comment: comment.id, on: false)
        try await api.setCaption(photo: "k-1_x", text: "")
        try await api.addAlbum(url: "https://photos.example.test/share/abc?key=1")
        try await api.removeAlbum(id: "AF1Qip_a-b/../c")
        XCTAssertEqual(transport.calls, [
            "PUT /v1/likes/k-1_x",
            "DELETE /v1/likes/k-1_x",
            "PUT /v1/saves/k-1_x",
            "DELETE /v1/saves/k-1_x",
            "PUT /v1/comments/c0ffee00-0000-4000-8000-000000000001",
            "DELETE /v1/comments/c0ffee00-0000-4000-8000-000000000001",
            "PUT /v1/comments/c0ffee00-0000-4000-8000-000000000001/like",
            "DELETE /v1/comments/c0ffee00-0000-4000-8000-000000000001/like",
            "PUT /v1/captions/k-1_x",
            "POST /v1/albums",
            "DELETE /v1/albums/AF1Qip_a-b%2F..%2Fc",
        ])
        XCTAssertEqual(try transport.requests[4].jsonBody(), ["photo": "k-1_x", "text": "so \"good\" ❤️"])
        XCTAssertEqual(transport.requests[4].headers["Content-Type"], "application/json")
        XCTAssertEqual(try transport.requests[8].jsonBody(), ["text": "", "age": 0], "a caption sent directly was written just now")
        XCTAssertEqual(try transport.requests[9].jsonBody(), ["url": "https://photos.example.test/share/abc?key=1"])
    }

    func testOutboxActionsMapToTheirEndpoints() async throws {
        let transport = ok()
        let api = client(transport)
        let comment = Comment(id: "c1", photo: "a", author: "m1", text: "hi", createdAt: Date())
        let actions: [PendingMutation.Action] = [
            .setLike(photo: "a", on: false), .setSave(photo: "a", on: true), .putComment(comment),
            .deleteComment(id: "c1"), .setCommentLike(comment: "c1", on: true), .setCaption(photo: "a", text: "x"),
        ]
        for action in actions { try await api.send(action) }
        XCTAssertEqual(transport.calls, [
            "DELETE /v1/likes/a", "PUT /v1/saves/a", "PUT /v1/comments/c1",
            "DELETE /v1/comments/c1", "PUT /v1/comments/c1/like", "PUT /v1/captions/a",
        ])
    }

    func testCaptionCarriesItsAgeInWholeMilliseconds() async throws {
        let transport = ok()
        let api = client(transport)
        try await api.setCaption(photo: "a", text: "us", age: 12.3456)
        try await api.send(.setCaption(photo: "a", text: "us"), age: 4 * 3600)
        try await api.send(.setCaption(photo: "a", text: "us"))
        // Nothing a broken clock can produce may crash the request or reach the server as nonsense.
        for odd in [-5, .nan, .infinity, .greatestFiniteMagnitude] as [TimeInterval] {
            try await api.setCaption(photo: "a", text: "us", age: odd)
        }
        let ages = try transport.requests.map { try XCTUnwrap(try $0.jsonBody()["age"] as? Int) }
        XCTAssertEqual(ages, [12_346, 14_400_000, 0, 0, 0, 3_153_600_000_000, 3_153_600_000_000], "never negative, never more than a century")
        XCTAssertEqual(try transport.requests[0].jsonBody(), ["text": "us", "age": 12_346])
        XCTAssertEqual(Set(transport.calls), ["PUT /v1/captions/a"])
    }

    func testOddPhotoKeysCannotEscapeTheirPathSegment() async throws {
        let transport = ok()
        let api = client(transport)
        try await api.setLike(photo: "a-b_c.d~e", on: true)
        try await api.setLike(photo: "a/b c?d#e%f&g=h+i", on: true)
        try await api.setCaption(photo: "é☃/../x", text: "t")
        try await api.updateMember("m/1", MemberPatch(name: "A"))
        XCTAssertEqual(transport.calls, [
            "PUT /v1/likes/a-b_c.d~e",
            "PUT /v1/likes/a%2Fb%20c%3Fd%23e%25f%26g%3Dh%2Bi",
            "PUT /v1/captions/%C3%A9%E2%98%83%2F..%2Fx",
            "PATCH /v1/members/m%2F1",
        ])
        XCTAssertNil(transport.requests[1].url.query)
        XCTAssertNil(transport.requests[1].url.fragment)
    }

    func testBaseURLWithAPathPrefixAndTrailingSlashIsRespected() async throws {
        let transport = ok()
        let api = HTTPAPIClient(baseURL: URL(string: "https://api.example.test/prefix/")!, auth: .anonymous, transport: transport)
        try await api.setSave(photo: "a", on: true)
        XCTAssertEqual(transport.requests.first?.url.absoluteString, "https://api.example.test/prefix/v1/saves/a")
    }

    // MARK: Manifest

    func testManifestReturnsTheETagAndSendsItBackAsIfNoneMatch() async throws {
        let json = manifestJSON
        let transport = FakeTransport { request in
            request.headers["If-None-Match"] == "\"v7\""
                ? HTTPResponse(status: 304)
                : .json(json, headers: ["etag": "\"v7\""])
        }
        let api = client(transport)

        guard case .manifest(let manifest, let etag) = try await api.manifest(ifNoneMatch: nil) else {
            return XCTFail("expected a manifest")
        }
        XCTAssertEqual(manifest.version, "v7")
        XCTAssertEqual(manifest.photos.map(\.key), ["a"])
        XCTAssertEqual(etag, "\"v7\"", "header names are case-insensitive")
        XCTAssertNil(transport.requests[0].headers["If-None-Match"])

        let again = try await api.manifest(ifNoneMatch: etag)
        XCTAssertEqual(again, .notModified)
        XCTAssertEqual(transport.calls, ["GET /v1/manifest", "GET /v1/manifest"])
    }

    func testManifestWithoutAnETagHeaderFallsBackToTheVersion() async throws {
        let json = manifestJSON
        let api = client(FakeTransport { _ in .json(json) })
        let fetched = try await api.manifest(ifNoneMatch: "\"old\"")
        guard case .manifest(_, let etag) = fetched else { return XCTFail("expected a manifest") }
        XCTAssertEqual(etag, "\"v7\"")
    }

    func testNotModifiedIsOnlyMeaningfulForTheManifest() async {
        let api = client(FakeTransport { _ in HTTPResponse(status: 304) })
        await assertThrows(.server(status: 304, code: "", message: "")) { try await api.social(since: 4) }
    }

    func testRefreshReturnsTheNewVersion() async throws {
        let transport = FakeTransport { _ in .json(#"{"version":"v8"}"#) }
        let version = try await client(transport).refreshManifest()
        XCTAssertEqual(version, "v8")
        XCTAssertEqual(transport.calls, ["POST /v1/manifest/refresh"])
    }

    // MARK: Social and space

    func testSocialPullSendsTheCursorAndDecodesTheDelta() async throws {
        let transport = FakeTransport { _ in
            .json(#"{"cursor":12,"likes":[{"photo":"a","member":"m2","on":true,"at":5000}]}"#)
        }
        let delta = try await client(transport).social(since: 7)
        XCTAssertEqual(transport.calls, ["GET /v1/social?since=7"])
        XCTAssertEqual(delta, SocialDelta(cursor: 12, likes: [.init(photo: "a", member: "m2", on: true, at: Date(timeIntervalSince1970: 5))]))
    }

    func testSpacePatchSendsOnlyTheFieldsThatWereSet() async throws {
        let transport = ok()
        let api = client(transport)
        try await api.updateSpace(SpacePatch(bio: "", anniversary: DayStamp(year: 2021, month: 6, day: 12)))
        try await api.updateMember("m1", MemberPatch(handle: "theo", avatarKey: "k9"))
        XCTAssertEqual(transport.calls, ["PATCH /v1/space", "PATCH /v1/members/m1"])
        XCTAssertEqual(try transport.requests[0].jsonBody(), ["bio": "", "anniversary": "2021-06-12"])
        XCTAssertEqual(try transport.requests[1].jsonBody(), ["handle": "theo", "avatarKey": "k9"])
    }

    func testSpacePatchRemovesTheAnniversaryWithAnExplicitNull() async throws {
        let transport = ok()
        let api = client(transport)
        try await api.updateSpace(SpacePatch(clearsAnniversary: true))
        try await api.updateSpace(SpacePatch(name: "Us", anniversary: DayStamp(year: 2021, month: 6, day: 12), clearsAnniversary: true))
        XCTAssertEqual(try transport.requests[0].jsonBody(), ["anniversary": NSNull()])
        XCTAssertEqual(try transport.requests[1].jsonBody(), ["name": "Us", "anniversary": NSNull()], "clearing wins over a date")
        XCTAssertNotEqual(SpacePatch(clearsAnniversary: true), SpacePatch(), "a patch that only clears is still a change to send")
    }

    func testCreateSpacePostsTheDraftAndReturnsSpaceAndInvite() async throws {
        let transport = FakeTransport { _ in
            .json(#"{"space":{"id":"sp9","name":"A & B","handle":"ab","bio":"","avatarKey":null,"anniversary":null,"members":[{"id":"m1","name":"A","handle":"a","avatarKey":null},{"id":"m2","name":"B","handle":"b","avatarKey":null}]},"invite":"sp9.t0ken"}"#)
        }
        let api = HTTPAPIClient(baseURL: FakeTransport.base, auth: .anonymous, transport: transport)
        let created = try await api.createSpace(SpaceDraft(name: "A & B", memberNames: ["A", "B"], albumURLs: ["https://photos.example.test/share/1"]))
        XCTAssertEqual(transport.calls, ["POST /v1/spaces"])
        XCTAssertEqual(try transport.requests[0].jsonBody(), [
            "name": "A & B", "members": [["name": "A"], ["name": "B"]], "albumUrls": ["https://photos.example.test/share/1"],
        ])
        XCTAssertEqual(created.invite, Invite("sp9.t0ken"))
        XCTAssertEqual(created.space.members.map(\.name), ["A", "B"])
    }

    // MARK: Errors

    func testStatusCodesMapToTypedErrors() async {
        let cases: [(HTTPResponse, APIError)] = [
            (.failure(401), .unauthorized),
            (.failure(404, code: "not_found", message: "no such comment"), .notFound),
            (.failure(404, code: "no_route", message: "no route for PUT /v1/likes/a"), .server(status: 404, code: "no_route", message: "no route for PUT /v1/likes/a")),
            (.hostPage(404), .server(status: 404, code: "", message: "")),
            (.hostPage(403), .server(status: 403, code: "", message: "")),
            (.failure(429), .rateLimited),
            (.failure(403, code: "forbidden", message: "Not yours."), .server(status: 403, code: "forbidden", message: "Not yours.")),
            (.failure(400, code: "invalid", message: "Text is required."), .server(status: 400, code: "invalid", message: "Text is required.")),
            (.failure(500, code: "internal", message: "Boom."), .server(status: 500, code: "internal", message: "Boom.")),
            (HTTPResponse(status: 502, body: Data("<html>Bad Gateway</html>".utf8)), .server(status: 502, code: "", message: "")),
        ]
        for (response, expected) in cases {
            let api = client(FakeTransport { _ in response })
            await assertThrows(expected) { try await api.setLike(photo: "a", on: true) }
            await assertThrows(expected) { try await api.manifest(ifNoneMatch: nil) }
        }
    }

    func testTransportFailuresAndUnreadableBodiesAreTypedToo() async {
        let offline = client(FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        do {
            try await offline.setLike(photo: "a", on: true)
            XCTFail("expected a transport error")
        } catch {
            guard case .transport? = error as? APIError else { return XCTFail("got \(error)") }
        }

        let garbled = client(FakeTransport { _ in .json("<html>") })
        do {
            _ = try await garbled.social(since: 0)
            XCTFail("expected a decoding error")
        } catch {
            guard case .decoding? = error as? APIError else { return XCTFail("got \(error)") }
        }
    }

    func testOnlyRequestsTheServerRefusedForGoodCountAsRejections() {
        XCTAssertTrue(APIError.notFound.isRejection)
        XCTAssertTrue(APIError.server(status: 400, code: "invalid_request", message: "").isRejection)
        XCTAssertTrue(APIError.server(status: 403, code: "forbidden", message: "").isRejection)
        XCTAssertTrue(APIError.server(status: 409, code: "conflict", message: "").isRejection)
        // A 4xx that is not about the request: the host's own page, or the API saying the path is not one of its routes.
        XCTAssertFalse(APIError.server(status: 400, code: "", message: "").isRejection)
        XCTAssertFalse(APIError.server(status: 403, code: "", message: "").isRejection)
        XCTAssertFalse(APIError.server(status: 404, code: "", message: "").isRejection)
        XCTAssertFalse(APIError.server(status: 413, code: "", message: "").isRejection)
        XCTAssertFalse(APIError.server(status: 404, code: "no_route", message: "").isRejection)
        // Who is asking is wrong, not what is asked: it is sent again once that is settled.
        XCTAssertFalse(APIError.server(status: 403, code: "not_member", message: "").isRejection)
        XCTAssertTrue(APIError.server(status: 403, code: "not_member", message: "").isNotMember)
        XCTAssertFalse(APIError.server(status: 403, code: "forbidden", message: "").isNotMember)
        XCTAssertFalse(APIError.server(status: 500, code: "internal", message: "").isRejection)
        XCTAssertFalse(APIError.server(status: 500, code: "", message: "").isRejection)
        XCTAssertFalse(APIError.server(status: 304, code: "", message: "").isRejection)
        XCTAssertFalse(APIError.rateLimited.isRejection)
        XCTAssertFalse(APIError.unauthorized.isRejection)
        XCTAssertFalse(APIError.transport("offline").isRejection)
    }

    // MARK: URLSession bridge

    func testURLRequestCarriesMethodHeadersBodyTimeoutAndBypassesTheURLCache() {
        let request = HTTPRequest(
            method: "PUT", url: URL(string: "https://api.example.test/v1/captions/a")!,
            headers: ["X-Member": "m1"], body: Data("{}".utf8), timeout: 20
        )
        let urlRequest = URLSessionTransport.urlRequest(request)
        XCTAssertEqual(urlRequest.httpMethod, "PUT")
        XCTAssertEqual(urlRequest.url, request.url)
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "X-Member"), "m1")
        XCTAssertEqual(urlRequest.httpBody, Data("{}".utf8))
        XCTAssertEqual(urlRequest.timeoutInterval, 20)
        XCTAssertEqual(urlRequest.cachePolicy, .reloadIgnoringLocalCacheData)
    }

    func testDefaultSessionCarriesTheAPITimeoutBecauseLinuxIgnoresTheOneOnTheRequest() {
        XCTAssertEqual(URLSessionTransport().session.configuration.timeoutIntervalForRequest, HTTPAPIClient.timeout)
    }
}
