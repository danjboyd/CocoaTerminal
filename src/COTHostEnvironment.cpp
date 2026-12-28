// SPDX-License-Identifier: LGPL-2.1-or-later
#include "COTHostEnvironment.h"

#include <algorithm>

namespace cot {
namespace {

std::string NameOf(const std::string &entry) {
  const auto equals = entry.find('=');
  return equals == std::string::npos ? entry : entry.substr(0, equals);
}

// The value of the last entry named `name` (the one execve's consumers see first is unspecified, so the plan never
// holds duplicates; the last wins here as it does in SpawnPlan's merge).
bool Lookup(const std::vector<std::string> &environment, const std::string &name, std::string &value) {
  bool found = false;
  for (const auto &entry : environment) {
    if (NameOf(entry) == name) {
      value = entry.size() > name.size() ? entry.substr(name.size() + 1) : std::string();
      found = true;
    }
  }
  return found;
}

bool IsShellIdentifier(const std::string &name) {
  if (name.empty()) return false;
  for (char c : name) {
    const bool ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
    if (!ok) return false;
  }
  return true;
}

std::vector<std::string> Words(const std::string &list) {
  std::vector<std::string> words;
  std::string word;
  for (char c : list) {
    if (c == ' ' || c == '\t' || c == '\n') {
      if (!word.empty()) words.push_back(word);
      word.clear();
    } else {
      word.push_back(c);
    }
  }
  if (!word.empty()) words.push_back(word);
  return words;
}

void Set(std::vector<std::string> &environment, const std::string &name, const std::string &value) {
  const std::string entry = name + "=" + value;
  bool replaced = false;
  for (auto &existing : environment)
    if (NameOf(existing) == name) { existing = entry; replaced = true; }
  if (!replaced) environment.push_back(entry);
}

void Remove(std::vector<std::string> &environment, const std::string &name) {
  environment.erase(std::remove_if(environment.begin(), environment.end(),
                                   [&](const std::string &entry) { return NameOf(entry) == name; }),
                    environment.end());
}

bool IsLauncherVariable(const std::string &name) {
  if (name.compare(0, 8, "GP_HOST_") == 0) return true;
  for (const char *exact : {"APPDIR", "APPIMAGE", "ARGV0", "OWD", "GP_USER_RUNTIME_DIR"})
    if (name == exact) return true;
  return false;
}

}  // namespace

HostEnvironment RestoreHostEnvironment(const std::vector<std::string> &environment,
                                       const std::set<std::string> &deliberate) {
  HostEnvironment result;
  result.environment = environment;
  std::string vars;
  if (!Lookup(environment, "GP_HOST_VARS", vars)) return result;  // not started by gnustep-packager's AppRun
  result.applied = true;

  for (const auto &name : Words(vars)) {
    if (!IsShellIdentifier(name) || deliberate.count(name)) continue;
    std::string value;
    if (Lookup(environment, "GP_HOST_" + name, value)) Set(result.environment, name, value);
  }
  std::string unset;
  if (Lookup(environment, "GP_HOST_UNSET", unset)) {
    for (const auto &name : Words(unset)) {
      if (!IsShellIdentifier(name) || deliberate.count(name)) continue;
      Remove(result.environment, name);
    }
  }
  Lookup(environment, "GP_HOST_PWD", result.workingDirectory);
  result.environment.erase(std::remove_if(result.environment.begin(), result.environment.end(),
                                          [](const std::string &entry) { return IsLauncherVariable(NameOf(entry)); }),
                           result.environment.end());
  return result;
}

}  // namespace cot
