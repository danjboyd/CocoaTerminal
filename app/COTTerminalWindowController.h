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
// Window tabbing (+usesWindowTabbing): a new controller for a new tab, not yet shown, which the owner keeps as it keeps
// any window. nil when it couldn't be made.
- (nullable COTTerminalWindowController *)makeTerminalWindowControllerForTab;
@end

// One window and its tabs (app/TABS-DESIGN.md). Each tab is one terminal view with its own session; nothing is shared
// between tabs or windows but the configuration they were created from, which each copies. A shell exiting closes its
// own tab, and the last tab closing closes the window.
//
// Two ways to show tabs. Where the window theme provides Apple's window tabbing (Adwaita and WinUI do, through the
// shared WindowTabbing code), each tab is its own window in the system's tab group, and the theme draws the tab bar in
// its own style. Elsewhere the window holds its tabs itself and draws COTTabStripView from the second tab.
@interface COTTerminalWindowController : NSObject <NSWindowDelegate>

// Whether tabs are windows in a tab group (the theme draws the bar). Decided once per process: the theme can't change
// without a relaunch. COCOATERMINAL_TABS=strip (environment) forces the app's own strip.
+ (BOOL)usesWindowTabbing;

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
// Tabs whose shell is running a command (COTTerminalSession -hasRunningCommand), for the quit warning.
@property (nonatomic, readonly) NSUInteger runningCommandCount;
// Whether the app's own tab strip is in the window (two or more tabs; never with window tabbing).
@property (nonatomic, readonly, getter=isTabStripVisible) BOOL tabStripVisible;

// Menu actions, reached through the window delegate in the responder chain.
- (IBAction)newTab:(nullable id)sender;
// Close Tab (the window, when it's the last tab). Not -performClose:, which NSWindow answers first as Close Window.
- (IBAction)closeTab:(nullable id)sender;
// The window theme's "+" (window tabbing).
- (IBAction)newWindowForTab:(nullable id)sender;
- (IBAction)closeWindow:(nullable id)sender;
- (IBAction)selectNextTab:(nullable id)sender;
- (IBAction)selectPreviousTab:(nullable id)sender;
- (IBAction)zoomIn:(nullable id)sender;
- (IBAction)zoomOut:(nullable id)sender;
- (IBAction)resetZoom:(nullable id)sender;
- (IBAction)showFind:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
