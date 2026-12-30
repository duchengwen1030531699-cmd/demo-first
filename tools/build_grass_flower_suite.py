"""Build 4 anti-shimmer animated grass & flower packs in `PixelPlayTree` format.

Key anti-shimmer engineering for exact 2:1 integer scaling (`0.50x` in 384x216 world):
  - Native canvas `64x44` (`pivot=[32, 39]`) maps cleanly to `32x22` on screen.
  - Thick, sturdy tapered grass blades (`2.0-2.6px` base -> `1.6px` upper body,
    zero vanishing 1px hairlines that blink out when downscaled).
  - Cross-frame `0.6px` hysteresis snapping on per-blade tip deflection.
  - Soft, cohesive 5x5 / 6x6 flower heads without harsh `#ffffff` 1px sparkle dots.
  - Gentle calm breeze amplitudes so meadows sway soothingly instead of flickering.
"""
from __future__ import annotations

import json
import math
import random
from dataclasses import dataclass
from pathlib import Path
from PIL import Image, ImageDraw

OUT_BASE = Path(__file__).resolve().parents[1] / "assets" / "vegetation" / "pixel_play"


def _hex(c: str) -> tuple[int, int, int, int]:
    c = c.lstrip("#")
    return (int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16), 255)


@dataclass
class Blade:
    x0: float
    y0: float
    height: float
    base_lean: float
    half_w_bot: float
    layer: int
    colors: tuple[str, str, str]
    stiff: float
    phase: float
    topping: str = ""


def _raw_wind_offset(t_norm: float, blade: Blade, mode: str) -> tuple[float, float]:
    if mode == "idle":
        return 0.0, 0.0
    ang = t_norm * math.tau + blade.phase
    if mode == "breeze":
        # Soothing, slow rolling meadow wave (gentle deflection eliminates flicker).
        wave = 0.65 * math.sin(ang) + 0.35 * math.cos(ang * 2.0 - 0.5)
        dx = (1.2 + 1.8 * wave) * blade.stiff
        dy = abs(dx) * 0.10
        return dx, dy
    if mode == "wind":
        wave = 0.60 * math.sin(ang) + 0.40 * math.sin(ang * 2.0 - 0.4)
        dx = (5.8 + 2.8 * wave) * blade.stiff
        dy = min(blade.height * 0.25, abs(dx) * 0.18)
        return dx, dy
    if mode == "shake":
        env = math.exp(-t_norm * 4.2) * (1.0 - t_norm)
        dx = math.sin(t_norm * math.tau * 3.0 + blade.phase * 0.25) * 6.5 * env * blade.stiff
        dy = abs(dx) * 0.14
        return dx, dy
    return 0.0, 0.0


def _hysteresis_offsets(blades: list[Blade], count: int, mode: str) -> list[list[tuple[float, float]]]:
    """Precompute per-frame blade offsets with 0.6px hysteresis snapping."""
    held = [(0.0, 0.0) for _ in blades]
    frames: list[list[tuple[float, float]]] = []
    for i in range(count):
        t = i / count if mode != "shake" else i / max(1, count - 1)
        frame_offs: list[tuple[float, float]] = []
        for bi, b in enumerate(blades):
            rx, ry = _raw_wind_offset(t, b, mode)
            hx, hy = held[bi]
            if abs(rx - hx) > 0.6:
                hx = float(round(rx))
            if abs(ry - hy) > 0.6:
                hy = float(round(ry))
            held[bi] = (hx, hy)
            frame_offs.append((hx, hy))
        frames.append(frame_offs)
    return frames


