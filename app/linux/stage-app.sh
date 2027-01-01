#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fills the gnustep-packager stage for CocoaTerminal's Linux AppImage (pipeline.stage). The packager runs it from the
# repo root after app/linux/build-app.sh. Usage: app/linux/stage-app.sh <stage dir, from the repo root: dist/stage>
#
# GNUSTEP_TOOLCHAIN_ROOT is the GNUstep toolchain root holding Local/Library and Local/Tools (required).
# COT_NOTICES_DIR is a folder of licence texts for the bundled parts the toolchain ships none for (default:
# app/linux/licences). It must hold every file in app/linux/notices.txt, taken from the exact source commits that file
# names; every *.txt in it is copied into metadata/licenses. The toolchain installs no COPYING or LICENSE files, so
# these can't come from it.
# Every library the staged programs need is copied into runtime/lib, except the ones host_library() names: the C and
# C++ runtimes. OpenGL (libEGL, libGL) comes from the host too, but it is only loaded at run time, never linked. Each
# system library must belong to a Debian or Ubuntu package that has its licence file installed: gnustep-packager puts
# those texts in the package, and its provenance file names the exact source of each library.
#
# Fails closed: it refuses a stage left by an earlier run, every copy is checked, every licence notice the manifest
# lists is required, and the finished stage is checked before it is handed on. Records for the run's log (the
# closure, every staged file with its sha256) go to stdout, never into the stage.
set -eu
stage=${1:?usage: stage-app.sh <stage dir>}
root=${GNUSTEP_TOOLCHAIN_ROOT:?set GNUSTEP_TOOLCHAIN_ROOT to the toolchain root (holding Local/Library)}
notices=${COT_NOTICES_DIR:-$(dirname "$0")/licences}
# libvterm's copyright file: Debian's, from the libvterm0 package the build linked against (settable, for a builder
# that unpacks the package instead of installing it).
vterm_copyright=${COT_LIBVTERM_COPYRIGHT:-/usr/share/doc/libvterm0/copyright}
exe=build-appimage/CocoaTerminal
tabbing=build-appimage/CocoaTerminalWindowTabbing.so  # window tabs for themes without them, loaded beside the exe
here=$(dirname "$0")

fail() { echo "stage-app.sh: $*" >&2; exit 1; }
for tool in ldd awk find sort sha256sum strip od readlink dpkg-query; do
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
# In-app updates, when the build has them: gp-update-helper beside the exe, where the updater looks, and the licence
# texts of gnustep-packager (MIT) and the Monocypher code in the helper, from the checkout the build used.
if [ -x build-appimage/gp-update-helper ]; then
  upd=${COCOATERMINAL_UPDATER_DIR:?the build has gp-update-helper: set COCOATERMINAL_UPDATER_DIR for its licences}
  cp build-appimage/gp-update-helper "$app/gp-update-helper"
  strip --strip-debug "$app/gp-update-helper"
  [ -s "$upd/../../LICENSE" ] && [ -s "$upd/gp-update-helper/Source/monocypher/LICENCE.md" ] ||
    fail "gnustep-packager's LICENSE or Monocypher's LICENCE.md not found from $upd"
  updater_licences="$upd/../../LICENSE $upd/gp-update-helper/Source/monocypher/LICENCE.md"
fi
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

# What stays with the host. The C runtime must match the host's loader. The C++ runtime must be at least as new as the
# host's OpenGL driver wants, and the driver is loaded into this process: a bundled one that is older than the host's
# stops the driver from loading. backends.appimage.validation.allowedSystemLibraries in the manifest is the same list.
host_library() {
  case "$1" in
    ld-linux-*|libc.so.*|libm.so.*|libresolv.so.*|libdl.so.*|libpthread.so.*|librt.so.*|libutil.so.*) return 0 ;;
    libstdc++.so.*|libgcc_s.so.*) return 0 ;;
  esac
  return 1
}

# The package a system library belongs to, or nothing. /lib is a link to /usr/lib, and dpkg may know either path.
library_package() {
  for candidate in "$1" "$(readlink -f "$1")" "/usr$1" "/usr$(readlink -f "$1")" "${1#/usr}" "$(readlink -f "$1" | sed 's,^/usr,,')"; do
    owner=$(dpkg-query -S "$candidate" 2>/dev/null | head -n 1 | sed 's/:.*//')
    if [ -n "$owner" ]; then
      printf '%s\n' "$owner"
      return 0
    fi
  done
}

