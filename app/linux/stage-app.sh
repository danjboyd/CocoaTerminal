#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fills the gnustep-packager stage for CocoaTerminal's Linux AppImage (pipeline.stage). The packager runs it from the
# repo root after app/linux/build-app.sh. Usage: app/linux/stage-app.sh <stage dir, from the repo root: dist/stage>
#
# GNUSTEP_TOOLCHAIN_ROOT is the GNUstep toolchain root holding Local/Library and Local/Tools (required).
# COT_NOTICES_DIR is a folder of licence texts for the bundled parts the toolchain ships none for (required). It must
# hold every file in app/linux/notices.txt, taken from the exact source commits that file names; every *.txt in it is
# copied into metadata/licenses. The toolchain installs no COPYING or LICENSE files, so these can't come from it.
# Only libobjc, libBlocksRuntime, libdispatch and libvterm are copied into runtime/lib; the system's other libraries
# (cairo, X11, ICU, fontconfig, libstdc++ and so on) are left to the machine the AppImage runs on, and libtiff and
# libjbig (jbigkit, GPL-2.0) may not be in the stage at all.
#
# Fails closed: it refuses a stage left by an earlier run, every copy is checked, every licence notice the manifest
# lists is required, and the finished stage is checked before it is handed on. Records for the run's log (the
# closure, every staged file with its sha256) go to stdout, never into the stage.
set -eu
stage=${1:?usage: stage-app.sh <stage dir>}
root=${GNUSTEP_TOOLCHAIN_ROOT:?set GNUSTEP_TOOLCHAIN_ROOT to the toolchain root (holding Local/Library)}
notices=${COT_NOTICES_DIR:?set COT_NOTICES_DIR to the folder of licence texts listed in app/linux/notices.txt}
# libvterm's copyright file: Debian's, from the libvterm0 package the build linked against (settable, for a builder
# that unpacks the package instead of installing it).
vterm_copyright=${COT_LIBVTERM_COPYRIGHT:-/usr/share/doc/libvterm0/copyright}
exe=build-appimage/CocoaTerminal
tabbing=build-appimage/CocoaTerminalWindowTabbing.so  # window tabs for themes without them, loaded beside the exe
here=$(dirname "$0")

fail() { echo "stage-app.sh: $*" >&2; exit 1; }
for tool in ldd awk find sort sha256sum strip; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool not found on PATH"
done
[ -x "$exe" ] || fail "$exe missing; run app/linux/build-app.sh first"
[ -s "$tabbing" ] || fail "$tabbing missing; run app/linux/build-app.sh first"
[ -d "$root/Local/Library" ] || fail "$root/Local/Library not found"
[ ! -e "$stage" ] || fail "$stage already exists (an earlier run); remove it first"
[ -d "$notices" ] || fail "$notices (COT_NOTICES_DIR) not found"
# The notice list: one file name per line, then what it is; blank lines and # comments ignored.
required_notices=$(awk '!/^[[:space:]]*(#|$)/ { print $1 }' "$here/notices.txt")
[ -n "$required_notices" ] || fail "$here/notices.txt lists no notices"
for name in $required_notices; do
  [ -s "$notices/$name" ] || fail "$notices/$name missing or empty (listed in app/linux/notices.txt)"
done

app="$stage/app/CocoaTerminal.app"
mkdir -p "$app/Resources" "$stage/runtime/lib" "$stage/runtime/System/Library" "$stage/runtime/System/Tools" \
  "$stage/metadata/icons" "$stage/metadata/licenses"

# The app bundle. Debug information is stripped: it holds the toolchain's header paths (the prefix maps cover only
# this checkout), and the package needs none of it.
cp "$exe" "$app/CocoaTerminal"
strip --strip-debug "$app/CocoaTerminal"
cp "$tabbing" "$app/CocoaTerminalWindowTabbing.so"
strip --strip-debug "$app/CocoaTerminalWindowTabbing.so"
cp "$here/Info-gnustep.plist" "$app/Resources/Info-gnustep.plist"
cp "$here/cocoaterminal.png" "$app/Resources/CocoaTerminal.png"

# GNUstep's own libraries, bundles and resources, without headers and documentation: a plain checked copy (not a
# tar pipe, whose first half could fail unnoticed under sh), then the two folders removed.
cp -R "$root/Local/Library/." "$stage/runtime/System/Library/"
rm -rf "$stage/runtime/System/Library/Headers" "$stage/runtime/System/Library/Documentation"
# Left out as well: GNUstep's URW Type 1 fonts (their own terms, no licence text in the toolchain, and unused: the app
# draws text through fontconfig and cairo), the pkg-config files (they hold the build machine's paths) and autogsdoc's
# stylesheet (a documentation tool's).
rm -rf "$stage/runtime/System/Library/Fonts" "$stage/runtime/System/Library/Libraries/pkgconfig" \
  "$stage/runtime/System/Library/Tools/Resources/autogsdoc"
