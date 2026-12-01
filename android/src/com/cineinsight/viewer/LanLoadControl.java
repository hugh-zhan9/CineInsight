package com.cineinsight.viewer;

import androidx.media3.common.C;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.LoadControl;
import androidx.media3.exoplayer.upstream.DefaultAllocator;

final class LanLoadControl extends DefaultLoadControl {
  LanLoadControl(boolean highBitrate, long heapBytes) {
    super(new DefaultAllocator(true, C.DEFAULT_BUFFER_SEGMENT_SIZE),
        20000,
        heapBytes >= (256L << 20) ? 60000 : 40000,
        highBitrate ? 1000 : 600,
        highBitrate ? 2500 : 1500,
        highBitrate && heapBytes >= (256L << 20) ? (96 << 20) : (48 << 20),
        false,
        0,
        false);
  }

  @Override
  public boolean shouldStartPlayback(LoadControl.Parameters parameters) {
    return super.shouldStartPlayback(parameters);
  }
}
