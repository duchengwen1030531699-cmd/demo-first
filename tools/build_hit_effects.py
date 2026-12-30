"""Generate crisp 3D-spherical isometric pixel-art hit & destruction explosions.

Replaces the side-view ground-clamped PixelFX bursts (which had a flat bottom
cut and a floating scorch bar on small-explosion) with full 360-degree 3D
volumetric fireball and billowing smoke clouds projected at squash=0.5.

Outputs:
  assets/pixelfx/armor-impact.{png,json}      (43 frames, 160x160, 24 FPS)
  assets/pixelfx/small-explosion.{png,json}   (98 frames, 220x220, 24 FPS)
"""

from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "assets" / "pixelfx"
SQUASH = 0.5
PIXEL_STEP = 2  # Crisp 2px pixel blocks inside each frame

BAYER_4X4 = (
    np.array(
        [
            [0, 8, 2, 10],
            [12, 4, 14, 6],
            [3, 11, 1, 9],
            [15, 7, 13, 5],
        ],
        dtype=np.float32,
    )
    / 16.0
    - 0.5
)

FIRE_RAMP = np.array(
    [
        [98, 28, 22],
        [168, 48, 24],
        [222, 92, 30],
        [248, 152, 46],
        [255, 212, 92],
        [255, 244, 192],
        [255, 255, 244],
    ],
    dtype=np.uint8,
)

SMOKE_RAMP = np.array(
    [
        [34, 35, 40],
        [52, 54, 60],
        [78, 80, 84],
        [110, 112, 112],
        [146, 148, 142],
        [182, 184, 174],
    ],
    dtype=np.uint8,
)

WARM_SMOKE_RAMP = np.array(
    [
        [44, 34, 34],
        [76, 48, 38],
        [124, 68, 38],
        [170, 98, 48],
        [206, 142, 74],
        [236, 196, 120],
    ],
    dtype=np.uint8,
)


def _clamp01(x: float) -> float:
    return 0.0 if x < 0.0 else (1.0 if x > 1.0 else x)


def _smoothstep(a: float, b: float, x: float) -> float:
    t = _clamp01((x - a) / max(1e-6, b - a))
    return t * t * (3.0 - 2.0 * t)


def _project(pos: np.ndarray, pivot: tuple[float, float]) -> tuple[float, float]:
    return (
        pivot[0] + float(pos[0]),
        pivot[1] + float(pos[1]) * SQUASH - float(pos[2]),
    )


def _stamp_puff(
    canvas: np.ndarray,
    cx: float,
    cy: float,
    radius: float,
    ramp: np.ndarray,
    heat_bias: float,
    alpha: float,
    phase: float,
    fire_core: tuple[float, float],
    max_core_dist: float,
    is_fire: bool,
) -> None:
    """Stamp an organic, wavy-edged pixel puff shaded from explosion center."""
    if radius < 1.0 or alpha <= 0.06:
        return
    h, w, _ = canvas.shape
    pad = int(math.ceil(radius * 1.45)) + 2
    x0 = max(0, int(math.floor(cx - pad)))
    x1 = min(w, int(math.ceil(cx + pad)))
    y0 = max(0, int(math.floor(cy - pad)))
    y1 = min(h, int(math.ceil(cy + pad)))
    if x1 <= x0 or y1 <= y0:
        return

    yy, xx = np.mgrid[y0:y1, x0:x1]
    dx = (xx + 0.5 - cx) / radius
    dy = (yy + 0.5 - cy) / radius
    r = np.sqrt(dx * dx + dy * dy)
    ang = np.arctan2(dy, dx)

    # Multi-frequency angular wobble breaks circular "plastic sphere" silhouette
    wobble = (
        0.16 * np.sin(ang * 3.0 + phase)
        + 0.11 * np.sin(ang * 5.0 - phase * 1.7)
        + 0.07 * np.cos(ang * 7.0 + phase * 2.3)
    )
    dither = BAYER_4X4[yy % 4, xx % 4]
    edge = r - wobble
    edge_mask = edge <= (0.98 + dither * 0.18)
    if alpha < 0.98:
        edge_mask &= (dither + 0.5) < alpha
    if not np.any(edge_mask):
        return

    # Unified global explosion illumination + gentle top-left key light
    gx = (xx + 0.5 - fire_core[0]) / max(1.0, max_core_dist)
    gy = (yy + 0.5 - fire_core[1]) / max(1.0, max_core_dist)
    core_prox = np.clip(1.0 - np.sqrt(gx * gx + gy * gy), 0.0, 1.0)
    key = np.clip(-0.45 * dx - 0.52 * dy + 0.45, 0.0, 1.0)

    if is_fire:
        # Bright inside the blast, rich orange-crimson on outer rims
        shade = core_prox * 0.68 + (1.0 - np.clip(edge, 0.0, 1.0)) * 0.34 + heat_bias * 0.36 - 0.14
    else:
        # Billowing smoke: lit slightly from top-left and faintly warm toward center
        shade = key * 0.56 + core_prox * heat_bias * 0.55 + (1.0 - np.clip(edge, 0.0, 1.0)) * 0.18

    shade = np.clip(shade + dither * 0.22, 0.0, 1.0)
    idx = np.clip((shade * (len(ramp) - 1)).astype(np.int32), 0, len(ramp) - 1)
    rgb = ramp[idx]

    dst = canvas[y0:y1, x0:x1]
    dst[..., :3][edge_mask] = rgb[edge_mask]
    dst[..., 3][edge_mask] = 255


