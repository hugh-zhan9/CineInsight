package com.cineinsight.viewer;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.os.Build;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.DisplayCutout;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.animation.AccelerateInterpolator;
import android.view.animation.DecelerateInterpolator;
import android.view.animation.OvershootInterpolator;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.Locale;

final class UiTheme {
  static final int BG = 0xFF0A0D12;
  static final int SURFACE = 0xFF141A23;
  static final int SURFACE_ELEVATED = 0xFF1C2432;
  static final int SURFACE_GLASS = 0xD6121720;
  static final int STROKE = 0x24FFFFFF;
  static final int STROKE_STRONG = 0x3DFFFFFF;
  static final int ACCENT = 0xFF5EEAD4;
  static final int ACCENT_DARK = 0xFF061614;
  static final int ACCENT_SOFT = 0x245EEAD4;
  static final int AMBER = 0xFFFBBF24;
  static final int AMBER_SOFT = 0x26FBBF24;
  static final int DANGER = 0xFFF87171;
  static final int DANGER_SOFT = 0x24F87171;
  static final int TEXT_PRIMARY = 0xFFF3F6FA;
  static final int TEXT_SECONDARY = 0xFF9FB0C3;
  static final int TEXT_MUTED = 0xFF6B7C90;
  static final int SCRIM = 0xB805070A;
  static final int RIPPLE_LIGHT = 0x28FFFFFF;
  static final int RIPPLE_ACCENT = 0x335EEAD4;

  static int dp(Context context, int value) {
    return Math.round(value * context.getResources().getDisplayMetrics().density);
  }

  static float dpF(Context context, float value) {
    return value * context.getResources().getDisplayMetrics().density;
  }

  static Rect safeInsets(WindowInsets insets) {
    if (insets == null)
      return new Rect(0, 0, 0, 0);
    if (Build.VERSION.SDK_INT >= 30)
      return Api30.safeInsets(insets);
    Rect out = new Rect(
        insets.getSystemWindowInsetLeft(),
        insets.getSystemWindowInsetTop(),
        insets.getSystemWindowInsetRight(),
        insets.getSystemWindowInsetBottom());
    if (Build.VERSION.SDK_INT >= 28)
      Api28.expandCutout(insets, out);
    return out;
  }

  private static final class Api30 {
    static Rect safeInsets(WindowInsets insets) {
      android.graphics.Insets sys = insets.getInsets(
          WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
      return new Rect(sys.left, sys.top, sys.right, sys.bottom);
    }
  }

  private static final class Api28 {
    static void expandCutout(WindowInsets insets, Rect out) {
      DisplayCutout cutout = insets.getDisplayCutout();
      if (cutout != null) {
        out.left = Math.max(out.left, cutout.getSafeInsetLeft());
        out.top = Math.max(out.top, cutout.getSafeInsetTop());
        out.right = Math.max(out.right, cutout.getSafeInsetRight());
        out.bottom = Math.max(out.bottom, cutout.getSafeInsetBottom());
      }
    }
  }

  static GradientDrawable cardBg(Context context, int fill, int radiusDp, int strokeColor) {
    GradientDrawable shape = new GradientDrawable();
    shape.setColor(fill);
    shape.setCornerRadius(dpF(context, radiusDp));
    if (strokeColor != 0)
      shape.setStroke(Math.max(1, dp(context, 1)), strokeColor);
    return shape;
  }

  static GradientDrawable topRoundedBg(
      Context context, int fill, int radiusDp, int strokeColor) {
    float r = dpF(context, radiusDp);
    GradientDrawable shape = new GradientDrawable();
    shape.setColor(fill);
    shape.setCornerRadii(new float[] {r, r, r, r, 0f, 0f, 0f, 0f});
    if (strokeColor != 0)
      shape.setStroke(Math.max(1, dp(context, 1)), strokeColor);
    return shape;
  }

  static GradientDrawable pillBg(Context context, int fill, int strokeColor) {
    return cardBg(context, fill, 999, strokeColor);
  }

  static GradientDrawable gradient(
      GradientDrawable.Orientation orientation, int[] colors, int radiusDp) {
    GradientDrawable shape = new GradientDrawable(orientation, colors);
    if (radiusDp > 0)
      shape.setCornerRadius(radiusDp * 3f);
    return shape;
  }

  static GradientDrawable gradientDp(
      Context context, GradientDrawable.Orientation orientation, int[] colors, int radiusDp) {
    GradientDrawable shape = new GradientDrawable(orientation, colors);
    if (radiusDp > 0)
      shape.setCornerRadius(dpF(context, radiusDp));
    return shape;
  }

