# CocoaTerminal.app on Windows: what a zip would bundle, and on what terms

Status: **paper only.** Nothing has been copied, bundled or launched. This file lists the exact files a Windows zip
would contain and the terms each one's installed package declares. It is input for a review before any packaging
(P4); it is not legal advice and it decides nothing.

## How the list was made

- Built `CocoaTerminalDemo.exe` from branch `app` (dadc998) with a local MSYS2 CLANG64 toolchain
  (MSYS2 CLANG64). The app target will link the same libraries; re-run this on the app exe before P4.
- Walked imports statically with `llvm-readobj --coff-imports`, starting from the exe and from every DLL under
  `clang64/lib/GNUstep/Bundles` (gnustep-gui loads those at run time, so imports alone miss them), recursively through
  every DLL found in `clang64/bin`. Nothing was run.
- Mapped each file to its package with pacman's local database (`var/lib/pacman/local/*/files`), and took the licence
  from that package's `desc` (`%LICENSE%`). "Licence text installed" counts files under `clang64/share/licenses/` in
  that package.
- Run-time loads in our own code: `src/COTConPTY.cpp:134` (`conpty.dll` beside the exe, see below) and
  `src/COTTerminalView.mm:113` (`libfontconfig-1.dll`, already in the list). The other `dlopen` calls are Linux-only.

## Documented terms (from the installed package metadata)

59 DLLs from `clang64/bin`, plus 4 GNUstep bundles. Windows system DLLs (KERNEL32, USER32, GDI32, DWrite, OPENGL32,
IMM32, the api-ms-win-crt set and so on) are part of Windows and are not bundled.

