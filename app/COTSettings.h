// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

// Every config.toml key CocoaTerminal reads, defined once. The table drives three things so they can't drift apart:
// docs/CONFIG.md (generated: COTSettingsMarkdown), the Preferences window's controls, and the edits Preferences makes
// to the file (COTTomlSet, which changes one key's value in place and keeps everything else, comments included).
// Plain C++, no AppKit, so all of it is tested without a window.

#include <string>
#include <vector>

namespace cot {

enum class SettingType { Number, Integer, String, StringList, Color, Choice };

struct Setting {
  const char *key;          // dotted TOML key, "font.size"
  SettingType type;
  const char *pane;         // Preferences pane: "Appearance", "Shell", "Scrollback"
  const char *label;        // the control's label
  const char *help;         // one line, shown under the control and in CONFIG.md
  const char *defaultText;  // the default as TOML would write it ("13", "\"auto\""); "" when it depends on the system
  double minimum;           // Number/Integer: inclusive range (minimum > maximum: none)
  double maximum;
  std::vector<const char *> choices;  // Choice: the allowed values
  std::vector<const char *> aliases;  // other keys read for the same setting (Alacritty's older names)
};

const std::vector<Setting> &COTSettingsTable();
const Setting *COTSettingNamed(const std::string &key);  // by key or alias; nullptr when unknown

// docs/CONFIG.md's whole text, LF line endings.
std::string COTSettingsMarkdown();

// TOML text for a value of a setting's type: a quoted string, a number, ["a", "b"].
std::string COTTomlQuote(const std::string &text);

// Sets `key` (dotted: "font.size") to `valueLiteral` (TOML, already quoted as needed) in `text`, and returns the new
// text. The rest of the file is kept as it was, byte for byte: comments, blank lines, other keys, the key's own
// trailing comment and the file's line endings. The key is found wherever the file sets it, as `size = ` under [font]
// or as `font.size = ` / `size = ` under a parent or child section; missing, it's added at the end of its section
// (the part before the last dot), and with no such section the section is added at the end of the file.
std::string COTTomlSet(const std::string &text, const std::string &key, const std::string &valueLiteral);

// Whether the file sets `key` inside an inline table (`normal = { family = "X" }`), which COTTomlSet doesn't edit:
// Preferences then says to change it in the file instead of writing a second, conflicting value.
bool COTTomlKeyInInlineTable(const std::string &text, const std::string &key);

}  // namespace cot
