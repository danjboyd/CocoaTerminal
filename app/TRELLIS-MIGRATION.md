# Preferences: moving app code onto Trellis features

CocoaTerminal uses Trellis for one window, Preferences (`app/Preferences.trellis`, `app/COTPreferencesController.mm`).
This lists the code there that does by hand what newer Trellis now does itself, and the plan for each. The terminal
view, tabs and menus aren't Trellis layout and stay as they are. Tabs use the window's own tabbing, which the theme
draws.

Pinned now: Trellis v0.14.3, from the release/0.14 branch. The features below are merged to, or open against, Trellis
main, and none is in a release tag yet. Nothing moves until a tagged release has the feature and the checks under
"Before removing a fallback" pass.

| App code now | Trellis feature | Status | Plan |
|---|---|---|---|
| `-fitWindow`: after a row appears or disappears, measure the form (`fittingSizeForWidth:`) and resize the window, keeping its top edge | `size-window="height"`: a window as tall as its content (PR #73) | open | Replace `-fitWindow` and its three callers with the attribute on the root. Keep the top edge fixed (check the PR does). |
| `-showRestartRow` / `-showMessage:`: `setHidden:forSubview:` on the restart row and the message line, from Objective-C | `<if>` (PR #10, merged) with `bind-*` and conditions (PR #5, merged; PR #66, open) | merged and open | Expose `restartNeeded` and `message` as properties and bind the rows to them: `<if bind="restartNeeded">`. This removes the imperative hiding and, with #73, the resizing too. |
| Popups filled in code: the installed themes (`COTInstalledThemes`), menu styles, drawing modes, colour schemes; the selection set by hand in `-readFile` | `bind-value=` two-way bindings (PR #7, merged), `<each>` (PR #10) | merged | Bind each popup's selection to a property and fill the item lists from arrays, where Trellis can feed popup items. If it can't, that's a gap to raise (below). The write-on-change logic (`-setKey:literal:`) stays in the app: it edits the user's TOML and keeps their comments. |
| The "Restart Now" alert (`NSAlert`), Return and Escape on it | — | stays | App behaviour, not layout. |
| Close Tab and Close Window while Preferences is key (`-closeTab:`, `-closeWindow:`) | `key=` on a button (PR #32) | open | Stays as menu items: they belong to the app's menus, not to a button in the form. |

## Gaps to raise with Trellis

- Popup items from a bound array, if `<each>` doesn't cover `<popup>` items: to check against PR #10 once it's in a
  release. If missing, I'll agree the general behaviour with the Trellis maintainers, with a regression test, and
  contribute it there.
- Return in a document that doesn't fill its window: fixed in v0.14.5 (`return="inside"`). Preferences fills its
  window and has no Return button, so it isn't affected.

## Before removing a fallback

For each change: the Preferences layout check in CI (lint plus renders at 360, 520 and 680 points); keyboard focus
order and Tab through every control; text at 1x and 2x scale; and the four themes CocoaTerminal offers (GNUstep,
Adwaita, WinUI, Cromatica), on Linux and Windows.
