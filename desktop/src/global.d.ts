import type { DeweyAPI } from '../electron/preload';

declare global {
  interface Window {
    dewey: DeweyAPI;
  }
}

export {};

