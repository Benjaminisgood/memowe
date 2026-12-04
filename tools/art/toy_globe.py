"""Seamless fictional neighborhood terrain. The global view uses real-world coastlines."""

import math
from pathlib import Path
import struct
import zlib

import bpy
import numpy as np

from toy_mesh import ell, mat


def terrain(lon, lat):
    # Smooth 3D domain warping preserves periodicity across the date line and poles.
    x = np.cos(lat) * np.cos(lon)
    y = np.cos(lat) * np.sin(lon)
    z = np.sin(lat)
    u = x + 0.14 * np.sin(4.7 * y + 2.7 * z) + 0.035 * np.cos(10.1 * z - 3.1 * x)
    v = y + 0.13 * np.sin(3.9 * z - 3.4 * x) + 0.045 * np.cos(9.7 * x + 4.4 * y)
    w = z + 0.13 * np.sin(5.1 * x + 2.7 * y) + 0.046 * np.cos(8.7 * y - 5.1 * z)
    field = (
        np.sin(4.2 * u + 1.9 * v - 1.2 * w) * 0.42
        + np.cos(3.3 * v + 3.1 * w + 1.2 * u) * 0.27
        + np.cos(5.2 * w + 2.1 * v - 3.8 * u) * 0.23
        + np.sin(8.1 * v + 4.0 * w - 0.8 * u) * 0.11
    )
    return field


def smooth(a, b, t):
    n = np.clip((t - a) / (b - a), 0, 1)
    return n * n * (3 - 2 * n)


def terrain_colors(f, lon, lat):
    def rgb(h):
        return np.array(tuple(bytes.fromhex(h)), dtype=float)

    colors = np.zeros((*f.shape, 3)) + rgb("75bac8")

    def band(value, op):
        nonlocal colors
        op = op[..., None]
        colors = colors * (1 - op) + rgb(value) * op

    band("a1d9d1", smooth(-0.27, -0.04, f))
    band("cce9d7", smooth(-0.05, -0.031, f))
    band("f3dfad", smooth(-0.023, -0.007, f))
    band("a8ce91", smooth(0.035, 0.07, f))
    band("73b994", smooth(0.19, 0.43, f))
    band("96c89a", smooth(0.48, 0.69, f))
    return colors.astype(np.uint8)


def texture(path):
    h, w = 512, 1024
    lon, lat = np.meshgrid(
        np.linspace(-math.pi, math.pi, w, endpoint=False) + math.pi / w,
        np.pi / 2 - (np.arange(h) + 0.5) * np.pi / h,
    )
    pixels = terrain_colors(terrain(lon, lat), lon, lat)

    def chunk(name, body):
        return (
            struct.pack(">I", len(body))
            + name
            + body
            + struct.pack(">I", zlib.crc32(name + body) & 0xFFFFFFFF)
        )

    raw = b"".join(b"\0" + row.tobytes() for row in pixels)
    Path(path).write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )


def globe(texture_path):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=216, ring_count=108, radius=1)
    orb = bpy.context.object
    orb.name = "Tidal toy world"
    # Explicit UVs keep the shader map and the molded relief in phase.
    uv = orb.data.uv_layers.active
    flat = np.array([v.co[:] for v in orb.data.vertices])
    lat = np.arcsin(np.clip(flat[:, 2], -1, 1))
    lon = np.arctan2(flat[:, 1], flat[:, 0])
    field = terrain(lon, lat)
    heights = 1 + 0.015 * smooth(-0.01, 0.065, field) + 0.019 * smooth(0.11, 0.54, field)
    for index, v in enumerate(orb.data.vertices):
        v.co *= float(heights[index])
    for poly in orb.data.polygons:
        poly.use_smooth = True
        us = [(lon[orb.data.loops[li].vertex_index] / math.tau + 0.5) for li in poly.loop_indices]
        seam = max(us) - min(us) > 0.5
        for li, u in zip(poly.loop_indices, us):
            idx = orb.data.loops[li].vertex_index
            uv.data[li].uv = (
                float(u + (1 if seam and u < 0.5 else 0)),
                float(lat[idx] / math.pi + 0.5),
            )
    body = mat("aqua").copy()
    body.name = "Tide and shore"
    node = body.node_tree.nodes.new("ShaderNodeTexImage")
    node.image = bpy.data.images.load(str(texture_path))
    node.image.pack()
    body.node_tree.links.new(
        node.outputs["Color"], body.node_tree.nodes.get("Principled BSDF").inputs["Base Color"]
    )
    body.node_tree.nodes.get("Principled BSDF").inputs["Roughness"].default_value = 0.62
    orb.data.materials.append(body)
    for x, y, z, s in [
        (-0.70, -0.46, 0.58, 0.12),
        (0.76, 0.21, 0.59, 0.095),
        (0.20, 0.79, 0.63, 0.11),
    ]:
        ell("Cloud", (x, y, z), (s * 1.4, s * 0.73, s * 0.73), "white")
        ell(
            "Cloud puff",
            (x + s * 0.68, y + 0.015, z + s * 0.23),
            (s * 0.80, s * 0.62, s * 0.67),
            "white",
        )
        ell(
            "Cloud puff",
            (x - s * 0.66, y + 0.02, z - s * 0.06),
            (s * 0.73, s * 0.63, s * 0.51),
            "white",
        )
