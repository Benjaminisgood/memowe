"""Small modeling primitives for Memowe's original orthographic toy miniatures."""

import math

import bpy
from mathutils import Vector

PALETTE = {
    "cream": "#ffebc6",
    "white": "#fff7df",
    "wax": "#f8df9d",
    "marigold": "#ffba57",
    "coral": "#e67561",
    "red": "#b94b4f",
    "wine": "#713f51",
    "blush": "#ef9e8c",
    "pine": "#426a65",
    "spruce": "#477e6b",
    "mint": "#90c7a2",
    "grass": "#a6cb92",
    "leaf": "#64a881",
    "lime": "#c2d895",
    "aqua": "#7ec8c4",
    "sea": "#548b99",
    "denim": "#546f90",
    "navy": "#3d4b67",
    "iris": "#8884bb",
    "lilac": "#c5b1d9",
    "wood": "#aa795f",
    "oak": "#d5a37b",
    "earth": "#ad8c71",
    "sand": "#ead3a3",
    "glass": "#77a7b0",
    "ink": "#393741",
    "cocoa": "#59434a",
    "brass": "#e4ad5f",
}
_mats = {}


def linear(channel):
    v = channel / 255
    return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4


def rgba(key):
    value = PALETTE.get(key, key).lstrip("#")
    return tuple(linear(int(value[i : i + 2], 16)) for i in (0, 2, 4)) + (1,)


def mat(key):
    if key not in _mats:
        m = bpy.data.materials.new(key)
        m.diffuse_color = rgba(key)
        m.use_nodes = True
        shader = m.node_tree.nodes.get("Principled BSDF")
        shader.inputs["Base Color"].default_value = m.diffuse_color
        shader.inputs["Roughness"].default_value = 0.49
        _mats[key] = m
    return _mats[key]


def finish(obj, name, color, smooth=False):
    obj.name = name
    obj.data.materials.append(mat(color))
    if smooth and hasattr(obj.data, "polygons"):
        for poly in obj.data.polygons:
            poly.use_smooth = True
    return obj


def soft_edges(obj, width):
    if width > 0:
        bevel = obj.modifiers.new("Molded edges", "BEVEL")
        bevel.width = width
        bevel.segments = 4
        bevel.affect = "EDGES"
        normals = obj.modifiers.new("Flat faces", "WEIGHTED_NORMAL")
        normals.keep_sharp = True
    return obj


def box(name, xyz, size, color, bevel=0.065, rotation=None):
    bpy.ops.mesh.primitive_cube_add(size=1, location=xyz)
    obj = bpy.context.object
    for v in obj.data.vertices:
        v.co.x *= size[0]
        v.co.y *= size[1]
        v.co.z *= size[2]
    if rotation:
        obj.rotation_euler = rotation
    return soft_edges(finish(obj, name, color, True), min(bevel, min(size) * 0.46))


def ell(name, xyz, radius, color, rotation=None):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=28, ring_count=16, radius=1, location=xyz)
    obj = bpy.context.object
    obj.scale = radius
    if rotation:
        obj.rotation_euler = rotation
    return finish(obj, name, color, True)


def disk(name, xyz, r1, h, color, *, r2=None, vertices=48, bevel=0.035, rotation=None):
    bpy.ops.mesh.primitive_cone_add(
        vertices=vertices, radius1=r1, radius2=r1 if r2 is None else r2, depth=h, location=xyz
    )
    obj = bpy.context.object
    if rotation:
        obj.rotation_euler = rotation
    return soft_edges(finish(obj, name, color, True), bevel)


def rod(name, a, b, r, color, bevel=0.008):
    start, end = Vector(a), Vector(b)
    delta = end - start
    cylinder = disk(name, (start + end) * 0.5, r, delta.length, color, vertices=16, bevel=bevel)
    cylinder.rotation_euler = delta.to_track_quat("Z", "Y").to_euler()
    return cylinder


def capsule(name, a, b, r, color):
    start, end = Vector(a), Vector(b)
    obj = ell(name, (start + end) * 0.5, (r, r, (end - start).length * 0.5 + r * 0.60), color)
    obj.rotation_euler = (end - start).to_track_quat("Z", "Y").to_euler()
    return obj


