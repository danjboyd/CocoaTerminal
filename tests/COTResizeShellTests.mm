// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// A real bash, and vim in it, in a window that's made narrower and wider again:
// 1. A long line wraps at the new width and is one line again when there's room, and bash sees each size.
// 2. The same with vim open meanwhile: vim sees the new sizes, and bash's text is whole when vim quits.
// 3. The prompt works afterwards, with one prompt on the cursor's line.
//
// It reads the text the terminal holds, not the pixels it draws. Where bash or vim is missing it's skipped (exit 77),
// or fails if COT_REQUIRE_RESIZE_TOOLS is set. COT_TEST_BASH and COT_TEST_VIM give their paths.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>
#include <string>

static COTTerminalView *view;

static NSArray *lines() {
  NSMutableArray *trimmed = [NSMutableArray array];
  for (NSString *line in [[view session] visibleLines]) {
    NSUInteger end = [line length];
    while (end > 0 && [line characterAtIndex:end - 1] == ' ') end--;
    [trimmed addObject:[line substringToIndex:end]];
  }
  return trimmed;
}

static void expect(BOOL condition, const std::string &message) {
  if (condition) return;
  std::cerr << message << "\n";
  if (view != nil) {
    std::cerr << [[view session] columns] << "x" << [[view session] rows] << "\n";
    for (NSString *line in lines()) std::cerr << "| " << [line UTF8String] << "\n";
  }
  std::exit(1);
}

static BOOL spinUntil(NSTimeInterval seconds, BOOL (^done)(void)) {
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  do {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSEvent *event = [NSApp nextEventMatchingMask:NSAnyEventMask untilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]
                                           inMode:NSDefaultRunLoopMode dequeue:YES];
    if (event != nil) [NSApp sendEvent:event];
    BOOL finished = done();
    [pool drain];
    if (finished) return YES;
  } while ([until timeIntervalSinceNow] > 0);
  return NO;
}

// For what should be on the screen soon: ConPTY sends it again a moment after a resize. Text that's lost never comes.
static void expectSoon(BOOL (^done)(void), const std::string &message) { expect(spinUntil(5, done), message); }

static void type(NSString *text) {
  [[view session] sendInput:[text dataUsingEncoding:NSUTF8StringEncoding]];
}

static BOOL hasLine(NSString *wanted) { return [lines() containsObject:wanted]; }

// Whether the text is on the screen in rows as wide as the screen, the last one ending it.
static BOOL hasWrapped(NSString *text) {
  NSUInteger columns = [[view session] columns];
  NSMutableArray *rows = [NSMutableArray array];
  for (NSUInteger at = 0; at < [text length]; at += columns) {
    [rows addObject:[text substringWithRange:NSMakeRange(at, MIN(columns, [text length] - at))]];
  }
  NSArray *held = lines();
  for (NSUInteger i = 0; i + [rows count] <= [held count]; i++) {
    if ([[held subarrayWithRange:NSMakeRange(i, [rows count])] isEqualToArray:rows]) return YES;
  }
  return NO;
}

// Runs a command at the prompt and waits for a line it prints. What's typed must not hold that line itself.
static void run(NSString *command, NSString *shown) {
#if defined(_WIN32)
  type(@" ");  // Git for Windows' bash 5.3 drops the first key after its first resize (cmd.exe doesn't): let it be this
#endif
  type([command stringByAppendingString:@"\r"]);
  expect(spinUntil(15, ^BOOL { return hasLine(shown); }), std::string("no \"") + [shown UTF8String] + "\" on the screen");
}

static void resizeWindow(NSWindow *window, CGFloat width, CGFloat height) {
  NSUInteger columns = [[view session] columns], rows = [[view session] rows];
  [window setContentSize:NSMakeSize(width, height)];
  expect(spinUntil(10, ^BOOL { return [[view session] columns] != columns || [[view session] rows] != rows; }),
         "the terminal should follow its window's size");
  spinUntil(0.7, ^BOOL { return NO; });  // the program's own redraw
}

static void expectShellSize(int number) {
  // "size-N" comes from the shell, not from the typed text.
  run([NSString stringWithFormat:@"echo size-$((%d-1)) $(stty size)", number + 1],
      [NSString stringWithFormat:@"size-%d %lu %lu", number, (unsigned long)[[view session] rows], (unsigned long)[[view session] columns]]);
}

static void expectVimOption(NSString *option, NSUInteger value) {
  // Its answer may share the row with vim's ruler. (Not :echo, which a small vim doesn't have.)
  NSString *shown = [NSString stringWithFormat:@" %@=%lu ", option, (unsigned long)value];
  type([NSString stringWithFormat:@":set %@?\r", option]);
  BOOL seen = spinUntil(10, ^BOOL {
    for (NSString *line in lines()) {
      if ([[NSString stringWithFormat:@" %@ ", line] rangeOfString:shown].location != NSNotFound) return YES;
    }
    return NO;
  });
  expect(seen, std::string("vim should have") + [shown UTF8String]);
}

static void expectVimSize() {
  expectVimOption(@"columns", [[view session] columns]);
  expectVimOption(@"lines", [[view session] rows]);
}

