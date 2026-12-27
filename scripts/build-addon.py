#!/usr/bin/env python3
"""Build a deterministic InDrop add-on archive from Git-tracked files."""
import gzip
import hashlib
import io
import subprocess
import sys
import tarfile
from pathlib import Path


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: scripts/build-addon.py <addon-directory> <output.tar.gz>")
    repo = Path(__file__).resolve().parent.parent
    src = (repo / sys.argv[1]).resolve()
    prefix = src.relative_to(repo).as_posix().rstrip("/") + "/"
    dest = Path(sys.argv[2])
    listing = subprocess.check_output(
        ["git", "ls-files", "-s", "-z", "--", prefix], cwd=repo
    )
    files = []
    for entry in listing.split(b"\0"):
        if not entry:
            continue
        meta, name = entry.decode().split("\t", 1)
        mode = meta.split()[0]
        if mode not in ("100644", "100755"):
            raise SystemExit(f"unsupported file mode for {name}: {mode}")
        files.append((name[len(prefix):], name, mode))
    if not any(rel == "addon.json" for rel, _, _ in files):
        raise SystemExit(f"no tracked addon.json in {prefix}")

    dest.parent.mkdir(parents=True, exist_ok=True)
    with open(dest, "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tf:
                for rel, name, mode in sorted(files):
                    data = (repo / name).read_bytes()
                    info = tarfile.TarInfo(rel)
                    info.size = len(data)
                    info.mtime = 0
                    info.uid = info.gid = 0
                    info.uname = info.gname = ""
                    info.mode = 0o755 if mode == "100755" else 0o644
                    tf.addfile(info, io.BytesIO(data))
    print(f"{hashlib.sha256(dest.read_bytes()).hexdigest()}  {dest}")


if __name__ == "__main__":
    main()
