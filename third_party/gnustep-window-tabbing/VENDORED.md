# gnustep-window-tabbing (vendored)

Apple's NSWindow tabbing API for GNUstep: `-addTabbedWindow:ordered:`, NSWindowTabGroup, the tab bar and GSTheme's
default tab drawing. From https://github.com/danjboyd/gnustep-window-tabbing at tag v0.1.0 (commit cd51040), unchanged:
`Source/`, `Headers/` and `LICENSE` (LGPL-2.1-or-later).

CocoaTerminal compiles it into the app (not the library) off Apple and calls `GSWindowTabbingInstall()` right after
`[NSApplication sharedApplication]`, as the project's README describes for apps. A theme that brings its own copy
(Adwaita, WinUITheme) has installed it first; the call then does nothing. Under a theme without tabs, such as GNUstep's
own, it gives the app tabs drawn by GSTheme, so every theme goes through the same API.

To update: replace these three with the same paths from a newer commit, and change the commit above. Prefer the commit
the themes vendor, so only one version of the classes exists at run time.
