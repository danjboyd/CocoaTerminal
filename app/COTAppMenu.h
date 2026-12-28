// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// The app's one menu. Window and clipboard items go to the first responder (the terminal view, its window's
// controller, then the app delegate). Shortcuts: Cmd+letter on a Mac. On GNUstep the Ctrl key arrives as Command,
// and a bare Ctrl+letter has to reach the shell (Ctrl+C, Ctrl+W, Ctrl+N...), so every shortcut there also needs
// Shift: Ctrl+Shift+N, Ctrl+Shift+W, Ctrl+Shift+C... Font size has no menu shortcut: the view's own Ctrl+= / Ctrl+-
// / Ctrl+0 handle it, and a menu equivalent would take Ctrl+- (0x1f) from the shell.
NSMenu *COTAppMainMenu(void);

NS_ASSUME_NONNULL_END
