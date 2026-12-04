"""Original miniature buildings, modeled around the center of each land tile."""

import math
from toy_mesh import (
    box,
    bush,
    capsule,
    disk,
    ell,
    flower,
    island,
    lathe,
    line,
    mesh,
    rod,
    soft_edges,
    torus,
    tree,
)


def window(x, y, z, w, h, pane="glass", trim="cream"):
    box("Window frame", (x, y, z), (w, 0.065, h), trim, 0.035)
    box("Glazing", (x, y - 0.04, z), (w - 0.10, 0.038, h - 0.10), pane, 0.025)
    box("Glazing bar", (x, y - 0.068, z), (0.034, 0.03, h - 0.075), trim, 0.012)


def gable(x, y, z, width, depth, height, rise, wall, roof):
    box("Plaster cottage", (x, y, z + height / 2), (width, depth, height), wall)
    a, b = width * 0.5, depth * 0.5
    p = [
        (x + dx, y + dy, z + height + dz)
        for dy in (-b, b)
        for dx, dz in [(-a, -0.05), (a, -0.05), (0, rise)]
    ]
    soft_edges(
        mesh(
            "Gable walls", p, [(0, 1, 2), (5, 4, 3), (3, 4, 1, 0), (4, 5, 2, 1), (5, 3, 0, 2)], wall
        ),
        0.022,
    )
    over = 0.14
    span = a + over
    peak = z + height + rise + 0.04
    slope = math.atan2(rise, a)
    length = span / math.cos(slope)
    for side in (-1, 1):
        bx = x + side * span / 2
        box(
            "Tiled roof",
            (bx, y, peak - span / 2 * math.tan(slope)),
            (length, depth + 0.25, 0.13),
            roof,
            0.055,
            (0, side * slope, 0),
        )
        for i in range(1, 4):
            d = span * i / 4
            box(
                "Raised tile row",
                (x + side * d, y, peak - d * math.tan(slope) + 0.057),
                (0.058, depth + 0.27, 0.056),
                roof,
                0.025,
                (0, side * slope, 0),
            )
    capsule(
        "Ridge cap", (x, y - b - 0.10, peak + 0.04), (x, y + b + 0.10, peak + 0.04), 0.083, roof
    )


def ramen():
    z = island(1.42, 1.02, "sand")
    box("Noodle shop", (-0.04, 0.10, z + 0.54), (1.68, 1.14, 1.08), "wax", 0.10)
    box("Shop plinth", (-0.04, 0.10, z + 0.075), (1.74, 1.18, 0.15), "wood", 0.045)
    box("Copper roof", (-0.04, 0.10, z + 1.14), (1.93, 1.4, 0.18), "red", 0.085)
    box("Roof cap", (-0.04, 0.10, z + 1.24), (1.82, 1.33, 0.10), "coral", 0.05)
    window(-0.39, -0.505, z + 0.55, 0.78, 0.67, "sea", "wood")
    box("Door", (0.46, -0.488, z + 0.41), (0.43, 0.095, 0.81), "wood")
    box("Door glass", (0.46, -0.552, z + 0.51), (0.31, 0.035, 0.48), "glass", 0.02)
    box("Wooden serving counter", (-0.37, -0.64, z + 0.38), (0.96, 0.29, 0.10), "oak", 0.035)
    for x in (-0.67, -0.37, -0.07):
        rod("Curtain line", (x, -0.64, z + 0.93), (x, -0.81, z + 0.82), 0.075, "pine")
        box("Noren", (x, -0.758, z + 0.79), (0.277, 0.07, 0.25), "spruce", 0.033)
        disk(
            "Embroidered roundel",
            (x, -0.805, z + 0.80),
            0.040,
            0.012,
            "wax",
            rotation=(math.pi / 2, 0, 0),
        )
    # A large red porcelain bowl is readable at map scale without a text label.
    c = (-0.02, 0.12, z + 1.25)
    lathe(
        "Porcelain bowl",
        c,
        [
            (0.16, 0),
            (0.22, 0.035),
            (0.35, 0.15),
            (0.46, 0.34),
            (0.48, 0.39),
            (0.43, 0.39),
            (0.35, 0.26),
            (0.15, 0.18),
        ],
        "coral",
    )
    torus("Ivory rim", (c[0], c[1], c[2] + 0.39), 0.453, 0.037, "cream")
    ell("Miso", (c[0], c[1], c[2] + 0.35), (0.425, 0.425, 0.053), "marigold")
    for offset in (-0.09, 0.04):
        line(
            "Noodles",
            [
                (-0.29, offset + 0.08, c[2] + 0.39),
                (-0.16, offset - 0.025, c[2] + 0.395),
                (0.0, offset + 0.08, c[2] + 0.394),
                (0.18, offset, c[2] + 0.392),
            ],
            0.019,
            "wax",
        )
    ell("Egg white", (-0.22, 0.24, c[2] + 0.44), (0.15, 0.044, 0.17), "white", (-0.25, -0.35, 0))
    ell("Yolk", (-0.22, 0.195, c[2] + 0.44), (0.084, 0.025, 0.095), "marigold")
    for x in (0.12, 0.23):
        rod("Chopstick", (x, 0.18, c[2] + 0.30), (x + 0.22, 0.36, c[2] + 0.89), 0.026, "oak")
    for x in (-0.84, 0.78):
        rod("Lantern hook", (x, -0.43, z + 1.12), (x, -0.61, z + 1.12), 0.025, "cocoa")
        ell("Paper lantern", (x, -0.60, z + 0.86), (0.137, 0.13, 0.205), "coral")
        for k in (-0.15, 0.15):
            disk("Lantern trim", (x, -0.60, z + 0.86 + k), 0.092, 0.05, "wax")
    for x in (-0.56, -0.14):
        disk("Stool foot", (x, -0.82, z + 0.10), 0.075, 0.20, "wood")
        disk("Stool cushion", (x, -0.82, z + 0.22), 0.13, 0.09, "red")
    bush(1.06, 0.23, z, 0.24)


