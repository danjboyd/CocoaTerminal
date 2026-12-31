// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// Built with -fobjc-arc, as Trellis is; the rest of the app is manual retain/release.

#import "COTPreferencesController.h"

#import <Trellis/TRBoxView.h>
#import <Trellis/TRLoader.h>
#import <Trellis/TRMarkup.h>

#import "COTAppConfigStore.h"
#import "COTConfigLoader.h"
#include "COTSettings.h"
#include "COTPreferencesMarkup.h"
#if !defined(_WIN32)
#include "../src/COTHostEnvironment.h"  // the AppImage launch contract; built into the library off Windows only
#endif

#include <string>

static std::string COTStd(NSString *s) {
  const char *utf8 = [s UTF8String];
  return utf8 ? std::string(utf8) : std::string();
}

namespace {
struct Scheme {
  const char *name;
  const char *background, *foreground, *cursor;
};
// The colour scheme presets: their colours are written as the three colour keys; "Custom" is whatever else.
const Scheme kSchemes[] = {
  {"Default dark", "#181818", "#e6e1dc", "#e6e1dc"},
  {"Light", "#fafafa", "#383a42", "#383a42"},
  {"Solarized dark", "#002b36", "#93a1a1", "#93a1a1"},
  {"Tomorrow night", "#1d1f21", "#c5c8c6", "#c5c8c6"},
};
}  // namespace

// The menu-style popup's items, in order, and the values they write.
static NSArray *COTMenuValues(void) {
  return @[ @"theme", @"in-window", @"nextstep" ];
}

static NSArray *COTDrawingValues(void) {
  return @[ @"auto", @"opengl", @"cairo" ];
}

// Installed GNUstep themes, by name: every *.theme in each domain's Library/Themes, plus GNUstep's own.
static NSArray *COTInstalledThemes(void) {
  NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSetWithObject:@"GNUstep"];
  for (NSString *library in NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSAllDomainsMask, YES)) {
    NSString *folder = [library stringByAppendingPathComponent:@"Themes"];
    for (NSString *entry in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL]) {
      if ([[[entry pathExtension] lowercaseString] isEqualToString:@"theme"]) {
        [names addObject:[entry stringByDeletingPathExtension]];
      }
    }
  }
  NSMutableArray *sorted = [[names array] mutableCopy];
  [sorted removeObject:@"GNUstep"];
  [sorted sortUsingSelector:@selector(caseInsensitiveCompare:)];
  [sorted insertObject:@"GNUstep" atIndex:0];
  return sorted;
}

@implementation COTPreferencesController {
  void (^_writeHandler)(NSString *);
  NSWindow *_window;
  NSDictionary *_values;  // the file's values as last read
  NSString *_path;        // where saves go
  NSString *_launchTheme; // the window theme and menu style this process started with
  NSString *_launchMenus;
}

- (instancetype)initWithWriteHandler:(void (^)(NSString *))writeHandler {
  self = [super init];
  if (self != nil) {
    _writeHandler = [writeHandler copy];
  }
  return self;
}

+ (NSString *)ownConfigPath {
  NSDictionary *env = [[NSProcessInfo processInfo] environment];
  NSString *override = [env objectForKey:@"COCOATERMINAL_CONFIG"];
  if ([override length] > 0) return override;
#if defined(_WIN32)
  NSString *appData = [env objectForKey:@"APPDATA"];
  if ([appData length] > 0) {
    return [[appData stringByAppendingPathComponent:@"CocoaTerminal"] stringByAppendingPathComponent:@"config.toml"];
  }
#endif
  NSString *xdg = [env objectForKey:@"XDG_CONFIG_HOME"];
  if ([xdg length] == 0) xdg = [NSHomeDirectory() stringByAppendingPathComponent:@".config"];
  return [[xdg stringByAppendingPathComponent:@"cocoaterminal"] stringByAppendingPathComponent:@"config.toml"];
}

+ (NSString *)writablePathForCurrentPath:(NSString *)current {
  if ([current length] > 0 && ![[[current lastPathComponent] lowercaseString] isEqualToString:@"alacritty.toml"]) {
    return current;
  }
  return [self ownConfigPath];
}

#pragma mark Window

