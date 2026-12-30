# CocoaTerminal

CocoaTerminal is an embeddable Cocoa/AppKit terminal view for GNUstep and macOS. The project is intentionally small at the UI boundary and keeps terminal state in a portable core so the widget can be used by other applications as a library.

It runs on GNUstep/Linux and macOS with a Unix PTY-backed shell, and on GNUstep/Windows (MSYS2) with a ConPTY-backed one.

## Build

```sh
cmake -S . -B build -G Ninja
cmake --build build
ctest --test-dir build
```

On this machine, GNUstep is installed under `/usr/GNUstep` and `gnustep-config` is available at `/usr/GNUstep/System/Tools/gnustep-config`.

### Windows (MSYS2 CLANG64)

Needs Windows 10 1809 or later (ConPTY) and MSYS2's CLANG64 GNUstep packages:

```sh
pacman -S --needed mingw-w64-clang-x86_64-{gnustep-base,gnustep-gui,gnustep-back,libvterm,cmake,ninja}
pacman -S --needed --overwrite '/clang64/include/Block*.h' mingw-w64-clang-x86_64-libdispatch  # libobjc2 has Block.h too
CC=clang CXX=clang++ OBJC=clang OBJCXX=clang++ cmake -S . -B build-win -G Ninja
cmake --build build-win
ctest --test-dir build-win
```

Run from a CLANG64 shell, or put `C:\msys64\clang64\bin` on `PATH` for the DLLs. The shell is `$SHELL` when that's a
Windows path, else `powershell.exe`; set `[shell] program` in the config for another (`cmd.exe`, `pwsh.exe`,
`C:\msys64\usr\bin\bash.exe`, `wsl.exe`).

Differences from Linux worth knowing:

- The session's output arrives from a reader thread; `-poll` does nothing.
- An exit status is the process's exit code, not a `waitpid` status.
- GNUstep's Windows build doesn't drain the main dispatch queue on its own, so the library hooks it into the main run
  loop when the first session is created.