def park():
    z = island(1.47, 1.04)
    tree(-0.56, 0.13, z, 1.48, "leaf")
    tree(0.11, 0.58, z, 1.12, "mint")
    ell("Little pond", (0.64, 0.13, z + 0.016), (0.49, 0.31, 0.047), "aqua", rotation=(0, 0, 0.21))
    line(
        "Ripple",
        [(0.51, 0.00, z + 0.062), (0.62, -0.022, z + 0.066), (0.75, 0.00, z + 0.062)],
        0.013,
        "cream",
    )
    for x in (-0.44, 0.25):
        box("Bench foot", (x, -0.48, z + 0.16), (0.09, 0.26, 0.32), "spruce", 0.026)
    for y in (-0.62, -0.45):
        box("Seat slat", (-0.11, y, z + 0.34), (0.98, 0.135, 0.082), "oak", 0.027)
    for x in (-0.45, 0.24):
        rod("Bench post", (x, -0.38, z + 0.19), (x, -0.32, z + 0.64), 0.041, "spruce")
    for h in (0.46, 0.60):
        box("Back slat", (-0.11, -0.34, z + h), (0.98, 0.07, 0.105), "oak", 0.027)
    for x, y in ((0.66, -0.5), (0.92, -0.32), (0.99, -0.04)):
        ell("Stone", (x, y, z + 0.011), (0.13, 0.086, 0.037), "cream", rotation=(0, 0, 0.45))
    for k, (x, y) in enumerate([(-1.02, -0.28), (-0.96, -0.42), (-1.09, -0.12), (0.27, 0.79)]):
        flower(x, y, z + 0.07, ["cream", "coral", "lilac", "white"][k])


def cinema():
    z = island(1.36, 1.02, "sand")
    box("Cinema", (-0.03, 0.12, z + 0.67), (1.70, 1.04, 1.34), "iris", 0.14)
    box("Parapet", (-0.03, 0.12, z + 1.32), (1.80, 1.12, 0.17), "lilac", 0.08)
    for x in (-0.35, 0.29):
        window(x, -0.443, z + 0.45, 0.52, 0.75, "denim", "cream")
    box("Ticket canopy", (-0.02, -0.56, z + 0.99), (1.81, 0.49, 0.27), "red", 0.12)
    box("Lightbox", (-0.02, -0.804, z + 1.0), (1.59, 0.085, 0.18), "wax", 0.064)
    for x in (-0.64, -0.39, -0.14, 0.11, 0.36, 0.61):
        ell("Marquee lamp", (x, -0.852, z + 1.0), (0.032, 0.016, 0.032), "white")
    # A perforated film reel and an unwinding ribbon make the cinema legible.
    reel = (0.01, 0.16, z + 1.74)
    disk("Film reel", reel, 0.41, 0.15, "brass", rotation=(math.pi / 2, 0, -0.08))
    disk("Reel face", (0, 0.067, z + 1.74), 0.37, 0.035, "wax", rotation=(math.pi / 2, 0, -0.08))
    for k in range(5):
        a = k * math.tau / 5 + 0.23
        ell(
            "Reel cutout",
            (math.cos(a) * 0.224, 0.042, z + 1.74 + math.sin(a) * 0.224),
            (0.087, 0.027, 0.083),
            "wine",
        )
    line(
        "Spooling film",
        [
            (0.30, 0.12, z + 1.95),
            (0.56, 0.12, z + 1.83),
            (0.62, 0.08, z + 1.49),
            (0.89, 0.05, z + 1.43),
        ],
        0.047,
        "wine",
    )
    box("Poster case", (0.85, -0.13, z + 0.71), (0.10, 0.42, 0.59), "marigold", 0.04)
    for x in (-0.75, 0.70):
        ell("Velvet rope finial", (x, -0.75, z + 0.37), (0.063, 0.063, 0.07), "brass")
    for x in (-0.75, 0.70):
        rod("Brass post", (x, -0.75, z + 0.04), (x, -0.75, z + 0.33), 0.038, "brass")


