// The courtyard and interiors both dress the resident from the same AI-derived palette.
const clothingMaterials = [
  ["coral", "wax"],
  ["spruce", "marigold"],
  ["iris", "blush"],
  ["marigold", "spruce"],
  ["sea", "wax"],
  ["lilac", "coral"],
];
export function applyOutfit(model, role, palette) {
  if (
    !Array.isArray(palette) ||
    palette.length !== 2 ||
    !palette.every((c) => /^#[a-f0-9]{6}$/i.test(c))
  )
    return;
  const colors = clothingMaterials[role];
  if (!colors) return;
  model.traverse((node) => {
    if (!node.isMesh) return;
    const materials = Array.isArray(node.material)
      ? node.material
      : [node.material];
    for (const material of materials) {
      const slot = colors.indexOf(material.name);
      if (slot >= 0) material.color.set(palette[slot]);
    }
  });
}

export function walkingClip(animations) {
  return animations.find((clip) => /walk/i.test(clip.name)) ?? animations[0];
}
