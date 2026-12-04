"""Six automatically assigned residents; each sprite and walking GLB share one sculpt."""

import math

import bpy

from toy_mesh import box, capsule, ell, line, mesh, torus

# Hair, complexion, jacket, trousers, accessory, hairstyle. The choices describe
# fictional game characters and never depend on a member's personal information.
LOOKS = (
    ("#614349", "#f2bf9c", "coral", "pine", "wax", "bun"),
    ("#443d4e", "#e8ad87", "spruce", "denim", "marigold", "beanie"),
    ("#684d48", "#bc8567", "iris", "navy", "blush", "curls"),
    ("#513e41", "#f1bf9d", "marigold", "sea", "spruce", "bob"),
    ("#794d46", "#ce9775", "sea", "cocoa", "wax", "sweep"),
    ("#473b43", "#e8b396", "lilac", "pine", "coral", "buns"),
)


def empty(name, pos, parent=None):
    o = bpy.data.objects.new(name, None)
    bpy.context.collection.objects.link(o)
    o.location = pos
    if parent:
        o.parent = parent
    return o


def parent_at_current(objects, pivot):
    bpy.context.view_layer.update()
    for obj in objects:
        transform = obj.matrix_world.copy()
        obj.parent = pivot
        obj.matrix_world = transform


def hair_cap(color, style):
    vs = []
    faces = []
    rings, segs = 13, 40
    for j in range(rings + 1):
        for i in range(segs):
            a = i * math.tau / segs
            front = (-math.sin(a) + 1) / 2
            end = (2.39 if style in ("bob", "buns") else 2.12) - front**1.5 * (
                1.33 if style in ("bob", "buns") else 1.05
            )
            theta = 0.008 + (end - 0.008) * j / rings
            vs.append(
                (
                    0.428 * math.sin(theta) * math.cos(a),
                    0.359 * math.sin(theta) * math.sin(a) + 0.015,
                    1.76 + 0.425 * math.cos(theta),
                )
            )
    for j in range(rings):
        for i in range(segs):
            a = j * segs + i
            b = j * segs + (i + 1) % segs
            faces.append((a, a + segs, b + segs, b))
    cap = mesh("Sculpted hair", vs, faces, color, True)
    thick = cap.modifiers.new("Hair edge thickness", "SOLIDIFY")
    thick.thickness = 0.024
    bevel = cap.modifiers.new("Hairline edge", "BEVEL")
    bevel.width = 0.014
    bevel.segments = 3


