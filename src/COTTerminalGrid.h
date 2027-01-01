// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

#include <cstddef>
#include <cstdint>
#include <deque>
#include <functional>
#include <string>
#include <vector>

namespace cot {

struct TerminalColor {
  enum class Kind { Default, Palette, RGB };
  Kind kind = Kind::Default;
  int index = -1;
  int red = 0;
  int green = 0;
  int blue = 0;
};

struct TerminalAttributes {
  TerminalColor foreground;
  TerminalColor background;
  bool bold = false;
  bool dim = false;
  bool italic = false;
  bool underline = false;
  bool inverse = false;
  bool strike = false;
  bool blink = false;
  bool hidden = false;  // SGR 8 (conceal)

  bool operator==(const TerminalAttributes& other) const;
  bool operator!=(const TerminalAttributes& other) const { return !(*this == other); }
};

struct TerminalCell {
  std::string text = " ";
  int width = 1;
  bool continuation = false;
  TerminalAttributes attributes;
};

enum class TerminalCursorShape {
  Block = 1,
  Underline = 2,
  Bar = 3,
};

// libvterm (0.3) has no faint attribute: SGR 2 is dropped. FaintRewriter rewrites the byte stream so it survives as
// alternate font 1 (SGR 11), which libvterm keeps per cell: 2 becomes 11, 22 (normal intensity) becomes 22;10. Colour
// sub-parameters (38/48/58;5;n and ;2;r;g;b, and any colon form) pass untouched, and a sequence split across writes
// is held until it's whole.
//
// It also passes on only whole, well-formed control sequences. And CSI s and CSI u, which save and restore the cursor,
// become ESC 7 and ESC 8. libvterm would set the side margins with any CSI s; that's only right in mode ?69.
class FaintRewriter {
public:
  std::string rewrite(const char* bytes, std::size_t length);
  static std::string rewriteParameters(const std::string& parameters);
  std::size_t maximumRepeat = 80;  // the most REP writes: a row
  bool sideMargins = false;        // mode ?69 (DECLRMM): CSI s sets the left and right margins
  std::uint64_t resets = 0;        // full resets (ESC c) passed through so far
private:
  enum class State { Ground, Escape, Csi } state_ = State::Ground;
  std::string pending_;
  void finishCSI(std::string& out, char final);
  char repeatable_ = 0;  // the last byte, if it was ASCII text
};

// The URL (http, https, ftp, file or mailto) whose text covers the given cell column of a line, or "" if none does.
// Trailing punctuation (".", ",", ";", ":", "!", "?", quotes) and unbalanced closing brackets aren't part of it, so
// "(see https://x.org/a)." gives "https://x.org/a". startColumn and width, when given, are its cells.
std::string urlAtColumn(const std::vector<TerminalCell>& cells, std::size_t column, std::size_t* startColumn = nullptr,
                        std::size_t* width = nullptr);

class TerminalGrid {
public:
  using OutputCallback = std::function<void(const char*, std::size_t)>;
  using TitleCallback = std::function<void(const std::string&)>;
  using BellCallback = std::function<void()>;
  using ClipboardWriteCallback = std::function<void(const std::string&)>;
  // A program asked for the clipboard (OSC 52 query). Answer with answerClipboardQuery, on the grid's thread, whenever
  // the text is in hand: reading a pasteboard can need another thread.
  using ClipboardQueryCallback = std::function<void(int mask)>;

  TerminalGrid(std::size_t columns, std::size_t rows);
  ~TerminalGrid();

  TerminalGrid(const TerminalGrid&) = delete;
  TerminalGrid& operator=(const TerminalGrid&) = delete;

  void setScrollbackLimit(std::size_t limit);
  // Whether a taller or wider screen takes lines back from the scrollback (it does by default). Off for a console that
  // redraws the screen itself when the size changes (ConPTY). Long lines on the screen are wrapped again either way.
  void setGrowsIntoScrollback(bool grows) { growsIntoScrollback_ = grows; }
  void setOutputCallback(OutputCallback callback);
  void setTitleCallback(TitleCallback callback);
  void setBellCallback(BellCallback callback);
  void setClipboardWriteCallback(ClipboardWriteCallback callback);
  void setClipboardQueryCallback(ClipboardQueryCallback callback);
  void answerClipboardQuery(int mask, const std::string& value);

  void resize(std::size_t columns, std::size_t rows);
  void ingest(const char* bytes, std::size_t length);

  void mouseMove(int row, int col, int mod);
  void mouseButton(int button, bool pressed, int mod);
  void focusIn();
  void focusOut();

