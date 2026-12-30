// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#include "COTSettings.h"

#include <cstdio>

namespace cot {

static const double kNoRange = -1;

const std::vector<Setting> &COTSettingsTable() {
  static const std::vector<Setting> table = {
    {"gnustep.theme", SettingType::String, "Appearance", "Window theme",
     "The GNUstep theme for menus, window frames and the find bar, by name (\"Adwaita\", \"WinUITheme\", \"Cromatica\"). "
     "Applies to windows opened after the change; empty uses GNUstep's own setting.",
     "", 0, kNoRange, {}, {}},
    {"gnustep.menu_style", SettingType::Choice, "Appearance", "Menus",
     "Where the menus go: \"theme\" leaves it to the window theme (GNUstep's own theme floats NeXTSTEP-style menus), "
     "\"in-window\" puts a menu bar in each window, \"nextstep\" floats them. Unset on Windows means \"in-window\", "
     "as before. Applies at the next launch.",
     "\"theme\"", 0, kNoRange, {"theme", "in-window", "nextstep"}, {}},
    {"colors.primary.background", SettingType::Color, "Appearance", "Background", "The terminal's background colour.",
     "\"#181818\"", 0, kNoRange, {}, {}},
    {"colors.primary.foreground", SettingType::Color, "Appearance", "Text", "The terminal's text colour.", "\"#e6e1dc\"",
     0, kNoRange, {}, {}},
    {"colors.cursor.cursor", SettingType::Color, "Appearance", "Cursor", "The cursor's colour.", "", 0, kNoRange, {}, {}},
    {"font.normal.family", SettingType::String, "Appearance", "Font", "The font family, monospaced.", "", 0, kNoRange,
     {}, {}},
    {"font.size", SettingType::Number, "Appearance", "Size", "The font size in points.", "13", 4, 72, {}, {}},
    {"window.opacity", SettingType::Number, "Appearance", "Background opacity",
     "From 0 (clear) to 1 (opaque). Below 1, Automatic drawing uses Cairo.", "1.0", 0, 1, {}, {}},
    {"renderer.backend", SettingType::Choice, "Appearance", "Drawing",
     "\"auto\" uses OpenGL where it can draw straight into the window and the background is opaque, Cairo otherwise.",
     "\"auto\"", 0, kNoRange, {"auto", "opengl", "cairo"}, {}},
    {"shell.program", SettingType::String, "Shell", "Program", "The shell to run in new tabs and windows.", "", 0,
     kNoRange, {}, {"terminal.shell.program"}},
    {"shell.args", SettingType::StringList, "Shell", "Arguments", "Arguments passed to the shell.", "[]", 0, kNoRange,
     {}, {"terminal.shell.args"}},
    {"scrolling.history", SettingType::Integer, "Scrollback", "Lines kept", "How many lines of scrollback each tab keeps.",
     "10000", 0, 100000, {}, {}},
  };
  return table;
}

const Setting *COTSettingNamed(const std::string &key) {
  for (const Setting &setting : COTSettingsTable()) {
    if (key == setting.key) return &setting;
    for (const char *alias : setting.aliases) {
      if (key == alias) return &setting;
    }
  }
  return nullptr;
}

static const char *TypeName(SettingType type) {
  switch (type) {
    case SettingType::Number: return "number";
    case SettingType::Integer: return "integer";
    case SettingType::String: return "string";
    case SettingType::StringList: return "list of strings";
    case SettingType::Color: return "colour, \"#rrggbb\"";
    case SettingType::Choice: return "one of";
  }
  return "";
}

static std::string Number(double value) {
  char buffer[32];
  std::snprintf(buffer, sizeof buffer, "%g", value);
  return buffer;
}

std::string COTSettingsMarkdown() {
  std::string out;
  out += "# CocoaTerminal configuration\n\n";
  out += "<!-- Generated from app/COTSettings.cpp by CocoaTerminalSettingsTests --write-docs; do not edit. -->\n\n";
  out += "CocoaTerminal reads `$COCOATERMINAL_CONFIG`, else `~/.config/cocoaterminal/config.toml` "
         "(`$XDG_CONFIG_HOME` is honoured), else Alacritty's `~/.config/alacritty/alacritty.toml`. "
         "It reloads the file when it's saved. A file with a line it can't read is refused as a whole, "
         "and the last good settings stay.\n\n";
  out += "The Preferences window edits the same file: it changes only the keys you touch and keeps the rest, "
         "comments included.\n";
  std::string pane;
  for (const Setting &setting : COTSettingsTable()) {
    if (pane != setting.pane) {
      pane = setting.pane;
      out += "\n## " + pane + "\n";
    }
    std::string key = setting.key;
    std::string section = key.substr(0, key.rfind('.'));
    std::string name = key.substr(key.rfind('.') + 1);
    out += "\n### `" + key + "`\n\n";
    out += std::string(setting.help) + "\n\n";
    out += "- Type: " + std::string(TypeName(setting.type));
    if (setting.type == SettingType::Choice) {
      std::string list;
      for (const char *choice : setting.choices) list += (list.empty() ? "" : ", ") + std::string("`\"") + choice + "\"`";
      out += " " + list;
    }
    out += "\n";
    if (setting.minimum <= setting.maximum &&
        (setting.type == SettingType::Number || setting.type == SettingType::Integer)) {
      out += "- Range: " + Number(setting.minimum) + " to " + Number(setting.maximum) + "\n";
    }
    out += "- Default: " + (std::string(setting.defaultText).empty() ? std::string("the system's") :
                                                                         "`" + std::string(setting.defaultText) + "`") +
           "\n";
    if (!setting.aliases.empty()) {
      std::string list;
      for (const char *alias : setting.aliases) list += (list.empty() ? "" : ", ") + std::string("`") + alias + "`";
      out += "- Also read as: " + list + "\n";
    }
    std::string example = setting.defaultText;
    if (example.empty()) {
      switch (setting.type) {
        case SettingType::Color: example = "\"#ffcc00\""; break;
        case SettingType::String: example = key == "gnustep.theme" ? "\"Adwaita\"" : key == "shell.program" ? "\"/bin/bash\"" : "\"JetBrains Mono\""; break;
        default: example = "\"\""; break;
      }
    }
    out += "\n```toml\n[" + section + "]\n" + name + " = " + example + "\n```\n";
  }
  return out;
}

std::string COTTomlQuote(const std::string &text) {
  std::string out = "\"";
  for (char c : text) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\t': out += "\\t"; break;
      case '\r': out += "\\r"; break;
      default: out += c;
    }
  }
  return out + "\"";
}

