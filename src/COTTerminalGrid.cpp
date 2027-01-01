// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#include "COTTerminalGrid.h"

#include <vterm.h>

#include <algorithm>
#include <cstddef>
#include <cstdlib>
#include <cstring>

namespace cot {

namespace {

// Room for a double-width character.
static constexpr std::size_t kMinimumTerminalColumns = 2;
constexpr std::size_t kMaximumTerminalColumns = 1000;
constexpr std::size_t kMaximumTerminalRows = 1000;

void appendUtf8(std::string& out, uint32_t codepoint) {
  if (codepoint <= 0x7f) {
    out.push_back(static_cast<char>(codepoint));
  } else if (codepoint <= 0x7ff) {
    out.push_back(static_cast<char>(0xc0 | (codepoint >> 6)));
    out.push_back(static_cast<char>(0x80 | (codepoint & 0x3f)));
  } else if (codepoint <= 0xffff) {
    out.push_back(static_cast<char>(0xe0 | (codepoint >> 12)));
    out.push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3f)));
    out.push_back(static_cast<char>(0x80 | (codepoint & 0x3f)));
  } else {
    out.push_back(static_cast<char>(0xf0 | (codepoint >> 18)));
    out.push_back(static_cast<char>(0x80 | ((codepoint >> 12) & 0x3f)));
    out.push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3f)));
    out.push_back(static_cast<char>(0x80 | (codepoint & 0x3f)));
  }
}

bool colorEquals(const TerminalColor& lhs, const TerminalColor& rhs) {
  return lhs.kind == rhs.kind && lhs.index == rhs.index && lhs.red == rhs.red &&
         lhs.green == rhs.green && lhs.blue == rhs.blue;
}

} // namespace

bool TerminalAttributes::operator==(const TerminalAttributes& other) const {
  return colorEquals(foreground, other.foreground) && colorEquals(background, other.background) &&
         bold == other.bold && dim == other.dim && italic == other.italic &&
         underline == other.underline && inverse == other.inverse && strike == other.strike &&
         blink == other.blink && hidden == other.hidden;
}

struct GridTrampolines {
  static int damage(VTermRect rect, void* user) {
    return static_cast<TerminalGrid*>(user)->onDamage(rect.start_row, rect.end_row);
  }
  static int moverect(VTermRect dest, VTermRect src, void* user) {
    return static_cast<TerminalGrid*>(user)->onMoveRect(dest.start_row, dest.end_row, dest.start_col, dest.end_col,
                                                        src.start_row, src.end_row, src.start_col);
  }
  static int movecursor(VTermPos pos, VTermPos oldpos, int visible, void* user) {
    TerminalGrid* grid = static_cast<TerminalGrid*>(user);
    grid->onDamage(oldpos.row, oldpos.row + 1);
    grid->onDamage(pos.row, pos.row + 1);
    return grid->onMoveCursor(pos.row, pos.col, visible);
  }
  static int settermprop(VTermProp prop, VTermValue* val, void* user) {
    return static_cast<TerminalGrid*>(user)->onSetTermProp(static_cast<int>(prop), val);
  }
  static int bell(void* user) {
    return static_cast<TerminalGrid*>(user)->onBell();
  }
  static int resize(int rows, int cols, void* user) {
    return static_cast<TerminalGrid*>(user)->onResize(rows, cols);
  }
  static int sb_pushline(int cols, const VTermScreenCell* cells, void* user) {
    return static_cast<TerminalGrid*>(user)->onScrollbackPush(cols, cells);
  }
  static int sb_popline(int cols, VTermScreenCell* cells, void* user) {
    return static_cast<TerminalGrid*>(user)->onScrollbackPop(cols, cells);
  }
  static int sb_clear(void* user) {
    return static_cast<TerminalGrid*>(user)->onScrollbackClear();
  }
  static void output(const char* s, size_t len, void* user) {
    static_cast<TerminalGrid*>(user)->onOutput(s, len);
  }
  static int selectionSet(VTermSelectionMask mask, VTermStringFragment frag, void* user) {
    return static_cast<TerminalGrid*>(user)->onSelectionSet(static_cast<int>(mask), &frag);
  }
  static int selectionQuery(VTermSelectionMask mask, void* user) {
    return static_cast<TerminalGrid*>(user)->onSelectionQuery(static_cast<int>(mask));
  }
  static int osc(int command, VTermStringFragment frag, void* user) {
    return static_cast<TerminalGrid*>(user)->onOSC(command, &frag);
  }
};

// OSC sequences libvterm doesn't handle itself come here: shell integration (133).
static const VTermStateFallbacks kFallbacks = {
  nullptr,  // control
  nullptr,  // csi
  GridTrampolines::osc,
  nullptr,  // dcs
  nullptr,  // apc
  nullptr,  // pm
  nullptr,  // sos
};

static const VTermSelectionCallbacks kSelectionCallbacks = {
  GridTrampolines::selectionSet,
  GridTrampolines::selectionQuery,
};

static const VTermScreenCallbacks kScreenCallbacks = {
  GridTrampolines::damage,
  GridTrampolines::moverect,
  GridTrampolines::movecursor,
  GridTrampolines::settermprop,
  GridTrampolines::bell,
  GridTrampolines::resize,
  GridTrampolines::sb_pushline,
  GridTrampolines::sb_popline,
  GridTrampolines::sb_clear,
};

TerminalGrid::TerminalGrid(std::size_t columns, std::size_t rows)
    : columns_(std::max(columns, kMinimumTerminalColumns)),
      rows_(std::max<std::size_t>(rows, 1)) {
  screen_.assign(rows_, std::vector<TerminalCell>(columns_, makeBlankCell()));
  visibleLines_.assign(rows_, std::string(columns_, ' '));
  dirtyRows_.assign(rows_, true);
  fullRedrawPending_ = true;
  initVTerm();
  rebuildVisibleCells();
}

TerminalGrid::~TerminalGrid() {
  destroyVTerm();
}

void TerminalGrid::initVTerm() {
  VTerm* vt = vterm_new(static_cast<int>(rows_), static_cast<int>(columns_));
  vterm_set_utf8(vt, 1);

  VTermScreen* screen = vterm_obtain_screen(vt);
  vterm_screen_enable_altscreen(screen, 1);
  vterm_screen_set_callbacks(screen, &kScreenCallbacks, this);
  vterm_screen_set_damage_merge(screen, VTERM_DAMAGE_ROW);
  vterm_screen_reset(screen, 1);

  VTermState* state = vterm_obtain_state(vt);
  VTermColor fg;
  VTermColor bg;
  vterm_color_indexed(&fg, 7);
  fg.type |= VTERM_COLOR_DEFAULT_FG;
  vterm_color_indexed(&bg, 0);
  bg.type |= VTERM_COLOR_DEFAULT_BG;
  vterm_state_set_default_colors(state, &fg, &bg);

  vterm_output_set_callback(vt, GridTrampolines::output, this);

  clipboardBuffer_.assign(64 * 1024, 0);
  vterm_state_set_selection_callbacks(state, &kSelectionCallbacks, this,
                                      clipboardBuffer_.data(), clipboardBuffer_.size());
  vterm_screen_set_unrecognised_fallbacks(screen, &kFallbacks, this);

  vt_ = vt;
  screenPtr_ = screen;
}

void TerminalGrid::destroyVTerm() {
  if (vt_ != nullptr) {
    vterm_free(static_cast<VTerm*>(vt_));
    vt_ = nullptr;
    screenPtr_ = nullptr;
  }
}

void TerminalGrid::setScrollbackLimit(std::size_t limit) {
  scrollbackLimit_ = limit;
  while (scrollback_.size() > scrollbackLimit_) {
    scrollback_.pop_front();
    scrollbackWraps_.pop_front();
    ++lineBase_;
  }
  dropMarksBefore(lineBase_);
  if (viewportOffset_ > scrollback_.size()) {
    viewportOffset_ = scrollback_.size();
  }
}

void TerminalGrid::setOutputCallback(OutputCallback callback) {
  outputCallback_ = std::move(callback);
}

void TerminalGrid::setTitleCallback(TitleCallback callback) {
  titleCallback_ = std::move(callback);
}

void TerminalGrid::setBellCallback(BellCallback callback) {
  bellCallback_ = std::move(callback);
}

void TerminalGrid::setClipboardWriteCallback(ClipboardWriteCallback callback) {
  clipboardWriteCallback_ = std::move(callback);
}

void TerminalGrid::setClipboardQueryCallback(ClipboardQueryCallback callback) {
  clipboardQueryCallback_ = std::move(callback);
}

static void resetMarginsAndMoveTo(VTerm* vt, int row, int column) {
  std::string reset = "#@[r@[s@[?69l@[" + std::to_string(row + 1) + ";" + std::to_string(column + 1) + "H";
  std::replace(reset.begin(), reset.end(), '@', static_cast<char>(0x1b));
  reset[0] = 0x18;  // CAN: out of a sequence the last write ended inside
  vterm_input_write(vt, reset.data(), reset.size());
}

void TerminalGrid::resize(std::size_t columns, std::size_t rows) {
  if (vt_ == nullptr) {
    return;
  }
  std::size_t newCols = std::min(std::max(columns, kMinimumTerminalColumns), kMaximumTerminalColumns);
  std::size_t newRows = std::min(std::max<std::size_t>(rows, 1), kMaximumTerminalRows);
  if (newCols == columns_ && newRows == rows_) {
    return;
  }
  ++screenGeneration_;
  if (!usingAlternateScreen_) {
    rewrap(captureMainScreen(), newCols, newRows);
    return;
  }
  // Under a full-screen program, the main screen's text and the scrollback wait for it to leave (writeToVTerm).
  const bool keepsCovered = hasCovered_;
  if (newRows < rows_ || newCols < columns_) {
    // Scroll margins don't survive a smaller screen (xterm's don't either). Setting them homes the cursor, so put it
    // back; with no margins the address is absolute, origin mode or not.
    VTermPos cursor;
    vterm_state_get_cursorpos(vterm_obtain_state(static_cast<VTerm*>(vt_)), &cursor);
    resetMarginsAndMoveTo(static_cast<VTerm*>(vt_), cursor.row, cursor.col);
    faint_.sideMargins = false;
  }
  coveredResized_ = coveredResized_ || keepsCovered;
  rebuilding_ = keepsCovered;
  vterm_set_size(static_cast<VTerm*>(vt_), static_cast<int>(newRows), static_cast<int>(newCols));
  rebuilding_ = false;
  columns_ = newCols;
  rows_ = newRows;
  dirtyRows_.assign(rows_, true);
  syncCursor();
  markAllDirty();
  rebuildVisibleCells();
}

