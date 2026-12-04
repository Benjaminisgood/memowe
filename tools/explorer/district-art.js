import * as THREE from "three";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";
import { closestPoint } from "./district-roads.js";

const ink = "#3c625b",
  wood = "#a56846";
function seeded(seed) {
  let n = seed;
  return () => {
    n = (Math.imul(n, 1664525) + 1013904223) >>> 0;
    return n / 4294967296;
  };
}
function paintSign(
  scene,
  text,
  x,
  y,
  z,
  width,
  height,
  background = "#31645d",
  foreground = "#fff3cd",
) {
  const c = document.createElement("canvas");
  c.width = 640;
  c.height = 144;
  const g = c.getContext("2d");
  g.fillStyle = background;
  g.fillRect(0, 0, c.width, c.height);
  g.strokeStyle = foreground;
  g.lineWidth = 3;
  g.globalAlpha = 0.7;
  g.strokeRect(10, 10, 620, 124);
  g.globalAlpha = 1;
  g.fillStyle = foreground;
  g.textBaseline = "middle";
  g.textAlign = "center";
  g.font = "bold 75px -apple-system, sans-serif";
  g.fillText(text, 320, 76, 590);
  const texture = new THREE.CanvasTexture(c);
  texture.colorSpace = THREE.SRGBColorSpace;
  const object = new THREE.Mesh(
    new THREE.PlaneGeometry(width, height),
    new THREE.MeshBasicMaterial({ map: texture }),
  );
  object.position.set(x, y, z);
  scene.add(object);
}

