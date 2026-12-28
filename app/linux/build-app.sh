#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
# Builds CocoaTerminal.app's executable for the Linux AppImage (gnustep-packager pipeline.build). Run from the repo
# root with GNUstep's environment loaded (GNUstep.sh) and clang/clang++ built against libobjc2.
# CMAKE_SKIP_RPATH: the packager's strict closure check rejects library search paths outside the AppImage.
set -eu
cmake -S . -B build-appimage -G Ninja \
  -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_OBJC_COMPILER=clang -DCMAKE_OBJCXX_COMPILER=clang++ \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_SKIP_RPATH=ON \
  -DCOCOATERMINAL_BUILD_APP=ON -DCOCOATERMINAL_BUILD_TESTS=OFF -DCOCOATERMINAL_BUILD_DEMO=OFF
cmake --build build-appimage
test -x build-appimage/CocoaTerminal
echo "built build-appimage/CocoaTerminal"