// The SGR sequence for the colours and attributes libvterm is writing with.
std::string TerminalGrid::penAsSGR() const {
  VTermState* state = vterm_obtain_state(static_cast<VTerm*>(vt_));
  VTermValue value;
  std::string sgr = "\033[0";
  const std::pair<VTermAttr, const char*> flags[] = {
    { VTERM_ATTR_BOLD, ";1" },    { VTERM_ATTR_ITALIC, ";3" },  { VTERM_ATTR_BLINK, ";5" },
    { VTERM_ATTR_REVERSE, ";7" }, { VTERM_ATTR_CONCEAL, ";8" }, { VTERM_ATTR_STRIKE, ";9" },
  };
  for (const auto& flag : flags) {
    if (vterm_state_get_penattr(state, flag.first, &value) && value.boolean) sgr += flag.second;
  }
  if (vterm_state_get_penattr(state, VTERM_ATTR_UNDERLINE, &value) && value.number) {
    sgr += ";4:" + std::to_string(value.number);
  }
  if (vterm_state_get_penattr(state, VTERM_ATTR_FONT, &value) && value.number) sgr += ";" + std::to_string(10 + value.number);
  if (vterm_state_get_penattr(state, VTERM_ATTR_BASELINE, &value) && value.number) {
    sgr += value.number == VTERM_BASELINE_RAISE ? ";73" : ";74";
  }
  auto color = [&](const char* code, bool isDefault) {
    if (isDefault) return;
    const VTermColor& c = value.color;
    sgr += code;
    if (VTERM_COLOR_IS_INDEXED(&c)) {
      sgr += ";5;" + std::to_string(c.indexed.idx);
    } else {
      sgr += ";2;" + std::to_string(c.rgb.red) + ";" + std::to_string(c.rgb.green) + ";" + std::to_string(c.rgb.blue);
    }
  };
  if (vterm_state_get_penattr(state, VTERM_ATTR_FOREGROUND, &value)) {
    color(";38", VTERM_COLOR_IS_DEFAULT_FG(&value.color));
  }
  if (vterm_state_get_penattr(state, VTERM_ATTR_BACKGROUND, &value)) {
    color(";48", VTERM_COLOR_IS_DEFAULT_BG(&value.color));
  }
  return sgr + "m";
}

// libvterm keeps the saved cursor (ESC 7) to itself, with the colours and cursor style saved along with it. These two
// reach it the way a program does, then put the live colours and style back. The first leaves the cursor moved.
void TerminalGrid::loadSavedCursor(int* row, int* column) {
  storeSavedCursor(-1, -1, -1, -1);
  VTermPos saved;
  vterm_state_get_cursorpos(vterm_obtain_state(static_cast<VTerm*>(vt_)), &saved);
  *row = saved.row;
  *column = saved.col;
}

void TerminalGrid::storeSavedCursor(int row, int column, int liveRow, int liveColumn) {
  VTerm* vt = static_cast<VTerm*>(vt_);
  VTermState* state = vterm_obtain_state(vt);
  auto send = [&](const std::string& bytes) { vterm_input_write(vt, bytes.data(), bytes.size()); };
  auto moveTo = [&](int r, int c) { send("\033[" + std::to_string(r + 1) + ";" + std::to_string(c + 1) + "H"); };
  const std::string pen = penAsSGR();
  VTermValue visible, blinks, shape;
  visible.boolean = cursorVisible_;
  blinks.boolean = cursorBlinks_;
  shape.number = static_cast<int>(cursorShape_);
  send("\x18\033" "8");  // CAN: out of a sequence the last write ended inside
  if (row >= 0) {
    moveTo(row, column);
    send("\033" "7");
  }
  send(pen);
  vterm_state_set_termprop(state, VTERM_PROP_CURSORVISIBLE, &visible);
  vterm_state_set_termprop(state, VTERM_PROP_CURSORBLINK, &blinks);
  vterm_state_set_termprop(state, VTERM_PROP_CURSORSHAPE, &shape);
  if (liveRow >= 0) moveTo(liveRow, liveColumn);
}

// How many cells of a screen row the row below continues, or 0 if it doesn't: libvterm's flag for the row below (at
// continuationRow), and text up to the right margin. A double-width character that didn't fit leaves the last cell blank.
std::size_t TerminalGrid::wrapWidthOfRow(int row, int continuationRow) const {
  VTerm* vt = static_cast<VTerm*>(vt_);
  int rows = 0, columns = 0;
  vterm_get_size(vt, &rows, &columns);
  if (row + 1 >= rows && continuationRow != row) return 0;
  if (!vterm_state_get_lineinfo(vterm_obtain_state(vt), continuationRow)->continuation) return 0;
  VTermScreen* screen = static_cast<VTermScreen*>(screenPtr_);
  VTermScreenCell cell;
  std::memset(&cell, 0, sizeof(cell));
  VTermPos last = { row, columns - 1 };
  vterm_screen_get_cell(screen, last, &cell);
  // A console (ConPTY) writes that blank as a space.
  const bool text = cell.chars[0] != 0, padding = !growsIntoScrollback_ && cell.chars[0] == ' ' && cell.chars[1] == 0;
  if (text && !padding) return static_cast<std::size_t>(columns);
  if (row + 1 < rows) {
    std::memset(&cell, 0, sizeof(cell));
    VTermPos next = { row + 1, 0 };
    vterm_screen_get_cell(screen, next, &cell);
    if (cell.width == 2) return static_cast<std::size_t>(columns - 1);
  }
  return text ? static_cast<std::size_t>(columns) : 0;
}

TerminalGrid::MainScreen TerminalGrid::captureMainScreen() const {
  VTermState* state = vterm_obtain_state(static_cast<VTerm*>(vt_));
  MainScreen main;
  main.rows = screen_;
  main.wraps.assign(rows_, 0);
  for (std::size_t r = 0; r < rows_; ++r) {
    main.rows[r].resize(columns_, makeBlankCell());
    for (std::size_t c = 0; c < columns_; ++c) {
      TerminalCell& cell = main.rows[r][c];
      VTermScreenCell raw;
      std::memset(&raw, 0, sizeof(raw));
      VTermPos pos = { static_cast<int>(r), static_cast<int>(c) };
      vterm_screen_get_cell(static_cast<VTermScreen*>(screenPtr_), pos, &raw);
      if (raw.chars[0] == 0 && !cell.continuation) cell.text.clear();
    }
    if (r + 1 < rows_) main.wraps[r] = wrapWidthOfRow(static_cast<int>(r), static_cast<int>(r + 1));
  }
  main.continuesScrollback = vterm_state_get_lineinfo(state, 0)->continuation != 0;
  VTermPos cursor;
  vterm_state_get_cursorpos(state, &cursor);
  main.cursorRow = std::min<std::size_t>(std::max(0, cursor.row), rows_ - 1);
  main.cursorColumn = std::min<std::size_t>(std::max(0, cursor.col), columns_ - 1);
  // On text in the last column, it's taken as waiting to wrap (see closeHyperlink): it belongs after that character.
  if (main.cursorColumn + 1 == columns_ && !main.rows[main.cursorRow][main.cursorColumn].text.empty()) ++main.cursorColumn;
  return main;
}

