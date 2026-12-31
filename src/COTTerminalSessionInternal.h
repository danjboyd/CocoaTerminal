// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

#import <CocoaTerminal/COTTerminalSession.h>

#include "COTTerminalGrid.h"

#include <vector>

@interface COTTerminalSnapshot : NSObject {
@public
  std::vector<std::vector<cot::TerminalCell>> cells;
  std::vector<std::string> lines;
  NSUInteger columns;
  NSUInteger rows;
  NSUInteger cursorColumn;
  NSUInteger cursorRow;
  BOOL cursorVisible;
  BOOL usingAlternateScreen;
  BOOL hasUsedAlternateScreen;
  BOOL hasColorSpans;
  BOOL hasUnicode;
  BOOL mouseReportingEnabled;
  BOOL mouseButtonMotionReportingEnabled;
  BOOL mouseAnyMotionReportingEnabled;
  BOOL sgrMouseModeEnabled;
  BOOL alternateScrollModeEnabled;
  BOOL bracketedPasteEnabled;
  BOOL focusReportingEnabled;
  NSUInteger scrollbackLineCount;
  NSUInteger viewportOffset;
  NSUInteger maxViewportOffset;
  BOOL hasHyperlinks;  // the program has written some (OSC 8)
  // What a selection checks before it's read or drawn: TerminalGrid::topLineId() and screenGeneration().
  std::uint64_t topLineId;
  std::uint64_t screenGeneration;
  // TerminalGrid::viewportMoveStamps() (one per row) and moveCount(): rows whose text moved without topLineId moving.
  std::vector<std::uint64_t> moveStamps;
  std::uint64_t moveCount;
  std::vector<bool> dirtyRows;
  BOOL fullRedraw;
  NSString *title;
}
@end

@interface COTTerminalSession (Internal)

- (COTTerminalSnapshot *)currentSnapshot;
- (NSArray<NSNumber *> *)takeDirtyRows;
// -hyperlinkAtLine:column:, and where the link is (unchanged when there is none).
- (NSURL *)hyperlinkAtLine:(NSUInteger)line column:(NSUInteger)column span:(cot::TerminalGrid::HyperlinkSpan *)span;

@end