def home():
    z = island(1.42, 1.01)
    gable(-0.07, 0.13, z, 1.34, 1.10, 0.94, 0.46, "cream", "spruce")
    box("Chimney", (0.31, 0.32, z + 1.30), (0.26, 0.25, 0.51), "coral", 0.038)
    box("Chimney cap", (0.31, 0.32, z + 1.60), (0.32, 0.29, 0.12), "red", 0.04)
    box("Door", (0.14, -0.461, z + 0.38), (0.37, 0.09, 0.75), "coral", 0.088)
    ell("Door knob", (0.25, -0.52, z + 0.38), (0.035, 0.035, 0.035), "brass")
    window(-0.38, -0.461, z + 0.59, 0.36, 0.37, "glass")
    disk(
        "Loft window",
        (-0.07, -0.452, z + 1.07),
        0.131,
        0.095,
        "brass",
        rotation=(math.pi / 2, 0, 0),
    )
    disk("Loft glass", (-0.07, -0.512, z + 1.07), 0.087, 0.023, "sea", rotation=(math.pi / 2, 0, 0))
    for i in range(3):
        ell(
            "Doorstep", (0.13 + i * 0.055, -0.55 - i * 0.135, z + 0.018), (0.16, 0.1, 0.049), "sand"
        )
    tree(-0.90, 0.22, z, 0.83, "leaf")
    for x, y in ((0.75, 0.17), (0.84, -0.27)):
        bush(x, y, z, 0.24)
    for x in (0.64, 0.86, 1.06):
        box("Garden picket", (x, -0.45, z + 0.15), (0.077, 0.079, 0.31), "white", 0.036)
    box("Fence rail", (0.86, -0.43, z + 0.18), (0.53, 0.045, 0.057), "white", 0.02)


def station():
    z = island(1.50, 1.00, "sand")
    for x in (-1.04, -0.76, -0.48, -0.2, 0.08, 0.36, 0.64, 0.92, 1.13):
        box("Sleeper", (x, -0.36, z + 0.027), (0.115, 0.83, 0.065), "wood", 0.025)
    for y in (-0.69, -0.09):
        box("Rail", (0, y, z + 0.08), (2.53, 0.065, 0.088), "navy", 0.025)
    box("Coach chassis", (-0.07, -0.38, z + 0.36), (1.72, 0.52, 0.16), "navy", 0.072)
    for x in (-0.64, 0.48):
        for y in (-0.66, -0.10):
            disk("Wheel", (x, y, z + 0.25), 0.149, 0.08, "navy", rotation=(math.pi / 2, 0, 0))
            disk(
                "Wheel hub",
                (x, y - 0.036, z + 0.25),
                0.061,
                0.024,
                "brass",
                rotation=(math.pi / 2, 0, 0),
            )
    box("Tram body", (-0.07, -0.38, z + 0.62), (1.72, 0.58, 0.44), "coral", 0.13)
    box("Cabin", (-0.07, -0.38, z + 0.90), (1.52, 0.53, 0.42), "wax", 0.095)
    for x in (-0.59, -0.23, 0.13, 0.45):
        box("Tram side window", (x, -0.653, z + 0.92), (0.253, 0.038, 0.232), "glass", 0.042)
    box("Cab windscreen", (0.70, -0.38, z + 0.93), (0.042, 0.38, 0.22), "glass", 0.050)
    box("Tram roof", (-0.07, -0.38, z + 1.14), (1.70, 0.66, 0.15), "spruce", 0.069)
    for x in (-0.71, 0.57):
        ell("Tram headlight", (x, -0.679, z + 0.63), (0.055, 0.022, 0.055), "cream")
    box("Platform", (0, 0.51, z + 0.085), (1.97, 0.60, 0.17), "oak", 0.08)
    for x in (-0.85, 0.79):
        rod("Shelter post", (x, 0.52, z + 0.16), (x, 0.52, z + 1.32), 0.054, "spruce")
    box("Platform canopy", (-0.01, 0.54, z + 1.4), (2.15, 0.72, 0.16), "sea", 0.075)
    disk(
        "Station clock", (-0.57, 0.12, z + 1.40), 0.17, 0.10, "brass", rotation=(math.pi / 2, 0, 0)
    )
    disk(
        "Clock dial", (-0.57, 0.055, z + 1.40), 0.141, 0.035, "white", rotation=(math.pi / 2, 0, 0)
    )
    line(
        "Clock hands",
        [(-0.57, 0.026, z + 1.51), (-0.57, 0.024, z + 1.40), (-0.49, 0.023, z + 1.43)],
        0.014,
        "navy",
    )


