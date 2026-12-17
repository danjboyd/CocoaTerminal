// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#include "../src/COTTerminalGrid.h"

#include <cstdlib>
#include <iostream>
#include <memory>
#include <string>
#include <vector>

namespace {

void expectLine(const cot::TerminalGrid &grid, std::size_t row, const std::string &expected) {
  const auto &lines = grid.visibleLines();
  if (row >= lines.size() || lines[row] != expected) {
    std::cerr << "Expected row " << row << " to be [" << expected << "] but got ["
              << (row < lines.size() ? lines[row] : std::string("<missing>")) << "]\n";
    std::exit(1);
  }
}

void expect(bool condition, const std::string &message) {
  if (!condition) {
    std::cerr << message << "\n";
    std::exit(1);
  }
}

std::vector<bool> takeDirty(cot::TerminalGrid &grid) {
  std::vector<bool> dirty;
  grid.getAndClearDirtyRows(dirty);
  grid.clearFullRedrawPending();
  return dirty;
}

std::size_t dirtyCount(const std::vector<bool> &dirty) {
  std::size_t count = 0;
  for (bool row : dirty) {
    if (row) {
      count += 1;
    }
  }
  return count;
}

// A saved cursor (ESC 7, ESC 8) stays with its text when a resize moves that.
void write(cot::TerminalGrid &grid, const std::string &bytes) {
  grid.ingest(bytes.data(), bytes.size());
}

void expectCursor(const cot::TerminalGrid &grid, std::size_t row, std::size_t column, const std::string &when) {
  if (grid.cursorRow() != row || grid.cursorColumn() != column) {
    std::cerr << when << ": expected the cursor at " << row << "," << column << " but it's at " << grid.cursorRow() << ","
              << grid.cursorColumn() << "\n";
    std::exit(1);
  }
}

// CSI s and CSI u save and restore the cursor as ESC 7 and ESC 8 do, unless mode ?69 gives CSI s to the side margins.
void testSavedCursorCSI() {
  const std::string there = "\033[5;9H", away = "\033[10;20H", sides = "\033[?69h";
  struct Case { std::string save, restore; const char *what; };
  for (const Case &pair : {Case{"\033[s", "\033[u", "CSI s, CSI u"}, Case{"\033" "7", "\033[u", "ESC 7, CSI u"},
                           Case{"\033[s", "\033" "8", "CSI s, ESC 8"}}) {
    for (bool split : {false, true}) {
      cot::TerminalGrid grid(40, 14);
      const std::string text = there + pair.save;
      for (std::size_t i = 0; i < text.size(); i += split ? 1 : text.size()) write(grid, split ? text.substr(i, 1) : text);
      expectCursor(grid, 4, 8, std::string(pair.what) + ": saving doesn't move it");
      const std::string back = away + pair.restore;
      for (std::size_t i = 0; i < back.size(); i += split ? 1 : back.size()) write(grid, split ? back.substr(i, 1) : back);
      expectCursor(grid, 4, 8, pair.what);
      write(grid, "x");
      expect(grid.visibleLines()[4][8] == 'x', "text after it is where the cursor was");
    }
  }
  {
    cot::TerminalGrid grid(80, 14);
    write(grid, std::string(75, 'x') + "\r\nafter\r\n> \033[s");
    grid.resize(40, 14);
    write(grid, "\033[u");
    expectCursor(grid, 3, 2, "CSI s goes with its text on a resize");
  }
  {
    // With parameters, and no such mode, it's nothing. A private CSI s or u (modes, keyboard) is something else.
    cot::TerminalGrid grid(40, 14);
    write(grid, there + "\033[s" + away + "\033[5;20s\033[?1s\033[?u\033[>1u\033[<u\033[97;5u");
    expectCursor(grid, 9, 19, "none of these move the cursor");
    write(grid, "\033[1;1H" + std::string(41, 'y') + "\033[u");
    expect(grid.visibleLines()[0] == std::string(40, 'y') && grid.visibleLines()[1][0] == 'y', "or set margins");
    expectCursor(grid, 4, 8, "or save it");
  }
  // In the mode CSI s sets the side margins, which moves the cursor home; CSI u still restores it.
  for (const std::string &on : {sides, std::string("\033[?7;69h")}) {
    cot::TerminalGrid grid(40, 14);
    write(grid, on + there + "\033" "7" + "\033[5;20s");
    expectCursor(grid, 0, 0, "margins set");
    write(grid, "\033[u");
    expectCursor(grid, 4, 8, "CSI u in the mode");
    write(grid, "\033[2;1H" + std::string(40, 'z') + "\033[S");
    expect(grid.visibleLines()[0] == std::string(4, ' ') + std::string(16, 'z') + std::string(20, ' '),
           "only what's between the margins scrolls");
  }
  // And whatever ends the mode gives it back.
  for (const char *end : {"\033[?69l", "\033c", "\033[!p"}) {
    cot::TerminalGrid grid(40, 14);
    write(grid, sides + end + there + "\033[s" + away + "\033[u");
    expectCursor(grid, 4, 8, "after the mode ended");
  }
  for (bool fullScreen : {false, true}) {
    cot::TerminalGrid grid(40, 14);
    write(grid, (fullScreen ? "\033[?1049h" : "") + sides);
    grid.resize(30, 14);
    write(grid, there + "\033[s" + away + "\033[u");
    expectCursor(grid, 4, 8, "a smaller screen ends the mode");
  }
}

void testSavedCursor() {
  const std::string save = "\033" "7", restore = "\033" "8", longLine(75, 'x');
  const std::string prompt = longLine + "\r\nafter\r\n> ";
  {
    cot::TerminalGrid grid(80, 14);
    write(grid, prompt + save);
    grid.resize(40, 14);
    write(grid, restore);
    expectCursor(grid, 3, 2, "saved below a line that wraps");
    write(grid, "#");
    expect(grid.visibleLines()[2].compare(0, 6, "after ") == 0, "what follows ESC 8 shouldn't overwrite older text");
    expect(grid.visibleLines()[3].compare(0, 3, "> #") == 0, "what follows ESC 8 belongs where the cursor was saved");
    grid.resize(80, 14);
    write(grid, restore);
    expectCursor(grid, 2, 2, "width restored");
  }
  {
    cot::TerminalGrid grid(80, 14);
    write(grid, prompt + "\033[1;61H" + save + "\033[3;3H");
    grid.resize(40, 14);
    expectCursor(grid, 3, 2, "the live cursor");
    write(grid, restore);
    expectCursor(grid, 1, 20, "saved inside the line that wraps");
  }
  {
    // The bytes of both sequences arriving apart, and the resize between them.
    cot::TerminalGrid grid(80, 14);
    write(grid, prompt + "\033");
    write(grid, "7");
    grid.resize(40, 14);
    write(grid, "\033");
    write(grid, "8");
    expectCursor(grid, 3, 2, "split writes");
    // "ESC 7" in a title isn't a save.
    write(grid, "\033[1;1H\033]0;a7b8\007");
    grid.resize(80, 14);
    write(grid, restore);
    expectCursor(grid, 2, 2, "a 7 in a title");
  }
  {
    // Saved with origin mode on, inside scroll margins.
    cot::TerminalGrid grid(80, 14);
    write(grid, prompt + "\033[2;10r\033[?6h\033[2;3H" + save + "\033[1;1H");
    grid.resize(40, 14);
    write(grid, restore);
    expectCursor(grid, 3, 2, "origin mode");
  }
  {
    // A shorter screen sends the line to the scrollback; the cursor goes to the top until it's back.
    cot::TerminalGrid grid(20, 6);
    write(grid, "a\r\nb\r\nc\r\nd\r\ne\r\nf\033[2;2H" + save + "\033[6;2H");
    grid.resize(20, 3);
    write(grid, restore);
    expectCursor(grid, 0, 1, "saved line off the screen");
    write(grid, "\033[3;2H");
    grid.resize(20, 6);
    write(grid, restore);
    expectCursor(grid, 1, 1, "saved line back on the screen");
  }
  {
    // Never saved: ESC 8 goes to the top left, whatever lines come back.
    cot::TerminalGrid grid(20, 3);
    write(grid, "a\r\nb\r\nc\r\nd\r\ne");
    grid.resize(20, 5);
    write(grid, restore);
    expectCursor(grid, 0, 0, "never saved");
  }
  {
    // A full-screen program: mode 1049 saves the cursor on the way in.
    cot::TerminalGrid grid(80, 14);
    write(grid, prompt + "\033[?1049h\033[5;5Hfull" + save);
    grid.resize(40, 10);
    write(grid, "\033[?1049l");
    expectCursor(grid, 3, 2, "back from a full-screen program");
    write(grid, "\033[1;1H" + restore);
    expectCursor(grid, 3, 2, "ESC 8 after a full-screen program");
  }
  {
    // The colours and cursor style saved with it come back, and the live ones aren't touched by the resize.
    cot::TerminalGrid grid(80, 14);
    write(grid, prompt + "\033[0;1;31m\033[4 q" + save + "\033[0;3;4;38;5;200;48;2;1;2;3m\033[6 q\033[?25l");
    grid.resize(40, 14);
    expect(!grid.cursorVisible(), "a resize shouldn't show a hidden cursor");
    expect(grid.cursorShape() == cot::TerminalCursorShape::Bar, "a resize shouldn't change the cursor's shape");
    write(grid, "L");
    const cot::TerminalAttributes live = grid.visibleCells()[3][2].attributes;
    expect(live.italic && live.underline && !live.bold && live.foreground.red == 255 && live.foreground.blue == 215, "live text style after a resize");
    expect(live.background.kind == cot::TerminalColor::Kind::RGB && live.background.red == 1 &&
               live.background.green == 2 && live.background.blue == 3, "live background after a resize");
    write(grid, restore + "S");
    const cot::TerminalAttributes saved = grid.visibleCells()[3][2].attributes;
    expect(saved.bold && !saved.italic && !saved.underline && saved.foreground.index == 1 &&
               saved.background.kind == cot::TerminalColor::Kind::Default, "the saved text style after a resize");
    expect(grid.cursorVisible() && grid.cursorShape() == cot::TerminalCursorShape::Underline, "the saved cursor style");
  }
}

} // namespace