# Trellis (the Preferences window's layout) is required, and its libraries are stripped of debug information as the
# app is: it holds the build machine's paths.
trellis=$(find "$stage/runtime/System/Library/Libraries" -maxdepth 1 -type f \( -name 'libTrellis.so*' -o \
  -name 'libTrellisEngine.so*' \))
[ -n "$trellis" ] || fail "libTrellis and libTrellisEngine not found in $root/Local/Library/Libraries (install Trellis)"
for lib in $trellis; do
  strip --strip-debug "$lib"
done

# GNUstep's helper programs, which gnustep-gui starts: gdnc (notifications), gpbs (pasteboard: copy and paste) and
# make_services (first launch). The `defaults` tool isn't staged: the manifest sets no packagedDefaults, and the app
# reads its defaults through gnustep-base, never by running the tool.
for tool in gdnc gpbs make_services; do
  [ -x "$root/Local/Tools/$tool" ] || fail "$root/Local/Tools/$tool not found"
  cp "$root/Local/Tools/$tool" "$stage/runtime/System/Tools/$tool"
done

# The four libraries GNUstep and the app need beyond the system's, as the loader resolves them for this build.
copy_lib() {  # copy_lib <soname prefix> <required: yes|no>
  path=$(ldd "$exe" | awk -v p="$1" 'index($1, p) == 1 { print $3; exit }')
  if [ -z "$path" ] || [ ! -f "$path" ]; then
    [ "$2" = no ] && { echo "stage-app.sh: $1 not linked; skipped"; return 0; }
    fail "$1 not found in ldd $exe"
  fi
  cp -L "$path" "$stage/runtime/lib/$(basename "$path")"
}
copy_lib libobjc yes
copy_lib libdispatch yes
copy_lib libvterm yes
copy_lib libBlocksRuntime no  # part of libdispatch in some builds

# The icon, and every licence text: CocoaTerminal's own, libvterm's (Debian's copyright file), the texts from
# COT_NOTICES_DIR (libobjc2, libdispatch, GNUstep base, gui and back, whose licences also cover the helper programs,
# and the AppImage launcher's parts), and THIRD-PARTY-NOTICES.md, which says which source each one came from.
cp "$here/cocoaterminal.png" "$stage/metadata/icons/app.png"
[ -f app/THIRD-PARTY-NOTICES.md ] || fail "app/THIRD-PARTY-NOTICES.md not found (run from the repo root)"
cp app/THIRD-PARTY-NOTICES.md "$stage/metadata/licenses/THIRD-PARTY-NOTICES.md"
for file in "$notices"/*.txt; do
  cp "$file" "$stage/metadata/licenses/$(basename "$file")"
done
[ -f COPYING.LESSER ] || fail "COPYING.LESSER not found (run from the repo root)"
cp COPYING.LESSER "$stage/metadata/licenses/CocoaTerminal-LGPL-2.1.txt"
[ -s "$vterm_copyright" ] || fail "$vterm_copyright not found (set COT_LIBVTERM_COPYRIGHT to libvterm0's copyright file)"
cp "$vterm_copyright" "$stage/metadata/licenses/libvterm-copyright.txt"

# Nothing from the system's tiff/jbig may be in the stage.
if find "$stage" \( -name 'libjbig*' -o -name 'libtiff*' \) | grep -q .; then
  fail "libjbig or libtiff found in the stage; refusing"
fi

# The finished stage: every file the manifest relies on is there and not empty.
for path in app/CocoaTerminal.app/CocoaTerminal app/CocoaTerminal.app/CocoaTerminalWindowTabbing.so \
    app/CocoaTerminal.app/Resources/Info-gnustep.plist \
    metadata/icons/app.png metadata/licenses/CocoaTerminal-LGPL-2.1.txt metadata/licenses/libvterm-copyright.txt \
    runtime/System/Tools/gdnc runtime/System/Tools/gpbs runtime/System/Tools/make_services; do
  [ -s "$stage/$path" ] || fail "the stage lacks $path"
done
for name in $required_notices THIRD-PARTY-NOTICES.md; do
  [ -s "$stage/metadata/licenses/$name" ] || fail "the stage lacks metadata/licenses/$name"
done
[ ! -e "$stage/runtime/System/Tools/defaults" ] || fail "the defaults tool is in the stage; it isn't meant to be"
for path in runtime/System/Library/Fonts runtime/System/Library/Libraries/pkgconfig; do
  [ ! -e "$stage/$path" ] || fail "$path is in the stage; it isn't meant to be"
done
for lib in libobjc libdispatch libvterm; do
  find "$stage/runtime/lib" -name "$lib*" | grep -q . || fail "the stage lacks $lib in runtime/lib"
done

# For the run's log: the executable's closure and every staged file with its checksum, paths relative to the stage.
echo "stage-app.sh: ldd $exe"
ldd "$exe"
echo "stage-app.sh: staged files (sha256, path in the stage)"
(cd "$stage" && find . -type f -exec sha256sum {} +) | sort -k 2
echo "stage-app.sh: staged $stage"
