// SPDX-License-Identifier: LGPL-2.1-or-later
// cot::RestoreHostEnvironment: the shell started from a gnustep-packager AppImage gets the host's environment back
// (launch contract v0.1.22). Pure strings: no process, file, GUI or network. Runs on every platform.
#include "COTHostEnvironment.h"

#include <algorithm>
#include <iostream>
#include <string>
#include <vector>

using namespace cot;
static int failures = 0;
static int checks = 0;
#define EXPECT(cond, msg)                                              \
  do {                                                                 \
    ++checks;                                                          \
    if (!(cond)) {                                                     \
      std::cerr << "FAIL line " << __LINE__ << ": " << msg << "\n";   \
      ++failures;                                                      \
    }                                                                  \
  } while (0)

static bool Has(const HostEnvironment &r, const std::string &entry) {
  return std::find(r.environment.begin(), r.environment.end(), entry) != r.environment.end();
}
static bool HasName(const HostEnvironment &r, const std::string &name) {
  for (const auto &e : r.environment)
    if (e.compare(0, name.size() + 1, name + "=") == 0 || e == name) return true;
  return false;
}

// What AppRun leaves in the app's environment on a typical launch.
static std::vector<std::string> AppImageEnvironment() {
  return {
      "HOME=/home/d",
      "PATH=/tmp/.mount_X/runtime/bin:/tmp/.mount_X/runtime/System/Tools:/usr/local/bin:/usr/bin",
      "LD_LIBRARY_PATH=/tmp/.mount_X/runtime/lib:/tmp/.mount_X/runtime/System/Library/Libraries",
      "GNUSTEP_CONFIG_FILE=/tmp/.mount_X/runtime/System/GNUstep.conf",
      "FONTCONFIG_FILE=/tmp/.mount_X/fonts.conf",
      "FONTCONFIG_PATH=",
      "LANG=en_US.UTF-8",
      "GP_HOST_VARS=PATH LD_LIBRARY_PATH GNUSTEP_CONFIG_FILE FONTCONFIG_FILE FONTCONFIG_PATH",
      "GP_HOST_PATH=/usr/local/bin:/usr/bin",
      "GP_HOST_FONTCONFIG_PATH=/etc/fonts/extra",
      "GP_HOST_UNSET= LD_LIBRARY_PATH GNUSTEP_CONFIG_FILE FONTCONFIG_FILE",
      "GP_HOST_PWD=/home/d/projects",
      "GP_USER_RUNTIME_DIR=/run/user/1000/gp",
      "APPDIR=/tmp/.mount_X",
      "APPIMAGE=/home/d/CocoaTerminal.AppImage",
      "ARGV0=CocoaTerminal.AppImage",
      "OWD=/home/d/projects",
  };
}

