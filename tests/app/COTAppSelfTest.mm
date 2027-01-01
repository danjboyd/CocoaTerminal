// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// CocoaTerminal.app's launch test (app/LAUNCH-TEST-PLAN.md, cases L1, L3-L11, L13; L2 and L12 are elsewhere, see below).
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
#if defined(COCOATERMINAL_WINDOW_TABBING)
#import "COTWindowTabbingLoader.h"
#endif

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
#include <tlhelp32.h>  // only to describe a survivor; nothing is ended by pid
#include <string.h>    // _stricmp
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

static std::string JobSummary();

// A timing line: seconds since the first one, and what happened. Used around the first pasteboard use and around key
// dispatch, so a slow first use or a stalled event shows when it happened. Never records clipboard contents.
static void Mark(const char *what) {
  static NSTimeInterval start = [[NSProcessInfo processInfo] systemUptime];
  char line[256];
  std::snprintf(line, sizeof line, "TIME +%.3fs %s", [[NSProcessInfo processInfo] systemUptime] - start, what);
  Record(line);
}

static void Case(const char *name, BOOL ok, NSString *detail) {
  char line[1024];
  std::snprintf(line, sizeof line, "CASE %s %s %s", name, ok ? "PASS" : "FAIL", detail ? [detail UTF8String] : "");
  Record(line);
  if (!ok) ++failed;
  // What the run's job holds after each case: which processes (and consoles) each window brought, and when they went.
  std::string job = "JOB after " + std::string(name) + ": " + JobSummary();
  Record(job.c_str());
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

// The parent's pid and the seconds since the process started, for a survivor's line.
static std::string Lineage(unsigned long pid) {
  unsigned long parent = 0;
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32 entry;
    entry.dwSize = sizeof entry;
    for (BOOL more = Process32First(snap, &entry); more; more = Process32Next(snap, &entry)) {
      if (entry.th32ProcessID == pid) parent = entry.th32ParentProcessID;
    }
    CloseHandle(snap);
  }
  double age = -1;
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
  if (h != NULL) {
    FILETIME created, exited, kernel, user, now;
    if (GetProcessTimes(h, &created, &exited, &kernel, &user)) {
      GetSystemTimeAsFileTime(&now);
      ULARGE_INTEGER a, b;
      a.LowPart = created.dwLowDateTime;
      a.HighPart = created.dwHighDateTime;
      b.LowPart = now.dwLowDateTime;
      b.HighPart = now.dwHighDateTime;
      age = (double)(b.QuadPart - a.QuadPart) / 1e7;
    }
    CloseHandle(h);
  }
  char text[96];
  std::snprintf(text, sizeof text, " parent=%lu%s age=%.1fs", parent,
                parent == GetCurrentProcessId() ? "(self-test)" : "", age);
  return text;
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

static BOOL IsDaemon(const std::string &described) {
  std::string name = described.substr(0, described.find(' '));
  return name == "gdnc.exe" || name == "gpbs.exe" || name == "gdomap.exe" || name == "gdnc" || name == "gpbs";
}

#if defined(_WIN32)
// The image name alone (no lineage) of each process the last Survivors() call listed, so checks compare structured
// names instead of parsing the display text.
static std::map<unsigned long, std::string> survivorImages;
#endif

// What the run started that is still running, as pid -> image name: the job's own list on Windows (this process
// left out), the reported shells elsewhere.
static std::map<unsigned long, std::string> Survivors() {
  std::map<unsigned long, std::string> alive;
#if defined(_WIN32)
  survivorImages.clear();
  if (runJob != NULL) {
    struct {
      JOBOBJECT_BASIC_PROCESS_ID_LIST list;
      ULONG_PTR more[1023];
    } ids = {};
    if (QueryInformationJobObject(runJob, JobObjectBasicProcessIdList, &ids, sizeof ids, NULL)) {
      for (DWORD i = 0; i < ids.list.NumberOfProcessIdsInList; ++i) {
        unsigned long pid = (unsigned long)ids.list.ProcessIdList[i];
        if (pid != GetCurrentProcessId()) {
          std::string image = ImageName(pid);
          survivorImages[pid] = image;
          alive[pid] = image + Lineage(pid);
        }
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

// The job's processes counted by image name ("conhost.exe x2, sh.exe x2").
static std::string JobSummary() {
  std::map<std::string, int> counts;
  for (auto &entry : Survivors()) counts[entry.second.substr(0, entry.second.find(' '))]++;
  std::string text;
  for (auto &entry : counts) {
    if (!text.empty()) text += ", ";
    text += entry.first + " x" + std::to_string(entry.second);
  }
  return text.empty() ? "nothing" : text;
}

#if defined(_WIN32)
// A process's parent pid as the system lists it, or 0.
static unsigned long ParentPid(unsigned long pid) {
  unsigned long parent = 0;
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32 entry;
    entry.dwSize = sizeof entry;
    for (BOOL more = Process32First(snap, &entry); more; more = Process32Next(snap, &entry)) {
      if (entry.th32ProcessID == pid) parent = entry.th32ParentProcessID;
    }
    CloseHandle(snap);
  }
  return parent;
}

// The creation time of the process behind an open handle, in 100 ns units, or 0 if it can't be read.
static unsigned long long CreationTime(HANDLE h) {
  FILETIME created, exited, kernel, user;
  if (!GetProcessTimes(h, &created, &exited, &kernel, &user)) return 0;
  ULARGE_INTEGER value;
  value.LowPart = created.dwLowDateTime;
  value.HighPart = created.dwHighDateTime;
  return value.QuadPart;
}

// The image name of the process behind an open handle, or "?".
static std::string HandleImageName(HANDLE h) {
  char path[MAX_PATH];
  DWORD size = MAX_PATH;
  if (!QueryFullProcessImageNameA(h, 0, path, &size)) return "?";
  std::string name = path;
  size_t slash = name.find_last_of("\\/");
  return slash == std::string::npos ? name : name.substr(slash + 1);
}

// Whether a survivor is, verifiably, a direct child of a GNUstep daemon this run started and that is still running
// (gpbs's own console host, for one). Every check must hold, or it isn't one:
// - its listed parent is in the run's job and was described as a daemon;
// - both processes can be opened now, and both handles stay open while they are compared (so neither pid can be
//   reused meanwhile);
// - the parent is still running and still has the daemon's image name;
// - the child is still running, and was created no earlier than the parent (so the parent pid wasn't reused by a
//   process started after the child's real parent ended);
// - the child's image, read now from its open handle, is conhost.exe and the same as the image recorded for that pid
//   (case-insensitive), so a reused child pid running something else isn't labelled.
// Names come from the structured record (survivorImages), not the display text; a missing or unreadable name is NO.
// On YES, *why says which daemon and how much later the child started. This only labels the line: such a survivor
// still fails the run until the rule is reviewed.
static BOOL VerifiedDaemonChild(unsigned long pid, const std::map<unsigned long, std::string> &alive, std::string *why) {
  unsigned long parent = ParentPid(pid);
  if (parent == 0 || parent == pid) return NO;
  auto known = alive.find(parent);
  if (known == alive.end() || !IsDaemon(known->second)) return NO;
  auto daemonImage = survivorImages.find(parent);
  auto childImage = survivorImages.find(pid);
  if (daemonImage == survivorImages.end() || childImage == survivorImages.end()) return NO;
  std::string daemonName = daemonImage->second;
  std::string recordedChild = childImage->second;
  if (daemonName.empty() || daemonName == "?" || recordedChild.empty() || recordedChild == "?") return NO;
  if (_stricmp(recordedChild.c_str(), "conhost.exe") != 0) return NO;
  HANDLE child = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
  if (child == NULL) return NO;
  HANDLE daemon = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)parent);
  if (daemon == NULL) {
    CloseHandle(child);
    return NO;
  }
  DWORD childCode = 0, daemonCode = 0;
  unsigned long long childCreated = CreationTime(child), daemonCreated = CreationTime(daemon);
  BOOL ok = GetExitCodeProcess(child, &childCode) && childCode == STILL_ACTIVE &&
            GetExitCodeProcess(daemon, &daemonCode) && daemonCode == STILL_ACTIVE &&
            _stricmp(HandleImageName(daemon).c_str(), daemonName.c_str()) == 0 &&
            _stricmp(HandleImageName(child).c_str(), recordedChild.c_str()) == 0 &&
            _stricmp(HandleImageName(child).c_str(), "conhost.exe") == 0 && childCreated != 0 && daemonCreated != 0 &&
            childCreated >= daemonCreated && ParentPid(pid) == parent;
  if (ok && why) {
    char text[160];
    std::snprintf(text, sizeof text, "direct child of running daemon %lu %s, started %.1fs after it", parent,
                  daemonName.c_str(), (double)(childCreated - daemonCreated) / 1e7);
    *why = text;
  }
  CloseHandle(daemon);
  CloseHandle(child);
  return ok;
}
#endif

// Waits up to five seconds for the run's processes to go, then reports what's left. The number left that fail the
// run (everything but GNUstep daemons).
static size_t ReportSurvivors() {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
  std::map<unsigned long, std::string> alive = Survivors();
  while ([deadline timeIntervalSinceNow] > 0) {
    size_t failing = 0;
    for (auto &entry : alive) failing += IsDaemon(entry.second) ? 0 : 1;
    if (failing == 0) break;
    // On the main thread the run loop keeps turning while it waits, so a teardown that needs it can finish: a survivor
    // then isn't an artifact of the test holding the main thread.
    if ([NSThread isMainThread]) {
      [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    } else {
      [NSThread sleepForTimeInterval:0.1];
    }
    alive = Survivors();
  }
  size_t failing = 0;
  for (auto &entry : alive) {
    BOOL daemon = IsDaemon(entry.second);
    failing += daemon ? 0 : 1;
    const char *label = daemon ? "DAEMON" : "SURVIVOR";
    std::string why;
#if defined(_WIN32)
    // A verified daemon child is labelled apart, with the evidence; it still counts as failing (pending review).
    if (!daemon && VerifiedDaemonChild(entry.first, alive, &why)) label = "SURVIVOR DAEMON-CHILD";
#endif
    char line[384];
    std::snprintf(line, sizeof line, "%s %lu %s%s%s", label, entry.first, entry.second.c_str(), why.empty() ? "" : " -- ",
                  why.c_str());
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
// GNUstep offers a key event to the key window first (-[NSApplication sendEvent:]), so the target is made key first.
static void Key(NSWindow *window, NSString *characters, NSString *base, NSUInteger modifiers) {
  [window makeKeyAndOrderFront:nil];
  [window makeFirstResponder:[window contentView]];
  WaitFor(2, ^BOOL { return [NSApp keyWindow] == window; });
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

// The last line of a view's screen that isn't blank (the prompt line, when the shell is waiting).
static NSString *LastLine(COTTerminalView *view) {
  NSString *last = @"";
  for (NSString *line in [[view session] visibleLines]) {
    NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([trimmed length] > 0) last = trimmed;
  }
  return last;
}

// Proves a key typed at this window reaches this window's shell, from a clean prompt: the prompt line is emptied
// (^U) and must read just "P>", then a marker new to this case is typed key by key through the window and must appear
// on that prompt line, then it is emptied again and must read "P>" before the case types any command (so the marker,
// which starts with "#", can't turn the next command into a comment). Recorded as a ROUTE line.
static BOOL RouteReaches(const char *name, NSWindow *window, COTTerminalView *view) {
  static unsigned routeCount = 0;  // a new marker each time, and the same ones every run
  NSString *marker = [NSString stringWithFormat:@"#route-%s-%u", name, ++routeCount];
  Type(view, @"\x15");
  BOOL clean = WaitFor(5, ^BOOL { return [LastLine(view) isEqualToString:@"P>"]; });
  std::string keysWhat = std::string("route ") + name + " marker keys: dispatch begins";
  Mark(keysWhat.c_str());
  for (NSUInteger i = 0; i < [marker length]; ++i) {
    NSString *ch = [marker substringWithRange:NSMakeRange(i, 1)];
    Key(window, ch, ch, 0);
  }
  keysWhat = std::string("route ") + name + " marker keys: dispatched";
  Mark(keysWhat.c_str());
  NSString *expected = [@"P> " stringByAppendingString:marker];
  BOOL arrived = WaitFor(3, ^BOOL { return [LastLine(view) isEqualToString:expected]; });
  keysWhat = std::string("route ") + name + (arrived ? " marker shown" : " marker not shown after 3 s");
  Mark(keysWhat.c_str());
  Type(view, @"\x15");
  BOOL cleared = WaitFor(3, ^BOOL { return [LastLine(view) isEqualToString:@"P>"]; });
  char line[200];
  std::snprintf(line, sizeof line, "ROUTE %s %s (clean prompt before: %d, cleared after: %d, key window is the target: %d)",
                name, arrived ? "ok" : "NOT DELIVERED", clean, cleared, [NSApp keyWindow] == window);
  Record(line);
  return clean && arrived && cleared;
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

// Window tabbing's state, asked by selector: the methods come from the theme or the module at run time. A window's tab
// group's windows in tab order (nil at one tab, as Apple's -tabbedWindows), and the group's shown window.
static NSArray *TabbedWindows(NSWindow *window) {
  SEL tabbed = NSSelectorFromString(@"tabbedWindows");
  return [window respondsToSelector:tabbed] ? [window performSelector:tabbed] : nil;
}

static NSWindow *ShownTab(NSWindow *window) {
  SEL group = NSSelectorFromString(@"tabGroup");
  id tabGroup = [window respondsToSelector:group] ? [window performSelector:group] : nil;
  SEL selected = NSSelectorFromString(@"selectedWindow");
  return [tabGroup respondsToSelector:selected] ? [tabGroup performSelector:selected] : nil;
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

  // L7: Ctrl+C at a running sleep ends it and copies nothing. The echo that proves the shell is back is typed only
  // after the sleep has started and a fresh prompt has followed the Ctrl+C: an interrupt discards input typed ahead of
  // it, so typing the echo straight away could fail the case with nothing wrong. Each step has its own result.
  {
    COTTerminalView *view = [first terminalView];
    Mark("L7 first pasteboard use: begins");  // the first use starts gpbs; its cost and timing are recorded
    NSInteger changeCount = [[NSPasteboard generalPasteboard] changeCount];
    Mark("L7 first pasteboard use: returned");
    BOOL routed = RouteReaches("L7", [first window], view);
    Type(view, @"sleep 100; echo SLEPT\r");
    // Started: the command is on the prompt line and no new prompt has come back (sleep is running).
    BOOL started = WaitFor(5, ^BOOL { return [LastLine(view) hasPrefix:@"P> sleep 100; echo SLEPT"]; });
    Spin(1.0);
    started = started && [LastLine(view) hasPrefix:@"P> sleep 100; echo SLEPT"];  // still running a second later
    BOOL prompt = NO;
    BOOL interrupted = NO;
    if (started) {
      Mark("L7 Ctrl+C: dispatch begins");
      Key([first window], @"\x03", @"c", NSEventModifierFlagControl);
      Mark("L7 Ctrl+C: dispatched");
      // A fresh prompt: the last line is just the prompt again.
      prompt = WaitFor(5, ^BOOL { return [LastLine(view) isEqualToString:@"P>"]; });
      Mark(prompt ? "L7 fresh prompt after Ctrl+C" : "L7 no fresh prompt 5 s after Ctrl+C");
      if (prompt) {
        Type(view, @"echo AFTER-$((6*7))\r");
        interrupted = WaitFor(5, ^BOOL { return ScreenHas(view, @"AFTER-42"); });
      }
    }
    BOOL copied = [[NSPasteboard generalPasteboard] changeCount] != changeCount;
    Case("L7", routed && started && prompt && interrupted && !copied,
         [NSString stringWithFormat:@"routed=%d started=%d prompt=%d after=%d copied=%d", routed, started, prompt,
                                    interrupted, copied]);
    if (!interrupted) Type(view, @"\x03");  // so a stuck sleep doesn't hold up the cases after this one
  }

  // L8: select a word, Copy and Paste with the shortcuts: it's typed once and the selection is gone.
  {
    COTTerminalView *view = [first terminalView];
    BOOL routed = RouteReaches("L8", [first window], view);
    Type(view, @"clear; echo WORD-ABC\r");
    // Wait for the output line itself: the echoed command line holds the word as soon as it's typed, before the
    // output arrives, so waiting for the word anywhere on screen could read the lines too early.
    BOOL shown = WaitFor(5, ^BOOL {
      for (NSString *line in [[view session] visibleLines]) {
        if ([line hasPrefix:@"WORD-ABC"]) return YES;
      }
      return NO;
    });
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
    Mark("L8 Copy shortcut: dispatch begins");
    Key([first window], @"C", @"c", kMenuModifiers);
    Mark("L8 Copy shortcut: dispatched; clipboard read begins");
    NSString *clip = [[NSPasteboard generalPasteboard] stringForType:NSStringPboardType];
    Mark("L8 clipboard read returned; Paste shortcut: dispatch begins");
    Key([first window], @"V", @"v", kMenuModifiers);
    Mark("L8 Paste shortcut: dispatched");
    BOOL pasted = WaitFor(5, ^BOOL {
      NSUInteger count = 0;
      for (NSString *line in [[view session] visibleLines]) {
        if ([line rangeOfString:@"WORD-ABC"].location != NSNotFound) ++count;
      }
      return count >= 2;  // the echo's output, and the pasted word on the prompt line
    });
    BOOL cleared = [[view selectedText] length] == 0;
    Case("L8", routed && shown && [selected isEqualToString:@"WORD-ABC"] && [clip isEqualToString:@"WORD-ABC"] && pasted && cleared,
         [NSString stringWithFormat:@"routed=%d selected=%@ clipboard=%@ pasted=%d selection-cleared=%d", routed, selected,
                                    clip, pasted, cleared]);
    [selected release];
    Type(view, @"\x15");  // ^U: drop the pasted word from the prompt line
  }

  // L9: the find bar opens on its shortcut; a case-blind find goes to the newer match, then the older one. The two
  // lines differ only in case, so the selected text says which line each search landed on.
  {
    COTTerminalView *view = [first terminalView];
    BOOL routed = RouteReaches("L9", [first window], view);
    // The output must differ from the typed line: waiting for "FIND-b" alone was met by the echoed command before
    // `clear` ran, and the clear then wiped what the finds look for (a failure seen on a slow runner).
    Type(view, @"clear; echo find-a; echo FIND-\"\"b\r");
    BOOL ready = WaitFor(5, ^BOOL { return ScreenHas(view, @"FIND-b") && ScreenHas(view, @"P> "); });
    Key([first window], @"F", @"f", kMenuModifiers);
    BOOL bar = WaitFor(2, ^BOOL { return [view isFindBarVisible]; });
    [view setFindCaseSensitive:NO];
    BOOL found1 = [view findPrevious:@"find-"];
    NSString *one = [[[view selectedText] copy] autorelease];
    BOOL found2 = [view findPrevious:@"find-"];
    NSString *two = [[[view selectedText] copy] autorelease];
    [view hideFindBar];
    Case("L9", ready && routed && bar && found1 && found2 && [one isEqualToString:@"FIND-"] && [two isEqualToString:@"find-"],
         [NSString stringWithFormat:@"ready=%d routed=%d bar=%d first=%@ second=%@ (want FIND- then find-)", ready, routed,
                                    bar, one, two]);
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
    NSUInteger shellLines = [[_shellSection componentsSeparatedByString:@"\n"] count] - 1;
    NSString *badLine = [NSString stringWithFormat:@"line %lu:", (unsigned long)(shellLines + 3)];
    Case("L11", unchanged && [error rangeOfString:badLine].location != NSNotFound,
         [NSString stringWithFormat:@"unchanged=%d want %@ error=%@", unchanged, badLine, error]);
  }

  // L13: tabs (app/TABS-DESIGN.md), in whichever form this run has: window tabbing (the shared code, from the theme or
  // the module beside the executable), where each tab is a window of its own in the first window's tab group, or the
  // app's own strip (COCOATERMINAL_TABS=strip). New Tab from the menu action, then from its shortcut: three tabs, in
  // order, three shells, the bar shown. Previous Tab changes the shown tab; "exit" in it closes only that tab and shows
  // its right neighbour; Close Tab closes the shown one; the window stays with its first tab, whose shell never stopped,
  // and the bar goes again at one tab.
  if ([COTTerminalWindowController usesWindowTabbing]) {
    NSWindow *firstWindow = [first window];
    NSUInteger before = [windows count];
    BOOL oneTab = TabbedWindows(firstWindow) == nil;
    [firstWindow makeKeyAndOrderFront:nil];
    [NSApp sendAction:@selector(newTab:) to:first from:nil];
    BOOL byMenu = [windows count] == before + 1 && [TabbedWindows(firstWindow) count] == 2;
    COTTerminalWindowController *b = byMenu ? [windows lastObject] : nil;
    unsigned long pidB = b ? [self waitForShell:b limit:20] : 0;
    // The shortcut in the new tab's window, as a user presses it there: the next tab goes to its right.
    [[b window] makeKeyAndOrderFront:nil];
    Key(b ? [b window] : firstWindow, @"T", @"t", kMenuModifiers);
    BOOL byKey = WaitFor(5, ^BOOL { return [windows count] == before + 2; });
    COTTerminalWindowController *c = byKey ? [windows lastObject] : nil;
    unsigned long pidC = c ? [self waitForShell:c limit:20] : 0;
    NSArray *order = TabbedWindows(firstWindow);
    BOOL inOrder = b && c && [order count] == 3 && [order objectAtIndex:0] == firstWindow &&
                   [order objectAtIndex:1] == [b window] && [order objectAtIndex:2] == [c window];
    BOOL shownC = ShownTab(firstWindow) == [c window];
    [[c window] makeKeyAndOrderFront:nil];
    [NSApp sendAction:@selector(selectPreviousTab:) to:nil from:nil];
    BOOL switched = WaitFor(2, ^BOOL { return ShownTab(firstWindow) == [b window]; });
    Type([b terminalView], @"exit\r");
    BOOL exitClosedTab = WaitFor(10, ^BOOL {
      return [windows count] == before + 1 && [TabbedWindows(firstWindow) count] == 2;
    });
    BOOL showsC = ShownTab(firstWindow) == [c window];
    // Its shortcut in the shown tab's window: closes that tab, not the group.
    [[c window] makeKeyAndOrderFront:nil];
    Key(c ? [c window] : firstWindow, @"W", @"w", kMenuModifiers);
    BOOL closeTab = WaitFor(5, ^BOOL { return [windows count] == before && TabbedWindows(firstWindow) == nil; }) &&
                    [windows indexOfObjectIdenticalTo:first] != NSNotFound;
    BOOL ended = WaitFor(5, ^BOOL { return (pidB == 0 || !ProcessAlive(pidB)) && (pidC == 0 || !ProcessAlive(pidC)); });
    BOOL backToFirst = ProcessAlive(firstPid) && [[[first terminalView] session] isRunning] && [firstWindow isVisible] &&
                       [windows indexOfObjectIdenticalTo:first] != NSNotFound;
    Case("L13", oneTab && byMenu && byKey && pidB && pidC && pidB != pidC && inOrder && shownC && switched &&
                    exitClosedTab && showsC && closeTab && ended && backToFirst,
         [NSString stringWithFormat:@"tabs=window-tabbing one-tab=%d menu=%d key=%d pids %lu %lu in-order=%d "
                                    @"shown-new=%d switched=%d exit-closed-tab=%d shows-right-neighbour=%d close-tab=%d "
                                    @"shells-ended=%d back-to-first=%d",
                                    oneTab, byMenu, byKey, pidB, pidC, inOrder, shownC, switched, exitClosedTab, showsC,
                                    closeTab, ended, backToFirst]);
  } else {
    BOOL oneTabNoStrip = [first tabCount] == 1 && ![first isTabStripVisible];
    COTTerminalView *firstView = [first terminalView];  // its pid line may have scrolled off by now: compare the view
    [[first window] makeKeyAndOrderFront:nil];
    [NSApp sendAction:@selector(newTab:) to:first from:nil];
    BOOL byMenu = [first tabCount] == 2;
    unsigned long pidB = [self waitForShell:first limit:20];
    Key([first window], @"T", @"t", kMenuModifiers);
    BOOL byKey = WaitFor(5, ^BOOL { return [first tabCount] == 3; });
    unsigned long pidC = [self waitForShell:first limit:20];
    BOOL strip = [first isTabStripVisible];
    COTTerminalView *shown = [first terminalView];
    [NSApp sendAction:@selector(selectPreviousTab:) to:first from:nil];
    BOOL switched = [first terminalView] != shown && ReportedPid([first terminalView]) == pidB;
    Type([first terminalView], @"exit\r");
    BOOL exitClosedTab = WaitFor(10, ^BOOL { return [first tabCount] == 2; });
    BOOL showsC = ReportedPid([first terminalView]) == pidC;
    // Its shortcut, through the responder chain as a user's press goes: the window itself must not take it as
    // Close Window (NSWindow answers -performClose:, ahead of its delegate).
    [[first window] makeKeyAndOrderFront:nil];
    Key([first window], @"W", @"w", kMenuModifiers);
    BOOL closeTab = WaitFor(5, ^BOOL { return [first tabCount] == 1; }) &&
                    [windows indexOfObjectIdenticalTo:first] != NSNotFound;
    BOOL ended = WaitFor(5, ^BOOL { return (pidB == 0 || !ProcessAlive(pidB)) && (pidC == 0 || !ProcessAlive(pidC)); });
    BOOL backToFirst = [first terminalView] == firstView && ProcessAlive(firstPid) &&
                       [[[first terminalView] session] isRunning] && ![first isTabStripVisible] &&
                       [windows indexOfObjectIdenticalTo:first] != NSNotFound;
    Case("L13", oneTabNoStrip && byMenu && byKey && pidB && pidC && pidB != pidC && strip && switched && exitClosedTab &&
                    showsC && closeTab && ended && backToFirst,
         [NSString stringWithFormat:@"tabs=strip one-tab-no-strip=%d menu=%d key=%d pids %lu %lu strip=%d switched=%d "
                                    @"exit-closed-tab=%d "
                                    @"shows-right-neighbour=%d close-tab=%d shells-ended=%d back-to-first=%d",
                                    oneTabNoStrip, byMenu, byKey, pidB, pidC, strip, switched, exitClosedTab, showsC,
                                    closeTab, ended, backToFirst]);
  }

  // L4: close one window from the menu action and one with its shortcut: their shells end within 5 s, the rest stay.
  {
    COTTerminalWindowController *a = [windows objectAtIndex:1];
    COTTerminalWindowController *b = [windows objectAtIndex:2];
    unsigned long pidA = ReportedPid([a terminalView]);
    unsigned long pidB = ReportedPid([b terminalView]);
    NSUInteger before = [windows count];
    [[a window] makeKeyAndOrderFront:nil];
    [NSApp sendAction:@selector(closeWindow:) to:a from:nil];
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

#if defined(_WIN32)
  {  // Whether this test owns a console itself, and who shares it: a console made for it at start is not in the job.
    DWORD shared[16];
    DWORD count = GetConsoleProcessList(shared, 16);
    char line[160];
    std::snprintf(line, sizeof line, "CONSOLE own=%d processes-attached=%lu", GetConsoleWindow() != NULL,
                  (unsigned long)count);
    Record(line);
    std::string job = "JOB at start: " + JobSummary();
    Record(job.c_str());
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
#if defined(COCOATERMINAL_WINDOW_TABBING)
  COTLoadWindowTabbing();  // as main.mm does, after the theme is up
#endif
  COTSelfTestDelegate *delegate = [[COTSelfTestDelegate alloc] init];
  [delegate setConfigPath:configPath shellSection:config];
  [app setDelegate:delegate];
  [app run];
  [pool drain];
  Finish(1);  // -run returned without the app quitting through its delegate
  return 1;
}
