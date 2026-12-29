// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// Keys carry the platform's keyCode. GNUstep's is the X11 keycode, which collided with the macOS key codes CocoaTerminal
// matched: "|" and "\" (X 51) sent Backspace, and Ctrl+Q / Ctrl+R / Ctrl+Y (X 24, 27, 29) zoomed instead of reaching the
// shell. Each key goes to a terminal running `dd` in raw mode, with its X11 keycode on a US layout, and the bytes the
// pty got are compared. Needs a display (run it under Xvfb); skips, passing, without one. Not on macOS, whose keyCodes
// are its own. On Windows the same keys go through ConPTY to MSYS2's sh (COT_SHELL_TEST_SHELL picks another; skipped
// without it).
//
// Also F1-F12 and Shift+Tab, which sent GNUstep's private-use function-key characters and a plain Tab.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>
#if !defined(_WIN32)
#include <unistd.h>
#endif

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    std::exit(1);
  }
}

static NSEvent *Key(NSString *characters, NSString *base, unsigned short keyCode, NSUInteger flags) {
  return [NSEvent keyEventWithType:NSKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                        characters:characters charactersIgnoringModifiers:base isARepeat:NO keyCode:keyCode];
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if defined(__APPLE__)
  std::cout << "skipped: macOS keyCodes are its own\n";
  return 0;
#endif
#if defined(_WIN32)
  NSString *shell = @"C:\\msys64\\usr\\bin\\sh.exe";
  if (getenv("COT_SHELL_TEST_SHELL")) shell = [NSString stringWithUTF8String:getenv("COT_SHELL_TEST_SHELL")];
  if (![[NSFileManager defaultManager] fileExistsAtPath:shell]) {
    std::cout << "skipped: no MSYS2 sh\n";
    return 0;
  }
  NSString *out = [[NSTemporaryDirectory() stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"cot-key-test-%d.bin", (int)[[NSProcessInfo processInfo] processIdentifier]]]
                    stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
  [[NSFileManager defaultManager] removeItemAtPath:out error:NULL];
#else
  if (getenv("DISPLAY") == NULL) {
    std::cout << "skipped: no DISPLAY\n";
    return 0;
  }
  NSString *shell = @"/bin/sh";
  char path[] = "/tmp/cot-key-test-XXXXXX";
  int fd = mkstemp(path);
  close(fd);
  unlink(path);  // dd creates it: that's how the test knows dd is ready (below)
  NSString *out = [NSString stringWithUTF8String:path];
#endif
  [NSApplication sharedApplication];
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  // stty and dd from the shell's own /usr/bin, not whichever comes first on PATH: on Windows, an MSYS2 sh running
  // another MSYS2 install's dd (a different msys-2.0.dll) gets no input through the pty.
  [configuration setShellCommand:[NSArray arrayWithObjects:shell, @"-c",
                                  [NSString stringWithFormat:@"/usr/bin/stty raw -echo; exec /usr/bin/dd bs=1 of='%@' 2>/dev/null", out], nil]];
  NSRect frame = NSMakeRect(0, 0, 400, 200);
  NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
  COTTerminalView *view = [[COTTerminalView alloc] initWithFrame:frame configuration:configuration];
  [window setContentView:view];
  NSError *error = nil;
  expect([view startTerminalWithError:&error], "terminal should start");
  // Type only once dd is reading: it creates its output file when it opens it, after stty has made the pty raw. Keys
  // typed before that can be lost (or echoed) while stty changes the pty; GitHub's Windows machine, slow to start MSYS2's sh, once
  // had nothing at all in the file after the fixed 0.8 s this used to wait (run 52406547750: "pty got 0 bytes").
  NSDate *started = [NSDate date];
  BOOL ready = NO;
  for (NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:15.0]; !ready && [limit timeIntervalSinceNow] > 0;) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    ready = [[NSFileManager defaultManager] fileExistsAtPath:out];
  }
  std::cout << "dd ready after " << -[started timeIntervalSinceNow] << " s\n";
  expect(ready, "dd should start (and create its output file) within 15 s");
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];  // from open() to its first read()
  CGFloat fontSize = [[[[view session] configuration] theme] fontSize];

  const NSUInteger shift = NSShiftKeyMask, ctrl = NSCommandKeyMask;  // GNUstep reports the physical Ctrl key as Command
  // X11 keycodes on a US layout: 38 a, 51 backslash/bar, 56 b, 54 c, 49 grave/asciitilde, 40 d, 26 e, 24 q, 27 r, 29 y.
  NSArray *keys = [NSArray arrayWithObjects:
    Key(@"a", @"a", 38, 0), Key(@"|", @"|", 51, shift), Key(@"b", @"b", 56, 0), Key(@"\\", @"\\", 51, 0),
    Key(@"c", @"c", 54, 0), Key(@"~", @"~", 49, shift), Key(@"d", @"d", 40, 0), Key(@"`", @"`", 49, 0), Key(@"e", @"e", 26, 0),
    Key(@"!", @"!", 10, shift), Key(@"@", @"@", 11, shift), Key(@"{", @"{", 34, shift), Key(@"}", @"}", 35, shift),
    Key(@"\x12", @"r", 27, ctrl), Key(@"\x11", @"q", 24, ctrl), Key(@"\x19", @"y", 29, ctrl),
    // X11 keycodes 67, 71, 96: F1, F5, F12; 23: Tab.
    Key([NSString stringWithFormat:@"%C", (unichar)NSF1FunctionKey], [NSString stringWithFormat:@"%C", (unichar)NSF1FunctionKey], 67, NSFunctionKeyMask),
    Key([NSString stringWithFormat:@"%C", (unichar)NSF5FunctionKey], [NSString stringWithFormat:@"%C", (unichar)NSF5FunctionKey], 71, NSFunctionKeyMask),
    Key([NSString stringWithFormat:@"%C", (unichar)NSF12FunctionKey], [NSString stringWithFormat:@"%C", (unichar)NSF12FunctionKey], 96, NSFunctionKeyMask),
    Key(@"\t", @"\t", 23, shift), Key(@"\t", @"\t", 23, 0), nil];
  for (NSEvent *event in keys) [view keyDown:event];
  NSData *want = [@"a|b\\c~d`e!@{}\x12\x11\x19\033OP\033[15~\033[24~\033[Z\t" dataUsingEncoding:NSUTF8StringEncoding];
  // Until every byte is there (a slow machine took more than a second), up to 10 s; then a little longer, so bytes
  // that shouldn't be there have time to show up too.
  NSData *got = nil;
  for (NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:10.0]; [limit timeIntervalSinceNow] > 0;) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    got = [NSData dataWithContentsOfFile:out];
    if ([got length] >= [want length]) break;
  }
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
  got = [NSData dataWithContentsOfFile:out];
  std::cout << "output file " << ([[NSFileManager defaultManager] fileExistsAtPath:out] ? "exists" : "missing") << "\n";
  std::cout << "pty got " << [got length] << " bytes: " << [[[[NSString alloc] initWithData:got encoding:NSUTF8StringEncoding] autorelease] UTF8String] << "\n";
  expect([got isEqualToData:want], "each key's own bytes reach the pty: | and \\ aren't Backspace, Ctrl+R/Q/Y are control bytes");
  expect([[[[view session] configuration] theme] fontSize] == fontSize, "Ctrl+Q / Ctrl+R / Ctrl+Y don't zoom");

  [[view session] terminate];
  [[NSFileManager defaultManager] removeItemAtPath:out error:NULL];
  [pool release];
  std::cout << "COTTerminalKeyTests passed\n";
  return 0;
}
