// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// CocoaTerminal.app: a small terminal built on the CocoaTerminal library. One window per shell, a config file
// instead of a preferences window (see COTAppConfigStore.h), one short menu.

#import <AppKit/AppKit.h>

#import "COTAppDelegate.h"

int main(int argc, const char *argv[]) {
  (void)argc;
  (void)argv;
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(__APPLE__)
  // The menu in each window, as Windows programs have it, not GNUstep's floating menu.
  [[NSUserDefaults standardUserDefaults] setObject:@"NSWindows95InterfaceStyle" forKey:@"NSMenuInterfaceStyle"];
#endif
  NSApplication *app = [NSApplication sharedApplication];
  COTAppDelegate *delegate = [[COTAppDelegate alloc] init];
  [app setDelegate:delegate];
  [app run];
  [delegate release];
  [pool drain];
  return 0;
}
