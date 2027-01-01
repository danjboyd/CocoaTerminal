// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// COTTerminalView's keyboard and mouse: keys to the bytes a terminal sends, shortcuts (clipboard, scrollback, zoom),
// mouse reporting and local selection by mouse, and where the input method puts its composition window.

#import "COTTerminalViewInternal.h"
#include "COTKeyEncoding.h"

#if defined(_WIN32)
#include <imm.h>  // placing the input method's composition window
#endif

void COTTerminalViewInputPart(void) {}

// The function key's bytes (COTKeyEncoding.h), with the event's Shift, Alt and Ctrl as xterm's modifier parameter.
// Off Apple, GNUstep commonly reports the physical Ctrl key as Command, so Command counts as Ctrl there.
static_assert(NSUpArrowFunctionKey == 0xF700 && NSLeftArrowFunctionKey == 0xF702 && NSF1FunctionKey == 0xF704 &&
                  NSF10FunctionKey == 0xF70D && NSHomeFunctionKey == 0xF729 && NSPageUpFunctionKey == 0xF72C &&
                  NSDeleteCharFunctionKey == 0xF73E && NSMenuFunctionKey == 0xF735,
              "COTKeyEncoding.h uses AppKit's function-key characters by value");
static NSString *COTSequenceForFunctionKey(unichar key, NSUInteger flags) {
  unsigned modifiers = 0;
  if (flags & NSEventModifierFlagShift) modifiers |= cot::KeyShift;
  if (flags & NSEventModifierFlagOption) modifiers |= cot::KeyAlt;
  if (flags & NSEventModifierFlagControl) modifiers |= cot::KeyControl;
#if !defined(__APPLE__)
  if (flags & NSEventModifierFlagCommand) modifiers |= cot::KeyControl;
#endif
  std::string bytes = cot::FunctionKeySequence(key, modifiers);
  return bytes.empty() ? nil : [NSString stringWithUTF8String:bytes.c_str()];
}

// Text typed with AltGr: Windows reports AltGr as Ctrl+Alt, so a European layout's @, €, { or ä arrives with both,
// and must be typed, not turned into a control byte. The layout made a printable character that isn't the key's
// own (unmodified) one.
static BOOL COTIsAltGrText(NSEvent *event) {
  NSUInteger flags = [event modifierFlags];
  if (!(flags & NSAlternateKeyMask) || !(flags & (NSControlKeyMask | NSCommandKeyMask))) {
    return NO;
  }
  NSString *characters = [event characters];
  NSString *base = [event charactersIgnoringModifiers];
  if ([characters length] == 0) {
    return NO;
  }
  unichar first = [characters characterAtIndex:0];
  if (first < 0x20 || first == 0x7f || (first >= 0xF700 && first <= 0xF8FF)) {
    return NO;  // a control character, or a function key
  }
  return ![characters isEqualToString:base] && ![[characters lowercaseString] isEqualToString:[base lowercaseString]];
}

// Shift+Tab, however the backend reports it: Tab with Shift, or the back-tab character as the key itself (not as the
// control character Ctrl+Y also makes, whose key is "y").
static BOOL COTIsBackTab(NSEvent *event) {
  NSString *base = [event charactersIgnoringModifiers];
  unichar key = [base length] > 0 ? [base characterAtIndex:0] : 0;
  if (key == NSBackTabCharacter) {
    return YES;
  }
  return key == NSTabCharacter && ([event modifierFlags] & NSShiftKeyMask) != 0;
}

// The key as macOS numbers it. On macOS that's the event's keyCode. GNUstep's keyCode is the X11 keycode, which collides
// with these (X 51 is backslash/bar, so "|" sent Backspace; 24/27/29 are q/r/y, so Ctrl+Q/R/Y zoomed), so there the
// function-key character stands in, and any other key has no code.
static unsigned short COTMacKeyCode(NSEvent *event) {
#if defined(__APPLE__)
  return [event keyCode];
#else
  NSString *base = [event charactersIgnoringModifiers];
  unichar c = [base length] > 0 ? [base characterAtIndex:0] : 0;
  switch (c) {
  case NSLeftArrowFunctionKey: return 123;
  case NSRightArrowFunctionKey: return 124;
  case NSDownArrowFunctionKey: return 125;
  case NSUpArrowFunctionKey: return 126;
  case NSHomeFunctionKey: return 115;
  case NSEndFunctionKey: return 119;
  case NSPageUpFunctionKey: return 116;
  case NSPageDownFunctionKey: return 121;
  case NSDeleteFunctionKey: return 117;
  default: return 0xFFFF;
  }
#endif
}