  std::size_t columns() const { return columns_; }
  std::size_t rows() const { return rows_; }
  const std::vector<std::vector<TerminalCell>>& visibleCells() const { return screen_; }
  const std::vector<std::string>& visibleLines() const { return visibleLines_; }
  std::size_t cursorColumn() const { return cursorCol_; }
  std::size_t cursorRow() const { return cursorRow_; }
  bool cursorVisible() const { return cursorVisible_; }
  TerminalCursorShape cursorShape() const { return cursorShape_; }
  std::string title() const { return title_; }

  std::size_t scrollbackLineCount() const { return scrollback_.size(); }
  const std::vector<TerminalCell>& scrollbackLine(std::size_t index) const { return scrollback_[index]; }

  // Viewport — 0 means show live screen; positive offsets pull lines from scrollback.
  std::size_t viewportOffset() const { return viewportOffset_; }
  std::size_t maxViewportOffset() const { return scrollback_.size(); }
  void setViewportOffset(std::size_t offset);
  void adjustViewportOffset(long delta);
  void scrollToBottom() { setViewportOffset(0); }
  // Where the view is, for a selection to check it's still over the same text. The id of the line in the view's first
  // row (as marks and links number lines: it never comes round again), and a count that goes up whenever rows can
  // change meaning without that id moving: the alternate screen entered or left, a resize (rewrap), a full reset.
  std::uint64_t topLineId() const { return lineBase_ + scrollback_.size() - viewportOffset_; }
  // Lines dropped from the front of the scrollback so far: a line's id is this plus its number in findText.
  std::uint64_t lineBase() const { return lineBase_; }
  std::uint64_t screenGeneration() const { return screenGeneration_ + faint_.resets; }
  // Rows whose text moved without their line id moving: a scroll region, or any scroll of the alternate screen
  // (neither reaches the scrollback), and characters inserted or deleted along a row. Each such move takes a new number
  // from a count that only goes up, and stamps the rows it touched (where the text came from and where it went). A
  // selection made when the count was N is over moved text if any of its rows has a stamp above N. One stamp per row
  // of the view (0 for scrollback rows, which never move this way); moveCount() is the count now.
  std::vector<std::uint64_t> viewportMoveStamps() const;
  std::uint64_t moveCount() const { return moveCount_; }

  std::vector<std::vector<TerminalCell>> viewportCells() const;
  std::vector<std::string> viewportLines() const;

  // Text search over every line held: lines 0 .. scrollbackLineCount()-1 are the scrollback (oldest first), then the
  // screen's rows. A match is where the text starts (line and cell column) and how many cells it covers. Searching
  // forward finds the first match at or after (fromLine, fromColumn); backward, the last one before it. Both wrap
  // round the whole buffer, and a fromLine past the end means "from the end" (forward then starts at the top). Case is
  // ignored for ASCII letters when asked. A match lies within one line.
  struct TextMatch {
    std::size_t line = 0;
    std::size_t column = 0;
    std::size_t width = 0;
  };
  std::size_t lineCount() const { return scrollback_.size() + screen_.size(); }
  bool findText(const std::string& needle, std::size_t fromLine, std::size_t fromColumn, bool backwards,
                bool ignoreCase, TextMatch* out) const;

  // Shell integration (OSC 133, as iTerm2, WezTerm and Windows Terminal read it): a shell that marks its prompt (A),
  // the command line (B), the command's output (C) and the end of the command with its exit status (D;n) lets the
  // terminal find prompts and a command's output. Marks on the alternate screen are ignored. Lines are numbered as in
  // findText: the scrollback (oldest first), then the screen's rows.
  struct ShellCommand {
    std::string command;   // the text between B and C (what was typed), trailing spaces dropped
    std::string output;    // the text between C and D, one '\n' between lines, trailing spaces dropped
    int exitStatus = -1;   // D's status, or -1 if the shell didn't give one
    std::size_t promptLine = 0;  // the line the command's prompt (A, or B without one) started on
    std::size_t outputLine = 0;  // the line its output started on
  };
  using CommandFinishedCallback = std::function<void(const ShellCommand&)>;
  void setCommandFinishedCallback(CommandFinishedCallback callback);
  // The lines where prompts start, oldest first (only those still held).
  std::vector<std::size_t> promptLines() const;
  // The most recent command the shell marked as finished; false if none is held (or its output scrolled away).
  bool lastFinishedCommand(ShellCommand* out) const;

