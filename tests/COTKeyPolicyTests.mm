// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// keyboardCapturePolicy: who gets a key the host's menu, the view's shortcuts and the program all want. Needs a
// display; skips without.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>

#if defined(GNUSTEP)
#import <objc/runtime.h>
#endif

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    std::exit(1);
  }
}

@interface PolicyView : COTTerminalView {
@public
  int zooms, outs, copies, pastes, menu, bigger, smaller, undos;
}
@end
@implementation PolicyView
- (void)zoomIn { zooms++; }
- (void)zoomOut { outs++; }
- (void)keyDown:(NSEvent *)event {
  if ([[event characters] isEqualToString:@"\037"]) undos++;  // Ctrl+_ on its way to the program
  [super keyDown:event];
}
- (void)bigger:(id)sender {
  (void)sender;
  bigger++;
}
- (void)smaller:(id)sender {
  (void)sender;
  smaller++;
}
- (void)copySelection { copies++; }
- (void)pasteFromClipboard { pastes++; }
- (void)menuItem:(id)sender {
  (void)sender;
  menu++;
}
@end

static NSEvent *Key(NSString *key, NSUInteger flags) {
  return [NSEvent keyEventWithType:NSKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                        characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:0];
}

// A key whose character differs from its unmodified one, as Windows reports Ctrl with a key: a German keyboard's + is
// where a US ] is, so Ctrl++ comes as 0x1d with "+" unmodified.
static NSEvent *Key(NSString *characters, NSString *base, NSUInteger flags) {
  return [NSEvent keyEventWithType:NSKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                        characters:characters charactersIgnoringModifiers:base isARepeat:NO keyCode:0];
}

// A key as GNUstep's -[NSApplication sendEvent:] delivers it: the window's key equivalents (down to the focused view),
// then the main menu's, and only then keyDown:. Calling the view's -performKeyEquivalent: alone would skip the menu.
static void Press(NSView *view, NSEvent *event) {
  if (![[view window] performKeyEquivalent:event] && ![[NSApp mainMenu] performKeyEquivalent:event]) {
    [view keyDown:event];
  }
}

