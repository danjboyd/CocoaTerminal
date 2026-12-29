// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTLinkOpenTask.h"

#include <set>
#include <string>
#include <vector>

#include "COTHostEnvironment.h"

static std::string COTUTF8(NSString *text) {
  const char *utf8 = [text UTF8String];
  return utf8 != NULL ? std::string(utf8) : std::string();
}

BOOL COTLinkOpenEnvironment(NSDictionary<NSString *, NSString *> *appEnvironment,
                            NSDictionary<NSString *, NSString *> **environment, NSString **directory) {
  *environment = nil;
  *directory = nil;
  std::vector<std::string> entries;
  for (NSString *name in appEnvironment) {
    entries.push_back(COTUTF8(name) + "=" + COTUTF8([appEnvironment objectForKey:name]));
  }
  // No deliberate names: the user's terminal configuration is for the shell, not for the link opener.
  cot::HostEnvironment host = cot::RestoreHostEnvironment(entries, std::set<std::string>());
  if (!host.applied) {
    return NO;
  }
  NSMutableDictionary *restored = [NSMutableDictionary dictionaryWithCapacity:host.environment.size()];
  for (const std::string &entry : host.environment) {
    std::string::size_type equals = entry.find('=');
    if (equals == std::string::npos || equals == 0) {
      continue;
    }
    NSString *name = [NSString stringWithUTF8String:entry.substr(0, equals).c_str()];
    NSString *value = [NSString stringWithUTF8String:entry.substr(equals + 1).c_str()];
    if (name != nil && value != nil) {
      [restored setObject:value forKey:name];
    }
  }
  *environment = restored;
  if (!host.workingDirectory.empty()) {
    NSString *path = [NSString stringWithUTF8String:host.workingDirectory.c_str()];
    BOOL isDirectory = NO;
    if (path != nil && [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory) {
      *directory = path;
    }
  }
  return YES;
}

NSTask *COTMakeLinkOpenTask(NSURL *url, NSDictionary<NSString *, NSString *> *appEnvironment) {
  NSTask *task = [[[NSTask alloc] init] autorelease];
  [task setLaunchPath:@"/usr/bin/xdg-open"];
  [task setArguments:[NSArray arrayWithObject:[url absoluteString]]];
  NSDictionary *environment = nil;
  NSString *directory = nil;
  if (COTLinkOpenEnvironment(appEnvironment, &environment, &directory)) {
    [task setEnvironment:environment];
    if (directory != nil) {
      [task setCurrentDirectoryPath:directory];
    }
  }
  return task;
}
