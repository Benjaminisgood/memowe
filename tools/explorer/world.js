import { applyOutfit, walkingClip } from "./resident-appearance.js";
import * as THREE from "three";
import { assetStream } from "./venue-rendering.js";
import { Residents } from "./district-residents.js";
import { LandmarkWalker } from "./landmark-walking.js";
import { VoiceMarkers } from "./world-voices.js";
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";

const canvas = document.querySelector("#view");
const pad = document.querySelector("#pad"),
  stick = document.querySelector("#stick");
const memoryButton = document.querySelector("#memory");
const streetButton = document.querySelector("#street");
const tell = (type, message = "") =>
  window.MemoweScene?.postMessage(JSON.stringify({ type, message }));
const emit = (type, data = {}) =>
  window.MemoweScene?.postMessage(JSON.stringify({ type, ...data }));
const assets = assetStream();
const pairButton = document.getElementById("pair");
let people,
  portrait = false,
  peerList = [];
window.setPlaceResidents = async (list) => {
  peerList = Array.isArray(list) ? list : [];
  if (!people) return;
  await people.apply(peerList);
  pairButton.hidden = !people.pair();
  if (pairButton.hidden) {
    portrait = false;
    pairButton.textContent = "看我们";
  }
};
pairButton.onclick = () => {
  portrait = !portrait;
  pairButton.textContent = portrait ? "回到场景" : "看我们";
};
const scene = new THREE.Scene();
scene.background = new THREE.Color(0xb9d8d0);
scene.fog = new THREE.FogExp2(0xb9d8d0, 0.009);
let renderer, mixer, figure, landmark, bounds, walker, walkClip;
let ready = false,
  yaw = 0.15,
  pitch = 0.62,
  zoom = 7.1,
  elapsed = 0;
const camera = new THREE.PerspectiveCamera(48, 1, 0.08, 150);
const voices = new VoiceMarkers(camera, emit);
window.setVoiceMarkers = (rows) => voices.set(rows);
window.pickVoiceAnchor = () => voices.pick(true);
window.cancelVoiceAnchor = () => voices.pick(false);
const player = new THREE.Group();
const position = player.position;
const input = new THREE.Vector2(),
  cameraDirection = new THREE.Vector3(),
  desired = new THREE.Vector3();
const forward = new THREE.Vector3(),
  right = new THREE.Vector3(),
  focus = new THREE.Vector3();
const pressed = new Set(),
  pointers = new Map();
let tapOrigin = null;
let overview = true;
const cameraButton = document.querySelector("#camera");
cameraButton.onclick = () => {
  portrait = false;
  pairButton.textContent = "看我们";
  overview = !overview;
  cameraButton.textContent = overview ? "跟随角色" : "场景全景";
};
let lastPinch = 0;
window.memoweChunk = (key, part) => assets.chunk(key, part);
function mesh(geometry, color, x, y, z) {
  const o = new THREE.Mesh(
    geometry,
    new THREE.MeshStandardMaterial({ color, roughness: 0.8 }),
  );
  o.position.set(x, y, z);
  o.castShadow = true;
  o.receiveShadow = true;
  return o;
}
function gradientTexture(width, height, paint) {
  const surface = document.createElement("canvas");
  surface.width = width;
  surface.height = height;
  const ctx = surface.getContext("2d");
  paint(ctx);
  const texture = new THREE.CanvasTexture(surface);
  texture.colorSpace = THREE.SRGBColorSpace;
  return texture;
}

function addSoftLighting() {
  const pmrem = new THREE.PMREMGenerator(renderer);
  const room = new RoomEnvironment();
  scene.environment = pmrem.fromScene(room, 0.04).texture;
  scene.environmentIntensity = 0.45;
  room.dispose();
  pmrem.dispose();
  scene.background = gradientTexture(4, 256, (ctx) => {
    const g = ctx.createLinearGradient(0, 0, 0, 256);
    g.addColorStop(0, "#8db9c6");
    g.addColorStop(0.57, "#cfe0d5");
    g.addColorStop(1, "#f3d9b3");
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, 4, 256);
  });
  const contact = gradientTexture(96, 96, (ctx) => {
    const g = ctx.createRadialGradient(48, 48, 4, 48, 48, 47);
    g.addColorStop(0, "rgba(59,41,36,.48)");
    g.addColorStop(0.44, "rgba(64,46,43,.25)");
    g.addColorStop(1, "rgba(60,45,39,0)");
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, 96, 96);
  });
  const shadow = new THREE.Mesh(
    new THREE.PlaneGeometry(0.97, 0.69),
    new THREE.MeshBasicMaterial({
      map: contact,
      transparent: true,
      depthWrite: false,
      polygonOffset: true,
      polygonOffsetFactor: -2,
    }),
  );
  shadow.rotation.x = -Math.PI * 0.5;
  shadow.position.y = 0.021;
  player.add(shadow);
}

