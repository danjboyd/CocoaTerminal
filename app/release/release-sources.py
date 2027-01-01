#!/usr/bin/env python3
"""Fetches the sources gnustep-packager's collect-sources.ps1 can't find by itself, for its -ToolchainSources.

usage: python3 -I release-sources.py OUT TRELLIS_COMMIT WINUI_COMMIT APPIMAGE_PROVENANCE MSI_PROVENANCE

Writes OUT/toolchain/SOURCES.json (the GNUstep toolchain) and OUT/app/SOURCES.json (Trellis, WinUITheme and
CocoaTerminal itself), each with its archive. toolchain-sources.json and source-lock.json, beside this file, describe the
toolchain: when the workflow moves to another toolchain, both have to be replaced. If they aren't, collect-sources.ps1
finds no source for the toolchain's libraries and stops."""
import hashlib, io, json, os, re, sys, tarfile, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def fetch(repo, commit):
    """GitHub's snapshot of a commit. git archive writes the commit's ID in it, which is checked here."""
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        sys.exit(f"{repo}: '{commit}' isn't a full commit ID")
    url = f"https://codeload.github.com/{repo}/tar.gz/{commit}"
    for attempt in range(4):
        try:
            with urllib.request.urlopen(url, timeout=120) as reply:
                data = reply.read()
            break
        except OSError as error:
            if attempt == 3:
                sys.exit(f"{url}: {error}")
            time.sleep(5 * (attempt + 1))
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.next()
        if tar.pax_headers.get("comment") != commit:
            sys.exit(f"{url} isn't the snapshot of that commit")
    print(f"{repo} {commit} ({len(data)} bytes)")
    return data


def write(folder, name, document, members):
    os.makedirs(folder)
    document["archive"] = name + ".tar"
    with tarfile.open(f"{folder}/{name}.tar", "w") as tar:
        for path, data in sorted(members.items()):
            entry = tarfile.TarInfo(f"{name}/{path}")
            entry.size, entry.mode = len(data), 0o644
            tar.addfile(entry, io.BytesIO(data))
    with open(f"{folder}/SOURCES.json", "w") as file:
        json.dump(document, file, indent=1)


def toolchain(out):
    with open(f"{HERE}/toolchain-sources.json") as file:
        document = json.load(file)
    members, patches = {}, {}
    # The recipes first: the patches are in gnustep-cli-new's snapshot.
    for recipe in document["recipes"]:
        path = recipe["path"]
        found = re.fullmatch(r"recipes/gnustep-cli-new-([0-9a-f]{40})\.tar\.gz", path)
        if found:
            members[path] = fetch("danjboyd/gnustep-cli-new", found[1])
            with tarfile.open(fileobj=io.BytesIO(members[path])) as tar:
                for entry in tar:
                    if entry.isfile() and entry.name.endswith(".patch"):
                        data = tar.extractfile(entry).read()
                        patches[sha256(data)] = data
        else:
            with open(f"{HERE}/{os.path.basename(path)}", "rb") as file:
                members[path] = file.read()
            if sha256(members[path]) != recipe["sha256"]:
                sys.exit(f"{os.path.basename(path)} and toolchain-sources.json are of different toolchains")
        recipe["sha256"] = sha256(members[path])
    for source in document["inputs"].values():
        path = source["path"]
        if path not in members:
            members[path] = fetch(source["url"].removeprefix("https://github.com/"), source["commit"])
        # GitHub may compress a snapshot differently one day; the commit is what counts.
        source["sha256"] = sha256(members[path])
        for patch in source["patches"]:
            if patch["sha256"] not in patches:
                sys.exit(f"{patch['path']} isn't in gnustep-cli-new's snapshot")
            members[patch["path"]] = patches[patch["sha256"]]
    write(f"{out}/toolchain", f"gnustep-toolchain-{document['release']}-sources", document, members)


def owner(path):
    """The source of a library the workflow builds itself."""
    name = path.rsplit("/", 1)[-1]
    if re.match(r"(lib)?Trellis(Engine)?[.-]", name):
        return "Trellis"
    if name.startswith("CocoaTerminalWindowTabbing."):
        return "CocoaTerminal"
    if name == "WinUITheme.dll":
        return "WinUITheme"
    return None


def app(out, trellis, winui, provenance):
    packages = []
    for path in provenance:
        with open(path) as file:
            packages.append(json.load(file))
    commits = {package["source"]["commit"] for package in packages}
    if len(commits) != 1 or any(package["source"]["dirty"] for package in packages):
        sys.exit("the packages weren't built from one clean commit")
    commit = commits.pop()
    members, inputs = {}, {}
    for name, repo, revision, licence in [
        ("Trellis", "gnustep-trellis", trellis, "LGPL-2.1-or-later"),
        ("WinUITheme", "plugins-themes-winuitheme", winui, "LGPL-2.1-or-later"),
        ("CocoaTerminal", "CocoaTerminal", commit, "LGPL-2.1-or-later"),
    ]:
        path = f"sources/{repo}-{revision}.tar.gz"
        members[path] = fetch(f"danjboyd/{repo}", revision)
        inputs[name] = {"path": path, "sha256": sha256(members[path]), "url": f"https://github.com/danjboyd/{repo}",
                        "commit": revision, "license": licence, "patches": []}
    artifacts = [{"name": package["artifact"]["name"],
                  "files": [{"path": library["path"], "sha256": library["sha256"], "buildId": library["buildId"],
                             "inputs": [owner(library["path"])]}
                            for library in package["runtimeLibraries"] if owner(library["path"])]}
                 for package in packages]
    document = {"formatVersion": 1, "release": commit[:12], "target": "CocoaTerminal", "recipes": [], "inputs": inputs,
                "artifacts": artifacts}
    write(f"{out}/app", "app-libraries-sources", document, members)


if __name__ == "__main__":
    if len(sys.argv) != 6:
        sys.exit(__doc__)
    toolchain(sys.argv[1])
    app(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:])
