import Foundation

/// Any JSON, held as data. A record's value is kept in this form on the phone, so that fields a
/// newer build wrote survive a round trip through an older one (docs/RECORDS.md, section 7.8).
///
/// Two values are equal when they are equal as JSON data: objects with the same keys in any
/// order, arrays in order, numbers by their numeric value, so `1` equals `1.0`, and strings and
/// keys by their code points, so "é" written as one code point does not equal "e" followed by
/// a combining accent, although a Swift `String` calls those equal. This is the equality the
/// server uses to decide that a put changes nothing (section 1.4).
public enum JSONValue: Sendable {
    /// JSON `null`.
    case null
    /// `true` or `false`.
    case bool(Bool)
    /// A number written without a fraction or exponent that fits 64 bits.
    case int(Int)
    /// Any other number. A number too large for a double (`1e999`) is read as infinity, as
    /// JavaScript reads it, and is written back as `null`.
    case double(Double)
    /// A string. Its code points are kept as they came: nothing is normalized.
    case string(String)
    /// An array, in order.
    case array([JSONValue])
    /// An object. Of two keys that Swift's `String` calls equal (two spellings of one
    /// character) it can hold only one; the contract's keys and Pond's own values never differ
    /// that way.
    case object([String: JSONValue])
}

// MARK: Reading parts

extension JSONValue {
    /// The member `key` when this is an object that has it.
    public subscript(key: String) -> JSONValue? {
        if case .object(let members) = self { return members[key] }
        return nil
    }

    /// The members, when this is an object.
    public var objectValue: [String: JSONValue]? {
        if case .object(let members) = self { return members }
        return nil
    }

    /// The elements, when this is an array.
    public var arrayValue: [JSONValue]? {
        if case .array(let elements) = self { return elements }
        return nil
    }

    /// The text, when this is a string.
    public var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    /// The flag, when this is `true` or `false`.
    public var boolValue: Bool? {
        if case .bool(let flag) = self { return flag }
        return nil
    }

    /// The number as an integer, when it has no fraction and fits: `7` and `7.0` both give 7.
    public var intValue: Int? {
        switch self {
        case .int(let number): return number
        case .double(let number): return Int(exactly: number)
        default: return nil
        }
    }

    /// The number as a double. Nil for anything that is not a number.
    public var doubleValue: Double? {
        switch self {
        case .int(let number): return Double(number)
        case .double(let number): return number
        default: return nil
        }
    }

    /// True for JSON `null`.
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// How deep objects and arrays nest, counting this value as level 1 when it is one of them:
    /// `{"a":{"b":1}}` is 2, `{"a":[]}` is 2, a string is 0.
    public var depth: Int {
        switch self {
        case .array(let elements): return 1 + (elements.map(\.depth).max() ?? 0)
        case .object(let members): return 1 + (members.values.map(\.depth).max() ?? 0)
        default: return 0
        }
    }

    /// Whether `text` is a string somewhere inside this value, at any depth. Object keys do not
    /// count. This is how a media id is looked for in a record's value.
    public func mentions(_ text: String) -> Bool {
        switch self {
        case .string(let own): return JSONValue.sameText(own, text)
        case .array(let elements): return elements.contains { $0.mentions(text) }
        case .object(let members): return members.values.contains { $0.mentions(text) }
        default: return false
        }
    }

    /// Whether any string or object key, at any depth, satisfies `predicate`.
    func anyText(_ predicate: (String) -> Bool) -> Bool {
        switch self {
        case .string(let text): return predicate(text)
        case .array(let elements): return elements.contains { $0.anyText(predicate) }
        case .object(let members): return members.contains { predicate($0.key) || $0.value.anyText(predicate) }
        default: return false
        }
    }
}

// MARK: Equality

extension JSONValue: Hashable {
    /// Equality as JSON data: see the type's own comment.
    public static func == (lhs: JSONValue, rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.int(let a), .int(let b)): return a == b
        case (.double(let a), .double(let b)): return a == b
        case (.int(let a), .double(let b)), (.double(let b), .int(let a)): return Int(exactly: b) == a
        case (.string(let a), .string(let b)): return sameText(a, b)
        case (.array(let a), .array(let b)): return a == b
        case (.object(let a), .object(let b)):
            // A dictionary finds a key by Swift's string equality, which is looser: the key it
            // finds is then compared code point by code point.
            guard a.count == b.count else { return false }
            return a.allSatisfy { key, value in
                guard let index = b.index(forKey: key) else { return false }
                return sameText(b[index].key, key) && b[index].value == value
            }
        default: return false
        }
    }

    /// Whether two strings are the same code points in the same order. `==` on `String` is
    /// true for more: it also holds for two spellings of one character.
    static func sameText(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }

    /// Equal values hash alike: `1` and `1.0`, and objects whatever the order of their keys.
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .null: hasher.combine(0)
        case .bool(let flag): hasher.combine(flag)
        // Numbers that are equal must hash alike, whichever way they are spelled.
        case .int(let number): hasher.combine(Double(number))
        case .double(let number): hasher.combine(number)
        case .string(let text): hasher.combine(text)
        case .array(let elements): hasher.combine(elements)
        case .object(let members): hasher.combine(members)
        }
    }
}

