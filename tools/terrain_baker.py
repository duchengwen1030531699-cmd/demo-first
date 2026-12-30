"""Reusable isometric terrain map baker for `switchyard-terrain/1` JSON manifests.

Bakes the ash fields, eroded trails, craters, and cover of the Switchyard map.

Single Source of Truth workflow:
  Edit `assets/maps/<name>.terrain.json`, then run:
    python3 tools/terrain_baker.py assets/maps/<name>.terrain.json assets/<name>.png
Both this baker and `terrain_engine/terrain_field.gd` read the exact same JSON
coordinates so rendered terrain visuals and runtime physics stay aligned.
"""
from __future__ import annotations

import json
import math
import random
import sys
from pathlib import Path
from PIL import Image, ImageDraw


def _project(origin: tuple[float, float], squash: float, x: float, y: float, height: float = 0.0) -> tuple[int, int]:
    return round(origin[0] + x - y), round(origin[1] + (x + y) * squash - height)


def _quad(origin, squash, x, y, w, d, height=0.0):
    return [_project(origin, squash, a, b, height) for a, b in ((x, y), (x + w, y), (x + w, y + d), (x, y + d))]


def _organic_scale(angle: float, seed: float, amp: float) -> float:
    if amp <= 0.0:
        return 1.0
    p1 = seed * 1.13
    p2 = seed * 2.41 + 0.7
    p3 = seed * 3.77 + 1.9
    p4 = seed * 5.03 + 3.1
    return 1.0 + amp * (
        0.16 * math.sin(2.0 * angle + p1)
        + 0.11 * math.cos(3.0 * angle + p2)
        + 0.07 * math.sin(5.0 * angle + p3)
        + 0.04 * math.cos(7.0 * angle + p4)
    )


def _organic_ellipse(origin, squash, cx, cy, rx, ry, seed=1.0, amp=0.0, height=0.0, segments=64):
    pts = []
    for i in range(segments):
        a = i / segments * math.tau
        s = _organic_scale(a, seed, amp)
        pts.append(_project(origin, squash, cx + math.cos(a) * rx * s, cy + math.sin(a) * ry * s, height))
    return pts


def _box(draw, origin, squash, x, y, w, d, h, colors):
    top = _quad(origin, squash, x, y, w, d, h)
    floor = _quad(origin, squash, x, y, w, d, 0.0)
    draw.polygon([top[1], top[2], floor[2], floor[1]], fill=colors[1])
    draw.polygon([top[2], top[3], floor[3], floor[2]], fill=colors[2])
    draw.polygon(top, fill=colors[0])
    draw.line([top[1], top[2], top[3]], fill=colors[3])


def _sample_polyline(pts: list[tuple[float, float]], steps: int = 80) -> list[tuple[float, float]]:
    if len(pts) < 2:
        return pts
    out = []
    # Smooth quadratic interpolation across control points.
    for i in range(steps + 1):
        u = i / steps * (len(pts) - 1)
        idx = min(len(pts) - 2, int(u))
        t = u - idx
        p0 = pts[max(0, idx - 1)]
        p1 = pts[idx]
        p2 = pts[idx + 1]
        p3 = pts[min(len(pts) - 1, idx + 2)]
        t2 = t * t
        t3 = t2 * t
        x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2 + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3)
        y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2 + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3)
        out.append((x, y))
    return out


