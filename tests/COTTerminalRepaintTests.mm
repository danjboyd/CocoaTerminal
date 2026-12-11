// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// New output is drawn without waiting for an event. Two ways it waited, with the text on screen only after a click:
// - output that came while the app ran its loop in the event-tracking mode (a menu or a drag), when the update was
//   scheduled (and, on Linux, delivered to the main thread) in the default mode only;
// - output that came while the view was hidden (a tab or panel not shown), when nothing drew it once the view was
//   shown again.
// Also that output in a modal panel's mode is drawn, and that streaming output leaves no fired timers behind: with
// each update's timer in every mode at once, GNUstep base kept one per update in a mode that never ran (about 30 a
// second while output streamed).
// Needs a display; skips without.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>

#if defined(GNUSTEP)
#import <Foundation/NSDebug.h>
#endif

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    std::exit(1);
  }
}

static BOOL AnyLineHasPrefix(COTTerminalSession *session, NSString *prefix) {
  for (NSString *line in [session visibleLines]) {
    if ([line hasPrefix:prefix]) return YES;
  }
  return NO;
}

static void SpinInMode(NSString *mode, NSTimeInterval seconds) {
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while ([until timeIntervalSinceNow] > 0) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    [[NSRunLoop currentRunLoop] runMode:mode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    [pool release];
  }
}

static NSUInteger Counter(COTTerminalView *view, NSString *key) {
  return [[[view performanceSnapshot] objectForKey:key] unsignedIntegerValue];
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(__APPLE__) && !defined(_WIN32)
  if (getenv("DISPLAY") == NULL) {
    std::cout << "skipped: no DISPLAY\n";
    return 0;
  }
#endif
#if defined(GNUSTEP)
  GSDebugAllocationActive(YES);  // to count live timers
#endif
  [NSApplication sharedApplication];
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  // Each line waits for a file the test creates, so it comes exactly when the test wants it.
  NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                                              [NSString stringWithFormat:@"cot-repaint-%d", [[NSProcessInfo processInfo] processIdentifier]]];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
  NSString *portableDir = [dir stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
  NSString *script = [NSString stringWithFormat:
      @"cd '%@' || exit 1; printf 'START\\r\\n'; "
       "while [ ! -e go1 ]; do sleep 0.1; done; printf 'TRACKED\\r\\n'; "
       "while [ ! -e go2 ]; do sleep 0.1; done; printf 'HIDDEN\\r\\n'; "
       "while [ ! -e go3 ]; do sleep 0.1; done; printf 'MODAL\\r\\n'; "
       "while [ ! -e go4 ]; do sleep 0.1; done; i=0; while [ $i -lt 100 ]; do printf 'line %%d\\r\\n' $i; "
       "i=$((i+1)); sleep 0.02; done; printf 'STREAMED\\r\\n'; exec sleep 60",
      portableDir];
#if defined(_WIN32)
  NSString *shell = @"C:\\msys64\\usr\\bin\\sh.exe";  // MSYS2's, as the bench uses
#else
  NSString *shell = @"/bin/sh";
#endif
  if (getenv("COT_SHELL_TEST_SHELL")) shell = [NSString stringWithUTF8String:getenv("COT_SHELL_TEST_SHELL")];
  [configuration setShellCommand:[NSArray arrayWithObjects:shell, @"-c", script, nil]];
  NSRect frame = NSMakeRect(0, 0, 640, 240);
  NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                                   backing:NSBackingStoreBuffered defer:NO];
  NSView *container = [[NSView alloc] initWithFrame:frame];  // a tab or panel, hidden and shown
  COTTerminalView *view = [[COTTerminalView alloc] initWithFrame:frame configuration:configuration];
  [container addSubview:view];
  [window setContentView:container];
  [window orderFrontRegardless];
  COTTerminalSession *session = [view session];
  NSError *error = nil;
  expect([view startTerminalWithError:&error], "terminal should start");
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:20];
  while ([deadline timeIntervalSinceNow] > 0 && !AnyLineHasPrefix(session, @"START")) SpinInMode(NSDefaultRunLoopMode, 0.05);
  expect(AnyLineHasPrefix(session, @"START"), "the first output arrives");
  SpinInMode(NSDefaultRunLoopMode, 0.5);

  // 1. Output while the loop runs in the event-tracking mode only, as during a menu or a drag.
  NSUInteger updates = Counter(view, @"screenUpdates");
  [[NSFileManager defaultManager] createFileAtPath:[dir stringByAppendingPathComponent:@"go1"] contents:nil attributes:nil];
  deadline = [NSDate dateWithTimeIntervalSinceNow:10];
  while ([deadline timeIntervalSinceNow] > 0 && !AnyLineHasPrefix(session, @"TRACKED")) SpinInMode(NSEventTrackingRunLoopMode, 0.05);
  expect(AnyLineHasPrefix(session, @"TRACKED"), "the output arrives while tracking");
  SpinInMode(NSEventTrackingRunLoopMode, 0.5);
  std::cout << "screen updates while tracking: " << (Counter(view, @"screenUpdates") - updates) << "\n";
  expect(Counter(view, @"screenUpdates") > updates, "the view updates for output that came while tracking");

  // 2. Output while hidden; then shown again, with nothing else happening.
  [container setHidden:YES];
  SpinInMode(NSDefaultRunLoopMode, 0.3);
  [[NSFileManager defaultManager] createFileAtPath:[dir stringByAppendingPathComponent:@"go2"] contents:nil attributes:nil];
  deadline = [NSDate dateWithTimeIntervalSinceNow:10];
  while ([deadline timeIntervalSinceNow] > 0 && !AnyLineHasPrefix(session, @"HIDDEN")) SpinInMode(NSDefaultRunLoopMode, 0.05);
  expect(AnyLineHasPrefix(session, @"HIDDEN"), "the output arrives while hidden");
  SpinInMode(NSDefaultRunLoopMode, 0.5);
  NSUInteger fullRedraws = Counter(view, @"fullRedraws");
  [container setHidden:NO];
  SpinInMode(NSDefaultRunLoopMode, 1.0);
  std::cout << "full redraws once shown: " << (Counter(view, @"fullRedraws") - fullRedraws) << "\n";
  expect(Counter(view, @"fullRedraws") > fullRedraws, "the whole screen is drawn once the view is shown again");

  // 3. Output while the loop runs in a modal panel's mode only.
  updates = Counter(view, @"screenUpdates");
  [[NSFileManager defaultManager] createFileAtPath:[dir stringByAppendingPathComponent:@"go3"] contents:nil attributes:nil];
  deadline = [NSDate dateWithTimeIntervalSinceNow:10];
  while ([deadline timeIntervalSinceNow] > 0 && !AnyLineHasPrefix(session, @"MODAL")) SpinInMode(NSModalPanelRunLoopMode, 0.05);
  expect(AnyLineHasPrefix(session, @"MODAL"), "the output arrives in a modal panel's mode");
  SpinInMode(NSModalPanelRunLoopMode, 0.5);
  std::cout << "screen updates in a modal panel's mode: " << (Counter(view, @"screenUpdates") - updates) << "\n";
  expect(Counter(view, @"screenUpdates") > updates, "the view updates for output that came in a modal panel's mode");

  // 4. Streaming output, in the default mode only (as when nothing is tracked and no panel is up).
  SpinInMode(NSDefaultRunLoopMode, 0.5);
  updates = Counter(view, @"screenUpdates");
