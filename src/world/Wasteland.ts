import * as THREE from 'three';

export function createWasteland(scene: THREE.Scene): { colliders: THREE.Box3[] } {
  let seed = 0xdeadbeef;
  const random = (): number => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 4294967296;
  };
  scene.background = new THREE.Color(0xb5a084);
  scene.fog = new THREE.Fog(0xb5a084, 18, 85);
  scene.add(new THREE.HemisphereLight(0xffe5bb, 0x635345, 2));
  const sun = new THREE.DirectionalLight(0xffd3a0, 3);
  sun.position.set(-30, 45, -25);
  sun.castShadow = true;
  sun.shadow.mapSize.set(2048, 2048);
  Object.assign(sun.shadow.camera, { left: -65, right: 65, top: 65, bottom: -65, near: 1, far: 140 });
  sun.shadow.normalBias = 0.04;
  scene.add(sun);

  const groundGeometry = new THREE.PlaneGeometry(100, 100, 100, 100);
  groundGeometry.rotateX(-Math.PI / 2);
  const colors: number[] = [];
  const color = new THREE.Color();
  for (let i = 0; i < groundGeometry.attributes.position.count; i++) {
    color.setHex(0x9b805b).multiplyScalar(0.82 + random() * 0.3);
    colors.push(color.r, color.g, color.b);
  }
  groundGeometry.setAttribute('color', new THREE.Float32BufferAttribute(colors, 3));
  const ground = new THREE.Mesh(groundGeometry, new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 1 }));
  ground.receiveShadow = true;
  scene.add(ground);

  const materials = [0x77736b, 0x62625c, 0x975732].map((value) =>
    new THREE.MeshStandardMaterial({ color: value, roughness: 0.95 }));
  const colliders: THREE.Box3[] = [];
  for (let i = 0; i < 20; i++) {
    const pillar = i % 3 === 0;
    const width = pillar ? 0.8 + random() : 2 + random() * 4;
    const height = 1 + random() * 4;
    const depth = pillar ? 0.8 + random() : 0.6 + random() * 1.5;
    const ruin = new THREE.Mesh(new THREE.BoxGeometry(width, height, depth), materials[i % materials.length]);
    ruin.rotation.y = random() < 0.5 ? 0 : Math.PI / 2;
    let bounds: THREE.Box3;
    do {
      ruin.position.set((random() - 0.5) * 84, height / 2, (random() - 0.5) * 84);
      bounds = new THREE.Box3().setFromObject(ruin);
    } while (bounds.distanceToPoint(new THREE.Vector3()) < 5 || colliders.some((box) => box.intersectsBox(bounds)));
    ruin.castShadow = true;
    ruin.receiveShadow = true;
    scene.add(ruin);
    colliders.push(bounds);
  }

  // Collision-only boundary walls keep the whole player circle on the ground.
  for (const [minX, minZ, maxX, maxZ] of [
    [-51, -51, -50, 51], [50, -51, 51, 51],
    [-51, -51, 51, -50], [-51, 50, 51, 51],
  ]) {
    colliders.push(new THREE.Box3(new THREE.Vector3(minX, -1, minZ), new THREE.Vector3(maxX, 10, maxZ)));
  }
  return { colliders };
}
