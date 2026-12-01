package com.cineinsight.viewer;

import android.content.Context;
import android.media.AudioManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import android.view.GestureDetector;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import androidx.media3.exoplayer.ExoPlayer;

final class PlaybackGestures implements View.OnTouchListener {
  private static final int MODE_NONE = 0;
  private static final int MODE_SEEK = 1;
  private static final int MODE_BRIGHTNESS = 2;
  private static final int MODE_VOLUME = 3;

  private final VideoDetailScreen screen;
  private final Context ctx;
  private final AudioManager audio;
  private final GestureDetector detector;
  private final Handler handler = new Handler(Looper.getMainLooper());
  private final int slop;

  private final LinearLayout centerHud;
  private final ImageView centerIcon;
  private final TextView centerText;
  private final ProgressBar centerBar;

  private final LinearLayout speedBoostPill;
  private final TextView leftBurstLabel;
  private final TextView rightBurstLabel;

  private float startX, startY, brightness;
  private float volumeAccum;
  private long startMs, targetMs;
  private int mode;
  private boolean longPressActive;
  private float savedSpeed = 1.0f;

  private long lastBurstAt;
  private int burstSide; // -1 left, +1 right
  private int burstAccumSeconds;
  private long burstBaseTargetMs = -1;

  private final Runnable hideBurstRunnable = new Runnable() {
    @Override
    public void run() {
      leftBurstLabel.animate().alpha(0f).setDuration(180).withEndAction(
          () -> leftBurstLabel.setVisibility(View.GONE)).start();
      rightBurstLabel.animate().alpha(0f).setDuration(180).withEndAction(
          () -> rightBurstLabel.setVisibility(View.GONE)).start();
      burstSide = 0;
      burstAccumSeconds = 0;
      burstBaseTargetMs = -1;
    }
  };

