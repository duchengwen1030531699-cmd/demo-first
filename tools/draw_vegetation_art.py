"""Generate multi-silhouette botanical pixel-art forest sprites & wind layers.

Design goals:
  - Distinct per-species silhouettes (no shared bumpy-circle cookie cutter!):
      * `oak_a`  (84x84): wide asymmetric ancient oak, leaning left, 8 leaf-dab clusters
      * `oak_b`  (76x86): taller two-tier woodland oak, deeper emerald-olive, 8 clusters
      * `maple`  (78x82): palmate autumn maple (inspired by Pixel Play), amber -> crimson
      * `pine` / `snow_pine` (56x96): asymmetric drooping conifer bough limbs
      * `birch`  (54x94): slender curved silver-white trunk + airy feathery leaf sprays
      * `bush_berry`     (38x26): wide low bramble mound with protruding twigs & crimson berries
      * `bush_flower`    (36x30): airy upright multi-stem shrub with sky-blue & cream blossoms
      * `bush_broadleaf` (32x24): radiating fan of 8 large pointed woodland leaves
  - Backward-compatible aliases saved for `broadleaf_*` (from `oak_a`) and
    `bush_*` (from `bush_berry`).
"""
from __future__ import annotations

import math
import random
import shutil
from pathlib import Path
from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parents[1] / "assets" / "vegetation"
BAYER2 = ((0, 2), (3, 1))

OAK_A_RAMP = ("#142322", "#263f38", "#425f43", "#6d8147", "#9fa650", "#c6b95c")
OAK_B_RAMP = ("#132321", "#1e3730", "#2f523a", "#4d7244", "#72924c", "#95ad57")
MAPLE_RAMP = ("#2b1216", "#581f1e", "#8e3426", "#bd562c", "#dd8339", "#f0b451")
BIRCH_LEAF_RAMP = ("#182a24", "#2f4d3d", "#517347", "#7e9a50", "#b1be60", "#cfd478")
SPRUCE_RAMP = ("#132120", "#1f3530", "#33513e", "#4e6f49", "#728f55")
SNOW_RAMP = ("#7f9ea8", "#b4cdd6", "#e6f2f6")
BERRY_RAMP = ("#15251f", "#244030", "#3b613d", "#5a8248", "#83a159")
FLOWER_SHRUB_RAMP = ("#142622", "#234136", "#3a624a", "#5c885f", "#85ab74")


def _hex(c: str) -> tuple[int, int, int, int]:
    c = c.lstrip("#")
    return (int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16), 255)


def _apply_outline(
    img: Image.Image,
    color: tuple[int, int, int, int],
    mask: set[tuple[int, int]] | None = None,
    shadow_bias: bool = False,
) -> None:
    w, h = img.size
    px = img.load()
    if mask is None:
        mask = {(x, y) for y in range(h) for x in range(w) if px[x, y][3] >= 240}
    if not mask:
        return
    cy = sum(y for _, y in mask) / len(mask)
    cx = sum(x for x, _ in mask) / len(mask)
    rim: list[tuple[int, int]] = []
    for x, y in mask:
        for ox, oy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + ox, y + oy
            if 0 <= nx < w and 0 <= ny < h and (nx, ny) not in mask:
                if not shadow_bias or oy > 0 or (ox > 0 and y >= cy - 3) or (ox < 0 and y >= cy + 2):
                    rim.append((nx, ny))
    for rx, ry in set(rim):
        if px[rx, ry][3] == 0:
            px[rx, ry] = color


def _shade_mask(
    img: Image.Image,
    mask: set[tuple[int, int]],
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    ramp: tuple[str, ...],
    rng: random.Random,
    light_bias: float = 0.0,
    seed: float = 0.0,
    dapple: bool = True,
) -> None:
    px = img.load()
    cols = [_hex(c) for c in ramp]
    n_bands = len(cols) - 1
    for x, y in mask:
        dx = (x - cx) / max(rx, 0.5)
        dy = (y - cy) / max(ry, 0.5)
        ndot = (-dx * 0.52 - dy * 0.72) + light_bias
        bayer = (BAYER2[y & 1][x & 1] / 3.0 - 0.5) * 0.28
        tex = 0.16 * math.sin(x * 0.95 + seed) * math.cos(y * 0.92 - seed * 0.6) if dapple else 0.0
        grain = (rng.random() - 0.5) * 0.16
        val = (ndot + bayer + tex + grain + 0.80) / 1.62
        idx = 1 + int(max(0.0, min(0.999, val)) * n_bands)
        # Deepen lower overhanging tips.
        if (x, y + 1) not in mask and dy > 0.08:
            idx = 0 if dy > 0.42 else 1
        elif (x, y - 1) not in mask and dy < -0.40 and idx < len(cols) - 1 and rng.random() < 0.4:
            idx += 1
        px[x, y] = cols[idx]


