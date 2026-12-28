// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTTerminalWindowController.h"

@implementation COTTerminalWindowController {
  id<COTTerminalWindowControllerOwner> _owner;  // not retained: the owner holds us
  NSWindow *_window;
  COTTerminalView *_terminalView;
  BOOL _closed;
}

@synthesize window = _window;
@synthesize terminalView = _terminalView;

- (instancetype)initWithConfiguration:(COTTerminalConfiguration *)configuration
                                owner:(id<COTTerminalWindowControllerOwner>)owner {
  self = [super init];
  if (self == nil) {
    return nil;
  }
  _owner = owner;
  COTTerminalConfiguration *own = [[configuration copy] autorelease];
  // The shell ending closes its own window only; the app quits when the last window has gone.
  [own setExitBehavior:COTTerminalExitBehaviorCloseOwningWindow];

  _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 900, 560)
                                        styleMask:(NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask |
                                                   NSMiniaturizableWindowMask)
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
  [_window setReleasedWhenClosed:NO];
  [_window setTitle:@"CocoaTerminal"];
  _terminalView = [[COTTerminalView alloc] initWithFrame:[[_window contentView] bounds] configuration:own];
  [_terminalView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [[_window contentView] addSubview:_terminalView];
  [_window setDelegate:self];
  [_window makeFirstResponder:_terminalView];
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(terminalTitleDidChange:)
                                               name:@"COTTerminalSessionTitleDidChangeNotification"
                                             object:[_terminalView session]];
  return self;
}

- (BOOL)showAndStartWithError:(NSError **)error {
  [_window makeKeyAndOrderFront:nil];
  if (![_terminalView startTerminalWithError:error]) {
    [self close];
    return NO;
  }
  return YES;
}

- (void)terminalTitleDidChange:(NSNotification *)note {
  NSString *title = [[note userInfo] objectForKey:@"title"];
  if ([title length] > 0) {
    [_window setTitle:title];
  }
}

- (void)applyTheme:(COTTerminalTheme *)theme {
  if (!_closed) {
    [_terminalView applyTheme:theme];
  }
}

- (void)close {
  if (_closed) {
    return;
  }
  [_window close];  // -windowWillClose: does the teardown
}

- (void)windowWillClose:(NSNotification *)notification {
  (void)notification;
  if (_closed) {
    return;
  }
  _closed = YES;
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  COTTerminalSession *session = [_terminalView session];
  if ([session isRunning]) {
    [session terminate];
  }
  [_window setDelegate:nil];
  // Released by the owner on the next turn: this is still inside the window's close.
  [[self retain] autorelease];
  [_owner terminalWindowControllerDidClose:self];
}

- (IBAction)performClose:(id)sender {
  (void)sender;
  [self close];
}

- (IBAction)zoomIn:(id)sender {
  (void)sender;
  [_terminalView zoomIn];
}

- (IBAction)zoomOut:(id)sender {
  (void)sender;
  [_terminalView zoomOut];
}

- (IBAction)resetZoom:(id)sender {
  (void)sender;
  [_terminalView resetZoom];
}

- (IBAction)showFind:(id)sender {
  (void)sender;
  [_terminalView showFindBar];
}

- (void)dealloc {
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [_window setDelegate:nil];
  [_terminalView release];
  [_window release];
  [super dealloc];
}

@end
