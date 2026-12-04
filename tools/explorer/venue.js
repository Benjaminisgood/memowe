import * as THREE from "three";
import {
  assetStream,
  renderScene,
  fitObject,
  shaded,
} from "./venue-rendering.js";

const $ = (id) => document.getElementById(id);
const tell = (type, extra = {}) =>
  window.MemoweVenue?.postMessage(JSON.stringify({ type, ...extra }));
let assets = assetStream();
window.memoweVenueChunk = (key, part) => assets.chunk(key, part);
const names = {
  museum: "纪念馆",
  shop: "星球商店",
  tasks: "任务大厅",
  paired: "双人茶室",
};
const canvas = $("view"),
  camera = new THREE.PerspectiveCamera(39, 1, 0.04, 90);
const ray = new THREE.Raycaster(),
  uv = new THREE.Vector2(),
  focus = new THREE.Vector3();
const picks = [],
  displays = [],
  pointers = new Map();
let scene,
  renderer,
  kind,
  items,
  selected = null,
  ready = false,
  active = true,
  pending = false;
let yaw = 0.08,
  pitch = 0.21,
  magnification = 1,
  startTime = 0,
  lastGap = 0,
  moved = false,
  frameId = 0;
const material = (color, roughness = 0.68) =>
  new THREE.MeshStandardMaterial({ color, roughness });
