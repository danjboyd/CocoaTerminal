# CocoaTerminal: third-party components and their licences

CocoaTerminal is © 2026 Daniel Boyd, under the GNU Lesser General Public License 2.1 or later
(`CocoaTerminal-LGPL-2.1.txt`). Its source is at https://github.com/danjboyd/CocoaTerminal.

The packages bundle the components below. Each licence's full text is in this folder under the file name given.
The LGPL and GPL components are shipped as separate shared libraries and programs, which you may replace with
your own builds. Their corresponding source is the upstream source at the version or commit named, which is
available from the project's own repository or from the distribution named. Where a component was built with
local patches, this says so. A copy of the exact source used for any build is available on request from the
copyright holder above.

## Linux AppImage

Built with the GNUstep toolchain gnustep-0.1.16. Licence texts come from each project's own repository at the
commit named, because the toolchain installs none.

| Component | Version / commit | Licence | Text |
|---|---|---|---|
| libobjc2 | b67709ad7851973fde127022d8ac6a710c82b1d5, with local patches | MIT | libobjc2-COPYING.txt |
| libdispatch and libBlocksRuntime (swift-corelibs-libdispatch) | 4ce40128f607a6eb7b58077a06b7464c1518a30d | Apache-2.0 | libdispatch-LICENSE.txt |
| GNUstep Base (library) | libs-base d898f703e618b86f9b7ecb0f05a257cb6ed3ffac, with local patches | LGPL-2.1-or-later | libs-base-COPYING.LIB.txt |
| GNUstep Base tools gdnc, make_services | as above | GPL (see the file) | libs-base-COPYING.txt, libs-base-COPYINGv3.txt |
| GNUstep GUI | libs-gui 7892137bdedd007eba8425f766e41481ddb4fda6 | LGPL-2.1-or-later | libs-gui-COPYING.LIB.txt, libs-gui-COPYING.txt |
| GNUstep Back, and the tool gpbs | libs-back bf3b3ced525f08415a20d109f05be1f91492414c | LGPL-2.1-or-later (library), GPL (tool) | libs-back-COPYING.LIB.txt, libs-back-COPYING.txt |
| GNUstep CoreBase (in the toolchain's Local/Library) | libs-corebase e5983493d5ddf9c5b7e562f166855d9517a3f179 | LGPL-2.1-or-later | libs-corebase-COPYING.LIB.txt, libs-corebase-COPYING.txt |
| libvterm | Ubuntu 24.04 libvterm0 0.3.3-2build1 | MIT | libvterm-copyright.txt |
| Trellis (libTrellis, libTrellisEngine: the Preferences window's layout) | gnustep-trellis v0.14.8, f26e9c12 | LGPL-2.1-or-later | trellis-COPYING.LIB.txt |
| gnustep-window-tabbing (window tabs under themes without their own; compiled into the app, source in third_party/gnustep-window-tabbing) | gnustep-window-tabbing v0.1.0, cd51040 | LGPL-2.1-or-later | LGPL-2.1, as CocoaTerminal's own licence text (third_party/gnustep-window-tabbing/LICENSE in the source) |
| Window themes in the AppImage: Adwaita, Cromatica and WinUI (WinUI when it builds) | built by gnustep-packager from the commits in the manifest's themeInputs | LGPL-2.1-or-later; Cromatica Sans font OFL-1.1 | in each theme's folder, as the packager stages them |
| WinUI window theme in the Windows installer | plugins-themes-winuitheme 0.1.0-alpha20, 7e215685 | LGPL-2.1-or-later | metadata/licenses/windows/theme-WinUITheme/COPYING.LIB |
| In-app updates in both packages: GPUpdaterCore and GPUpdaterUI (compiled into the app) and gp-update-helper | gnustep-packager v0.1.35 | MIT | gnustep-packager-LICENSE.txt |
| Monocypher (Ed25519 signature checks, in gp-update-helper) | as in gnustep-packager v0.1.35 | BSD-2-Clause or CC0-1.0 | monocypher-LICENCE.md |
| AppImage type-2 runtime (the launcher) | embedded by appimagetool 1.9.1 | MIT | appimage-runtime-LICENSE.txt |
| In the launcher: libfuse, squashfuse, zlib | as embedded by appimagetool 1.9.1 | LGPL-2.1, BSD, Zlib | launcher-libfuse-LGPL2.txt, launcher-squashfuse-LICENSE.txt, launcher-zlib-LICENSE.txt |
| In the launcher: zstd, mimalloc, musl | versions inferred, not confirmed | BSD-3-Clause, MIT, MIT | launcher-libzstd-LICENSE.txt, launcher-mimalloc-LICENSE.txt, launcher-musl-COPYRIGHT.txt |
| DejaVu Sans and DejaVu Sans Mono fonts | Ubuntu 24.04 fonts-dejavu-core and fonts-dejavu-mono | Bitstream Vera; DejaVu changes public domain | fonts/DejaVu.txt |
| The other system libraries (cairo, X11, ICU, fontconfig, GLib, TLS, image formats and so on) | Ubuntu 24.04's packages, unchanged; the exact versions are in the build's provenance file | as each package's file states | beside these texts, one per package, as gnustep-packager adds them |

The C and C++ runtimes and the OpenGL drivers are not bundled. The AppImage uses the ones installed on the machine it
runs on.

libtiff brings in jbigkit (libjbig). Its source files allow the GPL version 2 or any later version, so it can be used
under version 3, which is compatible with the Apache-2.0 licence of libdispatch.

## Windows MSI

Every DLL comes from MSYS2's CLANG64 packages at the versions below. Their texts come from each package's
installed licence files, or from the package's source where MSYS2 installs none. app/PACKAGING-RIGHTS.md has the
full list, with how it was made.

| Package (MSYS2 CLANG64) | Licence | Text |
|---|---|---|
| gnustep-base 1.32.0-1, gnustep-gui 0.33.0-1, gnustep-back 0.33.0-1 | LGPL-2.1-or-later | windows/gnustep-*.txt |
| libobjc2 2.3-1 | MIT | windows/libobjc2-*.txt |
| libdispatch 6.1.1-4, libblocksruntime-swift 6.1.1-4 | Apache-2.0 | windows/libdispatch-*.txt, windows/libblocksruntime-swift-*.txt |
| libvterm 0.3.3-1 | MIT | windows/libvterm-*.txt |
| libc++-runtime 23.1.6-2 | Apache-2.0 WITH LLVM-exception | windows/libc++-runtime-*.txt |
| The remaining 50 DLLs, each package named in its file | as each file states | windows/<package>-*.txt |

**Recorded choices and open points:**
- freetype is used under the FreeType License (FTL). Portions of this software are copyright © The FreeType
  Project (www.freetype.org). All rights reserved.
- cairo is used under the LGPL-2.1; zstd under the BSD licence.
- jbigkit (pulled in by libtiff): its source files allow the GPL version 2 or any later version, so it is used
  under version 3, which is compatible with the Apache-2.0 licence of libdispatch and the LLVM runtime. Its source
  goes in the release's source archive.
- conpty.dll and OpenConsole.exe are not bundled. The app uses Windows' own ConPTY.
