// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// Screen state the grid keeps, against xterm, with no window and no process:
// - the saved cursor (ESC 7 / ESC 8) with the alternate screen (1049, 1047);
// - erase colour: ED, EL, ECH, IL and DL fill with the current background (xterm's bce);
// - REP (CSI Ps b): repeats the last graphic character;
// - input edges: UTF-8 split across writes at every byte, CAN inside a sequence, an over-long CSI.
//
// Each check prints PASS or FAIL against xterm's behaviour; SEEN lines record what the grid does where xterm's
// behaviour isn't pinned here. Runs every check; the exit code is the number of FAILs.

#include "../src/COTTerminalGrid.h"

#include <cstdio>
#include <string>

namespace {

int failures = 0;
int passes = 0;

void check(bool ok, const std::string &what) {
  std::printf("%s %s\n", ok ? "PASS" : "FAIL", what.c_str());
  if (ok) passes += 1; else failures += 1;
}

void feed(cot::TerminalGrid &grid, const std::string &bytes) { grid.ingest(bytes.data(), bytes.size()); }

std::string row(const cot::TerminalGrid &grid, std::size_t r) {
  std::string line = grid.visibleLines()[r];
  const std::size_t end = line.find_last_not_of(' ');
  return end == std::string::npos ? std::string() : line.substr(0, end + 1);
}

std::string at(const cot::TerminalGrid &grid) {
  return "(" + std::to_string(grid.cursorRow()) + "," + std::to_string(grid.cursorColumn()) + ")";
}

bool backgroundIs(const cot::TerminalCell &cell, int index) {
  return cell.attributes.background.kind == cot::TerminalColor::Kind::Palette && cell.attributes.background.index == index;
}

// Cells [from, to) of a row all have palette background `index`.
bool rowBackground(const cot::TerminalGrid &grid, std::size_t r, std::size_t from, std::size_t to, int index) {
  const auto &cells = grid.visibleCells()[r];
  for (std::size_t c = from; c < to && c < cells.size(); ++c) {
    if (!backgroundIs(cells[c], index)) return false;
  }
  return true;
}

void savedCursor() {
  {  // 1049 saves the cursor on the way in and restores it on the way out.
    cot::TerminalGrid g(20, 6);
    feed(g, "MAIN\033[3;5H\033[?1049h\033[1;1HALT\033[?1049l");
    check(g.cursorRow() == 2 && g.cursorColumn() == 4, "1049 round trip restores the main cursor (3;5), got " + at(g));
    check(row(g, 0) == "MAIN", "1049 round trip keeps the main screen's text, row 0 is '" + row(g, 0) + "'");
  }
  {  // 1049 saves the cursor as ESC 7 does (xterm: DECSC, then switch), so it replaces an earlier ESC 7 on main.
    cot::TerminalGrid g(20, 6);
    feed(g, "\033[4;6H\0337\033[1;1H\033[?1049h\033[2;2H\033[?1049l\033[6;1H\0338");
    check(g.cursorRow() == 0 && g.cursorColumn() == 0,
          "after a 1049 round trip, ESC 8 restores where 1049 saved (1;1), got " + at(g));
  }
  {  // 1047 doesn't save the cursor; ESC 7 / ESC 8 on the alternate screen work there.
    cot::TerminalGrid g(20, 6);
    feed(g, "\033[?1047h\033[2;3H\0337\033[5;5H\0338");
    check(g.cursorRow() == 1 && g.cursorColumn() == 2, "ESC 7 / ESC 8 on the alternate screen (2;3), got " + at(g));
  }
  {  // xterm keeps one saved cursor per screen: a save on the alternate screen doesn't replace the main one.
    cot::TerminalGrid g(20, 6);
    feed(g, "\033[3;5H\0337\033[?1047h\033[2;2H\0337\033[?1047l\033[6;1H\0338");
    std::printf("SEEN ESC 7 on main (3;5), ESC 7 on alternate (2;2), back to main, ESC 8: cursor %s (xterm: (2,4))\n",
                at(g).c_str());
  }
}

void eraseColour() {
  const std::string blue = "\033[44m";  // palette 4
  {
    cot::TerminalGrid g(20, 4);
    feed(g, blue + "\033[2J");
    bool all = true;
    for (std::size_t r = 0; r < 4; ++r) all = all && rowBackground(g, r, 0, 20, 4);
    check(all, "ED 2 (erase screen) fills with the current background");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "abcdefghij\033[1;4H" + blue + "\033[K");
    check(rowBackground(g, 0, 3, 20, 4) && row(g, 0) == "abc", "EL 0 (erase to end of line) fills with the current background");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "abcdefghij\033[1;3H" + blue + "\033[3X");
    check(rowBackground(g, 0, 2, 5, 4) && !backgroundIs(g.visibleCells()[0][5], 4) && row(g, 0) == "ab   fghij",
          "ECH 3 erases three cells with the current background, and only those");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "one\r\ntwo\r\nthree\033[2;1H" + blue + "\033[L");
    check(rowBackground(g, 1, 0, 20, 4) && row(g, 2) == "two", "IL inserts a line filled with the current background");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "one\r\ntwo\r\nthree\033[1;1H" + blue + "\033[M");
    check(rowBackground(g, 3, 0, 20, 4) && row(g, 0) == "two", "DL brings in a bottom line filled with the current background");
  }
  {  // SGR 0 before the erase: the default background, not the old one.
    cot::TerminalGrid g(20, 4);
    feed(g, blue + "x\033[0m\033[2J");
    const auto &cell = g.visibleCells()[0][0];
    check(cell.attributes.background.kind == cot::TerminalColor::Kind::Default, "after SGR 0, ED 2 uses the default background");
  }
}

