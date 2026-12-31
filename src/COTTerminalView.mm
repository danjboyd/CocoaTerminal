// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTTerminalViewInternal.h"

#include <math.h>

#if defined(_WIN32)
#include <imm.h>  // placing the input method's composition window
#endif

static NSString *const COTTerminalViewErrorDomain = @"COTTerminalViewErrorDomain";
NSString *const COTTerminalViewDidExitNotification = @"COTTerminalViewDidExitNotification";
NSString *const COTTerminalViewDidUpdateScreenNotification = @"COTTerminalViewDidUpdateScreenNotification";
NSString *const COTTerminalExitStatusUserInfoKey = @"status";
static NSUInteger const COTTerminalMaximumColumns = 1000;
static NSUInteger const COTTerminalMaximumRows = 1000;

static NSTimeInterval COTTerminalRepaintInterval(void) {
  static NSTimeInterval interval = 0.0;
  if (interval == 0.0) {
    double maxFPS = 30.0;
    const char *override_ = getenv("COCOATERMINAL_MAX_FPS");
    if (override_ != NULL) {
      double parsed = atof(override_);
      if (parsed >= 5.0 && parsed <= 120.0) {
        maxFPS = parsed;
      }
    }
    interval = 1.0 / maxFPS;
  }
  return interval;
}

// A cell's text as GNUstep can draw it. Composed (NFC): its simple layout gives a combining mark an advance of its own,
// so e + U+0301 drew as "e´" and pushed the rest of the line a cell right. Without variation selectors (U+FE0E, U+FE0F),
// which draw as "?": they choose the presentation, which -fallbackFontFor: honours.
// (By character: GNUstep's -rangeOfString: raises "Invalid location" when the string sought is a selector.)
BOOL COTContainsCharacter(NSString *text, unichar c) {
  NSUInteger length = [text length];
  for (NSUInteger i = 0; i < length; ++i) {
    if ([text characterAtIndex:i] == c) return YES;
  }
  return NO;
}

NSString *COTDrawableCellText(NSString *text) {
  NSString *composed = [text precomposedStringWithCanonicalMapping] ?: text;
  if (!COTContainsCharacter(composed, 0xFE0E) && !COTContainsCharacter(composed, 0xFE0F)) {
    return composed;
  }
  NSMutableString *stripped = [NSMutableString stringWithCapacity:[composed length]];
  NSUInteger length = [composed length];
  for (NSUInteger i = 0; i < length; ++i) {
    unichar c = [composed characterAtIndex:i];
    if (c != 0xFE0E && c != 0xFE0F) [stripped appendFormat:@"%C", c];
  }
  return stripped;
}

// Characters Unicode draws as emoji by default (Emoji_Presentation=Yes) in the BMP. Everything from U+1F000 on that
// reaches the fallback is treated as emoji too. Symbols outside this list (✳ ✶ ●, Claude Code's spinner) stay text.
BOOL COTIsDefaultEmoji(UTF32Char c) {
  static const UTF32Char ranges[][2] = {
    {0x231A, 0x231B}, {0x23E9, 0x23EC}, {0x23F0, 0x23F0}, {0x23F3, 0x23F3}, {0x25FD, 0x25FE}, {0x2614, 0x2615},
    {0x2648, 0x2653}, {0x267F, 0x267F}, {0x2693, 0x2693}, {0x26A1, 0x26A1}, {0x26AA, 0x26AB}, {0x26BD, 0x26BE},
    {0x26C4, 0x26C5}, {0x26CE, 0x26CE}, {0x26D4, 0x26D4}, {0x26EA, 0x26EA}, {0x26F2, 0x26F3}, {0x26F5, 0x26F5},
    {0x26FA, 0x26FA}, {0x26FD, 0x26FD}, {0x2705, 0x2705}, {0x270A, 0x270B}, {0x2728, 0x2728}, {0x274C, 0x274C},
    {0x274E, 0x274E}, {0x2753, 0x2755}, {0x2757, 0x2757}, {0x2795, 0x2797}, {0x27B0, 0x27B0}, {0x27BF, 0x27BF},
    {0x2B1B, 0x2B1C}, {0x2B50, 0x2B50}, {0x2B55, 0x2B55},
  };
  if (c >= 0x1F000) return YES;
  for (const auto &range : ranges) {
    if (c >= range[0] && c <= range[1]) return YES;
  }
  return NO;
}

NSColor *COTColorFromTerminalColor(const cot::TerminalColor &color, COTTerminalTheme *theme, BOOL foreground) {
  switch (color.kind) {
  case cot::TerminalColor::Kind::Palette: {
    NSArray *colors = [theme ansiColors];
    if (color.index >= 0 && color.index < (int)[colors count]) {
      return [colors objectAtIndex:(NSUInteger)color.index];
    }
    // A 16-colour palette still gives programs the standard 256-colour range.
    NSColor *standard = color.index >= 16 ? [COTTerminalTheme xtermColorAtIndex:(NSUInteger)color.index] : nil;
    if (standard != nil) {
      return standard;
    }
    break;
  }
  case cot::TerminalColor::Kind::RGB:
    return [NSColor colorWithCalibratedRed:color.red / 255.0
                                     green:color.green / 255.0
                                      blue:color.blue / 255.0
                                     alpha:1.0];
  case cot::TerminalColor::Kind::Default:
    break;
  }
  return foreground ? [theme foregroundColor] : [theme backgroundColor];
}

#if !defined(__APPLE__)
#if defined(_WIN32)
// GNUstep's Foundation brings in the Win32 loader. Its Windows backend (Cairo) links libfontconfig-1.dll, so that's
// normally loaded already.
#define RTLD_LAZY 0
#define RTLD_NOLOAD 1
static void *dlopen(const char *name, int flags) {
  (void)name;
  HMODULE module = GetModuleHandleA("libfontconfig-1.dll");
  if (module == NULL && !(flags & RTLD_NOLOAD)) module = LoadLibraryA("libfontconfig-1.dll");
  return (void *)module;
}
static void *dlsym(void *module, const char *name) { return (void *)GetProcAddress((HMODULE)module, name); }
#else
#include <dlfcn.h>
#endif
#include <fontconfig/fontconfig.h>