namespace {

struct Line {
  std::size_t start;    // offset of the line in the text
  std::size_t length;   // without its line ending
  std::size_t ending;   // 0, 1 (\n) or 2 (\r\n)
};

std::vector<Line> SplitLines(const std::string &text) {
  std::vector<Line> lines;
  std::size_t at = 0;
  while (at < text.size()) {
    std::size_t newline = text.find('\n', at);
    if (newline == std::string::npos) {
      lines.push_back({at, text.size() - at, 0});
      break;
    }
    bool crlf = newline > at && text[newline - 1] == '\r';
    lines.push_back({at, newline - at - (crlf ? 1 : 0), crlf ? 2u : 1u});
    at = newline + 1;
  }
  return lines;
}

std::string Trim(const std::string &s) {
  std::size_t a = s.find_first_not_of(" \t");
  if (a == std::string::npos) return "";
  std::size_t b = s.find_last_not_of(" \t");
  return s.substr(a, b - a + 1);
}

// The offset of a comment's '#' outside quotes, or npos.
std::size_t CommentStart(const std::string &line) {
  bool single = false, dbl = false;
  for (std::size_t i = 0; i < line.size(); ++i) {
    char c = line[i];
    if (c == '\\' && dbl) { ++i; continue; }
    if (c == '"' && !single) dbl = !dbl;
    else if (c == '\'' && !dbl) single = !single;
    else if (c == '#' && !single && !dbl) return i;
  }
  return std::string::npos;
}

// A section header's name ("font.normal"), or false when the line isn't one. Array-of-tables headers count as none.
bool Header(const std::string &body, std::string *name) {
  std::string t = Trim(body);
  if (t.size() < 3 || t[0] != '[' || t[1] == '[' || t.back() != ']') return false;
  *name = Trim(t.substr(1, t.size() - 2));
  return true;
}

// For a `key = value` line: the key's text, and where the value starts and ends (before any comment and trailing
// space), in line offsets.
bool Assignment(const std::string &line, std::string *key, std::size_t *valueStart, std::size_t *valueEnd) {
  std::size_t comment = CommentStart(line);
  std::string body = line.substr(0, comment == std::string::npos ? line.size() : comment);
  std::size_t eq = body.find('=');
  if (eq == std::string::npos) return false;
  *key = Trim(body.substr(0, eq));
  if (key->empty()) return false;
  std::size_t start = body.find_first_not_of(" \t", eq + 1);
  if (start == std::string::npos) start = body.size();
  std::size_t end = body.find_last_not_of(" \t");
  *valueStart = start;
  *valueEnd = end == std::string::npos || end < start ? start : end + 1;
  return true;
}

std::string Join(const std::string &section, const std::string &key) {
  return section.empty() ? key : section + "." + key;
}

}  // namespace