def _draw_blade(img: Image.Image, blade: Blade, dx: float, dy: float) -> None:
    px = img.load()
    w, h = img.size
    c_root, c_mid, c_tip = _hex(blade.colors[0]), _hex(blade.colors[1]), _hex(blade.colors[2])

    x0, y0 = blade.x0, blade.y0
    x2 = x0 + blade.base_lean + dx
    y2 = y0 - blade.height + dy
    x1 = x0 + (blade.base_lean + dx) * 0.35
    y1 = y0 - blade.height * 0.55 + dy * 0.25

    steps = max(14, int(blade.height * 2.0))
    for s in range(steps + 1):
        u = s / steps
        inv = 1.0 - u
        bx = inv * inv * x0 + 2.0 * inv * u * x1 + u * u * x2
        by = inv * inv * y0 + 2.0 * inv * u * y1 + u * u * y2
        # Keep blade body sturdy (>= 0.8px half-width -> 2px thick) so 0.5x scale never drops pixels!
        hw = max(0.85 if u < 0.82 else 0.55, blade.half_w_bot * (1.0 - u * 0.45))
        col = c_root if u < 0.26 else (c_mid if u < 0.68 else c_tip)
        span = int(round(hw))
        for ox in range(-span, span + 1):
            ix, iy = int(round(bx + ox)), int(round(by))
            if 0 <= ix < w and 0 <= iy < h:
                px[ix, iy] = col

        # Sturdy fern leaflets (2px thick so zero blinking at 0.5x scale).
        if blade.topping == "fern" and 0.22 <= u <= 0.88 and (s % 5 == 0):
            f_len = max(2.0, (1.0 - abs(u - 0.52) * 1.25) * 4.6)
            lc = c_tip if u > 0.52 else c_mid
            for k in range(-int(f_len), int(f_len) + 1):
                ix, iy = int(round(bx + k)), int(round(by))
                if 0 <= ix < w and 0 <= iy < h:
                    px[ix, iy] = lc if abs(k) < f_len - 0.5 else c_root
                    if iy + 1 < h and abs(k) < f_len - 1.0:
                        px[ix, iy + 1] = c_mid

    tx, ty = int(round(x2)), int(round(y2))
    if blade.topping == "seed":
        for ox, oy, hc in (
            (0, 0, "#d2b55c"), (1, 0, "#e8d27c"), (-1, -1, "#c7a44c"),
            (0, -1, "#e8d27c"), (1, -1, "#f2e19c"), (0, -2, "#f2e19c"),
            (1, -2, "#d2b55c"),
        ):
            if 0 <= tx + ox < w and 0 <= ty + oy < h:
                px[tx + ox, ty + oy] = _hex(hc)
    elif blade.topping == "clover":
        for ox, oy, hc in (
            (-1, 0, "#bdd9c7"), (0, 0, "#d7ebdf"), (1, 0, "#bdd9c7"),
            (-1, -1, "#d7ebdf"), (0, -1, "#ebf5ee"), (1, -1, "#d7ebdf"),
        ):
            if 0 <= tx + ox < w and 0 <= ty + oy < h:
                px[tx + ox, ty + oy] = _hex(hc)
    elif blade.topping in ("blue_flower", "gold_flower", "red_flower", "daisy"):
        # Harmonious, non-flashing soft-highlight flower palettes (no harsh #ffffff sparkle!).
        pal = {
            "blue_flower": ("#4c82b8", "#74addb", "#a9d0ed", "#e3c562"),
            "gold_flower": ("#bd8c2a", "#dfb348", "#f0d47a", "#784624"),
            "red_flower": ("#a83d33", "#cf6153", "#e89280", "#e6c862"),
            "daisy": ("#adb8b2", "#d2dbd5", "#e8ede4", "#ddb242"),
        }[blade.topping]
        p_dark, p_mid, p_hi, p_ctr = _hex(pal[0]), _hex(pal[1]), _hex(pal[2]), _hex(pal[3])
        for ox, oy, col in (
            (-2, -1, p_hi), (-2, 0, p_mid), (-2, 1, p_dark),
            (2, -1, p_mid), (2, 0, p_mid), (2, 1, p_dark),
            (-1, -2, p_hi), (0, -2, p_hi), (1, -2, p_mid),
            (-1, 2, p_mid), (0, 2, p_dark), (1, 2, p_dark),
            (-1, -1, p_hi), (1, -1, p_mid), (-1, 1, p_mid), (1, 1, p_dark),
            (0, -1, p_hi), (-1, 0, p_mid), (1, 0, p_dark), (0, 1, p_dark),
            (0, 0, p_ctr), (1, 0, p_ctr),
        ):
            if 0 <= tx + ox < w and 0 <= ty + oy < h:
                px[tx + ox, ty + oy] = col
    elif blade.topping == "lavender":
        for k in range(8):
            sy = ty - k
            col_a = _hex("#6347a3") if k < 3 else _hex("#7e5ec7")
            col_b = _hex("#8c6fd4") if k < 5 else _hex("#b59ee8")
            hw_l = 1 if k < 6 else 0
            for ox in range(-hw_l, hw_l + 1):
                if 0 <= tx + ox < w and 0 <= sy < h:
                    px[tx + ox, sy] = col_b if ox <= 0 else col_a


