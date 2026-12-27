#!/usr/bin/env python3
"""Puts the t3os files on an OrbStack machine, and keeps what somebody changed there.

  place.py NEW OLD [ROOT]     NEW and OLD are source folders. OLD can be missing

It compares each file in three ways, as UPDATING.md asks: the source before, the source now,
and the file on the machine. It prints one line for each file that it touched or left alone.
Python standard library only. The tests also run on Python 3.9 (macOS).
"""

from __future__ import annotations

import os
import sys
from pathlib import Path
from typing import Dict, List, Tuple

GUIDE = "usr/local/share/t3os/guide/"
Files = Dict[str, bytes]


def rules(source: Path) -> List[Tuple[str, str]]:
    """(verb, path) from orbstack/files.txt."""
    lines = (source / "orbstack/files.txt").read_text().splitlines()
    return [(line.split()[0], line.split()[1]) for line in lines if line.strip() and not line.startswith("#")]


def verb(path: str, known: List[Tuple[str, str]]) -> str:
    """What files.txt says about a file, or "" when it does not know it."""
    return next((v for v, p in known if path == p or p.endswith("/") and path.startswith(p)), "")


def tree(source: Path) -> Files:
    """Every file for the machine: its path without the first slash, and its content."""
    if not (source / "orbstack/files.txt").is_file():
        return {}
    known, files = rules(source), {}
    for base in (source / "stick/root", source / "orbstack/root"):
        for file in sorted(base.rglob("*")):
            path = file.relative_to(base).as_posix()
            if file.is_file() and file.name != ".DS_Store" and (base.parent.name == "orbstack" or verb(path, known) == "use"):
                files[path] = file.read_bytes()
    files["usr/local/bin/t3os-doctor"] = (source / "bin/t3os-doctor").read_bytes()
    files["usr/local/share/t3os/install-linux-user.sh"] = (source / "stick/install-linux-user.sh").read_bytes()
    guide = (source / "docs/guide.txt").read_text()
    names = [line.split()[1].partition("#")[0] for line in guide.splitlines() if line.strip() and not line.startswith("#")]
    for name in ["docs/guide.txt", *names]:
        files[GUIDE + name] = (source / name).read_bytes()
    return files


def write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    part = path.with_name(path.name + ".t3os-part")
    part.write_bytes(data)
    part.chmod(0o755 if data.startswith(b"#!") and "/etc/t3os/" not in str(path) else 0o644)
    os.replace(part, path)


def place(new: Files, old: Files, root: Path) -> Dict[str, List[str]]:
    """Installs, deletes and keeps files. Returns what it did, by kind."""
    done: Dict[str, List[str]] = {"installed": [], "deleted": [], "kept": []}
    for path, data in new.items():
        target = root / path
        here = target.read_bytes() if target.is_file() else None
        if here == data:
            continue
        if path not in old or here == old[path]:
            write(target, data)
            done["installed"].append(path)
        elif old[path] != data or here is not None:
            done["kept"].append(path)
        # Not on the machine, and the same in both sources: somebody removed it.
    for path, data in old.items():
        target = root / path
        if path in new or not target.is_file():
            continue
        if target.read_bytes() == data:
            target.unlink()
            done["deleted"].append(path)
        else:
            done["kept"].append(path)
    return done


def main() -> int:
    new, old = Path(sys.argv[1]), Path(sys.argv[2])
    done = place(tree(new), tree(old), Path(sys.argv[3] if len(sys.argv) > 3 else "/"))
    for kind, paths in done.items():
        for path in paths:
            print(f"{kind} /{path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
