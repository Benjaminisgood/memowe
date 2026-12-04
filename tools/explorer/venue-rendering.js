import * as THREE from "three";
import { GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";

export function assetStream() {
  const parts = new Map(),
    decoded = new Map(),
    loader = new GLTFLoader();
  return {
    chunk(key, part) {
      if (decoded.has(key)) return;
      if (!parts.has(key)) parts.set(key, []);
      parts.get(key).push(part);
    },
    async read(key) {
      if (decoded.has(key)) return decoded.get(key);
      if (!parts.has(key)) return null;
      const raw = atob(parts.get(key).join(""));
      parts.delete(key);
      const bytes = new Uint8Array(raw.length);
      for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
      const gltf = await loader.parseAsync(bytes.buffer, "");
      decoded.set(key, gltf);
      return gltf;
    },
    release(key) {
      parts.delete(key);
      const gltf = decoded.get(key);
      if (!gltf) return;
      decoded.delete(key);
      const resources = new Set();
      gltf.scene.traverse((node) => {
        if (node.geometry) resources.add(node.geometry);
        if (!node.material) return;
        const materials = Array.isArray(node.material) ? node.material : [node.material];
        for (const material of materials) {
          resources.add(material);
          for (const value of Object.values(material)) {
            if (value?.isTexture) resources.add(value);
          }
        }
      });
      for (const resource of resources) resource.dispose();
    },
    clear() {
      parts.clear();
      decoded.clear();
    },
  };
}

export function renderScene(canvas, background, sunWidth, intensity = 1) {
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(background);
  const renderer = new THREE.WebGLRenderer({
    canvas,
    antialias: true,
    powerPreference: "low-power",
  });
  renderer.setPixelRatio(Math.min(devicePixelRatio, 1.65));
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.0;
  const lighting = new RoomEnvironment(),
    pmrem = new THREE.PMREMGenerator(renderer);
  scene.environment = pmrem.fromScene(lighting, 0.045).texture;
  scene.environmentIntensity = 0.34;
  lighting.dispose();
  pmrem.dispose();
  scene.add(new THREE.HemisphereLight("#fff2df", "#a9a18e", 1.36 * intensity));
  const sun = new THREE.DirectionalLight("#fff1d8", 2.0 * intensity);
  sun.castShadow = true;
  sun.position.set(-6, 11, 6);
  Object.assign(sun.shadow.camera, {
    left: -sunWidth,
    right: sunWidth,
    bottom: -sunWidth,
    top: sunWidth,
    far: 100,
  });
  sun.shadow.camera.updateProjectionMatrix();
  sun.shadow.mapSize.set(1024, 1024);
  sun.shadow.normalBias = 0.025;
  scene.add(sun, sun.target);
  return { scene, renderer, sun };
}

export function shaded(root) {
  root.traverse((node) => {
    if (node.isMesh) {
      node.castShadow = true;
      node.receiveShadow = true;
    }
  });
  return root;
}

export function fitObject(object, width, height, depth) {
  const box = new THREE.Box3().setFromObject(object),
    size = box.getSize(new THREE.Vector3()),
    center = box.getCenter(new THREE.Vector3());
  const extent = Math.max(size.x, size.y, size.z);
  if (!Number.isFinite(extent) || extent <= 0) return null;
  const scale = Math.min(
    width / size.x,
    height / size.y,
    depth / size.z,
  );
  // Apply the fit around the full authored transform, including a translated root.
  const fitted = new THREE.Group();
  fitted.scale.setScalar(scale);
  fitted.position.set(-center.x * scale, -box.min.y * scale, -center.z * scale);
  fitted.add(shaded(object));
  return new THREE.Group().add(fitted);
}