def museum():
    z = island(1.41, 1.04, "sand")
    box("Museum", (0.0, 0.20, z + 0.54), (1.53, 1.00, 1.08), "cream", 0.09)
    box("Roof cornice", (0, 0.18, z + 1.08), (1.69, 1.14, 0.15), "brass", 0.06)
    disk("Dome drum", (0.0, 0.21, z + 1.22), 0.47, 0.25, "wax", bevel=0.05)
    ell("Oxidised copper dome", (0, 0.21, z + 1.33), (0.53, 0.51, 0.43), "sea")
    disk("Cupola", (0, 0.21, z + 1.76), 0.12, 0.17, "cream")
    disk("Spire", (0, 0.21, z + 1.93), 0.11, 0.19, "brass", r2=0.02)
    for x in (-0.58, -0.20, 0.20, 0.58):
        disk("Portico column", (x, -0.42, z + 0.52), 0.079, 0.90, "white", vertices=20, bevel=0.02)
        for h in (0.13, 0.93):
            disk("Column capital", (x, -0.42, z + h), 0.118, 0.09, "wax")
    box("Portico", (0.0, -0.41, z + 1.04), (1.59, 0.47, 0.13), "cream", 0.045)
    for i in range(3):
        box(
            "Step",
            (0, -0.51 - i * 0.107, z + 0.115 - i * 0.035),
            (1.53 + i * 0.08, 0.23, 0.13 - i * 0.03),
            "cream",
            0.036,
        )
    bush(-0.96, 0.11, z, 0.25)
    bush(0.94, 0.06, z, 0.25)


def landmark():
    z = island(1.19, 0.94, "grass")
    x, y = -0.11, 0.06
    disk("Lighthouse footing", (x, y, z + 0.09), 0.51, 0.18, "cream", bevel=0.065)
    levels = [
        (0.16, 0.56, 0.43, 0.377, "cream"),
        (0.55, 0.91, 0.377, 0.33, "coral"),
        (0.90, 1.26, 0.33, 0.285, "cream"),
        (1.25, 1.49, 0.285, 0.252, "coral"),
    ]
    for lo, hi, r1, r2, col in levels:
        disk("Tower stripe", (x, y, z + (hi + lo) / 2), r1, hi - lo, col, r2=r2, bevel=0.025)
    box("Lighthouse door", (x, -0.36, z + 0.38), (0.20, 0.055, 0.32), "pine", 0.06)
    disk("Lantern balcony", (x, y, z + 1.52), 0.41, 0.12, "navy")
    disk("Lantern glass", (x, y, z + 1.74), 0.25, 0.39, "marigold", vertices=12, bevel=0.022)
    for k in range(6):
        a = k * math.tau / 6
        rod(
            "Lantern frame",
            (x + 0.256 * math.cos(a), y + 0.256 * math.sin(a), z + 1.53),
            (x + 0.256 * math.cos(a), y + 0.256 * math.sin(a), z + 1.94),
            0.031,
            "pine",
        )
    disk("Lantern roof", (x, y, z + 2.03), 0.37, 0.24, "spruce", r2=0.055, bevel=0.027)
    ell("Finial", (x, y, z + 2.17), (0.065, 0.065, 0.08), "brass")
    for k, (px, py, r) in enumerate([(0.54, 0.18, 0.23), (0.64, -0.14, 0.14), (-0.70, 0.12, 0.17)]):
        ell("Coastal boulder", (px, py, z + r * 0.50), (r * 1.3, r, r * 0.80), "sand")
    bush(0.25, 0.46, z, 0.20)


LANDMARKS = {
    "dining": ramen,
    "park": park,
    "cinema": cinema,
    "home": home,
    "station": station,
    "museum": museum,
    "landmark": landmark,
}