| File | Package | Declared licence | Licence text installed |
|---|---|---|---|
| gnustep-base-1_32.dll | gnustep-base-1.32.0-1 | LGPL-2.1-or-later | yes (1) |
| gnustep-gui-0_33.dll | gnustep-gui-0.33.0-1 | LGPL-2.1-or-later | yes (1) |
| libBlocksRuntime.dll | libblocksruntime-swift-6.1.1-4 | Apache-2.0 | yes (1) |
| libLerc.dll | lerc-4.1.1-1 | Apache-2.0 | yes (1) |
| libbrotlicommon.dll | brotli-1.2.1-1 | MIT | yes (1) |
| libbrotlidec.dll | brotli-1.2.1-1 | MIT | yes (1) |
| libbrotlienc.dll | brotli-1.2.1-1 | MIT | yes (1) |
| libbz2-1.dll | bzip2-1.0.8-4 | custom | yes (1) |
| libc++.dll | libc++-runtime-23.1.6-2 | Apache-2.0 WITH LLVM-exception | yes (1) |
| libcairo-2.dll | cairo-1.18.6-2 | LGPL-2.1-or-later OR MPL-1.1 | yes (3) |
| libcrypto-4-x64.dll | openssl-4.1.1-2 | Apache-2.0 | yes (1) |
| libcurl-4.dll | curl-8.23.0-3 | MIT | yes (1) |
| libdeflate.dll | libdeflate-1.27-1 | MIT | yes (1) |
| libdispatch.dll | libdispatch-6.1.1-4 | Apache-2.0 | yes (1) |
| libexpat-1.dll | expat-2.11.0-1 | MIT | yes (1) |
| libffi-8.dll | libffi-3.8.2-1 | MIT | yes (1) |
| libfontconfig-1.dll | fontconfig-2.18.4-1 | custom | yes (1) |
| libfreetype-6.dll | freetype-2.15.0-1 | GPL-2.0-or-later OR FTL | yes (2) |
| libgif-7.dll | giflib-6.1.3-2 | MIT | **none installed** |
| libglib-2.0-0.dll | glib2-2.90.2-1 | LGPL-2.1-or-later | yes (1) |
| libgmp-10.dll | gmp-6.3.0-2 | LGPL3, GPL | **none installed** |
| libgnutls-30.dll | gnutls-3.8.14-1 | GPL-3.0-or-later, LGPL-2.1-or-later | **none installed** |
| libgraphite2.dll | graphite2-1.3.15-1 | LGPL-2.1-or-later | yes (2) |
| libharfbuzz-0.dll | harfbuzz-15.2.0-1 | MIT | yes (1) |
| libhogweed-7.dll | nettle-4.0-1 | GPL-2.0-or-later, LGPL-3.0-or-later | **none installed** |
| libiconv-2.dll | libiconv-1.19.1-1 | LGPL-2.1-or-later, documentation:GPL-3.0-or-later | yes (4) |
| libicudt78.dll | icu-78.3-4 | ICU | **none installed** |
| libicuin78.dll | icu-78.3-4 | ICU | **none installed** |
| libicuuc78.dll | icu-78.3-4 | ICU | **none installed** |
| libidn2-0.dll | libidn2-2.3.8-5 | GPL-2.0-or-later, LGPL-3.0-or-later | **none installed** |
| libintl-8.dll | gettext-runtime-1.0-1 | GPL-3.0-or-later AND LGPL-2.1-or-later | yes (4) |
| libjbig-0.dll | jbigkit-2.1-6 | GPL-2.0 | yes (1) |
| libjpeg-8.dll | libjpeg-turbo-3.2.1-1 | custom:BSD-like | yes (4) |
| liblzma-5.dll | xz-5.8.5-1 | 0BSD AND LGPL-2.1-or-later AND GPL-2.0-or-later | yes (5) |
| libnettle-9.dll | nettle-4.0-1 | GPL-2.0-or-later, LGPL-3.0-or-later | **none installed** |
| libnghttp2-14.dll | nghttp2-1.71.0-1 | MIT | yes (1) |
| libnghttp3-9.dll | nghttp3-1.19.0-1 | MIT | yes (1) |
| libngtcp2-16.dll | ngtcp2-1.26.0-3 | MIT | yes (1) |
| libngtcp2_crypto_ossl-0.dll | ngtcp2-1.26.0-3 | MIT | yes (1) |
| libobjc-4.6.dll | libobjc2-2.3-1 | MIT | yes (1) |
| libp11-kit-0.dll | p11-kit-0.26.6-1 | BSD-3-Clause | **none installed** |
| libpcre2-8-0.dll | pcre2-10.49-2 | BSD-3-Clause | yes (2) |
| libpixman-1-0.dll | pixman-0.46.4-3 | MIT | yes (1) |
| libpng16-16.dll | libpng-1.6.59-2 | custom | yes (1) |
| libpsl-5.dll | libpsl-0.21.5-3 | MIT | yes (1) |
| libsharpyuv-0.dll | libwebp-1.6.0-1 | BSD-3-Clause | yes (1) |
| libssh2-1.dll | libssh2-1.11.1-4 | BSD-3-Clause | yes (1) |
| libssl-4-x64.dll | openssl-4.1.1-2 | Apache-2.0 | yes (1) |
| libtasn1-6.dll | libtasn1-4.21.0-2 | GPL-3.0-or-later AND LGPL-2.1-or-later | yes (2) |
| libtiff-6.dll | libtiff-4.7.2-2 | MIT | yes (1) |
| libunistring-5.dll | libunistring-1.5-1 | LGPL-3.0-or-later OR GPL-3.0-or-later | yes (2) |
| libvterm-0.dll | libvterm-0.3.3-1 | MIT | yes (1) |
| libwebp-7.dll | libwebp-1.6.0-1 | BSD-3-Clause | yes (1) |
| libwinpthread-1.dll | libwinpthread-14.0.0.r777.g38da246f8-1 | MIT AND BSD-3-Clause | yes (1) |
| libxml2-16.dll | libxml2-2.15.4-3 | MIT | yes (1) |
| libxslt-1.dll | libxslt-1.1.45-1 | custom | **none installed** |
| libz-1.dll | zlib-1.4-2 | Zlib | yes (1) |
| libzstd.dll | zstd-1.6.0-1 | BSD-3-Clause OR GPL-2.0-or-later | yes (1) |
| zlib1.dll | zlib-1.4-2 | Zlib | yes (1) |
| libgnustep-back-033.dll | gnustep-back-0.33.0-1 | LGPL-2.1-or-later | yes (1) |
| GSWIN32.dll | gnustep-gui-0.33.0-1 | LGPL-2.1-or-later | yes (1) |
| libgmodel.dll | gnustep-gui-0.33.0-1 | LGPL-2.1-or-later | yes (1) |
| RTFConverter.dll | gnustep-gui-0.33.0-1 | LGPL-2.1-or-later | yes (1) |

The four bundles live under `lib/GNUstep/Bundles/`: `libgnustep-back-033.bundle` (the Windows backend),
`GSPrinting/GSWIN32.bundle`, `libgmodel.bundle` and `TextConverters/RTFConverter.bundle`.

## Data files, and what this build needs

Imports can't show data. Everything below is under `clang64/`, with the package that installed it (pacman's file
list). "Needed" is **by reading, not observed**: nothing has been launched, so the launch test (LAUNCH-TEST-PLAN.md)
has to confirm each line, and anything marked optional left out of a first zip until it does.

