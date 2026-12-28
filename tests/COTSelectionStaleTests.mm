// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// A selection and Copy after the text under it moves, with no window and no shell. The view keeps its selection as
// rows of the screen; when the view snaps to the bottom, or output arrives (scrolled back or not, with the scrollback
// full or not), other text comes to lie on those rows. -selectedText and Copy must then give the text that was
// selected, or nothing (the selection cleared), never the text that moved under it. Each read comes right after the
// change, behind the terminal queue, without running the run loop: before any redraw or notification could tidy up.
//
// The session observes (no child; output is fed in). Copy is refused for an observer, so the test lets it copy, into a
// stand-in pasteboard: the real clipboard is never touched.
//
// Exit 0: every case right. 1: a case gave moved text. 2: a control (rows unchanged) failed, so the test itself is
// wrong.

#import <CocoaTerminal/CocoaTerminal.h>
#import <objc/runtime.h>
#if defined(_WIN32) && !defined(HAVE_MODE_T)
#define HAVE_MODE_T 1  // as in COTTerminalSession.mm: MinGW already has mode_t
#endif
#import <dispatch/dispatch.h>

#include <cstdio>
#include <cstdlib>
#include <string>

// The stand-in pasteboard: keeps what Copy writes.
// The replaced method's own type encoding: BOOL is signed char on some platforms and unsigned char on others, and
// libobjc2's typed selectors ignore a replacement registered under the wrong types.
static const char *OriginalTypes(Class cls, SEL sel) {
  return method_getTypeEncoding(class_getInstanceMethod(cls, sel));
}

static NSString *copied;
static int pasteboardWrites;
@interface COTSpyPasteboard : NSObject
@end
@implementation COTSpyPasteboard
- (NSInteger)declareTypes:(NSArray *)types owner:(id)owner {
  (void)types;
  (void)owner;
  return 0;
}
- (BOOL)setString:(NSString *)string forType:(NSString *)type {
  (void)type;
  ++pasteboardWrites;
  [copied release];
  copied = [string copy];
  return YES;
}
@end
static id spyPasteboard;
static id generalPasteboard(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return spyPasteboard;
}
static BOOL copyAllowed = YES;
static BOOL allowCopy(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return copyAllowed;
}

static void drain(COTTerminalSession *session) {
  Ivar ivar = class_getInstanceVariable([COTTerminalSession class], "_terminalQueue");
  dispatch_queue_t queue = *(dispatch_queue_t *)((char *)session + ivar_getOffset(ivar));
  dispatch_sync(queue, ^{});
}

static void feed(COTTerminalSession *session, NSString *text) {
  [session ingestOutputData:[text dataUsingEncoding:NSUTF8StringEncoding]];
  drain(session);
}

@interface COTTerminalView (SelectionStaleTests)
- (void)selectFromRow:(NSInteger)startRow column:(NSInteger)startColumn toRow:(NSInteger)endRow column:(NSInteger)endColumn
           onSnapshot:(id)snapshot;
- (BOOL)selectionMatchesSnapshot:(id)snapshot;
@end
@interface COTTerminalSession (SelectionStaleTests)
- (id)currentSnapshot;
@end

// What a drag over columns 0-2 of one row leaves: a selection on the rows on screen now.
static void selectRow(COTTerminalView *view, NSInteger row) {
  [view selectFromRow:row column:0 toRow:row column:3 onSnapshot:[[view session] currentSnapshot]];
}

// Trailing blanks of each line dropped (the last row of a selection keeps them).
static std::string tidy(NSString *text) {
  std::string out;
  NSArray *lines = [text componentsSeparatedByString:@"\n"];
  for (NSUInteger i = 0; i < [lines count]; ++i) {
    NSString *trimmed = [lines objectAtIndex:i];
    while ([trimmed hasSuffix:@" "]) trimmed = [trimmed substringToIndex:[trimmed length] - 1];
    if (i > 0) out += "\n";
    out += [trimmed UTF8String];
  }
  return out;
}

// fixed: the grid can't be resized (a resizable one is only for the reflow case).
static COTTerminalView *makeView(NSUInteger scrollbackLimit, BOOL fixed = YES) {
  COTTerminalConfiguration *config = [[[COTTerminalConfiguration defaultConfiguration] copy] autorelease];
  config.inputPolicy = COTTerminalInputPolicyObserve;
  config.sizingPolicy = fixed ? COTTerminalSizingPolicyFixedGrid : COTTerminalSizingPolicyFollowView;
  config.initialColumns = 20;
  config.initialRows = 4;
  [config setScrollbackLineLimit:scrollbackLimit];
  COTTerminalView *view = [[[COTTerminalView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)
                                                    configuration:config] autorelease];
  NSMutableString *text = [NSMutableString string];
  for (int i = 1; i <= 11; ++i) [text appendFormat:@"L%02d\r\n", i];
  [text appendString:@"L12"];
  feed([view session], text);
  return view;
}

