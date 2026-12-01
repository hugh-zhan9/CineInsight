package com.cineinsight.viewer;

import android.content.Context;
import android.net.Uri;
import androidx.media3.common.C;
import androidx.media3.database.StandaloneDatabaseProvider;
import androidx.media3.datasource.*;
import androidx.media3.datasource.cache.*;
import java.io.*;
import java.util.concurrent.atomic.AtomicLong;

final class PlaybackCache {
  static final int BLOCK = 1 << 20;
  static final long AHEAD = 128L << 20;
  private static SimpleCache store;
  private static long capacity;

  static synchronized SimpleCache get(Context context) throws IOException {
    if (store == null) {
      File root = context.getCacheDir();
      long limit = Math.min(8L << 30, Math.max(0, root.getUsableSpace() - (1L << 30)) / 3);
      if (limit < 2L * BLOCK)
        throw new IOException("手机可用空间不足");
      SimpleCache opened = new SimpleCache(new File(root, "lan-playback-v1"),
          new LeastRecentlyUsedCacheEvictor(limit),
          new StandaloneDatabaseProvider(context.getApplicationContext()));
      try {
        opened.checkInitialization();
        capacity = limit;
        store = opened;
      } catch (Cache.CacheException error) {
        opened.release();
        throw error;
      }
    }
    return store;
  }

  static synchronized void clear(Context context) throws IOException {
    SimpleCache cache = get(context);
    for (String key : cache.getKeys()) cache.removeResource(key);
  }

  static String prefix(LanClient client, long id) {
    String identity = client.pair.optString("cert_sha256") + ":" + client.pair.optString("key");
    try {
      return android.util.Base64.encodeToString(
                 java.security.MessageDigest.getInstance("SHA-256").digest(
                     identity.getBytes(java.nio.charset.StandardCharsets.UTF_8)),
                 android.util.Base64.NO_WRAP)
          + ":" + BuildConfig.VIEWER_PORT + ":" + id + ":";
    } catch (java.security.NoSuchAlgorithmException impossible) {
      throw new IllegalStateException(impossible);
    }
  }

  static void forget(Context context, LanClient client, long id) throws IOException {
    SimpleCache cache = get(context);
    String prefix = prefix(client, id);
    for (String key : cache.getKeys())
      if (key.startsWith(prefix))
        cache.removeResource(key);
  }

  static int inspectCachedPercent(
      Context context, LanClient client, long id, String etag, long length) {
    if (context == null || client == null || etag == null || etag.isEmpty() || length <= 0)
      return 0;
    String normalized = (etag.startsWith("\"") && etag.endsWith("\""))
        ? etag
        : ("\"" + etag + "\"");
    try {
      SimpleCache cache = get(context);
      String fullKey = prefix(client, id) + normalized;
      return cachedPercentIn(cache, fullKey, length);
    } catch (IOException unavailable) {
      return 0;
    }
  }

  private static int cachedPercentIn(SimpleCache cache, String key, long length) {
    if (cache == null || key == null || length <= 0)
      return 0;
    long cached = 0;
    long pos = 0;
    while (pos < length) {
      long span = cache.getCachedLength(key, pos, length - pos);
      if (span > 0) {
        cached += span;
        pos += span;
      } else {
        long gap = -span;
        if (gap <= 0)
          break;
        pos += gap;
      }
    }
    if (cached <= 0)
      return 0;
    if (cached >= length)
      return 100;
    int pct = (int) (cached * 100L / length);
    return Math.max(1, Math.min(99, pct));
  }

  final SimpleCache cache;
  final CacheDataSource.Factory reader, warmer;
  final String key;
  final Uri uri;
  final long length;
  final AtomicLong hits = new AtomicLong();
  private long cursor = -1;
  private volatile long lastReadByte = 0;
  private boolean enabled, closed;
  private Thread worker;
  private CacheWriter activeWrite;

