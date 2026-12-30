"""Generate the original range, tank layers, and training targets."""

from PIL import Image, ImageChops, ImageDraw

from draw_art import ASSETS, SIZE, box, project, quad
import json
import math
import random

rng = random.Random(64)

RANGE_ORIGIN = (192, 130)


def range_project(x, y, height=0):
    return round(RANGE_ORIGIN[0] + x - y), round(RANGE_ORIGIN[1] + (x + y) * 0.5 - height)


def range_ellipse(cx, cy, rx, ry, height=0, segments=36):
    return [
        range_project(cx + math.cos(i / segments * math.tau) * rx,
                      cy + math.sin(i / segments * math.tau) * ry, height)
        for i in range(segments)
    ]


def _paint_terrain_features(draw):
    """Paint the bumpy pothole zone, large crater pit, and water basin bed matching terrain_field.gd."""
    # 1. Bumpy / rutted dirt zone: Rect2(-56, 0, 38, 22)
    rough_poly = [range_project(a, b) for a, b in ((-56, 0), (-18, 0), (-18, 22), (-56, 22))]
    draw.polygon(rough_poly, fill="#4c453a", outline="#3c3730")
    for _ in range(260):
        rx = rng.uniform(-55, -19)
        ry = rng.uniform(1, 21)
        draw.point(range_project(rx, ry), fill=rng.choice(("#3a332a", "#5d5345", "#695d4a", "#453d32", "#72644e")))
    # Subtle tread ruts across the bumpy strip
    for y_rut in (5, 11, 16, 20):
        draw.line([range_project(-54, y_rut), range_project(-20, y_rut)], fill="#362f28")
        draw.line([range_project(-54, y_rut + 1), range_project(-20, y_rut + 1)], fill="#625748")
    # Small potholes matching TerrainField.POTHOLES
    for px, py, pr in [(-46, 7, 4.4), (-33, 13, 5.0), (-24, 7, 3.8), (-41, 18, 4.2)]:
        draw.polygon(range_ellipse(px, py, pr + 1.0, pr + 1.0), fill="#655947")
        draw.polygon(range_ellipse(px, py, pr, pr), fill="#2c2622", outline="#3f362e")
        draw.polygon(range_ellipse(px + 0.8, py + 0.8, pr * 0.68, pr * 0.68), fill="#211d1a")

    # 2. Large crater / pit: center (20, 2), outer 18.5, inner 10.5, depth 8.0
    cx, cy = 20.0, 2.0
    # Raised outer rim mound
    draw.polygon(range_ellipse(cx, cy, 21.0, 21.0), fill="#675d4c", outline="#7f725b")
    draw.polygon(range_ellipse(cx, cy, 18.5, 18.5), fill="#3a332b", outline="#52483b")
    # Concentric shaded slope rings stepping down to the recessed floor
    steps = [
        (16.7, 1.5, "#332c26", "#4d4337"),
        (14.8, 3.5, "#2b2520", "#453b31"),
        (12.9, 5.8, "#25201c", "#3a322a"),
        (11.3, 7.3, "#1f1b18", "#312a24"),
    ]
    for radius, depth, shadow_fill, rim_outline in steps:
        draw.polygon(range_ellipse(cx, cy, radius, radius, -depth * 0.35), fill=shadow_fill, outline=rim_outline)
    # Recessed crater floor with sunlit inner lip hint on the bottom-right side
    draw.polygon(range_ellipse(cx, cy, 10.5, 10.5, -2.8), fill="#1a1816", outline="#2e2924")
    for _ in range(110):
        ang = rng.uniform(0, math.tau)
        rad = rng.uniform(2.0, 20.0)
        px, py = cx + math.cos(ang) * rad, cy + math.sin(ang) * rad
        tone = "#52493b" if rad > 18.0 else ("#292420" if rad > 10.5 else "#262320")
        draw.point(range_project(px, py), fill=tone)

    # 3. Water basin bank & muddy bed: center (40, 38), radii (20, 11.5)
    wx, wy, wrx, wry = 40.0, 38.0, 20.0, 11.5
    # Damp outer shoreline soil ring
    draw.polygon(range_ellipse(wx, wy, wrx + 2.8, wry + 2.4), fill="#3d4945", outline="#526059")
    draw.polygon(range_ellipse(wx, wy, wrx + 1.0, wry + 0.8), fill="#29383c", outline="#4a5e5c")
    # Underwater bed (WaterZone Polygon2D + shader draws animated water on top)
    draw.polygon(range_ellipse(wx, wy, wrx, wry), fill="#18303b", outline="#32535c")
    draw.polygon(range_ellipse(wx, wy, wrx * 0.65, wry * 0.65), fill="#132630")


