// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// What COTTerminalView's source files share: its instance variables, its private methods (each listed under the file
// that defines it), and the helpers more than one of them uses. Not API.

#pragma once

#import <CocoaTerminal/COTTerminalConfiguration.h>
#import <CocoaTerminal/COTTerminalTheme.h>
#import <CocoaTerminal/COTTerminalView.h>

#import "COTAppKitCompat.h"
#import "COTTerminalSessionInternal.h"

#include <math.h>

#include <unordered_map>

#include "COTCairoCells.h"
#include "COTGLRenderer.h"

// Defined in COTTerminalView.mm.
BOOL COTContainsCharacter(NSString *text, unichar c);
NSString *COTDrawableCellText(NSString *text);
BOOL COTIsDefaultEmoji(UTF32Char c);
NSColor *COTColorFromTerminalColor(const cot::TerminalColor &color, COTTerminalTheme *theme, BOOL foreground);

// One per category file, each defined there and referenced from COTTerminalView.mm: the library is static, and a
// linker keeps an archive member only for a symbol something needs, so a category file nothing referenced would be
// left out and its methods missing at run time.
void COTTerminalViewInputPart(void);
void COTTerminalViewSelectionPart(void);
void COTTerminalViewOpenGLPart(void);

// Cells in reading order, from a start up to (not including) an end. Rows are the view's.
typedef struct {
  NSInteger startRow, startColumn, endRow, endColumn;
} COTCellSpan;

static inline BOOL COTSpanHasCell(COTCellSpan span, NSInteger row, NSInteger column) {
  return (row > span.startRow || (row == span.startRow && column >= span.startColumn)) &&
         (row < span.endRow || (row == span.endRow && column < span.endColumn));
}

@interface COTTerminalView () {
  COTTerminalSession *_session;
  NSDictionary *_textAttributes;
  // The theme font's faces for SGR 1 (bold), 3 (italic) and both, indexed by (bold | italic << 1); index 0 is the
  // regular font. A face the family hasn't got, or one with a different advance (it would break the grid), is the
  // regular font.
  NSFont *_styledFonts[4];
  NSMutableDictionary *_fallbackFonts;  // by character: a covering font sized to the cell, or NSNull (see -fallbackFontFor:)
  CGFloat _baseFontSize;
  CGFloat _cellWidth;
  CGFloat _lineHeight;
  int _activeMouseButton;
  BOOL _hasSelection;
  NSInteger _selectionAnchorRow;
  NSInteger _selectionAnchorColumn;
  NSInteger _selectionCurrentRow;
  NSInteger _selectionCurrentColumn;
  BOOL _selectingLocally;
  // The rows are the snapshot's the selection was made on: these say which (its topLineId and screenGeneration). A
  // snapshot that disagrees has other text on those rows; the selection is dropped, not read or drawn.
  std::uint64_t _selectionTopLineId;
  std::uint64_t _selectionScreenGeneration;
  // The snapshot's moveCount when the selection was made (or last extended on a matching snapshot): a selected row
  // stamped above it has had text moved onto it (a scroll region, the alternate screen scrolling).
  std::uint64_t _selectionMoveCeiling;
  // The snapshot last drawn (retained), whose rows are the ones under the mouse. nil until something is drawn.
  COTTerminalSnapshot *_drawnSnapshot;
  BOOL _terminalSizeUpdateScheduled;
  BOOL _screenUpdateScheduled;
  NSTimer *_screenUpdateTimer;  // the scheduled update's (retained); nil when none is
  BOOL _hiddenRecheck;  // the scheduled update only looks whether a hidden view has been shown
  BOOL _pendingFullRedraw;
  NSMutableIndexSet *_pendingDirtyRows;
  // The row the cursor was last painted on (NSNotFound: none). A cursor that leaves a row whose text didn't change
  // must still repaint that row, or its old block stays on screen.
  NSUInteger _paintedCursorRow;
  BOOL _perfLoggingEnabled;
  NSTimeInterval _perfLastLogTime;
  NSUInteger _perfScreenUpdates;
  NSUInteger _perfDrawCalls;
  NSUInteger _perfDirtyRows;
  NSUInteger _perfFullRedraws;
  // The OpenGL renderer, the font it was made for, the context it lives in (NULL: its own, drawing into _glImage),
  // the image, and the NSOpenGLView it draws into when it draws straight to the window.
  cot::GLRenderer *_glRenderer;
  NSString *_glFontKey;
  void *_glRendererContext;
  NSBitmapImageRep *_glImage;
  NSOpenGLView *_glSurface;
  BOOL _glUnavailable;
  // Search: the find bar (nil while hidden), the text last searched for, and where its match was (the line's id, which
  // doesn't change as lines leave a full scrollback; _hasFindMatch NO before the first match).
  NSTextField *_findField;
  NSString *_findText;
  BOOL _hasFindMatch;
  std::uint64_t _findLine;
  NSUInteger _findColumn;
  BOOL _findCaseSensitive;
  // The link under the pointer (nil: none) and its cells, underlined: from the start up to, not including, the end, in
  // view rows (either may be off screen). And the cell the pointer was last looked up at (row -1: look again).
  NSURL *_hoveredLink;
  COTCellSpan _hoverSpan;
  NSInteger _hoverRow;
  NSInteger _hoverColumn;
  NSTrackingRectTag _hoverTracking;
  BOOL _hoverTracked;
}
@end

