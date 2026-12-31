// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// Focus reports (mode 1004) leave a scrolled-up view where it is. Losing and gaining the focus sends CSI O and CSI I to
// the program; they are not typing, so they must not scroll the view to the bottom, which also dropped the selection
// (Copy from a menu then copied nothing: opening the menu takes the focus first). The program still receives both
// reports (not checked on Windows, where ConPTY consumes them). Needs a display; skips without.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>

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

static void Spin(NSTimeInterval seconds) {
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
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
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  [configuration setScrollbackLineLimit:1000];
  // 120 numbered lines (line 10 marked), focus reports on, then the next 6 bytes of input (CSI O and CSI I, unbuffered
  // and unechoed), shown as "REPORTS" and their characters only after a Return: output while scrolled up would drop
  // the selection by itself.
  NSString *script =
      @"i=1; while [ $i -le 120 ]; do if [ $i = 10 ]; then echo \"line $i marker\"; else echo \"line $i\"; fi; "
       "i=$((i+1)); done; "
       "printf '\\033[?1004hDONE'; stty raw -echo; r=$(head -c 6 | od -An -c | tr -d ' \\n'); "
       "stty sane; read x; printf 'REPORTS %s\\n' \"$r\"; exec sleep 30";
#if defined(_WIN32)
  NSString *shell = @"C:\\msys64\\usr\\bin\\sh.exe";
#else
  NSString *shell = @"/bin/sh";
#endif
  if (getenv("COT_FOCUS_TEST_SHELL")) shell = [NSString stringWithUTF8String:getenv("COT_FOCUS_TEST_SHELL")];
  [configuration setShellCommand:[NSArray arrayWithObjects:shell, @"-c", script, nil]];
  NSRect frame = NSMakeRect(0, 0, 640, 240);
  NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                                   backing:NSBackingStoreBuffered defer:NO];
  COTTerminalView *view = [[COTTerminalView alloc] initWithFrame:frame configuration:configuration];
  [window setContentView:view];
  [window orderFrontRegardless];
  NSError *error = nil;
  expect([view startTerminalWithError:&error], "terminal should start");
  COTTerminalSession *session = [view session];
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:20];
  while ([deadline timeIntervalSinceNow] > 0 && !AnyLineHasPrefix(session, @"DONE")) Spin(0.05);
  expect(AnyLineHasPrefix(session, @"DONE"), "the output arrives");
  Spin(0.5);  // stty raw has run
  // On Windows ConPTY takes the program's mode 1004 for itself and turns the reports it gets into console focus
  // events, which the program doesn't read as bytes: there the scroll checks run if the mode reached the view, and
  // delivery isn't checked.
  BOOL reporting = [session isFocusReportingEnabled];
  std::cout << "focus reporting " << (reporting ? "on" : "off") << " in the view\n";
#if !defined(_WIN32)
  expect(reporting, "the program turned focus reporting on");
#endif

  // Up into the scrollback, with a selection there.
  expect([view findPrevious:@"marker"], "finds line 10's marker in the scrollback");
  Spin(0.2);
  NSUInteger offset = [session viewportOffset];
  NSString *selected = [[[view selectedText] copy] autorelease];
  expect(offset > 0, "scrolled up into the scrollback");
  expect([selected isEqualToString:@"marker"], "the marker is selected");

  [view resignFirstResponder];
  Spin(0.2);
  expect([session viewportOffset] == offset, "losing the focus leaves the view scrolled up");
  expect([[view selectedText] isEqualToString:selected], "losing the focus keeps the selection");

  [view becomeFirstResponder];
  Spin(0.2);
  expect([session viewportOffset] == offset, "gaining the focus leaves the view scrolled up");
  expect([[view selectedText] isEqualToString:selected], "gaining the focus keeps the selection");

#if !defined(_WIN32)
  // The program got both reports, in order.
  [session scrollToBottom];
  [session sendInput:[@"\r" dataUsingEncoding:NSUTF8StringEncoding]];
  deadline = [NSDate dateWithTimeIntervalSinceNow:10];
  while ([deadline timeIntervalSinceNow] > 0 && !AnyLineHasPrefix(session, @"REPORTS")) Spin(0.05);
  BOOL both = AnyLineHasPrefix(session, @"REPORTS 033[O033[I");
  if (!both) {
    for (NSString *line in [session visibleLines]) {
      if ([line hasPrefix:@"REPORTS"]) std::cerr << "got: " << [line UTF8String] << "\n";
    }
  }
  expect(both, "the program receives CSI O, then CSI I");
#endif

  [session terminate];
  std::cout << "focus reports: view stays scrolled up, selection kept, both reports delivered\n";
  [pool drain];
  return 0;
}
