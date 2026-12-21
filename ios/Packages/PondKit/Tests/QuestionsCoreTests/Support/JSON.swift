import Foundation
import XCTest

/// Reads a value from JSON text, as a phone reads a record that came from the server.
func decoded<Value: Decodable>(_ type: Value.Type = Value.self, from json: String) throws -> Value {
    try JSONDecoder().decode(Value.self, from: Data(json.utf8))
}

/// The JSON object a value is stored as, for comparing with what the design says is stored.
func stored<Value: Encodable>(_ value: Value) throws -> NSDictionary {
    let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    return try XCTUnwrap(object as? NSDictionary)
}

/// Asserts that reading `json` as `type` is refused, and that the refusal is a decoding error
/// (which the records layer shows as "cannot be read") and not a crash or another error.
func assertRefused<Value: Decodable>(
    _ type: Value.Type, _ json: String, file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertThrowsError(try decoded(type, from: json), json, file: file, line: line) { error in
        XCTAssertTrue(error is DecodingError, "\(error)", file: file, line: line)
    }
}

/// Asserts that `value`, written as the record value it is stored as, holds no U+0000: not as
/// a byte and not as the escape JSON writes for it. The server refuses a value that has one.
func assertStorable<Value: Encodable>(_ value: Value, file: StaticString = #filePath, line: UInt = #line) throws {
    let json = try JSONEncoder().encode(value)
    XCTAssertFalse(json.contains(0), "a zero byte", file: file, line: line)
    XCTAssertFalse(String(decoding: json, as: UTF8.self).contains(#"\u0000"#), "an escaped U+0000", file: file, line: line)
}