// A new size for the main screen, losing no text: the lines on it are wrapped again at the new width. What no longer
// fits goes to the scrollback, and comes back when there's room. libvterm's own reflow stays off; it gets the new
// screen through its scrollback callbacks, as the lines to bring back when an empty one-row screen grows.
//
// A console (ConPTY) wraps its own screen the same way and then sends it, but never the rows that no longer fit at the
// top: they're kept here. It knows nothing of the scrollback, so nothing comes back from there, and a line that starts
// there is wrapped from its first row on the screen.
//
// Lines are numbered here as in findText, from lineBase_.
void TerminalGrid::rewrap(MainScreen main, std::size_t newColumns, std::size_t newRows) {
  VTerm* vt = static_cast<VTerm*>(vt_);
  VTermState* state = vterm_obtain_state(vt);
  const TerminalAttributes plain;
  const std::size_t oldRows = main.rows.size(), held = scrollback_.size();
  const std::vector<std::size_t>& wraps = main.wraps;
  const std::size_t cursorRow = main.cursorRow;
  std::size_t cursorColumn = main.cursorColumn;
  screen_ = main.rows;  // what links are checked against
  const std::vector<std::vector<TerminalCell>>& rows = main.rows;
  std::size_t used = cursorRow + 1;
  for (std::size_t r = used; r < oldRows; ++r) {
    for (const TerminalCell& cell : rows[r]) {
      if (cell.continuation || !cell.text.empty() || cell.attributes != plain) used = r + 1;
    }
  }

  struct Line {
    std::size_t first = 0;             // its first row's number, before
    std::vector<std::size_t> starts;   // where each of those rows starts in cells
    std::vector<TerminalCell> cells;
    std::vector<std::size_t> breaks;   // where each new row starts in cells
    std::size_t firstNew = 0;          // its first new row, counted from the first line's
  };
  auto buildLine = [&](std::size_t first, std::size_t end) {
    Line line;
    line.first = first;
    for (std::size_t n = first; n < end; ++n) {
      line.starts.push_back(line.cells.size());
      std::vector<TerminalCell> cells = n < held ? scrollback_[n] : rows[n - held];
      std::size_t wrap = n < held ? scrollbackWraps_[n] : wraps[n - held];
      if (n + 1 < end) cells.resize(wrap, makeBlankCell());
      line.cells.insert(line.cells.end(), cells.begin(), cells.end());
    }
    std::size_t textEnd = 0, plainEnd = 0;
    for (std::size_t c = 0; c < line.cells.size(); ++c) {
      const TerminalCell& cell = line.cells[c];
      if (cell.continuation || (!cell.text.empty() && cell.text != " ")) textEnd = c + 1;
      if (cell.attributes != plain) plainEnd = c + 1;
    }
    std::size_t length = textEnd;
    const std::size_t cursorLine = held + cursorRow;
    std::size_t cursorOffset = 0;
    bool hasCursor = cursorLine >= first && cursorLine < end;
    if (hasCursor) {
      cursorOffset = line.starts[cursorLine - first] + cursorColumn;
      length = std::max(length, cursorOffset);
    }
    TerminalCell unwritten = makeBlankCell();
    unwritten.text.clear();
    line.cells.resize(std::max(line.cells.size(), length), unwritten);
    std::size_t start = 0;
    for (;;) {
      line.breaks.push_back(start);
      std::size_t next = std::min(start + newColumns, length);
      if (next < length && line.cells[next].continuation && next > start + 1) --next;
      // The cursor after a full last row goes to the start of one more.
      if (next >= length && !(hasCursor && cursorOffset == length && next - start == newColumns)) break;
      start = next;
    }
    // Coloured blanks after the text are kept as far as its last row goes; they don't make rows of their own.
    line.cells.resize(std::max(length, std::min(plainEnd, start + newColumns)), unwritten);
    return line;
  };

  // The first line may start in the scrollback.
  std::size_t first = held;
  if (growsIntoScrollback_ && held > 0 && scrollbackWraps_[held - 1] != 0 && main.continuesScrollback) {
    --first;
    while (first > 0 && scrollbackWraps_[first - 1] != 0) --first;
  }
  std::deque<Line> lines;
  std::size_t total = 0;
  for (std::size_t n = first; n < held + used;) {
    std::size_t end = n + 1;
    while (end < held + used && (end - 1 < held ? scrollbackWraps_[end - 1] : wraps[end - 1 - held]) != 0) ++end;
    lines.push_back(buildLine(n, end));
    total += lines.back().breaks.size();
    n = end;
  }
  // How many rows to show: a full screen stays full; one with room at the bottom keeps its top, and takes lines back
  // only as it grows taller.
  std::size_t show = newRows;
  if (used < oldRows) {
    const Line& top = lines.front();
    std::size_t offset = top.starts[held - top.first], above = 0;
    while (above + 1 < top.breaks.size() && top.breaks[above + 1] <= offset) ++above;
    show = std::min(newRows, total - above + (newRows > oldRows ? newRows - oldRows : 0));
  }
  while (growsIntoScrollback_ && total < show && first > 0) {
    std::size_t end = first--;
    while (first > 0 && scrollbackWraps_[first - 1] != 0) --first;
    lines.push_front(buildLine(first, end));
    total += lines.front().breaks.size();
  }
  std::size_t row = 0;
  for (Line& line : lines) {
    line.firstNew = row;
    row += line.breaks.size();
  }
  const std::size_t overflow = total > show ? total - show : 0;

  // Where a position goes. An end (one past the last cell) stays on the row of the cell before it.
  auto moved = [&](std::uint64_t& id, std::size_t& column, bool isEnd) {
    if (id < lineBase_ + first) return;
    std::size_t n = static_cast<std::size_t>(id - lineBase_);
    if (n >= held + used) {
      id = lineBase_ + first + total + (n - held - used);
      column = std::min(column, newColumns);
      return;
    }
    std::size_t i = lines.size() - 1;
    while (i > 0 && lines[i].first > n) --i;
    const Line& line = lines[i];
    std::size_t offset = line.starts[n - line.first] + column;
    std::size_t at = isEnd && offset > 0 ? offset - 1 : offset, r = line.breaks.size() - 1;
    while (r > 0 && line.breaks[r] > at) --r;
    id = lineBase_ + first + line.firstNew + r;
    column = std::min(offset - line.breaks[r], newColumns);
  };
  std::uint64_t cursorId = lineBase_ + held + cursorRow;
  moved(cursorId, cursorColumn, false);
  // The saved cursor (ESC 7) goes with the text too. Never saved looks the same as saved at the top left: that stays,
  // unless it was an earlier resize that put it there.
  int savedRow = 0, savedColumn = 0;
  loadSavedCursor(&savedRow, &savedColumn);
  const bool movedBefore = movedSave_.known && savedRow == movedSave_.row && savedColumn == movedSave_.column;
  const bool movesSaved = savedRow > 0 || savedColumn > 0 || movedBefore || main.savedIsCursor;
  std::uint64_t savedId = lineBase_ + held + std::min<std::size_t>(std::max(0, savedRow), oldRows - 1);
  std::size_t savedAt = static_cast<std::size_t>(std::max(0, savedColumn));
  if (main.savedIsCursor) {
    savedId = lineBase_ + held + cursorRow;
    savedAt = main.cursorColumn;
  } else if (movedBefore && movedSave_.lineId < lineBase_ + held) {
    savedId = movedSave_.lineId;
    savedAt = movedSave_.lineColumn;
  }
  moved(savedId, savedAt, false);
  std::uint64_t topId = lineBase_ + held - viewportOffset_;
  std::size_t topColumn = 0;
  const bool scrolledBack = viewportOffset_ > 0;
  moved(topId, topColumn, false);
  for (ShellMark& mark : marks_) moved(mark.lineId, mark.column, false);
  std::vector<bool> linkHeld;
  for (Hyperlink& link : links_) {
    linkHeld.push_back(!link.alternate && link.toId >= lineBase_ + first && link.fromId >= lineBase_ &&
                       textBetween(link.fromId, link.fromColumn, link.toId, link.toColumn) == link.text);
    if (link.alternate) continue;
    moved(link.fromId, link.fromColumn, false);
    moved(link.toId, link.toColumn, true);
  }
  if (linkOpen_) moved(openLink_.fromId, openLink_.fromColumn, false);

  // The new rows: the first ones to the scrollback, the rest to the screen.
  scrollback_.resize(first);
  scrollbackWraps_.resize(first);
  const std::uint64_t screenId = lineBase_ + first + overflow;
  std::vector<bool> continues(newRows, false);
  refill_.clear();
  row = 0;
  for (const Line& line : lines) {
    for (std::size_t b = 0; b < line.breaks.size(); ++b, ++row) {
      bool last = b + 1 == line.breaks.size();
      std::size_t end = last ? line.cells.size() : line.breaks[b + 1];
      std::vector<TerminalCell> cells(line.cells.begin() + line.breaks[b], line.cells.begin() + end);
      if (row >= overflow) {
        continues[row - overflow] = b > 0 || (!growsIntoScrollback_ && row == 0 && main.continuesScrollback);
        refill_.push_back(std::move(cells));
      } else {
        for (TerminalCell& cell : cells) {
          if (cell.text.empty()) cell.text = " ";
        }
        appendScrollback(std::move(cells), last ? 0 : end - line.breaks[b]);
      }
    }
  }
  refill_.resize(newRows);

  // An empty row below the screen, then only that row, then the new screen above it, then without it.
  rebuilding_ = true;
  std::vector<std::vector<TerminalCell>> screen;
  screen.swap(refill_);  // nothing to bring back until the old screen is gone
  int vtRows = 0, vtColumns = 0;
  vterm_get_size(vt, &vtRows, &vtColumns);
  vterm_set_size(vt, vtRows + 1, vtColumns);
  resetMarginsAndMoveTo(vt, vtRows, 0);
  faint_.sideMargins = false;
  vterm_set_size(vt, 1, vtColumns);
  // The width first: growing both ways at once, libvterm takes only the old width of each line it brings back.
  vterm_set_size(vt, 1, static_cast<int>(newColumns));
  refill_.swap(screen);
  vterm_set_size(vt, static_cast<int>(newRows + 1), static_cast<int>(newColumns));
  refill_.clear();
  // A cursor whose own row no longer fits (rows below it do) goes to the top.
  int newCursorRow = cursorId > screenId ? static_cast<int>(std::min<std::uint64_t>(cursorId - screenId, newRows - 1)) : 0;
  resetMarginsAndMoveTo(vt, newCursorRow, static_cast<int>(std::min(cursorColumn, newColumns - 1)));
  vterm_set_size(vt, static_cast<int>(newRows), static_cast<int>(newColumns));
  movedSave_.known = movesSaved;
  if (movesSaved) {
    savedRow = savedId > screenId ? static_cast<int>(std::min<std::uint64_t>(savedId - screenId, newRows - 1)) : 0;
    savedColumn = static_cast<int>(std::min(savedAt, newColumns - 1));
    storeSavedCursor(savedRow, savedColumn, newCursorRow, static_cast<int>(std::min(cursorColumn, newColumns - 1)));
    movedSave_.lineId = savedId;
    movedSave_.lineColumn = savedAt;
    movedSave_.row = savedRow;
    movedSave_.column = savedColumn;
  }
  rebuilding_ = false;
  // libvterm has no call to set a row's flag, only this pointer into its own (writable) array.
  for (std::size_t r = 0; r < newRows; ++r) {
    const_cast<VTermLineInfo*>(vterm_state_get_lineinfo(state, static_cast<int>(r)))->continuation = continues[r];
  }

  columns_ = newColumns;
  rows_ = newRows;
  dirtyRows_.assign(rows_, true);
  syncCursor();
  std::size_t offset = 0;
  if (scrolledBack && topId < lineBase_ + scrollback_.size()) {
    offset = static_cast<std::size_t>(lineBase_ + scrollback_.size() - std::max(topId, lineBase_));
  }
  setViewportOffset(offset);
  rebuildVisibleCells();
  const std::size_t dropped = linkHeld.size() - links_.size();  // from the front, with their scrollback lines
  for (std::size_t i = 0; i < links_.size(); ++i) {
    Hyperlink& link = links_[i];
    if (linkHeld[i + dropped]) link.text = textBetween(link.fromId, link.fromColumn, link.toId, link.toColumn);
  }
}

// libvterm doesn't report every move (one it corrects on the way to where the cursor already was): where it is now.
void TerminalGrid::syncCursor() {
  VTermPos cursor;
  vterm_state_get_cursorpos(vterm_obtain_state(static_cast<VTerm*>(vt_)), &cursor);
  std::size_t row = std::min<std::size_t>((std::size_t)std::max(0, cursor.row), rows_ - 1);
  std::size_t column = std::min<std::size_t>((std::size_t)std::max(0, cursor.col), columns_ - 1);
  if (row != cursorRow_ || column != cursorCol_) {
    markRowDirty(static_cast<int>(cursorRow_));
    cursorRow_ = row;
    cursorCol_ = column;
    markRowDirty(static_cast<int>(cursorRow_));
  }
}

std::string FaintRewriter::rewriteParameters(const std::string& parameters) {
  std::vector<std::string> tokens;
  std::size_t start = 0;
  for (;;) {
    std::size_t semi = parameters.find(';', start);
    tokens.push_back(parameters.substr(start, semi == std::string::npos ? std::string::npos : semi - start));
    if (semi == std::string::npos) break;
    start = semi + 1;
  }
  std::string out;
  bool first = true;
  auto emit = [&](const std::string& token) {
    if (!first) out += ';';
    out += token;
    first = false;
  };
  for (std::size_t i = 0; i < tokens.size(); ++i) {
    const std::string& t = tokens[i];
    if (t == "38" || t == "48" || t == "58") {
      emit(t);
      if (i + 1 < tokens.size() && tokens[i + 1] == "5") {
        for (std::size_t k = 1; k <= 2 && i + 1 < tokens.size(); ++k) emit(tokens[++i]);
      } else if (i + 1 < tokens.size() && tokens[i + 1] == "2") {
        for (std::size_t k = 1; k <= 4 && i + 1 < tokens.size(); ++k) emit(tokens[++i]);
      }
      continue;
    }
    if (t == "2") { emit("11"); continue; }
    if (t == "22") { emit("22"); emit("10"); continue; }
    emit(t);
  }
  return out;
}

// The most parameters in one control sequence; each number is at most five digits.
static constexpr std::size_t kMaximumParameters = 14;

static std::string boundedParameters(const std::string& parameters) {
  std::string out;
  std::string number;
  auto flush = [&] {
    std::size_t first = number.find_first_not_of('0');
    if (first == std::string::npos) first = number.empty() ? 0 : number.size() - 1;
    out += number.size() - first > 5 ? std::string("99999") : number.substr(first);
    number.clear();
  };
  for (char c : parameters) {
    if (c == ';' || c == ':') {
      flush();
      out += c;
    } else {
      number += c;
    }
  }
  flush();
  return out;
}

// The first parameters, at most the maximum.
static std::string firstParameters(const std::string& parameters) {
  std::size_t count = 1;
  for (std::size_t i = 0; i < parameters.size(); ++i) {
    if ((parameters[i] == ';' || parameters[i] == ':') && ++count > kMaximumParameters) return parameters.substr(0, i);
  }
  return parameters;
}

// An SGR of any length, as one or more short enough, a colour's parameters kept together.
static void appendSGR(std::string& out, const std::string& parameters) {
  std::vector<std::string> tokens;
  for (std::size_t start = 0;;) {
    std::size_t semi = parameters.find(';', start);
    tokens.push_back(parameters.substr(start, semi == std::string::npos ? std::string::npos : semi - start));
    if (semi == std::string::npos) break;
    start = semi + 1;
  }
  std::string current;
  std::size_t count = 0;
  for (std::size_t i = 0; i < tokens.size();) {
    std::size_t end = i + 1;
    if ((tokens[i] == "38" || tokens[i] == "48" || tokens[i] == "58") && end < tokens.size()) {
      std::size_t more = tokens[end] == "5" ? 2 : tokens[end] == "2" ? 4 : 0;
      end = std::min(tokens.size(), end + more);
    }
    std::string group;
    std::size_t size = 0;
    for (; i < end; ++i) {
      if (size > 0) group += ';';
      group += tokens[i];
      size += 1 + (std::size_t)std::count(tokens[i].begin(), tokens[i].end(), ':');
    }
    if (size > kMaximumParameters) continue;  // nothing means this
    if (count > 0 && count + size > kMaximumParameters) {
      out += "\x1b[" + current + "m";
      current.clear();
      count = 0;
    }
    if (count > 0) current += ';';
    current += group;
    count += size;
  }
  if (count > 0) out += "\x1b[" + current + "m";
}

