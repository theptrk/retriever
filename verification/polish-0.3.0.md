# Retriever 0.3.0 interaction polish

Implemented compact opening and anchored downward expansion; compact result metadata, duplicate-name paths and hover paths; contextual Open/Actions footer; character highlighting and distinct hover/selection; native Quick Look previews; display-name aliases, initials and bounded one-edit app matching; local per-query frequency/recency ranking with reset; index status, refresh feedback and scoped recovery actions.

Verification:

- Eleven XCTest cases cover existing matching/scanning/persistence, app aliases and display names, initials, typos, exact-match priority, learned ordering, reset, highlight ranges, old-index compatibility, blank queries, and selected open/reveal/copy targets. OS launch and reveal calls use injected test closures, so tests do not open unrelated apps or files.
- Rendered-view OCR verifies the original stale-label reproduction and current empty, whitespace, first-character, match, cleared and missing states. It also verifies Actions, Index and scoped recovery labels in light/dark rendering. An additional variant forces the same reduced-transparency/reduced-motion branches used by the system environment. Screenshots use fictitious app entries, so missing fixture icons appear as generic files.
- The interaction harness runs the production AppDelegate with isolated data and no persistence. It sends in-process NSEvents through the production keyboard handler, checks first responder, fixed top-edge sizing, arrow selection, action/index dismissal, an actual native PDF preview window and its selected URL, return to search, open/reveal dispatch, ranking reset, reopening and Escape. This is an in-process integration test, not an external keyboard automation test.
- The sandboxed Xcode Release build also compiled successfully for arm64 and x86_64 with signing disabled. This checks the alternate conditional code path; the public ZIP is the local arm64 build.
- The app expands without resize animation. Scroll animation is disabled when Reduce Motion is enabled; Reduce Transparency switches the panel to an opaque system background.

Screenshots: [compact empty](polish-empty.png), [search in dark mode](polish-search-dark.png), [actions](polish-actions.png), [recovery](polish-recovery.png).

Upgrading from 0.2.x: refresh Applications and Downloads once to populate display names, aliases and file metadata. Ranking remains on the local Mac. This release is distributed via GitHub. TestFlight 0.3.0 (6) was uploaded and submitted; its last verified external status on December 10 was Waiting for Review.

## Mixed-scope regression verification — December 10, 2026

The installed /Applications/Retriever.app and Patrick’s TestFlight screenshot both identify 0.2.0 (3), which predates these fixes. The renamed listing does not update that binary.

Expanded the production SearchView rendering harness with mixed app/download fixtures and transitions through All → Applications → Downloads → Applications. It verifies Chrome app versus installer results, finding __init__.py in Downloads, excluding it from Applications, and returning to Chrome without stale labels. All light, dark, and reduced-motion/transparency variants passed; all 11 XCTest cases passed again. Vision splits highlighted underscores, so that filename uses an exact model assertion plus rendered file metadata; its captured row was also visually inspected.

These are in-process rendered-view fixture checks, not real-account sandbox permission checks or target-Mac installation verification. The original reconstructed stale-row implementation still reproduces the wrong visible label. Logs: /tmp/retriever-scope-tests.log and /tmp/retriever-scope-render.log on the development Mac.
