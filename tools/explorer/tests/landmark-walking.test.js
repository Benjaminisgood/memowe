import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import * as THREE from "three";
import { assetStream } from "../venue-rendering.js";
import { LandmarkWalker } from "../landmark-walking.js";

const node = (name, translation, scale, rotation) => ({
  name,
  translation,
  ...(scale && { mesh: 0, scale }),
  rotation,
});
const floor = node("Floor", [0, -0.1, 0], [30, 0.2, 18]);
const spawn = (x, y, z) => node("MemoweSpawn", [x, y, z]);
function boxScene(nodes) {
  // A self-contained GLB with transformed instances of the same mesh, just like a Blender export.
  const box = new THREE.BoxGeometry(1, 1, 1);
  const positions = Buffer.from(box.getAttribute("position").array.buffer);
  const indices = Buffer.from(box.index.array.buffer);
  const bin = Buffer.concat([positions, indices]);
  const doc = {
    asset: { version: "2.0" },
    scene: 0,
    scenes: [{ nodes: nodes.map((_, i) => i) }],
    nodes,
    buffers: [{ byteLength: bin.length }],
    bufferViews: [
      { buffer: 0, byteLength: positions.length },
      { buffer: 0, byteOffset: positions.length, byteLength: indices.length },
    ],
    accessors: [
      {
        bufferView: 0,
        componentType: 5126,
        count: 24,
        type: "VEC3",
        min: [-0.5, -0.5, -0.5],
        max: [0.5, 0.5, 0.5],
      },
      {
        bufferView: 1,
        componentType: 5123,
        count: box.index.count,
        type: "SCALAR",
      },
    ],
    meshes: [{ primitives: [{ attributes: { POSITION: 0 }, indices: 1 }] }],
  };
  const text = Buffer.from(JSON.stringify(doc));
  const padded = (text.length + 3) & ~3;
  const glb = Buffer.alloc(28 + padded + bin.length);
  glb.write("glTF");
  glb.writeUInt32LE(2, 4);
  glb.writeUInt32LE(glb.length, 8);
  glb.writeUInt32LE(padded, 12);
  glb.write("JSON", 16);
  glb.fill(32, 20, 20 + padded);
  text.copy(glb, 20);
  glb.writeUInt32LE(bin.length, 20 + padded);
  glb.write("BIN\0", 24 + padded);
  bin.copy(glb, 28 + padded);
  return glb;
}

async function setup(t, bytes) {
  const assets = assetStream();
  assets.chunk("place", bytes.toString("base64"));
  const { scene } = await assets.read("place");
  const world = await LandmarkWalker.create(scene);
  t.after(() => world.dispose());
  return world;
}

function walk(world, vx, vz, seconds) {
  for (let i = 0; i < Math.round(seconds * 60); ++i) world.step(vx, vz, 1 / 60);
}

test("a full-height capsule stops at a thin wall or low lintel, slides along it, and passes through the open door", async (t) => {
  const world = await setup(
    t,
    boxScene([
      floor,
      spawn(0, 0, -2),
      node("RightWall", [3.8, 1.25, 0], [6.4, 2.5, 0.025]),
      node("LeftWall", [-1.3, 1.25, 0], [1.4, 2.5, 0.025]),
      node("DoorLintel", [0, 2.25, 0], [1.2, 0.5, 0.025]),
      node("LowLintel", [-3, 1.45, 0], [2, 0.4, 0.025]),
    ]),
  );
  walk(world, 0, 2, 2);
  assert.ok(world.position.z > 1.8, "walk through the door");
  world.setPosition(new THREE.Vector3(2, 0.03, -2));
  walk(world, 0, 2, 2);
  assert.ok(
    world.position.z < -0.24 && world.position.z > -0.3,
    "wall stops the capsule at its radius",
  );
  walk(world, 1.5, 1.5, 1);
  assert.ok(
    world.position.x > 3 && world.position.z < -0.24,
    "wall allows tangential motion",
  );
  world.setPosition(new THREE.Vector3(-3, 0.03, -2));
  walk(world, 0, 2, 2);
  assert.ok(world.position.z < -0.19, "the head must clear the lintel");
});

