// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// keyboardCapturePolicy: who gets a key the host's menu, the view's shortcuts and the program all want. Needs a
// display; skips without.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    std::exit(1);
  }
}

@interface PolicyView : COTTerminalView {
@public
  int zooms, copies, menu;
}
@end
@implementation PolicyView
- (void)zoomIn { zooms++; }
- (void)copySelection { copies++; }
- (void)menuItem:(id)sender {
  (void)sender;
  menu++;
}
@end

static NSEvent *Key(NSString *key, NSUInteger flags) {
  return [NSEvent keyEventWithType:NSKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                        characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:0];
}

static PolicyView *View(COTKeyboardCapturePolicy policy, BOOL focused) {
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  [configuration setInputPolicy:COTTerminalInputPolicyObserve];  // no program: what the view does is enough
  [configuration setKeyboardCapturePolicy:policy];
  NSRect frame = NSMakeRect(0, 0, 400, 200);
  NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                                   backing:NSBackingStoreBuffered defer:NO];
  PolicyView *view = [[PolicyView alloc] initWithFrame:frame configuration:configuration];
  [window setContentView:view];
  [window makeFirstResponder:focused ? view : nil];
  NSMenu *menu = [[[NSMenu alloc] initWithTitle:@"Test"] autorelease];
  [menu setAutoenablesItems:NO];
  [[menu addItemWithTitle:@"K" action:@selector(menuItem:) keyEquivalent:@"k"] setTarget:view];
  [NSApp setMainMenu:menu];
  return view;
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(__APPLE__) && !defined(_WIN32)
  if (getenv("DISPLAY") == NULL) {
    std::cout << "skipped: no DISPLAY\n";
    return 0;
  }
#endif
  [NSApplication sharedApplication];
  const NSUInteger cmd = NSCommandKeyMask, shift = NSShiftKeyMask;

  PolicyView *view = View(COTKeyboardCapturePolicyTerminalDefault, YES);
  expect([view performKeyEquivalent:Key(@"k", cmd)] && view->menu == 0, "default: the program gets Ctrl+K, not the menu");
  expect([view performKeyEquivalent:Key(@"C", cmd | shift)] && view->copies == 1, "default: Ctrl+Shift+C copies");
  [view keyDown:Key(@"=", cmd)];
  expect(view->zooms == 1, "default: Ctrl+= zooms");

  view = View(COTKeyboardCapturePolicyHostPreferred, YES);
  expect([view performKeyEquivalent:Key(@"k", cmd)] && view->menu == 1, "host preferred: the menu gets Ctrl+K");
  expect([view performKeyEquivalent:Key(@"j", cmd)] && view->menu == 1, "and the program what the menu hasn't");
  expect([view performKeyEquivalent:Key(@"C", cmd | shift)] && view->copies == 1, "and the view its shortcuts");

  view = View(COTKeyboardCapturePolicyHostPreferred, NO);
  [view performKeyEquivalent:Key(@"k", cmd)];
  expect(view->menu == 0, "an unfocused terminal leaves the menu to the app");

  view = View(COTKeyboardCapturePolicyTerminalExclusive, YES);
  expect([view performKeyEquivalent:Key(@"k", cmd)] && view->menu == 0, "exclusive: the program gets Ctrl+K");
  expect([view performKeyEquivalent:Key(@"C", cmd | shift)] && view->copies == 0, "exclusive: no copy shortcut");
  expect([view performKeyEquivalent:Key(@"=", cmd)] && view->zooms == 0, "exclusive: no zoom shortcut");

  std::cout << "COTKeyPolicyTests passed\n";
  [pool release];
  return 0;
}
