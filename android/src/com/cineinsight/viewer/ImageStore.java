package com.cineinsight.viewer;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.util.LruCache;
import android.view.animation.DecelerateInterpolator;
import android.widget.ImageView;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.PriorityBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import javax.net.ssl.HttpsURLConnection;

final class ImageStore {
  interface FullCallback {
    void onLoaded(Bitmap bitmap, boolean fromCache);
    void onError(String reason);
  }

  private static final long MAX_DISK_BYTES = 256L << 20;
  private static final long PRUNE_TARGET_BYTES = 200L << 20;
  private static final long REVALIDATE_TTL_MS = 5 * 60 * 1000L;
  private static final int MAX_THUMB_BYTES = 4 << 20;
  private static final int MAX_FULL_BYTES = 32 << 20;

  private final LruCache<String, Bitmap> memory;
  private final File diskDir;
  private final Handler main = new Handler(Looper.getMainLooper());
  private final ThreadPoolExecutor thumbPool;
  private final ThreadPoolExecutor fullPool;
  private final ExecutorService maintenance = Executors.newSingleThreadExecutor();
  private final AtomicLong sequence = new AtomicLong();
  private final AtomicLong prefetchEpoch = new AtomicLong();
  private final Object diskLock = new Object();
  private final Object[] inFlightLocks = new Object[64];
  private final Set<String> inFlightKeys = ConcurrentHashMap.newKeySet();
  private volatile LanClient client;
  private volatile String clientIdentity = "";
  private volatile long lastPruneMs = 0;

  ImageStore(Context context) {
    for (int i = 0; i < inFlightLocks.length; i++)
      inFlightLocks[i] = new Object();
    int maxMemory = (int) Math.max(24L << 20, Math.min(96L << 20, Runtime.getRuntime().maxMemory() / 8L));
    memory = new LruCache<String, Bitmap>(maxMemory) {
      @Override
      protected int sizeOf(String key, Bitmap value) {
        return value.getByteCount();
      }
    };
    diskDir = new File(context.getApplicationContext().getCacheDir(), "lan-image-cache-v1");
    if (!diskDir.exists())
      diskDir.mkdirs();

    thumbPool = new ThreadPoolExecutor(6, 6, 30L, TimeUnit.SECONDS, new PriorityBlockingQueue<>());
    fullPool = new ThreadPoolExecutor(2, 2, 30L, TimeUnit.SECONDS, new PriorityBlockingQueue<>());
  }

  void cancelPrefetches() {
    prefetchEpoch.incrementAndGet();
  }

  void setClient(LanClient client) {
    this.client = client;
    if (client == null) {
      clientIdentity = "";
    } else {
      clientIdentity =
          client.host + ":" + BuildConfig.VIEWER_PORT + ":" + client.pair.optString("cert_sha256");
    }
  }

  void clearMemory() {
    memory.evictAll();
  }

  void clearAll() {
    memory.evictAll();
    maintenance.execute(() -> {
      synchronized (diskLock) {
        File[] files = diskDir.listFiles();
        if (files != null) {
          for (File f : files) f.delete();
        }
      }
    });
  }

  void shutdown() {
    setClient(null);
    cancelPrefetches();
    main.removeCallbacksAndMessages(null);
    thumbPool.shutdownNow();
    fullPool.shutdownNow();
    maintenance.shutdownNow();
    memory.evictAll();
  }

  private String memKey(String path, boolean full) {
    return clientIdentity + (full ? "|F|" : "|T|") + path;
  }

  private String diskHash(String key) {
    try {
      byte[] digest =
          MessageDigest.getInstance("SHA-256").digest(key.getBytes(StandardCharsets.UTF_8));
      StringBuilder sb = new StringBuilder(digest.length * 2);
      for (byte b : digest) sb.append(String.format(Locale.ROOT, "%02x", b & 0xFF));
      return sb.toString();
    } catch (Exception e) {
      return Integer.toHexString(key.hashCode());
    }
  }

  static GradientDrawable placeholder(Context context, int radiusDp) {
    GradientDrawable gd = new GradientDrawable(
        GradientDrawable.Orientation.TL_BR,
        new int[] {UiTheme.SURFACE, UiTheme.SURFACE_ELEVATED});
    if (radiusDp > 0)
      gd.setCornerRadius(UiTheme.dpF(context, radiusDp));
    return gd;
  }

