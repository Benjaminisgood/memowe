"""Rebuild game art with Blender 5+.

  blender -b -P tools/art/build_planet.py -- all
  blender -b -P tools/art/build_planet.py -- street_models
  blender -b -P tools/art/build_planet.py -- resident_1 --blend /tmp/resident.blend
  blender -b -P tools/art/build_planet.py -- resident_0 --seed additional-id --out /tmp/extra

No downloaded meshes, textures or typefaces. Coordinates and actual site geometry
remain data in the app; the packaged shop is a fictional walkable game interior.
"""

import argparse
import math
import os
from pathlib import Path
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import toy_mesh
from landmarks import LANDMARKS
from residents import resident, walk_clip
from noodle_house import noodle_house
from riverside_park import riverside_park
from toy_globe import globe, texture


DESTINATIONS = {"cozy_noodle_house": noodle_house, "riverside_park": riverside_park}


def light(name, xyz, point, power, size, color):
    l = bpy.data.lights.new(name, "AREA")
    l.energy = power
    l.shape = "DISK"
    l.size = size
    l.color = color
    o = bpy.data.objects.new(name, l)
    bpy.context.collection.objects.link(o)
    o.location = xyz
    o.rotation_euler = (Vector(point) - o.location).to_track_quat("-Z", "Y").to_euler()


def setup_render(name):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 22
    scene.cycles.use_denoising = True
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.max_bounces = 5
    scene.render.threads_mode = "FIXED"
    scene.render.threads = min(8, os.cpu_count() or 4)
    scene.render.film_transparent = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.image_settings.color_depth = "8"
    scene.view_settings.view_transform = "AgX"
    scene.world = bpy.data.worlds.new("Softbox studio")
    scene.world.use_nodes = True
    bg = scene.world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.82, 0.88, 1, 1)
    bg.inputs["Strength"].default_value = 0.48
    light("Large warm key", (-3.8, -4.7, 7.7), (0, 0, 1), 710, 5.1, (1, 0.86, 0.72))
    light("Window fill", (5.2, -2.7, 4.9), (0, 0, 0.9), 350, 5.2, (0.74, 0.87, 1))
    light("Golden edge", (1.3, 3.4, 5.6), (0, 0, 1), 540, 4, (1, 0.88, 0.68))
    is_resident = name.startswith("resident_")
    size = 384
    elevation = math.radians(24 if is_resident else 31)
    heading = math.radians(17 if is_resident else 28)
    target = Vector((0, 0, 0))
    if name == "globe":
        elevation = math.radians(17)
        heading = math.radians(23)
        size = 640
    elif name in DESTINATIONS:
        size = 832
        elevation = math.radians(31)
        heading = math.radians(13)
    camdata = bpy.data.cameras.new("Toy camera")
    camdata.type = "ORTHO"
    cam = bpy.data.objects.new("Toy camera", camdata)
    bpy.context.collection.objects.link(cam)
    direction = Vector(
        (
            math.sin(heading) * math.cos(elevation),
            -math.cos(heading) * math.cos(elevation),
            math.sin(elevation),
        )
    )
    cam.location = target + direction * 16
    cam.rotation_euler = (-direction).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam
    bpy.context.view_layer.update()
    # Align each independent sprite to a common projected bottom-center anchor.
    depsgraph = bpy.context.evaluated_depsgraph_get()
    invrot = cam.rotation_euler.to_quaternion().inverted()
    pts = []
    for obj in bpy.context.scene.objects:
        if obj.type not in ("MESH", "CURVE"):
            continue
        evaluated = obj.evaluated_get(depsgraph)
        geo = evaluated.to_mesh()
        pts.extend(invrot @ (evaluated.matrix_world @ vert.co) for vert in geo.vertices)
        evaluated.to_mesh_clear()
    xmin, xmax = min(p.x for p in pts), max(p.x for p in pts)
    ymin, ymax = min(p.y for p in pts), max(p.y for p in pts)
    camera_width = max((xmax - xmin) / 0.89, (ymax - ymin) / (0.90 if name == "globe" else 0.84))
    cx = (xmin + xmax) / 2
    # With the lowest pixel at 0.90 from the top, all sprites rest on their marker.
    cy = (ymin + ymax) / 2 if name == "globe" else ymin + 0.40 * camera_width
    cam.location += cam.rotation_euler.to_quaternion() @ Vector((cx, cy, 0))
    camdata.ortho_scale = camera_width
    scene.render.resolution_x = size
    scene.render.resolution_y = size
    scene.render.resolution_percentage = 100


