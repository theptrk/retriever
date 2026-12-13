import AppKit
import SwiftUI
import Carbon
import Combine
import Quartz

@MainActor
final class SearchModel: ObservableObject {
    @Published var snapshot = IndexSnapshot()
    @Published var query = ""
    @Published var scope: SearchScope?
    @Published var selected = 0
    @Published var indexing: Set<SearchScope> = []
    @Published var message = ""
    @Published var actionsOpen = false
    @Published var statusOpen = false
    @Published var notice = ""
    @Published var showingClipboard = false
    @Published private(set) var clipboardEntries: [ClipboardEntry] = []
    var pasteboard: NSPasteboard = .general

    @Published var folderErrors: [SearchScope: String] = [:]
    var showSettings: () -> Void = {}
    @Published var maxPanelHeight: CGFloat = 650
    let preview = PreviewController()
    var persistChanges = true
    var writePath: (String) -> Void = {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string)
    }
    var launchURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var revealURL: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var enabledLocations: Set<SearchScope> { snapshot.enabledLocations ?? SearchScope.defaults }
    var addedLocations: [AddedLocation] { snapshot.addedLocations ?? [] }
    var locations: [SearchScope] { SearchScope.allCases + addedLocations.map(\.scope) }
    var learnsFromOpens: Bool { snapshot.learnsFromOpens ?? true }
    func name(of scope: SearchScope) -> String {
        addedLocations.first { $0.scope == scope }?.name ?? scope.rawValue
    }
    func chooseScope(_ scope: SearchScope?) {
        self.scope = scope
        selected = 0
        actionsOpen = false
    }
    func setEnabled(_ enabled: Bool, for location: SearchScope) {
        var enabledLocations = enabledLocations
        if enabled { enabledLocations.insert(location) } else { enabledLocations.remove(location) }
        snapshot.enabledLocations = enabledLocations
        chooseScope(scope == location && !enabled ? nil : scope)
        save()
    }
    func setLearning(_ enabled: Bool) {
        snapshot.learnsFromOpens = enabled
        selected = 0
        save()
    }
    static let clipboardCommand = "/clipboard"
    var isClipboardCommand: Bool { !showingClipboard && SearchEngine.normalized(query) == Self.clipboardCommand }
    var clipboardResults: [ClipboardEntry] {
        guard hasQuery else { return clipboardEntries }
        return clipboardEntries.filter { $0.text.localizedStandardContains(query.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    var selectionCount: Int { showingClipboard ? clipboardResults.count : results.count }
    func saveClipboardItem() {
        var history = ClipboardHistory(entries: clipboardEntries)
        guard history.saveCurrent(from: pasteboard) else {
            notice = "Copy a plain text item to save it."
            return
        }
        if storeClipboard(history.entries) {
            query = ""
            selected = 0
            notice = "Saved to Clipboard History"
        }
    }
    func clearClipboardHistory() {
        if storeClipboard([]) { selected = 0; notice = "History cleared" }
    }
    @discardableResult
    private func storeClipboard(_ entries: [ClipboardEntry]) -> Bool {
        if persistChanges {
            do {
                try ClipboardHistory.write(entries, to: clipboardCache)
            } catch {
                notice = "Couldn’t update clipboard history: \(error.localizedDescription)"
                return false
            }
        }
        clipboardEntries = entries
        return true
    }
    func enterClipboard() {
        query = ""
        selected = 0
        actionsOpen = false
        statusOpen = false
        notice = ""
        showingClipboard = true
    }
    func restoreClipboard(_ entry: ClipboardEntry) {
        guard clipboardEntries.contains(entry) else { return }
        guard ClipboardHistory.restore(entry, to: pasteboard) else {
            notice = "Couldn’t copy this item."
            return
        }
        NSApp?.windows.first(where: { $0 is CommandPanel })?.orderOut(nil)
    }
    func acceptSelection(reveal: Bool = false) {
        if showingClipboard {
            let entries = clipboardResults
            if entries.indices.contains(selected) { restoreClipboard(entries[selected]) }
        } else if isClipboardCommand {
            enterClipboard()
        } else {
            open(reveal: reveal)
        }
    }
    var results: [SearchEntry] {
        SearchEngine.results([.appearance] + snapshot.entries, query: query, scope: scope,
                             usage: learnsFromOpens ? snapshot.usage ?? [:] : [:],
                             enabled: enabledLocations.union([.systemSettings]))
    }
    var selectedEntry: SearchEntry? { !showingClipboard && !isClipboardCommand && results.indices.contains(selected) ? results[selected] : nil }
    var hasQuery: Bool { !SearchEngine.normalized(query).isEmpty }
    var listHeight: CGFloat { min(CGFloat(min(results.count, 7)) * 58 + 16, max(58, maxPanelHeight - 158 - (message.isEmpty ? 0 : 56))) }
    var clipboardListHeight: CGFloat {
        max(42, min(CGFloat(min(clipboardResults.count, 8)) * 44 + 16, maxPanelHeight - 158))
    }
    var panelHeight: CGFloat {
        if showingClipboard { return 158 + (clipboardResults.isEmpty ? 136 : clipboardListHeight) }
        if isClipboardCommand { return 218 }
        return 158 + (hasQuery ? results.isEmpty ? 158 : listHeight : 50) + (message.isEmpty ? 0 : 56)
    }
    func save() {
        guard persistChanges else { return }
        do {
            try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: cache, options: .atomic)
        } catch { message = "Could not save index: \(error.localizedDescription)" }
    }
    func resetRanking() { snapshot.usage = nil; selected = 0; save(); notice = "Learned ranking reset"; actionsOpen = false }
    func copyPath() {
        guard let entry = selectedEntry, !entry.isSystemSetting else { return }
        writePath(entry.path)
        actionsOpen = false; notice = "Path copied"
    }
    var searchRecoveryMessage: String {
        if enabledLocations.isEmpty { return "Enable a location in Settings to search." }
        let active = scope.map { [$0] } ?? locations.filter { enabledLocations.contains($0) }
        if let issue = active.compactMap({ folderErrors[$0] }).first { return issue }
        if let pending = active.first(where: { needsFolderAccess($0) }) { return "Choose \(name(of: pending)) to grant folder access." }
        return "Try another name or refresh this folder."
    }
    func refreshCurrent() {
        if let scope { refresh(scope) } else { locations.filter { enabledLocations.contains($0) }.forEach(refresh) }
    }
    private func bookmarkKey(_ scope: SearchScope) -> String { "folderBookmark.\(scope.rawValue)" }
    private func startFolderAccess(_ scope: SearchScope) -> URL? {
        #if APP_STORE_BUILD
        var stale = false
        let key = bookmarkKey(scope)
        guard let data = UserDefaults.standard.data(forKey: key),
              let folder = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
              folder.startAccessingSecurityScopedResource() else { return nil }
        if stale, let updated = try? folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]) {
            UserDefaults.standard.set(updated, forKey: key)
        }
        return folder
        #else
        return nil
        #endif
    }
    func needsFolderAccess(_ scope: SearchScope) -> Bool {
        #if APP_STORE_BUILD
        return UserDefaults.standard.data(forKey: bookmarkKey(scope)) == nil
        #else
        return false
        #endif
    }
    func beginAccess(_ entry: SearchEntry) -> URL? { startFolderAccess(entry.scope) }

    private func pickFolder(title: String, startingAt: URL? = nil) -> URL? {
        let picker = NSOpenPanel()
        picker.title = title
        picker.message = "Choose a folder for Retriever to search."
        picker.prompt = "Choose Folder"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.directoryURL = startingAt
        guard picker.runModal() == .OK else { return nil }
        return picker.url
    }
    private func rememberAccess(to folder: URL, for scope: SearchScope) throws {
        #if APP_STORE_BUILD
        let bookmark = try folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey(scope))
        #endif
    }
    func addFolder() {
        guard let folder = pickFolder(title: "Add a Search Location") else { return }
        addFolder(folder)
    }
    func addFolder(_ folder: URL) {
        let path = folder.resolvingSymlinksInPath().standardizedFileURL.path
        if let existing = addedLocations.first(where: { $0.path == path }) {
            setEnabled(true, for: existing.scope)
            refresh(existing.scope)
            return
        }
        let location = AddedLocation(scope: SearchScope(rawValue: UUID().uuidString), path: path)
        do { try rememberAccess(to: folder, for: location.scope) }
        catch { message = "Could not save folder access: \(error.localizedDescription)"; return }
        snapshot.addedLocations = addedLocations + [location]
        setEnabled(true, for: location.scope)
        refresh(location.scope)
    }
    func removeFolder(_ scope: SearchScope) {
        guard addedLocations.contains(where: { $0.scope == scope }) else { return }
        snapshot.addedLocations = addedLocations.filter { $0.scope != scope }
        snapshot.entries.removeAll { $0.scope == scope }
        snapshot.refreshed.removeValue(forKey: scope.rawValue)
        UserDefaults.standard.removeObject(forKey: bookmarkKey(scope))
        folderErrors.removeValue(forKey: scope)
        setEnabled(false, for: scope)
    }
    func quickLook() {
        guard let entry = selectedEntry, !entry.isSystemSetting else { return }
        let folder = beginAccess(entry)
        guard FileManager.default.fileExists(atPath: entry.path) else {
            folder?.stopAccessingSecurityScopedResource(); message = "This item moved or was deleted. Refresh its folder index."; return
        }
        actionsOpen = false
        preview.show(URL(fileURLWithPath: entry.path), access: folder)
    }
    private let cache = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Retriever/index.json")
    private var clipboardCache: URL { cache.deletingLastPathComponent().appendingPathComponent("clipboard.json") }
    init() {
        if let history = try? ClipboardHistory.load(from: clipboardCache) { clipboardEntries = history.entries }
        if let data = try? Data(contentsOf: cache), let saved = try? JSONDecoder().decode(IndexSnapshot.self, from: data) { snapshot = saved }
    }
    func refresh(_ scope: SearchScope) {
        guard enabledLocations.contains(scope), !indexing.contains(scope) else { return }
        let added = addedLocations.first { $0.scope == scope }
        var roots = added.map { [URL(fileURLWithPath: $0.path)] } ?? scope.roots
        var access: URL?
        #if APP_STORE_BUILD
        access = startFolderAccess(scope)
        if access == nil {
            guard let folder = pickFolder(title: "Choose \(name(of: scope))", startingAt: roots.first) else { return }
            if let added, folder.resolvingSymlinksInPath().standardizedFileURL.path != added.path {
                folderErrors[scope] = "Choose the original folder, or remove it and add its new location."
                return
            }
            do { try rememberAccess(to: folder, for: scope) }
            catch { folderErrors[scope] = "Could not save folder access: \(error.localizedDescription)"; return }
            access = startFolderAccess(scope)
        }
        guard let folder = access else {
            folderErrors[scope] = "Folder access needed. Choose the folder again to refresh."
            return
        }
        roots = [folder]
        if scope == .applications && folder.path == "/Applications" {
            roots.append(URL(fileURLWithPath: "/System/Applications"))
        }
        #endif
        let scanRoots = roots
        let accessedFolder = access
        indexing.insert(scope)
        folderErrors.removeValue(forKey: scope)
        message = ""
        Task {
            let scan = await Task.detached(priority: .userInitiated) { SearchEngine.scan(scope, roots: scanRoots) }.value
            accessedFolder?.stopAccessingSecurityScopedResource()
            indexing.remove(scope)
            guard locations.contains(scope) else { return }
            if scan.errors.isEmpty || !scan.entries.isEmpty {
                snapshot.entries.removeAll { $0.scope == scope }
                snapshot.entries.append(contentsOf: scan.entries)
                snapshot.refreshed[scope.rawValue] = Date()
                save()
            }
            if let error = scan.errors.first { folderErrors[scope] = error }
            else { notice = "\(name(of: scope)) updated just now" }
            selected = 0
        }
    }
    func open(reveal: Bool = false) {
        guard let entry = selectedEntry else { return }
        if entry.isSystemSetting {
            guard !reveal, entry.id == SearchEntry.appearance.id,
                  let url = URL(string: entry.path) else { return }
            guard launchURL(url) else { message = "Could not open Appearance in System Settings."; return }
        } else {
            let accessedFolder = beginAccess(entry)
            defer { accessedFolder?.stopAccessingSecurityScopedResource() }
            let url = URL(fileURLWithPath: entry.path)
            guard FileManager.default.fileExists(atPath: url.path) else { message = "This item moved or was deleted. Refresh its folder index."; return }
            if reveal { revealURL(url) }
            else if !launchURL(url) { message = "Could not open this item."; return }
        }
        if !reveal && learnsFromOpens {
            let key = SearchEngine.usageKey(query, entry.path)
            var record = snapshot.usage?[key] ?? UseRecord()
            record.count += 1; record.lastUsed = Date()
            if snapshot.usage == nil { snapshot.usage = [:] }
            snapshot.usage?[key] = record
            save()
        }
        actionsOpen = false
        NSApp?.windows.first(where: { $0 is CommandPanel })?.orderOut(nil)
    }
}

