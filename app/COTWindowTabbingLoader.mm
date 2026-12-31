// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTWindowTabbingLoader.h"

#import <AppKit/AppKit.h>

#include <cstdio>
#if defined(_WIN32)
#include <windows.h>
#else
#include <dlfcn.h>
#endif

void COTLoadWindowTabbing(void) {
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
