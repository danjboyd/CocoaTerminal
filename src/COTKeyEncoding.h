// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// What a function key sends, as xterm does (the TERM=xterm-256color the shell is given). AppKit-free so it can be
// tested on its own: keys are AppKit's function-key characters (NSUpArrowFunctionKey and so on), by value.
//
// With Shift, Alt or Ctrl held, the modifier goes in as xterm's parameter 1 + (Shift 1, Alt 2, Ctrl 4): Shift+F10 is
// ESC [ 21 ; 2 ~, Ctrl+Right is ESC [ 1 ; 5 C, and F1 to F4 change from ESC O P to ESC [ 1 ; m P. The Menu key sends
// ESC [ 29 ~, xterm's code for it.

#pragma once

#include <cstdint>
#include <string>

namespace cot {

enum KeyModifier : unsigned { KeyShift = 1, KeyAlt = 2, KeyControl = 4 };

// The bytes for a function key with these modifiers (KeyModifier bits), or "" when the character isn't one.
inline std::string FunctionKeySequence(uint16_t key, unsigned modifiers) {
  char final = 0;     // ESC [ 1 ; m <final>, or ESC [ <final> / ESC O <final> with no modifiers
  bool ss3 = false;   // ESC O <final> with no modifiers (F1 to F4)
  int number = 0;     // ESC [ <number> ; m ~
  switch (key) {
  case 0xF700: final = 'A'; break;              // up
  case 0xF701: final = 'B'; break;              // down
  case 0xF703: final = 'C'; break;              // right
  case 0xF702: final = 'D'; break;              // left
  case 0xF729: final = 'H'; break;              // home
  case 0xF72B: final = 'F'; break;              // end
  case 0xF704: final = 'P'; ss3 = true; break;  // F1
  case 0xF705: final = 'Q'; ss3 = true; break;  // F2
  case 0xF706: final = 'R'; ss3 = true; break;  // F3
  case 0xF707: final = 'S'; ss3 = true; break;  // F4
  case 0xF727: number = 2; break;               // insert
  case 0xF728:                                  // delete (forward)
  case 0xF73E: number = 3; break;               // delete character
  case 0xF72C: number = 5; break;               // page up
  case 0xF72D: number = 6; break;               // page down
  case 0xF708: number = 15; break;              // F5
  case 0xF709: number = 17; break;              // F6
  case 0xF70A: number = 18; break;              // F7
  case 0xF70B: number = 19; break;              // F8
  case 0xF70C: number = 20; break;              // F9
  case 0xF70D: number = 21; break;              // F10
  case 0xF70E: number = 23; break;              // F11
  case 0xF70F: number = 24; break;              // F12
  case 0xF735: number = 29; break;              // menu
  default: return std::string();
  }
  const unsigned m = 1 + (modifiers & (KeyShift | KeyAlt | KeyControl));
  std::string out = "\033";
  if (number != 0) {
    out += "[" + std::to_string(number);
    if (m > 1) out += ";" + std::to_string(m);
    out += "~";
  } else if (m > 1) {
    out += std::string("[1;") + std::to_string(m) + final;
  } else {
    out += ss3 ? "O" : "[";
    out += final;
  }
  return out;
}

}  // namespace cot