def _stamp_line(
    canvas: np.ndarray,
    x0: float,
    y0: float,
    x1: float,
    y1: float,
    color: tuple[int, int, int],
    width: int = 1,
) -> None:
    h, w, _ = canvas.shape
    steps = max(2, int(max(abs(x1 - x0), abs(y1 - y0)) * 1.5))
    ts = np.linspace(0.0, 1.0, steps)
    xs = np.round(x0 + (x1 - x0) * ts).astype(np.int32)
    ys = np.round(y0 + (y1 - y0) * ts).astype(np.int32)
    for ox in range(width):
        for oy in range(width):
            px = xs + ox
            py = ys + oy
            ok = (px >= 0) & (px < w) & (py >= 0) & (py < h)
            canvas[py[ok], px[ok], :3] = color
            canvas[py[ok], px[ok], 3] = 255


def _stamp_pixel(canvas: np.ndarray, x: float, y: float, color: tuple[int, int, int], size: int = 1) -> None:
    h, w, _ = canvas.shape
    px = int(round(x))
    py = int(round(y))
    for ox in range(size):
        for oy in range(size):
            if 0 <= px + ox < w and 0 <= py + oy < h:
                canvas[py + oy, px + ox, :3] = color
                canvas[py + oy, px + ox, 3] = 255


def _random_unit_sphere(rng: np.random.Generator) -> np.ndarray:
    while True:
        v = rng.normal(0.0, 1.0, size=3)
        n = float(np.linalg.norm(v))
        if n > 1e-4:
            return v / n


