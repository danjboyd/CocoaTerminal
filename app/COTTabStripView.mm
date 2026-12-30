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

@implementation COTTabStripView {
  NSArray *_items;
  NSColor *_selectedColor;
  NSColor *_textColor;
  NSInteger _hovered;  // -1: none
  NSTrackingRectTag _tracking;
}

@synthesize delegate = _delegate;

// About 34-40 pt at the usual text sizes (a GNOME tab bar is 40, Cromatica's command bars 30), and larger with the
// user's text size.
+ (CGFloat)preferredHeight {
  NSFont *font = [NSFont systemFontOfSize:0];
  CGFloat size = font != nil ? [font pointSize] : 12;
  return (CGFloat)ceil(MAX(30, size * 2.3 + 6));
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self != nil) {
    _items = [[NSArray alloc] init];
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
  _selectedColor = [color copy];
  [self setNeedsDisplay:YES];
}

- (NSColor *)textColor {
  return _textColor;
}

- (void)setTextColor:(NSColor *)color {
  [_textColor release];
  _textColor = [color copy];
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

// `amount` of `top` over `bottom`, in calibrated RGB (the theme's colours may be named or patterned).
static NSColor *COTBlend(NSColor *bottom, NSColor *top, CGFloat amount) {
  NSColor *a = [bottom colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  NSColor *b = [top colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  if (a == nil || b == nil) return bottom;
  return [a blendedColorWithFraction:amount ofColor:b] ?: bottom;
}

- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  NSRect bounds = [self bounds];
  // The window theme's colours, as a GNOME tab bar takes the window's colours (not the content's): the bar in the
  // window background, the selected tab and the hovered one as the text colour laid over it at 10% and 7%. Hosts may
  // set their own (selectedColor, textColor).
  NSColor *back = [NSColor windowBackgroundColor];
  NSColor *textColor = _textColor ?: [NSColor controlTextColor];
  NSColor *selectedFill = _selectedColor ?: COTBlend(back, textColor, 0.10);
  NSColor *hoverFill = COTBlend(back, textColor, 0.07);
  [back set];
  NSRectFill(bounds);
  [COTBlend(back, textColor, 0.15) set];
  NSRectFill(NSMakeRect(0, 0, NSWidth(bounds), 1));  // the line between the strip and the terminal
  NSFont *font = [NSFont systemFontOfSize:0] ?: [NSFont menuFontOfSize:0];
  NSMutableParagraphStyle *style = [[[NSMutableParagraphStyle alloc] init] autorelease];
  [style setLineBreakMode:NSLineBreakByTruncatingTail];
  [style setAlignment:NSCenterTextAlignment];
  for (NSUInteger i = 0; i < [_items count]; ++i) {
    COTTabStripItem *item = [_items objectAtIndex:i];
    NSRect tab = [self rectForTabAtIndex:i];
    NSRect pill = NSInsetRect(tab, 3, 4);
    NSColor *fill = [item selected] ? selectedFill : ((NSInteger)i == _hovered ? hoverFill : nil);
    if (fill != nil) {
      [fill set];
      [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:6 yRadius:6] fill];
    }
    NSColor *ink = [item selected] ? textColor : [textColor colorWithAlphaComponent:0.7];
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
      [[NSColor selectedControlColor] set];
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
  [[textColor colorWithAlphaComponent:0.75] set];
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
