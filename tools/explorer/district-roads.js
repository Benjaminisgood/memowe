// The local projection is supplied by Dart. Lots keep those positions exactly;
// the footpaths are game scenery laid around the lots.
const distance = (a, b) => Math.hypot(a.x - b.x, a.z - b.z);
const key = (x, z) => Math.round(x * 1000) + "," + Math.round(z * 1000);
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));

export function closestPoint(p, a, b) {
  const dx = b.x - a.x,
    dz = b.z - a.z;
  const t = clamp(
    ((p.x - a.x) * dx + (p.z - a.z) * dz) / (dx * dx + dz * dz || 1),
    0,
    1,
  );
  return { x: a.x + dx * t, z: a.z + dz * t };
}

function shortest(start, goal, neighbours) {
  const open = new Set([start]),
    best = new Map([[start, 0]]),
    previous = new Map();
  while (open.size) {
    let current,
      score = Infinity;
    for (const n of open) {
      const f = best.get(n) + Math.abs(n.x - goal.x) + Math.abs(n.z - goal.z);
      if (f < score) {
        score = f;
        current = n;
      }
    }
    if (current === goal) {
      const path = [current];
      while (previous.has(current)) {
        current = previous.get(current);
        path.push(current);
      }
      return path.reverse();
    }
    open.delete(current);
    for (const n of neighbours(current)) {
      const cost = best.get(current) + distance(current, n);
      if (cost >= (best.get(n) ?? Infinity) - 0.00001) continue;
      best.set(n, cost);
      previous.set(n, current);
      open.add(n);
    }
  }
  return [];
}

function flatten(path) {
  const result = [];
  for (const p of path) {
    const last = result.at(-1),
      prior = result.at(-2);
    if (last && distance(last, p) < 0.002) continue;
    if (
      prior &&
      ((Math.abs(last.x - prior.x) < 0.002 && Math.abs(p.x - last.x) < 0.002) ||
        (Math.abs(last.z - prior.z) < 0.002 && Math.abs(p.z - last.z) < 0.002))
    ) {
      result[result.length - 1] = p;
    } else result.push(p);
  }
  return result;
}

function planParcels(places, metersPerUnit) {
  // Each site's footprint is centred on its geographic anchor. Multiple floors
  // at one address share the visible scene; tightly packed shops share a frontage.
  const sites = [];
  for (const place of places) {
    const same = sites.find(
      (site) => distance(site, place) * metersPerUnit <= 2,
    );
    if (same) {
      same.places.push(place);
      continue;
    }
    sites.push({ x: place.x, z: place.z, places: [place] });
  }
  for (const site of sites) {
    const nearest = Math.min(
      Infinity,
      ...sites
        .filter((s) => s !== site)
        .map((s) => Math.max(Math.abs(site.x - s.x), Math.abs(site.z - s.z))),
    );
    site.scale = Math.min(1, nearest / 12);
    site.hw = 3.6 * site.scale;
    site.hd = 3 * site.scale;
  }
  function envelope(sites) {
    const loX = Math.min(...sites.map((s) => s.x - s.hw)),
      hiX = Math.max(...sites.map((s) => s.x + s.hw));
    const loZ = Math.min(...sites.map((s) => s.z - s.hd)),
      hiZ = Math.max(...sites.map((s) => s.z + s.hd));
    return {
      x: (loX + hiX) * 0.5,
      z: (loZ + hiZ) * 0.5,
      hw: (hiX - loX) * 0.5,
      hd: (hiZ - loZ) * 0.5,
      scale: Math.max(...sites.map((s) => s.scale)),
      sites,
      places: sites.flatMap((s) => s.places),
    };
  }
  const parcels = sites.map((s) => envelope([s]));
  const gap = (a, b) =>
    Math.max(
      Math.abs(a.x - b.x) - a.hw - b.hw,
      Math.abs(a.z - b.z) - a.hd - b.hd,
    );
  let changed = true;
  while (changed) {
    changed = false;
    for (let i = 0; i < parcels.length && !changed; i++)
      for (let j = i + 1; j < parcels.length; j++) {
        const a = parcels[i],
          b = parcels[j],
          close = a.sites.some((s) =>
            b.sites.some((t) => distance(s, t) < 2.5),
          );
        if (!close && gap(a, b) > 0.01) continue;
        parcels[i] = envelope([...a.sites, ...b.sites]);
        parcels.splice(j, 1);
        changed = true;
        break;
      }
  }
  let clearance = 2.55;
  for (let i = 0; i < parcels.length; i++)
    for (let j = i + 1; j < parcels.length; j++)
      clearance = Math.min(clearance, gap(parcels[i], parcels[j]) * 0.38);
  return { parcels, clearance };
}

