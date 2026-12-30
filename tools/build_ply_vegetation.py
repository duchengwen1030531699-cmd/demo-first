#!/usr/bin/env python3
"""Procedural 3D voxel-sliced 2.5D vegetation builder for ply2d-stack/1.

Outputs horizontal slice strips (`*_slices.png`, ground layer z=0 first) and
matching `*.stack.json` manifests into `assets/vegetation/ply2d/` so Godot's
native `PlyTree` renders true 2.5D volumetric trees and bushes matching the
project's tank/truck/wall isometric perspective.
"""

from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
from typing import Dict, List, Tuple

import numpy as np
from PIL import Image

OUT_DIR = Path(__file__).resolve().parent.parent / "assets" / "vegetation" / "ply2d"


def hex_to_rgba(h: str) -> Tuple[int, int, int, int]:
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), 255)


def make_palette(hex_list: List[str]) -> np.ndarray:
    """Return (N, 4) uint8 palette ordered dark -> light."""
    return np.array([hex_to_rgba(c) for c in hex_list], dtype=np.uint8)


# Light coming from top-left-above matching the yard's southeast shadow cast.
LIGHT_DIR = np.array([-0.58, -0.48, 0.86], dtype=np.float32)
LIGHT_DIR /= np.linalg.norm(LIGHT_DIR)