  PlaybackGestures(VideoDetailScreen screen, FrameLayout overlayContainer) {
    this.screen = screen;
    this.ctx = screen.ui;
    audio = (AudioManager) ctx.getSystemService(Context.AUDIO_SERVICE);
    slop = ViewConfiguration.get(ctx).getScaledTouchSlop();

    centerHud = UiTheme.box(ctx, true);
    centerHud.setGravity(Gravity.CENTER_HORIZONTAL);
    centerHud.setBackground(UiTheme.cardBg(ctx, UiTheme.SURFACE_GLASS, 16, UiTheme.STROKE_STRONG));
    centerHud.setPadding(UiTheme.dp(ctx, 18), UiTheme.dp(ctx, 12), UiTheme.dp(ctx, 18),
        UiTheme.dp(ctx, 12));
    centerHud.setVisibility(View.GONE);

    LinearLayout topRow = UiTheme.box(ctx, false);
    topRow.setGravity(Gravity.CENTER_VERTICAL);
    centerIcon = UiTheme.icon(ctx, R.drawable.ic_volume, 20, UiTheme.ACCENT);
    LinearLayout.LayoutParams iconLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ctx, 20), UiTheme.dp(ctx, 20));
    iconLp.rightMargin = UiTheme.dp(ctx, 8);
    topRow.addView(centerIcon, iconLp);
    centerText = UiTheme.text(ctx, "", 15f, UiTheme.TEXT_PRIMARY, true);
    topRow.addView(centerText);
    centerHud.addView(topRow);

    centerBar = new ProgressBar(ctx, null, android.R.attr.progressBarStyleHorizontal);
    centerBar.setMax(100);
    centerBar.setProgressTintList(
        android.content.res.ColorStateList.valueOf(UiTheme.ACCENT));
    centerBar.setProgressBackgroundTintList(
        android.content.res.ColorStateList.valueOf(0x33FFFFFF));
    LinearLayout.LayoutParams barLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ctx, 148), UiTheme.dp(ctx, 4));
    barLp.topMargin = UiTheme.dp(ctx, 8);
    centerHud.addView(centerBar, barLp);

    overlayContainer.addView(centerHud, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

    speedBoostPill = UiTheme.box(ctx, false);
    speedBoostPill.setGravity(Gravity.CENTER);
    speedBoostPill.setBackground(UiTheme.pillBg(ctx, UiTheme.SURFACE_GLASS, UiTheme.ACCENT));
    speedBoostPill.setPadding(UiTheme.dp(ctx, 14), UiTheme.dp(ctx, 7), UiTheme.dp(ctx, 14),
        UiTheme.dp(ctx, 7));
    speedBoostPill.setVisibility(View.GONE);
    ImageView fastIcon = UiTheme.icon(ctx, R.drawable.ic_speed, 16, UiTheme.ACCENT);
    LinearLayout.LayoutParams fiLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ctx, 16), UiTheme.dp(ctx, 16));
    fiLp.rightMargin = UiTheme.dp(ctx, 6);
    speedBoostPill.addView(fastIcon, fiLp);
    speedBoostPill.addView(
        UiTheme.text(ctx, "2.0× 倍速播放中", 13f, UiTheme.ACCENT, true));
    FrameLayout.LayoutParams boostLp =
        new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
    boostLp.topMargin = UiTheme.dp(ctx, 22);
    overlayContainer.addView(speedBoostPill, boostLp);

    leftBurstLabel = makeBurstBadge(ctx);
    FrameLayout.LayoutParams leftLp =
        new FrameLayout.LayoutParams(-2, -2, Gravity.START | Gravity.CENTER_VERTICAL);
    leftLp.leftMargin = UiTheme.dp(ctx, 28);
    overlayContainer.addView(leftBurstLabel, leftLp);

    rightBurstLabel = makeBurstBadge(ctx);
    FrameLayout.LayoutParams rightLp =
        new FrameLayout.LayoutParams(-2, -2, Gravity.END | Gravity.CENTER_VERTICAL);
    rightLp.rightMargin = UiTheme.dp(ctx, 28);
    overlayContainer.addView(rightBurstLabel, rightLp);

    detector = new GestureDetector(ctx, new GestureDetector.SimpleOnGestureListener() {
      @Override
      public boolean onDown(MotionEvent e) {
        return true;
      }

      @Override
      public boolean onSingleTapConfirmed(MotionEvent e) {
        if (!screen.closed)
          screen.toggleControls();
        return true;
      }

      @Override
      public boolean onDoubleTap(MotionEvent e) {
        ExoPlayer player = screen.player;
        if (screen.closed || screen.locked || player == null)
          return true;
        int w = Math.max(1, screen.playerHost.getWidth());
        boolean left = e.getX() < w / 2f;
        triggerDoubleTapSeek(left);
        return true;
      }

      @Override
      public void onLongPress(MotionEvent e) {
        ExoPlayer player = screen.player;
        if (screen.closed || screen.locked || mode != MODE_NONE || player == null)
          return;
        if (player.getPlaybackState() == ExoPlayer.STATE_ENDED)
          return;
        longPressActive = true;
        savedSpeed = player.getPlaybackParameters().speed;
        if (Math.abs(savedSpeed - 2.0f) > 0.01f)
          player.setPlaybackSpeed(2.0f);
        screen.playerHost.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
        speedBoostPill.setVisibility(View.VISIBLE);
        speedBoostPill.setAlpha(0f);
        speedBoostPill.animate().alpha(1f).setDuration(140).start();
      }
    });
    detector.setIsLongpressEnabled(true);
  }

  private static TextView makeBurstBadge(Context ctx) {
    TextView tv = UiTheme.text(ctx, "", 14f, UiTheme.TEXT_PRIMARY, true);
    tv.setBackground(UiTheme.pillBg(ctx, UiTheme.SURFACE_GLASS, UiTheme.STROKE_STRONG));
    tv.setPadding(UiTheme.dp(ctx, 14), UiTheme.dp(ctx, 8), UiTheme.dp(ctx, 14),
        UiTheme.dp(ctx, 8));
    tv.setVisibility(View.GONE);
    return tv;
  }

  private void triggerDoubleTapSeek(boolean left) {
    ExoPlayer player = screen.player;
    if (player == null || !player.isCurrentMediaItemSeekable())
      return;
    long now = SystemClock.elapsedRealtime();
    int side = left ? -1 : 1;
    long duration = Math.max(0L, player.getDuration());
    if (now - lastBurstAt > 900L || burstSide != side || burstBaseTargetMs < 0) {
      burstSide = side;
      burstAccumSeconds = 0;
      burstBaseTargetMs = player.getCurrentPosition();
    }
    lastBurstAt = now;
    burstAccumSeconds += 10;
    long deltaMs = side * 10_000L;
    burstBaseTargetMs = Math.max(0L,
        duration > 0 ? Math.min(duration - 500L, burstBaseTargetMs + deltaMs)
                     : burstBaseTargetMs + deltaMs);
    player.seekTo(burstBaseTargetMs);

    TextView target = left ? leftBurstLabel : rightBurstLabel;
    TextView other = left ? rightBurstLabel : leftBurstLabel;
    other.setVisibility(View.GONE);
    target.setText(left ? ("« -" + burstAccumSeconds + "s") : ("+" + burstAccumSeconds + "s »"));
    target.setVisibility(View.VISIBLE);
    target.setAlpha(1f);
    target.setScaleX(0.92f);
    target.setScaleY(0.92f);
    target.animate().scaleX(1f).scaleY(1f).setDuration(140).start();

    handler.removeCallbacks(hideBurstRunnable);
    handler.postDelayed(hideBurstRunnable, 850L);
  }

  private void endLongPress() {
    if (!longPressActive)
      return;
    longPressActive = false;
    ExoPlayer player = screen.player;
    if (player != null && !screen.closed)
      player.setPlaybackSpeed(savedSpeed);
    speedBoostPill.animate().alpha(0f).setDuration(140).withEndAction(
        () -> speedBoostPill.setVisibility(View.GONE)).start();
  }

  @Override
  public boolean onTouch(View surface, MotionEvent event) {
    ExoPlayer player = screen.player;
    if (screen.closed || player == null)
      return false;
    int action = event.getActionMasked();
    float x = event.getX();
    float y = event.getY();
    float dx = x - startX;
    float dy = y - startY;

    if (action == MotionEvent.ACTION_DOWN) {
      mode = MODE_NONE;
      startX = x;
      startY = y;
      startMs = player.getCurrentPosition();
      targetMs = startMs;
      volumeAccum = audio != null ? audio.getStreamVolume(AudioManager.STREAM_MUSIC) : 0f;
      brightness = screen.ui.getWindow().getAttributes().screenBrightness;
      if (brightness < 0) {
        brightness = Settings.System.getInt(
                         screen.ui.getContentResolver(), Settings.System.SCREEN_BRIGHTNESS, 128)
            / 255f;
      }
    }

    if (!screen.locked && !longPressActive && action == MotionEvent.ACTION_MOVE) {
      if (mode == MODE_NONE && Math.max(Math.abs(dx), Math.abs(dy)) > slop * 2.2f) {
        mode = Math.abs(dx) >= Math.abs(dy) ? MODE_SEEK
            : startX < surface.getWidth() / 2f ? MODE_BRIGHTNESS : MODE_VOLUME;
        MotionEvent cancel = MotionEvent.obtain(event);
        cancel.setAction(MotionEvent.ACTION_CANCEL);
        detector.onTouchEvent(cancel);
        cancel.recycle();
      }
      if (mode != MODE_NONE) {
        centerHud.setVisibility(View.VISIBLE);
        if (mode == MODE_SEEK) {
          long duration = player.getDuration();
          if (duration > 0) {
            long span = Math.min(180_000L, duration);
            long offset = Math.round(dx / Math.max(1, surface.getWidth()) * span);
            targetMs = Math.max(0L, Math.min(duration - 1L, startMs + offset));
            long deltaSec = (targetMs - startMs) / 1000L;
            String sign = deltaSec >= 0 ? "+" : "-";
            centerIcon.setImageResource(
                deltaSec >= 0 ? R.drawable.ic_forward_10 : R.drawable.ic_replay_10);
            centerText.setText(UiTheme.clockMs(targetMs) + " / " + UiTheme.clockMs(duration)
                + "  (" + sign + UiTheme.clock(Math.abs(deltaSec)) + ")");
            centerBar.setProgress((int) Math.round(targetMs * 100.0 / duration));
          }
        } else if (mode == MODE_BRIGHTNESS) {
          float change = -dy / Math.max(1, surface.getHeight());
          float next = Math.max(0.02f, Math.min(1.0f, brightness + change));
          Window window = screen.ui.getWindow();
          WindowManager.LayoutParams params = window.getAttributes();
          params.screenBrightness = next;
          window.setAttributes(params);
          centerIcon.setImageResource(R.drawable.ic_brightness);
          int pct = Math.round(next * 100);
          centerText.setText("亮度 " + pct + "%");
          centerBar.setProgress(pct);
        } else if (mode == MODE_VOLUME && audio != null) {
          float change = -dy / Math.max(1, surface.getHeight());
          int max = Math.max(1, audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC));
          float nextVol = Math.max(0f, Math.min(max, volumeAccum + change * max));
          int level = Math.round(nextVol);
          audio.setStreamVolume(AudioManager.STREAM_MUSIC, level, 0);
          centerIcon.setImageResource(R.drawable.ic_volume);
          int pct = Math.round(level * 100f / max);
          centerText.setText("音量 " + pct + "%");
          centerBar.setProgress(pct);
        }
      }
    }

    if (mode == MODE_NONE)
      detector.onTouchEvent(event);

    if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
      endLongPress();
      if (mode == MODE_SEEK && action == MotionEvent.ACTION_UP && player.isCurrentMediaItemSeekable())
        player.seekTo(targetMs);
      centerHud.setVisibility(View.GONE);
      mode = MODE_NONE;
    }
    return true;
  }

  void applySafeInsets(android.graphics.Rect safe) {
    FrameLayout.LayoutParams boostLp =
        (FrameLayout.LayoutParams) speedBoostPill.getLayoutParams();
    boostLp.topMargin = UiTheme.dp(ctx, 22) + safe.top;
    speedBoostPill.setLayoutParams(boostLp);

    FrameLayout.LayoutParams leftLp =
        (FrameLayout.LayoutParams) leftBurstLabel.getLayoutParams();
    leftLp.leftMargin = UiTheme.dp(ctx, 28) + safe.left;
    leftBurstLabel.setLayoutParams(leftLp);

    FrameLayout.LayoutParams rightLp =
        (FrameLayout.LayoutParams) rightBurstLabel.getLayoutParams();
    rightLp.rightMargin = UiTheme.dp(ctx, 28) + safe.right;
    rightBurstLabel.setLayoutParams(rightLp);
  }

  void resetInteraction() {
    handler.removeCallbacks(hideBurstRunnable);
    endLongPress();
    centerHud.setVisibility(View.GONE);
    leftBurstLabel.setVisibility(View.GONE);
    rightBurstLabel.setVisibility(View.GONE);
    burstSide = 0;
    burstAccumSeconds = 0;
    burstBaseTargetMs = -1;
    mode = MODE_NONE;
  }

  void release() {
    handler.removeCallbacksAndMessages(null);
    endLongPress();
  }
}