def paint_range():
    image = Image.new("RGB", SIZE, "#101922")
    draw = ImageDraw.Draw(image)
    for y in range(34, 215, 5):
        for x in range(2 if y % 2 else 0, 384, 5):
            draw.point((x, y), fill="#1b2a34")
    box(draw, -86, -70, 172, 140, -7, ("#687368", "#323d46", "#282f3a", "#819283"))
    draw.polygon(quad(-86, -70, 172, 140), fill="#5b6865", outline="#859082")
    draw.polygon(quad(-80, -63, 160, 126), fill="#414f55", outline="#343f49")

    for x in range(-80, 80, 8):
        for y in range(-63, 63, 8):
            if abs(x) > 62 or y < -48 or y > 47:
                draw.polygon(quad(x, y, 6, 6), fill=rng.choice(("#52625e", "#4d605e", "#4b595b", "#586963")))

    for _ in range(650):
        x, y = rng.randrange(-80, 80), rng.randrange(-63, 63)
        draw.point(project(x, y), fill=rng.choice(("#4b5b5f", "#556367", "#3b4a51", "#5a6b69")))

    for x in (-38, 2, 42):
        draw.polygon(quad(x - 14, -48, 28, 25), fill="#35454c", outline="#697a77")
        for i in range(-11, 12, 6):
            draw.line([project(x + i, -23), project(x + i + 3, -25)], fill="#c7a46e")
        for y in range(-18, 25, 8):
            draw.line([project(x, y), project(x, y + 3)], fill="#667c79")
        draw.polygon(quad(x - 12, 27, 24, 22), outline="#899388")
        draw.line([project(x - 8, 49), project(x + 8, 49)], fill="#c7a46e")

    for x in range(-63, 62, 7):
        tone = "#b09364" if x % 2 else "#8e794f"
        draw.line([project(x, 18), project(x + 3, 18)], fill=tone)

    for x, y in [(-71, -56), (70, -55), (-70, 54), (70, 55)]:
        draw.polygon(quad(x, y, 7, 7), fill="#252f37", outline="#81908a")
        draw.line([project(x + 2, y + 2), project(x + 5, y + 2)], fill="#d9c181")

    _paint_terrain_features(draw)

    image.save(ASSETS / "range.png")


ENEMY_ARMOR = {
    "#263a40": "#46363c", "#335451": "#63443d", "#41645b": "#805445",
    "#4d7568": "#9a674c", "#679081": "#b37b53", "#789e88": "#cf986b",
    "#a5b49a": "#e4b181", "#50726c": "#936044", "#bfd0b0": "#efd5a0",
    "#294048": "#45343c", "#3d5659": "#64453f", "#4d7069": "#805242",
    "#658a79": "#9d6347", "#87a791": "#bd8159", "#a3b69d": "#d7a578",
    "#c7c9a7": "#ebc296", "#466763": "#825745", "#587368": "#9a684d",
    "#29373e": "#43363d", "#647e75": "#946b53", "#b1b8a0": "#d7aa83",
    "#1f2f39": "#3b333a", "#3c5459": "#685040", "#84958a": "#b59677",
}


