"""Bake the approved vehicle turnarounds into horizontal ply2d sprite stacks.

Run from any directory with Pillow, NumPy and SciPy installed:
    python3 tools/build_ply_vehicles.py

The silhouettes define the volumes. Each exposed voxel samples color from the
matching approved view, with the view blend driven by the surface normal.
Volume axes are height, length (nose first), and width (vehicle left first).
"""

from pathlib import Path
import json

import numpy as np
from PIL import Image
from scipy import ndimage

PROJECT = Path(__file__).resolve().parents[1]
CONCEPTS = PROJECT / "art/vehicle-concepts"
OUTPUT = PROJECT / "assets/vehicles/wasteland"
PICKUP_AXLES = (.210, .813)
PICKUP_AXLE_HEIGHT = 12.0
PICKUP_WHEEL_RADIUS = 12.0
PICKUP_HALF_TRACK = 25.5
TANK_ROAD_WHEELS = tuple((y, 8.7, 7.2) for y in (.229, .367, .509, .646, .785))
TANK_IDLERS = ((.091, 14.4, 7.6), (.914, 14.4, 7.6))


class Reference:
    def __init__(self, source, box):
        self.pixels = np.asarray(source.crop(box).convert("RGB"))
        # Extend opaque art colors past the silhouette. The voxel mask controls
        # coverage, so the cream paper never bleeds onto the vehicle.
        painted = self.pixels.min(axis=2) < 213
        rows, cols = ndimage.distance_transform_edt(~painted, return_distances=False, return_indices=True)
        extended = self.pixels[rows, cols].astype(np.float32)
        self.pixels = ndimage.gaussian_filter(extended, (1.35, 1.35, 0))

    def sample(self, u, v):
        h, w = self.pixels.shape[:2]
        cols = np.rint(np.clip(u, 0, 1) * (w - 1)).astype(np.intp)
        rows = np.rint(np.clip(v, 0, 1) * (h - 1)).astype(np.intp)
        return self.pixels[rows, cols]


def grid(width, length, height):
    z, y, x = np.ogrid[:height, :length, :width]
    return (x + 0.5) / width - 0.5, (y + 0.5) / length, (z + 0.5) / height


def profile(points, at):
    positions, values = zip(*points)
    return np.interp(at, positions, values)


def surface_colors(solid, deck, side, nose, tail=None):
    if tail is None:
        tail = side
    gz, gy, gx = np.gradient(-ndimage.gaussian_filter(solid.astype(np.float32), 0.9))
    wx = np.abs(gx) ** 2
    wy = np.abs(gy) ** 2
    wz = np.maximum(gz, 0.0) ** 2
    color = (wx[..., None] * side + wy[..., None] * np.where(gy[..., None] < 0, nose, tail)
             + wz[..., None] * deck + 0.00001 * side)
    color /= (wx + wy + wz + 0.00001)[..., None]
    underside = np.maximum(-gz, 0.0) / (np.abs(gz) + np.abs(gy) + np.abs(gx) + 0.00001)
    return color * (1.0 - 0.24 * underside[..., None])


def right_side_paint(rgb, x):
    # Only the left front quarter has the bright repair plate.
    r, g, b = np.moveaxis(rgb, -1, 0)
    orange = (r > g + 27) & (g > b + 11) & (r > 117) & (x > 0)
    muted = (r * 0.27 + g * 0.55 + b * 0.18)[..., None] * np.array([1.06, 1.05, 1.02])
    return np.where(orange[..., None], muted, rgb)


def cap_highlights(rgb, limit):
    return rgb * np.minimum(1, limit / np.maximum(1, np.max(rgb, axis=-1, keepdims=True)))


def wheel_plane(y, z, length, height, axle, axle_height, radius):
    # Both coordinates are measured in voxels before projection. Using a
    # normalized body dimension for each axis would make an elliptical rotor.
    return (y - axle) * length / radius, (z * height - axle_height) / radius