// DECRC, then a CSI that does nothing (a private mode there isn't).
static void appendRestoreCursor(std::string& out) {
  out += "\x1b" "8\x1b[?99999l";
}

void FaintRewriter::finishCSI(std::string& out, char final) {
  std::size_t leader = pending_.find_first_not_of("<=>?");
  if (leader == std::string::npos) leader = pending_.size();
  std::size_t end = pending_.find_first_not_of("0123456789:;", leader);
  if (end == std::string::npos) end = pending_.size();
  for (std::size_t i = end; i < pending_.size(); ++i) {
    if (pending_[i] > 0x2f) return;  // malformed: not a sequence
  }
  bool plain = leader == 0 && end == pending_.size();
  std::string parameters = boundedParameters(pending_.substr(leader, end - leader));
  if (final == 'm' && plain) {
    appendSGR(out, rewriteParameters(parameters));
    return;
  }
  // REP, the last character again: written out here, at most a row of it, and not passed on.
  if (final == 'b' && plain) {
    std::size_t count = std::max(1, std::atoi(parameters.c_str()));
    if (repeatable_ != 0) out.append(std::min(count, maximumRepeat), repeatable_);
    return;
  }
  // As xterm: without the mode CSI s saves the cursor, where ESC 7 does, and with parameters it's nothing.
  if (final == 's' && plain && !sideMargins) {
    if (pending_.empty()) out += "\x1b" "7";
    return;
  }
  if (final == 'u' && pending_.empty()) {
    appendRestoreCursor(out);
    return;
  }
  if ((final == 'h' || final == 'l') && leader == 1 && pending_[0] == '?' && end == pending_.size()) {
    const std::string modes = ";" + firstParameters(parameters) + ";";
    if (modes.find(";69;") != std::string::npos) sideMargins = final == 'h';
  }
  if (final == 'p' && pending_ == "!") sideMargins = false;
  out += "\x1b[" + pending_.substr(0, std::min<std::size_t>(leader, 4)) + firstParameters(parameters) +
         pending_.substr(end, 4) + final;
}

std::string FaintRewriter::rewrite(const char* bytes, std::size_t length) {
  std::string out;
  out.reserve(length + 8);
  for (std::size_t i = 0; i < length; ++i) {
    unsigned char c = static_cast<unsigned char>(bytes[i]);
    if (c == 0 || c == 0x7f) continue;  // they do nothing
    if (c == 0x1b) {  // starts a sequence, and ends one that wasn't finished
      state_ = State::Escape;
      pending_.clear();
      continue;
    }
    if (state_ == State::Ground) {
      out += static_cast<char>(c);
      repeatable_ = c >= 0x20 && c < 0x7f ? static_cast<char>(c) : 0;
      continue;
    }
    if (c == 0x18 || c == 0x1a || c >= 0x80) {  // CAN, SUB, or no part of a sequence: it's over, and does nothing
      out += static_cast<char>(c);
      repeatable_ = 0;
      state_ = State::Ground;
    } else if (c < 0x20) {  // a control inside a sequence acts at once, and the sequence goes on
      out += static_cast<char>(c);
    } else if (state_ == State::Csi) {
      if (c < 0x40) {
        if (pending_.size() < 1024) pending_ += static_cast<char>(c);
      } else {
        finishCSI(out, static_cast<char>(c));
        repeatable_ = 0;
        state_ = State::Ground;
      }
    } else if (c < 0x30) {
      if (pending_.size() < 4) pending_ += static_cast<char>(c);
    } else if (c == '[' && pending_.empty()) {
      state_ = State::Csi;
    } else {
      // Not the double-size lines (ESC # 3 to 6), which the view doesn't draw.
      if (c == '8' && pending_.empty()) {
        appendRestoreCursor(out);
      } else if (!(pending_ == "#" && c >= '3' && c <= '6')) {
        out += '\x1b';
        out += pending_;
        out += static_cast<char>(c);
      }
      if (c == 'c' && pending_.empty()) {
        sideMargins = false;
        ++resets;
      }
      repeatable_ = 0;
      state_ = State::Ground;
    }
  }
  return out;
}

// Makes text valid UTF-8: U+FFFD for what isn't, and no C1 controls (U+0080 to U+009F). Returns what's left at the end of a character whose rest hasn't come, and takes it off the text.
static std::string makeValidUTF8(std::string& text) {
  std::size_t at = 0;
  while (at < text.size() && static_cast<unsigned char>(text[at]) < 0x80) ++at;
  if (at == text.size()) return std::string();
  std::string out = text.substr(0, at);
  out.reserve(text.size() + 8);
  std::string partial;
  while (at < text.size()) {
    unsigned char c = static_cast<unsigned char>(text[at]);
    if (c < 0x80) {
      out += static_cast<char>(c);
      ++at;
      continue;
    }
    std::size_t size = c >= 0xc2 && c <= 0xdf ? 2 : c >= 0xe0 && c <= 0xef ? 3 : c >= 0xf0 && c <= 0xf4 ? 4 : 0;
    std::size_t have = size > 0 ? 1 : 0;
    while (have > 0 && have < size && at + have < text.size()) {
      unsigned char next = static_cast<unsigned char>(text[at + have]);
      unsigned char low = have > 1 ? 0x80 : c == 0xe0 ? 0xa0 : c == 0xf0 ? 0x90 : 0x80;
      unsigned char high = have > 1 ? 0xbf : c == 0xed ? 0x9f : c == 0xf4 ? 0x8f : 0xbf;
      if (next < low || next > high) break;
      ++have;
    }
    if (size > 0 && have == size) {
      if (!(c == 0xc2 && static_cast<unsigned char>(text[at + 1]) < 0xa0)) out.append(text, at, size);
      at += size;
    } else if (size > 0 && at + have == text.size()) {
      partial = text.substr(at);
      break;
    } else {
      out += "\xef\xbf\xbd";
      at += std::max<std::size_t>(have, 1);
    }
  }
  text.swap(out);
  return partial;
}

void TerminalGrid::ingest(const char* bytes, std::size_t length) {
  if (length == 0 || vt_ == nullptr) {
    return;
  }
  for (std::size_t i = 0; i < length; ++i) {
    if (static_cast<unsigned char>(bytes[i]) >= 0x80) {
      hasUnicode_ = true;
      break;
    }
  }
  snoopPrivateModes(bytes, length);
  faint_.maximumRepeat = columns_;
  std::string rewritten = faint_.rewrite(bytes, length);
  // A character cut by the end of the write waits for the rest: libvterm would draw its pieces as U+FFFD.
  if (!partialCharacter_.empty()) {
    rewritten.insert(0, partialCharacter_);
    partialCharacter_.clear();
  }
  partialCharacter_ = makeValidUTF8(rewritten);
  writeToVTerm(rewritten);
  vterm_screen_flush_damage(static_cast<VTermScreen*>(screenPtr_));
  syncCursor();
  rebuildDirtyVisibleCells();
  readPendingLinks();
  // Commands that finished in this write, now that the screen's text is up to date.
  if (!finishedPending_.empty()) {
    std::vector<ShellMark> finished;
    finished.swap(finishedPending_);
    for (const ShellMark& done : finished) {
      for (std::size_t i = marks_.size(); i-- > 0;) {
        const ShellMark& mark = marks_[i];
        if (mark.kind == 'D' && mark.lineId == done.lineId && mark.column == done.column) {
          ShellCommand command;
          if (commandFinishedCallback_ && buildCommand(i, &command)) commandFinishedCallback_(command);
          break;
        }
      }
    }
  }
}

// Links closed in this write keep the text they cover, now that the screen holds it.
void TerminalGrid::readPendingLinks() {
  for (std::size_t i = links_.size(); i-- > 0 && links_[i].pending;) {
    Hyperlink& link = links_[i];
    link.text = textBetween(link.fromId, link.fromColumn, link.toId, link.toColumn);
    link.pending = false;
  }
}

// Writes input, stopping at each switch to or from the alternate screen: to keep the main screen's text before a
// full-screen program covers it, and to wrap it at the new width if the size changed by the time the program leaves.
void TerminalGrid::writeToVTerm(const std::string& bytes) {
  VTerm* vt = static_cast<VTerm*>(vt_);
  std::size_t written = 0;
  auto writeTo = [&](std::size_t end) {
    if (end > written) vterm_input_write(vt, bytes.data() + written, end - written);
    written = end;
  };
  for (std::size_t at = 0; (at = bytes.find("\033[?", at)) != std::string::npos;) {
    std::size_t end = bytes.find_first_not_of("0123456789;", at + 3);
    if (end == std::string::npos) break;
    const std::string modes = bytes.substr(at + 3, end - at - 3);
    const std::size_t start = at;
    at = end;
    if ((bytes[end] != 'h' && bytes[end] != 'l') || (modes.find("47") == std::string::npos && modes.find("1049") == std::string::npos)) {
      continue;
    }
    const bool before = usingAlternateScreen_;
    if (!before) {
      writeTo(start);
      vterm_screen_flush_damage(static_cast<VTermScreen*>(screenPtr_));
      rebuildVisibleCells();
      readPendingLinks();
      covered_ = captureMainScreen();
      covered_.savedIsCursor = modes.find("1049") != std::string::npos;
    }
    writeTo(end + 1);
    if (!before && usingAlternateScreen_) {
      hasCovered_ = true;
      coveredResized_ = false;
    } else if (before && !usingAlternateScreen_ && hasCovered_) {
      hasCovered_ = false;
      if (coveredResized_) rewrap(std::move(covered_), columns_, rows_);
    }
    if (!hasCovered_) covered_ = MainScreen();
  }
  writeTo(bytes.size());
  if (hasCovered_ && !usingAlternateScreen_) {  // left some other way (a reset, which clears the screen)
    hasCovered_ = false;
    covered_ = MainScreen();
  }
}

