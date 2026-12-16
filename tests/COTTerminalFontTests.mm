// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// A theme's fontFamily takes any installed monospaced family by its family name, the way other terminals' configs do,
// not only the ones whose PostScript name happens to be the same ("Courier New" is CourierNewPSMT). Needs a display;
// skips, passing, without one.

#import <CocoaTerminal/CocoaTerminal.h>
#import <AppKit/AppKit.h>

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#if defined(_WIN32)
#include <io.h>
#else
#include <unistd.h>
#endif

static void expect(BOOL condition, NSString *message) {
  if (!condition) {
    std::cerr << "FAIL: " << [message UTF8String] << "\n";
    std::exit(1);
  }
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(_WIN32) && !defined(__APPLE__)
  if (getenv("DISPLAY") == NULL) {
    std::cout << "skipped: no DISPLAY\n";
    return 0;
  }
#endif
  [NSApplication sharedApplication];
  NSFontManager *manager = [NSFontManager sharedFontManager];

  // Every monospaced family installed: those are what a terminal theme names.
  NSMutableSet *families = [NSMutableSet set];
  for (NSString *name in [manager availableFontNamesWithTraits:NSFixedPitchFontMask]) {
    NSString *family = [[NSFont fontWithName:name size:12] familyName];
    if (family != nil) [families addObject:family];
  }
  expect([families count] > 0, @"no installed monospaced families to try");

  NSUInteger tried = 0;
  for (NSString *family in [[families allObjects] sortedArrayUsingSelector:@selector(compare:)]) {
    // Only families with a regular face: a theme names a family and gets its regular weight.
    if ([manager fontWithFamily:family traits:0 weight:5 size:12] == nil) continue;
    COTTerminalTheme *theme = [[COTTerminalTheme alloc] init];
    [theme setFontFamily:family];
    NSFont *font = [theme font];
    expect([[font familyName] isEqualToString:family],
           [NSString stringWithFormat:@"fontFamily \"%@\" gave %@ (%@)", family, [font fontName], [font familyName]]);
    std::cout << [family UTF8String] << " -> " << [[font fontName] UTF8String] << "\n";
    [theme release];
    tried++;
  }
  expect(tried > 0, @"no family with a regular face");
  std::cout << tried << " families\n";

  // A font the host sets survives a zoom and a copy. It's one that isn't the default's, so a fall back would show.
  COTTerminalTheme *theme = [[COTTerminalTheme defaultTheme] copy];
  NSFont *other = nil;
  for (NSString *family in families) {
    NSFont *candidate = [manager fontWithFamily:family traits:0 weight:5 size:20];
    if (candidate != nil && ![[candidate fontName] isEqualToString:[[theme font] fontName]]) other = candidate;
  }
  if (other != nil) {
    [theme setFont:other];
    expect([theme font] == other, @"the font set isn't the font used");
    CGFloat size = [theme fontSize];
    [theme setFontSize:size + 1];
    expect([[[theme font] fontName] isEqualToString:[other fontName]],
           [NSString stringWithFormat:@"after a zoom, %@ became %@", [other fontName], [[theme font] fontName]]);
    expect([[theme font] pointSize] > 20, @"zooming in from a font the host set should make it larger");
    [theme setFontSize:size];
    expect(fabs([[theme font] pointSize] - 20) < 0.01, @"zooming back should give the size the host set");
    COTTerminalTheme *same = [[theme copy] autorelease];
    expect([[[same font] fontName] isEqualToString:[other fontName]], @"a copy of the theme lost the font");
    COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
    [configuration setFont:other];
    expect([[[configuration font] fontName] isEqualToString:[other fontName]], @"the configuration lost the font");
    expect([[configuration theme] fontSize] == 20, @"the configuration's font size is the theme's fontSize");
  } else {
    std::cout << "one monospaced family only: no second font to set\n";
  }
  [theme setFontFamily:@"Courier New"];
  [theme font];
  expect([[[[theme copy] autorelease] fontFamily] isEqualToString:@"Courier New"], @"a copy renamed the family");

  // A family that isn't installed still gives a font, and says so once.
  FILE *log = tmpfile();
  expect(log != NULL, @"no temporary file");
  fflush(stderr);
  int saved = dup(fileno(stderr));
  dup2(fileno(log), fileno(stderr));
  for (int i = 0; i < 3; i++) {
    [theme setFontFamily:@"No Such Font 42"];
    [theme setFontSize:12 + i];
    if ([theme font] == nil) break;
  }
  fflush(stderr);
  dup2(saved, fileno(stderr));
  close(saved);
  expect([theme font] != nil, @"a missing family gave no font");
  rewind(log);
  char line[512];
  int warnings = 0;
  while (fgets(line, sizeof line, log) != NULL) {
    if (strstr(line, "No Such Font 42") != NULL) warnings++;
  }
  fclose(log);
  expect(warnings == 1, [NSString stringWithFormat:@"a missing family was reported %d times, not once", warnings]);
  [theme release];
  [pool drain];
  return 0;
}
