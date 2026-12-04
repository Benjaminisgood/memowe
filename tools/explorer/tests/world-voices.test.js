import assert from "node:assert/strict";
import test from "node:test";
import * as THREE from "three";
import { VoiceMarkers } from "../world-voices.js";

test("withdrawal removes each visible pin and the mesh tap target", () => {
  const children = new Set();
  const elements = new Map();
  const oldDocument = globalThis.document;
  globalThis.document = {
    getElementById(id) {
      if (!elements.has(id)) elements.set(id, { appendChild: (element) => children.add(element) });
      return elements.get(id);
    },
    createElement() {
      return { dataset: {}, setAttribute() {}, remove() { children.delete(this); } };
    },
  };
  try {
    const camera = new THREE.PerspectiveCamera(50, 1, 0.1, 20);
    camera.position.z = 4;
    const canvas = { getBoundingClientRect: () => ({ left: 0, top: 0, width: 100, height: 100 }) };
    const sent = [];
    const pins = new VoiceMarkers(camera, (event, data) => sent.push([event, data]));
    const cube = new THREE.Mesh(new THREE.BoxGeometry(), new THREE.MeshBasicMaterial());
    cube.updateMatrixWorld();
    pins.bind(cube, [cube]);
    const point = { x: 0.5, y: 0.5, z: 1 };
    for (const [id, kind, symbol] of [["v", "audio", "♪"], ["t", "text", "✎"], ["p", "photo", "▧"]]) {
      pins.set([{ ...point, id, kind }]);
      assert.equal(children.size, 1);
      assert.equal([...children][0].textContent, symbol);
      pins.tap(50, 50, canvas);
      assert.deepEqual(sent.pop(), ["voiceOpen", { id }]);
      pins.set([]);
      assert.equal(children.size, 0);
      pins.tap(50, 50, canvas);
      assert.deepEqual(sent, []);
    }
    cube.geometry.dispose();
    cube.material.dispose();
  } finally {
    if (oldDocument === undefined) delete globalThis.document;
    else globalThis.document = oldDocument;
  }
});