// A font for a character the terminal's font hasn't got (Claude Code's spinner, ✢ ✳ ✶ ✻ ✽ ● ⏺): fontconfig's choice,
// as Alacritty's, by PostScript name (the names GNUstep's fonts go by). fontconfig is looked up at run time (GNUstep's
// backend has it loaded), so nothing new is linked; without it, nil, and the character draws as before.
// With color, a colour font (an emoji font) rather than one like the terminal's.
static NSString *COTFallbackFontName(UTF32Char character, NSString *family, BOOL color) {
  static void *library;
  static BOOL tried;
  if (!tried) {
    tried = YES;
    library = dlopen("libfontconfig.so.1", RTLD_LAZY | RTLD_NOLOAD);
    if (!library) library = dlopen("libfontconfig.so.1", RTLD_LAZY);
  }
  if (!library) return nil;
#define COT_FC(name) __typeof__(&name) p##name = (__typeof__(&name))dlsym(library, #name)
  COT_FC(FcPatternCreate); COT_FC(FcPatternDestroy); COT_FC(FcPatternAddString); COT_FC(FcPatternAddCharSet);
  COT_FC(FcCharSetCreate); COT_FC(FcCharSetDestroy); COT_FC(FcCharSetAddChar); COT_FC(FcCharSetHasChar);
  COT_FC(FcConfigSubstitute); COT_FC(FcDefaultSubstitute); COT_FC(FcFontMatch); COT_FC(FcPatternGetString);
  COT_FC(FcPatternGetCharSet); COT_FC(FcPatternAddBool);
#undef COT_FC
  if (!pFcPatternCreate || !pFcPatternDestroy || !pFcPatternAddString || !pFcPatternAddCharSet || !pFcCharSetCreate ||
      !pFcCharSetDestroy || !pFcCharSetAddChar || !pFcCharSetHasChar || !pFcConfigSubstitute || !pFcDefaultSubstitute ||
      !pFcFontMatch || !pFcPatternGetString || !pFcPatternGetCharSet || !pFcPatternAddBool)
    return nil;
  FcPattern *pattern = pFcPatternCreate();
  if (color) {
#ifdef FC_COLOR
    pFcPatternAddBool(pattern, FC_COLOR, FcTrue);
#else
    pFcPatternAddBool(pattern, "color", FcTrue);
#endif
  } else if (family.length) {
    pFcPatternAddString(pattern, FC_FAMILY, (const FcChar8 *)[family UTF8String]);
  }
  FcCharSet *wanted = pFcCharSetCreate();
  pFcCharSetAddChar(wanted, character);
  pFcPatternAddCharSet(pattern, FC_CHARSET, wanted);
  pFcConfigSubstitute(NULL, pattern, FcMatchPattern);
  pFcDefaultSubstitute(pattern);
  FcResult result;
  FcPattern *match = pFcFontMatch(NULL, pattern, &result);
  NSString *name = nil;
  FcCharSet *has = NULL;
  FcChar8 *postscript = NULL;
  if (match && pFcPatternGetCharSet(match, FC_CHARSET, 0, &has) == FcResultMatch && pFcCharSetHasChar(has, character) &&
      pFcPatternGetString(match, FC_POSTSCRIPT_NAME, 0, &postscript) == FcResultMatch && postscript)
    name = [NSString stringWithUTF8String:(const char *)postscript];
  if (match) pFcPatternDestroy(match);
  pFcPatternDestroy(pattern);
  pFcCharSetDestroy(wanted);
  return name;
}
#endif

// The category files, kept in the link (see COTTerminalViewInternal.h).
__attribute__((used)) static void (*const COTTerminalViewParts[])(void) = {
    COTTerminalViewInputPart, COTTerminalViewSelectionPart, COTTerminalViewOpenGLPart};

// Some public methods (selection, search, links, prompts) are defined in COTTerminalView+Selection.mm.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation COTTerminalView

- (void)setFrame:(NSRect)frameRect {
  NSRect frame = frameRect;
  frame.origin.x = isfinite(frame.origin.x) ? frame.origin.x : 0.0;
  frame.origin.y = isfinite(frame.origin.y) ? frame.origin.y : 0.0;
  frame.size.width = isfinite(frame.size.width) ? MAX(1.0, frame.size.width) : 1.0;
  frame.size.height = isfinite(frame.size.height) ? MAX(1.0, frame.size.height) : 1.0;
  [super setFrame:frame];
}

- (instancetype)initWithFrame:(NSRect)frameRect {
  return [self initWithFrame:frameRect configuration:[COTTerminalConfiguration defaultConfiguration]];
}

- (instancetype)initWithFrame:(NSRect)frameRect configuration:(COTTerminalConfiguration *)configuration {
  self = [super initWithFrame:frameRect];
  if (self) {
    _session = [[COTTerminalSession alloc] initWithConfiguration:configuration];
    if (_session == nil) { [self release]; return nil; }
    [_session setDelegate:self];
    _baseFontSize = [[configuration theme] fontSize];
    _activeMouseButton = -1;
    _findLine = NSNotFound;
    _pendingDirtyRows = [[NSMutableIndexSet alloc] init];
    _paintedCursorRow = NSNotFound;
    _hoverRow = -1;
    _perfLoggingEnabled = getenv("COCOATERMINAL_PERF_LOG") != NULL;
    _perfLastLogTime = [NSDate timeIntervalSinceReferenceDate];
    [self rebuildTextAttributes];
    [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [self setPostsFrameChangedNotifications:YES];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(viewFrameDidChange:)
                                                 name:NSViewFrameDidChangeNotification
                                               object:self];
  }
  return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
  self = [super initWithCoder:coder];
  if (self) {
    _session = [[COTTerminalSession alloc] initWithConfiguration:[COTTerminalConfiguration defaultConfiguration]];
    [_session setDelegate:self];
    _baseFontSize = [[[_session configuration] theme] fontSize];
    _activeMouseButton = -1;
    _findLine = NSNotFound;
    _pendingDirtyRows = [[NSMutableIndexSet alloc] init];
    _paintedCursorRow = NSNotFound;
    _hoverRow = -1;
    _perfLoggingEnabled = getenv("COCOATERMINAL_PERF_LOG") != NULL;
    _perfLastLogTime = [NSDate timeIntervalSinceReferenceDate];
    [self rebuildTextAttributes];
    [self setPostsFrameChangedNotifications:YES];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(viewFrameDidChange:)
                                                 name:NSViewFrameDidChangeNotification
                                               object:self];
  }
  return self;
}

- (void)dealloc {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(performPendingTerminalSizeUpdate) object:nil];
  [self cancelScheduledScreenUpdate];
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateInputMethodPosition) object:nil];
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [_session setDelegate:nil];
  [_session release];
  [_pendingDirtyRows release];
  [_drawnSnapshot release];
  [_textAttributes release];
  for (int i = 0; i < 4; ++i) {
    [_styledFonts[i] release];
  }
  [_fallbackFonts release];
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(attachGLSurface) object:nil];
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(detachGLSurface) object:nil];
  if (_glSurface != nil && _glRendererContext != NULL && [[_glSurface openGLContext] view] == _glSurface) {
    [[_glSurface openGLContext] makeCurrentContext];  // so the renderer can delete its objects in it
  }
  delete _glRenderer;
  [_glSurface removeFromSuperview];
  [_glSurface release];
  [_glFontKey release];
  [_glImage release];
  [_findField setDelegate:nil];
  [_findField setTarget:nil];
  [_findField release];
  [_findText release];
  [_hoveredLink release];
  [super dealloc];
}

