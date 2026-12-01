package com.cineinsight.viewer;

import android.animation.ValueAnimator;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.view.GestureDetector;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.animation.DecelerateInterpolator;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;

final class PhotoViewerScreen implements ViewerActivity.OverlayScreen {
  private final ViewerActivity ui;
  private final LanClient api;
  private final List<JSONObject> gallery;
  private int currentIndex;
  private boolean closed;
  private boolean chromeVisible = true;

  private final FrameLayout root;
  private final ZoomPhotoView photoView;
  private final ProgressBar loadingBar;
  private final LinearLayout topBar;
  private final LinearLayout bottomBar;
  private final TextView pageBadge;
  private final TextView titleView;
  private final TextView statusView;
  private final ImageButton favButton;

  PhotoViewerScreen(
      ViewerActivity ui, LanClient api, List<JSONObject> gallery, int initialIndex) {
    this.ui = ui;
    this.api = api;
    this.gallery = gallery != null && !gallery.isEmpty() ? gallery : new ArrayList<>();
    this.currentIndex =
        Math.max(0, Math.min(this.gallery.size() - 1, initialIndex));

    root = new FrameLayout(ui);
    root.setBackgroundColor(0xFF05070A);
    root.setClickable(true);

    photoView = new ZoomPhotoView();
    root.addView(photoView, new FrameLayout.LayoutParams(-1, -1));

    loadingBar = new ProgressBar(ui, null, android.R.attr.progressBarStyleHorizontal);
    loadingBar.setIndeterminate(true);
    loadingBar.setIndeterminateTintList(ColorStateList.valueOf(UiTheme.ACCENT));
    loadingBar.setVisibility(View.GONE);
    root.addView(loadingBar, new FrameLayout.LayoutParams(-1, UiTheme.dp(ui, 3), Gravity.TOP));

    topBar = UiTheme.box(ui, false);
    topBar.setGravity(Gravity.CENTER_VERTICAL);
    topBar.setBackground(UiTheme.gradient(GradientDrawable.Orientation.TOP_BOTTOM,
        new int[] {0xCC05070A, 0x6605070A, 0x0005070A}, 0));
    topBar.setPadding(
        UiTheme.dp(ui, 14), UiTheme.dp(ui, 14), UiTheme.dp(ui, 14), UiTheme.dp(ui, 20));

    topBar.addView(UiTheme.iconButton(ui, R.drawable.ic_back, 40, 22, UiTheme.TEXT_PRIMARY,
        0x55141A23, UiTheme.STROKE, "返回", () -> ui.popOverlay(false)));

    View spacer = new View(ui);
    topBar.addView(spacer, new LinearLayout.LayoutParams(0, 1, 1f));

    pageBadge = UiTheme.text(ui, "", 13f, UiTheme.TEXT_PRIMARY, true);
    pageBadge.setBackground(UiTheme.pillBg(ui, 0x66141A23, UiTheme.STROKE));
    pageBadge.setPadding(
        UiTheme.dp(ui, 12), UiTheme.dp(ui, 6), UiTheme.dp(ui, 12), UiTheme.dp(ui, 6));
    LinearLayout.LayoutParams badgeLp = new LinearLayout.LayoutParams(-2, -2);
    badgeLp.rightMargin = UiTheme.dp(ui, 10);
    topBar.addView(pageBadge, badgeLp);

    favButton = UiTheme.iconButton(ui, R.drawable.ic_star_outline, 40, 20, UiTheme.TEXT_PRIMARY,
        0x55141A23, UiTheme.STROKE, "收藏", this::toggleFavorite);
    topBar.addView(favButton);
    root.addView(topBar, new FrameLayout.LayoutParams(-1, -2, Gravity.TOP));

    bottomBar = UiTheme.box(ui, true);
    bottomBar.setBackground(UiTheme.gradient(GradientDrawable.Orientation.BOTTOM_TOP,
        new int[] {0xD805070A, 0x7005070A, 0x0005070A}, 0));
    bottomBar.setPadding(
        UiTheme.dp(ui, 18), UiTheme.dp(ui, 24), UiTheme.dp(ui, 18), UiTheme.dp(ui, 18));

    titleView = UiTheme.text(ui, "", 17f, UiTheme.TEXT_PRIMARY, true);
    titleView.setMaxLines(2);
    titleView.setEllipsize(TextUtils.TruncateAt.END);
    bottomBar.addView(titleView);

    statusView = UiTheme.text(ui, "", 12.5f, UiTheme.TEXT_SECONDARY, false);
    statusView.setPadding(0, UiTheme.dp(ui, 4), 0, 0);
    bottomBar.addView(statusView);

    root.addView(bottomBar, new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM));

