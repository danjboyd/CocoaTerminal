# SPDX-License-Identifier: LGPL-2.1-or-later
# Copyright (C) 2026 Daniel Boyd
"""Fills the gnustep-packager stage for CocoaTerminal's Windows MSI (pipeline.stage).

Usage, from the repo root: python -I app/windows/stage-msi.py <stage dir> <built CocoaTerminal.exe>
Environment:
  COT_CLANG64                the MSYS2 CLANG64 root the exe was built with (holding bin/, lib/GNUstep, etc/fonts)
  COT_PACMAN_LOCAL           that installation's pacman database (var/lib/pacman/local), to map files to packages
  COT_WIN_EXTRA_LICENSES     licence texts for the packages MSYS2 installs none for, named <package>-<version>-<file>.txt
  COT_TRELLIS                Trellis built for this toolchain (bin/Trellis-0.dll, bin/TrellisEngine-0.dll and
                             COPYING.LIB), required when the exe was built with Preferences (imports Trellis-0.dll)
  COT_THEMES                 optional: window themes built for this toolchain, one folder per theme holding
                             <Name>.theme, licenses/ (its licence files) and COMMIT (the commit it was built from)

What it stages:
  app/CocoaTerminal.app/      the exe, Info-gnustep.plist and the icon
  runtime/bin/                every DLL the exe and the Windows backend bundle import, recursively, from COT_CLANG64/bin
  runtime/lib/GNUstep/        gnustep-base's and gnustep-gui's resources (without GSTLS's CA bundle), the Windows
                              backend bundle, Images and KeyBindings
  runtime/lib/GNUstep/Themes/ the themes from COT_THEMES, if set
  runtime/etc/fonts/          fontconfig's configuration
  metadata/licenses/          CocoaTerminal's licence, THIRD-PARTY-NOTICES.md, and windows/<package>/ for every package
                              a shipped file comes from, plus windows/FILE-PACKAGES.txt mapping each shipped runtime file
                              to its package

Fails closed: it refuses an existing stage, any shipped runtime file whose package can't be found, any package with no
licence text, and conpty.dll, OpenConsole.exe, the URW fonts or the CA bundle in the stage. Records (every staged file
with its sha256) go to stdout, never into the stage.
"""
import glob
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys


def fail(message):
    sys.exit("stage-msi.py: " + message)


if len(sys.argv) != 3:
    fail("usage: stage-msi.py <stage dir> <built CocoaTerminal.exe>")
stage, exe = sys.argv[1], sys.argv[2]
env = {k: os.environ.get(k) for k in ("COT_CLANG64", "COT_PACMAN_LOCAL", "COT_WIN_EXTRA_LICENSES")}
for key, value in env.items():
    if not value or not os.path.isdir(value):
        fail(f"set {key} to an existing folder")
clang64, pacman_local, extra_licenses = env["COT_CLANG64"], env["COT_PACMAN_LOCAL"], env["COT_WIN_EXTRA_LICENSES"]
here = os.path.dirname(os.path.abspath(__file__))
repo = os.path.dirname(os.path.dirname(here))
if os.path.exists(stage):
    fail(f"{stage} already exists (an earlier run); remove it first")
if not os.path.isfile(exe):
    fail(f"{exe} not found; build the CocoaTerminalApp target first")
readobj = os.path.join(clang64, "bin", "llvm-readobj.exe")
if not os.path.isfile(readobj):
    fail(f"{readobj} not found")

app = os.path.join(stage, "app", "CocoaTerminal.app")
runtime = os.path.join(stage, "runtime")
licenses = os.path.join(stage, "metadata", "licenses")
for folder in (os.path.join(app, "Resources"), os.path.join(runtime, "bin"), os.path.join(runtime, "lib", "GNUstep"),
               os.path.join(runtime, "etc"), os.path.join(licenses, "windows"), os.path.join(stage, "metadata", "icons")):
    os.makedirs(folder)

# The app bundle.
shutil.copy2(exe, os.path.join(app, "CocoaTerminal.exe"))
# Window tabs for themes without them: a module the exe loads from its own folder (see app/main.mm).
tabbing = os.path.join(os.path.dirname(os.path.abspath(exe)), "CocoaTerminalWindowTabbing.dll")
if not os.path.isfile(tabbing):
    fail(f"{tabbing} is missing: build the CocoaTerminalApp target, which builds it too")
