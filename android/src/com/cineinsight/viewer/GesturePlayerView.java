package com.cineinsight.viewer;

import android.content.Context;
import android.graphics.Rect;
import android.view.*;
import androidx.media3.ui.PlayerView;

public final class GesturePlayerView extends PlayerView {
  PlaybackGestures gestures;
  private MotionEvent down;
  private boolean sliding;
  public GesturePlayerView(Context context, android.util.AttributeSet attrs) {
    super(context, attrs);
  }
  public boolean dispatchTouchEvent(MotionEvent event) {
    if (gestures == null)
      return super.dispatchTouchEvent(event);
    int action = event.getActionMasked();
    if (action == MotionEvent.ACTION_DOWN) {
      reset();
      View timebar = findViewById(androidx.media3.ui.R.id.exo_progress);
      Rect bounds = new Rect();
      if (timebar == null || !timebar.getGlobalVisibleRect(bounds)
          || !bounds.contains((int) event.getRawX(), (int) event.getRawY()))
        down = MotionEvent.obtain(event);
    }
    if (down != null && !sliding && action == MotionEvent.ACTION_MOVE
        && Math.hypot(event.getX() - down.getX(), event.getY() - down.getY()) > gestures.slop * 2) {
      MotionEvent cancel = MotionEvent.obtain(event);
      cancel.setAction(MotionEvent.ACTION_CANCEL);
      super.dispatchTouchEvent(cancel);
      cancel.recycle();
      gestures.onTouch(this, down);
      sliding = true;
    }
    boolean handled = sliding ? gestures.onTouch(this, event) : super.dispatchTouchEvent(event);
    if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL)
      reset();
    return handled;
  }
  private void reset() {
    if (down != null) {
      down.recycle();
      down = null;
    }
    sliding = false;
  }
  protected void onDetachedFromWindow() {
    reset();
    super.onDetachedFromWindow();
  }
}
