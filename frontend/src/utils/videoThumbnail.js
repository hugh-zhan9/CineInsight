import { reactive } from 'vue';
export const videoOverviewState = reactive({ video: null, session: 0, previewRequest: null });
export function openVideoOverview(video) { if (!Number.isInteger(Number(video?.id)) || Number(video.id) <= 0) return false; videoOverviewState.video = { id: Number(video.id), name: video.display_title || video.name, duration: Number(video.duration) }; videoOverviewState.session++; return true; }
export function closeVideoOverview() { videoOverviewState.video = null; }
export function requestThumbnailPreview(videoID, atMs) { if (!Number.isInteger(Number(videoID)) || Number(videoID) <= 0 || !Number.isFinite(atMs) || atMs < 0) return; videoOverviewState.previewRequest = { videoID: Number(videoID), atMs: Math.round(atMs) }; }
export function thumbnailTime(duration, ratio, samples = 48) { if (!Number.isFinite(duration) || duration <= 0 || !Number.isFinite(ratio)) return null; const bucket = Math.min(samples - 1, Math.floor(Math.max(0, Math.min(1, ratio)) * samples)); return Math.round(duration * bucket / samples * 1000); }

export function buildPreviewFrameURL(id, ms, { width = 480, sourceVersion = '' } = {}) {
  const clampedWidth = Math.min(960, Math.max(64, Math.round(Number(width) || 480)));
  const atMS = Math.max(0, Math.round(Number(ms) || 0));
  const base = `/preview/frame/${id}?ms=${atMS}&w=${clampedWidth}`;
  return sourceVersion ? `${base}&source_version=${encodeURIComponent(sourceVersion)}` : base;
}

// 一次只读取一张，指针移动合并为最新位置；失活可取消且迟到Blob不会保留。
export function createThumbnailReader(update, failed, fetcher = fetch, options = {}) {
  const defaultWidth = options.width ?? 480;
  const defaultSourceVersion = options.sourceVersion ?? '';
  const onSourceChanged = typeof options.onSourceChanged === 'function' ? options.onSourceChanged : null;
  let active = true, busy = false, latest = null, controller = null, generation = 0, objectURL = '';
  const clearURL = () => { if (objectURL) URL.revokeObjectURL(objectURL); objectURL = ''; };
  const pump = async () => {
    if (!active || busy || !latest) return;
    const request = latest, ticket = generation; latest = null; busy = true; controller = new AbortController();
    try {
      const url = request.url || buildPreviewFrameURL(request.id, request.ms, {
        width: request.width ?? defaultWidth,
        sourceVersion: request.sourceVersion ?? defaultSourceVersion
      });
      const response = await fetcher(url, { signal: controller.signal });
      if (response.status === 409) {
        if (active && ticket === generation) {
          onSourceChanged?.();
          failed('source_changed');
        }
        return;
      }
      if (!response.ok) throw new Error('frame unavailable');
      const blob = await response.blob(); if (blob.size > 8 * 1024 * 1024) throw new Error('frame too large');
      if (active && ticket === generation && (!latest || latest.url === request.url && latest.id === request.id && latest.ms === request.ms)) {
        clearURL();
        objectURL = URL.createObjectURL(blob);
        update(objectURL, request.ms);
      }
    } catch (error) {
      if (active && ticket === generation && error?.name !== 'AbortError') failed(error);
    } finally {
      busy = false; controller = null;
      if (active && latest) pump();
    }
  };
  return {
    request(id, ms, reqOptions = {}) {
      active = true;
      latest = { id, ms, width: reqOptions.width, sourceVersion: reqOptions.sourceVersion, url: '' };
      pump();
    },
    requestURL(url, ms = 0) {
      if (!url) return;
      active = true;
      latest = { id: 0, ms, url };
      pump();
    },
    cancel() { active = false; generation++; latest = null; controller?.abort(); clearURL(); }
  };
}

