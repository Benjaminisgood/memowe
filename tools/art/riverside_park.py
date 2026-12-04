"""Cutaway river walk, with an accessible lookout deck, trail and park furniture."""

import math

from residents import empty
from toy_mesh import box, bush, disk, ell, flower, line, mesh, rod, torus, tree


def bench(x, y):
    for dx in (-0.61, 0.61):
        box("Cast bench foot", (x + dx, y, 0.232), (0.105, 0.43, 0.465), "spruce", 0.026)
    for dy in (-0.15, 0.02, 0.19):
        box("Bench slat", (x, y + dy, 0.48), (1.66, 0.137, 0.087), "oak", 0.032)
    for dx in (-0.63, 0.63):
        rod("Backrest bracket", (x + dx, y + 0.16, 0.28), (x + dx, y + 0.23, 0.96), 0.047, "spruce")
    for h in (0.70, 0.88):
        box("Timber backrest", (x, y + 0.204, h), (1.64, 0.083, 0.144), "oak", 0.034)


def lamp(x, y):
    disk("Lamp footing", (x, y, 0.074), 0.19, 0.148, "pine")
    disk("Lamp standard", (x, y, 0.915), 0.064, 1.73, "spruce", r2=0.044)
    line(
        "Lamp bracket",
        [(x, y, 1.69), (x + 0.06, y, 1.96), (x + 0.29, y, 1.97), (x + 0.35, y, 1.87)],
        0.044,
        "pine",
    )
    disk("Lantern hat", (x + 0.35, y, 1.84), 0.185, 0.104, "spruce", r2=0.066)
    ell("Opal lantern", (x + 0.35, y, 1.696), (0.133, 0.133, 0.177), "wax")
    disk("Lantern ferrule", (x + 0.35, y, 1.558), 0.067, 0.05, "brass")


def bicycle(x, y):
    for dx in (-0.31, 0.31):
        torus("Bicycle tire", (x + dx, y, 0.294), 0.254, 0.032, "navy", (math.pi / 2, 0, 0))
        for k in range(6):
            a = k * math.pi / 6
            rod(
                "Spoke",
                (x + dx - 0.244 * math.cos(a), y, 0.294 - 0.244 * math.sin(a)),
                (x + dx + 0.244 * math.cos(a), y, 0.294 + 0.244 * math.sin(a)),
                0.009,
                "cream",
            )
    pts = [
        (x - 0.31, y - 0.033, 0.294),
        (x - 0.11, y - 0.033, 0.61),
        (x + 0.09, y - 0.033, 0.286),
        (x - 0.31, y - 0.033, 0.294),
    ]
    for a, b in zip(pts, pts[1:]):
        rod("Enamel frame", a, b, 0.033, "coral")
    for a, b in [
        ((-0.11, 0.61), (0.24, 0.63)),
        ((0.09, 0.286), (0.24, 0.63)),
        ((0.31, 0.294), (0.20, 0.76)),
    ]:
        rod(
            "Enamel frame", (x + a[0], y - 0.033, a[1]), (x + b[0], y - 0.033, b[1]), 0.030, "coral"
        )
    box("Leather saddle", (x - 0.12, y, 0.674), (0.206, 0.12, 0.057), "cocoa", 0.028)
    rod("Handlebar", (x + 0.20, y - 0.15, 0.773), (x + 0.20, y + 0.14, 0.773), 0.024, "pine")
    for dx in (-0.46, 0.44):
        disk("Bike rack", (x + dx, y + 0.12, 0.21), 0.03, 0.42, "pine")


