import XCTest
import QuestionsCore

/// Checks the question file that ships in the build, not the code that reads it.
final class BundledContentTests: XCTestCase {
    func testTheBundledFileLoads() throws {
        let library = try QuestionLibrary.bundled()
        XCTAssertEqual(library.questionCount, 387)
        XCTAssertEqual(library.packs.flatMap(\.questions).count, 387)
    }

    func testEachPackHoldsTheNumberOfQuestionsThePlanStates() throws {
        let counts = try QuestionLibrary.bundled().packs.map { "\($0.id) \($0.questions.count)" }
        XCTAssertEqual(counts, [
            "warmup 42", "memory 44", "dreams 42", "daily 41", "deep 43", "thanks 43", "play 47", "forever 43", "spark 42",
        ])
    }

    func testSixtyNineQuestionsArePicks() throws {
        let questions = try QuestionLibrary.bundled().packs.flatMap(\.questions)
        XCTAssertEqual(questions.filter { $0.kind == .pick }.count, 69)
    }

    func testNoTwoQuestionsHaveTheSameTextOnceCaseAndPunctuationAreIgnored() throws {
        var idByText: [String: String] = [:]
        for question in try QuestionLibrary.bundled().packs.flatMap(\.questions) {
            let normalized = String(question.text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " })
                .split(separator: " ").joined(separator: " ")
            XCTAssertFalse(normalized.isEmpty, question.id)
            if let other = idByText.updateValue(question.id, forKey: normalized) {
                XCTFail("\(other) and \(question.id) ask the same thing: \(question.text)")
            }
        }
    }

    func testIDsAreThePackIDAndThePositionSoAppendingNeverRenumbers() throws {
        for pack in try QuestionLibrary.bundled().packs {
            for (index, question) in pack.questions.enumerated() {
                XCTAssertEqual(question.id, pack.id + "-" + String(format: "%03d", index + 1))
            }
        }
    }

    /// The file is built from `docs/design/content/questions.src.txt`. This reads that source
    /// with the build script's rules and compares, so a change to one without the other fails.
    /// A checkout that carries only `ios/` has no source to compare with, and skips.
    func testTheBundledFileSaysWhatTheSourceSays() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/design/content/questions.src.txt")
        guard let text = try? String(contentsOf: source, encoding: .utf8) else {
            throw XCTSkip("no question source at \(source.path)")
        }
        XCTAssertEqual(try QuestionLibrary.bundled().packs, try packs(fromSource: text))
    }

    /// The rules of `build_questions.py`: `# id | title | blurb` starts a pack; `o2 text` is an
    /// open question of depth 2; `p1 text | A | B` is a pick; ids count up within a pack.
    private func packs(fromSource text: String) throws -> [QuestionPack] {
        struct Malformed: Error { let line: String }
        var packs: [(id: String, title: String, blurb: String, questions: [Question])] = []
        for line in text.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            if line.hasPrefix("# ") {
                let fields = line.dropFirst(2).components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespaces) }
                guard fields.count == 3 else { throw Malformed(line: line) }
                packs.append((fields[0], fields[1], fields[2], []))
                continue
            }
            let tag = line.prefix(2)
            let fields = line.dropFirst(3).components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespaces) }
            guard !packs.isEmpty, let depth = Int(tag.suffix(1)), tag.hasPrefix("o") || tag.hasPrefix("p") else {
                throw Malformed(line: line)
            }
            let pack = packs.count - 1
            packs[pack].questions.append(Question(
                id: packs[pack].id + "-" + String(format: "%03d", packs[pack].questions.count + 1),
                kind: tag.hasPrefix("p") ? .pick : .open, text: fields[0], options: Array(fields.dropFirst()), depth: depth
            ))
        }
        return packs.map { QuestionPack(id: $0.id, title: $0.title, blurb: $0.blurb, questions: $0.questions) }
    }
}