function ground(w, d, color) {
  const g = mesh(new THREE.BoxGeometry(w, 0.16, d), color, 0, -0.08, 0);
  g.castShadow = false;
  return g;
}
function marker(name, x, y, z) {
  const n = new THREE.Object3D();
  n.name = name;
  n.position.set(x, y, z);
  return n;
}
function garden(kind) {
  const group = new THREE.Group();
  group.add(ground(10, 8, kind === "park" ? 0xa9cf91 : 0xdac99d));
  group.add(
    mesh(new THREE.BoxGeometry(8, 0.04, 1.45), 0xeedcba, 0, 0.015, 0.55),
  );
  for (const [x, z] of [
    [-3.6, -2.3],
    [3.5, -2.3],
    [-3.9, 2.35],
    [3.75, 2.25],
  ]) {
    group.add(
      mesh(new THREE.CylinderGeometry(0.12, 0.2, 1.2, 12), 0xaa7461, x, 0.6, z),
    );
    group.add(
      mesh(new THREE.IcosahedronGeometry(0.91, 1), 0x80ac80, x, 1.65, z),
    );
  }
  group.add(
    mesh(new THREE.BoxGeometry(2.05, 0.17, 0.56), 0xb77d5a, -1, 0.63, -1.5),
  );
  for (const x of [-1.75, -0.25])
    group.add(
      mesh(new THREE.BoxGeometry(0.16, 0.6, 0.46), 0x7b6557, x, 0.3, -1.5),
    );
  group.add(
    marker("MemoweSpawn", 0, 0, 2.15),
    marker("MemoweMemory", -1, 0.4, -0.65),
  );
  return group;
}
async function fitWorld(root, options) {
  walker = await LandmarkWalker.create(root);
  bounds = walker.bounds;
  const diagonal = bounds.getSize(new THREE.Vector3()).length();
  camera.far = Math.max(150, diagonal * 5);
  camera.near = 0.035;
  for (const mesh of walker.meshes) {
    mesh.castShadow = true;
    mesh.receiveShadow = true;
  }
  if (walker.apron) {
    const a = walker.apron,
      floor = ground(a.width, a.depth, 0xdccca8);
    floor.position.set(a.x, a.y - 0.08, a.z);
    scene.add(floor);
  }
  walker.chooseSpawn(options.spawnSlot);
  position.copy(walker.position);
  if (options.customInterior) {
    overview = false;
    cameraButton.textContent = "场景全景";
  }
  const anchor = root.getObjectByName("MemoweMemory");
  if (!anchor) return;
  const memory = anchor.getWorldPosition(new THREE.Vector3());
  const ring = mesh(
    new THREE.TorusGeometry(0.49, 0.045, 8, 36),
    0xf0af47,
    memory.x,
    (walker.floorBelow(memory.x, memory.z, memory.y + 0.2)?.y ?? memory.y) +
      0.065,
    memory.z,
  );
  ring.rotation.x = Math.PI / 2;
  scene.add(ring);
  const gem = mesh(
    new THREE.OctahedronGeometry(0.16),
    0xffc154,
    memory.x,
    memory.y + 0.7,
    memory.z,
  );
  gem.material.emissive.setHex(0x674000);
  scene.add(gem);
  landmark = gem;
}
window.startMemoweWorld = async (kind, role, palette, options = {}) => {
  try {
    renderer = new THREE.WebGLRenderer({
      canvas,
      antialias: true,
      powerPreference: "low-power",
    });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio, 1.65));
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.12;
    addSoftLighting();
    scene.add(new THREE.HemisphereLight(0xfff1df, 0xb6b5c6, 1.6));
    const sun = new THREE.DirectionalLight(0xffebd6, 2.25);
    sun.position.set(-4, 8, 4);
    sun.castShadow = true;
    Object.assign(sun.shadow.camera, {
      left: -9,
      right: 9,
      top: 9,
      bottom: -9,
      far: 30,
    });
    sun.shadow.mapSize.set(1024, 1024);
    sun.shadow.normalBias = 0.035;
    scene.add(sun);
    const place = await assets.read("place");
    const root = place?.scene ?? garden(kind);
    scene.add(root);
    await fitWorld(root, options);
    voices.bind(root, walker.meshes);
    sun.target.position.copy(walker.center);
    sun.position.copy(walker.center).add(new THREE.Vector3(-4, 8, 4));
    scene.add(sun.target);
    const actor = await assets.read("actor");
    if (!actor) throw Error("居民模型没有载入");
    figure = actor.scene;
    applyOutfit(figure, role, palette);
    const box = new THREE.Box3().setFromObject(figure),
      height = box.max.y - box.min.y;
    if (height > 0.001) {
      figure.scale.multiplyScalar(1.5 / height);
      figure.position.y = (-box.min.y * 1.5) / height;
    }
    figure.traverse((o) => {
      if (o.isMesh) {
        o.castShadow = true;
        o.receiveShadow = true;
      }
    });
    player.add(figure);
    scene.add(player);
    player.rotation.y = 0;
    people = new Residents(scene, assets, emit, {
      height: 1.5,
      ground: (x, z) =>
        walker.floorBelow(x, z, walker.spawn.y + 0.4)?.y ?? walker.spawn.y,
      includeY: true,
    });
    people.attachLocal(options, { root: player });
    await window.setPlaceResidents(peerList);
    const clip = walkingClip(actor.animations);
    if (clip) {
      mixer = new THREE.AnimationMixer(figure);
      walkClip = mixer.clipAction(clip);
      walkClip.play();
      walkClip.paused = true;
    }
    resize();
    let last = performance.now();
    ready = true;
    function frame(now) {
      requestAnimationFrame(frame);
      const dt = Math.min(0.12, (now - last) / 1000);
      last = now;
      if (document.hidden) return;
      update(dt, now);
      renderer.render(scene, camera);
    }
    update(0, performance.now());
    renderer.render(scene, camera);
    requestAnimationFrame(frame);
    tell("rendered");
  } catch (e) {
    tell("error", String(e.message || e));
  }
};
function resize() {
  if (!renderer) return;
  camera.aspect = innerWidth / innerHeight;
  camera.updateProjectionMatrix();
  renderer.setSize(innerWidth, innerHeight, false);
}
window.addEventListener("resize", resize);
function update(dt, now) {
  let x =
    input.x +
    (pressed.has("KeyD") || pressed.has("ArrowRight") ? 1 : 0) -
    (pressed.has("KeyA") || pressed.has("ArrowLeft") ? 1 : 0);
  let y =
    input.y +
    (pressed.has("KeyW") || pressed.has("ArrowUp") ? 1 : 0) -
    (pressed.has("KeyS") || pressed.has("ArrowDown") ? 1 : 0);
  const magnitude = Math.hypot(x, y);
  if (magnitude > 1) {
    x /= magnitude;
    y /= magnitude;
  }
  forward.set(-Math.sin(yaw), 0, -Math.cos(yaw));
  right.set(Math.cos(yaw), 0, -Math.sin(yaw));
  desired.copy(right).multiplyScalar(x).addScaledVector(forward, y);
  const active = desired.lengthSq() > 0.01;
  walker.step(desired.x * 2.25, desired.z * 2.25, dt);
  position.copy(walker.position);
  if (active) player.rotation.y = Math.atan2(desired.x, desired.z);
  elapsed += dt;
  if (walkClip) {
    walkClip.paused = !active;
    mixer.update(dt);
  } else if (figure) {
    figure.rotation.z = active ? 0.035 * Math.sin(elapsed * 12) : 0;
  }
  people?.update(now, dt);
  focus.copy(position);
  focus.y += 0.85;
  let distance = zoom;
  const pair = portrait && people?.pair();
  if (pair) {
    const other = pair[1].actor.root.position;
    focus.copy(position).lerp(other, 0.5);
    focus.y += 0.9;
    const spread = position.distanceTo(other);
    distance = Math.max(
      5.2,
      (spread + 1.75) /
        (2 *
          Math.tan(THREE.MathUtils.degToRad(camera.fov) * 0.5) *
          camera.aspect),
    );
  } else if (overview) {
    focus.x = (bounds.min.x + bounds.max.x) * 0.5;
    focus.z = (bounds.min.z + bounds.max.z) * 0.5;
    focus.y = bounds.min.y + (bounds.max.y - bounds.min.y) * 0.4;
    const width = bounds.max.x - bounds.min.x;
    const depth = bounds.max.z - bounds.min.z;
    distance = Math.max(
      zoom,
      (bounds.max.y - bounds.min.y + 1) /
        (2 * Math.tan(THREE.MathUtils.degToRad(camera.fov) * 0.5)),
      ((width * Math.abs(Math.cos(yaw)) + depth * Math.abs(Math.sin(yaw))) *
        0.52) /
        (Math.tan(THREE.MathUtils.degToRad(camera.fov) * 0.5) * camera.aspect) +
        depth * 0.27,
    );
  }
  cameraDirection.set(
    Math.sin(yaw) * Math.cos(pitch),
    Math.sin(pitch),
    Math.cos(yaw) * Math.cos(pitch),
  );
  if (!overview && !pair)
    distance = walker.clearDistance(focus, cameraDirection, distance);
  camera.position.copy(focus).addScaledVector(cameraDirection, distance);
  camera.lookAt(focus);
  camera.updateMatrixWorld();
  people?.renderLabels(camera, true);
  voices.render(now);
  if (landmark) landmark.rotation.y += dt;
  streetButton.hidden = false;
  memoryButton.hidden = false;
}
function movePad(e) {
  const b = pad.getBoundingClientRect(),
    x = (e.clientX - b.left - b.width / 2) / 35,
    y = (e.clientY - b.top - b.height / 2) / 35,
    s = Math.max(1, Math.hypot(x, y));
  input.set(x / s, -y / s);
  stick.style.transform =
    "translate(" + (x / s) * 29 + "px," + (y / s) * 29 + "px)";
}
pad.onpointerdown = (e) => {
  pad.setPointerCapture(e.pointerId);
  movePad(e);
};
pad.onpointermove = (e) => {
  if (pad.hasPointerCapture(e.pointerId)) movePad(e);
};
pad.onpointerup = pad.onpointercancel = () => {
  input.set(0, 0);
  stick.style.transform = "";
};
canvas.onpointerdown = (e) => {
  canvas.setPointerCapture(e.pointerId);
  pointers.set(e.pointerId, [e.clientX, e.clientY]);
  tapOrigin =
    pointers.size === 1
      ? { id: e.pointerId, x: e.clientX, y: e.clientY }
      : null;
  lastPinch = 0;
};
canvas.onpointermove = (e) => {
  const p = pointers.get(e.pointerId);
  if (!p) return;
  if (
    tapOrigin &&
    Math.hypot(e.clientX - tapOrigin.x, e.clientY - tapOrigin.y) > 7
  )
    tapOrigin = null;
  pointers.set(e.pointerId, [e.clientX, e.clientY]);
  if (pointers.size === 2) {
    const [a, b] = pointers.values(),
      dist = Math.hypot(a[0] - b[0], a[1] - b[1]);
    if (lastPinch > 0 && dist > 0)
      zoom = THREE.MathUtils.clamp((zoom * lastPinch) / dist, 1.8, 12);
    lastPinch = dist;
  } else if (!tapOrigin) {
    yaw -= (e.clientX - p[0]) * 0.008;
    pitch = THREE.MathUtils.clamp(
      pitch + (e.clientY - p[1]) * 0.006,
      0.12,
      1.16,
    );
  }
};
canvas.onpointerup = canvas.onpointercancel = (e) => {
  if (
    ready &&
    e.type === "pointerup" &&
    tapOrigin?.id === e.pointerId &&
    Math.hypot(e.clientX - tapOrigin.x, e.clientY - tapOrigin.y) <= 7
  )
    voices.tap(e.clientX, e.clientY, canvas);
  tapOrigin = null;
  pointers.delete(e.pointerId);
  lastPinch = 0;
};
canvas.onwheel = (e) => {
  e.preventDefault();
  zoom = THREE.MathUtils.clamp(zoom * (1 + Math.sign(e.deltaY) * 0.1), 1.8, 12);
};
window.onkeydown = (e) => pressed.add(e.code);
window.onkeyup = (e) => pressed.delete(e.code);
window.onblur = () => {
  pressed.clear();
  input.set(0, 0);
};
streetButton.onclick = () => {
  if (ready && !streetButton.hidden) tell("street");
};
memoryButton.onclick = () => {
  if (ready && !memoryButton.hidden) tell("memory");
};
window.memoweWorldState = () => ({
  ready,
  x: position.x,
  y: position.y,
  z: position.z,
  yaw,
  near: !memoryButton.hidden,
  ...(people?.state() ?? { local: null, residents: [] }),
  portrait,
  pickingVoice: voices.picking,
  voiceIds: [...voices.markers.keys()],
});
tell("boot");
