// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// A link under the mouse pointer is underlined, in both renderers: one a program wrote (OSC 8, over two rows too) and a
// URL in the text. The underline goes when the pointer leaves or the link's row changes, and tracking the pointer
// doesn't keep the view alive. Needs a display; skips without.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>
#include <string>

@interface COTTerminalView (HoverTesting)
- (NSRect)rectForTerminalRow:(NSUInteger)row snapshot:(id)snapshot;
@end

static BOOL viewGone = NO;

@interface HoverView : COTTerminalView
@end
@implementation HoverView
- (void)dealloc {
  viewGone = YES;
  [super dealloc];
}
@end

static const char *renderer = "";

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << "FAIL (" << renderer << "): " << message << "\n";
    std::exit(1);
  }
}

static void Spin(NSTimeInterval seconds) {
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static void Feed(COTTerminalSession *session, NSString *text) {
  [session ingestOutputData:[text dataUsingEncoding:NSUTF8StringEncoding]];
  Spin(0.3);
}

// The mouse moved to the middle of a cell.
static void Hover(COTTerminalView *view, NSUInteger row, NSUInteger column) {
  NSRect line = [view rectForTerminalRow:row snapshot:nil];
  CGFloat left = [[[[view session] configuration] theme] contentInsets].left;
  NSFont *font = [[[[view session] configuration] theme] font];
  CGFloat cell = [@"M" sizeWithAttributes:[NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName]].width;
  NSPoint at = [view convertPoint:NSMakePoint(left + (column + 0.5) * cell, NSMidY(line)) toView:nil];
  [view mouseMoved:[NSEvent mouseEventWithType:NSMouseMoved location:at modifierFlags:0 timestamp:0
                                  windowNumber:[[view window] windowNumber] context:nil eventNumber:0 clickCount:0 pressure:0]];
}

// How many pixels of a row aren't background.
static NSInteger Ink(COTTerminalView *view, NSUInteger row) {
  NSBitmapImageRep *image = [NSBitmapImageRep imageRepWithData:[view PNGRepresentationWithError:NULL]];
  expect(image != nil, "a capture");
  NSRect line = [view rectForTerminalRow:row snapshot:nil];
  NSInteger top = (NSInteger)(NSHeight([view bounds]) - NSMaxY(line)), ink = 0;
  for (NSInteger y = top; y < top + (NSInteger)NSHeight(line) + 1; y++) {
    for (NSInteger x = 0; x < [image pixelsWide]; x++) {
      NSColor *c = [[image colorAtX:x y:y] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
      if ([c redComponent] + [c greenComponent] + [c blueComponent] > 0.6) ink++;
    }
  }
  return ink;
}

static void Run(COTTerminalRenderer which) {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  viewGone = NO;
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  [configuration setInputPolicy:COTTerminalInputPolicyObserve];
  [configuration setRenderer:which];
  [[configuration theme] setForegroundColor:[NSColor whiteColor]];
  [[configuration theme] setBackgroundColor:[NSColor blackColor]];
  NSRect frame = NSMakeRect(0, 0, 640, 240);
  NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                                   backing:NSBackingStoreBuffered defer:NO];
  [window setReleasedWhenClosed:NO];
  HoverView *view = [[HoverView alloc] initWithFrame:frame configuration:configuration];
  [window setContentView:view];
  expect([window acceptsMouseMovedEvents], "the window sends mouse-moved events");
  [window orderFront:nil];
  Spin(0.3);
  COTTerminalSession *session = [view session];
  Feed(session, @"\033[?25l\033]8;;https://example.org/a\007click\033]8;;\007 no\r\nsee https://plain.example/x.\r\n"
                 "\033]8;;https://example.org/two\007first\r\nsecond\033]8;;\007 no\r\n");
  expect([view hoveredLink] == nil, "no link before the pointer comes");
  NSInteger plain[4];
  for (NSUInteger row = 0; row < 4; row++) plain[row] = Ink(view, row);

  Hover(view, 0, 2);
  expect([[[view hoveredLink] absoluteString] isEqualToString:@"https://example.org/a"], "the OSC 8 link");
  NSInteger underlined = Ink(view, 0) - plain[0];
  expect(underlined > 20, "underlined");
  expect(Ink(view, 1) == plain[1], "and nothing else");
  Hover(view, 0, 7);
  expect([view hoveredLink] == nil && Ink(view, 0) == plain[0], "off it, no underline");

  Hover(view, 1, 8);
  expect([[[view hoveredLink] absoluteString] isEqualToString:@"https://plain.example/x"], "a URL in the text");
  expect(Ink(view, 1) > plain[1] + 60, "underlined");

  Hover(view, 3, 1);
  expect([[[view hoveredLink] absoluteString] isEqualToString:@"https://example.org/two"], "a link over two rows");
  expect(Ink(view, 2) > plain[2] + 20 && Ink(view, 3) > plain[3] + 20, "underlined on both");
  expect(Ink(view, 1) == plain[1], "the link before it isn't any more");
  [view mouseExited:nil];
  expect([view hoveredLink] == nil && Ink(view, 2) == plain[2] && Ink(view, 3) == plain[3], "the pointer left");

  Hover(view, 0, 2);
  Feed(session, @"\033[10;1Helsewhere");
  expect([view hoveredLink] != nil, "output elsewhere leaves it");
  Feed(session, @"\033[1;1Hgone!");
  expect([view hoveredLink] == nil, "output over it doesn't");
  Hover(view, 0, 2);
  expect([view hoveredLink] == nil, "nor is it there for the same cell again");

  [window setContentView:[[[NSView alloc] initWithFrame:frame] autorelease]];
  [view release];
  [window close];
  [window release];
  [pool release];
  for (int i = 0; i < 20 && !viewGone; i++) {
    NSAutoreleasePool *inner = [[NSAutoreleasePool alloc] init];
    Spin(0.1);
    [inner release];
  }
  expect(viewGone, "the view is freed");
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(__APPLE__) && !defined(_WIN32)
  if (getenv("DISPLAY") == NULL) {
    std::cout << "skipped: no DISPLAY\n";
    return 0;
  }
#endif
  [NSApplication sharedApplication];
  renderer = "cairo";
  Run(COTTerminalRendererCairo);
  renderer = "opengl";
  Run(COTTerminalRendererOpenGL);
  [pool release];
  std::cout << "COTTerminalLinkHoverTests passed\n";
  return 0;
}
