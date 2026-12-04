"""Blender background entry point for a 256 px orthographic landmark portrait."""
from pathlib import Path

import bpy
from mathutils import Vector


def portrait():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(Path("miniature.glb").resolve()))
    scene = bpy.context.scene
    meshes = [obj for obj in scene.objects if obj.type == "MESH" and not obj.hide_render]
    corners = [obj.matrix_world @ Vector(point) for obj in meshes for point in obj.bound_box]
    if not corners:
        return False
    lo = Vector(min(p[i] for p in corners) for i in range(3))
    hi = Vector(max(p[i] for p in corners) for i in range(3))
    extent = max(hi - lo)
    if extent <= 0:
        return False

    # Normalize the render copy, keeping even a very small or off-center prop in frame.
    group = bpy.data.objects.new("Portrait framing", None)
    scene.collection.objects.link(group)
    for obj in list(scene.objects):
        if obj != group and obj.parent is None:
            obj.parent = group
    scale = 3.0 / extent
    center = (lo + hi) * 0.5
    group.scale = (scale,) * 3
    group.location = -center * scale
    direction = Vector((1.35, -2.05, 1.18)).normalized()
    camera = bpy.data.cameras.new("Map portrait")
    scene.camera = bpy.data.objects.new("Camera", camera)
    scene.collection.objects.link(scene.camera)
    scene.camera.location = direction * 9
    rotation = (-direction).to_track_quat("-Z", "Y")
    scene.camera.rotation_euler = rotation.to_euler()
    local = [rotation.inverted() @ ((corner - center) * scale) for corner in corners]
    xmin, xmax = min(p.x for p in local), max(p.x for p in local)
    ymin, ymax = min(p.y for p in local), max(p.y for p in local)
    scene.camera.location += rotation @ Vector(((xmin + xmax) / 2, (ymin + ymax) / 2, 0))
    camera.type = "ORTHO"
    camera.ortho_scale = max(xmax - xmin, ymax - ymin) * 1.08

    scene.world = bpy.data.worlds.new("Soft daylight")
    scene.world.use_nodes = True
    scene.world.node_tree.nodes.get("Background").inputs["Color"].default_value = (.68, .73, .8, 1)
    for pos, power, diameter in [((-3, -4.5, 6), 520, 5), ((4, 2, 4), 300, 4)]:
        light = bpy.data.lights.new("Softbox", "AREA")
        light.energy, light.size = power, diameter
        obj = bpy.data.objects.new("Softbox", light)
        scene.collection.objects.link(obj)
        obj.location = pos
        obj.rotation_euler = (-obj.location).to_track_quat("-Z", "Y").to_euler()
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 12
    scene.cycles.use_denoising = False
    scene.render.film_transparent = True
    scene.render.resolution_x = scene.render.resolution_y = 256
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.filepath = str(Path("preview.png").resolve())
    bpy.ops.render.render(write_still=True)
    return True


if __name__ == "__main__" and not portrait():
    Path("empty").touch()
