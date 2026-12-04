import assert from 'node:assert/strict';
import test from 'node:test';
import * as THREE from 'three';
import { miniatureLots } from '../district-miniatures.js';
import { fitObject } from '../venue-rendering.js';
import { buildDistrict } from '../district-roads.js';

test('two nearly coincident landmarks keep two distinct, equally bounded map models', () => {
  const places = [{id: 'b', x: 10.02, z: -2}, {id: 'a', x: 10, z: -2}];
  const street = buildDistrict(places, 60);
  const [parcel] = street.parcels;
  const lots = miniatureLots(parcel.sites[0]);
  assert.deepEqual(lots.map(l => l.place.id), ['a','b']);
  assert.deepEqual(lots.map(l => l.place.x), [10,10.02]);
  assert.ok(lots[0].x + lots[0].hw <= lots[1].x - lots[1].hw + 1e-8);
  for (const lot of lots) {
    assert.ok(Math.abs(lot.x - parcel.x) + lot.hw <= parcel.hw + 1e-8);
    assert.ok(Math.abs(lot.z - parcel.z) + lot.hd <= parcel.hd + 1e-8);
  }
});

test('tiny and large translated custom GLBs fit the same map envelope without distortion', () => {
  for (const scale of [0.02, 1, 2000]) {
    const obj = new THREE.Mesh(new THREE.BoxGeometry(4,3,2), new THREE.MeshBasicMaterial());
    obj.scale.setScalar(scale);
    obj.position.set(17, -30, 100);
    const tile = fitObject(obj, 6.768, 6.45, 5.64);
    const bounds = new THREE.Box3().setFromObject(tile);
    const size = bounds.getSize(new THREE.Vector3());
    assert.ok(Math.abs(bounds.min.y) < 1e-8);
    assert.ok(Math.abs(bounds.max.x + bounds.min.x) < 1e-8);
    assert.ok(Math.abs(bounds.max.z + bounds.min.z) < 1e-8);
    assert.ok(Math.abs(size.x - 6.768) < 1e-8);
    assert.ok(Math.abs(size.y/size.x - .75) < 1e-8);
    assert.ok(Math.abs(size.z/size.x - .5) < 1e-8);
  }
});