  PlaybackCache(SimpleCache cache, String key, Uri uri, long length, DataSource.Factory upstream) {
    this.cache = cache;
    this.key = key;
    this.uri = uri;
    this.length = length;
    reader = new CacheDataSource.Factory()
                 .setCache(cache)
                 .setUpstreamDataSourceFactory(upstream)
                 .setFlags(CacheDataSource.FLAG_BLOCK_ON_CACHE
                     | CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
                 .setEventListener(new CacheDataSource.EventListener() {
                   public void onCachedBytesRead(long space, long bytes) {
                     hits.addAndGet(bytes);
                   }
                   public void onCacheIgnored(int reason) {}
                 });
    warmer = new CacheDataSource.Factory()
                 .setCache(cache)
                 .setUpstreamDataSourceFactory(upstream)
                 .setFlags(CacheDataSource.FLAG_BLOCK_ON_CACHE);
  }

  synchronized void foreground(boolean enable) {
    enabled = enable;
    if (!enable && activeWrite != null)
      activeWrite.cancel();
    if (enable && worker == null && !closed) {
      worker = new Thread(this::readAhead, "lan-media-read-ahead");
      worker.start();
    }
    notifyAll();
  }

  synchronized void warmStart(long startByteOffset) {
    if (closed || length <= 0)
      return;
    long clamped = Math.max(0, Math.min(length - 1, startByteOffset));
    long blockStart = (clamped / BLOCK) * BLOCK;
    if (cursor < 0)
      cursor = blockStart;
    lastReadByte = clamped;
    foreground(true);
  }

  synchronized void close() {
    closed = true;
    foreground(false);
    if (worker != null)
      worker.interrupt();
  }

  private synchronized void demand(long absolute) {
    lastReadByte = Math.max(0, Math.min(length, absolute));
    long next = Math.min(length, (absolute / BLOCK + 1) * BLOCK);
    if (next != cursor) {
      cursor = next;
      notifyAll();
    }
  }

  synchronized long currentReadOffset() {
    return lastReadByte;
  }

  synchronized long cachedSpanAheadBytes(long fromByteOffset) {
    if (length <= 0)
      return 0;
    long pos = Math.max(0, Math.min(length, fromByteOffset));
    long end = Math.min(length, pos + AHEAD);
    long total = 0;
    while (pos < end) {
      long span = cache.getCachedLength(key, pos, end - pos);
      if (span <= 0)
        break;
      total += span;
      pos += span;
    }
    return total;
  }

  synchronized int reservoirProgress(long targetBytes) {
    long anchor = cursor >= 0 ? cursor : 0;
    long effectiveTarget =
        Math.min(Math.min(Math.min(targetBytes, AHEAD), Math.max(BLOCK, capacity / 4)),
            Math.max(0, length - anchor));
    if (effectiveTarget <= 0)
      return 100;
    long ahead = cachedSpanAheadBytes(anchor);
    return Math.min(100, (int) Math.round(ahead * 100.0 / effectiveTarget));
  }

  synchronized boolean isFullyCached() {
    return length > 0 && cache.isCached(key, 0, length);
  }

  synchronized int cachedPercent() {
    return cachedPercentIn(cache, key, length);
  }

  synchronized boolean hasReservoir(long target) {
    if (cursor < 0)
      return false;
    long bytes = Math.min(Math.min(Math.min(target, AHEAD), capacity / 4), length - cursor);
    return bytes == 0 || cache.isCached(key, cursor, bytes);
  }

  private DataSpec spec(long start, long size) {
    return new DataSpec.Builder()
        .setUri(uri)
        .setKey(key)
        .setPosition(start)
        .setLength(size)
        .build();
  }

  static final class Download {
    volatile boolean stopped;
    volatile CacheWriter writer;
    void stop() {
      stopped = true;
      CacheWriter active = writer;
      if (active != null)
        active.cancel();
    }
  }

  interface Progress {
    void update(int percent);
  }

  void fill(Download run, Progress progress) throws IOException {
    if (length > capacity - BLOCK)
      throw new IOException("原片超过此手机的缓存上限，仍可边播边缓冲");
    byte[] buffer = new byte[128 << 10];
    long position = 0;
    int last = -1;
    while (position < length && !run.stopped) {
      long span = cache.getCachedLength(key, position, length - position);
      if (span > 0)
        position += span;
      else {
        long count = Math.min(-span, BLOCK - position % BLOCK);
        run.writer =
            new CacheWriter(warmer.createDataSource(), spec(position, count), buffer, null);
        if (run.stopped)
          break;
        run.writer.cache();
        position += count;
      }
      int percent = (int) (position * 100.0 / length);
      if (percent != last) {
        last = percent;
        progress.update(percent);
      }
    }
    run.writer = null;
    if (!run.stopped && !cache.isCached(key, 0, length))
      throw new IOException("部分缓存被系统清理，请继续缓存");
  }

  private void readAhead() {
    byte[] buffer = new byte[128 << 10];
    try {
      while (true) {
        CacheWriter writer;
        synchronized (this) {
          if (closed)
            return;
          long aheadLimit = Math.min(AHEAD, Math.max(BLOCK, capacity / 4));
          long end = Math.min(length, cursor + aheadLimit), start = cursor;
          if (enabled && start >= 0)
            while (start < end) {
              long span = cache.getCachedLength(key, start, end - start);
              if (span <= 0)
                break;
              start += span;
            }
          if (!enabled || start < 0 || start >= end) {
            wait();
            continue;
          }
          activeWrite = writer = new CacheWriter(warmer.createDataSource(),
              spec(start, Math.min(BLOCK - start % BLOCK, end - start)), buffer, null);
        }
        try {
          writer.cache();
        } catch (IOException error) {
          synchronized (this) {
            if (!closed && enabled)
              wait(1500);
          }
        } finally {
          synchronized (this) {
            activeWrite = null;
          }
        }
      }
    } catch (InterruptedException stopped) {
      Thread.currentThread().interrupt();
    }
  }

  DataSource blocks() {
    return new DataSource() {
      DataSource part;
      long position, remaining, inPart;
      public void addTransferListener(TransferListener listener) {}
      public Uri getUri() {
        return uri;
      }
      public long open(DataSpec request) throws IOException {
        if (!uri.equals(request.uri) || request.position > length)
          throw new IOException("无效的原片范围");
        position = request.position;
        remaining = Math.min(
            length - position, request.length == C.LENGTH_UNSET ? Long.MAX_VALUE : request.length);
        return remaining;
      }
      public int read(byte[] data, int offset, int size) throws IOException {
        if (size == 0)
          return 0;
        if (remaining == 0)
          return C.RESULT_END_OF_INPUT;
        if (inPart == 0) {
          close();
          inPart = Math.min(remaining, BLOCK - position % BLOCK);
          part = reader.createDataSource();
          part.open(spec(position, inPart));
          demand(position);
        }
        int count = part.read(data, offset, (int) Math.min(size, inPart));
        if (count < 0)
          throw new EOFException();
        position += count;
        remaining -= count;
        inPart -= count;
        lastReadByte = position;
        if (inPart == 0)
          close();
        return count;
      }
      public void close() throws IOException {
        if (part != null) {
          try {
            part.close();
          } finally {
            part = null;
          }
        }
        inPart = 0;
      }
    };
  }
}
