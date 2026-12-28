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

// One window, one terminal view, one session. Nothing is shared between windows but the configuration they were
// created from, which each window copies.
@interface COTTerminalWindowController : NSObject <NSWindowDelegate>

- (instancetype)initWithConfiguration:(COTTerminalConfiguration *)configuration
                                owner:(id<COTTerminalWindowControllerOwner>)owner;

// Shows the window and starts the shell. NO, with the window closed again, when the shell couldn't start.
- (BOOL)showAndStartWithError:(NSError **)error;

// Ends the session (if still running) and closes the window. Safe to call more than once.
- (void)close;

// Applies a new theme to a running window (config reload). The shell and its size policy are not changed.
- (void)applyTheme:(COTTerminalTheme *)theme;

@property (nonatomic, readonly) NSWindow *window;
@property (nonatomic, readonly) COTTerminalView *terminalView;

// Menu actions, reached through the window delegate in the responder chain.
- (IBAction)performClose:(nullable id)sender;
- (IBAction)zoomIn:(nullable id)sender;
- (IBAction)zoomOut:(nullable id)sender;
- (IBAction)resetZoom:(nullable id)sender;
- (IBAction)showFind:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