class StreetProps {
  constructor(scene) {
    this.scene = scene;
    this.batch = new Map();
    this.dummy = new THREE.Object3D();
    this.props = [];
    this.currentProp = null;
    this.material = new THREE.MeshStandardMaterial({
      roughness: 0.83,
      metalness: 0,
    });
    this.shapes = {
      box: new THREE.BoxGeometry(1, 1, 1),
      round: new RoundedBoxGeometry(1, 1, 1, 2, 0.12),
      ball: new THREE.IcosahedronGeometry(0.5, 1),
      pebble: new THREE.IcosahedronGeometry(0.5, 0),
      column: new THREE.CylinderGeometry(0.5, 0.5, 1, 12),
      cap: new THREE.CylinderGeometry(0.42, 0.5, 1, 12),
      cone: new THREE.ConeGeometry(0.5, 1, 7),
    };
  }
  add(shape, color, x, y, z, w, h, d, ry = 0, rx = 0, rz = 0) {
    const o = this.dummy;
    o.position.set(x, y, z);
    o.rotation.set(rx, ry, rz);
    o.scale.set(w, h, d);
    o.updateMatrix();
    if (!this.batch.has(shape)) this.batch.set(shape, []);
    this.batch.get(shape).push([o.matrix.clone(), color, this.currentProp]);
  }
  startProp(x, z, radius, height) {
    this.currentProp = { x, z, radius, height, slots: [], hidden: false };
    this.props.push(this.currentProp);
  }
  endProp() {
    this.currentProp = null;
  }
  box(...args) {
    this.add("box", ...args);
  }
  round(...args) {
    this.add("round", ...args);
  }
  ball(...args) {
    this.add("ball", ...args);
  }
  pole(...args) {
    this.add("column", ...args);
  }
  finish() {
    const color = new THREE.Color();
    for (const [shape, entries] of this.batch) {
      const obj = new THREE.InstancedMesh(
        this.shapes[shape],
        this.material,
        entries.length,
      );
      entries.forEach(([matrix, hex, prop], i) => {
        if (prop) prop.slots.push([obj, i, matrix]);
        obj.setMatrixAt(i, matrix);
        obj.setColorAt(i, color.set(hex));
      });
      obj.receiveShadow = true;
      obj.castShadow = true;
      obj.computeBoundingSphere();
      this.scene.add(obj);
    }
  }
}
function tree(p, x, z, s, seed) {
  p.startProp(x, z, 1.35 * s, 3.6 * s);
  const r = seeded(seed),
    green = ["#79aa70", "#80ad83", "#93b77a", "#699d7b", "#e8ae80"][
      Math.floor(r() * 5)
    ];
  p.pole(wood, x, 1.0 * s, z, 0.25 * s, 2 * s, 0.25 * s);
  p.pole(
    "#a57450",
    x + 0.2 * s,
    1.45 * s,
    z,
    0.12 * s,
    0.72 * s,
    0.12 * s,
    0,
    0,
    -0.53,
  );
  p.ball(green, x, 2.45 * s, z, 1.9 * s, 2.1 * s, 1.65 * s);
  p.ball(
    green,
    x - 0.47 * s,
    2.08 * s,
    z + 0.08 * s,
    1.55 * s,
    1.45 * s,
    1.55 * s,
  );
  p.ball(
    green,
    x + 0.55 * s,
    2.2 * s,
    z + 0.11 * s,
    1.33 * s,
    1.57 * s,
    1.35 * s,
  );
  p.endProp();
}
function seat(p, x, z, ry = 0) {
  function part(c, lx, y, lz, w, h, d) {
    p.round(
      c,
      x + lx * Math.cos(ry) + lz * Math.sin(ry),
      y,
      z - lx * Math.sin(ry) + lz * Math.cos(ry),
      w,
      h,
      d,
      ry,
    );
  }
  part("#b77c50", 0, 0.54, 0, 1.51, 0.15, 0.52);
  part("#c98a58", 0, 0.91, -0.23, 1.51, 0.21, 0.11);
  for (const side of [-0.51, 0.51]) {
    part(ink, side, 0.28, 0, 0.13, 0.49, 0.42);
    part(ink, side, 0.73, -0.23, 0.09, 0.56, 0.09);
  }
}
function lamp(p, x, z) {
  p.startProp(x, z, 0.42, 3.55);
  p.pole("#45665e", x, 0.15, z, 0.45, 0.3, 0.45);
  p.pole("#50776c", x, 1.45, z, 0.115, 2.6, 0.115);
  p.add("cap", "#bd995c", x, 2.68, z, 0.48, 0.18, 0.48);
  p.round("#ffe1a5", x, 2.91, z, 0.46, 0.42, 0.46);
  p.add("cone", ink, x, 3.21, z, 0.73, 0.31, 0.73);
  p.pole("#dabb76", x, 3.38, z, 0.09, 0.14, 0.09);
  p.endProp();
}
function flowerbed(p, x, z, s, seed) {
  const random = seeded(seed);
  p.round("#ba9873", x, 0.12, z, 2.6 * s, 0.3, 1.65 * s);
  p.round("#809959", x, 0.27, z, 2.38 * s, 0.16, 1.42 * s);
  const petals = ["#d89999", "#f1c483", "#ebe3c1", "#b7a4bc"];
  for (let i = 0; i < 10; i++) {
    const xx = x + ((i % 5) - 2) * 0.42 * s,
      zz = z + (i < 5 ? -1 : 1) * 0.33 * s;
    const y = 0.44 + random() * 0.17;
    p.pole("#688755", xx, (y + 0.27) * 0.5, zz, 0.045, y - 0.27, 0.045);
    p.ball(
      petals[Math.floor(random() * petals.length)],
      xx,
      y,
      zz,
      0.21,
      0.14,
      0.21,
    );
  }
}
function roadArt(p, model) {
  const r = model.halfWidth;
  for (const [a, b] of model.lanes) {
    const alongX = a.z === b.z,
      length = Math.hypot(b.x - a.x, b.z - a.z),
      x = (a.x + b.x) / 2,
      z = (a.z + b.z) / 2;
    const slab = (color, y, w, h, extent = 0) =>
      p.box(
        color,
        x,
        y,
        z,
        alongX ? length + extent : w,
        h,
        alongX ? w : length + extent,
      );
    slab("#d9cdb0", -0.025, 2 * r, 0.11, 0.14);
    slab("#f1dbb7", 0.035, 1.92 * r, 0.04, 0.15);
    slab("#a3a398", 0.066, 1.26 * r, 0.04, 0.09);
    slab("#bac0b0", 0.092, 1.18 * r, 0.025, 0.08);
    // Slightly raised, pale stone pavers on both sides of the avenue.
    for (let t = 1; t < length - 0.4; t += 2.0) {
      for (const sign of [-1, 1]) {
        const dx = alongX ? t : sign * r * 0.81,
          dz = alongX ? sign * r * 0.81 : t;
        p.box(
          "#d0bf9c",
          a.x + dx,
          0.064,
          a.z + dz,
          alongX ? 0.026 : r * 0.26,
          0.012,
          alongX ? r * 0.26 : 0.026,
        );
      }
    }
  }
  const crossings = model.nodes.filter((n) => n.roads.size > 2);
  for (const node of crossings) {
    p.pole("#bac0b0", node.x, 0.093, node.z, r * 1.25, 0.034, r * 1.25);
  }
  // Close-by crossings are rendered once, not once per graph edge.
  for (const [a, b] of model.lanes) {
    const alongX = a.z === b.z,
      length = Math.hypot(b.x - a.x, b.z - a.z);
    for (let t = 1.6; t < length - 1; t += 3.35) {
      const x = alongX ? a.x + t : a.x,
        z = alongX ? a.z : a.z + t;
      if (crossings.some((c) => Math.hypot(x - c.x, z - c.z) < r * 1.65))
        continue;
      p.box(
        "#f6e9be",
        x,
        0.118,
        z,
        alongX ? 1.04 : 0.075,
        0.013,
        alongX ? 0.075 : 1.04,
      );
    }
  }
  for (const c of crossings) {
    for (const n of c.roads) {
      if (Math.hypot(n.x - c.x, n.z - c.z) < r * 1.7) continue;
      const dx = Math.sign(n.x - c.x),
        dz = Math.sign(n.z - c.z);
      for (let k = -2; k <= 2; k++)
        p.box(
          "#f1e5c6",
          c.x + dx * r * 0.92 + dz * k * r * 0.21,
          0.123,
          c.z + dz * r * 0.92 + dx * k * r * 0.21,
          dx ? 0.46 : r * 0.13,
          0.02,
          dx ? r * 0.13 : 0.46,
        );
    }
  }
}
function landmarkArt(scene, p, parcel) {
  const { x, z, hw, hd, scale: s } = parcel,
    place = parcel.places[0];
  p.round("#bfaa89", x, 0.09, z, hw * 2 + 0.34 * s, 0.19, hd * 2 + 0.34 * s);
  p.round(
    place.kind === "park" ? "#aac482" : "#e9d4ab",
    x,
    0.19,
    z,
    hw * 2 + 0.2 * s,
    0.11,
    hd * 2 + 0.2 * s,
  );
  const front = z + hd;
  if (place.kind === "dining") {
    // The uploaded room is visible through an open timber storefront.
    const y = 3.0 * s,
      w = 2 * hw;
    for (const dx of [-1, 1]) {
      p.round(
        "#7d5c42",
        x + dx * hw * 0.9,
        y * 0.5,
        front - 0.04 * s,
        0.21 * s,
        y,
        0.22 * s,
      );
      p.add(
        "cap",
        "#de7c58",
        x + dx * hw * 0.71,
        2.38 * s,
        front + 0.08 * s,
        0.43 * s,
        0.62 * s,
        0.43 * s,
      );
      p.pole(
        "#6f5d43",
        x + dx * hw * 0.71,
        2.71 * s,
        front + 0.08 * s,
        0.3 * s,
        0.1 * s,
        0.3 * s,
      );
      p.pole(
        "#bf9552",
        x + dx * hw * 0.71,
        2.01 * s,
        front + 0.08 * s,
        0.14 * s,
        0.19 * s,
        0.14 * s,
      );
    }
    p.round("#507e72", x, y + 0.1 * s, front, w, 0.29 * s, 0.58 * s);
    p.round("#ba915a", x, y + 0.32 * s, front, w + 0.2 * s, 0.12 * s, 0.7 * s);
    for (let i = 0; i < 5; i++)
      p.round(
        i % 2 ? "#c66b4f" : "#df8e6b",
        x + (i - 2) * 0.39 * s,
        y - 0.33 * s,
        front + 0.09 * s,
        0.36 * s,
        0.52 * s,
        0.07 * s,
      );
    paintSign(
      scene,
      place.name,
      x,
      3.39 * s,
      front + 0.36 * s,
      3.2 * s,
      0.6 * s,
      "#355f54",
    );
  } else if (place.kind === "park") {
    for (const dx of [-1, 1]) {
      p.round(
        "#b78359",
        x + dx * 1.22 * s,
        1.28 * s,
        front,
        0.24 * s,
        2.55 * s,
        0.26 * s,
      );
    }
    p.round("#8b6549", x, 2.52 * s, front, 3.32 * s, 0.31 * s, 0.35 * s);
    paintSign(
      scene,
      place.name,
      x,
      2.52 * s,
      front + 0.21 * s,
      2.21 * s,
      0.46 * s,
      "#698653",
    );
  }
  for (const dir of [-1, 1]) {
    if (place.kind === "park") continue;
    const lx = x + dir * (hw - 0.29 * s),
      lz = front + 0.3 * s;
    p.add("cap", "#bd8161", lx, 0.31 * s, lz, 0.65 * s, 0.51 * s, 0.65 * s);
    p.ball(
      dir > 0 ? "#759e69" : "#90ad6b",
      lx,
      0.66 * s,
      lz,
      0.67 * s,
      0.62 * s,
      0.65 * s,
    );
  }
  if (parcel.places.length > 1 || !["park", "dining"].includes(place.kind)) {
    const postX = x + Math.min(1.55 * s, hw * 0.65);
    p.round(
      wood,
      postX,
      0.67 * s,
      front + 0.34 * s,
      0.14 * s,
      1.3 * s,
      0.14 * s,
    );
    paintSign(
      scene,
      place.name,
      postX,
      1.13 * s,
      front + 0.42 * s,
      1.72 * s,
      0.46 * s,
      "#78624e",
    );
  }
}
function neighbourhood(scene, p, model) {
  const used = [],
    random = seeded(171603);
  const avoid = (x, z, r) =>
    model.parcels.some(
      (a) => Math.abs(x - a.x) < a.hw + r && Math.abs(z - a.z) < a.hd + r,
    ) ||
    model.lanes.some(([a, b]) => {
      const near = closestPoint({ x, z }, a, b);
      return Math.hypot(x - near.x, z - near.z) < model.halfWidth + r;
    }) ||
    used.some((s) => Math.hypot(x - s.x, z - s.z) < r + s.r + 0.42);
  let idx = 0;
  for (const [a, b] of model.lanes) {
    const dx = Math.sign(b.x - a.x),
      dz = Math.sign(b.z - a.z),
      length = Math.hypot(a.x - b.x, a.z - b.z);
    for (const side of [-1, 1])
      for (let d = 1.8; d < length + 0.5; d += 3.7) {
        const nx = -dz * side,
          nz = dx * side,
          x = a.x + dx * d,
          z = a.z + dz * d;
        const propX = x + nx * (model.halfWidth + 0.23),
          propZ = z + nz * (model.halfWidth + 0.23);
        const t = random();
        if (!avoid(propX, propZ, 0.17) && t < 0.48) {
          if (t < 0.12) lamp(p, propX, propZ);
          else tree(p, propX, propZ, 0.64 + random() * 0.21, idx * 291 + 7);
          used.push({ x: propX, z: propZ, r: 0.35 });
        }
        const r = 1.8 + random() * 0.54,
          gap = r + model.halfWidth + 0.88 + random() * 0.72,
          px = x + nx * gap,
          pz = z + nz * gap;
        if (avoid(px, pz, r) || idx > 200) continue;
        idx++;
        if (idx % 3 === 0) {
          tree(p, px, pz, 1.05 + random() * 0.2, idx + 92);
          seat(p, px + nx, pz + nz, Math.atan2(-nx, -nz));
        } else if (idx % 3 === 1) {
          flowerbed(p, px, pz, 0.92 + random() * 0.2, idx * 331);
        } else {
          tree(p, px, pz, 0.92 + random() * 0.2, idx + 49);
        }
        used.push({ x: px, z: pz, r });
      }
  }
}