def _paint_leaf_dab_cluster(
    img: Image.Image,
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    ramp: tuple[str, ...],
    rng: random.Random,
    seed: float = 0.0,
    light_bias: float = 0.0,
    n_dabs: int = 24,
    dab_size: tuple[float, float] = (3.4, 2.2),
    outline: bool = True,
    pockets: int = 2,
) -> set[tuple[int, int]]:
    """Build an organic serrated foliage cluster from overlapping tiny angled
    leaf dabs instead of a smooth oval blob."""
    w, h = img.size
    mask: set[tuple[int, int]] = set()
    # Irregular smaller core so outer perimeter is defined by crisp leaf tips.
    for y in range(max(1, int(cy - ry)), min(h - 2, int(cy + ry) + 1)):
        for x in range(max(1, int(cx - rx)), min(w - 2, int(cx + rx) + 1)):
            dx = (x - cx) / max(rx * 0.78, 0.5)
            dy = (y - cy) / max(ry * 0.76, 0.5)
            if dx * dx + dy * dy <= 1.0:
                mask.add((x, y))

    # Stamp overlapping angled mini leaf tufts around the core & perimeter.
    for _ in range(n_dabs):
        ang = rng.uniform(0.0, math.tau)
        dist = rng.uniform(0.28, 0.94)
        lx = cx + math.cos(ang) * rx * dist
        ly = cy + math.sin(ang) * ry * dist
        lw = rng.uniform(dab_size[0] * 0.75, dab_size[0] * 1.25)
        lh = rng.uniform(dab_size[1] * 0.75, dab_size[1] * 1.25)
        ca, sa = math.cos(ang * 0.7), math.sin(ang * 0.7)
        for dy_i in range(-int(lh + 2), int(lh + 3)):
            for dx_i in range(-int(lw + 2), int(lw + 3)):
                px_i = int(round(lx + dx_i))
                py_i = int(round(ly + dy_i))
                if 1 <= px_i < w - 1 and 1 <= py_i < h - 1:
                    rx_l = dx_i * ca - dy_i * sa
                    ry_l = dx_i * sa + dy_i * ca
                    if (rx_l / max(lw, 0.5)) ** 2 + (ry_l / max(lh, 0.5)) ** 2 <= 1.0:
                        mask.add((px_i, py_i))

    # Punch tiny negative-space sky pockets inside the canopy for depth.
    for _ in range(pockets):
        px_h = int(round(cx + rng.uniform(-rx * 0.45, rx * 0.45)))
        py_h = int(round(cy + rng.uniform(-ry * 0.35, ry * 0.45)))
        for ox, oy in ((0, 0), (1, 0), (0, 1)):
            mask.discard((px_h + ox, py_h + oy))

    _shade_mask(img, mask, cx, cy, rx, ry, ramp, rng, light_bias, seed)
    if outline:
        _apply_outline(img, _hex(ramp[0]), mask, shadow_bias=True)
    return mask


def _paint_maple_cluster(
    img: Image.Image,
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    ramp: tuple[str, ...],
    rng: random.Random,
    seed: float = 0.0,
    light_bias: float = 0.0,
    outline: bool = True,
) -> set[tuple[int, int]]:
    """Palmate / pointed autumn maple leaf spray with crisp flaring lobes."""
    w, h = img.size
    mask: set[tuple[int, int]] = set()
    n_lobes = rng.randint(5, 7)
    base_ang = rng.uniform(0.0, math.tau)
    for k in range(n_lobes):
        ang = base_ang + (k / n_lobes) * math.tau + rng.uniform(-0.22, 0.22)
        length = rng.uniform(0.75, 1.15)
        for step in range(1, 14):
            t = step / 13.0
            rad_x = rx * length * t
            rad_y = ry * length * t
            width = (1.0 - abs(t - 0.45) * 1.45) * 3.6
            if width < 0.7:
                width = 0.7
            lx = cx + math.cos(ang) * rad_x
            ly = cy + math.sin(ang) * rad_y
            for ox in range(-int(width + 1), int(width + 2)):
                for oy in range(-int(width + 1), int(width + 2)):
                    if ox * ox + oy * oy <= width * width:
                        px_i, py_i = int(round(lx + ox)), int(round(ly + oy))
                        if 1 <= px_i < w - 1 and 1 <= py_i < h - 1:
                            mask.add((px_i, py_i))
    _shade_mask(img, mask, cx, cy, rx, ry, ramp, rng, light_bias, seed)
    if outline:
        _apply_outline(img, _hex(ramp[0]), mask, shadow_bias=True)
    return mask


def _paint_birch_spray(
    img: Image.Image,
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    ramp: tuple[str, ...],
    rng: random.Random,
    seed: float = 0.0,
    light_bias: float = 0.0,
) -> set[tuple[int, int]]:
    """Airy feathery birch foliage: scattered 2-3px diamond leaves with breathing gaps."""
    w, h = img.size
    mask: set[tuple[int, int]] = set()
    # Sparse 14-18 small diamond leaf dabs drifting from a twig point.
    for _ in range(18):
        ang = rng.uniform(0.0, math.tau)
        dist = (rng.random() ** 0.75)
        lx = int(round(cx + math.cos(ang) * rx * dist))
        ly = int(round(cy + math.sin(ang) * ry * dist))
        size_d = rng.choice((1, 2, 2, 3))
        for oy in range(-size_d, size_d + 1):
            for ox in range(-size_d, size_d + 1):
                if abs(ox) + abs(oy) <= size_d:
                    px_i, py_i = lx + ox, ly + oy
                    if 1 <= px_i < w - 1 and 1 <= py_i < h - 1:
                        mask.add((px_i, py_i))
    _shade_mask(img, mask, cx, cy, rx, ry, ramp, rng, light_bias, seed)
    # Soft outer rim only beneath leaf tips so birch stays delicate & airy.
    px = img.load()
    dark = _hex(ramp[0])
    for x, y in list(mask):
        if y + 1 < h and (x, y + 1) not in mask and px[x, y + 1][3] == 0 and rng.random() < 0.65:
            px[x, y + 1] = dark
    return mask


