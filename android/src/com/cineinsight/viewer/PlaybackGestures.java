package com.cineinsight.viewer;

import android.content.Context;
import android.media.AudioManager;
import android.provider.Settings;
import android.view.*;
import android.widget.*;
import androidx.media3.common.C;

final class PlaybackGestures implements View.OnTouchListener {
  final ViewerDetail pane;
  final AudioManager audio;
  final GestureDetector taps;
  final TextView hint;
  final int slop;
  float startX, startY, brightness;
  long startMs, targetMs;
  int volume, mode;
  PlaybackGestures(ViewerDetail pane) {
    this.pane = pane;
    ViewerActivity ui = pane.ui;
    audio = (AudioManager) ui.getSystemService(Context.AUDIO_SERVICE);
    slop = ViewConfiguration.get(ui).getScaledTouchSlop();
    hint = ui.text("", 18, 0xffffffff);
    hint.setBackground(ui.surface(0xc0202429, 12));
    hint.setPadding(ui.dp(14), ui.dp(8), ui.dp(14), ui.dp(8));
    hint.setVisibility(View.GONE);
    pane.view.getOverlayFrameLayout().addView(
        hint, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
    taps = new GestureDetector(ui, new GestureDetector.SimpleOnGestureListener() {
      public boolean onDown(MotionEvent event) {
        return true;
      }
      public boolean onSingleTapConfirmed(MotionEvent event) {
        if (!pane.closed)
          pane.view.performClick();
        return true;
      }
      public boolean onDoubleTap(MotionEvent event) {
        if (pane.player != null) {
          if (event.getX() < pane.view.getWidth() / 2f)
            pane.player.seekBack();
          else
            pane.player.seekForward();
        }
        return true;
      }
    });
  }
  public boolean onTouch(View surface, MotionEvent event) {
    if (pane.player == null)
      return false;
    int action = event.getActionMasked();
    float x = event.getX(), y = event.getY(), dx = x - startX, dy = y - startY;
    if (action == MotionEvent.ACTION_DOWN) {
      mode = 0;
      startX = x;
      startY = y;
      startMs = pane.player.getCurrentPosition();
      targetMs = startMs;
      volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC);
      brightness = pane.ui.getWindow().getAttributes().screenBrightness;
      if (brightness < 0)
        brightness = Settings.System.getInt(
                         pane.ui.getContentResolver(), Settings.System.SCREEN_BRIGHTNESS, 128)
            / 255f;
    }
    if (action == MotionEvent.ACTION_MOVE) {
      if (mode == 0 && Math.max(Math.abs(dx), Math.abs(dy)) > slop * 2) {
        mode = Math.abs(dx) >= Math.abs(dy) ? 1 : startX < surface.getWidth() / 2f ? 2 : 3;
        MotionEvent cancel = MotionEvent.obtain(event);
        cancel.setAction(MotionEvent.ACTION_CANCEL);
        taps.onTouchEvent(cancel);
        cancel.recycle();
      }
      if (mode > 0) {
        hint.setVisibility(View.VISIBLE);
        if (mode == 1) {
          long duration = pane.player.getDuration();
          if (duration > 0) {
            long span = Math.min(180000, duration);
            targetMs = Math.max(0,
                Math.min(duration - 1,
                    startMs + Math.round(dx / Math.max(1, surface.getWidth()) * span)));
            hint.setText("进度  " + ViewerActivity.clock(targetMs / 1000.) + " / "
                + ViewerActivity.clock(duration / 1000.));
          }
        } else {
          float change = -dy / Math.max(1, surface.getHeight());
          if (mode == 2) {
            Window window = pane.ui.getWindow();
            WindowManager.LayoutParams params = window.getAttributes();
            params.screenBrightness = Math.max(.02f, Math.min(1, brightness + change));
            window.setAttributes(params);
            hint.setText("亮度  " + Math.round(params.screenBrightness * 100) + "%");
          } else {
            int max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
            int level = Math.max(0, Math.min(max, volume + Math.round(change * max)));
            audio.setStreamVolume(AudioManager.STREAM_MUSIC, level, 0);
            hint.setText("音量  " + level + " / " + max);
          }
        }
      }
    }
    if (mode == 0)
      taps.onTouchEvent(event);
    if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
      if (mode == 1 && action == MotionEvent.ACTION_UP && pane.player.isCurrentMediaItemSeekable())
        pane.player.seekTo(targetMs);
      hint.setVisibility(View.GONE);
      mode = 0;
    }
    return true;
  }
}