def bake_truck(source):
    width, length, height = 64, 142, 63
    x, y, z = grid(width, length, height)
    ax = np.abs(x)
    # Rounded body, bonnet, cabin, low load floor and elevated bed rails.
    body_width = profile([(0, .31), (.03, .40), (.14, .43), (.94, .43), (1, .37)], y)
    floor = profile([(0, .29), (.06, .28), (.27, .28), (.83, .28), (1, .31)], y)
    bonnet = profile([(0, .45), (.07, .51), (.17, .61), (.34, .65), (.63, .65), (1, .62)], y)
    bed_recess = (y > .623) & (y < .964) & (ax < .368)
    bonnet = np.where(bed_recess, .405, bonnet)
    cab_height = profile([(.30, .61), (.34, .68), (.453, .995), (.55, 1), (.588, .977), (.623, .65)], y)
    cab_width = .347 - np.clip(z - .69, 0, .31) * .24
    cab = (y > .305) & (y < .625) & (z > .58) & (z < cab_height) & (ax < cab_width)
    front_axle, rear_axle = PICKUP_AXLES
    front_along, up = wheel_plane(y, z, length, height, front_axle, PICKUP_AXLE_HEIGHT, PICKUP_WHEEL_RADIUS)
    rear_along, _ = wheel_plane(y, z, length, height, rear_axle, PICKUP_AXLE_HEIGHT, PICKUP_WHEEL_RADIUS)
    front_disc = front_along**2 + up**2
    rear_disc = rear_along**2 + up**2
    wheel_lateral = np.abs(ax * width - PICKUP_HALF_TRACK)
    # Chamfer the tire shoulders without shifting its axle or ovalizing the cap.
    half_width = 5.6 - 1.4 * np.clip((np.minimum(front_disc, rear_disc) - .72) / .28, 0, 1)
    front_wheels = (front_disc <= 1) & (wheel_lateral <= half_width)
    rear_wheels = (rear_disc <= 1) & (wheel_lateral <= half_width)
    tires = front_wheels | rear_wheels
    front_clearance = wheel_lateral**2 + front_disc * PICKUP_WHEEL_RADIUS**2 <= 14.9**2
    rear_clearance = (rear_disc < 1.32) & (ax > .25)
    body = (ax < body_width) & (z > floor) & (z <= bonnet)
    body &= ~(front_clearance | rear_clearance)
    chassis = (ax < .24) & (z > .20) & (z < .36) & (y > .12) & (y < .89)
    chassis &= ~front_clearance
    bumpers = ((y < .047) | (y > .958)) & (ax < .415) & (z > .245) & (z < .374)
    mirrors = (y > .367) & (y < .407) & (ax > .34) & (ax < .497) & (z > .64) & (z < .793)
    spare = ((x / .221)**2 + ((z - .772) / .206)**2 < 1) & (y > .606) & (y < .693)
    solid = body | cab | chassis | bumpers | mirrors | spare

    top = Reference(source, (44, 26, 958, 475))
    left = Reference(source, (47, 564, 952, 975))
    front = Reference(source, (1054, 564, 1485, 975))
    spare_face = Reference(source, (161, 813, 327, 972))
    deck = top.sample(y, .5 - x)
    side = right_side_paint(left.sample(y, 1 - z), x)
    face = front.sample(.5 - x, 1 - z)
    # The bed floor is visible around the mounted spare. Avoid duplicating the
    # roof and tire graphics onto the exposed front of the empty bed.
    floor_paint = top.sample(np.clip(y, .70, .938), .5 - x)
    deck = np.where((bed_recess & (z < .45))[..., None], floor_paint, deck)
    # Use plain rubber beneath the animated rotor. A second, stationary hub
    # from the reference would show through and appear to wobble as it spins.
    tire_grain = np.clip((side.mean(axis=-1) - 40) * .17, 0, 15)[..., None]
    rubber = np.array([38, 34, 31]) + tire_grain
    side = np.where(tires[..., None], rubber, side)
    face = np.where(tires[..., None], rubber, face)
    deck = np.where(tires[..., None], rubber * 1.19, deck)
    spare_rubber = spare_face.sample(.5 + x / .442, .5 - (z - .772) / .412)
    spare_rubber = cap_highlights(spare_rubber, 103)
    strap = (ax < .033) & (z > .604) & (z < .950)
    spare_rubber = np.where(strap[..., None], spare_rubber * .42 + np.array([80, 51, 26]), spare_rubber)
    face = np.where(spare[..., None], spare_rubber, face)
    tailgate = top.sample(.974, .5 - x)
    tailgate = .68 * tailgate + .32 * np.array([132, 82, 55])
    tail = np.where((y > .955)[..., None], tailgate, side)
    tail = np.where((bumpers & (y > .955))[..., None], [71, 69, 66], tail)
    tail = np.where(spare[..., None], spare_rubber, tail)
    color = surface_colors(solid | tires, deck, side, face, tail)
    return solid | rear_wheels, front_wheels, rear_wheels, color


