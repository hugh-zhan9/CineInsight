import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { createImagePreloadCache } from './imagePreloadCache.js';

let images;
beforeEach(() => {
  images = [];
  vi.stubGlobal('Image', class {
    constructor() { images.push(this); }
    decode = vi.fn(() => new Promise((resolve, reject) => { this.resolve = resolve; this.reject = reject; }));
    removeAttribute = vi.fn();
  });
});
afterEach(() => vi.unstubAllGlobals());

it('retains decoded neighbors when they become current and evicts only the least recently used image', async () => {
  const cache = createImagePreloadCache(3);
  cache.preload(['/1', '/2', '/3']);
  expect(cache.hasReady('/2')).toBe(false);
  images[1].resolve();
  await Promise.resolve();
  expect(cache.hasReady('/2')).toBe(true);

  cache.preload(['/4', '/2', '/3']);
  expect(images.map(img => img.src)).toEqual(['/1', '/2', '/3', '/4']);
  expect(images[0].removeAttribute).toHaveBeenCalledExactlyOnceWith('src');
  expect(images[1].decode).toHaveBeenCalledOnce();
  expect(images[1].removeAttribute).not.toHaveBeenCalled();
  expect(cache.hasReady('/2')).toBe(true);

  cache.clear();
  expect(images.every(img => img.removeAttribute.mock.calls.length === 1)).toBe(true);
  expect(cache.hasReady('/2')).toBe(false);
});

it('does not mark rejected or released decodes ready', async () => {
  const cache = createImagePreloadCache();
  cache.preload(['/broken', '/pending']);
  images[0].reject(new Error('decode failed'));
  await Promise.resolve();
  expect(cache.hasReady('/broken')).toBe(false);
  cache.clear();
  images[1].resolve();
  await Promise.resolve();
  expect(cache.hasReady('/pending')).toBe(false);
});
