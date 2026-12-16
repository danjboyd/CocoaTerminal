// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import <CocoaTerminal/COTTerminalTheme.h>

static NSColor *COTColorFromHex(unsigned int hex) {
  CGFloat red = ((hex >> 16) & 0xff) / 255.0;
  CGFloat green = ((hex >> 8) & 0xff) / 255.0;
  CGFloat blue = (hex & 0xff) / 255.0;
  return [NSColor colorWithCalibratedRed:red green:green blue:blue alpha:1.0];
}

// On GNUstep, NSFont's point size is interpreted at 72 DPI by default
// (legacy AppKit behavior). Most X displays report 96 DPI, and other
// terminals (Alacritty, kitty, gnome-terminal) interpret their `size`
// values at the display DPI. To keep "size = 13" visually equivalent
// across our app and those, scale the requested points by the ratio.
// Override via the COCOATERMINAL_FONT_DPI env var (default: 96).
static CGFloat COTGNUstepFontScale(void) {
#if defined(__APPLE__)
  return 1.0;
#else
  static CGFloat cached = 0.0;
  if (cached == 0.0) {
    const char *override_ = getenv("COCOATERMINAL_FONT_DPI");
    double dpi = 96.0;
    if (override_ != NULL) {
      double parsed = atof(override_);
      if (parsed > 0) dpi = parsed;
    }
    cached = (CGFloat)(dpi / 72.0);
  }
  return cached;
#endif
}

static NSFont *COTFontWithFamily(NSString *family, CGFloat size) {
  CGFloat scaled = size * COTGNUstepFontScale();
  NSFont *font = [NSFont fontWithName:family size:scaled];
  if (font == nil && [family isEqualToString:@"Intel One Mono"]) {
    font = [NSFont fontWithName:@"IntelOneMono-Regular" size:scaled];
  }
  if (font == nil && [family length] > 0) {
    // fontWithName: wants a face's PostScript name, which matches the family only sometimes ("Consolas", but
    // "Lucida Console" is LucidaConsole and "Courier New" CourierNewPSMT): ask for the family's regular face.
    font = [[NSFontManager sharedFontManager] fontWithFamily:family traits:0 weight:5 size:scaled];
  }
  if (font != nil) return font;
  font = [NSFont userFixedPitchFontOfSize:scaled];
  if (font == nil) {
    font = [NSFont systemFontOfSize:scaled];
  }
  if ([family length] > 0) {
    // Say so, once for each name: a font that isn't installed otherwise just looks like the wrong one.
    static NSMutableSet *missing = nil;
    @synchronized([COTTerminalTheme class]) {
      if (missing == nil) missing = [[NSMutableSet alloc] init];
      if (![missing containsObject:family]) {
        [missing addObject:family];
        fprintf(stderr, "[CocoaTerminal] font \"%s\" isn't installed; using %s\n", [family UTF8String],
                [([font fontName] ?: @"no font") UTF8String]);
        fflush(stderr);
      }
    }
  }
  return font;
}

@interface COTTerminalTheme () {
  NSFont *_font;
}
@end

@implementation COTTerminalTheme

+ (instancetype)defaultTheme {
  return [self alacrittyInspiredDarkTheme];
}

+ (NSColor *)xtermColorAtIndex:(NSUInteger)index {
  if (index < 16 || index > 255) {
    return nil;
  }
  CGFloat red, green, blue;
  if (index < 232) {
    // 16-231: a 6x6x6 cube; each step is 0, 95, 135, 175, 215 or 255.
    NSUInteger cube = index - 16;
    NSUInteger steps[3] = {cube / 36, (cube / 6) % 6, cube % 6};
    CGFloat values[3];
    for (int i = 0; i < 3; i++) {
      values[i] = steps[i] == 0 ? 0.0 : (55.0 + 40.0 * (CGFloat)steps[i]);
    }
    red = values[0]; green = values[1]; blue = values[2];
  } else {
    // 232-255: greys from 8 to 238, in steps of 10.
    red = green = blue = 8.0 + 10.0 * (CGFloat)(index - 232);
  }
  return [NSColor colorWithCalibratedRed:red / 255.0 green:green / 255.0 blue:blue / 255.0 alpha:1.0];
}

+ (instancetype)alacrittyInspiredDarkTheme {
  COTTerminalTheme *theme = [[[self alloc] init] autorelease];
  theme.name = @"Alacritty Inspired Dark";
#if defined(__APPLE__)
  theme.fontFamily = @"Intel One Mono";
#elif defined(_WIN32)
  theme.fontFamily = @"Consolas";  // on every Windows; DejaVu isn't
#else
  theme.fontFamily = @"DejaVu Sans Mono";
#endif
  theme.fontSize = 13.0;
  theme.backgroundColor = COTColorFromHex(0x181818);
  theme.foregroundColor = COTColorFromHex(0xe6e1dc);
  theme.cursorColor = COTColorFromHex(0x79c7c5);
  theme.cursorStyle = COTTerminalCursorStyleBlock;
  theme.selectionColor = COTColorFromHex(0x2b3339);
  theme.ansiColors = [NSArray arrayWithObjects:
    COTColorFromHex(0x181818),
    COTColorFromHex(0xf07178),
    COTColorFromHex(0xc3e88d),
    COTColorFromHex(0xffcb6b),
    COTColorFromHex(0x82aaff),
    COTColorFromHex(0xc792ea),
    COTColorFromHex(0x89ddff),
    COTColorFromHex(0xe6e1dc),
    COTColorFromHex(0x5f6368),
    COTColorFromHex(0xff8b92),
    COTColorFromHex(0xddffa7),
    COTColorFromHex(0xffe585),
    COTColorFromHex(0x9cc4ff),
    COTColorFromHex(0xe1acff),
    COTColorFromHex(0xa3f7ff),
    COTColorFromHex(0xffffff),
    nil];
  theme.contentInsets = NSEdgeInsetsMake(8.0, 10.0, 8.0, 10.0);
  theme.lineSpacing = 2.0;
  theme.opacity = 1.0;
  return theme;
}

