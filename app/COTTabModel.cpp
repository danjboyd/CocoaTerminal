// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#include "COTTabModel.h"

#include <algorithm>

namespace cot {

std::size_t TabModel::indexOf(TabId id) const {
  for (std::size_t i = 0; i < tabs_.size(); ++i) {
    if (tabs_[i].id == id) return i;
  }
  return tabs_.size();
}

const TabModel::Tab *TabModel::tab(TabId id) const {
  std::size_t index = indexOf(id);
  return index < tabs_.size() ? &tabs_[index] : nullptr;
}

TabModel::Tab *TabModel::find(TabId id) {
  std::size_t index = indexOf(id);
  return index < tabs_.size() ? &tabs_[index] : nullptr;
}

void TabModel::selectAt(std::size_t index) {
  if (index >= tabs_.size()) {
    selected_ = NoTab;
    return;
  }
  selected_ = tabs_[index].id;
  tabs_[index].marked = false;  // seen now
}

TabModel::TabId TabModel::add(const std::string &shellName) {
  Tab tab;
  tab.id = nextId_++;
  tab.shellName = shellName;
  std::size_t at = tabs_.empty() ? 0 : indexOf(selected_) + 1;
  if (at > tabs_.size()) at = tabs_.size();
  tabs_.insert(tabs_.begin() + static_cast<std::ptrdiff_t>(at), tab);
  selectAt(at);
  return tab.id;
}

bool TabModel::close(TabId id) {
  std::size_t index = indexOf(id);
  if (index >= tabs_.size()) return false;
  bool wasSelected = selected_ == id;
  tabs_.erase(tabs_.begin() + static_cast<std::ptrdiff_t>(index));
  if (tabs_.empty()) {
    selected_ = NoTab;
  } else if (wasSelected) {
    selectAt(index < tabs_.size() ? index : tabs_.size() - 1);  // the one to the right, else the new last
  }
  return true;
}

bool TabModel::select(TabId id) {
  std::size_t index = indexOf(id);
  if (index >= tabs_.size()) return false;
  selectAt(index);
  return true;
}

bool TabModel::selectNumber(int number) {
  if (number < 1 || number > 9 || tabs_.empty()) return false;
  if (number == 9) {
    selectAt(tabs_.size() - 1);
    return true;
  }
  std::size_t index = static_cast<std::size_t>(number - 1);
  if (index >= tabs_.size()) return false;
  selectAt(index);
  return true;
}

void TabModel::selectNext() {
  if (tabs_.empty()) return;
  selectAt((indexOf(selected_) + 1) % tabs_.size());
}

void TabModel::selectPrevious() {
  if (tabs_.empty()) return;
  std::size_t index = indexOf(selected_);
  selectAt(index == 0 ? tabs_.size() - 1 : index - 1);
}

bool TabModel::move(TabId id, std::size_t index) {
  std::size_t from = indexOf(id);
  if (from >= tabs_.size()) return false;
  Tab tab = tabs_[from];
  tabs_.erase(tabs_.begin() + static_cast<std::ptrdiff_t>(from));
  std::size_t to = std::min(index, tabs_.size());
  tabs_.insert(tabs_.begin() + static_cast<std::ptrdiff_t>(to), tab);
  return true;  // selection is by id, so it stays with the tab
}

bool TabModel::setTitle(TabId id, const std::string &title) {
  Tab *tab = find(id);
  if (tab == nullptr) return false;
  tab->title = title;
  return true;
}

bool TabModel::noteActivity(TabId id) {
  Tab *tab = find(id);
  if (tab == nullptr) return false;
  if (id != selected_) tab->marked = true;
  return true;
}

std::string TabModel::label(TabId id) const {
  const Tab *tab = this->tab(id);
  if (tab == nullptr) return std::string();
  return tab->title.empty() ? tab->shellName : tab->title;
}

}  // namespace cot
