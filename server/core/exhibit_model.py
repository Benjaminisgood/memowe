"""Build a self-contained glTF exhibit from a bounded arrangement of colored solids."""
import json
import math
import struct

from .glb import accessors, chunks, validate_glb


def triangles(shape):
    if shape == "box":
        corners = [(-.5, -.5, -.5), (.5, -.5, -.5), (.5, .5, -.5), (-.5, .5, -.5),
                   (-.5, -.5, .5), (.5, -.5, .5), (.5, .5, .5), (-.5, .5, .5)]
        for a, b, c, d in [(0, 3, 2, 1), (4, 5, 6, 7), (0, 4, 7, 3),
                           (1, 2, 6, 5), (3, 7, 6, 2), (0, 1, 5, 4)]:
            yield corners[a], corners[b], corners[c]
            yield corners[a], corners[c], corners[d]
        return
    segments = 16
    if shape == "sphere":
        rings = [(math.sin(i * math.pi / 10 - math.pi / 2) / 2,
                  math.cos(i * math.pi / 10 - math.pi / 2) / 2) for i in range(11)]
    else:
        rings = [(-.5, .5), (.5, .5)]

    def point(ring, step):
        y, radius = ring
        angle = 2 * math.pi * (step % segments) / segments
        return (radius * math.cos(angle), y, radius * math.sin(angle))

    for low, high in zip(rings, rings[1:]):
        for i in range(segments):
            a, b = point(low, i), point(low, i + 1)
            c, d = point(high, i), point(high, i + 1)
            if high[1] > 1e-8:
                yield a, c, d
            if low[1] > 1e-8:
                yield a, d, b
            if shape == "cylinder":
                yield (0, -.5, 0), a, b
                yield (0, .5, 0), d, c


def face_normal(a, b, c):
    u = [x - y for x, y in zip(b, a)]
    v = [x - y for x, y in zip(c, a)]
    cross = (u[1]*v[2] - u[2]*v[1], u[2]*v[0] - u[0]*v[2], u[0]*v[1] - u[1]*v[0])
    length = math.sqrt(sum(x*x for x in cross))
    return tuple(x / length for x in cross)


def linear_color(value):
    channels = [int(value[i:i+2], 16) / 255 for i in (1, 3, 5)]
    return [v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4 for v in channels] + [1]


def build_glb(parts):
    binary = bytearray()
    views, accessors, materials, meshes, nodes = [], [], [], [], []
    attributes = {}

    def add_vectors(vectors, *, positions=False):
        start = len(binary)
        for v in vectors:
            binary.extend(struct.pack("<3f", *v))
        index = len(views)
        views.append({"buffer": 0, "byteOffset": start, "byteLength": len(binary) - start})
        accessor = {"bufferView": index, "componentType": 5126, "count": len(vectors), "type": "VEC3"}
        if positions:
            accessor.update(min=list(map(min, zip(*vectors))), max=list(map(max, zip(*vectors))))
        accessors.append(accessor)
        return index

    for part in parts:
        shape = part["shape"]
        if shape not in attributes:
            points, normals = [], []
            for face in triangles(shape):
                points.extend(face)
                normals.extend([face_normal(*face)] * 3)
            attributes[shape] = {"POSITION": add_vectors(points, positions=True), "NORMAL": add_vectors(normals)}
        index = len(nodes)
        materials.append({"pbrMetallicRoughness": {"baseColorFactor": linear_color(part["color"]),
                                                   "metallicFactor": 0, "roughnessFactor": .65}})
        meshes.append({"primitives": [{"attributes": attributes[shape], "material": index}]})
        nodes.append({"mesh": index, "translation": part["position"], "scale": part["size"]})

    doc = {"asset": {"version": "2.0", "generator": "Memowe"}, "scene": 0,
           "scenes": [{"nodes": list(range(len(nodes)))}], "nodes": nodes, "materials": materials,
           "meshes": meshes, "buffers": [{"byteLength": len(binary)}], "bufferViews": views, "accessors": accessors}
    return pack_glb(doc, binary)


def pack_glb(doc, binary):
    packed = json.dumps(doc, separators=(",", ":"), allow_nan=False).encode()
    packed += b" " * (-len(packed) % 4)
    binary = bytes(binary) + b"\x00" * (-len(binary) % 4)
    result = (struct.pack("<4sII", b"glTF", 2, 28 + len(packed) + len(binary))
              + struct.pack("<I4s", len(packed), b"JSON") + packed
              + struct.pack("<I4s", len(binary), b"BIN\x00") + binary)
    validate_glb(result)
    return result


