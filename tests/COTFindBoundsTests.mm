// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// Find in the scrollback at its edges, with no window and no shell (COTTerminalSearchTests covers the same calls in a
// window with a shell, which this machine can't run). An empty search and no match find nothing and leave no
// selection; both directions wrap; the oldest line kept is found and one dropped past the scrollback limit isn't; a
// match on the live screen's last row is found and shown; and a search carries on from the right match after output
// has pushed lines out of a full scrollback.
//
// The session observes (no child; output is fed in). Copy goes to a stand-in pasteboard.
//
// Exit 0: every case right. 1: a case wrong. 2: a control failed, so the test itself is wrong.

#import <CocoaTerminal/CocoaTerminal.h>
#import <objc/runtime.h>
#if defined(_WIN32) && !defined(HAVE_MODE_T)
#define HAVE_MODE_T 1  // as in COTTerminalSession.mm: MinGW already has mode_t
#endif
#import <dispatch/dispatch.h>

#include <cstdio>
#include <string>

static void drain(COTTerminalSession *session) {
  Ivar ivar = class_getInstanceVariable([COTTerminalSession class], "_terminalQueue");
  dispatch_queue_t queue = *(dispatch_queue_t *)((char *)session + ivar_getOffset(ivar));
  dispatch_sync(queue, ^{});
}

static void feed(COTTerminalSession *session, NSString *text) {
  [session ingestOutputData:[text dataUsingEncoding:NSUTF8StringEncoding]];
  drain(session);
}

static int failures;
static int controlFailures;

static void expect(BOOL ok, BOOL control, const char *name, NSString *detail) {
  std::printf("%s %s%s%s%s\n", ok ? "PASS" : "FAIL", control ? "control " : "", name, detail ? ": " : "",
              detail ? [detail UTF8String] : "");
  if (!ok) {
    if (control) ++controlFailures;
    else ++failures;
  }
}

// 10 columns by 4 rows; `count` numbered lines "Lnn" with the given ones marked "Lnn x".
static COTTerminalView *makeView(NSUInteger scrollbackLimit, int count, NSArray *marked) {
  COTTerminalConfiguration *config = [[[COTTerminalConfiguration defaultConfiguration] copy] autorelease];
  config.inputPolicy = COTTerminalInputPolicyObserve;
  config.sizingPolicy = COTTerminalSizingPolicyFixedGrid;
  config.initialColumns = 10;
  config.initialRows = 4;
  [config setScrollbackLineLimit:scrollbackLimit];
  COTTerminalView *view = [[[COTTerminalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)
                                                    configuration:config] autorelease];
  NSMutableString *text = [NSMutableString string];
  for (int i = 1; i <= count; ++i) {
    BOOL mark = [marked containsObject:[NSNumber numberWithInt:i]];
    [text appendFormat:@"L%02d%@%@", i, mark ? @" x" : @"", i < count ? @"\r\n" : @""];
  }
  feed([view session], text);
  return view;
}