def enemy_layers(layers):
    from PIL import ImageColor
    palette = {ImageColor.getcolor(key, "RGBA"): ImageColor.getcolor(value, "RGBA")
               for key, value in ENEMY_ARMOR.items()}
    result = []
    for image in layers:
        variant = image.copy()
        variant.putdata([palette.get(pixel, pixel) for pixel in image.get_flattened_data()])
        result.append(variant)
    return result


def write_stack(name, layers, manifest=True):
    width, depth = layers[0].size
    strip = Image.new("RGBA", (width * len(layers), depth))
    for layer, image in enumerate(layers):
        strip.paste(image, (layer * width, 0))
    strip.save(ASSETS / f"{name}_slices.png")
    if not manifest:
        return
    data = {"format": "ply2d-stack/1", "name": name, "slices": len(layers),
            "size": [width, depth, len(layers)], "files": {"slices": f"{name}_slices.png"}}
    (ASSETS / f"{name}.stack.json").write_text(json.dumps(data, indent=2) + "\n")


def damage_layers(layers, severe):
    """Bake chipped armor into the same coordinates and height as the clean hull."""
    result = []
    for height, image in enumerate(layers):
        scarring = Image.new("RGBA", image.size)
        draw = ImageDraw.Draw(scarring)
        if height >= 3:
            draw.polygon([(7, 23), (10, 21), (13, 22), (15, 25), (13, 29),
                          (9, 30), (6, 28)], fill="#423b3b")
            draw.polygon([(8, 24), (10, 23), (13, 25), (11, 28), (8, 27)], fill="#25292e")
            draw.line([(11, 27), (13, 26), (13, 24)], fill="#c5936e")
            if height >= 6:
                draw.point([(9, 23), (11, 25), (13, 28)], fill="#72564a")
                draw.line([(14, 24), (16, 23), (19, 23)], fill="#353033")
        if severe and height >= 4:
            draw.polygon([(16, 8), (21, 7), (24, 11), (25, 18), (21, 21),
                          (17, 19), (15, 14)], fill="#464043")
            draw.polygon([(18, 10), (22, 10), (23, 15), (22, 18), (19, 16),
                          (17, 12)], fill="#242a30")
            draw.line([(20, 16), (22, 16), (23, 13)], fill="#b47c5c")
            draw.point([(17, 11), (20, 12), (22, 18)], fill="#e29c66")
            if height >= 6:
                draw.line([(19, 17), (17, 21), (18, 23)], fill="#2d3032")
                draw.point([(15, 27), (16, 30), (22, 22)], fill="#8c6654")
        scarring.putalpha(ImageChops.multiply(scarring.getchannel("A"), image.getchannel("A")))
        result.append(Image.alpha_composite(image, scarring))
    return result


def paint_hull():
    layers = []
    for h in range(8):
        image = Image.new("RGBA", (32, 38))
        draw = ImageDraw.Draw(image)
        if h <= 5:
            for x in (2, 23):
                draw.rounded_rectangle((x, 2, x + 6, 35), 2,
                                       fill=("#18232d", "#29333c", "#374148", "#4b565a", "#5d6666", "#68706a")[h])
                if h >= 2:
                    for y in range(5, 33, 3):
                        draw.line((x + 1, y, x + 5, y), fill="#3a474d")
        if h >= 2:
            color = ("#263a40", "#335451", "#41645b", "#4d7568", "#679081", "#789e88")[h - 2]
            draw.polygon([(10, 3), (21, 3), (24, 8), (24, 32), (21, 35), (10, 35), (7, 32), (7, 8)], fill=color)
            if h in (4, 5, 6):
                draw.line((9, 7, 22, 7), fill="#314e52")
                draw.point([(10, 5), (21, 5)], fill="#e9c895")
            if h == 7:
                draw.line((10, 5, 21, 5), fill="#a5b49a")
                draw.rounded_rectangle((10, 9, 21, 29), 2, fill="#50726c")
                draw.rectangle((10, 30, 21, 33), fill="#293f45")
                for x in range(11, 22, 2):
                    draw.line((x, 30, x, 32), fill="#74917d")
                draw.line((8, 14, 8, 25), fill="#b2b48d")
                draw.point([(23, 27), (23, 29)], fill="#e0a474")
        layers.append(image)
    for prefix, armor in [("tank", layers), ("enemy", enemy_layers(layers))]:
        write_stack(f"{prefix}_hull", armor)
        write_stack(f"{prefix}_hull_damage_1", damage_layers(armor, False), manifest=False)
        write_stack(f"{prefix}_hull_damage_2", damage_layers(armor, True), manifest=False)