- (BOOL)acceptsFirstResponder {
  return YES;
}

// Focus reports aren't typing: -trySendInput:, which leaves a scrolled-up view (and its selection) where it is.
// -sendInput: scrolls to the bottom, so opening a menu, which takes the focus, dropped the selection before Copy ran.
- (BOOL)becomeFirstResponder {
  [self setNeedsDisplay:YES];
  [self performSelector:@selector(updateInputMethodPosition) withObject:nil afterDelay:0];  // once it has the focus
  if ([_session isFocusReportingEnabled]) {
    (void)[_session trySendInput:[@"\033[I" dataUsingEncoding:NSUTF8StringEncoding]];
  }
  return YES;
}

- (BOOL)resignFirstResponder {
  [self setNeedsDisplay:YES];
  if ([_session isFocusReportingEnabled]) {
    (void)[_session trySendInput:[@"\033[O" dataUsingEncoding:NSUTF8StringEncoding]];
  }
  return YES;
}

- (BOOL)startTerminalWithError:(NSError **)error {
  [self updateTerminalSizeFromBounds];
  return [_session startWithError:error];
}

- (NSData *)PNGRepresentationWithError:(NSError **)error {
  NSRect bounds = [self bounds];
  if (NSIsEmptyRect(bounds)) {
    if (error != NULL) {
      *error = [NSError errorWithDomain:COTTerminalViewErrorDomain
                                   code:1
                               userInfo:[NSDictionary dictionaryWithObject:@"Cannot capture an empty terminal view."
                                                                    forKey:NSLocalizedDescriptionKey]];
    }
    return nil;
  }

  // The screen updates at most 30 times a second: output that arrived since the last update (or whose notice is still
  // on its way to the main thread) hasn't marked the view dirty yet, so -displayIfNeeded would draw nothing new and the
  // capture (GNUstep reads the window's backing store) would predate it. Apply the update now; with no dirty rows
  // recorded it redraws the whole view.
  [self performPendingScreenUpdate];
  [self displayIfNeeded];
  // Drawn straight into the window, the frame isn't in anything GNUstep can read back: render it once more off screen,
  // in the surface's context, and read that.
  if (_glSurface != nil && _glRenderer != NULL && _glRendererContext != NULL &&
      [[_glSurface openGLContext] view] == _glSurface) {
    [self performPendingScreenUpdate];
    [[_glSurface openGLContext] makeCurrentContext];
    cot::GLFrame frame;
    std::string message;
    if ([self buildGLFrame:&frame size:[_glSurface bounds].size] &&
        _glRenderer->render(frame, [[self glImageForFrame:frame] bitmapData], &message)) {
      NSData *data = [_glImage representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
      if ([data length] > 0) {
        return data;
      }
    }
  }
#if defined(_WIN32)
  // GNUstep's Win32 Cairo backend draws no text into an off-screen cache, so read back what the window shows.
  if ([self window] != nil && [[self window] isVisible] && [self canDraw]) {
    // The screen updates at most 30 times a second; draw the latest now, or the capture can predate it.
    [self performPendingScreenUpdate];
    [self display];
    [self lockFocus];
    NSBitmapImageRep *shown = [[[NSBitmapImageRep alloc] initWithFocusedViewRect:bounds] autorelease];
    [self unlockFocus];
    NSData *shownData = [shown representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
    if ([shownData length] > 0) {
      return shownData;
    }
  }
#endif
  NSBitmapImageRep *bitmap = [self bitmapImageRepForCachingDisplayInRect:bounds];
  if (bitmap == nil) {
    if (error != NULL) {
      *error = [NSError errorWithDomain:COTTerminalViewErrorDomain
                                   code:2
                               userInfo:[NSDictionary dictionaryWithObject:@"Failed to allocate a bitmap image representation."
                                                                    forKey:NSLocalizedDescriptionKey]];
    }
    return nil;
  }

  [self cacheDisplayInRect:bounds toBitmapImageRep:bitmap];
  NSData *data = [bitmap representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
  if (data == nil || [data length] == 0) {
    if (error != NULL) {
      *error = [NSError errorWithDomain:COTTerminalViewErrorDomain
                                   code:3
                               userInfo:[NSDictionary dictionaryWithObject:@"Failed to encode terminal view as PNG."
                                                                    forKey:NSLocalizedDescriptionKey]];
    }
    return nil;
  }

  return data;
}

- (void)setNeedsDisplay:(BOOL)flag {
  if (flag && _glSurface != nil) {
    [_glSurface setNeedsDisplay:YES];  // it covers the view: only it needs drawing
    return;
  }
  [super setNeedsDisplay:flag];
}

- (void)setNeedsDisplayInRect:(NSRect)rect {
  if (_glSurface != nil) {
    [_glSurface setNeedsDisplay:YES];
    return;
  }
  [super setNeedsDisplayInRect:rect];
}

- (void)drawRect:(NSRect)dirtyRect {
  _perfDrawCalls += 1;
  if ([self drawWithOpenGL]) {
    return;
  }
  COTTerminalTheme *theme = [[_session configuration] theme];
  NSColor *backgroundColor = [theme backgroundColor];
  if ([theme opacity] < 1.0) {
    backgroundColor = [backgroundColor colorWithAlphaComponent:[theme opacity]];
  }
  [backgroundColor setFill];
  NSRectFill(dirtyRect);

  COTTerminalSnapshot *snapshot = [_session currentSnapshot];
  if (snapshot == nil) {
    return;
  }
  [self noteDrawnSnapshot:snapshot];
  const std::vector<std::vector<cot::TerminalCell>> &rows = snapshot->cells;

  NSEdgeInsets insets = [theme contentInsets];
  NSFont *font = [theme font];
  CGFloat lineHeight = _lineHeight > 0 ? _lineHeight : [font ascender] - [font descender] + [theme lineSpacing];
  CGFloat cellWidth = _cellWidth > 0 ? _cellWidth : [@"M" sizeWithAttributes:_textAttributes].width;
  CGFloat y = NSMaxY([self bounds]) - insets.top - lineHeight;
  CGFloat firstBaselineY = y;

  NSInteger selStartRow = 0, selStartCol = 0, selEndRow = 0, selEndCol = 0;
  BOOL drawSelection = _hasSelection && [self selectionMatchesSnapshot:snapshot];  // not over text that moved there
  if (drawSelection) {
    [self normalizedSelectionStartRow:&selStartRow startColumn:&selStartCol endRow:&selEndRow endColumn:&selEndCol];
  }
  NSColor *selectionColor = [theme selectionColor];
  NSColor *defaultForeground = [theme foregroundColor];

  for (NSInteger rowIndex = 0; rowIndex < (NSInteger)rows.size(); ++rowIndex) {
    if (!(y + lineHeight >= NSMinY(dirtyRect) && y <= NSMaxY(dirtyRect))) {
      y -= lineHeight;
      if (y < NSMinY([self bounds]) + insets.bottom) {
        break;
      }
      continue;
    }
    const std::vector<cot::TerminalCell> &row = rows[(std::size_t)rowIndex];

    CGFloat x = insets.left;
    NSInteger columnIndex = 0;
    NSMutableAttributedString *line = [[NSMutableAttributedString alloc] init];
    CGFloat lineStartX = x;
    std::string runText;
    bool runHasNonASCII = false;
    NSDictionary *runAttributes = nil;
    auto flushRun = [&]() {
      if (runText.empty()) {
        return;
      }
      NSString *text = [[[NSString alloc] initWithBytes:runText.data()
                                                 length:runText.size()
                                               encoding:NSUTF8StringEncoding] autorelease];
      if (text == nil) {
        text = @" ";
      }
      if (runHasNonASCII) {
        text = COTDrawableCellText(text);
        runHasNonASCII = false;
      }
      NSAttributedString *piece = [[NSAttributedString alloc] initWithString:text attributes:runAttributes ?: _textAttributes];
      [line appendAttributedString:piece];
      [piece release];
      runText.clear();
    };

    NSInteger lastContentColumn = (NSInteger)row.size();
    if (!drawSelection) {
      lastContentColumn = 0;
      NSInteger scanColumn = 0;
      for (std::size_t i = 0; i < row.size(); ++i) {
        const cot::TerminalCell &cell = row[i];
        if (cell.continuation) {
          scanColumn += 1;
          continue;
        }
        int cellWidthCells = std::max(1, cell.width);
        BOOL defaultForegroundCell = (cell.attributes.foreground.kind == cot::TerminalColor::Kind::Default);
        BOOL defaultBackgroundCell = (cell.attributes.background.kind == cot::TerminalColor::Kind::Default);
        BOOL blankDefaultCell = defaultForegroundCell && defaultBackgroundCell &&
          !cell.attributes.inverse && !cell.attributes.underline && !cell.attributes.strike && cell.text == " ";
        if (!blankDefaultCell) {
          lastContentColumn = scanColumn + cellWidthCells;
        }
        scanColumn += cellWidthCells;
      }
    }

    for (std::size_t i = 0; i < row.size(); ++i) {
      const cot::TerminalCell &cell = row[i];
      if (cell.continuation) {
        columnIndex += 1;
        continue;
      }
      if (!drawSelection && columnIndex >= lastContentColumn) {
        break;
      }
      int cellWidthCells = std::max(1, cell.width);
      CGFloat cellRectWidth = cellWidth * cellWidthCells;
      NSColor *foreground = COTColorFromTerminalColor(cell.attributes.foreground, theme, YES);
      NSColor *background = COTColorFromTerminalColor(cell.attributes.background, theme, NO);
      BOOL defaultBackground = (cell.attributes.background.kind == cot::TerminalColor::Kind::Default);
      if (cell.attributes.inverse) {
        NSColor *swapped = foreground;
        foreground = background;
        background = swapped;
        defaultBackground = NO;
      }
      // SGR 2: the foreground halfway to the cell's background, as Alacritty draws it (bold + dim: the bold face, dimmed).
      if (cell.attributes.dim) {
        NSColor *under = defaultBackground ? [theme backgroundColor] : background;
        foreground = [foreground blendedColorWithFraction:0.5 ofColor:under] ?: foreground;
      }
      BOOL hidden = cell.attributes.hidden;  // SGR 8: the cell's background, no text
      BOOL inSelection = NO;
      if (drawSelection) {
        NSInteger firstColInRow = (rowIndex == selStartRow) ? selStartCol : 0;
        NSInteger lastColInRow = (rowIndex == selEndRow) ? selEndCol : (NSInteger)row.size();
        inSelection = (rowIndex >= selStartRow && rowIndex <= selEndRow &&
                       columnIndex >= firstColInRow && columnIndex < lastColInRow);
      }
      // Backgrounds on whole pixels, as the OpenGL renderer's: neighbouring cells meet without a seam.
      NSRect cellRect = NSMakeRect(x, y, cellRectWidth, lineHeight);
      if (inSelection) {
        [selectionColor setFill];
        NSRectFill(COTSnappedCellRect(cellRect));
      } else if (!defaultBackground) {
        [background setFill];
        NSRectFill(COTSnappedCellRect(cellRect));
      }

      NSFont *cellFont = [self fontForBold:cell.attributes.bold italic:cell.attributes.italic];
      // Box drawing and block elements as rectangles (COTCairoCells), so lines join across cells and rows; the line of
      // text gets spaces in their place.
      BOOL drawnHere = NO;
      if (!hidden && cell.text.size() == 3 && (unsigned char)cell.text[0] == 0xE2) {
        UTF32Char code = ((UTF32Char)(cell.text[0] & 0x0F) << 12) | ((UTF32Char)(cell.text[1] & 0x3F) << 6) |
                         (UTF32Char)(cell.text[2] & 0x3F);
        NSColor *behind = inSelection ? selectionColor : (defaultBackground ? [theme backgroundColor] : background);
        drawnHere = COTDrawBoxCell(code, cellRect, foreground, behind);
      }
      // Emoji, and anything above U+FFFF, drawn by Cairo straight from fontconfig's font (COTCairoCells): GNUstep's
      // text drawing has no glyph above U+FFFF, so 🚀 came out blank. In colour from a colour emoji font if there is one.
      if (!hidden && !drawnHere && !cell.text.empty() && (unsigned char)cell.text[0] >= 0xE2) {
        NSString *text = [[[NSString alloc] initWithBytes:cell.text.data() length:cell.text.size() encoding:NSUTF8StringEncoding] autorelease];
        UTF32Char code = [text length] > 0 ? [text characterAtIndex:0] : 0;
        if ([text length] > 1 && code >= 0xD800 && code <= 0xDBFF)
          code = 0x10000 + ((code - 0xD800) << 10) + ([text characterAtIndex:1] - 0xDC00);
        BOOL emoji = (COTContainsCharacter(text, 0xFE0F) || COTIsDefaultEmoji(code)) && !COTContainsCharacter(text, 0xFE0E);
        if (emoji || code >= 0x10000)
          drawnHere = COTDrawCairoGlyphCell(cell.text, code, emoji, [cellFont familyName], [cellFont pointSize], cellRect, foreground);
      }
      NSString *cellString = nil;
      NSFont *fallback = nil;
      if (!hidden && !drawnHere && !cell.text.empty() && (unsigned char)cell.text[0] >= 0x80) {
        cellString = [[[NSString alloc] initWithBytes:cell.text.data() length:cell.text.size() encoding:NSUTF8StringEncoding] autorelease];
        fallback = [self fallbackFontFor:cellString font:cellFont cellWidth:cellRectWidth lineHeight:lineHeight];
      }
      if (fallback) {
        // Drawn on its own, centred in its cell; the line so far is drawn first and the rest starts after this cell.
        flushRun();
        [line drawAtPoint:NSMakePoint(lineStartX, y)];
        [line release];
        line = [[NSMutableAttributedString alloc] init];
        runAttributes = nil;
        NSDictionary *glyphAttrs = [NSDictionary dictionaryWithObjectsAndKeys:fallback, NSFontAttributeName, foreground, NSForegroundColorAttributeName, nil];
        NSString *drawable = COTDrawableCellText(cellString);
        NSSize size = [drawable sizeWithAttributes:glyphAttrs];
        [drawable drawAtPoint:NSMakePoint(x + MAX(0, (cellRectWidth - size.width) / 2), y + MAX(0, (lineHeight - size.height) / 2))
                 withAttributes:glyphAttrs];
        lineStartX = x + cellRectWidth;
      } else {
        NSDictionary *attrs = ([foreground isEqual:defaultForeground] && cellFont == font)
          ? _textAttributes
          : [NSDictionary dictionaryWithObjectsAndKeys:cellFont, NSFontAttributeName, foreground, NSForegroundColorAttributeName, nil];
        if (runAttributes != nil && ![runAttributes isEqual:attrs]) {
          flushRun();
        }
        runAttributes = attrs;
        runText += (hidden || drawnHere) ? std::string((std::size_t)cellWidthCells, ' ') : cell.text;
        if (!hidden && !drawnHere && !cell.text.empty() && cell.text.size() > 1) runHasNonASCII = true;
      }

      if (cell.attributes.underline || (_hoveredLink != nil && COTSpanHasCell(_hoverSpan, rowIndex, columnIndex))) {
        flushRun();
        [foreground setFill];
        NSRectFill(NSMakeRect(x, y, cellRectWidth, 1.0));
      }
      if (cell.attributes.strike && !hidden) {  // SGR 9: a line through the middle of the text
        flushRun();
        [foreground setFill];
        NSRectFill(NSMakeRect(x, y + floor(lineHeight * 0.45), cellRectWidth, 1.0));
      }

      x += cellRectWidth;
      columnIndex += cellWidthCells;
    }
    flushRun();
    [line drawAtPoint:NSMakePoint(lineStartX, y)];
    [line release];
    y -= lineHeight;
    if (y < NSMinY([self bounds]) + insets.bottom) {
      break;
    }
  }

  if (snapshot->viewportOffset == 0 && [[self window] firstResponder] == self && snapshot->cursorVisible) {
    CGFloat cursorX = insets.left + (CGFloat)snapshot->cursorColumn * cellWidth;
    CGFloat cursorY = firstBaselineY - (CGFloat)snapshot->cursorRow * lineHeight;
    NSRect cursorRect = NSMakeRect(cursorX, cursorY, cellWidth, lineHeight);
    COTTerminalCursorStyle style = [theme cursorStyle];
    if (style == COTTerminalCursorStyleBeam) {
      [[theme cursorColor] setFill];
      NSRectFill(NSMakeRect(cursorX, cursorY, 2.0, lineHeight));
    } else if (style == COTTerminalCursorStyleUnderline) {
      [[theme cursorColor] setFill];
      NSRectFill(NSMakeRect(cursorX, cursorY + lineHeight - 2.0, cellWidth, 2.0));
    } else {
      [[theme cursorColor] setFill];
      NSRectFill(cursorRect);
      NSUInteger cursorRow = snapshot->cursorRow;
      NSUInteger cursorColumn = snapshot->cursorColumn;
      NSString *cursorText = @" ";
      NSFont *cursorFont = font;
      std::string cursorUTF8;
      int cursorCells = 1;
      if (cursorRow < rows.size() && cursorColumn < rows[cursorRow].size()) {
        const cot::TerminalCell &cell = rows[cursorRow][cursorColumn];
        cursorFont = [self fontForBold:cell.attributes.bold italic:cell.attributes.italic];
        if (!cell.continuation && !cell.text.empty()) {
          cursorUTF8 = cell.text;
          cursorCells = std::max(1, cell.width);
          NSString *temp = [[NSString alloc] initWithBytes:cell.text.data()
                                                    length:cell.text.size()
                                                  encoding:NSUTF8StringEncoding];
          if (temp != nil) {
            cursorText = [temp autorelease];
          }
        }
      }
      // Box drawing and emoji under the cursor: drawn as in any other cell, in the cursor's text colour.
      UTF32Char cursorCode = [cursorText length] > 0 ? [cursorText characterAtIndex:0] : 0;
      if ([cursorText length] > 1 && cursorCode >= 0xD800 && cursorCode <= 0xDBFF)
        cursorCode = 0x10000 + ((cursorCode - 0xD800) << 10) + ([cursorText characterAtIndex:1] - 0xDC00);
      BOOL cursorEmoji = (COTContainsCharacter(cursorText, 0xFE0F) || COTIsDefaultEmoji(cursorCode)) &&
                         !COTContainsCharacter(cursorText, 0xFE0E);
      NSRect cursorCellRect = NSMakeRect(cursorX, cursorY, cellWidth * cursorCells, lineHeight);
      BOOL cursorDrawn = COTDrawBoxCell(cursorCode, cursorRect, [theme backgroundColor], [theme cursorColor]);
      if (!cursorDrawn && (cursorEmoji || cursorCode >= 0x10000) && !cursorUTF8.empty())
        cursorDrawn = COTDrawCairoGlyphCell(cursorUTF8, cursorCode, cursorEmoji, [cursorFont familyName], [cursorFont pointSize],
                                            cursorCellRect, [theme backgroundColor]);
      if (!cursorDrawn) {
        NSMutableDictionary *cursorAttributes = [NSMutableDictionary dictionaryWithDictionary:_textAttributes];
        [cursorAttributes setObject:[theme backgroundColor] forKey:NSForegroundColorAttributeName];
        [cursorAttributes setObject:cursorFont forKey:NSFontAttributeName];
        [cursorText drawAtPoint:NSMakePoint(cursorX, cursorY) withAttributes:cursorAttributes];
      }
    }
  }
  NSString *transportError = [_session transportError];
  if ([transportError length]) {
    [backgroundColor setFill];
    NSRectFill(NSMakeRect(NSMinX([self bounds]), NSMinY([self bounds]), NSWidth([self bounds]), 22));
    [transportError drawAtPoint:NSMakePoint(NSMinX([self bounds])+8, NSMinY([self bounds])+4)
      withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:12],
                       NSForegroundColorAttributeName:[NSColor redColor]}];
  }

}

- (void)setFrameSize:(NSSize)newSize {
  [super setFrameSize:newSize];
  [self scheduleTerminalSizeUpdate];
}

- (void)viewFrameDidChange:(NSNotification *)notification {
  (void)notification;
  [self scheduleTerminalSizeUpdate];
  [self updateHoverTracking];
  [self setNeedsDisplay:YES];
}

- (void)rebuildTextAttributes {
  [_textAttributes release];
  COTTerminalTheme *theme = [[_session configuration] theme];
  _textAttributes = [[NSDictionary alloc] initWithObjectsAndKeys:
    [theme font], NSFontAttributeName,
    [theme foregroundColor], NSForegroundColorAttributeName,
    nil];
  NSFont *font = [theme font];
  _cellWidth = MAX([@"M" sizeWithAttributes:_textAttributes].width, 1.0);
  _lineHeight = MAX([font ascender] - [font descender] + [theme lineSpacing], 1.0);
  [_fallbackFonts removeAllObjects];

  NSFontManager *manager = [NSFontManager sharedFontManager];
  for (int i = 0; i < 4; ++i) {
    NSFont *styled = font;
    if (i != 0 && font != nil) {
      NSFontTraitMask traits = ((i & 1) ? NSBoldFontMask : 0) | ((i & 2) ? NSItalicFontMask : 0);
      NSFont *converted = [manager convertFont:font toHaveTrait:traits];
      NSFontTraitMask got = converted != nil ? [manager traitsOfFont:converted] : 0;
      CGFloat advance = converted != nil
        ? [@"M" sizeWithAttributes:[NSDictionary dictionaryWithObject:converted forKey:NSFontAttributeName]].width
        : 0.0;
      if (converted != nil && converted != font && (got & traits) == traits && fabs(advance - _cellWidth) < 0.5) {
        styled = converted;
      }
    }
    [_styledFonts[i] release];
    _styledFonts[i] = [styled retain];
  }
}

// A cell whose character `font` hasn't got: fontconfig's covering font, at a size that fits the cell, so the grid never
// shifts; nil when `font` has it (or nothing better is found). Cached per character until the font changes.
- (NSFont *)fallbackFontFor:(NSString *)text font:(NSFont *)font cellWidth:(CGFloat)cellWidth lineHeight:(CGFloat)lineHeight {
#if defined(__APPLE__)
  (void)text; (void)font; (void)cellWidth; (void)lineHeight;
  return nil;  // Core Text cascades on its own
#else
  if (text.length == 0 || [text characterAtIndex:0] < 0x80) return nil;
  UTF32Char character = [text characterAtIndex:0];
  unichar low = text.length > 1 ? [text characterAtIndex:1] : 0;
  if (character >= 0xD800 && character <= 0xDBFF && low >= 0xDC00 && low <= 0xDFFF)
    character = 0x10000 + ((character - 0xD800) << 10) + (low - 0xDC00);
  // As emoji: by default, or asked for with U+FE0F. Then a colour font even when the terminal's font has a plain glyph.
  BOOL emoji = (COTContainsCharacter(text, 0xFE0F) || COTIsDefaultEmoji(character)) && !COTContainsCharacter(text, 0xFE0E);
  NSCharacterSet *covered = [font coveredCharacterSet];
  if (!emoji && (!covered || [covered longCharacterIsMember:character])) return nil;
  NSString *key = [NSString stringWithFormat:@"%u %@ %.1f %d", (unsigned)character, [font fontName], [font pointSize], (int)emoji];
  if (!_fallbackFonts) _fallbackFonts = [[NSMutableDictionary alloc] init];
  id cached = [_fallbackFonts objectForKey:key];
  if (cached) return cached == [NSNull null] ? nil : cached;
  NSFont *fallback = nil;
  NSString *name = COTFallbackFontName(character, [font familyName], emoji);
  if (name) fallback = [NSFont fontWithName:name size:[font pointSize]];
  if (fallback) {
    // Fit the cell: no wider than it, no taller than the line.
    CGFloat width = [COTDrawableCellText(text) sizeWithAttributes:[NSDictionary dictionaryWithObject:fallback forKey:NSFontAttributeName]].width;
    CGFloat height = [fallback ascender] - [fallback descender];
    CGFloat scale = MIN(1.0, MIN(width > 0 ? cellWidth / width : 1.0, height > 0 ? lineHeight / height : 1.0));
    if (scale < 0.999) fallback = [NSFont fontWithName:name size:floor([font pointSize] * scale * 10) / 10] ?: fallback;
  }
  [_fallbackFonts setObject:fallback ?: (id)[NSNull null] forKey:key];
  return fallback;
#endif
}

- (NSFont *)fontForBold:(BOOL)bold italic:(BOOL)italic {
  NSFont *styled = _styledFonts[(bold ? 1 : 0) | (italic ? 2 : 0)];
  return styled != nil ? styled : [[[_session configuration] theme] font];
}

- (void)updateTerminalSizeFromBounds {
  if (_session == nil || [_session fixedGrid]) {
    return;
  }
  COTTerminalTheme *theme = [[_session configuration] theme];
  CGFloat cellWidth = _cellWidth > 0 ? _cellWidth : MAX([@"M" sizeWithAttributes:_textAttributes].width, 1.0);
  CGFloat lineHeight = _lineHeight > 0 ? _lineHeight : MAX([[theme font] ascender] - [[theme font] descender] + [theme lineSpacing], 1.0);
  NSEdgeInsets insets = [theme contentInsets];
  NSRect bounds = [self bounds];
  if (!isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
      !isfinite(cellWidth) || !isfinite(lineHeight) ||
      bounds.size.width <= 0.0 || bounds.size.height <= 0.0 ||
      cellWidth <= 0.0 || lineHeight <= 0.0) {
    return;
  }
  CGFloat usableWidth = bounds.size.width - insets.left - insets.right;
  CGFloat usableHeight = bounds.size.height - insets.top - insets.bottom;
  if (!isfinite(usableWidth) || !isfinite(usableHeight) ||
      usableWidth < cellWidth || usableHeight < lineHeight) {
    return;
  }
  NSUInteger columns = MIN(MAX((NSUInteger)floor(usableWidth / cellWidth), 1), COTTerminalMaximumColumns);
  NSUInteger rows = MIN(MAX((NSUInteger)floor(usableHeight / lineHeight), 1), COTTerminalMaximumRows);
  if (columns != [_session columns] || rows != [_session rows]) {
    // Lines wrap again at a new width, so a selection would be over other text.
    if (columns != [_session columns]) [self clearSelection];
    [_session resizeToColumns:columns rows:rows];
  }
}

- (void)scheduleTerminalSizeUpdate {
  _terminalSizeUpdateScheduled = YES;
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(performPendingTerminalSizeUpdate) object:nil];
  NSTimeInterval delay = [_session isRunning] ? 0.15 : 0.0;
  [self performSelector:@selector(performPendingTerminalSizeUpdate) withObject:nil afterDelay:delay];
}

