// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class COTTabStripView;

@protocol COTTabStripViewDelegate <NSObject>
- (void)tabStrip:(COTTabStripView *)strip didSelectTabAtIndex:(NSUInteger)index;
- (void)tabStrip:(COTTabStripView *)strip didCloseTabAtIndex:(NSUInteger)index;
- (void)tabStripDidRequestNewTab:(COTTabStripView *)strip;
@end

// One entry the strip draws: what the tab model says about a tab, nothing more.
@interface COTTabStripItem : NSObject
@property (nonatomic, copy) NSString *label;
@property (nonatomic) BOOL marked;    // new output while hidden: a dot
@property (nonatomic) BOOL selected;
@end

// The thin strip across the top of a window with two or more tabs (app/TABS-DESIGN.md "The strip"). Our own view, not
// NSTabView: it draws equal-width tabs with the selected one in the terminal's background colour and the others a
// step darker, a close button on the selected or hovered tab, and a + at the end. Click selects, middle-click or the
// close button closes. Its height follows the menu font, so large-text settings scale it.
@interface COTTabStripView : NSView

@property (nonatomic, assign, nullable) id<COTTabStripViewDelegate> delegate;
@property (nonatomic, copy) NSArray *items;  // COTTabStripItem, in order
@property (nonatomic, copy) NSColor *selectedColor;  // the terminal's background
@property (nonatomic, copy) NSColor *textColor;      // the terminal's foreground

+ (CGFloat)preferredHeight;

// Hit testing, in the view's coordinates, for the controller's tests and for mouse handling.
- (NSRect)rectForTabAtIndex:(NSUInteger)index;
- (NSRect)closeRectForTabAtIndex:(NSUInteger)index;
- (NSRect)newTabRect;

@end

NS_ASSUME_NONNULL_END