def paint_turret():
    layers = []
    for h in range(6):
        image = Image.new("RGBA", (24, 54))
        draw = ImageDraw.Draw(image)
        color = ("#294048", "#3d5659", "#4d7069", "#658a79", "#87a791", "#a3b69d")[h]
        draw.polygon([(7, 20), (16, 20), (19, 24), (19, 32), (16, 35), (7, 35), (4, 32), (4, 24)], fill=color)
        if h == 5:
            draw.line((7, 20, 16, 20), fill="#c7c9a7")
            draw.rectangle((8, 25, 15, 30), fill="#466763")
            draw.line((8, 24, 15, 24), fill="#bfd0b0")
            draw.rectangle((10, 26, 12, 28), fill="#cabe89")
            draw.line((8, 33, 15, 33), fill="#587368")
        layers.append(image)
    write_stack("tank_turret", layers)
    write_stack("enemy_turret", enemy_layers(layers))


def paint_barrel():
    layers = []
    for h in range(5):
        image = Image.new("RGBA", (24, 54))
        draw = ImageDraw.Draw(image)
        if 2 <= h <= 4:
            draw.rectangle((10, 4, 13, 24), fill=("#29373e", "#647e75", "#b1b8a0")[h - 2])
            draw.rectangle((9, 3, 14, 7), fill=("#1f2f39", "#3c5459", "#84958a")[h - 2])
            if h == 4:
                draw.line((10, 3, 13, 3), fill="#c6c8ae")
        layers.append(image)
    write_stack("tank_barrel", layers)
    write_stack("enemy_barrel", enemy_layers(layers))


def paint_target():
    for destroyed in (False, True):
        image = Image.new("RGBA", (32, 36))
        draw = ImageDraw.Draw(image)
        draw.ellipse((5, 28, 27, 33), fill="#27393c")
        draw.polygon([(8, 26), (23, 26), (26, 29), (10, 31), (5, 28)], fill="#718781", outline="#344952")
        draw.rectangle((14, 19, 17, 28), fill="#788680" if not destroyed else "#4f595b")
        if not destroyed:
            draw.polygon([(7, 6), (24, 6), (26, 10), (26, 21), (23, 24), (8, 24), (5, 21), (5, 10)], fill="#202f3a")
            draw.polygon([(8, 7), (23, 7), (25, 10), (25, 20), (22, 23), (9, 23), (6, 20), (6, 10)], fill="#b4ae92")
            draw.ellipse((8, 8, 22, 22), fill="#ae5848", outline="#603c3b")
            draw.ellipse((11, 11, 19, 19), fill="#e2ae76")
            draw.ellipse((13, 13, 17, 17), fill="#8a403a")
            draw.point((15, 14), fill="#fff2bf")
        else:
            draw.polygon([(7, 23), (13, 20), (22, 23), (25, 27), (20, 28), (12, 27)], fill="#484b4e", outline="#2d363b")
            draw.point([(9, 24), (17, 23), (21, 25), (13, 27)], fill="#af7554")
        image.save(ASSETS / ("target_wreck.png" if destroyed else "target.png"))


if __name__ == "__main__":
    paint_range()
    paint_hull()
    paint_turret()
    paint_barrel()
    paint_target()