final class PreviewWindow: NSPanel {
    override func cancelOperation(_ sender: Any?) { close() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 || (event.modifierFlags.contains(.command) && event.keyCode == 16) { close() }
        else { super.keyDown(with: event) }
    }
}
@MainActor
final class PreviewController: NSObject, NSWindowDelegate {
    var panel: PreviewWindow?
    var previewView: QLPreviewView?
    var access: URL?
    func show(_ url: URL, access: URL?) {
        self.access?.stopAccessingSecurityScopedResource()
        self.access = access
        if panel == nil {
            let window = PreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 500), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.delegate = self
            let view = QLPreviewView(frame: window.contentView!.bounds, style: .normal)!
            view.autoresizingMask = [.width, .height]
            window.contentView = view
            panel = window; previewView = view
            window.center()
        }
        panel?.title = url.lastPathComponent
        previewView?.previewItem = url as NSURL
        panel?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        previewView?.previewItem = nil
        access?.stopAccessingSecurityScopedResource(); access = nil
        NSApp?.windows.first(where: { $0 is CommandPanel && $0.isVisible })?.makeKeyAndOrderFront(nil)
    }
}

struct ResultRow: View {
    let entry: SearchEntry
    let query: String
    let selected: Bool
    let duplicate: Bool
    let location: String
    @State private var hovered = false
    var title: Text {
        var value = AttributedString(entry.name)
        for range in SearchEngine.highlightRanges(in: entry.name, query: query) {
            if let start = AttributedString.Index(range.lowerBound, within: value), let end = AttributedString.Index(range.upperBound, within: value) {
                value[start..<end].font = .system(size: 14, weight: .bold)
                value[start..<end].foregroundColor = .accentColor
            }
        }
        return Text(value)
    }
    var body: some View {
        HStack(spacing: 12) {
            if entry.isSystemSetting {
                Image(systemName: "gearshape").font(.system(size: 20)).frame(width: 30, height: 30)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.path)).resizable().frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 3) {
                title.font(.system(size: 14)).lineLimit(1)
                Text(duplicate && !entry.isSystemSetting ? entry.path : entry.subtitle(location: location)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if selected { Image(systemName: "return").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12).frame(height: 56)
        .background(selected ? Color.accentColor.opacity(0.18) : hovered ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.accentColor.opacity(0.55) : .clear, lineWidth: 1))
        .contentShape(Rectangle()).onHover { hovered = $0 }.help(entry.isSystemSetting ? "Open Appearance in System Settings" : entry.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SearchView: View {
    @ObservedObject var model: SearchModel
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            if model.showingClipboard { clipboardPanel } else { filePanel }
        }.frame(width: 640)
            .background { if reduceTransparency { Color(nsColor: .windowBackgroundColor) } else { Rectangle().fill(.regularMaterial) } }
            .onAppear { focused = true }
            .onChange(of: model.query) { _, _ in model.selected = 0; model.actionsOpen = false; model.notice = "" }
            .onChange(of: model.scope) { _, _ in model.selected = 0; model.actionsOpen = false; focused = true }
            .onChange(of: model.actionsOpen) { _, shown in if !shown { focused = true } }
            .onChange(of: model.statusOpen) { _, shown in if !shown { focused = true } }
    }
    var searchHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: model.showingClipboard ? "list.clipboard" : "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(model.showingClipboard ? "Find copied text…" : "Search apps, files, and settings…", text: $model.query)
                .textFieldStyle(.plain).font(.system(size: 23)).focused($focused)
                .accessibilityLabel(model.showingClipboard ? "Search clipboard history" : "Search apps, files, and settings")
            if model.hasQuery {
                Button { model.query = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
            }
            if !model.showingClipboard {
                Text("⌥ SPACE").font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 22).frame(height: 66)
    }
    var filePanel: some View {
        let results = model.results
        return VStack(spacing: 0) {
            HStack {
                let quickLocations = [SearchScope.applications, .downloads].filter { model.enabledLocations.contains($0) }
                let otherLocations = model.locations.filter { model.enabledLocations.contains($0) && !quickLocations.contains($0) }
                Text("Search in").font(.system(size: 12))
                Picker("Search in", selection: Binding<SearchScope?>(
                    get: { model.scope },
                    set: { model.chooseScope($0) }
                )) {
                    Text("All").tag(nil as SearchScope?)
                    ForEach(quickLocations, id: \.self) { Text(model.name(of: $0)).tag(Optional($0)) }
                    if let scope = model.scope, otherLocations.contains(scope) {
                        Text(model.name(of: scope)).tag(Optional(scope))
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 365)
                if !otherLocations.isEmpty {
                    Menu("More") {
                        ForEach(otherLocations, id: \.self) { scope in
                            Button(model.name(of: scope)) { model.chooseScope(scope) }
                        }
                    }.fixedSize()
                }
                Spacer()
                Button { model.statusOpen.toggle() } label: {
                    Label(model.indexing.isEmpty ? "Index" : "Indexing…", systemImage: "arrow.clockwise")
                }.buttonStyle(.plain).font(.system(size: 12)).help("Index status and refresh")
                .popover(isPresented: $model.statusOpen) { indexStatus }
            }.padding(.horizontal, 20).frame(height: 38)
            Divider()
            if model.isClipboardCommand {
                Button { model.enterClipboard() } label: {
                    Label("Clipboard History ↵", systemImage: "list.clipboard")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).padding(.horizontal, 22).frame(height: 60)
            } else if !model.hasQuery {
                Text("Type to find an app, file, or setting.").font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: 50)
            } else if results.isEmpty {
                VStack(spacing: 12) {
                    Text(model.indexing.isEmpty ? "No matches in \(model.scope.map(model.name(of:)) ?? "All")" : "Building your index…").font(.headline)
                    Text(model.searchRecoveryMessage).font(.system(size: 12)).foregroundStyle(.secondary)
                    HStack {
                        if model.scope != nil { Button("Search All") { model.scope = nil; focused = true } }
                        if model.enabledLocations.isEmpty { Button("Search Locations…", action: model.showSettings) }
                        else { Button("Refresh \(model.scope.map(model.name(of:)) ?? "All")") { model.refreshCurrent() }.disabled(!model.indexing.isEmpty) }
                    }
                }.frame(maxWidth: .infinity).frame(height: 158)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(results) { entry in
                                let index = results.firstIndex(where: { $0.id == entry.id })!
                                ResultRow(entry: entry, query: model.query, selected: index == model.selected,
                                          duplicate: results.filter { $0.name == entry.name }.count > 1, location: model.name(of: entry.scope))
                                    .onTapGesture { model.selected = index; model.open() }
                                    .contextMenu {
                                        Button("Open") { model.selected = index; model.open() }
                                        if !entry.isSystemSetting {
                                            Button("Reveal in Finder") { model.selected = index; model.open(reveal: true) }
                                            Button("Quick Look") { model.selected = index; model.quickLook() }
                                            Button("Copy Path") { model.selected = index; model.copyPath() }
                                        }
                                    }.id(entry.id)
                            }
                        }.padding(8)
                    }
                    .onChange(of: model.selected) { _, value in
                        guard results.indices.contains(value) else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) { proxy.scrollTo(results[value].id) }
                    }
                    .onChange(of: model.query) { _, _ in
                        if let first = results.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
                }.frame(height: model.listHeight)
            }
            if !model.message.isEmpty && !model.isClipboardCommand {
                HStack {
                    Text(model.message).font(.system(size: 11)).foregroundStyle(.primary).lineLimit(2)
                    Spacer()
                    Button("Retry") { model.refreshCurrent() }.disabled(!model.indexing.isEmpty)
                }.padding(.horizontal, 20).frame(height: 56)
            }
            Divider()
            HStack {
                Text(model.notice.isEmpty ? "esc close" : model.notice).lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                if model.selectedEntry != nil {
                    Button("Open ↵") { model.open() }.buttonStyle(.plain)
                    Divider().frame(height: 14).padding(.horizontal, 5)
                    Button("Actions ⌘K") { model.actionsOpen.toggle() }.buttonStyle(.plain)
                        .popover(isPresented: $model.actionsOpen) { actions }
                }
            }.font(.system(size: 11)).padding(.horizontal, 20).frame(height: 52)
        }
    }
    var clipboardPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.showingClipboard = false; model.query = ""; model.selected = 0 } label: {
                    Label("File Search", systemImage: "chevron.left")
                }
                Spacer()
                Text("Clipboard History").fontWeight(.medium)
                Spacer()
                Button("Save Clipboard") { model.saveClipboardItem() }
                Menu {
                    Button("Clear History", role: .destructive) { model.clearClipboardHistory() }
                        .disabled(model.clipboardEntries.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("Clipboard options")
                }.menuStyle(.borderlessButton).fixedSize()
            }.padding(.horizontal, 20).frame(height: 38)
            Divider()
            let entries = model.clipboardResults
            if entries.isEmpty {
                VStack(spacing: 10) {
                    Text(model.clipboardEntries.isEmpty ? "No saved items" : "No matching clipboard items").font(.headline)
                    Text(model.clipboardEntries.isEmpty ? "Copy text, then choose Save Clipboard." : "Try a different search.")
                }.frame(maxWidth: .infinity).frame(height: 136)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                Button { model.restoreClipboard(entry) } label: {
                                    Text(entry.text).lineLimit(2).truncationMode(.tail)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 12).frame(height: 44)
                                        .background(index == model.selected ? Color.accentColor.opacity(0.18) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityAddTraits(index == model.selected ? .isSelected : [])
                                    .id(entry.id)
                            }
                        }.padding(8)
                    }
                    .onChange(of: model.selected) { _, index in
                        if entries.indices.contains(index) { proxy.scrollTo(entries[index].id) }
                    }
                    .onChange(of: model.query) { _, _ in
                        if let first = entries.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
                }.frame(height: model.clipboardListHeight)
            }
            Divider()
            HStack {
                Text(model.notice.isEmpty ? "Esc close" : model.notice)
                Spacer()
                if !entries.isEmpty { Text("↵ copy  ·  ⌘V paste in your app") }
            }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 20).frame(height: 52)
        }
    }
    var actions: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let entry = model.selectedEntry {
                Text(entry.name).font(.headline)
                Text(entry.isSystemSetting ? "System Settings" : entry.path)
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Divider()
                Button("Open                         ↵") { model.open() }.keyboardShortcut(.defaultAction)
                if !entry.isSystemSetting {
                    Button("Reveal in Finder      ⌘↵") { model.open(reveal: true) }.keyboardShortcut(.return, modifiers: .command)
                    Button("Quick Look               ⌘Y") { model.quickLook() }.keyboardShortcut("y", modifiers: .command)
                    Button("Copy Path") { model.copyPath() }
                }
                Divider()
                Button("Reset Learned Ranking") { model.resetRanking() }
            }
        }.buttonStyle(.plain).padding(18).frame(width: 290, alignment: .leading)
    }
    var indexStatus: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Search index").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(model.locations.filter { model.enabledLocations.contains($0) }, id: \.self) { scope in
                        LocationStatusRow(model: model, scope: scope)
                    }
                }.padding(2)
            }.frame(maxHeight: 230)
            Divider()
            Button("Search Locations…", action: model.showSettings)
            Button("Reset Learned Ranking") { model.resetRanking() }
        }.padding(18).frame(width: 320)
    }
}

