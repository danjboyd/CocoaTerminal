// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// COTLinkOpenEnvironment / COTMakeLinkOpenTask: the xdg-open task a clicked link starts gets the user's environment
// back inside a gnustep-packager AppImage, and is unchanged outside one. Synthetic environments only: the task is
// built and inspected, NEVER launched (no xdg-open, browser or other process), and no file is written.

#import <Foundation/Foundation.h>

#include <cstdio>

#import "COTLinkOpenTask.h"

static int failures = 0;
static int controlFailures = 0;
static int checks = 0;

static void check(const char *name, BOOL ok, BOOL control, NSString *detail) {
  ++checks;
  std::printf("%s: %s%s%s\n", ok ? "ok" : (control ? "CONTROL FAILED" : "FAILED"), name, detail ? " -- " : "",
              detail ? [detail UTF8String] : "");
  if (!ok) {
    if (control) {
      ++controlFailures;
    } else {
      ++failures;
    }
  }
}

// What AppRun leaves in the app's environment: its own PATH, LD_LIBRARY_PATH and GNUstep/fontconfig values, the
// saved host values, and its bookkeeping.
static NSDictionary *AppImageEnvironment(NSString *hostPwd) {
  return [NSDictionary dictionaryWithObjectsAndKeys:
      @"/home/user", @"HOME",
      @"/tmp/.mount_X/runtime/bin:/tmp/.mount_X/runtime/System/Tools:/usr/bin", @"PATH",
      @"/tmp/.mount_X/runtime/lib:/tmp/.mount_X/runtime/System/Library/Libraries", @"LD_LIBRARY_PATH",
      @"/tmp/.mount_X/runtime/System/GNUstep.conf", @"GNUSTEP_CONFIG_FILE",
      @"/tmp/.mount_X/fonts", @"FONTCONFIG_PATH",
      @"PATH LD_LIBRARY_PATH", @"GP_HOST_VARS",
      @"/usr/local/bin:/usr/bin:/bin", @"GP_HOST_PATH",
      @"/opt/host/lib", @"GP_HOST_LD_LIBRARY_PATH",
      @"GNUSTEP_CONFIG_FILE FONTCONFIG_PATH", @"GP_HOST_UNSET",
      hostPwd, @"GP_HOST_PWD",
      @"/tmp/.mount_X", @"APPDIR",
      @"/home/user/CocoaTerminal.AppImage", @"APPIMAGE",
      @"CocoaTerminal.AppImage", @"ARGV0",
      @"/home/user/projects", @"OWD",
      @"1", @"COT_TEST_MARKER",
      nil];
}

static BOOL HasHostBookkeeping(NSDictionary *environment) {
  for (NSString *name in environment) {
    if ([name hasPrefix:@"GP_HOST_"] || [name isEqualToString:@"APPDIR"] || [name isEqualToString:@"APPIMAGE"] ||
        [name isEqualToString:@"ARGV0"] || [name isEqualToString:@"OWD"] ||
        [name isEqualToString:@"GP_USER_RUNTIME_DIR"]) {
      return YES;
    }
  }
  return NO;
}