- (void)performPendingTerminalSizeUpdate {
  _terminalSizeUpdateScheduled = NO;
  [self updateTerminalSizeFromBounds];
}

- (void)setZoomFontSize:(CGFloat)fontSize {
  COTTerminalTheme *theme = [[_session configuration] theme];
  // 8 to 32, or as far as the size the host chose when that's outside: a reset must get back to it.
  CGFloat clamped = MIN(MAX(fontSize, MIN(8.0, _baseFontSize)), MAX(32.0, _baseFontSize));
  if (fabs([theme fontSize] - clamped) < 0.01) {
    return;
  }
  [theme setFontSize:clamped];
  [self rebuildTextAttributes];
  [self scheduleTerminalSizeUpdate];
  [self setNeedsDisplay:YES];
}

- (void)zoomIn {
  COTTerminalTheme *theme = [[_session configuration] theme];
  [self setZoomFontSize:[theme fontSize] + 1.0];
}

- (void)zoomOut {
  COTTerminalTheme *theme = [[_session configuration] theme];
  [self setZoomFontSize:[theme fontSize] - 1.0];
}

- (void)resetZoom {
  [self setZoomFontSize:_baseFontSize];
}

- (void)applyTheme:(COTTerminalTheme *)theme {
  if (theme == nil || _session == nil) {
    return;
  }
  COTTerminalTheme *copy = [theme copy];
  [[_session configuration] setTheme:copy];
  _baseFontSize = [copy fontSize];
  [copy release];
  [self rebuildTextAttributes];
  // Now, not after the usual settle delay: the caller sees the new size as soon as this returns.
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(performPendingTerminalSizeUpdate) object:nil];
  _terminalSizeUpdateScheduled = NO;
  [self updateTerminalSizeFromBounds];
  [self setNeedsDisplay:YES];
}

