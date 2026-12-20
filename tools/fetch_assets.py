#!/usr/bin/env python3
"""Idempotent fetcher for Blacklight Slice 1.5 CC0 Poly Haven assets & MIT Soldier.glb.

Uses Python 3 stdlib only (no pip packages required).
"""

from __future__ import annotations

import json
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
USER_AGENT = "BlacklightGodot/1.0"

HDRI_ASSETS = {
    "manhattan_dusk.hdr": "modern_evening_street",
    "manhattan_daylight.hdr": "kloofendal_28d_misty_puresky",
}
PBR_TEXTURES = {
    "asphalt": "asphalt_02",
    "sidewalk": "concrete_pavement_02",
    "concrete": "concrete_panels",
    "leather": "brown_leather",
    "day_asphalt": "clean_asphalt",
    "nyc_brick": "brick_wall_005",
}
GLTF_PROPS = [
    "concrete_road_barrier",
    "concrete_road_barrier_02",
    "covered_car",
    "fire_hydrant",
    "flood_lights",
    "metal_trash_can",
    "old_military_crate",
    "Barrel_01",
]
SOLDIER_URL = "https://raw.githubusercontent.com/mrdoob/three.js/dev/examples/models/gltf/Soldier.glb"


def fetch_bytes(url: str, retries: int = 3, timeout: float = 30.0) -> bytes:
    last_err: Exception | None = None
    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read()
        except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError) as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(1.5 * attempt)
    raise RuntimeError(f"Failed to download {url}: {last_err}")


def fetch_json(url: str) -> dict:
    return json.loads(fetch_bytes(url, timeout=20.0).decode("utf-8"))


def download_file(url: str, dest: Path, force: bool = False) -> bool:
    if not force and dest.exists() and dest.stat().st_size > 0:
        return False
    dest.parent.mkdir(parents=True, exist_ok=True)
    data = fetch_bytes(url, timeout=60.0)
    tmp = dest.with_suffix(dest.suffix + ".part")
    tmp.write_bytes(data)
    tmp.replace(dest)
    return True


def fetch_hdri(force: bool) -> None:
    for filename, hdri_id in HDRI_ASSETS.items():
        meta = fetch_json(f"https://api.polyhaven.com/files/{hdri_id}")
        url = meta["hdri"]["2k"]["hdr"]["url"]
        dest = ROOT / "assets" / "hdri" / filename
        changed = download_file(url, dest, force=force)
        status = "downloaded" if changed else "cached"
        print(f"[HDRI] {status}: {dest.relative_to(ROOT)} ({dest.stat().st_size // 1024} KB)")


def pick_map_entry(section: dict, preferred_res: str = "1k") -> tuple[str, str]:
    res_block = section.get(preferred_res)
    if not res_block:
        raise KeyError(f"Resolution '{preferred_res}' missing in Poly Haven map block")
    for fmt in ("jpg", "png"):
        if fmt in res_block and "url" in res_block[fmt]:
            return fmt, res_block[fmt]["url"]
    raise KeyError(f"No jpg/png format found in {list(res_block.keys())}")


def fetch_pbr_textures(force: bool) -> None:
    channel_map = {
        "albedo": "Diffuse",
        "normal": "nor_gl",
        "roughness": "Rough",
    }
    for local_name, ph_id in PBR_TEXTURES.items():
        meta = fetch_json(f"https://api.polyhaven.com/files/{ph_id}")
        out_dir = ROOT / "assets" / "textures" / "pbr" / local_name
        for local_channel, ph_key in channel_map.items():
            if ph_key not in meta:
                raise KeyError(f"Poly Haven texture '{ph_id}' missing channel '{ph_key}'")
            ext, url = pick_map_entry(meta[ph_key], "1k")
            dest = out_dir / f"{local_channel}.{ext}"
            changed = download_file(url, dest, force=force)
            status = "downloaded" if changed else "cached"
            print(f"[TEX] {status}: {dest.relative_to(ROOT)} ({dest.stat().st_size // 1024} KB)")


def fetch_gltf_props(force: bool) -> None:
    for prop_id in GLTF_PROPS:
        meta = fetch_json(f"https://api.polyhaven.com/files/{prop_id}")
        g1k = meta["gltf"]["1k"]["gltf"]
        prop_dir = ROOT / "assets" / "models" / "props" / prop_id
        gltf_dest = prop_dir / f"{prop_id}_1k.gltf"
        downloaded_count = 0
        if download_file(g1k["url"], gltf_dest, force=force):
            downloaded_count += 1
        includes = g1k.get("include", {})
        for rel_path, inc_meta in includes.items():
            inc_dest = prop_dir / rel_path
            if download_file(inc_meta["url"], inc_dest, force=force):
                downloaded_count += 1
        print(
            f"[PROP] {prop_id}: {len(includes) + 1} files ready "
            f"({downloaded_count} newly downloaded) -> {prop_dir.relative_to(ROOT)}"
        )


def fetch_protagonist(force: bool) -> None:
    dest = ROOT / "assets" / "characters" / "protagonist_base.glb"
    changed = download_file(SOLDIER_URL, dest, force=force)
    status = "downloaded" if changed else "cached"
    print(f"[CHAR] {status}: {dest.relative_to(ROOT)} ({dest.stat().st_size // 1024} KB)")


def main() -> int:
    force = "--force" in sys.argv[1:]
    fetch_hdri(force)
    fetch_pbr_textures(force)
    fetch_gltf_props(force)
    fetch_protagonist(force)
    print("Asset fetch complete.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
