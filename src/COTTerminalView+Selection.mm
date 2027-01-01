// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// COTTerminalView's selection and clipboard, search and the find bar, links, and jumping between prompts.

#import "COTTerminalViewInternal.h"

#if defined(_WIN32)
#include <shellapi.h>  // ShellExecuteW, for links
#elif !defined(__APPLE__)
#import "COTLinkOpenTask.h"  // xdg-open, with the user's environment back inside an AppImage
#endif

void COTTerminalViewSelectionPart(void) {}

// Public methods of the class itself, defined here rather than in COTTerminalView.mm.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"
@implementation COTTerminalView (Selection)

// The URL under the pointer, from the cells on screen.
- (NSURL *)linkForEvent:(NSEvent *)event {
  NSInteger row = 0;
  NSInteger column = 0;
  [self cellCoordinatesForEvent:event row:&row column:&column];
  return [self linkAtRow:(NSUInteger)row column:(NSUInteger)column];
}

- (NSURL *)linkAtRow:(NSUInteger)row column:(NSUInteger)column {
  return [self linkAtRow:row column:column span:NULL];
}

// With span given, also the link's cells (unchanged when there is none).
- (NSURL *)linkAtRow:(NSUInteger)row column:(NSUInteger)column span:(COTCellSpan *)span {
  COTTerminalSnapshot *snapshot = [_session currentSnapshot];
  if (snapshot == nil || row >= snapshot->cells.size()) {
    return nil;
  }
  // A link the program wrote (OSC 8) first; else a URL in the text.
  if (snapshot->hasHyperlinks && snapshot->maxViewportOffset >= snapshot->viewportOffset) {
    NSUInteger top = snapshot->maxViewportOffset - snapshot->viewportOffset;
    cot::TerminalGrid::HyperlinkSpan cells;
    NSURL *written = [_session hyperlinkAtLine:top + row column:column span:&cells];
    if (written != nil) {
      if (span != NULL) {
        span->startRow = (NSInteger)cells.fromLine - (NSInteger)top;
        span->startColumn = (NSInteger)cells.fromColumn;
        span->endRow = (NSInteger)cells.toLine - (NSInteger)top;
        span->endColumn = (NSInteger)cells.toColumn;
      }
      return written;
    }
  }
  std::size_t start = 0, width = 0;
  std::string url = cot::urlAtColumn(snapshot->cells[row], column, &start, &width);
  if (url.empty()) {
    return nil;
  }
  if (span != NULL) {
    *span = (COTCellSpan){(NSInteger)row, (NSInteger)start, (NSInteger)row, (NSInteger)(start + width)};
  }
  NSString *string = [NSString stringWithUTF8String:url.c_str()];
  NSURL *link = string != nil ? [NSURL URLWithString:string] : nil;
  if (link == nil && string != nil) {  // non-ASCII characters: percent-encode them
    NSString *escaped = [string stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    link = escaped != nil ? [NSURL URLWithString:escaped] : nil;
  }
  return link;
}

- (NSURL *)hoveredLink {
  return _hoveredLink;
}

// Underlines a link's cells and shows the pointing hand, or (link nil) stops.
- (void)setHoveredLink:(NSURL *)link span:(COTCellSpan)span {
  if (link == nil && _hoveredLink == nil) {
    return;
  }
  BOOL sameCells = span.startRow == _hoverSpan.startRow && span.startColumn == _hoverSpan.startColumn &&
                   span.endRow == _hoverSpan.endRow && span.endColumn == _hoverSpan.endColumn;
  if (link != nil && _hoveredLink != nil && sameCells && [link isEqual:_hoveredLink]) {
    return;
  }
  COTTerminalSnapshot *snapshot = [_session currentSnapshot];
  NSInteger rows = snapshot != nil ? (NSInteger)snapshot->rows : 0;
  COTCellSpan spans[2] = {_hoverSpan, span};
  BOOL draw[2] = {_hoveredLink != nil, link != nil};
  for (int i = 0; i < 2; i++) {
    for (NSInteger row = MAX(0, spans[i].startRow); draw[i] && row <= spans[i].endRow && row < rows; row++) {
      [self setNeedsDisplayInRect:[self rectForTerminalRow:(NSUInteger)row snapshot:snapshot]];
    }
  }
  if ((link != nil) != (_hoveredLink != nil)) {
    [(link != nil ? [NSCursor pointingHandCursor] : [NSCursor arrowCursor]) set];
  }
  [link retain];
  [_hoveredLink release];
  _hoveredLink = link;
  _hoverSpan = span;
}

- (void)mouseMoved:(NSEvent *)event {
  // A Mac sends these to the first responder wherever the pointer is; the find bar is in front of the text.
  NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
  if (!NSPointInRect(point, [self bounds]) || (_findField != nil && NSPointInRect(point, [_findField frame]))) {
    [self mouseExited:event];
    return;
  }
  NSInteger row = 0, column = 0;
  [self cellCoordinatesForEvent:event row:&row column:&column];
  if (row == _hoverRow && column == _hoverColumn) {
    return;
  }
  _hoverRow = row;
  _hoverColumn = column;
  COTCellSpan span = {0, 0, 0, 0};
  NSURL *link = row >= 0 ? [self linkAtRow:(NSUInteger)row column:(NSUInteger)column span:&span] : nil;
  [self setHoveredLink:link span:span];
}

- (void)mouseEntered:(NSEvent *)event {
  (void)event;
  _hoverRow = -1;
}

- (void)mouseExited:(NSEvent *)event {
  (void)event;
  _hoverRow = -1;
  [self setHoveredLink:nil span:(COTCellSpan){0, 0, 0, 0}];
}

// The tracking rectangle says when the pointer leaves the view; it belongs to the window, so it goes when the view
// does, and follows the view's size.
- (void)updateHoverTracking {
  [self removeHoverTracking];
  if ([self window] != nil) {
    [[self window] setAcceptsMouseMovedEvents:YES];
    _hoverTracking = [self addTrackingRect:[self bounds] owner:self userData:NULL assumeInside:NO];
    _hoverTracked = YES;
  }
}

- (void)removeHoverTracking {
  if (_hoverTracked) {
    [self removeTrackingRect:_hoverTracking];
    _hoverTracked = NO;
  }
}

- (BOOL)openLink:(NSURL *)url {
  if (url == nil) {
    return NO;
  }
#if defined(_WIN32)
  // The shell's "open" runs a program, script or shortcut a file link names: a click on a link (whose text needn't be
  // where it goes) mustn't run anything. Open the folder it's in instead.
  if ([url isFileURL]) {
    static NSArray *runnable = nil;
    if (runnable == nil) {
      runnable = [[NSArray alloc] initWithObjects:@"exe", @"com", @"bat", @"cmd", @"ps1", @"psm1", @"vbs", @"vbe",
                                  @"js", @"jse", @"wsf", @"wsh", @"msi", @"msp", @"lnk", @"scr", @"pif", @"cpl",
                                  @"hta", @"jar", @"reg", @"url", @"appref-ms", @"msc", @"application", nil];
    }
    NSString *path = [url path];
    if ([runnable containsObject:[[path pathExtension] lowercaseString]]) {
      url = [NSURL fileURLWithPath:[path stringByDeletingLastPathComponent]];
    }
  }
  // GNUstep's NSWorkspace on Windows has no handler for web links: let the shell open it.
  NSString *string = [url absoluteString];
  std::wstring wide;
  for (NSUInteger i = 0; i < [string length]; i++) {
    wide.push_back((wchar_t)[string characterAtIndex:i]);
  }
  HINSTANCE result = ShellExecuteW(NULL, L"open", wide.c_str(), NULL, NULL, SW_SHOWNORMAL);
  return (INT_PTR)result > 32;
#else
  if ([[NSWorkspace sharedWorkspace] openURL:url]) {
    return YES;
  }
#if !defined(__APPLE__)
  // GNUstep's NSWorkspace knows no browser unless one is set up: hand it to the desktop's opener. Inside an AppImage it
  // gets the user's environment and directory back, not the bundled runtime's (src/COTLinkOpenTask.h).
  @try {
    [COTMakeLinkOpenTask(url, [[NSProcessInfo processInfo] environment]) launch];
    return YES;
  } @catch (NSException *exception) {
    (void)exception;
  }
#endif
  return NO;
#endif
}

#pragma mark - Search

- (BOOL)findPrevious:(NSString *)text {
  return [self findText:text backwards:YES];
}

- (BOOL)findNext:(NSString *)text {
  return [self findText:text backwards:NO];
}

- (BOOL)findCaseSensitive {
  return _findCaseSensitive;
}

- (void)setFindCaseSensitive:(BOOL)caseSensitive {
  if (_findCaseSensitive != caseSensitive) {
    _findCaseSensitive = caseSensitive;
    _hasFindMatch = NO;
  }
}

- (BOOL)findText:(NSString *)text backwards:(BOOL)backwards {
  if ([text length] == 0) {
    // Nothing to find: no match, so no match selected either (as for a text that isn't there).
    if (_hasFindMatch) {
      [self clearSelection];
    }
    _hasFindMatch = NO;
    return NO;
  }
  // The same text (in any case, when case is ignored) carries on from the last match; a new one starts again.
  BOOL same = _findText != nil && (_findCaseSensitive ? [text isEqualToString:_findText]
                                                      : [text caseInsensitiveCompare:_findText] == NSOrderedSame);
  if (!same) {
    [_findText release];
    _findText = [text copy];
    _hasFindMatch = NO;
  }
  // A new search starts from the end: upward it finds the newest match, downward the oldest. One that carries on goes
  // from the last match's line by its id: output that pushes lines out of a full scrollback renumbers the rest.
  std::uint64_t fromLine = UINT64_MAX;
  NSUInteger fromColumn = 0;
  if (_hasFindMatch) {
    fromLine = _findLine;
    fromColumn = backwards ? _findColumn : _findColumn + 1;
  }
  std::uint64_t lineId = 0;
  NSUInteger line = 0, column = 0, width = 0;
  if (![_session findText:text fromLineId:fromLine column:fromColumn backwards:backwards
               ignoreCase:!_findCaseSensitive matchLineId:&lineId matchLine:&line matchColumn:&column
               matchWidth:&width]) {
    _hasFindMatch = NO;
    [self clearSelection];
    return NO;
  }
  _hasFindMatch = YES;
  _findLine = lineId;
  _findColumn = column;
  [self revealLine:line column:column width:width];
  return YES;
}

// Scrolls a line into view (the middle of it, if it was out of sight) and selects the cells of the match.
- (void)revealLine:(NSUInteger)line column:(NSUInteger)column width:(NSUInteger)width {
  NSInteger rows = (NSInteger)[_session rows];
  NSInteger lineCount = (NSInteger)[_session lineCount];  // after any earlier scroll: the queue runs in order
  NSInteger scrollback = MAX((NSInteger)0, lineCount - rows);
  NSInteger offset = (NSInteger)[_session viewportOffset];
  NSInteger top = scrollback - offset;  // the line in the view's first row
  if ((NSInteger)line < top || (NSInteger)line >= top + rows) {
    offset = MIN(scrollback, MAX((NSInteger)0, scrollback - (NSInteger)line + rows / 2));
    [_session setViewportOffset:(NSUInteger)offset];
    (void)[_session lineCount];  // waits for the terminal queue: the scrolled screen is published when this returns
    top = scrollback - offset;
  }
  NSInteger row = (NSInteger)line - top;
  [self selectFromRow:row column:(NSInteger)column toRow:row column:(NSInteger)(column + MAX(width, (NSUInteger)1))
           onSnapshot:[_session currentSnapshot]];
}

- (void)beginSelectionOnSnapshot:(COTTerminalSnapshot *)snapshot {
  _selectionTopLineId = snapshot != nil ? snapshot->topLineId : 0;
  _selectionScreenGeneration = snapshot != nil ? snapshot->screenGeneration : 0;
  _selectionMoveCeiling = snapshot != nil ? snapshot->moveCount : 0;
}

- (void)noteDrawnSnapshot:(COTTerminalSnapshot *)snapshot {
  if (snapshot == _drawnSnapshot) return;
  [_drawnSnapshot release];
  _drawnSnapshot = [snapshot retain];
}

- (void)selectFromRow:(NSInteger)startRow column:(NSInteger)startColumn toRow:(NSInteger)endRow column:(NSInteger)endColumn
           onSnapshot:(COTTerminalSnapshot *)snapshot {
  [self beginSelectionOnSnapshot:snapshot];
  _selectingLocally = NO;
  _selectionAnchorRow = startRow;
  _selectionAnchorColumn = startColumn;
  _selectionCurrentRow = endRow;
  _selectionCurrentColumn = endColumn;
  _hasSelection = YES;
  [self setNeedsDisplay:YES];
}

// The same line at the top and the same screen generation, and no selected row with text moved onto it since.
- (BOOL)selectionMatchesSnapshot:(COTTerminalSnapshot *)snapshot {
  if (snapshot == nil || snapshot->topLineId != _selectionTopLineId ||
      snapshot->screenGeneration != _selectionScreenGeneration) {
    return NO;
  }
  NSInteger startRow, endRow;
  [self normalizedSelectionStartRow:&startRow startColumn:NULL endRow:&endRow endColumn:NULL];
  const std::vector<std::uint64_t> &stamps = snapshot->moveStamps;
  for (NSInteger row = MAX(startRow, (NSInteger)0); row <= endRow && row < (NSInteger)stamps.size(); ++row) {
    if (stamps[(std::size_t)row] > _selectionMoveCeiling) return NO;
  }
  return YES;
}

// YES if there's a selection and it's still over the text it was made on; otherwise any selection is dropped.
- (BOOL)validateSelectionWithSnapshot:(COTTerminalSnapshot *)snapshot {
  if (!_hasSelection && !_selectingLocally) return NO;
  if ([self selectionMatchesSnapshot:snapshot]) return _hasSelection;
  [self clearSelection];
  return NO;
}

#pragma mark - Find bar

- (BOOL)isFindBarVisible {
  return _findField != nil;
}

- (void)showFindBar {
  if (_findField == nil) {
    _findField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    [_findField setEditable:YES];
    [_findField setBezeled:YES];
    [_findField setTarget:self];
    [_findField setAction:@selector(findBarAction:)];
    [_findField setDelegate:(id)self];
    if ([_findField respondsToSelector:@selector(setPlaceholderString:)]) {
      [(id)_findField setPlaceholderString:@"Find (Enter: older, Shift+Enter: newer, Esc: close)"];
    }
    [_findField setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
    if ([_findText length] > 0) {
      [_findField setStringValue:_findText];
    }
    [self detachGLSurface];  // its child window would cover the field
    [self layoutFindBar];
    [self addSubview:_findField];
  }
  // No spell checking in a search field.
  NSText *editor = [[self window] fieldEditor:YES forObject:_findField];
  if ([editor respondsToSelector:@selector(setContinuousSpellCheckingEnabled:)]) {
    [(NSTextView *)editor setContinuousSpellCheckingEnabled:NO];
  }
  [[self window] makeFirstResponder:_findField];
  if ([_findField respondsToSelector:@selector(selectText:)]) {
    [_findField selectText:nil];
  }
}

- (void)hideFindBar {
  if (_findField == nil) {
    return;
  }
  [_findField setDelegate:nil];
  [_findField setTarget:nil];
  [_findField removeFromSuperview];
  [_findField autorelease];  // it may be the one sending us this
  _findField = nil;
  [[self window] makeFirstResponder:self];
  [self setNeedsDisplay:YES];  // the surface comes back on the next draw
}

- (void)layoutFindBar {
  NSRect bounds = [self bounds];
  CGFloat height = 24;
  CGFloat width = MIN((CGFloat)320, NSWidth(bounds) - 16);
  [_findField setFrame:NSMakeRect(NSMaxX(bounds) - width - 8, [self isFlipped] ? 6 : NSMaxY(bounds) - height - 6, width,
                                  height)];
}

- (void)findBarAction:(id)sender {
  (void)sender;
  BOOL shift = ([[NSApp currentEvent] modifierFlags] & NSShiftKeyMask) != 0;
  [self showFindResult:[self findText:[_findField stringValue] backwards:!shift]];
}

- (void)showFindResult:(BOOL)found {
  [_findField setTextColor:(found || [[_findField stringValue] length] == 0) ? [NSColor textColor] : [NSColor redColor]];
}

// Each keystroke searches again from the newest output.
- (void)controlTextDidChange:(NSNotification *)notification {
  if ([notification object] != _findField) {
    return;
  }
  _hasFindMatch = NO;
  [self showFindResult:[self findText:[_findField stringValue] backwards:YES]];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
  (void)textView;
  if (control == _findField && (sel_isEqual(command, @selector(cancelOperation:)) || sel_isEqual(command, @selector(complete:)))) {
    [self hideFindBar];
    return YES;
  }
  return NO;
}

- (void)clearSelection {
  if (_hasSelection || _selectingLocally) {
    _hasSelection = NO;
    _selectingLocally = NO;
    [self setNeedsDisplay:YES];
  }
}

// Standard NSResponder action methods so menu items and key-equivalent
// dispatch (which targets @selector(copy:), @selector(paste:),
// @selector(selectAll:)) actually reach this view.
- (void)copy:(id)sender {
  (void)sender;
  [self copySelection];
}

- (void)paste:(id)sender {
  (void)sender;
  [self pasteFromClipboard];
}

- (void)selectAll:(id)sender {
  (void)sender;
  [self selectAll];
}

// Selectors are compared with sel_isEqual: GNUstep's runtime can hold several of one name, one for each type signature,
// and an app's menu item may have another than this library's.
- (BOOL)validateMenuItem:(NSMenuItem *)item {
  SEL action = [item action];
  if (sel_isEqual(action, @selector(copy:))) {
    return [_session allowsLocalCopy] && [self validateSelectionWithSnapshot:[_session currentSnapshot]];
  }
  if (sel_isEqual(action, @selector(paste:))) return [_session allowsInput];
  if (sel_isEqual(action, @selector(selectAll:))) {
    return YES;
  }
  return YES;
}

- (void)selectAll {
  COTTerminalSnapshot *snapshot = [_session currentSnapshot];
  NSInteger rows = snapshot != nil ? (NSInteger)snapshot->rows : (NSInteger)[_session rows];
  NSInteger columns = snapshot != nil ? (NSInteger)snapshot->columns : (NSInteger)[_session columns];
  [self selectFromRow:0 column:0 toRow:rows - 1 column:columns onSnapshot:snapshot];
}

- (void)normalizedSelectionStartRow:(NSInteger *)startRow
                        startColumn:(NSInteger *)startColumn
                             endRow:(NSInteger *)endRow
                          endColumn:(NSInteger *)endColumn {
  NSInteger r0 = _selectionAnchorRow;
  NSInteger c0 = _selectionAnchorColumn;
  NSInteger r1 = _selectionCurrentRow;
  NSInteger c1 = _selectionCurrentColumn;
  BOOL swap = (r1 < r0) || (r1 == r0 && c1 < c0);
  if (swap) {
    if (startRow) *startRow = r1;
    if (startColumn) *startColumn = c1;
    if (endRow) *endRow = r0;
    if (endColumn) *endColumn = c0;
  } else {
    if (startRow) *startRow = r0;
    if (startColumn) *startColumn = c0;
    if (endRow) *endRow = r1;
    if (endColumn) *endColumn = c1;
  }
}

// Read from one snapshot, the one checked: a second read could already show other text on the selected rows.
- (NSString *)selectedText {
  COTTerminalSnapshot *snapshot = [_session currentSnapshot];
  if (![self validateSelectionWithSnapshot:snapshot]) {
    return @"";
  }
  NSInteger startRow, startColumn, endRow, endColumn;
  [self normalizedSelectionStartRow:&startRow startColumn:&startColumn endRow:&endRow endColumn:&endColumn];
  const std::vector<std::vector<cot::TerminalCell>> &rows = snapshot->cells;
  NSMutableString *result = [NSMutableString string];
  for (NSInteger row = MAX(startRow, (NSInteger)0); row <= endRow && row < (NSInteger)rows.size(); ++row) {
    const std::vector<cot::TerminalCell> &cells = rows[(std::size_t)row];
    NSInteger cellCount = 0;  // as the cells were counted before: the second halves of wide characters left out
    for (const cot::TerminalCell &cell : cells) {
      if (!cell.continuation) ++cellCount;
    }
    NSInteger firstCol = (row == startRow) ? startColumn : 0;
    NSInteger lastCol = (row == endRow) ? endColumn : cellCount;
    NSMutableString *line = [NSMutableString string];
    NSInteger column = 0;
    for (const cot::TerminalCell &cell : cells) {
      if (cell.continuation) continue;
      NSInteger width = cell.width;
      if (width < 1) width = 1;
      if (column >= firstCol && column < lastCol) {
        NSString *text = [[[NSString alloc] initWithBytes:cell.text.data() length:cell.text.size()
                                                 encoding:NSUTF8StringEncoding] autorelease];
        [line appendString:text != nil ? text : @" "];
      }
      column += width;
      if (column >= lastCol) break;
    }
    NSString *trimmedLine = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (row != endRow) {
      [result appendString:trimmedLine];
      [result appendString:@"\n"];
    } else {
      [result appendString:[line stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@""]]];
    }
  }
  return result;
}

- (void)copySelection {
  if (![_session allowsLocalCopy]) return;
  NSString *text = [self selectedText];
  if ([text length] == 0) {
    return;
  }
  NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
  [pasteboard declareTypes:[NSArray arrayWithObject:COTPasteboardTypeString] owner:nil];
  [pasteboard setString:text forType:COTPasteboardTypeString];
}

- (void)pasteFromClipboard {
  if (![_session allowsInput]) return;
  NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
  NSString *text = [pasteboard stringForType:COTPasteboardTypeString];
  if ([text length] == 0) {
    return;
  }
  // A paste goes in as typing does (-keyDown: drops the selection too): its echo can rewrite the selected rows in place,
  // which moves no line, so the snapshot check wouldn't notice and Copy would give the new text. A paste that sends
  // nothing (input refused, an empty clipboard) keeps the selection.
  [self clearSelection];
  NSMutableString *normalized = [NSMutableString stringWithString:text];
  [normalized replaceOccurrencesOfString:@"\r\n" withString:@"\r" options:0 range:NSMakeRange(0, [normalized length])];
  [normalized replaceOccurrencesOfString:@"\n" withString:@"\r" options:0 range:NSMakeRange(0, [normalized length])];
  if ([_session isBracketedPasteEnabled]) {
    NSString *transaction = [NSString stringWithFormat:@"\033[200~%@\033[201~", normalized];
    [_session sendInput:[transaction dataUsingEncoding:NSUTF8StringEncoding]];
  } else {
    [_session sendInput:[normalized dataUsingEncoding:NSUTF8StringEncoding]];
  }
}

// Shell integration: puts the previous (older) or next prompt at the top of the view. NO if there's none that way.
- (BOOL)scrollToPreviousPrompt {
  return [self scrollToPromptBackwards:YES];
}

- (BOOL)scrollToNextPrompt {
  return [self scrollToPromptBackwards:NO];
}

- (BOOL)scrollToPromptBackwards:(BOOL)backwards {
  NSArray<NSNumber *> *prompts = [_session promptLines];  // waits for the terminal queue: the snapshot below is current
  NSInteger scrollback = (NSInteger)[_session scrollbackLineCount];
  NSInteger top = scrollback - (NSInteger)[_session viewportOffset];  // the line in the view's first row
  NSInteger target = -1;
  for (NSNumber *number in prompts) {
    NSInteger line = (NSInteger)[number unsignedIntegerValue];
    if (backwards && line < top) target = line;  // the last one above
    if (!backwards && line > top) {
      target = line;  // the first one below
      break;
    }
  }
  if (target < 0) {
    if (!backwards && [_session viewportOffset] > 0) {
      [_session scrollToBottom];  // past the last prompt: back to the live screen
      return YES;
    }
    return NO;
  }
  [_session setViewportOffset:(NSUInteger)MAX((NSInteger)0, scrollback - target)];
  return YES;
}
@end
#pragma clang diagnostic pop
