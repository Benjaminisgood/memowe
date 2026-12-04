// Extremely close geographic anchors occupy a common parcel. Give each its own
// display slot on that parcel without altering the saved coordinates or routes.
export function miniatureLots(site) {
  const places = [...site.places].sort((a, b) => a.id.localeCompare(b.id));
  const cols = Math.ceil(Math.sqrt(places.length));
  const rows = Math.ceil(places.length / cols);
  const scale = site.scale / cols;
  const hw = 3.6 * scale, hd = 3 * scale;
  return places.map((place, i) => {
    const row = Math.floor(i / cols);
    const rowSize = Math.min(cols, places.length - row * cols);
    return {
      place, hw, hd, heightLimit: 6.45 * scale,
      x: site.x + (2 * (i % cols) + 1 - rowSize) * hw,
      z: site.z + (2 * row + 1 - rows) * hd,
    };
  });
}
