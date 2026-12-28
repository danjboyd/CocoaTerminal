#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
# Copyright (C) 2026 Daniel Boyd
#
# DRY RUN ONLY: lists what a Windows zip of CocoaTerminal.app would hold, and where each file would come from. It
# copies nothing, zips nothing and runs nothing it lists. Bundling waits on the review in app/PACKAGING-RIGHTS.md.
#
# Usage: sh app/stage-windows.sh <built CocoaTerminal.exe> <MSYS2 clang64 prefix>
# Output: one line per file, "<path in the zip>  <source>", then what's missing.
set -eu
exe=${1:?built CocoaTerminal.exe}; prefix=${2:?clang64 prefix, e.g. C:/msys64/clang64}
readobj="$prefix/bin/llvm-readobj"
imports() { "$readobj" --coff-imports "$1" 2>/dev/null | sed -n 's/^ *Name: \(.*\.[dD][lL][lL]\)$/\1/p' | sort -u; }

seen=" "; queue="$exe"
for bundle in $(find "$prefix/lib/GNUstep/Bundles" -iname '*.dll'); do queue="$queue $bundle"; done
echo "CocoaTerminal.exe  $exe"
while [ -n "$queue" ]; do
  set -- $queue; file=$1; shift; queue="$*"
  for dll in $(imports "$file"); do
    key=$(printf %s "$dll" | tr 'A-Z' 'a-z')
    case "$seen" in *" $key "*) continue ;; esac
    seen="$seen$key "
    if [ -f "$prefix/bin/$dll" ]; then
      echo "$dll  $prefix/bin/$dll"
      queue="$queue $prefix/bin/$dll"
    fi  # else a Windows system DLL: not bundled
  done
done
for bundle in $(cd "$prefix" && find lib/GNUstep/Bundles -type f); do echo "$bundle  $prefix/$bundle"; done
for d in Libraries Images KeyBindings; do echo "lib/GNUstep/$d/  $prefix/lib/GNUstep/$d (needed, by reading: see PACKAGING-RIGHTS.md)"; done
echo "etc/fonts/  $prefix/etc/fonts (fontconfig; needed)"
echo "# optional, left out until a launch shows a need: lib/GNUstep/{Fonts,ColorPickers,Sounds,Services,PostScript,DTDs}, GSTLS, other .lproj"
for f in conpty.dll OpenConsole.exe; do
  if [ -f "$prefix/../$f" ]; then echo "$f  $prefix/../$f"; else echo "$f  MISSING: not on this machine (see PACKAGING-RIGHTS.md flag 7)"; fi
done
echo "licenses/  MISSING: texts for 8 packages aren't installed (see PACKAGING-RIGHTS.md flag 2)"