void repeat() {
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "A\033[3b");
    check(row(g, 0) == "AAAA", "REP 3 after A gives AAAA, got '" + row(g, 0) + "'");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "A\033[b");
    check(row(g, 0) == "AA", "REP with no parameter repeats once, got '" + row(g, 0) + "'");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "\033[3bX");
    check(row(g, 0) == "X", "REP with nothing before it does nothing, got '" + row(g, 0) + "'");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "A");
    feed(g, "\033[2b");
    check(row(g, 0) == "AAA", "REP in a later write repeats the last character of the one before, got '" + row(g, 0) + "'");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "\xe6\x97\xa5\033[2b");  // U+65E5, a wide character
    check(row(g, 0) == "\xe6\x97\xa5\xe6\x97\xa5\xe6\x97\xa5" && g.cursorColumn() == 6,
          "REP repeats a wide character (xterm repeats any graphic character), cursor at column 6 (got " + std::to_string(g.cursorColumn()) + ")");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "\xc3\xa9\033[2b");  // é, two bytes, one column
    check(row(g, 0) == "\xc3\xa9\xc3\xa9\xc3\xa9" && g.cursorColumn() == 3,
          "REP repeats a non-ASCII character: 'e-acute' three times, cursor at column 3 (got '" + row(g, 0) + "', " +
              std::to_string(g.cursorColumn()) + ")");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "\xe6\x97");  // 日 split across writes
    feed(g, "\xa5\033[1b");
    check(row(g, 0) == "\xe6\x97\xa5\xe6\x97\xa5", "REP repeats a character whose bytes came in two writes, got '" + row(g, 0) + "'");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "A\xc2\x85\033[2b");  // a C1 control (NEL) as UTF-8: not a graphic character
    std::printf("SEEN A, NEL as UTF-8, REP 2: row 0 '%s', row 1 '%s'\n", row(g, 0).c_str(), row(g, 1).c_str());
    check(row(g, 1).find('A') == std::string::npos && row(g, 0) == "A", "REP after a C1 control repeats nothing");
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "A\xe6\x97\033[2b");  // a character cut short by the CSI
    check(row(g, 0).find("AA") == std::string::npos, "REP after a cut-short character repeats nothing, got '" + row(g, 0) + "'");
  }
  {  // A combining mark goes with its character; what the grid makes of it is recorded.
    cot::TerminalGrid g(20, 4);
    feed(g, "e\xcc\x81\033[1b");  // e + U+0301
    std::printf("SEEN e + combining acute, REP 1: row 0 '%s', cursor %s (recorded: the base character and its mark are repeated together)\n",
                row(g, 0).c_str(), at(g).c_str());
    check(g.cursorColumn() == 2, "REP after a combined character adds one cell, cursor at column 2 (got " +
                                     std::to_string(g.cursorColumn()) + ")");
  }
  {  // A huge count of a wide character: capped as any other.
    cot::TerminalGrid g(20, 4);
    feed(g, "\xe6\x97\xa5\033[1000b");
    std::printf("SEEN a wide character then REP 1000 on a 20x4 grid: cursor %s\n", at(g).c_str());
    check(g.cursorRow() <= 2, "REP 1000 of a wide character stays within the cap (cursor row " +
                                  std::to_string(g.cursorRow()) + ")");
  }
  {  // A huge count: the grid caps it (a guard against a flood); what's on screen is recorded.
    cot::TerminalGrid g(20, 4);
    feed(g, "X\033[1000b");
    std::printf("SEEN X then REP 1000 on a 20x4 grid: row 0 '%s', row 1 '%s', cursor %s (xterm repeats 1000 times)\n",
                row(g, 0).c_str(), row(g, 1).c_str(), at(g).c_str());
  }
  {
    cot::TerminalGrid g(20, 4);
    feed(g, "A\r\033[2b");
    std::printf("SEEN A, CR, REP 2: row 0 '%s'\n", row(g, 0).c_str());
  }
}

