#!/usr/bin/env python3
"""
ProtonDesk: generate the component manifest the app reads (ManifestRepository).

Our packages (published as GitHub release assets of unreal-ahsan/protondesk-runtime) are listed
first in each category; GameNative's entries follow as fallbacks unless --ours-only is given.
Entry ids follow GameNative's convention <versionName>-<versionCode>, which is also the folder
the app installs to, so ours (versionCode = official + 100) never clash with theirs.

Usage:
  make-manifest.py --release-base URL [--upstream manifest.json] [--ours-only] -o manifest.json
"""
import argparse
import datetime
import json
import sys

# category, id, display name, asset file name
OURS = [
    ("proton",  "proton-11.0-3-arm64ec-101", "ProtonDesk · Proton 11.0-3 ARM64EC", "proton-11.0-3-arm64ec-pd.wcp"),
    ("fexcore", "2611.1-gn-109",             "ProtonDesk · FEX 2611.1",            "FEXCore-2611.1-gn-9-pd.wcp"),
    ("dxvk",    "2.7.1-gn3-100",             "ProtonDesk · DXVK 2.7.1-gn3",        "dxvk-2.7.1-gn3-pd.wcp"),
    ("vkd3d",   "3.1-gn1-100",               "ProtonDesk · VKD3D-Proton 3.1-gn1",  "vkd3d-proton-3.1-gn1-pd.wcp"),
    ("driver",  "ProtonDesk Turnip Gen8 (Mesa 26.3-dev)", "protondesk-turnip-gen8-26.3.0-devel-9c7e022677",
                "protondesk-turnip-gen8-26.3.0-devel-9c7e022677.zip"),
    ("driver",  "ProtonDesk Turnip main (Mesa 27.0-dev)", "protondesk-turnip-main-27.0.0-devel-6faf5977d5",
                "protondesk-turnip-main-27.0.0-devel-6faf5977d5.zip"),
]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--release-base", required=True, help="…/releases/download/<tag>")
    ap.add_argument("--upstream", help="GameNative manifest.json to append as fallbacks")
    ap.add_argument("--ours-only", action="store_true")
    ap.add_argument("-o", "--output", required=True)
    a = ap.parse_args()

    base = a.release_base.rstrip("/")
    items: dict[str, list] = {}
    for cat, eid, name, asset in OURS:
        items.setdefault(cat, []).append({"id": eid, "name": name, "url": f"{base}/{asset}", "variant": "bionic"})

    if a.upstream and not a.ours_only:
        up = json.load(open(a.upstream, encoding="utf-8"))
        for cat, entries in up.get("items", {}).items():
            have = {e["id"] for e in items.get(cat, [])}
            items.setdefault(cat, []).extend(e for e in entries if e.get("id") not in have)

    out = {
        "version": 1,
        "updatedAt": datetime.date.today().isoformat(),
        "items": items,
    }
    with open(a.output, "w", encoding="utf-8", newline="\n") as f:
        json.dump(out, f, indent=2, ensure_ascii=False)
        f.write("\n")
    n_ours = len(OURS)
    n_all = sum(len(v) for v in items.values())
    print(f"wrote {a.output}: {n_ours} ProtonDesk entries, {n_all} total", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
