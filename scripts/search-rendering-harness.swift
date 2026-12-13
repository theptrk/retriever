@MainActor final class ReproDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let model = SearchModel()
    var steps: [(String, String)] {
        "VARIANT" == "Original" ? [("BEFORE", "a"), ("AFTER", "Doing")] :
            [("EMPTY", ""), ("WHITESPACE", "   "), ("FIRST", "D"), ("AFTER", "Doing"), ("CLEARED", ""), ("MISSING", "zzzzmissing"), ("CHROME_ALL", "chrome"), ("CHROME_APPS", "chrome"), ("CHROME_DOWNLOADS", "chrome"), ("DOWNLOAD_FILE", "__init__"), ("APPS_EXCLUDE_FILE", "__init__"), ("CHROME_RETURN", "chrome"), ("SETTING_NAME", "appearance"), ("SETTING_SHORT", "dark"), ("SETTING_ALIAS", "dark mode"), ("SETTING_QUESTION", "how to change to dark mode"), ("SETTING_FILE", "dark mode wallpaper.png")]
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
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "OUTPUT_DIR/VARIANT-\(phase).png"))
        fflush(stdout)
        if phase.hasPrefix("SETTING_") {
            if phase == "SETTING_FILE" {
                precondition(model.results.map(\.name) == ["dark mode wallpaper.png"])
                precondition(!text.contains("Appearance"))
            } else {
                precondition(model.results.first?.id == SearchEntry.appearance.id)
                precondition(text.contains("Appearance") && text.contains("System Settings"))
            }
        } else if phase.hasPrefix("CHROME") || ["DOWNLOAD_FILE", "APPS_EXCLUDE_FILE"].contains(phase) {
            let expected: [String]
            switch phase {
            case "CHROME_ALL": expected = ["Google Chrome", "chrome-installer.dmg"]
            case "CHROME_APPS", "CHROME_RETURN": expected = ["Google Chrome"]
            case "CHROME_DOWNLOADS": expected = ["chrome-installer.dmg"]
            case "DOWNLOAD_FILE": expected = ["__init__.py"]
            default: expected = []
            }
            precondition(Set(model.results.map(\.name)) == Set(expected))
            for name in expected {
                // Vision splits the highlighted underscores/extension; the exact model
                // filename plus the row's file metadata distinguishes it from query text.
                if name == "__init__.py" {
                    precondition(text.contains("PY") && text.contains("Downloads") && text.lowercased().contains("init"))
                } else { precondition(text.contains(name), "Missing rendered result " + name) }
            }
            for name in ["Google Chrome", "chrome-installer.dmg", "__init__.py"] where !expected.contains(name) {
                precondition(!text.contains(name), "Stale or wrong-scope rendered result " + name)
                if name == "__init__.py" { precondition(!text.contains("PY"), "Download row leaked into another scope") }
            }
        } else if phase == "AFTER" {
            precondition(model.results.map(\.name) == ["Doing Pages"])
            let expected = "VARIANT" == "Original" ? "Activity Monitor" : "Doing Pages"
            let unexpected = "VARIANT" == "Original" ? "Doing Pages" : "Activity Monitor"
            precondition(text.contains(expected) && !text.contains(unexpected))
        } else if ["EMPTY", "WHITESPACE", "CLEARED"].contains(phase) {
            precondition(model.results.isEmpty)
            precondition(text.contains("Type to find an app, file, or setting"))
            precondition(!text.contains("No matches"))
            for entry in model.snapshot.entries { precondition(!text.contains(entry.name)) }
            precondition(text.contains("Index") && text.contains("Applications") && text.contains("Downloads"))
        } else if phase == "FIRST" {
            precondition(!model.results.isEmpty && text.contains("Doing Pages"))
        } else if phase == "MISSING" {
            precondition(model.results.isEmpty && text.contains("No matches"))
        }
    }
    func runStep(_ index: Int) {
        guard index < steps.count else { finish(); return }
        switch steps[index].0 {
        case "CHROME_ALL", "SETTING_NAME": model.scope = nil
        case "CHROME_APPS", "APPS_EXCLUDE_FILE", "CHROME_RETURN": model.scope = .applications
        case "CHROME_DOWNLOADS", "DOWNLOAD_FILE": model.scope = .downloads
        default: break
        }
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