- (NSRect)rectForTerminalRow:(NSUInteger)row snapshot:(COTTerminalSnapshot *)snapshot {
  COTTerminalTheme *theme = [[_session configuration] theme];
  NSFont *font = [theme font];
  NSEdgeInsets insets = [theme contentInsets];
  CGFloat lineHeight = _lineHeight > 0 ? _lineHeight : MAX([font ascender] - [font descender] + [theme lineSpacing], 1.0);
  CGFloat y = NSMaxY([self bounds]) - insets.top - lineHeight - (CGFloat)row * lineHeight;
  return NSMakeRect(0.0, y, [self bounds].size.width, lineHeight);
}

// The update's timer runs in the default mode and in the mode the loop is in when the update is asked for (a menu or
// a drag being tracked, a modal panel): in the default mode alone it waited, with new output not drawn, until
// something (a click) brought the loop back to it. Not in every mode at once: GNUstep base can keep a fired timer in
// each other mode it was in until that mode runs again, and a modal panel's mode may never run: one dead timer per
// screen update, about 30 a second while output streams.
- (void)scheduleScreenUpdateAfterDelay:(NSTimeInterval)delay {
  NSRunLoop *loop = [NSRunLoop currentRunLoop];
  NSString *mode = [loop currentMode];
  if (_screenUpdateScheduled) {
    // Asked again from another mode (the loop went into a menu or a panel since): fire in that one too.
    if (_screenUpdateTimer != nil && mode != nil) {
      [loop addTimer:_screenUpdateTimer forMode:mode];
    }
    return;
  }
  _screenUpdateScheduled = YES;
  _screenUpdateTimer = [[NSTimer timerWithTimeInterval:delay
                                                target:self
                                              selector:@selector(screenUpdateTimerFired:)
                                              userInfo:nil
                                               repeats:NO] retain];
  [loop addTimer:_screenUpdateTimer forMode:NSDefaultRunLoopMode];
  if (mode != nil && ![mode isEqualToString:NSDefaultRunLoopMode]) {
    [loop addTimer:_screenUpdateTimer forMode:mode];
  }
}