#if defined(GNUSTEP)
  int timersBefore = GSDebugAllocationCount([NSTimer class]);
#endif
  [[NSFileManager defaultManager] createFileAtPath:[dir stringByAppendingPathComponent:@"go4"] contents:nil attributes:nil];
  deadline = [NSDate dateWithTimeIntervalSinceNow:30];
  while ([deadline timeIntervalSinceNow] > 0 && !AnyLineHasPrefix(session, @"STREAMED")) SpinInMode(NSDefaultRunLoopMode, 0.05);
  expect(AnyLineHasPrefix(session, @"STREAMED"), "the streamed output arrives");
  SpinInMode(NSDefaultRunLoopMode, 0.5);
  NSUInteger streamedUpdates = Counter(view, @"screenUpdates") - updates;
  std::cout << "screen updates while streaming: " << streamedUpdates << "\n";
  expect(streamedUpdates >= 10, "streaming output updates the screen many times");
#if defined(GNUSTEP)
  int timersAfter = GSDebugAllocationCount([NSTimer class]);
  std::cout << "live timers: " << timersBefore << " before streaming, " << timersAfter << " after\n";
  expect(timersAfter - timersBefore < 5, "screen updates leave no timers behind");
#endif

  [session terminate];
  [[NSFileManager defaultManager] removeItemAtPath:dir error:NULL];
  std::cout << "COTTerminalRepaintTests passed\n";
  [pool release];
  return 0;
}
