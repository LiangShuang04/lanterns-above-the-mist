import * as THREE from 'three';
import { ThirdPersonCamera } from './camera/ThirdPersonCamera';
import { Player } from './entities/Player';
import { Keyboard } from './input/Keyboard';
import { createWasteland } from './world/Wasteland';

export class Game {
  private readonly scene = new THREE.Scene();
  private readonly camera = new THREE.PerspectiveCamera(60, 1, 0.1, 150);
  private readonly renderer = new THREE.WebGLRenderer({ antialias: true });
  private readonly clock = new THREE.Clock();
  private readonly keyboard = new Keyboard();
  private readonly colliders: THREE.Box3[];
  private started = false;

  constructor(container: HTMLElement) {
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    container.appendChild(this.renderer.domElement);
    this.colliders = createWasteland(this.scene).colliders;

    const resize = (): void => {
      const width = Math.max(1, container.clientWidth);
      const height = Math.max(1, container.clientHeight);
      this.camera.aspect = width / height;
      this.camera.updateProjectionMatrix();
      this.renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
      this.renderer.setSize(width, height);
    };
    window.addEventListener('resize', resize);
    resize();
  }

  start(): void {
    if (this.started) return;
    this.started = true;
    void Player.load().then((player) => {
      this.scene.add(player.object);
      const followCamera = new ThirdPersonCamera(this.camera, player.object, this.renderer.domElement);
      this.clock.start();
      this.renderer.setAnimationLoop(() => {
        const dt = Math.min(this.clock.getDelta(), 0.1);
        player.update(dt, this.keyboard, followCamera.yaw, this.colliders);
        followCamera.update(dt);
        this.renderer.render(this.scene, this.camera);
      });
    }).catch((error: unknown) => {
      this.started = false;
      console.error('Could not load the scavenger model:', error);
    });
  }
}