def _draw_dirt_trail(draw, origin, squash, ctrl_pts, half_w: float, rng, seed: float) -> None:
    sampled = _sample_polyline(ctrl_pts, 64)
    # 1. Dust and ash along the worn shoulder.
    for i, (wx, wy) in enumerate(sampled):
        w_mod = half_w + 3.2 + 1.4 * math.sin(i * 0.45 + seed)
        draw.polygon(_organic_ellipse(origin, squash, wx, wy, w_mod, w_mod, seed + i * 0.05, 0.35, 0.0, 14),
                     fill="#524a3e")
    # 2. Packed earth across the vehicle lane.
    for i, (wx, wy) in enumerate(sampled):
        w_mod = half_w + 1.0 * math.cos(i * 0.5 + seed)
        draw.polygon(_organic_ellipse(origin, squash, wx, wy, w_mod, w_mod, seed + i * 0.07, 0.45, 0.0, 14),
                     fill="#7f6c56")
    # 3. Lighter dirt along the crown of the road.
    for i, (wx, wy) in enumerate(sampled):
        w_mod = half_w * 0.58 + 0.7 * math.sin(i * 0.6 + seed)
        draw.polygon(_organic_ellipse(origin, squash, wx, wy, w_mod, w_mod, seed + i * 0.09, 0.40, 0.0, 12),
                     fill="#88745d")
    # 4. Loose gravel along the trail.
    for wx, wy in sampled[::2]:
        for _ in range(3):
            ox = rng.uniform(-half_w * 0.9, half_w * 0.9)
            oy = rng.uniform(-half_w * 0.9, half_w * 0.9)
            p = _project(origin, squash, wx + ox, wy + oy)
            draw.point(p, fill=rng.choice(("#a49176", "#605246", "#968167", "#685946")))
    # Faint parallel ruts left by heavier vehicles.
    for i in range(2, len(sampled) - 3, 5):
        x, y = sampled[i]
        nx, ny = sampled[i + 2]
        length = max(1.0, math.hypot(nx - x, ny - y))
        ox, oy = (y - ny) * half_w * 0.43 / length, (nx - x) * half_w * 0.43 / length
        for side in (-1, 1):
            draw.line([_project(origin, squash, x + side * ox, y + side * oy),
                       _project(origin, squash, nx + side * ox, ny + side * oy)], fill="#74614f")


