#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fills the gnustep-packager stage for CocoaTerminal's Linux AppImage (pipeline.stage). Run from the repo root after
# app/linux/build-app.sh. Usage: app/linux/stage-app.sh <stage dir, e.g. dist/stage>
#
# GNUSTEP_TOOLCHAIN_ROOT is the GNUstep toolchain root holding Local/Library and Local/Tools (required).
# Only libobjc, libBlocksRuntime, libdispatch and libvterm are copied into runtime/lib. Debian's own libraries
# (libtiff, libjbig, ICU, fontconfig, cairo, X11, libstdc++ and so on) are left to the target system: this build is
# for one Debian 13 machine only, and leaving them out keeps jbigkit (GPL-2.0) out of the AppImage.
set -eu
stage=${1:?usage: stage-app.sh <stage dir>}
root=${GNUSTEP_TOOLCHAIN_ROOT:?set GNUSTEP_TOOLCHAIN_ROOT to the toolchain root (holding Local/Library)}
exe=build-appimage/CocoaTerminal
here=$(dirname "$0")

[ -x "$exe" ] || { echo "stage-app.sh: $exe missing; run app/linux/build-app.sh first" >&2; exit 1; }
[ -d "$root/Local/Library" ] || { echo "stage-app.sh: $root/Local/Library not found" >&2; exit 1; }
[ ! -e "$stage" ] || { echo "stage-app.sh: $stage already exists; remove it first" >&2; exit 1; }

app="$stage/app/CocoaTerminal.app"
mkdir -p "$app/Resources" "$stage/runtime/lib" "$stage/runtime/bin" "$stage/runtime/System/Tools" \
  "$stage/metadata/icons" "$stage/metadata/licenses"

# The app bundle.
cp "$exe" "$app/CocoaTerminal"
cp "$here/Info-gnustep.plist" "$app/Resources/Info-gnustep.plist"
cp "$here/cocoaterminal.png" "$app/Resources/CocoaTerminal.png"

# GNUstep's own libraries, bundles and resources, without headers and documentation.
mkdir -p "$stage/runtime/System/Library"
( cd "$root/Local/Library" && tar cf - --exclude=./Headers --exclude=./Documentation . ) |
  ( cd "$stage/runtime/System/Library" && tar xf - )
for tool in gdnc gpbs make_services; do
  cp "$root/Local/Tools/$tool" "$stage/runtime/System/Tools/$tool"
done
cp "$root/Local/Tools/defaults" "$stage/runtime/bin/defaults"

# The four libraries GNUstep and the app need beyond Debian's, as the loader resolves them for this build.
copy_lib() {  # copy_lib <soname prefix> <required: yes|no>
  path=$(ldd "$exe" | awk -v p="$1" 'index($1, p) == 1 { print $3; exit }')
  if [ -z "$path" ] || [ ! -f "$path" ]; then
    [ "$2" = no ] && { echo "stage-app.sh: $1 not linked; skipped"; return 0; }
    echo "stage-app.sh: $1 not found in ldd $exe" >&2; exit 1
  fi
  cp -L "$path" "$stage/runtime/lib/$(basename "$path")"
}
copy_lib libobjc yes
copy_lib libdispatch yes
copy_lib libvterm yes
copy_lib libBlocksRuntime no  # part of libdispatch in some builds

# Icon and licence files for compliance.runtimeNotices.
cp "$here/cocoaterminal.png" "$stage/metadata/icons/app.png"
cp COPYING.LESSER "$stage/metadata/licenses/CocoaTerminal-LGPL-2.1.txt"
if [ -f /usr/share/doc/libvterm0/copyright ]; then
  cp /usr/share/doc/libvterm0/copyright "$stage/metadata/licenses/libvterm-copyright.txt"
fi

# Nothing from Debian's tiff/jbig may be in the stage.
if find "$stage" -name 'libjbig*' -o -name 'libtiff*' | grep -q .; then
  echo "stage-app.sh: libjbig or libtiff found in the stage; refusing" >&2; exit 1
fi
echo "staged $stage"
