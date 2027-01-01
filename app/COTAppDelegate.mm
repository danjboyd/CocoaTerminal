// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTAppDelegate.h"

#import "COTAppConfigStore.h"
#import "COTAppMenu.h"
#if defined(COCOATERMINAL_PREFERENCES)
#import "COTPreferencesController.h"
#endif
#if defined(COCOATERMINAL_UPDATER)
#import <GPStandardUpdaterController.h>
#endif

@implementation COTAppDelegate {
  COTAppConfigStore *_config;
  NSMutableArray *_windows;  // COTTerminalWindowController, one per open window
  NSTimer *_configTimer;
#if defined(COCOATERMINAL_PREFERENCES)
  COTPreferencesController *_preferences;
#endif
#if defined(COCOATERMINAL_UPDATER)
  GPStandardUpdaterController *_updater;  // nil when the package's update config is off or missing
#endif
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
#if defined(COCOATERMINAL_UPDATER)
  [self startUpdater];
#endif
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

// A tab's own window under window tabbing: kept like any window; the caller adds it to the group and starts it.
- (COTTerminalWindowController *)makeTerminalWindowControllerForTab {
  COTTerminalWindowController *controller =
    [[[COTTerminalWindowController alloc] initWithConfiguration:[_config configuration] owner:self] autorelease];
  [_windows addObject:controller];
  return controller;
}

// Preferences: the Trellis window where it's built in, else the config file in the system's editor.
- (IBAction)showPreferences:(id)sender {
  (void)sender;
#if defined(COCOATERMINAL_PREFERENCES)
  if (_preferences == nil) {
    _preferences = [[COTPreferencesController alloc] initWithWriteHandler:^(NSString *path) {
      [self configWrittenToPath:path];
    }];
  }
  [_preferences showWindow];
#else
  NSString *path = [_config path];
  if (path == nil) {
    fprintf(stderr, "CocoaTerminal: no config file yet; see docs/CONFIG.md\n");
    return;
  }
  [[NSWorkspace sharedWorkspace] openFile:path];
#endif
}

// Preferences saved the config. A file the store wasn't watching (the first save, or the copy made from Alacritty's
// file) gets a new store, applied now; the store's own file is picked up by the next check, as any save is.
- (void)configWrittenToPath:(NSString *)path {
  if ([path isEqualToString:[_config path]]) return;
  COTAppConfigStore *fresh = [[COTAppConfigStore alloc] initWithPath:path];
  if ([fresh lastError] != nil) {
    fprintf(stderr, "CocoaTerminal: config not used: %s\n", [[fresh lastError] UTF8String]);
    [fresh release];
    return;
  }
  [_config release];
  _config = fresh;
  COTTerminalTheme *theme = [[_config configuration] theme];
  for (COTTerminalWindowController *controller in [[_windows copy] autorelease]) {
    [controller applyTheme:theme];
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

#if defined(COCOATERMINAL_UPDATER)
// In-app updates (gnustep-packager's updater): "Check for Updates..." above Preferences, and the updater's own
// quiet checks, both only when the package's update config turns them on. Without it the item stays, disabled.
- (void)startUpdater {
  NSMenu *shell = [[[NSApp mainMenu] itemWithTitle:@"Shell"] submenu];
  NSInteger index = [shell indexOfItemWithTitle:@"Preferences..."];
  NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:@"Check for Updates..."
                                                 action:@selector(checkForUpdates:)
                                          keyEquivalent:@""] autorelease];
  [item setTarget:self];
  [shell insertItem:item atIndex:(index >= 0 ? index : [shell numberOfItems])];
  NSError *error = nil;
  _updater = [[GPStandardUpdaterController alloc] initWithPackagedConfiguration:&error];
  if (_updater == nil) {
    fprintf(stderr, "CocoaTerminal: in-app updates off: %s\n", [[error localizedDescription] UTF8String] ?: "no config");
    return;
  }
  [_updater start];
}

- (IBAction)checkForUpdates:(id)sender {
  [_updater checkForUpdates:sender];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
  if ([item action] == @selector(checkForUpdates:)) return _updater != nil;
  return YES;
}
#endif

// Quit, or the updater's "Restart and Install" (which quits the same way), while commands still run: ask first, as
// quitting ends them.
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
  (void)sender;
  NSUInteger running = 0;
  for (COTTerminalWindowController *controller in _windows) running += [controller runningCommandCount];
  if (running == 0) return NSTerminateNow;
  NSAlert *alert = [[[NSAlert alloc] init] autorelease];
  [alert setMessageText:@"Quit CocoaTerminal?"];
  [alert setInformativeText:running == 1 ? @"A command is still running in one terminal. Quitting ends it."
                                         : [NSString stringWithFormat:@"Commands are still running in %lu terminals. "
                                                                      @"Quitting ends them.", (unsigned long)running]];
  [alert addButtonWithTitle:@"Quit"];
  [alert addButtonWithTitle:@"Cancel"];
  return [alert runModal] == NSAlertFirstButtonReturn ? NSTerminateNow : NSTerminateCancel;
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
#if defined(COCOATERMINAL_PREFERENCES)
  [_preferences release];
#endif
  [super dealloc];
}

@end
