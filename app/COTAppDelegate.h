// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2026 Daniel Boyd

#pragma once

#import <AppKit/AppKit.h>

#import "COTTerminalWindowController.h"

NS_ASSUME_NONNULL_BEGIN

@interface COTAppDelegate : NSObject <NSApplicationDelegate, COTTerminalWindowControllerOwner>
- (IBAction)newWindow:(nullable id)sender;
- (IBAction)showPreferences:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