static PolicyView *View(COTKeyboardCapturePolicy policy, BOOL focused, BOOL windowsClipboardKeys = NO,
                        BOOL biggerMenuItem = NO) {
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  [configuration setControlVPastes:windowsClipboardKeys];
  [configuration setControlCCopiesSelection:windowsClipboardKeys];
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
  if (biggerMenuItem) {
    [[menu addItemWithTitle:@"Bigger" action:@selector(bigger:) keyEquivalent:@"+"] setTarget:view];
    [[menu addItemWithTitle:@"Smaller" action:@selector(smaller:) keyEquivalent:@"-"] setTarget:view];
  }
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

  // The zoom keys: the host's menu first, on any layout; the view zooms when the menu doesn't take them.
  NSString *ctrlBracket = [NSString stringWithFormat:@"%C", (unichar)0x1d];
  NSString *ctrlUnderscore = [NSString stringWithFormat:@"%C", (unichar)0x1f];
  view = View(COTKeyboardCapturePolicyTerminalDefault, YES, NO, YES);
  expect([view performKeyEquivalent:Key(ctrlBracket, @"+", cmd)] && view->bigger == 1 && view->zooms == 0,
         "default: German Ctrl++ goes to the host's Bigger item");
  expect([view performKeyEquivalent:Key(@"+", cmd)] && view->bigger == 2 && view->zooms == 0,
         "default: Ctrl++ goes to the host's Bigger item");
  expect([view performKeyEquivalent:Key(@"-", cmd)] && view->smaller == 1 && view->outs == 0,
         "default: Ctrl+- goes to the host's Smaller item");
  view = View(COTKeyboardCapturePolicyHostPreferred, YES, NO, YES);
  expect([view performKeyEquivalent:Key(ctrlBracket, @"+", cmd)] && view->bigger == 1 && view->zooms == 0,
         "host preferred: German Ctrl++ goes to the host's Bigger item");
  // Ctrl+Shift+- is Ctrl+_ (undo), not the menu's Smaller: GNUstep's menu ignores Shift on "-" (Workforce build 10).
  Press(view, Key(ctrlUnderscore, @"-", cmd | shift));
  expect(view->smaller == 0 && view->outs == 0 && view->undos == 1,
         "host preferred: Ctrl+Shift+- goes to the program, not the menu's Smaller");
  expect([view performKeyEquivalent:Key(@"-", cmd)] && view->smaller == 1, "host preferred: Ctrl+- is the menu's Smaller");
  view = View(COTKeyboardCapturePolicyTerminalDefault, YES, NO, YES);
  Press(view, Key(ctrlUnderscore, @"-", cmd | shift));
  expect(view->smaller == 0 && view->outs == 0 && view->undos == 1,
         "default: Ctrl+Shift+- goes to the program, not the menu's Smaller");
  view = View(COTKeyboardCapturePolicyTerminalDefault, YES);
  expect([view performKeyEquivalent:Key(ctrlBracket, @"+", cmd)] && view->zooms == 1,
         "no menu item: German Ctrl++ zooms the view instead of sending Ctrl+]");
  [view performKeyEquivalent:Key(ctrlUnderscore, @"-", cmd | shift)];
  [view keyDown:Key(ctrlUnderscore, @"-", cmd | shift)];
  expect(view->outs == 0,
         "Ctrl+Shift+- is still Ctrl+_ for the program");
  expect([view performKeyEquivalent:Key(@"-", cmd)] && view->outs == 1, "no menu item: Ctrl+- zooms the view out");
  view = View(COTKeyboardCapturePolicyTerminalExclusive, YES, NO, YES);
  expect([view performKeyEquivalent:Key(ctrlBracket, @"+", cmd)] && view->bigger == 0 && view->zooms == 0,
         "exclusive: German Ctrl++ goes to the program");

  // controlVPastes and controlCCopiesSelection: off by default, and then Ctrl+V and Ctrl+C go to the program.
  const NSUInteger ctrl = NSControlKeyMask;
  view = View(COTKeyboardCapturePolicyTerminalDefault, YES);
  expect([view performKeyEquivalent:Key(@"v", ctrl)] && view->pastes == 0, "off: Ctrl+V goes to the program");
  expect([view performKeyEquivalent:Key(@"V", cmd | shift)] && view->pastes == 1, "off: Ctrl+Shift+V still pastes");
  [view selectAll];
  expect([view performKeyEquivalent:Key(@"c", ctrl)] && view->copies == 0, "off: Ctrl+C is ^C even with a selection");

  view = View(COTKeyboardCapturePolicyTerminalDefault, YES, YES);
  expect([view performKeyEquivalent:Key(@"v", ctrl)] && view->pastes == 1, "on: Ctrl+V pastes (key equivalent)");
  [view keyDown:Key(@"v", cmd)];
  expect(view->pastes == 2, "on: Ctrl+V pastes (keyDown, with Ctrl reported as Command)");
  expect([view performKeyEquivalent:Key(@"V", cmd | shift)] && view->pastes == 3, "on: Ctrl+Shift+V still pastes");
  [view performKeyEquivalent:Key(@"v", ctrl | NSAlternateKeyMask)];
  expect(view->pastes == 3, "on: Ctrl+Alt+V isn't a paste");
  expect([view performKeyEquivalent:Key(@"c", ctrl)] && view->copies == 0, "on: Ctrl+C with no selection is ^C");
  [view selectAll];
  expect([view performKeyEquivalent:Key(@"c", ctrl)] && view->copies == 1, "on: Ctrl+C with a selection copies");
  expect([view performKeyEquivalent:Key(@"c", ctrl)] && view->copies == 1, "on: the copy cleared the selection, so ^C next");

  view = View(COTKeyboardCapturePolicyTerminalExclusive, YES, YES);
  [view selectAll];
  expect([view performKeyEquivalent:Key(@"v", ctrl)] && view->pastes == 0, "exclusive: Ctrl+V goes to the program");
  expect([view performKeyEquivalent:Key(@"c", ctrl)] && view->copies == 0, "exclusive: Ctrl+C goes to the program");

  // Edit > Copy is on only with a selection, whichever selector of that name the app's menu item has: GNUstep's
  // runtime can hold several, one for each type signature, so they differ as pointers.
  SEL copySelectors[] = {
    @selector(copy:), NSSelectorFromString(@"copy:"),
#if defined(GNUSTEP)
    sel_registerTypedName_np("copy:", ""), sel_registerTypedName_np("copy:", "v24@0:8@16"),
#endif
  };
  COTTerminalView *interactive = [[[COTTerminalView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)
                                                           configuration:[COTTerminalConfiguration defaultConfiguration]] autorelease];
  for (SEL action : copySelectors) {
    NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:@"Copy" action:action keyEquivalent:@""] autorelease];
    [interactive clearSelection];
    expect(![interactive validateMenuItem:item], "Copy is off with no selection");
    [interactive selectAll];
    expect([interactive validateMenuItem:item], "Copy is on with a selection");
  }

  COTTerminalConfiguration *on = [COTTerminalConfiguration defaultConfiguration];
  expect(![on controlVPastes] && ![on controlCCopiesSelection], "the Windows clipboard keys should be off by default");
  [on setControlVPastes:YES];
  [on setControlCCopiesSelection:YES];
  COTTerminalConfiguration *onCopy = [on copy];
  expect([onCopy controlVPastes] && [onCopy controlCCopiesSelection], "a copied configuration lost the clipboard keys");
  [onCopy release];

  std::cout << "COTKeyPolicyTests passed\n";
  [pool release];
  return 0;
}