def _draw_trunk(
    img: Image.Image,
    cx: float,
    base_y: int,
    top_y: int,
    w_bot: float,
    w_top: float,
    palette: tuple[str, str, str, str, str],
    roots: list[tuple[float, float, int]],
    branches: list[tuple[tuple[float, float], tuple[float, float], int]],
    lean: float = 0.0,
    birch_marks: bool = False,
    seed: int = 1,
) -> None:
    rng = random.Random(seed)
    cols = [_hex(c) for c in palette]
    w, h = img.size
    d = ImageDraw.Draw(img)
    px = img.load()

    for rx_off, ry_off, thick in roots:
        mx = cx + rx_off * 0.52
        my = base_y - 3 + ry_off * 0.35
        d.line([(cx + (1 if rx_off > 0 else -1), base_y - 5), (mx, my), (cx + rx_off, base_y + ry_off)],
               fill=cols[0], width=thick + 1)
        d.line([(cx + (1 if rx_off > 0 else -1), base_y - 5), (mx, my), (cx + rx_off, base_y + ry_off)],
               fill=cols[2] if rx_off < 0 else cols[1], width=max(1, thick - 1))
        d.line([(cx + (1 if rx_off > 0 else -1), base_y - 6), (mx, my - 1)],
               fill=cols[3] if rx_off < 0 else cols[2], width=1)

    for y in range(top_y, base_y + 1):
        t = (y - top_y) / max(1.0, base_y - top_y)
        cx_y = cx + lean * (1.0 - t)
        hw = w_top + (t ** 2.3) * (w_bot - w_top)
        lx = int(round(cx_y - hw))
        rx = int(round(cx_y + hw))
        for x in range(max(1, lx), min(w - 1, rx + 1)):
            u = (x - lx) / max(1.0, rx - lx)
            bayer = (BAYER2[y & 1][x & 1] - 1.5) * 0.05
            groove = ((x * 5 + y) % 7 == 0) and not birch_marks
            if u <= 0.10 or u >= 0.90:
                col = cols[0]
            elif u + bayer < 0.30:
                col = cols[4] if not groove else cols[2]
            elif u + bayer < 0.55:
                col = cols[3] if not groove else cols[1]
            elif u + bayer < 0.78:
                col = cols[2] if not groove else cols[1]
            else:
                col = cols[1]
            px[x, y] = col

        if birch_marks and (y % 4 == 1 or rng.random() < 0.24):
            bx = int(round(cx_y + rng.uniform(-hw * 0.65, hw * 0.4)))
            blen = rng.randint(1, max(1, int(hw * 0.85)))
            for kx in range(bx, min(rx, bx + blen)):
                if 1 <= kx < w - 1:
                    px[kx, y] = _hex("#20292a")

    for p0, p1, thick in branches:
        mx = (p0[0] + p1[0]) * 0.5 + (1.5 if p1[0] < p0[0] else -1.5)
        my = (p0[1] + p1[1]) * 0.5 + 1.5
        d.line([p0, (mx, my), p1], fill=cols[0], width=thick + 2)
        d.line([p0, (mx, my), p1], fill=cols[2] if p1[0] < p0[0] else cols[1], width=thick)
        d.line([(p0[0] - 1, p0[1] - 1), (mx - 1, my - 1), (p1[0], p1[1] - 1)],
               fill=cols[3] if p1[0] < p0[0] else cols[2], width=max(1, thick - 2))


def draw_oak_a():
    """Wide asymmetric ancient oak (84x84), slight left lean, 8 leaf-dab clumps."""
    size = (84, 84)
    rng = random.Random(409)
    bark = ("#1a1412", "#34261f", "#533c2e", "#76573f", "#947052")

    base = Image.new("RGBA", size)
    bd = ImageDraw.Draw(base)
    bd.ellipse((9, 67, 73, 81), fill=(15, 25, 23, 128))
    bd.ellipse((18, 70, 64, 79), fill=(12, 20, 19, 145))
    _draw_trunk(
        base, 43, 74, 44, 8.8, 5.0, bark,
        roots=[(-19, 2, 3), (-12, 5, 3), (-4, 6, 2), (6, 6, 2), (12, 5, 3), (18, 2, 3)],
        branches=[
            ((39, 52), (18, 41), 4),
            ((40, 48), (25, 32), 4),
            ((44, 51), (62, 42), 4),
            ((45, 48), (57, 31), 3),
            ((41, 46), (40, 27), 3),
        ],
        lean=-2.0, seed=17,
    )
    base.save(OUT / "oak_a_base.png")

    inside = Image.new("RGBA", size)
    inside_ramp = ("#0e1918", "#152522", "#1c312b", "#243d34", "#2c493d")
    for cx, cy, rx, ry in ((40, 29, 24, 13), (22, 36, 12, 8), (59, 38, 12, 8), (33, 20, 12, 8)):
        _paint_leaf_dab_cluster(inside, cx, cy, rx, ry, inside_ramp, rng, cx * 0.1, -0.4, n_dabs=14, outline=False, pockets=0)
    inside.save(OUT / "oak_a_inside.png")

    clump_defs = [
        (17, 39, 11.0, 8.0, 0.3, 0.08),
        (30, 41, 9.5, 6.8, 1.1, -0.14),
        (54, 42, 9.5, 6.8, 2.0, -0.28),
        (67, 40, 10.5, 7.6, 2.8, -0.44),
        (16, 27, 11.5, 8.5, 3.6, 0.30),
        (31, 25, 11.5, 8.8, 4.4, 0.20),
        (53, 28, 11.2, 8.2, 5.1, -0.16),
        (39, 16, 12.2, 8.4, 6.6, 0.42),
    ]
    comp = Image.alpha_composite(base, inside)
    for i, (cx, cy, rx, ry, seed, lb) in enumerate(clump_defs):
        layer = Image.new("RGBA", size)
        _paint_leaf_dab_cluster(layer, cx, cy, rx, ry, OAK_A_RAMP, rng, seed, lb, n_dabs=26, dab_size=(3.2, 2.2))
        layer.save(OUT / f"oak_a_clump_{i}.png")
        comp = Image.alpha_composite(comp, layer)
    comp.save(OUT / "oak_a_tree.png")

    # Backward-compatibility aliases (`broadleaf_*`).
    shutil.copy2(OUT / "oak_a_base.png", OUT / "broadleaf_base.png")
    shutil.copy2(OUT / "oak_a_inside.png", OUT / "broadleaf_inside.png")
    shutil.copy2(OUT / "oak_a_tree.png", OUT / "broadleaf_tree.png")
    for i in range(8):
        shutil.copy2(OUT / f"oak_a_clump_{i}.png", OUT / f"broadleaf_clump_{i}.png")


