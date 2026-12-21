/// A source of ids that never repeats: "n1", "n2", and so on.
final class IDs {
    private var last = 0

    func next() -> String {
        last += 1
        return "n\(last)"
    }
}
