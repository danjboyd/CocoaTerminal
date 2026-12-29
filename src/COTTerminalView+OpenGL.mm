// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// COTTerminalView's OpenGL renderer: whether to use it, the NSOpenGLView it draws straight into the window through,
// the frame it's given, and the image it draws when it can't draw into the window.

#import "COTTerminalViewInternal.h"

void COTTerminalViewOpenGLPart(void) {}

// The OpenGL renderer drawing straight into the window: an NSOpenGLView covering the terminal view, which takes no
// events (they go to the terminal view) and asks the terminal view to draw it.
@interface COTGLSurfaceView : NSOpenGLView {
  COTTerminalView *_terminal;  // not retained: the terminal view owns this
}
- (instancetype)initWithFrame:(NSRect)frame pixelFormat:(NSOpenGLPixelFormat *)format terminal:(COTTerminalView *)terminal;
@end

@implementation COTGLSurfaceView
- (instancetype)initWithFrame:(NSRect)frame pixelFormat:(NSOpenGLPixelFormat *)format terminal:(COTTerminalView *)terminal {
  self = [super initWithFrame:frame pixelFormat:format];
  if (self) _terminal = terminal;
  return self;
}
- (NSView *)hitTest:(NSPoint)point {
  (void)point;
  return nil;
}
- (BOOL)acceptsFirstResponder {
  return NO;
}
- (BOOL)isOpaque {
  return YES;
}
- (void)drawRect:(NSRect)rect {
  (void)rect;
  [_terminal drawGLSurface:self];
}
@end

// Whether the OpenGL renderer can draw straight into the window: GNUstep's NSOpenGLView is a native child window,
// usable only when GNUstep hides, moves and clips it with the view (danjboyd/libs-gui and libs-back, branch
// glview-visibility; until then the view draws an image). COCOATERMINAL_GL_PRESENT=window or =image overrides.
static BOOL COTGLSurfaceUsable(void) {
  static int usable = -1;
  if (usable < 0) {
    const char *choice = getenv("COCOATERMINAL_GL_PRESENT");
    if (choice != NULL && strcmp(choice, "window") == 0) {
      usable = 1;
    } else if (choice != NULL && strcmp(choice, "image") == 0) {
      usable = 0;
    } else {
#if defined(_WIN32)
      usable = [NSOpenGLView instancesRespondToSelector:@selector(_setNeedsDrawableUpdate)] ? 1 : 0;
#elif defined(COCOATERMINAL_GLX)
      // X11: GNUstep with the glview-visibility fix (the gui's part; the back end's keeps the child window with the
      // view), and a back end built with GLX, which is what gives NSOpenGLView a pixel format at all. Without either
      // the window path can't work, and Automatic draws with Cairo.
      usable = ([NSOpenGLView instancesRespondToSelector:@selector(_setNeedsDrawableUpdate)] &&
                [NSOpenGLView defaultPixelFormat] != nil) ? 1 : 0;
#else
      usable = 0;  // built without GLX: no way to draw into an NSOpenGLView
#endif
    }
  }
  return usable == 1;
}

@implementation COTTerminalView (OpenGL)