def _draw_ground_crack(draw, x, y, length, rng):
    turn = rng.choice((-1, 1))
    joint = (x + length * turn // 3, y + 2)
    tip = (x + length * turn, y + 4)
    draw.line([(x, y), joint, (joint[0] + turn, y + 4), tip], fill="#494139")
    draw.line([joint, (joint[0] - turn * 2, y + 5)], fill="#54493e")


def _draw_grass(draw, origin, squash, zone, rng):
    x, y, w, h = zone["rect"]
    margin = zone.get("margin", 5.0)
    # Irregular dry grass and ash.
    draw.polygon(_quad(origin, squash, x - margin * 0.7, y - margin * 0.7, w + margin * 1.4, h + margin * 1.4),
                 fill="#5e5548")
    draw.polygon(_quad(origin, squash, x, y, w, h), fill="#696051")
    # Weathered soil patches.
    for _ in range(min(45, max(8, int(w * h * 0.0022)))):
        px = rng.uniform(x + 8, x + w - 8)
        py = rng.uniform(y + 8, y + h - 8)
        pr = rng.uniform(10.0, 26.0)
        draw.polygon(_organic_ellipse(origin, squash, px, py, pr, pr * 0.85, px * 0.1, 0.9, 0.0, 18),
                     fill=rng.choice(("#746859", "#676158", "#5c554c", "#7e705f")))
    for _ in range(min(900, int(w * h * 0.11))):
        gx = rng.uniform(x + 2, x + w - 2)
        gy = rng.uniform(y + 2, y + h - 2)
        p = _project(origin, squash, gx, gy)
        draw.point(p, fill=rng.choice(("#827361", "#8c7d69", "#564e42", "#5f574b", "#998872")))
    for _ in range(max(4, int(w * h * 0.00032))):
        gx = rng.uniform(x + 13, x + w - 13)
        gy = rng.uniform(y + 13, y + h - 13)
        seed = rng.uniform(0, 80)
        radius = rng.uniform(7, 15)
        for factor, color in ((1.18, "#60564c"), (1.0, "#514a41"), (0.64, "#48413b")):
            patch = _organic_ellipse(origin, squash, gx, gy, radius * factor, radius * factor * 0.7,
                                     seed, 1.8, 0.0, 18)
            draw.polygon(patch, fill=color)
        sx, sy = _project(origin, squash, gx, gy)
        _draw_ground_crack(draw, sx, sy, rng.randrange(5, 10), rng)
        for _ in range(18):
            draw.point((sx + rng.randint(-8, 8), sy + rng.randint(-3, 3)),
                       fill=rng.choice(("#62584d", "#514741", "#776e62")))
    for _ in range(min(80, int(w * h * 0.006))):
        gx = rng.uniform(x + 3, x + w - 3)
        gy = rng.uniform(y + 3, y + h - 3)
        p = _project(origin, squash, gx, gy)
        draw.line([(p[0], p[1]), (p[0] - 1, p[1] - 2)], fill="#514639")
        draw.line([(p[0], p[1]), (p[0] + 1, p[1] - 2)], fill="#8d7a5d")


def _organic_rect(origin, squash, x, y, w, h, seed, margin=0.0, steps_per_edge=10):
    """Build a deterministically perturbed rounded perimeter around a rectangle."""
    cx = x + w * 0.5
    cy = y + h * 0.5
    hw = max(2.0, w * 0.5 + margin)
    hh = max(2.0, h * 0.5 + margin)
    total = steps_per_edge * 4
    pts = []
    for i in range(total):
        ang = (i / float(total)) * math.tau
        ca = math.cos(ang)
        sa = math.sin(ang)
        # Superellipse (p=3.4) softens harsh rectangular corners while filling the zone.
        sx = math.copysign(abs(ca) ** 0.58, ca)
        sy = math.copysign(abs(sa) ** 0.58, sa)
        wobble = (
            1.0
            + 0.055 * math.sin(ang * 3.0 + seed * 1.1)
            + 0.038 * math.cos(ang * 5.0 - seed * 0.7)
            + 0.022 * math.sin(ang * 8.0 + seed * 2.3)
        )
        px = cx + sx * hw * wobble
        py = cy + sy * hh * wobble
        pts.append(_project(origin, squash, px, py))
    return pts


def _draw_snow(draw, origin, squash, zone, rng):
    x, y, w, h = zone["rect"]
    margin = zone.get("margin", 4.0)
    seed = (x * 0.13 + y * 0.09)
    # Layered organic fringes soften the snowfield transition into wasteland soil.
    draw.polygon(_organic_rect(origin, squash, x, y, w, h, seed, margin=margin * 0.9), fill="#6d746f")
    draw.polygon(_organic_rect(origin, squash, x, y, w, h, seed + 1.7, margin=margin * 0.25), fill="#909b9b")
    draw.polygon(_organic_rect(origin, squash, x, y, w, h, seed + 3.1, margin=-margin * 0.35), fill="#b2bbbb")
    # Wind-carved drifted snow ridges inside the field.
    for i in range(6):
        dy = y + 12 + i * (h - 24) / 5.0
        sx = x + rng.uniform(10, 26)
        ex = x + w - rng.uniform(10, 26)
        draw.line([_project(origin, squash, sx, dy), _project(origin, squash, ex, dy + 2)], fill="#889396")
        draw.line([_project(origin, squash, sx, dy - 1), _project(origin, squash, ex, dy + 1)], fill="#c8cfce")
    for _ in range(min(900, int(w * h * 0.09))):
        px = rng.uniform(x + 8, x + w - 8)
        py = rng.uniform(y + 8, y + h - 8)
        draw.point(_project(origin, squash, px, py), fill=rng.choice(("#d0d6d3", "#9fa9aa", "#bfc7c7", "#dbe0dc")))


def _draw_slope(draw, origin, squash, zone, rng):
    cx, cy = zone["center"]
    orx, ory = zone["outer_radii"]
    irx, iry = zone["inner_radii"]
    height = zone["height"]
    tall = height >= 11.0
    is_org = bool(zone.get("organic", False))
    seed = float(zone.get("seed", 1.0))
    amp = float(zone.get("irregularity", 1.0)) if is_org else 0.0
    # Shadow at the base of the ridge.
    sh_off = 4.0 if tall else 2.2
    draw.polygon(_organic_ellipse(origin, squash, cx + sh_off, cy + sh_off, orx + 2.0, ory + 2.0, seed, amp),
                 fill="#38342f")
    # Exposed soil across the slopes.
    tiers = 8 if tall else 6
    fills = ("#504940", "#5a5248", "#63584d", "#6b5e52", "#736659", "#7e7062", "#89796a", "#958473")
    rims = ("#453f39", "#4c453e", "#574e44", "#60554b", "#695d52", "#736558", "#7b6e60", "#a29483")
    for t in range(tiers):
        k = t / (tiers - 1)
        rx = orx + (irx - orx) * k
        ry = ory + (iry - ory) * k
        s = k * k * (3.0 - 2.0 * k)
        hh = height * s
        idx = min(t, len(fills) - 1)
        draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx, ry, seed, amp, hh),
                     fill=fills[idx], outline=rims[idx])
    draw.polygon(_organic_ellipse(origin, squash, cx, cy, irx * 0.72, iry * 0.72, seed, amp, height + 0.1),
                 fill="#998875" if tall else "#8d7e6e", outline="#ac9b86")
    for _ in range(130 if tall else 90):
        ang = rng.uniform(0, math.tau)
        frac = rng.uniform(0.15, 0.96)
        org = _organic_scale(ang, seed, amp)
        rx = (irx + (orx - irx) * frac) * org
        ry = (iry + (ory - iry) * frac) * org
        s = (1.0 - frac) ** 2 * (3.0 - 2.0 * (1.0 - frac))
        px = cx + math.cos(ang) * rx
        py = cy + math.sin(ang) * ry
        draw.point(_project(origin, squash, px, py, height * s),
                   fill=rng.choice(("#5d534a", "#a29585", "#796b5e", "#4b443b")))


