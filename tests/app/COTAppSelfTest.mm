// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// CocoaTerminal.app's launch test (app/LAUNCH-TEST-PLAN.md, cases L1, L3-L11; L2 and L12 are elsewhere, see below).
// TEST ONLY: it opens real windows and starts real shells, so it is not registered with ctest and must run only on a
// host approved for it (a disposable CI runner), never on a shared desktop.
//
// It runs the app's own delegate and window controller in this process, drives them with synthetic menu actions and
// key events, and feeds the shells fixed commands. Every case has its own time limit.
//
// Teardown is measured, never forced by process id. On Windows the test first puts itself in a job object it creates
// (kill-on-close), so every process it starts, and only those, belongs to that job. At the end the job's own process
// list is read: a shell or console still running fails the run and is reported. GNUstep daemons the run started
// (gdnc, gpbs) are reported but don't fail it. Nothing is ended by pid: everything in the job ends when the test exits
// and the job closes. Elsewhere the shells that reported their pid are checked, and only reported.
//
// Environment: COT_SELFTEST_SHELL (a POSIX sh; on Windows MSYS2's sh.exe), COT_SELFTEST_STATE (the result file,
// default app-selftest-state.txt). The config file is a fresh one in a temporary folder.
//
// Result file: one "CASE <id> PASS|FAIL <detail>" line per case, then "SURVIVORS <n>" and "RESULT PASS|FAIL".
// Exit 0: all passed and nothing survived. 1: a case failed or something survived. 3: the overall time limit hit.
//
// Not here: L2 (start with a broken config) is the same code path as L11 plus COTAppConfigStore's own tests; L12 (run
// with trimmed data) waits on the packaging review.

#import <AppKit/AppKit.h>
#import <CocoaTerminal/CocoaTerminal.h>
#import <objc/runtime.h>

#import "COTAppConfigStore.h"
#import "COTAppDelegate.h"
#import "COTTerminalWindowController.h"

#include <cstdio>
#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <map>
#include <utility>
#include <vector>
#include <set>
#include <string>
#include <thread>

#if defined(_WIN32)
#include <windows.h>
#else
#include <signal.h>
#include <unistd.h>
#endif

static const double kOverallLimit = 240.0;  // seconds, the whole run

static FILE *stateFile;
static int failed;
static std::set<unsigned long> shellPids;  // every shell any window reported
static NSString *selfTestConfigPath;

static NSString *SelfTestConfigPath(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return selfTestConfigPath;
}

static std::vector<std::pair<std::string, std::string>> privateText;  // local paths -> placeholders

// One line of the result file (uploaded as evidence): local paths are replaced by placeholders first.
static void Record(const char *raw) {
  std::string text = raw;
  for (auto &entry : privateText) {
    for (size_t at; !entry.first.empty() && (at = text.find(entry.first)) != std::string::npos;) {
      text.replace(at, entry.first.size(), entry.second);
    }
  }
  const char *line = text.c_str();
  std::fprintf(stateFile, "%s\n", line);
  std::fflush(stateFile);
  std::fprintf(stderr, "[selftest] %s\n", line);
}

static void Case(const char *name, BOOL ok, NSString *detail) {
  char line[1024];
  std::snprintf(line, sizeof line, "CASE %s %s %s", name, ok ? "PASS" : "FAIL", detail ? [detail UTF8String] : "");
  Record(line);
  if (!ok) ++failed;
}

#pragma mark - Processes

static BOOL ProcessAlive(unsigned long pid) {
#if defined(_WIN32)
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, (DWORD)pid);
  if (h == NULL) return NO;
  DWORD code = 0;
  BOOL alive = GetExitCodeProcess(h, &code) && code == STILL_ACTIVE;
  CloseHandle(h);
  return alive;
#else
  return kill((pid_t)pid, 0) == 0;
#endif
}

#if defined(_WIN32)
static HANDLE runJob;  // every process this test starts, and nothing else

// The job, made at start. NO if it couldn't be made (then the run fails: teardown couldn't be measured).
static BOOL MakeRunJob() {
  runJob = CreateJobObjectW(NULL, NULL);
  if (runJob == NULL) return NO;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!SetInformationJobObject(runJob, JobObjectExtendedLimitInformation, &limits, sizeof limits)) return NO;
  return AssignProcessToJobObject(runJob, GetCurrentProcess());
}