  void bindThumb(ImageView view, String path, int cornerRadiusDp) {
    if (view == null || path == null || path.isEmpty())
      return;
    view.animate().cancel();
    view.setAlpha(1f);
    String key = memKey(path, false);
    Bitmap cached = memory.get(key);
    if (cached != null && !cached.isRecycled()) {
      view.setTag(key);
      view.setImageBitmap(cached);
      return;
    }
    boolean sameKey = key.equals(view.getTag());
    if (sameKey) {
      if (view.getDrawable() instanceof BitmapDrawable) {
        Bitmap current = ((BitmapDrawable) view.getDrawable()).getBitmap();
        if (current != null && !current.isRecycled())
          return;
      }
    } else {
      view.setTag(key);
      view.setImageDrawable(placeholder(view.getContext(), cornerRadiusDp));
    }
    final LanClient api = client;
    if (api == null)
      return;
    enqueueThumb(view, api, path, key, true);
  }

  private void enqueueThumb(
      ImageView view, LanClient api, String path, String key, boolean allowRetry) {
    final long seq = sequence.incrementAndGet();
    thumbPool.execute(new PriorityTask(2, seq) {
      @Override
      public void run() {
        if (!key.equals(view.getTag()))
          return;
        try {
          Bitmap bmp = loadBitmapOrThrow(api, path, key, false, 720, MAX_THUMB_BYTES);
          if (bmp == null)
            return;
          main.post(() -> {
            if (key.equals(view.getTag())) {
              view.animate().cancel();
              view.setAlpha(0f);
              view.setImageBitmap(bmp);
              view.animate()
                  .alpha(1f)
                  .setDuration(160)
                  .setInterpolator(new DecelerateInterpolator())
                  .start();
            }
          });
        } catch (Exception error) {
          if (error instanceof LanClient.Failure) {
            int status = ((LanClient.Failure) error).status;
            if (status == 401 || status == 403)
              return;
          }
          if (allowRetry && key.equals(view.getTag()) && api == client) {
            main.postDelayed(() -> {
              if (!key.equals(view.getTag()) || api != client)
                return;
              Bitmap mem = memory.get(key);
              if (mem != null && !mem.isRecycled()) {
                view.animate().cancel();
                view.setAlpha(1f);
                view.setImageBitmap(mem);
              } else {
                enqueueThumb(view, api, path, key, false);
              }
            }, 1200L);
          }
        }
      }
    });
  }

  void bindFull(
      ImageView view, String fullPath, String thumbPath, FullCallback callback) {
    if (view == null || fullPath == null)
      return;
    String fullKey = memKey(fullPath, true);
    view.setTag(fullKey);
    Bitmap fullMem = memory.get(fullKey);
    if (fullMem != null && !fullMem.isRecycled()) {
      view.setImageBitmap(fullMem);
      if (callback != null)
        callback.onLoaded(fullMem, true);
      return;
    }
    if (thumbPath != null && !thumbPath.isEmpty()) {
      Bitmap thumbMem = memory.get(memKey(thumbPath, false));
      if (thumbMem != null && !thumbMem.isRecycled()) {
        view.setImageBitmap(thumbMem);
      } else {
        view.setImageDrawable(placeholder(view.getContext(), 0));
      }
    }
    final LanClient api = client;
    if (api == null) {
      if (callback != null)
        callback.onError("未连接电脑");
      return;
    }
    final long seq = sequence.incrementAndGet();
    fullPool.execute(new PriorityTask(3, seq) {
      @Override
      public void run() {
        if (!fullKey.equals(view.getTag()))
          return;
        if (thumbPath != null && !thumbPath.isEmpty() && memory.get(memKey(thumbPath, false)) == null) {
          Bitmap diskThumb = readDiskBitmap(memKey(thumbPath, false), 720);
          if (diskThumb != null && fullKey.equals(view.getTag())) {
            main.post(() -> {
              if (fullKey.equals(view.getTag()) && memory.get(fullKey) == null)
                view.setImageBitmap(diskThumb);
            });
          }
        }
        try {
          Bitmap full = loadBitmapOrThrow(api, fullPath, fullKey, true, 2560, MAX_FULL_BYTES);
          main.post(() -> {
            if (fullKey.equals(view.getTag())) {
              view.setImageBitmap(full);
              if (callback != null)
                callback.onLoaded(full, false);
            }
          });
        } catch (Exception error) {
          main.post(() -> {
            if (fullKey.equals(view.getTag()) && callback != null)
              callback.onError(error.getMessage() == null ? "图片加载失败" : error.getMessage());
          });
        }
      }
    });
  }

  void prefetch(List<String> paths) {
    final LanClient api = client;
    if (api == null || paths == null || paths.isEmpty())
      return;
    final long epoch = prefetchEpoch.get();
    for (String path : paths) {
      if (path == null || path.isEmpty())
        continue;
      String key = memKey(path, false);
      if (memory.get(key) != null || inFlightKeys.contains(key))
        continue;
      long seq = sequence.incrementAndGet();
      thumbPool.execute(new PriorityTask(0, seq) {
        @Override
        public void run() {
          if (epoch != prefetchEpoch.get() || memory.get(key) != null || inFlightKeys.contains(key))
            return;
          loadBitmap(api, path, key, false, 720, MAX_THUMB_BYTES);
        }
      });
    }
  }

