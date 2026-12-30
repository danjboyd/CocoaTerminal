// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// The settings table (app/COTSettings.h): docs/CONFIG.md is exactly what the table generates, and COTTomlSet changes
// one value and nothing else. No window, no files but docs/CONFIG.md (read, or written with --write-docs).
//
// Guards: a key added to the table without regenerating CONFIG.md fails here; an edit that loses a comment, a line
// ending, the key's trailing comment or another key fails here.

#include "COTSettings.h"

#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>

static int checks = 0, failed = 0;

static void Check(bool ok, const char *what, const std::string &got = "", const std::string &want = "") {
  ++checks;
  if (!ok) {
    ++failed;
    std::printf("FAIL %s\n", what);
    if (!got.empty() || !want.empty()) std::printf("  got:  [%s]\n  want: [%s]\n", got.c_str(), want.c_str());
  }
}

static void Same(const std::string &got, const std::string &want, const char *what) { Check(got == want, what, got, want); }

static std::string NoCR(std::string s) {
  std::string out;
  for (char c : s) if (c != '\r') out += c;
  return out;
}

int main(int argc, char **argv) {
  using namespace cot;
  const char *docs = argc > 1 && std::strcmp(argv[1], "--write-docs") != 0 ? argv[1] : nullptr;
  bool write = false;
  for (int i = 1; i < argc; ++i) {
    if (std::strcmp(argv[i], "--write-docs") == 0) write = true;
    else docs = argv[i];
  }

  // The table: unique keys, aliases resolve, choices only on Choice.
  for (const Setting &s : COTSettingsTable()) {
    Check(COTSettingNamed(s.key) == &s, s.key);
    for (const char *alias : s.aliases) Check(COTSettingNamed(alias) == &s, alias);
    Check((s.type == SettingType::Choice) == !s.choices.empty(), "choices only on a Choice setting");
  }
  Check(COTSettingNamed("no.such.key") == nullptr, "unknown key");

  // Set an existing value: only the value changes; its comment, the other lines and CRLF stay.
  Same(COTTomlSet("# mine\r\n[font]\r\nsize = 12  # big\r\nnormal.family = \"X\"\r\n", "font.size", "14"),
       "# mine\r\n[font]\r\nsize = 14  # big\r\nnormal.family = \"X\"\r\n", "replace in place, CRLF and comment kept");
  // A dotted key under a parent section, and a key under its own child section.
  Same(COTTomlSet("[font]\nnormal.family = \"X\"\n", "font.normal.family", "\"Y\""), "[font]\nnormal.family = \"Y\"\n",
       "dotted key in parent section");
  Same(COTTomlSet("[font.normal]\nfamily = 'X' # f\n", "font.normal.family", "\"Y\""),
       "[font.normal]\nfamily = \"Y\" # f\n", "key in its own section, comment kept");
  // A '#' inside a string isn't a comment.
  Same(COTTomlSet("[colors.primary]\nbackground = \"#000000\" # dark\n", "colors.primary.background", "\"#ffffff\""),
       "[colors.primary]\nbackground = \"#ffffff\" # dark\n", "hash in string");
  // Missing key: added at the end of its section.
  Same(COTTomlSet("[font]\nsize = 12\n\n[window]\nopacity = 1\n", "window.decorations", "\"none\""),
       "[font]\nsize = 12\n\n[window]\nopacity = 1\ndecorations = \"none\"\n", "append to last section");
  Same(COTTomlSet("[window]\nopacity = 1\n\n[font]\nsize = 12\n", "window.padding", "2"),
       "[window]\nopacity = 1\npadding = 2\n\n[font]\nsize = 12\n", "append inside section, blank line kept");
  // No such section: added at the end, separated by a blank line, in the file's line endings.
  Same(COTTomlSet("[font]\r\nsize = 12\r\n", "renderer.backend", "\"cairo\""),
       "[font]\r\nsize = 12\r\n\r\n[renderer]\r\nbackend = \"cairo\"\r\n", "new section, CRLF");
  Same(COTTomlSet("", "font.size", "13"), "[font]\nsize = 13\n", "empty file");
  Same(COTTomlSet("[font]\nsize = 12", "font.size", "13"), "[font]\nsize = 13", "no final newline, replace");
  Same(COTTomlSet("[font]\nsize = 12", "font.family", "\"A\""), "[font]\nsize = 12\nfamily = \"A\"\n",
       "no final newline, append");
  // The same name in another section is a different key.
  Same(COTTomlSet("[colors.cursor]\ncursor = \"#111111\"\n[colors.primary]\nforeground = \"#222222\"\n",
                  "colors.primary.background", "\"#333333\""),
       "[colors.cursor]\ncursor = \"#111111\"\n[colors.primary]\nforeground = \"#222222\"\nbackground = \"#333333\"\n",
       "other section untouched");
  // Inline tables are detected, not edited.
  Check(COTTomlKeyInInlineTable("[font]\nnormal = { family = \"X\" }\n", "font.normal.family"), "inline table seen");
  Check(!COTTomlKeyInInlineTable("[font]\nnormal.family = \"X\"\n", "font.normal.family"), "dotted key isn't inline");
  // Quoting.
  Same(COTTomlQuote("a\"b\\c"), "\"a\\\"b\\\\c\"", "quote");

  // docs/CONFIG.md is the table's output.
  if (docs != nullptr) {
    std::string generated = COTSettingsMarkdown();
    if (write) {
      std::ofstream out(docs, std::ios::binary);
      out << generated;
      std::printf("wrote %s\n", docs);
    } else {
      std::ifstream in(docs, std::ios::binary);
      std::stringstream buffer;
      buffer << in.rdbuf();
      Check(in.good() || in.eof(), "docs/CONFIG.md readable");
      Check(NoCR(buffer.str()) == generated,
            "docs/CONFIG.md matches the table (run CocoaTerminalSettingsTests --write-docs docs/CONFIG.md)");
    }
  }

  std::printf("COTSettingsTests: %d checks, %d failed\n", checks, failed);
  return failed == 0 ? 0 : 1;
}