- Windows' built-in ConPTY forwards a mouse-mode request (`CSI ? 1000 h` and friends) only from a program that reads
  VT input (tmux, vim, MSYS2's shells, ssh, WSL); from others it's dropped. It also drops a clipboard query (OSC 52
  `?`), and an OSC 52 write from PowerShell.
- Ship Microsoft's own ConPTY beside the program to avoid that: `conpty.dll` and `OpenConsole.exe` from the
  `Microsoft.Windows.Console.ConPTY` NuGet package (MIT; tested with 1.25.261109001), as Windows Terminal does. When
  `conpty.dll` sits next to the executable it's used instead of the built-in functions; it passes every sequence
  through as the program wrote it. `COCOATERMINAL_CONPTY=system` forces the built-in one, or set it to a
  `conpty.dll`'s full path.
- On Windows, narrowing the window while a full-screen program (vim, less) is open can leave the cursor on the wrong row
  once it exits, so the shell writes over older text. That's Windows' console: it re-wraps the text but puts the cursor
  back at the row it had before. Windows Terminal 1.25 does the same. To avoid it, leave the window's width alone until
  the program exits, or set it back first.
- A configuration's `renderer` (`COTTerminalRendererOpenGL`; in the demo's config, `[renderer] backend = "opengl"`)
  draws with OpenGL instead of Cairo; `COCOATERMINAL_RENDERER=gl`, `=cairo` or `=auto` overrides it. The default,
  `COTTerminalRendererAutomatic` (`"auto"`), uses OpenGL only where it draws straight into the window (below) with an
  opaque theme, and Cairo otherwise: drawn through an image, OpenGL took about 5.7 ms a frame whatever the screen
  held on a laptop's Intel GPU, against Cairo's 2.5 ms for plain text and 120 ms for a colour-heavy screen. It needs OpenGL 3.3 with framebuffer
  objects; without that (Windows' own software OpenGL is 1.1) the view draws with Cairo and says why on stderr. Glyphs
  come from DirectWrite (ClearType, or `COCOATERMINAL_GL_ANTIALIAS=grayscale`), or FreeType with
  `COCOATERMINAL_GL_GLYPHS=freetype`; colour emoji included. Elsewhere glyphs come from FreeType in grayscale, as Cairo
  draws them (`COCOATERMINAL_GL_ANTIALIAS=cleartype` asks for LCD subpixel glyphs). Box drawing and block elements are drawn as exact
  rectangles so they join. Built by default on Windows and Linux (CMake `COCOATERMINAL_GL_RENDERER`). On Linux it needs
  the `egl`, `freetype2` and `fontconfig` development files; without them the library is built without it, with a
  warning. To try it on a machine with no
  OpenGL 3.3, put Mesa's `opengl32.dll` (with `libgallium_wgl.dll` and its LLVM) beside the program and set
  `GALLIUM_DRIVER=llvmpipe`.

  Frames reach the screen one of two ways. Straight into the window, through an `NSOpenGLView` covering the terminal
  view, when GNUstep keeps that view's native child window hidden, placed and clipped with the view: that needs the
  fix on the `glview-visibility` branches of danjboyd/libs-gui and danjboyd/libs-back (for Windows,
  `glview-visibility-carry` on the 0.32 releases), not yet in GNUstep. Otherwise, for a translucent window, and for a
  terminal inside a scroll view (the child window isn't clipped to what the scroll view shows), the frame is rendered
  off screen, read back and drawn as an image, which costs a readback and a blit per frame.
  `COCOATERMINAL_GL_PRESENT=window` or `=image` forces one; `performanceSnapshot`'s `glPresentation` says which is in
  use. Drawing straight into the window, nothing else in that window can be drawn over the terminal view (menus,
  pop-ups and other windows are fine): `bench/COTGLCheck.mm` checks what GNUstep's `NSOpenGLView` does.
  `COCOATERMINAL_GL_CONTRAST` and `COCOATERMINAL_GL_GAMMA` tune text weight (grayscale defaults 0.25 and 1.0, LCD
  0.5 and 1.2). With FreeType, grayscale hinting follows fontconfig's hintstyle as Cairo does, and
  `COCOATERMINAL_GL_HINTING` (`none`, `slight`, `medium` or `full`) overrides it; `COCOATERMINAL_PERF_LOG=1` prints
  per-frame timings.
- MSYS2's own programs (`cat`, `sh`) write to a console slowly (about 0.2 MB/s here, against about 2 MB/s for `type`
  in `cmd.exe`): that's the Cygwin console layer, whichever ConPTY is used.
- MSYS2's `gnustep-gui.pc` omits `-lgnustep-gui`; the CMake build adds it.

## Shell Integration

A shell that marks its prompts and commands with OSC 133, as iTerm2, WezTerm and Windows Terminal read them, lets
CocoaTerminal find them:
- Cmd+Shift+Up and Down jump between prompts (Ctrl+Shift on GNUstep);
- `-[COTTerminalSession lastFinishedCommand]` gives the last command's command line, output and exit status;
- the session's delegate hears `terminalSession:didFinishCommand:` as each one finishes, and
  `COTTerminalSessionCommandDidFinishNotification` is posted too.

Marks on the alternate screen (full-screen programs) are ignored. Windows' ConPTY passes the marks on.

For bash, in `~/.bashrc`:

```sh
PS0='\[\e]133;C\a\]'
PROMPT_COMMAND='printf "\e]133;D;%s\a" "$?"'
PS1='\[\e]133;A\a\]'"$PS1"'\[\e]133;B\a\]'
```

For zsh, in `~/.zshrc`:

```sh
precmd() { print -Pn "\e]133;D;$?\a" }
preexec() { print -Pn "\e]133;C\a" }
PS1=$'%{\e]133;A\a%}'"$PS1"$'%{\e]133;B\a%}'
```

## Demo Configuration

`CocoaTerminalDemo` reads an optional TOML config file using Alacritty's
schema for the keys we support. Search order:

1. `$COCOATERMINAL_CONFIG` if set
2. `$XDG_CONFIG_HOME/cocoaterminal/config.toml` (or `~/.config/cocoaterminal/config.toml`)
3. `~/.config/alacritty/alacritty.toml` (fallback — your existing Alacritty file works)

Supported keys:

```toml
[font]
size = 13.0
normal.family = "Intel One Mono"

[shell]
program = "/usr/bin/tmux"
args = []

[colors.primary]
foreground = "#e6e1dc"
background = "#181818"

[colors.cursor]
cursor = "#79c7c5"

[window]
opacity = 1.0

[scrolling]
history = 10000

[renderer]
backend = "auto"    # or "cairo" or "opengl"; CocoaTerminal's own key
```

`terminal.shell.program` / `terminal.shell.args` (newer Alacritty schema)
are also accepted. Unknown keys are ignored. See
[`demo/config.example.toml`](demo/config.example.toml) for an annotated
starter file.

## Demo Test Harness

The demo app can test the library through the full GUI path and write its own screenshots.

```sh
./scripts/selftest-demo.sh
./scripts/test-demo-scenarios.sh
```

`selftest-demo.sh` is the fast smoke check. `test-demo-scenarios.sh` runs a broader matrix covering filled block cursor rendering, Ctrl zoom shortcuts, demo exit behavior, PTY environment defaults, delete/editing behavior, mouse no-leak behavior, color, Unicode, scrollback, alternate screen, keyboard, mouse reporting and drag delivery, tmux, readline, Vim, and fullscreen resize scenarios. Each scenario must pass and writes capability/observation fields into its state file.

Scenario artifacts are written to `/tmp/coterminal-scenarios` by default. Each scenario writes a PNG screenshot and a text state report.

The runner takes `COCOATERMINAL_BUILD_DIR`, `COCOATERMINAL_SKIP_BUILD=1` (use an existing build),
`COCOATERMINAL_SCENARIOS` (a space-separated subset) and `COCOATERMINAL_SCENARIO_DIR`. On Windows, run it from MSYS2's
bash with `MSYSTEM=CLANG64`: the scenarios' scripts run in MSYS2's `sh` on ConPTY (tmux, vim and python3 come from MSYS2),
or in `$COCOATERMINAL_SCENARIO_SHELL`. A scenario's deadline is 5 seconds (20 on Windows, where a login shell is slow to
start), or `$COCOATERMINAL_SCENARIO_TIMEOUT`.

## API

[docs/API.md](docs/API.md) covers embedding: the session, view and configuration, threading, the delegate and
notifications, and which escape sequences (shell integration, hyperlinks, working directory, notifications) reach
the host.

## Layout

- `include/CocoaTerminal/`: public library headers.
- `src/`: library implementation.
- `demo/`: demo executable consuming the library.
- `tests/`: focused core and API tests.

## License

CocoaTerminal is distributed under the **GNU Lesser General Public License,
version 2.1 or later** (`LGPL-2.1-or-later`), matching GNUstep's library
license. See [`COPYING.LESSER`](COPYING.LESSER) for the full text.

CocoaTerminal links to [libvterm](https://www.leonerd.org.uk/code/libvterm/)
(MIT licensed) at runtime via the system `libvterm0` package. MIT is
compatible with LGPL: there is no need to relicense, and host applications
that link CocoaTerminal can choose their own license, subject to LGPL's
requirements (e.g. dynamic linking, ability to relink).
