# Prompt to recreate Retriever

Copy the prompt below into your coding assistant. This is a specification for recreating the application, including improvements beyond the current implementation; consult the README for what the released app supports.

---

Build **Retriever**, a native macOS menu-bar application for quickly finding and opening applications, downloaded files, and macOS settings.

## Features

- A menu-bar icon that opens a search panel.
- A global **Option–Space** shortcut that toggles the panel.
- Start with an empty state: **“Type to find an app, file, or setting.”** Show no results for empty or whitespace-only queries, and hide results again when the query is cleared. Keep scope and refresh controls visible.
- Search scopes: **All**, **Applications**, **Downloads**, and **Settings**. Include macOS settings in **All**.
- Explicit controls to refresh the Applications and Downloads indexes independently.
- Index `/Applications`, `/System/Applications`, `~/Applications`, and `~/Downloads`.
- Display each result’s icon and name. Show the path for app and file results and the System Settings pane for settings results.
- Arrow keys select; Return opens; Command–Return reveals app and file results in Finder; Escape closes. Clicking a result opens it. Opening a settings result takes the user to its System Settings pane.
- Save the index locally and restore it on launch.
- Keep indexing off the main thread and display indexing status and access errors.

## Implementation

Use Swift, SwiftUI, and AppKit. Search a local filename index without depending on Spotlight, a backend, an account, or third-party packages.

Match case-insensitively and accent-insensitively. Require every query word to match. Rank exact names first, prefixes second, and other substring matches third, with deterministic alphabetical ordering. Limit displayed results to a reasonable number, such as 80.

Support common settings aliases and spelling variants. The query `dark` should find **Appearance**, where the user can choose **Dark**. The query `wifi` should find **Wi-Fi** without requiring the hyphen.

Treat `.app` bundles as single applications. Do not index their internal files as separate applications. Support the Finder-visible application name when it differs from the bundle filename, retaining the filename as a searchable alias. Skip hidden files and package internals. Downloads should include nested files and folders.

Use native APIs for the menu-bar item, panel, global shortcut, filesystem scanning, file icons, opening files, and revealing results in Finder. Handle a keyboard-shortcut conflict explicitly.

## Interaction polish

- Collapse to a short empty panel; grow downward for results with the search field stationary and keep the panel within the current screen.
- Emphasize matching characters, keep hover distinct from keyboard selection, and show compact type/location metadata. Reveal full paths on demand and distinguish duplicate names.
- Show Open and Actions only with a selected result. Offer Command–K actions, Command–Y Quick Look, Reveal in Finder, Copy Path, and resettable local ranking.
- Support app initials and limited typo tolerance, keeping exact matches ahead of usage-based ranking. Keep blank queries empty regardless of history.
- Put counts and refresh timestamps in an Index popover. No-match states should offer Search All and scope-specific refresh. Explain permission failures and retain the working index on complete failure.
- Verify focus restoration, anchored sizing, preview behavior, light/dark appearance, and reduced motion/transparency.

## Bugs to prevent

A previous implementation correctly returned **Doing Pages** from the search function but displayed **Activity Monitor** after filtering.

Prevent this explicitly:

- Use each result’s unique file path consistently as its SwiftUI identity.
- Never assign a result an additional identity based on its list position, such as `.id(index)`.
- Ensure filtering updates the displayed name, icon, path, selection, and open action together.
- Keep selection valid when the query, scope, or index changes.
- Prevent older asynchronous operations from overwriting newer results.
- Preserve the working index when refresh fails completely. Make partial failures visible.
- Handle missing or moved files gracefully.
- Keep application bundles out of recursive helper-app indexing.
- If sandboxed, request folder access clearly and persist valid security-scoped bookmarks.

## Required verification

Do not claim success based only on search-function tests.

1. Test at least 40 realistic application names, including **Activity Monitor**, **Dictionary**, **Doing Pages**, and **Pages**.
2. Confirm that `Doing`, `doing`, `DOING`, and `Doing Page` return **Doing Pages**, excluding unrelated applications.
3. Test directory scanning with temporary app bundles, including nested helpers that must not become separate results.
4. Test the actual rendered interface: start with Activity Monitor as the first result, then enter `Doing`. Verify that the visible name and path change to Doing Pages. A rendered-view snapshot with text assertions or an end-to-end UI test is appropriate; checking the model alone is insufficient.
5. Verify that Return opens the displayed result and Command–Return reveals that same application.
6. Exercise clearing the query, changing scopes, refreshing while searching, and zero-result searches.
7. For a reported bug, reproduce it first and verify the fix against that reproduction. Distinguish confirmed findings from hypotheses.
8. Verify the packaged build’s executable, version, architecture and signature, and confirm that the published download is accessible.
9. Run `dark` and `wifi` in both **Settings** and **All**. Check that search returns the expected setting, the rendered row shows the correct pane, and pressing Return opens **Appearance** or **Wi-Fi**, respectively.

## Delivery

Produce a runnable `.app` and ZIP with a version number and concise installation instructions. State supported macOS versions and architectures. Clearly disclose signing/notarization status and any first-launch requirements; do not imply an ad-hoc signed build is notarized.

Write a README covering downloads, installation, shortcuts, indexing, search behavior, limitations, code organization, and source builds. Explain which native macOS APIs are used and why.

Provide test results and before-and-after evidence for reproduced bugs. Complete verification yourself before asking me to test. If a check is blocked, investigate another viable verification method and state exactly what remains unverified.
