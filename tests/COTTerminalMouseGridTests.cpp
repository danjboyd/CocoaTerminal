// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// Eight mouse cases where the view's reports differ from xterm's (Ctrl, Alt and Ctrl+wheel; right and middle click;
// any-motion; X10 click and wheel), seen from the grid alone.
// No window, no process.
//
// For each gap's setup, two things:
// 1. The grid's flags, which the view encodes mouse reports from (reporting on, button-motion, any-motion, SGR).
//    These are judged: a wrong flag would put the gap in the grid, and is an unexpected failure (exit 1).
//    Right flags mean the gap is in the view's encoding.
// 2. What libvterm's own encoder sends for the same event (TerminalGrid::mouseMove/mouseButton, which the view
//    doesn't use today), against xterm's bytes. Recorded, not judged: REF SAME or REF DIFFERS.
//    It shows whether routing the view's mouse through libvterm would close the gap.
//
// The event is at column 6, row 3 (1-based).

#include "../src/COTTerminalGrid.h"

#include <cstdio>
#include <cstdlib>
#include <string>

namespace {

struct Case {
  const char *name;
  const char *modes;    // sent to the grid first
  bool reporting, buttonMotion, anyMotion, sgr;  // the flags the view should see
  int button;           // 0: motion only (to column moveColumn); else libvterm's button (1 left, 2 middle, 3 right, 4 wheel up)
  int mod;              // VTERM_MOD_*: 1 shift, 2 alt, 4 ctrl
  bool release;         // also send the release
  int moveColumn;       // 1-based column for a motion case
  const char *xterm;    // xterm's bytes (ESC written as \033)
};

std::string shown(const std::string &bytes) {
  std::string out;
  for (unsigned char c : bytes) {
    if (c == 0x1b) out += "ESC";
    else if (c < 0x20 || c >= 0x7f) { char hex[8]; std::snprintf(hex, sizeof hex, "\\x%02x", c); out += hex; }
    else out += static_cast<char>(c);
  }
  return out;
}

}  // namespace

int main() {
  const Case cases[] = {
      {"SGR Ctrl+click", "\033[?1000h\033[?1006h", true, false, false, true, 1, 4, false, 0, "\033[<16;6;3M"},
      {"SGR Alt+click", "\033[?1000h\033[?1006h", true, false, false, true, 1, 2, false, 0, "\033[<8;6;3M"},
      {"SGR Ctrl+wheel up", "\033[?1000h\033[?1006h", true, false, false, true, 4, 4, false, 0, "\033[<80;6;3M"},
      {"SGR right click", "\033[?1000h\033[?1006h", true, false, false, true, 3, 0, true, 0, "\033[<2;6;3M\033[<2;6;3m"},
      {"SGR middle click", "\033[?1000h\033[?1006h", true, false, false, true, 2, 0, true, 0, "\033[<1;6;3M\033[<1;6;3m"},
      {"SGR motion, 1003", "\033[?1003h\033[?1006h", true, true, true, true, 0, 0, false, 10, "\033[<35;10;3M"},
      {"X10 left click", "\033[?1000h", true, false, false, false, 1, 0, true, 0, "\033[M &#\033[M#&#"},
      {"X10 wheel up", "\033[?1000h", true, false, false, false, 4, 0, false, 0, "\033[M`&#"},
  };
  int differs = 0;
  for (const Case &c : cases) {
    cot::TerminalGrid grid(20, 6);
    std::string sent;
    grid.setOutputCallback([&](const char *bytes, std::size_t length) { sent.append(bytes, length); });
    grid.ingest(c.modes, std::char_traits<char>::length(c.modes));
    const bool ok = grid.mouseReportingEnabled() == c.reporting &&
                    grid.mouseButtonMotionReportingEnabled() == c.buttonMotion &&
                    grid.mouseAnyMotionReportingEnabled() == c.anyMotion && grid.sgrMouseModeEnabled() == c.sgr;
    if (!ok) {
      std::printf("FAIL %s: grid flags reporting=%d button-motion=%d any-motion=%d sgr=%d, expected %d %d %d %d\n", c.name,
                  grid.mouseReportingEnabled(), grid.mouseButtonMotionReportingEnabled(),
                  grid.mouseAnyMotionReportingEnabled(), grid.sgrMouseModeEnabled(), c.reporting, c.buttonMotion,
                  c.anyMotion, c.sgr);
      return 1;
    }
    // libvterm's encoder: put the pointer on the cell first (0-based row 2, column 5), then the event.
    grid.mouseMove(2, 5, 0);
    sent.clear();
    if (c.button == 0) {
      grid.mouseMove(2, c.moveColumn - 1, c.mod);
    } else {
      grid.mouseButton(c.button, true, c.mod);
      if (c.release) grid.mouseButton(c.button, false, c.mod);
    }
    const bool same = sent == c.xterm;
    if (!same) differs += 1;
    std::printf("GRID OK  %-18s (the gap is in the view)  REF %-7s libvterm %s%s%s\n", c.name, same ? "SAME" : "DIFFERS",
                shown(sent).c_str(), same ? "" : ", xterm ", same ? "" : shown(c.xterm).c_str());
  }
  std::printf("8 cases: grid flags right for all; libvterm's encoder differs from xterm in %d\n", differs);
  return 0;
}
