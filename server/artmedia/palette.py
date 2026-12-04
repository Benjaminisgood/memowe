"""Estimate two garment swatches from an existing resident portrait."""
from collections import Counter
from colorsys import rgb_to_hsv

from django.core.cache import cache
from PIL import Image

from .models import Asset
from .storage import MAX_PIXELS, storage


def distance(a, b):
    return sum((x - y) ** 2 for x, y in zip(a, b))


def hsv(rgb):
    return rgb_to_hsv(*(value / 255 for value in rgb))


def skin_tone(rgb):
    hue, saturation, brightness = hsv(rgb)
    return .02 < hue < .14 and .12 < saturation < .60 and brightness > .47


def dominant(samples, colors):
    if not samples:
        return []
    strip = Image.new("RGB", (len(samples), 1))
    strip.putdata(samples)
    indexed = strip.quantize(colors=colors, method=Image.Quantize.MEDIANCUT)
    palette = indexed.getpalette()
    counts = sorted(indexed.getcolors(), reverse=True)
    return [(n, tuple(palette[3 * i:3 * i + 3])) for n, i in counts]


def outfit_colors(source):
    with Image.open(source) as original:
        if min(original.size) < 12 or original.width * original.height > MAX_PIXELS:
            return []
        portrait = original.convert("RGBA").resize((72, 72), Image.Resampling.BOX)
    pixels = portrait.load()

    def sample(xs, ys):
        return [pixels[x, y][:3] for y in ys for x in xs if pixels[x, y][3] >= 180]

    # The border and upper central face provide image-specific background and skin references.
    corners = [*range(0, 6), *range(66, 72)]
    edges = sample(corners, corners)
    face = sample(range(26, 46), range(20, 39))
    backdrop = [rgb for n, rgb in dominant(edges, 5) if n >= len(edges) * .10]
    facial = [rgb for n, rgb in dominant(face, 5) if n >= len(face) * .20]
    excluded = backdrop + facial
    candidates = []
    for y in range(45, 67):
        for x in range(7, 65):
            r, g, b, alpha = pixels[x, y]
            if alpha < 180 or max(r, g, b) < 50 or min(r, g, b) > 218:
                continue
            color = (r, g, b)
            if hsv(color)[1] < .16 or skin_tone(color):
                continue
            if any(distance(color, v) < 36 ** 2 for v in excluded):
                continue
            weight = 1 + int(51 <= y <= 64) + int(18 <= x < 54)
            candidates.extend([color] * weight)
    if len(candidates) < 70:
        return []
    # Combine quantization bins representing nearby shades before choosing a contrasting accent.
    swatches = Counter()
    for count, color in dominant(candidates, 12):
        similar = next((c for c in swatches if distance(c, color) <= 42 ** 2), color)
        swatches[similar] += count
    ranked = swatches.most_common()
    main = ranked[0][0]
    accents = [rgb for rgb, count in ranked[1:] if count >= len(candidates) * .035 and distance(rgb, main) >= 55 ** 2]
    if not accents:
        return []
    hue = hsv(main)[0]
    distinct = [rgb for rgb in accents if hsv(rgb)[1] >= .26 and .08 <= abs(hue - hsv(rgb)[0]) <= .92]
    return ["#%02x%02x%02x" % color for color in (main, (distinct or accents)[0])]


def resident_palettes(workspace_id, artwork):
    residents = {row["asset_id"]: row["subject_id"] for row in artwork
                 if row["kind"] == "resident" and row["status"] == "ready" and row["asset_id"]}
    keys = {asset: f"resident-outfit-v1:{workspace_id}:{asset}" for asset in residents}
    found = cache.get_many(keys.values())
    missing = [asset for asset, key in keys.items() if key not in found]
    if missing:
        for asset in Asset.objects.filter(pk__in=missing, workspace_id=workspace_id, source="generated", kind="art",
                                         visibility="shared").only("id", "file_name"):
            key = keys[str(asset.id)]
            try:
                with storage().open(asset.file_name, "rb") as source:
                    colors = outfit_colors(source)
            except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
                # Transient storage errors should not suppress a recovered illustration.
                cache.set(key, [], timeout=60)
                continue
            found[key] = colors
            cache.set(key, colors, timeout=None)
    return {residents[asset]: found.get(key, []) for asset, key in keys.items()}
