// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import <CocoaTerminal/COTPlatform.h>

@class COTTerminalTheme;

NS_ASSUME_NONNULL_BEGIN

/// Who gets a key the host's menu and the terminal both want, while the terminal view has the focus.
/// TerminalDefault: the terminal's program first (Ctrl+letter), then the view's own shortcuts (copy, paste, find, zoom,
/// scrolling), then the host's menu. HostPreferred: the host's main menu first; on GNUstep, where the Ctrl key is often
/// Command, a menu item on "c" then takes Ctrl+C from the program. TerminalExclusive: the program gets every key that
/// reaches the view; the view's shortcuts are off and the host's menu gets none.
/// Under the first two, the zoom keys (Ctrl with +, =, - or 0, on any layout) go to the host's menu first, and the
/// view zooms only when the menu doesn't take them.
/// Off macOS, Ctrl+Shift with a key that isn't a letter (Ctrl+Shift+- is Ctrl+_) never goes to the menu: GNUstep's menu
/// ignores Shift there, so its Ctrl+- item would take it.
typedef NS_ENUM(NSInteger, COTKeyboardCapturePolicy) {
  COTKeyboardCapturePolicyTerminalDefault = 0,
  COTKeyboardCapturePolicyHostPreferred = 1,
  COTKeyboardCapturePolicyTerminalExclusive = 2,
};

typedef NS_ENUM(NSInteger, COTTerminalExitBehavior) {
  COTTerminalExitBehaviorKeepOpen = 0,
  COTTerminalExitBehaviorCloseOwningWindow = 1,
  COTTerminalExitBehaviorTerminateApplication = 2,
};

// How the view draws: Cairo (GNUstep's own drawing) or OpenGL. OpenGL falls back to Cairo, saying why on stderr, when
// the machine has no OpenGL 3.3. Automatic, the default, uses OpenGL only where it can draw straight into the window
// (an NSOpenGLView GNUstep keeps with the view: on Windows, GNUstep with the glview-visibility fix) and the theme is
// opaque, and Cairo otherwise: drawn through an image, OpenGL costs about 5-6 ms a frame whatever the screen holds,
// which beats Cairo on colour-heavy screens but not on plain text. The COCOATERMINAL_RENDERER environment variable
// ("cairo", "gl" or "auto") overrides it.
typedef NS_ENUM(NSInteger, COTTerminalRenderer) {
  COTTerminalRendererCairo = 0,
  COTTerminalRendererOpenGL = 1,
  COTTerminalRendererAutomatic = 2,
};

typedef NS_ENUM(NSInteger, COTTerminalInputPolicy) {
  COTTerminalInputPolicyInteractive = 0,
  COTTerminalInputPolicyObserve = 1,
};
typedef NS_ENUM(NSInteger, COTTerminalSizingPolicy) {
  COTTerminalSizingPolicyFollowView = 0,
  COTTerminalSizingPolicyFixedGrid = 1,
};

@interface COTTerminalConfiguration : NSObject <NSCopying>

@property (nonatomic, copy) NSArray<NSString *> *shellCommand;
// Applied on top of the inherited process environment. Never passed to the
// child, from either source: TMUX, TMUX_PANE, STY, WINDOWID, AIMGR_*, and any
// name ending in _TOKEN, _SECRET or _KEY (the host app's credentials).
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *environment;
@property (nonatomic, copy) NSString *workingDirectory;
@property (nonatomic, copy) NSString *terminalType;
@property (nonatomic, retain) COTTerminalTheme *theme;
/// The theme's font. Setting it takes the font's face, and its point size as the theme's fontSize (so off macOS it's
/// drawn larger, as the theme's font is).
@property (nonatomic, retain) NSFont *font;
@property (nonatomic, retain) NSColor *foregroundColor;
@property (nonatomic, retain) NSColor *backgroundColor;
@property (nonatomic) NSUInteger scrollbackLineLimit;
@property (nonatomic) COTKeyboardCapturePolicy keyboardCapturePolicy;
/// Windows Terminal's clipboard keys, off by default. Ctrl+V pastes (bracketed if the program asked) instead of sending
/// 0x16, and Ctrl+C copies when there's a selection (then clears it) and sends ^C when there isn't. Only with no Shift or
/// Alt, and never under COTKeyboardCapturePolicyTerminalExclusive. Ctrl+Shift+C and Ctrl+Shift+V work either way.
@property (nonatomic) BOOL controlVPastes;
@property (nonatomic) BOOL controlCCopiesSelection;
@property (nonatomic) COTTerminalExitBehavior exitBehavior;
@property (nonatomic) COTTerminalRenderer renderer;

// Session construction freezes these policies and dimensions. Invalid values
// reject construction; changing a configuration cannot promote an observer.
@property (nonatomic) COTTerminalInputPolicy inputPolicy;
@property (nonatomic) COTTerminalSizingPolicy sizingPolicy;
@property (nonatomic) NSUInteger initialColumns;
@property (nonatomic) NSUInteger initialRows;

+ (instancetype)defaultConfiguration;

@end

NS_ASSUME_NONNULL_END
