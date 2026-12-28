# Known limits (selection and find), recorded by tests

Each limit has a case that pins today's behaviour; if one of them changes, look again at the protection it describes.

| Limit | What happens | Pinned by |
|---|---|---|
| A program rewrites selected rows in place (`\r` then new text: progress bars, a line editor, a full-screen program on the main screen) | The selection survives and Copy gives the new text. The snapshot check sees only moved lines (topLineId) and screen changes (screenGeneration); typing and pasting drop the selection themselves, program output doesn't. | `CocoaTerminalGridLineIdTests` G2; `CocoaTerminalPasteSelectionTests` K1 |
| The screen is cleared (`ESC[H ESC[2J`) with nothing scrolled | Neither value changes, so a selection survives over blank rows (Copy gives blanks). | `CocoaTerminalGridLineIdTests` G3 |
| A resize rewraps the screen | screenGeneration moves (the view drops a selection), but find keeps its match as a line id, and a line on the screen can move up when a wrapped line above it joins: the next Enter then starts from the line below the match. The scrollback isn't rewrapped, so matches there keep their place. | `CocoaTerminalGridLineIdTests` G4 |
| A click starts a selection on the session's current snapshot, not the one drawn | If output lands between the draw and the click, the selection is made on rows the user hasn't seen yet. Not reproduced; reading only. | none (no window test here) |

Not limits any more: lines leaving a full scrollback (find carries on by line id: `CocoaTerminalFindBoundsTests` F8-F11,
`CocoaTerminalGridLineIdTests` G1); a paste's echo over the selection (`CocoaTerminalPasteSelectionTests` P1-P3).
