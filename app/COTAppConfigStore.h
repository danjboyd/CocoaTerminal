// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

#import <CocoaTerminal/CocoaTerminal.h>

NS_ASSUME_NONNULL_BEGIN

// The app's config file: where it is, the last configuration that loaded cleanly, and reloading when it changes.
// A file that's missing gives the defaults. One that can't be read or has a line that doesn't parse is refused as a
// whole: the last good configuration stays, and -lastError says why. A change is applied only once the file has
// looked the same on two checks in a row, so a save caught halfway (truncated, or being written) isn't read.
@interface COTAppConfigStore : NSObject

// Where the app reads its config, in order: $COCOATERMINAL_CONFIG; on Windows %APPDATA%\CocoaTerminal\config.toml;
// then $XDG_CONFIG_HOME (or ~/.config)/cocoaterminal/config.toml; then Alacritty's alacritty.toml. The first that
// exists, or nil.
+ (nullable NSString *)defaultConfigPath;

// A store for one file (nil: none, always the defaults). Loads it once.
- (instancetype)initWithPath:(nullable NSString *)path;

@property (nonatomic, readonly, copy, nullable) NSString *path;

// A copy of the last configuration that loaded cleanly (the defaults until one has).
- (COTTerminalConfiguration *)configuration;

// Why the last load or reload was refused, or nil if it succeeded.
@property (nonatomic, readonly, copy, nullable) NSString *lastError;

// Looks at the file once (call it from a timer). YES when a changed file has now loaded cleanly and -configuration
// is new; NO when nothing changed, the change hasn't settled yet, or it was refused (see -lastError).
- (BOOL)checkForChange;

// After -checkForChange returned YES: whether the new configuration's theme differs from the one before. A save that
// changes only the shell or the scrollback doesn't touch open windows, so their zoom stays.
@property (nonatomic, readonly) BOOL themeChanged;

// Whether two themes look the same: font family and size, colours, cursor style, insets, line spacing, opacity.
+ (BOOL)theme:(COTTerminalTheme *)one looksLike:(COTTerminalTheme *)other;

@end

NS_ASSUME_NONNULL_END
