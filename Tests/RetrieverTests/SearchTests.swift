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
    func testInitialsTyposAliasesAndRecentOpens() {
        let chrome = SearchEntry(path: "/Applications/Chrome.app", name: "Google Chrome", scope: .applications, aliases: ["Chrome"])
        let calculator = SearchEntry(path: "/Applications/Calculator.app", name: "Calculator", scope: .applications)
        XCTAssertEqual(SearchEngine.results([chrome], query: "gc", scope: nil).map(\.name), ["Google Chrome"])
        XCTAssertEqual(SearchEngine.results([chrome], query: "chorme", scope: nil).map(\.name), ["Google Chrome"])
        XCTAssertTrue(SearchEngine.results([chrome], query: "zzzzz", scope: nil).isEmpty)
        XCTAssertEqual(SearchEngine.score(chrome, query: "chrome"), 500)
        let exact = SearchEntry(path: "/Applications/Cal.app", name: "Cal", scope: .applications)
        let history = [SearchEngine.usageKey("cal", calculator.path): UseRecord(count: 100, lastUsed: Date())]
        XCTAssertEqual(SearchEngine.results([calculator, exact], query: "cal", scope: nil).first?.name, "Cal")
        XCTAssertEqual(SearchEngine.results([calculator, exact], query: "cal", scope: nil, usage: history).first?.name, "Calculator")
        XCTAssertEqual(SearchEngine.results([calculator, exact], query: "cal", scope: nil, usage: [
            SearchEngine.usageKey("cal", calculator.path): UseRecord(count: 100, lastUsed: .distantPast),
            SearchEngine.usageKey("cal", exact.path): UseRecord(count: 1, lastUsed: Date())
        ]).first?.name, "Cal")
        XCTAssertEqual(SearchEngine.results([calculator, exact], query: "calculator", scope: nil, usage: history).map(\.name), ["Calculator"])
        let calendar = SearchEntry(path: "/Applications/Calendar.app", name: "Calendar", scope: .applications)
        let learned = [SearchEngine.usageKey("cal", calendar.path): UseRecord(count: 3, lastUsed: Date())]
        XCTAssertEqual(SearchEngine.results([calculator, calendar], query: "cal", scope: nil, usage: learned).first?.name, "Calendar")
        XCTAssertEqual(SearchEngine.results([calculator, calendar], query: "cal", scope: nil).first?.name, "Calculator")
    }
    func testHighlightAndOldIndexCompatibility() throws {
        let name = "Café Notes"
        XCTAssertEqual(SearchEngine.highlightRanges(in: name, query: "cafe").map { String(name[$0]) }, ["Café"])
        let app = "Google Chrome"
        XCTAssertEqual(SearchEngine.highlightRanges(in: app, query: "gc").map { String(app[$0]) }, ["G", "C"])
        let old = Data(#"{"entries":[{"path":"/Applications/Example.app","name":"Example","scope":"Applications"}],"refreshed":{}}"#.utf8)
        let loaded = try JSONDecoder().decode(IndexSnapshot.self, from: old)
        XCTAssertEqual(loaded.entries.first?.name, "Example")
        XCTAssertNil(loaded.usage)
    }
    func testBundleDisplayNameRetainsFilenameAlias() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("InternalName.app/Contents")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleDisplayName": "Friendly App", "CFBundleName": "InternalName", "CFBundleIdentifier": "test.retriever.fixture"], format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Info.plist"))
        let scan = SearchEngine.scan(.applications, roots: [root])
        XCTAssertEqual(scan.entries.first?.name, "Friendly App")
        XCTAssertEqual(SearchEngine.results(scan.entries, query: "internalname", scope: nil).first?.name, "Friendly App")
    }
    @MainActor func testAppearanceQueriesAndReturnTarget() {
        let model = SearchModel()
        model.persistChanges = false
        model.snapshot = IndexSnapshot(entries: [
            SearchEntry(path: "/Downloads/dark mode wallpaper.png", name: "dark mode wallpaper.png", scope: .downloads)
        ])
        var opened: URL?
        model.launchURL = { opened = $0; return true }
        for query in ["appearance", "dark", "dark mode", "how to change to dark mode", "How do I switch to Dark Mode?"] {
            model.query = query
            XCTAssertEqual(model.results.first?.id, SearchEntry.appearance.id, query)
            opened = nil
            model.acceptSelection()
            XCTAssertEqual(opened?.absoluteString, "x-apple.systempreferences:com.apple.Appearance-Settings.extension")
        }
        model.query = "dark mode wallpaper.png"
        XCTAssertEqual(model.results.map(\.name), ["dark mode wallpaper.png"])
        model.query = "dark mode"
        model.chooseScope(.downloads)
        XCTAssertEqual(model.results.map(\.name), ["dark mode wallpaper.png"])
        model.chooseScope(.applications)
        XCTAssertTrue(model.results.isEmpty)
    }
    @MainActor func testFolderTogglesAndPersistence() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Project Plan.txt")
        try Data().write(to: file)

        let model = SearchModel()
        model.persistChanges = false
        model.snapshot = IndexSnapshot()
        XCTAssertEqual(model.enabledLocations, [.applications, .downloads])
        model.addFolder(folder)
        let location = try XCTUnwrap(model.addedLocations.first?.scope)
        for _ in 0..<100 {
            if !model.indexing.contains(location) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(model.indexing.contains(location))
        model.query = "project plan"
        model.chooseScope(location)
        XCTAssertEqual(model.results.map(\.name), ["Project Plan.txt"])
        model.setEnabled(false, for: location)
        XCTAssertNil(model.scope)
        XCTAssertTrue(model.results.isEmpty)
        model.setEnabled(true, for: location)
        XCTAssertEqual(model.results.map(\.name), ["Project Plan.txt"])

        model.setLearning(false)
        model.snapshot = try JSONDecoder().decode(IndexSnapshot.self, from: JSONEncoder().encode(model.snapshot))
        XCTAssertFalse(model.learnsFromOpens)
        XCTAssertTrue(model.enabledLocations.contains(location))
        XCTAssertEqual(model.addedLocations.first?.scope, location)

        // Overlapping locations show the same file once in All and in either scope.
        model.snapshot.entries += model.snapshot.entries.map {
            SearchEntry(path: $0.path, name: $0.name, scope: .desktop)
        }
        XCTAssertEqual(model.results.count, 1)
        model.setEnabled(true, for: .desktop)
        XCTAssertEqual(model.results.count, 1)
        model.removeFolder(location)
        XCTAssertEqual(model.results.map(\.scope), [.desktop])
        XCTAssertFalse(model.enabledLocations.contains(location))
        XCTAssertTrue(model.addedLocations.isEmpty)
    }

    @MainActor func testSelectedActionsAndLocalRanking() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("Preview fixture".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = SearchModel()
        model.persistChanges = false
        model.snapshot = IndexSnapshot(entries: [SearchEntry(path: file.path, name: "Example", scope: .downloads)])
        model.query = "example"
        var opened: URL?, revealed: URL?
        var copied: String?
        model.writePath = { copied = $0 }
        model.copyPath()
        XCTAssertEqual(copied, file.path)
        model.launchURL = { opened = $0; return true }
        model.revealURL = { revealed = $0 }
        model.open()
        XCTAssertEqual(opened, file)
        XCTAssertEqual(model.snapshot.usage?[SearchEngine.usageKey("example", file.path)]?.count, 1)
        model.open(reveal: true)
        XCTAssertEqual(revealed, file)
        model.resetRanking()
        XCTAssertNil(model.snapshot.usage)
        model.setLearning(false)
        opened = nil
        model.open()
        XCTAssertEqual(opened, file)
        XCTAssertNil(model.snapshot.usage)
        model.query = ""
        opened = nil
        model.open()
        XCTAssertNil(opened)
        XCTAssertEqual(model.panelHeight, 208)
    }
}