| Path | Files | Size | Package | This build | Why |
|---|---|---|---|---|---|
| `lib/GNUstep/Libraries/gnustep-base/.../Resources` (English.lproj, Languages, character sets, time zones) | 669 | 2.0 MB | gnustep-base | needed | Foundation reads them at start; other languages' `.lproj` optional |
| `lib/GNUstep/Libraries/gnustep-base/.../Resources/GSTLS/ca-certificates.crt` | 1 | | gnustep-base | optional | TLS only; the app makes no connections. Its own terms (a CA bundle) not in the package's licence: flag 9 |
| `lib/GNUstep/Libraries/gnustep-gui/.../Resources` (English.lproj, ColorSpaces) | 47 | 0.5 MB | gnustep-gui | needed | the menu, the find field and panels load their strings and nibs from here |
| `lib/GNUstep/Images` | 148 | 0.9 MB | gnustep-gui | needed (assumed) | menu and control images (`common_*`) |
| `lib/GNUstep/KeyBindings` | 1 | 4 KB | gnustep-gui | needed | text-field editing keys in the find bar |
| `lib/GNUstep/Bundles/libgnustep-back-033.bundle` | | | gnustep-back | needed | the Windows backend, loaded at start |
| `lib/GNUstep/Bundles/TextConverters/RTFConverter.bundle` | | | gnustep-gui | optional | RTF on the pasteboard |
| `lib/GNUstep/Bundles/GSPrinting/GSWIN32.bundle` | | | gnustep-gui | optional | printing; the app has no Print |
| `lib/GNUstep/Bundles/libgmodel.bundle` | | | gnustep-gui | optional | old `.gmodel` interface files; none used |
| `lib/GNUstep/Fonts` (Helvetica.nfont: URW `n019*` Type 1) | 25 | 0.6 MB | gnustep-back | optional (assumed) | for GNUstep's own font backend; the Windows backend uses Windows fonts. Font terms not in the package's licence: flag 9 |
| `lib/GNUstep/ColorPickers` | 19 | 0.2 MB | gnustep-gui | optional | colour panel; not used |
| `lib/GNUstep/Sounds` | 11 | 0.6 MB | gnustep-gui | optional | named sounds; the bell is the view's own |
| `lib/GNUstep/Services`, `PostScript`, `DTDs` | 14 | 0.2 MB | gnustep-gui, gnustep-base | optional | services menu, printing, XML property-list DTDs |
| `etc/fonts/fonts.conf`, `conf.d` | | | fontconfig | needed | the view looks fonts up through fontconfig (`src/COTTerminalView.mm:113`) |
| `share/GNUstep/Makefiles` | 140 | 1.2 MB | gnustep-base | not needed | build files |
| ICU data (`bin/libicudt78.dll`) | 1 | 32 MB | icu | needed (imported) | can't be dropped without a gnustep-base built without ICU |

Provenance: every file above and every DLL in the table before comes from the MSYS2 CLANG64 packages listed, installed
by pacman with signature checks into a local MSYS2 CLANG64 root; exact versions are
in the tables. Nothing was built from source here except CocoaTerminal itself.

## Flags for review (doubts, not conclusions)

1. **jbigkit is declared `GPL-2.0`** (pulled in only by `libtiff-6.dll`, which gnustep-gui imports). Its installed
   `COPYING` is the GPL v2 text. Shipping a GPL library in the same zip as Apache-2.0 libraries (openssl, libdispatch,
   libc++, BlocksRuntime, lerc) is the classic compatibility question, and if the declaration means "v2 only" the
   combination can't be resolved by moving to GPL-3. Options: a libtiff built without JBIG, leaving TIFF support out of
   the zip, or a reviewed decision to accept it. *Assumption, unverified:* upstream jbigkit may say "v2 or later"; I
   didn't read outside sources.
2. **No licence text installed** for 8 packages: gmp, gnutls, nettle (libnettle, libhogweed), libidn2, icu, p11-kit,
   libxslt, giflib. A zip must carry their texts, so they have to come from the package sources; not done here.
3. **"custom" licences** (bzip2, fontconfig, libjpeg-turbo, libpng, libxslt): the texts must be read, and any
   attribution they require put in the zip.
4. **LGPL obligations** (gnustep-base/gui/back, glib, cairo, graphite2, iconv, gettext, gmp, gnutls, nettle, libidn2,
   libtasn1, libunistring, xz): ship as separate replaceable DLLs (they are), include the licence texts, and give the
   corresponding source or a written offer. The source for these MSYS2 builds would need to be pinned to the exact
   package versions above.
5. **Dual-licensed:** freetype (GPL-2.0-or-later OR FTL; FTL needs a credit line in the docs), cairo (LGPL-2.1 OR
   MPL-1.1), zstd (BSD OR GPL-2.0). A choice has to be recorded for each.
6. **Network and TLS code comes along:** gnustep-base imports libcurl and gnutls; curl brings openssl 4.1.1, ngtcp2,
   nghttp2/3 and libssh2. A terminal doesn't use them, but they load. Shipping strong cryptography can carry
   export-classification questions. Not assessed.
7. **`conpty.dll` and `OpenConsole.exe` are not on this machine.** The `Microsoft.Windows.Console.ConPTY` package isn't
   installed here, so there are no installed licence materials to check. The README's "MIT" note is not evidence for
   redistribution (per review). Getting the package is an outside read and wasn't done.
8. **Size:** the closure is large; `libicudt78.dll` alone is 32 MB. Not a rights question, but it shapes P4.
9. **Data with terms of their own:** the URW Type 1 fonts in `lib/GNUstep/Fonts` and the CA bundle in `GSTLS`
   come inside LGPL packages but carry their own licences, not installed here. Both look optional for this build
   (above); leaving them out avoids the question.

## Not covered

The app's own icon and any fonts we'd ship; which optional data a launch shows is really needed; source-offer
logistics; the CocoaTerminal
library's own LGPL-2.1 notice (it's linked statically into the exe, so the LGPL relinking terms for our own code need
stating too).
