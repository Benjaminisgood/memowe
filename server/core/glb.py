"""Validate the bounded, self-contained static glTF profile used by mobile landmarks."""
import io
import json
import math
import struct

from PIL import Image, UnidentifiedImageError


MAX_BYTES = 12 * 1024 * 1024
MAX_JSON = 1024 * 1024
MAX_VERTICES = 250_000
MAX_TRIANGLES = 400_000
MAX_PIXELS = 16_777_216
COMPONENTS = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2),
              5125: ("I", 4), 5126: ("f", 4)}
SIZES = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
EXTENSIONS = {
    "KHR_materials_unlit", "KHR_materials_clearcoat", "KHR_materials_specular",
    "KHR_materials_ior", "KHR_materials_transmission", "KHR_materials_sheen",
    "KHR_materials_volume", "KHR_materials_iridescence", "KHR_materials_emissive_strength",
    "KHR_materials_anisotropy", "KHR_materials_dispersion", "KHR_texture_transform",
}


def check(condition, message="GLB 内部结构无效"):
    if not condition:
        raise ValueError(message)


def integer(value, minimum=0, maximum=None):
    check(type(value) is int and value >= minimum and (maximum is None or value <= maximum))
    return value


def items(obj, key, maximum, minimum=0):
    rows = obj.get(key, [])
    check(isinstance(rows, list) and minimum <= len(rows) <= maximum,
          "GLB 资源数量无效或超过上限")
    check(all(isinstance(row, dict) for row in rows))
    return rows


def at(rows, index):
    return rows[integer(index, maximum=len(rows) - 1)]


def inspect_json(doc):
    # Bound work before interpreting any buffer, URI, plugin or image.
    stack = [(doc, 0)]
    count = 0
    while stack:
        obj, depth = stack.pop()
        count += 1
        check(depth <= 64 and count <= 160_000, "GLB 结构过于复杂")
        if isinstance(obj, dict):
            check(not {"uri", "url"} & obj.keys(), "请嵌入全部纹理和网格，模型不能引用外部资源")
            extensions = obj.get("extensions", {})
            check(isinstance(extensions, dict) and extensions.keys() <= EXTENSIONS, "模型含不支持的扩展")
            stack.extend((v, depth + 1) for v in obj.values())
        elif isinstance(obj, list):
            stack.extend((v, depth + 1) for v in obj)
        elif isinstance(obj, float):
            check(math.isfinite(obj), "模型包含无效数值")


def chunks(data):
    check(28 <= len(data) <= MAX_BYTES, "GLB 文件大小须在 12 MiB 以内")
    magic, version, length = struct.unpack_from("<4sII", data)
    check(magic == b"glTF" and version == 2 and length == len(data), "需要完整的 glTF 2.0 二进制文件")
    json_size, tag = struct.unpack_from("<I4s", data, 12)
    end = 20 + json_size
    check(tag == b"JSON" and 0 < json_size <= MAX_JSON and json_size % 4 == 0 and end + 8 <= length)
    binary_size, tag = struct.unpack_from("<I4s", data, end)
    check(tag == b"BIN\x00" and binary_size % 4 == 0 and end + 8 + binary_size == length,
          "GLB 需要包含一个内嵌二进制数据块")
    doc = json.loads(data[20:end].decode("utf-8"))
    check(isinstance(doc, dict) and isinstance(doc.get("asset"), dict) and doc["asset"].get("version") == "2.0")
    inspect_json(doc)
    for key in ("extensionsUsed", "extensionsRequired"):
        ext = doc.get(key, [])
        check(isinstance(ext, list) and all(isinstance(x, str) and x in EXTENSIONS for x in ext),
              "请导出常规、未经压缩的静态 GLB")
    check(not any(doc.get(k) for k in ("animations", "skins")), "地点模型请导出为静态网格")
    binary = memoryview(data)[end + 8:]
    buf = items(doc, "buffers", 1, 1)[0]
    n = integer(buf.get("byteLength"), 1, binary_size)
    check(binary_size - n <= 3)
    return doc, binary[:n]


def accessors(doc, binary):
    views = items(doc, "bufferViews", 2048, 1)
    for view in views:
        check(view.get("buffer") == 0)
        offset = integer(view.get("byteOffset", 0))
        length = integer(view.get("byteLength"), 1)
        check(offset + length <= len(binary))
        if "byteStride" in view:
            check(integer(view["byteStride"], 4, 252) % 4 == 0)
    descriptors = []
    expanded = 0
    for acc in items(doc, "accessors", 4096, 1):
        check("sparse" not in acc, "请导出为普通静态网格")
        view = at(views, acc.get("bufferView"))
        check(acc.get("type") in SIZES and acc.get("componentType") in COMPONENTS)
        element = acc["componentType"]
        fmt, size = COMPONENTS[element]
        dims = SIZES[acc["type"]]
        width = dims * size
        stride = view.get("byteStride", width)
        n = integer(acc.get("count"), 1, MAX_TRIANGLES * 3)
        offset = integer(acc.get("byteOffset", 0))
        start = view.get("byteOffset", 0) + offset
        check(start % size == 0 and stride >= width and
              offset + (n - 1) * stride + width <= view["byteLength"], "网格数据范围无效")
        expanded += width * n
        check(expanded <= 32 * 1024 * 1024, "展开后的网格过大")
        descriptors.append((element, dims, n, start, stride, struct.Struct("<" + fmt*dims)))
    return views, descriptors


