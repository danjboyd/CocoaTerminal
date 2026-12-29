// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

// The v1.1 tab model (app/COTTabModel.h, app/TABS-DESIGN.md "Tests: Windowless"): add, close, select, reorder, which
// tab is selected after a close, numbered and wrapping selection, activity marks, labels and when the strip shows.
// Plain data: no window, view, session or shell.
//
// Exit 0: every check right; 1: one failed.

#include "COTTabModel.h"

#include <cstdio>
#include <string>
#include <vector>

using cot::TabModel;

static int checks;
static int failures;

static void Check(bool ok, const char *name) {
  ++checks;
  if (!ok) {
    ++failures;
    std::printf("FAIL: %s\n", name);
  }
}

// The tabs' ids in order, for comparing whole lists.
static std::vector<TabModel::TabId> Order(const TabModel &model) {
  std::vector<TabModel::TabId> ids;
  for (const TabModel::Tab &tab : model.tabs()) ids.push_back(tab.id);
  return ids;
}

int main() {
  // E1: an empty model: nothing selected, no strip, nothing to select.
  {
    TabModel model;
    Check(model.empty() && model.selected() == TabModel::NoTab && !model.stripVisible(), "E1 empty model");
    model.selectNext();
    model.selectPrevious();
    Check(!model.selectNumber(1) && !model.selectNumber(9) && model.selected() == TabModel::NoTab,
          "E1 nothing to select");
    Check(!model.close(1) && !model.select(1) && !model.setTitle(1, "x") && !model.noteActivity(1) &&
            !model.move(1, 0),
          "E1 unknown ids are refused");
    Check(model.windowTitle().empty(), "E1 no window title");
  }

  // A1: the first tab looks like v1: selected, no strip. The second shows the strip.
  TabModel model;
  TabModel::TabId a = model.add("sh");
  Check(a != TabModel::NoTab && model.count() == 1 && model.selected() == a && !model.stripVisible(),
        "A1 one tab: selected, strip hidden");
  TabModel::TabId b = model.add("bash");
  Check(model.count() == 2 && model.selected() == b && model.stripVisible(), "A1 two tabs: new one selected, strip shown");
  Check(a != b, "A1 ids differ");

  // A2: a new tab goes right after the selected one, not at the end.
  model.select(a);
  TabModel::TabId c = model.add("zsh");  // a c b
  Check((Order(model) == std::vector<TabModel::TabId>{a, c, b}) && model.selected() == c,
        "A2 new tab after the selected one");

  // S1: numbered selection: 1-8 by position, 9 the last; a number past the end is refused and changes nothing.
  Check(model.selectNumber(1) && model.selected() == a, "S1 Tab 1");
  Check(model.selectNumber(3) && model.selected() == b, "S1 Tab 3");
  Check(model.selectNumber(9) && model.selected() == b, "S1 Tab 9 is the last");
  Check(!model.selectNumber(4) && model.selected() == b, "S1 Tab 4 of 3 is refused");
  Check(!model.selectNumber(0) && !model.selectNumber(10) && model.selected() == b, "S1 0 and 10 aren't tabs");

  // S2: next and previous wrap around.
  model.selectNext();
  Check(model.selected() == a, "S2 next from the last is the first");
  model.selectPrevious();
  Check(model.selected() == b, "S2 previous from the first is the last");
  model.selectPrevious();
  Check(model.selected() == c, "S2 previous");

  // L1: labels: the shell's name until the program sets a title; the window title follows the selected tab.
  Check(model.label(c) == "zsh" && model.windowTitle() == "zsh", "L1 shell name before a title");
  Check(model.setTitle(c, "vim notes.txt") && model.label(c) == "vim notes.txt" &&
          model.windowTitle() == "vim notes.txt",
        "L1 the title once set");
  Check(model.setTitle(c, "") && model.label(c) == "zsh", "L1 an empty title falls back to the shell name");
  model.setTitle(a, "make");
  Check(model.windowTitle() == "zsh" && model.label(a) == "make", "L1 another tab's title isn't the window's");

  // M1: activity marks a hidden tab, never the shown one, and selecting it clears the mark.
  Check(model.noteActivity(a) && model.tab(a)->marked, "M1 output in a hidden tab marks it");
  Check(model.noteActivity(c) && !model.tab(c)->marked, "M1 the shown tab isn't marked");
  model.select(a);
  Check(!model.tab(a)->marked, "M1 selecting a tab clears its mark");
  model.noteActivity(b);
  model.selectNext();  // a c b: from a to c, b stays marked
  Check(model.selected() == c && model.tab(b)->marked, "M1 a mark stays until that tab is selected");
  model.selectNumber(9);
  Check(!model.tab(b)->marked, "M1 and goes when it is, however it's reached");

  // R1: reordering keeps the selection with its tab, clamps past the end, and refuses unknown ids.
  model.select(c);  // a c b
  Check(model.move(c, 0) && (Order(model) == std::vector<TabModel::TabId>{c, a, b}) && model.selected() == c,
        "R1 move the selected tab to the front");
  Check(model.move(c, 99) && (Order(model) == std::vector<TabModel::TabId>{a, b, c}) && model.selected() == c,
        "R1 past the end means last");
  Check(model.move(a, 1) && (Order(model) == std::vector<TabModel::TabId>{b, a, c}) && model.selected() == c,
        "R1 moving another tab leaves the selection");
  Check(!model.move(12345, 0) && (Order(model) == std::vector<TabModel::TabId>{b, a, c}), "R1 unknown id refused");

  // C1: closing a tab that isn't selected keeps the selection.
  TabModel::TabId d = model.add("fish");  // b a c d, d selected
  model.select(a);
  Check(model.close(d) && model.selected() == a && (Order(model) == std::vector<TabModel::TabId>{b, a, c}),
        "C1 closing a hidden tab keeps the selection");

  // C2: closing the selected tab selects the one to its right...
  Check(model.close(a) && model.selected() == c && (Order(model) == std::vector<TabModel::TabId>{b, c}),
        "C2 closing the selected tab selects its right neighbour");
  // ...or, when it was last, the one to its left.
  Check(model.close(c) && model.selected() == b && model.count() == 1, "C2 closing the last selected tab selects its left");

  // C3: back to one tab: the strip goes. Closing it empties the model (the window closes).
  Check(!model.stripVisible(), "C3 one tab left: strip hidden again");
  Check(!model.close(a), "C3 a closed tab can't be closed again");
  Check(model.close(b) && model.empty() && model.selected() == TabModel::NoTab, "C3 closing the last tab empties it");

  // I1: ids are never reused, so a stale id from a closed tab can't reach a new one.
  TabModel::TabId e = model.add("sh");
  Check(e != a && e != b && e != c && e != d, "I1 a new tab has a new id");
  Check(!model.select(a) && model.selected() == e, "I1 a closed tab's id selects nothing");

  // C4: a marked tab that gets selected by a close has its mark cleared.
  TabModel::TabId f = model.add("sh");  // e f, f selected
  model.select(e);
  model.noteActivity(f);
  Check(model.tab(f)->marked, "C4 f marked while hidden");
  model.close(e);
  Check(model.selected() == f && !model.tab(f)->marked, "C4 selected by a close: mark cleared");

  std::printf("COTTabModelTests: %d checks, %d failed\n", checks, failures);
  return failures > 0 ? 1 : 0;
}
