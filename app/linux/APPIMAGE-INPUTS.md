# CocoaTerminal.app on Linux: the AppImage inputs

This folder is the app's half of a gnustep-packager (v0.1.37) AppImage: the manifest, the build and stage scripts,
the bundle's Info-gnustep.plist, the licence texts and the icon. The `appimage` job in
`.github/workflows/release.yml` builds it on Ubuntu 24.04 from pinned sources and starts it on clean Ubuntu 24.04,
Debian 13 and Fedora 42.

## Files

- `package.manifest.json`: the manifest (schema 1). Every field the checker requires is written out, even
  where a default exists, because the checker reads the file before defaults are merged.
- `build-app.sh` (pipeline.build) and `stage-app.sh` (pipeline.stage): POSIX sh, run by the packager from the
  repo root.
- `Info-gnustep.plist`: copied into `app/CocoaTerminal.app/Resources/`. Bundle id `com.danjboyd.CocoaTerminal`.
- `cocoaterminal.png` (256x256) is drawn from the same picture as `cocoaterminal.svg` by `render-icon.py`
  (Python standard library only). A placeholder until a designed icon exists.
- `licences/`: the licence texts `notices.txt` lists.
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
   `gnustep-packager.ps1 -Command manifest-check` (with this manifest). It's quick, and it names a mistake before
   anything is built.
2. **Start fresh.** Before the pipeline starts, `dist/`, `dist/stage` and `build-appimage/` must not exist under the
   repo root, or any AppImage left in `dist/packages` from an earlier run must be removed. The packager deletes an
   old AppImage of the same name only just before writing the new one, so a run that stops earlier leaves the old
   file looking current. The scripts can't guard this themselves: the packager creates `dist/logs` before the build
   step starts. They refuse only their own leftovers (`build-appimage/`, the stage).
3. Build on the oldest system the AppImage should run on: Ubuntu 24.04, with its packages in the job's list. The
   AppImage needs that system's C library (2.39) or a newer one. Set `GNUSTEP_SH` (the toolchain's GNUstep.sh, sourced
   by pipeline.shell's bootstrap) and `GNUSTEP_TOOLCHAIN_ROOT` (the toolchain root holding Local/Library and
   Local/Tools, with Trellis installed). Optional: `COT_NOTICES_DIR` (default `app/linux/licences`) and
   `COT_LIBVTERM_COPYRIGHT` (default `/usr/share/doc/libvterm0/copyright`). Then run the pipeline.
4. **Check the new AppImage on its own:** take it only from a run whose log ends in success, and record its name,
   size and sha256 from that run. A file in `dist/packages` is not evidence by itself.

The scripts write their records (tool versions, the executable's ldd closure, every staged file with its sha256) to
stdout, which the packager keeps under `dist/logs`. Nothing of that goes into the stage.

## What the checks do and don't cover

- **Library closure:** `runtimeClosure: strict` with `requireLoaderSearchPath: true` makes a missing library or an
  unsafe search path fatal, and `allowedSystemLibraries` names the only libraries that may come from the host.
- **Startup check:** `smoke.mode: launch-only` passes when the app exits 0 or is still running after the startup
  wait (5 s by default), within `timeoutSeconds` (30). It also fails on a missing runtime part, an exception or a
  GNUstep alert panel. It shows that the app starts; it doesn't show that the terminal works, a normal desktop, or
  FUSE mounting.
- **stage-app.sh** refuses: a missing tool, executable or toolchain folder; a failed copy; a missing helper program
  or required library; a missing licence file the manifest lists; a system library that belongs to no installed
  package, or whose package has no licence file; and a finished stage lacking any file the manifest relies on.

## Bundled, and left to the system

- Bundled: the app; GNUstep's Local/Library (without Headers and Documentation); the helper programs gdnc
  (notifications), gpbs (pasteboard: copy and paste) and make_services (first launch), which gnustep-gui starts; and
  every library they and the window themes link, except the ones below.
- Bundled too: the DejaVu Sans and DejaVu Sans Mono fonts. gnustep-gui falls back to DejaVu, and Fedora doesn't install
  it: without it the menus fail there.
- Left to the system: the C runtime, and the C++ runtime (libstdc++, libgcc_s). The OpenGL driver is the system's and
  is loaded into the app, so the C++ runtime must be as new as that driver needs. libEGL and libGL are loaded at run
  time when they're there; without them the app draws with Cairo.
- Not bundled: the `defaults` tool (the manifest sets no packagedDefaults, and the app reads defaults through
  gnustep-base, never by running the tool).
- The CocoaTerminal library links statically into the app. The build has no download steps.

## Not tested

- Starting the app is all the clean systems check: no typing, copy and paste or window themes, and no real desktop,
  graphics card or FUSE mount.

## Not done yet

- The zstd, musl and mimalloc versions inside the AppImage launcher are inferred, not confirmed.
- A release needs the source of the bundled libraries beside it. gnustep-packager's `scripts/collect-sources.ps1` makes
  that archive from the build's provenance file; what gnustep-cli-new built (GNUstep, libobjc2, libdispatch) has to be
  added from the commits and patches in the toolchain's `source-lock.json`. The job runs it and keeps only the list.