def riverside_park():
    root = empty("RiversidePark", (0, 0, 0))
    box("Grassy embankment", (-0.79, 0, -0.142), (7.77, 8.72, 0.23), "grass", 0.10)
    box("River bank base", (0, 0, -0.362), (9.40, 8.74, 0.41), "earth", 0.16)
    box("River", (3.73, 0, -0.158), (1.92, 8.49, 0.092), "aqua", 0.037)
    for i in range(8):
        y = -3.60 + i * 1.04
        ell(
            "River stone",
            (2.93 + (i % 3) * 0.053, y, -0.083),
            (0.17, 0.36, 0.12),
            "sand",
            rotation=(0, 0, (-1) ** i * 0.30),
        )
        line(
            "Current",
            [(3.49, y, -0.104), (3.66, y + 0.13, -0.102), (3.88, y + 0.14, -0.103)],
            0.016,
            "mint",
        )
    # A ribbon of packed sand. A toy boardwalk intersects it at the riverside.
    trail = [
        (-0.08, -4.27),
        (-0.48, -3),
        (-0.61, -1.8),
        (-0.37, -0.38),
        (0.13, 1.12),
        (0.44, 2.42),
        (0.63, 4.27),
    ]
    vs = []
    width = 0.71
    for idx, (x, y) in enumerate(trail):
        l = trail[max(0, idx - 1)]
        r = trail[min(len(trail) - 1, idx + 1)]
        dx, dy = r[0] - l[0], r[1] - l[1]
        length = math.hypot(dx, dy)
        nx, ny = dy / length * width, -dx / length * width
        vs.extend([(x - nx, y - ny, 0.014), (x + nx, y + ny, 0.014)])
    mesh(
        "Winding path",
        vs,
        [(2 * i, 2 * i + 1, 2 * i + 3, 2 * i + 2) for i in range(len(trail) - 1)],
        "sand",
    )
    for i in range(14):
        box(
            "Lookout board",
            (1.68 + (i - 6.5) * 0.225, 1.42, 0.012),
            (0.217, 1.65, 0.049),
            "oak",
            0.012,
        )
    for x in [1.02, 1.92, 2.85]:
        for y in (0.62, 2.22):
            box("Deck post", (x, y, 0.386), (0.092, 0.095, 0.76), "wood", 0.027)
    for y in (0.62, 2.22):
        rod("Deck rail", (1.02, y, 0.71), (2.85, y, 0.71), 0.045, "oak")
    rod("Deck rail", (2.85, 0.62, 0.71), (2.85, 2.22, 0.71), 0.045, "oak")
    for x, y, h, col in [
        (-3.40, 2.83, 2.46, "leaf"),
        (-2.59, 3.46, 1.62, "mint"),
        (-3.72, -2.19, 1.79, "leaf"),
        (1.78, 3.34, 1.53, "mint"),
    ]:
        tree(x, y, 0, h, col)
    bench(-2.08, 0.67)
    bench(-2.02, -2.72)
    bicycle(1.22, -2.46)
    lamp(-1.55, -1.07)
    lamp(1.15, 2.79)
    for x, y in [
        (-3.73, 0.75),
        (-3.56, 1.19),
        (1.76, -0.22),
        (2.23, -0.45),
        (-2.57, 2.38),
        (-3.68, -3.01),
    ]:
        bush(x, y, 0.008, 0.33, "spruce")
    for x, y in [
        (-1.43, 1.80),
        (-1.66, 1.85),
        (-1.60, 1.65),
        (2.36, -1.84),
        (2.22, -1.77),
        (1.04, -3.34),
    ]:
        flower(x, y, 0.046, "coral")
    # A real modeled, weathered postcard sign marking the shared memory.
    for x in (-2.69, -2.11):
        rod("Map signpost", (x, -0.36, 0.0), (x, -0.36, 1.29), 0.051, "wood")
    box("Map frame", (-2.40, -0.36, 1.17), (0.88, 0.094, 0.62), "wood", 0.057)
    box("Map paper", (-2.40, -0.42, 1.17), (0.765, 0.03, 0.506), "wax", 0.029)
    line(
        "Drawn river",
        [
            (-2.67, -0.442, 1.30),
            (-2.53, -0.443, 1.28),
            (-2.38, -0.444, 1.09),
            (-2.11, -0.442, 1.04),
        ],
        0.025,
        "sea",
    )
    disk("Map marker", (-2.45, -0.459, 1.19), 0.066, 0.022, "coral", rotation=(math.pi / 2, 0, 0))
    empty("MemoweSpawn", (-0.28, -3.43, 0))
    empty("MemoweMemory", (-2.42, -0.65, 1.16))
    for name, cx, cz, sx, sz in (
        ("River", 3.92, 0, 1.74, 8.7),
        ("NorthBench", -2.08, -0.67, 1.72, 0.60),
        ("SouthBench", -2.02, 2.72, 1.72, 0.6),
        ("Sign", -2.40, 0.36, 0.88, 0.15),
        ("TreeNorth", -3.4, -2.83, 0.42, 0.43),
        ("TreeSouth", -3.72, 2.19, 0.39, 0.42),
    ):
        marker = empty("MemoweBlock_" + name, (cx, -cz, 0))
        marker["walkBounds"] = [cx - sx / 2, cz - sz / 2, cx + sx / 2, cz + sz / 2]
    root["walkBounds"] = [-4.36, -4.02, 4.36, 4.02]
    root["units"] = "metres"
    import bpy

    for o in list(bpy.context.scene.objects):
        if o != root and o.parent is None:
            o.parent = root
    return root