def bake_tank_hull(source):
    width, length, height = 104, 164, 36
    x, y, z = grid(width, length, height)
    ax = np.abs(x)
    # Widen the outboard tread boxes and shoulder plates to the approved
    # silhouette. The central hull retains the sloped front and low rear deck.
    end_round = np.maximum(np.abs(y - .505) - .36, 0.0) / .145
    track_profile = end_round**2 + ((z - .424) / .448)**2
    track_side = ax < .479 - np.maximum(0.0, end_round - .5) * .033
    track = (ax >= .315) & track_side & (track_profile >= .70) & (track_profile <= 1.0)
    body_width = profile([(0, .415), (.10, .487), (.83, .487), (1, .425)], y)
    body_top = profile([(0, .57), (.06, .69), (.20, .935), (.33, .955),
                        (.66, .956), (.75, .955), (.93, .936), (1.0, .80)], y)
    shoulder = np.maximum(0.0, ax - .315) * .84
    body_bottom = profile([(0, .42), (.09, .26), (.87, .26), (1, .42)], y)
    hull = (ax < body_width) & (z >= body_bottom) & (z <= body_top - shoulder)
    cap_width = profile([(0, .460), (.05, .487), (.11, .500), (.89, .500), (.97, .482), (1, .455)], y)
    cap_top = profile([(0, .57), (.065, .80), (.16, .969), (.85, .969), (.95, .845), (1, .655)], y)
    fender = (ax > .302) & (ax < cap_width) & (z > cap_top - .135) & (z <= cap_top)
    skirt_bottom = profile([(.065, .655), (.19, .448), (.76, .448), (.93, .620)], y)
    skirt = (ax > cap_width - .056) & (ax < cap_width) & (y > .065) & (y < .93)
    skirt = skirt & (z > skirt_bottom) & (z <= cap_top - .107)
    armor = hull | fender | skirt
    undercarriage = (ax < .37) & (y > .11) & (y < .90) & (z > .16) & (z < .45)
    bogies = (ax >= .328) & (ax < .382) & (y > .083) & (y < .925) & (z > .21) & (z < .60)
    wheels = np.zeros_like(track)
    for axle, axle_height, radius in (*TANK_ROAD_WHEELS, *TANK_IDLERS):
        along, up = wheel_plane(y, z, length, height, axle, axle_height, radius)
        wheels |= (ax >= .35) & (ax < .460) & (along**2 + up**2 <= 1)
    # Two raised radiator housings behind the turret.
    radiators = (y > .757) & (y < .925) & (ax > .051) & (ax < .305) & (z > .80) & (z < 1.0)
    solid = track | armor | undercarriage | bogies | wheels | radiators

    top = Reference(source, (189, 62, 1110, 450))
    left = Reference(source, (188, 618, 1110, 831))
    front = Reference(source, (1234, 626, 1704, 831))
    deck = top.sample(y, .5 - x)
    sightline = (y < .26) & (ax < .057)
    turret_area = (y > .251) & (y < .668) & (ax < .381)
    bare_deck = top.sample(y, np.where(x < 0, .904, .096))
    deck = np.where((turret_area | sightline)[..., None], bare_deck, deck)
    # Paint the continuous upper guard as metal. The source image's outer
    # tread detail belongs beneath this plate, not in its texture.
    rng = np.random.default_rng(426)
    grain = rng.normal(0.0, 3.2, (1, length, width))
    patches = ndimage.gaussian_filter(grain, (0.0, 3.8, 1.2)) * 4.2
    metal = np.where(((x < 0) & (y < .125))[..., None], [159, 94, 52], [105, 109, 110])
    armor_deck = metal + (grain + patches)[..., None]
    seam = np.any(np.abs(y - np.array([.127, .385, .661, .857])) < .004, axis=-1, keepdims=True)
    edge = ax > cap_width - .014
    armor_deck = np.where((seam | edge)[..., None], armor_deck * .76, armor_deck)
    near_bolt = np.any(np.abs(y - np.array([.150, .349, .410, .625, .687, .830, .889])) < .004,
                       axis=-1, keepdims=True)
    bolts = near_bolt & (np.abs(ax - (cap_width - .049)) < .008)
    armor_deck = np.where(bolts[..., None], armor_deck * .55, armor_deck)
    deck = np.where(fender[..., None], armor_deck, deck)
    side = right_side_paint(left.sample(y, 1 - z), x)
    nose = front.sample(.5 - x, 1 - z)
    # Match the left fender patch seen from above and from the left.
    orange_panel = (x < -.325) & (z > .40) & (z < .72)
    nose = np.where(orange_panel[..., None], side, nose)
    tail = .66 * side + .34 * np.array([80, 82, 82])
    # The ends wrap the tracks around the idlers. Project the visible tread
    # blocks onto that arc, separate from the body's pale armor textures.
    tread = track & ~armor
    wheel_faces = wheels & ~armor & ~tread
    front_tread = front.sample(np.where(x < 0, .85, .15), 1 - z * .43)
    front_tread = cap_highlights(front_tread, 86)
    nose = np.where(tread[..., None], front_tread, nose)
    tail = np.where(tread[..., None], front_tread * .92, tail)
    side = np.where(tread[..., None], cap_highlights(side, 113), side)
    deck = np.where(tread[..., None], cap_highlights(deck, 105), deck)
    side = np.where(wheel_faces[..., None], [54, 50, 44], side)
    nose = np.where(wheel_faces[..., None], [49, 46, 42], nose)
    tail = np.where(wheel_faces[..., None], [45, 42, 38], tail)
    deck = np.where(wheel_faces[..., None], [67, 62, 54], deck)
    return solid, surface_colors(solid, deck, side, nose, tail), tread, wheel_faces


