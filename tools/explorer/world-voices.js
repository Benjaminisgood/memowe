import * as THREE from "three";

const axes = [
  new THREE.Vector3(1, 0, 0),
  new THREE.Vector3(-1, 0, 0),
  new THREE.Vector3(0, 1, 0),
  new THREE.Vector3(0, -1, 0),
  new THREE.Vector3(0, 0, 1),
  new THREE.Vector3(0, 0, -1),
];
const inUnit = (value) => Number.isFinite(value) && value >= 0 && value <= 1;

export class VoiceMarkers {
  constructor(camera, send) {
    this.camera = camera;
    this.send = send;
    this.rows = [];
    this.markers = new Map();
    this.ray = new THREE.Raycaster();
    this.v = new THREE.Vector3();
    this.origin = new THREE.Vector3();
    this.panel = document.getElementById("voicePickBar");
    this.hint = document.getElementById("voicePickHint");
    this.layer = document.getElementById("voiceMarkers");
    this.meshes = [];
    this.picking = false;
    this.checkedCamera = new THREE.Matrix4();
    this.nextCheck = 0;
    this.dirty = true;
    document.getElementById("voiceCancel").onclick = () => {
      this.pick(false);
      this.send("voiceCancel");
    };
  }

  bind(root, meshes) {
    // Capture only the authored object. The surrounding walkable platform,
    // avatars and interactive markers must not change these coordinates.
    this.box = new THREE.Box3().setFromObject(root);
    this.size = this.box.getSize(new THREE.Vector3());
    this.tolerance = Math.max(this.size.length() * 1e-5, 1e-5);
    this.meshes = meshes;
    this.meshBoxes = new Map(
      meshes.map((mesh) => {
        if (!mesh.geometry.boundingBox) mesh.geometry.computeBoundingBox();
        return [
          mesh,
          mesh.geometry.boundingBox
            .clone()
            .applyMatrix4(mesh.matrixWorld)
            .expandByScalar(this.tolerance),
        ];
      }),
    );
    this.set(this.rows);
  }
  pick(value) {
    this.picking = !!value && !!this.box;
    this.panel.hidden = !this.picking;
    this.layer.hidden = this.picking;
    this.hint.textContent = "点一下要留言的物件";
    return this.picking;
  }
  set(rows) {
    this.rows = Array.isArray(rows) ? rows : [];
    if (!this.box) return;
    const keep = new Set();
    for (const p of this.rows) {
      if (typeof p?.id !== "string" || !p.id || ![p.x, p.y, p.z].every(inUnit))
        continue;
      keep.add(p.id);
      const point = new THREE.Vector3(p.x, p.y, p.z)
        .multiply(this.size)
        .add(this.box.min);
      const old = this.markers.get(p.id);
      if (old && old.point.equals(point)) continue;
      const button = old?.button ?? document.createElement("button");
      if (!old) {
        button.className = "voicePin";
        button.type = "button";
        button.dataset.voiceId = p.id;
        button.setAttribute("aria-label", "打开物件上的留言");
        button.textContent = p.kind === "photo" ? "▧" : p.kind === "text" ? "✎" : "♪";
        button.hidden = true;
        button.onclick = () => {
          if (!this.picking) this.send("voiceOpen", { id: p.id });
        };
        this.layer.appendChild(button);
      }
      this.markers.set(p.id, {
        button,
        point,
        mesh: this.meshFor(point),
        front: true,
      });
    }
    for (const [id, m] of this.markers)
      if (!keep.has(id)) {
        m.button.remove();
        this.markers.delete(id);
      }
    this.dirty = true;
  }
  meshFor(point) {
    // The server stores normalized surface coordinates, not transient mesh IDs.
    // Resolve the surface on reopening so the object itself is also tappable.
    const candidates = this.meshes.filter((m) =>
      this.meshBoxes.get(m).containsPoint(point),
    );
    if (candidates.length === 1) return candidates[0];
    this.ray.far = this.tolerance * 5;
    for (const axis of axes) {
      this.origin.copy(point).addScaledVector(axis, -this.tolerance * 2);
      this.ray.set(this.origin, axis);
      const hit = this.ray
        .intersectObjects(candidates, false)
        .find((h) => h.point.distanceTo(point) <= this.tolerance);
      if (hit) return hit.object;
    }
    return null;
  }
  tap(clientX, clientY, canvas) {
    if (!this.box || (!this.picking && !this.markers.size)) return;
    const rect = canvas.getBoundingClientRect();
    this.camera.updateMatrixWorld();
    this.ray.far = Infinity;
    this.ray.setFromCamera(
      new THREE.Vector2(
        (2 * (clientX - rect.left)) / rect.width - 1,
        1 - (2 * (clientY - rect.top)) / rect.height,
      ),
      this.camera,
    );
    const hit = this.ray.intersectObjects(this.meshes, false)[0];
    if (!hit) {
      if (this.picking) this.hint.textContent = "请点中场景里的物件";
      return;
    }
    if (this.picking) {
      const p = hit.point.clone().sub(this.box.min);
      for (const axis of ["x", "y", "z"])
        p[axis] =
          this.size[axis] > 0
            ? THREE.MathUtils.clamp(p[axis] / this.size[axis], 0, 1)
            : 0.5;
      this.pick(false);
      this.send("voiceAnchor", { x: p.x, y: p.y, z: p.z });
      return;
    }
    let nearest,
      distance = Infinity;
    for (const [id, m] of this.markers) {
      if (m.mesh !== hit.object) continue;
      const d = m.point.distanceToSquared(hit.point);
      if (d < distance) {
        nearest = id;
        distance = d;
      }
    }
    if (nearest) this.send("voiceOpen", { id: nearest });
  }
  render(now) {
    if (!this.markers.size || this.picking) return;
    const check =
      this.dirty ||
      (now >= this.nextCheck &&
        !this.checkedCamera.equals(this.camera.matrixWorld));
    if (check) {
      this.dirty = false;
      this.nextCheck = now + 180;
      this.checkedCamera.copy(this.camera.matrixWorld);
    }
    const shown = [];
    for (const m of this.markers.values()) {
      this.v.copy(m.point).project(this.camera);
      let visible =
        this.v.z > -1 &&
        this.v.z < 1 &&
        Math.abs(this.v.x) < 1 &&
        Math.abs(this.v.y) < 1;
      const x = ((this.v.x + 1) * innerWidth) / 2,
        y = ((1 - this.v.y) * innerHeight) / 2;
      if (check && visible) {
        this.v.copy(m.point).sub(this.camera.position);
        this.ray.far = this.v.length() - this.tolerance * 4;
        this.ray.set(this.camera.position, this.v.normalize());
        m.front = !this.ray.intersectObjects(this.meshes, false).length;
      }
      visible = visible && m.front;
      m.button.hidden = !visible;
      if (!visible) continue;
      // A second message on the same tabletop gets its own tap target.
      let labelY = y;
      while (
        shown.some((p) => Math.abs(p.x - x) < 34 && Math.abs(p.y - labelY) < 36)
      )
        labelY -= 36;
      shown.push({ x, y: labelY });
      m.button.style.transform = `translate(${x.toFixed(1)}px,${labelY.toFixed(1)}px) translate(-50%,-100%)`;
    }
  }
}