// Which marked line the current match is on: the number of the visible line holding the selected "x".
static int matchedNumber(COTTerminalView *view) {
  if ([[view selectedText] length] == 0) return 0;
  Ivar ivar = class_getInstanceVariable([COTTerminalView class], "_selectionAnchorRow");
  NSInteger row = *(NSInteger *)((char *)view + ivar_getOffset(ivar));
  NSArray *lines = [[view session] visibleLines];
  if (row < 0 || row >= (NSInteger)[lines count]) return -1;
  NSString *line = [lines objectAtIndex:(NSUInteger)row];
  if (![line hasPrefix:@"L"] || [line length] < 3) return -1;
  return [[line substringWithRange:NSMakeRange(1, 2)] intValue];
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  [NSApplication sharedApplication];

  {  // Empty text and no match: NO, and no selection left behind.
    COTTerminalView *view = makeView(100, 20, [NSArray arrayWithObjects:@5, nil]);
    expect([view findPrevious:@"x"] && matchedNumber(view) == 5, YES, "the marked line is found", nil);
    expect(![view findPrevious:@""] && [[view selectedText] length] == 0, NO, "F1 empty search: nothing, no selection",
           nil);
    expect([view findPrevious:@"x"], YES, "found again", nil);
    expect(![view findNext:@"nothing-here"] && [[view selectedText] length] == 0, NO,
           "F2 no match: nothing, no selection", nil);
  }
  {  // Wrap both ways over three marks: 3, 9, 15 (of 20; 4 rows on screen, the rest scrollback).
    COTTerminalView *view = makeView(100, 20, [NSArray arrayWithObjects:@3, @9, @15, nil]);
    int up[4], down[4];
    for (int i = 0; i < 4; ++i) { [view findPrevious:@"x"]; up[i] = matchedNumber(view); }
    COTTerminalView *view2 = makeView(100, 20, [NSArray arrayWithObjects:@3, @9, @15, nil]);
    for (int i = 0; i < 4; ++i) { [view2 findNext:@"x"]; down[i] = matchedNumber(view2); }
    expect(up[0] == 15 && up[1] == 9 && up[2] == 3 && up[3] == 15, NO, "F3 upward: newest first, then wraps",
           [NSString stringWithFormat:@"%d %d %d %d", up[0], up[1], up[2], up[3]]);
    expect(down[0] == 3 && down[1] == 9 && down[2] == 15 && down[3] == 3, NO, "F4 downward: oldest first, then wraps",
           [NSString stringWithFormat:@"%d %d %d %d", down[0], down[1], down[2], down[3]]);
  }
  {  // Scrollback edges: limit 6, 20 lines: lines 11-16 kept in the scrollback, 17-20 on screen; 1-10 dropped.
    COTTerminalView *view = makeView(6, 20, [NSArray arrayWithObjects:@10, @11, @20, nil]);
    expect([[view session] scrollbackLineCount] == 6, YES, "the scrollback holds 6 lines",
           [NSString stringWithFormat:@"%lu", (unsigned long)[[view session] scrollbackLineCount]]);
    [view findNext:@"x"];
    int oldest = matchedNumber(view);
    expect(oldest == 11, NO, "F5 the oldest kept line is found (and the dropped one before it isn't)",
           [NSString stringWithFormat:@"first downward match L%02d", oldest]);
    expect([[view session] viewportOffset] > 0, NO, "F5 and scrolled back to show it",
           [NSString stringWithFormat:@"offset %lu", (unsigned long)[[view session] viewportOffset]]);
    [view findNext:@"x"];
    int last = matchedNumber(view);
    expect(last == 20, NO, "F6 the live screen's last row is found next",
           [NSString stringWithFormat:@"L%02d", last]);
    [view findNext:@"x"];
    expect(matchedNumber(view) == 11, NO, "F7 and the next wraps to the oldest kept, never the dropped L10",
           [NSString stringWithFormat:@"L%02d", matchedNumber(view)]);
  }
  {  // Carrying on after output with a full scrollback: limit 6, marks on 12 and 16. Find L16 upward, then a line pushes
     // L11 out; the next upward search must give L12 (the next older match), not L16 again.
    COTTerminalView *view = makeView(6, 20, [NSArray arrayWithObjects:@12, @16, nil]);
    [view findPrevious:@"x"];
    int first = matchedNumber(view);
    expect(first == 16, YES, "the newest mark first", [NSString stringWithFormat:@"L%02d", first]);
    feed([view session], @"\r\nL21");
    [view findPrevious:@"x"];
    int next = matchedNumber(view);
    expect(next == 12, NO, "F8 upward after lines left a full scrollback: the next older match",
           [NSString stringWithFormat:@"L%02d", next]);
  }
  {  // The same downward, with the next mark right after: find L12, one line pushes out, and the next downward search
     // must give L13; carrying on from the old line number would start on L13 past its match and skip it.
    COTTerminalView *view = makeView(6, 20, [NSArray arrayWithObjects:@12, @13, nil]);
    [view findNext:@"x"];
    int first = matchedNumber(view);
    expect(first == 12, YES, "the oldest mark first", [NSString stringWithFormat:@"L%02d", first]);
    feed([view session], @"\r\nL21");
    [view findNext:@"x"];
    int next = matchedNumber(view);
    expect(next == 13, NO, "F9 downward after lines left a full scrollback: the next newer match",
           [NSString stringWithFormat:@"L%02d", next]);
  }

  {  // The match's own line leaves the scrollback: downward carries on from the oldest line kept, upward wraps to the
     // newest. Limit 6, marks on 12, 16 and 19; three more lines keep 15-20, so L12 is gone.
    COTTerminalView *view = makeView(6, 20, [NSArray arrayWithObjects:@12, @16, @19, nil]);
    [view findNext:@"x"];
    expect(matchedNumber(view) == 12, YES, "L12 found first", nil);
    feed([view session], @"\r\nL21\r\nL22\r\nL23");
    [view findNext:@"x"];
    expect(matchedNumber(view) == 16, NO, "F10 downward after the match's line left: the oldest kept match",
           [NSString stringWithFormat:@"L%02d", matchedNumber(view)]);
    COTTerminalView *up = makeView(6, 20, [NSArray arrayWithObjects:@12, @16, @19, nil]);
    [up findNext:@"x"];
    feed([up session], @"\r\nL21\r\nL22\r\nL23");
    [up findPrevious:@"x"];
    expect(matchedNumber(up) == 19, NO, "F11 upward after the match's line left: wraps to the newest",
           [NSString stringWithFormat:@"L%02d", matchedNumber(up)]);
  }

  [pool drain];
  if (controlFailures > 0) {
    std::printf("controls failed: %d\n", controlFailures);
    return 2;
  }
  std::printf("%s: %d case(s) wrong\n", failures ? "FAIL" : "PASS", failures);
  return failures ? 1 : 0;
}