void TerminalGrid::snoopPrivateModes(const char* bytes, std::size_t length) {
  auto applyParam = [&](int value, bool enabled) {
    if (value == 1006) {
      sgrMouseModeEnabled_ = enabled;
    } else if (value == 1007) {
      alternateScrollModeEnabled_ = enabled;
    } else if (value == 2004) {
      bracketedPasteEnabled_ = enabled;
    } else if (value == 1004) {
      focusReportingEnabled_ = enabled;
    }
  };

  for (std::size_t i = 0; i < length; ++i) {
    const unsigned char b = static_cast<unsigned char>(bytes[i]);
    switch (snoopState_) {
    case SnoopState::Ground:
      if (b == 0x1b) {
        snoopState_ = SnoopState::Escape;
      }
      break;
    case SnoopState::Escape:
      if (b == '[') {
        snoopState_ = SnoopState::Csi;
        snoopBuffer_.clear();
      } else {
        snoopState_ = SnoopState::Ground;
      }
      break;
    case SnoopState::Csi:
      if (b >= 0x40 && b <= 0x7e) {
        if ((b == 'h' || b == 'l') && !snoopBuffer_.empty() && snoopBuffer_[0] == '?') {
          const bool enabled = (b == 'h');
          std::string params = snoopBuffer_.substr(1);
          std::string current;
          for (char c : params) {
            if (c == ';' || c == ':') {
              if (!current.empty()) {
                applyParam(std::atoi(current.c_str()), enabled);
              }
              current.clear();
            } else if (c >= '0' && c <= '9') {
              current.push_back(c);
            }
          }
          if (!current.empty()) {
            applyParam(std::atoi(current.c_str()), enabled);
          }
        }
        snoopState_ = SnoopState::Ground;
      } else {
        if (snoopBuffer_.size() < 1024) snoopBuffer_.push_back(static_cast<char>(b));
      }
      break;
    }
  }
}

void TerminalGrid::sendInput(const char* bytes, std::size_t length) {
  if (outputCallback_ && length > 0) {
    outputCallback_(bytes, length);
  }
}

void TerminalGrid::mouseMove(int row, int col, int mod) {
  vterm_mouse_move(static_cast<VTerm*>(vt_), row, col, static_cast<VTermModifier>(mod));
}

void TerminalGrid::mouseButton(int button, bool pressed, int mod) {
  vterm_mouse_button(static_cast<VTerm*>(vt_), button, pressed, static_cast<VTermModifier>(mod));
}

void TerminalGrid::focusIn() {
  VTermState* state = vterm_obtain_state(static_cast<VTerm*>(vt_));
  vterm_state_focus_in(state);
}

void TerminalGrid::focusOut() {
  VTermState* state = vterm_obtain_state(static_cast<VTerm*>(vt_));
  vterm_state_focus_out(state);
}

void TerminalGrid::markRowDirty(int row) {
  if (row < 0 || static_cast<std::size_t>(row) >= rows_) {
    return;
  }
  dirtyRows_[static_cast<std::size_t>(row)] = true;
}

void TerminalGrid::markAllDirty() {
  std::fill(dirtyRows_.begin(), dirtyRows_.end(), true);
  fullRedrawPending_ = true;
}

void TerminalGrid::getAndClearDirtyRows(std::vector<bool>& out) {
  out = dirtyRows_;
  std::fill(dirtyRows_.begin(), dirtyRows_.end(), false);
}

TerminalCell TerminalGrid::makeBlankCell() const {
  TerminalCell cell;
  cell.text = " ";
  cell.width = 1;
  cell.continuation = false;
  return cell;
}

TerminalCell TerminalGrid::cellFromVTermOpaque(const void* srcPtr) const {
  const VTermScreenCell& src = *static_cast<const VTermScreenCell*>(srcPtr);
  TerminalCell cell;
  cell.text.clear();
  bool any = false;
  for (int i = 0; i < VTERM_MAX_CHARS_PER_CELL; ++i) {
    if (src.chars[i] == 0) {
      break;
    }
    appendUtf8(cell.text, src.chars[i]);
    any = true;
  }
  if (!any) {
    cell.text = " ";
  }
  cell.width = std::max(1, static_cast<int>(src.width));
  cell.continuation = false;
  cell.attributes.bold = src.attrs.bold != 0;
  cell.attributes.italic = src.attrs.italic != 0;
  cell.attributes.underline = src.attrs.underline != 0;
  cell.attributes.inverse = src.attrs.reverse != 0;
  cell.attributes.strike = src.attrs.strike != 0;
  cell.attributes.blink = src.attrs.blink != 0;
  cell.attributes.dim = src.attrs.font == 1;  // SGR 2, carried as alternate font 1 (FaintRewriter)
  cell.attributes.hidden = src.attrs.conceal != 0;

  auto convertColor = [](const VTermColor& src, bool foreground) {
    TerminalColor color;
    bool isDefault = foreground ? VTERM_COLOR_IS_DEFAULT_FG(&src) : VTERM_COLOR_IS_DEFAULT_BG(&src);
    if (isDefault) {
      color.kind = TerminalColor::Kind::Default;
      return color;
    }
    if (VTERM_COLOR_IS_INDEXED(&src)) {
      if (src.indexed.idx < 16) {
        color.kind = TerminalColor::Kind::Palette;
        color.index = src.indexed.idx;
        return color;
      }
      VTermColor rgb = src;
      rgb.type = VTERM_COLOR_RGB;
      int idx = src.indexed.idx;
      if (idx >= 16 && idx < 232) {
        int c = idx - 16;
        int r = c / 36;
        int g = (c / 6) % 6;
        int b = c % 6;
        auto channel = [](int v) { return v == 0 ? 0 : 55 + v * 40; };
        color.kind = TerminalColor::Kind::RGB;
        color.red = channel(r);
        color.green = channel(g);
        color.blue = channel(b);
      } else if (idx >= 232) {
        int v = 8 + (idx - 232) * 10;
        color.kind = TerminalColor::Kind::RGB;
        color.red = v;
        color.green = v;
        color.blue = v;
      } else {
        color.kind = TerminalColor::Kind::Palette;
        color.index = idx;
      }
      return color;
    }
    color.kind = TerminalColor::Kind::RGB;
    color.red = src.rgb.red;
    color.green = src.rgb.green;
    color.blue = src.rgb.blue;
    return color;
  };

  cell.attributes.foreground = convertColor(src.fg, true);
  cell.attributes.background = convertColor(src.bg, false);
  return cell;
}

void TerminalGrid::rebuildVisibleCells() {
  if (screen_.size() != rows_) {
    screen_.assign(rows_, std::vector<TerminalCell>(columns_, makeBlankCell()));
  }
  for (auto& row : screen_) {
    if (row.size() != columns_) {
      row.assign(columns_, makeBlankCell());
    }
  }
  if (visibleLines_.size() != rows_) {
    visibleLines_.assign(rows_, std::string(columns_, ' '));
  }

  bool sawColor = false;
  for (std::size_t r = 0; r < rows_; ++r) {
    std::string lineText;
    lineText.reserve(columns_);
    std::size_t c = 0;
    while (c < columns_) {
      VTermScreenCell raw;
      std::memset(&raw, 0, sizeof(raw));
      VTermPos pos = { static_cast<int>(r), static_cast<int>(c) };
      vterm_screen_get_cell(static_cast<VTermScreen*>(screenPtr_), pos, &raw);
      TerminalCell cell = cellFromVTermOpaque(&raw);
      int width = cell.width;
      screen_[r][c] = cell;
      lineText += cell.text;
      for (int i = 0; i < cell.text.size(); ++i) {
        (void)i;
      }
      for (int offset = 1; offset < width && c + offset < columns_; ++offset) {
        TerminalCell continuation;
        continuation.text = " ";
        continuation.width = 0;
        continuation.continuation = true;
        continuation.attributes = cell.attributes;
        screen_[r][c + offset] = continuation;
      }
      if (cell.attributes.foreground.kind != TerminalColor::Kind::Default ||
          cell.attributes.background.kind != TerminalColor::Kind::Default) {
        sawColor = true;
      }
      c += std::max(1, width);
    }
    while (lineText.size() < columns_) {
      lineText.push_back(' ');
    }
    visibleLines_[r] = lineText;
  }
  if (sawColor) {
    hasColorSpans_ = true;
  }
}

void TerminalGrid::rebuildDirtyVisibleCells() {
  if (fullRedrawPending_ || screen_.size() != rows_ || visibleLines_.size() != rows_) {
    rebuildVisibleCells();
    return;
  }
  if (dirtyRows_.size() != rows_) {
    dirtyRows_.assign(rows_, true);
    fullRedrawPending_ = true;
    rebuildVisibleCells();
    return;
  }
  for (std::size_t row = 0; row < rows_; ++row) {
    if (dirtyRows_[row]) {
      rebuildVisibleRow(row);
    }
  }
}

void TerminalGrid::rebuildVisibleRow(std::size_t row) {
  if (row >= rows_) {
    return;
  }
  if (screen_.size() != rows_) {
    screen_.assign(rows_, std::vector<TerminalCell>(columns_, makeBlankCell()));
  }
  if (visibleLines_.size() != rows_) {
    visibleLines_.assign(rows_, std::string(columns_, ' '));
  }
  if (screen_[row].size() != columns_) {
    screen_[row].assign(columns_, makeBlankCell());
  }

  std::string lineText;
  lineText.reserve(columns_);
  bool sawColor = false;
  std::size_t column = 0;
  while (column < columns_) {
    VTermScreenCell raw;
    std::memset(&raw, 0, sizeof(raw));
    VTermPos pos = { static_cast<int>(row), static_cast<int>(column) };
    vterm_screen_get_cell(static_cast<VTermScreen*>(screenPtr_), pos, &raw);
    TerminalCell cell = cellFromVTermOpaque(&raw);
    int width = cell.width;
    screen_[row][column] = cell;
    lineText += cell.text;
    for (int offset = 1; offset < width && column + offset < columns_; ++offset) {
      TerminalCell continuation;
      continuation.text = " ";
      continuation.width = 0;
      continuation.continuation = true;
      continuation.attributes = cell.attributes;
      screen_[row][column + offset] = continuation;
    }
    if (cell.attributes.foreground.kind != TerminalColor::Kind::Default ||
        cell.attributes.background.kind != TerminalColor::Kind::Default) {
      sawColor = true;
    }
    column += std::max(1, width);
  }
  while (lineText.size() < columns_) {
    lineText.push_back(' ');
  }
  visibleLines_[row] = lineText;
  if (sawColor) {
    hasColorSpans_ = true;
  }
}

void TerminalGrid::appendScrollback(std::vector<TerminalCell> line, std::size_t wrapWidth) {
  // Kept without its trailing plain blanks (a cell is about 90 bytes, and most lines are short): whatever reads a
  // scrollback line takes the cells past its end as blank. A blank with a colour or another attribute stays.
  const TerminalAttributes plain;
  while (!line.empty()) {
    const TerminalCell& last = line.back();
    if (last.continuation || last.width != 1 || (last.text != " " && !last.text.empty()) || last.attributes != plain) {
      break;
    }
    line.pop_back();
  }
  line.shrink_to_fit();
  if (scrollbackLimit_ == 0) {
    ++lineBase_;  // the line scrolled off the top, kept nowhere: what was below it moves up a line
    dropMarksBefore(lineBase_);
    return;
  }
  scrollback_.push_back(std::move(line));
  scrollbackWraps_.push_back(wrapWidth);
  while (scrollback_.size() > scrollbackLimit_) {
    scrollback_.pop_front();
    scrollbackWraps_.pop_front();
    ++lineBase_;
  }
  dropMarksBefore(lineBase_);
  if (viewportOffset_ > scrollback_.size()) {
    viewportOffset_ = scrollback_.size();
  }
}

void TerminalGrid::setViewportOffset(std::size_t offset) {
  if (offset > scrollback_.size()) {
    offset = scrollback_.size();
  }
  viewportOffset_ = offset;
  markAllDirty();
}

