#!/usr/bin/env python3
"""Reproduce stale rows, then verify the current SearchView using rendered-image OCR."""
from pathlib import Path
import subprocess
import tempfile

repo = Path(__file__).resolve().parent.parent
out = Path(tempfile.mkdtemp(prefix="retriever-rendering-"))
source = (repo / "Sources/Retriever/main.swift").read_text()
source = source[:source.index("final class CommandPanel:")]
a = source.index("    init() {")
b = source.index("    func refresh(", a)
source = source[:a] + '''    init() {
        snapshot.entries = ["Activity Monitor", "Calendar", "Dictionary", "Doing Pages", "FaceTime", "Google Chrome", "Pages", "Safari"].map { SearchEntry(path: "/Applications/\\($0).app", name: $0, scope: .applications) }
    }
''' + source[b:]
footer = (repo / "scripts/search-rendering-harness.swift").read_text()
for variant in ["Original", "Fixed"]:
    code = source
    if variant == "Original":
        code = code.replace("VStack(spacing: 3)", "LazyVStack(spacing: 3)")
        needle = "ForEach(results) { entry in\n                            let index = results.firstIndex(where: { $0.id == entry.id })!"
        assert needle in code, "Update reproduction transform after SearchView refactoring"
        code = code.replace(needle, "ForEach(Array(model.results.enumerated()), id: \\.element.id) { index, entry in")
        code = code.replace(".id(entry.id)", ".id(index)")
    folder = out / variant
    folder.mkdir()
    main = folder / "main.swift"
    main.write_text("import Vision\n" + code + footer.replace("VARIANT", variant).replace("OUTPUT_DIR", str(out)))
    binary = folder / "check"
    subprocess.run(["swiftc", "-o", str(binary), str(main), str(repo / "Sources/Retriever/SearchIndex.swift")], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
print(f"PASS: original stale label reproduced; fixed label verified. Images: {out}")
