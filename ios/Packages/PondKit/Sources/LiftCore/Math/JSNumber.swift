/// The number rules of the web app's JavaScript, kept so that Paddle's arithmetic gives the
/// numbers people already see in the web app.
enum JSNumber {
    /// The number text starts with, read as `parseFloat` reads it: leading spaces, a sign, digits,
    /// a decimal point, an exponent. "135 lb" is 135; "abc" is nil.
    ///
    /// Unlike `parseFloat`, values that are not finite ("Infinity", "1e999") are nil: no weight is infinite.
    static func parseFloat(_ text: String) -> Double? {
        var rest = text.drop(while: \.isWhitespace)
        let sign = rest.first == "-" ? "-" : ""
        if rest.first == "+" || rest.first == "-" { rest = rest.dropFirst() }
        let whole = rest.prefix(while: \.isASCIIDigit)
        rest = rest.dropFirst(whole.count)
        var fraction = Substring()
        if rest.first == "." {
            fraction = rest.dropFirst().prefix(while: \.isASCIIDigit)
            rest = rest.dropFirst(1 + fraction.count)
        }
        guard !whole.isEmpty || !fraction.isEmpty else { return nil }
        var exponent = "0"
        if rest.first == "e" || rest.first == "E" {
            rest = rest.dropFirst()
            let exponentSign = rest.first == "-" ? "-" : ""
            if rest.first == "+" || rest.first == "-" { rest = rest.dropFirst() }
            let digits = rest.prefix(while: \.isASCIIDigit)
            if !digits.isEmpty { exponent = exponentSign + digits }
        }
        guard let value = Double("\(sign)\(whole.isEmpty ? "0" : whole).\(fraction.isEmpty ? "0" : fraction)e\(exponent)"),
              value.isFinite else { return nil }
        return value
    }

    /// The whole number text starts with, read as `parseInt` reads it: leading spaces, a sign,
    /// digits, or hexadecimal digits after "0x". Nil when there are none.
    ///
    /// Unlike `parseInt`, a number too large to be finite (400 digits, say) is nil: nobody does
    /// infinitely many reps, and a sum that meets both infinities is no number at all.
    static func parseInt(_ text: String) -> Double? {
        var rest = text.drop(while: \.isWhitespace)
        let sign: Double = rest.first == "-" ? -1 : 1
        if rest.first == "+" || rest.first == "-" { rest = rest.dropFirst() }
        let size: Double?
        if rest.hasPrefix("0x") || rest.hasPrefix("0X") {
            let digits = rest.dropFirst(2).prefix { $0.isASCII && $0.isHexDigit }
            size = digits.isEmpty ? nil : digits.reduce(0.0) { $0 * 16 + Double($1.hexDigitValue ?? 0) }
        } else {
            let digits = rest.prefix(while: \.isASCIIDigit)
            size = digits.isEmpty ? nil : Double(String(digits))
        }
        guard let size, size.isFinite else { return nil }
        return sign * size
    }

    /// Rounds to the nearest whole number, halves upward, as `Math.round` does (2.5 gives 3, -2.5 gives -2).
    static func round(_ value: Double) -> Double {
        let floor = value.rounded(.down)
        return value - floor >= 0.5 ? floor + 1 : floor
    }

    /// A number as JavaScript prints it: "135", "132.5", with no trailing ".0".
    ///
    /// Matches for the sizes real weights, percents and counts have. Two ranges are printed
    /// differently from JavaScript: a whole number from 1e15 up to 1e21 ("5e+20" where the page
    /// prints "500000000000000000000"), and a fraction below 0.0001 ("1e-05" where the page prints
    /// "0.00001"). Nothing a person lifts is in either range, but a typed number can be: a max
    /// typed as 1e21 gives targets in the first. Only the printed text differs then; the number
    /// is the same.
    static func text(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return "\(value)"
    }
}
