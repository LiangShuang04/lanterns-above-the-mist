import * as THREE from 'three';

export class ThirdPersonCamera {
  private currentYaw: number;
  private pitch = Math.atan2(1, 5);
  private readonly pivot = new THREE.Vector3();
  private readonly lookTarget = new THREE.Vector3();
  private readonly onClick = (): void => {
    // Browsers reject pointer lock briefly after Esc or without focus; the next click retries.
    this.domElement.requestPointerLock()?.catch(() => {});
  };
  private readonly onMouseMove = (event: MouseEvent): void => {
    if (this.domElement.ownerDocument.pointerLockElement !== this.domElement) return;
    this.currentYaw -= event.movementX * 0.0025;
    this.pitch = THREE.MathUtils.clamp(
      this.pitch + event.movementY * 0.0025,
      THREE.MathUtils.degToRad(-10),
      THREE.MathUtils.degToRad(60),
    );
    this.applyOrbit();
  };
  private readonly onPointerLockChange = (): void => {
    const hint = this.domElement.ownerDocument.getElementById('controls-hint');
    if (hint) hint.hidden = this.domElement.ownerDocument.pointerLockElement === this.domElement;
  };

  constructor(
    private readonly camera: THREE.PerspectiveCamera,
    private readonly target: THREE.Object3D,
    private readonly domElement: HTMLElement,
  ) {
    this.currentYaw = target.rotation.y;
    this.pivot.copy(target.position).y += 1.5;
    this.applyOrbit();
    this.domElement.addEventListener('click', this.onClick);
    this.domElement.ownerDocument.addEventListener('mousemove', this.onMouseMove);
    this.domElement.ownerDocument.addEventListener('pointerlockchange', this.onPointerLockChange);
    this.onPointerLockChange();
  }

  get yaw(): number {
    return this.currentYaw;
  }

  update(dt: number): void {
    this.lookTarget.copy(this.target.position).y += 1.5;
    this.pivot.lerp(this.lookTarget, 1 - Math.exp(-8 * dt));
    this.applyOrbit();
  }

  dispose(): void {
    this.domElement.removeEventListener('click', this.onClick);
    this.domElement.ownerDocument.removeEventListener('mousemove', this.onMouseMove);
    this.domElement.ownerDocument.removeEventListener('pointerlockchange', this.onPointerLockChange);
  }

  private applyOrbit(): void {
    const horizontalDistance = Math.cos(this.pitch) * 5;
    this.camera.position.set(
      this.pivot.x - Math.sin(this.currentYaw) * horizontalDistance,
      Math.max(0.3, this.pivot.y + Math.sin(this.pitch) * 5),
      this.pivot.z - Math.cos(this.currentYaw) * horizontalDistance,
    );
    this.camera.lookAt(this.pivot);
  }
}