    root.setOnApplyWindowInsetsListener((v, insets) -> {
      android.graphics.Rect safe = UiTheme.safeInsets(insets);
      topBar.setPadding(
          UiTheme.dp(ui, 14) + safe.left,
          UiTheme.dp(ui, 14) + safe.top,
          UiTheme.dp(ui, 14) + safe.right,
          UiTheme.dp(ui, 20));
      bottomBar.setPadding(
          UiTheme.dp(ui, 18) + safe.left,
          UiTheme.dp(ui, 24),
          UiTheme.dp(ui, 18) + safe.right,
          UiTheme.dp(ui, 18) + safe.bottom);
      return insets;
    });

    bindCurrentPhoto();
  }

  private JSONObject currentCard() {
    return gallery.isEmpty() ? new JSONObject() : gallery.get(currentIndex);
  }

  private void bindCurrentPhoto() {
    if (gallery.isEmpty())
      return;
    JSONObject card = currentCard();
    photoView.resetTransform();
    titleView.setText(card.optString("title"));
    if (gallery.size() > 1) {
      pageBadge.setVisibility(View.VISIBLE);
      pageBadge.setText((currentIndex + 1) + " / " + gallery.size());
    } else {
      pageBadge.setVisibility(View.GONE);
    }
    updateFavIcon(card.optBoolean("favorite"));
    statusView.setText("正在加载高清原图…");
    loadingBar.setVisibility(View.VISIBLE);

    String fullPath = api.asset(card, false);
    String thumbPath = api.asset(card, true);
    ui.images.bindFull(photoView, fullPath, thumbPath, new ImageStore.FullCallback() {
      @Override
      public void onLoaded(Bitmap bitmap, boolean fromCache) {
        if (closed)
          return;
        loadingBar.setVisibility(View.GONE);
        statusView.setText("图片已加载 · " + bitmap.getWidth() + " × " + bitmap.getHeight()
            + " · 双指缩放，双击放大");
      }

      @Override
      public void onError(String reason) {
        if (closed)
          return;
        loadingBar.setVisibility(View.GONE);
        statusView.setText("无法打开高清图：" + reason);
      }
    });
    prefetchNeighbors();
  }

  private void prefetchNeighbors() {
    if (gallery.size() <= 1)
      return;
    List<String> neighbors = new ArrayList<>();
    for (int offset : new int[] {1, -1, 2, -2}) {
      int idx = currentIndex + offset;
      if (idx >= 0 && idx < gallery.size())
        neighbors.add(api.asset(gallery.get(idx), false));
    }
    ui.images.prefetchFull(neighbors);
  }

  private void updateFavIcon(boolean favorite) {
    favButton.setImageResource(favorite ? R.drawable.ic_star_filled : R.drawable.ic_star_outline);
    favButton.setColorFilter(favorite ? UiTheme.AMBER : UiTheme.TEXT_PRIMARY);
    favButton.setContentDescription(favorite ? "★ 已收藏" : "☆ 收藏");
  }

  private void toggleFavorite() {
    JSONObject card = currentCard();
    boolean next = !card.optBoolean("favorite");
    favButton.setEnabled(false);
    String endpoint =
        LanClient.API + "item/" + card.optString("kind") + "/" + card.optLong("id") + "/favorite";
    ui.writes.execute(() -> {
      try {
        api.json(endpoint, new JSONObject().put("favorite", next));
        ui.runOnUiThread(() -> {
          if (closed)
            return;
          try {
            card.put("favorite", next);
          } catch (Exception ignored) {
          }
          updateFavIcon(currentCard().optBoolean("favorite"));
          favButton.setEnabled(true);
          ui.refreshVisibleCards();
        });
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (!closed) {
            favButton.setEnabled(true);
            ui.toast("收藏未保存");
          }
        });
      }
    });
  }

  private void toggleChrome() {
    chromeVisible = !chromeVisible;
    float target = chromeVisible ? 1f : 0f;
    topBar.animate().cancel();
    bottomBar.animate().cancel();
    topBar.setVisibility(View.VISIBLE);
    bottomBar.setVisibility(View.VISIBLE);
    topBar.animate().alpha(target).setDuration(180).withEndAction(() -> {
      if (!chromeVisible)
        topBar.setVisibility(View.GONE);
    }).start();
    bottomBar.animate().alpha(target).setDuration(180).withEndAction(() -> {
      if (!chromeVisible)
        bottomBar.setVisibility(View.GONE);
    }).start();
  }

  private void switchBy(int delta) {
    int next = currentIndex + delta;
    if (next < 0 || next >= gallery.size()) {
      photoView.animate().translationX(0f).setDuration(180)
          .setInterpolator(new DecelerateInterpolator()).start();
      return;
    }
    int width = Math.max(1, root.getWidth());
    photoView.animate()
        .translationX(delta > 0 ? -width : width)
        .alpha(0.3f)
        .setDuration(140)
        .withEndAction(() -> {
          if (closed)
            return;
          currentIndex = next;
          photoView.setTranslationX(delta > 0 ? width * 0.45f : -width * 0.45f);
          photoView.setAlpha(0f);
          bindCurrentPhoto();
          photoView.animate()
              .translationX(0f)
              .alpha(1f)
              .setDuration(200)
              .setInterpolator(new DecelerateInterpolator(1.5f))
              .start();
        })
        .start();
  }

  @Override
  public View root() {
    return root;
  }

  @Override
  public boolean onBackPressed() {
    return false;
  }

  @Override
  public void onPause() {}

  @Override
  public void onResume() {}

  @Override
  public void onConfigurationChanged(Configuration config) {}

  @Override
  public void onDestroy() {
    closed = true;
    photoView.cancelAnimations();
  }

  private final class ZoomPhotoView extends ImageView {
    private final ScaleGestureDetector scaleDetector;
    private final GestureDetector gestures;
    private final int touchSlop;
    private float scale = 1f, dx = 0f, dy = 0f;
    private float downRawX, downRawY;
    private boolean swipingPager = false;
    private ValueAnimator zoomAnim;

    ZoomPhotoView() {
      super(ui);
      touchSlop = ViewConfiguration.get(ui).getScaledTouchSlop();
      setScaleType(ScaleType.FIT_CENTER);
      scaleDetector = new ScaleGestureDetector(
          ui, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override
            public boolean onScale(ScaleGestureDetector detector) {
              cancelAnimations();
              float oldScale = scale;
              float nextScale = Math.max(1f, Math.min(5f, oldScale * detector.getScaleFactor()));
              if (nextScale != oldScale) {
                float ratio = nextScale / oldScale;
                float cx = detector.getFocusX() - getWidth() / 2f;
                float cy = detector.getFocusY() - getHeight() / 2f;
                dx = cx - (cx - dx) * ratio;
                dy = cy - (cy - dy) * ratio;
                scale = nextScale;
                bound();
              }
              return true;
            }
          });

      gestures = new GestureDetector(ui, new GestureDetector.SimpleOnGestureListener() {
        @Override
        public boolean onDown(MotionEvent e) {
          return true;
        }

        @Override
        public boolean onSingleTapConfirmed(MotionEvent e) {
          toggleChrome();
          return true;
        }

        @Override
        public boolean onDoubleTap(MotionEvent e) {
          float target = scale > 1.25f ? 1f : 2.5f;
          animateZoomTo(target, e.getX(), e.getY());
          return true;
        }

        @Override
        public boolean onScroll(
            MotionEvent e1, MotionEvent e2, float distanceX, float distanceY) {
          if (scale > 1.03f) {
            dx -= distanceX;
            dy -= distanceY;
            bound();
            return true;
          }
          return false;
        }

        @Override
        public boolean onFling(
            MotionEvent e1, MotionEvent e2, float velocityX, float velocityY) {
          if (scale <= 1.03f && gallery.size() > 1 && Math.abs(velocityX) > Math.abs(velocityY)
              && Math.abs(velocityX) > 950f) {
            swipingPager = false;
            switchBy(velocityX < 0 ? 1 : -1);
            return true;
          }
          return false;
        }
      });
    }

    void resetTransform() {
      cancelAnimations();
      scale = 1f;
      dx = 0f;
      dy = 0f;
      swipingPager = false;
      invalidate();
    }

    void cancelAnimations() {
      if (zoomAnim != null) {
        zoomAnim.cancel();
        zoomAnim = null;
      }
    }

    private void animateZoomTo(float targetScale, float focusX, float focusY) {
      cancelAnimations();
      float startScale = scale;
      float startDx = dx;
      float startDy = dy;
      float endDx = 0f;
      float endDy = 0f;
      if (targetScale > 1f) {
        float ratio = targetScale / startScale;
        float cx = focusX - getWidth() / 2f;
        float cy = focusY - getHeight() / 2f;
        endDx = cx - (cx - startDx) * ratio;
        endDy = cy - (cy - startDy) * ratio;
      }
      float maxX = getWidth() * (targetScale - 1f) / 2f;
      float maxY = getHeight() * (targetScale - 1f) / 2f;
      endDx = Math.max(-maxX, Math.min(endDx, maxX));
      endDy = Math.max(-maxY, Math.min(endDy, maxY));

      final float fEndDx = endDx;
      final float fEndDy = endDy;
      zoomAnim = ValueAnimator.ofFloat(0f, 1f);
      zoomAnim.setDuration(220);
      zoomAnim.setInterpolator(new DecelerateInterpolator(1.5f));
      zoomAnim.addUpdateListener(anim -> {
        float t = (Float) anim.getAnimatedValue();
        scale = startScale + (targetScale - startScale) * t;
        dx = startDx + (fEndDx - startDx) * t;
        dy = startDy + (fEndDy - startDy) * t;
        bound();
      });
      zoomAnim.start();
    }

    private void bound() {
      float maxX = Math.max(0f, getWidth() * (scale - 1f) / 2f);
      float maxY = Math.max(0f, getHeight() * (scale - 1f) / 2f);
      dx = Math.max(-maxX, Math.min(dx, maxX));
      dy = Math.max(-maxY, Math.min(dy, maxY));
      invalidate();
    }

    @Override
    protected void onDraw(Canvas canvas) {
      int save = canvas.save();
      canvas.translate(dx, dy);
      canvas.scale(scale, scale, getWidth() / 2f, getHeight() / 2f);
      super.onDraw(canvas);
      canvas.restoreToCount(save);
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
      scaleDetector.onTouchEvent(event);
      int action = event.getActionMasked();
      if (action == MotionEvent.ACTION_DOWN) {
        downRawX = event.getRawX();
        downRawY = event.getRawY();
        swipingPager = false;
      } else if (action == MotionEvent.ACTION_MOVE && event.getPointerCount() == 1
          && scale <= 1.03f && gallery.size() > 1 && !scaleDetector.isInProgress()) {
        float rawDx = event.getRawX() - downRawX;
        float rawDy = event.getRawY() - downRawY;
        if (!swipingPager && Math.abs(rawDx) > touchSlop && Math.abs(rawDx) > Math.abs(rawDy) * 1.1f) {
          swipingPager = true;
          MotionEvent cancel = MotionEvent.obtain(event);
          cancel.setAction(MotionEvent.ACTION_CANCEL);
          gestures.onTouchEvent(cancel);
          cancel.recycle();
        }
        if (swipingPager) {
          boolean atEdge = (currentIndex == 0 && rawDx > 0)
              || (currentIndex == gallery.size() - 1 && rawDx < 0);
          setTranslationX(atEdge ? rawDx * 0.35f : rawDx);
          return true;
        }
      }
      boolean handled = !swipingPager && gestures.onTouchEvent(event);
      if ((action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL)
          && swipingPager) {
        swipingPager = false;
        float tx = getTranslationX();
        float threshold = Math.max(1f, getWidth()) * 0.22f;
        if (action == MotionEvent.ACTION_UP && Math.abs(tx) > threshold)
          switchBy(tx < 0 ? 1 : -1);
        else
          animate().translationX(0f).setDuration(180)
              .setInterpolator(new DecelerateInterpolator()).start();
        return true;
      }
      return handled || super.onTouchEvent(event);
    }
  }
}
