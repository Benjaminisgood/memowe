"""Walkable, open-cutaway noodle shop. Units are metres; glazing faces the entry."""

import math

from toy_mesh import box, disk, ell, lathe, line, rod, torus, tree
from residents import empty


def bowl(x, y, z, scale=1, filled=False):
    s = scale
    lathe(
        "Stoneware bowl",
        (x, y, z),
        [
            (0.08 * s, 0),
            (0.12 * s, 0.02 * s),
            (0.19 * s, 0.083 * s),
            (0.24 * s, 0.19 * s),
            (0.225 * s, 0.194 * s),
            (0.17 * s, 0.091 * s),
            (0.065 * s, 0.055 * s),
        ],
        "cream",
    )
    torus("Aqua glaze", (x, y, z + 0.16 * s), 0.221 * s, 0.012 * s, "sea")
    if filled:
        ell("Soup", (x, y, z + 0.162 * s), (0.205 * s, 0.205 * s, 0.027 * s), "marigold")
        for off in (-0.06, 0.02):
            line(
                "Udon",
                [
                    (x - 0.13 * s, y + off * s, z + 0.184 * s),
                    (x - 0.03 * s, y + (off + 0.032) * s, z + 0.187 * s),
                    (x + 0.10 * s, y + off * s, z + 0.184 * s),
                ],
                0.009 * s,
                "wax",
            )
        ell(
            "Halved egg",
            (x + 0.082 * s, y + 0.078 * s, z + 0.187 * s),
            (0.072 * s, 0.049 * s, 0.033 * s),
            "white",
        )
        ell(
            "Golden yolk",
            (x + 0.084 * s, y + 0.076 * s, z + 0.213 * s),
            (0.036 * s, 0.026 * s, 0.010 * s),
            "marigold",
        )


def teacup(x, y, z):
    disk("Tea cup", (x, y, z + 0.077), 0.070, 0.154, "spruce", r2=0.091, bevel=0.012)
    ell("Tea", (x, y, z + 0.155), (0.078, 0.078, 0.006), "cocoa")


def pendant(x, y, z):
    rod("Braided cord", (x, y, z + 0.28), (x, y, 3.02), 0.019, "cocoa")
    lathe(
        "Pleated shade",
        (x, y, z),
        [(0.32, 0), (0.34, 0.043), (0.23, 0.206), (0.075, 0.268), (0.058, 0.27)],
        "coral",
    )
    disk("Warm diffuser", (x, y, z + 0.016), 0.288, 0.030, "wax")
    disk("Pendant neck", (x, y, z + 0.292), 0.058, 0.077, "brass")


def table(x, y, idx):
    for dx in (-0.58, 0.58):
        for dy in (-0.31, 0.31):
            box("Trestle leg", (x + dx, y + dy, 0.42), (0.115, 0.115, 0.84), "wood", 0.028)
    box("Dining table", (x, y, 0.854), (1.56, 0.94, 0.115), "oak", 0.08)
    for dy in (-0.57, 0.57):
        # Bench extends only a little beyond the tabletop.
        for dx in (-0.54, 0.54):
            box("Bench foot", (x + dx, y + dy, 0.192), (0.095, 0.17, 0.384), "spruce", 0.027)
        box("Bench seat", (x, y + dy, 0.411), (1.46, 0.27, 0.10), "spruce", 0.047)
    bowl(x - 0.35, y + 0.04, 0.913, 0.91, True)
    teacup(x + 0.46, y + 0.13, 0.915)
    for n in range(2):
        rod(
            "Chopsticks",
            (x - 0.09, y - 0.18 + n * 0.034, 0.927),
            (x + 0.39, y - 0.22 + n * 0.034, 0.933),
            0.010,
            "cocoa",
        )
    if idx == 0:
        box(
            "Paper receipt",
            (x + 0.28, y + 0.01, 0.929),
            (0.22, 0.34, 0.012),
            "white",
            0.004,
            (0, 0, 0.17),
        )
        for k in range(4):
            box(
                "Ink on receipt",
                (x + 0.28, y + 0.11 - k * 0.047, 0.936),
                (0.142 - k * 0.012, 0.009, 0.002),
                "wood",
                0,
            )
    else:
        disk("Bud vase", (x + 0.09, y + 0.23, 0.995), 0.063, 0.16, "aqua", r2=0.04, bevel=0.012)
        for n in (-1, 1):
            rod(
                "Flower stem",
                (x + 0.09, y + 0.23, 1.07),
                (x + 0.09 + n * 0.042, y + 0.23, 1.265),
                0.009,
                "spruce",
            )
            ell("Daisy", (x + 0.09 + n * 0.042, y + 0.23, 1.27), (0.038, 0.029, 0.034), "wax")


