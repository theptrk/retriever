# Retriever

> [!TIP]
> **Build it yourself with AI:** [Read the prompt to recreate Retriever](prompt-to-recreate.md), including the search and UI regression tests that prevent stale results.

A small native macOS menu-bar app for finding applications and downloads. It keeps its own local filename index, with no Spotlight dependency, server, account, or third-party packages.

## Download and install

**[Download Retriever for Apple Silicon](https://github.com/theptrk/retriever/releases/latest/download/Retriever-macOS-AppleSilicon.zip)** · [All releases](https://github.com/theptrk/retriever/releases)

Requires **macOS 14 or newer** and an **Apple Silicon Mac** (M-series) for the prebuilt ZIP. Intel users can build from source on their Mac; an Intel binary is not included in this release.

1. Download the ZIP and double-click it to extract **Retriever.app**.
2. If updating, quit the running Retriever from its menu-bar menu.
3. Drag **Retriever.app** into **Applications**, replacing the old copy if prompted.
4. Open Retriever. Click its menu-bar magnifying glass or press **Option–Space**.
5. Allow Downloads access if macOS requests it. Search for an app you have installed.

**Signing:** this release is ad-hoc signed, not Developer ID signed or Apple-notarized. macOS may block its first launch. If you trust this source, after attempting to open it, use **System Settings → Privacy & Security → Open Anyway** for Retriever. See [Apple’s explanation of opening downloaded apps](https://support.apple.com/en-us/102445). Building from source is also supported below.

The release includes `SHA256SUMS.txt` for checking the downloaded ZIP:

```sh
cd ~/Downloads
shasum -a 256 -c SHA256SUMS.txt
```

Download both release assets into the same folder before running that command. To start Retriever at login, add it in **System Settings → General → Login Items**.

## Use

| Action | Shortcut or control |
| --- | --- |
| Open or close search | Option–Space, or menu-bar icon → Search |
| Select a result | Up / Down |
| Open selected result | Return, or click it |
| Reveal selected result in Finder | Command–Return |
| Close panel | Escape |
| Restrict search | All / Applications / Downloads |
| Rebuild an index | Refresh index → Applications or Downloads |

The panel starts with **“Type to find an app or download.”** Results appear only after a non-whitespace character is entered. Clearing the query hides them again; scope and refresh controls remain available.

The first launch indexes `/Applications`, `/System/Applications`, `~/Applications`, and `~/Downloads`. Downloads includes nested folders. Hidden files and package internals are skipped; application bundles are treated as single results.

Later launches reuse the saved index. **Refresh after installing, moving, or deleting files.** If Option–Space is already used by another app, use the menu bar or free the shortcut.

## How search works

Retriever scans directories using Foundation’s `FileManager`, then searches the in-memory index. It matches filenames, ignoring case and accents. Every query word must occur in the name. Exact matches rank first, followed by prefixes and other substring matches, with alphabetical ordering to break ties. Up to 80 results are displayed.

The current application name comes from the `.app` filename without its extension. Finder-localized names and bundle display-name aliases are not indexed separately. There is no fuzzy matching or file-content search.

The index is stored at `~/Library/Application Support/Retriever/index.json`. Scanning runs in the background. A completely failed scan retains the previous index; partial failures display an error and keep the readable results. The app does not upload your index or filenames.

## Build from source

Install Xcode with a Swift toolchain supporting macOS 14, then:

```sh
git clone https://github.com/theptrk/retriever.git
cd retriever
./scripts/build-app.sh
open dist/Retriever.app
```

The script builds for your Mac’s architecture and creates an ad-hoc signed app at `dist/Retriever.app`.

```sh
swift test
python3 scripts/verify-search-rendering.py
```

The rendering check needs a macOS graphical session, Python 3, and the Swift compiler. It renders the old and current result views and uses Apple Vision OCR to assert their displayed labels. It saves before-and-after images in a temporary directory.

## Code organization

| File | Purpose |
| --- | --- |
| `Sources/Retriever/main.swift` | SwiftUI search panel, AppKit menu bar/window, global shortcut, index persistence, open/reveal actions |
| `Sources/Retriever/SearchIndex.swift` | Directory scanning, index models, matching and ranking |
| `Tests/RetrieverTests/SearchTests.swift` | Search, scanning and persistence tests |
| `scripts/build-app.sh` | Local app packaging |
| `scripts/verify-search-rendering.py` | Reproduces and checks the stale-result UI regression |
| `project.yml`, `Release/`, `Resources/` | Optional XcodeGen/App Store sandbox configuration, metadata and icons |

“Native macOS APIs” means Apple’s platform frameworks: **SwiftUI** for the interface, **AppKit** for the menu bar, windows, icons and opening files, **Foundation** for filesystem access, and **Carbon** for the global keyboard shortcut.

The optional App Store build uses folder pickers and security-scoped bookmarks instead of the local build’s direct folder access. To archive it, install XcodeGen and run `RETRIEVER_TEAM_ID=YOUR_TEAM_ID ./scripts/archive-testflight.sh`, configuring your own bundle ID and signing account as appropriate. GitHub downloads do not require TestFlight or an invitation.

## The stale-result bug and its regression check

An earlier view could show **Activity Monitor** after searching for **Doing**, even though the search function had correctly returned **Doing Pages**. The row implementation mixed application-path identity with positional `.id(index)` identity in a lazy stack.

The fix uses consistent application-path identities and a non-lazy stack for the capped results. Verification covers both search results across 43 application names and the actual rendered label. See the [reproduction record and screenshots](verification/doing-pages.md).

## Feedback

[Open an issue](https://github.com/theptrk/retriever/issues) with your macOS version, Retriever version, query, expected result, and actual result. For missing apps, include which Applications folder contains the app and whether refreshing changes the result. Redact private filenames and paths from screenshots.