+ (instancetype)lightTheme {
  COTTerminalTheme *theme = [self alacrittyInspiredDarkTheme];  // the same font, insets and spacing
  theme.name = @"Light";
  theme.backgroundColor = COTColorFromHex(0xfafafa);
  theme.foregroundColor = COTColorFromHex(0x24292f);
  theme.cursorColor = COTColorFromHex(0x0b5cd5);
  theme.selectionColor = COTColorFromHex(0xc8daf5);
  // Every colour here has a contrast of at least 7:1 on #f3f3f3 (WCAG's measure; more on the #fafafa background),
  // where the dark theme's yellow, green, cyan and white are about 1:1. Text never reaches its nominal colour:
  // measured on Windows by darkest pixel, 6:1 came out at 4.3-4.6:1, so 7:1 leaves about 5:1 on screen.
  theme.ansiColors = [NSArray arrayWithObjects:
    COTColorFromHex(0x24292f),
    COTColorFromHex(0xa41217),
    COTColorFromHex(0x135e29),
    COTColorFromHex(0x6d4c00),
    COTColorFromHex(0x094cb1),
    COTColorFromHex(0x603ba5),
    COTColorFromHex(0x0a5a62),
    COTColorFromHex(0x40464f),
    COTColorFromHex(0x4c5259),
    COTColorFromHex(0xa40e26),
    COTColorFromHex(0x105e27),
    COTColorFromHex(0x6f4b00),
    COTColorFromHex(0x0349b4),
    COTColorFromHex(0x6136b2),
    COTColorFromHex(0x095b62),
    COTColorFromHex(0x3b4048),
    nil];
  return theme;
}

- (instancetype)init {
  self = [super init];
  if (self) {
    _name = [@"Custom" copy];
    _fontFamily = [@"Monospace" copy];
    _fontSize = 13.0;
    _foregroundColor = [COTColorFromHex(0xe6e1dc) retain];
    _backgroundColor = [COTColorFromHex(0x181818) retain];
    _cursorColor = [COTColorFromHex(0x79c7c5) retain];
    _cursorStyle = COTTerminalCursorStyleBlock;
    _selectionColor = [COTColorFromHex(0x2b3339) retain];
    _ansiColors = [[NSArray alloc] init];
    _contentInsets = NSEdgeInsetsMake(8.0, 10.0, 8.0, 10.0);
    _lineSpacing = 2.0;
    _opacity = 1.0;
  }
  return self;
}

- (id)copyWithZone:(NSZone *)zone {
  COTTerminalTheme *copy = [[[self class] allocWithZone:zone] init];
  copy.name = self.name;
  copy.fontFamily = self.fontFamily;
  copy.fontSize = self.fontSize;
  copy->_font = [_font retain];  // not -setFont:, which would rename the family to the font's own name
  copy.foregroundColor = self.foregroundColor;
  copy.backgroundColor = self.backgroundColor;
  copy.cursorColor = self.cursorColor;
  copy.cursorStyle = self.cursorStyle;
  copy.selectionColor = self.selectionColor;
  copy.ansiColors = self.ansiColors;
  copy.contentInsets = self.contentInsets;
  copy.lineSpacing = self.lineSpacing;
  copy.opacity = self.opacity;
  return copy;
}

- (void)setFontFamily:(NSString *)fontFamily {
  if (_fontFamily != fontFamily) {
    [_fontFamily release];
    _fontFamily = [fontFamily copy];
    [_font release];
    _font = nil;
  }
}

- (void)setFontSize:(CGFloat)fontSize {
  _fontSize = fontSize;
  [_font release];
  _font = nil;
}

- (NSFont *)font {
  if (_font == nil) {
    _font = [COTFontWithFamily(_fontFamily, _fontSize) retain];
  }
  return _font;
}

// The family and size follow the font, so a zoom or anything else that looks the font up again gets the same face.
// fontSize is in the theme's points, which -font scales up to draw.
- (void)setFont:(NSFont *)font {
  if (_font == font) return;
  [font retain];
  if (font != nil) {
    [self setFontFamily:[font fontName]];
    [self setFontSize:[font pointSize] / COTGNUstepFontScale()];
  }
  [_font release];
  _font = font;
}

- (void)dealloc {
  [_name release];
  [_fontFamily release];
  [_font release];
  [_foregroundColor release];
  [_backgroundColor release];
  [_cursorColor release];
  [_selectionColor release];
  [_ansiColors release];
  [super dealloc];
}

@synthesize name = _name;
@synthesize fontFamily = _fontFamily;
@synthesize fontSize = _fontSize;
@synthesize foregroundColor = _foregroundColor;
@synthesize backgroundColor = _backgroundColor;
@synthesize cursorColor = _cursorColor;
@synthesize cursorStyle = _cursorStyle;
@synthesize selectionColor = _selectionColor;
@synthesize ansiColors = _ansiColors;
@synthesize contentInsets = _contentInsets;
@synthesize lineSpacing = _lineSpacing;
@synthesize opacity = _opacity;

@end
