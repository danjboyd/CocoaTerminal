// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTTabStripView.h"

@implementation COTTabStripItem
@synthesize label = _label;
@synthesize marked = _marked;
@synthesize selected = _selected;
- (void)dealloc {
  [_label release];
  [super dealloc];
}
@end

static const CGFloat COTNewTabWidth = 32;

static NSColor *COTDarker(NSColor *color, CGFloat amount) {
  NSColor *rgb = [color colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  if (rgb == nil) return color;
  CGFloat r = [rgb redComponent], g = [rgb greenComponent], b = [rgb blueComponent];
  // On a light background "a step darker" means darker; on a dark one, a little lighter reads as a step back too, but
  // darker still separates the tabs from the selected one, so darken both, towards black.
  return [NSColor colorWithCalibratedRed:r * (1 - amount) green:g * (1 - amount) blue:b * (1 - amount) alpha:1];
}

@implementation COTTabStripView {
  NSArray *_items;
  NSColor *_selectedColor;
  NSColor *_textColor;
  NSInteger _hovered;  // -1: none
  NSTrackingRectTag _tracking;
}

@synthesize delegate = _delegate;

+ (CGFloat)preferredHeight {
  NSFont *font = [NSFont menuFontOfSize:0];
  CGFloat size = font != nil ? [font pointSize] : 12;
  return (CGFloat)ceil(size * 2.2 + 4);
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self != nil) {
    _items = [[NSArray alloc] init];
    _selectedColor = [[NSColor blackColor] copy];
    _textColor = [[NSColor whiteColor] copy];
    _hovered = -1;
  }
  return self;
}

- (void)dealloc {
  [_items release];
  [_selectedColor release];
  [_textColor release];
  [super dealloc];
}

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
  (void)event;
  return YES;
}

- (NSArray *)items {
  return _items;
}

- (void)setItems:(NSArray *)items {
  if (items == _items) return;
  [_items release];
  _items = [items copy];
  if (_hovered >= (NSInteger)[_items count]) _hovered = -1;
  [self setNeedsDisplay:YES];
}

- (NSColor *)selectedColor {
  return _selectedColor;
}

- (void)setSelectedColor:(NSColor *)color {
  [_selectedColor release];
  _selectedColor = [(color ?: [NSColor blackColor]) copy];
  [self setNeedsDisplay:YES];
}

- (NSColor *)textColor {
  return _textColor;
}

- (void)setTextColor:(NSColor *)color {
  [_textColor release];
  _textColor = [(color ?: [NSColor whiteColor]) copy];
  [self setNeedsDisplay:YES];
}

- (NSRect)rectForTabAtIndex:(NSUInteger)index {
  NSUInteger count = [_items count];
  if (index >= count) return NSZeroRect;
  NSRect bounds = [self bounds];
  CGFloat width = (NSWidth(bounds) - COTNewTabWidth) / (CGFloat)count;
  CGFloat x = (CGFloat)floor(width * (CGFloat)index);
  CGFloat next = (CGFloat)floor(width * (CGFloat)(index + 1));
  return NSMakeRect(x, 0, next - x, NSHeight(bounds));
}

- (NSRect)closeRectForTabAtIndex:(NSUInteger)index {
  NSRect tab = [self rectForTabAtIndex:index];
  if (NSIsEmptyRect(tab)) return NSZeroRect;
  CGFloat side = (CGFloat)floor(NSHeight(tab) * 0.55);
  return NSMakeRect(NSMaxX(tab) - side - 8, (CGFloat)floor((NSHeight(tab) - side) / 2), side, side);
}

- (NSRect)newTabRect {
  NSRect bounds = [self bounds];
  return NSMakeRect(NSMaxX(bounds) - COTNewTabWidth, 0, COTNewTabWidth, NSHeight(bounds));
}

- (BOOL)showsCloseForIndex:(NSUInteger)index {
  COTTabStripItem *item = [_items objectAtIndex:index];
  return [item selected] || (NSInteger)index == _hovered;
}

- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  NSRect bounds = [self bounds];
  NSColor *back = COTDarker(_selectedColor, 0.35);
  NSColor *other = COTDarker(_selectedColor, 0.18);
  [back set];
  NSRectFill(bounds);
  NSFont *font = [NSFont menuFontOfSize:0] ?: [NSFont systemFontOfSize:12];
  NSMutableParagraphStyle *style = [[[NSMutableParagraphStyle alloc] init] autorelease];
  [style setLineBreakMode:NSLineBreakByTruncatingTail];
  [style setAlignment:NSCenterTextAlignment];
  for (NSUInteger i = 0; i < [_items count]; ++i) {
    COTTabStripItem *item = [_items objectAtIndex:i];
    NSRect tab = [self rectForTabAtIndex:i];
    [([item selected] ? _selectedColor : other) set];
    NSRectFill(NSInsetRect(tab, 0.5, 0) );
    [back set];
    NSRectFill(NSMakeRect(NSMaxX(tab) - 1, 0, 1, NSHeight(tab)));
    NSColor *ink = [item selected] ? _textColor : [_textColor colorWithAlphaComponent:0.7];
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:font, NSFontAttributeName, ink,
                                             NSForegroundColorAttributeName, style, NSParagraphStyleAttributeName, nil];
    NSRect close = [self closeRectForTabAtIndex:i];
    CGFloat inset = NSWidth(close) + 14;
    NSRect text = NSMakeRect(NSMinX(tab) + inset, (NSHeight(tab) - [font pointSize] * 1.3) / 2, NSWidth(tab) - inset * 2,
                             [font pointSize] * 1.4);
    if ([item marked]) {
      NSString *label = [item label] ?: @"";
      CGFloat textWidth = MIN([label sizeWithAttributes:attributes].width, NSWidth(text));
      CGFloat dot = 6;
      NSRect dotRect = NSMakeRect(NSMidX(text) - textWidth / 2 - dot - 6, NSMidY(tab) - dot / 2, dot, dot);
      [[NSColor colorWithCalibratedRed:0.90 green:0.63 blue:0.23 alpha:1] set];
      [[NSBezierPath bezierPathWithOvalInRect:dotRect] fill];
    }
    [([item label] ?: @"") drawInRect:text withAttributes:attributes];
    if ([self showsCloseForIndex:i]) {
      [ink set];
      NSBezierPath *cross = [NSBezierPath bezierPath];
      NSRect x = NSInsetRect(close, NSWidth(close) * 0.28, NSHeight(close) * 0.28);
      [cross moveToPoint:NSMakePoint(NSMinX(x), NSMinY(x))];
      [cross lineToPoint:NSMakePoint(NSMaxX(x), NSMaxY(x))];
      [cross moveToPoint:NSMakePoint(NSMaxX(x), NSMinY(x))];
      [cross lineToPoint:NSMakePoint(NSMinX(x), NSMaxY(x))];
      [cross setLineWidth:1.3];
      [cross stroke];
    }
  }
  NSRect plus = NSInsetRect([self newTabRect], 10, (NSHeight(bounds) - 12) / 2);
  [[_textColor colorWithAlphaComponent:0.75] set];
  NSBezierPath *path = [NSBezierPath bezierPath];
  [path moveToPoint:NSMakePoint(NSMidX(plus), NSMinY(plus))];
  [path lineToPoint:NSMakePoint(NSMidX(plus), NSMaxY(plus))];
  [path moveToPoint:NSMakePoint(NSMinX(plus), NSMidY(plus))];
  [path lineToPoint:NSMakePoint(NSMaxX(plus), NSMidY(plus))];
  [path setLineWidth:1.4];
  [path stroke];
}

- (NSInteger)tabIndexAtPoint:(NSPoint)point {
  for (NSUInteger i = 0; i < [_items count]; ++i) {
    if (NSPointInRect(point, [self rectForTabAtIndex:i])) return (NSInteger)i;
  }
  return -1;
}

- (void)mouseDown:(NSEvent *)event {
  NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
  if (NSPointInRect(point, [self newTabRect])) {
    [_delegate tabStripDidRequestNewTab:self];
    return;
  }
  NSInteger index = [self tabIndexAtPoint:point];
  if (index < 0) return;
  if ([self showsCloseForIndex:(NSUInteger)index] && NSPointInRect(point, [self closeRectForTabAtIndex:(NSUInteger)index])) {
    [_delegate tabStrip:self didCloseTabAtIndex:(NSUInteger)index];
    return;
  }
  [_delegate tabStrip:self didSelectTabAtIndex:(NSUInteger)index];
}

- (void)otherMouseDown:(NSEvent *)event {
  NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
  NSInteger index = [self tabIndexAtPoint:point];
  if (index >= 0 && [event buttonNumber] == 2) {
    [_delegate tabStrip:self didCloseTabAtIndex:(NSUInteger)index];
  }
}

// Hover shows a tab's close button. Tracking the whole strip and asking for mouse-moved events keeps this to one
// rectangle, which GNUstep and AppKit both handle.
- (void)updateTracking {
  if (_tracking != 0) {
    [self removeTrackingRect:_tracking];
    _tracking = 0;
  }
  if ([self window] != nil) {
    _tracking = [self addTrackingRect:[self bounds] owner:self userData:NULL assumeInside:NO];
  }
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self updateTracking];
}

- (void)setFrameSize:(NSSize)size {
  [super setFrameSize:size];
  [self updateTracking];
}

- (void)mouseEntered:(NSEvent *)event {
  (void)event;
  [[self window] setAcceptsMouseMovedEvents:YES];
}

- (void)mouseExited:(NSEvent *)event {
  (void)event;
  if (_hovered != -1) {
    _hovered = -1;
    [self setNeedsDisplay:YES];
  }
}

- (void)mouseMoved:(NSEvent *)event {
  NSInteger index = [self tabIndexAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];
  if (index != _hovered) {
    _hovered = index;
    [self setNeedsDisplay:YES];
  }
}

@end
