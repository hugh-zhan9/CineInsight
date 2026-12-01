export function createImagePreloadCache(maxEntries = 8) {
  const entries = new Map();

  return {
    preload(urls) {
      for (const url of urls) {
        let entry = entries.get(url);
        if (entry) {
          entries.delete(url);
        } else {
          const img = new Image();
          entry = { img, ready: false };
          img.src = url;
          img.decode?.().then(() => { entry.ready = true; }).catch(() => {});
        }
        entries.set(url, entry);
      }
      while (entries.size > maxEntries) {
        const [url, entry] = entries.entries().next().value;
        entry.img.removeAttribute('src');
        entries.delete(url);
      }
    },
    hasReady(url) {
      const entry = entries.get(url);
      if (!entry) return false;
      entries.delete(url);
      entries.set(url, entry);
      return entry.ready;
    },
    clear() {
      for (const { img } of entries.values()) img.removeAttribute('src');
      entries.clear();
    }
  };
}
