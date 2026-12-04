import assert from "node:assert/strict";
import test from "node:test";
import { buildDistrict } from "../district-roads.js";

const tolerance = 0.003; // The street graph currently rounds to millimetres.
const span = (a, b) => Math.hypot(a.x - b.x, a.z - b.z);
const place = (id, x, z) => ({ id, x, z });

// Check the complete line against each footprint. Sampling just the middle of
// each segment misses a corner on long segments.
function entersLot(a, b, lot) {
  let enter = 0,
    leave = 1;
  for (const [axis, half] of [
    ["x", lot.hw],
    ["z", lot.hd],
  ]) {
    const low = lot[axis] - half + 0.00001;
    const high = lot[axis] + half - 0.00001;
    if (low > high) return false;
    const delta = b[axis] - a[axis];
    if (Math.abs(delta) < 1e-10) {
      if (a[axis] < low || a[axis] > high) return false;
      continue;
    }
    const t0 = (low - a[axis]) / delta,
      t1 = (high - a[axis]) / delta;
    enter = Math.max(enter, Math.min(t0, t1));
    leave = Math.min(leave, Math.max(t0, t1));
    if (enter > leave) return false;
  }
  return true;
}

function isOnContinuousLane(a, b, lanes) {
  if (span(a, b) <= tolerance) return true;
  const along = Math.abs(a.x - b.x) > Math.abs(a.z - b.z) ? "x" : "z";
  const across = along === "x" ? "z" : "x";
  if (Math.abs(a[across] - b[across]) > tolerance) return false;
  const lo = Math.min(a[along], b[along]),
    hi = Math.max(a[along], b[along]);
  const intervals = lanes
    .filter(
      ([start, end]) =>
        Math.abs(a[across] - start[across]) <= tolerance &&
        Math.abs(a[across] - end[across]) <= tolerance,
    )
    .map(([start, end]) => [
      Math.min(start[along], end[along]),
      Math.max(start[along], end[along]),
    ])
    .sort(([x], [y]) => x - y);
  let through = lo;
  for (const [start, end] of intervals) {
    if (start > through + tolerance) break;
    through = Math.max(through, end);
    if (through >= hi - tolerance) return true;
  }
  return false;
}

function checkRoute(map, from, destination) {
  const path = map.route(from, destination);
  const label = "walking to " + destination.places.map((p) => p.id).join("/");
  assert.ok(path.length >= 1 && path.length <= map.nodes.length + 2, label);
  assert.ok(
    span(path[0], from) <= tolerance,
    label + " starts at the current position",
  );
  assert.ok(
    span(path.at(-1), destination.entry) <= tolerance,
    label + " ends at the door",
  );
  for (const p of path)
    assert.ok(Number.isFinite(p.x) && Number.isFinite(p.z), label);
  for (let i = 1; i < path.length; i++) {
    const a = path[i - 1],
      b = path[i];
    assert.ok(
      isOnContinuousLane(a, b, map.lanes),
      label + " has an unpaved jump",
    );
    assert.ok(
      !map.parcels.some((lot) => entersLot(a, b, lot)),
      label + " cuts through a model",
    );
  }
}

function checkDistrict(places) {
  const map = buildDistrict(places);
  const ids = map.parcels.flatMap((lot) => lot.places.map((p) => p.id));
  assert.deepEqual([...ids].sort(), places.map((p) => p.id).sort());
  assert.ok(map.nodes.length <= 6 * places.length ** 2);
  assert.ok(map.lanes.length > 0);
  for (const [a, b] of map.lanes) {
    assert.ok(span(a, b) > 0, "no zero-length walkways");
    assert.ok(
      !map.parcels.some((lot) => entersLot(a, b, lot)),
      "an entire lane must clear each lot",
    );
  }
  const [a, b] = map.lanes[Math.floor(map.lanes.length / 2)];
  const midway = { x: (a.x + b.x) / 2, z: (a.z + b.z) / 2 };
  for (const destination of map.parcels) {
    checkRoute(map, midway, destination);
    for (const start of map.parcels) checkRoute(map, start.entry, destination);
  }
  return map;
}