// MARK: Literals

extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    /// `nil` is JSON `null`.
    public init(nilLiteral: ()) { self = .null }
    /// `true` and `false`.
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    /// A whole number.
    public init(integerLiteral value: Int) { self = .int(value) }
    /// A number with a fraction.
    public init(floatLiteral value: Double) { self = .double(value) }
    /// A string.
    public init(stringLiteral value: String) { self = .string(value) }
    /// An array.
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    /// A key written twice keeps its last value, as in JSON.
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}

// MARK: Writing

extension JSONValue {
    /// The value as compact JSON, the way JavaScript's `JSON.stringify` writes it: no white
    /// space; strings escape only `"`, `\` and the characters below U+0020; a number with no
    /// fraction is written as an integer. Object keys are sorted, so the same value always gives
    /// the same bytes.
    public func compact() -> Data {
        var bytes: [UInt8] = []
        write(into: &bytes)
        return Data(bytes)
    }

    /// `compact()` as text.
    public var compactString: String {
        var bytes: [UInt8] = []
        write(into: &bytes)
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The length of `compact()` in bytes: the size the 65,536-byte limit on a value is about
    /// (section 1.4).
    public var compactByteCount: Int {
        var bytes: [UInt8] = []
        write(into: &bytes)
        return bytes.count
    }

    private func write(into bytes: inout [UInt8]) {
        switch self {
        case .null:
            bytes.append(contentsOf: Array("null".utf8))
        case .bool(let flag):
            bytes.append(contentsOf: Array((flag ? "true" : "false").utf8))
        case .int(let number):
            bytes.append(contentsOf: Array(String(number).utf8))
        case .double(let number):
            bytes.append(contentsOf: Array(JSONValue.spell(number).utf8))
        case .string(let text):
            JSONValue.write(text, into: &bytes)
        case .array(let elements):
            bytes.append(UInt8(ascii: "["))
            for (index, element) in elements.enumerated() {
                if index > 0 { bytes.append(UInt8(ascii: ",")) }
                element.write(into: &bytes)
            }
            bytes.append(UInt8(ascii: "]"))
        case .object(let members):
            bytes.append(UInt8(ascii: "{"))
            for (index, key) in members.keys.sorted().enumerated() {
                if index > 0 { bytes.append(UInt8(ascii: ",")) }
                JSONValue.write(key, into: &bytes)
                bytes.append(UInt8(ascii: ":"))
                members[key]?.write(into: &bytes)
            }
            bytes.append(UInt8(ascii: "}"))
        }
    }

    /// A number as JavaScript's `Number::toString` writes it: the shortest digits that read back
    /// the same, plain decimals from 1e-6 up to 1e21, an exponent outside that.
    static func spell(_ number: Double) -> String {
        guard number.isFinite else { return "null" }
        if number == 0 { return "0" }
        // Swift's description has the same shortest digits; only where the point goes differs.
        let parts = "\(abs(number))".split(separator: "e")
        let mantissa = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        var digits = Array(mantissa.joined().utf8)
        // `point` is where the decimal point sits, counted from the first digit.
        var point = mantissa[0].count + (parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
        while digits.count > 1, digits.first == UInt8(ascii: "0") {
            digits.removeFirst()
            point -= 1
        }
        while digits.count > 1, digits.last == UInt8(ascii: "0") { digits.removeLast() }
        let count = digits.count
        let text = String(decoding: digits, as: UTF8.self)
        let sign = number < 0 ? "-" : ""
        if count <= point, point <= 21 { return sign + text + String(repeating: "0", count: point - count) }
        if point > 0, point <= 21 { return sign + text.prefix(point) + "." + text.dropFirst(point) }
        if point > -6, point <= 0 { return sign + "0." + String(repeating: "0", count: -point) + text }
        let exponent = point - 1
        let tail = (exponent < 0 ? "e-" : "e+") + String(abs(exponent))
        return sign + (count == 1 ? text : text.prefix(1) + "." + text.dropFirst(1)) + tail
    }

    private static let hex = Array("0123456789abcdef".utf8)

    private static func write(_ text: String, into bytes: inout [UInt8]) {
        bytes.append(UInt8(ascii: "\""))
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "\""): bytes.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "\"")])
            case UInt8(ascii: "\\"): bytes.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "\\")])
            case 0x08: bytes.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "b")])
            case 0x0C: bytes.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "f")])
            case 0x0A: bytes.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "n")])
            case 0x0D: bytes.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "r")])
            case 0x09: bytes.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "t")])
            case 0..<0x20:
                bytes.append(contentsOf: [UInt8(ascii: "\\"), UInt8(ascii: "u"), UInt8(ascii: "0"), UInt8(ascii: "0")])
                bytes.append(hex[Int(byte >> 4)])
                bytes.append(hex[Int(byte & 0x0F)])
            default: bytes.append(byte)
            }
        }
        bytes.append(UInt8(ascii: "\""))
    }
}

