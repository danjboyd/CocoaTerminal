#!/bin/bash
# Builds the GNUstep releases CI tests against into $PREFIX, from source: clang, libobjc2, libdispatch, make, base, gui
# and back (cairo). Distributions package GNUstep for GCC's Objective-C runtime, which has no blocks or ARC.
set -euo pipefail
: "${PREFIX:?where to install}"
SRC=${SRC:-$(mktemp -d)}
mkdir -p "$PREFIX" "$SRC"
export CC=clang CXX=clang++ PATH="$PREFIX/bin:$PATH" LD_LIBRARY_PATH="$PREFIX/lib:${LD_LIBRARY_PATH:-}"
FLAGS=("CPPFLAGS=-I$PREFIX/include" "LDFLAGS=-L$PREFIX/lib -Wl,-rpath,$PREFIX/lib")

get() { git clone -q --depth 1 --recursive -b "$2" "https://github.com/$1" "$SRC/$3" 2>&1 | grep -v 'detached HEAD' || true; cd "$SRC/$3"; }
cmake_install() {
  cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DCMAKE_INSTALL_LIBDIR=lib "$@"
  cmake --build build
  cmake --install build
}
make_install() { ./configure "$@" "${FLAGS[@]}"; make -j"$(nproc)"; make install; }

get gnustep/libobjc2 v2.3 libobjc2
cmake_install -DTESTS=OFF
get swiftlang/swift-corelibs-libdispatch swift-6.4.4-RELEASE libdispatch
cmake_install -DBUILD_TESTING=OFF -DINSTALL_PRIVATE_HEADERS=YES
get gnustep/tools-make make-2_9_4 make
make_install --prefix="$PREFIX" --with-layout=gnustep --with-library-combo=ng-gnu-gnu --enable-objc-arc \
  --enable-native-objc-exceptions
set +u; . "$PREFIX/System/Library/Makefiles/GNUstep.sh"; set -u
get gnustep/libs-base base-1_32_0 base
make_install
get gnustep/libs-gui gui-0_33_0 gui
make_install
get gnustep/libs-back back-0_33_0 back
make_install --enable-graphics=cairo