// 受控并发单帧加载队列（MEDIA-02）：最多 2 路并发、单页缓存上限 48 张 Blob URL，
// 防止看点网格或时间线列表击穿后端 64 帧 LRU 与 2 并发槽。
export function createBoundedFrameLoader({ concurrency = 2, maxEntries = 48, fetcher = fetch, onSourceChanged = null } = {}) {
  const limit = Math.max(1, Math.min(2, Number(concurrency) || 2));
  const capacity = Math.max(1, Number(maxEntries) || 48);
  const cache = new Map();
  const queue = [];
  const inFlight = new Map();
  let destroyed = false;
  let running = 0;

  const touchCache = (key, url) => {
    if (cache.has(key)) cache.delete(key);
    cache.set(key, url);
    while (cache.size > capacity) {
      const oldestKey = cache.keys().next().value;
      const oldestURL = cache.get(oldestKey);
      cache.delete(oldestKey);
      if (oldestURL) URL.revokeObjectURL(oldestURL);
    }
  };

  const pump = () => {
    if (destroyed) return;
    while (running < limit && queue.length > 0) {
      const entry = queue.shift();
      if (!entry || entry.cancelled) continue;
      if (cache.has(entry.key)) {
        const cached = cache.get(entry.key);
        touchCache(entry.key, cached);
        entry.waiters.forEach(w => w.onLoad?.(cached));
        continue;
      }
      running += 1;
      const controller = new AbortController();
      entry.controller = controller;
      inFlight.set(entry.key, entry);
      Promise.resolve(fetcher(entry.url, { signal: controller.signal }))
        .then(async response => {
          if (destroyed || entry.cancelled) return;
          if (response.status === 409) {
            onSourceChanged?.();
            entry.waiters.forEach(w => w.onError?.('source_changed'));
            return;
          }
          if (!response.ok) throw new Error('frame unavailable');
          const blob = await response.blob();
          if (destroyed || entry.cancelled) return;
          if (blob.size > 8 * 1024 * 1024) throw new Error('frame too large');
          const objectURL = URL.createObjectURL(blob);
          touchCache(entry.key, objectURL);
          entry.waiters.forEach(w => w.onLoad?.(objectURL));
        })
        .catch(error => {
          if (destroyed || entry.cancelled || error?.name === 'AbortError') return;
          entry.waiters.forEach(w => w.onError?.(error));
        })
        .finally(() => {
          inFlight.delete(entry.key);
          running = Math.max(0, running - 1);
          if (!destroyed) pump();
        });
    }
  };

  return {
    load(key, url, callbacks = {}) {
      if (destroyed || !key || !url) return;
      if (cache.has(key)) {
        const cached = cache.get(key);
        touchCache(key, cached);
        callbacks.onLoad?.(cached);
        return;
      }
      const existingInFlight = inFlight.get(key);
      if (existingInFlight && !existingInFlight.cancelled) {
        existingInFlight.waiters.push(callbacks);
        return;
      }
      const existingQueued = queue.find(item => item.key === key && !item.cancelled);
      if (existingQueued) {
        existingQueued.waiters.push(callbacks);
        return;
      }
      queue.push({ key, url, waiters: [callbacks], cancelled: false, controller: null });
      pump();
    },
    cancel(key) {
      for (let i = queue.length - 1; i >= 0; i -= 1) {
        if (queue[i].key === key) {
          queue[i].cancelled = true;
          queue.splice(i, 1);
        }
      }
      const active = inFlight.get(key);
      if (active) {
        active.cancelled = true;
        active.controller?.abort();
      }
    },
    clear() {
      for (const item of queue) item.cancelled = true;
      queue.length = 0;
      for (const active of inFlight.values()) {
        active.cancelled = true;
        active.controller?.abort();
      }
      inFlight.clear();
      for (const url of cache.values()) {
        if (url) URL.revokeObjectURL(url);
      }
      cache.clear();
    },
    destroy() {
      destroyed = true;
      this.clear();
    }
  };
}