def _ellipse(origin, squash, cx, cy, rx, ry, height=0.0, segments=40):
    return _organic_ellipse(origin, squash, cx, cy, rx, ry, 1.0, 0.0, height, segments)


def _draw_ice(draw, origin, squash, zone, rng):
    cx, cy = zone["center"]
    rx, ry = zone["radii"]
    is_org = bool(zone.get("organic", False))
    seed = float(zone.get("seed", 1.0))
    amp = float(zone.get("irregularity", 1.0)) if is_org else 0.0
    draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx + 3.0, ry + 2.5, seed, amp),
                 fill="#58625e", outline="#7b8f93")
    draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx, ry, seed, amp),
                 fill="#6a8a94", outline="#a4bcc4")
    draw.polygon(_organic_ellipse(origin, squash, cx - 1.5, cy - 1.0, rx * 0.78, ry * 0.72, seed, amp),
                 fill="#88a6ae")
    for _ in range(7):
        a = rng.uniform(0, math.tau)
        s0 = _organic_scale(a, seed, amp)
        x0, y0 = cx + math.cos(a) * rx * s0 * 0.16, cy + math.sin(a) * ry * s0 * 0.16
        x1, y1 = cx + math.cos(a) * rx * s0 * 0.78, cy + math.sin(a) * ry * s0 * 0.78
        mx, my = (x0 + x1) * 0.5 + rng.uniform(-3, 3), (y0 + y1) * 0.5 + rng.uniform(-2, 2)
        draw.line([_project(origin, squash, x0, y0), _project(origin, squash, mx, my),
                   _project(origin, squash, x1, y1)], fill="#c1d0d1")


def _draw_rough(draw, origin, squash, zone, rng):
    x, y, w, h = zone["rect"]
    draw.polygon(_quad(origin, squash, x - 1.5, y - 1.5, w + 3.0, h + 3.0), fill="#64594a")
    draw.polygon(_quad(origin, squash, x, y, w, h), fill="#594b42", outline="#403833")
    for _ in range(260):
        rx = rng.uniform(x + 1, x + w - 1)
        ry = rng.uniform(y + 1, y + h - 1)
        draw.point(_project(origin, squash, rx, ry),
                   fill=rng.choice(("#4a392a", "#6e563f", "#7a6147", "#524131", "#856a4e")))
    for y_rut in (y + 5, y + 11, y + 16, y + 20):
        if y_rut < y + h - 1:
            draw.line([_project(origin, squash, x + 2, y_rut), _project(origin, squash, x + w - 2, y_rut)], fill="#403630")
            draw.line([_project(origin, squash, x + 2, y_rut + 1), _project(origin, squash, x + w - 2, y_rut + 1)], fill="#786354")
    for hole in zone.get("potholes", []):
        px, py, pr = hole["x"], hole["y"], hole["r"]
        draw.polygon(_ellipse(origin, squash, px, py, pr + 1.0, pr + 1.0), fill="#786354")
        draw.polygon(_ellipse(origin, squash, px, py, pr, pr), fill="#32271e", outline="#4a3a2d")
        draw.polygon(_ellipse(origin, squash, px + 0.8, py + 0.8, pr * 0.68, pr * 0.68), fill="#241c16")