void TerminalGrid::adjustViewportOffset(long delta) {
  long current = static_cast<long>(viewportOffset_);
  long next = current + delta;
  if (next < 0) {
    next = 0;
  }
  setViewportOffset(static_cast<std::size_t>(next));
}

std::vector<std::vector<TerminalCell>> TerminalGrid::viewportCells() const {
  if (viewportOffset_ == 0) {
    return screen_;
  }
  std::vector<std::vector<TerminalCell>> result;
  result.reserve(rows_);
  std::size_t fromScrollback = std::min(viewportOffset_, scrollback_.size());
  std::size_t startIndex = scrollback_.size() - fromScrollback;
  for (std::size_t i = 0; i < fromScrollback && result.size() < rows_; ++i) {
    std::vector<TerminalCell> line = scrollback_[startIndex + i];
    if (line.size() < columns_) {
      line.resize(columns_, makeBlankCell());
    } else if (line.size() > columns_) {
      line.resize(columns_);
    }
    result.push_back(std::move(line));
  }
  std::size_t liveRows = rows_ - result.size();
  for (std::size_t r = 0; r < liveRows && r < screen_.size(); ++r) {
    result.push_back(screen_[r]);
  }
  while (result.size() < rows_) {
    result.push_back(std::vector<TerminalCell>(columns_, makeBlankCell()));
  }
  return result;
}

std::vector<std::string> TerminalGrid::viewportLines() const {
  if (viewportOffset_ == 0) {
    return visibleLines_;
  }
  auto cells = viewportCells();
  std::vector<std::string> result;
  result.reserve(cells.size());
  for (const auto& row : cells) {
    std::string line;
    line.reserve(columns_);
    for (const auto& cell : row) {
      if (!cell.continuation) {
        line += cell.text;
      }
    }
    while (line.size() < columns_) {
      line.push_back(' ');
    }
    result.push_back(std::move(line));
  }
  return result;
}

namespace {

// A line's text, with where each cell's text starts in it (offsets) and that cell's column; both end with a sentinel
// for the end of the line.
void lineText(const std::vector<TerminalCell>& cells, std::string& text, std::vector<std::size_t>& offsets,
              std::vector<std::size_t>& columns) {
  text.clear();
  offsets.clear();
  columns.clear();
  for (std::size_t i = 0; i < cells.size(); ++i) {
    if (cells[i].continuation) continue;
    offsets.push_back(text.size());
    columns.push_back(i);
    text += cells[i].text.empty() ? std::string(" ") : cells[i].text;
  }
  offsets.push_back(text.size());
  columns.push_back(cells.size());
}

// The column of the cell whose text holds byte offset (the cell it starts in).
std::size_t columnAtOffset(const std::vector<std::size_t>& offsets, const std::vector<std::size_t>& columns,
                           std::size_t offset) {
  auto it = std::upper_bound(offsets.begin(), offsets.end(), offset);
  std::size_t index = it == offsets.begin() ? 0 : (std::size_t)(it - offsets.begin()) - 1;
  return columns[index];
}

// Each match of needle in a line of cells, as (column, width in cells). A match has to start on a cell's first byte.
void matchesInLine(const std::vector<TerminalCell>& cells, const std::string& needle, bool ignoreCase,
                   std::vector<std::pair<std::size_t, std::size_t>>& out) {
  out.clear();
  std::string text;
  std::vector<std::size_t> offsets;
  std::vector<std::size_t> columns;
  lineText(cells, text, offsets, columns);
  if (ignoreCase) {
    for (char& c : text) {
      if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
    }
  }
  for (std::size_t pos = text.find(needle); pos != std::string::npos; pos = text.find(needle, pos + 1)) {
    auto start = std::lower_bound(offsets.begin(), offsets.end(), pos);
    if (start == offsets.end() || *start != pos) continue;
    auto end = std::lower_bound(offsets.begin(), offsets.end(), pos + needle.size());
    std::size_t first = columns[(std::size_t)(start - offsets.begin())];
    std::size_t last = columns[(std::size_t)(end - offsets.begin())];
    out.emplace_back(first, last > first ? last - first : 1);
  }
}

bool isURLByte(unsigned char c) {
  if (c >= 0x80) return true;  // part of a non-ASCII character (an IRI)
  if (c <= 0x20 || c == 0x7f) return false;
  return std::strchr("<>\"'`{}|\\^", c) == nullptr;
}

}  // namespace

std::string urlAtColumn(const std::vector<TerminalCell>& cells, std::size_t column, std::size_t* startColumn,
                        std::size_t* width) {
  if (column >= cells.size()) return std::string();
  std::string text;
  std::vector<std::size_t> offsets;
  std::vector<std::size_t> columns;
  lineText(cells, text, offsets, columns);
  // The byte offset of the clicked cell (a wide character's second cell belongs to its first).
  auto cell = std::upper_bound(columns.begin(), columns.end(), column);
  std::size_t index = cell == columns.begin() ? 0 : (std::size_t)(cell - columns.begin()) - 1;
  std::size_t at = offsets[index];
  if (at >= text.size() || !isURLByte((unsigned char)text[at])) return std::string();
  std::size_t left = at;
  while (left > 0 && isURLByte((unsigned char)text[left - 1])) --left;
  std::size_t right = at;
  while (right < text.size() && isURLByte((unsigned char)text[right])) ++right;
  std::string token = text.substr(left, right - left);
  // The last scheme that starts at or before the click.
  static const char* const schemes[] = {"https://", "http://", "ftp://", "file://", "mailto:"};
  std::size_t best = std::string::npos;
  for (const char* scheme : schemes) {
    for (std::size_t pos = token.find(scheme); pos != std::string::npos && left + pos <= at;
         pos = token.find(scheme, pos + 1)) {
      if (best == std::string::npos || pos > best) best = pos;
    }
  }
  if (best == std::string::npos) return std::string();
  std::string url = token.substr(best);
  // Trailing punctuation, and closing brackets with no opening one in the URL, belong to the sentence.
  while (!url.empty()) {
    char last = url.back();
    if (std::strchr(".,;:!?", last) != nullptr) {
      url.pop_back();
      continue;
    }
    const char* closers = ")]";
    const char* openers = "([";
    const char* found = std::strchr(closers, last);
    if (found != nullptr) {
      char open = openers[found - closers];
      if (std::count(url.begin(), url.end(), open) < std::count(url.begin(), url.end(), last)) {
        url.pop_back();
        continue;
      }
    }
    break;
  }
  std::size_t schemeLength = url.find(':') + 1;
  if (url.size() <= schemeLength || (url.compare(0, 6, "mailto") != 0 && url.size() <= schemeLength + 2)) {
    return std::string();  // just the scheme
  }
  std::size_t begin = left + best;
  std::size_t end = begin + url.size();
  if (at >= end) return std::string();  // the click was on the trailing punctuation
  std::size_t firstColumn = columnAtOffset(offsets, columns, begin);
  std::size_t endColumn = columnAtOffset(offsets, columns, end - 1);
  std::size_t lastWidth = (std::size_t)std::max(1, cells[endColumn].width);
  if (startColumn != nullptr) *startColumn = firstColumn;
  if (width != nullptr) *width = endColumn + lastWidth - firstColumn;
  return url;
}

bool TerminalGrid::findText(const std::string& needle, std::size_t fromLine, std::size_t fromColumn, bool backwards,
                            bool ignoreCase, TextMatch* out) const {
  std::size_t count = lineCount();
  if (needle.empty() || count == 0) return false;
  std::string pattern = needle;
  if (ignoreCase) {
    for (char& c : pattern) {
      if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
    }
  }
  if (fromLine >= count) {
    fromLine = backwards ? count - 1 : 0;
    fromColumn = backwards ? SIZE_MAX : 0;
  }
  std::vector<std::pair<std::size_t, std::size_t>> hits;
  // The start line is visited twice: first for the part on the search's side of fromColumn, and last, after
  // wrapping round, for the rest.
  for (std::size_t step = 0; step <= count; ++step) {
    std::size_t line = backwards ? (fromLine + count - step % count) % count : (fromLine + step) % count;
    const std::vector<TerminalCell>& cells = line < scrollback_.size() ? scrollback_[line] : screen_[line - scrollback_.size()];
    matchesInLine(cells, pattern, ignoreCase, hits);
    const std::pair<std::size_t, std::size_t>* chosen = nullptr;
    for (const auto& hit : hits) {
      bool allowed = true;
      if (step == 0) allowed = backwards ? hit.first < fromColumn : hit.first >= fromColumn;
      else if (step == count) allowed = backwards ? hit.first >= fromColumn : hit.first < fromColumn;
      if (!allowed) continue;
      if (!backwards) {
        chosen = &hit;
        break;
      }
      chosen = &hit;  // hits run left to right: the last allowed one is wanted
    }
    if (chosen != nullptr) {
      if (out != nullptr) {
        out->line = line;
        out->column = chosen->first;
        out->width = chosen->second;
      }
      return true;
    }
  }
  return false;
}

int TerminalGrid::onDamage(int startRow, int endRow) {
  for (int row = startRow; row < endRow; ++row) {
    markRowDirty(row);
  }
  return 1;
}

int TerminalGrid::onMoveCursor(int row, int col, int visible) {
  markRowDirty(static_cast<int>(cursorRow_));
  cursorRow_ = row >= 0 ? static_cast<std::size_t>(row) : 0;
  cursorCol_ = col >= 0 ? static_cast<std::size_t>(col) : 0;
  markRowDirty(static_cast<int>(cursorRow_));
  if (visible == 0) {
    cursorVisible_ = false;
  } else if (visible == 1) {
    cursorVisible_ = true;
  }
  return 1;
}

int TerminalGrid::onSetTermProp(int propRaw, const void* valPtr) {
  VTermProp prop = static_cast<VTermProp>(propRaw);
  const VTermValue* val = static_cast<const VTermValue*>(valPtr);
  switch (prop) {
  case VTERM_PROP_CURSORVISIBLE:
    cursorVisible_ = val->boolean != 0;
    break;
  case VTERM_PROP_CURSORBLINK:
    cursorBlinks_ = val->boolean != 0;
    break;
  case VTERM_PROP_ALTSCREEN: {
    const bool wasAlternate = usingAlternateScreen_;
    usingAlternateScreen_ = val->boolean != 0;
    // A switch puts other text on the rows. So does any set: libvterm erases the alternate screen every time it's
    // set, even while it's showing. A reset while the main screen shows changes nothing there.
    if (usingAlternateScreen_ != wasAlternate || usingAlternateScreen_) {
      ++screenGeneration_;
    }
    // Links written on the alternate screen go with it.
    links_.erase(std::remove_if(links_.begin(), links_.end(), [](const Hyperlink& link) { return link.alternate; }),
                 links_.end());
    linkOpen_ = false;
    if (usingAlternateScreen_) {
      hasUsedAlternateScreen_ = true;
    }
    markAllDirty();
    break;
  }
  case VTERM_PROP_TITLE:
  case VTERM_PROP_ICONNAME:
    if (val->string.initial) {
      title_.clear();
    }
    title_.append(val->string.str, val->string.len);
    if (val->string.final && titleCallback_) {
      titleCallback_(title_);
    }
    break;
  case VTERM_PROP_CURSORSHAPE:
    switch (val->number) {
    case VTERM_PROP_CURSORSHAPE_BLOCK:
      cursorShape_ = TerminalCursorShape::Block;
      break;
    case VTERM_PROP_CURSORSHAPE_UNDERLINE:
      cursorShape_ = TerminalCursorShape::Underline;
      break;
    case VTERM_PROP_CURSORSHAPE_BAR_LEFT:
      cursorShape_ = TerminalCursorShape::Bar;
      break;
    default:
      break;
    }
    break;
  case VTERM_PROP_MOUSE:
    mouseMode_ = val->number;
    break;
  case VTERM_PROP_FOCUSREPORT:
    focusReportingEnabled_ = val->boolean != 0;
    break;
  default:
    break;
  }
  return 1;
}