def optimize_for_runtime(root):
    """Collapse geometry into a handful of meshes, preserving pivots and named empty anchors."""
    scene = bpy.context.scene
    groups = {}
    for o in list(scene.objects):
        if o.type in ("MESH", "CURVE") and not o.name.startswith("Memowe"):
            groups.setdefault(o.parent, []).append(o)
    for owner, objs in groups.items():
        bpy.ops.object.select_all(action="DESELECT")
        for obj in objs:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = objs[0]
        bpy.ops.object.convert(target="MESH")
        bpy.ops.object.join()
        joined = bpy.context.view_layer.objects.active
        joined.name = (owner.name if owner else "Room") + "_geometry"


def glb(path, root, limbs=None):
    optimize_for_runtime(root)
    if limbs:
        walk_clip(root, limbs)
    kwargs = dict(
        filepath=str(path),
        export_format="GLB",
        export_yup=True,
        export_animations=bool(limbs),
        export_extras=True,
        export_cameras=False,
        export_lights=False,
        export_materials="EXPORT",
        export_texcoords=False,
        export_tangents=False,
    )
    if limbs:
        kwargs.update(export_animation_mode="NLA_TRACKS", export_anim_slide_to_zero=True)
    bpy.ops.export_scene.gltf(**kwargs)


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument(
        "asset",
        nargs="+",
        help="all, terrain, globe, cozy_noodle_house, riverside_park, resident_0…5, or a landmark",
    )
    args.add_argument("--out", type=Path)
    args.add_argument(
        "--blend", type=Path, help="save the current sculpt in an editable Blender file"
    )
    args.add_argument("--preview-room", type=Path, help="render an overview of the indoor model")
    args.add_argument("--seed", help="optional palette seed for a new resident")
    opt = args.parse_args(sys.argv[sys.argv.index("--") + 1 :])
    app = Path(__file__).resolve().parents[2] / "mobile/assets"
    art = opt.out if opt.out else app / "planet3d"
    models = opt.out if opt.out else app / "explorer_models"
    art.mkdir(parents=True, exist_ok=True)
    models.mkdir(parents=True, exist_ok=True)
    assets = opt.asset
    if "street_models" in assets or assets == ["all"]:
        for kind, build in LANDMARKS.items():
            if kind == "park":
                continue  # The walkable riverside park already has a complete outdoor model.
            bpy.ops.wm.read_factory_settings(use_empty=True)
            toy_mesh._mats.clear()
            build()
            glb(models / f"street_{kind}.glb", None)
        assets = [name for name in assets if name != "street_models"]
    if assets == ["all"]:
        assets = [
            "terrain",
            "globe",
            *LANDMARKS,
            *["resident_" + str(i) for i in range(6)],
            *DESTINATIONS,
        ]
    if opt.blend and len(assets) > 1:
        args.error("--blend applies to one asset at a time")
    for name in assets:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        toy_mesh._mats.clear()
        if name == "terrain":
            texture(art / "toy_surface.png")
            continue
        root = None
        limbs = None
        if name == "globe":
            if not (art / "toy_surface.png").exists():
                texture(art / "toy_surface.png")
            globe(art / "toy_surface.png")
        elif name in DESTINATIONS:
            root = DESTINATIONS[name]()
        elif name.startswith("resident_"):
            root, limbs = resident(int(name.split("_")[1]), opt.seed)
        elif name in LANDMARKS:
            LANDMARKS[name]()
        else:
            args.error("Unknown asset " + name)
        if name not in DESTINATIONS or opt.preview_room:
            setup_render(name)
            bpy.context.scene.render.filepath = str(
                opt.preview_room if name in DESTINATIONS else art / (name + ".png")
            )
            bpy.ops.render.render(write_still=True)
        if opt.blend:
            bpy.ops.wm.save_as_mainfile(filepath=str(opt.blend.resolve()))
        if root:
            glb(models / (name + ".glb"), root, limbs)
        print("Finished", name, flush=True)


if __name__ == "__main__":
    main()