def noodle_house():
    root = empty("CozyNoodleHouse", (0, 0, 0))
    box("Shop foundation", (0, 0, -0.183), (9.05, 8.04, 0.24), "earth", 0.10)
    # Large planks, separated by narrow, visible joins.
    for k in range(16):
        y = -3.75 + k * 0.5
        split = -0.78 if k % 2 else 1.02
        for lo, hi in [(-4.49, split), (split, 4.49)]:
            box(
                "Maple floor",
                ((lo + hi) / 2, y, -0.026),
                (hi - lo - 0.018, 0.487, 0.052),
                ["#d99d69", "#e3af7b", "#dfaa75", "#e5b581"][k % 4],
                0.012,
            )
    box("Lime plaster back wall", (0, 3.97, 1.55), (9.08, 0.19, 3.10), "cream", 0.07)
    box("Garden wall", (-4.47, 0.12, 1.16), (0.17, 7.73, 2.32), "cream", 0.066)
    box("Low cutaway wall", (4.47, 0.44, 0.335), (0.17, 7.08, 0.67), "cream", 0.055)
    for k in range(22):
        x = -4.31 + k * 0.40
        box("Wainscoting", (x, 3.852, 0.39), (0.386, 0.05, 0.78), "spruce", 0.024)
    box("Cap rail", (0, 3.80, 0.83), (8.99, 0.11, 0.087), "oak", 0.023)
    for y in (-2.83, -0.16, 2.98):
        box("Wall upright", (-4.355, y, 1.28), (0.162, 0.175, 2.56), "wood", 0.045)
    for x in (-4.30, -0.44, 4.32):
        box("Lintel post", (x, 3.79, 1.55), (0.178, 0.20, 3.1), "wood", 0.046)
    box("Back timber", (0, 3.73, 3.035), (8.98, 0.24, 0.22), "wood", 0.045)
    # Raised window diorama behind glazing bars. It is part of the 3D set.
    wx = -2.38
    box("Window recess", (wx, 3.74, 1.92), (3.32, 0.14, 1.68), "wood", 0.065)
    box("Garden sky", (wx, 3.65, 1.93), (3.13, 0.060, 1.48), "aqua", 0.032)
    disk(
        "Afternoon sun", (wx - 0.89, 3.59, 2.26), 0.211, 0.021, "wax", rotation=(math.pi / 2, 0, 0)
    )
    for dx, h, c in [
        (-1.13, 0.31, "sea"),
        (-0.61, 0.56, "mint"),
        (0.04, 0.38, "sea"),
        (0.63, 0.48, "leaf"),
        (1.14, 0.38, "sea"),
    ]:
        ell("Garden hillside", (wx + dx, 3.59, 1.49), (0.53, 0.040, h), c)
    box("Window sill", (wx, 3.53, 1.13), (3.43, 0.29, 0.12), "oak", 0.040)
    for dx in (-0.52, 0.53):
        box("Window bar", (wx + dx, 3.51, 1.94), (0.072, 0.068, 1.48), "cream", 0.020)
    box("Window bar", (wx, 3.51, 2.075), (3.1, 0.068, 0.074), "cream", 0.020)

    for k in range(11):
        x = 0.17 + k * 0.347
        box("Counter facing", (x, 1.79, 0.48), (0.333, 0.12, 0.95), "spruce", 0.031)
    box("Counter cabinet", (1.91, 2.16, 0.44), (3.82, 0.83, 0.88), "pine", 0.075)
    box("Oak counter", (1.91, 2.14, 1.005), (3.99, 1.035, 0.155), "oak", 0.065)
    for j, x in enumerate((0.69, 1.44, 2.22, 3.0)):
        disk("Counter stool foot", (x, 1.14, 0.044), 0.176, 0.088, "pine")
        disk("Stool stem", (x, 1.14, 0.32), 0.072, 0.53, "pine")
        disk("Stool seat", (x, 1.14, 0.605), 0.234, 0.12, "coral", bevel=0.055)
    for x, y in ((0.51, 2.08), (1.55, 2.13), (2.65, 2.2)):
        bowl(x, y, 1.085, 1.08, True)
    box("Display shelf", (1.85, 3.54, 1.86), (3.51, 0.39, 0.10), "oak", 0.035)
    for x in (0.31, 1.25, 2.55, 3.30):
        box("Shelf bracket", (x, 3.60, 1.73), (0.07, 0.20, 0.22), "wood", 0.023)
    for idx, x in enumerate((0.5, 0.97, 1.44, 2.74, 3.14)):
        if idx < 3:
            bowl(x, 3.49, 1.918, 0.76)
        else:
            lathe(
                "Glazed jar",
                (x, 3.51, 1.914),
                [(0.09, 0), (0.113, 0.06), (0.115, 0.22), (0.075, 0.30), (0.07, 0.34)],
                "aqua",
            )
            disk("Cork", (x, 3.51, 2.26), 0.066, 0.042, "oak")
    for x in (0.76, 1.92, 3.08):
        pendant(x, 1.94, 2.34)
    rod("Noren rod", (0.14, 3.35, 2.85), (3.68, 3.35, 2.85), 0.042, "wood")
    for j in range(5):
        x = 0.54 + j * 0.681
        box("Dyed linen", (x, 3.33, 2.62), (0.63, 0.052, 0.48), "iris" if j % 2 else "pine", 0.035)
        # One large stitched rice-grain motif.
        ell("Linen embroidery", (x, 3.29, 2.62), (0.066, 0.014, 0.113), "wax", (0, -0.45, 0))
    for idx, (x, y) in enumerate(((-2.82, 1.16), (-2.75, -1.28), (2.68, -1.41))):
        table(x, y, idx)
    # A plate of keepsakes hangs by the window. The interior exists in the game
    # world as a miniature place; these drawings never stand in for a real receipt.
    for n, (y, angle) in enumerate(((-2.16, -0.06), (-1.47, 0.05), (-0.73, -0.035))):
        box("Memory frame", (-4.328, y, 1.67), (0.085, 0.49, 0.64), "oak", 0.040, (angle, 0, 0))
        box(
            "Mounted postcard",
            (-4.270, y, 1.69),
            (0.036, 0.399, 0.536),
            "cream",
            0.020,
            (angle, 0, 0),
        )
        box(
            "Painted sky",
            (-4.242, y, 1.72),
            (0.023, 0.354, 0.346),
            ["aqua", "blush", "lilac"][n],
            0.018,
            (angle, 0, 0),
        )
        ell("Postcard sun", (-4.226, y + 0.075, 1.788), (0.017, 0.051, 0.051), "wax")
        for j in (-1, 1):
            ell("Postcard meadow", (-4.219, y + j * 0.072, 1.597), (0.019, 0.089, 0.041), "spruce")
    # Red porcelain soup seal on the side wall, facing inward.
    disk("Soup house seal", (-4.323, 1.27, 1.73), 0.47, 0.10, "coral", rotation=(0, math.pi / 2, 0))
    disk("Seal face", (-4.259, 1.27, 1.73), 0.412, 0.035, "cream", rotation=(0, math.pi / 2, 0))
    line(
        "Bowl insignia",
        [(-4.223, 1.02, 1.70), (-4.218, 1.16, 1.54), (-4.216, 1.37, 1.54), (-4.223, 1.52, 1.70)],
        0.033,
        "spruce",
    )
    rod("Bowl rim", (-4.22, 1.017, 1.70), (-4.22, 1.523, 1.70), 0.028, "spruce")
    for dy in (-0.075, 0.075):
        line(
            "Broth steam",
            [(-4.219, 1.27 + dy, 1.763), (-4.219, 1.237 + dy, 1.831), (-4.219, 1.287 + dy, 1.926)],
            0.018,
            "coral",
        )
    # Free middle aisle is intentionally broad enough for both a character and orbit camera.
    box("Entrance mat", (-0.09, -2.89, 0.019), (1.73, 1.04, 0.031), "spruce", 0.014)
    for k in range(2):
        box("Woven border", (-0.09, -3.27 + k * 0.76, 0.038), (1.60, 0.046, 0.006), "wax", 0.002)
    for x, y in ((-3.91, 2.98), (3.76, -2.56)):
        lathe("Planter", (x, y, 0), [(0.22, 0), (0.28, 0.39), (0.30, 0.46), (0.23, 0.46)], "coral")
        tree(x, y, 0.32, 0.80, "mint")
    # The glTF exporter converts Blender (x,y,z) to glTF (x,z,-y).
    empty("MemoweSpawn", (0, -2.52, 0))
    empty("MemoweMemory", (-2.54, 1.17, 1.12))
    # Optional portable collision contract used by the app for authored models.
    # Bounds are stored in glTF world coordinates (x and z on the ground plane).
    for name, cx, cz, sx, sz in (
        ("WestRearTable", -2.82, -1.16, 1.67, 1.49),
        ("WestFrontTable", -2.75, 1.28, 1.67, 1.49),
        ("EastTable", 2.68, 1.41, 1.67, 1.49),
        ("Counter", 1.91, -2.15, 4.04, 1.08),
        ("CounterStools", 1.82, -1.14, 2.97, 0.51),
        ("GardenPot", -3.91, -2.98, 0.56, 0.56),
        ("EntryPot", 3.76, 2.56, 0.56, 0.56),
    ):
        marker = empty("MemoweBlock_" + name, (cx, -cz, 0))
        marker["walkBounds"] = [cx - sx / 2, cz - sz / 2, cx + sx / 2, cz + sz / 2]
    root["walkBounds"] = [-4.18, -3.64, 4.18, 3.68]
    root["description"] = "Walkable original miniature noodle shop"
    root["units"] = "metres"
    for o in list(__import__("bpy").context.scene.objects):
        if o != root and o.parent is None:
            o.parent = root
    return root
