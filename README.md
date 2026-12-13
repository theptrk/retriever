# Retriever

> [!TIP]
> **Build it yourself with AI:** [Read the prompt to recreate Retriever](prompt-to-recreate.md), including the search and UI regression tests that prevent stale results.

A small native macOS menu-bar app for finding applications, files, and common settings. It keeps its own local filename index, with no Spotlight dependency, server, account, or third-party packages.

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
| Close panel / dismiss actions | Escape |
| Contextual actions | Command–K |
| Quick Look preview | Command–Y |
| Copy full path / reset learned ranking | Actions menu |
| Restrict search | All, Applications, Downloads, or More for other enabled locations |
| Rebuild an index | Index → Refresh next to a location |
| Open clipboard history | Type `/clipboard` and press Return, or choose Clipboard History in the menu bar |
| Manage folders and ranking | Menu-bar icon → Settings, or Command–Comma in the search panel |

The panel starts with **“Type to find an app, file, or setting.”** Results appear only after a non-whitespace character is entered. Clearing the query hides them again; scope and refresh controls remain available. The panel expands downward to fit results, keeping the search field stationary. Names highlight matching characters; paths appear on hover, in Actions, or alongside duplicate names. File results show their type, location, size, and modification date when available.

Applications and Downloads are enabled by default. Open Settings to enable Desktop or Documents, or use **Add Folder…** to choose another location, such as a project folder or a folder in iCloud Drive. **All** searches every enabled location. Select **Choose Folder** when the sandboxed build needs access. Each location can be refreshed independently. Folder scans include nested folders and skip hidden files and package contents.

Later launches reuse the saved index. **Refresh after installing, moving, or deleting files.** If Option–Space is already used by another app, use the menu bar or free the shortcut.

## Find Appearance settings

In **All**, type `appearance`, `dark`, `dark mode`, or `how to change to dark mode` and press Return on **Appearance**. Retriever opens the Appearance pane so you can choose Light, Dark, or Auto.

## Clipboard history

Copy text with Command–C, open Clipboard History, and choose **Save Clipboard** to add it to the list. Retriever keeps the most recent 50 distinct saved items on this Mac, including across restarts. To reuse one, filter the list, select the item, and press Return. Use Command–V in the destination app.

**Clear History** in the clipboard options menu empties the saved list. Your current clipboard stays available.

## How search works

Retriever scans directories using Foundation’s `FileManager`, then searches the in-memory index. It matches filenames, ignoring case and accents. For normal filename matches, every query word must occur in the name. Exact names and aliases rank first, followed by prefixes and other substring matches. Application searches also support initials (`gc` for Google Chrome) and one-edit typos in words of four or more characters (`chorme` for Chrome). Typo matching is deliberately limited to applications. With **Learn from what I open** enabled, the most recently opened result for a query comes first when it still matches that query. Turn learning off in Settings to use filename ranking alone, or choose **Reset Learned Ranking** to clear the local history. Up to 80 results are displayed.

Application indexing uses the bundle display name or Finder-visible name, retaining the bundle filename and bundle name as searchable aliases. There is no file-content search. After upgrading from 0.2.x, refresh both indexes once to populate display-name aliases and file metadata.

The index is stored at `~/Library/Application Support/Retriever/index.json`. Scanning runs in the background. A completely failed scan retains the previous index; partial failures display an error and keep the readable results. The app does not upload your index, filenames, or ranking history. The Index popover shows counts, refresh timestamps, and manual refresh buttons. No-match results offer Search All and a scope-specific refresh; access errors are distinguished from an empty folder.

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
python3 scripts/verify-interactions.py
```

The rendering and interaction checks need a macOS graphical session, Python 3, and the Swift compiler. The rendering check reads the v0.2.1 Git tag to reconstruct the original stale-label bug, then uses Apple Vision OCR on current light, dark, and reduced-transparency views. Fetch tags first if using a shallow checkout. The interaction check exercises the production keyboard handler, anchored panel sizing, action dismissal, native PDF preview, and open/reveal dispatch with isolated fixtures. Both checks avoid changing the real index. Images are saved in temporary directories.

## Code organization

| File | Purpose |
| --- | --- |
| `Sources/Retriever/main.swift` | SwiftUI search panel, AppKit menu bar/window, global shortcut, index persistence, open/reveal actions |
| `Sources/Retriever/SearchIndex.swift` | Directory scanning, index models, matching and ranking |
| `Tests/RetrieverTests/SearchTests.swift` | Search, scanning and persistence tests |
| `scripts/build-app.sh` | Local app packaging |
| `scripts/verify-search-rendering.py` | Rendered regression, empty states, actions, recovery, light/dark and accessibility checks |
| `scripts/verify-interactions.py` | Keyboard routing, sizing, preview and selected-item actions |
| `project.yml`, `Release/`, `Resources/` | Optional XcodeGen/App Store sandbox configuration, metadata and icons |

“Native macOS APIs” means Apple’s platform frameworks: **SwiftUI** for the interface, **AppKit** for the menu bar, windows, icons and opening files, **Foundation** for filesystem access, **Carbon** for the global keyboard shortcut, and **Quick Look** for native file previews.

The optional App Store build uses folder pickers and security-scoped bookmarks instead of the local build’s direct folder access. To archive it, install XcodeGen and run `RETRIEVER_TEAM_ID=YOUR_TEAM_ID ./scripts/archive-testflight.sh`, configuring your own bundle ID and signing account as appropriate. GitHub downloads do not require TestFlight or an invitation.

![Retriever compact search](verification/polish-search-dark.png)

## The stale-result bug and its regression check

An earlier view could show **Activity Monitor** after searching for **Doing**, even though the search function had correctly returned **Doing Pages**. The row implementation mixed application-path identity with positional `.id(index)` identity in a lazy stack.

The fix uses consistent application-path identities and a non-lazy stack for the capped results. Verification covers both search results across 43 application names and the actual rendered label. See the [reproduction record and screenshots](verification/doing-pages.md).

## Feedback

[Open an issue](https://github.com/theptrk/retriever/issues) with your macOS version, Retriever version, query, expected result, and actual result. For missing apps, include which Applications folder contains the app and whether refreshing changes the result. Redact private filenames and paths from screenshots.