static std::string ImageName(unsigned long pid) {
  std::string name = "?";
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
  if (h != NULL) {
    char path[MAX_PATH];
    DWORD size = MAX_PATH;
    if (QueryFullProcessImageNameA(h, 0, path, &size)) {
      name = path;
      size_t slash = name.find_last_of("\\/");
      if (slash != std::string::npos) name = name.substr(slash + 1);
    }
    CloseHandle(h);
  }
  return name;
}
#endif

static BOOL IsDaemon(const std::string &name) {
  return name == "gdnc.exe" || name == "gpbs.exe" || name == "gdomap.exe" || name == "gdnc" || name == "gpbs";
}

// What the run started that is still running, as pid -> image name: the job's own list on Windows (this process
// left out), the reported shells elsewhere.
static std::map<unsigned long, std::string> Survivors() {
  std::map<unsigned long, std::string> alive;
#if defined(_WIN32)
  if (runJob != NULL) {
    struct {
      JOBOBJECT_BASIC_PROCESS_ID_LIST list;
      ULONG_PTR more[1023];
    } ids = {};
    if (QueryInformationJobObject(runJob, JobObjectBasicProcessIdList, &ids, sizeof ids, NULL)) {
      for (DWORD i = 0; i < ids.list.NumberOfProcessIdsInList; ++i) {
        unsigned long pid = (unsigned long)ids.list.ProcessIdList[i];
        if (pid != GetCurrentProcessId()) alive[pid] = ImageName(pid);
      }
    }
  }
#else
  for (unsigned long pid : shellPids) {
    if (ProcessAlive(pid)) alive[pid] = "shell";
  }
#endif
  return alive;
}

// Waits up to five seconds for the run's processes to go, then reports what's left. The number left that fail the
// run (everything but GNUstep daemons).
static size_t ReportSurvivors() {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
  std::map<unsigned long, std::string> alive = Survivors();
  while ([deadline timeIntervalSinceNow] > 0) {
    size_t failing = 0;
    for (auto &entry : alive) failing += IsDaemon(entry.second) ? 0 : 1;
    if (failing == 0) break;
    [NSThread sleepForTimeInterval:0.1];
    alive = Survivors();
  }
  size_t failing = 0;
  for (auto &entry : alive) {
    BOOL daemon = IsDaemon(entry.second);
    failing += daemon ? 0 : 1;
    char line[256];
    std::snprintf(line, sizeof line, "%s %lu %s", daemon ? "DAEMON" : "SURVIVOR", entry.first, entry.second.c_str());
    Record(line);
  }
  char line[64];
  std::snprintf(line, sizeof line, "SURVIVORS %zu", failing);
  Record(line);
  return failing;
}

// Writes the end of the result file and exits. Processes still in the run's job end as it closes on exit.
static void Finish(int code) {
  static std::atomic<bool> finishing(false);
  if (finishing.exchange(true)) {
    for (;;) std::this_thread::sleep_for(std::chrono::seconds(1));  // the other thread is finishing
  }
  size_t survivors = ReportSurvivors();
  BOOL pass = failed == 0 && survivors == 0 && code == 0;
  Record(pass ? "RESULT PASS" : "RESULT FAIL");
  std::fclose(stateFile);
  std::_Exit(code != 0 ? code : (pass ? 0 : 1));
}

#pragma mark - Driving the app

static void Spin(NSTimeInterval seconds) {
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

// Spins the run loop until the condition holds or the limit passes. YES if it held.
static BOOL WaitFor(NSTimeInterval limit, BOOL (^condition)(void)) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:limit];
  while (!condition()) {
    if ([deadline timeIntervalSinceNow] <= 0) return NO;
    Spin(0.05);
  }
  return YES;
}

static BOOL ScreenHas(COTTerminalView *view, NSString *text) {
  for (NSString *line in [[view session] visibleLines]) {
    if ([line rangeOfString:text].location != NSNotFound) return YES;
  }
  return NO;
}

static void Type(COTTerminalView *view, NSString *text) {
  [[view session] sendInput:[text dataUsingEncoding:NSUTF8StringEncoding]];
}

