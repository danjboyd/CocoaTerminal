// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// A selection and Paste, with no window and no shell. A paste goes in as typing does, and its echo can rewrite the
// selected rows in place: no line moves, so the snapshot check (COTSelectionStaleTests) can't notice, and Copy would
// give the new text under the old selection. So a paste that sends something drops the selection, as -keyDown: does
// for typing; a paste that sends nothing (empty or no clipboard, input refused) keeps it. Ctrl+C with a selection still
// goes to the shell as ^C (copying with Ctrl+C is the opt-in controlCCopiesSelection, off here).
//
// The session observes (no child; output is fed in). The test lets it take input and records what would be sent
// instead of sending it; the clipboard is a stand-in, so the real one is never read or written.
//
// Exit 0: every case right. 1: a case wrong. 2: a control failed, so the test itself is wrong.

#import <CocoaTerminal/CocoaTerminal.h>
#import <objc/runtime.h>
#if defined(_WIN32) && !defined(HAVE_MODE_T)
#define HAVE_MODE_T 1  // as in COTTerminalSession.mm: MinGW already has mode_t
#endif
#import <dispatch/dispatch.h>

#include <cstdio>
#include <string>

// The stand-in pasteboard: what Paste reads, and what Copy writes.
// The replaced method's own type encoding: BOOL is signed char on some platforms and unsigned char on others, and
// libobjc2's typed selectors ignore a replacement registered under the wrong types.
static const char *OriginalTypes(Class cls, SEL sel) {
  return method_getTypeEncoding(class_getInstanceMethod(cls, sel));
}

static NSString *clipboard;  // what -stringForType: gives (nil: nothing)
static int clipboardReads;
static NSString *copied;
static int pasteboardWrites;
@interface COTPasteSpyPasteboard : NSObject
@end
@implementation COTPasteSpyPasteboard
- (NSInteger)declareTypes:(NSArray *)types owner:(id)owner {
  (void)types;
  (void)owner;
  return 0;
}
- (BOOL)setString:(NSString *)string forType:(NSString *)type {
  (void)type;
  ++pasteboardWrites;
  [copied release];
  copied = [string copy];
  return YES;
}
- (NSString *)stringForType:(NSString *)type {
  (void)type;
  ++clipboardReads;
  return clipboard;
}
@end
static id spyPasteboard;
static id generalPasteboard(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return spyPasteboard;
}
static BOOL allowed = YES;
static BOOL copyAllowed = YES;
static BOOL allowYes(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return copyAllowed;
}
static BOOL allowInput(id self, SEL _cmd) {
  (void)self;
  (void)_cmd;
  return allowed;
}
// What the view would send to the shell.
static NSMutableData *sent;
static void recordInput(id self, SEL _cmd, NSData *data) {
  (void)self;
  (void)_cmd;
  [sent appendData:data];
}

static void drain(COTTerminalSession *session) {
  Ivar ivar = class_getInstanceVariable([COTTerminalSession class], "_terminalQueue");
  dispatch_queue_t queue = *(dispatch_queue_t *)((char *)session + ivar_getOffset(ivar));
  dispatch_sync(queue, ^{});
}

static void feed(COTTerminalSession *session, NSString *text) {
  [session ingestOutputData:[text dataUsingEncoding:NSUTF8StringEncoding]];
  drain(session);
}

@interface COTTerminalView (PasteSelectionTests)
- (void)selectFromRow:(NSInteger)startRow column:(NSInteger)startColumn toRow:(NSInteger)endRow column:(NSInteger)endColumn
           onSnapshot:(id)snapshot;
- (void)paste:(id)sender;
@end
@interface COTTerminalSession (PasteSelectionTests)
- (id)currentSnapshot;
@end

static COTTerminalView *makeView() {
  COTTerminalConfiguration *config = [[[COTTerminalConfiguration defaultConfiguration] copy] autorelease];
  config.inputPolicy = COTTerminalInputPolicyObserve;
  config.sizingPolicy = COTTerminalSizingPolicyFixedGrid;
  config.initialColumns = 20;
  config.initialRows = 4;
  COTTerminalView *view = [[[COTTerminalView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)
                                                    configuration:config] autorelease];
  feed([view session], @"one\r\ntwo\r\nABC");  // the cursor stays on row 2, after "ABC"
  return view;
}

