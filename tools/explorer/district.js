import * as THREE from "three";
import { miniatureLots } from "./district-miniatures.js";
import { buildDistrict } from "./district-roads.js";
import { drawDistrict } from "./district-art.js";
import { assetStream, renderScene, fitObject } from "./venue-rendering.js";
import { Residents } from "./district-residents.js";

const el = (id) => document.getElementById(id);
const canvas = el("view"),
  assets = assetStream(),
  camera = new THREE.PerspectiveCamera(42, 1, 0.06, 1000);
const tell = (type, extra = {}) =>
  window.MemoweDistrict?.postMessage(JSON.stringify({ type, ...extra }));
window.memoweDistrictChunk = (key, part) => assets.chunk(key, part);
window.releaseDistrictModels = (keys) => {
  for (const key of keys) assets.release(key);
};
const ray = new THREE.Raycaster(),
  ndc = new THREE.Vector2(),
  focus = new THREE.Vector3(),
  goal = new THREE.Vector3();
const hitBuildings = [],
  labels = [],
  nodes = new Map(),
  pointers = new Map(),
  uv = new THREE.Vector3();
let model,
  places,
  origin,
  renderer,
  scene,
  sun,
  ready = false,
  active = true,
  started = false,
  leaving = null;
let yaw = 0.06,
  pitch = 0.62,
  distance = 19,
  zoom = 1,
  extent = 19,
  portrait = false,
  overview = false,
  plaza = false;
let people,
  artRoot,
  buildingsRoot,
  priorTime = 0;
let queuedResidents = [],
  repairs = Promise.resolve();
let loaded = 0,
  selectedId = null,
  pinch = 0,
  dragged = false,
  frameId;