  void prefetchFull(List<String> paths) {
    final LanClient api = client;
    if (api == null || paths == null || paths.isEmpty())
      return;
    for (String path : paths) {
      if (path == null || path.isEmpty())
        continue;
      String key = memKey(path, true);
      if (memory.get(key) != null)
        continue;
      long seq = sequence.incrementAndGet();
      fullPool.execute(new PriorityTask(1, seq) {
        @Override
        public void run() {
          if (memory.get(key) != null)
            return;
          loadBitmap(api, path, key, true, 2560, MAX_FULL_BYTES);
        }
      });
    }
  }

  private Bitmap readDiskBitmap(String key, int maxDim) {
    String hash = diskHash(key);
    File img = new File(diskDir, hash + ".img");
    if (!img.exists())
      return null;
    byte[] data = readFileBytes(img);
    if (data == null || data.length == 0)
      return null;
    Bitmap bmp = decodeSampled(data, maxDim, false);
    if (bmp != null) {
      memory.put(key, bmp);
      img.setLastModified(System.currentTimeMillis());
    }
    return bmp;
  }

  private Bitmap loadBitmap(
      LanClient api, String path, String key, boolean full, int maxDim, int maxBytes) {
    try {
      return loadBitmapOrThrow(api, path, key, full, maxDim, maxBytes);
    } catch (Exception ignored) {
      return null;
    }
  }

  private Bitmap loadBitmapOrThrow(
      LanClient api, String path, String key, boolean full, int maxDim, int maxBytes)
      throws IOException {
    Bitmap mem = memory.get(key);
    if (mem != null && !mem.isRecycled())
      return mem;

    Object lock = inFlightLocks[key.hashCode() & 63];
    synchronized (lock) {
      mem = memory.get(key);
      if (mem != null && !mem.isRecycled())
        return mem;

      inFlightKeys.add(key);
      try {
        String hash = diskHash(key);
        File imgFile = new File(diskDir, hash + ".img");
        File metaFile = new File(diskDir, hash + ".meta");
        byte[] diskData = null;
        String etag = "";
        String lastMod = "";

        synchronized (diskLock) {
          if (imgFile.exists()) {
            diskData = readFileBytes(imgFile);
            if (metaFile.exists()) {
              String[] lines = readMeta(metaFile);
              etag = lines[0];
              lastMod = lines[1];
            }
          }
        }

        if (diskData != null && diskData.length > 0) {
          long age = System.currentTimeMillis() - imgFile.lastModified();
          if (age >= 0 && age < REVALIDATE_TTL_MS) {
            Bitmap bmp = decodeSampled(diskData, maxDim, full);
            if (bmp != null) {
              imgFile.setLastModified(System.currentTimeMillis());
              memory.put(key, bmp);
              return bmp;
            }
          }
        }

        HttpsURLConnection conn = null;
        try {
          conn = api.open(path);
          if (diskData != null && diskData.length > 0) {
            if (!etag.isEmpty())
              conn.setRequestProperty("If-None-Match", etag);
            if (!lastMod.isEmpty())
              conn.setRequestProperty("If-Modified-Since", lastMod);
          }
          int status = conn.getResponseCode();
          if (status == 304 && diskData != null && diskData.length > 0) {
            try (java.io.InputStream ignored = conn.getInputStream()) {
            } catch (IOException ignored) {
            }
            conn = null;
            Bitmap bmp = decodeSampled(diskData, maxDim, full);
            if (bmp != null) {
              imgFile.setLastModified(System.currentTimeMillis());
              memory.put(key, bmp);
              return bmp;
            }
            synchronized (diskLock) {
              imgFile.delete();
              metaFile.delete();
            }
            diskData = null;
            conn = api.open(path);
            status = conn.getResponseCode();
          }
          if (status < 200 || status >= 300) {
            api.check(conn);
          }
          String newEtag = conn.getHeaderField("ETag");
          String newLastMod = conn.getHeaderField("Last-Modified");
          byte[] downloaded = LanClient.bytes(conn.getInputStream(), maxBytes);
          conn = null;
          Bitmap bmp = decodeSampled(downloaded, maxDim, full);
          if (bmp == null)
            throw new IOException("图片格式不支持");
          writeDiskCache(imgFile, metaFile, downloaded, newEtag, newLastMod);
          memory.put(key, bmp);
          schedulePruneIfNeeded();
          return bmp;
        } catch (LanClient.Failure err) {
          if (conn != null)
            conn.disconnect();
          throw err;
        } catch (IOException err) {
          if (conn != null)
            conn.disconnect();
          if (diskData != null && diskData.length > 0) {
            Bitmap fallback = decodeSampled(diskData, maxDim, full);
            if (fallback != null) {
              memory.put(key, fallback);
              return fallback;
            }
          }
          throw err;
        }
      } finally {
        inFlightKeys.remove(key);
      }
    }
  }