// Columns 0-2 of row 2: "ABC".
static void selectABC(COTTerminalView *view) {
  [view selectFromRow:2 column:0 toRow:2 column:3 onSnapshot:[[view session] currentSnapshot]];
}

static std::string trimmed(NSString *text) {
  std::string out = text ? [text UTF8String] : "";
  while (!out.empty() && out.back() == ' ') out.pop_back();
  return out;
}

static std::string printable(NSData *data) {
  std::string out;
  const unsigned char *bytes = (const unsigned char *)[data bytes];
  for (NSUInteger i = 0; i < [data length]; ++i) {
    char buffer[8];
    if (bytes[i] < 0x20 || bytes[i] >= 0x7f) {
      std::snprintf(buffer, sizeof buffer, "\\x%02x", bytes[i]);
      out += buffer;
    } else {
      out += (char)bytes[i];
    }
  }
  return out;
}

static int failures;
static int controlFailures;

// After the step: -selectedText and Copy give "ABC" (kept) or nothing with the pasteboard untouched (dropped), and the
// shell got exactly `expectSent`.
static void check(const char *name, BOOL control, COTTerminalView *view, BOOL expectKept, const std::string &expectSent) {
  drain([view session]);
  [copied release];
  copied = nil;
  pasteboardWrites = 0;
  std::string text = trimmed([view selectedText]);
  [view copySelection];
  std::string copy = trimmed(copied);
  BOOL kept = text == "ABC" && copy == "ABC" && pasteboardWrites == 1;
  BOOL dropped = text.empty() && pasteboardWrites == 0;
  std::string got = printable(sent);
  BOOL right = (expectKept ? kept : dropped) && got == expectSent;
  std::printf("%s %s: selectedText \"%s\"  Copy \"%s\" (writes %d)  sent \"%s\" (want %s, \"%s\")\n",
              right ? "PASS" : "FAIL", name, text.c_str(), copy.c_str(), pasteboardWrites, got.c_str(),
              expectKept ? "kept" : "dropped", expectSent.c_str());
  if (!right) {
    if (control) {
      ++controlFailures;
    } else {
      ++failures;
    }
  }
}

static void reset() {
  [sent setLength:0];
  clipboardReads = 0;
  allowed = YES;
  [clipboard release];
  clipboard = nil;
}

static NSEvent *ctrlKey(NSString *characters, NSString *base) {
  return [NSEvent keyEventWithType:NSKeyDown
                          location:NSZeroPoint
                     modifierFlags:NSEventModifierFlagControl
                         timestamp:0
                      windowNumber:0
                           context:nil
                        characters:characters
       charactersIgnoringModifiers:base
                         isARepeat:NO
                           keyCode:8];  // the Mac key code for C
}