def torus(name, xyz, major, minor, color, rotation=None):
    bpy.ops.mesh.primitive_torus_add(
        major_segments=48, minor_segments=12, location=xyz, major_radius=major, minor_radius=minor
    )
    obj = bpy.context.object
    if rotation:
        obj.rotation_euler = rotation
    return finish(obj, name, color, True)


def line(name, coords, radius, color, closed=False):
    shape = bpy.data.curves.new(name, "CURVE")
    shape.dimensions = "3D"
    shape.resolution_u = 8
    shape.bevel_depth = radius
    shape.bevel_resolution = 3
    shape.resolution_u = 8
    shape.use_fill_caps = True
    spline = shape.splines.new("BEZIER")
    spline.bezier_points.add(len(coords) - 1)
    for pt, coord in zip(spline.bezier_points, coords):
        pt.co = coord
        pt.handle_left_type = pt.handle_right_type = "AUTO"
    spline.use_cyclic_u = closed
    obj = bpy.data.objects.new(name, shape)
    bpy.context.collection.objects.link(obj)
    return finish(obj, name, color)


def mesh(name, coords, polygons, color, smooth=False):
    data = bpy.data.meshes.new(name)
    data.from_pydata(coords, [], polygons)
    data.update()
    obj = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(obj)
    return finish(obj, name, color, smooth)


def lathe(name, xyz, profile, color):
    n = 48
    verts = [
        (
            xyz[0] + r * math.cos(i * math.tau / n),
            xyz[1] + r * math.sin(i * math.tau / n),
            xyz[2] + z,
        )
        for r, z in profile
        for i in range(n)
    ]
    faces = [
        (j * n + i, j * n + (i + 1) % n, (j + 1) * n + (i + 1) % n, (j + 1) * n + i)
        for j in range(len(profile) - 1)
        for i in range(n)
    ]
    return mesh(name, verts, faces, color, True)


def island(rx=1.43, ry=1.02, color="grass"):
    # A low, rounded earth tile is part of the model, catching real contact shadows.
    soil = disk("Clay earth", (0, 0, 0.105), 1, 0.21, "earth", bevel=0.095)
    soil.scale.x, soil.scale.y = rx, ry
    lawn = disk("Island surface", (0, 0, 0.21), 1, 0.13, color, bevel=0.062)
    lawn.scale.x, lawn.scale.y = rx * 1.015, ry * 1.015
    return 0.275


def bush(x, y, z, scale=0.24, color="leaf"):
    ell("Shrub", (x, y, z + scale * 0.71), (scale * 1.05, scale * 0.85, scale * 0.79), color)
    ell(
        "New leaf",
        (x - scale * 0.22, y - scale * 0.17, z + scale * 1.30),
        (scale * 0.44, scale * 0.34, scale * 0.33),
        "mint",
    )


def tree(x, y, z, h=1.25, color="leaf"):
    rod("Tree trunk", (x, y, z), (x, y, z + h * 0.76), h * 0.065, "wood")
    rod("Tree fork", (x, y, z + h * 0.44), (x - h * 0.16, y, z + h * 0.70), h * 0.035, "wood")
    for dx, dy, dz, r in [
        (-0.20, 0.02, 0.79, 0.29),
        (0.20, 0.01, 0.83, 0.25),
        (0.0, 0.08, 1.00, 0.31),
        (0.04, -0.13, 0.75, 0.26),
    ]:
        ell(
            "Canopy",
            (x + dx * h, y + dy * h, z + dz * h),
            (r * h, r * h * 0.88, r * h * 1.1),
            color,
        )


def flower(x, y, z, color):
    for n in range(5):
        t = n * math.tau / 5
        ell(
            "Petal",
            (x + 0.034 * math.cos(t), y + 0.034 * math.sin(t), z),
            (0.038, 0.038, 0.025),
            color,
        )
    ell("Pollen", (x, y, z + 0.016), (0.032, 0.032, 0.023), "marigold")
