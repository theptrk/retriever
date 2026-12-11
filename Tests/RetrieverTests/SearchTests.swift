import XCTest
@testable import Retriever

final class SearchTests: XCTestCase {
    let entries = [
        SearchEntry(path: "/Applications/Cafe.app", name: "Café", scope: .applications),
        SearchEntry(path: "/Downloads/cafe receipt.pdf", name: "cafe receipt.pdf", scope: .downloads),
        SearchEntry(path: "/Downloads/receipt cafe.pdf", name: "receipt cafe.pdf", scope: .downloads)
    ]
    func testCaseAndAccentInsensitiveWithExactMatchFirst() {
        XCTAssertEqual(SearchEngine.results(entries, query: "CAFE", scope: nil).map(\.name), ["Café", "cafe receipt.pdf", "receipt cafe.pdf"])
    }
    func testScopeAndMultipleTerms() {
        XCTAssertEqual(SearchEngine.results(entries, query: "receipt cafe", scope: .downloads).count, 2)
        XCTAssertTrue(SearchEngine.results(entries, query: "receipt", scope: .applications).isEmpty)
        XCTAssertTrue(SearchEngine.results(entries, query: "missing", scope: nil).isEmpty)
    }
    func testDoingPagesNeverReturnsActivityMonitor() {
        let apps = [
            SearchEntry(path: "/System/Applications/Utilities/Activity Monitor.app", name: "Activity Monitor", scope: .applications),
            SearchEntry(path: "/Applications/Doing Pages.app", name: "Doing Pages", scope: .applications)
        ]
        for query in ["d", "do", "doi", "doing", "Doing", "Doing Pages"] {
            let results = SearchEngine.results(apps, query: query, scope: nil)
            XCTAssertEqual(results.map(\.name), ["Doing Pages"], query)
            XCTAssertEqual(results.map(\.id), ["/Applications/Doing Pages.app"], query)
        }
    }
    func testDoingAmongManyApplications() {
        let names = ["Activity Monitor", "App Store", "Automator", "Books", "Calculator", "Calendar", "Chess", "Clock", "Contacts", "Cursor", "Day One", "Dictionary", "Doing Pages", "FaceTime", "Find My", "Font Book", "Freeform", "GarageBand", "Ghostty", "Google Chrome", "Grok Bot", "Home", "Image Capture", "iPhone Mirroring", "iTerm", "Keynote", "Kindle", "LastPass", "Launchpad", "Mail", "Maps", "Messages", "Music", "Notes", "Pages", "Photos", "Preview", "Reminders", "Safari", "System Settings", "Terminal", "TextEdit", "Xcode"]
        let apps = names.map { SearchEntry(path: "/Applications/\($0).app", name: $0, scope: .applications) }
        for query in ["Doing", "doing", "DOING", "Doing Page", "Doing Pages"] {
            let matches = SearchEngine.results(apps, query: query, scope: nil)
            XCTAssertEqual(matches.map(\.name), ["Doing Pages"])
            print("QUERY \(query) across \(apps.count) apps -> \(matches.map(\.name))")
        }
    }
    func testScanFindsApplicationAndSkipsItsInternals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Doing Pages.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Helpers/Hidden.app"), withIntermediateDirectories: true)
        let scan = SearchEngine.scan(.applications, roots: [root])
        XCTAssertTrue(scan.errors.isEmpty)
        XCTAssertEqual(scan.entries.map(\.name), ["Doing Pages"])
        let match = try XCTUnwrap(SearchEngine.results(scan.entries, query: "doing", scope: .applications).first)
        XCTAssertEqual(URL(fileURLWithPath: match.path).resolvingSymlinksInPath(), app.resolvingSymlinksInPath())
    }
    func testBlankQueryHidesResultsAcrossScopes() {
        for scope: SearchScope? in [nil, .applications, .downloads] {
            for query in ["", " ", "\t\n", "\u{00A0}"] {
                XCTAssertTrue(SearchEngine.results(entries, query: query, scope: scope).isEmpty)
            }
        }
        XCTAssertFalse(SearchEngine.results(entries, query: "c", scope: nil).isEmpty)
        XCTAssertTrue(SearchEngine.results(entries, query: "", scope: nil).isEmpty)
    }
    func testSavedIndexRoundTrip() throws {
        let saved = IndexSnapshot(entries: entries, refreshed: ["Applications": Date()])
        let loaded = try JSONDecoder().decode(IndexSnapshot.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(loaded.entries.map(\.path), entries.map(\.path))
        XCTAssertNotNil(loaded.refreshed["Applications"])
    }
}