  static RippleDrawable ripple(
      Context context, Drawable content, int rippleColor, int radiusDp) {
    GradientDrawable mask = new GradientDrawable();
    mask.setColor(Color.WHITE);
    mask.setCornerRadius(dpF(context, radiusDp));
    return new RippleDrawable(ColorStateList.valueOf(rippleColor), content, mask);
  }

  static Drawable interactiveBg(
      Context context, int fill, int strokeColor, int radiusDp, int rippleColor) {
    return ripple(context, cardBg(context, fill, radiusDp, strokeColor), rippleColor, radiusDp);
  }

  static TextView text(
      Context context, String value, float sp, int color, boolean bold) {
    TextView tv = new TextView(context);
    tv.setText(value);
    tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
    tv.setTextColor(color);
    if (bold)
      tv.setTypeface(Typeface.DEFAULT_BOLD);
    return tv;
  }

  static LinearLayout box(Context context, boolean vertical) {
    LinearLayout layout = new LinearLayout(context);
    layout.setOrientation(vertical ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
    return layout;
  }

  static ImageView icon(Context context, int drawableRes, int sizeDp, int tint) {
    ImageView iv = new ImageView(context);
    iv.setImageResource(drawableRes);
    iv.setScaleType(ImageView.ScaleType.FIT_CENTER);
    if (tint != 0)
      iv.setColorFilter(tint);
    int px = dp(context, sizeDp);
    iv.setLayoutParams(new ViewGroup.LayoutParams(px, px));
    return iv;
  }

  static ImageButton iconButton(Context context, int drawableRes, int boxSizeDp, int iconSizeDp,
      int tint, int bgColor, int strokeColor, String desc, Runnable onClick) {
    ImageButton btn = new ImageButton(context);
    btn.setImageResource(drawableRes);
    btn.setColorFilter(tint);
    btn.setScaleType(ImageView.ScaleType.FIT_CENTER);
    int pad = Math.max(0, dp(context, (boxSizeDp - iconSizeDp) / 2));
    btn.setPadding(pad, pad, pad, pad);
    btn.setContentDescription(desc);
    btn.setBackground(interactiveBg(context, bgColor, strokeColor, 999, RIPPLE_LIGHT));
    int sizePx = dp(context, boxSizeDp);
    btn.setLayoutParams(new LinearLayout.LayoutParams(sizePx, sizePx));
    attachPressSpring(btn);
    if (onClick != null)
      btn.setOnClickListener(v -> onClick.run());
    return btn;
  }

  static LinearLayout pillButton(Context context, String label, int iconRes, int bgColor,
      int fgColor, int strokeColor, Runnable onClick) {
    LinearLayout row = box(context, false);
    row.setGravity(Gravity.CENTER);
    row.setClickable(true);
    row.setFocusable(true);
    int hPad = dp(context, 14);
    int vPad = dp(context, 9);
    row.setPadding(hPad, vPad, hPad, vPad);
    row.setBackground(interactiveBg(
        context, bgColor, strokeColor, 999, bgColor == ACCENT ? 0x33000000 : RIPPLE_LIGHT));
    if (iconRes != 0) {
      ImageView iv = icon(context, iconRes, 16, fgColor);
      LinearLayout.LayoutParams lp =
          new LinearLayout.LayoutParams(dp(context, 16), dp(context, 16));
      if (label != null && !label.isEmpty())
        lp.rightMargin = dp(context, 6);
      row.addView(iv, lp);
    }
    if (label != null && !label.isEmpty()) {
      TextView tv = text(context, label, 13.5f, fgColor, bgColor == ACCENT);
      tv.setSingleLine(true);
      tv.setEllipsize(TextUtils.TruncateAt.END);
      row.addView(tv);
    }
    attachPressSpring(row);
    if (onClick != null)
      row.setOnClickListener(v -> onClick.run());
    return row;
  }

  static void attachPressSpring(View view) {
    view.setOnTouchListener((v, event) -> {
      if (!v.isEnabled())
        return false;
      int action = event.getActionMasked();
      if (action == MotionEvent.ACTION_DOWN) {
        v.animate()
            .scaleX(0.955f)
            .scaleY(0.955f)
            .setDuration(85)
            .setInterpolator(new DecelerateInterpolator())
            .start();
      } else if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
        v.animate()
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(190)
            .setInterpolator(new OvershootInterpolator(2.2f))
            .start();
      }
      return false;
    });
  }

