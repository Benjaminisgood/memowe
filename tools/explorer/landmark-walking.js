import * as THREE from "three";
import RAPIER from "@dimforge/rapier3d-compat";

const HEIGHT = 1.5,
  RADIUS = 0.25,
  SKIN = 0.012;
const UP = { x: 0, y: 1, z: 0 },
  DOWN = { x: 0, y: -1, z: 0 };
const IDENTITY = { x: 0, y: 0, z: 0, w: 1 };
let initialized;

function addMesh(world, mesh) {
  const { geometry, matrixWorld } = mesh;
  const source = geometry.getAttribute("position");
  const vertices = new Float32Array(source.count * 3);
  const vector = new THREE.Vector3();
  for (let i = 0; i < source.count; ++i) {
    vector
      .fromBufferAttribute(source, i)
      .applyMatrix4(matrixWorld)
      .toArray(vertices, 3 * i);
  }
  const index = geometry.getIndex();
  const triangles = index
    ? Uint32Array.from(index.array)
    : Uint32Array.from({ length: source.count }, (_, i) => i);
  if (matrixWorld.determinant() < 0) {
    for (let i = 0; i < triangles.length; i += 3) {
      const b = triangles[i + 1];
      triangles[i + 1] = triangles[i + 2];
      triangles[i + 2] = b;
    }
  }
  const desc = RAPIER.ColliderDesc.trimesh(
    vertices,
    triangles,
    RAPIER.TriMeshFlags.FIX_INTERNAL_EDGES,
  );
  world.createCollider(desc);
}

function geometryOf(root) {
  const spawn = root.getObjectByName("MemoweSpawn");
  const visual = [],
    colliders = [],
    blocks = [];
  let walkBounds;
  function visit(node, helper) {
    helper ||= /^MemoweCollider(?:$|[_.])/i.test(node.name);
    if (helper) node.visible = false;
    if (node.isMesh) (helper ? colliders : visual).push(node);
    const area = node.userData.walkBounds;
    if (
      Array.isArray(area) &&
      area.length === 4 &&
      area.every(Number.isFinite) &&
      area[2] > area[0] &&
      area[3] > area[1]
    ) {
      if (node.name.startsWith("MemoweBlock_")) blocks.push(area);
      else walkBounds = area;
    }
    for (const child of node.children) visit(child, helper);
  }
  visit(root, false);
  root.updateWorldMatrix(true, true);
  const bounds = new THREE.Box3();
  const meshBox = new THREE.Box3();
  for (const mesh of visual) {
    if (!mesh.geometry.boundingBox) mesh.geometry.computeBoundingBox();
    bounds.union(
      meshBox.copy(mesh.geometry.boundingBox).applyMatrix4(mesh.matrixWorld),
    );
  }
  const size = bounds.getSize(new THREE.Vector3());
  if (!Number.isFinite(size.length()) || size.length() < 0.00001)
    throw Error("模型没有可见的空间");
  // Preserve the author's metres and relative coordinates, including transforms.
  return {
    spawn,
    visual,
    colliders: colliders.length ? colliders : visual,
    bounds,
    blocks,
    walkBounds,
  };
}

export class LandmarkWalker {
  static async create(root) {
    await (initialized ??= RAPIER.init());
    return new LandmarkWalker(root);
  }

  constructor(root) {
    const { spawn, visual, colliders, bounds, blocks, walkBounds } =
      geometryOf(root);
    this.meshes = visual;
    this.bounds = bounds.clone();
    this.world = new RAPIER.World({ x: 0, y: -9.81, z: 0 });
    for (const mesh of colliders) addMesh(this.world, mesh);
    for (const [x0, z0, x1, z1] of blocks) {
      const descriptor = RAPIER.ColliderDesc.cuboid(
        (x1 - x0) / 2,
        HEIGHT,
        (z1 - z0) / 2,
      ).setTranslation((x1 + x0) / 2, bounds.min.y + HEIGHT, (z1 + z0) / 2);
      this.world.createCollider(descriptor);
    }
    this.world.step();
    this.center = bounds.getCenter(new THREE.Vector3());
    this.spawn = new THREE.Vector3();
    this.shape = new RAPIER.Capsule(HEIGHT / 2 - RADIUS, RADIUS);

    const marked = spawn?.getWorldPosition(new THREE.Vector3());
    const markedFloor =
      marked && this.floorBelow(marked.x, marked.z, marked.y + 0.28);
    const site = markedFloor ?? this.findFloor(bounds);
    if (site != null) {
      this.spawn.copy(site);
    } else {
      // A sculpture or a house shell with no reachable floor gets an apron at its natural scale.
      const size = bounds.getSize(new THREE.Vector3());
      this.apron = {
        width: Math.max(4, size.x + 3),
        depth: Math.max(4, size.z + 3),
        x: this.center.x,
        y: bounds.min.y - 0.02,
        z: this.center.z,
      };
      const a = this.apron;
      this.world.createCollider(
        RAPIER.ColliderDesc.cuboid(
          a.width / 2,
          0.08,
          a.depth / 2,
        ).setTranslation(a.x, a.y - 0.08, a.z),
      );
      this.bounds.expandByPoint(
        new THREE.Vector3(a.x - a.width / 2, a.y, a.z - a.depth / 2),
      );
      this.bounds.expandByPoint(
        new THREE.Vector3(a.x + a.width / 2, a.y, a.z + a.depth / 2),
      );
      this.spawn.set(a.x, a.y, a.z + a.depth / 2 - 0.6);
      if (marked) {
        this.world.step();
        const entrance = this.floorBelow(
          marked.x,
          marked.z,
          Math.max(a.y, marked.y) + 0.28,
        );
        if (entrance) this.spawn.copy(entrance);
      }
    }
    this.walkBounds = walkBounds;
    this.spawn.y += SKIN * 2;
    this.position = this.spawn.clone();
    this.fallSpeed = 0;
    this.controller = this.world.createCharacterController(SKIN);
    this.controller.setUp(UP);
    this.controller.setMaxSlopeClimbAngle(Math.PI / 4);
    this.controller.setMinSlopeSlideAngle(Math.PI / 4 + 0.015);
    this.controller.enableAutostep(0.24, 0.22, false);
    this.controller.enableSnapToGround(0.15);
    const p = this.position;
    this.body = this.world.createRigidBody(
      RAPIER.RigidBodyDesc.kinematicPositionBased().setTranslation(
        p.x,
        p.y + HEIGHT / 2,
        p.z,
      ),
    );
    this.character = this.world.createCollider(
      new RAPIER.ColliderDesc(this.shape),
      this.body,
    );
    this.world.step();
  }

