package com.cineinsight.viewer;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.MotionEvent;
import android.view.View;

final class CinemaSeekBar extends View {
  interface Listener {
    void onScrubStart(long positionMs);
    void onScrubMove(long positionMs, float xPx);
    void onScrubEnd(long positionMs, boolean committed);
  }

  private final Paint trackPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
  private final Paint diskPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
  private final Paint memPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
  private final Paint playedPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
  private final Paint glowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
  private final Paint thumbPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

  private long durationMs;
  private long positionMs;
  private long bufferedMs;
  private long diskCachedMs;
  private boolean dragging;
  private long dragPositionMs;
  private Listener listener;

  CinemaSeekBar(Context context) {
    super(context);
    trackPaint.setColor(0x38FFFFFF);
    trackPaint.setStyle(Paint.Style.FILL);
    diskPaint.setColor(0x5A5EEAD4);
    diskPaint.setStyle(Paint.Style.FILL);
    memPaint.setColor(0xB399F6E4);
    memPaint.setStyle(Paint.Style.FILL);
    playedPaint.setColor(UiTheme.ACCENT);
    playedPaint.setStyle(Paint.Style.FILL);
    glowPaint.setColor(0x485EEAD4);
    glowPaint.setStyle(Paint.Style.FILL);
    thumbPaint.setColor(0xFFFFFFFF);
    thumbPaint.setStyle(Paint.Style.FILL);
    setClickable(true);
  }

  void setListener(Listener listener) {
    this.listener = listener;
  }

  void setValues(long durationMs, long positionMs, long bufferedMs, long diskCachedMs) {
    this.durationMs = Math.max(0L, durationMs);
    if (!dragging)
      this.positionMs = Math.max(0L, Math.min(this.durationMs, positionMs));
    this.bufferedMs = Math.max(0L, Math.min(this.durationMs, bufferedMs));
    this.diskCachedMs = Math.max(0L, Math.min(this.durationMs, diskCachedMs));
    invalidate();
  }

  private float trackLeft() {
    return getPaddingLeft() + UiTheme.dpF(getContext(), 10);
  }

  private float trackRight() {
    return Math.max(trackLeft() + 1f, getWidth() - getPaddingRight() - UiTheme.dpF(getContext(), 10));
  }

  private float ratio(long value) {
    if (durationMs <= 0)
      return 0f;
    return Math.max(0f, Math.min(1f, value / (float) durationMs));
  }

  @Override
  protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
    int desiredH = UiTheme.dp(getContext(), 34);
    setMeasuredDimension(
        resolveSize(UiTheme.dp(getContext(), 200), widthMeasureSpec),
        resolveSize(desiredH, heightMeasureSpec));
  }

  @Override
  protected void onDraw(Canvas canvas) {
    super.onDraw(canvas);
    float left = trackLeft();
    float right = trackRight();
    float width = right - left;
    float cy = getHeight() / 2f;
    float barH = UiTheme.dpF(getContext(), dragging ? 5f : 3.2f);
    float halfH = barH / 2f;
    float radius = halfH;

    canvas.drawRoundRect(left, cy - halfH, right, cy + halfH, radius, radius, trackPaint);

    if (durationMs > 0) {
      long shownPos = dragging ? dragPositionMs : positionMs;
      float posX = left + width * ratio(shownPos);
      float memX = left + width * ratio(Math.max(shownPos, bufferedMs));
      float diskX = left + width * ratio(Math.max(Math.max(shownPos, bufferedMs), diskCachedMs));

      if (diskX > left)
        canvas.drawRoundRect(left, cy - halfH, diskX, cy + halfH, radius, radius, diskPaint);
      if (memX > left)
        canvas.drawRoundRect(left, cy - halfH, memX, cy + halfH, radius, radius, memPaint);
      if (posX > left)
        canvas.drawRoundRect(left, cy - halfH, posX, cy + halfH, radius, radius, playedPaint);

      float thumbR = UiTheme.dpF(getContext(), dragging ? 8.5f : 6f);
      if (dragging)
        canvas.drawCircle(posX, cy, thumbR + UiTheme.dpF(getContext(), 6f), glowPaint);
      else
        canvas.drawCircle(posX, cy, thumbR + UiTheme.dpF(getContext(), 3f), glowPaint);
      canvas.drawCircle(posX, cy, thumbR, thumbPaint);
    }
  }

  @Override
  public boolean onTouchEvent(MotionEvent event) {
    if (!isEnabled() || durationMs <= 0)
      return false;
    float left = trackLeft();
    float right = trackRight();
    float span = Math.max(1f, right - left);
    float clampedX = Math.max(left, Math.min(right, event.getX()));
    long pos = Math.round(((clampedX - left) / span) * durationMs);
    switch (event.getActionMasked()) {
      case MotionEvent.ACTION_DOWN:
        if (getParent() != null)
          getParent().requestDisallowInterceptTouchEvent(true);
        dragging = true;
        dragPositionMs = pos;
        invalidate();
        if (listener != null) {
          listener.onScrubStart(dragPositionMs);
          listener.onScrubMove(dragPositionMs, clampedX);
        }
        return true;
      case MotionEvent.ACTION_MOVE:
        dragPositionMs = pos;
        invalidate();
        if (listener != null)
          listener.onScrubMove(dragPositionMs, clampedX);
        return true;
      case MotionEvent.ACTION_UP:
        dragging = false;
        positionMs = pos;
        invalidate();
        if (getParent() != null)
          getParent().requestDisallowInterceptTouchEvent(false);
        if (listener != null)
          listener.onScrubEnd(pos, true);
        return true;
      case MotionEvent.ACTION_CANCEL:
        dragging = false;
        invalidate();
        if (getParent() != null)
          getParent().requestDisallowInterceptTouchEvent(false);
        if (listener != null)
          listener.onScrubEnd(positionMs, false);
        return true;
      default:
        return super.onTouchEvent(event);
    }
  }
}
