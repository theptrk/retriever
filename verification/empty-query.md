# Empty query — 0.2.2

Empty and whitespace-only queries return no results in every scope. The panel displays “Type to find an app or download.” Scope and refresh controls remain available. Clearing a populated query restores this state. A nonblank query with no matches still displays “No matching items.”

Verified with seven passing XCTest tests and rendered-view OCR checks for initial empty state, whitespace, first character, Doing Pages, clearing, and no matches. The historical stale-label reproduction also still passes (using a nonblank initial query to seed its list).

[Empty-state render](empty-query.png)
