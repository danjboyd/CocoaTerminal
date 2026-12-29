// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

// CocoaTerminal.app v1.1 tabs (app/TABS-DESIGN.md): the window's list of tabs, which one is shown, and what the strip
// shows, as plain data with no views or sessions. The window controller owns one per window and maps each tab id to
// its view and session; nothing here is wired into the app yet.
//
// Choices the design note leaves open, made here so they can be tested and changed in one place:
// - A new tab goes right after the selected one and is selected (as a browser opening a tab from the current one).
// - Closing the selected tab selects the one to its right, or to its left when it was last.
// - Tab N (1-8) is the Nth tab; Tab 9 is the last, whatever the count (as browsers and Windows Terminal do).
// - Next/previous wrap around.

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace cot {

class TabModel {
public:
  using TabId = std::uint64_t;  // never 0; never reused within one model
  static constexpr TabId NoTab = 0;

  struct Tab {
    TabId id = NoTab;
    std::string title;      // what the session's program set (OSC 0/2); empty: none yet
    std::string shellName;  // the shell's name, shown while there's no title
    bool marked = false;    // output or a bell while hidden: the strip shows a dot
  };

  // Adds a tab after the selected one (first tab: at 0) and selects it. Returns its id.
  TabId add(const std::string &shellName);

  // Removes a tab. Returns false for an id that isn't here. When it was selected, the next selection follows the rule
  // above; the model is empty after the last one (the window then closes).
  bool close(TabId id);

  bool select(TabId id);
  // 1-9 as the shortcuts number them (9: the last tab). false when there's no such tab.
  bool selectNumber(int number);
  void selectNext();
  void selectPrevious();

  // Moves a tab to `index` (clamped to the end), keeping it selected if it was. false for an unknown id.
  bool move(TabId id, std::size_t index);

  // The session's program set a title.
  bool setTitle(TabId id, const std::string &title);
  // Output or a bell in a tab: marks it unless it's the one shown.
  bool noteActivity(TabId id);

  std::size_t count() const { return tabs_.size(); }
  bool empty() const { return tabs_.empty(); }
  TabId selected() const { return selected_; }
  std::size_t indexOf(TabId id) const;  // count() when absent
  const Tab *tab(TabId id) const;
  const std::vector<Tab> &tabs() const { return tabs_; }

  // The strip is shown only with two or more tabs, so one tab looks as v1 did.
  bool stripVisible() const { return tabs_.size() >= 2; }
  // A tab's label: its title, else its shell's name.
  std::string label(TabId id) const;
  // The window's title follows the selected tab's label.
  std::string windowTitle() const { return label(selected_); }

private:
  Tab *find(TabId id);
  void selectAt(std::size_t index);

  std::vector<Tab> tabs_;
  TabId selected_ = NoTab;
  TabId nextId_ = 1;
};

}  // namespace cot
