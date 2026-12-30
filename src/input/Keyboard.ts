export class Keyboard {
  private readonly keys = new Set<string>();
  private readonly keydown = (event: KeyboardEvent): void => {
    if (event.code.startsWith('Arrow')) event.preventDefault();
    this.keys.add(event.code);
  };
  private readonly keyup = (event: KeyboardEvent): void => {
    this.keys.delete(event.code);
  };
  private readonly blur = (): void => { this.keys.clear(); };

  constructor() {
    window.addEventListener('keydown', this.keydown);
    window.addEventListener('keyup', this.keyup);
    window.addEventListener('blur', this.blur);
  }

  isDown(code: string): boolean {
    return this.keys.has(code);
  }

  dispose(): void {
    window.removeEventListener('keydown', this.keydown);
    window.removeEventListener('keyup', this.keyup);
    window.removeEventListener('blur', this.blur);
    this.keys.clear();
  }
}