  static void animatePushEnter(View view) {
    view.setAlpha(0f);
    view.setTranslationY(dpF(view.getContext(), 18));
    view.animate()
        .alpha(1f)
        .translationY(0f)
        .setDuration(220)
        .setInterpolator(new DecelerateInterpolator(1.6f))
        .start();
  }

  static void animatePushExit(View view, Runnable onEnd) {
    view.animate()
        .alpha(0f)
        .translationY(dpF(view.getContext(), 16))
        .setDuration(170)
        .setInterpolator(new AccelerateInterpolator(1.3f))
        .setListener(new AnimatorListenerAdapter() {
          private boolean finished;
          public void onAnimationEnd(Animator animation) {
            if (!finished) {
              finished = true;
              if (onEnd != null)
                onEnd.run();
            }
          }
        })
        .start();
  }

  static String clock(double seconds) {
    long total = Math.max(0L, Math.round(seconds));
    long h = total / 3600;
    long m = (total % 3600) / 60;
    long s = total % 60;
    if (h > 0)
      return String.format(Locale.US, "%d:%02d:%02d", h, m, s);
    return String.format(Locale.US, "%d:%02d", m, s);
  }

  static String clockMs(long ms) {
    return clock(Math.max(0L, ms) / 1000.0);
  }

  static String formatBytes(long bytes) {
    if (bytes >= (1L << 30))
      return String.format(Locale.ROOT, "%.2f GiB", bytes / (double) (1L << 30));
    if (bytes >= (1L << 20))
      return String.format(Locale.ROOT, "%.1f MiB", bytes / (double) (1L << 20));
    if (bytes >= (1L << 10))
      return String.format(Locale.ROOT, "%.0f KiB", bytes / (double) (1L << 10));
    return bytes + " B";
  }

  static final class FlowLayout extends ViewGroup {
    private final int hGap;
    private final int vGap;

    FlowLayout(Context context, int hGapDp, int vGapDp) {
      super(context);
      this.hGap = dp(context, hGapDp);
      this.vGap = dp(context, vGapDp);
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
      int widthSize = MeasureSpec.getSize(widthMeasureSpec);
      int widthMode = MeasureSpec.getMode(widthMeasureSpec);
      int maxWidth = widthMode == MeasureSpec.UNSPECIFIED
          ? Integer.MAX_VALUE
          : Math.max(0, widthSize - getPaddingLeft() - getPaddingRight());

      int x = 0;
      int y = 0;
      int lineHeight = 0;
      int maxLineWidth = 0;

      int count = getChildCount();
      for (int i = 0; i < count; i++) {
        View child = getChildAt(i);
        if (child.getVisibility() == GONE)
          continue;
        measureChild(child, MeasureSpec.makeMeasureSpec(maxWidth, MeasureSpec.AT_MOST),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
        int cw = child.getMeasuredWidth();
        int ch = child.getMeasuredHeight();
        if (x > 0 && x + cw > maxWidth) {
          maxLineWidth = Math.max(maxLineWidth, x - hGap);
          x = 0;
          y += lineHeight + vGap;
          lineHeight = 0;
        }
        x += cw + hGap;
        lineHeight = Math.max(lineHeight, ch);
      }
      if (x > 0)
        maxLineWidth = Math.max(maxLineWidth, x - hGap);

      int totalHeight = getPaddingTop() + getPaddingBottom() + y + lineHeight;
      int measuredWidth = widthMode == MeasureSpec.EXACTLY
          ? widthSize
          : Math.min(widthSize, maxLineWidth + getPaddingLeft() + getPaddingRight());
      setMeasuredDimension(measuredWidth, resolveSize(totalHeight, heightMeasureSpec));
    }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
      int maxWidth = r - l - getPaddingLeft() - getPaddingRight();
      int x = getPaddingLeft();
      int y = getPaddingTop();
      int lineHeight = 0;
      int count = getChildCount();
      for (int i = 0; i < count; i++) {
        View child = getChildAt(i);
        if (child.getVisibility() == GONE)
          continue;
        int cw = child.getMeasuredWidth();
        int ch = child.getMeasuredHeight();
        if (x > getPaddingLeft() && x - getPaddingLeft() + cw > maxWidth) {
          x = getPaddingLeft();
          y += lineHeight + vGap;
          lineHeight = 0;
        }
        child.layout(x, y, x + cw, y + ch);
        x += cw + hGap;
        lineHeight = Math.max(lineHeight, ch);
      }
    }
  }

