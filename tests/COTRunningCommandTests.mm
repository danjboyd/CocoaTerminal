// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// -hasRunningCommand, on a real interactive shell: NO at the prompt, YES while a typed command runs, NO again once it
// has ended (it ends by itself after a few seconds). The app's "quit anyway?" warning depends on it.

#import <CocoaTerminal/CocoaTerminal.h>

#include <cstdlib>
#include <iostream>

static void expect(BOOL condition, const char *message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    std::exit(1);
  }
}

static BOOL runUntil(NSTimeInterval seconds, BOOL (^done)(void)) {
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while ([until timeIntervalSinceNow] > 0) {
    if (done()) return YES;
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  }
  return done();
}

static void send(COTTerminalSession *session, NSString *text) {
  [session sendInput:[text dataUsingEncoding:NSUTF8StringEncoding]];
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
#if defined(_WIN32)
  [configuration setShellCommand:[NSArray arrayWithObjects:@"cmd.exe", @"/d", @"/k", @"prompt COTREADY$G", nil]];
  NSString *command = @"ping -n 5 127.0.0.1\r";  // about four seconds
#else
  // An interactive sh has job control, so a command it runs gets its own foreground process group.
  [configuration setShellCommand:[NSArray arrayWithObjects:@"/bin/sh", @"-i", nil]];
  [configuration setEnvironment:[NSDictionary dictionaryWithObjectsAndKeys:@"COTREADY> ", @"PS1", nil]];
  NSString *command = @"sleep 4\r";
#endif
  COTTerminalSession *session = [[COTTerminalSession alloc] initWithConfiguration:configuration];
  NSError *error = nil;
  expect([session startWithError:&error], "the shell should start");
  expect(runUntil(15.0, ^BOOL {
           return [[[session visibleLines] componentsJoinedByString:@"\n"] rangeOfString:@"COTREADY"].location !=
                  NSNotFound;
         }),
         "the shell should show its prompt");
  runUntil(0.5, ^BOOL { return NO; });
  expect(![session hasRunningCommand], "at the prompt, no command is running");
  std::cout << "at the prompt: no command\n";

  send(session, command);
  expect(runUntil(10.0, ^BOOL { return [session hasRunningCommand]; }), "a typed command should count as running");
  std::cout << "while the command runs: running\n";

  expect(runUntil(20.0, ^BOOL { return ![session hasRunningCommand]; }),
         "once the command has ended, nothing should be running");
  std::cout << "after it ended: no command\n";

  [session terminate];
  expect(![session hasRunningCommand], "a terminated session runs nothing");
  [session release];
  [pool release];
  std::cout << "PASS\n";
  return 0;
}
