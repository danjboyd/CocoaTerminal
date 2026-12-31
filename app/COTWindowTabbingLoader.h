// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

// Apple's window tabbing for a theme that doesn't have it (GNUstep's own, Cromatica): loads the module beside the
// executable that holds gnustep-window-tabbing and installs it. Call it after NSApplication has loaded the theme. A
// theme that brings its own copy (Adwaita, WinUITheme) has installed it already, and the module is then never loaded,
// so only one copy of those classes exists. COCOATERMINAL_TABS=strip keeps the app's own tab strip instead. When the
// module can't be loaded, it says so on stderr and the app uses its tab strip.
#ifdef __cplusplus
extern "C" {
#endif
void COTLoadWindowTabbing(void);
#ifdef __cplusplus
}
#endif