// The zoom key Ctrl (or Cmd) with +, =, - or 0 is: 1 bigger, -1 smaller, 2 back to the theme's size, 0 not a zoom key.
// It's read from the key's unmodified character, since the character a layout makes with Ctrl can be a control byte:
// a German keyboard's + is where a US ] is, so Ctrl++ arrives as 0x1d. Ctrl+Shift+- stays Ctrl+_ (0x1f, readline's
// undo), and AltGr text is typed, not a zoom (AltGr+0 is } on a German layout).
static int COTZoomKeyDirection(NSEvent *event) {
  NSUInteger flags = [event modifierFlags];
  if ((flags & (NSEventModifierFlagControl | NSEventModifierFlagCommand)) == 0 || COTIsAltGrText(event)) {
    return 0;
  }
  NSString *characters = [event characters];
  NSString *charactersIgnoringModifiers = [event charactersIgnoringModifiers];
  unichar character = [characters length] > 0 ? [characters characterAtIndex:0] : 0;
  unichar baseCharacter = [charactersIgnoringModifiers length] > 0 ? [charactersIgnoringModifiers characterAtIndex:0] : 0;
  unsigned short keyCode = COTMacKeyCode(event);
  BOOL shift = (flags & NSEventModifierFlagShift) != 0;

  if (character == '+' || baseCharacter == '+' || character == '=' || baseCharacter == '=' ||
      keyCode == 24 || keyCode == 69) {
    return 1;
  }
  if ((character == '-' || baseCharacter == '-' || keyCode == 27 || keyCode == 78) && !(shift && keyCode != 78)) {
    return -1;
  }
  if (character == '0' || baseCharacter == '0' || keyCode == 29 || keyCode == 82) {
    return 2;
  }
  return 0;
}

// Whether the host's menu may see this key. GNUstep's NSMenu matches a key equivalent on the unmodified character and
// ignores Shift for anything but letters, arrows and function keys, so a "-" item (Smaller) would take Ctrl+Shift+-,
// which is Ctrl+_ (readline's and PSReadLine's undo). With Shift on a key that isn't a letter, the menu can't tell, so
// it doesn't get the key, unless it's a zoom key (Ctrl+Shift+= is Ctrl++ on a US keyboard). macOS matches the shifted
// character, so there the menu always may.
#if !defined(__APPLE__)
static BOOL COTMenuHasShiftedItem(NSMenu *menu, NSString *key) {
  if (menu == nil || [key length] == 0) return NO;
  for (NSMenuItem *item in [menu itemArray]) {
    if ([item hasSubmenu]) {
      if (COTMenuHasShiftedItem([item submenu], key)) return YES;
    } else if ([[item keyEquivalent] isEqualToString:key] &&
               ([item keyEquivalentModifierMask] & NSEventModifierFlagShift) != 0) {
      return YES;
    }
  }
  return NO;
}
#endif

static BOOL COTMenuMaySeeKey(NSEvent *event) {
#if defined(__APPLE__)
  (void)event;
  return YES;
#else
  NSUInteger flags = [event modifierFlags];
  if ((flags & NSEventModifierFlagShift) == 0 ||
      (flags & (NSEventModifierFlagControl | NSEventModifierFlagCommand)) == 0 || COTZoomKeyDirection(event) != 0) {
    return YES;
  }
  NSString *base = [event charactersIgnoringModifiers];
  unichar c = [base length] > 0 ? [base characterAtIndex:0] : 0;
  if (c >= 0xF700 && c <= 0xF8FF) {
    return YES;  // function keys, arrows: NSMenu does check Shift on these
  }
  if ([[NSCharacterSet letterCharacterSet] characterIsMember:c]) {
    return YES;
  }
  // Other shifted characters ("<", "{", "}") reach the menu only when an item asks for exactly that character with
  // Shift: GNUstep's own match ignores Shift on them, so a host's plain item could otherwise take the key.
  return COTMenuHasShiftedItem([NSApp mainMenu], base);
#endif
}

