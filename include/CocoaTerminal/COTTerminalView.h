// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import <CocoaTerminal/COTPlatform.h>
#import <CocoaTerminal/COTTerminalSession.h>

@class COTTerminalConfiguration;

NS_ASSUME_NONNULL_BEGIN

extern NSString *const COTTerminalViewDidExitNotification;
// Posted on the main thread at most once per repaint tick when the screen changed, whether or not the view is visible
// (a host can mark a hidden tab as having new output). The object is the view.
extern NSString *const COTTerminalViewDidUpdateScreenNotification;
extern NSString *const COTTerminalExitStatusUserInfoKey;

@interface COTTerminalView : NSView <COTTerminalDelegate>

@property (nonatomic, readonly, retain) COTTerminalSession *session;

- (instancetype)initWithFrame:(NSRect)frameRect configuration:(COTTerminalConfiguration *)configuration;
- (instancetype)initWithFrame:(NSRect)frameRect;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;

- (BOOL)startTerminalWithError:(NSError **)error;
- (nullable NSData *)PNGRepresentationWithError:(NSError **)error;
- (void)zoomIn;
- (void)zoomOut;
- (void)resetZoom;
/// Applies a theme to a view that may already be running: a copy of it becomes the session's theme and the new base
/// size for zoom (any zoom is reset). The cells are measured again, a running session is resized to fit (the program
/// gets SIGWINCH), and the view redraws. Colours, palette and cursor style apply on the next draw.
- (void)applyTheme:(COTTerminalTheme *)theme;
- (NSString *)selectedText;
- (void)copySelection;
- (void)pasteFromClipboard;
- (void)clearSelection;
- (void)selectAll;
/// Counters and how the view draws. Supported keys:
/// - @"renderer": @"opengl" or @"cairo", whichever drew the last frame (OpenGL falls back to Cairo when it can't run);
/// - @"glPresentation": @"window" (OpenGL straight into the window), @"image" (rendered off screen and drawn as an
///   image; always so inside a scroll view, which can't clip a window) or @"none" (Cairo);
/// - @"drawCalls", @"screenUpdates", @"dirtyRows", @"fullRedraws" (NSNumber counts) and @"maxFPS" (the repaint cap).
/// COCOATERMINAL_PERF_LOG=1 also logs them to stderr.
- (NSDictionary *)performanceSnapshot;

/// Search through the scrollback and the screen. -findPrevious: looks up (towards older output) and -findNext: down;
/// both wrap round. A new text starts from the end, so -findPrevious: first finds the newest match. The match is
/// scrolled into view and selected (so -copySelection copies it). NO, with the selection cleared, when there's none.
- (BOOL)findPrevious:(NSString *)text;
- (BOOL)findNext:(NSString *)text;
/// Whether searches match case; NO (the default) ignores it for ASCII letters.
@property (nonatomic) BOOL findCaseSensitive;
/// A find field at the top right of the view (Ctrl+Shift+F, or Cmd+Shift+F on a Mac). Typing searches as you go;
/// Enter finds the next older match, Shift+Enter the next newer one, Esc closes it.
- (void)showFindBar;
- (void)hideFindBar;
@property (nonatomic, readonly, getter=isFindBarVisible) BOOL findBarVisible;

/// The link (http, https, ftp, file or mailto URL) at a cell of the view, or nil: one the program wrote there (OSC 8,
/// see -[COTTerminalSession hyperlinkAtLine:column:]), else a URL in the text. Ctrl-click (Cmd-click on a Mac) opens
/// it with -openLink:. On Windows, -openLink: opens the folder of a file link to something runnable, never the file.
- (nullable NSURL *)linkAtRow:(NSUInteger)row column:(NSUInteger)column;
/// The link under the mouse pointer, which the view underlines, or nil. (The view has its window send mouse-moved
/// events.)
@property (nonatomic, readonly, nullable) NSURL *hoveredLink;
/// Opens a link in the system's browser or mail program. A subclass can override it to open links its own way.
- (BOOL)openLink:(NSURL *)url;

/// Shell integration (OSC 133, see COTTerminalSession): scrolls so the previous (older) or next prompt is at the top of
/// the view; past the last prompt, -scrollToNextPrompt returns to the live screen. NO if there's no prompt that way.
/// Cmd+Shift+Up and Down (Ctrl+Shift on GNUstep) do the same.
- (BOOL)scrollToPreviousPrompt;
- (BOOL)scrollToNextPrompt;

@end

NS_ASSUME_NONNULL_END
