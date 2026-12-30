# CocoaTerminal.app on Linux: the AppImage inputs

This folder is the app's half of a gnustep-packager (v0.1.22) AppImage: the manifest, the build and stage scripts,
the bundle's Info-gnustep.plist and the icon. **These exact files have not been through a Linux build yet**; see
"Not tested" and "Not done yet" below before relying on them.

## Files

- `package.manifest.json`: the manifest (schema 1). Every field the v0.1.22 checker requires is written out, even
  where a default exists, because the checker reads the file before defaults are merged.
- `build-app.sh` (pipeline.build) and `stage-app.sh` (pipeline.stage): POSIX sh, run by the packager from the
  repo root.
- `Info-gnustep.plist`: copied into `app/CocoaTerminal.app/Resources/`. Bundle id `com.danjboyd.CocoaTerminal`.
- `cocoaterminal.png` (256x256) is drawn from the same picture as `cocoaterminal.svg` by `render-icon.py`
  (Python standard library only). A placeholder until a designed icon exists.
- No desktop file is kept here: the packager writes `com.danjboyd.CocoaTerminal.desktop` (desktopEntryName, used
  as written, so it includes `.desktop`) from the manifest.

## Paths

- All of the manifest's paths resolve against this folder (`app/linux/`). `pipeline.workingDirectory` is `../..`,
  the repo root, where both scripts run; so the stage is `dist/stage` to the scripts and `../../dist/stage` to the
  manifest, and every output root is under the repo root's `dist/`.
- Three working directories, each separate:
  - the pipeline's: the repo root, for building and staging only;
  - the app's at launch: `{@callerDirectory}` on Linux (platformOverrides.linux), so AppRun doesn't change
    directory and the app starts where the user launched it; `app/CocoaTerminal.app` elsewhere;
  - the shell's: the app restores the user's environment in the child before running the shell
    (`src/COTHostEnvironment.cpp`, from `cot::SpawnPlan::Make`): GP_HOST_VARS values come back, the names in GP_HOST_UNSET
    are removed, then GP_HOST_* and APPDIR, APPIMAGE, ARGV0, OWD are removed (the order of the packager's own
    xdg-open wrapper), and an empty working directory becomes GP_HOST_PWD. Nothing in the packager
    does this for the app; AppRun only exports the GP_HOST_* values.

## Running it

1. **Check the manifest on its own first** and stop unless it exits 0:
   `gnustep-packager.ps1 -Command manifest-check` (with this manifest). v0.1.22's all-in-one pipeline exits 0 on
   an invalid manifest and builds nothing, so its status alone proves nothing.
2. **Start fresh.** Before the pipeline starts, `dist/`, `dist/stage` and `build-appimage/` must not exist under the
   repo root, or any AppImage left in `dist/packages` from an earlier run must be removed. The packager deletes an
   old AppImage of the same name only just before writing the new one, so a run that stops earlier leaves the old
   file looking current. The scripts can't guard this themselves: the packager creates `dist/logs` before the build
   step starts. They refuse only their own leftovers (`build-appimage/`, the stage).
3. Set `GNUSTEP_SH` (the toolchain's GNUstep.sh, sourced by pipeline.shell's bootstrap),
   `GNUSTEP_TOOLCHAIN_ROOT` (the toolchain root holding Local/Library and Local/Tools) and `COT_NOTICES_DIR` (a folder
   holding every licence text named in `notices.txt`; the toolchain installs none). Optionally set
   `COT_LIBVTERM_COPYRIGHT` (default `/usr/share/doc/libvterm0/copyright`). Then run the pipeline with the manifest for
   the target: `targets/debian-13-amd64.manifest.json` for Debian 13 amd64 (its library allowlist and provenance are in
   `targets/debian-13-amd64.md`). The generic `package.manifest.json` has an empty allowlist, which the strict
   closure check doesn't accept for a real build.
4. **Check the new AppImage on its own:** take it only from a run whose log ends in success, and record its name,
   size and sha256 from that run. A file in `dist/packages` is not evidence by itself.

The scripts write their records (tool versions, the executable's ldd closure, every staged file with its sha256) to
stdout, which the packager keeps under `dist/logs`. Nothing of that goes into the stage. v0.1.22 doesn't act on
`validation.logs.retainOnSuccess`, so don't rely on it to remove logs.

## What the checks do and don't cover

- **Library closure:** `runtimeClosure: strict` with `requireLoaderSearchPath: true` makes a missing library or an
  unsafe search path fatal. `allowedSystemLibraries` is empty: that is allowed, but it means **no host-library
  allowlist is enforced**; libraries taken from the host are only logged. A list checked for one distribution
  belongs in its own reviewed manifest naming that target and where each entry comes from (not done yet).
- **Startup check:** `smoke.mode: launch-only` passes when the app exits 0 or is still running after the startup
  wait (5 s by default), within `timeoutSeconds` (30). It also fails on a missing runtime part, an exception or a
  GNUstep alert panel. It shows that the app starts; it doesn't show that the terminal works, a normal desktop, or
  FUSE mounting.
- **stage-app.sh** refuses: a missing tool, executable or toolchain folder; a failed copy; a missing helper program
  or required library; a missing licence file the manifest lists; libtiff or libjbig in the stage; and a finished
  stage lacking any file the manifest relies on.

## Bundled, and left to the system

- Bundled: the app; GNUstep's Local/Library (without Headers and Documentation); the helper programs gdnc
  (notifications), gpbs (pasteboard: copy and paste) and make_services (first launch), which gnustep-gui starts;
  libobjc, libdispatch, libvterm and libBlocksRuntime when linked.
- Not bundled: the `defaults` tool (the manifest sets no packagedDefaults, and the app reads defaults through
  gnustep-base, never by running the tool); libtiff and libjbig (jbigkit, GPL-2.0); every other system library.
- The CocoaTerminal library links statically into the app. The build has no download steps.

## Not tested

- None of these files, as committed, has been through manifest-check, a build, a stage or a package.
- Assumed, not checked: the bootstrap form (`. "$GNUSTEP_SH"`) for pipeline.shell; GNU `ldd` output with the library
  path in its third field; `cp -R` of Local/Library keeping its symlinks usable; the toolchain's Local/Tools holding
  the three helper programs; libvterm0's copyright at `/usr/share/doc/libvterm0/copyright`.
- Links clicked in the terminal open through `/usr/bin/xdg-open`, which doesn't yet get the user's environment back
  (see the app's own fix, separately).

## Not done yet

- **Licence notices:** every bundled part now has its text, listed in `notices.txt` with its source commit and required
  by stage-app.sh, and `../THIRD-PARTY-NOTICES.md` (staged too) maps each component to its text and source. The zstd,
  musl and mimalloc versions inside the AppImage launcher are inferred, not confirmed.
- The Debian 13 target manifest was taken from one build of 508b079; it has not been reviewed against this commit.
