// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// Function keys as xterm sends them, with and without modifiers (src/COTKeyEncoding.h). The expected bytes are
// xterm's (modifyCursorKeys and modifyFunctionKeys at their defaults), as TERM=xterm-256color promises.

#include "COTKeyEncoding.h"

#include <cstdio>
#include <string>

static int failures = 0;

static void expect(uint16_t key, unsigned modifiers, const std::string &want, const char *what) {
  std::string got = cot::FunctionKeySequence(key, modifiers);
  if (got != want) {
    std::string shown;
    for (char c : got) shown += c == '\033' ? std::string("ESC") : std::string(1, c);
    std::fprintf(stderr, "FAIL: %s: got \"%s\"\n", what, shown.c_str());
    ++failures;
  }
}

int main() {
  using namespace cot;
  // Unmodified: as before.
  expect(0xF700, 0, "\033[A", "up");
  expect(0xF702, 0, "\033[D", "left");
  expect(0xF729, 0, "\033[H", "home");
  expect(0xF704, 0, "\033OP", "F1");
  expect(0xF707, 0, "\033OS", "F4");
  expect(0xF70D, 0, "\033[21~", "F10");
  expect(0xF72C, 0, "\033[5~", "page up");
  expect(0xF73E, 0, "\033[3~", "delete character");
  // Modified: xterm's parameter 1 + (Shift 1, Alt 2, Ctrl 4).
  expect(0xF70D, KeyShift, "\033[21;2~", "Shift+F10");
  expect(0xF703, KeyControl, "\033[1;5C", "Ctrl+Right");
  expect(0xF702, KeyAlt, "\033[1;3D", "Alt+Left");
  expect(0xF700, KeyShift | KeyControl, "\033[1;6A", "Ctrl+Shift+Up");
  expect(0xF704, KeyShift, "\033[1;2P", "Shift+F1");
  expect(0xF72B, KeyShift | KeyAlt | KeyControl, "\033[1;8F", "Ctrl+Alt+Shift+End");
  expect(0xF728, KeyControl, "\033[3;5~", "Ctrl+Delete");
  // The Menu key: xterm's code, not a stray private-use character.
  expect(0xF735, 0, "\033[29~", "menu");
  expect(0xF735, KeyShift, "\033[29;2~", "Shift+Menu");
  // Not a function key.
  expect('a', 0, "", "a letter");
  expect(0xF711, 0, "", "F14, not mapped");
  if (failures) return 1;
  std::puts("function keys: xterm's bytes, with and without modifiers");
  return 0;
}
