#!/usr/bin/env python3
"""Puts the licenses of all crates that are compiled into the library into a folder: `stage_licenses.py FOLDER`.

Nearly all of them ask to come along with a binary. `crates.txt` has the license and the repository of each crate, also
of the few that have no license file. The crates are those for the platform that this runs on.
"""

import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

LICENSE = re.compile(r"(licen[sc]e|copying|copyright|notice|unlicense)[^/]*$", re.IGNORECASE)
# The GPL of programs and tests that aren't compiled, and of zstd, which is under the BSD license too
NOT_COMPILED = re.compile(r"(^|/)(programs|contrib|examples|tests)/|(^|/)zstd/COPYING$|\.rs$")


def cargo(*arguments):
    return subprocess.run(
        ["cargo", *arguments], cwd=Path(__file__).parent, check=True, stdout=subprocess.PIPE, encoding="utf-8"
    ).stdout


def license_files(folder, pattern):
    files = (path for path in folder.glob(pattern) if LICENSE.match(path.name) and path.is_file())
    return [path for path in files if not NOT_COMPILED.search(path.relative_to(folder).as_posix())]


def main():
    target = Path(sys.argv[1])
    tree = cargo("tree", "--locked", "--edges", "normal", "--prefix", "none", "--format", "{p}: {l}, {r}")
    crates = {line.removesuffix(" (*)").replace(" (proc-macro)", "") for line in tree.splitlines()}
    crates = sorted(line for line in crates if line and not line.startswith("c-polars "))
    target.mkdir(parents=True, exist_ok=True)
    (target / "crates.txt").write_text("\n".join(crates) + "\n", encoding="utf-8")

    packages = json.loads(cargo("metadata", "--locked", "--format-version", "1"))["packages"]
    packages = {(package["name"], package["version"]): package for package in packages}
    for line in crates:
        name, version = re.match(r"(\S+) v([^\s:]+)", line).groups()
        package = packages[name, version]
        folder = Path(package["manifest_path"]).parent
        files = license_files(folder, "**/*")
        if not files and package["source"].startswith("git+"):
            # One license for all crates of the repository
            folder = next(parent for parent in folder.parents if (parent / ".git").exists())
            files = license_files(folder, "*")
        if not files:
            print(f"{name}-{version} has no license file", file=sys.stderr)
        for path in files:
            copy = target / "crates" / f"{name}-{version}" / path.relative_to(folder)
            copy.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, copy)


if __name__ == "__main__":
    main()
