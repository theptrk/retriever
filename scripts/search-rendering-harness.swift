@MainActor final class ReproDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let model = SearchModel()
    var steps: [(String, String)] {
        "VARIANT" == "Original" ? [("BEFORE", "a"), ("AFTER", "Doing")] :
            [("EMPTY", ""), ("WHITESPACE", "   "), ("FIRST", "D"), ("AFTER", "Doing"), ("CLEARED", ""), ("MISSING", "zzzzmissing")]
    }
    func inspect(_ phase: String) {
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        view.display()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("No rendered bitmap") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let cgImage = bitmap.cgImage else { fatalError("No rendered image") }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try! VNImageRequestHandler(cgImage: cgImage).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        print("PHASE", phase, "RESULTS", model.results.map(\.name), "RENDERED", text)
        if phase == "AFTER" {
            precondition(model.results.map(\.name) == ["Doing Pages"])
            let expected = "VARIANT" == "Original" ? "Activity Monitor" : "Doing Pages"
            let unexpected = "VARIANT" == "Original" ? "Doing Pages" : "Activity Monitor"
            precondition(text.contains(expected) && !text.contains(unexpected))
        } else if ["EMPTY", "WHITESPACE", "CLEARED"].contains(phase) {
            precondition(model.results.isEmpty)
            precondition(text.contains("Type to find an app or download"))
            precondition(!text.contains("No matches"))
            for entry in model.snapshot.entries { precondition(!text.contains(entry.name)) }
            precondition(text.contains("Index") && text.contains("Applications") && text.contains("Downloads"))
        } else if phase == "FIRST" {
            precondition(!model.results.isEmpty && text.contains("Doing Pages"))
        } else if phase == "MISSING" {
            precondition(model.results.isEmpty && text.contains("No matches"))
        }
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "OUTPUT_DIR/VARIANT-\(phase).png"))
    }
    func runStep(_ index: Int) {
        guard index < steps.count else { finish(); return }
        model.query = steps[index].1
        if "VARIANT" != "Original" {
            window.setContentSize(NSSize(width: 640, height: MODEL_HEIGHT))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.inspect(self.steps[index].0)
            self.runStep(index + 1)
        }
    }
    func finish() {
        EXTRA_CHECKS
        NSApp.terminate(nil)
    }
    EXTRA_METHODS
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 680, height: 540), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Retriever VARIANT Reproduction"
        let host = NSHostingView(rootView: SearchView(model: model)
            .environment(\.colorScheme, "VARIANT" == "Dark" ? .dark : .light))
        host.sizingOptions = []
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        runStep(0)
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = ReproDelegate()
    app.delegate = delegate
    app.run()
}