std::string COTTomlSet(const std::string &text, const std::string &key, const std::string &valueLiteral) {
  std::vector<Line> lines = SplitLines(text);
  std::string section;
  std::string wantSection = key.find('.') == std::string::npos ? "" : key.substr(0, key.rfind('.'));
  std::string name = key.substr(key.rfind('.') == std::string::npos ? 0 : key.rfind('.') + 1);
  long lastInSection = -1;  // the last non-blank line of the wanted section
  bool sawSection = wantSection.empty();
  std::string newline = "\n";
  for (const Line &l : lines) {
    if (l.ending == 2) { newline = "\r\n"; break; }
  }
  for (std::size_t i = 0; i < lines.size(); ++i) {
    std::string line = text.substr(lines[i].start, lines[i].length);
    std::string header;
    if (Header(line.substr(0, std::min(line.size(), CommentStart(line))), &header)) {
      section = header;
      if (section == wantSection) {
        sawSection = true;
        lastInSection = static_cast<long>(i);
      }
      continue;
    }
    std::string k;
    std::size_t vs = 0, ve = 0;
    if (Assignment(line, &k, &vs, &ve)) {
      if (Join(section, k) == key) {
        std::string out = text.substr(0, lines[i].start + vs) + valueLiteral + text.substr(lines[i].start + ve);
        return out;
      }
    }
    if (section == wantSection && !Trim(line).empty() && Trim(line)[0] != '#') lastInSection = static_cast<long>(i);
  }
  std::string entry = name + " = " + valueLiteral;
  if (sawSection) {
    if (lastInSection < 0) {  // top-level key, no other top-level lines: put it first
      return entry + newline + text;
    }
    const Line &l = lines[static_cast<std::size_t>(lastInSection)];
    std::size_t at = l.start + l.length + l.ending;
    std::string before = text.substr(0, at);
    if (l.ending == 0) before += newline;
    return before + entry + newline + text.substr(at);
  }
  std::string out = text;
  if (!out.empty() && out.back() != '\n') out += newline;
  if (!out.empty()) out += newline;
  return out + "[" + wantSection + "]" + newline + entry + newline;
}

bool COTTomlKeyInInlineTable(const std::string &text, const std::string &key) {
  std::vector<Line> lines = SplitLines(text);
  std::string section;
  for (const Line &l : lines) {
    std::string line = text.substr(l.start, l.length);
    std::string header;
    if (Header(line.substr(0, std::min(line.size(), CommentStart(line))), &header)) {
      section = header;
      continue;
    }
    std::string k;
    std::size_t vs = 0, ve = 0;
    if (Assignment(line, &k, &vs, &ve) && vs < line.size() && line[vs] == '{') {
      std::string full = Join(section, k);
      if (key.compare(0, full.size() + 1, full + ".") == 0) return true;
    }
  }
  return false;
}

}  // namespace cot
