import Foundation

/// Finds numbers a web app document cannot hold.
///
/// Every number the web app stores is whole: a time, a count or a position. Weights and reps
/// are text.
enum WholeNumbers {
    /// Where the first number that is not whole, or is too large to count with, sits in JSON
    /// text: "sessions.w0d0.ex.p1.sets.[0].pi". Fields are searched in alphabetical order.
    /// Nil when every number is whole or the text is not JSON.
    static func firstNotWhole(in json: Data) -> String? {
        guard let value = try? JSONSerialization.jsonObject(with: json, options: [.fragmentsAllowed]) else { return nil }
        return path(toNumberNotWholeIn: value)?.joined(separator: ".")
    }

    private static func path(toNumberNotWholeIn value: Any) -> [String]? {
        if let object = value as? [String: Any] {
            for key in object.keys.sorted() {
                if let rest = object[key].flatMap(path(toNumberNotWholeIn:)) { return [key] + rest }
            }
        } else if let array = value as? [Any] {
            for (index, element) in array.enumerated() {
                if let rest = path(toNumberNotWholeIn: element) { return ["[\(index)]"] + rest }
            }
        } else if value is NSNumber, (value as? Int) == nil {
            return []
        }
        return nil
    }
}
