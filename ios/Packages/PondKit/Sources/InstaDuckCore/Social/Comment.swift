import Foundation
import PondCore

/// A comment on one photo. The id is a UUID made on the device, so posting is idempotent.
public struct Comment: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let photo: PhotoKey
    public let author: MemberID
    public let text: String
    public let createdAt: Date

    public init(id: String, photo: PhotoKey, author: MemberID, text: String, createdAt: Date) {
        // Postgres hands uuids back in lowercase while Apple's UUID prints uppercase; without one
        // spelling the same comment would show up twice after the next pull.
        self.id = id.lowercased()
        self.photo = photo
        self.author = author
        self.text = text
        self.createdAt = createdAt
    }
}