export function buildDistrict(places, metersPerUnit = 60) {
  if (!places.length) throw Error("街区还没有地点");
  const { parcels, clearance } = planParcels(places, metersPerUnit);
  const xs = new Set(),
    zs = new Set(),
    rects = [];
  for (const p of parcels) {
    const pad = Math.max(0, clearance - 0.002);
    const rect = {
      minX: p.x - p.hw - pad,
      maxX: p.x + p.hw + pad,
      minZ: p.z - p.hd - pad,
      maxZ: p.z + p.hd + pad,
    };
    rects.push(rect);
    p.entryX = p.x;
    p.entryZ = p.z + p.hd + clearance;
    xs.add(p.x);
    xs.add(p.x - p.hw - clearance);
    xs.add(p.x + p.hw + clearance);
    zs.add(p.entryZ);
    zs.add(p.z - p.hd - clearance);
  }
  const axis = (s) =>
    [...new Set([...s].map((v) => Math.round(v * 1000) / 1000))].sort(
      (a, b) => a - b,
    );
  const ax = axis(xs),
    az = axis(zs),
    nodes = new Map(),
    roadNodes = new Set(),
    roadEdges = new Map();
  const inside = (p, r) =>
    p.x > r.minX && p.x < r.maxX && p.z > r.minZ && p.z < r.maxZ;
  for (let xi = 0; xi < ax.length; xi++)
    for (let zi = 0; zi < az.length; zi++) {
      const x = ax[xi],
        z = az[zi];
      if (!rects.some((r) => inside({ x, z }, r)))
        nodes.set(key(x, z), { x, z, xi, zi, roads: new Set() });
    }
  const at = (x, z) => nodes.get(key(x, z));
  function* neighbours(n) {
    for (const [i, j] of [
      [n.xi - 1, n.zi],
      [n.xi + 1, n.zi],
      [n.xi, n.zi - 1],
      [n.xi, n.zi + 1],
    ]) {
      if (ax[i] === undefined || az[j] === undefined) continue;
      const next = at(ax[i], az[j]);
      if (
        next &&
        !rects.some((r) =>
          inside({ x: (n.x + next.x) * 0.5, z: (n.z + next.z) * 0.5 }, r),
        )
      )
        yield next;
    }
  }
  function link(a, b) {
    const path = shortest(a, b, neighbours);
    if (!path.length) throw Error("无法连接街区入口");
    for (let i = 1; i < path.length; i++) {
      const p = path[i - 1],
        q = path[i];
      const edgeKey = [key(p.x, p.z), key(q.x, q.z)].sort().join("|");
      if (roadEdges.has(edgeKey)) continue;
      roadEdges.set(edgeKey, [p, q]);
      roadNodes.add(p);
      roadNodes.add(q);
      p.roads.add(q);
      q.roads.add(p);
    }
  }
  for (const p of parcels) {
    p.entry = at(p.entryX, p.entryZ);
    const left = at(p.x - p.hw - clearance, p.entryZ),
      right = at(p.x + p.hw + clearance, p.entryZ);
    // A frontage and an alley beside each building establish blocks even in a new world.
    if (left) link(p.entry, left);
    if (right) link(p.entry, right);
    const rearRight = at(p.x + p.hw + clearance, p.z - p.hd - clearance);
    if (right && rearRight) link(right, rearRight);
  }
  const joined = [parcels[0]],
    rest = parcels.slice(1);
  while (rest.length) {
    let a,
      b,
      rank = Infinity;
    for (const p of joined)
      for (const q of rest) {
        const w = distance(p, q);
        if (w < rank) {
          rank = w;
          a = p;
          b = q;
        }
      }
    link(a.entry, b.entry);
    joined.push(b);
    rest.splice(rest.indexOf(b), 1);
  }
  const edges = [...roadEdges.values()];
  const lanes = [];
  for (const axis of ["x", "z"]) {
    const along = axis === "x" ? "z" : "x",
      strips = new Map();
    for (const [a, b] of edges) {
      if (a[axis] !== b[axis]) continue;
      if (!strips.has(a[axis])) strips.set(a[axis], []);
      strips
        .get(a[axis])
        .push([Math.min(a[along], b[along]), Math.max(a[along], b[along])]);
    }
    for (const [val, segments] of strips) {
      segments.sort((a, b) => a[0] - b[0]);
      const joined = [];
      for (const s of segments) {
        const last = joined.at(-1);
        if (last && s[0] <= last[1] + 0.002) last[1] = Math.max(last[1], s[1]);
        else joined.push(s);
      }
      for (const [lo, hi] of joined)
        lanes.push([
          { [axis]: val, [along]: lo },
          { [axis]: val, [along]: hi },
        ]);
    }
  }
  function nearestRoad(point) {
    let bestPoint,
      bestEdge,
      bestDistance = Infinity;
    for (const edge of edges) {
      const v = closestPoint(point, ...edge),
        d = distance(point, v);
      if (d < bestDistance) {
        bestPoint = v;
        bestDistance = d;
        bestEdge = edge;
      }
    }
    return { point: bestPoint, distance: bestDistance, edge: bestEdge };
  }
  return {
    parcels,
    lanes,
    nodes: [...roadNodes],
    halfWidth: Math.min(clearance, 2.45),
    nearestRoad,
    route(from, to) {
      const start = nearestRoad(from);
      let winner = null,
        cost = Infinity;
      for (const end of start.edge) {
        const nodes = shortest(end, to.entry, (n) => n.roads);
        if (!nodes.length) continue;
        const path = [from, start.point, ...nodes];
        const sum = path
          .slice(1)
          .reduce((v, p, i) => v + distance(p, path[i]), 0);
        if (sum < cost) {
          winner = path;
          cost = sum;
        }
      }
      return flatten(winner ?? []);
    },
  };
}