int TerminalGrid::onBell() {
  if (bellCallback_) {
    bellCallback_();
  }
  return 1;
}

int TerminalGrid::onResize(int rows, int cols) {
  rows_ = std::max(1, rows);
  columns_ = std::max(1, cols);
  dirtyRows_.assign(rows_, true);
  fullRedrawPending_ = true;
  return 1;
}

// libvterm moves text one rectangle at a time. A scroll of the whole width from the top row of the main screen first
// pushes the lines it scrolls off into the scrollback (onScrollbackPush), and then its move: there the line ids move
// with the text (topLineId changes), so the rows' stamps just move up with their lines. Any other move leaves the line
// ids where they were with other text on those rows: the rows it touched, source and destination, get a new stamp.
int TerminalGrid::onMoveRect(int destStartRow, int destEndRow, int destStartCol, int destEndCol, int srcStartRow,
                             int srcEndRow, int srcStartCol) {
  markAllDirty();
  const std::size_t pushed = scrollbackPushesBeforeMove_;
  scrollbackPushesBeforeMove_ = 0;
  if (rowMoveStamps_.size() != rows_) {
    rowMoveStamps_.assign(rows_, 0);
  }
  const bool intoScrollback = pushed > 0 && !usingAlternateScreen_ && destStartRow == 0 && destStartCol == 0 &&
                              srcStartCol == 0 && destEndCol >= static_cast<int>(columns_) &&
                              srcStartRow == destStartRow + static_cast<int>(pushed);
  if (intoScrollback) {
    const std::size_t shift = std::min(pushed, rowMoveStamps_.size());
    rowMoveStamps_.erase(rowMoveStamps_.begin(), rowMoveStamps_.begin() + static_cast<std::ptrdiff_t>(shift));
    rowMoveStamps_.insert(rowMoveStamps_.end(), shift, 0);  // new lines at the bottom: new line ids
    return 1;
  }
  const int first = std::max(0, std::min(destStartRow, srcStartRow));
  const int last = std::min(static_cast<int>(rows_), std::max(destEndRow, srcEndRow));
  ++moveCount_;
  for (int row = first; row < last; ++row) {
    rowMoveStamps_[static_cast<std::size_t>(row)] = moveCount_;
  }
  return 1;
}

std::vector<std::uint64_t> TerminalGrid::viewportMoveStamps() const {
  // As viewportCells() lays the view out: up to viewportOffset_ scrollback lines first, then the screen's rows.
  std::vector<std::uint64_t> stamps(rows_, 0);
  const std::size_t fromScrollback = std::min({viewportOffset_, scrollback_.size(), rows_});
  for (std::size_t row = fromScrollback; row < rows_; ++row) {
    const std::size_t screenRow = row - fromScrollback;
    if (screenRow < rowMoveStamps_.size()) stamps[row] = rowMoveStamps_[screenRow];
  }
  return stamps;
}

int TerminalGrid::onScrollbackPush(int cols, const void* cellsPtr) {
  if (rebuilding_) {
    return 1;
  }
  ++scrollbackPushesBeforeMove_;
  const VTermScreenCell* cells = static_cast<const VTermScreenCell*>(cellsPtr);
  std::vector<TerminalCell> line;
  line.reserve(static_cast<std::size_t>(cols));
  for (int c = 0; c < cols; ++c) {
    line.push_back(cellFromVTermOpaque(&cells[c]));
    if (cells[c].chars[0] == static_cast<uint32_t>(-1)) {  // the second half of a double-width character
      TerminalCell& half = line.back();
      half.text = " ";
      half.width = 0;
      half.continuation = true;
    }
  }
  // libvterm has moved its line flags up already, but not the cells: the next line's flag is row 0's, its text row 1's.
  appendScrollback(std::move(line), usingAlternateScreen_ ? 0 : wrapWidthOfRow(0, 0));
  return 1;
}

int TerminalGrid::onScrollbackPop(int cols, void* cellsPtr) {
  VTermScreenCell* cells = static_cast<VTermScreenCell*>(cellsPtr);
  std::vector<TerminalCell> line;
  if (rebuilding_) {
    if (refill_.empty()) return 0;
    line = std::move(refill_.back());
    refill_.pop_back();
  } else {
    if (!growsIntoScrollback_ || scrollback_.empty()) return 0;
    line = std::move(scrollback_.back());
    scrollback_.pop_back();
    scrollbackWraps_.pop_back();
    if (viewportOffset_ > scrollback_.size()) {
      setViewportOffset(scrollback_.size());
    }
  }
  int n = std::min(static_cast<int>(line.size()), cols);
  for (int c = 0; c < n; ++c) {
    std::memset(&cells[c], 0, sizeof(cells[c]));
    const TerminalCell& src = line[static_cast<std::size_t>(c)];
    cells[c].width = std::max(1, src.width);
    cells[c].attrs.bold = src.attributes.bold ? 1 : 0;
    cells[c].attrs.italic = src.attributes.italic ? 1 : 0;
    cells[c].attrs.underline = src.attributes.underline ? VTERM_UNDERLINE_SINGLE : 0;
    cells[c].attrs.reverse = src.attributes.inverse ? 1 : 0;
    cells[c].attrs.strike = src.attributes.strike ? 1 : 0;
    cells[c].attrs.blink = src.attributes.blink ? 1 : 0;
    cells[c].attrs.font = src.attributes.dim ? 1 : 0;
    cells[c].attrs.conceal = src.attributes.hidden ? 1 : 0;
    if (!src.text.empty()) {
      const unsigned char* p = reinterpret_cast<const unsigned char*>(src.text.data());
      std::size_t remaining = src.text.size();
      int slot = 0;
      while (remaining > 0 && slot < VTERM_MAX_CHARS_PER_CELL) {
        uint32_t codepoint = 0;
        int consumed = 1;
        if ((p[0] & 0x80) == 0) {
          codepoint = p[0];
        } else if ((p[0] & 0xe0) == 0xc0 && remaining >= 2) {
          codepoint = ((p[0] & 0x1f) << 6) | (p[1] & 0x3f);
          consumed = 2;
        } else if ((p[0] & 0xf0) == 0xe0 && remaining >= 3) {
          codepoint = ((p[0] & 0x0f) << 12) | ((p[1] & 0x3f) << 6) | (p[2] & 0x3f);
          consumed = 3;
        } else if ((p[0] & 0xf8) == 0xf0 && remaining >= 4) {
          codepoint = ((p[0] & 0x07) << 18) | ((p[1] & 0x3f) << 12) |
                      ((p[2] & 0x3f) << 6) | (p[3] & 0x3f);
          consumed = 4;
        }
        cells[c].chars[slot++] = codepoint;
        p += consumed;
        remaining -= consumed;
      }
    }
    if (src.attributes.foreground.kind == TerminalColor::Kind::Default) {
      cells[c].fg.type = VTERM_COLOR_RGB | VTERM_COLOR_DEFAULT_FG;
    } else if (src.attributes.foreground.kind == TerminalColor::Kind::Palette) {
      vterm_color_indexed(&cells[c].fg, static_cast<uint8_t>(src.attributes.foreground.index));
    } else {
      vterm_color_rgb(&cells[c].fg,
                      static_cast<uint8_t>(src.attributes.foreground.red),
                      static_cast<uint8_t>(src.attributes.foreground.green),
                      static_cast<uint8_t>(src.attributes.foreground.blue));
    }
    if (src.attributes.background.kind == TerminalColor::Kind::Default) {
      cells[c].bg.type = VTERM_COLOR_RGB | VTERM_COLOR_DEFAULT_BG;
    } else if (src.attributes.background.kind == TerminalColor::Kind::Palette) {
      vterm_color_indexed(&cells[c].bg, static_cast<uint8_t>(src.attributes.background.index));
    } else {
      vterm_color_rgb(&cells[c].bg,
                      static_cast<uint8_t>(src.attributes.background.red),
                      static_cast<uint8_t>(src.attributes.background.green),
                      static_cast<uint8_t>(src.attributes.background.blue));
    }
  }
  // A line narrower than the screen: the rest is blank.
  for (int c = n; c < cols; ++c) {
    std::memset(&cells[c], 0, sizeof(cells[c]));
    cells[c].width = 1;
    cells[c].fg.type = VTERM_COLOR_RGB | VTERM_COLOR_DEFAULT_FG;
    cells[c].bg.type = VTERM_COLOR_RGB | VTERM_COLOR_DEFAULT_BG;
  }
  return 1;
}

int TerminalGrid::onScrollbackClear() {
  lineBase_ += scrollback_.size();
  scrollback_.clear();
  scrollbackWraps_.clear();
  dropMarksBefore(lineBase_);
  if (viewportOffset_ > 0) {
    setViewportOffset(0);
  }
  return 1;
}

// ---------------------------------------------------------------- shell integration (OSC 133)

// Also hyperlinks (8), the working directory (7) and notifications (9, 777).
int TerminalGrid::onOSC(int command, const void* fragmentPtr) {
  if (command != 133 && command != 8 && command != 7 && command != 9 && command != 777) {
    return 0;
  }
  const VTermStringFragment* frag = static_cast<const VTermStringFragment*>(fragmentPtr);
  if (frag->initial) {
    oscAccumulator_.clear();
    oscCommand_ = command;
  }
  if (oscAccumulator_.size() < 8192) {
    oscAccumulator_.append(frag->str, frag->len);
  }
  if (frag->final) {
    std::string payload;
    payload.swap(oscAccumulator_);
    if (payload.size() >= 8192) {
      return 1;  // cut short: not a sequence to act on
    }
    switch (oscCommand_) {
    case 133:
      onShellMark(payload);
      break;
    case 8:
      onHyperlink(payload);
      break;
    case 7:
      if (payload.compare(0, 7, "file://") == 0 && payload != workingDirectory_) {
        workingDirectory_ = payload;
        if (workingDirectoryCallback_) workingDirectoryCallback_(workingDirectory_);
      }
      break;
    case 9: {
      // ConEmu's subcommands are a number and a ';' (9;4;st;pr is progress): not a notification.
      std::size_t digits = 0;
      while (digits < payload.size() && payload[digits] >= '0' && payload[digits] <= '9') ++digits;
      bool subcommand = digits > 0 && (digits == payload.size() || payload[digits] == ';');
      if (!subcommand && !payload.empty() && notificationCallback_) notificationCallback_("", payload);
      break;
    }
    case 777:
      if (payload.compare(0, 7, "notify;") == 0 && notificationCallback_) {
        std::string rest = payload.substr(7);
        std::size_t split = rest.find(';');
        std::string title = split == std::string::npos ? rest : rest.substr(0, split);
        std::string body = split == std::string::npos ? std::string() : rest.substr(split + 1);
        notificationCallback_(title, body);
      }
      break;
    }
  }
  return 1;
}