def legacy_parts(content):
    """Recognize the exact geometry our previous generator wrote before it kept the recipe."""
    if not content:
        return None
    doc, _ = chunks(content)
    if doc["asset"].get("generator") != "Memowe" or len(doc["nodes"]) > 16:
        return None
    counts = {36: "box", 192: "cylinder", 864: "sphere"}
    parts = []
    try:
        for node in doc["nodes"]:
            prim = doc["meshes"][node["mesh"]]["primitives"][0]
            count = doc["accessors"][prim["attributes"]["POSITION"]]["count"]
            linear = doc["materials"][prim["material"]]["pbrMetallicRoughness"]["baseColorFactor"][:3]
            rgb = [round(255 * (12.92 * v if v <= .0031308 else 1.055 * v**(1/2.4) - .055)) for v in linear]
            parts.append({"shape": counts[count], "color": "#" + "".join(f"{c:02X}" for c in rgb),
                          "position": node["translation"], "size": node["scale"]})
        return parts if build_glb(parts) == content else None
    except (IndexError, KeyError, TypeError, ValueError, OverflowError):
        return None


def base_frame(doc, binary):
    """Default-scene world bounds, including nested Blender transforms and instancing."""
    _, descriptors = accessors(doc, binary)
    mesh_corners = {}
    identity = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]

    def local_matrix(node):
        if "matrix" in node:
            return node["matrix"]
        x, y, z, w = node.get("rotation", [0, 0, 0, 1])
        sx, sy, sz = node.get("scale", [1, 1, 1])
        return [
            sx*(1-2*(y*y+z*z)), sx*2*(x*y+z*w), sx*2*(x*z-y*w), 0,
            sy*2*(x*y-z*w), sy*(1-2*(x*x+z*z)), sy*2*(y*z+x*w), 0,
            sz*2*(x*z+y*w), sz*2*(y*z-x*w), sz*(1-2*(x*x+y*y)), 0,
            *node.get("translation", [0, 0, 0]), 1]

    scene = doc["scenes"][doc.get("scene", 0)]
    stack = [(i, identity) for i in scene["nodes"]]
    lower, upper = [math.inf]*3, [-math.inf]*3
    while stack:
        index, parent = stack.pop()
        node = doc["nodes"][index]
        local = local_matrix(node)
        world = [sum(parent[k*4+r]*local[c*4+k] for k in range(4)) for c in range(4) for r in range(4)]
        stack.extend((child, world) for child in node.get("children", []))
        for prim in doc["meshes"][node["mesh"]]["primitives"] if "mesh" in node else ():
            key = prim["attributes"]["POSITION"]
            if key not in mesh_corners:
                _, _, count, start, stride, unpacker = descriptors[key]
                lo, hi = [math.inf]*3, [-math.inf]*3
                for n in range(count):
                    xyz = unpacker.unpack_from(binary, start+n*stride)
                    lo = list(map(min, lo, xyz))
                    hi = list(map(max, hi, xyz))
                mesh_corners[key] = [(x,y,z,1) for x in (lo[0],hi[0]) for y in (lo[1],hi[1]) for z in (lo[2],hi[2])]
            for point in mesh_corners[key]:
                dest = [sum(world[c*4+r]*point[c] for c in range(4)) for r in range(3)]
                lower, upper = list(map(min, lower, dest)), list(map(max, upper, dest))
    center = [(lo+hi)/2 for lo,hi in zip(lower, upper)]
    extents = [hi-lo for lo,hi in zip(lower, upper)]
    scale = max(extents)/2 or 1
    if not all(math.isfinite(x) and abs(x) <= 1e15 for x in [*center, scale]):
        raise ValueError("原模型坐标范围过大，无法放置装饰")
    return center, scale, [round(v/scale, 4) for v in extents]


def append_parts(base, parts):
    """Append new primitives to the default scene while preserving every imported resource and index."""
    if not parts:
        return bytes(base)
    original, original_bin = chunks(base)
    center, scale, _ = base_frame(original, original_bin)
    added, added_bin = chunks(build_glb(parts))
    binary = bytes(original_bin) + b"\x00" * (-len(original_bin) % 4)
    offsets = {key: len(original.setdefault(key, []))
               for key in ("bufferViews", "accessors", "materials", "meshes", "nodes")}
    for view in added["bufferViews"]:
        view["byteOffset"] += len(binary)
    for acc in added["accessors"]:
        acc["bufferView"] += offsets["bufferViews"]
    for mesh in added["meshes"]:
        for prim in mesh["primitives"]:
            prim["material"] += offsets["materials"]
            prim["attributes"] = {key: val + offsets["accessors"] for key, val in prim["attributes"].items()}
    for node in added["nodes"]:
        node["mesh"] += offsets["meshes"]
    for key in offsets:
        original[key].extend(added[key])
    scene = original["scenes"][original.get("scene", 0)]
    children = list(range(offsets["nodes"], len(original["nodes"])))
    scene["nodes"].append(len(original["nodes"]))
    original["nodes"].append({"name": "Memowe decorations", "children": children,
                              "translation": center, "scale": [scale]*3})
    binary += bytes(added_bin)
    original["buffers"][0]["byteLength"] = len(binary)
    return pack_glb(original, binary)
