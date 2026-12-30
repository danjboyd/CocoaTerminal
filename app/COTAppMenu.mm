// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTAppMenu.h"

#if !defined(__APPLE__) && !defined(_WIN32)
static NSString *COTShiftedKey(NSString *key) {
  static NSDictionary *punctuation = nil;
  if (punctuation == nil) {
    punctuation = [[NSDictionary alloc] initWithObjectsAndKeys:@"<", @",", @">", @".", @"{", @"[", @"}", @"]", @"+",
                                                               @"=", @"_", @"-", @"?", @"/", nil];
  }
  return [punctuation objectForKey:key] ?: [key uppercaseString];
}
#endif

static NSMenuItem *COTItem(NSMenu *menu, NSString *title, SEL action, NSString *key) {
  NSMenuItem *item = (NSMenuItem *)[menu addItemWithTitle:title action:action keyEquivalent:@""];
  if ([key length] > 0) {
#if defined(__APPLE__)
    [item setKeyEquivalent:key];
    [item setKeyEquivalentModifierMask:NSEventModifierFlagCommand];
#elif defined(_WIN32)
    [item setKeyEquivalent:key];
    [item setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagShift];
#else
    // X11: with Shift held GNUstep compares the menu's key with the shifted character ("T", or "<" for ","), so the
    // item carries that character (a US layout's shifted punctuation).
    [item setKeyEquivalent:COTShiftedKey(key)];
    [item setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagShift];
#endif
  }
  return item;
}

static NSMenu *COTSubmenu(NSMenu *main, NSString *title) {
  NSMenuItem *holder = (NSMenuItem *)[main addItemWithTitle:title action:NULL keyEquivalent:@""];
  NSMenu *submenu = [[[NSMenu alloc] initWithTitle:title] autorelease];
  [main setSubmenu:submenu forItem:holder];
  return submenu;
}

NSMenu *COTAppMainMenu(void) {
  NSMenu *main = [[[NSMenu alloc] initWithTitle:@"CocoaTerminal"] autorelease];

  NSMenu *shell = COTSubmenu(main, @"Shell");
  COTItem(shell, @"New Tab", @selector(newTab:), @"t");
  COTItem(shell, @"New Window", @selector(newWindow:), @"n");
  COTItem(shell, @"Close Tab", @selector(closeTab:), @"w");
  COTItem(shell, @"Close Window", @selector(closeWindow:), nil);
  COTItem(shell, @"Next Tab", @selector(selectNextTab:), @"]");
  COTItem(shell, @"Previous Tab", @selector(selectPreviousTab:), @"[");
  COTItem(shell, @"Preferences...", @selector(showPreferences:), @",");
  COTItem(shell, @"Quit", @selector(terminate:), @"q");

  NSMenu *edit = COTSubmenu(main, @"Edit");
  COTItem(edit, @"Copy", @selector(copy:), @"c");
  COTItem(edit, @"Paste", @selector(paste:), @"v");
  COTItem(edit, @"Select All", @selector(selectAll:), @"a");
  COTItem(edit, @"Find...", @selector(showFind:), @"f");

  NSMenu *view = COTSubmenu(main, @"View");
  COTItem(view, @"Bigger", @selector(zoomIn:), nil);
  COTItem(view, @"Smaller", @selector(zoomOut:), nil);
  COTItem(view, @"Actual Size", @selector(resetZoom:), nil);
  return main;
}