shutil.copy2(tabbing, os.path.join(app, "CocoaTerminalWindowTabbing.dll"))
# In-app updates, when the build has them: gp-update-helper.exe beside the exe, where the updater looks, and the
# licence texts of gnustep-packager (MIT) and the Monocypher code in the helper, from the checkout the build used.
helper = os.path.join(os.path.dirname(os.path.abspath(exe)), "gp-update-helper.exe")
if os.path.isfile(helper):
    updater_dir = os.environ.get("COCOATERMINAL_UPDATER_DIR", "")
    updater_licences = {os.path.join(updater_dir, "..", "..", "LICENSE"): "gnustep-packager-LICENSE.txt",
                        os.path.join(updater_dir, "gp-update-helper", "Source", "monocypher", "LICENCE.md"):
                            "monocypher-LICENCE.md"}
    if not updater_dir or not all(os.path.isfile(path) for path in updater_licences):
        fail("the build has gp-update-helper.exe: set COCOATERMINAL_UPDATER_DIR to the updater/objc it was built from")
    shutil.copy2(helper, os.path.join(app, "gp-update-helper.exe"))
    for source, name in updater_licences.items():
        shutil.copy2(source, os.path.join(licenses, name))
shutil.copy2(os.path.join(repo, "app", "linux", "Info-gnustep.plist"), os.path.join(app, "Resources", "Info-gnustep.plist"))
shutil.copy2(os.path.join(repo, "app", "linux", "cocoaterminal.png"), os.path.join(app, "Resources", "CocoaTerminal.png"))
shutil.copy2(os.path.join(repo, "app", "linux", "cocoaterminal.png"), os.path.join(stage, "metadata", "icons", "app.png"))

# GNUstep's data: the resources Foundation and AppKit read, the Windows backend (loaded at run time), menu and control
# images, and the text-editing key bindings. Left out: GSTLS's CA bundle (its own terms; the app makes no connections),
# other optional data (PACKAGING-RIGHTS.md lists it).
gs_src, gs_dst = os.path.join(clang64, "lib", "GNUstep"), os.path.join(runtime, "lib", "GNUstep")
for part in (os.path.join("Libraries", "gnustep-base"), os.path.join("Libraries", "gnustep-gui"),
             os.path.join("Bundles", "libgnustep-back-033.bundle"), "Images", "KeyBindings"):
    source = os.path.join(gs_src, part)
    if not os.path.isdir(source):
        fail(f"{source} not found")
    shutil.copytree(source, os.path.join(gs_dst, part))
for tls in glob.glob(os.path.join(gs_dst, "Libraries", "gnustep-base", "Versions", "*", "Resources", "GSTLS")):
    shutil.rmtree(tls)
shutil.copytree(os.path.join(clang64, "etc", "fonts"), os.path.join(runtime, "etc", "fonts"))


# Every DLL the exe and the backend bundle import, followed through clang64/bin. Windows' own DLLs aren't there.
def imports(path):
    out = subprocess.run([readobj, "--coff-imports", path], capture_output=True, text=True, check=True).stdout
    return {name.lower() for name in re.findall(r"^\s*Name:\s*(\S+\.dll)\s*$", out, re.M | re.I)}


available = {os.path.basename(p).lower(): p for p in glob.glob(os.path.join(clang64, "bin", "*.dll"))}
# Trellis isn't an MSYS2 package: its DLLs come from COT_TRELLIS, and its licence from there too.
TRELLIS_PACKAGE = "gnustep-trellis"
trellis = os.environ.get("COT_TRELLIS")
trellis_dlls = {}
if "trellis-0.dll" in imports(exe):
    if not trellis or not os.path.isdir(trellis):
        fail("the exe imports Trellis-0.dll: set COT_TRELLIS to the Trellis build (bin/ and COPYING.LIB)")
    for name in ("Trellis-0.dll", "TrellisEngine-0.dll"):
        path = os.path.join(trellis, "bin", name)
        if not os.path.isfile(path):
            fail(f"{path} is missing")
        trellis_dlls[name.lower()] = path
    if not os.path.isfile(os.path.join(trellis, "COPYING.LIB")):
        fail(f"{os.path.join(trellis, 'COPYING.LIB')} is missing")
    available.update(trellis_dlls)
# Window themes (not MSYS2 packages): each built from its own repository at a pinned commit, with its licence.
THEME_PACKAGE = "theme-{}"
with open(os.path.join(repo, "app", "windows", "package.manifest.json"), encoding="utf-8") as handle:
    manifest_notices = json.load(handle)["compliance"]["runtimeNotices"]