// MARK: Parsing

extension JSONValue {
    /// Why some bytes are not JSON this type can hold.
    public struct ParseError: Error, Hashable, Sendable, CustomStringConvertible {
        /// What was wrong.
        public let message: String
        /// The byte the problem was found at.
        public let offset: Int
        /// The message with the place.
        public var description: String { "\(message) at byte \(offset)" }
    }

    /// Reads one JSON document. Stricter than JavaScript in one place only: an escaped surrogate
    /// that is not half of a pair (`"\ud800"`) is an error, because a Swift string cannot hold
    /// one. When an object names a key twice the last one is kept.
    public init(parsing data: Data) throws {
        var parser = Parser(bytes: [UInt8](data))
        self = try parser.document()
    }

    /// Reads JSON text.
    public init(parsing text: String) throws {
        try self.init(parsing: Data(text.utf8))
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0
        /// Deeper than this is refused instead of risking the stack; the contract allows 32.
        static let maxDepth = 512

        func fail(_ message: String) -> ParseError { ParseError(message: message, offset: index) }

        mutating func document() throws -> JSONValue {
            let value = try value(depth: 0)
            skipSpace()
            guard index == bytes.count else { throw fail("Unexpected text after the value") }
            return value
        }

        mutating func skipSpace() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
        }

