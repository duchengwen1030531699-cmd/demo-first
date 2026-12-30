"""Build Rigged Tree #1 (`oak_01`) for the Pixel-Play-inspired Godot rig engine.

Retro pixel scale (`84x84`, `pivot=[42, 76]`), zero heavy black outlines around
internal sprays — combines the gnarled oak silhouette with Pixel Play's airy,
layered leaf-spray painting where forked branches peek naturally between leaves.

Outputs into `assets/vegetation/rigged/`:
  - `oak_01_atlas.png`   : packed shadow + trunk + 28 trimmed leaf-spray pieces
  - `oak_01.rig.json`    : bones, parent/depth/radius, piece rects, skin weights
  - `oak_01_preview.png` : full assembled preview at rest
"""
from __future__ import annotations

import json
import math
import random
from pathlib import Path
from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parents[1] / "assets" / "vegetation" / "rigged"
SIZE = (84, 84)
PIVOT = (42, 76)
BAYER2 = ((0, 2), (3, 1))

# 9 hierarchical bones: (jx, jy, ex, ey, parent, radius, depth)
BONES = [
    (42, 74, 42, 54, -1, 6.5, 0),  # 0 lower trunk
    (42, 54, 41, 40,  0, 4.8, 1),  # 1 upper trunk
    (41, 46, 23, 37,  1, 3.2, 2),  # 2 left primary bough
    (42, 46, 60, 38,  1, 3.2, 2),  # 3 right primary bough
    (41, 40, 41, 22,  1, 2.8, 2),  # 4 center crown limb
    (23, 37, 13, 28,  2, 1.5, 3),  # 5 far-left twig
    (28, 34, 25, 19,  2, 1.6, 3),  # 6 upper-left twig
    (60, 38, 70, 30,  3, 1.5, 3),  # 7 far-right twig
    (54, 34, 57, 19,  3, 1.6, 3),  # 8 upper-right twig
]


def _hex(c: str) -> tuple[int, int, int, int]:
    c = c.lstrip("#")
    return (int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16), 255)


def _draw_shadow() -> Image.Image:
    img = Image.new("RGBA", SIZE)
    d = ImageDraw.Draw(img)
    d.ellipse((11, 68, 73, 81), fill=(15, 25, 23, 120))
    d.ellipse((19, 71, 65, 79), fill=(11, 19, 18, 135))
    return img


def _draw_trunk() -> Image.Image:
    img = Image.new("RGBA", SIZE)
    px = img.load()
    d = ImageDraw.Draw(img)
    bark = (_hex("#1f1612"), _hex("#36261d"), _hex("#543b2c"), _hex("#76563d"), _hex("#947052"))

    # Gnarled spreading roots anchored into shadow.
    roots = [
        (-19, 2, 3), (-12, 5, 3), (-5, 6, 2),
        (5, 6, 2), (12, 5, 3), (18, 2, 3),
    ]
    for rx_off, ry_off, thick in roots:
        mx = 42 + rx_off * 0.54
        my = 70 + ry_off * 0.35
        d.line([(42 + (1 if rx_off > 0 else -1), 67), (mx, my), (42 + rx_off, 74 + ry_off)],
               fill=bark[0], width=thick + 1)
        d.line([(42 + (1 if rx_off > 0 else -1), 67), (mx, my), (42 + rx_off, 74 + ry_off)],
               fill=bark[2] if rx_off < 0 else bark[1], width=max(1, thick - 1))
        d.line([(42 + (1 if rx_off > 0 else -1), 66), (mx, my - 1)],
               fill=bark[3] if rx_off < 0 else bark[2], width=1)

    # Tapered grooved main trunk.
    for y in range(41, 75):
        t = (y - 41) / 33.0
        cx_y = 41.0 + 1.0 * t
        hw = 4.6 + (t ** 2.3) * 4.0
        lx, rx = int(round(cx_y - hw)), int(round(cx_y + hw))
        for x in range(lx, rx + 1):
            u = (x - lx) / max(1.0, rx - lx)
            bayer = (BAYER2[y & 1][x & 1] - 1.5) * 0.05
            groove = ((x * 5 + y) % 7 == 0)
            if u <= 0.11 or u >= 0.89:
                col = bark[0]
            elif u + bayer < 0.32:
                col = bark[4] if not groove else bark[2]
            elif u + bayer < 0.56:
                col = bark[3] if not groove else bark[1]
            elif u + bayer < 0.78:
                col = bark[2] if not groove else bark[1]
            else:
                col = bark[1]
            px[x, y] = col

    # Curved primary boughs & upper twigs visible through gaps in the foliage!
    limbs = [
        ((40, 48), (30, 41), (22, 37), 4),  # left bough
        ((43, 48), (52, 42), (61, 38), 4),  # right bough
        ((41, 43), (40, 32), (41, 21), 3),  # center limb
        ((23, 37), (17, 32), (13, 27), 2),  # far-left twig
        ((28, 35), (26, 26), (25, 19), 2),  # upper-left twig
        ((60, 38), (65, 34), (70, 29), 2),  # far-right twig
        ((54, 35), (56, 26), (57, 19), 2),  # upper-right twig
    ]
    for p0, pm, p1, thick in limbs:
        lit = p1[0] < p0[0]
        d.line([p0, pm, p1], fill=bark[0], width=thick + 1)
        d.line([p0, pm, p1], fill=bark[2] if lit else bark[1], width=max(1, thick - 1))
        d.line([(p0[0], p0[1] - 1), (pm[0], pm[1] - 1), (p1[0], p1[1] - 1)],
               fill=bark[3] if lit else bark[2], width=1)
    return img