// 0xRRGGBB for a colour, with the theme's palette resolved.
static std::uint32_t COTRGB(NSColor *color) {
  NSColor *rgb = [color colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  if (rgb == nil) return 0;
  return ((std::uint32_t)lround([rgb redComponent] * 255) << 16) | ((std::uint32_t)lround([rgb greenComponent] * 255) << 8) |
         (std::uint32_t)lround([rgb blueComponent] * 255);
}

// Whether to draw with OpenGL: the configuration's renderer, unless COCOATERMINAL_RENDERER says otherwise ("gl" or
// "opengl", "cairo", "auto"). Automatic means OpenGL only where it draws straight into the window (see
// COTTerminalRenderer): through an image it's slower than Cairo on plain text (T14, Intel iris: 5.7 ms a frame
// against 2.5; colour-heavy screens 5.7 against 120).
- (BOOL)wantsOpenGL {
  const char *choice = getenv("COCOATERMINAL_RENDERER");
  COTTerminalRenderer renderer = [[_session configuration] renderer];
  if (choice != NULL && (strcmp(choice, "gl") == 0 || strcmp(choice, "opengl") == 0)) renderer = COTTerminalRendererOpenGL;
  if (choice != NULL && strcmp(choice, "cairo") == 0) renderer = COTTerminalRendererCairo;
  if (choice != NULL && (strcmp(choice, "auto") == 0 || strcmp(choice, "automatic") == 0)) {
    renderer = COTTerminalRendererAutomatic;
  }
  if (renderer == COTTerminalRendererAutomatic) {
#if defined(COCOATERMINAL_GL_RENDERER)
    return COTGLSurfaceUsable() && [[[_session configuration] theme] opacity] >= 1.0;
#else
    return NO;
#endif
  }
  return renderer == COTTerminalRendererOpenGL;
}

// The renderer for the theme's font, living in the given OpenGL context (an NSOpenGLView's, current now), or in its
// own when context is NULL. NO, with the reason on stderr, if it can't start: drawing then falls back to Cairo.
- (BOOL)prepareGLRendererInContext:(void *)context {
  COTTerminalTheme *theme = [[_session configuration] theme];
  NSFont *font = [theme font];
  BOOL opaque = [theme opacity] >= 1.0;
  // ClearType-style (LCD) glyphs by default only on Windows, which knows the screen's subpixel order and draws its own
  // text that way. Elsewhere Cairo draws grayscale, and the order is often unknown (Xvfb, Wayland, rotated screens), so
  // LCD glyphs would show colour fringes: grayscale unless COCOATERMINAL_GL_ANTIALIAS=cleartype (or lcd) asks for it.
  const char *antialias = getenv("COCOATERMINAL_GL_ANTIALIAS");
#if defined(_WIN32)
  BOOL wantClearType = !(antialias != NULL && strcmp(antialias, "grayscale") == 0);
#else
  BOOL wantClearType = antialias != NULL && (strcmp(antialias, "cleartype") == 0 || strcmp(antialias, "lcd") == 0);
#endif
  BOOL clearType = opaque && wantClearType;
  NSString *fontKey = [NSString stringWithFormat:@"%@|%.2f|%d", [theme fontFamily], [font pointSize], clearType];
  if (_glRenderer != NULL && [fontKey isEqualToString:_glFontKey] && _glRendererContext == context) {
    return YES;
  }
  // A renderer made in a context that has gone (the view's, replaced when it re-attached) finds it isn't current
  // and leaves its objects to it.
  delete _glRenderer;
  _glRenderer = NULL;
  _glRendererContext = NULL;
  std::string error;
  NSString *family = [font familyName] ?: [theme fontFamily];
  std::unique_ptr<cot::GLRenderer> renderer = cot::GLRenderer::create(
      [family UTF8String], (float)[font pointSize],
      clearType ? cot::GLRenderer::Antialiasing::ClearType : cot::GLRenderer::Antialiasing::Grayscale, &error,
      context != NULL ? cot::GLRenderer::Context::Current : cot::GLRenderer::Context::Own);
  if (!renderer) {
    fprintf(stderr, "[CocoaTerminal] OpenGL renderer unavailable, drawing with Cairo: %s\n", error.c_str());
    _glUnavailable = YES;
    return NO;
  }
  _glRenderer = renderer.release();
  _glRendererContext = context;
  [_glFontKey release];
  _glFontKey = [fontKey copy];
  if (_perfLoggingEnabled) fprintf(stderr, "[CocoaTerminal] renderer: %s\n", _glRenderer->description().c_str());
  return YES;
}

// Whether to draw straight into the window through an NSOpenGLView: OpenGL wanted and working, GNUstep able to keep
// the view's child window with it, and an opaque theme (a child window can't show what's behind the window).
// Not while the find bar shows: the surface's native child window would cover it.
// Not inside a scroll view: GNUstep moves and hides the child window with the view but doesn't clip it to what the
// scroll view shows, so the part scrolled out of sight would still be drawn, over whatever is there. In a scroll view
// the frame is drawn as an image, clipped like any other drawing.
- (BOOL)wantsGLSurface {
  return !_glUnavailable && [self wantsOpenGL] && COTGLSurfaceUsable() && [self window] != nil &&
         [[[_session configuration] theme] opacity] >= 1.0 && _findField == nil && [self enclosingScrollView] == nil;
}

- (void)attachGLSurface {
  if (_glSurface != nil || ![self wantsGLSurface]) {
    return;
  }
  NSOpenGLPixelFormatAttribute attributes[] = {NSOpenGLPFAWindow, NSOpenGLPFADoubleBuffer, NSOpenGLPFAColorSize,
                                               (NSOpenGLPixelFormatAttribute)24, (NSOpenGLPixelFormatAttribute)0};
  NSOpenGLPixelFormat *format = [[[NSOpenGLPixelFormat alloc] initWithAttributes:attributes] autorelease];
  if (format == nil) {
    fprintf(stderr, "[CocoaTerminal] no OpenGL pixel format for the window, drawing with Cairo\n");
    _glUnavailable = YES;
    [super setNeedsDisplay:YES];
    return;
  }
  // The image path's renderer lives in its own context; the surface gets one made in its context.
  delete _glRenderer;
  _glRenderer = NULL;
  _glRendererContext = NULL;
  _glSurface = [[COTGLSurfaceView alloc] initWithFrame:[self bounds] pixelFormat:format terminal:self];
  [_glSurface setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [self addSubview:_glSurface];
  [_glSurface setNeedsDisplay:YES];
}

- (void)detachGLSurface {
  if (_glSurface == nil) {
    return;
  }
  if (_glRendererContext != NULL) {
    if ([[_glSurface openGLContext] view] == _glSurface) {
      [[_glSurface openGLContext] makeCurrentContext];  // so the renderer can delete its objects in it
    }
    delete _glRenderer;
    _glRenderer = NULL;
    _glRendererContext = NULL;
  }
  [_glSurface removeFromSuperview];
  [_glSurface release];
  _glSurface = nil;
  [super setNeedsDisplay:YES];
}

// The surface's drawRect:, with its context current: the frame straight into the window, then swapped.
- (void)drawGLSurface:(NSOpenGLView *)surface {
  _perfDrawCalls += 1;
  NSOpenGLContext *context = [surface openGLContext];
  void *native = [context CGLContextObj];
  BOOL newRenderer = _glRenderer == NULL || _glRendererContext != native;
  if (![self wantsGLSurface] || native == NULL || ![self prepareGLRendererInContext:native]) {
    [self performSelector:@selector(detachGLSurface) withObject:nil afterDelay:0];
    return;
  }
  if (newRenderer) {
    // Swaps wait for the display's refresh, as a terminal should; COCOATERMINAL_GL_VSYNC=0 doesn't, for measuring
    // what a frame costs.
    const char *vsync = getenv("COCOATERMINAL_GL_VSYNC");
    cot::GLRenderer::setSwapInterval(vsync != NULL && strcmp(vsync, "0") == 0 ? 0 : 1);
  }
  cot::GLFrame frame;
  if (![self buildGLFrame:&frame size:[surface bounds].size]) {
    return;
  }
  std::string error;
  if (!_glRenderer->render(frame, nullptr, &error)) {
    fprintf(stderr, "[CocoaTerminal] OpenGL renderer failed, drawing with Cairo: %s\n", error.c_str());
    _glUnavailable = YES;
    [self performSelector:@selector(detachGLSurface) withObject:nil afterDelay:0];
    return;
  }
  NSTimeInterval swapStart = [NSDate timeIntervalSinceReferenceDate];
  [context flushBuffer];
  if (_perfLoggingEnabled) {
    const cot::GLTiming &t = _glRenderer->lastTiming();
    fprintf(stderr, "[CocoaTerminal gl] prepare %.2f ms (%zu new glyphs, %zu in atlas), draw %.2f ms, swap %.2f ms\n",
            t.prepare, t.glyphsRasterised, t.atlasGlyphs, t.draw, ([NSDate timeIntervalSinceReferenceDate] - swapStart) * 1000);
  }
}

// The terminal's cells as the renderer wants them, for a view of the given size. NO when the size is empty.
- (BOOL)buildGLFrame:(cot::GLFrame *)out size:(NSSize)size {
  COTTerminalTheme *theme = [[_session configuration] theme];
  NSFont *font = [theme font];
  cot::GLFrame &frame = *out;
  frame.pixelWidth = (int)ceil(size.width);
  frame.pixelHeight = (int)ceil(size.height);
  if (frame.pixelWidth <= 0 || frame.pixelHeight <= 0) {
    return NO;
  }
  frame.background = COTRGB([theme backgroundColor]);
  COTTerminalSnapshot *snapshot = [_session currentSnapshot];
  if (snapshot == nil) {
    return YES;  // just the background
  }
  [self noteDrawnSnapshot:snapshot];
  NSEdgeInsets insets = [theme contentInsets];
  CGFloat lineHeight = _lineHeight > 0 ? _lineHeight : [font ascender] - [font descender] + [theme lineSpacing];
  CGFloat cellWidth = _cellWidth > 0 ? _cellWidth : [@"M" sizeWithAttributes:_textAttributes].width;
  frame.originX = (float)insets.left;
  frame.originY = (float)insets.top;
  frame.cellWidth = (float)cellWidth;
  frame.cellHeight = (float)lineHeight;
  frame.baseline = (float)([font ascender] + [theme lineSpacing]);  // where Cairo's drawAtPoint: puts it
  frame.background = COTRGB([theme backgroundColor]);
  const std::vector<std::vector<cot::TerminalCell>> &rows = snapshot->cells;
  frame.rows = (int)rows.size();
  frame.columns = 0;
  for (const auto &row : rows) frame.columns = std::max(frame.columns, (int)row.size());
  frame.cells.resize((std::size_t)frame.rows * frame.columns);

  NSInteger selStartRow = 0, selStartCol = 0, selEndRow = 0, selEndCol = 0;
  const BOOL drawSelection = _hasSelection && [self selectionMatchesSnapshot:snapshot];  // not over text that moved there
  if (drawSelection) {
    [self normalizedSelectionStartRow:&selStartRow startColumn:&selStartCol endRow:&selEndRow endColumn:&selEndCol];
  }
  std::uint32_t selection = COTRGB([theme selectionColor]);
  // The palette resolved once per colour, not per cell: NSColor conversions are the slow part of building a frame.
  std::unordered_map<std::uint64_t, std::uint32_t> resolved;
  auto resolve = [&](const cot::TerminalColor &c, BOOL foreground) -> std::uint32_t {
    if (c.kind == cot::TerminalColor::Kind::RGB) {
      return ((std::uint32_t)c.red << 16) | ((std::uint32_t)c.green << 8) | (std::uint32_t)c.blue;
    }
    std::uint64_t key = ((std::uint64_t)(int)c.kind << 40) | ((std::uint64_t)(c.index + 1) << 8) | (foreground ? 1 : 0);
    auto found = resolved.find(key);
    if (found != resolved.end()) return found->second;
    std::uint32_t rgb = COTRGB(COTColorFromTerminalColor(c, theme, foreground));
    resolved.emplace(key, rgb);
    return rgb;
  };
  auto blend = [](std::uint32_t a, std::uint32_t b) -> std::uint32_t {  // halfway, for SGR 2 (dim)
    return (((((a >> 16) & 0xFF) + ((b >> 16) & 0xFF)) / 2) << 16) | (((((a >> 8) & 0xFF) + ((b >> 8) & 0xFF)) / 2) << 8) |
           (((a & 0xFF) + (b & 0xFF)) / 2);
  };
  for (int r = 0; r < frame.rows; r++) {
    const std::vector<cot::TerminalCell> &row = rows[(std::size_t)r];
    for (int c = 0; c < (int)row.size(); c++) {
      const cot::TerminalCell &cell = row[(std::size_t)c];
      cot::GLCell &out = frame.cells[(std::size_t)r * frame.columns + c];
      if (cell.continuation) {
        out.width = 0;
        continue;
      }
      out.width = (std::uint8_t)std::max(1, cell.width);
      std::uint32_t fg = resolve(cell.attributes.foreground, YES);
      std::uint32_t bg = resolve(cell.attributes.background, NO);
      BOOL defaultBackground = cell.attributes.background.kind == cot::TerminalColor::Kind::Default;
      if (cell.attributes.inverse) {
        std::swap(fg, bg);
        defaultBackground = NO;
      }
      if (cell.attributes.dim) fg = blend(fg, defaultBackground ? frame.background : bg);
      BOOL inSelection = NO;
      if (drawSelection) {
        NSInteger first = (r == selStartRow) ? selStartCol : 0;
        NSInteger last = (r == selEndRow) ? selEndCol : (NSInteger)row.size();
        inSelection = r >= selStartRow && r <= selEndRow && c >= first && c < last;
      }
      out.foreground = fg;
      out.background = inSelection ? selection : bg;
      out.drawBackground = inSelection || !defaultBackground;
      out.bold = cell.attributes.bold;
      out.italic = cell.attributes.italic;
      out.underline = cell.attributes.underline || (_hoveredLink != nil && COTSpanHasCell(_hoverSpan, r, c));
      out.strike = cell.attributes.strike && !cell.attributes.hidden;
      if (!cell.attributes.hidden && !cell.text.empty() && cell.text != " ") {
        if ((unsigned char)cell.text[0] >= 0x80) {
          NSString *text = [[[NSString alloc] initWithBytes:cell.text.data() length:cell.text.size()
                                                   encoding:NSUTF8StringEncoding] autorelease];
          NSString *drawable = COTDrawableCellText(text ?: @" ");
          out.text = std::string([drawable UTF8String] ?: " ");
          // The renderer picks a colour emoji font for U+FE0F: keep it, and add it to characters that are emoji by
          // default (U+2705 ✅) so they're drawn in colour too, not from a monochrome symbol font.
          UTF32Char first = [drawable length] > 0 ? [drawable characterAtIndex:0] : 0;
          if (first >= 0xD800 && first <= 0xDBFF && [drawable length] > 1) {
            first = 0x10000 + ((first - 0xD800) << 10) + ([drawable characterAtIndex:1] - 0xDC00);
          }
          if (cell.text.find("\xEF\xB8\x8F") != std::string::npos || COTIsDefaultEmoji(first)) out.text += "\xEF\xB8\x8F";
        } else {
          out.text = cell.text;
        }
      }
    }
  }
  if (snapshot->viewportOffset == 0 && [[self window] firstResponder] == self && snapshot->cursorVisible) {
    COTTerminalCursorStyle style = [theme cursorStyle];
    frame.cursorStyle = style == COTTerminalCursorStyleBeam        ? cot::GLCursorStyle::Beam
                        : style == COTTerminalCursorStyleUnderline ? cot::GLCursorStyle::Underline
                                                                   : cot::GLCursorStyle::Block;
    frame.cursorColumn = (int)snapshot->cursorColumn;
    frame.cursorRow = (int)snapshot->cursorRow;
    frame.cursorColour = COTRGB([theme cursorColor]);
    frame.cursorTextColour = frame.background;
  }
  return YES;
}

// The image the renderer reads a frame back into, kept between frames of the same size.
- (NSBitmapImageRep *)glImageForFrame:(const cot::GLFrame &)frame {
  if (_glImage == nil || [_glImage pixelsWide] != frame.pixelWidth || [_glImage pixelsHigh] != frame.pixelHeight) {
    [_glImage release];
    _glImage = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:frame.pixelWidth pixelsHigh:frame.pixelHeight
                                                    bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                   colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:frame.pixelWidth * 4
                                                     bitsPerPixel:32];
  }
  return _glImage;
}

// OpenGL in drawRect:. Straight into the window when it can (the surface draws; this draws nothing), else the frame
// rendered off screen and drawn as an image. NO when OpenGL isn't wanted or can't start (no OpenGL 3.3 with
// framebuffers, or a build without it): drawRect: then draws with Cairo.
- (BOOL)drawWithOpenGL {
  if (_glUnavailable || ![self wantsOpenGL]) {
    if (_glSurface != nil) [self performSelector:@selector(detachGLSurface) withObject:nil afterDelay:0];
    return NO;
  }
  if ([self wantsGLSurface]) {
    if (_glSurface == nil) {
      // Not from inside drawing: added next time round the run loop. Cairo draws this once.
      [self performSelector:@selector(attachGLSurface) withObject:nil afterDelay:0];
      return NO;
    }
    return YES;
  }
  if (_glSurface != nil) {
    [self performSelector:@selector(detachGLSurface) withObject:nil afterDelay:0];
    return NO;
  }
  if (![self prepareGLRendererInContext:NULL]) {
    return NO;
  }
  NSRect bounds = [self bounds];
  cot::GLFrame frame;
  if (![self buildGLFrame:&frame size:bounds.size]) {
    return YES;
  }
  [self glImageForFrame:frame];
  std::string error;
  if (!_glRenderer->render(frame, [_glImage bitmapData], &error)) {
    fprintf(stderr, "[CocoaTerminal] OpenGL renderer failed, drawing with Cairo: %s\n", error.c_str());
    _glUnavailable = YES;
    return NO;
  }
  NSTimeInterval blitStart = [NSDate timeIntervalSinceReferenceDate];
  [_glImage drawInRect:bounds];
  if (_perfLoggingEnabled) {
    const cot::GLTiming &t = _glRenderer->lastTiming();
    fprintf(stderr, "[CocoaTerminal gl] prepare %.2f ms (%zu new glyphs, %zu in atlas), draw %.2f ms, readback %.2f ms, image %.2f ms\n",
            t.prepare, t.glyphsRasterised, t.atlasGlyphs, t.draw, t.readback,
            ([NSDate timeIntervalSinceReferenceDate] - blitStart) * 1000);
  }
  return YES;
}
@end
