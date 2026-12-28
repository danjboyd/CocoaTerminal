// SPDX-License-Identifier: LGPL-2.1-or-later
// Undoing an AppImage's launch environment for the shell a terminal starts.
//
// gnustep-packager's AppRun (launch contract, v0.1.22) prepends its own PATH and LD_LIBRARY_PATH and sets GNUstep and
// fontconfig variables so the app finds its bundled runtime. A shell started from the app must not inherit them, or
// programs typed there would load the bundled libraries. AppRun saves what it changed: GP_HOST_VARS lists the names
// it saved (space separated), GP_HOST_<name> holds each host value ("" means set to empty), GP_HOST_UNSET lists the
// names that were unset on the host, and GP_HOST_PWD the host's working directory.
//
// Plain strings in and out, no system calls, so it is tested on every platform.
#pragma once
#include <set>
#include <string>
#include <vector>

namespace cot {

struct HostEnvironment {
  std::vector<std::string> environment;  // NAME=value entries, in their original order
  std::string workingDirectory;          // GP_HOST_PWD, or empty when the contract gave none
  bool applied = false;                  // false: no GP_HOST_VARS, so `environment` is the input unchanged
};

// Applies the contract to a final, merged child environment. Without GP_HOST_VARS nothing changes. Otherwise, in
// order: each valid name in GP_HOST_VARS whose GP_HOST_<name> is present gets that value; each valid name in
// GP_HOST_UNSET is removed (after the first step, so it wins); then every GP_HOST_* variable, APPDIR, APPIMAGE, ARGV0,
// OWD and GP_USER_RUNTIME_DIR is removed. A name is valid when it is non-empty and only [A-Za-z0-9_]. Names in
// `deliberate` (values the user configured on purpose) are left as they are in both steps.
HostEnvironment RestoreHostEnvironment(const std::vector<std::string> &environment,
                                       const std::set<std::string> &deliberate);

}  // namespace cot