# 4x4 Bayer matrix normalized to [-0.5, 0.5] for crisp ordered pixel dithering.
BAYER4 = (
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


def hash3(x: np.ndarray, y: np.ndarray, z: np.ndarray, seed: int) -> np.ndarray:
    """Deterministic integer hash returning float32 in [0, 1)."""
    n = (
        x.astype(np.int64) * 374761393
        + y.astype(np.int64) * 668265263
        + z.astype(np.int64) * 2147483647
        + seed * 1274126177
    )
    n = (n ^ (n >> 13)) * 1274126177
    n = n ^ (n >> 16)
    return ((n & 0xFFFF).astype(np.float32)) / 65536.0


def smooth_noise3(W: int, H: int, D: int, seed: int, scale: float = 4.0) -> np.ndarray:
    """Coarse trilinear-like value noise via blurred random grid for organic lobes."""
    gw = max(2, int(math.ceil(W / scale)) + 2)
    gh = max(2, int(math.ceil(H / scale)) + 2)
    gd = max(2, int(math.ceil(D / scale)) + 2)
    rng = np.random.default_rng(seed)
    grid = rng.random((gd, gh, gw), dtype=np.float32)

    zz, yy, xx = np.mgrid[0:D, 0:H, 0:W].astype(np.float32)
    fx = xx / scale
    fy = yy / scale
    fz = zz / scale
    x0 = np.floor(fx).astype(np.int32)
    y0 = np.floor(fy).astype(np.int32)
    z0 = np.floor(fz).astype(np.int32)
    tx = fx - x0
    ty = fy - y0
    tz = fz - z0
    # Smoothstep
    tx = tx * tx * (3.0 - 2.0 * tx)
    ty = ty * ty * (3.0 - 2.0 * ty)
    tz = tz * tz * (3.0 - 2.0 * tz)

    c000 = grid[z0, y0, x0]
    c100 = grid[z0, y0, x0 + 1]
    c010 = grid[z0, y0 + 1, x0]
    c110 = grid[z0, y0 + 1, x0 + 1]
    c001 = grid[z0 + 1, y0, x0]
    c101 = grid[z0 + 1, y0, x0 + 1]
    c011 = grid[z0 + 1, y0 + 1, x0]
    c111 = grid[z0 + 1, y0 + 1, x0 + 1]

    c00 = c000 * (1 - tx) + c100 * tx
    c10 = c010 * (1 - tx) + c110 * tx
    c01 = c001 * (1 - tx) + c101 * tx
    c11 = c011 * (1 - tx) + c111 * tx
    c0 = c00 * (1 - ty) + c10 * ty
    c1 = c01 * (1 - ty) + c11 * ty
    return c0 * (1 - tz) + c1 * tz


def compute_normals_and_ao(solid: np.ndarray) -> Tuple[np.ndarray, np.ndarray]:
    """Compute surface normals (D,H,W,3) and neighborhood ambient occlusion [0..1]."""
    pad = np.pad(solid.astype(np.float32), 1, mode="constant", constant_values=0.0)
    # Gradient pointing from solid toward empty space
    gx = pad[1:-1, 1:-1, :-2] - pad[1:-1, 1:-1, 2:]
    gy = pad[1:-1, :-2, 1:-1] - pad[1:-1, 2:, 1:-1]
    gz = pad[:-2, 1:-1, 1:-1] - pad[2:, 1:-1, 1:-1]

    # Bias slightly upward so flat canopy tops catch warm sunlight
    nx, ny, nz = gx, gy, gz + 0.35
    mag = np.sqrt(nx * nx + ny * ny + nz * nz) + 1e-5
    normals = np.stack([nx / mag, ny / mag, nz / mag], axis=-1)

    # Simple 6-neighbor + top-above AO (heavier penalty when voxel above is solid)
    above = pad[2:, 1:-1, 1:-1]
    side_sum = (
        pad[1:-1, 1:-1, :-2]
        + pad[1:-1, 1:-1, 2:]
        + pad[1:-1, :-2, 1:-1]
        + pad[1:-1, 2:, 1:-1]
    )
    ao = 1.0 - np.clip(above * 0.48 + side_sum * 0.11, 0.0, 0.78)
    return normals, ao


def shade_material(
    occ: np.ndarray,
    solid_all: np.ndarray,
    mask: np.ndarray,
    palette: np.ndarray,
    noise_micro: np.ndarray,
    z_norm: np.ndarray,
    dither_amp: float = 0.08,
    ao_weight: float = 0.65,
    height_lift: float = 0.22,
    rng_shift: np.ndarray | None = None,
) -> np.ndarray:
    """Assign discrete RGBA palette colors to voxels in `mask`."""
    D, H, W = mask.shape
    normals, ao = compute_normals_and_ao(solid_all)
    ndotl = (
        normals[..., 0] * LIGHT_DIR[0]
        + normals[..., 1] * LIGHT_DIR[1]
        + normals[..., 2] * LIGHT_DIR[2]
    )
    ndotl = np.clip((ndotl + 0.55) / 1.55, 0.0, 1.0)

    # Ordered 3D-ish Bayer dither shifted slightly by slice index
    yy, xx = np.mgrid[0:H, 0:W]
    zz = np.arange(D)[:, None, None]
    bayer = BAYER4[(yy[None, :, :] + zz) % 4, (xx[None, :, :] + zz * 2) % 4]

    shade = ndotl * 0.56 + (ao * ao_weight + (1.0 - ao_weight) * 0.5) * 0.34 + z_norm * height_lift - 0.14
    shade += (noise_micro - 0.5) * 0.10 + bayer * dither_amp
    if rng_shift is not None:
        shade += rng_shift
    shade = np.clip(shade, 0.0, 0.999)

    n_colors = len(palette)
    idx = np.clip((shade * n_colors).astype(np.int32), 0, n_colors - 1)
    rgba = np.zeros((D, H, W, 4), dtype=np.uint8)
    rgba[mask] = palette[idx[mask]]
    return rgba


def save_stack(name: str, rgba: np.ndarray, meta: Dict) -> None:
    """Save horizontal slice strip (z=0 on left -> z=D-1 on right) + stack.json."""
    D, H, W, _ = rgba.shape
    strip = np.zeros((H, W * D, 4), dtype=np.uint8)
    for z in range(D):
        strip[:, z * W : (z + 1) * W, :] = rgba[z]

    img_path = OUT_DIR / f"{name}_slices.png"
    Image.fromarray(strip, mode="RGBA").save(img_path)

    manifest = {
        "format": "ply2d-stack/1",
        "name": name,
        "size": [W, H, D],
        "slices": D,
        "files": {"slices": img_path.name},
        "meta": meta,
    }
    json_path = OUT_DIR / f"{name}.stack.json"
    json_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    opaque = int((rgba[..., 3] > 0).sum())
    print(f"  [ok] {name:20s} strip={W*D}x{H} slices={D:2d} voxels={opaque}")


def _draw_bezier_branch(
    bark_mask: np.ndarray,
    xx: np.ndarray,
    yy: np.ndarray,
    zz: np.ndarray,
    p0: Tuple[float, float, float],
    p1: Tuple[float, float, float],
    p2: Tuple[float, float, float],
    r0: float,
    r1: float,
    steps: int = 22,
) -> None:
    """Stamp a tapered curved 3D quadratic Bezier branch into `bark_mask`."""
    for s in range(steps + 1):
        t = s / steps
        mt = 1.0 - t
        bx = mt * mt * p0[0] + 2.0 * mt * t * p1[0] + t * t * p2[0]
        by = mt * mt * p0[1] + 2.0 * mt * t * p1[1] + t * t * p2[1]
        bz = mt * mt * p0[2] + 2.0 * mt * t * p1[2] + t * t * p2[2]
        br = r0 * (1.0 - t) + r1 * t
        dist2 = (xx - bx) ** 2 + (yy - by) ** 2 + (zz - bz) ** 2
        bark_mask |= dist2 <= br * br


def build_oak() -> None:
    """Build a mature oak around an irregular, layered crown and a flared trunk."""
    width, depth, height = 75, 72, 54
    z, y, x = np.mgrid[0:height, 0:depth, 0:width].astype(np.float32)
    # Ground and trunk coordinates are relative to the center of each slice.
    x = (x - (width - 1) * 0.5) / 1.09
    y -= (depth - 1) * 0.5
    trunk_x = -0.9 * np.sin(z * 0.17) + 0.045 * z
    trunk_y = 0.5 * np.sin(z * 0.21) - 0.065 * z
    angle = np.arctan2(y - trunk_y, x - trunk_x)
    furrow = np.sin(7.0 * angle + 0.08 * z + 0.6 * np.sin(z * 0.30))
    flare = np.clip(1.0 - z / 10.5, 0.0, 1.0) ** 2
    radius = 5.4 - 0.095 * z + 4.5 * flare + 0.48 * furrow
    trunk_depth = (y - trunk_y) * 1.12
    bark = (z <= 24.0) & ((x - trunk_x) ** 2 + trunk_depth ** 2 <= radius ** 2)

    roots = [
        ((-3, 1, 7), (-9, 5, 1.5), (-22, 9, 0.3), 3.2, 0.65),
        ((-1, 3, 7), (-5, 12, 1.2), (-9, 25, 0.2), 3.1, 0.65),
        ((3, 3, 6), (6, 13, 1.3), (14, 21, 0.2), 3.0, 0.7),
        ((4, 0, 6), (12, 3, 1.8), (22, 1, 0.3), 3.0, 0.65),
        ((1, -4, 6), (4, -11, 1.6), (7, -20, 0.2), 2.8, 0.65),
        ((-3, -3, 5), (-8, -8, 1.2), (-16, -13, 0.2), 2.8, 0.60),
    ]
    branches = [
        ((-1, 0, 12), (-8, 4, 17), (-23, 6, 29), 4.0, 0.9),
        ((-5, 3, 17), (-13, 11, 20), (-19, 14, 23), 2.4, 0.7),
        ((-2, -1, 15), (-9, -9, 26), (-13, -10, 42), 3.4, 0.8),
        ((-7, -6, 24), (-16, -9, 29), (-23, -6, 34), 2.2, 0.7),
        ((0, -2, 16), (-1, -7, 33), (3, -10, 48), 3.3, 0.7),
        ((1, -2, 23), (7, -12, 29), (12, -19, 39), 2.4, 0.7),
        ((1, 1, 12), (8, 6, 17), (24, 6, 27), 4.1, 0.85),
        ((6, 3, 17), (13, 0, 25), (21, -5, 37), 2.7, 0.75),
        ((2, 1, 17), (6, 10, 24), (9, 16, 32), 2.9, 0.75),
        ((-1, 0, 18), (-4, 7, 26), (-3, 13, 34), 2.6, 0.7),
    ]
    for start, bend, tip, base_radius, tip_radius in roots + branches:
        _draw_bezier_branch(bark, x, y, z, start, bend, tip, base_radius, tip_radius)

    # Interleaved lobes in three dimensions. The front and rear groups overlap
    # in projection, with small openings left between the lower branches.
    lobes = [
        # (center x, center y, center z, radius x, radius y, radius z)
        (-22, 12, 23, 9, 8, 5.3), (-23, 4, 29, 9, 10, 6.1),
        (-14, 12, 31, 10, 9, 6.6), (-4, 12, 35, 8, 7, 5.8),
        (9, 14, 33, 10, 9, 6.4), (22, 10, 25, 10, 8, 5.8),
        (23, 4, 29, 8, 9, 6.1), (17, 12, 35, 9, 8, 6.2),
        (-22, -7, 34, 9, 10, 6.4), (-15, -10, 40, 9, 9, 7.2),
        (-8, 1, 38, 10, 10, 6.7), (4, 0, 41, 11, 9, 7.2),
        (18, -4, 40, 10, 9, 6.9), (22, -10, 34, 8, 9, 6.2),
        (-10, -18, 34, 10, 9, 6.2), (-4, -15, 43, 10, 10, 6.4),
        (5, -10, 46, 10, 10, 6.1), (12, -17, 39, 10, 9, 7.0),
    ]
    large_noise = smooth_noise3(width, depth, height, 202, 5.0) - 0.5
    leaf_noise = smooth_noise3(width, depth, height, 316, 2.3) - 0.5
    grain = hash3(x + width, y + depth, z, 427) - 0.5
    edge = large_noise * 0.69 + leaf_noise * 0.43 + grain * 0.14
    first = np.full(x.shape, -np.inf, dtype=np.float32)
    second = first.copy()
    canopy_light = np.zeros_like(x)
    for lx, ly, lz, rx, ry, rz in lobes:
        nx, ny, nz = (x - lx) / rx, (y - ly) / ry, (z - lz) / rz
        inside = 1.0 - nx ** 2 - ny ** 2 - nz ** 2
        owner = inside > first
        second = np.where(owner, first, np.maximum(inside, second))
        first = np.maximum(inside, first)

        length = np.sqrt(nx ** 2 + ny ** 2 + nz ** 2) + 0.001
        slope = (-0.62 * nx - 0.31 * ny + 0.72 * nz) / length
        # One sunlit side for the whole tree, with softer light on each lobe.
        local_light = 0.47 + 0.25 * slope - 0.17 * lx / 28.0
        local_light += 0.055 * (lz - 32.0) / 16.0 - 0.045 * ly / 22.0
        canopy_light = np.where(owner, local_light, canopy_light)

    leaves = first + edge > 0.045
    padded = np.pad(leaves.astype(np.uint8), 1)
    neighbors = (
        padded[2:, 1:-1, 1:-1] + padded[:-2, 1:-1, 1:-1]
        + padded[1:-1, 2:, 1:-1] + padded[1:-1, :-2, 1:-1]
        + padded[1:-1, 1:-1, 2:] + padded[1:-1, 1:-1, :-2]
    )
    leaves &= neighbors >= 2
    leaves &= ~bark

    leaf_palette = make_palette([
        "#122129", "#1d3035", "#293d3d", "#374f44", "#4e5d43",
        "#697044", "#838348", "#9f934d", "#b7a050", "#cfb565",
    ])
    seam = np.clip((first - second) * 3.0, 0.0, 1.0)
    canopy_light += large_noise * 0.24 + leaf_noise * 0.28 + grain * 0.11
    canopy_light -= (1.0 - seam) * 0.125
    leaf_tone = np.clip((canopy_light * len(leaf_palette)).astype(int), 0, len(leaf_palette) - 1)

    bark_palette = make_palette([
        "#211c1a", "#332821", "#453529", "#614a36", "#796044", "#937651", "#ad8d60",
    ])
    normals, ao = compute_normals_and_ao(bark | leaves)
    # Long grooves run up the trunk. Blend the baked side light with the
    # voxel normals so thin slices do not read as stripes across the bark.
    side_light = np.clip(-(x - trunk_x) / 12.0, -1.0, 1.0)
    bark_light = 0.41 + side_light * 0.22 + (normals @ LIGHT_DIR) * 0.15 + ao * 0.13
    bark_light += 0.10 * furrow + large_noise * 0.13 + grain * 0.07
    bark_tone = np.clip((bark_light * len(bark_palette)).astype(int), 0, len(bark_palette) - 1)

    rgba = np.zeros((*x.shape, 4), dtype=np.uint8)
    rgba[bark] = bark_palette[bark_tone[bark]]
    rgba[leaves] = leaf_palette[leaf_tone[leaves]]
    moss = bark & (z < 3.5) & (normals[..., 2] > 0.45) & (large_noise + leaf_noise > 0.17)
    rgba[moss] = leaf_palette[np.clip(bark_tone[moss], 3, 5)]
    save_stack("ply_oak_01", rgba, {
        "trunk_top": 18,
        "canopy_radius": 35.0,
        "height_px": round(height * 1.15, 1),
        "kind": "tree",
        "leaf_colors": ["#697044", "#838348", "#b7a050"],
    })


def build_branching_tree(
    name: str,
    style: str,
    foliage_hex: List[str],
    bark_hex: List[str],
    seed: int,
    W: int,
    H: int,
    D: int,
    birch_bands: bool = False,
    leaf_colors: List[str] | None = None,
) -> None:
    """Sculpt a reference-inspired branching tree with exposed curved boughs and
    6-9 distinct, individually-shaded pillowy leaf clusters (no round ball blob)."""
    rng = np.random.default_rng(seed)
    zz, yy, xx = np.mgrid[0:D, 0:H, 0:W].astype(np.float32)
    cx = (W - 1) * 0.5
    cy = (H - 1) * 0.5
    dx = xx - cx
    dy = yy - cy
    angle = np.arctan2(dy, dx)

    noise_lobe = smooth_noise3(W, H, D, seed + 11, scale=3.4)
    noise_fine = hash3(xx, yy, zz, seed + 29)

    bark_mask = np.zeros((D, H, W), dtype=bool)
    clusters: List[Tuple[float, float, float, float, float]] = []

    if style == "birch":
        # Tall slender white birch: graceful slight S-curve, high Y-forks,
        # 6 airy staggered leaf pads keeping the white bark trunk clearly exposed.
        trunk_top = 21.0
        trunk_rad = 2.3
        root_n = 4
        root_len = 8.0
        lean = (-0.07, 0.03)
        bough_defs = [
            (-145, 16.5, 5.0, 22.0, 11.5, 27.5, 1.4, 0.85, 6.8, 4.4),
            (-25,  18.0, 5.5, 23.5, 12.0, 30.0, 1.4, 0.85, 6.6, 4.3),
            (72,   17.0, 5.2, 22.5, 11.2, 28.5, 1.35, 0.85, 6.4, 4.2),
            (155,  19.5, 4.8, 25.5, 10.0, 34.0, 1.3, 0.8, 6.2, 4.4),
        ]
        sub_forks = [
            (-85,  20.5, 3.0, 28.5, 6.8,  37.5, 1.2, 0.8, 6.4, 4.6),
        ]
        crown_pads = [
            (cx + 1.5, cy - 1.0, 41.0, 6.2, 4.5),
        ]
    elif style == "maple":
        # Sweeping asymmetric autumn maple: tiered horizontal spreading boughs
        # at 2-3 clear heights with flat, layered flame-colored leaf pads.
        trunk_top = 15.0
        trunk_rad = 3.1
        root_n = 5
        root_len = 11.0
        lean = (0.09, 0.03)
        bough_defs = [
            # Lower sweeping shelf (left & front-right)
            (-155, 10.0, 10.0, 11.8, 18.8, 14.2, 2.0, 0.95, 8.2, 3.8),
            (22,   11.0, 9.5,  12.5, 18.2, 15.5, 1.9, 0.95, 7.6, 3.7),
            # Mid asymmetric tier
            (-55,  13.5, 8.5,  17.0, 15.8, 21.8, 1.8, 0.9, 7.8, 4.0),
            (125,  14.0, 8.0,  17.5, 15.0, 22.8, 1.8, 0.9, 7.4, 3.9),
        ]
        sub_forks = [
            (-120, 15.0, 5.0, 22.0, 9.5, 29.0, 1.6, 0.9, 7.6, 4.2),
            (60,   15.0, 5.2, 22.5, 9.8, 29.5, 1.6, 0.9, 7.2, 4.0),
        ]
        crown_pads = [
            (cx + 1.8, cy - 1.2, 34.0, 7.6, 4.2),
        ]
    elif style == "sakura":
        # Wide arching weeping-feel sakura: broad low sweeping dark-bark boughs
        # crowned with wide billowy pink blossom clouds.
        trunk_top = 14.0
        trunk_rad = 3.2
        root_n = 5
        root_len = 11.5
        lean = (-0.08, 0.02)
        bough_defs = [
            (-168, 9.5,  11.0, 14.5, 19.5, 14.0, 2.1, 0.95, 8.6, 4.4),
            (-100, 11.0, 9.0,  16.5, 17.5, 19.0, 2.0, 0.95, 8.2, 4.5),
            (-12,  10.0, 10.5, 15.5, 19.2, 16.0, 2.0, 0.95, 8.4, 4.3),
            (68,   10.5, 9.5,  15.0, 18.0, 16.8, 1.9, 0.95, 7.8, 4.3),
            (132,  11.5, 8.5,  17.0, 15.8, 21.5, 1.9, 0.9,  7.6, 4.4),
        ]
        sub_forks = [
            (-52,  13.0, 5.5, 20.5, 10.5, 27.0, 1.6, 0.9, 8.2, 4.7),
            (160,  13.0, 5.0, 21.0, 9.5,  28.0, 1.6, 0.9, 7.8, 4.6),
        ]
        crown_pads = [
            (cx - 1.5, cy - 0.5, 32.0, 8.6, 4.8),
        ]
    else:
        # "emerald": Taller upright asymmetric 2-tier forest canopy (elm-like)
        # clearly distinct from wide umbrella oak.
        trunk_top = 18.0
        trunk_rad = 2.9
        root_n = 5
        root_len = 10.0
        lean = (0.03, -0.04)
        bough_defs = [
            (-140, 13.0, 7.2, 17.0, 14.5, 22.5, 1.9, 0.95, 7.4, 4.6),
            (-30,  14.0, 7.5, 18.5, 14.8, 24.5, 1.9, 0.95, 7.2, 4.6),
            (65,   13.5, 7.0, 17.8, 14.0, 23.0, 1.8, 0.95, 7.0, 4.5),
            (150,  15.0, 6.8, 19.5, 13.0, 26.8, 1.8, 0.9,  7.0, 4.5),
        ]
        sub_forks = [
            (-88,  17.0, 4.5, 24.5, 8.8, 32.5, 1.6, 0.9, 7.2, 4.9),
            (18,   17.5, 4.2, 25.5, 8.2, 34.5, 1.6, 0.9, 7.0, 4.8),
        ]
        crown_pads = [
            (cx - 1.0, cy + 0.5, 39.2, 7.4, 5.1),
        ]

    # 1. Curved grooved trunk rising from center
    t_frac = np.clip(zz / max(1.0, trunk_top), 0.0, 1.0)
    lean_x = lean[0] * zz
    lean_y = lean[1] * zz
    r_lean = np.sqrt((dx - lean_x) ** 2 + (dy - lean_y) ** 2)
    groove = 0.22 * np.sin(angle * 7.0 + seed) * (1.0 - t_frac * 0.7)
    flare = np.maximum(0.0, 1.0 - zz / 6.5)
    cur_rad = trunk_rad * (1.0 - 0.22 * t_frac) + flare * flare * 2.2 + groove
    bark_mask |= (zz <= trunk_top) & (r_lean <= cur_rad)

    # 2. Prominent gnarled 3D root buttresses radiating outward on z=0..5
    root_base_ang = rng.uniform(0.0, math.tau)
    for i in range(root_n):
        ang = root_base_ang + (i / root_n) * math.tau + rng.uniform(-0.22, 0.22)
        rl = root_len * rng.uniform(0.85, 1.15)
        p0 = (cx + math.cos(ang) * 1.2, cy + math.sin(ang) * 1.2, 4.8)
        p1 = (cx + math.cos(ang + 0.14) * rl * 0.55, cy + math.sin(ang + 0.14) * rl * 0.55, 1.8)
        p2 = (cx + math.cos(ang - 0.08) * rl, cy + math.sin(ang - 0.08) * rl, 0.2)
        _draw_bezier_branch(bark_mask, xx, yy, zz, p0, p1, p2, trunk_rad * 0.58, 0.85, steps=14)

    # 3. Exposed curved primary boughs + secondary forks + perched leaf pads
    rot_jitter = rng.uniform(-0.22, 0.22)
    for b_list in (bough_defs, sub_forks):
        for (az_deg, z_start, mid_r, mid_z, end_r, end_z, r_base, r_tip, crx, crz) in b_list:
            az = math.radians(az_deg) + rot_jitter + rng.uniform(-0.10, 0.10)
            sx = cx + lean[0] * z_start
            sy = cy + lean[1] * z_start
            bend_twist = rng.uniform(-0.18, 0.18)
            p0 = (sx, sy, z_start)
            p1 = (sx + math.cos(az + bend_twist) * mid_r, sy + math.sin(az + bend_twist) * mid_r, mid_z)
            p2 = (sx + math.cos(az) * end_r, sy + math.sin(az) * end_r, end_z)
            _draw_bezier_branch(bark_mask, xx, yy, zz, p0, p1, p2, r_base, r_tip, steps=20)
            # Seat pillowy leaf cluster slightly ABOVE the bough tip so the dark branch stays visible underneath!
            clusters.append((p2[0], p2[1], p2[2] + crz * 0.62, crx, crz))

    for cp in crown_pads:
        clusters.append(cp)

    # 4. Evaluate per-cluster SDF so every voxel knows its owning cluster & local dome normal
    best_sdf = np.full((D, H, W), -99.0, dtype=np.float32)
    second_sdf = np.full((D, H, W), -99.0, dtype=np.float32)
    owner_nx = np.zeros((D, H, W), dtype=np.float32)
    owner_ny = np.zeros((D, H, W), dtype=np.float32)
    owner_nz = np.zeros((D, H, W), dtype=np.float32)
    owner_cx = np.zeros((D, H, W), dtype=np.float32)
    owner_cy = np.zeros((D, H, W), dtype=np.float32)
    owner_cz = np.zeros((D, H, W), dtype=np.float32)

    for (lx, ly, lz, lrx, lrz) in clusters:
        nx = (xx - lx) / lrx
        ny = (yy - ly) / lrx
        # Flatten the underside slightly so clusters read like lush canopies perched on boughs
        nz_raw = (zz - lz) / lrz
        nz = np.where(nz_raw < 0.0, nz_raw * 1.45, nz_raw)
        d = nx * nx + ny * ny + nz * nz
        sdf = 1.0 - d
        better = sdf > best_sdf
        second_sdf = np.where(better, best_sdf, np.maximum(second_sdf, sdf))
        best_sdf = np.where(better, sdf, best_sdf)
        owner_nx = np.where(better, nx, owner_nx)
        owner_ny = np.where(better, ny, owner_ny)
        owner_nz = np.where(better, nz_raw, owner_nz)
        owner_cx = np.where(better, lx, owner_cx)
        owner_cy = np.where(better, ly, owner_cy)
        owner_cz = np.where(better, lz, owner_cz)

    # Organic leafy pixel-cluster edge break-up (matches reference pixel-art foliage feel)
    # while keeping each cluster distinctly separated above the exposed branches.
    edge_noise = (noise_lobe - 0.5) * 0.44 + (noise_fine - 0.5) * 0.16
    leaf_mask = (best_sdf + edge_noise) > 0.12
    # Remove isolated stray floating leaf voxels (< 2 cardinal 3D neighbors)
    lpad = np.pad(leaf_mask.astype(np.uint8), 1, mode="constant", constant_values=0)
    nbrs = (
        lpad[1:-1, 1:-1, :-2] + lpad[1:-1, 1:-1, 2:]
        + lpad[1:-1, :-2, 1:-1] + lpad[1:-1, 2:, 1:-1]
        + lpad[:-2, 1:-1, 1:-1] + lpad[2:, 1:-1, 1:-1]
    )
    leaf_mask &= (nbrs >= 2)
    # Keep canvas edges clean
    leaf_mask &= (zz >= 1) & (zz < D - 1) & (xx >= 1) & (xx <= W - 2) & (yy >= 1) & (yy <= H - 2)
    # Keep primary trunk & lower boughs visible in front/below
    leaf_mask &= ~(bark_mask & (zz < trunk_top + 1.5))

    solid_all = bark_mask | leaf_mask
    z_norm = zz / max(1.0, D - 1)

    # Shade bark with crisp directional lighting & optional birch lenticels
    bark_pal = make_palette(bark_hex)
    bark_rgba = shade_material(
        bark_mask, solid_all, bark_mask & ~leaf_mask, bark_pal, noise_fine, z_norm * 0.45,
        dither_amp=0.06, ao_weight=0.55, height_lift=0.08,
    )
    if birch_bands:
        band = (np.sin(zz * 2.15 + angle * 1.3) > 0.70) & (noise_fine > 0.30) & (zz > 1) & (zz < trunk_top + 2)
        bark_rgba[bark_mask & ~leaf_mask & band] = hex_to_rgba("#383a36")

    # Per-cluster reference-style shading:
    # 1) Local cluster dome normal (each puff has sunlit top-left + dark underside!)
    lmag = np.sqrt(owner_nx ** 2 + owner_ny ** 2 + (owner_nz + 0.25) ** 2) + 1e-5
    l_ndotl = (
        (owner_nx / lmag) * LIGHT_DIR[0]
        + (owner_ny / lmag) * LIGHT_DIR[1]
        + ((owner_nz + 0.25) / lmag) * LIGHT_DIR[2]
    )
    l_ndotl = np.clip((l_ndotl + 0.48) / 1.48, 0.0, 1.0)

    # 2) Global tree lighting bias (top-left clusters warmer/brighter, lower-right deeper/cooler)
    global_bias = (
        (-((owner_cx - cx) / max(1.0, W * 0.45)) * 0.14)
        + (-((owner_cy - cy) / max(1.0, H * 0.45)) * 0.10)
        + ((owner_cz / max(1.0, D - 1)) - 0.52) * 0.34
    )

    # 3) Deep crevice darkening where two adjacent leaf clusters nearly touch
    crevice_gap = best_sdf - second_sdf
    crevice_ao = np.clip(crevice_gap / 0.35, 0.0, 1.0)
    # 4) Underside darkening on lowest voxel shell of each cluster
    empty_below = ~np.pad(solid_all[:-1, :, :], ((1, 0), (0, 0), (0, 0)), constant_values=False)
    under_shadow = np.where(empty_below, -0.22, 0.0)

    bayer = BAYER4[(yy.astype(np.int32) + zz.astype(np.int32)) % 4,
                   (xx.astype(np.int32) + zz.astype(np.int32) * 2) % 4]

    shade = (
        l_ndotl * 0.68
        + global_bias
        + (crevice_ao * 0.20 - 0.11)
        + under_shadow
        + (noise_lobe - 0.5) * 0.20
        + (noise_fine - 0.5) * 0.13
        + bayer * 0.11
    )
    shade = np.clip(shade, 0.0, 0.999)

    leaf_pal = make_palette(foliage_hex)
    idx = np.clip((shade * len(leaf_pal)).astype(np.int32), 0, len(leaf_pal) - 1)
    leaf_rgba = np.zeros((D, H, W, 4), dtype=np.uint8)
    leaf_rgba[leaf_mask] = leaf_pal[idx[leaf_mask]]

    rgba = bark_rgba
    rgba[leaf_mask] = leaf_rgba[leaf_mask]

    meta = {
        "trunk_top": int(trunk_top),
        "canopy_radius": round(W * 0.44, 1),
        "height_px": round(D * 1.15, 1),
        "kind": "tree",
        "leaf_colors": leaf_colors or foliage_hex[-3:],
    }
    save_stack(name, rgba, meta)


def build_broadleaf_tree(
    name: str,
    foliage_hex: List[str],
    bark_hex: List[str],
    seed: int,
    W: int = 44,
    H: int = 44,
    D: int = 38,
    trunk_top: int = 15,
    trunk_rad: float = 2.9,
    birch_bands: bool = False,
    airy_crown: bool = False,
    leaf_colors: List[str] | None = None,
) -> None:
    """Sculpt a gnarled-root broadleaf tree with forked boughs and multi-lobed crown."""
    rng = np.random.default_rng(seed)
    zz, yy, xx = np.mgrid[0:D, 0:H, 0:W].astype(np.float32)
    cx = (W - 1) * 0.5
    cy = (H - 1) * 0.5
    dx = xx - cx
    dy = yy - cy
    r = np.sqrt(dx * dx + dy * dy)
    angle = np.arctan2(dy, dx)

    noise_lobe = smooth_noise3(W, H, D, seed + 11, scale=4.2)
    noise_fine = hash3(xx, yy, zz, seed + 29)

    bark_mask = np.zeros((D, H, W), dtype=bool)
    leaf_mask = np.zeros((D, H, W), dtype=bool)

    # 1. Flared gnarled roots (z=0..4) + grooved trunk (z=0..trunk_top)
    root_count = 5 if not birch_bands else 4
    root_phase = rng.uniform(0.0, math.tau)
    root_flare = np.maximum(0.0, 1.0 - zz / 5.2)
    root_wave = 0.5 + 0.5 * np.cos(angle * root_count + root_phase + zz * 0.22)
    groove = 0.16 * np.sin(angle * 7.0 + seed) * (1.0 - zz / max(1.0, trunk_top))
    lean_x = 0.045 * zz * (1.0 if seed % 2 == 0 else -1.0)
    lean_y = 0.03 * zz * (1.0 if seed % 3 == 0 else -1.0)
    r_lean = np.sqrt((dx - lean_x) ** 2 + (dy - lean_y) ** 2)

    cur_rad = (
        trunk_rad
        * (1.0 - 0.18 * np.clip(zz / max(1.0, trunk_top), 0.0, 1.0))
        + root_flare * root_flare * (2.6 + 2.8 * root_wave)
        + groove
    )
    bark_mask |= (zz <= trunk_top) & (r_lean <= cur_rad)

    # 2. Forked 3D boughs curving outward into the canopy (kept safely inside canvas margin)
    max_r_bound = min(W, H) * 0.44
    n_boughs = 4 if not airy_crown else 5
    base_ang = rng.uniform(0.0, math.tau)
    bough_tips: List[Tuple[float, float, float, float]] = []
    for i in range(n_boughs):
        ang = base_ang + (i / n_boughs) * math.tau + rng.uniform(-0.24, 0.24)
        z_start = trunk_top - rng.uniform(2.0, 3.8)
        z_end = trunk_top + rng.uniform(6.0, 10.5 if not airy_crown else 12.5)
        reach = min(max_r_bound - 7.5, rng.uniform(6.8, 9.6 if not airy_crown else 7.8))
        steps = 18
        for s in range(steps + 1):
            t = s / steps
            bx = cx + lean_x[int(min(D - 1, z_start)), 0, 0] + math.cos(ang) * reach * (t ** 0.85)
            by = cy + lean_y[int(min(D - 1, z_start)), 0, 0] + math.sin(ang) * reach * (t ** 0.85)
            bz = z_start + (z_end - z_start) * t
            br = max(1.05, (trunk_rad * 0.62) * (1.0 - 0.55 * t))
            dist2 = (xx - bx) ** 2 + (yy - by) ** 2 + (zz - bz) ** 2
            bark_mask |= dist2 <= br * br
        bough_tips.append((bx, by, bz, ang))

    # 3. Multi-lobed volumetric canopy (tight puffy cloud clusters around boughs)
    crown_center_z = trunk_top + (9.0 if not airy_crown else 11.0)
    lobes: List[Tuple[float, float, float, float, float]] = []
    # Lower-mid broad bough clusters form the unmistakable broadleaf silhouette
    for bx, by, bz, _ in bough_tips:
        lr = rng.uniform(7.6, 9.2) if not airy_crown else rng.uniform(6.0, 7.4)
        lz = rng.uniform(5.8, 7.0)
        lobes.append((bx * 0.92 + cx * 0.08, by * 0.92 + cy * 0.08, bz + 1.2, lr, lz))
        ox = rng.uniform(-1.8, 1.8)
        oy = rng.uniform(-1.8, 1.8)
        lobes.append((bx * 0.78 + cx * 0.22 + ox, by * 0.78 + cy * 0.22 + oy, bz + 4.4, lr * 0.80, lz * 0.82))
    # Balanced central upper crown puffs (avoid single dominant lollipop sphere)
    lobes.append((cx - 3.6, cy - 2.6, crown_center_z + 4.2, 7.6 if not airy_crown else 6.2, 5.8))
    lobes.append((cx + 3.8, cy + 2.4, crown_center_z + 3.8, 7.6 if not airy_crown else 6.2, 5.8))
    lobes.append((cx + 2.4, cy - 3.4, crown_center_z + 4.8, 7.0 if not airy_crown else 5.8, 5.6))
    lobes.append((cx - 2.6, cy + 3.4, crown_center_z + 3.5, 7.2 if not airy_crown else 5.8, 5.4))
    lobes.append((cx + rng.uniform(-1.8, 1.8), cy + rng.uniform(-1.8, 1.8), D - 7.0, 7.4 if not airy_crown else 5.6, 5.4))

    field = np.zeros((D, H, W), dtype=np.float32)
    for lx, ly, lz, lrx, lrz in lobes:
        d = ((xx - lx) / lrx) ** 2 + ((yy - ly) / lrx) ** 2 + ((zz - lz) / lrz) ** 2
        field = np.maximum(field, 1.0 - d)

    # Smooth organic puff edge with gentle pixel nibble (no stray floating voxels)
    rad_fade = np.clip((r - (max_r_bound - 1.2)) / 3.2, 0.0, 1.0)
    edge_noise = (noise_lobe - 0.5) * 0.20 + (noise_fine - 0.5) * 0.06
    canopy_floor = trunk_top - 1.0
    leaf_mask = (zz >= canopy_floor) & ((field + edge_noise - rad_fade * 0.90) > 0.14)
    # Remove isolated stray floating leaf voxels (< 2 cardinal 3D neighbors)
    lpad = np.pad(leaf_mask.astype(np.uint8), 1, mode="constant", constant_values=0)
    nbrs = (
        lpad[1:-1, 1:-1, :-2] + lpad[1:-1, 1:-1, 2:]
        + lpad[1:-1, :-2, 1:-1] + lpad[1:-1, 2:, 1:-1]
        + lpad[:-2, 1:-1, 1:-1] + lpad[2:, 1:-1, 1:-1]
    )
    leaf_mask &= (nbrs >= 2)
    # Keep inner bark visible under lowest leaves
    leaf_mask &= ~(bark_mask & (zz < trunk_top + 2))
    # Trim very outer border so nothing ever touches the texture edge
    leaf_mask &= (zz < D - 1) & (xx >= 1) & (xx <= W - 2) & (yy >= 1) & (yy <= H - 2)

    solid_all = bark_mask | leaf_mask
    z_norm = zz / max(1.0, D - 1)

    bark_pal = make_palette(bark_hex)
    leaf_pal = make_palette(foliage_hex)

    bark_rgba = shade_material(
        bark_mask, solid_all, bark_mask & ~leaf_mask, bark_pal, noise_fine, z_norm * 0.4, dither_amp=0.06, ao_weight=0.45, height_lift=0.1
    )
    if birch_bands:
        # Crisp dark horizontal lenticel dashes on white birch bark
        band = (np.sin(zz * 2.1 + angle * 1.4) > 0.72) & (noise_fine > 0.35) & (zz > 1) & (zz < trunk_top + 3)
        band_mask = bark_mask & ~leaf_mask & band
        bark_rgba[band_mask] = hex_to_rgba("#383a36")

    # Subtle per-lobe color warmth variation so canopy has lush light/shadow volume
    lobe_shift = (noise_lobe - 0.5) * 0.28 + np.clip(field - 0.45, -0.35, 0.25) * 0.20
    # Cool deep underside shading on lower canopy slices for unmistakable 2.5D volume
    under_bias = -np.clip((trunk_top + 8.0 - zz) / 10.0, 0.0, 1.0) * 0.26
    leaf_rgba = shade_material(
        leaf_mask,
        solid_all,
        leaf_mask,
        leaf_pal,
        noise_fine,
        z_norm,
        dither_amp=0.08,
        ao_weight=0.68,
        height_lift=0.34,
        rng_shift=lobe_shift + under_bias,
    )

    rgba = bark_rgba
    rgba[leaf_mask] = leaf_rgba[leaf_mask]

    # Subtle crisp outer edge shading on bottom-most underside voxels
    under = leaf_mask & ~np.pad(solid_all[1:, :, :], ((0, 1), (0, 0), (0, 0)), constant_values=False)
    # (Top surface stays bright; underside gets deep shade from AO naturally.)
    _ = under

    meta = {
        "trunk_top": trunk_top,
        "canopy_radius": round(W * 0.46, 1),
        "height_px": round(D * 1.15, 1),
        "kind": "tree",
        "leaf_colors": leaf_colors or foliage_hex[-3:],
    }
    save_stack(name, rgba, meta)


def build_frost_spruce(
    name: str,
    seed: int,
    W: int = 38,
    H: int = 38,
    D: int = 42,
) -> None:
    """Sculpt a tiered conical winter spruce with drooping whorls and snow caps."""
    rng = np.random.default_rng(seed)
    zz, yy, xx = np.mgrid[0:D, 0:H, 0:W].astype(np.float32)
    cx = (W - 1) * 0.5
    cy = (H - 1) * 0.5
    dx = xx - cx
    dy = yy - cy
    r = np.sqrt(dx * dx + dy * dy)
    angle = np.arctan2(dy, dx)

    noise_lobe = smooth_noise3(W, H, D, seed + 17, scale=3.6)
    noise_fine = hash3(xx, yy, zz, seed + 41)

    bark_mask = np.zeros((D, H, W), dtype=bool)
    pine_mask = np.zeros((D, H, W), dtype=bool)

    # Flared roots + straight timber trunk
    root_flare = np.maximum(0.0, 1.0 - zz / 4.5)
    root_wave = 0.5 + 0.5 * np.cos(angle * 4.0 + rng.uniform(0.0, math.tau))
    trunk_rad = 2.6 * (1.0 - 0.55 * (zz / (D - 1))) + root_flare * root_flare * (1.6 + 2.0 * root_wave)
    bark_mask = (zz <= D - 5) & (r <= trunk_rad)

    # 6 overlapping drooping bough whorls tapering to a crisp spire
    whorls = [
        (7.0, 15.6, 8.2, 7),
        (13.0, 13.4, 7.6, 7),
        (19.0, 11.2, 7.0, 6),
        (25.0, 8.8, 6.4, 6),
        (30.5, 6.2, 5.6, 5),
        (35.0, 3.8, 5.2, 5),
    ]
    for idx_w, (z_base, max_rad, h_whorl, n_arms) in enumerate(whorls):
        phase = idx_w * 0.72 + rng.uniform(-0.18, 0.18)
        rel_z = (zz - z_base) / h_whorl
        in_z = (rel_z >= -0.15) & (rel_z <= 1.05)
        arm_wave = 0.72 + 0.30 * np.cos(angle * n_arms + phase + rel_z * 0.5)
        # Droop curve: wider near bottom of each whorl, concave pinch near top
        cone_r = max_rad * np.power(np.clip(1.0 - rel_z, 0.0, 1.0), 0.78) * arm_wave
        # Slight upward scallop at arm tips
        cone_r += (noise_lobe - 0.5) * 2.2
        layer = in_z & (r <= cone_r) & (r >= 0.0)
        pine_mask |= layer

    # Pointed spire tip
    spire = (zz >= 36.0) & (zz <= D - 1) & (r <= np.maximum(0.8, 2.2 * (1.0 - (zz - 36.0) / 5.5)))
    pine_mask |= spire
    pine_mask &= ~(bark_mask & (zz < 7.0))

    solid_all = bark_mask | pine_mask
    # Snow sits on voxels whose directly-above voxel is empty and slightly sun-facing
    empty_above = ~np.pad(solid_all[1:, :, :], ((0, 1), (0, 0), (0, 0)), constant_values=False)
    snow_prob = (
        empty_above.astype(np.float32)
        * (0.65 + 0.35 * (zz / (D - 1)))
        + (noise_lobe - 0.45) * 0.55
        - (dx + dy) * 0.012
    )
    snow_mask = pine_mask & empty_above & (snow_prob > 0.62) & (zz >= 6.5)

    bark_pal = make_palette(["#2b221e", "#40312a", "#584338", "#705647"])
    pine_pal = make_palette(["#1b3135", "#29474a", "#3d6262", "#59807c", "#779e96"])
    snow_pal = make_palette(["#93afc4", "#b4cde0", "#d4e5f2", "#eef5fb"])

    z_norm = zz / max(1.0, D - 1)
    rgba = shade_material(bark_mask, solid_all, bark_mask & ~pine_mask, bark_pal, noise_fine, z_norm * 0.3)
    pine_rgba = shade_material(
        pine_mask, solid_all, pine_mask & ~snow_mask, pine_pal, noise_fine, z_norm, dither_amp=0.08, ao_weight=0.65, height_lift=0.22
    )
    snow_rgba = shade_material(
        snow_mask, solid_all, snow_mask, snow_pal, noise_fine, z_norm, dither_amp=0.06, ao_weight=0.25, height_lift=0.35
    )

    rgba[pine_mask & ~snow_mask] = pine_rgba[pine_mask & ~snow_mask]
    rgba[snow_mask] = snow_rgba[snow_mask]

    meta = {
        "trunk_top": 7,
        "canopy_radius": 16.5,
        "height_px": round(D * 1.15, 1),
        "kind": "tree",
        "leaf_colors": ["#d4e5f2", "#b4cde0", "#59807c"],
    }
    save_stack(name, rgba, meta)


def build_bush(
    name: str,
    foliage_hex: List[str],
    seed: int,
    W: int = 26,
    H: int = 26,
    D: int = 14,
    accent_hex: List[str] | None = None,
    snow_cap: bool = False,
    leaf_colors: List[str] | None = None,
) -> None:
    """Sculpt a compact multi-lobe 2.5D rounded bush with optional blossoms/snow."""
    rng = np.random.default_rng(seed)
    zz, yy, xx = np.mgrid[0:D, 0:H, 0:W].astype(np.float32)
    cx = (W - 1) * 0.5
    cy = (H - 1) * 0.5

    noise_lobe = smooth_noise3(W, H, D, seed + 23, scale=3.2)
    noise_fine = hash3(xx, yy, zz, seed + 53)

    lobes = [
        (cx, cy, 4.6, 8.6, 6.2),
        (cx - 4.2, cy - 2.0, 3.8, 6.0, 5.0),
        (cx + 4.4, cy + 1.8, 3.6, 6.2, 4.8),
        (cx + 1.8, cy - 4.0, 4.0, 5.6, 4.6),
        (cx - 1.6, cy + 4.2, 3.4, 5.4, 4.4),
        (cx + rng.uniform(-1.5, 1.5), cy + rng.uniform(-1.5, 1.5), 7.4, 5.8, 4.8),
    ]
    field = np.zeros((D, H, W), dtype=np.float32)
    for lx, ly, lz, lrx, lrz in lobes:
        d = ((xx - lx) / lrx) ** 2 + ((yy - ly) / lrx) ** 2 + ((zz - lz) / lrz) ** 2
        field = np.maximum(field, 1.0 - d)

    bush_mask = (zz >= 0) & (zz < D - 1) & ((field + (noise_lobe - 0.5) * 0.36 + (noise_fine - 0.5) * 0.14) > 0.08)
    z_norm = zz / max(1.0, D - 1)
    pal = make_palette(foliage_hex)
    rgba = shade_material(
        bush_mask, bush_mask, bush_mask, pal, noise_fine, z_norm, dither_amp=0.09, ao_weight=0.58, height_lift=0.28, rng_shift=(noise_lobe - 0.5) * 0.18
    )

    empty_above = ~np.pad(bush_mask[1:, :, :], ((0, 1), (0, 0), (0, 0)), constant_values=False)
    if snow_cap:
        snow_mask = bush_mask & empty_above & ((noise_lobe + (zz / D) * 0.45) > 0.62)
        snow_pal = make_palette(["#93afc4", "#b4cde0", "#d4e5f2", "#eef5fb"])
        snow_rgba = shade_material(snow_mask, bush_mask, snow_mask, snow_pal, noise_fine, z_norm, dither_amp=0.05, ao_weight=0.22, height_lift=0.3)
        rgba[snow_mask] = snow_rgba[snow_mask]
    elif accent_hex:
        dot_mask = bush_mask & empty_above & (noise_fine > 0.87) & (zz >= 3)
        acc_pal = make_palette(accent_hex)
        idx = np.clip((noise_lobe * len(acc_pal)).astype(np.int32), 0, len(acc_pal) - 1)
        rgba[dot_mask] = acc_pal[idx[dot_mask]]

    meta = {
        "trunk_top": 2,
        "canopy_radius": 11.5,
        "height_px": round(D * 1.15, 1),
        "kind": "bush",
        "leaf_colors": leaf_colors or foliage_hex[-3:],
    }
    save_stack(name, rgba, meta)


def build_ground_cover(wasteland_only: bool = False) -> None:
    """Sculpt small ground plants as horizontal voxel slices."""
    z, y, x = np.mgrid[0:16, -11:11, -11:11].astype(np.float32)
    blades = [(-5, 0, -8, -1, 6), (-3, 2, -5, 5, 8), (-1, -3, -3, -5, 9),
              (1, -1, 0, -3, 10), (1, 3, 2, 6, 7), (3, 1, 6, 3, 9),
              (5, -2, 8, -4, 6), (5, 2, 8, 5, 5), (-4, -4, -7, -6, 6)]
    frond_dirs = [(-7, -3, 8), (-4, 6, 8), (1, -7, 10), (5, 5, 9), (7, -1, 8)]
    flower_stems = [(-5, 1, 8), (-1, -4, 11), (3, 2, 9), (5, -1, 10)]
    palettes = {
        "ply_grass_meadow_01": ["#283931", "#415943", "#617b4d", "#8e9f65"],
        "ply_fern_01": ["#243c37", "#3a5b45", "#537c50", "#83a269"],
        "ply_flower_wild_01": ["#293e35", "#466448", "#698452", "#92a366"],
        "ply_flower_lavender_01": ["#2d403c", "#496359", "#678475", "#8c9e83"],
    }
    if wasteland_only:
        palettes = {
            "ply_dry_grass": ["#38342b", "#60533a", "#85704e", "#b8a072"],
            "ply_ash_fern": ["#2e2e2b", "#494744", "#6a655c", "#8c8371"],
        }

    for name, colors in palettes.items():
        green = np.zeros_like(x, dtype=bool)
        blooms = np.zeros_like(green)
        centers = np.zeros_like(green)
        if name in ("ply_fern_01", "ply_ash_fern"):
            for ex, ey, ez in frond_dirs:
                _draw_bezier_branch(green, x, y, z, (0, 0, 0), (0, 0, ez), (ex, ey, ez), 1.05, 0.85)
                for t in (0.46, 0.66, 0.84):
                    cx, cy, cz = ex * t ** 2, ey * t ** 2, ez * (2.0 * t - t ** 2)
                    radius = 2.35 - t
                    for side in (-1, 1):
                        tip = (cx - side * ey * 0.25, cy + side * ex * 0.25, cz + 0.7)
                        _draw_bezier_branch(green, x, y, z, (cx, cy, cz), (cx, cy, cz + 0.85), tip, radius * 0.70, 0.65, 7)
        else:
            is_grass = name in ("ply_grass_meadow_01", "ply_dry_grass")
            for sx, sy, ex, ey, ez in blades:
                tip_z = ez if is_grass else ez * 0.53
                _draw_bezier_branch(green, x, y, z, (sx, sy, 0), (sx, sy, tip_z * 0.80), (ex, ey, tip_z), 1.25, 0.70, 12)

            if not is_grass:
                wildflower = name == "ply_flower_wild_01"
                for sx, sy, height in flower_stems:
                    tx, ty = sx + 1, sy - 1
                    _draw_bezier_branch(green, x, y, z, (sx, sy, 0), (sx, sy, height * 0.6), (tx, ty, height), 0.90, 0.84, 13)
                    if wildflower:
                        for ox, oy in ((-1.5, 0), (0, -1.5), (1.5, 0), (0, 1.5)):
                            blooms |= ((x - tx - ox) ** 2 + (y - ty - oy) ** 2) / 2.0 + ((z - height) / 1.4) ** 2 <= 1.0
                        centers |= ((x - tx) ** 2 + (y - ty) ** 2 <= 1.1) & (np.abs(z - height) <= 1)
                    else:
                        blooms |= ((x - tx) ** 2 + (y - ty) ** 2) / 2.8 + ((z - height - 0.7) / 3.0) ** 2 <= 1.0

        grain = hash3(x + 11, y + 11, z, 804)
        occupied = green | blooms
        rgba = shade_material(green, occupied, green, make_palette(colors), grain, z / 15.0,
                              height_lift=0.25, dither_amp=0.025)
        if name == "ply_flower_wild_01":
            petals = ["#b7a165", "#d1ba79", "#ead397", "#f0dfaf"]
        else:
            petals = ["#624767", "#896688", "#a98caa", "#c5aec4"]
        if blooms.any():
            bloom_rgba = shade_material(blooms, occupied, blooms, make_palette(petals), grain, z / 15.0)
            rgba[blooms] = bloom_rgba[blooms]
            rgba[centers & blooms] = hex_to_rgba("#b77c49")

        save_stack(name, rgba, {
            "kind": "ground",
            "canopy_radius": 8.0,
            "trunk_top": 2,
            "leaf_colors": petals[1:3] if blooms.any() else [],
        })


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    options = parser.add_mutually_exclusive_group()
    options.add_argument("--oak-only", action="store_true", help="Rebuild just ply_oak_01.")
    options.add_argument("--ground-only", action="store_true", help="Rebuild just grasses and flowers.")
    options.add_argument("--wasteland-only", action="store_true", help="Rebuild the dry grasses and ferns.")
    args = parser.parse_args()
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    if args.oak_only:
        build_oak()
        return
    if args.ground_only:
        build_ground_cover()
        return
    if args.wasteland_only:
        build_ground_cover(wasteland_only=True)
        return
    print(f"Generating 15 ply2d 2.5D vegetation stacks into {OUT_DIR} ...")
    build_oak()

    oak_bark = ["#2b1f18", "#423025", "#5c4333", "#785a45", "#947158"]
    birch_bark = ["#8c8a82", "#b3b1a8", "#d2d0c7", "#e8e6de"]

    # 6 Tree species (distinct branching architectures, exposed boughs, pillowy clusters)
    build_branching_tree(
        "ply_emerald_01",
        style="emerald",
        foliage_hex=["#132a25", "#224c38", "#3a7346", "#5c9c56", "#8cc268"],
        bark_hex=oak_bark,
        seed=202,
        W=56, H=56, D=46,
    )
    build_branching_tree(
        "ply_maple_01",
        style="maple",
        foliage_hex=["#38131a", "#6d1f1f", "#ad3e27", "#db7432", "#f2b24e"],
        bark_hex=oak_bark,
        seed=303,
        W=60, H=60, D=42,
    )
    build_branching_tree(
        "ply_sakura_01",
        style="sakura",
        foliage_hex=["#4b1e36", "#893e5e", "#cc6f92", "#f1a8c2", "#ffe0eb"],
        bark_hex=["#2a1e21", "#443034", "#5e4347", "#7c5c60"],
        seed=404,
        W=62, H=62, D=40,
    )
    build_branching_tree(
        "ply_birch_01",
        style="birch",
        foliage_hex=["#28442a", "#476b35", "#769742", "#aab852", "#dce073"],
        bark_hex=birch_bark,
        seed=505,
        W=52, H=52, D=48,
        birch_bands=True,
    )
    build_frost_spruce("ply_frost_01", seed=606, W=38, H=38, D=42)

    # 5 Bush species
    build_bush(
        "ply_bush_01",
        foliage_hex=["#213827", "#395832", "#628441", "#9ab254"],
        seed=701,
    )
    build_bush(
        "ply_bush_emerald_01",
        foliage_hex=["#18362a", "#2a5d3e", "#448350", "#6aa862"],
        seed=702,
    )
    build_bush(
        "ply_bush_blossom_01",
        foliage_hex=["#203a28", "#3a5f37", "#618a46", "#8fb35a"],
        accent_hex=["#e894b2", "#f7c4d6", "#fff0dc"],
        seed=703,
        leaf_colors=["#f7c4d6", "#e894b2", "#8fb35a"],
    )
    build_bush(
        "ply_bush_autumn_01",
        foliage_hex=["#441d1c", "#7d3324", "#ba5f2d", "#e39b44"],
        seed=704,
    )
    build_bush(
        "ply_bush_frost_01",
        foliage_hex=["#1c3236", "#2e4e51", "#4a6f6e", "#6f928c"],
        snow_cap=True,
        seed=705,
        leaf_colors=["#d4e5f2", "#b4cde0", "#4a6f6e"],
    )
    build_ground_cover()
    build_ground_cover(wasteland_only=True)
    print("Done.")


if __name__ == "__main__":
    main()
