# CocoaTerminal API

How to embed a terminal in a GNUstep or macOS application. The headers under `include/CocoaTerminal/` are the
reference; this page says how the pieces fit and what you can rely on.

```objc
#import <CocoaTerminal/CocoaTerminal.h>
```

Link `CocoaTerminal` (CMake: `target_link_libraries(app PRIVATE CocoaTerminal::CocoaTerminal)` inside this tree; an
installed build has `libCocoaTerminal` and the headers). It also needs libvterm.

## The three objects

| Class | Role |
|---|---|
| `COTTerminalConfiguration` | What to run and how: shell command, environment, working directory, theme, scrollback, renderer, and the input and sizing policies. Copied when a session is made. |
| `COTTerminalSession` | The terminal itself: the child process (a PTY, or ConPTY on Windows), the parser, the screen and the scrollback. Usable without a view. |
| `COTTerminalView` | An `NSView` that shows a session and handles keys, mouse, selection, search, links, zoom and the find bar. It makes its own session and is its delegate. |

`COTTerminalTheme` holds fonts, colours (including the 16-colour palette), cursor style, insets, line spacing and opacity. `+defaultTheme` is dark. For a light background use `+lightTheme`, whose palette stays readable there; setting only a
light background colour keeps the dark palette, whose yellow, green, cyan and white are nearly invisible on light.

## Minimal use

```objc
COTTerminalConfiguration *configuration = [COTTerminalConfiguration defaultConfiguration];
[configuration setShellCommand:@[ @"/bin/bash", @"-l" ]];
COTTerminalView *view = [[COTTerminalView alloc] initWithFrame:frame configuration:configuration];
[window setContentView:view];
NSError *error = nil;
if (![view startTerminalWithError:&error]) NSLog(@"%@", error);
```

The default configuration's `shellCommand` is `$SHELL`, else `/bin/sh` (on Windows, `$SHELL` when it's a Windows
path, else `powershell.exe`). The child's environment is the host's, plus `environment`, minus the host's credentials (see the
header: `TMUX*`, `AIMGR_*`, names ending `_TOKEN`, `_SECRET`, `_KEY`, and others).

The view sizes the terminal to its bounds (`COTTerminalSizingPolicyFollowView`). It posts
`COTTerminalViewDidExitNotification` when the child exits, with `COTTerminalExitStatusUserInfoKey`; `exitBehavior`
can close the owning window or quit the application instead of keeping the view open.

## Threading

- Make, configure and call sessions and views on the **main thread**.
- Output is parsed on the session's own serial queue. The screen you read (`visibleLines`, `styledVisibleRows`,
  cursor, viewport) is a snapshot published from there, so reads never block on parsing.
- **Every delegate callback and every notification arrives on the main thread.**
- Don't call `-poll` from a delegate callback that runs on the session's queue; it's refused and reported in
  `transportError`. On Windows `-poll` does nothing (a reader thread delivers output).

## Session delegate (`COTTerminalDelegate`)

