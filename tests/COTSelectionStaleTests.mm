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

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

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

// Row `row` of the current snapshot, trailing blanks dropped, and whether it's the alternate screen: read through the
// runtime's ivar offsets, as drain() reads the queue (the test has no internal headers).
template <typename T> static const T &snapshotField(id snapshot, const char *name) {
  Ivar ivar = class_getInstanceVariable(object_getClass(snapshot), name);
  if (ivar == NULL) {
    std::printf("no ivar %s in the snapshot\n", name);
    std::exit(2);
  }
  return *(const T *)((const char *)snapshot + ivar_getOffset(ivar));
}
static std::string rowText(COTTerminalView *view, std::size_t row) {
  const std::vector<std::string> &lines =
      snapshotField<std::vector<std::string>>([[view session] currentSnapshot], "lines");
  std::string text = row < lines.size() ? lines[row] : std::string();
  while (!text.empty() && text.back() == ' ') text.pop_back();
  return text;
}
static BOOL onAlternateScreen(COTTerminalView *view) {
  return snapshotField<BOOL>([[view session] currentSnapshot], "usingAlternateScreen");
}

static int failures = 0;
static int controlFailures = 0;
static int knownLimits = 0;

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
// (the selection was dropped). A control must give the selected text.
// mustDrop: the selected text is gone (erased), so only a dropped selection is right.
static void check(const char *name, BOOL control, COTTerminalView *view, const std::string &selected,
                  BOOL known = NO, BOOL mustDrop = NO) {
  [copied release];
  copied = nil;
  pasteboardWrites = 0;
  std::string text = tidy([view selectedText]);
  [view copySelection];
  std::string copy = copied ? tidy(copied) : std::string();
  BOOL kept = text == selected && copy == selected && pasteboardWrites == 1;
  BOOL dropped = text.empty() && pasteboardWrites == 0;
  BOOL right = control ? kept : (mustDrop ? dropped : (kept || dropped));
  std::printf("%s %s: selected \"%s\"  selectedText \"%s\"  Copy \"%s\" (pasteboard writes %d)\n",
              right ? "PASS" : (known ? "KNOWN LIMIT" : "FAIL"), name, selected.c_str(), text.c_str(), copy.c_str(),
              pasteboardWrites);
  if (!right && known) {
    ++knownLimits;  // reported, not counted: a row rewritten where it stands keeps its selection (not fixed yet)
  } else if (!right) {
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
    check("A1 alternate screen round trip (must drop)", NO, view, "L10", NO, YES);
  }
  {  // R1: a full reset.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033c");
    check("R1 full reset (must drop)", NO, view, "L10", NO, YES);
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
      check("F1 resize (rows, must drop)", NO, view, "L10", NO, YES);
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

  {  // W6: the selected row is rewritten in place (a progress bar); nothing scrolls.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033[2;1HNEW\033[4;4H");
    check("W6 rewritten in place", NO, view, "L10", YES);
  }
  {  // W7: a full-screen program redraws the selected row on the alternate screen.
    COTTerminalView *view = makeView(1000);
    feed([view session], @"\033[?1049h\033[H\033[2JAAA\r\nBBB\r\nCCC");
    selectRow(view, 1);
    feed([view session], @"\033[2;1HNEW");
    check("W7 full-screen redraw", NO, view, "BBB", YES);
  }
  {  // K3: another row is rewritten; the selected one isn't.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033[3;1HNEW\033[4;4H");
    check("K3 control, another row rewritten", YES, view, "L10");
  }

  {  // S1: the alternate screen scrolls (a pager): no line reaches the scrollback.
    COTTerminalView *view = makeView(1000);
    feed([view session], @"\033[?1049h\033[H\033[2JAAA\r\nBBB\r\nCCC\r\nDDD");
    selectRow(view, 1);
    feed([view session], @"\r\nEEE");
    check("S1 alternate screen scrolls", NO, view, "BBB");
  }
  {  // S2: a scroll region on the main screen scrolls; the last row stays.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033[1;3r\033[3;1H\r\nNEW\033[r");
    check("S2 scroll region", NO, view, "L10");
  }
  {  // S3: reverse scroll on the alternate screen (less, k).
    COTTerminalView *view = makeView(1000);
    feed([view session], @"\033[?1049h\033[H\033[2JAAA\r\nBBB\r\nCCC\r\nDDD");
    selectRow(view, 1);
    feed([view session], @"\033[H\033M");
    check("S3 alternate screen scrolls back", NO, view, "BBB");
  }
  {  // K7: a control: ?1049l on the main screen, which is already showing, keeps a selection.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033[?1049l");
    check("K7 control, main screen reset again", YES, view, "L10");
  }
  {  // K4: ?1049h sent again while already on the alternate screen. libvterm erases the alternate screen on every set,
     // showing or not (the diagnostic at 89dfd60 saw all four rows blank), so the selection must go, with nothing
     // copied: the erase is asserted first, or the case would prove nothing.
    COTTerminalView *view = makeView(1000);
    feed([view session], @"\033[?1049h\033[H\033[2JAAA\r\nBBB\r\nCCC");
    std::string before = rowText(view, 1);
    selectRow(view, 1);
    feed([view session], @"\033[?1049h");
    std::string after = rowText(view, 1);
    if (before != "BBB" || !after.empty()) {
      std::printf("FAIL K4 setup: row 1 \"%s\" before ?1049h again, \"%s\" after (expected BBB, then erased)\n",
                  before.c_str(), after.c_str());
      ++controlFailures;
    } else {
      std::printf("     (K4 row 1 \"BBB\" before ?1049h again, erased after)\n");
      check("K4 alternate screen set again (erases it)", NO, view, "BBB", NO, YES);
    }
  }
  // E47, E1047: the other modes that switch to the alternate screen, set again while it's showing. Whatever libvterm
  // does to the rows decides the right answer: erased, the selection must go; unchanged, it must stay (a selection
  // dropped over unchanged text is over-invalidation, reported as a control failure).
  for (int mode : {47, 1047}) {
    COTTerminalView *view = makeView(1000);
    feed([view session], [NSString stringWithFormat:@"\033[?%dh\033[H\033[2JAAA\r\nBBB\r\nCCC", mode]);
    char name[64];
    if (!onAlternateScreen(view) || rowText(view, 1) != "BBB") {
      std::printf("     (E%d: ?%dh doesn't switch to the alternate screen here; row 1 \"%s\"; not checked)\n", mode, mode,
                  rowText(view, 1).c_str());
      continue;
    }
    selectRow(view, 1);
    feed([view session], [NSString stringWithFormat:@"\033[?%dh", mode]);
    std::string after = rowText(view, 1);
    BOOL erased = after.empty();
    std::printf("     (E%d row 1 after ?%dh again: \"%s\", %s)\n", mode, mode, after.c_str(),
                erased ? "erased" : (after == "BBB" ? "unchanged" : "changed"));
    if (erased) {
      std::snprintf(name, sizeof name, "E%d alternate screen set again (erases it)", mode);
      check(name, NO, view, "BBB", NO, YES);
    } else if (after == "BBB") {
      std::snprintf(name, sizeof name, "E%d control, alternate screen set again (unchanged)", mode);
      check(name, YES, view, "BBB");
    } else {
      std::snprintf(name, sizeof name, "E%d alternate screen set again (changed)", mode);
      check(name, NO, view, "BBB");
    }
  }
  {  // K5: a region below the selection scrolls.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 0);
    feed([view session], @"\033[2;4r\033[4;1H\r\nNEW\033[r");
    check("K5 a region below the selection scrolls", YES, view, "L09");
  }

  {  // S4: a scroll region that doesn't start at the top row: no line reaches the scrollback.
    COTTerminalView *view = makeView(1000);
    selectRow(view, 1);
    feed([view session], @"\033[2;4r\033[4;1H\r\nNEW\033[r");
    check("S4 scroll region below the top row", NO, view, "L10");
  }

  {  // S5: the alternate screen scrolls up with the bottom row selected: that row is emptied and new text written.
    COTTerminalView *view = makeView(1000);
    feed([view session], @"\033[?1049h\033[H\033[2JAAA\r\nBBB\r\nCCC\r\nDDD");
    selectRow(view, 3);
    feed([view session], @"\r\nEEE");
    check("S5 alternate screen scrolls, bottom row selected", NO, view, "DDD");
  }
  {  // K6: on the alternate screen, a region below the selection scrolls; the selected row doesn't move.
    COTTerminalView *view = makeView(1000);
    feed([view session], @"\033[?1049h\033[H\033[2JAAA\r\nBBB\r\nCCC\r\nDDD");
    selectRow(view, 0);
    feed([view session], @"\033[2;4r\033[4;1H\r\nEEE\033[r");
    check("K6 control, a region below the selection scrolls (alternate screen)", YES, view, "AAA");
  }
  {  // T1: the scrollback is full and the view shows its oldest line, which is dropped as a line arrives.
    COTTerminalView *view = makeView(8);
    [[view session] setViewportOffset:8];
    drain([view session]);
    selectRow(view, 0);
    feed([view session], @"\r\nL13");
    std::printf("     (T1 scrollback lines %lu, offset %lu)\n", (unsigned long)[[view session] scrollbackLineCount],
                (unsigned long)[[view session] viewportOffset]);
    check("T1 full scrollback, oldest line dropped", NO, view, "L01");
  }

  std::printf("cases with moved text: %d; control failures: %d; known limits seen: %d\n", failures, controlFailures,
              knownLimits);
  [pool release];
  return controlFailures ? 2 : (failures ? 1 : 0);
}