def bake_turret(source):
    width, length, height = 76, 80, 26
    x, y, z = grid(width, length, height)
    ax = np.abs(x)
    # Flat facets around a compact, distinctly separate turret body.
    half = profile([(.08, .27), (.19, .45), (.50, .49), (.81, .43), (.97, .28)], y)
    crown = (.73 - np.maximum(0, ax - .25) * .57) + .03 * np.sin(y * np.pi)
    slant = np.maximum(0., z - .31) * .15
    shell = (ax < half - slant) & (y > .085 + slant) & (y < .975 - slant) & (z < crown)
    hatch = ((x + .025) / .172)**2 + ((y - .603) / .168)**2 < 1
    hatch = hatch & (z > .67) & (z < .963)
    mantlet = (ax < .185) & (y > .025) & (y < .23) & (z > .245) & (z < .68)
    solid = shell | hatch | mantlet
    top = Reference(source, (385, 105, 804, 402))
    left = Reference(source, (382, 508, 795, 655))
    front = Reference(source, (1305, 513, 1632, 641))
    deck = top.sample(y, .5 - x)
    side = right_side_paint(left.sample(y, 1 - z), x)
    face = front.sample(.5 - x, 1 - z)
    return solid, surface_colors(solid, deck, side, face)


def bake_barrel(source):
    width, length, height = 24, 236, 24
    x, y, z = grid(width, length, height)
    across = x * width
    high = (z * height) - 12.0
    # The frame center is the turret pivot. The barrel points toward frame y=0.
    # The muzzle and the sleeve stay attached to this independent rotating stack.
    radius = profile([(.012, 4.4), (.066, 4.4), (.070, 3.3),
                      (.302, 3.6), (.306, 5.2), (.432, 5.2)], y)
    cross = across**2 + high**2
    solid = (cross <= radius**2) & (y >= .012) & (y <= .432)
    top = Reference(source, (92, 232, 446, 278))
    left = Reference(source, (92, 577, 445, 615))
    deck = top.sample(y / .432, .5 - x)
    side = left.sample(y / .432, .49 - high / 14.0)
    nose = np.where((cross < 5.2)[..., None], [27, 26, 27], [99, 103, 106])
    return solid, surface_colors(solid, deck, side, nose)


def enemy_finish(color):
    r, g, b = np.moveaxis(color, -1, 0)
    tone = r * .28 + g * .48 + b * .24
    iron = np.stack((tone * 1.03 + 16, tone * .87 + 11, tone * .72 + 10), axis=-1)
    orange = (r > g + 26) & (g > b + 10)
    return np.where(orange[..., None], color * np.array([.86, .68, .61]), iron)