        mutating func value(depth: Int) throws -> JSONValue {
            skipSpace()
            guard index < bytes.count else { throw fail("Unexpected end") }
            switch bytes[index] {
            case UInt8(ascii: "{"): return try object(depth: depth + 1)
            case UInt8(ascii: "["): return try array(depth: depth + 1)
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): try literal("true"); return .bool(true)
            case UInt8(ascii: "f"): try literal("false"); return .bool(false)
            case UInt8(ascii: "n"): try literal("null"); return .null
            default: return try number()
            }
        }

        mutating func literal(_ word: String) throws {
            let expected = Array(word.utf8)
            guard index + expected.count <= bytes.count, Array(bytes[index..<index + expected.count]) == expected
            else { throw fail("Unexpected character") }
            index += expected.count
        }

        mutating func object(depth: Int) throws -> JSONValue {
            guard depth <= Parser.maxDepth else { throw fail("Nested too deeply") }
            index += 1
            var members: [String: JSONValue] = [:]
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1; return .object(members) }
            while true {
                skipSpace()
                guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw fail("Expected a key") }
                let key = try string()
                skipSpace()
                guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw fail("Expected ':'") }
                index += 1
                members[key] = try value(depth: depth)
                skipSpace()
                guard index < bytes.count else { throw fail("Unexpected end") }
                if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                if bytes[index] == UInt8(ascii: "}") { index += 1; return .object(members) }
                throw fail("Expected ',' or '}'")
            }
        }

        mutating func array(depth: Int) throws -> JSONValue {
            guard depth <= Parser.maxDepth else { throw fail("Nested too deeply") }
            index += 1
            var elements: [JSONValue] = []
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "]") { index += 1; return .array(elements) }
            while true {
                elements.append(try value(depth: depth))
                skipSpace()
                guard index < bytes.count else { throw fail("Unexpected end") }
                if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                if bytes[index] == UInt8(ascii: "]") { index += 1; return .array(elements) }
                throw fail("Expected ',' or ']'")
            }
        }

        mutating func number() throws -> JSONValue {
            let start = index
            var whole = true
            if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
            let digits = index
            while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
            guard index > digits else { throw fail("Unexpected character") }
            if index - digits > 1, bytes[digits] == UInt8(ascii: "0") { throw fail("A number cannot start with 0") }
            if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
                whole = false
                index += 1
                let fraction = index
                while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
                guard index > fraction else { throw fail("Expected digits after '.'") }
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
                whole = false
                index += 1
                if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
                let exponent = index
                while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
                guard index > exponent else { throw fail("Expected digits in the exponent") }
            }
            let text = String(decoding: bytes[start..<index], as: UTF8.self)
            if whole, let number = Int(text) { return .int(number) }
            guard let number = Double(text) else { throw fail("Not a number") }
            return .double(number)
        }

        mutating func string() throws -> String {
            index += 1
            var scalars = String.UnicodeScalarView()
            var run = index
            func flush(_ parser: Parser, to end: Int, into scalars: inout String.UnicodeScalarView) throws {
                guard end > run else { return }
                guard let text = String(bytes: parser.bytes[run..<end], encoding: .utf8) else {
                    throw ParseError(message: "Not UTF-8", offset: run)
                }
                scalars.append(contentsOf: text.unicodeScalars)
            }
            while true {
                guard index < bytes.count else { throw fail("Unterminated string") }
                let byte = bytes[index]
                if byte == UInt8(ascii: "\"") {
                    try flush(self, to: index, into: &scalars)
                    index += 1
                    return String(scalars)
                }
                if byte < 0x20 { throw fail("A control character must be escaped") }
                guard byte == UInt8(ascii: "\\") else { index += 1; continue }
                try flush(self, to: index, into: &scalars)
                index += 1
                guard index < bytes.count else { throw fail("Unterminated string") }
                let escape = bytes[index]
                index += 1
                switch escape {
                case UInt8(ascii: "\""): scalars.append("\"")
                case UInt8(ascii: "\\"): scalars.append("\\")
                case UInt8(ascii: "/"): scalars.append("/")
                case UInt8(ascii: "b"): scalars.append("\u{08}")
                case UInt8(ascii: "f"): scalars.append("\u{0C}")
                case UInt8(ascii: "n"): scalars.append("\n")
                case UInt8(ascii: "r"): scalars.append("\r")
                case UInt8(ascii: "t"): scalars.append("\t")
                case UInt8(ascii: "u"):
                    let first = try hex4()
                    if (0xD800...0xDBFF).contains(first) {
                        guard index + 1 < bytes.count, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u")
                        else { throw fail("A surrogate without its pair") }
                        index += 2
                        let second = try hex4()
                        guard (0xDC00...0xDFFF).contains(second) else { throw fail("A surrogate without its pair") }
                        let code = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                        guard let scalar = Unicode.Scalar(code) else { throw fail("Not a character") }
                        scalars.append(scalar)
                    } else {
                        guard let scalar = Unicode.Scalar(first) else { throw fail("A surrogate without its pair") }
                        scalars.append(scalar)
                    }
                default:
                    index -= 1
                    throw fail("Unknown escape")
                }
                run = index
            }
        }

        mutating func hex4() throws -> UInt32 {
            guard index + 4 <= bytes.count else { throw fail("Unterminated escape") }
            var code: UInt32 = 0
            for _ in 0..<4 {
                let byte = bytes[index]
                let digit: UInt32
                switch byte {
                case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = UInt32(byte - UInt8(ascii: "0"))
                case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = UInt32(byte - UInt8(ascii: "a")) + 10
                case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = UInt32(byte - UInt8(ascii: "A")) + 10
                default: throw fail("Not a hex digit")
                }
                code = code << 4 | digit
                index += 1
            }
            return code
        }
    }
}

// MARK: Codable

extension JSONValue: Codable {
    /// Reads any JSON, so that a typed reply can carry a value this build does not model.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let flag = try? container.decode(Bool.self) {
            self = .bool(flag)
        } else if let number = try? container.decode(Int.self) {
            self = .int(number)
        } else if let number = try? container.decode(Double.self) {
            self = .double(number)
        } else if let text = try? container.decode(String.self) {
            self = .string(text)
        } else if let elements = try? container.decode([JSONValue].self) {
            self = .array(elements)
        } else if let members = try? container.decode([String: JSONValue].self) {
            self = .object(members)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not JSON")
        }
    }

    /// Writes the value as the JSON it is.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let flag): try container.encode(flag)
        case .int(let number): try container.encode(number)
        case .double(let number):
            // JSON has no infinity; JavaScript writes null for one.
            if number.isFinite { try container.encode(number) } else { try container.encodeNil() }
        case .string(let text): try container.encode(text)
        case .array(let elements): try container.encode(elements)
        case .object(let members): try container.encode(members)
        }
    }

    /// What `value` encodes to, as JSON data.
    public init<Value: Encodable>(encoding value: Value) throws {
        try self.init(parsing: try JSONEncoder().encode(value))
    }

    /// Reads a typed value out of this JSON. Fields the type does not know are ignored.
    public func decode<Value: Decodable>(_ type: Value.Type = Value.self) throws -> Value {
        try JSONDecoder().decode(Value.self, from: compact())
    }
}