  // Hyperlinks a program wrote (OSC 8, as ls --hyperlink, gcc and delta write them): the URI over the cell at a line
  // and column (numbered as in findText), or "" if none. libvterm keeps no link in its cells, so a link is the span
  // the cursor wrote between OSC 8's open and close, and the text that was there then: one whose text has since been
  // overwritten (or moved, on a full-screen program's redraw) no longer counts.
  // With span given, also where the link is: from its first cell up to (not including) toLine, toColumn.
  struct HyperlinkSpan {
    std::size_t fromLine = 0, fromColumn = 0, toLine = 0, toColumn = 0;
  };
  std::string hyperlinkAt(std::size_t line, std::size_t column, HyperlinkSpan* span = nullptr) const;
  bool hasHyperlinks() const { return !links_.empty(); }

  // The working directory a shell reported (OSC 7, a file:// URL), "" until one does.
  using WorkingDirectoryCallback = std::function<void(const std::string& url)>;
  void setWorkingDirectoryCallback(WorkingDirectoryCallback callback);
  const std::string& workingDirectory() const { return workingDirectory_; }

  // A desktop notification a program asked for: OSC 9 (iTerm2's, a body only) or OSC 777;notify;title;body (urxvt's,
  // as foot and WezTerm read it). ConEmu's OSC 9;n;... subcommands (progress and the like) aren't notifications.
  using NotificationCallback = std::function<void(const std::string& title, const std::string& body)>;
  void setNotificationCallback(NotificationCallback callback);

  bool usingAlternateScreen() const { return usingAlternateScreen_; }
  bool hasUsedAlternateScreen() const { return hasUsedAlternateScreen_; }
  bool hasColorSpans() const { return hasColorSpans_; }
  bool hasUnicode() const { return hasUnicode_; }
  bool mouseReportingEnabled() const { return mouseMode_ != 0; }
  bool mouseButtonMotionReportingEnabled() const { return mouseMode_ >= 2; }
  bool mouseAnyMotionReportingEnabled() const { return mouseMode_ >= 3; }
  bool sgrMouseModeEnabled() const { return sgrMouseModeEnabled_; }
  bool alternateScrollModeEnabled() const { return alternateScrollModeEnabled_; }
  bool bracketedPasteEnabled() const { return bracketedPasteEnabled_; }
  bool focusReportingEnabled() const { return focusReportingEnabled_; }

  void getAndClearDirtyRows(std::vector<bool>& out);
  bool fullRedrawPending() const { return fullRedrawPending_; }
  void clearFullRedrawPending() { fullRedrawPending_ = false; }

  void sendInput(const char* bytes, std::size_t length);

private:
  void initVTerm();
  void destroyVTerm();
  void rebuildVisibleCells();
  void rebuildDirtyVisibleCells();
  void rebuildVisibleRow(std::size_t row);
  void snoopPrivateModes(const char* bytes, std::size_t length);
  void syncCursor();
  FaintRewriter faint_;
  std::string partialCharacter_;  // a UTF-8 character the last write ended inside
  void appendScrollback(std::vector<TerminalCell> line, std::size_t wrapWidth);
  std::size_t wrapWidthOfRow(int row, int continuationRow) const;
  // The main screen as it was at some size: its rows, with "" for a cell nothing was written to.
  struct MainScreen {
    std::vector<std::vector<TerminalCell>> rows;
    std::vector<std::size_t> wraps;  // as scrollbackWraps_
    bool continuesScrollback = false;
    std::size_t cursorRow = 0, cursorColumn = 0;
    bool savedIsCursor = false;  // covered by mode 1049, which saves the cursor on the way
  };
  MainScreen captureMainScreen() const;
  std::string penAsSGR() const;
  void loadSavedCursor(int* row, int* column);
  void storeSavedCursor(int row, int column, int liveRow, int liveColumn);
  void rewrap(MainScreen main, std::size_t newColumns, std::size_t newRows);
  void writeToVTerm(const std::string& bytes);
  TerminalCell cellFromVTermOpaque(const void* src) const;
  TerminalCell makeBlankCell() const;
  void markRowDirty(int row);
  void markAllDirty();

  int onDamage(int startRow, int endRow);
  int onMoveCursor(int row, int col, int visible);
  int onSetTermProp(int prop, const void* val);
  int onBell();
  int onResize(int rows, int cols);
  int onScrollbackPush(int cols, const void* cells);
  int onMoveRect(int destStartRow, int destEndRow, int destStartCol, int destEndCol, int srcStartRow, int srcEndRow,
                 int srcStartCol);
  int onScrollbackPop(int cols, void* cells);
  int onScrollbackClear();
  void onOutput(const char* s, std::size_t len);
  int onSelectionSet(int mask, const void* fragmentPtr);
  int onSelectionQuery(int mask);
  int onOSC(int command, const void* fragmentPtr);
  void onShellMark(const std::string& payload);

