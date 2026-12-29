// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd
//
// Opening a clicked link with the desktop's opener (xdg-open) on Linux and the other non-Apple Unixes.
//
// Inside a gnustep-packager AppImage the app runs with the AppImage's PATH, LD_LIBRARY_PATH and GNUstep variables. A
// program started from the app inherits them, so xdg-open, and the browser it starts, would load the bundled
// libraries. The shell gets the user's environment back through cot::RestoreHostEnvironment (src/COTHostEnvironment.h);
// the link opener gets the same treatment here. Outside an AppImage (no GP_HOST_VARS) nothing changes: the task
// inherits the app's environment and directory, as before.
#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The environment and directory a link opener should get, from the app's own environment. Returns NO, with both
// outputs nil, when the app wasn't started by gnustep-packager's AppRun: then the opener inherits the app's.
// Otherwise YES, with *environment the restored host environment (GP_HOST_VARS values back, GP_HOST_UNSET names
// removed, GP_HOST_*, APPDIR, APPIMAGE, ARGV0, OWD and GP_USER_RUNTIME_DIR removed) and *directory the host's
// working directory (GP_HOST_PWD) when it names an existing directory, else nil.
BOOL COTLinkOpenEnvironment(NSDictionary<NSString *, NSString *> *appEnvironment,
                            NSDictionary<NSString *, NSString *> *_Nullable *_Nonnull environment,
                            NSString *_Nullable *_Nonnull directory);

// An unlaunched task that opens `url` with /usr/bin/xdg-open, set up by COTLinkOpenEnvironment from
// `appEnvironment` (the caller passes [[NSProcessInfo processInfo] environment]). The caller launches it.
NSTask *COTMakeLinkOpenTask(NSURL *url, NSDictionary<NSString *, NSString *> *appEnvironment);

NS_ASSUME_NONNULL_END
