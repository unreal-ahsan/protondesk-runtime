#!/usr/bin/env python3
"""
ProtonDesk: give a Turnip driver zip a unique, versioned name in its meta.json.

The app identifies an installed driver by meta.json "name" (AdrenotoolsManager installs it into
a folder of that name and refuses a second driver with the same name), and the container
settings match manifest entries by that same string. So the name must change with every build
and must equal the manifest id (make-manifest.py reads it back from the zip).

  protondesk-turnip-gen8-26.3.0-devel-9c7e022677.zip
    -> name "ProtonDesk Turnip Gen8 Mesa 26.3.0-devel-9c7e022677"

Usage: set-driver-name.py ZIP [ZIP...]   (rewrites each zip in place; idempotent)
"""
import json
import os
import re
import sys
import zipfile


def driver_name(zip_path: str) -> str:
    stem = os.path.basename(zip_path)[:-4]
    m = re.match(r"protondesk-turnip-([a-z0-9]+)-(.+)$", stem)
    if not m:
        raise SystemExit(f"unexpected driver file name: {stem}")
    variant, ver = m.group(1), m.group(2)
    label = {"gen8": "Gen8", "main": "Main"}.get(variant, variant)
    return f"ProtonDesk Turnip {label} Mesa {ver}"


def rewrite(zip_path: str) -> None:
    name = driver_name(zip_path)
    with zipfile.ZipFile(zip_path) as z:
        entries = [(i, z.read(i.filename)) for i in z.infolist()]
    meta_found = False
    out = []
    for info, data in entries:
        if info.filename == "meta.json":
            meta = json.loads(data)
            meta["name"] = name
            data = (json.dumps(meta, indent=2) + "\n").encode()
            meta_found = True
        out.append((info, data))
    if not meta_found:
        raise SystemExit(f"{zip_path}: no meta.json")
    tmp = zip_path + ".tmp"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for info, data in out:
            z.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)
    os.replace(tmp, zip_path)
    print(f"{os.path.basename(zip_path)}: name = {name}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    for p in sys.argv[1:]:
        rewrite(p)
