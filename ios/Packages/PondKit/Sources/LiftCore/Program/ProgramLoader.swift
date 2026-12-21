import Foundation

extension Program {
    /// The program bundled with the app, in one variant.
    ///
    /// The two variants are separate files so that only the one in use is read (about 95 KB each).
    /// Throws a `ProgramError` when the file is missing or is not the whole program.
    public static func bundled(_ variant: Variant) throws -> Program {
        try Program(json: bundledJSON(variant), expecting: variant)
    }

    /// The bytes of the bundled file of a variant.
    static func bundledJSON(_ variant: Variant) throws -> Data {
        let name = "program-\(variant.rawValue)"
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw ProgramError.missingResource(name + ".json")
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw ProgramError.unreadable(String(describing: error))
        }
    }

    /// Reads and checks a program file. Throws a `ProgramError` unless it is the whole program of that variant.
    public init(json: Data, expecting variant: Variant) throws {
        do {
            self = try JSONDecoder().decode(Program.self, from: json)
        } catch {
            throw ProgramError.unreadable(String(describing: error))
        }
        try validate(expecting: variant)
    }
}
