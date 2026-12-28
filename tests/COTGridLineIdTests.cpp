// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// What a selection and a find can rely on, on the grid alone (no view, no session, no window). A selection checks
// topLineId and screenGeneration before it's read or drawn; a find keeps its match as a line id (lineBase plus the
// line's number). These cases record what those values do, including where they can't help (marked LIMIT): a test
// that changes here means the view's protections need looking at again.
//
// Exit 0: every case as recorded. 1: one isn't.

#include "../src/COTTerminalGrid.h"

#include <cstdio>
#include <cstdlib>
#include <string>

namespace {

int failures = 0;

void expect(bool ok, const char *name, const std::string &detail = std::string()) {
  std::printf("%s %s%s%s\n", ok ? "PASS" : "FAIL", name, detail.empty() ? "" : ": ", detail.c_str());
  if (!ok) ++failures;
}

void feed(cot::TerminalGrid &grid, const std::string &text) {
  grid.ingest(text.data(), text.size());
}

std::string numbered(int from, int to) {
  std::string text;
  for (int i = from; i <= to; ++i) {
    char line[16];
    std::snprintf(line, sizeof line, "L%02d", i);
    text += line;
    if (i < to) text += "\r\n";
  }
  return text;
}

// The text of a line by its id now, or "<gone>".
std::string lineById(const cot::TerminalGrid &grid, std::uint64_t id) {
  if (id < grid.lineBase()) return "<gone>";
  std::uint64_t index = id - grid.lineBase();
  if (index >= grid.lineCount()) return "<past the end>";
  std::size_t scrollback = grid.scrollbackLineCount();
  if (index < scrollback) {
    // Scrollback lines aren't exposed as text here; findText on a unique needle tells us which line it is.
    return "<scrollback " + std::to_string(index) + ">";
  }
  return grid.visibleLines()[(std::size_t)(index - scrollback)];
}

}  // namespace

int main() {
  {  // G1: lines leaving a full scrollback raise lineBase by exactly as many, so a kept line's id still names it.
    cot::TerminalGrid grid(10, 4);
    grid.setScrollbackLimit(6);
    feed(grid, numbered(1, 20));  // scrollback 11-16, screen 17-20
    cot::TerminalGrid::TextMatch m;
    bool found = grid.findText("L16", grid.lineCount(), 0, true, false, &m);
    std::uint64_t id = grid.lineBase() + m.line;
    std::uint64_t base = grid.lineBase();
    feed(grid, "\r\nL21\r\nL22");
    bool again = grid.findText("L16", grid.lineCount(), 0, true, false, &m);
    expect(found && again && grid.lineBase() == base + 2 && grid.lineBase() + m.line == id,
           "G1 dropped lines raise lineBase; a kept line keeps its id",
           "base " + std::to_string(base) + " -> " + std::to_string(grid.lineBase()));
  }
  {  // G2 LIMIT: a rewrite in place (carriage return, then new text over the row) changes the text but neither
     // topLineId nor screenGeneration, so a selection over that row survives and Copy gives the new text. The view
     // covers typing (-keyDown:) and pasting; output from a program that redraws in place (a progress bar, a shell's
     // line editor, a full-screen program on the main screen) isn't covered.
    cot::TerminalGrid grid(10, 4);
    feed(grid, "one\r\ntwo\r\nABC");
    std::uint64_t top = grid.topLineId(), generation = grid.screenGeneration();
    feed(grid, "\rXYZ");
    expect(grid.visibleLines()[2].rfind("XYZ", 0) == 0 && grid.topLineId() == top &&
               grid.screenGeneration() == generation,
           "G2 LIMIT in-place rewrite: text changes, topLineId and screenGeneration don't");
  }
  {  // G3 LIMIT: clearing the screen (ESC[H ESC[2J) with nothing scrolled: recorded as observed.
    cot::TerminalGrid grid(10, 4);
    feed(grid, "one\r\ntwo\r\nABC");
    std::uint64_t top = grid.topLineId(), generation = grid.screenGeneration();
    feed(grid, "\x1b[H\x1b[2J");
    bool cleared = grid.visibleLines()[2].find("ABC") == std::string::npos;
    bool unseen = grid.topLineId() == top && grid.screenGeneration() == generation;
    expect(cleared && unseen, "G3 LIMIT clear screen: text gone, neither value changes (a selection would survive)",
           std::string("topLineId ") + (grid.topLineId() == top ? "same" : "moved") + ", generation " +
               (grid.screenGeneration() == generation ? "same" : "changed"));
  }
  {  // G4: a resize that rewraps moves screenGeneration (so the view drops a selection), and can move a line to another
     // number without lineBase changing: here a line wrapped over two rows of the screen joins when the screen widens,
     // and the line after it moves up one. LIMIT for find, which keeps a line id and not the generation: after such a
     // resize its id names the line below the match. (The scrollback isn't rewrapped, so lines there keep their ids.)
    cot::TerminalGrid grid(10, 4);
    grid.setScrollbackLimit(100);
    feed(grid, "L01\r\nAAAAAAAAAAAAAAA\r\nmark");  // rows: L01, AAAAAAAAAA, AAAAA, mark
    cot::TerminalGrid::TextMatch m;
    grid.findText("mark", grid.lineCount(), 0, true, false, &m);
    std::uint64_t id = grid.lineBase() + m.line, base = grid.lineBase(), generation = grid.screenGeneration();
    grid.resize(20, 4);
    grid.findText("mark", grid.lineCount(), 0, true, false, &m);
    std::uint64_t after = grid.lineBase() + m.line;
    expect(grid.screenGeneration() != generation && grid.lineBase() == base && after + 1 == id,
           "G4 LIMIT rewrap: generation moves, lineBase doesn't, the line's id moves up one",
           "mark id " + std::to_string(id) + " -> " + std::to_string(after) + "; the old id now names \"" +
               lineById(grid, id) + "\"");
  }
  {  // G5: clearing the scrollback (ESC[3J) drops its lines through lineBase: ids are never reused.
    cot::TerminalGrid grid(10, 4);
    grid.setScrollbackLimit(100);
    feed(grid, numbered(1, 10));
    std::uint64_t base = grid.lineBase();
    std::size_t scrollback = grid.scrollbackLineCount();
    feed(grid, "\x1b[3J");
    expect(grid.scrollbackLineCount() == 0 && grid.lineBase() == base + scrollback,
           "G5 ESC[3J raises lineBase by the lines it drops",
           "base " + std::to_string(base) + " -> " + std::to_string(grid.lineBase()));
  }
  std::printf("%s: %d case(s) not as recorded\n", failures ? "FAIL" : "PASS", failures);
  return failures ? 1 : 0;
}
