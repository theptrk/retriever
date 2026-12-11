import AppKit
import SwiftUI
import Carbon

@MainActor
final class SearchModel: ObservableObject {
    @Published var snapshot = IndexSnapshot()
    @Published var query = ""
    @Published var scope: SearchScope?
    @Published var selected = 0
    @Published var indexing: Set<SearchScope> = []
    @Published var message = ""
    var results: [SearchEntry] { SearchEngine.results(snapshot.entries, query: query, scope: scope) }
    private let cache = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Retriever/index.json")
    init() {
        if let data = try? Data(contentsOf: cache), let saved = try? JSONDecoder().decode(IndexSnapshot.self, from: data) { snapshot = saved }
    }
    func refresh(_ scope: SearchScope) {
        guard !indexing.contains(scope) else { return }
        var roots = scope.roots
        var grantedURL: URL?
        #if APP_STORE_BUILD
        do {
            let key = "folderBookmark.\(scope.rawValue)"
            var stale = false
            if let data = UserDefaults.standard.data(forKey: key),
               let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
               url.startAccessingSecurityScopedResource() {
                grantedURL = url
                if stale {
                    let renewed = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                    UserDefaults.standard.set(renewed, forKey: key)
                }
            } else {
                let picker = NSOpenPanel()
                picker.title = "Choose your \(scope.rawValue) folder"
                picker.message = "Retriever saves read-only access to this folder for manual indexing."
                picker.prompt = "Index folder"
                picker.canChooseDirectories = true
                picker.canChooseFiles = false
                picker.allowsMultipleSelection = false
                picker.directoryURL = scope == .applications ? URL(fileURLWithPath: "/Applications") : FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                guard picker.runModal() == .OK, let url = picker.url else { return }
                _ = url.startAccessingSecurityScopedResource()
                grantedURL = url
                let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                UserDefaults.standard.set(bookmark, forKey: key)
            }
            guard let grantedURL else { return }
            roots = [grantedURL]
            if scope == .applications && grantedURL.path == "/Applications" {
                roots.append(URL(fileURLWithPath: "/System/Applications"))
            }
        } catch {
            grantedURL?.stopAccessingSecurityScopedResource()
            message = "Could not save folder access: \(error.localizedDescription)"
            return
        }
        #endif
        let scanRoots = roots
        let accessURL = grantedURL
        indexing.insert(scope)
        message = ""
        Task {
            let scan = await Task.detached(priority: .userInitiated) { SearchEngine.scan(scope, roots: scanRoots) }.value
            accessURL?.stopAccessingSecurityScopedResource()
            // Keep the last working index when macOS denies folder access.
            if scan.errors.isEmpty || !scan.entries.isEmpty {
                snapshot.entries.removeAll { $0.scope == scope }
                snapshot.entries.append(contentsOf: scan.entries)
                snapshot.refreshed[scope.rawValue] = Date()
                do {
                    try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONEncoder().encode(snapshot).write(to: cache, options: .atomic)
                } catch { message = "Could not save index: \(error.localizedDescription)" }
            }
            if !scan.errors.isEmpty { message = "Some files could not be read. \(scan.errors[0])" }
            indexing.remove(scope)
            selected = 0
        }
    }
    func open(reveal: Bool = false) {
        let items = results
        guard items.indices.contains(selected) else { return }
        #if APP_STORE_BUILD
        var accessedFolder: URL?
        var stale = false
        if let data = UserDefaults.standard.data(forKey: "folderBookmark.\(items[selected].scope.rawValue)"),
           let folder = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
           folder.startAccessingSecurityScopedResource() {
            accessedFolder = folder
        }
        defer { accessedFolder?.stopAccessingSecurityScopedResource() }
        #endif
        let url = URL(fileURLWithPath: items[selected].path)
        guard FileManager.default.fileExists(atPath: url.path) else { message = "This item moved or was deleted. Refresh its folder index."; return }
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        else if !NSWorkspace.shared.open(url) { message = "Could not open this item."; return }
        NSApp.keyWindow?.orderOut(nil)
    }
}