def draw_oak_b():
    """Taller, narrower two-tier woodland oak (76x86), deeper emerald-olive."""
    size = (76, 86)
    rng = random.Random(811)
    bark = ("#171312", "#2d241f", "#48372c", "#664e3d", "#80644d")

    base = Image.new("RGBA", size)
    bd = ImageDraw.Draw(base)
    bd.ellipse((14, 70, 62, 83), fill=(15, 25, 23, 125))
    _draw_trunk(
        base, 37, 76, 40, 6.8, 3.8, bark,
        roots=[(-13, 3, 3), (-6, 5, 2), (5, 5, 2), (12, 3, 3)],
        branches=[
            ((35, 51), (20, 40), 3),
            ((38, 47), (54, 34), 3),
            ((36, 42), (28, 25), 2),
            ((39, 41), (47, 22), 2),
        ],
        lean=2.5, seed=31,
    )
    base.save(OUT / "oak_b_base.png")

    inside = Image.new("RGBA", size)
    inside_ramp = ("#0d1816", "#13241f", "#1a3027", "#223c31", "#2a493c")
    for cx, cy, rx, ry in ((38, 37, 21, 10), (39, 19, 15, 10)):
        _paint_leaf_dab_cluster(inside, cx, cy, rx, ry, inside_ramp, rng, cx * 0.2, -0.35, n_dabs=14, outline=False, pockets=0)
    inside.save(OUT / "oak_b_inside.png")

    # Distinct two-tier silhouette (gap between lower wide shelf & upper spire crown).
    clump_defs = [
        (19, 41, 10.5, 7.2, 0.4, 0.08),
        (36, 42, 10.2, 6.8, 1.3, -0.10),
        (55, 38, 11.0, 7.4, 2.2, -0.30),
        (25, 27, 9.5, 7.0, 3.1, 0.24),
        (49, 25, 9.8, 7.0, 4.0, -0.12),
        (33, 16, 9.5, 6.8, 4.9, 0.36),
        (46, 15, 9.0, 6.6, 5.8, 0.14),
        (39, 9, 8.2, 6.0, 6.7, 0.45),
    ]
    comp = Image.alpha_composite(base, inside)
    for i, (cx, cy, rx, ry, seed, lb) in enumerate(clump_defs):
        layer = Image.new("RGBA", size)
        _paint_leaf_dab_cluster(layer, cx, cy, rx, ry, OAK_B_RAMP, rng, seed, lb, n_dabs=22, dab_size=(2.9, 2.0))
        layer.save(OUT / f"oak_b_clump_{i}.png")
        comp = Image.alpha_composite(comp, layer)
    comp.save(OUT / "oak_b_tree.png")


def draw_maple_tree():
    """Graceful autumn maple (78x82) inspired by Pixel Play: sweeping limbs &
    palmate golden-amber to crimson leaf sprays."""
    size = (78, 82)
    rng = random.Random(907)
    bark = ("#1c1312", "#34221e", "#4e342d", "#6d4a3d", "#87604e")

    base = Image.new("RGBA", size)
    bd = ImageDraw.Draw(base)
    bd.ellipse((11, 66, 67, 79), fill=(26, 20, 22, 128))
    _draw_trunk(
        base, 39, 73, 42, 6.6, 3.8, bark,
        roots=[(-14, 2, 3), (-7, 5, 2), (5, 5, 2), (13, 2, 3)],
        branches=[
            ((37, 48), (19, 36), 3),
            ((41, 47), (59, 35), 3),
            ((38, 43), (27, 25), 2),
            ((40, 42), (51, 24), 2),
        ],
        lean=1.0, seed=43,
    )
    base.save(OUT / "maple_base.png")

    inside = Image.new("RGBA", size)
    inside_ramp = ("#1d0d10", "#2f1316", "#44191b", "#592020", "#6e2924")
    for cx, cy, rx, ry in ((39, 28, 22, 12), (21, 35, 11, 8), (57, 34, 11, 8)):
        _paint_maple_cluster(inside, cx, cy, rx, ry, inside_ramp, rng, cx * 0.1, -0.38, outline=False)
    inside.save(OUT / "maple_inside.png")

    clump_defs = [
        (17, 36, 11.2, 8.2, 0.5, 0.10),
        (31, 39, 10.2, 7.6, 1.4, -0.06),
        (49, 39, 10.2, 7.6, 2.3, -0.22),
        (61, 35, 11.0, 8.0, 3.2, -0.35),
        (22, 24, 11.2, 8.6, 4.1, 0.30),
        (55, 24, 11.2, 8.4, 5.0, -0.05),
        (34, 16, 11.0, 8.4, 5.9, 0.44),
        (47, 16, 10.2, 7.8, 6.8, 0.25),
    ]
    comp = Image.alpha_composite(base, inside)
    for i, (cx, cy, rx, ry, seed, lb) in enumerate(clump_defs):
        layer = Image.new("RGBA", size)
        _paint_maple_cluster(layer, cx, cy, rx, ry, MAPLE_RAMP, rng, seed, lb, outline=True)
        layer.save(OUT / f"maple_clump_{i}.png")
        comp = Image.alpha_composite(comp, layer)
    comp.save(OUT / "maple_tree.png")


