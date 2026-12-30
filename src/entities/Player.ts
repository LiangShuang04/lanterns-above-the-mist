import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { Keyboard } from '../input/Keyboard';

export class Player {
  readonly object: THREE.Object3D = new THREE.Group();
  private readonly radius = 0.35;

  private constructor(model: THREE.Object3D) {
    const pivot = new THREE.Group();
    // GLB goggles occupy Z [-0.16, -0.10]; backpack occupies [0.15, 0.33].
    // Rotate native -Z front to the movement system's +Z forward direction.
    pivot.rotation.y = Math.PI;
    pivot.add(model);
    const bounds = new THREE.Box3().setFromObject(model);
    model.scale.multiplyScalar(1.8 / (bounds.max.y - bounds.min.y));
    bounds.setFromObject(model);
    model.position.y -= bounds.min.y;
    model.traverse((child) => {
      if (child instanceof THREE.Mesh) child.castShadow = true;
    });
    this.object.add(pivot);
  }

  static async load(): Promise<Player> {
    const gltf = await new GLTFLoader().loadAsync('/models/scavenger.glb');
    return new Player(gltf.scene);
  }

  update(dt: number, input: Keyboard, cameraYaw: number, colliders: THREE.Box3[]): void {
    const strafe = Number(input.isDown('ArrowRight')) - Number(input.isDown('ArrowLeft'));
    const forward = Number(input.isDown('ArrowUp')) - Number(input.isDown('ArrowDown'));
    const length = Math.hypot(strafe, forward);
    if (length === 0) return;

    const sin = Math.sin(cameraYaw);
    const cos = Math.cos(cameraYaw);
    const x = (forward * sin - strafe * cos) / length;
    const z = (forward * cos + strafe * sin) / length;
    const desiredYaw = Math.atan2(x, z);
    const difference = desiredYaw - this.object.rotation.y;
    this.object.rotation.y += Math.atan2(Math.sin(difference), Math.cos(difference))
      * (1 - Math.exp(-12 * dt));
    this.moveAxis('x', x * 5 * dt, colliders);
    this.moveAxis('z', z * 5 * dt, colliders);
  }

  private moveAxis(axis: 'x' | 'z', amount: number, colliders: THREE.Box3[]): void {
    if (amount === 0) return;
    const other = axis === 'x' ? 'z' : 'x';
    const position = this.object.position;
    const start = position[axis];
    let end = start + amount;
    for (const box of colliders) {
      const closest = THREE.MathUtils.clamp(position[other], box.min[other], box.max[other]);
      const distance = position[other] - closest;
      if (Math.abs(distance) >= this.radius) continue;
      // Circle/box cross-section, swept along this axis to avoid tunneling.
      const reach = Math.sqrt(this.radius * this.radius - distance * distance);
      const low = box.min[axis] - reach;
      const high = box.max[axis] + reach;
      if (amount > 0 && start <= low && end > low) end = Math.min(end, low);
      if (amount < 0 && start >= high && end < high) end = Math.max(end, high);
    }
    position[axis] = end;
  }
}