static NSString *tool(const char *variable, NSArray *paths) {
  if (getenv(variable) != NULL) return [NSString stringWithUTF8String:getenv(variable)];
  for (NSString *path in paths) {
    if ([[NSFileManager defaultManager] isExecutableFileAtPath:path]) return path;
  }
  std::cerr << "skipped: none of " << [[paths componentsJoinedByString:@", "] UTF8String] << " is here\n";
  std::exit(getenv("COT_REQUIRE_RESIZE_TOOLS") != NULL ? 1 : 77);
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(_WIN32) && !defined(__APPLE__)
  if (getenv("DISPLAY") == NULL) {
    std::cerr << "skipped: no display\n";
    return getenv("COT_REQUIRE_RESIZE_TOOLS") != NULL ? 1 : 77;
  }
#endif
  NSString *bash = tool("COT_TEST_BASH", [NSArray arrayWithObjects:@"/bin/bash", @"/usr/bin/bash", nil]);
  NSString *vim = tool("COT_TEST_VIM", [NSArray arrayWithObjects:@"/usr/bin/vim", @"/usr/bin/vim.tiny", nil]);
  [NSApplication sharedApplication];

  COTTerminalConfiguration *configuration = [[COTTerminalConfiguration defaultConfiguration] copy];
  [configuration setShellCommand:[NSArray arrayWithObjects:bash, @"--noprofile", @"--norc", @"-i", nil]];
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(50, 50, 1000, 500)
                                                 styleMask:NSTitledWindowMask | NSResizableWindowMask
                                                   backing:NSBackingStoreBuffered defer:NO];
  view = [[COTTerminalView alloc] initWithFrame:[[window contentView] bounds] configuration:configuration];
  [view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [[window contentView] addSubview:view];
  [window orderFront:nil];
  NSError *error = nil;
  expect([view startTerminalWithError:&error], "bash should start");
  spinUntil(1.5, ^BOOL { return NO; });
  // "v" opens vim: a command short enough for one row at any width here.
  type([NSString stringWithFormat:@"PS1='ready> '; v() { '%@' -u NONE -i NONE -N -n; }\r", vim]);
  expect(spinUntil(15, ^BOOL { return [[lines() componentsJoinedByString:@"\n"] rangeOfString:@"\nready>"].location != NSNotFound; }),
         "bash should show its prompt");

  // A line that fits the window, but not a narrower one: "n01.n02.", and so on.
  const NSUInteger wide = [[view session] columns];
  expect(wide >= 60, "the window should start wide");
  const int words = (int)(wide - 4) / 4;
  NSMutableString *text = [NSMutableString string];
  for (int i = 1; i <= words; i++) [text appendFormat:@"n%02d.", i];
  NSString *print = [NSString stringWithFormat:@"clear; printf 'n%%02d.' $(seq 1 %d); echo; echo after-$((1+1))", words];
  run(print, @"after-2");
  expect(hasLine(text), "the long line should be on one row");

  // 1. The shell alone.
  resizeWindow(window, 450, 500);
  expect([[view session] columns] < wide * 0.6, "half the window should have about half the columns");
  expectSoon(^BOOL { return hasWrapped(text) && hasLine(@"after-2"); }, "a narrower window should wrap the long line");
  expectShellSize(1);
  resizeWindow(window, 1000, 500);
  expect([[view session] columns] == wide, "the window should be as wide as before");
  expectSoon(^BOOL { return hasLine(text) && hasLine(@"after-2"); }, "a wider window should join the long line again");
  expectShellSize(2);

  // 2. vim, opened and left at different sizes. Not on Windows, where the console does this itself, and can leave the
  // cursor on the row it had before the text wrapped.
#if !defined(_WIN32)
  run(print, @"after-2");
  type(@"v\r");
  expect(spinUntil(15, ^BOOL { return hasLine(@"~") && !hasLine(@"after-2"); }), "vim should cover the shell");
  type(@"iin vim\033");
  expect(spinUntil(10, ^BOOL { return hasLine(@"in vim"); }), "vim should take typing");
  resizeWindow(window, 450, 400);
  expectSoon(^BOOL { return hasLine(@"in vim") && !hasLine(@"after-2"); }, "vim should draw itself again in a narrower window");
  expectVimSize();
  type(@":q!\r");
  expect(spinUntil(10, ^BOOL { return hasLine(@"after-2"); }), "the shell should be back after vim");
  expectSoon(^BOOL { return hasWrapped(text); }, "the shell's long line should be whole, at the new width");
  expectSoon(^BOOL { return !hasLine(@"~"); }, "nothing of vim should be left");
  expectShellSize(3);
  resizeWindow(window, 1000, 500);
  expectSoon(^BOOL { return hasLine(text); }, "and on one row again in a wider window");
#endif

  // Narrow and wide again while vim is open: nothing to see when it's left.
  run(print, @"after-2");
  type(@"v\r");
  expect(spinUntil(15, ^BOOL { return hasLine(@"~") && !hasLine(@"after-2"); }), "vim should open again");
  resizeWindow(window, 450, 500);
  resizeWindow(window, 1000, 500);
  expectVimSize();
  type(@":q!\r");
  expect(spinUntil(10, ^BOOL { return hasLine(@"after-2"); }), "the shell should be back after vim again");
  expectSoon(^BOOL { return hasLine(text); }, "the long line should be as it was before vim");

  // 3. The prompt.
  spinUntil(0.5, ^BOOL { return NO; });
  NSString *last = nil;
  for (NSString *line in lines()) {
    if ([line length] > 0) last = line;
  }
  expect([last isEqualToString:@"ready>"], "the last line should be an empty prompt");
  expectShellSize(4);

  [[view session] terminate];
  [view removeFromSuperview];
  [view release];
  [window close];
  [configuration release];
  [pool drain];
  return 0;
}