const isVenue = (p) => String(p.id).startsWith("venue:");
function groupFocus() {
  const defaults = places.filter(isVenue);
  if (!overview && !plaza) return [origin];
  return overview || !defaults.length ? places : defaults;
}
function refreshFraming() {
  if (portrait) {
    const pair = people?.pair();
    if (pair) {
      const positions = pair.map((r) => r.actor.root.position);
      goal.copy(positions[0]).lerp(positions[1], 0.5);
      goal.y = 1.12;
      const span = positions[0].distanceTo(positions[1]) + 1.65;
      extent = Math.max(
        4.5,
        span /
          (2 *
            Math.tan(THREE.MathUtils.degToRad(camera.fov) * 0.5) *
            camera.aspect),
      );
      return;
    }
  }
  const visible = groupFocus();
  let x0 = Infinity,
    x1 = -Infinity,
    z0 = Infinity,
    z1 = -Infinity;
  for (const p of visible) {
    const site = nodes.get(p.id);
    const hw = site?.hw ?? 3,
      hd = site?.hd ?? 2;
    x0 = Math.min(x0, (site?.x ?? p.x) - hw);
    x1 = Math.max(x1, (site?.x ?? p.x) + hw);
    z0 = Math.min(z0, (site?.z ?? p.z) - hd);
    z1 = Math.max(z1, (site?.z ?? p.z) + hd);
  }
  const width = x1 - x0,
    depth = z1 - z0;
  goal.set((x0 + x1) / 2, 1.25, (z0 + z1) / 2);
  const a = Math.abs(Math.cos(yaw)),
    b = Math.abs(Math.sin(yaw));
  const fitH = ((width * a + depth * b) * 1.12) / Math.max(camera.aspect, 0.3);
  const fitV = (depth * a + width * b) * Math.sin(pitch) + 4.8;
  extent =
    (Math.max(fitH, fitV) * 0.5) /
      Math.tan(THREE.MathUtils.degToRad(camera.fov) * 0.5) +
    Math.max(width, depth) * 0.24;
}
function resize() {
  if (!renderer) return;
  renderer.setSize(innerWidth, innerHeight, false);
  camera.aspect = innerWidth / Math.max(1, innerHeight);
  camera.updateProjectionMatrix();
  refreshFraming();
}
function startVisit(id) {
  if (!ready || !active || leaving) return false;
  const p = places.find((p) => p.id === id);
  if (!p) return false;
  selectedId = id;
  el("chooser").hidden = true;
  el("destinationsToggle").setAttribute("aria-expanded", "false");
  const site = nodes.get(id);
  const eye = camera.position.clone(),
    end = new THREE.Vector3(site.x, 1.63, site.z + site.hd + 1.45);
  const look = camera
    .getWorldDirection(new THREE.Vector3())
    .multiplyScalar(Math.max(3, eye.distanceTo(focus)))
    .add(eye);
  leaving = {
    id,
    eye,
    end,
    look,
    lookEnd: new THREE.Vector3(site.x, 1.43, site.z + site.hd * 0.47),
    start: performance.now(),
  };
  return true;
}
window.enterDistrictPlace = startVisit;
function labelFor(p, site) {
  const b = document.createElement("button");
  b.className = "label" + (isVenue(p) ? " venue" : "");
  b.textContent = p.name;
  b.dataset.placeId = p.id;
  b.setAttribute("aria-label", "进入" + p.name);
  b.onclick = () => startVisit(p.id);
  el("labels").append(b);
  labels.push({ p, site, b });
  const menu = document.createElement("button");
  menu.textContent = p.name;
  menu.dataset.placeId = p.id;
  menu.onclick = () => startVisit(p.id);
  if (!isVenue(p)) el("memorySection").hidden = false;
  el(isVenue(p) ? "venueList" : "memoryList").append(menu);
}
function positionLabels() {
  const occupied = [];
  const order = labels
    .slice()
    .sort(
      (a, b) =>
        Number(isVenue(b.p)) - Number(isVenue(a.p)) ||
        Number(b.p.id === origin.id) - Number(a.p.id === origin.id),
    );
  for (const { p, site, b } of order) {
    uv.set(site.x, site.height + 0.18, site.z);
    uv.project(camera);
    const x = (uv.x + 1) * innerWidth * 0.5,
      y = (1 - uv.y) * innerHeight * 0.5;
    const good =
      !portrait &&
      !leaving &&
      uv.z > -1 &&
      uv.z < 1 &&
      x > 33 &&
      x < innerWidth - 33 &&
      y > 50 &&
      y < innerHeight - 28 &&
      !occupied.some(
        (pt) => Math.abs(pt.x - x) < 67 && Math.abs(pt.y - y) < 25,
      );
    b.hidden = !good;
    if (good) {
      occupied.push({ x, y });
      b.style.transform =
        "translate(" +
        x.toFixed(1) +
        "px," +
        y.toFixed(1) +
        "px) translate(-50%,-100%)";
    }
  }
}
function frame(now) {
  frameId = requestAnimationFrame(frame);
  if (!active || !ready || document.hidden) return;
  if (leaving) {
    const t = Math.min(1, (now - leaving.start) / 570),
      ease = t * t * (3 - 2 * t);
    camera.position.lerpVectors(leaving.eye, leaving.end, ease);
    camera.lookAt(
      new THREE.Vector3().lerpVectors(leaving.look, leaving.lookEnd, ease),
    );
    if (t > 0.49) document.body.classList.add("leaving");
    if (t === 1 && !leaving.sent) {
      leaving.sent = true;
      tell("enter", { id: leaving.id });
    }
  } else {
    if (portrait) refreshFraming();
    focus.lerp(goal, 0.18);
    distance += (extent / zoom - distance) * 0.17;
    camera.position.set(
      focus.x + Math.sin(yaw) * distance * Math.cos(pitch),
      focus.y + Math.sin(pitch) * distance,
      focus.z + Math.cos(yaw) * distance * Math.cos(pitch),
    );
    camera.lookAt(focus);
  }
  camera.updateMatrixWorld();
  positionLabels();
  people?.update(
    now,
    Math.min(0.1, (now - priorTime) / 1000),
    camera,
    !leaving,
  );
  people?.renderLabels(camera, !leaving);
  priorTime = now;
  renderer.render(scene, camera);
}
function clearDistrict() {
  if (!artRoot) return;
  scene.remove(artRoot, buildingsRoot);
  const gs = new Set(),
    ms = new Set();
  artRoot.traverse((o) => {
    if (o.geometry) gs.add(o.geometry);
    if (o.material)
      for (const m of Array.isArray(o.material) ? o.material : [o.material])
        ms.add(m);
  });
  for (const g of gs) g.dispose();
  for (const m of ms) {
    m.map?.dispose();
    m.dispose();
  }
  labels.length = 0;
  hitBuildings.length = 0;
  loaded = 0;
  nodes.clear();
  el("labels").replaceChildren();
  el("memoryList").replaceChildren();
  el("venueList").replaceChildren();
  el("memorySection").hidden = true;
}
async function populate(options) {
  const nextPlaces = options.places.filter(
    (p) => p.id && Number.isFinite(p.x) && Number.isFinite(p.z),
  );
  const nextRoads = buildDistrict(nextPlaces, options.metersPerUnit || 60);
  const modelKeys = [
    ...new Set(nextPlaces.map((p) => p.modelKey).filter(Boolean)),
  ];
  const catalog = new Map(
    await Promise.all(
      modelKeys.map(async (key) => [key, await assets.read(key)]),
    ),
  );
  // Keep the current street and controls visible until the new lots and models are ready.
  clearDistrict();
  places = nextPlaces;
  model = nextRoads;
  artRoot = new THREE.Group();
  buildingsRoot = new THREE.Group();
  scene.add(artRoot, buildingsRoot);
  drawDistrict(artRoot, model);
  for (const parcel of model.parcels) {
    for (const site of parcel.sites) {
      for (const lot of miniatureLots(site)) {
        const p = lot.place;
        const gltf = catalog.get(p.modelKey);
        const visual = gltf
          ? fitObject(
              gltf.scene.clone(true),
              lot.hw * 1.88,
              lot.heightLimit,
              lot.hd * 1.88,
            )
          : null;
        let height = 3;
        if (visual) {
          visual.position.set(lot.x, 0.25, lot.z);
          visual.userData.place = p.id;
          buildingsRoot.add(visual);
          hitBuildings.push(visual);
          height = new THREE.Box3().setFromObject(visual).max.y;
          p.modelLoaded = true;
          loaded++;
        }
        const position = { x: lot.x, z: lot.z, hw: lot.hw, hd: lot.hd, height };
        nodes.set(p.id, position);
        labelFor(p, position);
      }
    }
  }
  origin =
    places.find((p) => p.id === options.originId) ||
    places.find((p) => p.id === origin?.id) ||
    places.find(isVenue) ||
    places[0];
}
window.setDistrictResidents = (list) => {
  queuedResidents = Array.isArray(list) ? list : [];
  if (people) return people.apply(queuedResidents).then(updatePortraitButton);
};
window.updateDistrictPlaces = (options) => {
  repairs = repairs
    .catch(() => {})
    .then(async () => {
      if (!ready || !options?.places?.length) return;
      const previousOrigin = origin.id;
      await populate(options);
      if (!nodes.has(selectedId)) selectedId = origin.id;
      if (leaving && !nodes.has(leaving.id)) {
        leaving = null;
        document.body.classList.remove("leaving");
      }
      if (previousOrigin !== origin.id) refreshFraming();
      tell("placesUpdated", {
        count: places.length,
        query: options.query,
        modelKeys: [...new Set(places.map((p) => p.modelKey))],
        personalCount: places.filter((p) => !String(p.id).startsWith("venue:"))
          .length,
      });
    })
    .catch((e) =>
      tell("updateError", {
        query: options.query,
        message: String(e.message || e),
      }),
    );
  return repairs;
};
window.startDistrict = async (options) => {
  if (started) return;
  started = true;
  try {
    const view = renderScene(canvas, "#cadcc5", 48, 0.91);
    ({ scene, renderer, sun } = view);
    sun.shadow.intensity = 0.55;
    scene.fog = new THREE.FogExp2("#d8e5cd", 0.0017);
    await populate(options);
    selectedId = origin.id;
    people = new Residents(scene, assets, tell);
    await people.setup(options);
    await people.apply(queuedResidents);
    updatePortraitButton();
    plaza = options.centerOnVenues === true || isVenue(origin);
    resize();
    focus.copy(goal);
    distance = extent;
    sun.target.position.copy(goal);
    sun.position.set(goal.x - 20, 30, goal.z + 14);
    active = true;
    ready = true;
    frame(performance.now());
    document.body.classList.add("ready");
    tell("ready");
    people.sendPose(performance.now(), true);
  } catch (e) {
    tell("error", { message: String(e.message || e) });
  }
};
window.setDistrictActive = (value) => {
  active = !!value;
  if (people) people.active = active;
  if (!active && people) people.route = [];
  if (active) {
    leaving = null;
    people?.sendPose(performance.now(), true);
    document.body.classList.remove("leaving");
  }
};
window.moveDistrictResident = (x, z) =>
  Number.isFinite(x) && Number.isFinite(z) && people?.move(model, { x, z });
