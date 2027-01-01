#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
# Builds CocoaTerminal.app's executable for the Linux AppImage (gnustep-packager pipeline.build). The packager runs
# it from the repo root (pipeline.workingDirectory "../..") with GNUstep's environment loaded (pipeline.shell's
# bootstrap) and clang/clang++ built against libobjc2.
#
# Fails closed: it refuses its own build directory left by an earlier run (that CMakeCache holds the earlier run's
# paths), so every package is built from scratch. It doesn't touch dist/: the packager has already opened this
# step's log there. Whether the run as a whole is fresh is checked before the pipeline starts (APPIMAGE-INPUTS.md,
# "Running it").
# CMAKE_SKIP_RPATH: the packager's strict closure check rejects library search paths outside the AppImage.
# The prefix maps keep this checkout's absolute path out of the executable (__FILE__ and any debug info).
set -eu
build=build-appimage

for tool in cmake ninja clang clang++; do
  command -v "$tool" >/dev/null 2>&1 || { echo "build-app.sh: $tool not found on PATH" >&2; exit 1; }
done
# Full paths: CMake's Objective-C and Objective-C++ languages don't search PATH the way C and C++ do.
cc=$(command -v clang); cxx=$(command -v clang++)
[ -f CMakeLists.txt ] && [ -f app/linux/build-app.sh ] || { echo "build-app.sh: run from the repo root" >&2; exit 1; }
[ ! -e "$build" ] || { echo "build-app.sh: $build already exists (an earlier run); remove it first" >&2; exit 1; }

# For the run's log (stdout): which tools built this package.
echo "build-app.sh: $(cmake --version | head -n 1); $(clang --version | head -n 1)"

maps="-ffile-prefix-map=$PWD=. -fmacro-prefix-map=$PWD=."
cmake -S . -B "$build" -G Ninja \
  -DCMAKE_C_COMPILER="$cc" -DCMAKE_CXX_COMPILER="$cxx" \
  -DCMAKE_OBJC_COMPILER="$cc" -DCMAKE_OBJCXX_COMPILER="$cxx" \
  -DCMAKE_C_FLAGS="$maps" -DCMAKE_CXX_FLAGS="$maps" -DCMAKE_OBJC_FLAGS="$maps" -DCMAKE_OBJCXX_FLAGS="$maps" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_SKIP_RPATH=ON \
  -DCOCOATERMINAL_BUILD_APP=ON -DCOCOATERMINAL_BUILD_TESTS=OFF -DCOCOATERMINAL_BUILD_DEMO=OFF \
  ${COCOATERMINAL_UPDATER_DIR:+-DCOCOATERMINAL_UPDATER_DIR="$COCOATERMINAL_UPDATER_DIR"}  # in-app updates, when given
cmake --build "$build"
[ -x "$build/CocoaTerminal" ] || { echo "build-app.sh: $build/CocoaTerminal was not built" >&2; exit 1; }
echo "build-app.sh: built $build/CocoaTerminal"
