// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// A full reset (RIS, ESC c) puts the input modes the grid tracks back to their power-on values, wherever the reset
// falls in the output: split across writes, in the same write as the modes it resets or sets, repeated, and with
// the modes set again afterwards. No window, no process.
//
// Also recorded, not judged: whether libvterm itself still reports mouse and focus events after the reset (the
// view encodes those from the grid's flags, not through libvterm, so this shows only where the two differ).
//
// Stops at the first unexpected result (exit 1).

#include "../src/COTTerminalGrid.h"

#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

namespace {

int cases = 0;

void feed(cot::TerminalGrid &grid, const std::string &bytes) { grid.ingest(bytes.data(), bytes.size()); }

void expect(bool condition, const std::string &what) {
  if (!condition) {
    std::printf("FAIL %s\n", what.c_str());
    std::exit(1);
  }
  cases += 1;
}

// All five at their power-on values (alternate scroll is on by default in this grid).
bool allAtPowerOn(const cot::TerminalGrid &g) {
  return !g.bracketedPasteEnabled() && !g.focusReportingEnabled() &&
         !g.mouseReportingEnabled() && !g.sgrMouseModeEnabled() && g.alternateScrollModeEnabled();
}

// All five away from their power-on values.
bool allChanged(const cot::TerminalGrid &g) {
  return g.bracketedPasteEnabled() && g.focusReportingEnabled() &&
         g.mouseReportingEnabled() && g.sgrMouseModeEnabled() && !g.alternateScrollModeEnabled();
}

const std::string kChangeAll = "\033[?2004h\033[?1004h\033[?1000h\033[?1006h\033[?1007l";

std::string trimmed(const std::string &line) {
  const std::size_t end = line.find_last_not_of(' ');
  return end == std::string::npos ? std::string() : line.substr(0, end + 1);
}

}  // namespace

int main() {
  {  // Fixture: the five modes take, and a new grid starts at power-on.
    cot::TerminalGrid grid(20, 4);
    expect(allAtPowerOn(grid), "a new grid starts with every mode at its power-on value");
    feed(grid, kChangeAll);
    expect(allChanged(grid), "the five enabling sequences change all five modes");
  }
  {  // Reset in its own write.
    cot::TerminalGrid grid(20, 4);
    feed(grid, kChangeAll);
    feed(grid, "\033c");
    expect(allAtPowerOn(grid), "ESC c in its own write resets all five");
  }
  {  // Reset split across two writes: ESC at the end of one, c at the start of the next.
    cot::TerminalGrid grid(20, 4);
    feed(grid, kChangeAll + "\033");
    expect(allChanged(grid), "a write ending in a lone ESC changes nothing yet");
    feed(grid, "c");
    expect(allAtPowerOn(grid), "ESC c split across writes resets all five");
  }
  {  // One byte at a time.
    cot::TerminalGrid grid(20, 4);
    const std::string all = kChangeAll + "\033c";
    for (char c : all) feed(grid, std::string(1, c));
    expect(allAtPowerOn(grid), "the enabling sequences and ESC c fed a byte at a time end at power-on");
  }
  {  // Same write: set, then reset. The mouse and focus flags also come from libvterm's callbacks, which run after
     // the snoop; the reset has to land after them.
    cot::TerminalGrid grid(20, 4);
    feed(grid, kChangeAll + "\033c");
    expect(allAtPowerOn(grid), "modes set and then reset in the same write end at power-on");
  }
  {  // Same write: reset, then set.
    cot::TerminalGrid grid(20, 4);
    feed(grid, "\033c" + kChangeAll);
    expect(allChanged(grid), "modes set after a reset in the same write stay set");
  }
  {  // Same write: set, reset, set only some.
    cot::TerminalGrid grid(20, 4);
    feed(grid, kChangeAll + "\033c\033[?1000h\033[?2004h");
    expect(grid.mouseReportingEnabled() && grid.bracketedPasteEnabled(), "modes set after the reset are on");
    expect(!grid.focusReportingEnabled() && !grid.sgrMouseModeEnabled() &&
               grid.alternateScrollModeEnabled(),
           "modes not set again after the reset stay at power-on");
  }
  {  // Repeated reset, and set again between resets, in separate writes.
    cot::TerminalGrid grid(20, 4);
    feed(grid, "\033c\033c");
    expect(allAtPowerOn(grid), "two resets in a row leave power-on");
    for (int round = 0; round < 3; ++round) {
      feed(grid, kChangeAll);
      expect(allChanged(grid), "the modes can be set again after a reset (round " + std::to_string(round) + ")");
      feed(grid, "\033c");
      expect(allAtPowerOn(grid), "and reset again (round " + std::to_string(round) + ")");
    }
  }
  {  // Input after the reset: the screen is cleared and the cursor is home, and later output doesn't disturb the modes.
    cot::TerminalGrid grid(20, 4);
    feed(grid, "old text\r\nmore" + kChangeAll + "\033c");
    feed(grid, "new");
    expect(trimmed(grid.visibleLines()[0]) == "new", "text after the reset starts at the top left of a clear screen");
    expect(trimmed(grid.visibleLines()[1]).empty(), "the old text is gone");
    feed(grid, "\r\nline two\r\n\033[1mbold\033[m");
    expect(allAtPowerOn(grid), "ordinary output after the reset leaves the modes at power-on");
  }
  {  // Not resets: CSI c (device attributes), ESC followed by something else, a c in text and in an OSC title.
    cot::TerminalGrid grid(20, 4);
    feed(grid, kChangeAll);
    feed(grid, "\033[c\033[>c\033(B\033=\033>abc\033]0;title c\007c");
    expect(allChanged(grid), "CSI c, ESC ( B, keypad modes, a c in text or in a title reset nothing");
  }

  // Recorded only: libvterm's own mouse and focus reporting after the reset.
  std::string sent;
  {
    cot::TerminalGrid grid(20, 4);
    grid.setOutputCallback([&](const char *bytes, std::size_t length) { sent.append(bytes, length); });
    feed(grid, "\033[?1000h");
    sent.clear();
    grid.mouseButton(1, true, 0);
    grid.mouseButton(1, false, 0);
    expect(!sent.empty(), "fixture: libvterm reports a click while ?1000 is set");
    feed(grid, "\033c");
    sent.clear();
    grid.mouseButton(1, true, 0);
    grid.mouseButton(1, false, 0);
    std::printf("SEEN libvterm after ESC c: a click %s (grid flag: %s)\n",
                sent.empty() ? "sends nothing" : "is still reported", grid.mouseReportingEnabled() ? "on" : "off");
  }
  {
    cot::TerminalGrid grid(20, 4);
    grid.setOutputCallback([&](const char *bytes, std::size_t length) { sent.append(bytes, length); });
    feed(grid, "\033[?1004h");
    sent.clear();
    grid.focusIn();
    expect(!sent.empty(), "fixture: libvterm reports focus while ?1004 is set");
    feed(grid, "\033c");
    sent.clear();
    grid.focusIn();
    std::printf("SEEN libvterm after ESC c: focus in %s (grid flag: %s)\n",
                sent.empty() ? "sends nothing" : "is still reported", grid.focusReportingEnabled() ? "on" : "off");
  }


  std::printf("PASS %d checks\n", cases);
  return 0;
}