static int failures = 0;
static int controlFailures = 0;

static BOOL hasSelection(COTTerminalView *view) {
  Ivar ivar = class_getInstanceVariable([COTTerminalView class], "_hasSelection");
  return *(BOOL *)((char *)view + ivar_getOffset(ivar));
}

static void spin(NSTimeInterval seconds) {
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

// The highlight: what the draw paths ask (does the selection match the snapshot drawn?) right after the change, and
// whether the screen update, once delivered, has dropped the selection. Nothing here reads the selected text.
static void checkHighlight(const char *name, BOOL control, COTTerminalView *view) {
  BOOL drawnNow = [view selectionMatchesSnapshot:[[view session] currentSnapshot]];
  spin(0.5);  // the session's screen update reaches the view on the main thread
  BOOL stillSelected = hasSelection(view);
  BOOL right = control ? (drawnNow && stillSelected) : (!drawnNow && !stillSelected);
  std::printf("%s %s: highlight drawn before the update %s; selection after the update %s\n", right ? "PASS" : "FAIL",
              name, drawnNow ? "yes" : "no", stillSelected ? "kept" : "dropped");
  if (!right) {
    if (control) {
      ++controlFailures;
    } else {
      ++failures;
    }
  }
}

// Reads -selectedText and Copy. Right: the selected text from both, or nothing from both with the pasteboard untouched
// (the selection was dropped). A control must give the selected text; MustDrop, nothing.
enum { Moved = 0, Control = 1, MustDrop = 2 };
static void check(const char *name, int mode, COTTerminalView *view, const std::string &selected) {
  BOOL control = mode == Control;
  [copied release];
  copied = nil;
  pasteboardWrites = 0;
  std::string text = tidy([view selectedText]);
  [view copySelection];
  std::string copy = copied ? tidy(copied) : std::string();
  BOOL kept = text == selected && copy == selected && pasteboardWrites == 1;
  BOOL dropped = text.empty() && pasteboardWrites == 0;
  BOOL right = mode == Control ? kept : mode == MustDrop ? dropped : (kept || dropped);
  std::printf("%s %s: selected \"%s\"  selectedText \"%s\"  Copy \"%s\" (pasteboard writes %d)\n",
              right ? "PASS" : "FAIL", name, selected.c_str(), text.c_str(), copy.c_str(), pasteboardWrites);
  if (!right) {
    if (control) {
      ++controlFailures;
    } else {
      ++failures;
    }
  }
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  [NSApplication sharedApplication];
  spyPasteboard = [[COTSpyPasteboard alloc] init];
  class_replaceMethod(object_getClass([NSPasteboard class]), @selector(generalPasteboard), (IMP)generalPasteboard,
                      OriginalTypes(object_getClass([NSPasteboard class]), @selector(generalPasteboard)));
  class_replaceMethod([COTTerminalSession class], @selector(allowsLocalCopy), (IMP)allowCopy, OriginalTypes([COTTerminalSession class], @selector(allowsLocalCopy)));

  {  // I0, control: the replacements are the methods a message actually reaches (the stub's answer flips with its flag).
    COTTerminalView *view = makeView(1000);
    copyAllowed = NO;
    BOOL off = [[view session] allowsLocalCopy];
    copyAllowed = YES;
    BOOL on = [[view session] allowsLocalCopy];
    BOOL spy = [NSPasteboard generalPasteboard] == spyPasteboard;
    if (off || !on || !spy) {
      std::printf("FAIL I0 control, replacements reached: allowsLocalCopy off=%d on=%d, generalPasteboard spy=%d\n", off, on,
                  spy);
      ++controlFailures;
    } else {
      std::printf("ok   I0 control, replacements reached\n");
    }
  }
  {  // K1: nothing changes; the selection and Copy still work.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    drain([view session]);
    check("K1 control, rows unchanged", YES, view, "L10");
  }
  {  // K2: scrolled back; the offset set again to the same value.
    COTTerminalView *view = makeView(1000);
    [[view session] setViewportOffset:3];
    drain([view session]);
    selectRow(view, 0);
    [[view session] setViewportOffset:3];
    drain([view session]);
    check("K2 control, scrolled back, offset unchanged", YES, view, "L06");
  }
  {  // W1: the view snaps to the bottom.
    COTTerminalView *view = makeView(1000);
    [[view session] setViewportOffset:3];
    drain([view session]);
    selectRow(view, 0);
    [[view session] scrollToBottom];
    drain([view session]);
    check("W1 snap to bottom", NO, view, "L06");
  }
  {  // W2: output at the bottom moves the screen up a line.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\r\nL13");
    check("W2 output at bottom", NO, view, "L10");
  }
  {  // W3: output while scrolled back; the scrollback grows and the offset stays.
    COTTerminalView *view = makeView(1000);
    [[view session] setViewportOffset:3];
    drain([view session]);
    selectRow(view, 0);
    feed([view session], @"\r\nL13");
    check("W3 output while scrolled back", NO, view, "L06");
  }
  {  // W4: the scrollback is full: one line drops as one arrives; its length and the offset don't change.
    COTTerminalView *view = makeView(8);
    [[view session] setViewportOffset:3];
    drain([view session]);
    selectRow(view, 0);
    feed([view session], @"\r\nL13");
    std::printf("     (W4 scrollback lines %lu, offset %lu)\n", (unsigned long)[[view session] scrollbackLineCount],
                (unsigned long)[[view session] viewportOffset]);
    check("W4 full scrollback", NO, view, "L06");
  }
  {  // W5: select all, then the view snaps to the bottom.
    COTTerminalView *view = makeView(1000);
    [[view session] setViewportOffset:3];
    drain([view session]);
    [view selectAll];
    [[view session] scrollToBottom];
    drain([view session]);
    check("W5 select all, then snap", NO, view, "L06\nL07\nL08\nL09");
  }
  {  // A1: the alternate screen entered and left again before any redraw: the line ids are the same, the screen not.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033[?1049h\033[2JALT\033[?1049l");
    check("A1 alternate screen round trip (must drop)", MustDrop, view, "L10");
  }
  {  // R1: a full reset.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033c");
    check("R1 full reset (must drop)", MustDrop, view, "L10");
  }
  {  // F1: the grid resized (rows only; a width change already clears it in the view), so text may be rewrapped.
    COTTerminalView *view = makeView(1000, NO);
    if ([[view session] columns] != 20 || [[view session] rows] != 4) {
      std::printf("FAIL F1 setup: the grid is %lux%lu, not 20x4\n", (unsigned long)[[view session] columns],
                  (unsigned long)[[view session] rows]);
      ++controlFailures;
    } else {
      selectRow(view, 1);
      [[view session] resizeToColumns:20 rows:6];
      drain([view session]);
      check("F1 resize (rows, must drop)", MustDrop, view, "L10");
    }
  }
  {  // C1: the scrollback cleared at the bottom: the screen rows didn't move, so the selection stands.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033[3J");
    check("C1 scrollback cleared at bottom (kept)", YES, view, "L10");
  }
  {  // C2: the scrollback cleared while scrolled back: the view returns to the screen.
    COTTerminalView *view = makeView(1000);
    [[view session] setViewportOffset:3];
    drain([view session]);
    selectRow(view, 0);
    feed([view session], @"\033[3J");
    check("C2 scrollback cleared while scrolled back", NO, view, "L06");
  }

  {  // H0: nothing changes; the highlight stays through a screen update.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033[?25l");  // a screen update that moves no rows (the cursor hidden)
    checkHighlight("H0 control, highlight kept", YES, view);
  }
  {  // H1: the view snaps to the bottom; the highlight isn't drawn on the new rows, and the update drops it.
    COTTerminalView *view = makeView(1000);
    [[view session] setViewportOffset:3];
    drain([view session]);
    spin(0.3);
    selectRow(view, 0);
    [[view session] scrollToBottom];
    drain([view session]);
    checkHighlight("H1 highlight after snap to bottom", NO, view);
  }
  {  // H2: output with a full scrollback: the highlight goes too.
    COTTerminalView *view = makeView(8);
    [[view session] setViewportOffset:3];
    drain([view session]);
    spin(0.3);
    selectRow(view, 0);
    feed([view session], @"\r\nL13");
    checkHighlight("H2 highlight after output with a full scrollback", NO, view);
  }

  std::printf("cases with moved text: %d; control failures: %d\n", failures, controlFailures);
  [pool release];
  return controlFailures ? 2 : (failures ? 1 : 0);
}
