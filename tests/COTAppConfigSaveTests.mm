// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// CocoaTerminal.app's config file (COTAppConfigStore), saves that go wrong, beyond what COTAppConfigTests covers:
// saves cut off part way (at nothing, mid-number, mid-string, mid-list, mid-header), and getting back from a refused
// file by deleting it or saving a good one. Files in a fresh temporary folder only; no window, no shell.
//
// Two cases pin what the store does today where that may not be what a user wants (Z1, T1): a save cut off so that
// what's left still parses is applied. A change to that behaviour should change those cases on purpose.
//
// Exit 0: every case right. 1: a case failed. 2: a control failed (the test itself is wrong).

#import "COTAppConfigStore.h"
#import "COTConfigLoader.h"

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

static void Write(NSString *path, NSString *text) {
  [[text dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:NO];
}

// Each save gets its own modification time, further ahead each time, so no two saves look alike to the store even
// where the file system's times are coarse or two saves have the same size.
static NSTimeInterval clock_ahead = 0;
static void Save(NSString *path, NSString *text) {
  Write(path, text);
  clock_ahead += 5;
  NSDate *when = [NSDate dateWithTimeIntervalSinceNow:clock_ahead];
  [[NSFileManager defaultManager] setAttributes:[NSDictionary dictionaryWithObject:when forKey:NSFileModificationDate]
                                   ofItemAtPath:path
                                          error:NULL];
}

// Two looks, as the app's timer would take: the first sees the change, the second applies it if it has settled.
static BOOL Settle(COTAppConfigStore *store) {
  BOOL first = [store checkForChange];
  BOOL second = [store checkForChange];
  return !first && second;
}

static double FontSize(COTAppConfigStore *store) {
  return [[[store configuration] theme] fontSize];
}

static BOOL ErrorMentions(COTAppConfigStore *store, NSString *text) {
  return [store lastError] != nil && [[store lastError] rangeOfString:text].location != NSNotFound;
}

static NSString *Describe(COTAppConfigStore *store) {
  return [NSString stringWithFormat:@"size=%.1f error=%@", FontSize(store), [store lastError]];
}

int main(void) {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [@"cot-app-config-save-" stringByAppendingString:[[NSProcessInfo processInfo] globallyUniqueString]]];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
  NSString *path = [dir stringByAppendingPathComponent:@"config.toml"];
  double defaultSize = [[[COTTerminalConfiguration defaultConfiguration] theme] fontSize];
  Control(defaultSize != 2.0 && defaultSize != 21.0 && defaultSize != 22.0 && defaultSize != 23.0,
          "the default font size isn't a test value");

  // The good file every case starts from.
  NSString *good = @"[font]\nsize = 21\n[shell]\nprogram = \"/bin/sh\"\nargs = [\"-l\"]\n";
  {
    NSArray *problems = nil;
    [COTConfigLoader parseString:good problems:&problems];
    Control([problems count] == 0, "the good file parses");
  }
  COTAppConfigStore *store = [[[COTAppConfigStore alloc] initWithPath:path] autorelease];
  Save(path, good);
  Control(Settle(store) && FontSize(store) == 21.0 && [store lastError] == nil, "the good file loads");

  // T2: cut off inside a quoted string: refused, the last good stays, and the reason names the line.
  Save(path, @"[font]\nsize = 22\n[shell]\nprogram = \"/bin/s");
  BOOL applied = Settle(store);
  Check(!applied && FontSize(store) == 21.0 && ErrorMentions(store, @"line 4"),
        "T2 save cut off mid-string is refused", Describe(store));

  // T3: cut off inside a list.
  Save(path, @"[font]\nsize = 22\n[shell]\nprogram = \"/bin/sh\"\nargs = [\"-l\", \"-");
  applied = Settle(store);
  Check(!applied && FontSize(store) == 21.0 && ErrorMentions(store, @"line 5"),
        "T3 save cut off mid-list is refused", Describe(store));

  // T4: cut off inside a section header.
  Save(path, @"[font]\nsize = 22\n[she");
  applied = Settle(store);
  Check(!applied && FontSize(store) == 21.0 && ErrorMentions(store, @"line 3") &&
          ErrorMentions(store, @"section header"),
        "T4 save cut off mid-header is refused", Describe(store));

  // T5: cut off after a key, before its value.
  Save(path, @"[font]\nsize =");
  applied = Settle(store);
  Check(!applied && FontSize(store) == 21.0 && ErrorMentions(store, @"line 2"),
        "T5 save cut off before a value is refused", Describe(store));

  // R1: from a refused file, a good save is applied and the reason goes away.
  Save(path, @"[font]\nsize = 22\n");
  applied = Settle(store);
  Check(applied && FontSize(store) == 22.0 && [store lastError] == nil, "R1 good save after a refused one applies",
        Describe(store));

  // R2: a second broken save, different from the first, gives its own reason, not the old one.
  Save(path, @"[font]\nsize 23\n");
  Settle(store);
  NSString *firstReason = [[[store lastError] copy] autorelease];
  Save(path, @"[font]\nsize = 23\n\n\nnonsense\n");
  Settle(store);
  Check(FontSize(store) == 22.0 && ErrorMentions(store, @"line 5") && ![[store lastError] isEqualToString:firstReason],
        "R2 each refused save says what is wrong with it", Describe(store));

  // R3: a refused file is deleted: back to the defaults, with no reason left over.
  [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
  applied = Settle(store);
  Check(applied && FontSize(store) == defaultSize && [store lastError] == nil,
        "R3 deleting a refused file gives the defaults", Describe(store));

  // R4: a broken file present before the store exists: the defaults, with the reason (the app prints it at start).
  {
    NSString *other = [dir stringByAppendingPathComponent:@"broken-at-start.toml"];
    Write(other, @"[font]\nsize = \n");
    COTAppConfigStore *fresh = [[[COTAppConfigStore alloc] initWithPath:other] autorelease];
    Check(FontSize(fresh) == defaultSize && ErrorMentions(fresh, @"line 2") && ![fresh checkForChange],
          "R4 broken at start: the defaults and the reason", Describe(fresh));
  }

  // Back to the good file for the cases that follow.
  Save(path, good);
  Control(Settle(store) && FontSize(store) == 21.0 && [store lastError] == nil, "the good file loads again");

  // Z1 (today's behaviour): a save cut off at nothing leaves an empty file, which parses cleanly, so once it has
  // settled every setting is back to its default. The store can't tell that from a file emptied on purpose.
  Save(path, @"");
  applied = Settle(store);
  Check(applied && FontSize(store) == defaultSize && [store lastError] == nil,
        "Z1 an empty file is applied as the defaults (today's behaviour)", Describe(store));

  Save(path, good);
  Control(Settle(store) && FontSize(store) == 21.0, "the good file loads a third time");

  // T1 (today's behaviour): cut off in the middle of a number, what's left is still a number, and is applied.
  Save(path, @"[font]\nsize = 2");
  applied = Settle(store);
  Check(applied && FontSize(store) == 2.0 && [store lastError] == nil,
        "T1 a number cut short is applied as written (today's behaviour)", Describe(store));

  // T6: cut off at a line boundary, so later sections are missing: what's there applies, the rest are defaults.
  Save(path, good);
  Settle(store);
  NSArray *goodShell = [[store configuration] shellCommand];
  Save(path, @"[font]\nsize = 22\n");
  applied = Settle(store);
  NSArray *defaultShell = [[COTTerminalConfiguration defaultConfiguration] shellCommand];
  NSArray *shell = [[store configuration] shellCommand];
  Check(applied && FontSize(store) == 22.0 && ![shell isEqual:goodShell] &&
          (shell == defaultShell || [shell isEqual:defaultShell]),
        "T6 a save missing its later sections gives their defaults",
        [NSString stringWithFormat:@"shell=%@ good=%@ default=%@", shell, goodShell, defaultShell]);

  // K1-K5: whether a reload changed the theme, so the app re-themes open windows (and resets their zoom) only when it
  // did. Start from a file with a font size and colours.
  Save(path, @"[font]\nsize = 21\n[colors.primary]\nbackground = \"#102030\"\n");
  Control(Settle(store) && FontSize(store) == 21.0, "the themed file loads");
  Save(path, @"[font]\nsize = 21\n[colors.primary]\nbackground = \"#102030\"\n[shell]\nprogram = \"/bin/sh\"\n");
  applied = Settle(store);
  Check(applied && ![store themeChanged], "K1 a shell-only change leaves the theme (windows keep their zoom)",
        Describe(store));
  Save(path, @"[font]\nsize = 21\n[colors.primary]\nbackground = \"#102030\"\n[scrolling]\nhistory = 500\n");
  applied = Settle(store);
  Check(applied && ![store themeChanged] && [[store configuration] scrollbackLineLimit] == 500,
        "K2 a scrollback-only change leaves the theme", Describe(store));
  Save(path, @"[font]\nsize = 22\n[colors.primary]\nbackground = \"#102030\"\n");
  applied = Settle(store);
  Check(applied && [store themeChanged] && FontSize(store) == 22.0, "K3 a font size change is a theme change",
        Describe(store));
  Save(path, @"[font]\nsize = 22\n[colors.primary]\nbackground = \"#102031\"\n");
  applied = Settle(store);
  Check(applied && [store themeChanged], "K4 one step of one colour channel is a theme change", Describe(store));
  [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
  applied = Settle(store);
  Check(applied && [store themeChanged] && FontSize(store) == defaultSize, "K5 deleting it: back to the default theme",
        Describe(store));
  {
    COTTerminalTheme *one = [[[COTTerminalConfiguration defaultConfiguration] theme] copy];
    COTTerminalTheme *two = [[[COTTerminalConfiguration defaultConfiguration] theme] copy];
    BOOL same = [COTAppConfigStore theme:one looksLike:two];
    [two setOpacity:[one opacity] * 0.5];
    BOOL opacity = ![COTAppConfigStore theme:one looksLike:two];
    [two release];
    two = [one copy];
    [two setCursorStyle:[one cursorStyle] == COTTerminalCursorStyleBeam ? COTTerminalCursorStyleBlock
                                                                          : COTTerminalCursorStyleBeam];
    BOOL cursor = ![COTAppConfigStore theme:one looksLike:two];
    Check(same && opacity && cursor, "K6 two default themes look alike; opacity or cursor style tells them apart",
          [NSString stringWithFormat:@"same=%d opacity=%d cursor=%d", same, opacity, cursor]);
    [one release];
    [two release];
  }

  [[NSFileManager defaultManager] removeItemAtPath:dir error:NULL];
  [pool drain];
  if (controlFailures > 0) return 2;
  return failures > 0 ? 1 : 0;
}