@implementation COTTerminalView (Input)

- (BOOL)performKeyEquivalent:(NSEvent *)event {
  static int debugKeys = -1;
  if (debugKeys < 0) {
    debugKeys = getenv("COTTERMINAL_DEBUG_KEYS") != NULL ? 1 : 0;
  }
  if (debugKeys) {
    NSString *chars = [event charactersIgnoringModifiers] ?: @"";
    fprintf(stderr,
            "[COT performKeyEq] flags=0x%08lx keyCode=%u base='%s' firstResponder=%s\n",
            (unsigned long)[event modifierFlags],
            (unsigned)[event keyCode],
            [chars UTF8String],
            [[self window] firstResponder] == self ? "self" : "other");
    fflush(stderr);
  }

  // Key equivalents go to every view in the window, focused or not. Only the focused terminal may take them: a text
  // field beside a terminal (an embedder's chat box) keeps its Ctrl-V, and in a split only the focused pane pastes.
  if ([[self window] firstResponder] != self) {
    return [super performKeyEquivalent:event];
  }

  COTKeyboardCapturePolicy policy = [[_session configuration] keyboardCapturePolicy];
  if (policy == COTKeyboardCapturePolicyTerminalExclusive) {
    [self keyDown:event];
    return YES;
  }
  // A key the menu mustn't see is claimed here: returning NO would only let NSApplication offer it to the main menu
  // itself, which is how Ctrl+Shift+- still reached View > Smaller (Workforce, GNUstep's -sendEvent:).
  if (!COTMenuMaySeeKey(event)) {
    [self keyDown:event];
    return YES;
  }
  if (policy == COTKeyboardCapturePolicyHostPreferred && [[NSApp mainMenu] performKeyEquivalent:event]) {
    return YES;
  }

  // The zoom keys are the host's first: an app with its own Bigger/Smaller menu items keeps them, on any layout. The
  // view zooms only when the menu doesn't take the key, and never sends it to the program as a control byte.
  if (COTZoomKeyDirection(event) != 0) {
    if (policy != COTKeyboardCapturePolicyHostPreferred && [[NSApp mainMenu] performKeyEquivalent:event]) {
      return YES;
    }
    if ([self handleZoomShortcut:event]) {
      return YES;
    }
  }

  if ([self handleControlClipboardKey:event]) {
    return YES;
  }
  if ([self sendTerminalControlBytesForEvent:event debug:debugKeys]) {
    return YES;
  }

  // Clipboard shortcuts wired without a menubar (Alacritty-style). Require
  // Cmd+Shift so we never collide with terminal-control Ctrl+letter byte
  // translation in keyDown:.
  NSUInteger flags = [event modifierFlags];
  if ((flags & NSEventModifierFlagCommand) && (flags & NSEventModifierFlagShift)) {
    NSString *base = [[event charactersIgnoringModifiers] lowercaseString];
    if ([base isEqualToString:@"c"]) {
      [self copySelection];
      return YES;
    }
    if ([base isEqualToString:@"v"]) {
      [self pasteFromClipboard];
      return YES;
    }
    if ([base isEqualToString:@"a"]) {
      [self selectAll];
      return YES;
    }
    if ([base isEqualToString:@"f"]) {
      [self showFindBar];
      return YES;
    }
  }

  return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
  static int debugKeys = -1;
  if (debugKeys < 0) {
    debugKeys = getenv("COTTERMINAL_DEBUG_KEYS") != NULL ? 1 : 0;
  }
  if (debugKeys) {
    NSString *chars = [event characters] ?: @"";
    NSString *baseChars = [event charactersIgnoringModifiers] ?: @"";
    NSMutableString *charsHex = [NSMutableString string];
    for (NSUInteger i = 0; i < [chars length]; ++i) {
      [charsHex appendFormat:@"%02x ", (unsigned int)[chars characterAtIndex:i]];
    }
    NSMutableString *baseHex = [NSMutableString string];
    for (NSUInteger i = 0; i < [baseChars length]; ++i) {
      [baseHex appendFormat:@"%02x ", (unsigned int)[baseChars characterAtIndex:i]];
    }
    fprintf(stderr,
            "[COT keyDown] flags=0x%08lx keyCode=%u chars='%s' (%s) base='%s' (%s)\n",
            (unsigned long)[event modifierFlags],
            (unsigned)[event keyCode],
            [chars UTF8String],
            [charsHex UTF8String],
            [baseChars UTF8String],
            [baseHex UTF8String]);
    fflush(stderr);
  }

  BOOL shortcuts = [[_session configuration] keyboardCapturePolicy] != COTKeyboardCapturePolicyTerminalExclusive;
  if (shortcuts && [self handleControlClipboardKey:event]) {
    if (debugKeys) { fprintf(stderr, "[COT keyDown]   -> consumed by Ctrl+C/V clipboard key\n"); fflush(stderr); }
    return;
  }
  if (shortcuts && [self handleClipboardShortcut:event]) {
    if (debugKeys) { fprintf(stderr, "[COT keyDown]   -> consumed by clipboard shortcut\n"); fflush(stderr); }
    return;
  }
  if (shortcuts && [self handleZoomShortcut:event]) {
    if (debugKeys) { fprintf(stderr, "[COT keyDown]   -> consumed by zoom shortcut\n"); fflush(stderr); }
    return;
  }
  if (shortcuts && [self handleScrollbackShortcut:event]) {
    if (debugKeys) { fprintf(stderr, "[COT keyDown]   -> consumed by scrollback shortcut\n"); fflush(stderr); }
    return;
  }
  if (_hasSelection) {
    [self clearSelection];
  }

  NSString *characters = [event characters];
  NSString *baseCharacters = [event charactersIgnoringModifiers];
  NSString *sequence = nil;
  if ([baseCharacters length] > 0) {
    sequence = COTSequenceForFunctionKey([baseCharacters characterAtIndex:0], [event modifierFlags]);
  }
  if (sequence == nil && [characters length] > 0) {
    sequence = COTSequenceForFunctionKey([characters characterAtIndex:0], [event modifierFlags]);
  }
  if (sequence == nil && COTIsBackTab(event)) {
    sequence = @"\033[Z";
  }
  switch (COTMacKeyCode(event)) {
  case 123:
    if (sequence == nil) { sequence = @"\033[D"; }
    break;
  case 124:
    if (sequence == nil) { sequence = @"\033[C"; }
    break;
  case 125:
    if (sequence == nil) { sequence = @"\033[B"; }
    break;
  case 126:
    if (sequence == nil) { sequence = @"\033[A"; }
    break;
  case 115:
    if (sequence == nil) { sequence = @"\033[H"; }
    break;
  case 119:
    if (sequence == nil) { sequence = @"\033[F"; }
    break;
  case 116:
    if (sequence == nil) { sequence = @"\033[5~"; }
    break;
  case 121:
    if (sequence == nil) { sequence = @"\033[6~"; }
    break;
  case 51:
    if (sequence == nil) { sequence = @"\177"; }
    break;
  case 117:
    if (sequence == nil) { sequence = @"\033[3~"; }
    break;
  default:
    break;
  }

  if (sequence != nil) {
    NSData *data = [sequence dataUsingEncoding:NSUTF8StringEncoding];
    [_session sendInput:data];
    return;
  }

  if ([characters length] == 0) {
    [super keyDown:event];
    return;
  }

  // Treat Cmd as Ctrl-equivalent for terminal control bytes. On GNUstep on Linux,
  // the physical Ctrl key is commonly mapped to NSEventModifierFlagCommand; on macOS it maps
  // to NSEventModifierFlagControl. Either way, bare modifier+letter (no Shift) means a
  // terminal control byte. Shift-modified variants are reserved for app shortcuts.
  if ([self sendTerminalControlBytesForEvent:event debug:debugKeys]) {
    return;
  }

  NSUInteger flags = [event modifierFlags];
  BOOL hasCtrl = (flags & NSEventModifierFlagControl) != 0;
  BOOL hasCmd = (flags & NSEventModifierFlagCommand) != 0;
  BOOL hasAlt = (flags & NSEventModifierFlagOption) != 0;

  if (hasAlt && !hasCmd && !hasCtrl && [characters length] > 0) {
    NSMutableData *data = [NSMutableData dataWithCapacity:1 + [characters length]];
    unsigned char esc = 0x1b;
    [data appendBytes:&esc length:1];
    [data appendData:[characters dataUsingEncoding:NSUTF8StringEncoding]];
    [_session sendInput:data];
    return;
  }

  NSData *data = [characters dataUsingEncoding:NSUTF8StringEncoding];
  [_session sendInput:data];
  if (debugKeys) {
    fprintf(stderr, "[COT keyDown]   -> sent %lu byte(s) as-is to PTY\n", (unsigned long)[data length]);
    fflush(stderr);
  }
}