def mesh_sizes(doc, binary, descs):
    materials = items(doc, "materials", 512)
    result = []
    total_faces = total_vertices = 0
    for mesh in items(doc, "meshes", 512, 1):
        faces = vertices = 0
        for prim in items(mesh, "primitives", 128, 1):
            check(prim.get("mode", 4) == 4 and "targets" not in prim, "模型只支持静态三角面网格")
            attrs = prim.get("attributes")
            check(isinstance(attrs, dict) and 0 < len(attrs) <= 16)
            elem, dims, n, offset, stride, values = at(descs, attrs.get("POSITION"))
            check(elem == 5126 and dims == 3 and n <= MAX_VERTICES)
            for idx in attrs.values():
                check(at(descs, idx)[2] == n)
            if "material" in prim:
                at(materials, prim["material"])
            points = n
            if "indices" in prim:
                itype, idims, points, start, step, value = at(descs, prim["indices"])
                check(itype in (5121, 5123, 5125) and idims == 1)
            check(points % 3 == 0)
            vertices += n
            faces += points // 3
            check(total_faces + faces <= MAX_TRIANGLES and total_vertices + vertices <= MAX_VERTICES,
                  "模型超过 25 万顶点或 40 万三角面")
            if "indices" in prim:
                check(all(value.unpack_from(binary, start + i * step)[0] < n for i in range(points)),
                      "三角面引用了不存在的顶点")
            check(all(all(math.isfinite(v) for v in values.unpack_from(binary, offset + i * stride))
                      for i in range(n)), "模型坐标不是有效数字")
        total_faces += faces
        total_vertices += vertices
        result.append((vertices, faces))
    return result


def inspect_nodes(doc, meshes):
    nodes = items(doc, "nodes", 2048, 1)
    parents = set()
    edges = []
    vertices = triangles = 0
    for node in nodes:
        children = node.get("children", [])
        check(isinstance(children, list) and len(children) <= len(nodes))
        for i in children:
            at(nodes, i)
            check(i not in parents, "场景节点有多个父级")
            parents.add(i)
        edges.append(children)
        if "mesh" in node:
            v, f = at(meshes, node["mesh"])
            vertices += v
            triangles += f
        for key, n in (("translation", 3), ("scale", 3), ("rotation", 4), ("matrix", 16)):
            if key in node:
                vector = node[key]
                check(isinstance(vector, list) and len(vector) == n and
                      all(type(x) in (int, float) and abs(x) <= 1e15 for x in vector))
        check(vertices <= MAX_VERTICES and triangles <= MAX_TRIANGLES, "场景实例的网格总量过大")
    roots = set(range(len(nodes))) - parents
    visited = set()
    todo = [(root, 0) for root in roots]
    while todo:
        i, depth = todo.pop()
        check(i not in visited and depth < 64, "场景节点过深或包含循环")
        visited.add(i)
        todo.extend((c, depth + 1) for c in edges[i])
    check(len(visited) == len(nodes) and triangles > 0, "需要有效的可渲染网格")
    scenes = items(doc, "scenes", 64, 1)
    at(scenes, doc.get("scene", 0))
    for scene in scenes:
        members = scene.get("nodes", [])
        check(isinstance(members, list) and all(type(i) is int and i in roots for i in members))
        check(len(set(members)) == len(members))
    default_roots = scenes[doc.get("scene", 0)].get("nodes", [])
    todo = list(default_roots)
    while todo:
        i = todo.pop()
        if "mesh" in nodes[i]:
            return
        todo.extend(edges[i])
    raise ValueError("默认场景没有可见网格")


def inspect_images(doc, binary, views):
    images = items(doc, "images", 32)
    pixels = 0
    for image in images:
        view = at(views, image.get("bufferView"))
        start = view.get("byteOffset", 0)
        mime = image.get("mimeType")
        check(mime in ("image/png", "image/jpeg"), "纹理仅支持内嵌 PNG 或 JPEG")
        with Image.open(io.BytesIO(binary[start:start + view["byteLength"]])) as bitmap:
            check(bitmap.format == {"image/png": "PNG", "image/jpeg": "JPEG"}[mime])
            pixels += bitmap.width * bitmap.height
            check(max(bitmap.size) <= 4096 and pixels <= MAX_PIXELS, "纹理超过 4096 像素边长或总像素上限")
            bitmap.load()
    samplers = items(doc, "samplers", 128)
    textures = items(doc, "textures", 64)
    for texture in textures:
        at(images, texture.get("source"))
        if "sampler" in texture:
            at(samplers, texture["sampler"])
    for material in doc.get("materials", []):
        containers = [material]
        while containers:
            for key, value in containers.pop().items():
                if key.endswith("Texture"):
                    check(isinstance(value, dict))
                    at(textures, value.get("index"))
                if isinstance(value, dict):
                    containers.append(value)


def validate_glb(data):
    try:
        doc, binary = chunks(data)
        views, descs = accessors(doc, binary)
        inspect_nodes(doc, mesh_sizes(doc, binary, descs))
        inspect_images(doc, binary, views)
    except (UnicodeError, json.JSONDecodeError, AttributeError, TypeError, KeyError, IndexError, struct.error,
            UnidentifiedImageError, Image.DecompressionBombError, RecursionError, OSError, OverflowError) as exc:
        raise ValueError("GLB 内容损坏或结构不受支持") from exc
