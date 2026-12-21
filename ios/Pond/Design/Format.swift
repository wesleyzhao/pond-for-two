import Foundation
import SwiftUI

/// How dates and counts read across the app.
enum Format {
    /// Next to a comment or an activity row: "now", "5m", "3h", "2d", "6w".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        switch elapsed {
        case ..<60: return "now"
        case ..<3600: return "\(Int(elapsed / 60))m"
        case ..<86_400: return "\(Int(elapsed / 3600))h"
        case ..<(7 * 86_400): return "\(Int(elapsed / 86_400))d"
        default: return "\(Int(elapsed / (7 * 86_400)))w"
        }
    }

    static func plural(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    static func count(_ value: Int) -> String {
        value.formatted(.number)
    }

    /// "Theo & Iris" is "TI": the first letters of the first two words that start with one.
    static func initials(_ name: String) -> String {
        String(name.split(separator: " ").compactMap(\.first).filter(\.isLetter).prefix(2))
    }
}

extension AttributedString {
    /// "**handle** rest of the line", the shape of captions, comments and like lines.
    /// `size` is in points; pass one from `TextSize.scaled` so the line follows the text size setting.
    static func line(bold: String, _ rest: String, size: CGFloat = 14) -> AttributedString {
        var name = AttributedString(bold)
        name.font = .system(size: size, weight: .semibold)
        var text = AttributedString(rest.isEmpty ? "" : " " + rest)
        text.font = .system(size: size)
        return name + text
    }

    /// Alternating regular and semibold runs: `("Liked by ", false), ("juno", true)`.
    static func runs(_ runs: [(String, Bool)], size: CGFloat = 14) -> AttributedString {
        runs.reduce(into: AttributedString()) { result, run in
            var part = AttributedString(run.0)
            part.font = .system(size: size, weight: run.1 ? .semibold : .regular)
            result += part
        }
    }
}
