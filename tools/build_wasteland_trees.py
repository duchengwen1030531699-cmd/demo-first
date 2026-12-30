"""Bake Pixor's CC0 Dead Tree mesh into Switchyard's horizontal sprite stacks.

Run with Blender: blender -b --python tools/build_wasteland_trees.py -- dead-tree.glb
"""

import json
from pathlib import Path
import sys

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree


OUTPUT = Path(__file__).resolve().parents[1] / "assets/vegetation/wasteland"
SOURCE = "https://pixor.art/library/nature/dead-tree/"
VOXELS_PER_METER = 11.5
FRAME_SIZE = 36
LIGHT = Vector((-0.58, -0.42, 0.7)).normalized()
PALETTES = {
    "dead_tree": {"Bark": (111, 91, 73), "Dark bark": (47, 38, 32), "Light wood": (155, 126, 91)},
    "charred_tree": {"Bark": (67, 64, 61), "Dark bark": (43, 39, 36), "Light wood": (117, 93, 68)},
}


def load_mesh(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(path))
    vertices, triangles, materials = [], [], []
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        mesh = obj.data
        mesh.calc_loop_triangles()
        start = len(vertices)
        for vert in mesh.vertices:
            point = obj.matrix_world @ vert.co
            vertices.append((point.x, point.y, point.z))
        for tri in mesh.loop_triangles:
            triangles.append(tuple(start + vertex for vertex in tri.vertices))
            materials.append(mesh.materials[tri.material_index].name)
    return BVHTree.FromPolygons(vertices, triangles, all_triangles=True), materials


def bake(mesh, materials, name, slices):
    palette = PALETTES[name]
    burned = name == "charred_tree"
    width = FRAME_SIZE * slices
    pixels = [0.0] * (width * FRAME_SIZE * 4)
    for z in range(slices):
        for y in range(FRAME_SIZE):
            for x in range(FRAME_SIZE):
                px, py = x + 0.5 - FRAME_SIZE / 2, FRAME_SIZE / 2 - y - 0.5
                # Fire snapped the crown and clipped the longest lateral branches.
                cut_height = min(33.0, 35.0 - abs(px + py * 0.45) * 0.72)
                if burned and z > cut_height:
                    continue
                sample = Vector((px, py, z + 0.25)) / VOXELS_PER_METER
                nearest, normal, face, distance = mesh.find_nearest(sample)
                # Keep the interior and a half-voxel shell so thin twigs survive sampling.
                voxel_distance = distance * VOXELS_PER_METER
                if voxel_distance > 1.8 or (voxel_distance > 0.70 and (sample - nearest).dot(normal) > 0.0):
                    continue
                material = materials[face]
                if burned and z + 1 > cut_height:
                    material = "Light wood"
                noise = ((x * 41 + y * 17 + z * 31) % 11) / 100.0
                shade = 0.64 + 0.43 * max(0.0, normal.dot(LIGHT)) + noise
                rgb = [min(1.0, channel * shade / 255) for channel in palette[material]]
                start = ((FRAME_SIZE - 1 - y) * width + z * FRAME_SIZE + x) * 4
                pixels[start:start + 4] = [*rgb, 1.0]

    filename = name + "_slices.png"
    image = bpy.data.images.new(name, width, FRAME_SIZE, alpha=True)
    image.pixels.foreach_set(pixels)
    image.filepath_raw = str(OUTPUT / filename)
    image.file_format = "PNG"
    image.save()
    manifest = {
        "format": "ply2d-stack/1",
        "name": name.replace("_", " ").title(),
        "size": [FRAME_SIZE, FRAME_SIZE, slices],
        "slices": slices,
        "files": {"slices": filename},
        "meta": {
            "kind": "tree", "canopy_radius": 15, "shadow_radius": 8,
            "slice_spacing": 1.0, "wind_response": 0.24,
        },
        "source": {"author": "Pixor", "url": SOURCE, "license": "CC0-1.0"},
    }
    (OUTPUT / (name + ".stack.json")).write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    source = Path(sys.argv[sys.argv.index("--") + 1]).resolve(strict=True)
    mesh, materials = load_mesh(source)
    OUTPUT.mkdir(parents=True, exist_ok=True)
    bake(mesh, materials, "dead_tree", 45)
    bake(mesh, materials, "charred_tree", 34)