themes_root = os.environ.get("COT_THEMES")
themes = {}  # name -> its folder in COT_THEMES
if themes_root:
    if not os.path.isdir(themes_root):
        fail(f"COT_THEMES is set but {themes_root} isn't a folder")
    for name in sorted(os.listdir(themes_root)):
        folder = os.path.join(themes_root, name)
        bundle = os.path.join(folder, f"{name}.theme")
        if not os.path.isdir(bundle):
            fail(f"{bundle} is missing")
        if not glob.glob(os.path.join(folder, "licenses", "*")):
            fail(f"{name}: no licence files in {os.path.join(folder, 'licenses')}")
        if not os.path.isfile(os.path.join(folder, "COMMIT")):
            fail(f"{name}: no COMMIT file in {folder}")
        # The commit package.manifest.json's notice for the theme names, so the notice is the shipped theme's.
        with open(os.path.join(folder, "COMMIT"), encoding="utf-8") as handle:
            built = handle.read().strip()
        pinned = [notice.get("version") for notice in manifest_notices if name in notice.get("libraries", [])]
        if pinned != [built]:
            fail(f"{name} was built from {built}, but package.manifest.json's notice for it names {pinned or 'nothing'}")
        shutil.copytree(bundle, os.path.join(gs_dst, "Themes", f"{name}.theme"))
        themes[name] = folder
queue = [exe, tabbing] + ([helper] if os.path.isfile(helper) else [])
queue += glob.glob(os.path.join(gs_dst, "Bundles", "**", "*.dll"), recursive=True)
queue += glob.glob(os.path.join(gs_dst, "Themes", "**", "*.dll"), recursive=True)
seen, bundled = set(), {}
while queue:
    for name in imports(queue.pop()) - seen:
        seen.add(name)
        if name in available:
            bundled[name] = available[name]
            queue.append(available[name])
for name, path in sorted(bundled.items()):
    shutil.copy2(path, os.path.join(runtime, "bin", os.path.basename(path)))

