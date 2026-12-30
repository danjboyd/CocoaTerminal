# CocoaTerminal.app v1.1: tabs

## What a tab is

One `COTTerminalView` with its own `COTTerminalSession`, exactly what a window holds in v1. A window gains a list of
tabs and shows one. Nothing is shared between tabs but the configuration they were created from, copied per tab, as
windows copy it now.

## The strip

- Our own thin view across the top of the window's content, not `NSTabView` (GNUstep's draws dated tabs and wants to
  own the content views' frames).
- Hidden with one tab; it appears at the second and goes again when one is left, so a v1 user sees no change.
- Each tab: its title (the session's OSC title, else the shell's name), clipped with an ellipsis, and a close button
  on hover. The selected tab uses the theme's background; the others a step darker. Click selects; middle-click
  closes; drag reorders (later).
- Height from the menu font, so large-text settings scale it.

## Switching

- The hidden tabs' views are removed from the window (kept alive by the controller), not just hidden: a hidden
  OpenGL view on GNUstep/Windows can still own a child HWND. The session keeps running and its screen keeps updating
  off screen.
- On switch: add the view, make it first responder, set the window title from its session.
- A bell or output in a hidden tab marks its label (a dot), cleared when selected.

## Closing

- Closing a tab ends its session (as closing a window does now). Closing the last tab closes the window.
- A shell exiting closes its tab, not the window: the window controller takes over what
  `COTTerminalExitBehaviorCloseOwningWindow` does today (the view's exit behaviour becomes KeepOpen, and the
  controller is told through the session delegate / exit notification).
- Close Window with several tabs closes all of them (no prompt, as v1 has none; a "running program" prompt is a
  separate decision).

## Shortcuts (GNUstep: Ctrl is Command, so all with Shift; Mac: Cmd)

| Action | Windows / Linux | Mac |
|---|---|---|
| New Tab | Ctrl+Shift+T | Cmd+T |
| Close Tab | Ctrl+Shift+W (Close Window moves to Ctrl+Shift+Alt+W? open) | Cmd+W |
| Next / previous tab | Ctrl+Tab / Ctrl+Shift+Tab, Ctrl+PgDn / Ctrl+PgUp | Cmd+Shift+] / [ |
| Tab 1-9 | Alt+1..9 (open: Alt+digit is ESC+digit for the shell) | Cmd+1..9 |

Ctrl+Tab and Ctrl+PgUp/PgDn reach the view's keyDown today: check what they send to the shell now (Ctrl+PgUp is
`ESC[5;5~`, used by some editors) before taking them; Windows Terminal takes them, so there's precedent.

## Tests

- Windowless: a tab model (add, close, select, reorder, which is selected after a close) as a plain class.
- Session lifetime per tab: closing a tab ends exactly its session (observer sessions, as the selection tests use).
- GUI (needs an approved host): the strip shows at two tabs and hides at one; focus follows the selected tab.

## Choices made (were open questions)

- Ctrl+Shift+W closes the tab, and the window with its last tab; Close Window has no shortcut for now.
- Alt+digit stays with the shell (it's ESC+digit there); tabs switch with Next/Previous Tab, Ctrl+Shift+] and [
  (Cmd+Shift+] and [ on the Mac). Ctrl+Tab and Ctrl+PgUp/PgDn are left to the program for now.
- New Window stays.

## Earlier open questions

1. Close Window vs Close Tab on Ctrl+Shift+W.
2. Alt+digit for tab switching, given it's ESC+digit in the shell.
3. Whether New Window should stay once tabs exist (Alacritty-style users may want windows only: a config switch).

## Tabs drawn by the window theme

Where the window theme provides Apple's window tabbing (Adwaita and WinUI do, through the shared WindowTabbing code),
each tab is its own window in the system's tab group: `tabbingIdentifier` "CocoaTerminal", `tabbingMode` Automatic, and
New Tab adds the new window with `-addTabbedWindow:ordered:`. The theme draws the bar in its own style (Adwaita as
libadwaita's tab bar below the header bar; WinUI in the title bar where the patched libs-back draws the caption), its
"+" calls `-newWindowForTab:`, and the window's own `-selectNextTab:` / `-selectPreviousTab:` answer Next and Previous
Tab. New Window stays a separate window (Automatic, not Preferred, so it isn't pulled into the group).

The check is `[NSWindow instancesRespondToSelector:@selector(addTabbedWindow:ordered:)]`, made once per process: a theme
change needs a relaunch to take effect on tabs. Elsewhere (the GNUstep theme, Cromatica) the app keeps its own strip.
`COCOATERMINAL_TABS=strip` forces the strip.

The strip takes the window theme's colours, as a GNOME tab bar does, not the terminal's: the bar in
`windowBackgroundColor`, the selected tab a rounded fill of `controlTextColor` at 10% over it (7% when hovered), labels
in the system font. Activity marks show only in the strip: window tabbing has no activity mark yet.

Close Tab's action is `closeTab:`, not `performClose:`: NSWindow answers `-performClose:` ahead of its delegate, so from
the menu it closed the whole window.