int main() {
  // C1. Not started by AppRun (no GP_HOST_VARS): nothing changes, not even look-alike names.
  {
    std::vector<std::string> plain = {"PATH=/usr/bin", "APPDIR=/opt/mine", "GP_HOST_PATH=/x", "LD_LIBRARY_PATH=/l"};
    HostEnvironment r = RestoreHostEnvironment(plain, {});
    EXPECT(!r.applied, "C1 applied without GP_HOST_VARS");
    EXPECT(r.environment == plain, "C1 environment changed without GP_HOST_VARS");
    EXPECT(r.workingDirectory.empty(), "C1 working directory set without GP_HOST_VARS");
  }

  // C2. The typical launch: set, set to empty, unset, launcher variables dropped, unrelated ones kept.
  {
    HostEnvironment r = RestoreHostEnvironment(AppImageEnvironment(), {});
    EXPECT(r.applied, "C2 not applied");
    EXPECT(Has(r, "PATH=/usr/local/bin:/usr/bin"), "C2 PATH not restored to the host value");
    EXPECT(!HasName(r, "LD_LIBRARY_PATH"), "C2 LD_LIBRARY_PATH (unset on host) still present");
    EXPECT(!HasName(r, "GNUSTEP_CONFIG_FILE"), "C2 GNUSTEP_CONFIG_FILE (unset on host) still present");
    EXPECT(!HasName(r, "FONTCONFIG_FILE"), "C2 FONTCONFIG_FILE (unset on host) still present");
    EXPECT(Has(r, "FONTCONFIG_PATH=/etc/fonts/extra"), "C2 FONTCONFIG_PATH not restored");
    EXPECT(Has(r, "HOME=/home/d") && Has(r, "LANG=en_US.UTF-8"), "C2 unrelated variables lost");
    for (const char *gone : {"GP_HOST_VARS", "GP_HOST_PATH", "GP_HOST_FONTCONFIG_PATH", "GP_HOST_UNSET", "GP_HOST_PWD",
                             "GP_USER_RUNTIME_DIR", "APPDIR", "APPIMAGE", "ARGV0", "OWD"})
      EXPECT(!HasName(r, gone), "C2 launcher variable left: " << gone);
    EXPECT(r.workingDirectory == "/home/d/projects", "C2 GP_HOST_PWD not reported");
    EXPECT(r.environment.size() == 4, "C2 expected exactly HOME, PATH, FONTCONFIG_PATH, LANG; got "
                                          << r.environment.size());
  }

  // C3. Absent versus empty: GP_HOST_<name>= (empty) sets the name to empty; no GP_HOST_<name> leaves it alone.
  {
    std::vector<std::string> env = {"GP_HOST_VARS=EMPTYME LEAVEME", "EMPTYME=/bundle", "LEAVEME=/bundle2",
                                    "GP_HOST_EMPTYME="};
    HostEnvironment r = RestoreHostEnvironment(env, {});
    EXPECT(Has(r, "EMPTYME="), "C3 empty host value did not set the name to empty");
    EXPECT(Has(r, "LEAVEME=/bundle2"), "C3 name without a GP_HOST_ value was changed");
  }

  // C4. A name in both lists: UNSET wins, even when its saved value is non-empty or empty.
  {
    std::vector<std::string> env = {"GP_HOST_VARS=BOTH BOTHEMPTY", "GP_HOST_UNSET=BOTH BOTHEMPTY", "BOTH=/b",
                                    "GP_HOST_BOTH=/host", "BOTHEMPTY=/c", "GP_HOST_BOTHEMPTY="};
    HostEnvironment r = RestoreHostEnvironment(env, {});
    EXPECT(!HasName(r, "BOTH"), "C4 BOTH should be unset (UNSET wins)");
    EXPECT(!HasName(r, "BOTHEMPTY"), "C4 BOTHEMPTY should be unset (UNSET wins over empty)");
  }

  // C5. Invalid names in either list are skipped; valid neighbours still apply.
  {
    std::vector<std::string> env = {"GP_HOST_VARS=BAD-NAME OK", "GP_HOST_UNSET=X.Y", "OK=/bundle", "GP_HOST_OK=/host",
                                    "BAD-NAME=keep", "GP_HOST_BAD-NAME=host", "X.Y=keep"};
    HostEnvironment r = RestoreHostEnvironment(env, {});
    EXPECT(Has(r, "OK=/host"), "C5 valid name next to an invalid one not restored");
    EXPECT(Has(r, "BAD-NAME=keep"), "C5 invalid name in GP_HOST_VARS was applied");
    EXPECT(Has(r, "X.Y=keep"), "C5 invalid name in GP_HOST_UNSET was removed");
    EXPECT(!HasName(r, "GP_HOST_BAD-NAME"), "C5 GP_HOST_ entry with an invalid suffix left behind");
  }

  // C6. Values the user configured on purpose are kept in both steps.
  {
    std::vector<std::string> env = AppImageEnvironment();
    for (auto &e : env)
      if (e.compare(0, 5, "PATH=") == 0) e = "PATH=/my/tools:/usr/bin";
    env.push_back("LD_LIBRARY_PATH=/my/libs");  // a later duplicate, as an override would leave it
    env.erase(std::remove(env.begin(), env.end(),
                          std::string("LD_LIBRARY_PATH=/tmp/.mount_X/runtime/lib:/tmp/.mount_X/runtime/System/Library/"
                                      "Libraries")),
              env.end());
    HostEnvironment r = RestoreHostEnvironment(env, {"PATH", "LD_LIBRARY_PATH"});
    EXPECT(Has(r, "PATH=/my/tools:/usr/bin"), "C6 deliberate PATH replaced by the host value");
    EXPECT(Has(r, "LD_LIBRARY_PATH=/my/libs"), "C6 deliberate LD_LIBRARY_PATH unset");
    EXPECT(!HasName(r, "GNUSTEP_CONFIG_FILE"), "C6 non-deliberate names still restored");
  }

  // C7. Spacing: leading, repeated and trailing spaces in the lists; an empty GP_HOST_UNSET.
  {
    std::vector<std::string> env = {"GP_HOST_VARS=  A   B ", "GP_HOST_UNSET=", "A=1", "B=2", "GP_HOST_A=a",
                                    "GP_HOST_B=b"};
    HostEnvironment r = RestoreHostEnvironment(env, {});
    EXPECT(Has(r, "A=a") && Has(r, "B=b"), "C7 spaced list not parsed");
    EXPECT(r.environment.size() == 2, "C7 expected exactly A and B");
    EXPECT(r.workingDirectory.empty(), "C7 working directory without GP_HOST_PWD");
  }

  // C8. A saved name the app didn't have is added (the host had it, the app's environment lost it).
  {
    std::vector<std::string> env = {"GP_HOST_VARS=XDG_DATA_DIRS", "GP_HOST_XDG_DATA_DIRS=/usr/share"};
    HostEnvironment r = RestoreHostEnvironment(env, {});
    EXPECT(Has(r, "XDG_DATA_DIRS=/usr/share"), "C8 saved name missing from the app environment not added");
  }

  // C9. Order of the untouched entries is kept.
  {
    std::vector<std::string> env = {"Z=1", "GP_HOST_VARS=", "A=2", "M=3"};
    HostEnvironment r = RestoreHostEnvironment(env, {});
    EXPECT((r.environment == std::vector<std::string>{"Z=1", "A=2", "M=3"}), "C9 order or content changed");
  }

  std::cout << "COTHostEnvironmentTests: " << checks << " checks, " << failures << " failed\n";
  return failures == 0 ? 0 : 1;
}