# Which package each shipped runtime file comes from, from pacman's own file lists.
owner = {}
for files in glob.glob(os.path.join(pacman_local, "*", "files")):
    package = os.path.basename(os.path.dirname(files))
    with open(files, encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if line.startswith("clang64/") and not line.endswith("/"):
                owner[line[len("clang64/"):].lower()] = package


def source_of(staged_rel):
    """The clang64-relative path a staged runtime file came from."""
    parts = staged_rel.split("/")
    if parts[0] == "bin":
        return "bin/" + parts[-1]
    return staged_rel  # lib/GNUstep/... and etc/fonts/... keep their clang64 layout


mapping, uncovered = [], []
for dirpath, _, filenames in os.walk(runtime):
    for filename in filenames:
        rel = os.path.relpath(os.path.join(dirpath, filename), runtime).replace(os.sep, "/")
        package = owner.get(source_of(rel).lower())
        if package is None and rel.startswith("bin/") and filename.lower() in trellis_dlls:
            package = TRELLIS_PACKAGE
        theme = re.match(r"lib/GNUstep/Themes/([^/]+)\.theme/", rel)
        if package is None and theme and theme.group(1) in themes:
            package = THEME_PACKAGE.format(theme.group(1))
        if package is None:
            uncovered.append(rel)
        else:
            mapping.append((rel, package))
if uncovered:
    fail("no package owns these staged runtime files: " + ", ".join(sorted(uncovered)[:20]))

# Licence texts for every package in the map: MSYS2's installed ones (share/licenses/<name>/), else the extra texts.
packages = sorted({package for _, package in mapping})
missing = []
from_sources = {}  # package folder -> its texts, for packages MSYS2 installs no licence file for
for package in packages:
    if package == TRELLIS_PACKAGE:
        os.makedirs(os.path.join(licenses, "windows", TRELLIS_PACKAGE))
        shutil.copy2(os.path.join(trellis, "COPYING.LIB"),
                     os.path.join(licenses, "windows", TRELLIS_PACKAGE, "COPYING.LIB"))
        continue
    theme = next((name for name in themes if package == THEME_PACKAGE.format(name)), None)
    if theme is not None:
        os.makedirs(os.path.join(licenses, "windows", package))
        for text in glob.glob(os.path.join(themes[theme], "licenses", "*")):
            shutil.copy2(text, os.path.join(licenses, "windows", package))
        continue
    match = re.match(r"mingw-w64-clang-x86_64-(.+)-([^-]+-[^-]+)$", package)
    if not match:
        fail(f"can't parse the package name {package}")
    name, version = match.groups()
    target = os.path.join(licenses, "windows", f"{name}-{version}")
    installed = os.path.join(clang64, "share", "licenses", name)
    extras = sorted(glob.glob(os.path.join(extra_licenses, f"{name}-{version.rsplit('-', 1)[0]}-*.txt")))
    if os.path.isdir(installed) and any(os.scandir(installed)):
        shutil.copytree(installed, target)
    elif extras:
        os.makedirs(target)
        for extra in extras:
            shutil.copy2(extra, target)
        from_sources[f"{name}-{version}"] = (package, [os.path.basename(extra) for extra in extras])
    else:
        missing.append(package)
if missing:
    fail("no licence text for: " + ", ".join(missing))
with open(os.path.join(licenses, "windows", "FILE-PACKAGES.txt"), "w", encoding="utf-8", newline="\n") as handle:
    handle.write("# Each shipped runtime file (relative to runtime/) and the MSYS2 CLANG64 package it comes from"
                 " (gnustep-trellis: built from github.com/danjboyd/gnustep-trellis).\n")
    for name, folder in sorted(themes.items()):
        with open(os.path.join(folder, "COMMIT"), encoding="utf-8") as commit:
            handle.write(f"# {THEME_PACKAGE.format(name)}: the {name} window theme, built from its repository at"
                         f" {commit.read().strip()}.\n")
    for rel, package in sorted(mapping):
        handle.write(f"{rel}\t{package}\n")
# A stable name for package.manifest.json's notice of these (the folders above carry versions): which packages' texts
# come from their upstream source releases, and the libraries shipped from each.
with open(os.path.join(licenses, "windows", "UPSTREAM-LICENSES.txt"), "w", encoding="utf-8", newline="\n") as handle:
    handle.write("# MSYS2 installs no licence file for these packages. Their texts are taken from each package's upstream\n"
                 "# source release and kept in the package's folder beside this file. Each line: the folder, its texts,\n"
                 "# then the runtime files shipped from that package.\n")
    for folder, (package, texts) in sorted(from_sources.items()):
        shipped = sorted(rel for rel, owner in mapping if owner == package)
        handle.write(f"{folder}\t{' '.join(texts)}\t{' '.join(shipped)}\n")
shutil.copy2(os.path.join(repo, "COPYING.LESSER"), os.path.join(licenses, "CocoaTerminal-LGPL-2.1.txt"))
shutil.copy2(os.path.join(repo, "app", "THIRD-PARTY-NOTICES.md"), os.path.join(licenses, "THIRD-PARTY-NOTICES.md"))

# Things that must not be in the stage.
for dirpath, dirnames, filenames in os.walk(stage):
    for name in filenames + dirnames:
        lower = name.lower()
        if lower in ("conpty.dll", "openconsole.exe", "gstls", "ca-certificates.crt") or lower.endswith(".nfont"):
            fail(f"{os.path.join(dirpath, name)} is in the stage; it isn't meant to be")
for path in ("app/CocoaTerminal.app/CocoaTerminal.exe", "app/CocoaTerminal.app/CocoaTerminalWindowTabbing.dll", "metadata/licenses/CocoaTerminal-LGPL-2.1.txt",
             "metadata/licenses/THIRD-PARTY-NOTICES.md", "metadata/licenses/windows/FILE-PACKAGES.txt",
             "metadata/licenses/windows/UPSTREAM-LICENSES.txt",
             "runtime/etc/fonts/fonts.conf", "runtime/lib/GNUstep/Bundles/libgnustep-back-033.bundle/libgnustep-back-033.dll"):
    if not os.path.isfile(os.path.join(stage, path)) or os.path.getsize(os.path.join(stage, path)) == 0:
        fail(f"the stage lacks {path}")

# For the run's log.
print(f"stage-msi.py: {len(bundled)} DLLs, {len(mapping)} runtime files from {len(packages)} packages")
for dirpath, _, filenames in sorted(os.walk(stage)):
    for filename in sorted(filenames):
        path = os.path.join(dirpath, filename)
        with open(path, "rb") as handle:
            digest = hashlib.sha256(handle.read()).hexdigest()
        print(digest, os.path.relpath(path, stage).replace(os.sep, "/"))
print(f"stage-msi.py: staged {stage}")