void TerminalGrid::setWorkingDirectoryCallback(WorkingDirectoryCallback callback) {
  workingDirectoryCallback_ = std::move(callback);
}

void TerminalGrid::setNotificationCallback(NotificationCallback callback) {
  notificationCallback_ = std::move(callback);
}

// ---------------------------------------------------------------- hyperlinks (OSC 8)

void TerminalGrid::vtermCursor(std::uint64_t* lineId, std::size_t* column) const {
  // The cursor as libvterm has it now, mid-input: the grid's own copy is only updated after the write.
  VTermPos cursor;
  vterm_state_get_cursorpos(vterm_obtain_state(static_cast<VTerm*>(vt_)), &cursor);
  *lineId = lineBase_ + scrollback_.size() + (std::uint64_t)std::max(0, cursor.row);
  *column = (std::size_t)std::max(0, cursor.col);
}

// OSC 8 ; params ; URI opens a link (an empty URI closes it). The params (id=...) only join spans a program split.
void TerminalGrid::onHyperlink(const std::string& payload) {
  std::size_t split = payload.find(';');
  std::string uri = split == std::string::npos ? std::string() : payload.substr(split + 1);
  if (linkOpen_) closeHyperlink();
  if (uri.empty()) {
    return;
  }
  openLink_ = Hyperlink();
  openLink_.uri = uri;
  openLink_.alternate = usingAlternateScreen_;
  vtermCursor(&openLink_.fromId, &openLink_.fromColumn);
  linkOpen_ = true;
}

void TerminalGrid::closeHyperlink() {
  linkOpen_ = false;
  Hyperlink link = openLink_;
  vtermCursor(&link.toId, &link.toColumn);
  // Text that reaches the right margin leaves the cursor on the last column, waiting to wrap, rather than past it, and
  // libvterm doesn't say which. A character there that isn't blank is taken as the link's last one: the other reading
  // (the link stopped a cell short, over older text) is the rarer.
  if (link.toColumn + 1 == columns_) {
    VTermPos pos;
    vterm_state_get_cursorpos(vterm_obtain_state(static_cast<VTerm*>(vt_)), &pos);
    VTermScreenCell cell;
    if (vterm_screen_get_cell(static_cast<VTermScreen*>(screenPtr_), pos, &cell) && cell.chars[0] != 0 &&
        cell.chars[0] != ' ') {
      link.toColumn = columns_;
    }
  }
  if (link.alternate != usingAlternateScreen_ ||
      link.toId < link.fromId || (link.toId == link.fromId && link.toColumn <= link.fromColumn)) {
    return;  // nothing written, or the cursor went back (a redraw): no span to keep
  }
  link.pending = true;
  links_.push_back(std::move(link));
  while (links_.size() > 4096) {
    links_.pop_front();
  }
}

std::string TerminalGrid::hyperlinkAt(std::size_t line, std::size_t column, HyperlinkSpan* span) const {
  std::uint64_t id = lineBase_ + line;
  for (std::size_t i = links_.size(); i-- > 0;) {
    const Hyperlink& link = links_[i];
    if (link.pending || link.alternate != usingAlternateScreen_) continue;
    bool afterStart = id > link.fromId || (id == link.fromId && column >= link.fromColumn);
    bool beforeEnd = id < link.toId || (id == link.toId && column < link.toColumn);
    if (afterStart && beforeEnd && link.fromId >= lineBase_ &&
        textBetween(link.fromId, link.fromColumn, link.toId, link.toColumn) == link.text) {
      if (span != nullptr) {
        span->fromLine = (std::size_t)(link.fromId - lineBase_);
        span->fromColumn = link.fromColumn;
        span->toLine = (std::size_t)(link.toId - lineBase_);
        span->toColumn = link.toColumn;
      }
      return link.uri;
    }
  }
  return std::string();
}

void TerminalGrid::onShellMark(const std::string& payload) {
  if (payload.empty() || usingAlternateScreen_) {
    return;
  }
  char kind = payload[0];
  if (kind != 'A' && kind != 'B' && kind != 'C' && kind != 'D') {
    return;
  }
  ShellMark mark;
  mark.kind = kind;
  // The cursor as libvterm has it now, mid-input: the grid's own copy is only updated after the write.
  VTermPos cursor;
  vterm_state_get_cursorpos(vterm_obtain_state(static_cast<VTerm*>(vt_)), &cursor);
  mark.lineId = lineBase_ + scrollback_.size() + (std::uint64_t)std::max(0, cursor.row);
  mark.column = (std::size_t)std::max(0, cursor.col);
  if (kind == 'D' && payload.size() > 2 && payload[1] == ';') {
    char* end = nullptr;
    long status = std::strtol(payload.c_str() + 2, &end, 10);
    if (end != payload.c_str() + 2) mark.exitStatus = (int)status;
  }
  marks_.push_back(mark);
  while (marks_.size() > 20000) {
    marks_.pop_front();
  }
  if (kind == 'D' && commandFinishedCallback_) {
    finishedPending_.push_back(mark);  // reported once this write is done and the screen's text is current
  }
}

void TerminalGrid::setCommandFinishedCallback(CommandFinishedCallback callback) {
  commandFinishedCallback_ = std::move(callback);
}

void TerminalGrid::dropMarksBefore(std::uint64_t lineId) {
  while (!marks_.empty() && marks_.front().lineId < lineId) {
    marks_.pop_front();
  }
  while (!links_.empty() && !links_.front().pending && links_.front().fromId < lineId) {
    links_.pop_front();
  }
}

std::vector<std::size_t> TerminalGrid::promptLines() const {
  std::vector<std::size_t> lines;
  for (std::size_t i = 0; i < marks_.size(); ++i) {
    const ShellMark& mark = marks_[i];
    // A prompt is an A; a B with no A since the last D (a shell that marks only the command line) counts too.
    bool prompt = mark.kind == 'A';
    if (mark.kind == 'B') {
      prompt = true;
      for (std::size_t j = i; j-- > 0;) {
        if (marks_[j].kind == 'A') { prompt = false; break; }
        if (marks_[j].kind == 'D') break;
      }
    }
    if (prompt && mark.lineId >= lineBase_) {
      std::size_t line = (std::size_t)(mark.lineId - lineBase_);
      if (line >= lineCount()) continue;  // the screen got shorter: the line is gone
      if (lines.empty() || lines.back() != line) lines.push_back(line);
    }
  }
  return lines;
}

bool TerminalGrid::lastFinishedCommand(ShellCommand* out) const {
  for (std::size_t i = marks_.size(); i-- > 0;) {
    if (marks_[i].kind == 'D') {
      return buildCommand(i, out);
    }
  }
  return false;
}

// The command a D mark finishes: back from it to its C (output), B (command line) and A (prompt), stopping at the
// previous D.
bool TerminalGrid::buildCommand(std::size_t finishIndex, ShellCommand* out) const {
  const ShellMark& finish = marks_[finishIndex];
  const ShellMark* output = nullptr;
  const ShellMark* commandLine = nullptr;
  const ShellMark* prompt = nullptr;
  for (std::size_t j = finishIndex; j-- > 0;) {
    const ShellMark& mark = marks_[j];
    if (mark.kind == 'D') break;
    if (mark.kind == 'C' && output == nullptr) output = &mark;
    if (mark.kind == 'B' && commandLine == nullptr) commandLine = &mark;
    if (mark.kind == 'A' && prompt == nullptr) prompt = &mark;
  }
  if (output == nullptr || output->lineId < lineBase_) {
    return false;
  }
  if (out != nullptr) {
    out->exitStatus = finish.exitStatus;
    out->output = textBetween(output->lineId, output->column, finish.lineId, finish.column);
    out->command = commandLine != nullptr ? textBetween(commandLine->lineId, commandLine->column, output->lineId,
                                                        output->column)
                                          : std::string();
    // The command line's own newline (typed Enter) leaves C at the start of the next line: the output, not the command.
    while (!out->command.empty() && (out->command.back() == '\n' || out->command.back() == ' ')) out->command.pop_back();
    const ShellMark* start = prompt != nullptr ? prompt : (commandLine != nullptr ? commandLine : output);
    out->promptLine = start->lineId >= lineBase_ ? (std::size_t)(start->lineId - lineBase_) : 0;
    out->outputLine = (std::size_t)(output->lineId - lineBase_);
  }
  return true;
}

// The text from (fromId, fromColumn) up to, not including, (toId, toColumn), lines joined with '\n' and each line's
// trailing spaces dropped. Lines no longer held are left out.
std::string TerminalGrid::textBetween(std::uint64_t fromId, std::size_t fromColumn, std::uint64_t toId,
                                      std::size_t toColumn) const {
  std::string result;
  std::uint64_t first = std::max(fromId, lineBase_);
  std::uint64_t last = std::min<std::uint64_t>(toId, lineBase_ + scrollback_.size() + screen_.size() - 1);
  for (std::uint64_t id = first; id <= last && id <= toId; ++id) {
    std::size_t line = (std::size_t)(id - lineBase_);
    const std::vector<TerminalCell>& cells =
        line < scrollback_.size() ? scrollback_[line] : screen_[line - scrollback_.size()];
    std::size_t begin = id == fromId ? fromColumn : 0;
    std::size_t end = id == toId ? std::min(toColumn, cells.size()) : cells.size();
    if (id == toId && toColumn == 0 && id != fromId) {
      break;  // ends at the start of this line: nothing of it, and no newline before it
    }
    std::string text;
    for (std::size_t c = begin; c < end && c < cells.size(); ++c) {
      if (!cells[c].continuation) text += cells[c].text.empty() ? std::string(" ") : cells[c].text;
    }
    while (!text.empty() && text.back() == ' ') text.pop_back();
    if (id != first) result += '\n';
    result += text;
  }
  return result;
}

void TerminalGrid::onOutput(const char* s, std::size_t len) {
  if (outputCallback_) {
    outputCallback_(s, len);
  }
}

int TerminalGrid::onSelectionSet(int /*mask*/, const void* fragmentPtr) {
  const VTermStringFragment* frag = static_cast<const VTermStringFragment*>(fragmentPtr);
  if (frag->initial) {
    clipboardAccumulator_.clear();
  }
  if (frag->len > 0 && frag->str != nullptr) {
    clipboardAccumulator_.append(frag->str, frag->len);
  }
  if (frag->final) {
    if (clipboardWriteCallback_) {
      clipboardWriteCallback_(clipboardAccumulator_);
    }
    clipboardAccumulator_.clear();
  }
  return 1;
}

int TerminalGrid::onSelectionQuery(int maskRaw) {
  if (!clipboardQueryCallback_) {
    return 0;
  }
  clipboardQueryCallback_(maskRaw);
  return 1;
}

void TerminalGrid::answerClipboardQuery(int maskRaw, const std::string& value) {
  VTermStringFragment frag;
  std::memset(&frag, 0, sizeof(frag));
  frag.str = value.data();
  frag.len = value.size();
  frag.initial = true;
  frag.final = true;
  VTermState* state = vterm_obtain_state(static_cast<VTerm*>(vt_));
  vterm_state_send_selection(state, static_cast<VTermSelectionMask>(maskRaw), frag);
}

} // namespace cot
