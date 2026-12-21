/// Whole-number arithmetic that cannot stop the app.
///
/// Times and counts in a log are read from disk, from the partner's phone and from imported
/// files, so they can be any number at all. Swift's `+`, `-` and `*` crash when a result does
/// not fit; these answer the nearest number that fits instead.
extension Int {
    /// The sum, or the largest or smallest whole number when the sum does not fit.
    func addingClamped(_ other: Int) -> Int {
        let (sum, overflowed) = addingReportingOverflow(other)
        guard overflowed else { return sum }
        return other > 0 ? .max : .min
    }

    /// The difference, or the largest or smallest whole number when the difference does not fit.
    func subtractingClamped(_ other: Int) -> Int {
        let (difference, overflowed) = subtractingReportingOverflow(other)
        guard overflowed else { return difference }
        return other < 0 ? .max : .min
    }

    /// The product, or the largest or smallest whole number when the product does not fit.
    func multipliedClamped(by other: Int) -> Int {
        let (product, overflowed) = multipliedReportingOverflow(by: other)
        guard overflowed else { return product }
        return (self < 0) == (other < 0) ? .max : .min
    }
}