  floorBelow(x, z, startY) {
    const maxDepth = startY - this.bounds.min.y + 0.5;
    if (maxDepth <= 0) return null;
    const ray = new RAPIER.Ray({ x, y: startY, z }, DOWN);
    const hit = this.world.castRayAndGetNormal(
      ray,
      maxDepth,
      false,
      undefined,
      undefined,
      this.character,
    );
    if (!hit || hit.normal.y < 0.7) return null;
    const foot = new THREE.Vector3(x, startY - hit.timeOfImpact, z);
    const center = { x, y: foot.y + HEIGHT / 2 + 0.035, z };
    return this.world.intersectionWithShape(
      center,
      IDENTITY,
      this.shape,
      undefined,
      undefined,
      this.character,
    )
      ? null
      : foot;
  }

  findFloor(bounds) {
    const size = bounds.getSize(new THREE.Vector3());
    if (size.x < 2 * RADIUS + 0.5 || size.z < 2 * RADIUS + 0.5) return null;
    for (const z of [0.78, 0.5, 0.23]) {
      for (const x of [0.5, 0.25, 0.75]) {
        const site = this.floorBelow(
          bounds.min.x + size.x * x,
          bounds.min.z + size.z * z,
          bounds.min.y + 0.9,
        );
        if (site) return site;
      }
    }
    return null;
  }

  setPosition(foot) {
    this.position.copy(foot);
    const center = { x: foot.x, y: foot.y + HEIGHT / 2, z: foot.z };
    this.body.setTranslation(center, true);
    this.body.setNextKinematicTranslation(center);
    this.world.step();
    this.fallSpeed = 0;
  }

  chooseSpawn(slot) {
    if (slot !== 0 && slot !== 1) return;
    const sites = [this.spawn.clone()];
    for (const [vx, vz] of [
      [-2, 0],
      [2, 0],
      [0, -2],
      [0, 2],
    ]) {
      this.setPosition(this.spawn);
      for (let i = 0; i < 20; i++) this.step(vx, vz, 1 / 60);
      if (
        this.controller.computedGrounded() &&
        Math.abs(this.position.y - this.spawn.y) < 0.38
      ) {
        sites.push(this.position.clone());
      }
    }
    let pair = [sites[0], sites[0]],
      distance = 0;
    for (const a of sites)
      for (const b of sites) {
        const d = a.distanceToSquared(b);
        if (d > distance + 0.0001) {
          distance = d;
          pair = [a, b];
        }
      }
    this.setPosition(pair[slot]);
  }

  step(vx, vz, dt) {
    // Substep the sweep and gravity together; a slow render frame can't tunnel through a thin wall.
    const steps = Math.ceil(dt * 60);
    if (!steps) return;
    const h = dt / steps;
    for (let i = 0; i < steps; ++i) {
      this.world.timestep = h;
      this.fallSpeed = Math.max(-25, this.fallSpeed - 9.81 * h);
      const p = this.position,
        delta = { x: vx * h, y: this.fallSpeed * h, z: vz * h };
      if (this.walkBounds) {
        const [x0, z0, x1, z1] = this.walkBounds;
        delta.x =
          THREE.MathUtils.clamp(p.x + delta.x, x0 + RADIUS, x1 - RADIUS) - p.x;
        delta.z =
          THREE.MathUtils.clamp(p.z + delta.z, z0 + RADIUS, z1 - RADIUS) - p.z;
      }
      this.controller.computeColliderMovement(this.character, delta);
      const actual = this.controller.computedMovement();
      p.x += actual.x;
      p.y += actual.y;
      p.z += actual.z;
      this.body.setNextKinematicTranslation({
        x: p.x,
        y: p.y + HEIGHT / 2,
        z: p.z,
      });
      this.world.step();
      if (this.controller.computedGrounded()) this.fallSpeed = 0;
      if (p.y < this.bounds.min.y - 5) this.setPosition(this.spawn);
    }
  }

  clearDistance(origin, direction, distance) {
    const ray = new RAPIER.Ray(origin, direction);
    const hit = this.world.castRay(
      ray,
      distance,
      false,
      undefined,
      undefined,
      this.character,
    );
    return hit ? Math.max(0.14, hit.timeOfImpact - 0.16) : distance;
  }

  dispose() {
    this.world.free();
  }
}