def _draw_spruce_tier(
    img: Image.Image,
    cx: float,
    top_y: float,
    bot_y: float,
    half_w: float,
    ramp: tuple[str, ...],
    rng: random.Random,
    snow: bool = False,
    asym: float = 0.0,
) -> None:
    """Asymmetric drooping conifer bough skirt with natural side-frond gaps."""
    w, h = img.size
    px = img.load()
    cols = [_hex(c) for c in ramp]
    scols = [_hex(c) for c in SNOW_RAMP]
    mask: set[tuple[int, int]] = set()
    # Slight left/right asymmetry per tier breaks rigid geometric stacking.
    lw = half_w * (1.0 - asym)
    rw = half_w * (1.0 + asym)

    for y in range(max(1, int(top_y)), min(h - 2, int(bot_y) + 4)):
        t = max(0.0, (y - top_y) / max(1.0, bot_y - top_y))
        xl = cx - lw * (t ** 0.72) * (1.0 + 0.14 * math.sin(t * 8.0 + asym))
        xr = cx + rw * (t ** 0.72) * (1.0 + 0.14 * math.cos(t * 8.0 - asym))
        for x in range(max(1, int(xl)), min(w - 2, int(xr) + 1)):
            u = (x - cx) / max(half_w, 0.5)
            droop = (
                0.17 * math.sin(u * 14.0 + top_y * 0.55)
                + 0.09 * math.cos(u * 25.0 + top_y * 0.25)
                - 0.18 * (max(0.0, 1.0 - abs(u)) ** 1.7)
            )
            if t > 0.74 + droop:
                continue
            mask.add((x, y))

    for x, y in mask:
        t = max(0.0, (y - top_y) / max(1.0, bot_y - top_y))
        u = (x - cx) / max(half_w, 0.5)
        bayer = (BAYER2[y & 1][x & 1] - 1.5) * 0.10
        shade = -u * 0.50 - t * 0.30 + bayer + (rng.random() - 0.5) * 0.18
        if (x, y + 1) not in mask:
            col = cols[0]
        elif t > 0.66:
            col = cols[1]
        elif shade > 0.24:
            col = cols[4]
        elif shade > -0.04:
            col = cols[3]
        elif shade > -0.32:
            col = cols[2]
        else:
            col = cols[1]
        px[x, y] = col

        if snow:
            snow_lim = 0.30 + 0.13 * math.sin(u * 7.0 + top_y * 0.25)
            if t < snow_lim or (abs(u) > 0.68 and t < 0.60 and rng.random() < 0.6):
                sv = -u * 0.55 - t * 0.62 + (rng.random() - 0.5) * 0.16
                px[x, y] = scols[2] if sv > 0.08 else (scols[1] if sv > -0.25 else scols[0])

    _apply_outline(img, cols[0], mask, shadow_bias=True)


def draw_spruce_variant(prefix: str, snow: bool, seed: int):
    size = (56, 96)
    rng = random.Random(seed)
    bark = ("#1a1412", "#31231b", "#4c3528", "#6b4c37", "#846148")

    base = Image.new("RGBA", size)
    bd = ImageDraw.Draw(base)
    bd.ellipse((10, 81, 46, 93), fill=(15, 25, 24, 132))
    _draw_trunk(
        base, 28, 87, 16, 4.2, 1.5, bark,
        roots=[(-10, 2, 2), (-5, 4, 2), (5, 4, 2), (10, 2, 2)],
        branches=[], seed=seed,
    )
    base.save(OUT / f"{prefix}_base.png")

    tiers = [
        (55, 76, 22.5, -0.10),
        (43, 64, 19.8, 0.12),
        (32, 52, 16.5, -0.08),
        (22, 40, 13.8, 0.10),
        (13, 29, 10.6, -0.06),
        (4, 19, 7.2, 0.05),
    ]
    inside = Image.new("RGBA", size)
    for top_y, bot_y, hw, asym in tiers:
        _draw_spruce_tier(inside, 28, top_y + 2, bot_y, hw * 0.78,
                          ("#0e1918", "#142421", "#1b2e29", "#213831", "#284239"), rng, False, asym)
    inside.save(OUT / f"{prefix}_inside.png")

    comp = Image.alpha_composite(base, inside)
    for i, (top_y, bot_y, hw, asym) in enumerate(tiers):
        layer = Image.new("RGBA", size)
        _draw_spruce_tier(layer, 28, top_y, bot_y, hw, SPRUCE_RAMP, rng, snow, asym)
        layer.save(OUT / f"{prefix}_clump_{i}.png")
        comp = Image.alpha_composite(comp, layer)
    comp.save(OUT / f"{prefix}.png")