def _build_sheet(
    name: str,
    frame_w: int,
    frame_h: int,
    pivot: tuple[int, int],
    num_frames: int,
    fps: int,
    columns: int,
    seed: int,
    large: bool,
) -> None:
    rng = np.random.default_rng(seed)
    low_w = frame_w // PIXEL_STEP
    low_h = frame_h // PIXEL_STEP
    low_pivot = (pivot[0] / PIXEL_STEP, pivot[1] / PIXEL_STEP)
    duration_ms = round(1000.0 / fps)
    total_time = num_frames / float(fps)

    # Full 3D spherical burst lobes (NO floor clamp -> rounded billowing silhouette)
    num_lobes = 40 if large else 26
    lobes = []
    for i in range(num_lobes):
        direction = _random_unit_sphere(rng)
        if i < 6:
            direction *= rng.uniform(0.08, 0.42)
        speed = rng.uniform(22.0, 58.0) if large else rng.uniform(16.0, 42.0)
        delay = rng.uniform(0.0, 0.14 if large else 0.08)
        if large and i >= num_lobes - 8:
            # Secondary flare bursts inside the wreck
            delay = rng.uniform(0.24, 0.42)
        base_r = rng.uniform(4.2, 8.2) if large else rng.uniform(3.2, 6.4)
        max_r = base_r * rng.uniform(1.65, 2.50)
        life = rng.uniform(1.55, 3.25) if large else rng.uniform(0.75, 1.48)
        buoyancy = rng.uniform(5.0, 14.0) if large else rng.uniform(3.5, 9.5)
        smoke_at = rng.uniform(0.18, 0.38)
        lobes.append(
            {
                "dir": direction,
                "speed": speed,
                "delay": delay,
                "base_r": base_r,
                "max_r": max_r,
                "life": life,
                "buoyancy": buoyancy,
                "smoke_at": smoke_at,
                "drag": rng.uniform(1.85, 2.95),
                "phase": float(rng.uniform(0.0, math.tau)),
                "spin": float(rng.uniform(-1.6, 1.6)),
            }
        )

    # Loose outer smoke wisps for airy, hand-drawn breakup silhouette
    num_wisps = 18 if large else 12
    for _ in range(num_wisps):
        direction = _random_unit_sphere(rng)
        lobes.append(
            {
                "dir": direction,
                "speed": rng.uniform(36.0, 72.0) if large else rng.uniform(26.0, 54.0),
                "delay": rng.uniform(0.05, 0.28),
                "base_r": rng.uniform(2.0, 3.8) if large else rng.uniform(1.6, 3.0),
                "max_r": rng.uniform(4.2, 6.8) if large else rng.uniform(3.2, 5.4),
                "life": rng.uniform(0.95, 2.2) if large else rng.uniform(0.55, 1.15),
                "buoyancy": rng.uniform(7.0, 16.0),
                "smoke_at": 0.14,
                "drag": rng.uniform(2.0, 3.1),
                "phase": float(rng.uniform(0.0, math.tau)),
                "spin": float(rng.uniform(-2.6, 2.6)),
            }
        )

    # High-velocity sparks / spall streaks rendered cleanly above the smoke cloud
    num_sparks = 34 if large else 22
    sparks = []
    for _ in range(num_sparks):
        direction = _random_unit_sphere(rng)
        speed = rng.uniform(62.0, 128.0) if large else rng.uniform(48.0, 98.0)
        delay = rng.uniform(0.0, 0.09)
        life = rng.uniform(0.45, 1.10) if large else rng.uniform(0.28, 0.62)
        sparks.append(
            {
                "dir": direction,
                "speed": speed,
                "delay": delay,
                "life": life,
                "gravity": rng.uniform(42.0, 72.0),
                "is_ember": bool(rng.random() < 0.38),
            }
        )

    rows = math.ceil(num_frames / columns)
    sheet = Image.new("RGBA", (columns * frame_w, rows * frame_h), (0, 0, 0, 0))
    frames_meta = []
    max_core_dist = 24.0 if large else 16.0

    for fi in range(num_frames):
        t = fi / float(fps)
        low = np.zeros((low_h, low_w, 4), dtype=np.uint8)

        if fi < num_frames - 2:
            # 1) Compute and depth-sort 3D fireball/smoke puffs
            active = []
            for lb in lobes:
                age = t - lb["delay"]
                if age < 0.0 or age >= lb["life"]:
                    continue
                u = age / lb["life"]
                drag = lb["drag"]
                dist = (lb["speed"] / drag) * (1.0 - math.exp(-drag * age))
                pos = lb["dir"] * dist
                pos[2] += lb["buoyancy"] * (age ** 1.32) * 0.52

                grow = _smoothstep(0.0, 0.22, u)
                shrink = 1.0 - _smoothstep(0.58, 1.0, u)
                r = (lb["base_r"] * 0.65 + (lb["max_r"] - lb["base_r"] * 0.65) * grow) * shrink
                alpha = 1.0 - _smoothstep(0.54, 1.0, u)
                if r < 1.0 or alpha < 0.08:
                    continue

                if u < lb["smoke_at"]:
                    heat = 1.0 - u / lb["smoke_at"]
                    ramp = FIRE_RAMP
                    heat_bias = 0.20 + heat * 0.90
                    is_fire = True
                elif u < lb["smoke_at"] + 0.16:
                    mix = (u - lb["smoke_at"]) / 0.16
                    ramp = WARM_SMOKE_RAMP if mix < 0.6 else SMOKE_RAMP
                    heat_bias = 0.75 * (1.0 - mix) + 0.15
                    is_fire = False
                else:
                    su = (u - lb["smoke_at"] - 0.16) / max(1e-4, 1.0 - lb["smoke_at"] - 0.16)
                    ramp = SMOKE_RAMP
                    heat_bias = 0.24 * (1.0 - su)
                    is_fire = False

                depth = float(pos[1]) - float(pos[2]) * 0.25 + (0.0 if not is_fire else 6.0)
                active.append((depth, pos, r, ramp, heat_bias, alpha, lb["phase"] + age * lb["spin"], is_fire))

            active.sort(key=lambda item: item[0])
            for _, pos, r, ramp, heat_bias, alpha, phase, is_fire in active:
                sx, sy = _project(pos, low_pivot)
                _stamp_puff(
                    low,
                    sx,
                    sy,
                    r,
                    ramp,
                    heat_bias,
                    alpha,
                    phase,
                    low_pivot,
                    max_core_dist,
                    is_fire,
                )

            # 3) Intense initial core flash & starburst spikes
            flash_dur = 0.26 if large else 0.16
            if t < flash_dur:
                fu = t / flash_dur
                core_r = (13.5 if large else 9.8) * (1.0 - fu * 0.48)
                _stamp_puff(
                    low,
                    low_pivot[0],
                    low_pivot[1],
                    core_r,
                    FIRE_RAMP,
                    1.0,
                    1.0 - fu * 0.55,
                    t * 8.0,
                    low_pivot,
                    max_core_dist,
                    True,
                )
                if fu < 0.68:
                    spike_len = (23.0 if large else 16.5) * (0.65 + fu * 0.55)
                    for ang_deg in (0, 45, 90, 135, 180, 225, 270, 315):
                        rad = math.radians(ang_deg + 14.0)
                        ex = low_pivot[0] + math.cos(rad) * spike_len
                        ey = low_pivot[1] + math.sin(rad) * spike_len * (0.76 if ang_deg % 90 else 0.90)
                        _stamp_line(
                            low,
                            low_pivot[0],
                            low_pivot[1],
                            ex,
                            ey,
                            (255, 248, 212) if fu < 0.35 else (255, 184, 78),
                            width=1,
                        )

            # 4) High-energy sparks & embers drawn on top so they read sharply
            for sp in sparks:
                age = t - sp["delay"]
                if age < 0.0 or age >= sp["life"]:
                    continue
                u = age / sp["life"]
                drag = 2.0
                dist = (sp["speed"] / drag) * (1.0 - math.exp(-drag * age))
                pos = sp["dir"] * dist
                pos[2] -= 0.5 * sp["gravity"] * age * age * 0.34
                prev_age = max(0.0, age - 0.05)
                prev_dist = (sp["speed"] / drag) * (1.0 - math.exp(-drag * prev_age))
                prev_pos = sp["dir"] * prev_dist
                prev_pos[2] -= 0.5 * sp["gravity"] * prev_age * prev_age * 0.34
                x0, y0 = _project(prev_pos, low_pivot)
                x1, y1 = _project(pos, low_pivot)
                if sp["is_ember"] and u > 0.32:
                    col = (248, 128, 44) if u < 0.68 else (178, 56, 28)
                    _stamp_pixel(low, x1, y1, col, size=1)
                else:
                    col = (255, 248, 198) if u < 0.42 else (255, 174, 64)
                    _stamp_line(low, x0, y0, x1, y1, col, width=1)

            if t > total_time - 0.16:
                tail = _clamp01((total_time - t) / 0.16)
                yy, xx = np.mgrid[0:low_h, 0:low_w]
                low[..., 3] = np.where((BAYER_4X4[yy % 4, xx % 4] + 0.5) < tail, low[..., 3], 0)

        frame_img = Image.fromarray(low, mode="RGBA").resize((frame_w, frame_h), Image.Resampling.NEAREST)
        col_i = fi % columns
        row_i = fi // columns
        fx = col_i * frame_w
        fy = row_i * frame_h
        sheet.paste(frame_img, (fx, fy))

        frames_meta.append(
            {
                "filename": f"{name} {fi}",
                "frame": {"x": fx, "y": fy, "w": frame_w, "h": frame_h},
                "rotated": False,
                "trimmed": False,
                "spriteSourceSize": {"x": 0, "y": 0, "w": frame_w, "h": frame_h},
                "sourceSize": {"w": frame_w, "h": frame_h},
                "duration": duration_ms,
            }
        )

    png_path = OUT_DIR / f"{name}.png"
    json_path = OUT_DIR / f"{name}.json"
    sheet.save(png_path)
    meta = {
        "frames": frames_meta,
        "meta": {
            "app": "Switchyard build_hit_effects.py",
            "image": f"{name}.png",
            "size": {"w": sheet.width, "h": sheet.height},
            "pixelfx": {
                "id": f"explosions/{name}",
                "name": "Explosion",
                "fps": fps,
                "loop": False,
                "frames": num_frames,
                "frameSize": [frame_w, frame_h],
                "pivot": [pivot[0], pivot[1]],
                "columns": columns,
            },
        },
    }
    json_path.write_text(json.dumps(meta, indent=1) + "\n", encoding="utf-8")
    print(f"Wrote {png_path.name} ({sheet.width}x{sheet.height}, {num_frames} frames)")


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    _build_sheet(
        name="armor-impact",
        frame_w=160,
        frame_h=160,
        pivot=(80, 88),
        num_frames=43,
        fps=24,
        columns=7,
        seed=20261230,
        large=False,
    )
    _build_sheet(
        name="small-explosion",
        frame_w=220,
        frame_h=220,
        pivot=(110, 122),
        num_frames=98,
        fps=24,
        columns=10,
        seed=20261231,
        large=True,
    )


if __name__ == "__main__":
    main()
