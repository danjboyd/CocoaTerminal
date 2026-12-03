// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// OpenGL straight into the window uses a native child window, which GNUstep moves and hides with the view but doesn't
// clip to what its ancestors show. In a scroll view, the part of a terminal scrolled out of sight was still drawn, over
// whatever was below (AIManager's ask sheet, Dan #7913). There the terminal draws an image instead, clipped like any
// other drawing; out of the scroll view again, it goes back to the window.
// Needs a display and OpenGL that can draw into a window; skips without.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <cstring>
#include <iostream>

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    std::exit(1);
  }
}

static void Spin(NSTimeInterval seconds) {
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while ([until timeIntervalSinceNow] > 0) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    [pool release];
  }
}

// Draws the window, lets the view add or drop its surface (done next time round the run loop), and draws again.
static NSString *Presentation(NSWindow *window, COTTerminalView *view) {
  for (int round = 0; round < 3; round++) {
    [window display];
    Spin(0.2);
  }
  return [[view performanceSnapshot] objectForKey:@"glPresentation"];
}

static BOOL HasGLSubview(NSView *view) {
  for (NSView *subview in [view subviews]) {
    if ([subview isKindOfClass:[NSOpenGLView class]]) return YES;
  }
  return NO;
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
#if !defined(__APPLE__) && !defined(_WIN32)
  if (getenv("DISPLAY") == NULL) {
    std::cout << "skipped: no DISPLAY\n";
    return 0;
  }
#endif
  putenv((char *)"COCOATERMINAL_GL_PRESENT=window");
  [NSApplication sharedApplication];
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  [configuration setRenderer:COTTerminalRendererOpenGL];
  NSRect frame = NSMakeRect(0, 0, 480, 240);
  NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                                   backing:NSBackingStoreBuffered defer:NO];
  NSView *content = [[NSView alloc] initWithFrame:frame];
  [window setContentView:content];
  COTTerminalView *view = [[COTTerminalView alloc] initWithFrame:NSMakeRect(0, 0, 480, 240) configuration:configuration];
  [content addSubview:view];
  [window orderFrontRegardless];

  NSString *direct = Presentation(window, view);
  std::cout << "outside a scroll view: " << [direct UTF8String] << "\n";
  if (![direct isEqualToString:@"window"]) {
    std::cout << "skipped: OpenGL can't draw straight into the window here\n";
    return 0;
  }
  expect(HasGLSubview(view), "outside a scroll view, the view has its OpenGL surface");

  // In a scroll view showing only part of it, as AIManager's ask sheet does.
  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 480, 120)];
  [scroll setHasVerticalScroller:YES];
  [content addSubview:scroll];
  [view removeFromSuperview];
  [scroll setDocumentView:view];
  expect(!HasGLSubview(view), "moved into a scroll view, the surface goes at once");
  NSString *scrolled = Presentation(window, view);
  std::cout << "inside a scroll view: " << [scrolled UTF8String] << "\n";
  expect([scrolled isEqualToString:@"image"], "inside a scroll view, OpenGL draws an image");
  expect(!HasGLSubview(view), "inside a scroll view, no surface comes back");

  // Out again: straight into the window.
  [view retain];
  [view removeFromSuperview];
  [scroll removeFromSuperview];
  [content addSubview:view];
  [view release];
  NSString *back = Presentation(window, view);
  std::cout << "out of the scroll view: " << [back UTF8String] << "\n";
  expect([back isEqualToString:@"window"], "out of the scroll view, OpenGL draws into the window again");

  std::cout << "COTTerminalGLScrollTests passed\n";
  [pool release];
  return 0;
}