int main() {
  testSavedCursor();
  testSavedCursorCSI();
  cot::TerminalGrid grid(8, 3);

  const char *hello = "hello";
  grid.ingest(hello, 5);
  expectLine(grid, 0, "hello   ");

  const char *next = "\rbye\r\nok";
  grid.ingest(next, 8);
  expectLine(grid, 0, "byelo   ");
  expectLine(grid, 1, "ok      ");

  const char *clear = "\033[2J\033[Hx";
  grid.ingest(clear, std::char_traits<char>::length(clear));
  expectLine(grid, 0, "x       ");
  expectLine(grid, 1, "        ");

  grid.resize(4, 2);
  expectLine(grid, 0, "x   ");
  expectLine(grid, 1, "    ");

  cot::TerminalGrid dirtyGrid(8, 3);
  takeDirty(dirtyGrid);
  dirtyGrid.ingest("x", 1);
  std::vector<bool> dirty = takeDirty(dirtyGrid);
  expect(dirty.size() == 3, "expected dirty row vector to match visible rows");
  expect(dirty[0] && dirtyCount(dirty) == 1, "expected single-cell input to dirty only row 0");
  dirtyGrid.ingest("\033[B", 3);
  dirty = takeDirty(dirtyGrid);
  expect(dirty[0] && dirty[1], "expected cursor movement to dirty old and new cursor rows");
  dirtyGrid.resize(10, 4);
  expect(dirtyGrid.fullRedrawPending(), "expected resize to request a full redraw");
  dirty = takeDirty(dirtyGrid);
  expect(dirty.size() == 4 && dirtyCount(dirty) == 4, "expected resize to dirty all visible rows");

  cot::TerminalGrid colorGrid(16, 2);
  const char *color = "\033[31mred\033[0m";
  colorGrid.ingest(color, 12);
  expect(colorGrid.hasColorSpans(), "expected color spans after SGR input");
  expect(colorGrid.visibleCells()[0][0].attributes.foreground.kind == cot::TerminalColor::Kind::Palette,
         "expected palette foreground on styled cell");
  expect(colorGrid.visibleCells()[0][0].attributes.foreground.index == 1,
         "expected red palette index on styled cell");

  cot::TerminalGrid unicodeGrid(20, 2);
  const char *unicode = "box ┌─┐";
  unicodeGrid.ingest(unicode, std::char_traits<char>::length(unicode));
  expect(unicodeGrid.hasUnicode(), "expected unicode input to be observed");
  expectLine(unicodeGrid, 0, "box ┌─┐             ");

  cot::TerminalGrid scrollGrid(8, 3);
  const char *scroll = "1\r\n2\r\n3\r\n4\r\n";
  scrollGrid.ingest(scroll, std::char_traits<char>::length(scroll));
  expect(scrollGrid.scrollbackLineCount() > 0, "expected scrollback after overflowing rows");

  {
    // A line goes into the scrollback without its trailing plain blanks; one with a coloured blank keeps it. Read
    // back, both are as wide as the screen.
    cot::TerminalGrid grid(40, 3);
    grid.setScrollbackLimit(50);
    const char *text = "short\r\n\033[44mblue  \033[0m\r\nc\r\nd\r\ne";
    grid.ingest(text, std::char_traits<char>::length(text));
    expect(grid.scrollbackLineCount() == 2, "two lines scrolled off");
    expect(grid.scrollbackLine(0).size() == 5, "the short line is kept without its trailing blanks");
    expect(grid.scrollbackLine(1).size() == 6, "the coloured blanks are kept");
    expect(grid.scrollbackLine(1)[5].attributes.background.kind == cot::TerminalColor::Kind::Palette,
           "with their colour");
    grid.setViewportOffset(2);
    std::vector<std::vector<cot::TerminalCell>> cells = grid.viewportCells();
    expect(cells.size() == 3 && cells[0].size() == 40 && cells[1].size() == 40, "read back at the screen's width");
    expect(cells[0][5].text == " " && cells[0][39].text == " ", "the rest of the line is blank");
    expect(cells[0][4].text == "t" && cells[1][0].text == "b" && cells[1][5].attributes.background.kind == cot::TerminalColor::Kind::Palette &&
               cells[1][6].attributes.background.kind == cot::TerminalColor::Kind::Default,
           "and its text and colours are as they were");
  }

  cot::TerminalGrid alternateGrid(20, 3);
  const char *alternate = "main\033[?1049halt\033[?1049lback";
  alternateGrid.ingest(alternate, std::char_traits<char>::length(alternate));
  expect(alternateGrid.hasUsedAlternateScreen(), "expected alternate screen usage to be tracked");
  expect(!alternateGrid.usingAlternateScreen(), "expected alternate screen to be inactive after reset");

  cot::TerminalGrid eraseGrid(12, 2);
  const char *erase = "abcdef\r\033[3C\033[K";
  eraseGrid.ingest(erase, std::char_traits<char>::length(erase));
  expectLine(eraseGrid, 0, "abc         ");

  cot::TerminalGrid deleteGrid(12, 2);
  const char *deleteChars = "abcdef\r\033[2C\033[P";
  deleteGrid.ingest(deleteChars, std::char_traits<char>::length(deleteChars));
  expectLine(deleteGrid, 0, "abdef       ");

  cot::TerminalGrid appGrid(12, 3);
  const char *appSequences = "abc\0337\r\nxy\0338Z\033[?25l";
  appGrid.ingest(appSequences, std::char_traits<char>::length(appSequences));
  expectLine(appGrid, 0, "abcZ        ");
  expect(!appGrid.cursorVisible(), "expected DECTCEM hide cursor to be tracked");
  appGrid.ingest("\033[?25h", 6);
  expect(appGrid.cursorVisible(), "expected DECTCEM show cursor to be tracked");

  cot::TerminalGrid eraseDisplayGrid(8, 3);
  const char *eraseDisplay = "111\r\n222\r\n333\033[H\033[J";
  eraseDisplayGrid.ingest(eraseDisplay, std::char_traits<char>::length(eraseDisplay));
  expectLine(eraseDisplayGrid, 0, "        ");
  expectLine(eraseDisplayGrid, 1, "        ");
  expectLine(eraseDisplayGrid, 2, "        ");

  cot::TerminalGrid mouseGrid(12, 2);
  const char *mouseModes = "\033[?1000h\033[?1002h\033[?1006h\033[?1007l";
  mouseGrid.ingest(mouseModes, std::char_traits<char>::length(mouseModes));
  expect(mouseGrid.mouseReportingEnabled(), "expected mouse reporting to be enabled");
  expect(mouseGrid.mouseButtonMotionReportingEnabled(), "expected button-motion mouse reporting");
  expect(mouseGrid.sgrMouseModeEnabled(), "expected SGR mouse mode");
  expect(!mouseGrid.alternateScrollModeEnabled(), "expected alternate scroll to be disabled");
  const char *mouseModesOff = "\033[?1000l\033[?1002l\033[?1006l";
  mouseGrid.ingest(mouseModesOff, std::char_traits<char>::length(mouseModesOff));
  expect(!mouseGrid.mouseReportingEnabled(), "expected mouse reporting to be disabled");
  expect(!mouseGrid.mouseButtonMotionReportingEnabled(), "expected button-motion mouse reporting to be disabled");
  expect(!mouseGrid.sgrMouseModeEnabled(), "expected SGR mouse mode to be disabled");

  cot::TerminalGrid lineDrawingGrid(12, 3);
  const char *lineDrawing = "\033(0lqk\r\nx x\r\nmqj\033(B";
  lineDrawingGrid.ingest(lineDrawing, std::char_traits<char>::length(lineDrawing));
  expectLine(lineDrawingGrid, 0, "┌─┐         ");
  expectLine(lineDrawingGrid, 1, "│ │         ");

  // Lowering the scrollback limit while lines are held drops the oldest at once, and pulls a scrolled-back
  // viewport in to what's left.
  cot::TerminalGrid trimGrid(8, 2);
  trimGrid.setScrollbackLimit(100);
  const char *many = "1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\n9\r\n";
  trimGrid.ingest(many, std::char_traits<char>::length(many));
  expect(trimGrid.scrollbackLineCount() == 8, "expected eight lines of scrollback before trimming");
  trimGrid.setViewportOffset(6);
  expect(trimGrid.viewportOffset() == 6, "expected the viewport scrolled back six lines");
  trimGrid.setScrollbackLimit(3);
  expect(trimGrid.scrollbackLineCount() == 3, "expected the scrollback trimmed to the new limit");
  expect(trimGrid.viewportOffset() == 3, "expected the viewport pulled in to the trimmed scrollback");
  trimGrid.setScrollbackLimit(50);
  expect(trimGrid.scrollbackLineCount() == 3, "raising the limit keeps what's there");

  // Search over the scrollback and the screen: lines are numbered from the oldest scrollback line.
  {
    cot::TerminalGrid findGrid(20, 3);
    findGrid.setScrollbackLimit(100);
    const char *text = "alpha one\r\nbeta\r\nAlpha two\r\ngamma\r\n\xe7\x8c\xab alpha\r\nend";
    findGrid.ingest(text, std::char_traits<char>::length(text));
    // Lines: 0 "alpha one", 1 "beta", 2 "Alpha two", 3 "gamma", 4 "猫 alpha" (猫 is two cells), 5 "end".
    expect(findGrid.scrollbackLineCount() == 3 && findGrid.lineCount() == 6, "expected 3 scrollback lines + 3 rows");
    cot::TerminalGrid::TextMatch m;
    expect(findGrid.findText("alpha", findGrid.lineCount(), 0, true, false, &m) && m.line == 4 && m.column == 3 &&
               m.width == 5,
           "backward from the end finds the newest match, after the wide character");
    expect(findGrid.findText("alpha", m.line, m.column, true, false, &m) && m.line == 0 && m.column == 0,
           "case-sensitive: the next one up skips 'Alpha'");
    expect(findGrid.findText("alpha", m.line, m.column, true, false, &m) && m.line == 4,
           "backward wraps round from the top to the newest");
    expect(findGrid.findText("alpha", 0, 1, false, true, &m) && m.line == 2 && m.column == 0,
           "forward, ignoring case, finds 'Alpha' in the scrollback");
    expect(findGrid.findText("ALPHA", 4, 4, false, true, &m) && m.line == 0 && m.column == 0,
           "forward wraps round from the bottom to the top");
    expect(findGrid.findText("\xe7\x8c\xab", 0, 0, false, false, &m) && m.line == 4 && m.column == 0 && m.width == 2,
           "a wide character's match covers its two cells");
    expect(!findGrid.findText("delta", 0, 0, false, true, &m), "no match");
    expect(!findGrid.findText("", 0, 0, false, true, &m), "an empty search finds nothing");
    cot::TerminalGrid oneLine(10, 1);
    oneLine.ingest("ab ab", 5);
    expect(oneLine.findText("ab", 0, 3, true, false, &m) && m.column == 0, "on one line, backward from column 3");
    expect(oneLine.findText("ab", 0, 0, true, false, &m) && m.column == 3, "and from its start wraps to the last");
  }

  // Links: the URL under a cell, without the sentence's punctuation round it.
  {
    cot::TerminalGrid linkGrid(60, 3);
    const char *text = "see (https://x.org/a_(b)/c?q=1). or\r\nmailto:me@x.org, ftp://h/f\r\n\xe7\x8c\xab http://w.example/";
    linkGrid.ingest(text, std::char_traits<char>::length(text));
    const auto &rows = linkGrid.visibleCells();
    std::size_t start = 0, width = 0;
    expect(cot::urlAtColumn(rows[0], 10, &start, &width) == "https://x.org/a_(b)/c?q=1" && start == 5 && width == 25,
           "a URL in brackets keeps its own balanced brackets and drops the closing one and the full stop");
    expect(cot::urlAtColumn(rows[0], 5) == "https://x.org/a_(b)/c?q=1", "its first cell");
    expect(cot::urlAtColumn(rows[0], 29) == "https://x.org/a_(b)/c?q=1", "its last cell");
    expect(cot::urlAtColumn(rows[0], 30).empty(), "the bracket after it isn't part of it");
    expect(cot::urlAtColumn(rows[0], 4).empty(), "nor the one before it");
    expect(cot::urlAtColumn(rows[0], 1).empty(), "plain words aren't links");
    expect(cot::urlAtColumn(rows[1], 3) == "mailto:me@x.org", "mailto, without the comma");
    expect(cot::urlAtColumn(rows[1], 20) == "ftp://h/f", "ftp");
    expect(cot::urlAtColumn(rows[2], 5, &start, &width) == "http://w.example/" && start == 3 && width == 17,
           "columns count a wide character before the URL as two cells");
    expect(cot::urlAtColumn(rows[2], 0).empty(), "the wide character itself isn't a link");
    cot::TerminalGrid bare(20, 1);
    bare.ingest("go to https:// now", 18);
    expect(cot::urlAtColumn(bare.visibleCells()[0], 8).empty(), "a scheme alone isn't a link");
  }

  // Shell integration (OSC 133): prompts, and the last command's text, output and exit status.
  {
    cot::TerminalGrid shellGrid(30, 4);
    shellGrid.setScrollbackLimit(100);
    std::vector<cot::TerminalGrid::ShellCommand> finished;
    shellGrid.setCommandFinishedCallback([&](const cot::TerminalGrid::ShellCommand &c) { finished.push_back(c); });
    // Prompt "$ ", command "ls", output two lines, status 0; then "false" with no output, status 1; then a prompt.
    const char *session =
        "\033]133;A\007$ \033]133;B\007ls\r\n\033]133;C\007a.txt\r\nb.txt\r\n\033]133;D;0\007"
        "\033]133;A\033\\$ \033]133;B\033\\false\r\n\033]133;C\033\\\033]133;D;1\033\\"
        "\033]133;A\007$ \033]133;B\007";
    shellGrid.ingest(session, std::char_traits<char>::length(session));
    // Lines: 0 "$ ls", 1 "a.txt", 2 "b.txt", 3 "$ false", 4 "$ " (one line in the scrollback: 4 rows).
    std::vector<std::size_t> prompts = shellGrid.promptLines();
    expect(prompts.size() == 3 && prompts[0] == 0 && prompts[1] == 3 && prompts[2] == 4, "three prompts, at lines 0, 3, 4");
    expect(finished.size() == 2, "two commands finished, reported as they did");
    expect(finished.size() == 2 && finished[0].command == "ls" && finished[0].output == "a.txt\nb.txt" &&
               finished[0].exitStatus == 0 && finished[0].promptLine == 0 && finished[0].outputLine == 1,
           "ls: its command line, two lines of output and status 0");
    cot::TerminalGrid::ShellCommand last;
    expect(shellGrid.lastFinishedCommand(&last) && last.command == "false" && last.output.empty() &&
               last.exitStatus == 1 && last.promptLine == 3,
           "the last finished command: false, no output, status 1 (ST-terminated marks)");
    // Dropping the scrollback's one line ("$ ls") drops its prompt; the others are renumbered and still right.
    shellGrid.setScrollbackLimit(0);
    prompts = shellGrid.promptLines();
    expect(prompts.size() == 2 && prompts[0] == 2 && prompts[1] == 3,
           "trimming the scrollback drops the first prompt and renumbers the others");
    expect(shellGrid.lastFinishedCommand(&last) && last.command == "false" && last.promptLine == 2,
           "the last command still found after trimming");
    // Marks on the alternate screen (a full-screen program printing them) are ignored.
    const char *alternate = "\033[?1049h\033]133;A\007x\033[?1049l";
    shellGrid.ingest(alternate, std::char_traits<char>::length(alternate));
    expect(shellGrid.promptLines().size() == 2, "no prompt from the alternate screen");
    // A D with no exit status.
    cot::TerminalGrid plain(20, 3);
    const char *noStatus = "\033]133;C\007out\r\n\033]133;D\007";
    plain.ingest(noStatus, std::char_traits<char>::length(noStatus));
    expect(plain.lastFinishedCommand(&last) && last.output == "out" && last.exitStatus == -1 && last.command.empty(),
           "a D without a status gives -1, and no B no command text");
  }

  // SGR 2 (faint) survives libvterm as alternate font 1; 22 ends it; 8 hides; colour sub-parameters pass untouched.
  expect(cot::FaintRewriter::rewriteParameters("2") == "11", "2 -> 11");
  expect(cot::FaintRewriter::rewriteParameters("1;2;31") == "1;11;31", "1;2;31 -> 1;11;31");
  expect(cot::FaintRewriter::rewriteParameters("22") == "22;10", "22 -> 22;10");
  expect(cot::FaintRewriter::rewriteParameters("38;2;2;2;2") == "38;2;2;2;2", "38;2;r;g;b untouched");
  expect(cot::FaintRewriter::rewriteParameters("48;5;2;2") == "48;5;2;11", "48;5;n then a 2");
  expect(cot::FaintRewriter::rewriteParameters("38:2::2:2:2") == "38:2::2:2:2", "colon colour untouched");
  expect(cot::FaintRewriter::rewriteParameters("") == "", "an empty SGR stays empty (reset)");
  cot::TerminalGrid dimGrid(16, 2);
  const char *dim = "\033[2mA\033[22mB\033[1;2mC\033[0mD\033[8mE\033[0m\033[38;2;2;2;2mF";
  dimGrid.ingest(dim, std::char_traits<char>::length(dim));
  // A sequence split across writes is held until it's whole.
  dimGrid.ingest("\033[", 2);
  dimGrid.ingest("2mG", 3);
  const auto &dimCells = dimGrid.visibleCells()[0];
  expect(dimCells[0].text == "A" && dimCells[0].attributes.dim, "SGR 2: A is dim");
  expect(dimCells[1].text == "B" && !dimCells[1].attributes.dim, "SGR 22 ends it: B isn't");
  expect(dimCells[2].text == "C" && dimCells[2].attributes.dim && dimCells[2].attributes.bold, "1;2: C is bold and dim");
  expect(dimCells[3].text == "D" && !dimCells[3].attributes.dim && !dimCells[3].attributes.bold, "SGR 0 resets: D");
  expect(dimCells[4].text == "E" && dimCells[4].attributes.hidden && !dimCells[4].attributes.dim, "SGR 8: E hidden, not dim");
  expect(dimCells[5].text == "F" && !dimCells[5].attributes.dim && !dimCells[5].attributes.hidden &&
         dimCells[5].attributes.foreground.red == 2 && dimCells[5].attributes.foreground.blue == 2,
         "38;2;2;2;2: F is rgb(2,2,2), not dim");
  expect(dimCells[6].text == "G" && dimCells[6].attributes.dim, "a split ESC [ 2 m still dims G");

  // OSC 52 query: the grid asks and returns at once (the host may need another thread for the pasteboard); the reply
  // goes out when the host answers.
  cot::TerminalGrid clipGrid(20, 2);
  std::string clipReply;
  int queriedMask = -1;
  clipGrid.setOutputCallback([&](const char *bytes, std::size_t length) { clipReply.append(bytes, length); });
  clipGrid.setClipboardQueryCallback([&](int mask) { queriedMask = mask; });
  clipGrid.ingest("\033]52;c;?\a", 9);
  expect(queriedMask >= 0, "an OSC 52 query reaches the host");
  expect(clipReply.empty(), "nothing is sent before the host answers");
  clipGrid.answerClipboardQuery(queriedMask, "HELLO");
  expect(clipReply.find("52;c;SEVMTE8=") != std::string::npos, "the answer is the text in base64: " + clipReply);

  // Hyperlinks (OSC 8): the link covers the cells written between its open and close, as long as they still hold it.
  {
    cot::TerminalGrid grid(20, 4);
    auto feed = [&](const std::string &text) { grid.ingest(text.data(), text.size()); };
    // As ls --hyperlink writes them: a link with an id, colours inside it, BEL and ST terminators, split writes.
    feed("see \033]8;id=1;https://example.org/a\033\\\033[1;34mdoc\033[0m\033]8;;\033\\ and ");
    feed("\033]8;;file:///tmp/x\007x.txt");
    feed("\033]8;;\007.");
    expectLine(grid, 0, "see doc and x.txt.  ");
    expect(grid.hyperlinkAt(0, 3).empty(), "the space before the link isn't part of it");
    expect(grid.hyperlinkAt(0, 4) == "https://example.org/a", "the link's first cell: " + grid.hyperlinkAt(0, 4));
    expect(grid.hyperlinkAt(0, 6) == "https://example.org/a", "its last cell");
    expect(grid.hyperlinkAt(0, 7).empty(), "after it");
    expect(grid.hyperlinkAt(0, 12) == "file:///tmp/x" && grid.hyperlinkAt(0, 16) == "file:///tmp/x",
           "a link closed in a later write");
    expect(grid.hyperlinkAt(0, 17).empty(), "the '.' after it");
    // Overwritten: the cells no longer hold the link's text, so it's gone.
    feed("\r\033[4Cxyz");
    expect(grid.hyperlinkAt(0, 4).empty(), "overwritten text is no longer a link");
    expect(grid.hyperlinkAt(0, 12) == "file:///tmp/x", "the other link stays");
    // Scrolled into the scrollback, the line numbers still find it.
    feed("\r\n\r\n\r\n\r\n");
    expect(grid.scrollbackLineCount() >= 1, "the line scrolled off");
    expect(grid.hyperlinkAt(0, 12) == "file:///tmp/x", "a link in the scrollback");
    // Wrapped over two lines.
    cot::TerminalGrid wrap(10, 3);
    std::string wrapped = "1234567\033]8;;https://w.example/\007abcdef\033]8;;\007";
    wrap.ingest(wrapped.data(), wrapped.size());
    expect(wrap.hyperlinkAt(0, 7) == "https://w.example/" && wrap.hyperlinkAt(1, 2) == "https://w.example/",
           "a link wrapped onto the next line");
    expect(wrap.hyperlinkAt(1, 3).empty() && wrap.hyperlinkAt(0, 6).empty(), "and nothing either side");
    // Ending exactly at the right margin (the cursor waits on the last column to wrap): the last cell is the link's.
    cot::TerminalGrid margin(10, 3);
    std::string atMargin = "1234567\033]8;;https://m.example/\007abc\033]8;;\007";
    margin.ingest(atMargin.data(), atMargin.size());
    expect(margin.hyperlinkAt(0, 7) == "https://m.example/" && margin.hyperlinkAt(0, 9) == "https://m.example/",
           "a link ending at the right margin covers its last cell");
    // Stopping a cell short of the margin, over blank cells: not extended.
    cot::TerminalGrid shortOf(10, 3);
    std::string short1 = "1234567\033]8;;https://s.example/\007ab\033]8;;\007";
    shortOf.ingest(short1.data(), short1.size());
    expect(shortOf.hyperlinkAt(0, 8) == "https://s.example/" && shortOf.hyperlinkAt(0, 9).empty(),
           "a link stopping before the margin isn't extended over a blank cell");
    // On the alternate screen, and gone with it.
    cot::TerminalGrid alt(20, 3);
    std::string altText = "\033[?1049h\033]8;;https://alt/\007ALT\033]8;;\007";
    alt.ingest(altText.data(), altText.size());
    expect(alt.hyperlinkAt(0, 1) == "https://alt/", "a link on the alternate screen");
    alt.ingest("\033[?1049l", 8);
    expect(alt.hyperlinkAt(0, 1).empty(), "not once the alternate screen is left");
    // Never closed: no link.
    cot::TerminalGrid open(20, 2);
    std::string unclosed = "\033]8;;https://o/\007open";
    open.ingest(unclosed.data(), unclosed.size());
    expect(open.hyperlinkAt(0, 1).empty(), "an unclosed link covers nothing yet");
  }

  // Working directory (OSC 7) and notifications (OSC 9, OSC 777).
  {
    cot::TerminalGrid grid(20, 2);
    std::vector<std::string> directories;
    std::vector<std::pair<std::string, std::string>> notes;
    grid.setWorkingDirectoryCallback([&](const std::string &url) { directories.push_back(url); });
    grid.setNotificationCallback([&](const std::string &title, const std::string &body) { notes.push_back({title, body}); });
    std::string text = "\033]7;file://host/home/me\007\033]7;file://host/home/me\033\\\033]7;http://no\007"
                       "\033]7;file://host/tmp/a%20b\007";
    grid.ingest(text.data(), text.size());
    expect(directories.size() == 2 && directories[0] == "file://host/home/me" && directories[1] == "file://host/tmp/a%20b",
           "OSC 7: each change once, file URLs only");
    expect(grid.workingDirectory() == "file://host/tmp/a%20b", "the current directory");
    text = "\033]9;Build done\007\033]9;4;1;50\007\033]9;1\007\033]777;notify;Title;Body; with semicolon\033\\"
           "\033]777;other;x\007\033]777;notify;OnlyTitle\007";
    grid.ingest(text.data(), text.size());
    expect(notes.size() == 3, "three notifications, not ConEmu's progress or another 777: " + std::to_string(notes.size()));
    expect(notes.size() == 3 && notes[0].first.empty() && notes[0].second == "Build done", "OSC 9 is a body");
    expect(notes.size() == 3 && notes[1].first == "Title" && notes[1].second == "Body; with semicolon",
           "OSC 777 notify: title and body");
    expect(notes.size() == 3 && notes[2].first == "OnlyTitle" && notes[2].second.empty(), "a title alone");
  }

  {
    // What the grid filters from its input, a byte at a time as well as whole.
    auto line = [](const std::string& text, bool bytewise) {
      cot::TerminalGrid grid(20, 3);
      if (bytewise) {
        for (char c : text) grid.ingest(&c, 1);
      } else {
        grid.ingest(text.data(), text.size());
      }
      std::string first = grid.visibleLines()[0];
      first.erase(first.find_last_not_of(' ') + 1);
      return first;
    };
    for (bool bytewise : {false, true}) {
      expect(line("caf\303\251 \342\224\200|", bytewise) == "caf\303\251 \342\224\200|", "UTF-8 text");
      expect(line("a\377b", bytewise) == "a\357\277\275" "b", "a byte that isn't UTF-8 becomes U+FFFD");
      expect(line("ab\033[3bc", bytewise) == "abbbbc", "REP repeats the last character");
      expect(line("\033[1;31mred\033[0m", bytewise) == "red", "a colour isn't text");
      expect(line("\033[3\030x", bytewise) == "x", "CAN ends a sequence");
      expect(line("a\033#6b", bytewise) == "ab", "a double-size line stays single");
    }
    cot::FaintRewriter rewriter;
    expect(rewriter.rewrite("a\033", 2) == "a" && rewriter.rewrite("[1", 2).empty() && rewriter.rewrite("Cb", 2) == "\033[1Cb",
           "a sequence waits until it's whole");
    expect(rewriter.rewrite("\033#6x", 4) == "x", "double-size lines are dropped");
    expect(rewriter.rewrite("\033[007C", 6) == "\033[7C", "leading zeros go");

    cot::TerminalGrid narrow(1, 4);
    expect(narrow.columns() == 2, "at least two columns");
    narrow.resize(10, 4);
    narrow.resize(1, 4);
    expect(narrow.columns() == 2, "at least two columns, resized");

    cot::TerminalGrid margins(20, 10);
    std::string text = "\033[2;3r";
    margins.ingest(text.data(), text.size());
    margins.resize(20, 8);
    text = "\033[3;1H\n";
    margins.ingest(text.data(), text.size());
    expect(margins.cursorRow() == 3, "a smaller screen has no scroll margins");
  }

  for (bool grows : {true, false}) {  // a taller screen, with and without lines from the scrollback
    cot::TerminalGrid grid(20, 4);
    grid.setScrollbackLimit(50);
    grid.setGrowsIntoScrollback(grows);
    for (int i = 0; i < 12; i++) {
      std::string text = "\r\nline " + std::to_string(i);
      grid.ingest(text.data(), text.size());
    }
    std::size_t held = grid.scrollbackLineCount();
    grid.resize(20, 7);
    expect(grid.scrollbackLineCount() == (grows ? held - 3 : held), "lines come back from the scrollback only if told to");
    expect(grid.cursorRow() == (grows ? 6u : 3u), "the cursor stays on its line");
    expect(grid.visibleLines()[grid.cursorRow()].rfind("line 11", 0) == 0, "its line is where the cursor is");
    if (grows) continue;
    grid.resize(20, 4);
    expect(grid.scrollbackLineCount() == held && grid.cursorRow() == 3, "and back as it was");
  }

  {
    // A double-width character that scrolls off the screen is the same two cells in the scrollback.
    cot::TerminalGrid grid(10, 2);
    const std::string text = "a\344\270\255b\r\n1\r\n2";
    grid.ingest(text.data(), text.size());
    const auto &line = grid.scrollbackLine(0);
    expect(line.size() == 4 && line[1].width == 2 && line[2].continuation && line[2].text == " " && line[3].text == "b",
           "a double-width character in the scrollback");
  }

  // A new width wraps the lines again and loses no text. (On Windows ConPTY does this and sends the screen again.)
  {
    cot::TerminalGrid grid(60, 6);
    const std::string text = "0123456789 abcdefghijklmnopqrstuvwxyz ABCDEFGHIJ";
    grid.ingest(text.data(), text.size());
    grid.resize(25, 6);
    expectLine(grid, 0, text.substr(0, 25));
    expectLine(grid, 1, text.substr(25) + "  ");
    expect(grid.cursorRow() == 1 && grid.cursorColumn() == 23, "the cursor stays after the text");
    grid.resize(60, 6);
    expectLine(grid, 0, text + std::string(12, ' '));
    expect(grid.cursorRow() == 0 && grid.cursorColumn() == 48, "and comes back with it");
  }
  {
    // Lines a program ended stay apart, full rows or not, and a link and a prompt stay on their text.
    cot::TerminalGrid grid(10, 6);
    const std::string text = "\033]133;A\007$ go\r\n0123456789\r\nsee \033]8;;http://x.org/\007the link\033]8;;\007 now\r\n\033]133;A\007$ ";
    grid.ingest(text.data(), text.size());
    for (std::size_t columns : {30, 5, 10, 30}) grid.resize(columns, 6);
    expectLine(grid, 0, "$ go" + std::string(26, ' '));
    expectLine(grid, 1, "0123456789" + std::string(20, ' '));
    expectLine(grid, 2, "see the link now" + std::string(14, ' '));
    expect(grid.hyperlinkAt(2, 4) == "http://x.org/" && grid.hyperlinkAt(2, 11) == "http://x.org/" &&
               grid.hyperlinkAt(2, 3).empty() && grid.hyperlinkAt(2, 12).empty(), "a link moves with its text");
    expect(grid.promptLines() == std::vector<std::size_t>({0, 3}), "prompts move with their lines");
  }
  for (bool sameWrite : {false, true}) {
    // The main screen under a full-screen program comes back whole, however the size changed meanwhile.
    cot::TerminalGrid grid(30, 4);
    std::string text = "one\r\ntwo\r\n\033]8;;http://x.org/\007a link\033]8;;\007 in a line of shell text\r\nlast\r\n$ vi";
    const std::string enter = "\033[?1049h\033[HFULL SCREEN", leave = "\033[?1049l\r\n$ ";
    if (sameWrite) text += enter;
    grid.ingest(text.data(), text.size());
    if (!sameWrite) grid.ingest(enter.data(), enter.size());
    const std::size_t held = grid.scrollbackLineCount();
    grid.resize(10, 3);
    expectLine(grid, 0, "FULL SCREE");
    grid.resize(6, 8);
    expect(grid.scrollbackLineCount() == held, "the scrollback waits too");
    grid.resize(40, 6);
    grid.ingest(leave.data(), leave.size());
    expectLine(grid, 2, "a link in a line of shell text" + std::string(10, ' '));
    expectLine(grid, 3, "last" + std::string(36, ' '));
    expectLine(grid, 4, "$ vi" + std::string(36, ' '));
    expectLine(grid, 5, "$ " + std::string(38, ' '));
    expect(grid.cursorRow() == 5 && grid.cursorColumn() == 2, "the cursor is back after the command");
    expect(grid.hyperlinkAt(2, 0) == "http://x.org/", "a link under the program still works");
  }
  {
    // On a console that redraws the screen itself (ConPTY), the grid keeps the rows that no longer fit at the top: the
    // console never sends them. Nothing comes back from the scrollback, where the console would write over it.
    auto consoleGrid = [](std::size_t columns, std::size_t rows, const std::string& text) {
      auto grid = std::make_unique<cot::TerminalGrid>(columns, rows);
      grid->setGrowsIntoScrollback(false);
      grid->ingest(text.data(), text.size());
      return grid;
    };
    auto scrolledOff = [](const cot::TerminalGrid& grid) {
      std::string text;
      for (std::size_t i = 0; i < grid.scrollbackLineCount(); i++) {
        for (const auto& cell : grid.scrollbackLine(i)) {
          if (!cell.continuation) text += cell.text;
        }
        text += "|";
      }
      return text;
    };
    const std::string lines = "one abcdefghijklmnop\r\ntwo abcdefghijklmnop\r\nthree\r\n$ ";
    auto grid = consoleGrid(30, 4, lines);
    grid->resize(10, 4);
    expect(scrolledOff(*grid) == "one abcdef|ghijklmnop|", "narrower: the top rows are kept");
    expectLine(*grid, 0, "two abcdef");
    grid->resize(30, 4);
    expect(scrolledOff(*grid) == "one abcdef|ghijklmnop|", "wider: nothing comes back");
    expectLine(*grid, 0, "two abcdefghijklmnop" + std::string(10, ' '));
    expect(grid->cursorRow() == 2 && grid->cursorColumn() == 2, "and the cursor goes up with its line");

    // Wider and shorter at once: the lines are unwrapped first, so they all still fit.
    grid = consoleGrid(10, 6, lines);
    expect(grid->scrollbackLineCount() == 0, "six rows");
    grid->resize(30, 4);
    expect(grid->scrollbackLineCount() == 0, "wider and shorter: nothing that still fits scrolls off");

    // The same under a full-screen program, once it leaves.
    grid = consoleGrid(30, 4, lines + "\033[?1049h\033[HFULL SCREEN");
    grid->resize(10, 4);
    grid->ingest("\033[?1049l", 8);
    expect(scrolledOff(*grid) == "one abcdef|ghijklmnop|", "narrower under a full-screen program");

    // The console writes a space where a double-width character didn't fit: it isn't part of the line.
    grid = consoleGrid(5, 4, "\344\270\255\344\270\255 \344\270\255\344\270\255");
    grid->resize(8, 4);
    expect(grid->visibleCells()[0][4].width == 2 && grid->visibleCells()[0][6].width == 2, "no gap in the line");
  }
  {
    // A full scrollback keeps its limit.
    cot::TerminalGrid grid(20, 3);
    grid.setScrollbackLimit(5);
    for (int i = 0; i < 9; i++) {
      std::string text = "\r\nline number " + std::to_string(i);
      grid.ingest(text.data(), text.size());
    }
    grid.resize(6, 3);
    expect(grid.scrollbackLineCount() == 5, "no more lines than the limit");
    expectLine(grid, 2, "8     ");
  }
  for (unsigned seed = 1; seed <= 200; seed++) {
    // Mixed text and sizes at random: the same lines, in order, once there's room for them all.
    unsigned state = seed;
    auto pick = [&state](unsigned from, unsigned to) {
      state = state * 1103515245u + 12345u;
      return from + (state >> 16) % (to - from + 1);
    };
    cot::TerminalGrid grid(pick(3, 40), pick(2, 12));
    std::vector<std::string> wrote;
    for (int step = 0; step < 30; step++) {
      if (pick(0, 2) == 0) {
        // Sometimes with a full-screen program open, for one size or two.
        const bool covered = pick(0, 2) == 0;
        const std::string enter = "\033[?1049h\033[2J\033[HFULL\r\nSCREEN", leave = "\033[?1049l";
        if (covered) grid.ingest(enter.data(), enter.size());
        if (covered && pick(0, 1) == 0) grid.resize(pick(3, 60), pick(2, 14));
        grid.resize(pick(3, 60), pick(2, 14));
        if (covered) grid.ingest(leave.data(), leave.size());
        continue;
      }
      std::string line;
      for (unsigned n = pick(0, 70), i = 0; i < n; i++) {
        unsigned kind = pick(0, 11);
        line += kind == 0 ? "\344\270\255" : kind == 1 ? "e\314\201" : kind == 2 && i > 0 && i + 1 < n ? " "
                : std::string(1, (char)('a' + pick(0, 25)));
      }
      std::string out = "\r\n" + std::string(pick(0, 3) == 0 ? "\033[44m" : "") + line + "\033[0m";
      grid.ingest(out.data(), out.size());
      if (!line.empty()) wrote.push_back(line);
    }
    grid.resize(400, 600);
    std::vector<std::string> held;
    for (const auto &row : grid.visibleCells()) {
      std::string line;
      for (const auto &cell : row) {
        if (!cell.continuation) line += cell.text;
      }
      line.erase(line.find_last_not_of(' ') + 1);
      if (!line.empty()) held.push_back(line);
    }
    expect(held == wrote, "resizing lost or changed text, seed " + std::to_string(seed));
  }

  return 0;
}