  // A shell integration mark: where (an id that doesn't change as scrollback is dropped: lineBase_ plus the line's
  // number), which mark, and D's exit status.
  struct ShellMark {
    std::uint64_t lineId = 0;
    std::size_t column = 0;
    char kind = 0;
    int exitStatus = -1;
  };
  std::uint64_t cursorLineId() const { return lineBase_ + scrollback_.size() + cursorRow_; }
  std::string textBetween(std::uint64_t fromId, std::size_t fromColumn, std::uint64_t toId, std::size_t toColumn) const;
  void dropMarksBefore(std::uint64_t lineId);
  bool buildCommand(std::size_t finishIndex, ShellCommand* out) const;
  std::deque<ShellMark> marks_;
  std::vector<ShellMark> finishedPending_;
  std::uint64_t lineBase_ = 0;  // lines dropped from the front of the scrollback so far
  std::uint64_t screenGeneration_ = 0;  // see screenGeneration()
  std::vector<std::uint64_t> rowMoveStamps_;  // one per screen row; see viewportMoveStamps()
  std::uint64_t moveCount_ = 0;
  std::size_t scrollbackPushesBeforeMove_ = 0;  // lines pushed to the scrollback by the scroll whose move comes next
  std::string oscAccumulator_;
  int oscCommand_ = 0;
  CommandFinishedCallback commandFinishedCallback_;

  struct Hyperlink {
    std::uint64_t fromId = 0;
    std::size_t fromColumn = 0;
    std::uint64_t toId = 0;
    std::size_t toColumn = 0;
    std::string uri;
    std::string text;        // what the span held when the link closed
    bool alternate = false;  // written on the alternate screen: dropped when it's left
    bool pending = true;     // closed in this write; its text is read once the screen is current
  };
  void onHyperlink(const std::string& payload);
  void closeHyperlink();
  void readPendingLinks();
  void vtermCursor(std::uint64_t* lineId, std::size_t* column) const;
  std::deque<Hyperlink> links_;
  Hyperlink openLink_;
  bool linkOpen_ = false;
  std::string workingDirectory_;
  WorkingDirectoryCallback workingDirectoryCallback_;
  NotificationCallback notificationCallback_;

  void* vt_ = nullptr;
  void* screenPtr_ = nullptr;

  std::size_t columns_;
  std::size_t rows_;
  std::size_t cursorCol_ = 0;
  std::size_t cursorRow_ = 0;
  bool cursorVisible_ = true;
  bool cursorBlinks_ = true;
  TerminalCursorShape cursorShape_ = TerminalCursorShape::Block;
  bool usingAlternateScreen_ = false;
  bool hasUsedAlternateScreen_ = false;
  bool hasColorSpans_ = false;
  bool hasUnicode_ = false;
  int mouseMode_ = 0;
  bool sgrMouseModeEnabled_ = false;
  bool alternateScrollModeEnabled_ = true;
  bool bracketedPasteEnabled_ = false;
  bool focusReportingEnabled_ = false;
  std::string title_;

  std::vector<std::vector<TerminalCell>> screen_;
  std::vector<std::string> visibleLines_;
  std::deque<std::vector<TerminalCell>> scrollback_;
  // For each scrollback line, how many of its cells the next line continues (its width when it wrapped), or 0.
  std::deque<std::size_t> scrollbackWraps_;
  // While rewrap() rebuilds libvterm's screen: what it pushes is ignored, and what it pops comes from here.
  bool rebuilding_ = false;
  std::vector<std::vector<TerminalCell>> refill_;
  // What a full-screen program covered, kept until it leaves: libvterm cuts the covered screen when the size changes.
  MainScreen covered_;
  bool hasCovered_ = false;
  bool coveredResized_ = false;
  bool growsIntoScrollback_ = true;
  // Where the last resize put the saved cursor (ESC 7): its place in the text, which may be in the scrollback, and the
  // place on the screen libvterm has for it.
  struct {
    bool known = false;
    std::uint64_t lineId = 0;
    std::size_t lineColumn = 0;
    int row = 0, column = 0;
  } movedSave_;
  std::size_t scrollbackLimit_ = 10000;

  std::size_t viewportOffset_ = 0;
  std::vector<bool> dirtyRows_;
  bool fullRedrawPending_ = true;

  OutputCallback outputCallback_;
  TitleCallback titleCallback_;
  BellCallback bellCallback_;
  ClipboardWriteCallback clipboardWriteCallback_;
  ClipboardQueryCallback clipboardQueryCallback_;
  std::string clipboardAccumulator_;
  std::vector<char> clipboardBuffer_;

  enum class SnoopState { Ground, Escape, Csi };
  SnoopState snoopState_ = SnoopState::Ground;
  std::string snoopBuffer_;

  friend struct GridTrampolines;
};

} // namespace cot
