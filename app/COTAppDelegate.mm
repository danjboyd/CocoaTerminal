// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTAppDelegate.h"

#import "COTAppConfigStore.h"
#import "COTAppMenu.h"

@implementation COTAppDelegate {
  COTAppConfigStore *_config;
  NSMutableArray *_windows;  // COTTerminalWindowController, one per open window
  NSTimer *_configTimer;
}

- (instancetype)init {
  self = [super init];
  if (self != nil) {
    _windows = [[NSMutableArray alloc] init];
  }
  return self;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
  (void)notification;
#if defined(__APPLE__)
  if ([NSApp respondsToSelector:@selector(setActivationPolicy:)]) {
    [(id)NSApp setActivationPolicy:0];  // NSApplicationActivationPolicyRegular
  }
#endif
  [NSApp setMainMenu:COTAppMainMenu()];
  _config = [[COTAppConfigStore alloc] initWithPath:[COTAppConfigStore defaultConfigPath]];
  if ([_config lastError] != nil) {
    fprintf(stderr, "CocoaTerminal: config not used: %s\n", [[_config lastError] UTF8String]);
  }
  _configTimer = [[NSTimer scheduledTimerWithTimeInterval:1.0
                                                   target:self
                                                 selector:@selector(checkConfig:)
                                                 userInfo:nil
                                                  repeats:YES] retain];
  [self newWindow:nil];
  if ([NSApp respondsToSelector:@selector(activateIgnoringOtherApps:)]) {
    [NSApp activateIgnoringOtherApps:YES];
  }
}

- (IBAction)newWindow:(id)sender {
  (void)sender;
  COTTerminalWindowController *controller =
    [[[COTTerminalWindowController alloc] initWithConfiguration:[_config configuration] owner:self] autorelease];
  [_windows addObject:controller];
  NSError *error = nil;
  if (![controller showAndStartWithError:&error]) {
    // -showAndStartWithError: closed the window, which removed it from _windows.
    fprintf(stderr, "CocoaTerminal: the shell didn't start: %s\n", [[error localizedDescription] UTF8String]);
  }
}

- (void)terminalWindowControllerDidClose:(COTTerminalWindowController *)controller {
  [_windows removeObjectIdenticalTo:controller];
}

// A saved config: the new theme for every open window now; the shell and scrollback for windows opened after. A
// save that leaves the theme as it was doesn't touch open windows, so each keeps its zoom.
- (void)checkConfig:(NSTimer *)timer {
  (void)timer;
  NSString *before = [[[_config lastError] copy] autorelease];
  if ([_config checkForChange] && [_config themeChanged]) {
    COTTerminalTheme *theme = [[_config configuration] theme];
    for (COTTerminalWindowController *controller in [[_windows copy] autorelease]) {
      [controller applyTheme:theme];
    }
  } else if ([_config lastError] != nil && ![[_config lastError] isEqualToString:before]) {
    fprintf(stderr, "CocoaTerminal: config not reloaded, keeping the last good one: %s\n",
            [[_config lastError] UTF8String]);
  }
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
  (void)sender;
  return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
  (void)notification;
  [_configTimer invalidate];
  for (COTTerminalWindowController *controller in [[_windows copy] autorelease]) {
    [controller close];
  }
  // Closing a window ends its shell, but the child is reaped in the background: wait briefly for that, so the app
  // doesn't exit with a shell still stopping unreported. One that ignores the hangup is reported, never killed.
  NSUInteger stopping = [COTTerminalSession shutdownAllSessionsWithTimeout:2.0];
  if (stopping > 0) {
    fprintf(stderr, "CocoaTerminal: %lu shell(s) still stopping at quit\n", (unsigned long)stopping);
  }
}

- (void)dealloc {
  [_configTimer invalidate];
  [_configTimer release];
  [_windows release];
  [_config release];
  [super dealloc];
}

@end
