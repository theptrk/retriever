# Doing Pages result regression — confirmed 2026-12-10

The original row implementation was reconstructed in the current SearchView: LazyVStack, enumerated results identified by entry path, and inner .id(index). A controlled eight-application fixture starts with Activity Monitor. After the view renders the initial list, the model query changes to Doing.

Both implementations return Doing Pages from SearchEngine. The original view renders Activity Monitor and its path. The current view renders Doing Pages and its path. The images are saved alongside this record. This reproduces the reported stale-result symptom and verifies the rendering fix locally; it is not a test of the travel Mac's actual index.

Run `python3 scripts/verify-search-rendering.py` to render both implementations and assert their displayed labels using Vision OCR. Run `swift test` for search and scan tests, including Doing queries across 43 application names.

The fix gives rows consistent application-path identity instead of a positional inner ID and uses a non-lazy stack for the capped results. Local distribution is version 0.2.1 (4). No TestFlight upload was made for this fix.

[Original rendered result](original-doing.png) · [Fixed rendered result](fixed-doing.png)
