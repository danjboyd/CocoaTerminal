// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// CocoaTerminal.app: a small terminal built on the CocoaTerminal library. Windows with tabs, a config file (see
// COTAppConfigStore.h and docs/CONFIG.md) that the Preferences window edits, one short menu.

#import <AppKit/AppKit.h>

#import "COTAppConfigStore.h"
#import "COTAppDelegate.h"
#import "COTConfigLoader.h"
#if defined(COCOATERMINAL_WINDOW_TABBING)
#if defined(_WIN32)
#include <windows.h>
#else
#include <dlfcn.h>
#endif
#endif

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
  // What this launch applied, for Preferences to compare against: a theme can set NSMenuInterfaceStyle itself (in its
  // GSThemeDomain), so the merged default doesn't say what the setting was.
  NSString *applied = [arguments objectForKey:@"NSMenuInterfaceStyle"];
  NSString *launchMenus = [applied isEqual:@"NSWindows95InterfaceStyle"] ? @"in-window"
                          : [applied isEqual:@"NSNextStepInterfaceStyle"] ? @"nextstep" : @"theme";
  if (![[arguments objectForKey:@"COTLaunchMenuStyle"] isEqual:launchMenus]) {
    [arguments setObject:launchMenus forKey:@"COTLaunchMenuStyle"];
    changed = YES;
  }
  if (changed) {
    [defaults removeVolatileDomainForName:NSArgumentDomain];
    [defaults setVolatileDomain:arguments forName:NSArgumentDomain];
  }
}

#if !defined(__APPLE__) && !defined(_WIN32)
// GNUstep's X11 back end makes left Alt the Command key unless told otherwise, so Ctrl+Shift+T and the other shortcuts
// never reached the menu. Both Ctrl keys become Command here; the terminal view sends Command+letter as the control
// byte Ctrl+letter, so Ctrl+C still interrupts. The Control modifier moves to a key keyboards rarely have, so it
// doesn't claim Ctrl too, and left Alt is made Alt (GNUstep's default is only the right one), for Meta in the shell;
// right Alt is left alone, as AltGr on many layouts. Registered defaults are the lowest priority: a user's
// own GSFirstCommandKey (or a -GSFirstCommandKey argument) still wins.
static void COTRegisterX11ModifierKeys(void) {
  NSDictionary *keys = [NSDictionary dictionaryWithObjectsAndKeys:@"Control_L", @"GSFirstCommandKey", @"Control_R",
                                                                  @"GSSecondCommandKey", @"Hyper_L", @"GSFirstControlKey",
                                                                  @"Hyper_R", @"GSSecondControlKey",
                                                                  @"Alt_L", @"GSFirstAlternateKey", nil];
  [[NSUserDefaults standardUserDefaults] registerDefaults:keys];
}
#endif

#if defined(COCOATERMINAL_WINDOW_TABBING)
// Apple's window tabbing for a theme that doesn't have it (GNUstep's own, Cromatica): the module beside the executable
// holds gnustep-window-tabbing. Called after NSApplication has loaded the theme. A theme that brings its own copy
// (Adwaita, WinUITheme) has installed it already, and the module is then never loaded, so only one copy of those classes
// exists. COCOATERMINAL_TABS=strip keeps the app's own tab strip instead.
static void COTLoadWindowTabbing(void) {
  if ([NSWindow instancesRespondToSelector:@selector(addTabbedWindow:ordered:)]) return;
  NSString *choice = [[[NSProcessInfo processInfo] environment] objectForKey:@"COCOATERMINAL_TABS"];
  if ([[choice lowercaseString] isEqualToString:@"strip"]) return;
  NSString *dir = [[[NSBundle mainBundle] executablePath] stringByDeletingLastPathComponent];
  typedef BOOL (*Install)(void);
  Install install = NULL;
#if defined(_WIN32)
  NSString *path = [dir stringByAppendingPathComponent:@"CocoaTerminalWindowTabbing.dll"];
  HMODULE module = LoadLibraryW((const wchar_t *)[path fileSystemRepresentation]);
  if (module != NULL) install = (Install)(void *)GetProcAddress(module, "GSWindowTabbingInstall");
#else
  NSString *path = [dir stringByAppendingPathComponent:@"CocoaTerminalWindowTabbing.so"];
  void *module = dlopen([path fileSystemRepresentation], RTLD_NOW | RTLD_LOCAL);
  if (module != NULL) install = (Install)dlsym(module, "GSWindowTabbingInstall");
#endif
  if (install == NULL) {
    fprintf(stderr, "CocoaTerminal: window tabs unavailable (%s); using the app's tab strip\n", [path UTF8String]);
    return;
  }
  install();
}
#endif

int main(int argc, const char *argv[]) {
  (void)argc;
  (void)argv;
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(__APPLE__)
  COTApplyGNUstepSettings();
#endif
#if !defined(__APPLE__) && !defined(_WIN32)
  COTRegisterX11ModifierKeys();
#endif
  NSApplication *app = [NSApplication sharedApplication];
#if defined(COCOATERMINAL_WINDOW_TABBING)
  COTLoadWindowTabbing();
#endif
  COTAppDelegate *delegate = [[COTAppDelegate alloc] init];
  [app setDelegate:delegate];
  [app run];
  [delegate release];
  [pool drain];
  return 0;
}