def _render_plant_frame(size: tuple[int, int], blades: list[Blade], offs: list[tuple[float, float]]) -> Image.Image:
    img = Image.new("RGBA", size)
    for b, (dx, dy) in zip(blades, offs):
        _draw_blade(img, b, dx, dy)
    return img


def _render_sheet(size: tuple[int, int], cols: int, rows: int, count: int, frame_fn) -> Image.Image:
    fw, fh = size
    sheet = Image.new("RGBA", (fw * cols, fh * rows))
    for i in range(count):
        sheet.paste(frame_fn(i), ((i % cols) * fw, (i // cols) * fh))
    return sheet


def _render_ground(size: tuple[int, int], pivot: tuple[int, int], rx: int) -> Image.Image:
    img = Image.new("RGBA", size)
    d = ImageDraw.Draw(img)
    px, py = pivot
    d.ellipse((px - rx, py - 3, px + rx, py + 4), fill=(26, 40, 24, 110))
    return img


def _render_particles(size: tuple[int, int], pivot: tuple[int, int], count: int, colors: list[str],
                      seed: int, burst: bool) -> Image.Image:
    rng = random.Random(seed)
    w, h = size
    n_p = 10 if burst else 4
    particles = [
        {
            "t0": rng.uniform(0.0, 0.25 if burst else 1.0),
            "x0": pivot[0] + rng.uniform(-16.0, 16.0),
            "y0": pivot[1] - rng.uniform(10.0, 24.0),
            "vx": rng.uniform(14.0, 26.0) if burst else rng.uniform(12.0, 20.0),
            "vy": rng.uniform(-16.0, -6.0) if burst else rng.uniform(-4.0, 5.0),
            "sw": rng.uniform(2.5, 5.5),
            "ph": rng.uniform(0.0, math.tau),
            "col": _hex(rng.choice(colors)),
        }
        for _ in range(n_p)
    ]

    def draw_frame(i: int) -> Image.Image:
        img = Image.new("RGBA", size)
        px = img.load()
        t = i / count
        for p in particles:
            if burst:
                age = t - p["t0"]
                if age < 0.0 or age > 0.78:
                    continue
                u = age / 0.78
                x = p["x0"] + p["vx"] * u + math.sin(u * math.tau * 1.5 + p["ph"]) * p["sw"]
                y = p["y0"] + p["vy"] * u + 30.0 * u * u
            else:
                u = (t + p["t0"]) % 1.0
                x = (p["x0"] - 10.0 + u * 36.0) + math.sin(u * math.tau * 1.5 + p["ph"]) * p["sw"] * 0.5
                y = p["y0"] + math.cos(u * math.tau + p["ph"]) * 3.5
            if y >= pivot[1]:
                y = pivot[1] - 2
            ix, iy = int(round(x)), int(round(y))
            # Sturdy 2x2 mote so zero flickering at 0.5x integer scale.
            for oy in (0, 1):
                for ox in (0, 1):
                    if 0 <= ix + ox < w and 0 <= iy + oy < h:
                        px[ix + ox, iy + oy] = p["col"]
        return img

    return _render_sheet(size, 12, 4, count, draw_frame)


def _export_pack(name: str, blades: list[Blade], particle_colors: list[str], shadow_rx: int, seed: int) -> None:
    size, pivot = (64, 44), (32, 39)
    out_dir = OUT_BASE / name
    out_dir.mkdir(parents=True, exist_ok=True)
    bs = sorted(blades, key=lambda b: (b.layer, b.y0))

    idle_offs = _hysteresis_offsets(bs, 1, "idle")[0]
    breeze_offs = _hysteresis_offsets(bs, 36, "breeze")
    wind_offs = _hysteresis_offsets(bs, 32, "wind")
    shake_offs = _hysteresis_offsets(bs, 16, "shake")

    _render_ground(size, pivot, shadow_rx).save(out_dir / f"{name}_ground.png")
    _render_plant_frame(size, bs, idle_offs).save(out_dir / f"{name}_idle.png")
    _render_sheet(size, 12, 3, 36, lambda i: _render_plant_frame(size, bs, breeze_offs[i])).save(out_dir / f"{name}_breeze.png")
    _render_sheet(size, 8, 4, 32, lambda i: _render_plant_frame(size, bs, wind_offs[i])).save(out_dir / f"{name}_wind.png")
    _render_sheet(size, 8, 2, 16, lambda i: _render_plant_frame(size, bs, shake_offs[i])).save(out_dir / f"{name}_shake.png")
    _render_particles(size, pivot, 48, particle_colors, seed + 11, False).save(out_dir / f"{name}_drift.png")
    _render_particles(size, pivot, 48, particle_colors, seed + 29, True).save(out_dir / f"{name}_fall.png")

    manifest = {
        "name": name,
        "source_plant": "procedural_suite_2x1",
        "preset": "bush_hex_anti_shimmer",
        "fps": 12,
        "frame": {"width": size[0], "height": size[1]},
        "pivot": {"x": pivot[0], "y": pivot[1]},
        "ground": f"{name}_ground.png",
        "plant": {
            "idle": {"files": [f"{name}_idle.png"], "frames": 1, "columns": 1, "rows": 1, "loop": True},
            "breeze": {"files": [f"{name}_breeze.png"], "frames": 36, "columns": 12, "rows": 3, "loop": True},
            "wind": {"files": [f"{name}_wind.png"], "frames": 32, "columns": 8, "rows": 4, "loop": True},
            "shake": {"files": [f"{name}_shake.png"], "frames": 16, "columns": 8, "rows": 2, "loop": False},
        },
        "leaves": {
            "drift": {"files": [f"{name}_drift.png"], "frames": 48, "columns": 12, "rows": 4, "loop": True},
            "fall": {"files": [f"{name}_fall.png"], "frames": 48, "columns": 12, "rows": 4, "loop": False},
        },
    }
    (out_dir / f"{name}.pptree.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"Built anti-shimmer {name}: {size[0]}x{size[1]}, blades={len(bs)}")


def build_grass_meadow():
    rng = random.Random(101)
    pivot = (32, 39)
    back_c = ("#2b4426", "#3b5930", "#4f7036")
    mid_c = ("#36532c", "#587837", "#769440")
    lit_c = ("#466430", "#7e9c44", "#b8cc60")
    blades = []
    for i in range(16):
        ox = rng.uniform(-16.0, 16.0)
        layer = 0 if i < 5 else (1 if i < 11 else 2)
        top = "seed" if (layer == 2 and i in (12, 14)) else ""
        blades.append(Blade(
            x0=pivot[0] + ox, y0=pivot[1] + rng.uniform(-1.5, 1.5),
            height=rng.uniform(13.0, 22.0) + (3.0 if top else 0.0),
            base_lean=ox * 0.40 + rng.uniform(-2.0, 2.0),
            half_w_bot=rng.uniform(1.0, 1.35), layer=layer,
            colors=(back_c, mid_c, lit_c)[layer],
            stiff=rng.uniform(0.80, 1.15), phase=ox * 0.06, topping=top,
        ))
    _export_pack("grass_meadow_01", blades, ["#b8cc60", "#e8d27c"], 20, 101)


def build_grass_clover():
    rng = random.Random(202)
    pivot = (32, 39)
    back_c = ("#1a3327", "#284c3a", "#38694e")
    mid_c = ("#224232", "#386b4e", "#528c61")
    lit_c = ("#2e5440", "#5a9668", "#88bf88")
    blades = []
    for i in range(12):
        ox = rng.uniform(-15.0, 15.0)
        layer = 0 if i < 4 else (1 if i < 8 else 2)
        top = "fern" if i in (4, 7, 10) else ("clover" if i in (9, 11) else "")
        blades.append(Blade(
            x0=pivot[0] + ox, y0=pivot[1] + rng.uniform(-1.5, 1.5),
            height=rng.uniform(15.0, 22.0) if top == "fern" else rng.uniform(11.0, 17.0),
            base_lean=ox * 0.48 + rng.uniform(-2.0, 2.0),
            half_w_bot=rng.uniform(0.95, 1.25), layer=layer,
            colors=(back_c, mid_c, lit_c)[layer],
            stiff=rng.uniform(0.80, 1.15), phase=ox * 0.06, topping=top,
        ))
    _export_pack("grass_clover_01", blades, ["#88bf88", "#d7ebdf"], 19, 202)


def build_flower_wild():
    rng = random.Random(303)
    pivot = (32, 39)
    back_c = ("#2b4426", "#3b5930", "#4f7036")
    mid_c = ("#36532c", "#587837", "#769440")
    lit_c = ("#466430", "#7e9c44", "#a5ba52")
    blades = []
    for i in range(11):
        ox = rng.uniform(-16.0, 16.0)
        layer = 0 if i < 4 else 1
        blades.append(Blade(
            x0=pivot[0] + ox, y0=pivot[1] + rng.uniform(-1.5, 1.5),
            height=rng.uniform(10.0, 17.0), base_lean=ox * 0.42,
            half_w_bot=rng.uniform(1.0, 1.3), layer=layer,
            colors=back_c if layer == 0 else mid_c,
            stiff=rng.uniform(0.82, 1.12), phase=ox * 0.06,
        ))
    for ox, h, top in ((-12, 18, "blue_flower"), (-4, 24, "gold_flower"), (5, 22, "red_flower"), (13, 17, "blue_flower"), (0, 16, "gold_flower")):
        blades.append(Blade(
            x0=pivot[0] + ox, y0=pivot[1] + rng.uniform(-1.0, 1.0),
            height=float(h), base_lean=ox * 0.38,
            half_w_bot=0.95, layer=2, colors=lit_c,
            stiff=rng.uniform(0.92, 1.18), phase=ox * 0.06, topping=top,
        ))
    _export_pack("flower_wild_01", blades, ["#74addb", "#dfb348", "#cf6153"], 20, 303)


def build_flower_lavender():
    rng = random.Random(404)
    pivot = (32, 39)
    back_c = ("#22382c", "#325240", "#466e54")
    mid_c = ("#2c4738", "#487054", "#66916a")
    lit_c = ("#3b5c47", "#649168", "#8db58c")
    blades = []
    for i in range(10):
        ox = rng.uniform(-15.0, 15.0)
        layer = 0 if i < 4 else 1
        blades.append(Blade(
            x0=pivot[0] + ox, y0=pivot[1] + rng.uniform(-1.5, 1.5),
            height=rng.uniform(10.0, 16.0), base_lean=ox * 0.40,
            half_w_bot=rng.uniform(0.95, 1.25), layer=layer,
            colors=back_c if layer == 0 else mid_c,
            stiff=rng.uniform(0.82, 1.12), phase=ox * 0.06,
        ))
    for ox, h, top in ((-11, 19, "lavender"), (-3, 22, "lavender"), (6, 21, "lavender"), (12, 17, "lavender"), (-7, 14, "daisy"), (2, 15, "daisy")):
        blades.append(Blade(
            x0=pivot[0] + ox, y0=pivot[1] + rng.uniform(-1.0, 1.0),
            height=float(h), base_lean=ox * 0.36,
            half_w_bot=0.95, layer=2, colors=lit_c,
            stiff=rng.uniform(0.90, 1.18), phase=ox * 0.06, topping=top,
        ))
    _export_pack("flower_lavender_01", blades, ["#8c6fd4", "#b59ee8", "#d2dbd5"], 19, 404)


def main() -> None:
    OUT_BASE.mkdir(parents=True, exist_ok=True)
    build_grass_meadow()
    build_grass_clover()
    build_flower_wild()
    build_flower_lavender()


if __name__ == "__main__":
    main()