// A key as GNUstep delivers it. On GNUstep the Ctrl key arrives as Command; the menu's shortcuts are Command+Shift.
static void Key(NSWindow *window, NSString *characters, NSString *base, NSUInteger modifiers) {
  NSEvent *event = [NSEvent keyEventWithType:NSKeyDown
                                    location:NSZeroPoint
                               modifierFlags:modifiers
                                   timestamp:[[NSProcessInfo processInfo] systemUptime]
                                windowNumber:[window windowNumber]
                                     context:nil
                                  characters:characters
                 charactersIgnoringModifiers:base
                                   isARepeat:NO
                                     keyCode:0];
  [NSApp sendEvent:event];
}

static const NSUInteger kMenuModifiers =
#if defined(__APPLE__)
    NSEventModifierFlagCommand;
#else
    NSEventModifierFlagCommand | NSEventModifierFlagShift;
#endif

#pragma mark - The test

@interface COTSelfTestDelegate : COTAppDelegate
@end

@implementation COTSelfTestDelegate {
  NSString *_configPath;
  NSString *_shellSection;
}

- (NSMutableArray *)windowControllers {
  Ivar ivar = class_getInstanceVariable([COTAppDelegate class], "_windows");
  return object_getIvar(self, ivar);
}

- (COTAppConfigStore *)configStore {
  Ivar ivar = class_getInstanceVariable([COTAppDelegate class], "_config");
  return object_getIvar(self, ivar);
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
  [super applicationDidFinishLaunching:notification];
  [self performSelector:@selector(runCases) withObject:nil afterDelay:0.1];
}

// Each window's shell pid, as the shell reported it. Reading /proc/$$/winpid in MSYS2 gives the Windows process id
// (its exec starts a new Windows process, so this is asked of the interactive shell itself, after its first prompt).
static unsigned long ReportedPid(COTTerminalView *view) {
  unsigned long pid = 0;
  for (NSString *line in [[view session] visibleLines]) {
    if ([line hasPrefix:@"SHELLPID="]) {
      unsigned long value = (unsigned long)[[line substringFromIndex:9] longLongValue];
      if (value != 0) pid = value;
    }
  }
  return pid;
}

// Waits for a window's shell to prompt, asks it for its pid and waits for the answer. The pid, or 0.
- (unsigned long)waitForShell:(COTTerminalWindowController *)controller limit:(NSTimeInterval)limit {
  COTTerminalView *view = [controller terminalView];
  if (!WaitFor(limit, ^BOOL { return ScreenHas(view, @"P> "); })) return 0;
  Type(view, @"echo SHELLPID=$(cat /proc/$$/winpid 2>/dev/null || echo $$)\r");
  __block unsigned long pid = 0;
  WaitFor(5, ^BOOL {
    pid = ReportedPid(view);
    return pid != 0;
  });
  if (pid != 0) shellPids.insert(pid);
  return pid;
}

// Writes the config as an editor saves (a temporary file renamed over it), always with the test's shell section first
// so every new window runs the test shell.
- (void)writeConfig:(NSString *)text {
  text = [_shellSection stringByAppendingString:text];
  NSString *temporary = [_configPath stringByAppendingString:@".tmp"];
  [[text dataUsingEncoding:NSUTF8StringEncoding] writeToFile:temporary atomically:NO];
  [[NSFileManager defaultManager] removeItemAtPath:_configPath error:NULL];
  [[NSFileManager defaultManager] moveItemAtPath:temporary toPath:_configPath error:NULL];
}

- (void)setConfigPath:(NSString *)path shellSection:(NSString *)shellSection {
  _configPath = [path copy];
  _shellSection = [shellSection copy];
}