test("ramps support ascent and descent, stepping off an upper landing falls with gravity", async (t) => {
  const slope = Math.atan(1.2 / 3);
  const world = await setup(
    t,
    boxScene([
      floor,
      spawn(-2.25, 0, 0),
      node(
        "Ramp",
        [0, 0.55, 0],
        [Math.hypot(3, 1.2), 0.1, 2],
        [0, 0, Math.sin(slope / 2), Math.cos(slope / 2)],
      ),
      node("Landing", [2.55, 1.1, 0], [2.2, 0.2, 2]),
    ]),
  );
  walk(world, 2, 0, 2.65);
  assert.ok(
    world.position.x > 2 && Math.abs(world.position.y - 1.21) < 0.04,
    "reaches the raised floor",
  );
  walk(world, -2, 0, 1.05);
  assert.ok(
    world.position.y > 0.3 && world.position.y < 0.95,
    "descends the ramp",
  );
  world.setPosition(new THREE.Vector3(3, 1.23, 0));
  walk(world, 0, 2, 0.67);
  assert.ok(
    world.position.y > 0.5,
    "height changes continuously while leaving the edge",
  );
  const startY = world.position.y;
  walk(world, 0, 0, 0.13);
  assert.ok(
    world.position.y < startY - 0.01,
    "gravity continues with no input",
  );
  walk(world, 0, 0, 1);
  assert.ok(Math.abs(world.position.y) < 0.03);
});

test("steps have a height limit and camera occlusion uses the same geometry", async (t) => {
  const world = await setup(
    t,
    boxScene([
      floor,
      spawn(0, 0, -2),
      node("Step", [0, 0.09, 0], [2, 0.18, 1]),
      node("Barrier", [0, 0.65, 2], [2, 1.3, 0.3]),
    ]),
  );
  walk(world, 0, 2, 1.05);
  assert.ok(Math.abs(world.position.y - 0.19) < 0.04);
  walk(world, 0, 2, 2);
  assert.ok(world.position.z < 1.7 && world.position.z > 1.5);
  const distance = world.clearDistance(
    new THREE.Vector3(0, 1, 1),
    new THREE.Vector3(0, 0, 1),
    5,
  );
  assert.ok(distance > 0.5 && distance < 0.85);
});

test("optional collision proxies can open a visible shell and remain hidden", async (t) => {
  const world = await setup(
    t,
    boxScene([
      floor,
      spawn(0, 0, -2),
      node("DetailedExterior", [0, 1, 0], [4, 2, 0.1]),
      node("MemoweCollider_Floor", [0, -0.1, 0], [30, 0.2, 18]),
      node("MemoweCollider_Left", [-1.4, 1, 0], [1.2, 2, 0.1]),
      node("MemoweCollider_Right", [1.4, 1, 0], [1.2, 2, 0.1]),
    ]),
  );
  walk(world, 0, 2, 2);
  assert.ok(world.position.z > 1.8);
  assert.equal(world.meshes.length, 2);
});

test("a miniature stays miniature with an apron; an unmarked 120 m hall keeps its authored size", async (t) => {
  const miniature = await setup(
    t,
    boxScene([node("Model", [0, 0.05, 0], [0.1, 0.1, 0.1])]),
  );
  const actual = new THREE.Box3()
    .setFromObject(miniature.meshes[0])
    .getSize(new THREE.Vector3());
  assert.ok(Math.abs(actual.x - 0.1) < 1e-6);
  assert.ok(miniature.apron.width >= 4);
  const hall = await setup(
    t,
    boxScene([node("Hall", [120, 3.9, -34], [120, 0.2, 25])]),
  );
  assert.equal(hall.apron, undefined);
  assert.equal(hall.bounds.max.x - hall.bounds.min.x, 120);
  assert.ok(Math.abs(hall.position.y - 4) < 0.04);
  walk(hall, 2, 0, 7);
  assert.ok(hall.position.x > 133);
});

test("an obstructed spawn marker falls back to clear floor", async (t) => {
  const world = await setup(
    t,
    boxScene([floor, spawn(0, 0, 0), node("Wall", [0, 1, 0], [5, 2, 0.12])]),
  );
  assert.ok(Math.abs(world.position.z) > 0.32);
  assert.equal(world.apron, undefined);
  const start = world.position.clone();
  walk(world, 1, 0, 0.7);
  assert.ok(world.position.x > start.x + 0.65);
});

test("the bundled noodle house retains its spawn, two distinct residents and a traversable aisle", async (t) => {
  const bytes = await readFile(
    new URL(
      "../../../mobile/assets/explorer_models/cozy_noodle_house.glb",
      import.meta.url,
    ),
  );
  const world = await setup(t, bytes);
  world.chooseSpawn(0);
  const first = world.position.clone();
  world.chooseSpawn(1);
  assert.ok(world.position.distanceTo(first) > 0.7);
  walk(world, -0.3, -2.2, 2);
  assert.ok(world.position.z < -0.3);
});
