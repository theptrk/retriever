#!/usr/bin/env python3
"""Exercise production panel, keyboard routing, popovers and Quick Look in an isolated app."""
from pathlib import Path
import subprocess, tempfile
repo = Path(__file__).resolve().parent.parent
out = Path(tempfile.mkdtemp(prefix='retriever-interactions-'))
source = (repo / 'Sources/Retriever/main.swift').read_text()
source = source[:source.rindex('MainActor.assumeIsolated {')]
a = source.index('    init() {')
b = source.index('    func refresh(', a)
source = source[:a] + '''    init() {
        persistChanges = false
        snapshot.refreshed = ["Applications": Date(), "Downloads": Date()]
        snapshot.entries = ["Activity Monitor", "Calendar", "Dictionary", "Doing Pages", "FaceTime", "Google Chrome", "Pages", "Safari"].map { SearchEntry(path: "/Applications/\\($0).app", name: $0, scope: .applications) }
    }
''' + source[b:]
harness = r'''
@MainActor final class InteractionCheck {
    let driver = AppDelegate()
    var top: CGFloat = 0
    var opened: URL?
    var revealed: URL?
    let board = NSPasteboard.withUniqueName()
    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: driver.panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        _ = driver.handleKey(event)
    }
    func later(_ block: @escaping @MainActor @Sendable () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: block) }
    func start() {
        driver.model.pasteboard = board
        later {
            self.driver.model.message = ""
            self.driver.resizePanel()
            self.top = self.driver.panel.frame.maxY
            precondition(self.driver.panel.frame.height == 208)
            precondition(self.driver.panel.firstResponder is NSTextView, "Search field must receive focus")
            self.driver.model.query = "a"
            self.later {
                precondition(abs(self.driver.panel.frame.maxY - self.top) < 1, "Top edge moved")
                precondition(self.driver.panel.frame.height > 208)
                self.key(125)
                precondition(self.driver.model.selected == 1)
                self.key(126)
                precondition(self.driver.model.selected == 0)
                self.driver.model.query = "Doing"
                self.later { self.actions() }
            }
        }
    }
    func actions() {
        precondition(driver.model.selectedEntry?.name == "Doing Pages")
        precondition(abs(driver.panel.frame.maxY - top) < 1)
        key(40, .command)
        precondition(driver.model.actionsOpen)
        later {
            self.key(53)
            precondition(!self.driver.model.actionsOpen)
            self.driver.model.statusOpen = true
            self.key(53)
            precondition(!self.driver.model.statusOpen)
            self.driver.model.actionsOpen = false
            self.driver.panel.makeKeyAndOrderFront(nil)
            self.later { self.preview() }
        }
    }
    func preview() {
        // A PDF generated within the test is readable and never launches another app.
        let url = URL(fileURLWithPath: "OUTPUT_DIR/Preview Fixture.pdf")
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        try! view.dataWithPDF(inside: view.bounds).write(to: url)
        driver.model.snapshot.entries = [SearchEntry(path: url.path, name: "Preview Fixture", scope: .downloads)]
        driver.model.query = "preview"
        driver.model.launchURL = { self.opened = $0; return true }
        driver.model.revealURL = { self.revealed = $0 }
        later {
            self.driver.panel.makeKeyAndOrderFront(nil)
            self.key(16, .command)
            self.later {
                precondition(self.driver.model.preview.panel?.isVisible == true, "Preview did not open")
                precondition(self.driver.model.preview.previewView?.previewItem?.previewItemURL == url)
                self.driver.model.preview.panel?.close()
                self.later {
                    precondition(self.driver.panel.isVisible && self.driver.panel.firstResponder is NSTextView, "Search field not restored")
                    self.key(36, .command)
                    precondition(self.revealed == url)
                    self.driver.panel.makeKeyAndOrderFront(nil)
                    self.key(36)
                    precondition(self.opened == url)
                    precondition(self.driver.model.snapshot.usage?[SearchEngine.usageKey("preview", url.path)]?.count == 1)
                    self.driver.model.resetRanking()
                    precondition(self.driver.model.snapshot.usage == nil)
                    self.driver.showSearch()
                    self.later {
                        precondition(self.driver.model.results.isEmpty)
                        precondition(self.driver.panel.frame.height == 208)
                        self.key(UInt16(kVK_ANSI_Comma), .command)
                        precondition(!self.driver.panel.isVisible)
                        let settings = NSApp.windows.first { $0.title == "Retriever Settings" }
                        precondition(settings?.isVisible == true, "Command-Comma did not open Settings")
                        settings?.close()
                        self.checkClipboard()
                    }
                }
            }
        }
    }
    func checkClipboard() {
        driver.showSearch()
        driver.model.query = SearchModel.clipboardCommand
        key(36)
        precondition(driver.model.showingClipboard)
        board.clearContents()
        board.setString("Older fixture", forType: .string)
        later {
            precondition(self.driver.model.clipboardEntries.isEmpty, "Copying must not save in the background")
            precondition(self.driver.panel.firstResponder is NSTextView, "Clipboard field must receive focus")
            self.driver.model.saveClipboardItem()
            self.board.clearContents()
            self.board.setString("Newer fixture", forType: .string)
            self.driver.model.saveClipboardItem()
            precondition(self.driver.model.clipboardResults.map(\.text) == ["Newer fixture", "Older fixture"])
            self.driver.model.query = "older"
            precondition(self.driver.model.clipboardResults.map(\.text) == ["Older fixture"])
            self.driver.model.query = ""
            self.later {
                self.key(125)
                self.key(36)
                precondition(self.board.string(forType: .string) == "Older fixture")
                precondition(!self.driver.panel.isVisible)
                self.driver.showSearch()
                self.key(53)
                precondition(!self.driver.panel.isVisible)
                precondition(self.driver.model.clipboardEntries.count == 2)
                self.driver.showSearch()
                self.driver.model.query = "how to change to dark mode"
                precondition(self.driver.model.selectedEntry?.id == SearchEntry.appearance.id)
                if ProcessInfo.processInfo.environment["RETRIEVER_CHECK_APPEARANCE_LIVE"] == "1" {
                    self.driver.model.launchURL = { url in
                        let opened = NSWorkspace.shared.open(url)
                        precondition(opened, "macOS declined the Appearance link")
                        return opened
                    }
                }
                self.key(36)
                precondition(!self.driver.panel.isVisible)
                if ProcessInfo.processInfo.environment["RETRIEVER_CHECK_APPEARANCE_LIVE"] != "1" {
                    precondition(self.opened?.absoluteString == SearchEntry.appearance.path)
                }
                self.board.releaseGlobally()
                print("PASS: Settings, explicit clipboard save, filtering, keyboard restore, and search interactions")
                NSApp.terminate(nil)
            }
        }
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let check = InteractionCheck()
    app.delegate = check.driver
    check.start()
    app.run()
}
'''
main = out / 'main.swift'
main.write_text(source + harness.replace('OUTPUT_DIR', str(out)))
binary = out / 'check'
subprocess.run(['swiftc', '-o', str(binary), str(main), str(repo / 'Sources/Retriever/SearchIndex.swift'), str(repo / 'Sources/Retriever/ClipboardHistory.swift')], check=True)
subprocess.run([str(binary)], check=True, timeout=60)