  static final class BottomSheetOverlay extends FrameLayout {
    final LinearLayout sheet;
    final TextView titleView;
    final LinearLayout body;
    private final Runnable onDetached;
    private Runnable onDismiss;
    private boolean dismissing;
    private boolean detachedNotified;

    BottomSheetOverlay(Context context, String title, Runnable onDetached) {
      super(context);
      this.onDetached = onDetached;
      setBackgroundColor(SCRIM);
      setClickable(true);
      setFocusable(true);
      setOnClickListener(v -> dismiss());

      sheet = box(context, true);
      sheet.setClickable(true);
      sheet.setBackground(topRoundedBg(context, SURFACE_ELEVATED, 22, STROKE_STRONG));
      sheet.setPadding(dp(context, 18), dp(context, 10), dp(context, 18), dp(context, 22));
      sheet.setElevation(dpF(context, 16));

      View handle = new View(context);
      handle.setBackground(pillBg(context, 0x44FFFFFF, 0));
      LinearLayout.LayoutParams handleLp =
          new LinearLayout.LayoutParams(dp(context, 38), dp(context, 4));
      handleLp.gravity = Gravity.CENTER_HORIZONTAL;
      handleLp.bottomMargin = dp(context, 12);
      sheet.addView(handle, handleLp);

      LinearLayout header = box(context, false);
      header.setGravity(Gravity.CENTER_VERTICAL);
      titleView = text(context, title, 18f, TEXT_PRIMARY, true);
      titleView.setSingleLine(true);
      titleView.setEllipsize(TextUtils.TruncateAt.END);
      header.addView(titleView, new LinearLayout.LayoutParams(0, -2, 1f));
      header.addView(iconButton(
          context, R.drawable.ic_close, 34, 18, TEXT_SECONDARY, 0x1AFFFFFF, 0, "关闭",
          this::dismiss));
      LinearLayout.LayoutParams headerLp = new LinearLayout.LayoutParams(-1, -2);
      headerLp.bottomMargin = dp(context, 12);
      sheet.addView(header, headerLp);

      ScrollView scroll = new ScrollView(context);
      scroll.setVerticalScrollBarEnabled(false);
      body = box(context, true);
      scroll.addView(body, new FrameLayout.LayoutParams(-1, -2));
      sheet.addView(scroll, new LinearLayout.LayoutParams(-1, -2));

      int maxW = Math.min(context.getResources().getDisplayMetrics().widthPixels, dp(context, 540));
      FrameLayout.LayoutParams sheetLp =
          new FrameLayout.LayoutParams(maxW, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
      addView(sheet, sheetLp);

      setOnApplyWindowInsetsListener((v, insets) -> {
        Rect safe = safeInsets(insets);
        sheet.setPadding(
            dp(context, 18), dp(context, 10), dp(context, 18), dp(context, 22) + safe.bottom);
        return insets;
      });

      setAlpha(0f);
      sheet.setTranslationY(dpF(context, 240));
      post(() -> {
        animate().alpha(1f).setDuration(190).start();
        sheet.animate()
            .translationY(0f)
            .setDuration(230)
            .setInterpolator(new DecelerateInterpolator(1.6f))
            .start();
      });
    }

    void setOnDismissListener(Runnable listener) {
      this.onDismiss = listener;
    }

    private void notifyClosed() {
      if (detachedNotified)
        return;
      detachedNotified = true;
      if (onDetached != null)
        onDetached.run();
      if (onDismiss != null)
        onDismiss.run();
    }

    void forceDetach() {
      dismissing = true;
      animate().cancel();
      sheet.animate().cancel();
      ViewGroup parent = (ViewGroup) getParent();
      if (parent != null)
        parent.removeView(this);
      notifyClosed();
    }

    void dismiss() {
      if (dismissing)
        return;
      dismissing = true;
      animate().alpha(0f).setDuration(170).start();
      sheet.animate()
          .translationY(Math.max(dpF(getContext(), 240), sheet.getHeight()))
          .setDuration(180)
          .setInterpolator(new AccelerateInterpolator(1.3f))
          .setListener(new AnimatorListenerAdapter() {
            private boolean done;
            public void onAnimationEnd(Animator animation) {
              if (!done) {
                done = true;
                ViewGroup parent = (ViewGroup) getParent();
                if (parent != null)
                  parent.removeView(BottomSheetOverlay.this);
                notifyClosed();
              }
            }
          })
          .start();
    }
  }
}
