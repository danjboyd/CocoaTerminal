// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#import "COTTerminalWindowController.h"

#import "COTTabStripView.h"
#include "COTTabModel.h"

#include <string>

static std::string COTStd(NSString *string) {
  const char *utf8 = [string UTF8String];
  return utf8 != NULL ? std::string(utf8) : std::string();
}

static NSString *COTNS(const std::string &string) {
  return [NSString stringWithUTF8String:string.c_str()] ?: @"";
}

// The shell's name for a tab with no title yet: the configured command's program, else $SHELL's, else "Shell".
static std::string COTShellName(COTTerminalConfiguration *configuration) {
  NSArray *command = [configuration shellCommand];
  NSString *shell = [command count] > 0 ? [command objectAtIndex:0] : nil;
  if ([shell length] == 0) shell = [[[NSProcessInfo processInfo] environment] objectForKey:@"SHELL"];
  NSString *name = [shell length] > 0 ? [[shell lastPathComponent] stringByDeletingPathExtension] : nil;
  return COTStd([name length] > 0 ? name : @"Shell");
}

@interface COTTerminalWindowController () <COTTabStripViewDelegate>
@end

// Apple's window tabbing, called through the runtime: GNUstep's headers don't declare it (the theme's shared code adds
// it at run time), and on macOS it's always there.
static void COTSetWindowTabbing(NSWindow *window) {
  SEL identifier = NSSelectorFromString(@"setTabbingIdentifier:");
  SEL mode = NSSelectorFromString(@"setTabbingMode:");
  if ([window respondsToSelector:identifier]) {
    [window performSelector:identifier withObject:@"CocoaTerminal"];
  }
  if ([window respondsToSelector:mode]) {
    typedef void (*SetMode)(id, SEL, NSInteger);
    // Automatic, not Preferred: Preferred would also put New Window's window in the group. Tabs are added explicitly.
    ((SetMode)[window methodForSelector:mode])(window, mode, 0);  // NSWindowTabbingModeAutomatic
  }
}

static BOOL COTAddTabbedWindow(NSWindow *window, NSWindow *added) {
  SEL add = NSSelectorFromString(@"addTabbedWindow:ordered:");
  if (![window respondsToSelector:add]) return NO;
  typedef void (*AddTab)(id, SEL, NSWindow *, NSInteger);
  // The constant, not Apple's value 1: GNUstep's NSWindowOrderingMode starts at NSWindowAbove = 0, so 1 is Below.
  ((AddTab)[window methodForSelector:add])(window, add, added, NSWindowAbove);
  return YES;
}

@implementation COTTerminalWindowController {
  id<COTTerminalWindowControllerOwner> _owner;  // not retained: the owner holds us
  COTTerminalConfiguration *_configuration;     // copied per tab
  NSWindow *_window;
  COTTabStripView *_strip;
  cot::TabModel _tabs;
  NSMutableDictionary *_views;  // NSNumber (tab id) -> COTTerminalView; hidden tabs' views live here, off the window
  BOOL _closed;
}

@synthesize window = _window;

+ (BOOL)usesWindowTabbing {
  static int decided = -1;
  if (decided < 0) {
    NSString *choice = [[[NSProcessInfo processInfo] environment] objectForKey:@"COCOATERMINAL_TABS"];
    decided = ![[choice lowercaseString] isEqualToString:@"strip"] &&
              [NSWindow instancesRespondToSelector:NSSelectorFromString(@"addTabbedWindow:ordered:")];
  }
  return decided == 1;
}