int main(void) {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  NSURL *url = [NSURL URLWithString:@"https://example.com/a?b=c"];

  // Control: the marker this test puts in its synthetic environments isn't in the process's own, so a task that
  // inherits the process's environment can be told apart from one given the synthetic one.
  check("control: the test marker isn't in the process's environment",
        [[[NSProcessInfo processInfo] environment] objectForKey:@"COT_TEST_MARKER"] == nil, YES, nil);

  {  // A1: inside an AppImage the opener gets the host's values back and none of AppRun's.
    NSDictionary *environment = nil;
    NSString *directory = nil;
    BOOL applied = COTLinkOpenEnvironment(AppImageEnvironment(@"/"), &environment, &directory);
    check("A1 inside an AppImage the environment is restored", applied && environment != nil, NO, nil);
    check("A1 PATH is the host's", [[environment objectForKey:@"PATH"] isEqualToString:@"/usr/local/bin:/usr/bin:/bin"],
          NO, [environment objectForKey:@"PATH"]);
    check("A1 LD_LIBRARY_PATH is the host's, not the bundled runtime's",
          [[environment objectForKey:@"LD_LIBRARY_PATH"] isEqualToString:@"/opt/host/lib"], NO,
          [environment objectForKey:@"LD_LIBRARY_PATH"]);
    check("A1 names unset on the host are removed (GNUstep config, fontconfig)",
          [environment objectForKey:@"GNUSTEP_CONFIG_FILE"] == nil && [environment objectForKey:@"FONTCONFIG_PATH"] == nil,
          NO, nil);
    check("A1 no GP_HOST_*, APPDIR, APPIMAGE, ARGV0 or OWD is left", !HasHostBookkeeping(environment), NO, nil);
    check("A1 unrelated variables are kept", [[environment objectForKey:@"HOME"] isEqualToString:@"/home/user"] &&
                                                 [[environment objectForKey:@"COT_TEST_MARKER"] isEqualToString:@"1"],
          NO, nil);
    check("A1 the host's directory, when it exists, is the opener's", [directory isEqualToString:@"/"], NO, directory);
  }

  {  // A2: a host directory that has gone since is skipped; the environment is still restored.
    NSDictionary *environment = nil;
    NSString *directory = nil;
    BOOL applied = COTLinkOpenEnvironment(AppImageEnvironment(@"/cot-link-open-test/no-such-directory"), &environment,
                                          &directory);
    check("A2 a missing host directory is skipped", applied && environment != nil && directory == nil, NO, directory);
  }

  {  // T1: the task built for a link: xdg-open with the URL, given the restored environment and directory.
    NSTask *task = COTMakeLinkOpenTask(url, AppImageEnvironment(@"/"));
    check("T1 the task runs /usr/bin/xdg-open", [[task launchPath] isEqualToString:@"/usr/bin/xdg-open"], NO,
          [task launchPath]);
    check("T1 with the link as its one argument",
          [[task arguments] isEqualToArray:[NSArray arrayWithObject:@"https://example.com/a?b=c"]], NO,
          [[task arguments] description]);
    NSDictionary *environment = [task environment];
    check("T1 its environment is the restored one",
          [[environment objectForKey:@"LD_LIBRARY_PATH"] isEqualToString:@"/opt/host/lib"] &&
              !HasHostBookkeeping(environment),
          NO, [environment objectForKey:@"LD_LIBRARY_PATH"]);
    check("T1 its directory is the host's", [[task currentDirectoryPath] isEqualToString:@"/"], NO,
          [task currentDirectoryPath]);
  }

  {  // N1: outside an AppImage nothing is set: the task inherits the app's environment and directory, as before.
    NSMutableDictionary *plain = [NSMutableDictionary dictionaryWithDictionary:AppImageEnvironment(@"/")];
    [plain removeObjectForKey:@"GP_HOST_VARS"];
    NSDictionary *environment = nil;
    NSString *directory = nil;
    BOOL applied = COTLinkOpenEnvironment(plain, &environment, &directory);
    check("N1 without GP_HOST_VARS nothing is restored", !applied && environment == nil && directory == nil, NO, nil);
    NSTask *task = COTMakeLinkOpenTask(url, plain);
    check("N1 the task still runs xdg-open with the link",
          [[task launchPath] isEqualToString:@"/usr/bin/xdg-open"] &&
              [[task arguments] isEqualToArray:[NSArray arrayWithObject:@"https://example.com/a?b=c"]],
          NO, nil);
    check("N1 the task isn't given the synthetic environment (it inherits the app's)",
          [[task environment] objectForKey:@"COT_TEST_MARKER"] == nil, NO, nil);
  }

  std::printf("COTLinkOpenTaskTests: %d checks, %d failed, %d controls failed\n", checks, failures, controlFailures);
  [pool release];
  return controlFailures ? 2 : (failures ? 1 : 0);
}
