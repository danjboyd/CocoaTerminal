// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// CocoaTerminal.app's config file (COTAppConfigStore): a missing file gives the defaults; a broken one is refused as a
// whole, keeping the last good configuration; a save caught halfway isn't read until it has settled; an editor's
// write-to-temporary-then-rename is picked up. Files in a fresh temporary folder only; no window, no shell.
//
// Exit 0: every case right. 1: a case failed. 2: a control failed (the test itself is wrong).

#import <CocoaTerminal/CocoaTerminal.h>

#import "COTAppConfigStore.h"
#import "COTConfigLoader.h"

#include <cstdio>
#include <cstdlib>

static int failures;
static int controlFailures;

static void Check(BOOL ok, const char *name, NSString *detail) {
  fprintf(stderr, "%s %s%s%s\n", ok ? "ok  " : "FAIL", name, detail ? ": " : "", detail ? [detail UTF8String] : "");
  if (!ok) ++failures;
}

static void Control(BOOL ok, const char *name) {
  fprintf(stderr, "%s control %s\n", ok ? "ok  " : "FAIL", name);
  if (!ok) ++controlFailures;
}

static void Write(NSString *path, NSString *text) {
  [[text dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:NO];
}

// A file's modification time can be as coarse as the file system's; make each write look different by size as well
// as by time, and move the time on explicitly.
static void Touch(NSString *path, NSTimeInterval secondsAhead) {
  NSDate *when = [NSDate dateWithTimeIntervalSinceNow:secondsAhead];
  [[NSFileManager defaultManager] setAttributes:[NSDictionary dictionaryWithObject:when forKey:NSFileModificationDate]
                                   ofItemAtPath:path
                                          error:NULL];
}

static double FontSize(COTAppConfigStore *store) {
  return [[[store configuration] theme] fontSize];
}

int main(void) {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [@"cot-app-config-" stringByAppendingString:[[NSProcessInfo processInfo] globallyUniqueString]]];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
  NSString *path = [dir stringByAppendingPathComponent:@"config.toml"];
  double defaultSize = [[[COTTerminalConfiguration defaultConfiguration] theme] fontSize];
  Control(defaultSize != 21.0 && defaultSize != 22.0 && defaultSize != 23.0, "the default font size isn't a test value");

  // The parser itself: a clean file has no problems, a broken line is named.
  {
    NSArray *problems = nil;
    NSDictionary *parsed = [COTConfigLoader parseString:@"# comment\r\n[font]\r\nsize = 21\r\n" problems:&problems];
    Control([problems count] == 0 && [[parsed objectForKey:@"font.size"] doubleValue] == 21.0, "CRLF file parses");
    parsed = [COTConfigLoader parseString:@"[font]\nsize = 21\nsize 22\n[colors\n" problems:&problems];
    Check([problems count] == 2, "P0 broken lines are reported", [problems componentsJoinedByString:@"; "]);
    Check([[problems objectAtIndex:0] hasPrefix:@"line 3:"], "P0 by line number (CRLF counts once)",
          [problems count] ? [problems objectAtIndex:0] : nil);
  }

  // M1: no file: the defaults, no error.
  COTAppConfigStore *store = [[[COTAppConfigStore alloc] initWithPath:path] autorelease];
  Check(FontSize(store) == defaultSize && [store lastError] == nil, "M1 missing file gives the defaults", nil);
  Check(![store checkForChange], "M1 nothing changed", nil);

  // L1: a good file appears: applied once it has looked the same twice.
  Write(path, @"[font]\nsize = 21\n");
  BOOL first = [store checkForChange];
  BOOL second = [store checkForChange];
  Check(!first && second && FontSize(store) == 21.0, "L1 new file applied after it settles",
        [NSString stringWithFormat:@"first=%d second=%d size=%.1f", first, second, FontSize(store)]);

  // B1: a broken save is refused; the last good stays, with the reason.
  Write(path, @"[font]\nsize = 22\nthis line is wrong\n");
  Touch(path, 5);
  [store checkForChange];
  BOOL applied = [store checkForChange];
  Check(!applied && FontSize(store) == 21.0, "B1 broken file keeps the last good config",
        [NSString stringWithFormat:@"size=%.1f", FontSize(store)]);
  Check([[store lastError] rangeOfString:@"line 3"].location != NSNotFound, "B1 says which line", [store lastError]);
  Check(![store checkForChange] && FontSize(store) == 21.0, "B1 not retried until the file changes again", nil);

  // B2: a file that isn't UTF-8 (caught mid-write of a multi-byte character) is refused too.
  {
    const unsigned char bad[] = {'[', 'f', 'o', 'n', 't', ']', '\n', 's', 'i', 'z', 'e', '=', '2', '2', 0xE2, 0x82};
    [[NSData dataWithBytes:bad length:sizeof bad] writeToFile:path atomically:NO];
    Touch(path, 10);
    [store checkForChange];
    applied = [store checkForChange];
    Check(!applied && FontSize(store) == 21.0 && [store lastError] != nil, "B2 non-UTF-8 file refused", [store lastError]);
  }

  // H1: a save seen halfway is never read: it changes again before the second look, so nothing is applied until the
  // finished file has been seen twice.
  Write(path, @"[font]\nsi");
  Touch(path, 15);
  BOOL half = [store checkForChange];  // first look at the half-written file
  Write(path, @"[font]\nsize = 22\n");
  Touch(path, 20);
  BOOL after = [store checkForChange];  // the file changed again: a first look at the finished one
  BOOL settled = [store checkForChange];
  Check(!half && !after && settled && FontSize(store) == 22.0 && [store lastError] == nil,
        "H1 half-written save skipped, finished one applied",
        [NSString stringWithFormat:@"half=%d after=%d settled=%d size=%.1f error=%@", half, after, settled,
                                   FontSize(store), [store lastError]]);

  // A1: an editor's atomic save: write a temporary file, then rename it over the config.
  {
    NSString *temporary = [dir stringByAppendingPathComponent:@"config.toml.tmp"];
    Write(temporary, @"[font]\nsize = 23  # bigger\n");
    Touch(temporary, 25);
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    BOOL moved = [[NSFileManager defaultManager] moveItemAtPath:temporary toPath:path error:NULL];
    Control(moved, "rename over the config");
    [store checkForChange];
    applied = [store checkForChange];
    Check(applied && FontSize(store) == 23.0, "A1 renamed-in file applied",
          [NSString stringWithFormat:@"size=%.1f", FontSize(store)]);
  }

  // D1: the config is deleted: back to the defaults (a missing file is the defaults, as at start).
  [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
  [store checkForChange];
  applied = [store checkForChange];
  Check(applied && FontSize(store) == defaultSize, "D1 deleted file gives the defaults", nil);

  // I1: each -configuration is a copy: changing one doesn't change the store or the next window's.
  {
    COTTerminalConfiguration *one = [store configuration];
    [[one theme] setFontSize:31.0];
    Check(FontSize(store) == defaultSize, "I1 a window's copy doesn't change the store", nil);
  }

  // S1: the shell section the app's launch test writes (a Windows path, an argument with quotes and a semicolon).
  {
    Write(path, @"[shell]\nprogram = \"C:\\\\msys64\\\\usr\\\\bin\\\\sh.exe\"\nargs = [\"-c\", \"export PS1='P> '; exec sh -i\"]\n"
                @"[font]\nsize = 21\n");
    Touch(path, 5);
    [store checkForChange];
    BOOL applied = [store checkForChange];
    NSArray *command = [[store configuration] shellCommand];
    NSArray *expected = @[ @"C:\\msys64\\usr\\bin\\sh.exe", @"-c", @"export PS1='P> '; exec sh -i" ];
    Check(applied && [command isEqualToArray:expected] && [store lastError] == nil, "S1 launch-test shell section parses",
          [NSString stringWithFormat:@"%@ error=%@", command, [store lastError]]);
  }

  // A store with no file at all.
  COTAppConfigStore *none = [[[COTAppConfigStore alloc] initWithPath:nil] autorelease];
  Check(FontSize(none) == defaultSize && ![none checkForChange], "N1 no path: the defaults, never a change", nil);

  [[NSFileManager defaultManager] removeItemAtPath:dir error:NULL];
  [pool drain];
  if (controlFailures > 0) return 2;
  return failures > 0 ? 1 : 0;
}
