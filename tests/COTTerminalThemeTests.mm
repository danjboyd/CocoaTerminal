// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import <CocoaTerminal/CocoaTerminal.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <iostream>

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << message << "\n";
    std::exit(1);
  }
}

// WCAG 2 contrast ratio between two colours.
static double luminance(NSColor *color) {
  NSColor *rgb = [color colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  CGFloat c[3] = {[rgb redComponent], [rgb greenComponent], [rgb blueComponent]};
  double l[3];
  for (int i = 0; i < 3; i++) {
    l[i] = c[i] <= 0.04045 ? c[i] / 12.92 : std::pow((c[i] + 0.055) / 1.055, 2.4);
  }
  return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2];
}

static double contrast(NSColor *a, NSColor *b) {
  double x = luminance(a), y = luminance(b);
  return (std::max(x, y) + 0.05) / (std::min(x, y) + 0.05);
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];

  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  COTTerminalTheme *theme = [configuration theme];

  expect([[theme name] isEqualToString:@"Alacritty Inspired Dark"], "unexpected default theme name");
#if defined(__APPLE__)
  expect([[theme fontFamily] isEqualToString:@"Intel One Mono"], "unexpected default font family");
#elif defined(_WIN32)
  expect([[theme fontFamily] isEqualToString:@"Consolas"], "unexpected default font family");
#else
  expect([[theme fontFamily] isEqualToString:@"DejaVu Sans Mono"], "unexpected default font family");
#endif
  expect([theme fontSize] == 13.0, "unexpected default font size");
  expect([theme cursorStyle] == COTTerminalCursorStyleBlock, "unexpected default cursor style");
  expect([[configuration terminalType] isEqualToString:@"xterm-256color"], "unexpected default terminal type");
  expect([configuration exitBehavior] == COTTerminalExitBehaviorKeepOpen, "unexpected default exit behavior");
  expect([configuration renderer] == COTTerminalRendererAutomatic, "the renderer should default to Automatic");
  expect([[[configuration environment] objectForKey:@"TERM"] isEqualToString:@"xterm-256color"], "TERM should default to xterm-256color");
  expect([[[configuration environment] objectForKey:@"COLORTERM"] isEqualToString:@"truecolor"], "COLORTERM should default to truecolor");
  expect([theme backgroundColor] == [configuration backgroundColor], "background compatibility accessor is not theme-backed");
  expect([theme foregroundColor] == [configuration foregroundColor], "foreground compatibility accessor is not theme-backed");

  // The light theme: every ANSI colour, and the text, readable on its background and on a light grey. PSReadLine
  // and many prompts print white (7, 15) and yellow (3, 11), which the dark theme makes nearly invisible on light.
  COTTerminalTheme *light = [COTTerminalTheme lightTheme];
  expect([[light name] isEqualToString:@"Light"], "unexpected light theme name");
  expect([[light ansiColors] count] == 16, "the light theme should set all 16 ANSI colours");
  expect([light fontSize] == [theme fontSize], "the light theme should keep the default font size");
  NSColor *lightGrey = [NSColor colorWithCalibratedRed:0xeb / 255.0 green:0xeb / 255.0 blue:0xeb / 255.0 alpha:1.0];
  expect(contrast([light foregroundColor], [light backgroundColor]) >= 7.0, "light theme text has too little contrast");
  for (NSUInteger i = 1; i < 16; i++) {
    NSColor *ansi = [[light ansiColors] objectAtIndex:i];
    if (contrast(ansi, [light backgroundColor]) < 4.3 || contrast(ansi, lightGrey) < 3.5) {
      std::cerr << "light theme ANSI colour " << i << " is too faint on a light background\n";
      std::exit(1);
    }
  }
  // Green, yellow and cyan carry most coloured prompt text; anti-aliasing costs them contrast, so they keep a margin.
  NSColor *panelGrey = [NSColor colorWithCalibratedRed:0xf3 / 255.0 green:0xf3 / 255.0 blue:0xf3 / 255.0 alpha:1.0];
  for (NSUInteger i = 2; i <= 6; i += (i == 3 ? 3 : 1)) {
    if (contrast([[light ansiColors] objectAtIndex:i], panelGrey) < 5.9) {
      std::cerr << "light theme ANSI colour " << i << " is below 6:1 on #f3f3f3\n";
      std::exit(1);
    }
  }
  expect(contrast([[theme ansiColors] objectAtIndex:3], [light backgroundColor]) < 2.0,
         "the dark theme's yellow was expected to be faint on light: the check above would prove nothing");
  COTTerminalTheme *lightCopy = [light copy];
  expect([[lightCopy ansiColors] isEqualToArray:[light ansiColors]], "a copied light theme lost its palette");
  [lightCopy release];

  NSColor *customBackground = [NSColor colorWithCalibratedRed:0.1 green:0.2 blue:0.3 alpha:1.0];
  [configuration setBackgroundColor:customBackground];
  expect([[configuration theme] backgroundColor] == customBackground, "background setter did not update theme");

  [configuration setRenderer:COTTerminalRendererOpenGL];
  COTTerminalConfiguration *copy = [configuration copy];
  expect([copy renderer] == COTTerminalRendererOpenGL, "copied configuration did not preserve the renderer");
  expect([copy theme] != [configuration theme], "configuration copy should copy theme object");
  expect([[[copy theme] name] isEqualToString:[[configuration theme] name]], "copied theme did not preserve name");
  expect([copy exitBehavior] == [configuration exitBehavior], "copied configuration did not preserve exit behavior");
  [copy release];

  [pool drain];
  return 0;
}
