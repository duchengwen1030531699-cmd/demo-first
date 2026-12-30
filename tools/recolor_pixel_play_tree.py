"""Reusable palette-remapping factory for Pixel Play animated trees & bushes.

Supports exact 1:1 RGB remapping of BOTH foliage AND trunk bark colors while
preserving ground shadows, grass, and alpha 100% intact.

Usage:
  python3 tools/recolor_pixel_play_tree.py                # export base packs from Downloads
  python3 tools/recolor_pixel_play_tree.py --from-local   # derive 4 bush variants locally
  python3 tools/recolor_pixel_play_tree.py --trees        # derive 5 tree variants locally
"""
from __future__ import annotations

import json
import shutil
import sys
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUT_BASE = ROOT / "assets" / "vegetation" / "pixel_play"

BARK_SRC = ["5c3834", "3e2321", "2c1818"]
BARK_PRESETS = {
    "birch_white": ["eef2eb", "b5c2bc", "3d4a4c"],
    "frost_bark": ["66757d", "434e57", "283038"],
}

CHERRY_SRC_FOLIAGE = [
    "fbe8e2", "f5d1d0", "eebbbd", "e09ba6", "cda1a3",
    "d48194", "c1858f", "c26981", "b66f7f", "a75a6f", "ac4f66",
]

WOODLAND_GREEN_11 = [
    "d1e36e", "aeca48", "96ae3e", "8aaa3b", "779233",
    "69892f", "5a7628", "4e6e27", "435f22", "334f22", "22381c",
]

MAPLE_SRC_FOLIAGE = [
    "f6dc9f", "f5da99", "f3cf8b", "f0c57a", "f1bd80", "d3bb84",
    "ebab73", "eca967", "e09f6a", "e38c53", "d09161", "cb9159",
    "ba845c", "d17844", "c37847", "b4673a", "b76135", "9d532e", "944d2d",
]

BUSH_SRC_FOLIAGE = [
    "d1e36e", "aeca48", "96ae3e", "8aaa3b", "779233", "69892f",
    "5a7628", "4e6e27", "435f22", "334f22", "263d1f", "1b2d16",
]

PALETTE_PRESETS = {
    "woodland_green": WOODLAND_GREEN_11,
    "deep_emerald": [
        "a8d48c", "84ba74", "6da365", "5c935b", "4b8052",
        "3e704a", "336043", "2a523c", "224434", "1a362c", "132822",
    ],
    "golden_oak": [
        "e2d878", "c9bd5b", "b3a94c", "9d9842", "87873a",
        "737733", "5f672c", "4d5827", "3d4922", "2d3a1d", "1f2b17",
    ],
    "birch_gold": [
        "edf095", "d9e378", "c2d463", "a9c252", "92b046",
        "7c9c3d", "678836", "547430", "43612b", "344f26", "253d20",
    ],
    "sakura_pink": CHERRY_SRC_FOLIAGE,
    "original": None,
}

MAPLE_PRESETS = {
    "oak_summer": [
        "dce67c", "cde06c", "bccf5c", "abc250", "9ab546", "8ca840",
        "7c9b3a", "6d8e35", "5f8131", "52742e", "47692b", "3f5f28",
        "375625", "304d23", "2a4520", "253e1e", "20371c", "1d321a", "192b18",
    ],
    "winter_frost": [
        "f4fafc", "e4f1f6", "d2e4ee", "bdd4e0", "9fbcc9", "7aa0a4",
        "688e92", "5a8084", "4e7377", "43676b", "395c61", "315258",
        "29484f", "233f46", "1e373e", "193037", "152a31", "12242b", "0f1e25",
    ],
    "original": None,
}

