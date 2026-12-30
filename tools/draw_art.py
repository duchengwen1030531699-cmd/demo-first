"""Build the original yard textures and the car's ply2d slice strip."""
from pathlib import Path
import json
import random

from PIL import Image, ImageDraw

ASSETS = Path(__file__).resolve().parents[1] / "assets"
ORIGIN = (192, 132)
SIZE = (384, 240)
rng = random.Random(827)


def project(x, y, height=0):
    return round(ORIGIN[0] + x - y), round(ORIGIN[1] + (x + y) / 2 - height)


def quad(x, y, w, d, height=0):
    return [project(a, b, height) for a, b in ((x, y), (x + w, y), (x + w, y + d), (x, y + d))]


def box(draw, x, y, w, d, h, colors):
    top = quad(x, y, w, d, h)
    floor = quad(x, y, w, d)
    draw.polygon([top[1], top[2], floor[2], floor[1]], fill=colors[1])
    draw.polygon([top[2], top[3], floor[3], floor[2]], fill=colors[2])
    draw.polygon(top, fill=colors[0])
    draw.line([top[1], top[2], top[3]], fill=colors[3])


def paint_yard():
    image = Image.new("RGB", SIZE, "#101922")
    draw = ImageDraw.Draw(image)
    for y in range(32, 215, 4):
        for x in range((y % 8) // 2, 384, 4):
            draw.point((x, y), fill="#182632")

    box(draw, -86, -70, 172, 140, -6, ("#555b54", "#272f35", "#323c41", "#84907b"))
    draw.polygon(quad(-86, -70, 172, 140), fill="#536260", outline="#819084")
    draw.polygon(quad(-80, -64, 160, 128), fill="#3d4c54", outline="#303c45")

    for i in range(-76, 80, 8):
        for j in range(-60, 64, 8):
            if (i < -62 or i > 60) or (j < -46 or j > 44):
                draw.polygon(quad(i, j, 6, 6), fill=rng.choice(("#4c605d", "#506460", "#49605b", "#4d615b")))

    for _ in range(850):
        x, y = rng.randrange(-79, 79), rng.randrange(-63, 63)
        px, py = project(x, y)
        draw.point((px, py), fill=rng.choice(("#43545a", "#4a575b", "#536266", "#35474e", "#576966")))

    for j in (-38, 36):
        for i in range(-68, 68, 13):
            draw.line([project(i, j), project(i + 6, j)], fill="#747e72")
    for i in (-68, 67):
        draw.line([project(i, -41), project(i, 41)], fill="#627774")

    # Painted parking bays and drainage bars.
    for x in (-67, -54, -41):
        draw.line([project(x, 45), project(x, 58), project(x + 9, 58)], fill="#a89d76")
    for i in range(25, 58, 4):
        draw.line([project(i, 48), project(i, 52)], fill="#252f37")
    for x, y in [(-69, -54), (68, 53), (-50, 56), (72, -50)]:
        draw.polygon(quad(x, y, 5, 5), fill="#222f39", outline="#718076")
        draw.point(project(x + 2, y + 2), fill="#65766b")

    # Ground shadow for the sorting-test wall.
    draw.polygon(quad(-24, -3, 54, 16), fill="#303c43")
    image.save(ASSETS / "yard.png")


def paint_wall_section():
    anchor = (27, 34)
    image = Image.new("RGBA", (64, 43))
    draw = ImageDraw.Draw(image)

    def local(x, y, h=0):
        return round(anchor[0] + x - y), round(anchor[1] + (x + y) / 2 - h)

    def face(points, fill):
        draw.polygon([local(*point) for point in points], fill=fill)

    face([(-7, 5, 0), (7, 5, 0), (7, 5, 19), (-7, 5, 19)], "#a28b70")
    face([(7, -5, 0), (7, 5, 0), (7, 5, 19), (7, -5, 19)], "#645c55")
    for h in (3, 8, 13, 17):
        draw.line([local(-7, 5, h), local(7, 5, h)], fill="#716359")
        draw.line([local(7, 5, h), local(7, -5, h)], fill="#514d4c")
        seam = -3 if h in (3, 13) else 2
        draw.line([local(seam, 5, h), local(seam, 5, h + 3)], fill="#76675b")
    face([(-7, -6, 20), (7, -6, 20), (7, 6, 20), (-7, 6, 20)], "#86a198")
    draw.line([local(-7, 6, 19), local(7, 6, 19), local(7, -6, 19)], fill="#2b4448")
    draw.line([local(-7, 6, 20), local(7, 6, 20), local(7, -6, 20)], fill="#b8c4ac")
    image.save(ASSETS / "wall.png")


def paint_car():
    size = (22, 34)
    layers = []
    for h in range(11):
        image = Image.new("RGBA", size)
        draw = ImageDraw.Draw(image)
        if h <= 4:
            for x in (2, 16):
                for y in (6, 23):
                    draw.rounded_rectangle((x, y, x + 3, y + 5), radius=1, fill="#182833")
                    if h in (1, 3):
                        draw.line((x, y + 2, x + 3, y + 2), fill="#637379")
        if 2 <= h <= 6:
            draw.rounded_rectangle((4, 3, 17, 30), radius=3, fill=["#463938", "#6f4b3f", "#8f5946", "#a76b50", "#b47d5a"][h - 2])
            if h in (3, 4, 5):
                draw.line((6, 3, 15, 3), fill="#3b4b52")
                draw.line((6, 30, 15, 30), fill="#3b4b52")
                if h == 5:
                    draw.point([(6, 4), (15, 4)], fill="#d7c59d")
                    draw.point([(6, 29), (15, 29)], fill="#ad534d")
            if h == 6:
                draw.rectangle((6, 17, 15, 27), fill="#815040")
                draw.line((6, 18, 15, 18), fill="#bc8d68")
                for x in (7, 9, 11, 13, 15):
                    draw.line((x, 19, x, 26), fill="#9b6651")
                draw.line((4, 22, 4, 25), fill="#68463a")
                draw.point([(5, 12), (16, 23), (15, 29)], fill="#705247")
        if 7 <= h <= 10:
            top = 9 + (h - 7)
            draw.rounded_rectangle((6, top, 15, 17), radius=1, fill="#4a5c60" if h < 10 else "#bf9c75")
            if h < 10:
                draw.line((7, top, 14, top), fill="#839695")
                draw.point([(6, 15), (15, 15)], fill="#b2aaa0")
            else:
                draw.line((7, top, 14, top), fill="#d0b594")
                draw.line((10, 13, 10, 16), fill="#aa885f")
        layers.append(image)

    strip = Image.new("RGBA", (size[0] * len(layers), size[1]))
    for layer, image in enumerate(layers):
        strip.paste(image, (layer * size[0], 0))
    strip.save(ASSETS / "truck_slices.png")
    manifest = {"format": "ply2d-stack/1", "name": "Switchyard truck", "size": [*size, len(layers)],
                "slices": len(layers), "files": {"slices": "truck_slices.png"}}
    (ASSETS / "truck.stack.json").write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    ASSETS.mkdir(exist_ok=True)
    paint_yard()
    paint_wall_section()
    paint_car()
