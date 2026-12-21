/// The `"v"` every stored value carries.
///
/// A change that an older build would misread bumps `v`. A build that meets a `v` it does not
/// know must treat the record as present but unreadable, and never write over it.
enum RecordVersion {
    /// Reads `v` and refuses the value unless it is the version this build knows.
    static func require<Key: CodingKey>(
        _ supported: Int, in container: KeyedDecodingContainer<Key>, forKey key: Key
    ) throws {
        let found = try container.decode(Int.self, forKey: key)
        guard found == supported else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: container,
                debugDescription: "This build reads version \(supported) of this record, not version \(found)."
            )
        }
    }
}
