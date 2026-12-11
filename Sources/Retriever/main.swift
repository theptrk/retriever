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
    @Published var maxPanelHeight: CGFloat = 650
    let preview = PreviewController()
    var persistChanges = true
    var writePath: (String) -> Void = {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string)
    }
    var launchURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var revealURL: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var results: [SearchEntry] { SearchEngine.results(snapshot.entries, query: query, scope: scope, usage: snapshot.usage ?? [:]) }
    var selectedEntry: SearchEntry? { results.indices.contains(selected) ? results[selected] : nil }
    var hasQuery: Bool { !SearchEngine.normalized(query).isEmpty }
    var listHeight: CGFloat { min(CGFloat(min(results.count, 7)) * 58 + 16, max(58, maxPanelHeight - 158 - (message.isEmpty ? 0 : 56))) }
    var panelHeight: CGFloat {
        158 + (hasQuery ? results.isEmpty ? 158 : listHeight : 50) + (message.isEmpty ? 0 : 56)
    }
    func save() {
        guard persistChanges else { return }
        do {
            try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: cache, options: .atomic)
        } catch { message = "Could not save index: \(error.localizedDescription)" }
    }
    func resetRanking() { snapshot.usage = nil; save(); notice = "Learned ranking reset"; actionsOpen = false }
    func copyPath() {
        guard let entry = selectedEntry else { return }
        writePath(entry.path)
        actionsOpen = false; notice = "Path copied"
    }
    func refreshCurrent() {
        if let scope { refresh(scope) } else { SearchScope.allCases.forEach(refresh) }
    }
    func beginAccess(_ entry: SearchEntry) -> URL? {
        #if APP_STORE_BUILD
        var stale = false
        if let data = UserDefaults.standard.data(forKey: "folderBookmark.\(entry.scope.rawValue)"),
           let folder = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
           folder.startAccessingSecurityScopedResource() { return folder }
        #endif
        return nil
    }
    func quickLook() {
        guard let entry = selectedEntry else { return }
        let folder = beginAccess(entry)
        guard FileManager.default.fileExists(atPath: entry.path) else {
            folder?.stopAccessingSecurityScopedResource(); message = "This item moved or was deleted. Refresh its folder index."; return
        }
        actionsOpen = false
        preview.show(URL(fileURLWithPath: entry.path), access: folder)
    }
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
                save()
            }
            if !scan.errors.isEmpty { message = "Some files could not be read. \(scan.errors[0])" }
            indexing.remove(scope)
            selected = 0
            if scan.errors.isEmpty { notice = "\(scope.rawValue) updated just now" }
        }
    }
    func open(reveal: Bool = false) {
        let items = results
        guard items.indices.contains(selected) else { return }
        let entry = items[selected]
        let accessedFolder = beginAccess(entry)
        defer { accessedFolder?.stopAccessingSecurityScopedResource() }
        let url = URL(fileURLWithPath: items[selected].path)
        guard FileManager.default.fileExists(atPath: url.path) else { message = "This item moved or was deleted. Refresh its folder index."; return }
        if reveal { revealURL(url) }
        else if !launchURL(url) { message = "Could not open this item."; return }
        if !reveal {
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
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.path)).resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                title.font(.system(size: 14)).lineLimit(1)
                Text(duplicate ? entry.path : entry.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if selected { Image(systemName: "return").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12).frame(height: 56)
        .background(selected ? Color.accentColor.opacity(0.18) : hovered ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.accentColor.opacity(0.55) : .clear, lineWidth: 1))
        .contentShape(Rectangle()).onHover { hovered = $0 }.help(entry.path)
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
        let results = model.results
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find an app or download…", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 23)).focused($focused)
                    .accessibilityLabel("Search applications and downloads")
                if model.hasQuery {
                    Button { model.query = ""; focused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
                }
                Text("⌥ SPACE").font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
            }.padding(.horizontal, 22).frame(height: 66)
            HStack {
                Picker("Search in", selection: $model.scope) {
                    Text("All").tag(nil as SearchScope?)
                    ForEach(SearchScope.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.pickerStyle(.segmented).frame(width: 310)
                Spacer()
                Button { model.statusOpen.toggle() } label: {
                    Label(model.indexing.isEmpty ? "Index" : "Indexing…", systemImage: "arrow.clockwise")
                }.buttonStyle(.plain).font(.system(size: 12)).help("Index status and refresh")
                .popover(isPresented: $model.statusOpen) { indexStatus }
            }.padding(.horizontal, 20).frame(height: 38)
            Divider()
            if !model.hasQuery {
                Text("Type to find an app or download.").font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: 50)
            } else if results.isEmpty {
                VStack(spacing: 12) {
                    Text(model.indexing.isEmpty ? "No matches in \(model.scope?.rawValue ?? "All")" : "Building your index…").font(.headline)
                    Text("Try another name or refresh this folder.").font(.system(size: 12)).foregroundStyle(.secondary)
                    HStack {
                        if model.scope != nil { Button("Search All") { model.scope = nil; focused = true } }
                        Button("Refresh \(model.scope?.rawValue ?? "All")") { model.refreshCurrent() }.disabled(!model.indexing.isEmpty)
                    }
                }.frame(maxWidth: .infinity).frame(height: 158)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(results) { entry in
                                let index = results.firstIndex(where: { $0.id == entry.id })!
                                ResultRow(entry: entry, query: model.query, selected: index == model.selected,
                                          duplicate: results.filter { $0.name == entry.name }.count > 1)
                                    .onTapGesture { model.selected = index; model.open() }
                                    .contextMenu {
                                        Button("Open") { model.selected = index; model.open() }
                                        Button("Reveal in Finder") { model.selected = index; model.open(reveal: true) }
                                        Button("Quick Look") { model.selected = index; model.quickLook() }
                                        Button("Copy Path") { model.selected = index; model.copyPath() }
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
            if !model.message.isEmpty {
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
        }.frame(width: 640)
            .background { if reduceTransparency { Color(nsColor: .windowBackgroundColor) } else { Rectangle().fill(.regularMaterial) } }
            .onAppear { focused = true }
            .onChange(of: model.query) { _, _ in model.selected = 0; model.actionsOpen = false; model.notice = "" }
            .onChange(of: model.scope) { _, _ in model.selected = 0; model.actionsOpen = false; focused = true }
            .onChange(of: model.actionsOpen) { _, shown in if !shown { focused = true } }
            .onChange(of: model.statusOpen) { _, shown in if !shown { focused = true } }
    }
    var actions: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let entry = model.selectedEntry {
                Text(entry.name).font(.headline)
                Text(entry.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Divider()
                Button("Open                         ↵") { model.open() }.keyboardShortcut(.defaultAction)
                Button("Reveal in Finder      ⌘↵") { model.open(reveal: true) }.keyboardShortcut(.return, modifiers: .command)
                Button("Quick Look               ⌘Y") { model.quickLook() }.keyboardShortcut("y", modifiers: .command)
                Button("Copy Path") { model.copyPath() }
                Divider()
                Button("Reset Learned Ranking") { model.resetRanking() }
            }
        }.buttonStyle(.plain).padding(18).frame(width: 290, alignment: .leading)
    }
    var indexStatus: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Search index").font(.headline)
            ForEach(SearchScope.allCases, id: \.self) { scope in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(scope.rawValue).fontWeight(.medium)
                        Spacer()
                        Button("Refresh") { model.refresh(scope) }.disabled(model.indexing.contains(scope))
                    }
                    Text("\(model.snapshot.entries.filter { $0.scope == scope }.count) items").font(.caption)
                    if model.indexing.contains(scope) { Text("Updating…").font(.caption) }
                    else if let date = model.snapshot.refreshed[scope.rawValue] {
                        Text("Updated \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    } else { Text("Not indexed yet").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Divider()
            Text("Ranking learns from what you open for each query, on this Mac only.").font(.caption).foregroundStyle(.secondary)
            Button("Reset Learned Ranking") { model.resetRanking() }
        }.padding(18).frame(width: 300)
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
            guard let self else { return event }
            return self.handleKey(event)
        }
        #if APP_STORE_BUILD
        if model.snapshot.entries.isEmpty { model.message = "Use Refresh index to choose Applications or Downloads and grant folder access." }
        #else
        for scope in SearchScope.allCases where model.snapshot.refreshed[scope.rawValue] == nil { model.refresh(scope) }
        #endif
        showSearch()
    }
    func handleKey(_ event: NSEvent) -> NSEvent? {
            guard event.window === self.panel || (self.panel.isVisible && (self.model.actionsOpen || self.model.statusOpen)) else { return event }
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
            case 125: self.model.selected = min(self.model.selected + 1, max(0, self.model.results.count - 1))
            case 126: self.model.selected = max(0, self.model.selected - 1)
            case 36, 76: self.model.open(reveal: event.modifierFlags.contains(.command))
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
    @objc func showSearch() {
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
    @objc func refreshApplications() { model.refresh(.applications) }
    @objc func refreshDownloads() { model.refresh(.downloads) }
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