- (instancetype)initWithConfiguration:(COTTerminalConfiguration *)configuration
                                owner:(id<COTTerminalWindowControllerOwner>)owner {
  self = [super init];
  if (self == nil) {
    return nil;
  }
  _owner = owner;
  _configuration = [configuration copy];
  // A shell ending closes its own tab, which this controller does; the view itself keeps its window open.
  [_configuration setExitBehavior:COTTerminalExitBehaviorKeepOpen];
  _views = [[NSMutableDictionary alloc] init];

  _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 900, 560)
                                        styleMask:(NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask |
                                                   NSMiniaturizableWindowMask)
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
  [_window setReleasedWhenClosed:NO];
  [_window setTitle:@"CocoaTerminal"];
  if ([[self class] usesWindowTabbing]) COTSetWindowTabbing(_window);
  NSRect content = [[_window contentView] bounds];
  CGFloat stripHeight = [COTTabStripView preferredHeight];
  _strip = [[COTTabStripView alloc]
    initWithFrame:NSMakeRect(0, NSHeight(content) - stripHeight, NSWidth(content), stripHeight)];
  [_strip setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [_strip setDelegate:self];
  [_window setDelegate:self];
  [self addTabSelecting:YES];
  return self;
}

#pragma mark Tabs

- (COTTerminalView *)viewForTab:(cot::TabModel::TabId)tab {
  return [_views objectForKey:[NSNumber numberWithUnsignedLongLong:tab]];
}

- (cot::TabModel::TabId)tabForView:(COTTerminalView *)view {
  for (NSNumber *key in _views) {
    if ([_views objectForKey:key] == view) return [key unsignedLongLongValue];
  }
  return cot::TabModel::NoTab;
}

- (COTTerminalView *)terminalView {
  return [self viewForTab:_tabs.selected()];
}

- (NSUInteger)tabCount {
  return _tabs.count();
}

- (NSUInteger)runningCommandCount {
  NSUInteger count = 0;
  for (COTTerminalView *view in [_views allValues]) {
    if ([[view session] hasRunningCommand]) count++;
  }
  return count;
}

- (BOOL)isTabStripVisible {
  return [_strip superview] != nil;
}

// A new tab's view and session, observed. The caller starts the shell.
- (COTTerminalView *)addTabSelecting:(BOOL)select {
  (void)select;  // a new tab is always selected (COTTabModel.h)
  COTTerminalConfiguration *own = [[_configuration copy] autorelease];
  cot::TabModel::TabId tab = _tabs.add(COTShellName(own));
  COTTerminalView *view = [[[COTTerminalView alloc] initWithFrame:[[_window contentView] bounds]
                                                     configuration:own] autorelease];
  [_views setObject:view forKey:[NSNumber numberWithUnsignedLongLong:tab]];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center addObserver:self selector:@selector(terminalTitleDidChange:)
                 name:@"COTTerminalSessionTitleDidChangeNotification" object:[view session]];
  [center addObserver:self selector:@selector(terminalDidExit:) name:COTTerminalViewDidExitNotification object:view];
  [center addObserver:self selector:@selector(terminalDidUpdate:) name:COTTerminalViewDidUpdateScreenNotification
               object:view];
  [self showSelectedTab];
  return view;
}