- (void)mouseDown:(NSEvent *)event {
  [[self window] makeFirstResponder:self];
  // Ctrl-click (Cmd-click on a Mac; GNUstep often reports the Ctrl key as Command) opens a link, even in a program
  // that takes the mouse.
  if ([event modifierFlags] & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) {
    NSURL *link = [self linkForEvent:event];
    if (link != nil) {
      [self openLink:link];
      return;
    }
  }
  BOOL shift = ([event modifierFlags] & NSEventModifierFlagShift) != 0;
  BOOL hadSelection = _hasSelection;
  _hasSelection = NO;
  if ([_session isMouseReportingEnabled] && !shift) {
    _selectingLocally = NO;
    _activeMouseButton = 0;
    if (hadSelection) {
      [self setNeedsDisplay:YES];
    }
    [self sendMouseReportForEvent:event button:0 pressed:YES];
    return;
  }
  // The rows under the mouse are those of the snapshot last drawn; a newer one can already have other text on them.
  // Nothing drawn yet: no selection starts (it couldn't be checked against what the user saw).
  if (_drawnSnapshot == nil) {
    _selectingLocally = NO;
    if (hadSelection) {
      [self setNeedsDisplay:YES];
    }
    return;
  }
  _selectingLocally = YES;
  [self beginSelectionOnSnapshot:_drawnSnapshot];
  NSInteger row = 0;
  NSInteger column = 0;
  [self cellCoordinatesForEvent:event row:&row column:&column];
  _selectionAnchorRow = row;
  _selectionAnchorColumn = column;
  _selectionCurrentRow = row;
  _selectionCurrentColumn = column;
  [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)event {
  if (_selectingLocally) {
    // Output that moved the selected text since the drag began ends the drag and drops the selection, rather than
    // extending it over the text that's there now.
    if (![self selectionMatchesSnapshot:_drawnSnapshot]) {
      [self clearSelection];
      return;
    }
    NSInteger row = 0;
    NSInteger column = 0;
    [self cellCoordinatesForEvent:event row:&row column:&column];
    _selectionCurrentRow = row;
    _selectionCurrentColumn = column;
    _hasSelection = (_selectionAnchorRow != _selectionCurrentRow ||
                     _selectionAnchorColumn != _selectionCurrentColumn);
    _selectionMoveCeiling = _drawnSnapshot->moveCount;  // the rows now covered are as the user sees them
    [self setNeedsDisplay:YES];
    return;
  }
  if (![_session isMouseButtonMotionReportingEnabled] && ![_session isMouseAnyMotionReportingEnabled]) {
    return;
  }
  int button = _activeMouseButton >= 0 ? _activeMouseButton : 0;
  [self sendMouseReportForEvent:event button:(button + 32) pressed:YES];
}

- (void)mouseUp:(NSEvent *)event {
  if (_selectingLocally) {
    _selectingLocally = NO;
    return;
  }
  if (![_session isMouseReportingEnabled]) {
    return;
  }
  int button = _activeMouseButton >= 0 ? _activeMouseButton : 0;
  [self sendMouseReportForEvent:event button:button pressed:NO];
  _activeMouseButton = -1;
}

- (void)cellCoordinatesForEvent:(NSEvent *)event row:(NSInteger *)outRow column:(NSInteger *)outColumn {
  COTTerminalTheme *theme = [[_session configuration] theme];
  CGFloat cellWidth = _cellWidth > 0 ? _cellWidth : MAX([@"M" sizeWithAttributes:_textAttributes].width, 1.0);
  CGFloat lineHeight = _lineHeight > 0 ? _lineHeight : MAX([[theme font] ascender] - [[theme font] descender] + [theme lineSpacing], 1.0);
  NSEdgeInsets insets = [theme contentInsets];
  NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
  CGFloat x = point.x - insets.left;
  CGFloat yFromTop = NSMaxY([self bounds]) - insets.top - point.y;
  NSInteger column = (NSInteger)floor(x / cellWidth);
  NSInteger row = (NSInteger)floor(yFromTop / lineHeight);
  if (column < 0) column = 0;
  if (row < 0) row = 0;
  if (column > (NSInteger)[_session columns]) column = (NSInteger)[_session columns];
  if (row > (NSInteger)[_session rows] - 1) row = (NSInteger)[_session rows] - 1;
  if (outRow) *outRow = row;
  if (outColumn) *outColumn = column;
}

- (void)scrollWheel:(NSEvent *)event {
  if ([_session isMouseReportingEnabled]) {
    int button = [event deltaY] > 0 ? 64 : 65;
    [self sendMouseReportForEvent:event button:button pressed:YES];
    return;
  }
  CGFloat dy = [event deltaY];
  if (dy == 0.0) {
    return;
  }
  NSInteger lines = (NSInteger)(dy > 0 ? ceil(dy * 3.0) : floor(dy * 3.0));
  if (lines == 0) {
    lines = dy > 0 ? 1 : -1;
  }
  [_session adjustViewportOffset:lines];
}

- (void)sendMouseReportForEvent:(NSEvent *)event button:(int)button pressed:(BOOL)pressed {
  if (![[_session visibleLines] count]) {
    return;
  }
  COTTerminalTheme *theme = [[_session configuration] theme];
  CGFloat cellWidth = _cellWidth > 0 ? _cellWidth : MAX([@"M" sizeWithAttributes:_textAttributes].width, 1.0);
  CGFloat lineHeight = _lineHeight > 0 ? _lineHeight : MAX([[theme font] ascender] - [[theme font] descender] + [theme lineSpacing], 1.0);
  NSEdgeInsets insets = [theme contentInsets];
  NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
  int column = MAX(1, MIN((int)[_session columns], (int)((point.x - insets.left) / cellWidth) + 1));
  int row = MAX(1, MIN((int)[_session rows], (int)((NSMaxY([self bounds]) - insets.top - point.y) / lineHeight) + 1));
  NSString *report = [NSString stringWithFormat:@"\033[<%d;%d;%d%c", button, column, row, pressed ? 'M' : 'm'];
  // A report, not typing: it leaves a scrolled-up view where it is, as xterm does.
  (void)[_session trySendInput:[report dataUsingEncoding:NSUTF8StringEncoding]];
}

- (BOOL)sendTerminalControlBytesForEvent:(NSEvent *)event debug:(BOOL)debugKeys {
  NSString *characters = [event characters];
  NSUInteger flags = [event modifierFlags];
  BOOL hasCtrl = (flags & NSEventModifierFlagControl) != 0;
  BOOL hasCmd = (flags & NSEventModifierFlagCommand) != 0;
  BOOL hasShift = (flags & NSEventModifierFlagShift) != 0;
  BOOL hasAlt = (flags & NSEventModifierFlagOption) != 0;

  if (!(hasCtrl || hasCmd) || hasShift || [characters length] == 0) {
    return NO;
  }
  if (COTIsAltGrText(event)) {
    return NO;  // text from the layout's AltGr level (Windows reports AltGr as Ctrl+Alt): typed as it is
  }

  unichar first = [characters characterAtIndex:0];
  if (first >= 0x01 && first <= 0x1f) {
    unsigned char control = (unsigned char)first;
    [_session sendInput:[NSData dataWithBytes:&control length:1]];
    if (debugKeys) {
      fprintf(stderr, "[COT key]   -> sent existing control byte 0x%02x\n", control);
      fflush(stderr);
    }
    return YES;
  }

  NSString *base = [event charactersIgnoringModifiers];
  unichar effective = [base length] > 0 ? [base characterAtIndex:0] : first;
  unsigned char control = 0;
  BOOL translated = NO;
  if (effective >= 'a' && effective <= 'z') {
    control = (unsigned char)(effective - 'a' + 1);
    translated = YES;
  } else if (effective >= 'A' && effective <= 'Z') {
    control = (unsigned char)(effective - 'A' + 1);
    translated = YES;
  } else if (effective == ' ' || effective == '2' || effective == '@') {
    control = 0x00;
    translated = YES;
  } else if (effective == '[' || effective == '3') {
    control = 0x1b;
    translated = YES;
  } else if (effective == '\\' || effective == '4') {
    control = 0x1c;
    translated = YES;
  } else if (effective == ']' || effective == '5') {
    control = 0x1d;
    translated = YES;
  } else if (effective == '^' || effective == '6') {
    control = 0x1e;
    translated = YES;
  } else if (effective == '_' || effective == '7' || effective == '/' || effective == '?') {
    control = 0x1f;
    translated = YES;
  }

  if (!translated) {
    return NO;
  }

  if (hasAlt) {
    unsigned char esc = 0x1b;
    [_session sendInput:[NSData dataWithBytes:&esc length:1]];
  }
  [_session sendInput:[NSData dataWithBytes:&control length:1]];
  if (debugKeys) {
    fprintf(stderr, "[COT key]   -> translated to control byte 0x%02x\n", control);
    fflush(stderr);
  }
  return YES;
}

// The opt-in Windows Terminal keys (controlVPastes, controlCCopiesSelection): plain Ctrl+V and Ctrl+C, no Shift or Alt.
// GNUstep often reports the physical Ctrl key as Command, so either counts, as for control bytes. The callers skip it
// under TerminalExclusive.
- (BOOL)handleControlClipboardKey:(NSEvent *)event {
  COTTerminalConfiguration *configuration = [_session configuration];
  if (![configuration controlVPastes] && ![configuration controlCCopiesSelection]) {
    return NO;
  }
  NSUInteger flags = [event modifierFlags];
  if (!(flags & (NSEventModifierFlagControl | NSEventModifierFlagCommand)) ||
      (flags & (NSEventModifierFlagShift | NSEventModifierFlagOption))) {
    return NO;
  }
  NSString *base = [[event charactersIgnoringModifiers] lowercaseString];
  if ([configuration controlVPastes] && [base isEqualToString:@"v"]) {
    [self pasteFromClipboard];
    return YES;
  }
  if ([configuration controlCCopiesSelection] && [base isEqualToString:@"c"] && _hasSelection) {
    [self copySelection];
    [self clearSelection];
    return YES;
  }
  return NO;  // Ctrl+C with nothing selected: ^C, as always
}

- (BOOL)handleClipboardShortcut:(NSEvent *)event {
  NSUInteger flags = [event modifierFlags];
  BOOL hasCmd = (flags & NSEventModifierFlagCommand) != 0;
  BOOL hasShift = (flags & NSEventModifierFlagShift) != 0;
  // Require Cmd+Shift so we never collide with terminal-control Ctrl+letter
  // (on GNUstep the physical Ctrl key often delivers NSEventModifierFlagCommand, so bare
  // Cmd+letter must remain available as a terminal control byte).
  if (!hasCmd || !hasShift) {
    return NO;
  }
  NSString *chars = [[event charactersIgnoringModifiers] lowercaseString];
  if ([chars isEqualToString:@"c"]) {
    [self copySelection];
    return YES;
  }
  if ([chars isEqualToString:@"v"]) {
    [self pasteFromClipboard];
    return YES;
  }
  if ([chars isEqualToString:@"a"]) {
    [self selectAll];
    return YES;
  }
  if ([chars isEqualToString:@"f"]) {
    [self showFindBar];
    return YES;
  }
  return NO;
}

- (BOOL)handleScrollbackShortcut:(NSEvent *)event {
  NSUInteger flags = [event modifierFlags];
  BOOL hasCmd = (flags & NSEventModifierFlagCommand) != 0;
  BOOL hasShift = (flags & NSEventModifierFlagShift) != 0;
  if (!hasCmd && !hasShift) {
    return NO;
  }
  NSInteger pageStep = MAX((NSInteger)1, (NSInteger)([_session rows] / 2));
  unsigned short keyCode = COTMacKeyCode(event);
  // Cmd/Ctrl+Shift+Up and Down: to the previous or next prompt (shell integration).
  if (hasCmd && hasShift && (keyCode == 126 || keyCode == 125)) {
    if (keyCode == 126) {
      [self scrollToPreviousPrompt];
    } else {
      [self scrollToNextPrompt];
    }
    return YES;
  }
  if (hasCmd) {
    switch (keyCode) {
    case 126:
      [_session adjustViewportOffset:pageStep];
      return YES;
    case 125:
      [_session adjustViewportOffset:-pageStep];
      return YES;
    case 115:
      [_session setViewportOffset:[_session maxViewportOffset]];
      return YES;
    case 119:
      [_session scrollToBottom];
      return YES;
    default:
      break;
    }
  }
  if (hasShift) {
    if (keyCode == 116) {
      [_session adjustViewportOffset:pageStep];
      return YES;
    }
    if (keyCode == 121) {
      [_session adjustViewportOffset:-pageStep];
      return YES;
    }
  }
  return NO;
}

- (BOOL)handleZoomShortcut:(NSEvent *)event {
  switch (COTZoomKeyDirection(event)) {
  case 1:
    [self zoomIn];
    return YES;
  case -1:
    [self zoomOut];
    return YES;
  case 2:
    [self resetZoom];
    return YES;
  default:
    return NO;
  }
}

- (void)updateInputMethodPosition {
  [self updateInputMethodPositionWithSnapshot:[_session currentSnapshot]];
}

// Where an input method shows what's being composed (Chinese, Japanese, Korean...): at the terminal's cursor. GNUstep's
// Windows back end commits IME text as key events but never places the composition window, so the IME put it at its
// default place, away from the text. Only while the view has the focus.
- (void)updateInputMethodPositionWithSnapshot:(COTTerminalSnapshot *)snapshot {
#if defined(_WIN32)
  NSWindow *window = [self window];
  if (snapshot == nil || window == nil || [window firstResponder] != self) {
    return;
  }
  HWND hwnd = (HWND)(intptr_t)[window windowNumber];
  HIMC context = hwnd != NULL ? ImmGetContext(hwnd) : NULL;
  if (context == NULL) {
    return;
  }
  COTTerminalTheme *theme = [[_session configuration] theme];
  NSFont *font = [theme font];
  CGFloat lineHeight = _lineHeight > 0 ? _lineHeight : [font ascender] - [font descender] + [theme lineSpacing];
  CGFloat cellWidth = _cellWidth > 0 ? _cellWidth : [@"M" sizeWithAttributes:_textAttributes].width;
  NSEdgeInsets insets = [theme contentInsets];
  // The cursor cell's top left, in the view, then the window, then the screen (GNUstep's: y up from the bottom of the
  // primary screen), then Windows' screen (y down from its top) and the window's client area.
  NSPoint topLeft = NSMakePoint(insets.left + (CGFloat)snapshot->cursorColumn * cellWidth,
                                NSMaxY([self bounds]) - insets.top - (CGFloat)snapshot->cursorRow * lineHeight);
  NSPoint inWindow = [self convertPoint:topLeft toView:nil];
  NSPoint onScreen = [window convertBaseToScreen:inWindow];
  POINT point;
  point.x = (LONG)lround(onScreen.x);
  point.y = (LONG)lround((CGFloat)GetSystemMetrics(SM_CYSCREEN) - onScreen.y);
  ScreenToClient(hwnd, &point);
  COMPOSITIONFORM composition;
  composition.dwStyle = CFS_POINT;
  composition.ptCurrentPos = point;
  ImmSetCompositionWindow(context, &composition);
  CANDIDATEFORM candidates;  // the list of choices below the line being composed
  candidates.dwIndex = 0;
  candidates.dwStyle = CFS_CANDIDATEPOS;
  candidates.ptCurrentPos.x = point.x;
  candidates.ptCurrentPos.y = point.y + (LONG)lround(lineHeight);
  ImmSetCandidateWindow(context, &candidates);
  ImmReleaseContext(hwnd, context);
#else
  (void)snapshot;
#endif
}
@end
