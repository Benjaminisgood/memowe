import * as THREE from "three";
import { fitObject } from "./venue-rendering.js";
import { applyOutfit, walkingClip } from "./resident-appearance.js";

const finite = Number.isFinite;
function residentLabel(name, remote) {
  const b = document.createElement("div");
  b.className = "nameplate" + (remote ? " remote" : "");
  b.textContent = name;
  b.hidden = true;
  document.getElementById("people").append(b);
  return b;
}
function avatar(gltf, role, palette, height = 1.74) {
  const copy = gltf.scene.clone(true);
  // Instances share geometry, but each member has an independent outfit.
  const materials = new Map();
  const clone = (m) => {
    if (!materials.has(m)) materials.set(m, m.clone());
    return materials.get(m);
  };
  copy.traverse((o) => {
    if (o.isMesh)
      o.material = Array.isArray(o.material)
        ? o.material.map(clone)
        : clone(o.material);
  });
  applyOutfit(copy, role, palette);
  const root = fitObject(
      copy,
      (height * 1.23) / 1.74,
      height,
      (height * 1.23) / 1.74,
    ),
    mixer = new THREE.AnimationMixer(copy);
  const source = walkingClip(gltf.animations),
    action = source ? mixer.clipAction(source) : null;
  if (action) {
    action.play();
    action.paused = true;
  }
  return {
    root,
    mixer,
    action,
    dispose() {
      mixer.stopAllAction();
      mixer.uncacheRoot(copy);
      for (const mat of materials.values()) mat.dispose();
    },
  };
}
const delta = (a, b) => Math.hypot(a.x - b.x, a.z - b.z);
export class Residents {
  constructor(
    scene,
    assets,
    send,
    { height = 1.74, ground = () => 0.21, includeY = false } = {},
  ) {
    this.height = height;
    this.ground = ground;
    this.includeY = includeY;
    this.scene = scene;
    this.assets = assets;
    this.send = send;
    this.others = new Map();
    this.route = [];
    this.lastSent = null;
    this.lastTime = 0;
    this.active = true;
    this.v = new THREE.Vector3();
  }
  async setup(options) {
    const gltf = await this.assets.read("actor");
    if (!gltf) return;
    const actor = avatar(gltf, options.role, options.palette);
    actor.root.position.set(options.spawnSlot === 1 ? 0.79 : -0.79, 0.21, 0);
    actor.root.rotation.y = 0.13;
    this.scene.add(actor.root);
    this.attachLocal(options, actor);
  }
  attachLocal(options, actor) {
    this.id = String(options.localId ?? "local");
    this.name = options.localName || "";
    this.local = {
      actor,
      name: this.name,
      label: residentLabel(this.name, false),
    };
  }
  async apply(list) {
    if (!Array.isArray(list)) return;
    const keep = new Set(),
      pending = [];
    for (const p of list) {
      if (!p?.id || String(p.id) === this.id || !finite(p.x) || !finite(p.z))
        continue;
      const id = String(p.id);
      keep.add(id);
      let record = this.others.get(id);
      if (!record) {
        record = {
          id,
          label: residentLabel(String(p.name || ""), true),
          signature: null,
        };
        this.others.set(id, record);
      }
      record.name = String(p.name || "");
      record.label.textContent = record.name;
      record.to = {
        x: p.x,
        z: p.z,
        y: this.includeY && finite(p.y) ? p.y : this.ground(p.x, p.z),
        yaw: finite(p.yaw) ? p.yaw : 0,
      };
      const sig = JSON.stringify([p.modelKey, p.role, p.palette]);
      if (record.signature !== sig) {
        record.signature = sig;
        record.loading = this.loadRemote(record, p, sig).catch(() => {
          if (record.signature === sig) record.signature = null;
        });
      }
      if (record.loading) pending.push(record.loading);
    }
    for (const [id, r] of this.others)
      if (!keep.has(id)) {
        r.signature = null;
        if (r.actor) {
          this.scene.remove(r.actor.root);
          r.actor.dispose();
        }
        r.label.remove();
        this.others.delete(id);
      }
    await Promise.all(pending);
  }
  async loadRemote(record, p, sig) {
    const gltf = await this.assets.read(p.modelKey);
    if (this.others.get(record.id) !== record || record.signature !== sig)
      return;
    if (!gltf) {
      record.signature = null;
      return;
    }
    const old = record.actor;
    const actor = avatar(gltf, p.role, p.palette, this.height);
    record.actor = actor;
    if (old) {
      actor.root.position.copy(old.root.position);
      this.scene.remove(old.root);
      old.dispose();
    } else actor.root.position.set(record.to.x, record.to.y, record.to.z);
    actor.root.rotation.y = record.to.yaw;
    this.scene.add(actor.root);
  }
  move(model, target) {
    if (!this.local || !model || !this.active) return false;
    const point = this.local.actor.root.position,
      start = { x: point.x, z: point.z };
    const nearest = model.nearestRoad(target);
    if (!nearest.edge || nearest.distance > 6) return false;
    const winner = nearest.edge
      .map((node) => {
        const path = model.route(start, { entry: node });
        if (!path.length) return null;
        path.push(nearest.point);
        return {
          path,
          cost: path.slice(1).reduce((v, p, i) => v + delta(p, path[i]), 0),
        };
      })
      .filter(Boolean)
      .sort((a, b) => a.cost - b.cost)[0];
    if (!winner) return false;
    this.route = winner.path.slice(1);
    return true;
  }
  sendPose(now, force = false) {
    if (!this.local || !this.active || !this.id) return;
    const o = this.local.actor.root;
    const p = {
      x: +o.position.x.toFixed(3),
      z: +o.position.z.toFixed(3),
      yaw: +o.rotation.y.toFixed(3),
    };
    if (this.includeY) p.y = +o.position.y.toFixed(3);
    if (
      !force &&
      (now - this.lastTime < 500 ||
        (this.lastSent &&
          delta(p, this.lastSent) < 0.025 &&
          (!this.includeY || Math.abs(p.y - this.lastSent.y) < 0.025) &&
          Math.abs(p.yaw - this.lastSent.yaw) < 0.02))
    )
      return;
    this.lastTime = now;
    this.lastSent = p;
    this.send("pose", p);
  }
  update(now, dt, camera, labelsVisible) {
    if (this.local) {
      const a = this.local.actor,
        o = a.root;
      let budget = dt * 4.1,
        dist = 0;
      while (this.route.length && budget > 0.00001) {
        const next = this.route[0],
          dx = next.x - o.position.x,
          dz = next.z - o.position.z,
          len = Math.hypot(dx, dz);
        if (len < 0.003) {
          this.route.shift();
          continue;
        }
        const step = Math.min(budget, len);
        o.position.x += (dx * step) / len;
        o.position.z += (dz * step) / len;
        o.rotation.y = Math.atan2(dx, dz);
        budget -= step;
        dist += step;
        if (step >= len) this.route.shift();
      }
      if (a.action) {
        a.action.paused = dist < 0.001;
        a.mixer.update(dt * 1.35);
      }

      this.sendPose(now);
    }
    for (const r of this.others.values())
      if (r.actor) {
        const o = r.actor.root,
          p = r.to,
          dx = p.x - o.position.x,
          dz = p.z - o.position.z;
        const ease = 1 - Math.exp(-dt * 8.2);
        o.position.y += (p.y - o.position.y) * ease;
        o.position.x += dx * ease;
        o.position.z += dz * ease;
        o.rotation.y +=
          Math.atan2(
            Math.sin(p.yaw - o.rotation.y),
            Math.cos(p.yaw - o.rotation.y),
          ) * ease;
        if (r.actor.action) {
          r.actor.action.paused = Math.hypot(dx, dz) < 0.042;
          r.actor.mixer.update(dt * 1.35);
        }
      }
  }
  pair() {
    if (!this.local) return null;
    for (const r of this.others.values()) if (r.actor) return [this.local, r];
    return null;
  }
  renderLabels(camera, visible) {
    const pair = this.pair();
    if (!pair) {
      if (this.local) this.putLabel(this.local, camera, visible, 0, 0);
      return;
    }
    const firstX = this.v.copy(pair[0].actor.root.position).project(camera).x;
    const nextX = this.v.copy(pair[1].actor.root.position).project(camera).x;
    const direction = firstX <= nextX ? -1 : 1;
    const gap = (Math.abs(firstX - nextX) * innerWidth) / 2;
    this.putLabel(pair[0], camera, visible, direction, gap < 11 ? 0.4 : 0);
    this.putLabel(pair[1], camera, visible, -direction, 0);
  }
  putLabel(r, camera, visible, direction, lift) {
    this.v.copy(r.actor.root.position);
    this.v.y += this.height + 0.14 + lift;
    this.v.project(camera);
    const x = ((this.v.x + 1) * innerWidth) / 2,
      y = ((1 - this.v.y) * innerHeight) / 2;
    r.label.hidden =
      !r.name ||
      !visible ||
      this.v.z > 1 ||
      x < 8 ||
      x > innerWidth - 8 ||
      y < 28 ||
      y > innerHeight - 15;
    r.label.style.transform =
      "translate(" +
      x.toFixed(1) +
      "px," +
      y.toFixed(1) +
      "px) translate(" +
      (direction === 0 ? "-50%" : direction > 0 ? "4%" : "-104%") +
      ",-100%)";
  }
  state() {
    const f = (r) => ({
      name: r.name,
      x: r.actor.root.position.x,
      z: r.actor.root.position.z,
      ...(this.includeY ? { y: r.actor.root.position.y } : {}),
      yaw: r.actor.root.rotation.y,
    });
    return {
      local: this.local ? { id: this.id, ...f(this.local) } : null,
      residents: [...this.others.values()]
        .filter((r) => r.actor)
        .map((r) => ({ id: r.id, ...f(r) })),
    };
  }
}
