# CocoaTerminal.app on Linux: what an AppImage needs from the app

Status: **drafted, not yet built on Linux.** This is the app's half of a gnustep-packager AppImage manifest. Nothing has been
built on Linux, bundled or published. The packager's own schema (v0.1.22) isn't on this machine, so field names
below are descriptive; map them to the schema with gnustep-packager's owner.

## Source

- Repository danjboyd/CocoaTerminal, commit 6252bf8e06172463f1e22a569e5397c350e97a73 (branch app-selftest-2),
  plus this folder (`app/linux/`), which is not on any remote yet.
- Licence of our own code: LGPL-2.1-or-later (`COPYING.LESSER`, SPDX headers in each file).

## Build

```
cmake -S . -B build -G Ninja -DCOCOATERMINAL_BUILD_APP=ON -DCOCOATERMINAL_BUILD_TESTS=OFF \
  -DCOCOATERMINAL_BUILD_DEMO=OFF        # COCOATERMINAL_GL_RENDERER is OFF by default off Windows
cmake --build build
```

- Compiler: clang/clang++ with libobjc2 (the GNUstep runtime: blocks, ARC). GCC's runtime does not work.
- Output: `build/CocoaTerminal`, one executable. The CocoaTerminal library links statically into it
  (CocoaTerminalAppCore and the library are both static targets).
- The CMake has no download steps (no FetchContent, ExternalProject or file(DOWNLOAD)).
- There is no `install()` rule for the app yet; the packager takes the executable from `build/`.

## Payload

| Item | Path in repo | Where it goes in the AppDir |
|---|---|---|
| Executable | `build/CocoaTerminal` | `usr/bin/CocoaTerminal` |
| Desktop entry | `app/linux/cocoaterminal.desktop` | `cocoaterminal.desktop` (top) and `usr/share/applications/` |
| Icon (placeholder, SVG) | `app/linux/cocoaterminal.svg` | `cocoaterminal.svg` (top) and `usr/share/icons/hicolor/scalable/apps/` |
| Licence | `COPYING.LESSER` | `usr/share/doc/CocoaTerminal/` |

- No app resources: there is no Resources folder, nib, gorm or Info.plist. The menu and windows are built in code.
- Settings file: the app reads a config file (see `app/COTAppConfigStore.h`) and GNUstep defaults; neither ships.
- The app sets `NSMenuInterfaceStyle` to `NSWindows95InterfaceStyle` at launch on every non-Apple platform
  (`app/main.mm`), so the menu sits in each window.

## Run-time dependencies

Direct (from the CMake): gnustep-gui (and through it gnustep-base and libobjc2), libvterm, libdispatch. With the
GL renderer off, freetype2, fontconfig and EGL are not linked by our code.

Indirect, through GNUstep:

- gnustep-gui loads its back end (`libgnustep-back-*.bundle`) at run time. Static import walks miss it, so the
  packager must copy the back-end bundle and walk its imports too (cairo, X11/xft, fontconfig, freetype and so on).
- gnustep-gui links libtiff, and on Debian libtiff6 depends on **libjbig0 (jbigkit, GPL-2.0)**. That is the
  jbigkit flag from the Windows list (`app/PACKAGING-RIGHTS.md`). Whether it is in the closure on Linux has to be
  checked on the build host, for example:
  `ldd build/CocoaTerminal $(find <GNUstep libs>/Bundles -name '*.so') | grep -i jbig`
- `src/COTTerminalView.mm` opens fontconfig with `dlopen` on Linux; the packager must keep that library even
  though no import names it.

## What the build host has to confirm before any bundling

1. The exact closure: every `.so` under the AppDir with its Debian package, version and declared licence (the
   Linux counterpart of the Windows table), including the back-end bundle and its imports.
2. jbigkit: present or absent in that closure. If present, the rights review decides before bundling (rebuild
   libtiff without JBIG, or accept GPL-2.0 terms for that file).
3. Which libraries are left to the host system (glibc, libGL, X11 and the like, per the AppImage exclude list)
   rather than bundled.
4. The defaults domain and GNUstep user paths inside an AppImage: where `gspath defaults` points when the
   AppImage runs, so nothing lands in an unexpected place on the target machine.

## Files in this folder

- `package.manifest.json`: the gnustep-packager manifest (schema 1, v0.1.22 fields as gnustep-packager described them).
  `allowedSystemLibraries` is empty until gnustep-packager supplies the list; notices for GNUstep, libobjc2 and
  libdispatch still have to be added from the toolchain's licence files.
- `build-app.sh`, `stage-app.sh`: pipeline.build and pipeline.stage, run with `sh` from the repo root.
  `stage-app.sh` needs `GNUSTEP_TOOLCHAIN_ROOT`, copies only libobjc, libBlocksRuntime, libdispatch and libvterm into
  `runtime/lib`, and refuses a stage containing libjbig or libtiff.
- `Info-gnustep.plist`: copied to `app/CocoaTerminal.app/Resources/`. The bundle id `com.danjboyd.CocoaTerminal` is
  a proposal for Daniel to confirm.
- `cocoaterminal.png` (256x256) is made from the SVG picture by `render-icon.py` (standard library only).
- `cocoaterminal.desktop`: reference only; the packager writes its own.

## Shell environment inside the AppImage

`src/COTHostEnvironment.cpp` applies gnustep-packager's launch contract to the shell's final environment (called from
`cot::SpawnPlan::Make`): host PATH, LD_LIBRARY_PATH, GNUSTEP_CONFIG_FILE and the fontconfig variables come back,
GP_HOST_* / APPDIR / APPIMAGE / ARGV0 / OWD / GP_USER_RUNTIME_DIR are removed, and an empty working directory becomes
GP_HOST_PWD. A value the user configured that differs from the app's own environment is kept. Outside an AppImage
(no GP_HOST_VARS) nothing changes.