window.memoweDistrictState = () => ({
  ready,
  overview,
  portrait,
  camera: { yaw, pitch, zoom, focus: { x: goal.x, z: goal.z } },
  ...(people?.state() ?? { residents: [] }),
  centerOnVenues: plaza,
  near: selectedId,
  nearId: selectedId,
  loadedModels: loaded,
  places:
    places?.map((p) => ({
      id: p.id,
      name: p.name,
      x: p.x,
      z: p.z,
      modelKey: p.modelKey,
      modelLoaded: !!p.modelLoaded,
    })) || [],
});
function updatePortraitButton() {
  const button = el("portrait");
  button.hidden = !people?.pair();
  if (button.hidden && portrait) {
    portrait = false;
    zoom = 1;
    refreshFraming();
  }
  button.textContent = portrait ? "回到广场" : "看我们";
  button.setAttribute("aria-pressed", String(portrait));
}
el("portrait").onclick = () => {
  if (!people?.pair()) return;
  portrait = !portrait;
  zoom = 1;
  if (portrait) {
    yaw = 0.055;
    pitch = 0.3;
    overview = false;
    el("overview").textContent = "街区全景";
  } else pitch = 0.62;
  updatePortraitButton();
  refreshFraming();
};
function toggleOverview() {
  if (portrait) {
    portrait = false;
    pitch = 0.62;
    updatePortraitButton();
  }
  overview = !overview;
  zoom = 1;
  el("overview").textContent = overview ? "回到近景" : "街区全景";
  refreshFraming();
}
el("overview").onclick = toggleOverview;
el("destinationsToggle").onclick = () => {
  const menu = el("chooser");
  menu.hidden = !menu.hidden;
  el("destinationsToggle").setAttribute("aria-expanded", String(!menu.hidden));
};
function adjust(f) {
  zoom = THREE.MathUtils.clamp(zoom * f, 0.6, 3);
}
el("minus").onclick = () => adjust(0.82);
el("plus").onclick = () => adjust(1.23);
const gap = () => {
  const [a, b] = pointers.values();
  return Math.hypot(a.x - b.x, a.y - b.y);
};
canvas.onpointerdown = (e) => {
  if (leaving) return;
  el("chooser").hidden = true;
  el("destinationsToggle").setAttribute("aria-expanded", "false");
  canvas.setPointerCapture(e.pointerId);
  pointers.set(e.pointerId, {
    x: e.clientX,
    y: e.clientY,
    sx: e.clientX,
    sy: e.clientY,
  });
  if (pointers.size === 1) dragged = false;
  if (pointers.size === 2) {
    dragged = true;
    pinch = gap();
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
    if (pinch && d) adjust(d / pinch);
    pinch = d;
  } else {
    if (Math.abs(p.x - p.sx) + Math.abs(p.y - p.sy) > 7) dragged = true;
    if (dragged) {
      yaw -= dx * 0.007;
      pitch = THREE.MathUtils.clamp(pitch + dy * 0.006, 0.22, 1.28);
      refreshFraming();
    }
  }
};
canvas.onpointerup = (e) => {
  if (!pointers.has(e.pointerId)) return;
  pointers.delete(e.pointerId);
  if (!ready || leaving || dragged || pointers.size) return;
  ndc.set((e.clientX / innerWidth) * 2 - 1, 1 - (e.clientY / innerHeight) * 2);
  ray.setFromCamera(ndc, camera);
  let node = ray.intersectObjects(hitBuildings, true)[0]?.object;
  while (node && !node.userData.place) node = node.parent;
  if (node) {
    startVisit(node.userData.place);
    return;
  }
  const target = new THREE.Vector3();
  if (
    ray.ray.intersectPlane(
      new THREE.Plane(new THREE.Vector3(0, 1, 0), -0.21),
      target,
    )
  )
    people?.move(model, target);
};
canvas.onpointercancel = (e) => pointers.delete(e.pointerId);
window.addEventListener("resize", resize);
window.addEventListener("pagehide", () => cancelAnimationFrame(frameId));
tell("boot");
