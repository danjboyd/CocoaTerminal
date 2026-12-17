// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// No text is lost or repeated when a Windows console is resized. The console wraps its screen again and sends it, but
// not the rows that no longer fit at the top, so the grid has to work those out and keep them.

#include "COTConPTY.h"
#include "COTTerminalGrid.h"

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <atomic>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

// Line n: a tag and text no other line has, 20 to 200 cells long, every third one in double-width characters.
static std::string lineText(int n) {
  char tag[8];
  std::snprintf(tag, sizeof(tag), "#%03d:", n);
  std::string text = tag;
  unsigned state = (unsigned)n * 7919u + 1u;
  const int lengths[] = {20, 75, 80, 200, 40, 150};
  for (int cells = 5; cells < lengths[n % 6]; cells++) {
    state = state * 1103515245u + 12345u;
    if (n % 3 == 2) {
      const unsigned c = 0x4e00 + (state >> 16) % 0x2000;
      text += {(char)(0xe0 | (c >> 12)), (char)(0x80 | ((c >> 6) & 63)), (char)(0x80 | (c & 63))};
      cells++;
    } else {
      text += (char)('a' + (state >> 16) % 26);
    }
  }
  return text;
}

static const int kLines = 60;

int main(int argc, char **argv) {
  if (argc > 1 && std::strcmp(argv[1], "--print") == 0) {
    SetConsoleOutputCP(CP_UTF8);
    for (int i = 0; i < kLines; i++) {
      const std::string text = lineText(i) + "\r\n";
      DWORD written = 0;
      WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), text.data(), (DWORD)text.size(), &written, NULL);
    }
    Sleep(60000);
    return 0;
  }
  char self[MAX_PATH];
  GetModuleFileNameA(NULL, self, MAX_PATH);

  const std::vector<std::vector<std::pair<int, int>>> cases = {
    {{40, 24}, {80, 24}}, {{20, 24}, {81, 24}}, {{61, 24}, {41, 24}, {100, 24}}, {{120, 24}, {80, 24}},
    {{80, 12}, {80, 30}}, {{30, 35}, {81, 28}}, {{37, 35}, {113, 16}, {43, 25}, {77, 8}, {130, 42}},
  };
  int failures = 0;
  for (const auto &sizes : cases) {
    std::mutex mutex;
    cot::TerminalGrid grid(80, 24);
    grid.setGrowsIntoScrollback(false);
    std::atomic<ULONGLONG> last{GetTickCount64()};
    // All the text held, oldest first, without blanks.
    auto held = [&] {
      std::string text;
      auto add = [&text](const std::vector<cot::TerminalCell> &cells) {
        for (const auto &cell : cells) {
          if (!cell.continuation && cell.text != " ") text += cell.text;
        }
      };
      std::lock_guard<std::mutex> lock(mutex);
      for (std::size_t i = 0; i < grid.scrollbackLineCount(); i++) add(grid.scrollbackLine(i));
      for (const auto &row : grid.visibleCells()) add(row);
      return text;
    };
    auto settle = [&] {
      while (GetTickCount64() - last < 500) Sleep(20);
    };
    cot::ConPTYProcess::Callbacks callbacks;
    callbacks.output = [&](const char *bytes, std::size_t length) {
      std::lock_guard<std::mutex> lock(mutex);
      grid.ingest(bytes, length);
      last = GetTickCount64();
    };
    callbacks.exited = [](std::uint32_t) {};
    std::string error;
    auto process = cot::ConPTYProcess::spawn({self, "--print"}, {}, "", 80, 24, callbacks, &error);
    if (!process) {
      std::fprintf(stderr, "FAIL: %s\n", error.c_str());
      return 1;
    }
    const std::string end = lineText(kLines - 1);
    for (int i = 0; i < 200 && held().find(end) == std::string::npos; i++) Sleep(50);
    settle();
    std::string name = "80x24";
    for (const auto &size : sizes) {
      {
        std::lock_guard<std::mutex> lock(mutex);
        grid.resize((std::size_t)size.first, (std::size_t)size.second);
      }
      process->resize((unsigned)size.first, (unsigned)size.second);
      last = GetTickCount64();
      settle();
      name += " to " + std::to_string(size.first) + "x" + std::to_string(size.second);
      const std::string text = held();
      std::size_t from = 0;
      for (int i = 0; i < kLines; i++) {
        const std::string line = lineText(i);
        const std::size_t at = text.find(line, from);
        if (at == std::string::npos || text.find(line.substr(0, 5)) != text.rfind(line.substr(0, 5))) {
          std::fprintf(stderr, "FAIL: %s: line %d is %s\n", name.c_str(), i, at == std::string::npos ? "lost" : "repeated");
          failures++;
        } else {
          from = at + line.size();
        }
      }
    }
    process->terminate();
  }
  if (failures > 0) return 1;
  std::printf("COTConPTYResizeTests passed\n");
  return 0;
}
