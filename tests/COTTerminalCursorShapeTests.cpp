// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// Cursor shape (DECSCUSR, CSI Ps SP q) across resets: the grid's flag against libvterm's own state. No window, no
// process.
//
// libvterm has no getter for the shape, so its view is asked the way a program would: DECRQSS for DECSCUSR
// (DCS $ q SP q ST). Its reply, DCS 1 $ r Ps SP q ST, gives the shape and the blink in one number:
// 1/2 blinking/steady block, 3/4 underline, 5/6 bar. The grid exposes the shape only (cursorShape()); its blink flag
// has no getter, so the grid's blink is recorded as unknown. What the view draws is also unknown here.
//
// Judged: the fresh grid's default; that each Ps takes in the grid and in libvterm; that the grid agrees with libvterm
// after RIS (own write, split, repeated) and goes back to the fresh default; that a new setting works after a reset.
//
// Prints PASS / FAIL per check and SEEN for recorded lines. A broken fixture (no DECRQSS reply) stops at once
// (exit 2); otherwise it runs every check and exits with the number of FAILs.

#include "../src/COTTerminalGrid.h"

#include <cstdio>
#include <cstdlib>
#include <string>

namespace {

int failures = 0;
int passes = 0;

void check(bool ok, const std::string &what) {
  std::printf("%s %s\n", ok ? "PASS" : "FAIL", what.c_str());
  if (ok) passes += 1; else failures += 1;
}

const char *name(cot::TerminalCursorShape shape) {
  switch (shape) {
  case cot::TerminalCursorShape::Block: return "block";
  case cot::TerminalCursorShape::Underline: return "underline";
  case cot::TerminalCursorShape::Bar: return "bar";
  }
  return "?";
}

struct Probe {
  cot::TerminalGrid grid{20, 4};
  std::string sent;
  Probe() {
    grid.setOutputCallback([this](const char *bytes, std::size_t length) { sent.append(bytes, length); });
  }
  void feed(const std::string &bytes) { grid.ingest(bytes.data(), bytes.size()); }
  // libvterm's DECSCUSR value (1-6), or -1 if it didn't answer as expected.
  int libvtermStyle() {
    sent.clear();
    feed("\033P$q q\033\\");
    // Expected: ESC P 1 $ r <Ps> SP q ESC \  (some versions send the 8-bit DCS/ST; accept both).
    std::string reply = sent;
    std::size_t at = reply.find("1$r");
    if (at == std::string::npos) return -1;
    at += 3;
    std::size_t end = reply.find(" q", at);
    if (end == std::string::npos || end == at) return -1;
    return std::atoi(reply.substr(at, end - at).c_str());
  }
};

cot::TerminalCursorShape shapeOf(int style) {
  if (style == 3 || style == 4) return cot::TerminalCursorShape::Underline;
  if (style == 5 || style == 6) return cot::TerminalCursorShape::Bar;
  return cot::TerminalCursorShape::Block;
}

std::string shownReply(const std::string &bytes) {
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
  cot::TerminalCursorShape freshShape;
  int freshStyle;
  {
    Probe p;
    freshShape = p.grid.cursorShape();
    freshStyle = p.libvtermStyle();
    if (freshStyle < 0) {
      std::printf("FIXTURE libvterm didn't answer DECRQSS for DECSCUSR as expected; reply: %s\n", shownReply(p.sent).c_str());
      return 2;
    }
    std::printf("SEEN fresh grid: grid shape %s, libvterm style %d (grid blink: unknown, no getter)\n", name(freshShape),
                freshStyle);
    check(freshShape == cot::TerminalCursorShape::Block, "a fresh grid's shape is block");
    check(shapeOf(freshStyle) == freshShape, "a fresh grid and libvterm agree on the shape");
  }
  // Each Ps takes, in both. Ps 0 means the default (blinking block in xterm).
  for (int ps = 0; ps <= 6; ++ps) {
    Probe p;
    p.feed(ps == 1 ? "\033[5 q" : "\033[1 q");  // start from something else, so a change is visible
    p.feed("\033[" + std::to_string(ps) + " q");
    const int style = p.libvtermStyle();
    const int want = ps == 0 ? 1 : ps;
    check(style == want, "CSI " + std::to_string(ps) + " SP q: libvterm reports style " + std::to_string(want) +
                             " (got " + std::to_string(style) + ")");
    check(p.grid.cursorShape() == shapeOf(want),
          "CSI " + std::to_string(ps) + " SP q: grid shape " + name(shapeOf(want)) + " (got " +
              name(p.grid.cursorShape()) + ")");
  }
  // RIS, in its own write.
  {
    Probe p;
    p.feed("\033[6 q");
    p.feed("\033c");
    const int style = p.libvtermStyle();
    std::printf("SEEN after steady bar then ESC c: grid shape %s, libvterm style %d\n", name(p.grid.cursorShape()), style);
    check(p.grid.cursorShape() == shapeOf(style), "after ESC c the grid agrees with libvterm on the shape");
    check(p.grid.cursorShape() == freshShape && style == freshStyle, "after ESC c both are back to the fresh grid's");
  }
  // RIS split across writes, and the shape set in the same write before it.
  {
    Probe p;
    p.feed("\033[4 q\033");
    p.feed("c");
    const int style = p.libvtermStyle();
    check(p.grid.cursorShape() == shapeOf(style) && style == freshStyle,
          "ESC | c split across writes: grid and libvterm back to the fresh default (grid " +
              std::string(name(p.grid.cursorShape())) + ", libvterm " + std::to_string(style) + ")");
  }
  // Repeated reset.
  {
    Probe p;
    p.feed("\033[3 q\033c\033c");
    const int style = p.libvtermStyle();
    check(p.grid.cursorShape() == shapeOf(style) && style == freshStyle,
          "ESC c ESC c: grid and libvterm at the fresh default (grid " + std::string(name(p.grid.cursorShape())) +
              ", libvterm " + std::to_string(style) + ")");
  }
  // A DECSCUSR split across writes, then a new setting after a reset.
  {
    Probe p;
    p.feed("\033[6");
    p.feed(" q");
    check(p.grid.cursorShape() == cot::TerminalCursorShape::Bar && p.libvtermStyle() == 6,
          "CSI 6 | SP q split across writes takes in both");
    p.feed("\033c");
    p.feed("\033[4 q");
    const int style = p.libvtermStyle();
    check(style == 4 && p.grid.cursorShape() == cot::TerminalCursorShape::Underline,
          "after a reset, CSI 4 SP q takes in both (grid " + std::string(name(p.grid.cursorShape())) + ", libvterm " +
              std::to_string(style) + ")");
  }
  std::printf("%d passed, %d failed\n", passes, failures);
  return failures;
}