struct LocationStatusRow: View {
    @ObservedObject var model: SearchModel
    let scope: SearchScope
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(model.name(of: scope)).fontWeight(.medium)
                Spacer()
                Button(model.needsFolderAccess(scope) ? "Choose Folder" : "Refresh") { model.refresh(scope) }
                    .disabled(!model.enabledLocations.contains(scope) || model.indexing.contains(scope))
            }
            if model.indexing.contains(scope) { Text("Indexing…").font(.caption) }
            else if let error = model.folderErrors[scope] { Text(error).font(.caption).foregroundStyle(.secondary) }
            else if let date = model.snapshot.refreshed[scope.rawValue] {
                let count = model.snapshot.entries.count { $0.scope == scope }
                Text("\(count) items · Updated \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(model.needsFolderAccess(scope) ? "Folder access needed" : "Not indexed yet")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct RetrieverSettings: View {
    @ObservedObject var model: SearchModel
    var body: some View {
        Form {
            Section("Search Locations") {
                ForEach(model.locations, id: \.self) { scope in
                    HStack(alignment: .top, spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { model.enabledLocations.contains(scope) },
                            set: { enabled in
                                model.setEnabled(enabled, for: scope)
                                #if !APP_STORE_BUILD
                                if enabled && model.snapshot.refreshed[scope.rawValue] == nil { model.refresh(scope) }
                                #endif
                            }
                        )) { EmptyView() }
                            .labelsHidden().toggleStyle(.checkbox)
                            .accessibilityLabel("Search \(model.name(of: scope))")
                        VStack(alignment: .leading, spacing: 4) {
                            LocationStatusRow(model: model, scope: scope)
                            if let folder = model.addedLocations.first(where: { $0.scope == scope }) {
                                HStack {
                                    Text(folder.path).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("Remove") { model.removeFolder(scope) }
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Button("Add Folder…") { model.addFolder() }
                if !model.message.isEmpty { Text(model.message).foregroundStyle(.secondary) }
            }
            Section("Ranking") {
                Toggle("Learn from what I open", isOn: Binding(
                    get: { model.learnsFromOpens }, set: model.setLearning
                ))
                Text("The most recently opened match moves to the top for that search. History stays on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Reset Learned Ranking") { model.resetRanking() }
                    .disabled(model.snapshot.usage?.isEmpty != false)
            }
        }.formStyle(.grouped).frame(minWidth: 530, minHeight: 420)
    }
}

final class CommandPanel: NSPanel { override var canBecomeKey: Bool { true } }

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = SearchModel()
    var panel: CommandPanel!
    var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    var hotKey: EventHotKeyRef?
    var eventHandler: EventHandlerRef?
    var monitor: Any?
    var observation: AnyCancellable?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = CommandPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: model.panelHeight), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        let host = NSHostingView(rootView: SearchView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 16
        panel.contentView?.layer?.masksToBounds = true
        panel.delegate = self
        observation = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.resizePanel() }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "magnifyingglass.circle.fill", accessibilityDescription: "Retriever search")
        model.showSettings = { [weak self] in self?.showSettings() }
        let menu = NSMenu()
        for (title, action) in [("Search…   ⌥ Space", #selector(showSearch)), ("Clipboard History…", #selector(showClipboard)), ("Settings…", #selector(showSettings)), ("Quit Retriever", #selector(quit))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: action == #selector(showSettings) ? "," : "")
            item.target = self
            menu.addItem(item)
        }
        statusItem.menu = menu
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue().toggleSearch() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        let result = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), EventHotKeyID(signature: 0x52545256, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        if result != noErr { model.message = "⌥ Space is already in use. Open Retriever from the menu bar, or free this shortcut in System Settings." }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event)
        }
        #if APP_STORE_BUILD
        if model.snapshot.entries.isEmpty { model.notice = "Use Index to choose folders and grant access." }
        #else
        for scope in model.locations where model.enabledLocations.contains(scope) && model.snapshot.refreshed[scope.rawValue] == nil { model.refresh(scope) }
        #endif
        showSearch()
    }
    func handleKey(_ event: NSEvent) -> NSEvent? {
            guard event.window === self.panel || (self.panel.isVisible && (self.model.actionsOpen || self.model.statusOpen)) else { return event }
            if event.modifierFlags.contains(.command) && event.keyCode == UInt16(kVK_ANSI_Comma) { self.showSettings(); return nil }
            if event.modifierFlags.contains(.command) && event.keyCode == 40 {
                if self.model.selectedEntry != nil { self.model.actionsOpen.toggle() }; return nil
            }
            if event.modifierFlags.contains(.command) && event.keyCode == 16 { self.model.quickLook(); return nil }
            if self.model.statusOpen || self.model.actionsOpen {
                if event.keyCode == 53 { self.model.statusOpen = false; self.model.actionsOpen = false; return nil }
                return event
            }
            switch event.keyCode {
            case 53: self.panel.orderOut(nil)
            case 125: self.model.selected = min(self.model.selected + 1, max(0, self.model.selectionCount - 1))
            case 126: self.model.selected = max(0, self.model.selected - 1)
            case 36, 76: self.model.acceptSelection(reveal: event.modifierFlags.contains(.command))
            default: return event
            }
            return nil
    }
    func resizePanel() {
        guard let panel else { return }
        var frame = panel.frame
        let top = frame.maxY
        frame.size.height = model.panelHeight
        frame.origin.y = top - frame.height
        panel.setFrame(frame, display: true, animate: false)
    }
    func toggleSearch() { if panel.isVisible { panel.orderOut(nil) } else { showSearch() } }
    @objc func showClipboard() {
        showSearch()
        model.enterClipboard()
        resizePanel()
    }
    @objc func showSearch() {
        model.showingClipboard = false
        model.query = ""
        model.selected = 0
        model.actionsOpen = false; model.statusOpen = false
        resizePanel()
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        if let area = screen?.visibleFrame {
            model.maxPanelHeight = min(650, area.height)
            resizePanel()
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.maxY - min(120, max(0, area.height - model.maxPanelHeight)) - panel.frame.height))
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func showSettings() {
        model.statusOpen = false
        model.actionsOpen = false
        panel.orderOut(nil)
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 570, height: 610),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Retriever Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: RetrieverSettings(model: model))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
    @objc func quit() { NSApp.terminate(nil) }
    func windowDidResignKey(_ notification: Notification) {
        if model.actionsOpen || model.statusOpen || (model.preview.panel?.isVisible == true) { return }
        panel.orderOut(nil)
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
