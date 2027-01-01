# CocoaTerminal design

Read this before planning a change to CocoaTerminal. Describe the change to the maintainer first in a few lines (the
problem, where you'd fix it, what other hosts would notice, any new public names), then open a PR.

## What it is for

An embeddable terminal **view** for AppKit hosts: GNUstep first (Linux and Windows), with macOS kept working. A host
drops in a `COTTerminalView`, gives it a `COTTerminalConfiguration`, and gets a PTY- or ConPTY-backed shell with
the behaviour people expect of a modern terminal. The demo app (and the CocoaTerminal app) are consumers of the
library, not part of it.

In the spirit of Alacritty: fast, small, practical, and careful about font rendering.

## Layers, and what goes where

| Layer | Files | Owns |
|---|---|---|
| Core (C++, no AppKit) | `src/COTTerminalGrid.*` | Terminal state on top of libvterm: screen, scrollback, reflow, modes it tracks (bracketed paste, focus, mouse, SGR mouse, alternate scroll), the output filter, selection-safe snapshots |
| Process | `src/COTConPTY.*`, PTY code in `COTTerminalSession.mm` | Starting the shell, resize propagation, exit status |
| Session | `COTTerminalSession` | One shell and its grid; threads; what the view reads |
| View | `COTTerminalView` | Drawing, fonts, keyboard and mouse encoding, selection, Copy and Paste, the delegate |
| Host | apps | Windows, tabs, menus, preferences, how refusals are shown |

- **A behaviour a program can observe through escape sequences belongs in the core**, and is tested there with a
  console test (no window). The view encodes input from the core's flags; it doesn't keep its own copy of modes.
- **libvterm is the reference** for what it implements. Where the grid tracks a mode itself, it must agree with
  libvterm, including across resets (ESC c, CSI ! p); a test compares them.
- **xterm is the reference** for bytes sent to the program (keys, mouse, replies) where libvterm is silent.
- **Host policy is configuration, not code paths for one host.** Keyboard capture, OSC 52 clipboard access, paste
  safety and the like are options on `COTTerminalConfiguration` or notifications a host may observe.

## Rules it won't break

1. **No app or theme names in the library.** Nothing detects or favours one host.
2. **A plain host works with nothing extra:** default configuration, no delegate, no observers.
3. **Copy never copies text the user didn't select.** If the text under a selection moves or changes, the selection
   drops rather than copying something else.
4. **Input to the program is only what the user did.** Paste can't smuggle control sequences in, and a program can't
   read the clipboard unless the host allows it.
5. **Resize keeps text.** Reflow, ConPTY resizes and saved cursors keep the user's text and cursor where it belongs.
6. **Public API stays Objective-C and small:** `COTTerminalView`, `COTTerminalSession`, `COTTerminalConfiguration`,
   `COTTerminalTheme`, the delegate. C++ stays behind it.
7. **Builds clean on GNUstep's GCC-compatible headers and on macOS**, zero warnings.

## What belongs somewhere else

- Tabs, splits, window chrome, preferences UI, packaging: the app (`app/`, `demo/`) or gnustep-packager.
- Themes' looks: `COTTerminalTheme` data supplied by the host, not branches in drawing code.
- GNUstep bugs: fix in our build first, then send the fix upstream. No workarounds that name a GNUstep version unless
  the fix can't live upstream.

## Quick tests (must pass before a build is handed out)

Console tests, no window, a few seconds each:

- `CocoaTerminalCoreTests`: the grid, filter, reflow and scrollback.
- `CocoaTerminalThemeTests`, `CocoaTerminalAttributeTests`: theme and cell attributes.
- The test for whatever changed (for example `CocoaTerminalResetTests`, `CocoaTerminalCursorShapeTests` or
  `CocoaTerminalMouseGridTests`).

The full `ctest` suite (including the windowed key, glyph, view-style and shell tests) runs alongside and doesn't
block a build; a failure there goes into the next build.