def damage_finish(color, level):
    h, d, w = color.shape[:3]
    x, y, z = grid(w, d, h)
    rng = np.random.default_rng(450)
    grain = rng.random((h, d, w))
    result = color.copy()
    scars = [(-.30, .35, .78, .17, .13, .37)]
    if level == 2:
        scars += [(.35, .63, .73, .16, .23, .4), (.06, .18, .77, .22, .11, .25)]
    for cx, cy, cz, rx, ry, rz in scars:
        dist = ((x - cx) / rx)**2 + ((y - cy) / ry)**2 + ((z - cz) / rz)**2
        soot = np.clip(1 - dist + (grain - .5) * .47, 0, 1)
        result = result * (1 - .75 * soot[..., None]) + soot[..., None] * np.array([16, 11, 8])
        chips = (dist > .57) & (dist < 1.08) & (grain > .86)
        result = np.where(chips[..., None], .55 * result + np.array([65, 47, 30]), result)
    return result


def paint_wheel_map(data, mask, along, up, index):
    angle = np.mod(np.arctan2(up, along), 2 * np.pi) / (2 * np.pi)
    radius = np.sqrt(along**2 + up**2)
    data[..., 0][mask] = np.broadcast_to(np.rint(angle * 255), mask.shape)[mask]
    data[..., 1][mask] = np.broadcast_to(np.rint(np.minimum(radius, 1) * 255), mask.shape)[mask]
    data[..., 2][mask] = np.broadcast_to(index, mask.shape)[mask]
    data[..., 3][mask] = 255


def save_hub(name):
    size = 72
    y, x = [(axis + .5 - size / 2) / (size / 2) for axis in np.ogrid[:size, :size]]
    distance = np.sqrt(x**2 + y**2)
    color = np.zeros((size, size, 3), dtype=np.float32)
    color[:] = [48, 44, 39]
    tank = name == "tank"
    # The center cap, bolt circle, and rim all share the same image origin.
    for radius, rgb in (
        (.98, [62, 57, 50]),
        (.80, [105, 96, 83] if tank else [82, 76, 68]),
        (.72, [45, 43, 40]),
        (.62, [98, 87, 72] if tank else [95, 90, 82]),
        (.51, [81, 72, 61] if tank else [70, 67, 61]),
        (.28, [53, 49, 43]),
        (.23, [128, 110, 87] if tank else [112, 106, 95]),
        (.15, [83, 72, 61]),
    ):
        color[distance < radius] = rgb
    bolts = 7 if tank else 6
    for angle in np.linspace(0, 2 * np.pi, bolts, endpoint=False):
        bolt = (x - np.cos(angle) * .41)**2 + (y - np.sin(angle) * .41)**2
        color[bolt < .067**2] = [40, 36, 31]
        color[bolt < .043**2] = [157, 136, 109]
    # A small worn paint spot helps show direction without moving the rim.
    mark = ((x + .14) / .067)**2 + ((y + .65) / .039)**2 < 1
    color[mark] = [160, 111, 66] if tank else [138, 112, 87]
    noise = np.random.default_rng(312).uniform(-5, 5, (size, size, 1))
    pixels = np.clip(color + noise, 0, 255).astype(np.uint8)
    Image.fromarray(pixels, "RGB").save(OUTPUT / (name + "_hub.png"), optimize=True)