struct SearchView: View {
    @ObservedObject var model: SearchModel
    @FocusState private var focused: Bool
    var body: some View {
        let results = model.results
        let hasQuery = model.query.contains { !$0.isWhitespace }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find an app or download…", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 25)).focused($focused)
                Text("⌥ SPACE").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
            }.padding(22)
            HStack {
                Picker("Search in", selection: $model.scope) {
                    Text("All").tag(nil as SearchScope?)
                    ForEach(SearchScope.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.pickerStyle(.segmented).frame(width: 300)
                Spacer()
                Menu {
                    ForEach(SearchScope.allCases, id: \.self) { scope in
                        Button("Refresh \(scope.rawValue)") { model.refresh(scope) }.disabled(model.indexing.contains(scope))
                    }
                } label: { Label("Refresh index", systemImage: "arrow.clockwise") }.fixedSize()
            }.padding(.horizontal, 22).padding(.bottom, 16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 3) {
                        if !hasQuery {
                            VStack(spacing: 12) {
                                Image(systemName: "magnifyingglass").font(.system(size: 30)).foregroundStyle(.secondary)
                                Text("Type to find an app or download.").font(.headline)
                            }.frame(maxWidth: .infinity).padding(.vertical, 80)
                        } else if results.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: model.indexing.isEmpty ? "tray" : "arrow.trianglehead.2.clockwise.rotate.90").font(.system(size: 30)).foregroundStyle(.secondary)
                                Text(model.indexing.isEmpty ? "No matching items" : "Building your index…").font(.headline)
                                Text("Search filenames in Applications and Downloads.\nUse Refresh index to pick up new or moved items.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity).padding(.vertical, 80)
                        }
                        ForEach(results) { entry in
                            let index = results.firstIndex(where: { $0.id == entry.id })!
                            HStack(spacing: 12) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.path)).resizable().frame(width: 32, height: 32)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                    Text(entry.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                if index == model.selected { Image(systemName: "return").foregroundStyle(.secondary) }
                            }.padding(10).background(index == model.selected ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle()).onTapGesture { model.selected = index; model.open() }
                                .contextMenu { Button("Reveal in Finder") { model.selected = index; model.open(reveal: true) } }
                                .id(entry.id)
                        }
                    }.padding(10)
                }.onChange(of: model.selected) { _, value in
                    guard results.indices.contains(value) else { return }
                    withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(results[value].id) }
                }.onChange(of: model.query) { _, _ in
                    if let first = results.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if !model.message.isEmpty { Text(model.message).foregroundStyle(.orange).lineLimit(3) }
                HStack {
                    if model.indexing.isEmpty {
                        Text("\(results.count) results · \(model.snapshot.entries.count) indexed items")
                    } else {
                        ProgressView().controlSize(.mini)
                        Text("Indexing \(model.indexing.map(\.rawValue).sorted().joined(separator: " & "))…")
                    }
                    Spacer()
                    Text("↑↓ select   ↵ open   ⌘↵ reveal   esc close")
                }
            }.font(.system(size: 11)).foregroundStyle(.secondary).padding(14)
        }.frame(width: 680, height: 540).background(.regularMaterial)
            .onAppear { focused = true }
            .onChange(of: model.query) { _, _ in model.selected = 0 }
            .onChange(of: model.scope) { _, _ in model.selected = 0 }
    }
}

final class CommandPanel: NSPanel { override var canBecomeKey: Bool { true } }

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = SearchModel()
    var panel: CommandPanel!
    var statusItem: NSStatusItem!
    var hotKey: EventHotKeyRef?
    var eventHandler: EventHandlerRef?
    var monitor: Any?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = CommandPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 540), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: SearchView(model: model))
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 16
        panel.contentView?.layer?.masksToBounds = true
        panel.delegate = self
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "magnifyingglass.circle.fill", accessibilityDescription: "Retriever search")
        let menu = NSMenu()
        for (title, action) in [("Search…   ⌥ Space", #selector(showSearch)), ("Refresh Applications", #selector(refreshApplications)), ("Refresh Downloads", #selector(refreshDownloads)), ("Quit Retriever", #selector(quit))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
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
            guard let self, self.panel.isKeyWindow else { return event }
            switch event.keyCode {
            case 53: self.panel.orderOut(nil)
            case 125: self.model.selected = min(self.model.selected + 1, max(0, self.model.results.count - 1))
            case 126: self.model.selected = max(0, self.model.selected - 1)
            case 36, 76: self.model.open(reveal: event.modifierFlags.contains(.command))
            default: return event
            }
            return nil
        }
        #if APP_STORE_BUILD
        if model.snapshot.entries.isEmpty { model.message = "Use Refresh index to choose Applications or Downloads and grant folder access." }
        #else
        for scope in SearchScope.allCases where model.snapshot.refreshed[scope.rawValue] == nil { model.refresh(scope) }
        #endif
        showSearch()
    }
    func toggleSearch() { if panel.isVisible { panel.orderOut(nil) } else { showSearch() } }
    @objc func showSearch() {
        model.query = ""
        model.selected = 0
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.midY - panel.frame.height / 2 + 60))
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func refreshApplications() { model.refresh(.applications) }
    @objc func refreshDownloads() { model.refresh(.downloads) }
    @objc func quit() { NSApp.terminate(nil) }
    func windowDidResignKey(_ notification: Notification) { panel.orderOut(nil) }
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