- (BOOL)loadWindow {
  if (_window != nil) return YES;
  _launchTheme = [[NSUserDefaults standardUserDefaults] stringForKey:@"GSTheme"] ?: @"GNUstep";
  if ([_launchTheme length] == 0) _launchTheme = @"GNUstep";
  // What main.mm applied at launch, not the merged NSMenuInterfaceStyle: themes set that one themselves.
  _launchMenus = [[NSUserDefaults standardUserDefaults] stringForKey:@"COTLaunchMenuStyle"] ?: @"theme";
  NSError *error = nil;
  TRMarkupDocument *document = [TRMarkupDocument documentWithString:[NSString stringWithUTF8String:kCOTPreferencesMarkup]
                                                               name:@"Preferences.trellis"
                                                              error:&error];
  TRBoxView *box = document != nil ? [TRLoader loadDocument:document owner:self error:&error] : nil;
  if (box == nil) {
    fprintf(stderr, "CocoaTerminal: Preferences didn't load: %s\n", [[error localizedDescription] UTF8String]);
    return NO;
  }
  // A panel, kept out of window tab groups: themes put an in-window menu row and a tab bar on document windows (WinUI
  // covered the top of the form with them), and Preferences is neither.
  _window = [[NSPanel alloc] initWithContentRect:NSMakeRect(200, 200, 620, 520)
                                        styleMask:(NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask)
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
  [_window setReleasedWhenClosed:NO];
  [(NSPanel *)_window setFloatingPanel:NO];
  [(NSPanel *)_window setHidesOnDeactivate:NO];
  [_window setTitle:@"Preferences"];
  SEL tabbingMode = NSSelectorFromString(@"setTabbingMode:");
  if ([_window respondsToSelector:tabbingMode]) {
    typedef void (*SetMode)(id, SEL, NSInteger);
    ((SetMode)[_window methodForSelector:tabbingMode])(_window, tabbingMode, 2);  // NSWindowTabbingModeDisallowed
  }
  [_window setContentView:box];
  // Sized to its layout, not a fixed height: themes differ in control heights and in what they put in the content
  // area (WinUI's in-window menu row cut off the footer at a fixed 520).
  if ([box respondsToSelector:@selector(sizeWindowToFitWidth:)]) {
    [box sizeWindowToFitWidth:620];
  }
  NSSize fitted = [[_window contentView] frame].size;
  [_window setContentMinSize:NSMakeSize(360, MIN(fitted.height, 400))];
  [_window center];
  [_window setDelegate:self];
  [_window setInitialFirstResponder:(NSView *)[box firstKeyView]];
  [self.theme removeAllItems];
  [self.theme addItemsWithTitles:COTInstalledThemes()];
  return YES;
}

- (void)showWindow {
  if (![self loadWindow]) return;
  [self readFile];
  [_window makeKeyAndOrderFront:nil];
}

// Reads the file and shows its values (the file is the truth; an edit made in an editor shows up here).
- (void)readFile {
  _path = [[self class] writablePathForCurrentPath:[COTAppConfigStore defaultConfigPath]];
  NSString *readFrom = [COTAppConfigStore defaultConfigPath] ?: _path;
  NSString *text = [NSString stringWithContentsOfFile:readFrom encoding:NSUTF8StringEncoding error:NULL] ?: @"";
  NSArray *problems = nil;
  _values = [COTConfigLoader parseString:text problems:&problems];
  [self showMessage:[problems count] > 0 ? [NSString stringWithFormat:@"The config file has a line that doesn't read (%@). "
                                                                       @"Fix it in the file; changes here are kept "
                                                                       @"until then.",
                                                                       [problems firstObject]]
                                          : nil];
  [self.configPath setStringValue:[NSString stringWithFormat:@"Saved as you change it to %@ (your comments kept)", _path]];

  NSString *theme = [self stringFor:@"gnustep.theme"];
  NSString *current = [theme length] > 0 ? theme : [[NSUserDefaults standardUserDefaults] stringForKey:@"GSTheme"];
  if ([current length] == 0) current = @"GNUstep";
  if ([self.theme indexOfItemWithTitle:current] < 0) [self.theme addItemWithTitle:current];
  [self.theme selectItemWithTitle:current];

#if defined(_WIN32)
  NSString *unsetMenus = @"in-window";  // main.mm's default on Windows when the file sets none
#else
  NSString *unsetMenus = @"theme";
#endif
  NSUInteger menu = [COTMenuValues() indexOfObject:[self stringFor:@"gnustep.menu_style"] ?: unsetMenus];
  [self.menus selectItemAtIndex:menu == NSNotFound ? 0 : (NSInteger)menu];

  NSString *bg = [[self stringFor:@"colors.primary.background"] lowercaseString];
  NSString *fg = [[self stringFor:@"colors.primary.foreground"] lowercaseString];
  NSInteger scheme = [self.scheme numberOfItems] - 1;  // Custom
  for (NSUInteger i = 0; i < sizeof kSchemes / sizeof kSchemes[0]; ++i) {
    BOOL bgMatches = bg == nil ? i == 0 : [bg isEqualToString:@(kSchemes[i].background)];
    BOOL fgMatches = fg == nil ? i == 0 : [fg isEqualToString:@(kSchemes[i].foreground)];
    if (bgMatches && fgMatches) {
      scheme = (NSInteger)i;
      break;
    }
  }
  [self.scheme selectItemAtIndex:scheme];

  [self.fontFamily setStringValue:[self stringFor:@"font.normal.family"] ?: @""];
  NSNumber *size = [_values objectForKey:@"font.size"];
  [self.fontSize setStringValue:[size isKindOfClass:[NSNumber class]] ? [size stringValue] : @""];

  NSNumber *opacity = [_values objectForKey:@"window.opacity"];
  double value = [opacity isKindOfClass:[NSNumber class]] ? [opacity doubleValue] : 1.0;
  [self.opacity setDoubleValue:value];
  [self.opacityValue setStringValue:[NSString stringWithFormat:@"%d%%", (int)lround(value * 100)]];

  NSString *backend = [[self stringFor:@"renderer.backend"] lowercaseString];
  if ([backend isEqualToString:@"gl"]) backend = @"opengl";
  if ([backend isEqualToString:@"automatic"]) backend = @"auto";
  NSUInteger drawing = [COTDrawingValues() indexOfObject:backend ?: @"auto"];
  [self.drawing selectItemAtIndex:drawing == NSNotFound ? 0 : (NSInteger)drawing];
  [self showRestartRow];  // a change saved earlier (here or in the file) that still needs a restart
}

- (NSString *)stringFor:(NSString *)key {
  id value = [_values objectForKey:key];
  if (value == nil) {
    const cot::Setting *setting = cot::COTSettingNamed(COTStd(key));
    if (setting != nullptr) {
      for (const char *alias : setting->aliases) {
        value = [_values objectForKey:@(alias)];
        if (value != nil) break;
      }
    }
  }
  return [value isKindOfClass:[NSString class]] ? value : nil;
}

- (void)showMessage:(NSString *)text {
  TRBoxView *box = (TRBoxView *)[_window contentView];
  if (self.message == nil) return;
  [self.message setStringValue:text ?: @""];
  if ([box respondsToSelector:@selector(setHidden:forSubview:)]) {
    [box setHidden:(text == nil) forSubview:self.message];
    [self fitWindow];
  }
}

#pragma mark Saving

// Writes key = literal into the file, in place. Alacritty's file is first copied to CocoaTerminal's own, so Alacritty
// never sees our keys. NO, with a message shown, when it couldn't.
- (BOOL)setKey:(NSString *)key literal:(NSString *)literal {
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *current = [COTAppConfigStore defaultConfigPath];
  NSString *text = nil;
  if ([fm fileExistsAtPath:_path]) {
    text = [NSString stringWithContentsOfFile:_path encoding:NSUTF8StringEncoding error:NULL];
  } else if (current != nil && ![current isEqualToString:_path]) {
    text = [NSString stringWithContentsOfFile:current encoding:NSUTF8StringEncoding error:NULL];  // Alacritty's
  }
  if (text == nil) text = @"";
  std::string before = COTStd(text);
  if (cot::COTTomlKeyInInlineTable(before, COTStd(key))) {
    [self showMessage:[NSString stringWithFormat:@"%@ is set inside an inline table in %@; change it there.", key, _path]];
    return NO;
  }
  std::string after = cot::COTTomlSet(before, COTStd(key), COTStd(literal));
  NSString *folder = [_path stringByDeletingLastPathComponent];
  [fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  NSData *data = [NSData dataWithBytes:after.data() length:after.size()];
  NSError *error = nil;
  if (![data writeToFile:_path options:NSDataWritingAtomic error:&error]) {
    [self showMessage:[NSString stringWithFormat:@"Couldn't save %@: %@", _path, [error localizedDescription]]];
    return NO;
  }
  [self showMessage:nil];
  NSArray *problems = nil;
  _values = [COTConfigLoader parseString:[NSString stringWithUTF8String:after.c_str()] ?: @"" problems:&problems];
  if (_writeHandler != nil) _writeHandler(_path);
  return YES;
}

- (NSString *)quoted:(NSString *)text {
  return [NSString stringWithUTF8String:cot::COTTomlQuote(COTStd(text)).c_str()];
}

- (IBAction)themeChanged:(id)sender {
  (void)sender;
  NSString *name = [self.theme titleOfSelectedItem];
  [self setKey:@"gnustep.theme" literal:[self quoted:name ?: @""]];
  [self showRestartRow];
}

- (IBAction)menusChanged:(id)sender {
  (void)sender;
  NSInteger index = [self.menus indexOfSelectedItem];
  if (index < 0 || index >= (NSInteger)[COTMenuValues() count]) return;
  [self setKey:@"gnustep.menu_style" literal:[self quoted:[COTMenuValues() objectAtIndex:(NSUInteger)index]]];
  [self showRestartRow];
}

- (IBAction)schemeChanged:(id)sender {
  (void)sender;
  NSInteger index = [self.scheme indexOfSelectedItem];
  if (index < 0 || index >= (NSInteger)(sizeof kSchemes / sizeof kSchemes[0])) return;  // Custom: leave the file
  const Scheme &s = kSchemes[index];
  [self setKey:@"colors.primary.background" literal:[self quoted:@(s.background)]] &&
    [self setKey:@"colors.primary.foreground" literal:[self quoted:@(s.foreground)]] &&
    [self setKey:@"colors.cursor.cursor" literal:[self quoted:@(s.cursor)]];
}

- (IBAction)fontChanged:(id)sender {
  if (sender == self.fontFamily) {
    NSString *family = [[self.fontFamily stringValue]
      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([family length] > 0) [self setKey:@"font.normal.family" literal:[self quoted:family]];
    return;
  }
  double size = [[self.fontSize stringValue] doubleValue];
  const cot::Setting *setting = cot::COTSettingNamed("font.size");
  if (size < setting->minimum || size > setting->maximum) {
    [self showMessage:[NSString stringWithFormat:@"The font size must be from %g to %g points.", setting->minimum,
                                                 setting->maximum]];
    return;
  }
  [self setKey:@"font.size" literal:[NSString stringWithFormat:@"%g", size]];
}

- (IBAction)opacityChanged:(id)sender {
  (void)sender;
  double value = round([self.opacity doubleValue] * 100) / 100;
  [self.opacityValue setStringValue:[NSString stringWithFormat:@"%d%%", (int)lround(value * 100)]];
  [self setKey:@"window.opacity" literal:[NSString stringWithFormat:@"%.2f", value]];
}

- (IBAction)drawingChanged:(id)sender {
  (void)sender;
  NSInteger index = [self.drawing indexOfSelectedItem];
  if (index < 0 || index >= (NSInteger)[COTDrawingValues() count]) return;
  [self setKey:@"renderer.backend" literal:[self quoted:[COTDrawingValues() objectAtIndex:(NSUInteger)index]]];
}

- (IBAction)openConfigFile:(id)sender {
  (void)sender;
  NSFileManager *fm = [NSFileManager defaultManager];
  if (![fm fileExistsAtPath:_path]) {  // a file to open: one comment, no settings
    [fm createDirectoryAtPath:[_path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil
                        error:NULL];
    [[@"# CocoaTerminal settings: see docs/CONFIG.md for every key.\n" dataUsingEncoding:NSUTF8StringEncoding]
      writeToFile:_path atomically:YES];
    if (_writeHandler != nil) _writeHandler(_path);
  }
  [[NSWorkspace sharedWorkspace] openFile:_path];
}

// The restart row shows while the chosen theme or menu style differs from what this process started with.
- (void)showRestartRow {
  NSString *theme = [self.theme titleOfSelectedItem] ?: @"GNUstep";
  NSInteger index = [self.menus indexOfSelectedItem];
  NSString *menus = index >= 0 && index < (NSInteger)[COTMenuValues() count] ? [COTMenuValues() objectAtIndex:(NSUInteger)index]
                                                                            : @"theme";
  BOOL changed = ![theme isEqualToString:_launchTheme] || ![menus isEqualToString:_launchMenus];
  TRBoxView *box = (TRBoxView *)[_window contentView];
  if (self.restartRow != nil && [box respondsToSelector:@selector(setHidden:forSubview:)]) {
    [box setHidden:!changed forSubview:self.restartRow];
    [self fitWindow];
  }
}

// Grows (or shrinks) the window to the form's height at its current width, so a row shown or hidden never covers the
// footer.
- (void)fitWindow {
  TRBoxView *box = (TRBoxView *)[_window contentView];
  if (![box respondsToSelector:@selector(fittingSizeForWidth:)]) return;
  CGFloat width = NSWidth([box frame]);
  NSSize wanted = [box fittingSizeForWidth:width];
  if (wanted.height <= 0) return;
  NSRect frame = [_window frame];
  NSRect content = [_window contentRectForFrameRect:frame];
  CGFloat delta = wanted.height - NSHeight(content);
  if (delta > 0.5 || delta < -0.5) {
    frame.size.height += delta;
    frame.origin.y -= delta;  // keep the top edge where it is
    [_window setFrame:frame display:YES];
  }
}

- (IBAction)restartApp:(id)sender {
  (void)sender;
  NSInteger answer = NSRunAlertPanel(@"Restart CocoaTerminal?", @"Your open shells will close.", @"Restart",
                                     @"Cancel", nil);
  if (answer != NSAlertDefaultReturn) return;
  // From an AppImage the executable lives in its mount, which goes away when this process ends: start the AppImage.
  NSDictionary *env = [[NSProcessInfo processInfo] environment];
  NSString *program = [env objectForKey:@"APPIMAGE"];
  if ([program length] == 0) program = [[NSBundle mainBundle] executablePath];
  if ([program length] == 0) program = [[[NSProcessInfo processInfo] arguments] firstObject];
  NSTask *task = [[NSTask alloc] init];
  [task setLaunchPath:program];
  [task setArguments:@[]];
#if !defined(_WIN32)
  // The user's own environment, not this process's: under an AppImage that's AppRun's, with paths into the mount that
  // goes away (the same restoration the shells get).
  std::vector<std::string> entries;
  for (NSString *name in env) {
    entries.push_back(COTStd([NSString stringWithFormat:@"%@=%@", name, [env objectForKey:name]]));
  }
  cot::HostEnvironment host = cot::RestoreHostEnvironment(entries, {});
  if (host.applied) {
    NSMutableDictionary *restored = [NSMutableDictionary dictionary];
    for (const std::string &entry : host.environment) {
      size_t equals = entry.find('=');
      if (equals == std::string::npos || equals == 0) continue;
      NSString *name = [NSString stringWithUTF8String:entry.substr(0, equals).c_str()];
      NSString *value = [NSString stringWithUTF8String:entry.substr(equals + 1).c_str()];
      if (name != nil && value != nil) [restored setObject:value forKey:name];
    }
    [task setEnvironment:restored];
    if (!host.workingDirectory.empty()) {
      [task setCurrentDirectoryPath:[NSString stringWithUTF8String:host.workingDirectory.c_str()]];
    }
  }
#endif
  @try {
    [task launch];
  } @catch (NSException *exception) {
    [self showMessage:[NSString stringWithFormat:@"Couldn't start %@: %@", program, [exception reason]]];
    return;
  }
  [NSApp terminate:nil];
}

// Close Tab and Close Window with Preferences in front close Preferences: otherwise they went on to the terminal behind
// it, and closing its last tab quit the app.
- (IBAction)closeTab:(id)sender {
  (void)sender;
  [_window performClose:nil];
}

- (IBAction)closeWindow:(id)sender {
  (void)sender;
  [_window performClose:nil];
}

- (IBAction)openReference:(id)sender {
  (void)sender;
  [[NSWorkspace sharedWorkspace]
    openURL:[NSURL URLWithString:@"https://github.com/danjboyd/CocoaTerminal/blob/main/docs/CONFIG.md"]];
}

@end
