// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// Two sessions made from one configuration, as CocoaTerminal.app makes one per window, stay apart: each holds its own
// copy of the configuration, and what a program writes to one (text, scrollback, title, working directory, screen and
// modes) shows in that one only, including the title notification the app's window controller listens for. Ending
// one leaves the other working. Output is fed straight to observing sessions: no shell, no PTY, no view, no window.
//
// Exit 0: every case right. 1: a case failed. 2: a control failed (the test itself is wrong).

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdio>

static int failures;
static int controlFailures;

static void Check(BOOL ok, const char *name, NSString *detail) {
  printf("%s: %s%s%s\n", ok ? "ok" : "FAIL", name, detail ? " -- " : "", detail ? [detail UTF8String] : "");
  if (!ok) failures++;
}

static void Control(BOOL ok, const char *name) {
  printf("%s: control: %s\n", ok ? "ok" : "CONTROL FAILED", name);
  if (!ok) controlFailures++;
}

static void Feed(COTTerminalSession *session, NSString *text) {
  [session ingestOutputData:[text dataUsingEncoding:NSUTF8StringEncoding]];
}

// Output is parsed on each session's own queue and its notices come back on the main queue: run the main loop until
// `done` holds or `seconds` pass. YES if it held.
static BOOL WaitFor(BOOL (^done)(void), NSTimeInterval seconds) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (!done()) {
    if ([deadline timeIntervalSinceNow] <= 0) {
      return done();
    }
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  }
  return YES;
}

// Lets anything already on its way arrive, for checks that something did NOT happen.
static void Drain(void) {
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
}

static NSString *FirstLine(COTTerminalSession *session) {
  NSArray *lines = [session visibleLines];
  return [lines count] > 0 ? [lines objectAtIndex:0] : @"";
}

static BOOL ScreenContains(COTTerminalSession *session, NSString *text) {
  return [[[session visibleLines] componentsJoinedByString:@"\n"] rangeOfString:text].location != NSNotFound;
}

// Counts the title and working-directory notifications posted for one session.
@interface IsolationCounter : NSObject {
@public
  NSUInteger titles;
  NSUInteger directories;
}
@end
@implementation IsolationCounter
- (void)title:(NSNotification *)note {
  (void)note;
  ++titles;
}
- (void)directory:(NSNotification *)note {
  (void)note;
  ++directories;
}
@end

static IsolationCounter *Watch(COTTerminalSession *session) {
  IsolationCounter *counter = [[[IsolationCounter alloc] init] autorelease];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  // The name the app's window controller observes (app/COTTerminalWindowController.mm), for its own session only.
  [center addObserver:counter selector:@selector(title:) name:@"COTTerminalSessionTitleDidChangeNotification"
               object:session];
  [center addObserver:counter selector:@selector(directory:)
                 name:COTTerminalSessionWorkingDirectoryDidChangeNotification
               object:session];
  return counter;
}