  private void writeDiskCache(
      File imgFile, File metaFile, byte[] data, String etag, String lastMod) {
    synchronized (diskLock) {
      File tmp = new File(diskDir, imgFile.getName() + ".tmp");
      try (FileOutputStream out = new FileOutputStream(tmp)) {
        out.write(data);
        out.flush();
      } catch (IOException ignored) {
        tmp.delete();
        return;
      }
      if (!tmp.renameTo(imgFile)) {
        tmp.delete();
        return;
      }
      imgFile.setLastModified(System.currentTimeMillis());
      String meta = (etag == null ? "" : etag.replace('\n', ' ')) + "\n"
          + (lastMod == null ? "" : lastMod.replace('\n', ' '));
      try (FileOutputStream mout = new FileOutputStream(metaFile)) {
        mout.write(meta.getBytes(StandardCharsets.UTF_8));
      } catch (IOException ignored) {
      }
    }
  }

  private void schedulePruneIfNeeded() {
    long now = System.currentTimeMillis();
    if (now - lastPruneMs < 30_000L)
      return;
    lastPruneMs = now;
    maintenance.execute(this::pruneDiskCache);
  }

  private void pruneDiskCache() {
    synchronized (diskLock) {
      File[] files = diskDir.listFiles();
      if (files == null || files.length == 0)
        return;
      long total = 0;
      for (File f : files) total += f.length();
      if (total <= MAX_DISK_BYTES)
        return;
      Arrays.sort(files, new Comparator<File>() {
        @Override
        public int compare(File a, File b) {
          return Long.compare(a.lastModified(), b.lastModified());
        }
      });
      for (File f : files) {
        if (total <= PRUNE_TARGET_BYTES)
          break;
        long len = f.length();
        if (f.delete()) {
          total -= len;
          String name = f.getName();
          if (name.endsWith(".img")) {
            File meta = new File(diskDir, name.substring(0, name.length() - 4) + ".meta");
            if (meta.exists()) {
              long mlen = meta.length();
              if (meta.delete())
                total -= mlen;
            }
          }
        }
      }
    }
  }

  private static byte[] readFileBytes(File file) {
    try (FileInputStream in = new FileInputStream(file);
         ByteArrayOutputStream out = new ByteArrayOutputStream()) {
      byte[] buf = new byte[16384];
      int n;
      while ((n = in.read(buf)) != -1) out.write(buf, 0, n);
      return out.toByteArray();
    } catch (IOException e) {
      return null;
    }
  }

  private static String[] readMeta(File metaFile) {
    byte[] data = readFileBytes(metaFile);
    if (data == null)
      return new String[] {"", ""};
    String raw = new String(data, StandardCharsets.UTF_8);
    int idx = raw.indexOf('\n');
    if (idx < 0)
      return new String[] {raw.trim(), ""};
    return new String[] {raw.substring(0, idx).trim(), raw.substring(idx + 1).trim()};
  }

  private static Bitmap decodeSampled(byte[] data, int maxDim, boolean full) {
    BitmapFactory.Options opt = new BitmapFactory.Options();
    opt.inJustDecodeBounds = true;
    BitmapFactory.decodeByteArray(data, 0, data.length, opt);
    if (opt.outWidth <= 0 || opt.outHeight <= 0)
      return null;
    int sample = 1;
    while (Math.max(opt.outWidth, opt.outHeight) / sample > maxDim) sample *= 2;
    opt.inJustDecodeBounds = false;
    opt.inSampleSize = sample;
    opt.inPreferredConfig = full ? Bitmap.Config.ARGB_8888 : Bitmap.Config.RGB_565;
    return BitmapFactory.decodeByteArray(data, 0, data.length, opt);
  }

  private abstract static class PriorityTask implements Runnable, Comparable<Runnable> {
    final int tier;
    final long seq;

    PriorityTask(int tier, long seq) {
      this.tier = tier;
      this.seq = seq;
    }

    @Override
    public int compareTo(Runnable other) {
      if (!(other instanceof PriorityTask))
        return 0;
      PriorityTask o = (PriorityTask) other;
      if (this.tier != o.tier)
        return Integer.compare(o.tier, this.tier);
      return Long.compare(o.seq, this.seq);
    }
  }
}
