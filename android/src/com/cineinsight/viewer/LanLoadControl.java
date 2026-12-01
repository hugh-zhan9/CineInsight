package com.cineinsight.viewer;

import android.os.SystemClock;
import androidx.media3.common.C;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.LoadControl;
import androidx.media3.exoplayer.upstream.DefaultAllocator;

final class LanLoadControl extends DefaultLoadControl {
  private volatile boolean priming;
  private final PlayerMedia media;
  private final double bytesPerSecond;
  private volatile boolean bypass;
  private long primingSince;
  private volatile int primingPercent;

  LanLoadControl(boolean highBitrate, long heapBytes, PlayerMedia media, double duration) {
    super(new DefaultAllocator(true, C.DEFAULT_BUFFER_SEGMENT_SIZE), 15000,
        heapBytes >= (256L << 20) ? 45000 : 30000, 600, highBitrate ? 2500 : 1500,
        highBitrate && heapBytes >= (256L << 20) ? 96 << 20 : 48 << 20, false, 0, false);
    this.priming = highBitrate;
    this.media = media;
    this.bytesPerSecond = duration > 0 ? media.length / duration : 0;
  }

  void startNow() {
    bypass = true;
    priming = false;
    primingPercent = 100;
  }

  boolean isPriming() {
    return priming && !bypass;
  }

  int getPrimingProgress() {
    if (!isPriming())
      return 100;
    if (media.cache != null) {
      long target = computeTargetBytes(SystemClock.elapsedRealtime());
      int disk = media.cache.reservoirProgress(target);
      return Math.max(primingPercent, disk);
    }
    return primingPercent;
  }

  private long computeTargetBytes(long now) {
    long network = media.bytes.get(), since = media.firstRequestMs.get();
    double rate = since > 0 ? network * 1000.0 / Math.max(1, now - since) : 0;
    return network >= 4L << 20 && rate < bytesPerSecond * 1.5 ? 128L << 20 : 48L << 20;
  }

  @Override
  public boolean shouldStartPlayback(LoadControl.Parameters parameters) {
    if (!super.shouldStartPlayback(parameters))
      return false;
    if (priming && !parameters.rebuffering && !bypass) {
      long now = SystemClock.elapsedRealtime();
      if (primingSince == 0)
        primingSince = now;
      if (now - primingSince >= 75000) {
        priming = false;
        primingPercent = 100;
        return true;
      }
      long target = computeTargetBytes(now);
      if (media.cache != null) {
        int disk = media.cache.reservoirProgress(target);
        int mem = (int) Math.min(100, parameters.bufferedDurationUs * 100L / 5_500_000L);
        primingPercent = Math.min(99, (disk * 75 + mem * 25) / 100);
        if (media.cache.hasReservoir(target) && parameters.bufferedDurationUs >= 1_000_000) {
          priming = false;
          primingPercent = 100;
          return true;
        }
      }
      if (parameters.bufferedDurationUs < 5_500_000
          && getAllocator().getTotalBytesAllocated() < (24 << 20))
        return false;
      if (media.cache != null)
        return false;
    }
    priming = false;
    primingPercent = 100;
    return true;
  }
}