- (void)screenUpdateTimerFired:(NSTimer *)timer {
  if (timer != _screenUpdateTimer) {
    return;
  }
  [_screenUpdateTimer autorelease];  // the loop may still be using it
  _screenUpdateTimer = nil;
  [self performPendingScreenUpdate];
}

- (void)cancelScheduledScreenUpdate {
  [_screenUpdateTimer invalidate];
  [_screenUpdateTimer release];
  _screenUpdateTimer = nil;
  _screenUpdateScheduled = NO;
}

- (void)scheduleScreenUpdate {
  if (_hiddenRecheck) {
    // New output: the update comes at the usual rate, not with the slower look for a hidden view being shown.
    [self cancelScheduledScreenUpdate];
    _hiddenRecheck = NO;
  }
  [self scheduleScreenUpdateAfterDelay:COTTerminalRepaintInterval()];
}

// Output that came while the view was out of a window is drawn as soon as it's back in one. (GNUstep's NSView has no
// -viewDidUnhide: a view shown again is found by the recheck below.)
- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self updateHoverTracking];
  if ([self window] != nil && _pendingFullRedraw) {
    [self scheduleScreenUpdate];
  }
}

- (void)viewWillMoveToWindow:(NSWindow *)window {
  [self removeHoverTracking];
  [self setHoveredLink:nil span:(COTCellSpan){0, 0, 0, 0}];
  _hoverRow = -1;
  [super viewWillMoveToWindow:window];
}

