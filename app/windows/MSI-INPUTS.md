# CocoaTerminal.app on Windows: the MSI inputs

This folder is the app's half of a gnustep-packager (v0.1.33) MSI: the manifest and the stage script. The MSI has
been built and packaged from these files, **but no build of it has been installed or run yet**.

## Files

- `package.manifest.json`: the manifest. Its `compliance.runtimeNotices` name every shipped library that the
  packager can't trace to a licence file on its own: CocoaTerminal (with the window tabbing module), Trellis, the
  WinUI theme, and the MSYS2 packages that install no licence file.
- `stage-msi.py` (pipeline.stage): copies the exe, the DLLs it and the Windows backend import (followed
  recursively), GNUstep's resources, fontconfig's configuration, Trellis and any themes into the stage. It writes the
  licence texts of every package a shipped file comes from to `metadata/licenses/windows/`, with
  `FILE-PACKAGES.txt` (each runtime file and its package) and `UPSTREAM-LICENSES.txt` (packages whose texts come
  from their upstream source releases). It fails closed: see the docstring.
- From v0.1.33 the packager also adds its own copies of those upstream texts under `metadata/licenses/runtime/`.
  They match ours apart from line endings; ours stay, because their folders name the exact package version.

## Inputs

All built for one MSYS2 CLANG64 root (gnustep-base 1.32, gnustep-gui and gnustep-back 0.33, from MSYS2's own CI):

| Input | Environment variable | What it holds |
| --- | --- | --- |
| The CLANG64 root | `COT_CLANG64`, `COT_PACMAN_LOCAL`; `GP_GNUSTEP_CLI_ROOT` for the packager | the toolchain, and its pacman database to map files to packages |
| Licence texts MSYS2 doesn't install | `COT_WIN_EXTRA_LICENSES` | `<package>-<version>-<file>.txt`, from each package's upstream source release |
| Trellis v0.14.3 | `COT_TRELLIS` | `bin/Trellis-0.dll`, `bin/TrellisEngine-0.dll`, `COPYING.LIB` |
| Window themes | `COT_THEMES` | one folder per theme: `<Name>.theme`, `licenses/`, `COMMIT` |

The WinUI theme is pinned at 0.1.0-alpha19 (3ceb1edc): the version in its notice in `package.manifest.json`.
`stage-msi.py` refuses a theme built from any other commit. Without `GP_GNUSTEP_CLI_ROOT`, the packager looks up
DLL owners only in the machine's own MSYS2, which may hold other versions.

## Building it

Build, stage and package only:

```sh
pwsh -NoProfile -File <gnustep-packager>/scripts/run-packaging-pipeline.ps1 -Manifest app/windows/package.manifest.json \
  -Backend msi -SkipHostPreflight -SkipProvision -SkipSharedValidation -SkipBackendValidation
```

Remove `dist/msi-stage` first: the stage script refuses an existing stage. **`validate -Backend msi` installs the MSI
and starts the app**, so run it only on a machine set aside for that. The package step already checks the staged
layout and writes `dist/msi-packages/*.diagnostics.txt` (unresolved DLLs, missing dependency groups).

## Before a public release

The LGPL and GPL ask for the exact source of the shipped libraries, offered from the same place as the MSI.
gnustep-packager's `scripts/collect-sources.ps1` builds that archive from the package's provenance file. For this
MSI, built with v0.1.32 or later:

- **Fetched by the script:** the source packages of the MSYS2 libraries, from repo.msys2.org. That includes
  gnustep-base, gnustep-gui, gnustep-back, libobjc2 and libdispatch: the provenance file marks them `msys2Build`
  (MSYS2's own build, unchanged). v0.1.31 and earlier left them out.
- **Skipped by the script, to add by hand:**
  - Trellis: the v0.14.3 tag of github.com/danjboyd/gnustep-trellis.
  - The WinUI theme: the 0.1.0-alpha19 tag of github.com/danjboyd/plugins-themes-winuitheme.
  - CocoaTerminal itself, with the window tabbing module (`third_party/gnustep-window-tabbing`): this repository at
    the release's commit.
- **Not done yet:** the MSI hasn't been installed or run, under any theme.