// Puts the selected tab's view in the window and takes the others out (a hidden OpenGL view can still own a child
// window on GNUstep/Windows, so hiding isn't enough); shows the strip from the second tab; follows the title.
- (void)showSelectedTab {
  if (_closed) return;
  NSView *content = [_window contentView];
  NSRect bounds = [content bounds];
  BOOL strip = _tabs.stripVisible() && ![[self class] usesWindowTabbing];
  CGFloat stripHeight = strip ? [COTTabStripView preferredHeight] : 0;
  if (strip && [_strip superview] != content) {
    [_strip setFrame:NSMakeRect(0, NSHeight(bounds) - stripHeight, NSWidth(bounds), stripHeight)];
    [content addSubview:_strip];
  } else if (!strip && [_strip superview] != nil) {
    [_strip removeFromSuperview];
  }
  COTTerminalView *selected = [self terminalView];
  for (COTTerminalView *view in [_views allValues]) {
    if (view != selected && [view superview] != nil) [view removeFromSuperview];
  }
  if (selected != nil) {
    [selected setFrame:NSMakeRect(0, 0, NSWidth(bounds), NSHeight(bounds) - stripHeight)];
    [selected setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    if ([selected superview] != content) [content addSubview:selected];
    [_window makeFirstResponder:selected];
  }
  [self refreshStrip];
}

- (void)refreshStrip {
  NSMutableArray *items = [NSMutableArray array];
  for (const cot::TabModel::Tab &tab : _tabs.tabs()) {
    COTTabStripItem *item = [[[COTTabStripItem alloc] init] autorelease];
    [item setLabel:COTNS(_tabs.label(tab.id))];
    [item setMarked:tab.marked];
    [item setSelected:tab.id == _tabs.selected()];
    [items addObject:item];
  }
  [_strip setItems:items];
  if (!_tabs.empty()) [_window setTitle:COTNS(_tabs.windowTitle())];
}

- (BOOL)startTab:(cot::TabModel::TabId)tab error:(NSError **)error {
  return [[self viewForTab:tab] startTerminalWithError:error];
}

// Ends a tab's session and drops its view. The last tab closing closes the window.
- (void)closeTabWithId:(cot::TabModel::TabId)tab {
  COTTerminalView *view = [self viewForTab:tab];
  if (view == nil) return;
  [[view retain] autorelease];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center removeObserver:self name:nil object:view];
  [center removeObserver:self name:nil object:[view session]];
  if ([[view session] isRunning]) [[view session] terminate];
  [view removeFromSuperview];
  [_views removeObjectForKey:[NSNumber numberWithUnsignedLongLong:tab]];
  _tabs.close(tab);
  if (_tabs.empty()) {
    [self close];
  } else {
    [self showSelectedTab];
  }
}

- (void)terminalTitleDidChange:(NSNotification *)note {
  NSString *title = [[note userInfo] objectForKey:@"title"];
  for (NSNumber *key in _views) {
    if ([[_views objectForKey:key] session] == [note object]) {
      _tabs.setTitle([key unsignedLongLongValue], COTStd(title ?: @""));
      [self refreshStrip];
      return;
    }
  }
}

- (void)terminalDidExit:(NSNotification *)note {
  cot::TabModel::TabId tab = [self tabForView:[note object]];
  if (tab == cot::TabModel::NoTab) return;
  // Not inside the view's own exit callback: close the tab on the next turn.
  [self performSelector:@selector(closeTabNumber:) withObject:[NSNumber numberWithUnsignedLongLong:tab] afterDelay:0];
}

- (void)closeTabNumber:(NSNumber *)tab {
  [self closeTabWithId:[tab unsignedLongLongValue]];
}

- (void)terminalDidUpdate:(NSNotification *)note {
  cot::TabModel::TabId tab = [self tabForView:[note object]];
  if (tab != cot::TabModel::NoTab && tab != _tabs.selected()) {
    const cot::TabModel::Tab *before = _tabs.tab(tab);
    bool wasMarked = before != nullptr && before->marked;
    _tabs.noteActivity(tab);
    if (!wasMarked) [self refreshStrip];
  }
}

#pragma mark Strip

- (void)tabStrip:(COTTabStripView *)strip didSelectTabAtIndex:(NSUInteger)index {
  (void)strip;
  if (index < _tabs.count() && _tabs.select(_tabs.tabs()[index].id)) [self showSelectedTab];
}

- (void)tabStrip:(COTTabStripView *)strip didCloseTabAtIndex:(NSUInteger)index {
  (void)strip;
  if (index < _tabs.count()) [self closeTabWithId:_tabs.tabs()[index].id];
}

- (void)tabStripDidRequestNewTab:(COTTabStripView *)strip {
  (void)strip;
  [self newTab:nil];
}

#pragma mark Window

- (BOOL)showAndStartWithError:(NSError **)error {
  [_window makeKeyAndOrderFront:nil];
  if (![self startTab:_tabs.selected() error:error]) {
    [self close];
    return NO;
  }
  return YES;
}

- (void)applyTheme:(COTTerminalTheme *)theme {
  if (_closed) return;
  [_configuration setTheme:theme];
  for (COTTerminalView *view in [_views allValues]) {
    [view applyTheme:theme];
  }
  [self refreshStrip];
}