- (void)runCases {
  NSMutableArray *windows = [self windowControllers];

  // L1: started with no config file: one window, its shell up.
  COTTerminalWindowController *first = [windows count] == 1 ? [windows objectAtIndex:0] : nil;
  unsigned long firstPid = first ? [self waitForShell:first limit:20] : 0;
  Case("L1", first != nil && firstPid != 0 && [[self configStore] lastError] == nil,
       [NSString stringWithFormat:@"windows=%lu shellpid=%lu", (unsigned long)[windows count], firstPid]);
  if (first == nil || firstPid == 0) Finish(1);

  // L3: New Window from the menu action, then from its shortcut: three windows, three shells.
  [NSApp sendAction:@selector(newWindow:) to:nil from:nil];
  BOOL byMenu = WaitFor(5, ^BOOL { return [windows count] == 2; });
  Key([first window], @"N", @"n", kMenuModifiers);
  BOOL byKey = WaitFor(5, ^BOOL { return [windows count] == 3; });
  std::set<unsigned long> pids = {firstPid};
  for (COTTerminalWindowController *c in [[windows copy] autorelease]) {
    if (c != first) pids.insert([self waitForShell:c limit:20]);
  }
  pids.erase(0);
  Case("L3", byMenu && byKey && pids.size() == 3,
       [NSString stringWithFormat:@"menu=%d key=%d windows=%lu distinct shells=%zu", byMenu, byKey,
                                  (unsigned long)[windows count], pids.size()]);

  // L7: Ctrl+C at a running sleep ends it and copies nothing.
  {
    COTTerminalView *view = [first terminalView];
    NSInteger changeCount = [[NSPasteboard generalPasteboard] changeCount];
    Type(view, @"sleep 100; echo SLEPT\r");
    Spin(1.0);
    Key([first window], @"\x03", @"c", NSEventModifierFlagControl);
    Type(view, @"echo AFTER-$((6*7))\r");
    BOOL interrupted = WaitFor(5, ^BOOL { return ScreenHas(view, @"AFTER-42"); });
    BOOL slept = ScreenHas(view, @"SLEPT");
    BOOL copied = [[NSPasteboard generalPasteboard] changeCount] != changeCount;
    Case("L7", interrupted && !copied, [NSString stringWithFormat:@"after=%d copied=%d slept-line=%d (bash prints it "
                                                                  @"after ^C only with ';')", interrupted, copied, slept]);
  }

  // L8: select a word, Copy and Paste with the shortcuts: it's typed once and the selection is gone.
  {
    COTTerminalView *view = [first terminalView];
    Type(view, @"clear; echo WORD-ABC\r");
    BOOL shown = WaitFor(5, ^BOOL { return ScreenHas(view, @"WORD-ABC"); });
    NSArray *lines = [[view session] visibleLines];
    NSInteger row = -1;
    for (NSUInteger i = 0; i < [lines count]; ++i) {
      if ([[lines objectAtIndex:i] hasPrefix:@"WORD-ABC"]) row = (NSInteger)i;
    }
    NSString *selected = nil;
    if (row >= 0) {
      [view selectAll];  // the whole screen first, then narrow it with the public find (selects the match)
      [view findPrevious:@"WORD-ABC"];
      selected = [[view selectedText] copy];
    }
    Key([first window], @"C", @"c", kMenuModifiers);
    NSString *clip = [[NSPasteboard generalPasteboard] stringForType:NSStringPboardType];
    Key([first window], @"V", @"v", kMenuModifiers);
    BOOL pasted = WaitFor(5, ^BOOL {
      NSUInteger count = 0;
      for (NSString *line in [[view session] visibleLines]) {
        if ([line rangeOfString:@"WORD-ABC"].location != NSNotFound) ++count;
      }
      return count >= 2;  // the echo's output, and the pasted word on the prompt line
    });
    BOOL cleared = [[view selectedText] length] == 0;
    Case("L8", shown && [selected isEqualToString:@"WORD-ABC"] && [clip isEqualToString:@"WORD-ABC"] && pasted && cleared,
         [NSString stringWithFormat:@"selected=%@ clipboard=%@ pasted=%d selection-cleared=%d", selected, clip, pasted,
                                    cleared]);
    [selected release];
    Type(view, @"\x15");  // ^U: drop the pasted word from the prompt line
  }

  // L9: the find bar opens on its shortcut; a case-blind find goes to the newer match, then the older one. The two
  // lines differ only in case, so the selected text says which line each search landed on.
  {
    COTTerminalView *view = [first terminalView];
    Type(view, @"clear; echo find-a; echo FIND-b\r");
    WaitFor(5, ^BOOL { return ScreenHas(view, @"FIND-b") && ScreenHas(view, @"P> "); });
    Key([first window], @"F", @"f", kMenuModifiers);
    BOOL bar = WaitFor(2, ^BOOL { return [view isFindBarVisible]; });
    [view setFindCaseSensitive:NO];
    BOOL found1 = [view findPrevious:@"find-"];
    NSString *one = [[[view selectedText] copy] autorelease];
    BOOL found2 = [view findPrevious:@"find-"];
    NSString *two = [[[view selectedText] copy] autorelease];
    [view hideFindBar];
    Case("L9", bar && found1 && found2 && [one isEqualToString:@"FIND-"] && [two isEqualToString:@"find-"],
         [NSString stringWithFormat:@"bar=%d first=%@ second=%@ (want FIND- then find-)", bar, one, two]);
  }

  // L10: a saved config changes open windows within 3 s, and a new window uses it.
  {
    [self writeConfig:@"[font]\nsize = 21\n[colors.primary]\nbackground = \"#102030\"\n"];
    BOOL live = WaitFor(5, ^BOOL {
      for (COTTerminalWindowController *c in windows) {
        if ([[[[c terminalView] session] configuration] theme].fontSize != 21.0) return NO;
      }
      return YES;
    });
    [NSApp sendAction:@selector(newWindow:) to:nil from:nil];
    COTTerminalWindowController *fresh = [windows lastObject];
    unsigned long freshPid = [self waitForShell:fresh limit:20];
    BOOL newOne = [[[[fresh terminalView] session] configuration] theme].fontSize == 21.0;
    Case("L10", live && newOne && freshPid != 0, [NSString stringWithFormat:@"open windows=%d new window=%d", live, newOne]);
  }

  // L11: a broken save changes nothing and is reported.
  {
    [self writeConfig:@"[font]\nsize = 30\nnot a setting\n"];
    Spin(3.0);
    BOOL unchanged = YES;
    for (COTTerminalWindowController *c in windows) {
      if ([[[[c terminalView] session] configuration] theme].fontSize != 21.0) unchanged = NO;
    }
    NSString *error = [[self configStore] lastError];
    Case("L11", unchanged && [error rangeOfString:@"line 3"].location != NSNotFound,
         [NSString stringWithFormat:@"unchanged=%d error=%@", unchanged, error]);
  }

  // L4: close one window from the menu action and one with its shortcut: their shells end within 5 s, the rest stay.
  {
    COTTerminalWindowController *a = [windows objectAtIndex:1];
    COTTerminalWindowController *b = [windows objectAtIndex:2];
    unsigned long pidA = ReportedPid([a terminalView]);
    unsigned long pidB = ReportedPid([b terminalView]);
    NSUInteger before = [windows count];
    [[a window] makeKeyAndOrderFront:nil];
    [NSApp sendAction:@selector(performClose:) to:a from:nil];
    [[b window] makeKeyAndOrderFront:nil];
    Key([b window], @"W", @"w", kMenuModifiers);
    BOOL closed = WaitFor(5, ^BOOL { return [windows count] == before - 2; });
    BOOL ended = WaitFor(5, ^BOOL { return (pidA == 0 || !ProcessAlive(pidA)) && (pidB == 0 || !ProcessAlive(pidB)); });
    BOOL firstAlive = ProcessAlive(firstPid) && [[[first terminalView] session] isRunning];
    Case("L4", closed && ended && pidA && pidB && firstAlive,
         [NSString stringWithFormat:@"closed=%d shells-ended=%d (pids %lu %lu) other-window-alive=%d", closed, ended, pidA,
                                    pidB, firstAlive]);
  }

  // L5: "exit" in a shell closes its window; the app stays while another is open.
  {
    COTTerminalWindowController *last = [windows lastObject];
    NSUInteger before = [windows count];
    Type([last terminalView], @"exit\r");
    BOOL closed = WaitFor(10, ^BOOL { return [windows count] == before - 1; });
    Case("L5", closed && [windows count] >= 1, [NSString stringWithFormat:@"windows %lu -> %lu", (unsigned long)before,
                                                                            (unsigned long)[windows count]]);
  }

  // L6: closing the last window quits the app; -applicationWillTerminate: below records the result.
  Record("CASE L6 STARTED closing the remaining windows");
  for (COTTerminalWindowController *c in [[windows copy] autorelease]) {
    [c close];
  }
  WaitFor(10, ^BOOL { return NO; });  // the app should quit before this ends
  Case("L6", NO, @"the app did not quit within 10 s of its last window closing");
  Finish(1);
}

