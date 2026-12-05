// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// What programs tell the terminal beyond text, through the public API: hyperlinks (OSC 8) under a cell, from the
// session and from the view (in the scrollback too, and a link that can't be opened isn't one); the working directory
// (OSC 7) and desktop notifications (OSC 9, OSC 777), to the delegate and as notifications. Output is fed straight to
// an observing session, so no shell or PTY is involved. Needs a display; skips without.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    std::exit(1);
  }
}

static void Spin(NSTimeInterval seconds) {
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

@interface OSCRecorder : NSObject <COTTerminalDelegate> {
@public
  NSMutableArray *directories;
  NSMutableArray *notes;
  NSUInteger posted;
}
@end

@implementation OSCRecorder
- (void)terminalSession:(COTTerminalSession *)session didChangeWorkingDirectory:(NSURL *)directory {
  (void)session;
  [directories addObject:directory];
}
- (void)terminalSession:(COTTerminalSession *)session didRequestNotificationWithTitle:(NSString *)title body:(NSString *)body {
  (void)session;
  [notes addObject:[NSArray arrayWithObjects:title, body, nil]];
}
- (void)posted:(NSNotification *)note {
  (void)note;
  ++posted;
}
@end

static void Feed(COTTerminalSession *session, NSString *text) {
  [session ingestOutputData:[text dataUsingEncoding:NSUTF8StringEncoding]];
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
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
  [configuration setScrollbackLineLimit:100];
  [configuration setInputPolicy:COTTerminalInputPolicyObserve];  // the session takes output it's fed
  NSRect frame = NSMakeRect(0, 0, 640, 240);
  NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                                   backing:NSBackingStoreBuffered defer:NO];
  COTTerminalView *view = [[COTTerminalView alloc] initWithFrame:frame configuration:configuration];
  [window setContentView:view];
  COTTerminalSession *session = [view session];

  // Links: one to open, one whose scheme isn't one a click may open, and a URL in plain text beside them.
  Feed(session, @"\033]8;;https://example.org/osc8\033\\click here\033]8;;\033\\ "
                 "\033]8;;javascript:alert(1)\007bad\033]8;;\007 https://plain.example/x\r\n");
  Spin(0.2);
  if (getenv("COT_OSC_DEBUG")) std::cerr << [[[session visibleLines] componentsJoinedByString:@"|\n"] UTF8String] << "\n";
  expect([[[session visibleLines] objectAtIndex:0] hasPrefix:@"click here bad https://plain.example/x"], "the text");
  NSUInteger top = [session scrollbackLineCount];
  expect([[[session hyperlinkAtLine:top column:0] absoluteString] isEqualToString:@"https://example.org/osc8"],
         "the session finds the link under its first cell");
  expect([[[view linkAtRow:0 column:6] absoluteString] isEqualToString:@"https://example.org/osc8"],
         "and the view, under its text (which isn't a URL)");
  expect([view linkAtRow:0 column:10] == nil, "not the space after it");
  expect([session hyperlinkAtLine:top column:12] == nil && [view linkAtRow:0 column:12] == nil,
         "a javascript: link isn't one");
  expect([[[view linkAtRow:0 column:20] absoluteString] isEqualToString:@"https://plain.example/x"],
         "a URL in the text still is");

  // Scrolled into the scrollback and viewed there.
  for (int i = 0; i < 30; i++) Feed(session, @"more\r\n");
  Spin(0.2);
  expect([session scrollbackLineCount] > 0, "lines went into the scrollback");
  NSUInteger line = 0;
  for (NSUInteger i = 0; i < [session scrollbackLineCount]; i++) {
    if ([session hyperlinkAtLine:i column:0] != nil) line = i;
  }
  expect([[[session hyperlinkAtLine:line column:3] absoluteString] isEqualToString:@"https://example.org/osc8"],
         "the link, in the scrollback");
  [session setViewportOffset:[session maxViewportOffset]];
  Spin(0.2);
  expect([[[view linkAtRow:line column:3] absoluteString] isEqualToString:@"https://example.org/osc8"],
         "and from the view scrolled back to it");
  [session scrollToBottom];

  // Working directory and notifications.
  OSCRecorder *recorder = [[OSCRecorder alloc] init];
  recorder->directories = [[NSMutableArray alloc] init];
  recorder->notes = [[NSMutableArray alloc] init];
  [session setDelegate:recorder];  // the view's own delegate role isn't needed here
  [[NSNotificationCenter defaultCenter] addObserver:recorder selector:@selector(posted:)
                                               name:COTTerminalSessionWorkingDirectoryDidChangeNotification object:session];
  [[NSNotificationCenter defaultCenter] addObserver:recorder selector:@selector(posted:)
                                               name:COTTerminalSessionDesktopNotificationRequestNotification object:session];
  expect([session workingDirectory] == nil, "no working directory before the shell says");
  Feed(session, @"\033]7;file://host/home/me/a%20b\007\033]9;Build done\007\033]9;4;1;50\007"
                 "\033]777;notify;Title;Body\033\\");
  Spin(0.3);
  expect([recorder->directories count] == 1, "the directory reaches the delegate");
  expect([[[session workingDirectory] path] isEqualToString:@"/home/me/a b"], "and the session holds it");
  expect([recorder->notes count] == 2, "two notifications (not ConEmu's progress)");
  expect([[[recorder->notes objectAtIndex:0] objectAtIndex:0] isEqualToString:@""] &&
             [[[recorder->notes objectAtIndex:0] objectAtIndex:1] isEqualToString:@"Build done"],
         "OSC 9: a body");
  expect([[[recorder->notes objectAtIndex:1] objectAtIndex:0] isEqualToString:@"Title"] &&
             [[[recorder->notes objectAtIndex:1] objectAtIndex:1] isEqualToString:@"Body"],
         "OSC 777: title and body");
  expect(recorder->posted == 3, "each one posted as a notification too");

  [[NSNotificationCenter defaultCenter] removeObserver:recorder];
  [session setDelegate:view];
  [window close];
  [view release];
  [pool release];
  std::cout << "COTTerminalOSCTests passed\n";
  return 0;
}
