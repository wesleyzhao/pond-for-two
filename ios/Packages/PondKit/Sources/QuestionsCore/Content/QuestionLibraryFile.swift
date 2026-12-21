import Foundation

/// The JSON shape of a question file, before anything in it is believed.
///
/// Every field that could be wrong in a way worth naming is decoded loosely (a kind is any
/// string, options may be missing) so that `QuestionLibrary` can say which question is at
/// fault instead of failing with a decoder's path.
struct QuestionLibraryFile: Decodable {
    struct Pack: Decodable {
        var id: String
        var title: String
        var blurb: String
        var questions: [Entry]
    }

    struct Entry: Decodable {
        var id: String
        var kind: String
        var text: String
        var options: [String]?
        var depth: Int
    }

    var version: Int
    var packs: [Pack]

    /// Reads the JSON shape, or says in words why the bytes do not have it.
    static func decode(_ data: Data) throws -> QuestionLibraryFile {
        do {
            return try JSONDecoder().decode(QuestionLibraryFile.self, from: data)
        } catch let error as DecodingError {
            throw QuestionLibraryError.unreadable(describe(error))
        } catch {
            throw QuestionLibraryError.unreadable(String(describing: error))
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, let context):
            return "\"\(key.stringValue)\" is missing at \(path(context))."
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            return "\(context.debugDescription) At \(path(context))."
        @unknown default:
            return String(describing: error)
        }
    }

    private static func path(_ context: DecodingError.Context) -> String {
        let names = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }
        return names.isEmpty ? "the top level" : names.joined(separator: ".")
    }
}