def save_running_gear(name, shape, running, wheels=None, body=None):
    h, d, w = shape
    x, y, z = grid(w, d, h)
    side = (x > 0).astype(np.uint8)
    data = np.zeros((*shape, 4), dtype=np.uint8)
    if name == "truck":
        for axle, center in enumerate(PICKUP_AXLES):
            along, up = wheel_plane(y, z, d, h, center, PICKUP_AXLE_HEIGHT, PICKUP_WHEEL_RADIUS)
            radial = along**2 + up**2
            tire = running & (radial <= 1) & ((np.abs(x) * w > PICKUP_HALF_TRACK + 2.0) | (radial > .85))
            paint_wheel_map(data, tire, along, up, side + 1 + axle * 2)
    else:
        # Measure around the closed belt path: upper run, rear drum, lower
        # run, front drum. The two sides share geometry and have separate phases.
        front, rear = .145, .865
        run = (rear - front) * d * .4
        drum = np.pi * 8.0
        upper = (y - front) * d * .4
        lower = run + drum + (rear - y) * d * .4
        rear_curve = run + np.arctan2((y - rear) / .145, (z - .424) / .448) * 8.0
        front_curve = 2 * run + drum + np.arctan2((front - y) / .145, (.424 - z) / .448) * 8.0
        arc = np.where(y < front, front_curve, np.where(y > rear, rear_curve, np.where(z > .424, upper, lower)))
        path = np.rint(np.mod(arc / (2 * (run + drum)), 1.0) * 65535).astype(np.uint16)
        data[..., 0][running] = np.broadcast_to(path >> 8, shape)[running]
        data[..., 1][running] = np.broadcast_to(path & 255, shape)[running]
        data[..., 2][running] = np.broadcast_to(5 + side, shape)[running]
        data[..., 3][running] = 207
        for wheel_group, first_id in ((TANK_ROAD_WHEELS, 1), (TANK_IDLERS, 3)):
            for axle, axle_height, radius in wheel_group:
                along, up = wheel_plane(y, z, d, h, axle, axle_height, radius)
                wheel = wheels & (np.abs(x) > .427) & (up**2 + along**2 <= 1)
                paint_wheel_map(data, wheel, along, up, side + first_id)
    if body is not None:
        # Bake exposed front-facing headlamp voxels directly into part=7 so the
        # shader illuminates the true 3D lamp sockets with zero floating overlap.
        front_skin = body & (~np.roll(body, 1, axis=1) | ~np.roll(body, 2, axis=1))
        front_skin[:, 0, :] = body[:, 0, :]
        ax = np.abs(x)
        if name == "truck":
            lamp_box = (y >= .03) & (y <= .10) & (ax >= .215) & (ax <= .345) & (z >= .39) & (z <= .51)
            headlights = front_skin & lamp_box & (~running)
        else:
            lamp_box = (y >= .015) & (y <= .12) & (ax >= .145) & (ax <= .255) & (z >= .50) & (z <= .69)
            not_wheels = ~wheels if wheels is not None else True
            headlights = front_skin & lamp_box & (~running) & not_wheels
        data[..., 0][headlights] = 255
        data[..., 1][headlights] = 255
        data[..., 2][headlights] = 7
        data[..., 3][headlights] = 255
        print(f"{name} headlight voxels: {int(headlights.sum())}")
    strip = data.transpose(1, 0, 2, 3).reshape(d, h * w, 4)
    Image.fromarray(strip, "RGBA").save(OUTPUT / (name + "_running_gear.png"), optimize=True)
    save_hub(name)


def save_stack(name, solid, color, manifest=True):
    h, d, w = solid.shape
    rgba = np.zeros((h, d, w, 4), dtype=np.uint8)
    rgba[..., :3] = np.where(solid[..., None], np.clip(color, 0, 255), 0).astype(np.uint8)
    rgba[..., 3] = solid.astype(np.uint8) * 255
    strip = rgba.transpose(1, 0, 2, 3).reshape(d, h * w, 4)
    filename = name + "_slices.png"
    Image.fromarray(strip, "RGBA").save(OUTPUT / filename, optimize=True)
    if manifest:
        data = {
            "format": "ply2d-stack/1",
            "name": name.replace("_", " ").title(),
            "size": [w, d, h],
            "slices": h,
            "files": {"slices": filename},
        }
        (OUTPUT / (name + ".stack.json")).write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    print(f"{name}: {w} × {d} × {h}")


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    with Image.open(CONCEPTS / "salvage-pickup.png") as truck:
        body, front_wheels, rear_wheels, color = bake_truck(truck)
        save_stack("truck", body, color)
        save_stack("truck_front_wheels", front_wheels, color, manifest=False)
        save_running_gear("truck", body.shape, front_wheels | rear_wheels, body=body)
    with Image.open(CONCEPTS / "wide-tank.png") as tank:
        hull, hull_color, tread, wheels = bake_tank_hull(tank)
        save_running_gear("tank", hull.shape, tread, wheels, body=hull)
        for part, (solid, color) in (("hull", (hull, hull_color)), ("turret", bake_turret(tank)), ("barrel", bake_barrel(tank))):
            for prefix, paint in (("tank", color), ("enemy", enemy_finish(color))):
                name = f"{prefix}_{part}"
                save_stack(name, solid, paint)
                if part == "hull":
                    for level in (1, 2):
                        save_stack(f"{name}_damage_{level}", solid, damage_finish(paint, level), manifest=False)


if __name__ == "__main__":
    main()