def draw_birch_tree():
    """Slender slightly curved silver-white birch (54x94) with airy feathery
    diamond leaf sprays instead of dense oak balls."""
    size = (54, 94)
    rng = random.Random(619)
    bark = ("#1f2829", "#7d8c89", "#b2beb8", "#d7e0d8", "#eff3eb")

    base = Image.new("RGBA", size)
    bd = ImageDraw.Draw(base)
    bd.ellipse((13, 79, 41, 89), fill=(16, 26, 25, 118))
    _draw_trunk(
        base, 27, 86, 22, 3.0, 1.9, bark,
        roots=[(-7, 2, 2), (7, 2, 2)],
        branches=[
            ((27, 50), (14, 41), 1),
            ((27, 45), (41, 36), 1),
            ((26, 36), (13, 27), 1),
            ((26, 31), (40, 22), 1),
            ((25, 24), (20, 13), 1),
        ],
        lean=-2.2, birch_marks=True, seed=29,
    )
    base.save(OUT / "birch_base.png")

    inside = Image.new("RGBA", size)
    inside_ramp = ("#111e1b", "#182b25", "#223b31", "#2c493b", "#355544")
    for cx, cy, rx, ry in ((16, 40, 9, 6), (39, 35, 9, 6), (26, 22, 13, 10)):
        _paint_birch_spray(inside, cx, cy, rx, ry, inside_ramp, rng, cx * 0.2, -0.35)
    inside.save(OUT / "birch_inside.png")

    clump_defs = [
        (14, 42, 10.0, 6.8, 0.5, 0.14),
        (40, 38, 10.0, 6.6, 1.4, -0.18),
        (14, 28, 10.2, 7.2, 2.3, 0.30),
        (39, 25, 9.8, 7.0, 3.2, -0.04),
        (22, 16, 10.0, 7.0, 4.1, 0.42),
        (31, 10, 8.2, 5.8, 5.0, 0.48),
    ]
    comp = Image.alpha_composite(base, inside)
    for i, (cx, cy, rx, ry, seed, lb) in enumerate(clump_defs):
        layer = Image.new("RGBA", size)
        _paint_birch_spray(layer, cx, cy, rx, ry, BIRCH_LEAF_RAMP, rng, seed, lb)
        layer.save(OUT / f"birch_clump_{i}.png")
        comp = Image.alpha_composite(comp, layer)
    comp.save(OUT / "birch_tree.png")


def draw_bush_berry():
    """Low wide bramble shrub (38x26) with sticking-out twig tips & crimson berries."""
    size = (38, 26)
    rng = random.Random(211)

    base = Image.new("RGBA", size)
    bd = ImageDraw.Draw(base)
    bd.ellipse((3, 18, 35, 24), fill=(15, 25, 24, 130))
    # Protruding dark bramble twigs framing the low wide mound.
    for p0, p1 in (((10, 17), (3, 12)), ((28, 17), (35, 11)), ((19, 13), (21, 4))):
        bd.line([p0, p1], fill=_hex("#2d221c"), width=1)
    base.save(OUT / "bush_berry_base.png")

    inside = Image.new("RGBA", size)
    _paint_leaf_dab_cluster(inside, 19, 15, 14.0, 6.2,
                            ("#0e1918", "#152522", "#1c312b", "#243d34", "#2c493d"),
                            rng, 0.4, -0.35, n_dabs=16, outline=False, pockets=0)
    inside.save(OUT / "bush_berry_inside.png")

    clump_defs = [
        (10.5, 15.0, 7.6, 4.8, 0.7, 0.05),
        (27.5, 15.2, 7.6, 4.8, 1.9, -0.25),
        (19.0, 11.5, 8.6, 5.2, 3.1, 0.25),
    ]
    comp = Image.alpha_composite(base, inside)
    berry_spots = [
        [(7, 15), (12, 13), (9, 17)],
        [(26, 15), (31, 16), (29, 13)],
        [(16, 11), (22, 10), (19, 13)],
    ]
    for i, (cx, cy, rx, ry, seed, lb) in enumerate(clump_defs):
        layer = Image.new("RGBA", size)
        _paint_leaf_dab_cluster(layer, cx, cy, rx, ry, BERRY_RAMP, rng, seed, lb, n_dabs=18, dab_size=(2.6, 1.8))
        ld = ImageDraw.Draw(layer)
        for bx, by in berry_spots[i]:
            ld.point((bx, by), fill="#cf4e44")
            ld.point((bx, by - 1), fill="#f0896b")
        layer.save(OUT / f"bush_berry_clump_{i}.png")
        comp = Image.alpha_composite(comp, layer)
    comp.save(OUT / "bush_berry.png")

    # Backward-compatibility aliases (`bush_*`).
    shutil.copy2(OUT / "bush_berry_base.png", OUT / "bush_base.png")
    shutil.copy2(OUT / "bush_berry_inside.png", OUT / "bush_inside.png")
    shutil.copy2(OUT / "bush_berry.png", OUT / "bush.png")
    for i in range(3):
        shutil.copy2(OUT / f"bush_berry_clump_{i}.png", OUT / f"bush_clump_{i}.png")


