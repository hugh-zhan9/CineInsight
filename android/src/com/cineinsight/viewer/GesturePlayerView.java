package com.cineinsight.viewer;

import android.content.Context;
import android.view.MotionEvent;
import androidx.media3.ui.PlayerView;

public final class GesturePlayerView extends PlayerView {
  PlaybackGestures gestures;

  public GesturePlayerView(Context context, android.util.AttributeSet attrs) {
    super(context, attrs);
  }

  @Override
  public boolean onTouchEvent(MotionEvent event) {
    if (gestures != null)
      return gestures.onTouch(this, event);
    return super.onTouchEvent(event);
  }
}
