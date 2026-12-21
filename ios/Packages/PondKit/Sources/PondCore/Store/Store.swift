import Foundation

/// File-backed JSON persistence: one file per document inside one directory.
///
/// Reading never fails. A missing file is `nil`, and so is a file that cannot be decoded,
/// which is first moved aside (`<name>.corrupt.json`) so it cannot break the next launch too.
public struct Store: Sendable {
    /// Names a document and fixes the type stored in it.
    public struct Document<Value: Codable>: Sendable {
        public let name: String

        public init(name: String) {
            self.name = name
        }
    }

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func load<Value>(_ document: Document<Value>) -> Value? {
        let file = url(document.name)
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            let aside = url(document.name + ".corrupt")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            return nil
        }
    }

    /// Replaces the document atomically: a crash mid-write leaves the previous version intact.
    public func save<Value>(_ value: Value, to document: Document<Value>) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url(document.name), options: .atomic)
    }

    public func remove<Value>(_ document: Document<Value>) throws {
        let file = url(document.name)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    /// Removes what `load` moved aside of a document it could not read, if there is any.
    public func removeCopySetAside<Value>(of document: Document<Value>) throws {
        let aside = url(document.name + ".corrupt")
        guard FileManager.default.fileExists(atPath: aside.path) else { return }
        try FileManager.default.removeItem(at: aside)
    }

    private func url(_ name: String) -> URL {
        directory.appendingPathComponent(name + ".json")
    }
}

extension Store {
    /// A space this phone holds the invite for, before anyone has said who is holding the phone.
    /// Kept on disk because the invite may exist nowhere else: closing the app on that question
    /// must not lose the space.
    public struct PendingJoin: Hashable, Codable, Sendable {
        public let invite: Invite
        public let space: Space

        public init(invite: Invite, space: Space) {
            self.invite = invite
            self.space = space
        }
    }
}

extension Store.Document where Value == Space {
    /// The space as last fetched, so names and avatars are there offline.
    public static var space: Self { Self(name: "space") }
}

extension Store.Document where Value == Session {
    public static var session: Self { Self(name: "session") }
}

extension Store.Document where Value == Store.PendingJoin {
    public static var pendingJoin: Self { Self(name: "pending-join") }
}