- (void)applicationWillTerminate:(NSNotification *)notification {
  [super applicationWillTerminate:notification];
  Case("L6", YES, @"the app quit after its last window closed");
  Finish(0);
}

@end

int main(int argc, const char *argv[]) {
  (void)argc;
  (void)argv;
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  const char *statePath = getenv("COT_SELFTEST_STATE");
  stateFile = std::fopen(statePath ? statePath : "app-selftest-state.txt", "w");
  if (stateFile == NULL) return 2;

  // Local paths never reach the result file.
  NSDictionary *env = [[NSProcessInfo processInfo] environment];
  NSString *temporary = NSTemporaryDirectory();
  for (NSString *path in @[ temporary ?: @"", [temporary stringByStandardizingPath] ?: @"" ]) {
    if ([path length] > 3) privateText.push_back({[path UTF8String], "<tmp>"});
  }
  for (NSString *key in @[ @"USERPROFILE", @"HOME", @"APPDATA", @"LOCALAPPDATA" ]) {
    NSString *path = [env objectForKey:key];
    if ([path length] > 3) privateText.push_back({[path UTF8String], "<home>"});
  }
  for (NSString *key in @[ @"COMPUTERNAME", @"USERNAME", @"USER" ]) {
    NSString *value = [env objectForKey:key];
    if ([value length] > 2) privateText.push_back({[value UTF8String], "<" + std::string([key UTF8String]) + ">"});
  }

  // Longest first, so a folder inside another is replaced as itself.
  std::sort(privateText.begin(), privateText.end(),
            [](const auto &a, const auto &b) { return a.first.size() > b.first.size(); });

#if defined(_WIN32)
  if (!MakeRunJob()) {
    Record("SETUP FAIL no job object for the run: teardown couldn't be measured");
    Record("RESULT FAIL");
    return 1;
  }
#endif

  // The overall limit, on a thread of its own so a hung case can't stop it.
  std::thread([] {
    std::this_thread::sleep_for(std::chrono::duration<double>(kOverallLimit));
    Record("TIMEOUT the whole run took longer than its limit");
    Finish(3);
  }).detach();

  // A fresh config folder, and a shell that reports its pid and uses a fixed prompt.
  NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                    [@"cot-app-selftest-" stringByAppendingString:[[NSProcessInfo processInfo] globallyUniqueString]]];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
  NSString *configPath = [dir stringByAppendingPathComponent:@"config.toml"];
  const char *shell = getenv("COT_SELFTEST_SHELL");