def draw_bush_flower():
    """Airy upright multi-stem flowering shrub (36x30) with sky-blue & cream blossoms."""
    size = (36, 30)
    rng = random.Random(313)

    base = Image.new("RGBA", size)
    bd = ImageDraw.Draw(base)
    bd.ellipse((9, 22, 27, 28), fill=(15, 25, 24, 120))
    # Visible thin woody stems rising from a tight base.
    for p0, p1 in (((17, 24), (10, 14)), ((18, 24), (18, 11)), ((19, 24), (26, 14))):
        bd.line([p0, p1], fill=_hex("#3b2e25"), width=1)
    base.save(OUT / "bush_flower_base.png")

    inside = Image.new("RGBA", size)
    _paint_birch_spray(inside, 18, 12, 11.0, 8.0,
                       ("#0f1e1a", "#172d25", "#203d31", "#2a4e3d", "#335e49"), rng, 1.1, -0.3)
    inside.save(OUT / "bush_flower_inside.png")

    clump_defs = [
        (10.5, 13.5, 6.2, 5.2, 0.4, 0.14),
        (25.5, 13.0, 6.2, 5.2, 1.6, -0.18),
        (18.0, 8.5, 7.2, 5.8, 2.8, 0.32),
    ]
    blossoms = [
        [(8, 12), (12, 11), (10, 15)],
        [(24, 11), (27, 13), (26, 10)],
        [(16, 6), (20, 7), (18, 10)],
    ]
    comp = Image.alpha_composite(base, inside)
    for i, (cx, cy, rx, ry, seed, lb) in enumerate(clump_defs):
        layer = Image.new("RGBA", size)
        _paint_birch_spray(layer, cx, cy, rx, ry, FLOWER_SHRUB_RAMP, rng, seed, lb)
        ld = ImageDraw.Draw(layer)
        for bx, by in blossoms[i]:
            col = "#73b2e8" if (bx + by) % 2 == 0 else "#f2ebd2"
            ld.point([(bx, by), (bx + 1, by), (bx, by - 1)], fill=col)
            ld.point((bx + 1, by - 1), fill="#ffffff")
        layer.save(OUT / f"bush_flower_clump_{i}.png")
        comp = Image.alpha_composite(comp, layer)
    comp.save(OUT / "bush_flower.png")


def draw_bush_broadleaf():
    """Radiating rosette of 8 large pointed woodland leaves (32x24) — unmistakable silhouette."""
    size = (32, 24)
    img = Image.new("RGBA", size)
    d = ImageDraw.Draw(img)
    px = img.load()
    d.ellipse((5, 15, 27, 22), fill=(14, 24, 22, 132))
    dark, mid, lit, tip = _hex("#142622"), _hex("#2f5a3e"), _hex("#57884b"), _hex("#8bb160")
    cx, cy = 16.0, 17.5
    leaves = [
        (-2.65, 12.5, 3.0, False),
        (-2.15, 13.0, 3.4, True),
        (-1.60, 14.0, 3.6, True),
        (-1.05, 13.0, 3.4, True),
        (-0.50, 12.5, 3.0, False),
        (-2.90, 9.5, 2.6, False),
        (-0.22, 9.5, 2.6, False),
        (-1.55, 8.2, 2.8, True),
    ]
    mask: set[tuple[int, int]] = set()
    for ang, length, half_w, is_bright in leaves:
        ca, sa = math.cos(ang), math.sin(ang)
        for step in range(1, int(length * 2) + 1):
            t = step / (length * 2)
            # Pointed lanceolate leaf profile.
            lw = math.sin(t * math.pi) ** 0.8 * half_w
            lx = cx + ca * length * t
            ly = cy + sa * length * t * 0.82
            for s in range(-int(lw + 1), int(lw + 2)):
                px_i = int(round(lx - sa * s))
                py_i = int(round(ly + ca * s * 0.82))
                if 1 <= px_i < size[0] - 1 and 1 <= py_i < size[1] - 1:
                    mask.add((px_i, py_i))
                    if abs(s) < 0.6 and t > 0.2:
                        px[px_i, py_i] = tip if is_bright else lit
                    elif s < 0 and is_bright:
                        px[px_i, py_i] = lit if t > 0.35 else mid
                    else:
                        px[px_i, py_i] = mid if t > 0.25 else dark
    _apply_outline(img, dark, mask)
    img.save(OUT / "bush_broadleaf.png")


