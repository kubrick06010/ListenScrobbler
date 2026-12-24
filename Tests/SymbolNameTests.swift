import AppKit
import XCTest

final class SymbolNameTests: XCTestCase {
    /// A misspelled SF Symbol compiles, then shows nothing and logs a fault.
    func testEverySymbolNameInTheSourcesExists() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let use = try NSRegularExpression(pattern: #"\b(?:systemImage|systemName|systemSymbolName|symbolName):.*"#)
        let literal = try NSRegularExpression(pattern: #""([a-z0-9]+(?:\.[a-z0-9]+)*)""#)

        func matches(_ regex: NSRegularExpression, in text: String, group: Int) -> [String] {
            regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range(at: group), in: text).map { String(text[$0]) }
            }
        }

        var names: Set<String> = []
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for use in matches(use, in: source, group: 0) {
                names.formUnion(matches(literal, in: use, group: 1))
            }
        }

        XCTAssertGreaterThan(names.count, 40)
        let missing = names.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        XCTAssertEqual(missing.sorted(), [])
    }
}