export function drawDistrict(scene, model) {
  const p = new StreetProps(scene),
    xs = model.parcels.map((v) => v.x),
    zs = model.parcels.map((v) => v.z);
  const midX = (Math.min(...xs) + Math.max(...xs)) / 2,
    midZ = (Math.min(...zs) + Math.max(...zs)) / 2;
  const span = Math.max(
    48,
    Math.max(...xs) - Math.min(...xs),
    Math.max(...zs) - Math.min(...zs),
  );
  const floor = new THREE.Mesh(
    new THREE.PlaneGeometry(span + 600, span + 600),
    new THREE.MeshStandardMaterial({ color: "#b1c68b", roughness: 0.94 }),
  );
  floor.rotation.x = -Math.PI / 2;
  floor.position.set(midX, -0.115, midZ);
  floor.receiveShadow = true;
  scene.add(floor);
  const rand = seeded(193196);
  for (let i = 0; i < 42; i++) {
    const t = (i * Math.PI * 2) / 42,
      r = span * 0.79 + 31 + rand() * 15;
    p.ball(
      i % 4 === 0 ? "#99b795" : "#a6bf93",
      midX + Math.sin(t) * r,
      -0.28,
      midZ + Math.cos(t) * r,
      12 + rand() * 13,
      7 + rand() * 11,
      10 + rand() * 13,
    );
  }
  roadArt(p, model);
  for (const parcel of model.parcels)
    for (const site of parcel.sites) landmarkArt(scene, p, site);
  neighbourhood(scene, p, model);
  p.finish();
  const collapsed = new THREE.Matrix4().makeScale(0, 0, 0);
  return (eye, hero, overview) => {
    for (const prop of p.props) {
      const hidden = !overview && obscuresHero(eye, hero, prop);
      if (hidden === prop.hidden) continue;
      prop.hidden = hidden;
      for (const [mesh, index, matrix] of prop.slots) {
        mesh.setMatrixAt(index, hidden ? collapsed : matrix);
        mesh.instanceMatrix.needsUpdate = true;
      }
    }
  };
}

// Cull a whole foreground prop if its footprint intercepts the view to the
// resident's feet. Changing instances only on the transition keeps batching.
export function obscuresHero(eye, hero, prop) {
  const dx = eye.x - hero.x,
    dz = eye.z - hero.z,
    l2 = dx * dx + dz * dz;
  if (l2 < 0.1) return false;
  const t = ((prop.x - hero.x) * dx + (prop.z - hero.z) * dz) / l2;
  if (t <= 0.015 || t > 1 + prop.radius / Math.sqrt(l2)) return false;
  const tt = Math.min(1, t);
  if (
    Math.hypot(prop.x - hero.x - tt * dx, prop.z - hero.z - tt * dz) >
    prop.radius + 0.78
  )
    return false;
  const lowestT = Math.max(0, tt - prop.radius / Math.sqrt(l2));
  return eye.y * lowestT + 0.28 * (1 - lowestT) < prop.height + 0.55;
}
