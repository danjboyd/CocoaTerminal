// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// CocoaTerminal.app: a small terminal built on the CocoaTerminal library. Windows with tabs, a config file (see
// COTAppConfigStore.h and docs/CONFIG.md) that the Preferences window edits, one short menu.

#import <AppKit/AppKit.h>

#import "COTAppConfigStore.h"
#import "COTAppDelegate.h"
#import "COTConfigLoader.h"

// The config's GNUstep settings, which must be in place before NSApplication loads its theme: gnustep.theme becomes
// GSTheme and gnustep.menu_style NSMenuInterfaceStyle, both in the volatile argument domain, so nothing is written to
// the user's defaults and a -GSTheme on the command line still wins.
static void COTApplyGNUstepSettings(void) {
  NSString *path = [COTAppConfigStore defaultConfigPath];
  NSString *text = path != nil ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] : nil;
  NSArray *problems = nil;
  NSDictionary *config = text != nil ? [COTConfigLoader parseString:text problems:&problems] : nil;
  if ([problems count] > 0) config = nil;  // a broken file is refused as a whole; the app reports it once it's up
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableDictionary *arguments =
    [[[defaults volatileDomainForName:NSArgumentDomain] mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
  BOOL changed = NO;
  NSString *theme = [config objectForKey:@"gnustep.theme"];
  if ([theme isKindOfClass:[NSString class]] && [theme length] > 0 && [arguments objectForKey:@"GSTheme"] == nil) {
    [arguments setObject:theme forKey:@"GSTheme"];
    changed = YES;
  }
  NSString *menus = [config objectForKey:@"gnustep.menu_style"];
#if defined(_WIN32)
  // Unset on Windows: a menu bar in each window, as Windows programs have it (the app's behaviour before the setting).
  if (![menus isKindOfClass:[NSString class]]) menus = @"in-window";
#endif
  if ([menus isKindOfClass:[NSString class]] && [arguments objectForKey:@"NSMenuInterfaceStyle"] == nil) {
    NSString *style = [menus isEqualToString:@"in-window"] ? @"NSWindows95InterfaceStyle"
                      : [menus isEqualToString:@"nextstep"] ? @"NSNextStepInterfaceStyle" : nil;
    if (style != nil) {
      [arguments setObject:style forKey:@"NSMenuInterfaceStyle"];
      changed = YES;
    }
  }
  if (changed) {
    [defaults removeVolatileDomainForName:NSArgumentDomain];
    [defaults setVolatileDomain:arguments forName:NSArgumentDomain];
  }
}

int main(int argc, const char *argv[]) {
  (void)argc;
  (void)argv;
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(__APPLE__)
  COTApplyGNUstepSettings();
#endif
  NSApplication *app = [NSApplication sharedApplication];
  COTAppDelegate *delegate = [[COTAppDelegate alloc] init];
  [app setDelegate:delegate];
  [app run];
  [delegate release];
  [pool drain];
  return 0;
}