def _paint_spray(
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    ramp: tuple[str, ...],
    rng: random.Random,
    light_bias: float = 0.0,
    n_dabs: int = 16,
    dab_scale: float = 1.0,
    soft_rim: bool = True,
) -> Image.Image:
    """Paint one small, airy oak leaf spray (no harsh black border!)."""
    img = Image.new("RGBA", SIZE)
    px = img.load()
    mask: set[tuple[int, int]] = set()
    w, h = SIZE

    for _ in range(n_dabs):
        ang = rng.uniform(0.0, math.tau)
        dist = (rng.random() ** 0.72) * 0.88
        lx = cx + math.cos(ang) * rx * dist
        ly = cy + math.sin(ang) * ry * dist
        lw = rng.uniform(2.0, 3.8) * dab_scale
        lh = rng.uniform(1.5, 2.7) * dab_scale
        ca, sa = math.cos(ang * 0.8), math.sin(ang * 0.8)
        for oy in range(-int(lh + 1), int(lh + 2)):
            for ox in range(-int(lw + 1), int(lw + 2)):
                px_i = int(round(lx + ox))
                py_i = int(round(ly + oy))
                if 1 <= px_i < w - 1 and 1 <= py_i < h - 1:
                    rl = ox * ca - oy * sa
                    rt = ox * sa + oy * ca
                    if (rl / lw) ** 2 + (rt / lh) ** 2 <= 1.0:
                        mask.add((px_i, py_i))

    # Leave tiny 1px dappled air gaps so the oak breathes like Pixel Play's maple.
    for _ in range(max(1, n_dabs // 7)):
        gx = int(round(cx + rng.uniform(-rx * 0.55, rx * 0.55)))
        gy = int(round(cy + rng.uniform(-ry * 0.45, ry * 0.45)))
        mask.discard((gx, gy))

    cols = [_hex(c) for c in ramp]
    n_bands = len(cols) - 1
    for x, y in mask:
        dx = (x - cx) / max(rx, 0.5)
        dy = (y - cy) / max(ry, 0.5)
        ndot = (-dx * 0.48 - dy * 0.74) + light_bias
        bayer = (BAYER2[y & 1][x & 1] / 3.0 - 0.5) * 0.24
        grain = (rng.random() - 0.5) * 0.18
        val = (ndot + bayer + grain + 0.78) / 1.56
        idx = 1 + int(max(0.0, min(0.999, val)) * n_bands)
        if soft_rim and (x, y + 1) not in mask and dy > 0.15:
            idx = 0 if dy > 0.52 else 1
        px[x, y] = cols[idx]
    return img


def _dist_to_segment(px: float, py: float, x1: float, y1: float, x2: float, y2: float) -> float:
    vx, vy = x2 - x1, y2 - y1
    l2 = vx * vx + vy * vy
    if l2 < 1e-4:
        return math.hypot(px - x1, py - y1)
    t = max(0.0, min(1.0, ((px - x1) * vx + (py - y1) * vy) / l2))
    return math.hypot(px - (x1 + t * vx), py - (y1 + t * vy))


def _bind_to_bones(cx: float, cy: float) -> list[list[float]]:
    """Bind a leaf spray to its 1-2 nearest branch bones (indices 2..8)."""
    dists = []
    for bi in range(2, len(BONES)):
        jx, jy, ex, ey, *_ = BONES[bi]
        d = _dist_to_segment(cx, cy, jx, jy, ex, ey)
        dists.append((d, bi))
    dists.sort()
    d0, b0 = dists[0]
    d1, b1 = dists[1]
    if d0 < 1.5 or d1 > d0 * 2.4:
        return [[b0, 1.0]]
    w0 = 1.0 / max(d0, 1.0)
    w1 = 1.0 / max(d1, 1.0)
    total = w0 + w1
    return [[b0, round(w0 / total, 3)], [b1, round(w1 / total, 3)]]


def _trim(img: Image.Image) -> tuple[Image.Image, int, int] | None:
    bbox = img.getbbox()
    if bbox is None:
        return None
    return img.crop(bbox), bbox[0], bbox[1]


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    rng = random.Random(202601)

    shadow_img = _draw_shadow()
    trunk_img = _draw_trunk()

    # Color ramps (warm sunlit olive-gold top-left -> cool blue-green shadow)
    deep_ramp = ("#162624", "#1f3430", "#29443c", "#355344")
    mid_ramp = ("#1e332e", "#2d4c3e", "#466844", "#6b8248", "#8f9e4f")
    lit_ramp = ("#3f5d42", "#678047", "#97a34f", "#c6b95c", "#ddd178")

    # 28 fine, distinct leaf sprays: 6 deep back + 12 mid body + 10 sunlit outer tips
    sprays = [
        # Deep interior shadow sprays (behind trunk branches)
        (24, 34, 9.5, 7.0, deep_ramp, -0.35, 14, 1.0, 0.25, "#355344"),
        (36, 31, 10.0, 7.5, deep_ramp, -0.30, 15, 1.0, 0.20, "#355344"),
        (48, 32, 10.0, 7.5, deep_ramp, -0.40, 15, 1.0, 0.20, "#29443c"),
        (59, 36, 9.5, 7.0, deep_ramp, -0.45, 14, 1.0, 0.28, "#29443c"),
        (31, 20, 9.5, 6.8, deep_ramp, -0.25, 14, 1.0, 0.35, "#355344"),
        (51, 22, 9.5, 6.8, deep_ramp, -0.38, 14, 1.0, 0.35, "#29443c"),

        # Mid crown sprays (airy, letting curved oak limbs peek through!)
        (14, 38, 8.2, 6.0, mid_ramp, 0.08, 16, 0.92, 0.78, "#6b8248"),
        (23, 41, 7.6, 5.4, mid_ramp, -0.05, 14, 0.88, 0.62, "#6b8248"),
        (33, 39, 7.2, 5.2, mid_ramp, -0.15, 13, 0.85, 0.48, "#466844"),
        (52, 41, 7.6, 5.4, mid_ramp, -0.26, 14, 0.88, 0.58, "#466844"),
        (64, 40, 8.4, 6.0, mid_ramp, -0.35, 16, 0.90, 0.78, "#466844"),
        (71, 32, 7.8, 5.6, mid_ramp, -0.38, 15, 0.86, 0.90, "#466844"),
        (17, 26, 8.5, 6.4, mid_ramp, 0.20, 16, 0.94, 0.82, "#8f9e4f"),
        (31, 29, 8.2, 6.0, mid_ramp, 0.08, 15, 0.90, 0.42, "#6b8248"),
        (43, 28, 8.4, 6.0, mid_ramp, -0.08, 15, 0.90, 0.38, "#6b8248"),
        (56, 29, 8.4, 6.2, mid_ramp, -0.22, 16, 0.90, 0.56, "#466844"),
        (65, 25, 7.8, 5.8, mid_ramp, -0.28, 15, 0.88, 0.86, "#6b8248"),
        (44, 17, 8.8, 6.4, mid_ramp, 0.14, 16, 0.92, 0.65, "#8f9e4f"),

        # Sunlit outer & top-crown highlight sprays (sway strongest in gusts)
        (11, 31, 6.8, 5.0, lit_ramp, 0.28, 12, 0.82, 0.95, "#c6b95c"),
        (20, 20, 7.8, 5.8, lit_ramp, 0.38, 14, 0.88, 0.88, "#ddd178"),
        (27, 13, 7.2, 5.4, lit_ramp, 0.45, 13, 0.84, 0.96, "#ddd178"),
        (37, 11, 8.2, 5.8, lit_ramp, 0.42, 14, 0.88, 0.94, "#c6b95c"),
        (49, 13, 7.6, 5.6, lit_ramp, 0.25, 13, 0.85, 0.92, "#c6b95c"),
        (58, 18, 7.2, 5.2, lit_ramp, 0.12, 12, 0.84, 0.88, "#97a34f"),
        (26, 25, 6.8, 5.0, lit_ramp, 0.30, 12, 0.82, 0.55, "#c6b95c"),
        (39, 22, 7.0, 5.0, lit_ramp, 0.26, 12, 0.80, 0.50, "#c6b95c"),
        (15, 34, 6.0, 4.4, lit_ramp, 0.22, 11, 0.78, 0.86, "#97a34f"),
        (68, 35, 6.4, 4.6, mid_ramp, -0.25, 12, 0.80, 0.92, "#6b8248"),
    ]

    preview = Image.alpha_composite(shadow_img, trunk_img)
    packed_items: list[tuple[str, Image.Image, int, int, dict]] = []

    st = _trim(shadow_img)
    if st:
        packed_items.append(("shadow", st[0], st[1], st[2], {}))

    # Build preview in true back-to-front order (deep sprays behind trunk, mid+lit over trunk)
    deep_layer = Image.new("RGBA", SIZE)
    front_layer = Image.new("RGBA", SIZE)
    for i, (cx, cy, rx, ry, ramp, lb, nd, ds, edge, leaf_col) in enumerate(sprays):
        sp_img = _paint_spray(cx, cy, rx, ry, ramp, rng, lb, nd, ds, soft_rim=True)
        if i < 6:
            deep_layer = Image.alpha_composite(deep_layer, sp_img)
        else:
            front_layer = Image.alpha_composite(front_layer, sp_img)
        tr = _trim(sp_img)
        if tr:
            meta = {
                "bind": _bind_to_bones(cx, cy),
                "edge": edge,
                "color": leaf_col,
                "back": i < 6,
            }
            packed_items.append((f"piece_{i}", tr[0], tr[1], tr[2], meta))

    tt = _trim(trunk_img)
    if tt:
        packed_items.append(("trunk", tt[0], tt[1], tt[2], {}))

    preview = Image.alpha_composite(shadow_img, deep_layer)
    preview = Image.alpha_composite(preview, trunk_img)
    preview = Image.alpha_composite(preview, front_layer)
    preview.save(OUT / "oak_01_preview.png")

    # Simple shelf pack into a single crisp RGBA atlas (padding = 1px).
    pad = 1
    atlas_w = 256
    cur_x, cur_y, row_h = pad, pad, 0
    placements = []
    for name, crop, ox, oy, meta in packed_items:
        cw, ch = crop.size
        if cur_x + cw + pad > atlas_w:
            cur_x = pad
            cur_y += row_h + pad
            row_h = 0
        placements.append((name, crop, cur_x, cur_y, cw, ch, ox, oy, meta))
        cur_x += cw + pad
        row_h = max(row_h, ch)
    atlas_h = cur_y + row_h + pad
    atlas = Image.new("RGBA", (atlas_w, atlas_h))
    for _, crop, ax, ay, *_ in placements:
        atlas.paste(crop, (ax, ay))
    atlas.save(OUT / "oak_01_atlas.png")

    rig_json = {
        "name": "oak_01",
        "atlas": "oak_01_atlas.png",
        "frame": list(SIZE),
        "pivot": list(PIVOT),
        "col_radius": 6.5,
        "bones": [
            {"jx": b[0], "jy": b[1], "ex": b[2], "ey": b[3], "parent": b[4], "radius": b[5], "depth": b[6]}
            for b in BONES
        ],
        "shadow": {},
        "trunk": {},
        "pieces": [],
    }
    for name, _, ax, ay, cw, ch, ox, oy, meta in placements:
        entry = {"rect": [ax, ay, cw, ch], "pos": [ox, oy]}
        if name == "shadow":
            rig_json["shadow"] = entry
        elif name == "trunk":
            rig_json["trunk"] = entry
        else:
            entry["bind"] = meta["bind"]
            entry["edge"] = meta["edge"]
            entry["color"] = meta["color"]
            entry["back"] = meta["back"]
            rig_json["pieces"].append(entry)

    (OUT / "oak_01.rig.json").write_text(json.dumps(rig_json, indent=2), encoding="utf-8")
    print(f"Built oak_01 rig: atlas={atlas.size}, pieces={len(rig_json['pieces'])}, bones={len(BONES)}")


if __name__ == "__main__":
    main()