@interface COTTerminalView (COTPrivate)
// COTTerminalView.mm: drawing (Cairo), fonts, sizing, zoom, repaint scheduling
- (void)viewFrameDidChange:(NSNotification *)notification;
- (void)rebuildTextAttributes;
- (NSFont *)fallbackFontFor:(NSString *)text font:(NSFont *)font cellWidth:(CGFloat)cellWidth lineHeight:(CGFloat)lineHeight;
- (NSFont *)fontForBold:(BOOL)bold italic:(BOOL)italic;
- (void)updateTerminalSizeFromBounds;
- (void)scheduleTerminalSizeUpdate;
- (void)performPendingTerminalSizeUpdate;
- (void)setZoomFontSize:(CGFloat)fontSize;
- (NSRect)rectForTerminalRow:(NSUInteger)row snapshot:(COTTerminalSnapshot *)snapshot;
- (void)scheduleScreenUpdateAfterDelay:(NSTimeInterval)delay;
- (void)scheduleScreenUpdate;
- (void)scheduleHiddenRecheck;
- (void)recordPerfUpdateWithDirtyRowCount:(NSUInteger)dirtyRowCount;
- (void)performPendingScreenUpdate;
- (void)cancelScheduledScreenUpdate;
// COTTerminalView+Input.mm: keys, mouse, the input method
- (void)cellCoordinatesForEvent:(NSEvent *)event row:(NSInteger *)outRow column:(NSInteger *)outColumn;
- (void)sendMouseReportForEvent:(NSEvent *)event button:(int)button pressed:(BOOL)pressed;
- (BOOL)sendTerminalControlBytesForEvent:(NSEvent *)event debug:(BOOL)debugKeys;
- (BOOL)handleControlClipboardKey:(NSEvent *)event;
- (BOOL)handleClipboardShortcut:(NSEvent *)event;
- (BOOL)handleScrollbackShortcut:(NSEvent *)event;
- (BOOL)handleZoomShortcut:(NSEvent *)event;
- (void)updateInputMethodPosition;
- (void)updateInputMethodPositionWithSnapshot:(COTTerminalSnapshot *)snapshot;
// COTTerminalView+Selection.mm: selection, clipboard, search, links, prompts
- (NSURL *)linkForEvent:(NSEvent *)event;
- (NSURL *)linkAtRow:(NSUInteger)row column:(NSUInteger)column span:(COTCellSpan *)span;
- (void)setHoveredLink:(NSURL *)link span:(COTCellSpan)span;
- (void)updateHoverTracking;
- (void)removeHoverTracking;
- (void)setFindCaseSensitive:(BOOL)caseSensitive;
- (BOOL)findText:(NSString *)text backwards:(BOOL)backwards;
- (void)revealLine:(NSUInteger)line column:(NSUInteger)column width:(NSUInteger)width;
- (void)layoutFindBar;
- (void)findBarAction:(id)sender;
- (void)showFindResult:(BOOL)found;
// Selections start here: rows of the given snapshot (the one on screen). -selectionMatchesSnapshot: is NO once the
// text has moved off those rows; -validateSelectionWithSnapshot: then drops it and says so.
- (void)beginSelectionOnSnapshot:(COTTerminalSnapshot *)snapshot;
- (void)selectFromRow:(NSInteger)startRow column:(NSInteger)startColumn toRow:(NSInteger)endRow column:(NSInteger)endColumn
           onSnapshot:(COTTerminalSnapshot *)snapshot;
- (BOOL)selectionMatchesSnapshot:(COTTerminalSnapshot *)snapshot;
- (BOOL)validateSelectionWithSnapshot:(COTTerminalSnapshot *)snapshot;
// Keeps the snapshot being drawn, for the mouse: a later one can already have other text on the rows it points at.
- (void)noteDrawnSnapshot:(COTTerminalSnapshot *)snapshot;
- (void)normalizedSelectionStartRow:(NSInteger *)startRow startColumn:(NSInteger *)startColumn endRow:(NSInteger *)endRow endColumn:(NSInteger *)endColumn;
- (BOOL)scrollToPromptBackwards:(BOOL)backwards;
// COTTerminalView+OpenGL.mm: the OpenGL renderer and its surface
- (BOOL)wantsOpenGL;
- (BOOL)prepareGLRendererInContext:(void *)context;
- (BOOL)wantsGLSurface;
- (void)attachGLSurface;
- (void)detachGLSurface;
- (void)drawGLSurface:(NSOpenGLView *)surface;
- (BOOL)buildGLFrame:(cot::GLFrame *)out size:(NSSize)size;
- (NSBitmapImageRep *)glImageForFrame:(const cot::GLFrame &)frame;
- (BOOL)drawWithOpenGL;
@end
