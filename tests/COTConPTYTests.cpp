// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// Ending a shell on Windows doesn't wait for what the shell started: here, a program (this one again) that ignores its
// console closing, which Windows allows 5 seconds. And no callback runs after terminate().

#include "COTConPTY.h"

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <atomic>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>

static BOOL WINAPI IgnoreClose(DWORD) {
  Sleep(30000);
  return TRUE;
}

int main(int argc, char **argv) {
  if (argc > 1 && std::strcmp(argv[1], "--ignore-close") == 0) {
    SetConsoleCtrlHandler(IgnoreClose, TRUE);
    std::puts("ready");
    std::fflush(stdout);
    Sleep(30000);
    return 0;
  }
  char self[MAX_PATH];
  GetModuleFileNameA(NULL, self, MAX_PATH);

  std::mutex mutex;
  std::string output;
  std::atomic<bool> ended{false}, late{false};
  cot::ConPTYProcess::Callbacks callbacks;
  callbacks.output = [&](const char *bytes, std::size_t length) {
    if (ended) late = true;
    std::lock_guard<std::mutex> lock(mutex);
    output.append(bytes, length);
  };
  callbacks.exited = [&](std::uint32_t) {
    if (ended) late = true;
  };
  std::string error;
  auto process = cot::ConPTYProcess::spawn({"cmd.exe", "/k", self, "--ignore-close"}, {}, "", 80, 24, callbacks, &error);
  if (!process) {
    std::fprintf(stderr, "FAIL: %s\n", error.c_str());
    return 1;
  }
  bool ready = false;
  for (int i = 0; i < 200 && !ready; i++) {
    Sleep(100);
    std::lock_guard<std::mutex> lock(mutex);
    ready = output.find("ready") != std::string::npos;
  }
  if (!ready) {
    std::fprintf(stderr, "FAIL: the shell's program didn't start: %s\n", output.c_str());
    return 1;
  }
  ULONGLONG start = GetTickCount64();
  process->terminate();
  ended = true;
  process->resize(100, 30);
  bool wrote = process->write("x", 1);
  process.reset();
  ULONGLONG took = GetTickCount64() - start;
  Sleep(7000);  // until the console has closed
  if (took > 2000 || wrote || late) {
    std::fprintf(stderr, "FAIL: ending the shell took %d ms%s%s\n", (int)took, wrote ? ", and it took input after" : "",
                 late ? ", and a callback ran after" : "");
    return 1;
  }
  std::printf("COTConPTYTests passed (%d ms)\n", (int)took);
  return 0;
}