// Moved into a scroll view (or out of one): the surface goes at once, before it draws unclipped; or comes back on the
// next draw.
- (void)viewDidMoveToSuperview {
  [super viewDidMoveToSuperview];
  if (_glSurface != nil && ![self wantsGLSurface]) {
    [self detachGLSurface];
  } else if (_glSurface == nil) {
    [self setNeedsDisplay:YES];
  }
}

- (void)scheduleHiddenRecheck {
  if ([self window] == nil || _screenUpdateScheduled) {
    return;  // a view put in a window again is drawn then
  }
  [self scheduleScreenUpdateAfterDelay:0.25];
  _hiddenRecheck = YES;
}

- (void)recordPerfUpdateWithDirtyRowCount:(NSUInteger)dirtyRowCount {
  _perfScreenUpdates += 1;
  _perfDirtyRows += dirtyRowCount;
  if (!_perfLoggingEnabled) {
    return;
  }
  NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
  if (now - _perfLastLogTime >= 1.0) {
    fprintf(stderr,
            "[CocoaTerminal perf] updates=%lu draws=%lu dirtyRows=%lu\n",
            (unsigned long)_perfScreenUpdates,
            (unsigned long)_perfDrawCalls,
            (unsigned long)_perfDirtyRows);
    fflush(stderr);
    _perfScreenUpdates = 0;
    _perfDrawCalls = 0;
    _perfDirtyRows = 0;
    _perfLastLogTime = now;
  }
}