void inputEdges() {
  const std::string text = "e\xcc\x81 \xc3\xa9 \xe6\x97\xa5 \xf0\x9f\x98\x80 ok";  // e + combining acute, é, 日, 😀
  std::string whole;
  {
    cot::TerminalGrid g(30, 3);
    feed(g, text);
    whole = row(g, 0);
  }
  bool same = true;
  std::size_t firstBad = 0;
  for (std::size_t split = 1; split < text.size(); ++split) {
    cot::TerminalGrid g(30, 3);
    feed(g, text.substr(0, split));
    feed(g, text.substr(split));
    if (row(g, 0) != whole) {
      same = false;
      firstBad = split;
      break;
    }
  }
  check(same, same ? "UTF-8 split across two writes at every byte gives the same row"
                   : "UTF-8 split at byte " + std::to_string(firstBad) + " changes the row");
  {
    cot::TerminalGrid g(30, 3);
    for (char c : text) feed(g, std::string(1, c));
    check(row(g, 0) == whole, "UTF-8 fed one byte at a time gives the same row");
  }
  {  // CAN cancels a sequence; what follows is text.
    cot::TerminalGrid g(20, 3);
    feed(g, "\033[3\x18X");
    check(row(g, 0) == "X", "CAN inside a CSI cancels it, and the next character prints, got '" + row(g, 0) + "'");
  }
  {
    cot::TerminalGrid g(20, 3);
    feed(g, "\033[3\x1aX");
    std::printf("SEEN SUB inside a CSI, then X: row 0 '%s'\n", row(g, 0).c_str());
  }
  {  // An over-long CSI (2,000 parameter digits) doesn't hang or swallow the text after it.
    cot::TerminalGrid g(20, 3);
    feed(g, "\033[" + std::string(2000, '9') + "mok");
    check(row(g, 0).find("ok") != std::string::npos, "text after a 2,000-digit CSI still prints, got '" + row(g, 0) + "'");
  }
  {  // An invalid UTF-8 byte becomes one replacement character, and the text goes on.
    cot::TerminalGrid g(20, 3);
    feed(g, "a\xff" "b");
    check(row(g, 0) == "a\xef\xbf\xbd" "b", "an invalid byte shows as U+FFFD between the text, got '" + row(g, 0) + "'");
  }
}

}  // namespace

int main() {
  savedCursor();
  eraseColour();
  repeat();
  inputEdges();
  std::printf("%d passed, %d failed\n", passes, failures);
  return failures;
}
