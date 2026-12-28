// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTAppConfigStore.h"
#import "COTConfigLoader.h"

// What -checkForChange compares: the file's size and modification time, or "missing".
static NSString *COTFileSignature(NSString *path) {
  if (path == nil) {
    return @"none";
  }
  NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
  if (attributes == nil) {
    return @"missing";
  }
  return [NSString stringWithFormat:@"%llu@%.6f", [[attributes objectForKey:NSFileSize] unsignedLongLongValue],
                                    [[attributes objectForKey:NSFileModificationDate] timeIntervalSinceReferenceDate]];
}

@implementation COTAppConfigStore {
  NSString *_path;
  COTTerminalConfiguration *_configuration;
  NSString *_lastError;
  NSString *_loadedSignature;   // the file as last loaded (or refused)
  NSString *_pendingSignature;  // a change seen once, waiting to look the same again
}

@synthesize path = _path;
@synthesize lastError = _lastError;

+ (NSString *)defaultConfigPath {
  NSFileManager *fm = [NSFileManager defaultManager];
  NSDictionary *env = [[NSProcessInfo processInfo] environment];
  NSString *override = [env objectForKey:@"COCOATERMINAL_CONFIG"];
  if ([override length] > 0 && [fm fileExistsAtPath:override]) {
    return override;
  }
#if defined(_WIN32)
  NSString *appData = [env objectForKey:@"APPDATA"];
  if ([appData length] > 0) {
    NSString *own = [[appData stringByAppendingPathComponent:@"CocoaTerminal"] stringByAppendingPathComponent:@"config.toml"];
    if ([fm fileExistsAtPath:own]) {
      return own;
    }
  }
#endif
  return [COTConfigLoader defaultConfigPath];
}

- (instancetype)initWithPath:(NSString *)path {
  self = [super init];
  if (self != nil) {
    _path = [path copy];
    _configuration = [[COTTerminalConfiguration defaultConfiguration] copy];
    NSString *signature = COTFileSignature(_path);
    [self loadWithSignature:signature];
  }
  return self;
}

- (COTTerminalConfiguration *)configuration {
  return [[_configuration copy] autorelease];
}

// Loads the file as it is now. YES if it loaded cleanly (or is missing: the defaults).
- (BOOL)loadWithSignature:(NSString *)signature {
  [_loadedSignature release];
  _loadedSignature = [signature copy];
  [_pendingSignature release];
  _pendingSignature = nil;

  COTTerminalConfiguration *fresh = [[[COTTerminalConfiguration defaultConfiguration] copy] autorelease];
  if (_path != nil && ![signature isEqualToString:@"missing"]) {
    NSError *error = nil;
    NSString *content = [NSString stringWithContentsOfFile:_path encoding:NSUTF8StringEncoding error:&error];
    if (content == nil) {
      [self setError:[NSString stringWithFormat:@"%@: can't be read as UTF-8 text", _path]];
      return NO;
    }
    NSArray *problems = nil;
    NSDictionary *parsed = [COTConfigLoader parseString:content problems:&problems];
    if ([problems count] > 0) {
      [self setError:[NSString stringWithFormat:@"%@: %@", _path, [problems componentsJoinedByString:@"; "]]];
      return NO;
    }
    [COTConfigLoader applyConfig:parsed toConfiguration:fresh];
  }
  [_configuration release];
  _configuration = [fresh retain];
  [self setError:nil];
  return YES;
}

- (void)setError:(NSString *)error {
  if (error != _lastError) {
    [_lastError release];
    _lastError = [error copy];
  }
}

- (BOOL)checkForChange {
  NSString *signature = COTFileSignature(_path);
  if ([signature isEqualToString:_loadedSignature]) {
    [_pendingSignature release];
    _pendingSignature = nil;
    return NO;
  }
  if (![signature isEqualToString:_pendingSignature]) {
    [_pendingSignature release];
    _pendingSignature = [signature copy];
    return NO;  // first sight of this version: wait one more check
  }
  return [self loadWithSignature:signature];
}

- (void)dealloc {
  [_path release];
  [_configuration release];
  [_lastError release];
  [_loadedSignature release];
  [_pendingSignature release];
  [super dealloc];
}

@end
