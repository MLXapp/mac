import XCTest

final class TrimRulesTests: XCTestCase {
    func testShortOutputIsUntouched() {
        let s = "hello\nworld"
        let r = TrimRules.trim(s)
        XCTAssertFalse(r.trimmed)
        XCTAssertEqual(r.text, s)
    }

    func testErrorsKeptPassesFolded() {
        var lines: [String] = []
        for i in 0..<3000 { lines.append("test_case_\(i) ... ok") }
        lines.append("FAILED tests/test_x.py::test_thing - AssertionError: expected 3, received 4")
        for i in 0..<500 { lines.append("Downloading package \(i) 50%") }
        let r = TrimRules.trim(lines.joined(separator: "\n"))
        XCTAssertTrue(r.trimmed)
        XCTAssertTrue(r.text.contains("AssertionError: expected 3, received 4"))
        XCTAssertTrue(r.text.contains("[3000 passing lines folded]"))
        XCTAssertFalse(r.text.contains("Downloading package"))
        XCTAssertLessThan(r.after, r.before)
    }

    func testLongOutputKeepsHeadTailAndImportant() {
        var lines: [String] = []
        for i in 0..<4000 { lines.append("compiling module number \(i) of the project with flags -O2 -g") }
        lines.insert("src/main.c:12:5: error: use of undeclared identifier 'foo'", at: 2000)
        let r = TrimRules.trim(lines.joined(separator: "\n"))
        XCTAssertTrue(r.trimmed)
        XCTAssertTrue(r.text.contains("undeclared identifier 'foo'"))
        XCTAssertTrue(r.text.contains("compiling module number 0 of"))
        XCTAssertTrue(r.text.contains("compiling module number 3999 of"))
        XCTAssertTrue(r.text.contains("left out"))
        XCTAssertEqual(r.kept, 1)
    }

    func testRepeatsFold() {
        let block = Array(repeating: "warning: deprecated API used in 12ms", count: 3000).joined(separator: "\n")
        let r = TrimRules.trim(block)
        XCTAssertTrue(r.trimmed)
        XCTAssertTrue(r.text.contains("repeated 2999 more times"))
    }
}
