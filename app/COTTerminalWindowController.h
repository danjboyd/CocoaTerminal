// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

#import <CocoaTerminal/CocoaTerminal.h>

NS_ASSUME_NONNULL_BEGIN

@class COTTerminalWindowController;

@protocol COTTerminalWindowControllerOwner <NSObject>
// The window has closed and its session is ended; the owner drops its reference (the controller is released on the
// next turn of the run loop, never inside the window's own close).
- (void)terminalWindowControllerDidClose:(COTTerminalWindowController *)controller;
@end

// One window and its tabs (app/TABS-DESIGN.md). Each tab is one terminal view with its own session; nothing is shared
// between tabs or windows but the configuration they were created from, which each copies. The strip shows from the
// second tab; a shell exiting closes its own tab, and the last tab closing closes the window.
@interface COTTerminalWindowController : NSObject <NSWindowDelegate>

- (instancetype)initWithConfiguration:(COTTerminalConfiguration *)configuration
                                owner:(id<COTTerminalWindowControllerOwner>)owner;

// Shows the window and starts the first tab's shell. NO, with the window closed again, when the shell couldn't start.
- (BOOL)showAndStartWithError:(NSError **)error;

// Ends every tab's session (if still running) and closes the window. Safe to call more than once.
- (void)close;

// Applies a new theme to every tab of a running window (config reload). The shells and size policy are not changed.
- (void)applyTheme:(COTTerminalTheme *)theme;

@property (nonatomic, readonly) NSWindow *window;
// The selected tab's view.
@property (nonatomic, readonly) COTTerminalView *terminalView;
@property (nonatomic, readonly) NSUInteger tabCount;
// Whether the tab strip is in the window (two or more tabs).
@property (nonatomic, readonly, getter=isTabStripVisible) BOOL tabStripVisible;

// Menu actions, reached through the window delegate in the responder chain.
- (IBAction)newTab:(nullable id)sender;
// Close Tab (the window, when it's the last tab).
- (IBAction)performClose:(nullable id)sender;
- (IBAction)closeWindow:(nullable id)sender;
- (IBAction)selectNextTab:(nullable id)sender;
- (IBAction)selectPreviousTab:(nullable id)sender;
- (IBAction)zoomIn:(nullable id)sender;
- (IBAction)zoomOut:(nullable id)sender;
- (IBAction)resetZoom:(nullable id)sender;
- (IBAction)showFind:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