test("all five landmarks in the Hangzhou demo have mutually walkable doors", () => {
  const places = [
    place("noodle shop", 0, 0),
    place("park", -49.2475, -40.874),
    place("kitchen", -46.0403, -3.9082),
    place("cinema", -3.9015, -35.4048),
    place("station", -29.0549, -19.0855),
  ];
  assert.equal(checkDistrict(places).parcels.length, 5);
});

test("a single landmark still has a frontage to walk along", () => {
  assert.equal(checkDistrict([place("home", 0, 0)]).parcels.length, 1);
});

test("several venues at exactly the same address keep all IDs at the shared entrance", () => {
  const map = checkDistrict([
    place("cafe", 1, 2),
    place("upstairs", 1, 2),
    place("cinema", 1, 2),
  ]);
  assert.equal(map.parcels.length, 1);
  assert.deepEqual(
    map.parcels[0].places.map((p) => p.id),
    ["cafe", "upstairs", "cinema"],
  );
});

test("neighboring entrances still fit on a narrow lot", () => {
  const map = checkDistrict([
    place("cafe", 0, 0),
    place("gallery", 2.500001, 0),
    place("market", 2.5, 2.500002),
    place("station", -31, 18),
  ]);
  assert.equal(map.parcels.length, 4);
});

test("nearly coincident source coordinates keep every venue reachable", () => {
  checkDistrict([
    place("courtyard", -5, 4),
    place("showroom", -4.999999, 4.000002),
    place("park", 10, -12),
  ]);
});

test("a site microscopically west of the north-south axis still has a valid graph entry", () => {
  checkDistrict([place("south", 0, 0), place("north", -0.000001, -8)]);
});

test("a full 24-landmark district connects every pair without a detour through a parcel", () => {
  // Fixed, uneven block sizes exercise many neighboring coordinate-grid cells.
  const places = Array.from({ length: 24 }, (_, i) => {
    const col = i % 6,
      row = Math.floor(i / 6);
    return place(
      "lot-" + i,
      col * 11 + 2 * Math.sin(i * 11.4),
      row * 13 + 3 * Math.cos(i * 0.83),
    );
  });
  assert.equal(checkDistrict(places).parcels.length, 24);
});

test("three close but physically distinct storefronts keep their GLB centers off the road", () => {
  const places = [
    place("bakery", 0, 0),
    place("tea shop", 1.9, 1.203),
    place("theatre", 2.6, 0),
  ];
  // At this camera scale these are separate addresses many metres apart.
  const map = buildDistrict(places, 60);
  const sites = map.parcels.flatMap((parcel) => parcel.sites);
  assert.equal(sites.length, places.length);
  for (const store of places) {
    const site = sites.find((candidate) =>
      candidate.places.some((p) => p.id === store.id),
    );
    assert.ok(site, store.id + " has a physical site");
    assert.equal(
      span(site, store),
      0,
      store.id + " retains its projected coordinates",
    );
  }
  for (const store of places) {
    const center = { ...store, hw: 0.015, hd: 0.015 };
    assert.ok(
      !map.lanes.some(([a, b]) => entersLot(a, b, center)),
      "A walkable lane crosses the physical model at " + store.id,
    );
  }
});

test("joystick movement to the outer edge of a lane still clears neighboring storefronts", () => {
  const points = [
    [6, 9],
    [12, 18],
    [1, 9],
    [19, 14],
    [0, 16],
    [6, 11],
  ];
  const map = buildDistrict(
    points.map(([x, z], index) => place("lot-" + index, x, z)),
  );
  const gap = (a, b, lo, hi) =>
    Math.max(0, Math.min(a, b) - hi, lo - Math.max(a, b));
  for (const [a, b] of map.lanes) {
    for (const site of map.parcels.flatMap((parcel) => parcel.sites)) {
      const clear = Math.hypot(
        gap(a.x, b.x, site.x - site.hw, site.x + site.hw),
        gap(a.z, b.z, site.z - site.hd, site.z + site.hd),
      );
      assert.ok(
        clear + tolerance >= map.halfWidth * 0.98,
        "outer edge of the lane cuts into " + site.places[0].id,
      );
    }
  }
});