def _draw_crater(draw, origin, squash, zone, rng):
    cx, cy = zone["center"]
    or_ = zone["outer_radius"]
    ir = zone["inner_radius"]
    rim = zone.get("rim_radius", or_ + 2.5)
    draw.polygon(_ellipse(origin, squash, cx, cy, rim, rim), fill="#7a6349", outline="#947858")
    draw.polygon(_ellipse(origin, squash, cx, cy, or_, or_), fill="#453628", outline="#604c38")
    steps = [
        (0.77, 1.5, "#3b2e22", "#574534"),
        (0.54, 3.5, "#31261c", "#4d3d2e"),
        (0.30, 5.8, "#292018", "#403326"),
        (0.10, 7.3, "#221a14", "#362b20"),
    ]
    for frac, depth, shadow_fill, rim_outline in steps:
        r = ir + (or_ - ir) * frac
        draw.polygon(_ellipse(origin, squash, cx, cy, r, r, -depth * 0.35), fill=shadow_fill, outline=rim_outline)
    draw.polygon(_ellipse(origin, squash, cx, cy, ir, ir, -2.8), fill="#1b1510", outline="#30271e")
    for _ in range(110):
        ang = rng.uniform(0, math.tau)
        rad = rng.uniform(2.0, rim - 1.0)
        px, py = cx + math.cos(ang) * rad, cy + math.sin(ang) * rad
        tone = "#63503b" if rad > or_ else ("#31261c" if rad > ir else "#261f18")
        draw.point(_project(origin, squash, px, py), fill=tone)


def _draw_water_bed(draw, origin, squash, zone, rng):
    cx, cy = zone["center"]
    rx, ry = zone["radii"]
    is_org = bool(zone.get("organic", False))
    seed = float(zone.get("seed", 1.0))
    amp = float(zone.get("irregularity", 1.0)) if is_org else 0.0
    style = str(zone.get("water_style", "pond"))

    if style == "puddle":
        # Dark soil around the rainwater puddle.
        draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx + 2.4, ry + 2.0, seed, amp),
                     fill="#5f4b37", outline="#4a3c2d")
        draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx, ry, seed, amp),
                     fill="#2c484b", outline="#3f5d5c")
        draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx * 0.65, ry * 0.65, seed, amp),
                     fill="#20383e")
        for _ in range(18):
            ang = rng.uniform(0, math.tau)
            s = _organic_scale(ang, seed, amp)
            frac = rng.uniform(0.55, 0.96)
            sp = _project(origin, squash, cx + math.cos(ang) * rx * s * frac, cy + math.sin(ang) * ry * s * frac)
            draw.point(sp, fill=rng.choice(("#6c563f", "#455a56")))
        return

    draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx + 4.2, ry + 3.5, seed, amp),
                 fill="#5c594c", outline="#777262")
    draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx + 1.8, ry + 1.5, seed, amp),
                 fill="#4b4c43", outline="#646458")
    draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx, ry, seed, amp),
                 fill="#2f524f", outline="#4b6c5c")
    draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx * 0.80, ry * 0.80, seed, amp),
                 fill="#204248")
    draw.polygon(_organic_ellipse(origin, squash, cx, cy, rx * 0.55, ry * 0.55, seed, amp),
                 fill="#142d38")

    pebble_count = min(140, max(24, int(rx * ry * 0.045)))
    for _ in range(pebble_count):
        ang = rng.uniform(0, math.tau)
        s = _organic_scale(ang, seed, amp)
        frac = rng.uniform(0.50, 0.96)
        px = cx + math.cos(ang) * rx * s * frac
        py = cy + math.sin(ang) * ry * s * frac
        sp = _project(origin, squash, px, py)
        draw.rectangle([sp[0], sp[1], sp[0] + 1, sp[1]], fill=rng.choice(("#4a6656", "#64765e", "#34524c", "#7c8768")))

    rock_count = max(5, int((rx + ry) * 0.14))
    for _ in range(rock_count):
        ang = rng.uniform(0, math.tau)
        s = _organic_scale(ang, seed, amp)
        frac = rng.uniform(0.98, 1.10)
        px = cx + math.cos(ang) * rx * s * frac
        py = cy + math.sin(ang) * ry * s * frac
        sp = _project(origin, squash, px, py)
        rw = rng.choice((2, 3))
        draw.rectangle([sp[0] - 1, sp[1], sp[0] + rw - 1, sp[1] + 1], fill="#4c5448")
        draw.line([(sp[0] - 1, sp[1] - 1), (sp[0] + rw - 2, sp[1] - 1)], fill="#869076")

    reed_count = max(4, int((rx + ry) * 0.10))
    for _ in range(reed_count):
        ang = rng.uniform(0, math.tau)
        s = _organic_scale(ang, seed, amp)
        frac = rng.uniform(1.01, 1.12)
        px = cx + math.cos(ang) * rx * s * frac
        py = cy + math.sin(ang) * ry * s * frac
        sp = _project(origin, squash, px, py)
        for dx, h_reed, col in ((-1, 4, "#4f4a3b"), (0, 5, "#777051"), (2, 3, "#9a8763")):
            draw.line([(sp[0] + dx, sp[1]), (sp[0] + dx + (1 if dx > 0 else 0), sp[1] - h_reed)], fill=col)