def resident(index, seed=None):
    hair, skin, coat, pants, accent, style = LOOKS[index % len(LOOKS)]
    if seed is not None:
        # Optional art-director render for an additional identity with its own colors.
        import random

        rng = random.Random(str(seed))
        coat, accent = rng.sample(
            ["iris", "marigold", "spruce", "coral", "sea", "lilac", "denim", "blush"], 2
        )
    index = index % len(LOOKS)
    root = empty("MemoweResident", (0, 0, 0))
    limbs = []
    for side, sign in (("l", 1), ("r", -1)):
        x = sign * 0.142
        pivot = empty("leg_" + side, (x, 0.0, 0.55))
        prior = set(bpy.context.scene.objects)
        capsule("Trouser leg", (x, 0, 0.53), (x + sign * 0.025, -0.002, 0.22), 0.108, pants)
        ell(
            "Leather boot",
            (x + sign * 0.026, -0.058, 0.128),
            (0.144, 0.190, 0.107),
            "wood" if index % 2 == 0 else "cream",
        )
        box("Boot sole", (x + sign * 0.026, -0.069, 0.036), (0.26, 0.32, 0.072), "cocoa", 0.035)
        for k in range(2):
            line(
                "Boot lace",
                [
                    (x + sign * 0.026 - 0.065, -0.174 + k * 0.027, 0.174 + k * 0.007),
                    (x + sign * 0.026 + 0.065, -0.174 + k * 0.027, 0.174 + k * 0.007),
                ],
                0.010,
                "cream",
            )
        parent_at_current(set(bpy.context.scene.objects) - prior, pivot)
        limbs.append(pivot)
    ell("Trouser waist", (0, 0.01, 0.57), (0.253, 0.185, 0.18), pants)
    # Rounded pear-shaped jacket keeps its silhouette clear even at thumbnail size.
    ell("Jacket", (0, 0.014, 0.92), (0.327, 0.233, 0.41), coat)
    ell("Jacket hem", (0, 0.007, 0.686), (0.278, 0.208, 0.090), coat)
    if index in (1, 3, 5):
        line(
            "Knitted hem",
            [
                (-0.24, -0.11, 0.73),
                (-0.10, -0.195, 0.70),
                (0.12, -0.191, 0.70),
                (0.24, -0.11, 0.73),
            ],
            0.019,
            accent,
        )
    for h in (0.84, 1.00):
        ell("Brass jacket button", (0.015, -0.223, h), (0.024, 0.018, 0.025), "brass")
    ell("Collar", (0, 0.005, 1.235), (0.225, 0.198, 0.100), accent)
    if index in (0, 2, 4):
        capsule("Scarf tail", (0.14, -0.126, 1.24), (0.215, -0.170, 0.93), 0.052, accent)
    else:
        line(
            "Collar cord",
            [(-0.085, -0.165, 1.23), (-0.075, -0.225, 1.10), (-0.066, -0.229, 1.04)],
            0.011,
            "white",
        )
        line(
            "Collar cord",
            [(0.085, -0.165, 1.23), (0.072, -0.225, 1.14), (0.09, -0.231, 1.07)],
            0.011,
            "white",
        )
    for side, sign in (("l", 1), ("r", -1)):
        pivot = empty("arm_" + side, (sign * 0.267, -0.010, 1.15))
        prior = set(bpy.context.scene.objects)
        elbow = (sign * 0.36, -0.02, 0.974)
        wrist = (sign * 0.393, -0.107, 0.872)
        if index in (0, 5) and sign == -1:
            elbow = (sign * 0.435, -0.008, 1.047)
            wrist = (sign * 0.47, -0.078, 1.17)
        capsule("Sleeve", (sign * 0.267, -0.010, 1.15), elbow, 0.107, coat)
        capsule("Sleeve cuff", elbow, wrist, 0.094, coat)
        hand = (
            wrist[0] + sign * 0.008,
            wrist[1] - 0.022,
            wrist[2] + (0.061 if wrist[2] > 1.12 else -0.060),
        )
        ell("Mitten hand", hand, (0.084, 0.081, 0.098), skin)
        ell(
            "Thumb",
            (hand[0] - sign * 0.050, hand[1] - 0.050, hand[2] + 0.032),
            (0.042, 0.043, 0.058),
            skin,
        )
        parent_at_current(set(bpy.context.scene.objects) - prior, pivot)
        limbs.append(pivot)
    if index in (1, 4):
        for side in (-1, 1):
            line(
                "Rucksack strap",
                [
                    (side * 0.145, 0.13, 1.21),
                    (side * 0.18, -0.072, 1.22),
                    (side * 0.20, -0.180, 0.91),
                    (side * 0.17, 0.09, 0.74),
                ],
                0.038,
                "oak",
            )
        box("Day pack", (0, 0.248, 0.945), (0.396, 0.225, 0.44), "oak", 0.098)
        box("Pack pocket", (0, 0.37, 0.858), (0.238, 0.074, 0.16), "wax", 0.038)
    else:
        line(
            "Satchel strap",
            [
                (-0.174, -0.094, 1.24),
                (-0.09, -0.212, 1.075),
                (0.12, -0.207, 0.887),
                (0.25, -0.12, 0.765),
            ],
            0.024,
            "wood",
        )
        box(
            "Satchel",
            (0.226, -0.163, 0.778),
            (0.21, 0.102, 0.165),
            "oak",
            0.043,
            (0.06, 0.17, -0.4),
        )
    ell("Neck", (0, 0, 1.325), (0.115, 0.115, 0.15), skin)
    ell("Cheeks and chin", (0, -0.018, 1.727), (0.405, 0.344, 0.395), skin)
    for sign in (-1, 1):
        ell("Ear", (sign * 0.399, 0.017, 1.72), (0.085, 0.067, 0.112), skin)
        ell("Ear blush", (sign * 0.424, -0.032, 1.715), (0.045, 0.030, 0.062), "blush")
        x = sign * 0.153
        ell("Eye white", (x, -0.325, 1.758), (0.061, 0.034, 0.077), "white")
        ell("Iris", (x + 0.009, -0.351, 1.751), (0.046, 0.025, 0.063), "cocoa")
        ell("Pupil", (x + 0.011, -0.369, 1.749), (0.027, 0.014, 0.043), "ink")
        ell("Eye glint", (x + 0.022, -0.381, 1.776), (0.014, 0.008, 0.018), "white")
        line(
            "Brow",
            [
                (x - 0.053, -0.306, 1.878),
                (x, -0.320, 1.901 + sign * 0.008),
                (x + 0.052, -0.30, 1.884),
            ],
            0.018,
            hair,
        )
        ell(
            "Cheek color",
            (sign * 0.249, -0.281, 1.638),
            (0.058, 0.015, 0.030),
            "blush",
            (0, 0, sign * 0.47),
        )
    ell("Button nose", (0, -0.360, 1.668), (0.057, 0.060, 0.047), skin)
    line(
        "Smile",
        [
            (-0.073, -0.310, 1.579),
            (-0.034, -0.336, 1.555),
            (0.018, -0.341, 1.552),
            (0.071, -0.312, 1.579),
        ],
        0.012,
        "cocoa",
    )
    hair_cap(hair, style)
    for x, y, z, rad, ang in [
        (-0.23, -0.236, 1.975, (0.122, 0.105, 0.169), -0.57),
        (-0.055, -0.279, 2.015, (0.144, 0.093, 0.119), -0.39),
        (0.110, -0.268, 1.998, (0.135, 0.089, 0.112), 0.43),
    ]:
        ell("Brushed fringe", (x, y, z), rad, hair, (0.12, ang, 0))
    if style in ("bun", "buns"):
        sides = [-1] if style == "bun" else [-1, 1]
        for side in sides:
            ell("Hair bun", (side * 0.236, 0.10, 2.137), (0.185, 0.157, 0.188), hair)
            torus(
                "Hair tie",
                (side * 0.219, 0.075, 2.075),
                0.133,
                0.019,
                accent,
                rotation=(0, side * 0.23, 0),
            )
        line("Barrette", [(0.184, -0.257, 1.993), (0.249, -0.203, 1.973)], 0.026, "marigold")
    elif style == "beanie":
        ell("Knitted hat", (0, 0.039, 2.067), (0.421, 0.356, 0.214), "marigold")
        band = torus("Hat turn-up", (0, 0.025, 2.033), 0.375, 0.054, "marigold")
        band.scale.y = 0.83
        ell("Pom-pom", (-0.058, 0.059, 2.266), (0.112, 0.106, 0.11), "wax")
        for k in range(15):
            a = k * math.tau / 15
            line(
                "Hat rib",
                [
                    (0.37 * math.cos(a), 0.03 + 0.31 * math.sin(a), 2.080),
                    (0.28 * math.cos(a), 0.04 + 0.24 * math.sin(a), 2.19),
                    (0.08 * math.cos(a), 0.06 + 0.065 * math.sin(a), 2.249),
                ],
                0.009,
                "wax",
            )
    elif style == "curls":
        for i in range(12):
            a = i * math.tau / 12
            ell(
                "Soft curl",
                (0.295 * math.cos(a), 0.027 + 0.235 * math.sin(a), 2.013),
                (0.159, 0.142, 0.142),
                hair,
            )
        ell("High puff", (-0.105, 0.09, 2.185), (0.25, 0.20, 0.176), hair)
    elif style == "bob":
        for sign in (-1, 1):
            ell(
                "Bob lock",
                (sign * 0.358, 0.055, 1.722),
                (0.101, 0.14, 0.24),
                hair,
                (0, sign * 0.12, 0),
            )
        ell("Hair clip", (0.275, -0.196, 1.965), (0.057, 0.03, 0.043), "coral")
    else:
        ell("Swept lock", (-0.12, -0.16, 2.066), (0.252, 0.154, 0.106), hair, (0, -0.28, 0.02))
    # Anchor every static mesh to the same root as the arms and legs.
    for obj in list(bpy.context.scene.objects):
        if obj != root and obj.parent is None:
            parent_at_current([obj], root)
    root.scale = (0.675, 0.675, 0.675)
    return root, limbs


def walk_clip(root, limbs):
    """One named glTF animation; limbs pivot at the shoulders and hips."""
    for limb in limbs:
        sign = 1 if limb.name.endswith("_l") else -1
        if limb.name.startswith("arm"):
            sign = -sign
        for frame, value in ((1, 0), (7, 0.31), (13, 0), (19, -0.31), (25, 0)):
            limb.rotation_euler.x = sign * value
            limb.keyframe_insert(data_path="rotation_euler", frame=frame)
        action = limb.animation_data.action
        track = limb.animation_data.nla_tracks.new()
        track.name = "Walk"
        track.strips.new(action.name, 1, action)
        limb.animation_data.action = None
    bpy.context.scene.frame_set(1)