All methods are optional. A `COTTerminalView` is its session's delegate; to hear these with a view, either observe
the notifications below or replace the delegate (and forward what the view needs, or it won't redraw).

| Method | When |
|---|---|
| `terminalSessionDidUpdateScreen:` | The screen changed. |
| `terminalSession:didChangeTitle:` | OSC 0/2 set the title. |
| `terminalSessionDidRequestBell:` | BEL. |
| `terminalSession:didFinishCommand:` | A shell marked a command as finished (OSC 133 D). |
| `terminalSession:didChangeWorkingDirectory:` | The shell reported its directory (OSC 7): a file `NSURL`. |
| `terminalSession:didRequestNotificationWithTitle:body:` | A program asked for a desktop notification (OSC 9 or OSC 777;notify). |
| `terminalSession:didExitWithStatus:` | The child exited (Unix: a raw wait status; Windows: the exit code). Once. |
| `terminalSession:didLoseChildWithError:` | The child's status couldn't be had (for example `ECHILD`). |
| `terminalSession:didEncounterTransportError:` | Reading or writing the PTY failed. |

## Notifications

| Name | Object | userInfo |
|---|---|---|
| `COTTerminalViewDidUpdateScreenNotification` | view | none. At most once per repaint tick, visible or not (mark a background tab). |
| `COTTerminalViewDidExitNotification` | view | `COTTerminalExitStatusUserInfoKey` |
| `COTTerminalSessionCommandDidFinishNotification` | session | the finished command (keys below) |
| `COTTerminalSessionWorkingDirectoryDidChangeNotification` | session | `COTTerminalWorkingDirectoryKey`: file `NSURL` |
| `COTTerminalSessionDesktopNotificationRequestNotification` | session | `COTTerminalNotificationTitleKey` (may be empty), `COTTerminalNotificationBodyKey` |

The library shows no desktop notification itself and doesn't change directory: both are the host's call.

## Line numbers

Search, prompts, commands and hyperlinks share one numbering: **line 0 is the oldest scrollback line**, the scrollback
follows, then the screen's rows (`-lineCount` in all). A line dropped from the front of a full scrollback shifts the
numbers of the rest. To turn a view row into a line: `scrollbackLineCount - viewportOffset + row`.

## Features by escape sequence

| Sequence | What the program gets | API |
|---|---|---|
| OSC 133 A/B/C/D | Shell integration: prompts and finished commands (text, output, exit status) | `promptLines`, `lastFinishedCommand`, `didFinishCommand:`; view `scrollToPreviousPrompt` / `scrollToNextPrompt` |
| OSC 8 | Hyperlinks over text | session `hyperlinkAtLine:column:`; view `linkAtRow:column:` (also finds URLs in plain text), underlined under the pointer (`hoveredLink`), Ctrl-click (Cmd-click on a Mac) → `openLink:` |
| OSC 7 | Working directory | `workingDirectory`, `didChangeWorkingDirectory:` |
| OSC 9, OSC 777;notify | Desktop notification request | `didRequestNotificationWithTitle:body:` |
| OSC 52 | Clipboard write, and read (`?`) | `lastClipboardWrite`, `clipboardWriteCount`; a read asks the pasteboard on the main thread |
| OSC 0/2 | Title | `title`, `didChangeTitle:` |
| Mouse modes, bracketed paste, focus reporting, alternate scroll | as xterm | `is...Enabled` getters; the view acts on them |

Hyperlinks: only `http`, `https`, `ftp`, `file` and `mailto` links are returned. A link is the span the program wrote
between OSC 8's open and close, and counts only while that text is still there. On Windows, `openLink:` opens the
folder of a file link to something runnable (`.exe`, `.bat`, `.lnk`, `.ps1` and the like) rather than the file: a
link's text needn't say where it goes. Override `openLink:` in a subclass to open links your own way.

## Read-only terminals

`COTTerminalInputPolicyObserve` with `COTTerminalSizingPolicyFixedGrid` shows output from elsewhere
(`-ingestOutputData:`) and sends nothing back, clipboard included. See [OBSERVER_POLICY.md](OBSERVER_POLICY.md).

## Sending input

`-sendInput:` (refused in Observe) or `-trySendInput:`, which says whether it was accepted, backpressured (over 1 MiB
pending), closed or failed. Neither retries.

`keyboardCapturePolicy` says who gets a key first while the view has the focus: the terminal (the default), the host's
main menu (`HostPreferred`), or the program alone, with the view's own shortcuts off (`TerminalExclusive`).
`controlVPastes` and `controlCCopiesSelection` (both off by default) give Windows Terminal's clipboard keys: Ctrl+V
pastes, and Ctrl+C copies a selection and is ^C without one. Ctrl+Shift+V and Ctrl+Shift+C work either way.

## Rendering

`renderer` chooses Cairo, OpenGL or Automatic (the default: OpenGL only where it can draw straight into the window
and the theme is opaque). OpenGL falls back to Cairo, saying why on stderr, without OpenGL 3.3. The README's Windows
section covers presentation, glyphs and tuning. `performanceSnapshot` reports which renderer and presentation drew
the last frame, with frame counters; its documented keys are supported API.

## What you can rely on

- Everything declared in `include/CocoaTerminal/` is public. Keys documented as supported (`performanceSnapshot`'s,
  the command and notification keys) keep their meaning.
- Anything in `src/` (including `COTTerminalSessionInternal.h` and the C++ grid) is not API and changes freely.
- The library is pre-1.0: a public method may still change, and when one does the commit says so.

## Environment variables

For diagnosis and tuning rather than for apps to set: `COCOATERMINAL_RENDERER` (`cairo`, `gl`, `auto`),
`COCOATERMINAL_CONPTY` (`system` or a `conpty.dll` path), `COCOATERMINAL_GL_PRESENT` (`window`, `image`),
`COCOATERMINAL_GL_GLYPHS`, `COCOATERMINAL_GL_ANTIALIAS`, `COCOATERMINAL_GL_CONTRAST`, `COCOATERMINAL_GL_GAMMA`,
`COCOATERMINAL_GL_HINTING`, `COCOATERMINAL_GL_VSYNC`, `COCOATERMINAL_MAX_FPS`, `COCOATERMINAL_FONT_DPI`,
`COCOATERMINAL_PERF_LOG=1`, `COCOATERMINAL_GL_DEBUG=1`, `COTTERMINAL_DEBUG_KEYS=1`.

`COCOATERMINAL_PERF_LOG` writes to stderr, at most once a second for each terminal and only while it has output: reads,
bytes, redraws and `scrollback`, the lines of scrollback held. An app can read that count itself at any time with
`-[COTTerminalSession scrollbackLineCount]`. `COTTERMINAL_DEBUG_KEYS` logs the keys pressed, so don't leave it on.
