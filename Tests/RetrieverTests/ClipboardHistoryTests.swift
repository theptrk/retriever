import AppKit
import XCTest
@testable import Retriever

final class ClipboardHistoryTests: XCTestCase {
    @MainActor
    func testBoundedManualHistoryPersistsAndRestoresExactText() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        func copy(_ text: String, marker: String? = nil) {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if let marker { item.setString("", forType: .init(marker)) }
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
        }

        var history = ClipboardHistory()
        copy("Not saved")
        XCTAssertTrue(history.entries.isEmpty)
        let original = "  A line\nAnother line  "
        copy(original)
        XCTAssertTrue(history.saveCurrent(from: pasteboard))
        let first = history.entries.first
        copy("Concealed", marker: "org.nspasteboard.ConcealedType")
        XCTAssertFalse(history.saveCurrent(from: pasteboard))
        copy("Another item")
        XCTAssertTrue(history.saveCurrent(from: pasteboard))
        copy(original)
        XCTAssertTrue(history.saveCurrent(from: pasteboard))
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertEqual(history.entries.first?.id, first?.id)
        let exact = try XCTUnwrap(history.entries.first)
        XCTAssertTrue(ClipboardHistory.restore(exact, to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), original)

        for index in 0..<55 {
            copy("Sample \(index)")
            XCTAssertTrue(history.saveCurrent(from: pasteboard))
        }
        XCTAssertEqual(history.entries.count, 50)
        XCTAssertEqual(history.entries.first?.text, "Sample 54")
        XCTAssertEqual(history.entries.last?.text, "Sample 5")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try ClipboardHistory.write(history.entries, to: file)
        XCTAssertEqual(try ClipboardHistory.load(from: file).entries, history.entries)
        try ClipboardHistory.write([], to: file)
        XCTAssertTrue(try ClipboardHistory.load(from: file).entries.isEmpty)
        XCTAssertEqual(pasteboard.string(forType: .string), "Sample 54")
    }
}