function slab(parent, dimensions, position, color) {
  const g = new THREE.Mesh(
    new THREE.BoxGeometry(...dimensions),
    material(color),
  );
  g.position.set(...position);
  g.castShadow = true;
  g.receiveShadow = true;
  parent.add(g);
  return g;
}
function textTexture(w, h, paint) {
  const c = document.createElement("canvas");
  c.width = w;
  c.height = h;
  paint(c.getContext("2d"), w, h);
  const tx = new THREE.CanvasTexture(c);
  tx.colorSpace = THREE.SRGBColorSpace;
  tx.anisotropy = 4;
  return tx;
}
function titleLine(ctx, text, x, y, max, firstSize, min = 32) {
  let px = firstSize;
  ctx.font = "700 " + px + 'px -apple-system,"PingFang SC",sans-serif';
  while (px > min && ctx.measureText(text).width > max) {
    px -= 2;
    ctx.font = "700 " + px + 'px -apple-system,"PingFang SC",sans-serif';
  }
  ctx.fillText(text, x, y, max);
}
function cardTexture(item, mode) {
  return textTexture(1024, 600, (c, w, h) => {
    const ticket = mode === "shop",
      memory = mode === "museum",
      tea = mode === "paired",
      color = ticket
        ? "#234c49"
        : memory
          ? "#743e53"
          : tea
            ? "#606a40"
            : "#305768";
    c.fillStyle = ticket ? "#fff0d6" : memory ? "#ffefd9" : "#f3e5c1";
    c.fillRect(0, 0, w, h);
    c.strokeStyle = ticket ? "#bb7950" : "#a98d62";
    c.lineWidth = 5;
    c.strokeRect(17, 17, w - 34, h - 34);
    c.fillStyle = color;
    c.fillRect(32, 32, ticket ? 213 : 80, h - 64);
    c.save();
    c.translate(ticket ? 132 : 73, h * 0.51);
    c.rotate(-Math.PI * 0.5);
    c.fillStyle = "#fff1d0";
    c.textAlign = "center";
    c.textBaseline = "middle";
    c.font = '650 48px -apple-system,"PingFang SC",sans-serif';
    c.fillText(names[mode], 0, 0);
    c.restore();
    const x = ticket ? 285 : 153;
    c.fillStyle = color;
    c.textAlign = "left";
    c.textBaseline = "middle";
    c.font = '600 44px -apple-system,"PingFang SC",sans-serif';
    c.fillText(
      ticket ? "双人兑换券" : memory ? "收藏札记" : tea ? "双人茶话" : "委托单",
      x,
      126,
    );
    c.fillStyle = "#302f2e";
    titleLine(c, String(item.title || ""), x, 278, w - x - 62, 94, 47);
    c.strokeStyle = "#b79d77";
    c.setLineDash([13, 10]);
    c.lineWidth = 3;
    c.beginPath();
    c.moveTo(x, 362);
    c.lineTo(w - 65, 362);
    c.stroke();
    c.setLineDash([]);
    c.fillStyle = color;
    c.font = '650 53px -apple-system,"PingFang SC",sans-serif';
    const detail = ticket
      ? String(item.price ?? 0) + " 恋爱币"
      : memory
        ? item.description || "两人的收藏"
        : tea
          ? item.description || "两人一起玩"
          : String(item.reward ?? 0) + " 恋爱币";
    c.fillText(detail, x, 459, w - x - 62);
  });
}
function card(item, mode) {
  const group = new THREE.Group(),
    w = 1.99,
    h = 1.16;
  const panel = slab(
    group,
    [w, h, 0.073],
    [0, h * 0.5, 0],
    mode === "shop" ? "#b87055" : mode === "museum" ? "#8c7854" : "#937451",
  );
  const ink = new THREE.Mesh(
    new THREE.PlaneGeometry(w, h),
    new THREE.MeshBasicMaterial({ map: cardTexture(item, mode) }),
  );
  ink.position.set(0, h * 0.5, 0.039);
  group.add(ink);
  panel.castShadow = true;
  if (mode === "shop") {
    slab(group, [1.73, 0.06, 0.36], [0, -0.008, -0.05], "#92704a");
    slab(group, [0.12, 0.71, 0.08], [0, 0.29, -0.18], "#8c6c50").rotation.x =
      -0.33;
  } else if (mode === "tasks") {
    const pin = new THREE.Mesh(
      new THREE.SphereGeometry(0.062, 16, 10),
      material("#bf624e"),
    );
    pin.position.set(0, h - 0.044, 0.061);
    group.add(pin);
  }
  return group;
}
function labelFor(item) {
  const b = document.createElement("button");
  b.className = "item";
  b.textContent = item.title;
  b.dataset.itemId = item.id;
  b.setAttribute("aria-label", "查看" + item.title);
  b.onclick = () => selectItem(item.id);
  $("labels").append(b);
  return b;
}
function selectItem(id) {
  if (!ready || pending) return;
  focusItem(id);
  tell("select", { id });
}
function focusItem(id) {
  const d = displays.find((it) => it.id === id);
  if (!d) return false;
  selected = id;
  magnification = 1.3;
  return true;
}
window.focusVenueItem = focusItem;
async function putItems(batch) {
  for (const [i, item] of items.entries()) {
    let object = null,
      loaded = false;
    const primary = i === 0,
      side = i === 1 ? -1 : 1;
    let xyz;
    if (kind === "museum") {
      xyz = primary ? [0, 1.25, -0.06] : [side * 2.2, 0.955, -1.15];
      const gltf = item.modelKey ? await batch.read(item.modelKey) : null;
      if (gltf) {
        object = fitObject(
          gltf.scene.clone(true),
          primary ? 1.56 : 1.03,
          primary ? 1.6 : 0.98,
          primary ? 1.56 : 1.0,
        );
        loaded = !!object;
      }
      if (!object) {
        object = card(item, kind);
        object.scale.setScalar(primary ? 0.78 : 0.5);
      }
    } else if (kind === "paired") {
      object = card(item, kind);
      xyz = primary ? [0.24, 1.13, -0.12] : [side * 1.2, 1.125, -0.51];
      object.scale.setScalar(primary ? 0.74 : 0.39);
    } else {
      object = card(item, kind);
      if (kind === "shop") {
        xyz = primary ? [0, 1.14, 0.07] : [side * 2.12, 1.93, -1.68];
        object.scale.setScalar(primary ? 1.22 : 0.58);
      } else {
        xyz = primary ? [0, 1.4, -2.01] : [side * 1.31, 1.76, -2.01];
        object.scale.setScalar(primary ? 1.05 : 0.51);
      }
    }
    object.position.set(...xyz);
    if (kind !== "tasks") object.rotation.y = primary ? -0.02 : side * -0.17;
    object.userData.itemId = item.id;
    roomRoot.add(object);
    picks.push(object);
    const box = new THREE.Box3().setFromObject(object),
      middle = box.getCenter(new THREE.Vector3());
    const anchor = new THREE.Vector3(
      middle.x,
      box.min.y - 0.055,
      box.max.z + 0.05,
    );
    displays.push({
      id: item.id,
      modelKey: item.modelKey || null,
      modelLoaded: loaded,
      object,
      anchor,
      middle,
      label: labelFor(item),
    });
  }
}
function enterDoor(key) {
  if (pending || !ready) return;
  pending = true;
  document.body.classList.add("leaving");
  setTimeout(() => tell("door", { kind: key }), 285);
}
function resize() {
  if (!renderer) return;
  renderer.setSize(innerWidth, innerHeight, false);
  camera.aspect = innerWidth / Math.max(innerHeight, 1);
  camera.updateProjectionMatrix();
}
function frame(time) {
  frameId = requestAnimationFrame(frame);
  if (!active || !ready || document.hidden) return;
  let target =
    kind === "tasks"
      ? new THREE.Vector3(0, 1.93, -0.84)
      : new THREE.Vector3(0, 1.66, -0.1);
  if (previewCenter) target.copy(previewCenter);
  const current = displays.find((x) => x.id === selected);
  if (current && magnification > 1.09) target = current.middle;
  const landing = Math.max(0, 1 - (time - startTime) / 600);
  const width = kind === "museum" ? 3.62 : kind === "tasks" ? 3.85 : 4.06;
  const distance =
    Math.max(kind === "museum" ? 3.12 : 3.4, width / camera.aspect) /
      (2 * Math.tan(THREE.MathUtils.degToRad(camera.fov) * 0.5)) /
      magnification +
    landing * 1.35;
  focus.lerp(target, 0.13);
  camera.position.set(
    focus.x + distance * Math.sin(yaw) * Math.cos(pitch),
    focus.y + distance * Math.sin(pitch),
    focus.z + distance * Math.cos(yaw) * Math.cos(pitch),
  );
  camera.lookAt(focus);
  camera.updateMatrixWorld();
  const occupied = [];
  for (const display of displays) {
    const p = display.anchor.clone().project(camera),
      x = ((p.x + 1) * innerWidth) / 2,
      y = ((1 - p.y) * innerHeight) / 2;
    const label = display.label,
      show =
        p.z > -1 &&
        p.z < 1 &&
        x > 25 &&
        x < innerWidth - 25 &&
        y > 15 &&
        y < innerHeight - 48 &&
        !occupied.some((q) => Math.abs(q.x - x) < 82 && Math.abs(q.y - y) < 24);
    label.hidden = !show;
    if (show) {
      occupied.push({ x, y });
      label.style.transform =
        "translate(" +
        Math.round(x) +
        "px," +
        Math.round(y) +
        "px) translate(-50%,0)";
    }
  }
  renderer.render(scene, camera);
}
let roomRoot, previewCenter;
let revision = 0;
let series = Promise.resolve();
function disposeRoom() {
  cancelAnimationFrame(frameId);
  picks.length = 0;
  displays.length = 0;
  $("labels").replaceChildren();
  if (!roomRoot) return;
  scene.remove(roomRoot);
  const materials = new Set(),
    geometries = new Set(),
    textures = new Set();
  roomRoot.traverse((o) => {
    if (o.geometry) geometries.add(o.geometry);
    if (o.material)
      for (const mat of Array.isArray(o.material) ? o.material : [o.material])
        materials.add(mat);
  });
  for (const mat of materials) {
    for (const key of Object.keys(mat))
      if (mat[key]?.isTexture) textures.add(mat[key]);
    mat.dispose();
  }
  for (const geometry of geometries) geometry.dispose();
  for (const texture of textures) texture.dispose();
}
const doorHits = [];
function physicalDoors() {
  doorHits.length = 0;
  for (const [side, key] of Object.keys(names)
    .filter((id) => id !== kind)
    .entries()) {
    const g = new THREE.Group();
    g.userData.venue = key;
    const wood =
      kind === "museum" ? "#765349" : kind === "shop" ? "#79958a" : "#567b79";
    slab(g, [0.84, 1.78, 0.14], [0, 0.89, 0], wood);
    for (const s of [-1, 1])
      slab(g, [0.078, 1.86, 0.19], [s * 0.444, 0.92, 0.02], "#c3a16d");
    slab(g, [0.95, 0.12, 0.23], [0, 1.83, 0.02], "#e1b978");
    slab(g, [0.6, 1.15, 0.048], [0, 0.79, 0.097], "#417268");
    const sign = slab(g, [0.69, 0.3, 0.07], [0, 1.53, 0.122], "#bca172");
    const plaque = new THREE.Mesh(
      new THREE.PlaneGeometry(0.658, 0.265),
      new THREE.MeshBasicMaterial({
        map: textTexture(512, 180, (ctx, w, h) => {
          ctx.fillStyle = "#37574d";
          ctx.fillRect(0, 0, w, h);
          ctx.fillStyle = "#ffdf9f";
          ctx.textAlign = "center";
          ctx.textBaseline = "middle";
          titleLine(ctx, names[key], w / 2, h / 2, w - 29, 83, 60);
        }),
      }),
    );
    plaque.position.copy(sign.position);
    plaque.position.z += 0.038;
    g.add(plaque);
    const knob = new THREE.Mesh(
      new THREE.SphereGeometry(0.054, 12, 8),
      material("#d6a05a"),
    );
    knob.position.set(0.24, 0.89, 0.16);
    g.add(knob);
    g.position.set([-3.03, 3.03, 2.98][side], 0.11, [-1.02, -1.02, 1.31][side]);
    g.rotation.y = [0.58, -0.58, -0.82][side];
    roomRoot.add(g);
    doorHits.push(g);
  }
}
window.startVenue = (config) => {
  const gen = ++revision,
    batch = assets;
  assets = assetStream();
  pending = true;
  ready = false;
  document.body.classList.add("leaving");
  series = series
    .catch(() => {})
    .then(async () => {
      if (gen !== revision) return;
      disposeRoom();
      kind = config.kind;
      const preview = kind === "model";
      if (!preview && !(kind in names)) throw Error("未知场馆");
      items = (config.items || []).slice(0, 3);
      const background =
        kind === "museum"
          ? "#65867a"
          : kind === "shop"
            ? "#e9c7b4"
            : kind === "paired"
              ? "#c5c9a9"
              : "#adbdb7";
      if (!renderer)
        ({ scene, renderer } = renderScene(canvas, background, 8, 1));
      else scene.background.set(background);
      roomRoot = new THREE.Group();
      scene.add(roomRoot);
      const gltf = await batch.read("room");
      if (!gltf) throw Error("模型没有载入");
      previewCenter = null;
      doorHits.length = 0;
      if (preview) {
        const model = fitObject(gltf.scene, 2.4, 2.4, 2.4);
        if (!model) throw Error("模型中没有可显示的内容");
        roomRoot.add(model);
        previewCenter = new THREE.Box3().setFromObject(model).getCenter(new THREE.Vector3());
        canvas.setAttribute("aria-label", "可旋转和缩放的三维模型");
      } else {
        roomRoot.add(shaded(gltf.scene));
        await putItems(batch);
        physicalDoors();
      }
      batch.clear();
      if (gen !== revision) return;
      pointers.clear();
      moved = false;
      selected = null;
      magnification = 1;
      yaw = 0.08;
      pitch = 0.21;
      active = true;
      pending = false;
      if (previewCenter) focus.copy(previewCenter);
      else focus.set(0, 1.63, -0.25);
      resize();
      startTime = performance.now();
      ready = true;
      frame(startTime);
      document.body.classList.add("ready");
      document.body.classList.remove("leaving");
      // The native loading cover can be dismissed once WebKit has composited the room.
      await new Promise((r) =>
        requestAnimationFrame(() => requestAnimationFrame(r)),
      );
      if (gen === revision) tell("ready", { kind });
    })
    .catch((e) => {
      if (gen === revision)
        tell("error", { kind, message: String(e.message || e) });
    });
  return series;
};
window.memoweVenueState = () => ({
  ready,
  kind,
  selected,
  zoom: magnification,
  yaw,
  items: displays.map((d) => ({
    id: d.id,
    modelKey: d.modelKey,
    modelLoaded: d.modelLoaded,
  })),
});
window.setVenueActive = (value) => {
  active = !!value;
  if (value) {
    pending = false;
    document.body.classList.remove("leaving");
  }
};
function adjust(scale) {
  magnification = THREE.MathUtils.clamp(magnification * scale, 0.57, 2.22);
}
$("minus").onclick = () => adjust(0.83);
$("plus").onclick = () => adjust(1.2);
window.addEventListener("resize", resize);
const gap = () => {
  const [a, b] = pointers.values();
  return Math.hypot(a.x - b.x, a.y - b.y);
};
canvas.onpointerdown = (e) => {
  canvas.setPointerCapture(e.pointerId);
  pointers.set(e.pointerId, {
    x: e.clientX,
    y: e.clientY,
    sx: e.clientX,
    sy: e.clientY,
  });
  if (pointers.size === 1) moved = false;
  if (pointers.size === 2) {
    moved = true;
    lastGap = gap();
  }
};
canvas.onpointermove = (e) => {
  const p = pointers.get(e.pointerId);
  if (!p) return;
  const dx = e.clientX - p.x,
    dy = e.clientY - p.y;
  p.x = e.clientX;
  p.y = e.clientY;
  if (pointers.size === 2) {
    const d = gap();
    if (d && lastGap) adjust(d / lastGap);
    lastGap = d;
  } else {
    if (Math.abs(e.clientX - p.sx) + Math.abs(e.clientY - p.sy) > 6)
      moved = true;
    if (moved) {
      yaw = previewCenter ? yaw - dx * 0.009 : THREE.MathUtils.clamp(yaw - dx * 0.009, -1.08, 1.08);
      pitch = previewCenter ? THREE.MathUtils.clamp(pitch + dy * 0.007, -1.49, 1.49) : THREE.MathUtils.clamp(pitch + dy * 0.007, 0.03, 1.07);
    }
  }
};
canvas.onpointerup = (e) => {
  if (!pointers.has(e.pointerId)) return;
  pointers.delete(e.pointerId);
  if (pointers.size || moved || !ready) return;
  uv.set((e.clientX / innerWidth) * 2 - 1, 1 - (e.clientY / innerHeight) * 2);
  ray.setFromCamera(uv, camera);
  const hit = ray.intersectObjects([...picks, ...doorHits], true)[0];
  let object = hit?.object;
  while (object && !object.userData.itemId && !object.userData.venue)
    object = object.parent;
  if (object?.userData.venue) enterDoor(object.userData.venue);
  else if (object) selectItem(object.userData.itemId);
};
canvas.onpointercancel = (e) => pointers.delete(e.pointerId);
window.addEventListener("pagehide", () => cancelAnimationFrame(frameId));
tell("boot");
