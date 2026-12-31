// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// The Preferences window (app/Preferences.trellis, laid out by Trellis). Each control writes one config.toml key in
// place (COTTomlSet: the rest of the file, comments included, is kept); the app's config watcher then applies it as
// it applies any save. The file is the source of truth: the window reads it again each time it's shown.
@interface COTPreferencesController : NSObject <NSWindowDelegate>

// `writeHandler` is called on the main thread after each save, with the file's path (the app reloads from it, and
// starts watching it when it's new).
- (instancetype)initWithWriteHandler:(void (^)(NSString *path))writeHandler;
- (void)showWindow;

// Where Preferences writes: the config the app reads, unless that's Alacritty's file (kept for Alacritty; its
// settings are copied into CocoaTerminal's own file first), else CocoaTerminal's own path, created when needed.
+ (NSString *)writablePathForCurrentPath:(nullable NSString *)current;

// Outlets (Preferences.trellis ids).
@property (nonatomic, strong, nullable) NSSegmentedControl *panes;
@property (nonatomic, strong, nullable) NSPopUpButton *theme;
@property (nonatomic, strong, nullable) NSPopUpButton *menus;
@property (nonatomic, strong, nullable) NSPopUpButton *scheme;
@property (nonatomic, strong, nullable) NSTextField *fontFamily;
@property (nonatomic, strong, nullable) NSTextField *fontSize;
@property (nonatomic, strong, nullable) NSSlider *opacity;
@property (nonatomic, strong, nullable) NSTextField *opacityValue;
@property (nonatomic, strong, nullable) NSPopUpButton *drawing;
@property (nonatomic, strong, nullable) NSTextField *message;
@property (nonatomic, strong, nullable) NSTextField *configPath;
@property (nonatomic, strong, nullable) NSView *page;
@property (nonatomic, strong, nullable) NSView *restartRow;

- (IBAction)themeChanged:(nullable id)sender;
- (IBAction)menusChanged:(nullable id)sender;
- (IBAction)schemeChanged:(nullable id)sender;
- (IBAction)fontChanged:(nullable id)sender;
- (IBAction)opacityChanged:(nullable id)sender;
- (IBAction)drawingChanged:(nullable id)sender;
- (IBAction)openConfigFile:(nullable id)sender;
- (IBAction)openReference:(nullable id)sender;
// Starts a new CocoaTerminal (the AppImage again, when running from one) and quits this one, after asking: the window
// theme and menu style are read only at launch.
- (IBAction)restartApp:(nullable id)sender;
// Close Tab and Close Window, with Preferences in front, close Preferences.
- (IBAction)closeTab:(nullable id)sender;
- (IBAction)closeWindow:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