BUSH_PRESETS = {
    "bush_emerald": [
        "9ad18e", "74b375", "619e67", "518e5e", "427c54", "366c4c",
        "2c5c43", "244e3b", "1d4233", "17362b", "122a23", "0d201b",
    ],
    "bush_blossom": [
        "e6f2ff", "86b062", "759d54", "678f4c", "597f43", "4d713c",
        "416336", "375631", "2e492c", "243c26", "1b3020", "132419",
    ],
    "bush_autumn": [
        "f2cb72", "e09e48", "d0843b", "c26f32", "ad5a2b", "994926",
        "853a22", "732f1f", "61261c", "4f1e18", "3e1714", "2e1110",
    ],
    "bush_frost": [
        "eef6fa", "c2d8e3", "8eb2ba", "5c8379", "4e736b", "41645e",
        "355652", "2b4947", "233d3c", "1b3132", "152628", "101d20",
    ],
    "original": None,
}


def _hex_rgb(h: str) -> tuple[int, int, int]:
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def _remap_png(
    src: Path,
    dst: Path,
    src_hex: list[str] | None,
    dst_hex: list[str] | None,
    bark_dst: list[str] | None = None,
    pink_fallback: bool = False,
) -> int:
    img = Image.open(src).convert("RGBA")
    arr = np.array(img, dtype=np.uint8)
    out = arr.copy()
    alpha = arr[:, :, 3] > 0
    matched_mask = np.zeros(alpha.shape, dtype=bool)

    if src_hex is not None and dst_hex is not None:
        src_rgbs = np.array([_hex_rgb(c) for c in src_hex], dtype=np.int16)
        dst_rgbs = np.array([_hex_rgb(c) for c in dst_hex], dtype=np.uint8)
        for i in range(len(src_rgbs)):
            sr, sg, sb = src_rgbs[i]
            m = alpha & (arr[:, :, 0] == sr) & (arr[:, :, 1] == sg) & (arr[:, :, 2] == sb)
            out[m, :3] = dst_rgbs[i]
            matched_mask |= m

    if bark_dst is not None:
        bs_rgbs = np.array([_hex_rgb(c) for c in BARK_SRC], dtype=np.int16)
        bd_rgbs = np.array([_hex_rgb(c) for c in bark_dst], dtype=np.uint8)
        for i in range(len(bs_rgbs)):
            sr, sg, sb = bs_rgbs[i]
            m = alpha & (arr[:, :, 0] == sr) & (arr[:, :, 1] == sg) & (arr[:, :, 2] == sb)
            out[m, :3] = bd_rgbs[i]
            matched_mask |= m

    fallback_count = 0
    if pink_fallback and src_hex is not None and dst_hex is not None:
        src_rgbs = np.array([_hex_rgb(c) for c in src_hex], dtype=np.int16)
        dst_rgbs = np.array([_hex_rgb(c) for c in dst_hex], dtype=np.uint8)
        r = arr[:, :, 0].astype(np.int16)
        g = arr[:, :, 1].astype(np.int16)
        b = arr[:, :, 2].astype(np.int16)
        stray = alpha & (~matched_mask) & (r > b + 12) & (r > g + 15) & (r > 120)
        fallback_count = int(stray.sum())
        if fallback_count > 0:
            pts = np.stack([r[stray], g[stray], b[stray]], axis=-1).astype(np.int32)
            diffs = pts[:, None, :] - src_rgbs[None, :, :].astype(np.int32)
            idx = np.argmin(np.sum(diffs * diffs, axis=-1), axis=-1)
            out[stray, :3] = dst_rgbs[idx]

    Image.fromarray(out, mode="RGBA").save(dst)
    return fallback_count


