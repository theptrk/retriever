#!/usr/bin/env python3
"""Reproduce stale rows, then verify the current SearchView using rendered-image OCR."""
from pathlib import Path
import subprocess
import tempfile

repo = Path(__file__).resolve().parent.parent
out = Path(tempfile.mkdtemp(prefix="retriever-rendering-"))
def fixture(source):
    source = source[:source.index("final class CommandPanel:")]
    a = source.index("    init() {")
    b = source.index("    func refresh(", a)
    return source[:a] + '''    init() {
        snapshot.entries = ["Activity Monitor", "Calendar", "Dictionary", "Doing Pages", "FaceTime", "Google Chrome", "Pages", "Safari"].map { SearchEntry(path: "/Applications/\\($0).app", name: $0, scope: .applications) }
    }
''' + source[b:]
source = fixture((repo / "Sources/Retriever/main.swift").read_text())
legacy = fixture(subprocess.check_output(["git", "show", "v0.2.1:Sources/Retriever/main.swift"], cwd=repo, text=True))
footer = (repo / "scripts/search-rendering-harness.swift").read_text()
for variant in ["Original", "Fixed", "Dark", "Accessible"]:
    code = source
    if variant == "Original":
        code = legacy
        code = code.replace("VStack(spacing: 3)", "LazyVStack(spacing: 3)")
        needle = "ForEach(results) { entry in\n                            let index = results.firstIndex(where: { $0.id == entry.id })!"
        assert needle in code, "Update reproduction transform after SearchView refactoring"
        code = code.replace(needle, "ForEach(Array(model.results.enumerated()), id: \\.element.id) { index, entry in")
        code = code.replace(".id(entry.id)", ".id(index)")
    if variant != "Original":
        code = code.replace('scope: .applications) }', 'scope: .applications) } + [SearchEntry(path: "/Downloads/__init__.py", name: "__init__.py", scope: .downloads), SearchEntry(path: "/Downloads/chrome-installer.dmg", name: "chrome-installer.dmg", scope: .downloads), SearchEntry(path: "/Downloads/dark mode wallpaper.png", name: "dark mode wallpaper.png", scope: .downloads)]', 1)
    if variant == "Accessible":
        code = code.replace('@Environment(\\.accessibilityReduceTransparency) private var reduceTransparency', 'private let reduceTransparency = true')
        code = code.replace('@Environment(\\.accessibilityReduceMotion) private var reduceMotion', 'private let reduceMotion = true')
    folder = out / variant
    folder.mkdir()
    main = folder / "main.swift"
    extra_checks = "" if variant == "Original" else '''
        model.query = "Doing"
        renderExtra(SearchView(model: model).actions, name: "Actions", expected: ["Doing Pages", "Reveal in Finder", "Quick Look", "Copy Path", "Reset Learned Ranking"])
        renderExtra(SearchView(model: model).indexStatus, name: "Index", expected: ["Search index", "Applications", "Downloads", "Refresh", "Reset Learned Ranking"])
        renderExtra(RetrieverSettings(model: model).frame(width: 570, height: 790), name: "Settings", expected: ["Search Locations", "Applications", "Downloads", "Desktop", "Documents", "Add Folder", "Learn from what I open", "Reset Learned Ranking"])
        model.query = "missing"
        model.scope = .downloads
        renderExtra(SearchView(model: model), name: "Recovery", expected: ["No matches in Downloads", "Search All", "Refresh Downloads"])
        model.enterClipboard()
        renderExtra(SearchView(model: model), name: "ClipboardEmpty", expected: ["Clipboard History", "Save Clipboard", "No saved items"])
        model.persistChanges = false
        let board = NSPasteboard.withUniqueName()
        model.pasteboard = board
        board.clearContents()
        board.setString("Example copied text", forType: .string)
        model.saveClipboardItem()
        renderExtra(SearchView(model: model), name: "ClipboardResults", expected: ["Clipboard History", "Save Clipboard", "Example copied text"])
        board.releaseGlobally()

    '''
    extra_methods = "" if variant == "Original" else '''
    func renderExtra<V: View>(_ view: V, name: String, expected: [String]) {
        let host = NSHostingView(rootView: view.environment(\\.colorScheme, "VARIANT" == "Dark" ? .dark : .light).background("VARIANT" == "Dark" ? Color(white: 0.12) : Color.white))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("No bitmap") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try! VNImageRequestHandler(cgImage: bitmap.cgImage!).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\\n")
        for label in expected { precondition(text.contains(label), "Missing " + label + " in " + text) }
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "OUTPUT_DIR/VARIANT-" + name + ".png"))
        print("PASS rendered", name)
    }
    '''
    rendered_footer = footer.replace("EXTRA_CHECKS", extra_checks).replace("EXTRA_METHODS", extra_methods)
    main.write_text("import Vision\n" + code + "\nfinal class CommandPanel: NSPanel {}\n" + rendered_footer.replace("MODEL_HEIGHT", "540" if variant == "Original" else "model.panelHeight").replace("VARIANT", variant).replace("OUTPUT_DIR", str(out)))
    binary = folder / "check"
    subprocess.run(["swiftc", "-o", str(binary), str(main), str(repo / "Sources/Retriever/SearchIndex.swift"), str(repo / "Sources/Retriever/ClipboardHistory.swift")], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
print(f"PASS: original stale label reproduced; fixed label verified. Images: {out}")