#if defined(_WIN32)
  if (shell == NULL) shell = "C:\\msys64\\usr\\bin\\sh.exe";
#else
  if (shell == NULL) shell = "/bin/sh";
#endif
  // The config names the shell; it's written now so the first window uses it, then replaced by the cases.
  NSString *shellPath = [[NSString stringWithUTF8String:shell] stringByReplacingOccurrencesOfString:@"\\"
                                                                                          withString:@"\\\\"];
  NSString *config = [NSString stringWithFormat:@"[shell]\nprogram = \"%@\"\nargs = [\"-c\", \"export PS1='P> '; exec sh -i\"]\n",
                                                shellPath];
  [[config dataUsingEncoding:NSUTF8StringEncoding] writeToFile:configPath atomically:NO];
// GNUstep's NSProcessInfo keeps the environment the process started with, so COCOATERMINAL_CONFIG can't be set from
  // here: the store's default path is replaced in this test process instead.
  selfTestConfigPath = [configPath copy];
  Method m = class_getClassMethod([COTAppConfigStore class], @selector(defaultConfigPath));
  method_setImplementation(m, (IMP)SelfTestConfigPath);

  NSApplication *app = [NSApplication sharedApplication];
  COTSelfTestDelegate *delegate = [[COTSelfTestDelegate alloc] init];
  [delegate setConfigPath:configPath shellSection:config];
  [app setDelegate:delegate];
  [app run];
  [pool drain];
  Finish(1);  // -run returned without the app quitting through its delegate
  return 1;
}
