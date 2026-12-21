import Foundation
import XCTest
@testable import InstaDuckCore
import PondCore

/// Answers requests from a closure and remembers them, so tests run without a network.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (HTTPRequest) async throws -> HTTPResponse

    static let base = URL(string: "https://api.example.test")!

    private let lock = NSLock()
    private var recorded: [HTTPRequest] = []
    private let handler: Handler

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        record(request)
        return try await handler(request)
    }

    private func record(_ request: HTTPRequest) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
    }

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    /// "METHOD /path?query" for every request so far, exactly as sent on the wire.
    var calls: [String] {
        requests.map { "\($0.method) \($0.url.absoluteString.dropFirst(Self.base.absoluteString.count))" }
    }
}

extension HTTPResponse {
    static func json(_ body: String, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(status: status, headers: headers, body: Data(body.utf8))
    }

    static func failure(_ status: Int, code: String = "nope", message: String = "Nope.") -> HTTPResponse {
        .json(#"{"error":{"code":"\#(code)","message":"\#(message)"}}"#, status: status)
    }
}

extension HTTPResponse {
    /// What the host answers when the request never reaches the API: a status and its own page.
    static func hostPage(_ status: Int) -> HTTPResponse {
        HTTPResponse(status: status, body: Data("<html>\(status)</html>".utf8))
    }
}

extension HTTPRequest {
    var isSocialPull: Bool { method == "GET" && url.path == "/v1/social" }

    /// The cursor a social pull asks from.
    var since: Int? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "since" }?.value.flatMap { Int($0) }
    }

    func jsonBody(file: StaticString = #filePath, line: UInt = #line) throws -> NSDictionary {
        let data = try XCTUnwrap(body, "request has no body", file: file, line: line)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary, file: file, line: line)
    }
}

/// A value a test changes while the code under test reads it from another thread.
final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            stored = newValue
        }
    }
}

/// Holds requests back until the test opens it, and tells the test when one is waiting.
actor Gate {
    private var isOpen = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrived = false
    private var watchers: [CheckedContinuation<Void, Never>] = []

    func pass() async {
        arrived = true
        watchers.forEach { $0.resume() }
        watchers = []
        guard !isOpen else { return }
        await withCheckedContinuation { held.append($0) }
    }

    func firstArrival() async {
        guard !arrived else { return }
        await withCheckedContinuation { watchers.append($0) }
    }

    func open() {
        isOpen = true
        held.forEach { $0.resume() }
        held = []
    }
}

func assertThrows<T: Sendable>(
    _ expected: APIError, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> T
) async {
    do {
        _ = try await body()
        XCTFail("expected \(expected), but nothing was thrown", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? APIError, expected, file: file, line: line)
    }
}