- (void)performPendingScreenUpdate {
  [self cancelScheduledScreenUpdate];  // done now: the scheduled one would only repeat it
  BOOL recheck = _hiddenRecheck;
  _hiddenRecheck = NO;
  BOOL hidden = [self isHiddenOrHasHiddenAncestor] || [self window] == nil;
  if (recheck && hidden) {
    [self scheduleHiddenRecheck];
    return;
  }
  COTTerminalSnapshot *snapshot = [_session currentSnapshot];
  if (snapshot == nil) {
    [_pendingDirtyRows removeAllIndexes];
    _pendingFullRedraw = NO;
    return;
  }
  if (!recheck) {
    [[NSNotificationCenter defaultCenter] postNotificationName:COTTerminalViewDidUpdateScreenNotification object:self];
  }
  if (hidden) {
    // Not drawn now, so the whole screen is drawn once the view is shown again. Showing it may not draw it (hiding an
    // ancestor sends the view nothing, and the OpenGL surface's window can keep the frame from before), so look again
    // a few times a second until it's shown.
    [_pendingDirtyRows removeAllIndexes];
    _pendingFullRedraw = YES;
    [self scheduleHiddenRecheck];
    return;
  }

  // A link under the pointer whose rows changed may not be there any more: the next move of the mouse looks again.
  // (Not here: asking the session for a link waits for its queue, which is busy just when there's much output.)
  _hoverRow = -1;
  if (_hoveredLink != nil) {
    BOOL changed = _pendingFullRedraw;
    for (NSInteger row = MAX(0, _hoverSpan.startRow); !changed && row <= _hoverSpan.endRow; row++) {
      changed = [_pendingDirtyRows containsIndex:(NSUInteger)row];
    }
    if (changed) [self setHoveredLink:nil span:(COTCellSpan){0, 0, 0, 0}];
  }

  // The cursor's old row and its new one join the rows whose text changed.
  NSUInteger cursorRow = snapshot->viewportOffset == 0 && snapshot->cursorRow < snapshot->rows ? snapshot->cursorRow : NSNotFound;
  if (_paintedCursorRow != cursorRow) {
    if (_paintedCursorRow != NSNotFound && _paintedCursorRow < snapshot->rows) [_pendingDirtyRows addIndex:_paintedCursorRow];
    if (cursorRow != NSNotFound) [_pendingDirtyRows addIndex:cursorRow];
  }
  _paintedCursorRow = cursorRow;
  NSUInteger dirtyCount = [_pendingDirtyRows count];
  BOOL fullRedraw = _pendingFullRedraw || dirtyCount == 0 || dirtyCount > MAX((NSUInteger)1, snapshot->rows / 2);
  [self recordPerfUpdateWithDirtyRowCount:(fullRedraw ? snapshot->rows : dirtyCount)];
  if (fullRedraw) {
    _perfFullRedraws += 1;
    [self setNeedsDisplay:YES];
  } else {
    NSUInteger row = [_pendingDirtyRows firstIndex];
    while (row != NSNotFound) {
      [self setNeedsDisplayInRect:[self rectForTerminalRow:row snapshot:snapshot]];
      row = [_pendingDirtyRows indexGreaterThanIndex:row];
    }
  }
  [_pendingDirtyRows removeAllIndexes];
  _pendingFullRedraw = NO;
  [self updateInputMethodPositionWithSnapshot:snapshot];
}

- (NSDictionary *)performanceSnapshot {
  return [NSDictionary dictionaryWithObjectsAndKeys:
    [NSNumber numberWithUnsignedInteger:_perfScreenUpdates], @"screenUpdates",
    [NSNumber numberWithUnsignedInteger:_perfDrawCalls], @"drawCalls",
    [NSNumber numberWithUnsignedInteger:_perfDirtyRows], @"dirtyRows",
    [NSNumber numberWithUnsignedInteger:_perfFullRedraws], @"fullRedraws",
    [NSNumber numberWithDouble:(1.0 / COTTerminalRepaintInterval())], @"maxFPS",
    ([self wantsOpenGL] && !_glUnavailable && _glRenderer != NULL) ? @"opengl" : @"cairo", @"renderer",
    // How OpenGL frames reach the screen: straight into the window, or read back and drawn as an image.
    ([self wantsOpenGL] && !_glUnavailable && _glRenderer != NULL) ? (_glRendererContext != NULL ? @"window" : @"image")
                                                                   : @"none", @"glPresentation",
    nil];
}

- (void)terminalSessionDidUpdateScreen:(COTTerminalSession *)session {
  COTTerminalSnapshot *snapshot = [session currentSnapshot];
  if (snapshot == nil) {
    _pendingFullRedraw = YES;
    [self scheduleScreenUpdate];
    return;
  }
  [self validateSelectionWithSnapshot:snapshot];  // drops a selection whose text has moved off its rows
  if (snapshot->fullRedraw || snapshot->dirtyRows.empty()) {
    _pendingFullRedraw = YES;
  } else {
    for (std::size_t row = 0; row < snapshot->dirtyRows.size(); ++row) {
      if (snapshot->dirtyRows[row]) {
        [_pendingDirtyRows addIndex:(NSUInteger)row];
      }
    }
  }
  [self scheduleScreenUpdate];
}

- (void)terminalSession:(COTTerminalSession *)session didEncounterTransportError:(NSString *)message {
  (void)session; (void)message; [self setNeedsDisplay:YES];
}

- (void)terminalSession:(COTTerminalSession *)session didExitWithStatus:(int)status {
  (void)session;
  [[NSNotificationCenter defaultCenter] postNotificationName:COTTerminalViewDidExitNotification
                                                      object:self
                                                    userInfo:[NSDictionary dictionaryWithObject:[NSNumber numberWithInt:status]
                                                                                         forKey:COTTerminalExitStatusUserInfoKey]];
  COTTerminalExitBehavior behavior = [[_session configuration] exitBehavior];
  if (behavior == COTTerminalExitBehaviorCloseOwningWindow) {
    [[self window] close];
  } else if (behavior == COTTerminalExitBehaviorTerminateApplication) {
    [NSApp terminate:nil];
  }
}

@synthesize session = _session;
@end
#pragma clang diagnostic pop