ZONE_PAINTERS = {
    "grass": _draw_grass,
    "snow": _draw_snow,
    "slope": _draw_slope,
    "ice": _draw_ice,
    "rough": _draw_rough,
    "crater": _draw_crater,
    "water": _draw_water_bed,
}


def bake_map(manifest_path: str | Path, output_path: str | Path) -> None:
    data = json.loads(Path(manifest_path).read_text(encoding="utf-8"))
    size = tuple(data["canvas_size"])
    origin = tuple(data["map_origin"])
    squash = float(data.get("squash", 0.5))
    ox, oy, ow, oh = data["yard_outer"]
    ix, iy, iw, ih = data["yard_inner"]
    rng = random.Random(64)

    # Dark backdrop outside the playable area.
    image = Image.new("RGB", size, "#232423")
    draw = ImageDraw.Draw(image)
    for y in range(0, size[1], 6):
        for x in range(3 if y % 2 else 0, size[0], 6):
            draw.point((x, y), fill="#2e2c29")

    # Eroded map edge.
    _box(draw, origin, squash, ox, oy, ow, oh, -9, ("#554d42", "#34312d", "#282625", "#73695b"))
    draw.polygon(_quad(origin, squash, ox, oy, ow, oh), fill="#4b453c", outline="#5d5448")
    # Soot and dry soil across the playable area.
    draw.polygon(_quad(origin, squash, ix, iy, iw, ih), fill="#61584c", outline="#4c463e")

    # Broad patches of dusty soil.
    for _ in range(180):
        px = rng.uniform(ix + 12, ix + iw - 12)
        py = rng.uniform(iy + 12, iy + ih - 12)
        pr = rng.uniform(18.0, 48.0)
        draw.polygon(_organic_ellipse(origin, squash, px, py, pr, pr * 0.85, px * 0.05 + py * 0.03, 0.9, 0.0, 20),
                     fill=rng.choice(("#554e44", "#6c6153", "#736655", "#4c4942", "#655c4e")))

    # Scattered grit.
    for _ in range(min(5500, int(iw * ih * 0.014))):
        x = rng.randrange(ix + 2, ix + iw - 2)
        y = rng.randrange(iy + 2, iy + ih - 2)
        draw.point(_project(origin, squash, x, y),
                   fill=rng.choice(("#534c43", "#73695b", "#857865", "#4a453d", "#62594e")))

    for zone in data.get("zones", []):
        if zone.get("type") == "grass":
            _draw_grass(draw, origin, squash, zone, rng)

    # Vehicle staging area.
    draw.polygon(_organic_ellipse(origin, squash, -10.0, 22.0, 62.0, 48.0, 3.1, 0.75, 0.0, 48),
                 fill="#524a3e")
    draw.polygon(_organic_ellipse(origin, squash, -10.0, 22.0, 56.0, 42.0, 3.1, 0.75, 0.0, 48),
                 fill="#786957")
    draw.polygon(_organic_ellipse(origin, squash, -12.0, 20.0, 42.0, 30.0, 4.2, 0.70, 0.0, 40),
                 fill="#817361")

    # Vehicle-width routes into the surrounding terrain.
    _draw_dirt_trail(draw, origin, squash, [(-42, 22), (-105, 18), (-175, 28), (-255, 12)], 16.0, rng, 1.3)
    _draw_dirt_trail(draw, origin, squash, [(-8, -12), (-22, -68), (-5, -135), (25, -195)], 15.0, rng, 2.7)
    _draw_dirt_trail(draw, origin, squash, [(32, 16), (105, 5), (175, -22), (245, -65)], 15.0, rng, 4.1)
    _draw_dirt_trail(draw, origin, squash, [(6, 48), (18, 102), (5, 162), (-35, 215)], 15.5, rng, 5.5)

    # Dust and gravel across the clearing.
    for _ in range(95):
        ang = rng.uniform(0, math.tau)
        rad = math.sqrt(rng.random())
        px = -10.0 + math.cos(ang) * 52.0 * rad
        py = 22.0 + math.sin(ang) * 38.0 * rad
        draw.point(_project(origin, squash, px, py),
                   fill=rng.choice(("#a49176", "#605246", "#8b775f", "#5b4c3f")))
    for gx, gy in ((-48, 24), (-37, 45), (-4, 16), (30, 32), (11, 53)):
        x, y = _project(origin, squash, gx, gy)
        _draw_ground_crack(draw, x, y, rng.randrange(8, 15), rng)

    # Sparse dry sprigs off the roads.
    for _ in range(140):
        gx = rng.uniform(ix + 10, ix + iw - 10)
        gy = rng.uniform(iy + 10, iy + ih - 10)
        if abs(gx + 10) < 62 and abs(gy - 22) < 48:
            continue
        p = _project(origin, squash, gx, gy)
        draw.line([(p[0], p[1]), (p[0] - 1, p[1] - 2)], fill="#51473a")
        draw.line([(p[0], p[1]), (p[0] + 1, p[1] - 2)], fill="#877356")

    # Paint biome zones in declared order.
    for zone in data.get("zones", []):
        painter = ZONE_PAINTERS.get(zone.get("type", ""))
        if painter is not None and painter is not _draw_grass:
            painter(draw, origin, squash, zone, rng)

    # Drop shadows and rubble at the base of cover.
    for obs in data.get("obstacles", []):
        cx, cy = obs["center"]
        if obs.get("type") == "wall_segment":
            segs = int(obs.get("segments", 3))
            axis = obs.get("axis", "x")
            w = 14.0 * segs if axis == "x" else 10.0
            h = 10.0 if axis == "x" else 14.0 * segs
        else:
            w, h = obs.get("size", [22, 14])
        draw.polygon(_quad(origin, squash, cx - w * 0.5 + 3, cy - h * 0.5 + 3, w, h), fill="#433c34")
        for _ in range(max(8, int(w * h / 18))):
            x = rng.uniform(cx - w / 2 - 4, cx + w / 2 + 5)
            y = rng.uniform(cy + h / 2 + 1, cy + h / 2 + 8)
            sx, sy = _project(origin, squash, x, y)
            draw.point((sx, sy), fill=rng.choice(("#4b433b", "#62574b", "#94836f")))

    image.save(output_path)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: python3 tools/terrain_baker.py <map.terrain.json> <output.png>")
    bake_map(sys.argv[1], sys.argv[2])