- (void)close {
  if (_closed) {
    return;
  }
  [_window close];  // -windowWillClose: does the teardown
}

- (void)windowWillClose:(NSNotification *)notification {
  (void)notification;
  if (_closed) {
    return;
  }
  _closed = YES;
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  for (COTTerminalView *view in [_views allValues]) {
    if ([[view session] isRunning]) [[view session] terminate];
  }
  [_window setDelegate:nil];
  // Released by the owner on the next turn: this is still inside the window's close.
  [[self retain] autorelease];
  [_owner terminalWindowControllerDidClose:self];
}

#pragma mark Menu actions

- (IBAction)newTab:(id)sender {
  (void)sender;
  if (_closed) return;
  if ([[self class] usesWindowTabbing]) {
    // A window of its own, joined to this window's tab group; the theme draws the bar.
    COTTerminalWindowController *added = [_owner makeTerminalWindowControllerForTab];
    if (added == nil) return;
    COTAddTabbedWindow(_window, [added window]);
    NSError *error = nil;
    if (![added showAndStartWithError:&error]) {
      fprintf(stderr, "CocoaTerminal: the shell didn't start: %s\n", [[error localizedDescription] UTF8String]);
    }
    return;
  }
  [self addTabSelecting:YES];
  cot::TabModel::TabId tab = _tabs.selected();
  NSError *error = nil;
  if (![self startTab:tab error:&error]) {
    fprintf(stderr, "CocoaTerminal: the shell didn't start: %s\n", [[error localizedDescription] UTF8String]);
    [self closeTabWithId:tab];
  }
}

- (IBAction)closeTab:(id)sender {
  (void)sender;
  [self closeTabWithId:_tabs.selected()];
}

// The theme's "+": the new window is only made and shown. The shared tabbing code remembers whose "+" was pressed and
// adds the first window ordered in during this call to that group itself; adding it here as well clashed (no tab
// opened under WinUI).
- (IBAction)newWindowForTab:(id)sender {
  (void)sender;
  if (_closed) return;
  if (![[self class] usesWindowTabbing]) {
    [self newTab:nil];
    return;
  }
  COTTerminalWindowController *added = [_owner makeTerminalWindowControllerForTab];
  if (added == nil) return;
  NSError *error = nil;
  if (![added showAndStartWithError:&error]) {
    fprintf(stderr, "CocoaTerminal: the shell didn't start: %s\n", [[error localizedDescription] UTF8String]);
  }
}

- (IBAction)closeWindow:(id)sender {
  (void)sender;
  [self close];
}

- (IBAction)selectNextTab:(id)sender {
  (void)sender;
  if (_tabs.count() < 2) return;
  _tabs.selectNext();
  [self showSelectedTab];
}

- (IBAction)selectPreviousTab:(id)sender {
  (void)sender;
  if (_tabs.count() < 2) return;
  _tabs.selectPrevious();
  [self showSelectedTab];
}

- (IBAction)zoomIn:(id)sender {
  (void)sender;
  [[self terminalView] zoomIn];
}

- (IBAction)zoomOut:(id)sender {
  (void)sender;
  [[self terminalView] zoomOut];
}

- (IBAction)resetZoom:(id)sender {
  (void)sender;
  [[self terminalView] resetZoom];
}

- (IBAction)showFind:(id)sender {
  (void)sender;
  [[self terminalView] showFindBar];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
  SEL action = [item action];
  if (action == @selector(selectNextTab:) || action == @selector(selectPreviousTab:)) {
    return [[self class] usesWindowTabbing] || _tabs.count() >= 2;  // with tabbing, the window acts on its group
  }
  return !_closed;
}

- (void)dealloc {
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [_window setDelegate:nil];
  [_strip setDelegate:nil];
  [_strip release];
  [_views release];
  [_configuration release];
  [_window release];
  [super dealloc];
}

@end
