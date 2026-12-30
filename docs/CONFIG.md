# CocoaTerminal configuration

<!-- Generated from app/COTSettings.cpp by CocoaTerminalSettingsTests --write-docs; do not edit. -->

CocoaTerminal reads `$COCOATERMINAL_CONFIG`, else `~/.config/cocoaterminal/config.toml` (`$XDG_CONFIG_HOME` is honoured), else Alacritty's `~/.config/alacritty/alacritty.toml`. It reloads the file when it's saved. A file with a line it can't read is refused as a whole, and the last good settings stay.

The Preferences window edits the same file: it changes only the keys you touch and keeps the rest, comments included.

## Appearance

### `gnustep.theme`

The GNUstep theme for menus, window frames and the find bar, by name ("Adwaita", "WinUITheme", "Cromatica"). Applies to windows opened after the change; empty uses GNUstep's own setting.

- Type: string
- Default: the system's

```toml
[gnustep]
theme = "Adwaita"
```

### `gnustep.menu_style`

Where the menus go: "theme" leaves it to the window theme (GNUstep's own theme floats NeXTSTEP-style menus), "in-window" puts a menu bar in each window, "nextstep" floats them. Unset on Windows means "in-window", as before. Applies at the next launch.

- Type: one of `"theme"`, `"in-window"`, `"nextstep"`
- Default: `"theme"`

```toml
[gnustep]
menu_style = "theme"
```

### `colors.primary.background`

The terminal's background colour.

- Type: colour, "#rrggbb"
- Default: `"#181818"`

```toml
[colors.primary]
background = "#181818"
```

### `colors.primary.foreground`

The terminal's text colour.

- Type: colour, "#rrggbb"
- Default: `"#e6e1dc"`

```toml
[colors.primary]
foreground = "#e6e1dc"
```

### `colors.cursor.cursor`

The cursor's colour.

- Type: colour, "#rrggbb"
- Default: the system's

```toml
[colors.cursor]
cursor = "#ffcc00"
```

### `font.normal.family`

The font family, monospaced.

- Type: string
- Default: the system's

```toml
[font.normal]
family = "JetBrains Mono"
```

### `font.size`

The font size in points.

- Type: number
- Range: 4 to 72
- Default: `13`

```toml
[font]
size = 13
```

### `window.opacity`

From 0 (clear) to 1 (opaque). Below 1, Automatic drawing uses Cairo.

- Type: number
- Range: 0 to 1
- Default: `1.0`

```toml
[window]
opacity = 1.0
```

### `renderer.backend`

"auto" uses OpenGL where it can draw straight into the window and the background is opaque, Cairo otherwise.

- Type: one of `"auto"`, `"opengl"`, `"cairo"`
- Default: `"auto"`

```toml
[renderer]
backend = "auto"
```

## Shell

### `shell.program`

The shell to run in new tabs and windows.

- Type: string
- Default: the system's
- Also read as: `terminal.shell.program`

```toml
[shell]
program = "/bin/bash"
```

### `shell.args`

Arguments passed to the shell.

- Type: list of strings
- Default: `[]`
- Also read as: `terminal.shell.args`

```toml
[shell]
args = []
```

## Scrollback

### `scrolling.history`

How many lines of scrollback each tab keeps.

- Type: integer
- Range: 0 to 100000
- Default: `10000`

```toml
[scrolling]
history = 10000
```
