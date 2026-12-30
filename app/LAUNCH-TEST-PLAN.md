# CocoaTerminal.app: a launch test that needs neither a zip nor the shared desktop

Status: **plan only.** Nothing here has been run, and none of it runs until a host is approved for it.

## Why a plan

The app has been built but never started. The development machine's desktop is shared, so no GNUstep window opens
there; the zip waits on the rights review. This test runs the build tree as it is (`build2/CocoaTerminal.exe`
with `PATH` pointing at the toolchain), so it needs no bundling.

## Where it could run (one to be approved)

1. **A Linux host under Xvfb (preferred).** The app is portable; GNUstep's X11 backend draws into a private virtual
   display that nobody sees. Needs: a Linux host with the GNUstep toolchain, approved for GUI processes. Tests the app
   code and the library, not the Windows backend or ConPTY.
2. **A Windows session of its own** (a second user session on a host where that's allowed, or a Windows VM nobody
   else uses). Tests the Windows backend and ConPTY. Needs the host approved; nothing on a shared desktop.
3. **A private Win32 desktop** (`CreateDesktop`, the app started with `STARTUPINFO.lpDesktop` set to it) in a session
   approved for it: windows exist and get input, but never appear on the visible desktop. Unproven with GNUstep
   (painting on a desktop that's never switched to may not happen), so only after 1 or 2.

## Containment (every option)

- Start the app inside a **job object made for the run** (`KILL_ON_JOB_CLOSE`; on Linux, a fresh process group or
  cgroup), so every process it starts (shells, `conhost`/`OpenConsole`, `gdnc`, `gpbs`) belongs to the run and ends
  with it. No cleanup by name or start time: those can match processes the run didn't start.
- A config file in a temporary folder through `COCOATERMINAL_CONFIG`; a temporary `HOME`/`APPDATA` so nothing of the
  user's is read or written.
- A time limit for the whole run; one attempt per case unless a rerun is approved.

## Cases (each with its pass line, written down before the run)

| # | What | Pass |
|---|---|---|
| L1 | Start with no config | one window, a shell prompt appears within 20 s; nothing on stderr but the renderer line |
| L2 | Start with a broken config | the window opens with defaults; stderr names the bad line |
| L3 | New Window (menu, then Ctrl+Shift+N) | two windows, two shells, each its own process |
| L4 | Close one window (menu, then Ctrl+Shift+W) | that shell process ends within 5 s; the other window and shell untouched |
| L5 | `exit` in a shell | its window closes; the app stays while another window is open |
| L6 | Close the last window | the app exits; the job holds no process afterwards |
| L7 | Ctrl+C at a running `sleep 100` | the sleep ends (^C reached the shell); nothing copied |
| L8 | Select text, Ctrl+Shift+C, Ctrl+Shift+V | the text is pasted once and the selection is gone (54ab7b8) |
| L9 | Ctrl+Shift+F, type a word in the scrollback, Enter twice | the newer, then the older match selected and shown |
| L10 | Save the config with a new font size and colour | open windows change within 2 s; a new window uses it |
| L11 | Save it with a broken line | nothing changes; stderr says it was refused |
| L12 | Data trimmed to the "needed" list in PACKAGING-RIGHTS.md | L1-L9 still pass (shows which optional data really is optional) |
| L13 | Tabs: New Tab (menu, then shortcut), Previous Tab, `exit` in a tab, Close Tab | three tabs with three shells and the strip shown; switching changes the shown tab; `exit` closes only its tab; Close Tab closes the shown one; the window is left with its first tab, its shell never stopped, the strip hidden again |

Evidence per case: the app's stderr, the job's process list before and after, and a screenshot from the private
display or session only (never the shared one).

## The driver

`tests/app/COTAppSelfTest.mm` (target `CocoaTerminalAppSelfTest`, built with `COCOATERMINAL_BUILD_APP=ON`, never a
ctest test) runs L1 and L3-L11 inside one process with the app's own delegate and window controllers. Synthetic menu
actions and key events; fixed shell commands; a time limit per case and 240 s overall. Each shell reports its Windows
process id; at the end every process the run started (on Windows, every descendant) that is still alive is listed as a
failure and ended explicitly, so teardown is measured rather than left to the host being thrown away. The CI draft
(`.github/workflows/ci.yml`, Windows job) runs it once after ctest and keeps its result file. L2 is covered by L11 and
`CocoaTerminalAppConfigTests`; L12 waits on the packaging review.

## Not covered by this plan

ConPTY bundled beside the exe (needs `conpty.dll`, flag 7); the Windows zip itself; high-DPI and IME on a real
keyboard; tabs (v1.1).