int main() {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  [NSApplication sharedApplication];
  sent = [[NSMutableData alloc] init];
  spyPasteboard = [[COTPasteSpyPasteboard alloc] init];
  class_replaceMethod(object_getClass([NSPasteboard class]), @selector(generalPasteboard), (IMP)generalPasteboard,
                      OriginalTypes(object_getClass([NSPasteboard class]), @selector(generalPasteboard)));
  class_replaceMethod([COTTerminalSession class], @selector(allowsLocalCopy), (IMP)allowYes, OriginalTypes([COTTerminalSession class], @selector(allowsLocalCopy)));
  class_replaceMethod([COTTerminalSession class], @selector(allowsInput), (IMP)allowInput, OriginalTypes([COTTerminalSession class], @selector(allowsInput)));
  class_replaceMethod([COTTerminalSession class], @selector(sendInput:), (IMP)recordInput, OriginalTypes([COTTerminalSession class], @selector(sendInput:)));

  {  // I0, control: each replacement is what a message actually reaches (its answer follows the test's flag).
    reset();
    COTTerminalView *view = makeView();
    COTTerminalSession *session = [view session];
    copyAllowed = NO;
    allowed = NO;
    BOOL copyOff = [session allowsLocalCopy], inputOff = [session allowsInput];
    copyAllowed = YES;
    allowed = YES;
    BOOL copyOn = [session allowsLocalCopy], inputOn = [session allowsInput];
    [session sendInput:[@"I0" dataUsingEncoding:NSUTF8StringEncoding]];
    BOOL recorded = [sent isEqualToData:[@"I0" dataUsingEncoding:NSUTF8StringEncoding]];
    BOOL spy = [NSPasteboard generalPasteboard] == spyPasteboard;
    BOOL ok = !copyOff && copyOn && !inputOff && inputOn && recorded && spy;
    std::printf("%s I0 control, replacements reached: allowsLocalCopy off=%d on=%d, allowsInput off=%d on=%d, "
                "sendInput recorded=%d, generalPasteboard spy=%d\n", ok ? "ok  " : "FAIL", copyOff, copyOn, inputOff,
                inputOn, recorded, spy);
    if (!ok) ++controlFailures;
    reset();
  }
  {  // K0: nothing happens; the selection and Copy work.
    reset();
    COTTerminalView *view = makeView();
    selectABC(view);
    check("K0 control, no paste", YES, view, YES, "");
  }
  {  // K1: the echo of a paste rewrites the selected row in place, with no paste: this is what the snapshot can't see
     // (the selection is kept, and Copy gives the new text). If this ever drops, the paste cases below prove nothing.
    reset();
    COTTerminalView *view = makeView();
    selectABC(view);
    feed([view session], @"\rXYZ");
    drain([view session]);
    std::string text = trimmed([view selectedText]);
    BOOL right = text == "XYZ";
    std::printf("%s K1 control, in-place rewrite without paste keeps the selection: selectedText \"%s\"\n",
                right ? "PASS" : "FAIL", text.c_str());
    if (!right) ++controlFailures;
  }
  {  // P1: paste, then its echo rewrites the selected row: Copy must not give the echo.
    reset();
    clipboard = [@"XYZ" retain];
    COTTerminalView *view = makeView();
    selectABC(view);
    [view pasteFromClipboard];
    feed([view session], @"\rXYZ");
    check("P1 paste, echo rewrites the selected row", NO, view, NO, "XYZ");
  }
  {  // P2: paste with no echo yet: the selection is dropped when the paste goes in.
    reset();
    clipboard = [@"ls\n" retain];
    COTTerminalView *view = makeView();
    selectABC(view);
    [view pasteFromClipboard];
    check("P2 paste, no echo", NO, view, NO, "ls\\x0d");
  }
  {  // P3: paste through the menu action (-paste:), the same.
    reset();
    clipboard = [@"x" retain];
    COTTerminalView *view = makeView();
    selectABC(view);
    [view paste:nil];
    check("P3 paste: (menu)", NO, view, NO, "x");
  }
  {  // E1: an empty clipboard: nothing sent, the selection stays.
    reset();
    clipboard = [@"" retain];
    COTTerminalView *view = makeView();
    selectABC(view);
    [view pasteFromClipboard];
    check("E1 empty clipboard keeps the selection", NO, view, YES, "");
  }
  {  // E2: no text on the clipboard at all.
    reset();
    COTTerminalView *view = makeView();
    selectABC(view);
    [view pasteFromClipboard];
    check("E2 no clipboard text keeps the selection", NO, view, YES, "");
  }
  {  // X1: input refused: the clipboard isn't even read, the selection stays.
    reset();
    clipboard = [@"secret" retain];
    COTTerminalView *view = makeView();
    selectABC(view);
    allowed = NO;
    [view pasteFromClipboard];
    int reads = clipboardReads;
    allowed = YES;  // so Copy below is the only thing checked
    check("X1 input refused keeps the selection", NO, view, YES, "");
    if (reads != 0) {
      std::printf("FAIL X1 the clipboard was read %d times with input refused\n", reads);
      ++failures;
    }
  }
  {  // C1: Ctrl+C with a selection is ^C for the shell, not Copy (typing drops the selection, as before).
    reset();
    COTTerminalView *view = makeView();
    selectABC(view);
    pasteboardWrites = 0;
    [view keyDown:ctrlKey(@"\x03", @"c")];
    int writes = pasteboardWrites;
    check("C1 Ctrl+C goes to the shell", NO, view, NO, "\\x03");
    if (writes != 0) {
      std::printf("FAIL C1 Ctrl+C wrote the pasteboard %d times\n", writes);
      ++failures;
    }
  }

  [pool drain];
  if (controlFailures > 0) {
    std::printf("controls failed: %d\n", controlFailures);
    return 2;
  }
  std::printf("%s: %d case(s) wrong\n", failures ? "FAIL" : "PASS", failures);
  return failures ? 1 : 0;
}