# Every library the app, GNUstep, its bundles and its helper programs need, as the loader resolves them for this build,
# and what the window themes need, which gnustep-packager builds after this script: Adwaita links GLib's gio.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
find "$stage" -type f | while IFS= read -r file; do
  [ "$(od -An -tx1 -N4 "$file" | tr -d ' ')" = 7f454c46 ] && printf '%s\n' "$file"
done >"$work/elf" || :
[ -s "$work/elf" ] || fail "no programs in the stage"
gio=$(ldconfig -p 2>/dev/null | awk '$1 == "libgio-2.0.so.0" && /x86-64/ { print $NF; exit }')
[ -n "$gio" ] || fail "libgio-2.0.so.0 not found (install libglib2.0-dev; the Adwaita theme needs it)"
printf '%s\n' "$gio" >>"$work/elf"
gmodule=$(ldconfig -p 2>/dev/null | awk '$1 == "libgmodule-2.0.so.0" && /x86-64/ { print $NF; exit }')
[ -z "$gmodule" ] || printf '%s\n' "$gmodule" >>"$work/elf"
printf 'libgio-2.0.so.0 %s\n' "$gio" >"$work/needed"
[ -z "$gmodule" ] || printf 'libgmodule-2.0.so.0 %s\n' "$gmodule" >>"$work/needed"
while IFS= read -r file; do
  LD_LIBRARY_PATH="$PWD/$stage/runtime/System/Library/Libraries${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ldd "$file" >"$work/ldd" 2>&1 ||
    fail "ldd $file failed: $(cat "$work/ldd")"
  if grep -q 'not found' "$work/ldd"; then
    fail "$file needs a library this machine lacks: $(grep 'not found' "$work/ldd")"
  fi
  awk '$2 == "=>" && $3 ~ /^\// { print $1, $3 }' "$work/ldd" >>"$work/needed"
done <"$work/elf"
sort -u "$work/needed" >"$work/libraries"
echo "stage-app.sh: libraries (name, where from)"
while read -r name path; do
  case "$path" in "$PWD/$stage"/*) continue ;; esac
  if host_library "$name"; then
    echo "  $name: left to the host"
    continue
  fi
  if [ -e "$stage/runtime/lib/$name" ]; then
    cmp -s "$path" "$stage/runtime/lib/$name" || fail "two different copies of $name are in use ($path)"
    continue
  fi
  real=$(readlink -f "$path")
  case "$real" in
    "$(readlink -f "$root")"/*) echo "  $name: the GNUstep toolchain" ;;
    *)
      package=$(library_package "$path")
      [ -n "$package" ] || fail "$path belongs to no installed package, so its licence and source aren't known"
      if [ "$name" != libvterm.so.0 ] || [ -z "${COT_LIBVTERM_COPYRIGHT:-}" ]; then
        [ -s "/usr/share/doc/$package/copyright" ] || fail "$package (for $name) has no licence file installed"
      fi
      echo "  $name: $package $(dpkg-query -W -f '${Version}, source ${source:Package} ${source:Version}' "$package")"
      ;;
  esac
  cp -L "$path" "$stage/runtime/lib/$name"
done <"$work/libraries"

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
if [ -n "${updater_licences:-}" ]; then
  cp "$upd/../../LICENSE" "$stage/metadata/licenses/gnustep-packager-LICENSE.txt"
  cp "$upd/gp-update-helper/Source/monocypher/LICENCE.md" "$stage/metadata/licenses/monocypher-LICENCE.md"
fi
[ -s "$vterm_copyright" ] || fail "$vterm_copyright not found (set COT_LIBVTERM_COPYRIGHT to libvterm0's copyright file)"
cp "$vterm_copyright" "$stage/metadata/licenses/libvterm-copyright.txt"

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
for lib in libobjc libdispatch libvterm libicuuc libcairo libX11 libgio-2.0; do
  find "$stage/runtime/lib" -name "$lib*" | grep -q . || fail "the stage lacks $lib in runtime/lib"
done
for file in "$stage"/runtime/lib/*; do
  ! host_library "$(basename "$file")" || fail "$file is meant to stay with the host"
done

# For the run's log: the executable's closure and every staged file with its checksum, paths relative to the stage.
echo "stage-app.sh: ldd $exe"
ldd "$exe"
echo "stage-app.sh: staged files (sha256, path in the stage)"
(cd "$stage" && find . -type f -exec sha256sum {} +) | sort -k 2
echo "stage-app.sh: staged $stage"