int main(void) {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];

  // One configuration, as the app's config store hands out, used for both.
  COTTerminalConfiguration *shared = [[[COTTerminalConfiguration defaultConfiguration] copy] autorelease];
  [shared setInputPolicy:COTTerminalInputPolicyObserve];  // the sessions take output they're fed
  [shared setInitialColumns:40];
  [shared setInitialRows:6];
  [shared setScrollbackLineLimit:50];
  double sharedSize = [[shared theme] fontSize];

  COTTerminalSession *a = [[COTTerminalSession alloc] initWithConfiguration:shared];
  COTTerminalSession *b = [[COTTerminalSession alloc] initWithConfiguration:shared];
  Control(a != nil && b != nil && a != b, "two sessions from one configuration");
  if (a == nil || b == nil) {
    printf("COTSessionIsolationTests: no sessions\n");
    return 2;
  }
  Control(![a isRunning] && ![b isRunning], "neither is started (no shell)");
  IsolationCounter *watchA = Watch(a);
  IsolationCounter *watchB = Watch(b);

  // C1: each session holds its own copy of the configuration, apart from the caller's and from each other.
  Check([a configuration] != shared && [b configuration] != shared && [a configuration] != [b configuration] &&
          [[a configuration] theme] != [[b configuration] theme],
        "C1 each session copies the configuration", nil);
  [[shared theme] setFontSize:sharedSize + 7];
  [shared setScrollbackLineLimit:3];
  Check([[[a configuration] theme] fontSize] == sharedSize && [[[b configuration] theme] fontSize] == sharedSize &&
          [[a configuration] scrollbackLineLimit] == 50 && [[b configuration] scrollbackLineLimit] == 50,
        "C1 changing the caller's configuration later changes neither", nil);
  [[[a configuration] theme] setFontSize:sharedSize + 3];
  Check([[[b configuration] theme] fontSize] == sharedSize, "C1 changing one session's theme leaves the other's",
        [NSString stringWithFormat:@"b=%.1f", [[[b configuration] theme] fontSize]]);

  // G1: text written to each shows in that one only.
  Feed(a, @"alpha-only\r\n");
  Feed(b, @"bravo-only\r\n");
  BOOL bothShown = WaitFor(^BOOL {
    return [FirstLine(a) hasPrefix:@"alpha-only"] && [FirstLine(b) hasPrefix:@"bravo-only"];
  }, 3.0);
  Check(bothShown, "G1 each screen shows its own text",
        [NSString stringWithFormat:@"a='%@' b='%@'", FirstLine(a), FirstLine(b)]);
  Check(!ScreenContains(a, @"bravo") && !ScreenContains(b, @"alpha"), "G1 and not the other's", nil);

  // G2: scrollback fills in the session that scrolled only.
  for (int i = 0; i < 20; i++) {
    Feed(a, [NSString stringWithFormat:@"a-line-%d\r\n", i]);
  }
  BOOL scrolled = WaitFor(^BOOL {
    return [a scrollbackLineCount] > 0 && ScreenContains(a, @"a-line-19");
  }, 3.0);
  Drain();
  Check(scrolled && [b scrollbackLineCount] == 0 && [FirstLine(b) hasPrefix:@"bravo-only"],
        "G2 scrollback in one session only",
        [NSString stringWithFormat:@"a=%lu b=%lu", (unsigned long)[a scrollbackLineCount],
                                   (unsigned long)[b scrollbackLineCount]]);

  // G3: a scrollback limit set on one session doesn't reach the other's configuration.
  [a setScrollbackLineLimit:5];
  Check([[a configuration] scrollbackLineLimit] == 5 && [[b configuration] scrollbackLineLimit] == 50,
        "G3 one session's scrollback limit only", nil);

  // T1: a title (OSC 2) is the session's own, and its notification is posted for that session only: the app's window
  // controller observes its own session, so the other window's title stays as it was.
  Feed(a, @"\033]2;title-for-a\007");
  BOOL titled = WaitFor(^BOOL {
    return [[a title] isEqualToString:@"title-for-a"] && watchA->titles == 1;
  }, 3.0);
  Drain();
  Check(titled && [[b title] length] == 0 && watchB->titles == 0, "T1 a title belongs to one session",
        [NSString stringWithFormat:@"a='%@' (%lu) b='%@' (%lu)", [a title], (unsigned long)watchA->titles, [b title],
                                   (unsigned long)watchB->titles]);
  Feed(b, @"\033]2;title-for-b\007");
  titled = WaitFor(^BOOL {
    return [[b title] isEqualToString:@"title-for-b"] && watchB->titles == 1;
  }, 3.0);
  Drain();
  Check(titled && [[a title] isEqualToString:@"title-for-a"] && watchA->titles == 1,
        "T1 and the other's title leaves it alone", nil);

  // W1: a working directory (OSC 7) likewise.
  Control([a workingDirectory] == nil && [b workingDirectory] == nil, "no working directory before one is reported");
  Feed(b, @"\033]7;file://host/home/me/project-b\007");
  BOOL moved = WaitFor(^BOOL {
    return [[[b workingDirectory] path] isEqualToString:@"/home/me/project-b"] && watchB->directories == 1;
  }, 3.0);
  Drain();
  Check(moved && [a workingDirectory] == nil && watchA->directories == 0, "W1 a working directory belongs to one session",
        [NSString stringWithFormat:@"a=%@ b=%@", [a workingDirectory], [b workingDirectory]]);

  // M1: the alternate screen and terminal modes switched on in one session stay off in the other.
  Feed(a, @"\033[?1049h\033[?2004h\033[?1000h\033[?1006h");
  Feed(b, @"\033[?1004h");
  BOOL modes = WaitFor(^BOOL {
    return [a isUsingAlternateScreen] && [a isBracketedPasteEnabled] && [a isMouseReportingEnabled] &&
           [a isSGRMouseModeEnabled] && [b isFocusReportingEnabled];
  }, 3.0);
  Drain();
  Check(modes, "M1 the modes are on where they were asked for", nil);
  Check(![b isUsingAlternateScreen] && ![b hasUsedAlternateScreen] && ![b isBracketedPasteEnabled] &&
          ![b isMouseReportingEnabled] && ![b isSGRMouseModeEnabled] && ![a isFocusReportingEnabled],
        "M1 and off in the other session", nil);
  Check([FirstLine(b) hasPrefix:@"bravo-only"], "M1 the other's screen is unchanged", FirstLine(b));

  // E1: ending one session (the app closing its window) leaves the other taking output.
  [[NSNotificationCenter defaultCenter] removeObserver:watchA];
  if ([a isRunning]) [a terminate];  // as the window controller does
  Drain();
  [a release];
  a = nil;
  Drain();
  Feed(b, @"\033[2J\033[Hstill-working\r\n");
  BOOL alive = WaitFor(^BOOL {
    return [FirstLine(b) hasPrefix:@"still-working"];
  }, 3.0);
  Check(alive && [[b title] isEqualToString:@"title-for-b"] && [b isFocusReportingEnabled],
        "E1 the other session keeps working after one ends", FirstLine(b));
  Check([b isCleanupComplete], "E1 a session never started has nothing to clean up", nil);

  [[NSNotificationCenter defaultCenter] removeObserver:watchB];
  [b release];
  printf("COTSessionIsolationTests: %d failed, %d controls failed\n", failures, controlFailures);
  [pool drain];
  if (controlFailures > 0) return 2;
  return failures > 0 ? 1 : 0;
}
