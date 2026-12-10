@MainActor final class ReproDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let model = SearchModel()
    func inspect(_ phase: String) {
        print("PHASE", phase, "RESULTS", model.results.map(\.name))
        func walk(_ object: Any, _ depth: Int) {
            guard depth < 20, let ax = object as? NSAccessibilityProtocol else { return }
            print(String(repeating: " ", count: depth), ax.accessibilityRole()?.rawValue ?? "?", ax.accessibilityLabel() ?? "", ax.accessibilityValue() ?? "")
            for child in ax.accessibilityChildren() ?? [] { walk(child, depth + 1) }
        }
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        view.display()
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if phase == "AFTER", let cgImage = bitmap.cgImage {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                try! VNImageRequestHandler(cgImage: cgImage).perform([request])
                let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                print("RENDERED TEXT", text)
                precondition(model.results.map(\.name) == ["Doing Pages"])
                let expected = "VARIANT" == "Original" ? "Activity Monitor" : "Doing Pages"
                precondition(text.contains(expected), "Expected rendered result: " + expected)
                let unexpected = "VARIANT" == "Original" ? "Doing Pages" : "Activity Monitor"
                precondition(!text.contains(unexpected), "Unexpected rendered result: " + unexpected)
            }
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "OUTPUT_DIR/VARIANT-\(phase).png"))
        }
        walk(view, 0)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 680, height: 540), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Retriever VARIANT Reproduction"
        window.contentView = NSHostingView(rootView: SearchView(model: model))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.inspect("BEFORE")
            self.model.query = "Doing"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.inspect("AFTER"); NSApp.terminate(nil) }
        }
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = ReproDelegate()
    app.delegate = delegate
    app.run()
}
