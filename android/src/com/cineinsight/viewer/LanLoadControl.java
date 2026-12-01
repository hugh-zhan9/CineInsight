package com.cineinsight.viewer;

import androidx.media3.common.C;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.LoadControl;
import androidx.media3.exoplayer.upstream.DefaultAllocator;

final class LanLoadControl extends DefaultLoadControl {
  private boolean priming;
  private final PlayerMedia media;
  private final double bytesPerSecond;
  private volatile boolean bypass;
  private long primingSince;

  LanLoadControl(boolean highBitrate, long heapBytes, PlayerMedia media, double duration) {
    super(new DefaultAllocator(true, C.DEFAULT_BUFFER_SEGMENT_SIZE), 10000, 22000, 600,
        highBitrate ? 2500 : 1500, highBitrate && heapBytes >= (256L << 20) ? 64 << 20 : 48 << 20,
        false, 0, false);
    priming = highBitrate;
    this.media = media;
    bytesPerSecond = duration > 0 ? media.length / duration : 0;
  }
  void startNow() {
    bypass = true;
  }

  @Override
  public boolean shouldStartPlayback(LoadControl.Parameters parameters) {
    if (!super.shouldStartPlayback(parameters))
      return false;
    if (priming && !parameters.rebuffering && !bypass) {
      long now = android.os.SystemClock.elapsedRealtime();
      if (primingSince == 0)
        primingSince = now;
      long network = media.bytes.get(), since = media.firstRequestMs.get();
      double rate = since > 0 ? network * 1000.0 / Math.max(1, now - since) : 0;
      long target = network >= 4L << 20 && rate < bytesPerSecond * 1.5 ? 128L << 20 : 48L << 20;
      if (media.cache != null && media.cache.hasReservoir(target)
          && parameters.bufferedDurationUs >= 1_000_000) {
        priming = false;
        return true;
      }
      if (parameters.bufferedDurationUs < 5_500_000
          && getAllocator().getTotalBytesAllocated() < (24 << 20))
        return false;
      if (media.cache != null && now - primingSince < 75000)
        return false;
    }
    priming = false;
    return true;
  }
}