def draw_mossy_rock(ash=False):
    img = Image.new("RGBA", (28, 20))
    px = img.load()
    d = ImageDraw.Draw(img)
    d.ellipse((3, 13, 25, 19), fill=(15, 25, 24, 132))
    rng = random.Random(733)
    cx, cy = 14.0, 10.5
    mask: set[tuple[int, int]] = set()
    for y in range(2, 17):
        for x in range(3, 25):
            dx = (x - cx) / 10.0
            dy = (y - cy) / 6.2
            ang = math.atan2(dy, dx)
            r = math.hypot(dx, dy)
            edge = 0.92 + 0.12 * math.sin(ang * 3.0 + 0.7) + 0.08 * math.cos(ang * 5.0 - 0.5)
            if dy > 0.65:
                continue
            if r <= edge:
                mask.add((x, y))
    stone = (_hex("#1a2224"), _hex("#394447"), _hex("#576466"), _hex("#788685"), _hex("#98a6a1"))
    moss = (_hex("#3a5232"), _hex("#637d41"), _hex("#8fa34f"))
    if ash:
        stone = tuple(map(_hex, ("#292725", "#47423d", "#5e564e", "#786f62", "#988779")))
        moss = tuple(map(_hex, ("#57504a", "#7d7368", "#a09482")))
    for x, y in mask:
        dx = (x - cx) / 10.0
        dy = (y - cy) / 6.2
        bayer = (BAYER2[y & 1][x & 1] - 1.5) * 0.08
        val = -dx * 0.55 - dy * 0.65 + bayer + (rng.random() - 0.5) * 0.12
        if dy < -0.18 + 0.18 * math.sin(x * 0.55) and dx < 0.55:
            px[x, y] = moss[2] if val > 0.35 else (moss[1] if val > 0.05 else moss[0])
        else:
            px[x, y] = stone[4] if val > 0.42 else (stone[3] if val > 0.12 else (stone[2] if val > -0.22 else stone[1]))
    _apply_outline(img, stone[0], mask)
    img.save(OUT / ("ash_rock.png" if ash else "mossy_rock.png"))


def draw_grass_tuft():
    img = Image.new("RGBA", (20, 16))
    d = ImageDraw.Draw(img)
    d.ellipse((3, 12, 16, 15), fill=(18, 28, 24, 120))
    for pts, col in (
        ([(8, 13), (5, 8), (3, 5)], "#234030"),
        ([(11, 13), (14, 7), (16, 4)], "#234030"),
        ([(7, 13), (3, 9), (1, 7)], "#345c3c"),
        ([(12, 13), (16, 9), (18, 7)], "#345c3c"),
        ([(9, 13), (7, 7), (6, 3)], "#4d7a46"),
        ([(10, 13), (12, 7), (13, 2)], "#679150"),
        ([(10, 13), (9, 8), (9, 5)], "#86a85c"),
        ([(11, 13), (13, 9), (14, 6)], "#a0bd6c"),
    ):
        d.line(pts, fill=col, width=1)
    d.point((6, 2), fill="#d7d08d")
    d.point((13, 1), fill="#e3dca0")
    img.save(OUT / "grass_tuft.png")


def draw_wildflower_tuft():
    img = Image.new("RGBA", (20, 18))
    d = ImageDraw.Draw(img)
    d.ellipse((3, 13, 17, 17), fill=(18, 28, 24, 120))
    for pts, col in (
        ([(8, 15), (4, 10), (2, 7)], "#264432"),
        ([(11, 15), (15, 9), (17, 6)], "#264432"),
        ([(9, 15), (7, 9), (6, 5)], "#3d6a42"),
        ([(10, 15), (12, 9), (13, 5)], "#55824a"),
        ([(10, 15), (10, 8), (9, 6)], "#799e56"),
        ([(7, 15), (5, 11), (4, 9)], "#487446"),
        ([(12, 15), (14, 10), (16, 8)], "#668f4e"),
    ):
        d.line(pts, fill=col, width=1)
    d.point([(4, 6), (5, 6), (4, 5)], fill="#5c93cb")
    d.point((5, 5), fill="#8cc0ed")
    d.point([(13, 4), (14, 4), (13, 3)], fill="#cf5749")
    d.point((14, 3), fill="#ed8a76")
    d.point([(9, 5), (10, 5), (9, 4)], fill="#e0b54b")
    d.point((10, 4), fill="#f5de89")
    d.point((16, 7), fill="#5c93cb")
    d.point((2, 6), fill="#e0b54b")
    img.save(OUT / "wildflower_tuft.png")


def draw_fern():
    img = Image.new("RGBA", (20, 16))
    d = ImageDraw.Draw(img)
    d.ellipse((4, 12, 16, 15), fill=(18, 30, 24, 120))
    for origin, ang, length, stem, leaf in (
        ((10, 13), -0.95, 9.0, "#244331", "#456e43"),
        ((10, 13), -0.35, 10.5, "#2b4f37", "#5a854d"),
        ((10, 13), 0.35, 10.5, "#2b4f37", "#56804b"),
        ((10, 13), 0.95, 9.0, "#223d2d", "#40653e"),
    ):
        ex = origin[0] + math.sin(ang) * length
        ey = origin[1] - math.cos(ang) * length
        d.line([origin, (ex, ey)], fill=stem, width=1)
        for step in range(2, 8):
            t = step / 8.0
            mx = origin[0] + (ex - origin[0]) * t
            my = origin[1] + (ey - origin[1]) * t
            span = (1.0 - abs(t - 0.45) * 1.4) * 3.0
            ox = math.cos(ang) * span
            oy = math.sin(ang) * span
            d.line([(mx - ox, my - oy), (mx + ox, my + oy)], fill=leaf if step > 3 else stem, width=1)
    img.save(OUT / "fern.png")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    draw_oak_a()
    draw_oak_b()
    draw_maple_tree()
    draw_spruce_variant("pine", snow=False, seed=419)
    draw_spruce_variant("snow_pine", snow=True, seed=523)
    draw_birch_tree()
    draw_bush_berry()
    draw_bush_flower()
    draw_bush_broadleaf()
    draw_mossy_rock()
    draw_mossy_rock(ash=True)
    draw_grass_tuft()
    draw_wildflower_tuft()
    draw_fern()
    print(f"Generated multi-silhouette forest vegetation sprites in {OUT}")


if __name__ == "__main__":
    main()