def export_variant(
    src_dir: Path,
    meta_file: Path,
    src_name: str,
    out_name: str,
    preset: str,
    src_foliage_override: list[str] | None = None,
    bark_preset: str | None = None,
) -> None:
    if not meta_file.exists():
        raise FileNotFoundError(f"Missing metadata: {meta_file}")
    data = json.loads(meta_file.read_text(encoding="utf-8"))

    out_dir = OUT_BASE / out_name
    out_dir.mkdir(parents=True, exist_ok=True)

    src_hex = None
    dst_hex = None
    pink_fallback = False
    if src_name == "cherry" and PALETTE_PRESETS.get(preset) is not None:
        src_hex = src_foliage_override or CHERRY_SRC_FOLIAGE
        dst_hex = PALETTE_PRESETS[preset]
        pink_fallback = src_foliage_override is None
    elif src_name == "maple" and MAPLE_PRESETS.get(preset) is not None:
        src_hex = src_foliage_override or MAPLE_SRC_FOLIAGE
        dst_hex = MAPLE_PRESETS[preset]
    elif src_name == "bush" and BUSH_PRESETS.get(preset) is not None:
        src_hex = src_foliage_override or BUSH_SRC_FOLIAGE
        dst_hex = BUSH_PRESETS[preset]

    bark_dst = BARK_PRESETS.get(bark_preset) if bark_preset else None

    files: set[str] = set()
    if data.get("ground"):
        files.add(data["ground"])
    if data.get("grass"):
        files.add(data["grass"])
    for group_key in ("plant", "leaves"):
        for anim in data.get(group_key, {}).values():
            for fn in anim.get("files", []):
                files.add(fn)

    fallbacks = 0
    for fn in sorted(files):
        src_file = src_dir / fn
        dst_file = out_dir / fn
        if (src_hex is not None and dst_hex is not None) or bark_dst is not None:
            fallbacks += _remap_png(src_file, dst_file, src_hex, dst_hex, bark_dst, pink_fallback)
        elif src_file.resolve() != dst_file.resolve():
            shutil.copy2(src_file, dst_file)

    manifest = dict(data)
    manifest["name"] = out_name
    manifest["source_plant"] = src_name
    manifest["preset"] = preset
    if bark_preset:
        manifest["bark_preset"] = bark_preset
    (out_dir / f"{out_name}.pptree.json").write_text(
        json.dumps(manifest, indent=2), encoding="utf-8"
    )
    print(f"Exported {out_name} ({src_name} -> {preset}{'+' + bark_preset if bark_preset else ''}): {len(files)} PNGs, fallback_px={fallbacks}")


def main() -> None:
    if "--from-local" in sys.argv:
        local_bush = OUT_BASE / "bush_01"
        meta = local_bush / "bush_01.pptree.json"
        for out_name, preset in (
            ("bush_emerald_01", "bush_emerald"),
            ("bush_blossom_01", "bush_blossom"),
            ("bush_autumn_01", "bush_autumn"),
            ("bush_frost_01", "bush_frost"),
        ):
            export_variant(local_bush, meta, "bush", out_name, preset)
        return

    if "--trees" in sys.argv:
        green_dir = OUT_BASE / "green_tree_01"
        green_meta = green_dir / "green_tree_01.pptree.json"
        maple_dir = OUT_BASE / "maple_01"
        maple_meta = maple_dir / "maple_01.pptree.json"

        # 3 variants derived from local `green_tree_01` (exact WOODLAND_GREEN_11 source)
        export_variant(green_dir, green_meta, "cherry", "tree_birch_01", "birch_gold",
                       src_foliage_override=WOODLAND_GREEN_11, bark_preset="birch_white")
        export_variant(green_dir, green_meta, "cherry", "tree_emerald_01", "deep_emerald",
                       src_foliage_override=WOODLAND_GREEN_11)
        export_variant(green_dir, green_meta, "cherry", "tree_sakura_01", "sakura_pink",
                       src_foliage_override=WOODLAND_GREEN_11)

        # 2 variants derived from local `maple_01` (broad gnarled silhouette, 19-tone source)
        export_variant(maple_dir, maple_meta, "maple", "tree_oak_01", "oak_summer")
        export_variant(maple_dir, maple_meta, "maple", "tree_frost_01", "winter_frost",
                       bark_preset="frost_bark")
        return

    pack_root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("/Users/du1030531699/Downloads/pixel-play-animated-trees 2")
    export_variant(pack_root / "cherry", pack_root / "cherry" / "cherry.json", "cherry", "green_tree_01", "woodland_green")
    export_variant(pack_root / "maple", pack_root / "maple" / "maple.json", "maple", "maple_01", "original")
    export_variant(pack_root / "bush", pack_root / "bush" / "bush.json", "bush", "bush_01", "original")


if __name__ == "__main__":
    main()
