package com.cineinsight.viewer;

import android.content.pm.ActivityInfo;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.text.TextUtils;
import android.util.Log;
import android.view.Gravity;
import android.view.TextureView;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.TrackSelectionOverride;
import androidx.media3.common.TrackSelectionParameters;
import androidx.media3.common.Tracks;
import androidx.media3.common.VideoSize;
import androidx.media3.common.text.Cue;
import androidx.media3.common.text.CueGroup;
import androidx.media3.exoplayer.DecoderCounters;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.ui.AspectRatioFrameLayout;
import androidx.media3.ui.PlayerView;
import androidx.media3.ui.SubtitleView;
import java.util.Collections;
import java.util.Locale;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONException;
import org.json.JSONObject;

final class CinePlayerScreen implements ViewerActivity.OverlayScreen {
  private static final long CONTROLS_HIDE_DELAY_MS = 3500L;

  final ViewerActivity ui;
  final LanClient api;
  final JSONObject card;
  final boolean preview;
  final long requestedStart;
  final String expectedVersion;
  private final Runnable onProgressUpdated;

  final Handler timer = new Handler(Looper.getMainLooper());
  final long opened = SystemClock.elapsedRealtime();

  boolean closed;
  boolean foreground = true;
  boolean fullscreen;
  boolean locked;
  private boolean firstFrame;
  private boolean played;
  private boolean sidecarSelected;
  private boolean resumeOnReturn;
  private boolean controlsVisible = true;
  private boolean scrubbing;

  private int orientationMode;
  private int videoWidth;
  private int videoHeight;
  private int quarterTurns;
  private int resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT;
  private int lastSent = -1;
  private int stalls;
  private int savedOrientation;
  private int savedFlags;
  private int savedCutoutMode;
  private final float initialBrightness;

  private long bufferStart;
  private long bufferingMs;
  private long lastMetric;
  private long lastNetworkTime;
  private long lastNetworkBytes;
  private double lastMeasuredMbps;
  private volatile long seekStart;
  private volatile long seekTarget;
  private String pausedText;
  private PlayerMedia prewarmed;

  final LinearLayout root;
  final FrameLayout playerHost;
  private GesturePlayerView view;
  private SubtitleView subtitles;
  private PlaybackGestures gestures;

  private LinearLayout controlsLayer;
  private LinearLayout topBar;
  private LinearLayout bottomBar;
  private TextView topTitleView;
  private TextView topMetaView;
  private ImageButton lockBtn;
  private ImageButton unlockBtn;
  private ImageButton playPauseBtn;
  private ImageButton fullscreenBtn;
  private TextView speedBtn;
  private TextView posLabel;
  private TextView durLabel;
  private TextView scrubTooltip;
  private CinemaSeekBar seekBar;

  private LinearLayout loadingPill;
  private TextView loadingTitle;
  private TextView loadingMeta;
  private LinearLayout skipPrimingBtn;
  private LinearLayout recoveryCard;
  private TextView recoveryText;
  private LinearLayout recoveryBtn;
  private TextView recoveryBtnLabel;

  private ScrollView inlinePanel;
  private TextView inlineStatusBadge;
  private TextView inlineSpeedVal;
  private TextView inlineBufferVal;
  private TextView inlineCacheVal;
  private ImageView inlineFavIcon;
  private TextView inlineFavText;

  PlayerMedia media;
  ExoPlayer player;
  private LanLoadControl loadControl;

  private final Runnable autoHideRunnable = () -> {
    if (!closed && controlsVisible && !scrubbing && player != null && player.isPlaying())
      setControlsVisible(false);
  };

  private final Runnable hideUnlockRunnable = () -> {
    if (!closed && locked && unlockBtn.getVisibility() == View.VISIBLE)
      unlockBtn.animate().alpha(0f).setDuration(180)
          .withEndAction(() -> unlockBtn.setVisibility(View.GONE)).start();
  };

  CinePlayerScreen(ViewerActivity ui, LanClient api, JSONObject card, boolean preview,
      long requestedStart, String expectedVersion, PlayerMedia prewarmed,
      Runnable onProgressUpdated) {
    this.ui = ui;
    this.api = api;
    this.card = card;
    this.preview = preview;
    this.requestedStart = requestedStart;
    this.expectedVersion = expectedVersion == null ? "" : expectedVersion;
    this.prewarmed = prewarmed;
    this.onProgressUpdated = onProgressUpdated;
    this.foreground = ui.resumed;
    this.initialBrightness = ui.getWindow().getAttributes().screenBrightness;

    root = UiTheme.box(ui, true);
    root.setBackgroundColor(UiTheme.BG);
    root.setClickable(true);

    playerHost = new FrameLayout(ui);
    playerHost.setBackgroundColor(Color.BLACK);
    root.addView(playerHost, new LinearLayout.LayoutParams(-1, inlineHeight()));

    buildPlayerSurface();
    buildControlsOverlay();
    buildCenterOverlays();
    buildInlinePanel();

    startMediaLoad();
  }

  private void buildPlayerSurface() {
    view = (GesturePlayerView) ui.getLayoutInflater().inflate(
        R.layout.viewer_player, playerHost, false);
    view.setBackgroundColor(Color.BLACK);
    view.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_FIT);

    subtitles = view.getSubtitleView();
    if (subtitles != null) {
      ViewGroup content = (ViewGroup) subtitles.getParent();
      if (content != null) {
        content.removeView(subtitles);
        view.addView(subtitles, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        content.addOnLayoutChangeListener((part, left, top, right, bottom, oldLeft, oldTop,
                                              oldRight, oldBottom) -> {
          int width = right - left, height = bottom - top;
          if (width > 0 && height > 0
              && (width != oldRight - oldLeft || height != oldBottom - oldTop))
            subtitles.setLayoutParams(new FrameLayout.LayoutParams(width, height, Gravity.CENTER));
        });
      }
      subtitles.setPadding(0, 0, 0, UiTheme.dp(ui, 82));
    }

    playerHost.addView(view, new FrameLayout.LayoutParams(-1, -1));

    gestures = new PlaybackGestures(this, playerHost);
    view.gestures = gestures;
    if (view.getVideoSurfaceView() instanceof TextureView) {
      TextureView texture = (TextureView) view.getVideoSurfaceView();
      texture.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> transformPicture());
    }
  }

  private void buildCenterOverlays() {
    loadingPill = UiTheme.box(ui, true);
    loadingPill.setGravity(Gravity.CENTER_HORIZONTAL);
    loadingPill.setBackground(
        UiTheme.cardBg(ui, UiTheme.SURFACE_GLASS, 18, UiTheme.STROKE_STRONG));
    loadingPill.setPadding(
        UiTheme.dp(ui, 20), UiTheme.dp(ui, 16), UiTheme.dp(ui, 20), UiTheme.dp(ui, 16));

    LinearLayout spinRow = UiTheme.box(ui, false);
    spinRow.setGravity(Gravity.CENTER_VERTICAL);
    ProgressBar spinner = new ProgressBar(ui);
    spinner.setIndeterminateTintList(ColorStateList.valueOf(UiTheme.ACCENT));
    LinearLayout.LayoutParams spLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 22), UiTheme.dp(ui, 22));
    spLp.rightMargin = UiTheme.dp(ui, 10);
    spinRow.addView(spinner, spLp);

    loadingTitle = UiTheme.text(ui, "正在连接原片…", 14.5f, UiTheme.TEXT_PRIMARY, true);
    spinRow.addView(loadingTitle);
    loadingPill.addView(spinRow);

    loadingMeta = UiTheme.text(ui, "", 12f, UiTheme.TEXT_SECONDARY, false);
    loadingMeta.setPadding(0, UiTheme.dp(ui, 6), 0, 0);
    loadingMeta.setVisibility(View.GONE);
    loadingPill.addView(loadingMeta);

    skipPrimingBtn = UiTheme.pillButton(ui, "立即播放", R.drawable.ic_play, UiTheme.ACCENT,
        UiTheme.ACCENT_DARK, 0, () -> {
          if (loadControl != null)
            loadControl.startNow();
          skipPrimingBtn.setVisibility(View.GONE);
        });
    skipPrimingBtn.setVisibility(View.GONE);
    LinearLayout.LayoutParams skLp = new LinearLayout.LayoutParams(-2, -2);
    skLp.topMargin = UiTheme.dp(ui, 10);
    loadingPill.addView(skipPrimingBtn, skLp);

    playerHost.addView(loadingPill, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

    recoveryCard = UiTheme.box(ui, true);
    recoveryCard.setGravity(Gravity.CENTER_HORIZONTAL);
    recoveryCard.setBackground(
        UiTheme.cardBg(ui, UiTheme.SURFACE_GLASS, 18, UiTheme.STROKE_STRONG));
    recoveryCard.setPadding(
        UiTheme.dp(ui, 20), UiTheme.dp(ui, 16), UiTheme.dp(ui, 20), UiTheme.dp(ui, 16));
    recoveryCard.setVisibility(View.GONE);

    recoveryText = UiTheme.text(ui, "", 14f, UiTheme.TEXT_PRIMARY, false);
    recoveryText.setGravity(Gravity.CENTER);
    LinearLayout.LayoutParams rtLp = new LinearLayout.LayoutParams(-2, -2);
    rtLp.bottomMargin = UiTheme.dp(ui, 12);
    recoveryCard.addView(recoveryText, rtLp);

    recoveryBtn = UiTheme.pillButton(ui, "重试播放", R.drawable.ic_refresh, UiTheme.ACCENT,
        UiTheme.ACCENT_DARK, 0, this::handleRecoveryClick);
    recoveryBtnLabel = (TextView) recoveryBtn.getChildAt(1);
    recoveryCard.addView(recoveryBtn);
    playerHost.addView(recoveryCard, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

    unlockBtn = UiTheme.iconButton(ui, R.drawable.ic_unlock, 46, 22, UiTheme.TEXT_PRIMARY,
        UiTheme.SURFACE_GLASS, UiTheme.STROKE_STRONG, "解锁屏幕", () -> setLocked(false));
    unlockBtn.setVisibility(View.GONE);
    FrameLayout.LayoutParams ulLp =
        new FrameLayout.LayoutParams(-2, -2, Gravity.START | Gravity.CENTER_VERTICAL);
    ulLp.leftMargin = UiTheme.dp(ui, 18);
    playerHost.addView(unlockBtn, ulLp);
  }

  private void buildControlsOverlay() {
    controlsLayer = UiTheme.box(ui, true);

    topBar = UiTheme.box(ui, false);
    topBar.setClickable(true);
    topBar.setGravity(Gravity.CENTER_VERTICAL);
    topBar.setBackground(UiTheme.gradient(GradientDrawable.Orientation.TOP_BOTTOM,
        new int[] {0xD805070A, 0x7005070A, 0x0005070A}, 0));
    topBar.setPadding(
        UiTheme.dp(ui, 10), UiTheme.dp(ui, 10), UiTheme.dp(ui, 10), UiTheme.dp(ui, 16));

    topBar.addView(UiTheme.iconButton(ui, R.drawable.ic_back, 38, 20, UiTheme.TEXT_PRIMARY,
        0x33000000, 0, "返回", this::handleBack));

    LinearLayout titleCol = UiTheme.box(ui, true);
    titleCol.setPadding(UiTheme.dp(ui, 8), 0, UiTheme.dp(ui, 8), 0);
    topTitleView = UiTheme.text(ui, card.optString("title"), 15f, UiTheme.TEXT_PRIMARY, true);
    topTitleView.setSingleLine(true);
    topTitleView.setEllipsize(TextUtils.TruncateAt.END);
    titleCol.addView(topTitleView);

    topMetaView = UiTheme.text(ui, preview ? "探索预览 · 15 秒" : "正在连接原片…", 11.5f,
        UiTheme.TEXT_SECONDARY, false);
    topMetaView.setSingleLine(true);
    topMetaView.setEllipsize(TextUtils.TruncateAt.END);
    titleCol.addView(topMetaView);
    topBar.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));

    ImageButton rotateBtn = UiTheme.iconButton(ui, R.drawable.ic_rotate_left, 38, 20,
        UiTheme.TEXT_PRIMARY, 0x33000000, 0, "画面向左旋转 90°", () -> {
          quarterTurns = (quarterTurns + 1) % 4;
          layoutPlayer();
          metric("picture_rotation degrees=" + ((360 - quarterTurns * 90) % 360));
          resetHideTimer();
        });
    topBar.addView(rotateBtn);

    ImageButton aspectBtn = UiTheme.iconButton(ui, R.drawable.ic_aspect, 38, 20,
        UiTheme.TEXT_PRIMARY, 0x33000000, 0, "切换画幅", this::cycleAspectRatio);
    topBar.addView(aspectBtn);

    ImageButton orientBtn = UiTheme.iconButton(ui, R.drawable.ic_screen_rotation, 38, 20,
        UiTheme.TEXT_PRIMARY, 0x33000000, 0, "屏幕方向", this::showOrientationSheet);
    topBar.addView(orientBtn);

    lockBtn = UiTheme.iconButton(ui, R.drawable.ic_lock, 38, 19, UiTheme.TEXT_PRIMARY,
        0x33000000, 0, "锁定屏幕防误触", () -> setLocked(true));
    topBar.addView(lockBtn);

    controlsLayer.addView(topBar, new LinearLayout.LayoutParams(-1, -2));

    View centerSpacer = new View(ui);
    controlsLayer.addView(centerSpacer, new LinearLayout.LayoutParams(-1, 0, 1f));

    bottomBar = UiTheme.box(ui, true);
    bottomBar.setClickable(true);
    bottomBar.setBackground(UiTheme.gradient(GradientDrawable.Orientation.BOTTOM_TOP,
        new int[] {0xE005070A, 0x8005070A, 0x0005070A}, 0));
    bottomBar.setPadding(
        UiTheme.dp(ui, 12), UiTheme.dp(ui, 14), UiTheme.dp(ui, 12), UiTheme.dp(ui, 10));

    FrameLayout tooltipRow = new FrameLayout(ui);
    scrubTooltip = UiTheme.text(ui, "0:00", 12.5f, UiTheme.ACCENT_DARK, true);
    scrubTooltip.setBackground(UiTheme.pillBg(ui, UiTheme.ACCENT, 0));
    scrubTooltip.setPadding(
        UiTheme.dp(ui, 10), UiTheme.dp(ui, 4), UiTheme.dp(ui, 10), UiTheme.dp(ui, 4));
    scrubTooltip.setVisibility(View.INVISIBLE);
    tooltipRow.addView(scrubTooltip, new FrameLayout.LayoutParams(-2, -2));
    bottomBar.addView(tooltipRow, new LinearLayout.LayoutParams(-1, -2));

    LinearLayout seekRow = UiTheme.box(ui, false);
    seekRow.setGravity(Gravity.CENTER_VERTICAL);
    posLabel = UiTheme.text(ui, "0:00", 12f, UiTheme.TEXT_PRIMARY, true);
    seekRow.addView(posLabel);

    seekBar = new CinemaSeekBar(ui);
    seekBar.setListener(new CinemaSeekBar.Listener() {
      @Override
      public void onScrubStart(long positionMs) {
        scrubbing = true;
        timer.removeCallbacks(autoHideRunnable);
        scrubTooltip.setVisibility(View.VISIBLE);
      }

      @Override
      public void onScrubMove(long positionMs, float xPx) {
        posLabel.setText(UiTheme.clockMs(positionMs));
        scrubTooltip.setText(UiTheme.clockMs(positionMs));
        float tx = seekBar.getLeft() + xPx - scrubTooltip.getWidth() / 2f;
        float maxTx = Math.max(0f, tooltipRow.getWidth() - scrubTooltip.getWidth());
        scrubTooltip.setTranslationX(Math.max(0f, Math.min(maxTx, tx)));
      }

      @Override
      public void onScrubEnd(long positionMs, boolean committed) {
        scrubbing = false;
        scrubTooltip.setVisibility(View.INVISIBLE);
        if (committed) {
          if (player != null && player.isCurrentMediaItemSeekable())
            player.seekTo(positionMs);
        } else if (player != null) {
          posLabel.setText(UiTheme.clockMs(Math.max(0L, player.getCurrentPosition())));
        }
        resetHideTimer();
      }
    });
    seekRow.addView(seekBar, new LinearLayout.LayoutParams(0, -2, 1f));

    durLabel = UiTheme.text(ui, "0:00", 12f, UiTheme.TEXT_SECONDARY, false);
    seekRow.addView(durLabel);
    bottomBar.addView(seekRow);

    LinearLayout actionRow = UiTheme.box(ui, false);
    actionRow.setGravity(Gravity.CENTER_VERTICAL);
    actionRow.setPadding(0, UiTheme.dp(ui, 4), 0, 0);

    actionRow.addView(UiTheme.iconButton(ui, R.drawable.ic_replay_10, 38, 22,
        UiTheme.TEXT_PRIMARY, 0x00000000, 0, "快退 10 秒", () -> {
          if (player != null)
            player.seekBack();
          resetHideTimer();
        }));

    playPauseBtn = UiTheme.iconButton(ui, R.drawable.ic_pause, 44, 24, UiTheme.ACCENT_DARK,
        UiTheme.ACCENT, 0, "播放/暂停", () -> {
          if (player == null)
            return;
          if (player.getPlaybackState() == Player.STATE_ENDED) {
            player.seekTo(0);
            player.play();
          } else if (player.getPlayWhenReady()) {
            player.pause();
          } else {
            player.play();
          }
          resetHideTimer();
        });
    LinearLayout.LayoutParams ppLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 44), UiTheme.dp(ui, 44));
    ppLp.leftMargin = UiTheme.dp(ui, 8);
    ppLp.rightMargin = UiTheme.dp(ui, 8);
    actionRow.addView(playPauseBtn, ppLp);

    actionRow.addView(UiTheme.iconButton(ui, R.drawable.ic_forward_10, 38, 22,
        UiTheme.TEXT_PRIMARY, 0x00000000, 0, "快进 10 秒", () -> {
          if (player != null)
            player.seekForward();
          resetHideTimer();
        }));

    View midSpacer = new View(ui);
    actionRow.addView(midSpacer, new LinearLayout.LayoutParams(0, 1, 1f));

    speedBtn = UiTheme.text(ui, "1.0×", 12.5f, UiTheme.TEXT_PRIMARY, true);
    speedBtn.setBackground(UiTheme.interactiveBg(
        ui, 0x33FFFFFF, UiTheme.STROKE, 999, UiTheme.RIPPLE_LIGHT));
    speedBtn.setPadding(
        UiTheme.dp(ui, 10), UiTheme.dp(ui, 6), UiTheme.dp(ui, 10), UiTheme.dp(ui, 6));
    UiTheme.attachPressSpring(speedBtn);
    speedBtn.setOnClickListener(v -> showSpeedSheet());
    LinearLayout.LayoutParams spBtnLp = new LinearLayout.LayoutParams(-2, -2);
    spBtnLp.rightMargin = UiTheme.dp(ui, 6);
    actionRow.addView(speedBtn, spBtnLp);

    actionRow.addView(UiTheme.iconButton(ui, R.drawable.ic_subtitles, 36, 20,
        UiTheme.TEXT_PRIMARY, 0x22FFFFFF, 0, "字幕与音轨", this::showTracksSheet));

    if (!preview) {
      actionRow.addView(UiTheme.iconButton(ui, R.drawable.ic_bookmark, 36, 19,
          UiTheme.TEXT_PRIMARY, 0x22FFFFFF, 0, "添加书签", this::openQuickBookmark));
    }

    fullscreenBtn = UiTheme.iconButton(ui, R.drawable.ic_fullscreen, 38, 21,
        UiTheme.TEXT_PRIMARY, 0x22FFFFFF, 0, "全屏", () -> setFullscreen(!fullscreen));
    actionRow.addView(fullscreenBtn);

    bottomBar.addView(actionRow);
    controlsLayer.addView(bottomBar, new LinearLayout.LayoutParams(-1, -2));

    playerHost.addView(controlsLayer, new FrameLayout.LayoutParams(-1, -1));
  }

  private void buildInlinePanel() {
    inlinePanel = new ScrollView(ui);
    inlinePanel.setVerticalScrollBarEnabled(false);
    LinearLayout body = UiTheme.box(ui, true);
    body.setPadding(
        UiTheme.dp(ui, 16), UiTheme.dp(ui, 14), UiTheme.dp(ui, 16), UiTheme.dp(ui, 24));
    inlinePanel.addView(body);

    LinearLayout titleRow = UiTheme.box(ui, false);
    titleRow.setGravity(Gravity.CENTER_VERTICAL);
    TextView titleTv = UiTheme.text(ui, card.optString("title"), 19f, UiTheme.TEXT_PRIMARY, true);
    titleTv.setMaxLines(2);
    titleTv.setEllipsize(TextUtils.TruncateAt.END);
    titleRow.addView(titleTv, new LinearLayout.LayoutParams(0, -2, 1f));

    if (preview) {
      LinearLayout fullBtn = UiTheme.pillButton(ui, "播放完整版", R.drawable.ic_play, UiTheme.ACCENT,
          UiTheme.ACCENT_DARK, 0, () -> ui.replaceTopWithPlayer(card, false, -1, "", null));
      titleRow.addView(fullBtn);
    }
    body.addView(titleRow);

    inlineStatusBadge = UiTheme.text(
        ui, preview ? "探索预览（15 秒片段）" : "正在连接原片…", 12.5f, UiTheme.TEXT_SECONDARY, false);
    inlineStatusBadge.setPadding(0, UiTheme.dp(ui, 4), 0, UiTheme.dp(ui, 12));
    body.addView(inlineStatusBadge);

    // Telemetry card
    LinearLayout telCard = UiTheme.box(ui, true);
    telCard.setBackground(UiTheme.cardBg(ui, UiTheme.SURFACE, 16, UiTheme.STROKE));
    telCard.setPadding(
        UiTheme.dp(ui, 14), UiTheme.dp(ui, 12), UiTheme.dp(ui, 14), UiTheme.dp(ui, 12));

    TextView telHead =
        UiTheme.text(ui, "实时传输与双层缓冲", 13f, UiTheme.TEXT_SECONDARY, true);
    telHead.setPadding(0, 0, 0, UiTheme.dp(ui, 10));
    telCard.addView(telHead);

    LinearLayout metricsRow = UiTheme.box(ui, false);
    inlineSpeedVal = addMetricCell(metricsRow, "实时速率", "0.0 Mbps", UiTheme.TEXT_PRIMARY);
    inlineBufferVal = addMetricCell(metricsRow, "内存缓冲", "0.0 秒", UiTheme.ACCENT);
    inlineCacheVal = addMetricCell(metricsRow, "磁盘蓄水/复用", "准备中", UiTheme.AMBER);
    telCard.addView(metricsRow);

    TextView legend = UiTheme.text(ui,
        "亮青色轨道 = 内存可播缓冲 · 柔青色轨道 = 128 MiB 磁盘预读蓄水池（暂停时仍持续预读）",
        11.5f, UiTheme.TEXT_MUTED, false);
    legend.setPadding(0, UiTheme.dp(ui, 10), 0, 0);
    telCard.addView(legend);

    LinearLayout.LayoutParams tcLp = new LinearLayout.LayoutParams(-1, -2);
    tcLp.bottomMargin = UiTheme.dp(ui, 14);
    body.addView(telCard, tcLp);

    // Quick Actions
    LinearLayout actions = UiTheme.box(ui, false);
    boolean isFav = card.optBoolean("favorite");
    LinearLayout favPill = UiTheme.pillButton(ui, isFav ? "已收藏" : "收藏",
        isFav ? R.drawable.ic_star_filled : R.drawable.ic_star_outline, UiTheme.SURFACE,
        isFav ? UiTheme.AMBER : UiTheme.TEXT_PRIMARY, UiTheme.STROKE, this::toggleFavorite);
    inlineFavIcon = (ImageView) favPill.getChildAt(0);
    inlineFavText = (TextView) favPill.getChildAt(1);
    LinearLayout.LayoutParams fLp = new LinearLayout.LayoutParams(-2, -2);
    fLp.rightMargin = UiTheme.dp(ui, 8);
    actions.addView(favPill, fLp);

    if (!preview) {
      LinearLayout bmPill = UiTheme.pillButton(ui, "记书签", R.drawable.ic_bookmark, UiTheme.SURFACE,
          UiTheme.TEXT_PRIMARY, UiTheme.STROKE, this::openQuickBookmark);
      LinearLayout.LayoutParams bmLp = new LinearLayout.LayoutParams(-2, -2);
      bmLp.rightMargin = UiTheme.dp(ui, 8);
      actions.addView(bmPill, bmLp);
    }

    LinearLayout backDetail = UiTheme.pillButton(ui, "返回详情", R.drawable.ic_back, UiTheme.SURFACE,
        UiTheme.TEXT_SECONDARY, UiTheme.STROKE, () -> ui.popOverlay(false));
    actions.addView(backDetail);
    body.addView(actions);

    String desc = card.optString("detail");
    if (!desc.isEmpty()) {
      TextView note = UiTheme.text(ui, desc, 13.5f, UiTheme.TEXT_SECONDARY, false);
      note.setPadding(0, UiTheme.dp(ui, 14), 0, 0);
      note.setLineSpacing(UiTheme.dpF(ui, 4), 1f);
      body.addView(note);
    }

    root.addView(inlinePanel, new LinearLayout.LayoutParams(-1, 0, 1f));
  }

  private TextView addMetricCell(
      LinearLayout parent, String label, String initial, int valColor) {
    LinearLayout col = UiTheme.box(ui, true);
    TextView lbl = UiTheme.text(ui, label, 11f, UiTheme.TEXT_MUTED, false);
    TextView val = UiTheme.text(ui, initial, 14.5f, valColor, true);
    val.setPadding(0, UiTheme.dp(ui, 2), 0, 0);
    col.addView(lbl);
    col.addView(val);
    parent.addView(col, new LinearLayout.LayoutParams(0, -2, 1f));
    return val;
  }

  private void startMediaLoad() {
    final PlayerMedia warmed = (!preview) ? prewarmed : null;
    if (warmed != null)
      prewarmed = null;
    ui.network.execute(() -> {
      PlayerMedia candidate = warmed;
      try {
        if (candidate != null) {
          boolean valid = false;
          HttpsURLConnection head = api.open(candidate.path);
          try {
            head.setRequestMethod("HEAD");
            api.check(head);
            long len = head.getContentLengthLong();
            String etag = head.getHeaderField("ETag");
            valid = len == candidate.length && candidate.tag.equals(etag);
          } finally {
            head.disconnect();
          }
          if (!valid) {
            if (candidate.cache != null)
              candidate.cache.close();
            candidate = new PlayerMedia(api, card, ui.getApplicationContext(), false);
          }
        } else {
          candidate = new PlayerMedia(api, card, ui.getApplicationContext(), preview);
        }
        final PlayerMedia source = candidate;
        ui.runOnUiThread(() -> {
          if (closed) {
            if (source.cache != null)
              source.cache.close();
            return;
          }
          if (!expectedVersion.isEmpty() && !source.tag.equals("\"" + expectedVersion + "\"")) {
            if (source.cache != null)
              source.cache.close();
            failed("原片已变化，请返回详情重新核对时间点");
            return;
          }
          prepare(source);
        });
      } catch (Exception error) {
        if (candidate != null && candidate.cache != null)
          candidate.cache.close();
        failed(error.getMessage() == null ? "无法连接电脑原片" : error.getMessage());
      }
    });
  }

  private void prepare(PlayerMedia source) {
    media = source;
    double durationSeconds = card.optDouble("duration", 0);
    boolean highBitrate =
        !preview && durationSeconds > 0 && source.length / durationSeconds >= 25_000_000 / 8.0;
    loadControl =
        new LanLoadControl(highBitrate, Runtime.getRuntime().maxMemory(), source, durationSeconds);

    if (highBitrate && source.cache != null) {
      loadingTitle.setText("高码率原片预读中…");
      timer.postDelayed(() -> {
        if (!closed && !played && player != null && player.getPlayerError() == null
            && loadControl != null && loadControl.isPriming()) {
          skipPrimingBtn.setVisibility(View.VISIBLE);
        }
      }, 1500);
    }

    player = new ExoPlayer.Builder(ui)
                 .setLoadControl(loadControl)
                 .setMediaSourceFactory(new DefaultMediaSourceFactory(source.factory()))
                 .setSeekBackIncrementMs(10000)
                 .setSeekForwardIncrementMs(10000)
                 .build();
    player.setAudioAttributes(AudioAttributes.DEFAULT, true);
    player.setHandleAudioBecomingNoisy(true);
    view.setPlayer(player);

    player.addAnalyticsListener(new AnalyticsListener() {
      @Override
      public void onVideoDecoderInitialized(
          EventTime event, String decoder, long initialized, long duration) {
        metric("decoder=" + decoder);
      }
    });

    player.addListener(new Player.Listener() {
      @Override
      public void onRenderedFirstFrame() {
        if (!firstFrame) {
          firstFrame = true;
          loadingPill.setVisibility(View.GONE);
          metric("first_frame");
          resetHideTimer();
        }
      }

      @Override
      public void onCues(CueGroup group) {
        pausedText = null;
        if (!closed && subtitles != null) {
          StringBuilder spoken = new StringBuilder();
          for (Cue cue : group.cues) {
            if (cue.text != null) {
              if (spoken.length() > 0)
                spoken.append('\n');
              spoken.append(cue.text);
            }
          }
          subtitles.setContentDescription(spoken.toString());
          timer.post(CinePlayerScreen.this::pausedCaption);
        }
        if (!group.cues.isEmpty())
          metric("caption_visible");
      }

      @Override
      public void onIsPlayingChanged(boolean running) {
        if (running && !played) {
          played = true;
          loadingPill.setVisibility(View.GONE);
          skipPrimingBtn.setVisibility(View.GONE);
          metric("playback_started");
        }
        updatePlayPauseButton();
        updateAwake();
        if (running)
          resetHideTimer();
      }

      @Override
      public void onPlayWhenReadyChanged(boolean ready, int reason) {
        metric((ready ? "resume" : "pause") + " reason=" + reason);
        updatePlayPauseButton();
        updateAwake();
        if (!ready)
          sendProgress(false);
      }

      @Override
      public void onPlaybackParametersChanged(PlaybackParameters params) {
        speedBtn.setText(String.format(Locale.ROOT, "%.2g×", params.speed));
        metric("speed factor=" + params.speed);
      }

      @Override
      public void onTracksChanged(Tracks tracks) {
        sidecarSelected = false;
        for (Tracks.Group group : tracks.getGroups()) {
          if (group.getType() == C.TRACK_TYPE_TEXT) {
            for (int index = 0; index < group.length; index++) {
              if (group.isTrackSelected(index)) {
                Format format = group.getTrackFormat(index);
                if (PlayerMedia.SIDECAR.equals(format.id)
                    || PlayerMedia.SIDECAR_LABEL.equals(format.label))
                  sidecarSelected = true;
              }
            }
          }
        }
        if (!sidecarSelected && pausedText != null && subtitles != null) {
          subtitles.setCues(player.getCurrentCues().cues);
          subtitles.setContentDescription(null);
        }
        pausedText = null;
        pausedCaption();
        metric("tracks captions=" + (tracks.isTypeSelected(C.TRACK_TYPE_TEXT) ? 1 : 0));
      }

      @Override
      public void onPositionDiscontinuity(
          Player.PositionInfo oldPos, Player.PositionInfo newPos, int reason) {
        if (reason == Player.DISCONTINUITY_REASON_SEEK) {
          seekTarget = newPos.positionMs;
          seekStart = SystemClock.elapsedRealtime();
          metric("seek_requested");
        }
      }

      @Override
      public void onPlaybackStateChanged(int state) {
        updateAwake();
        updatePlayPauseButton();
        long now = SystemClock.elapsedRealtime();
        if (state == Player.STATE_BUFFERING && firstFrame && bufferStart == 0) {
          bufferStart = now;
          stalls++;
        } else if (state != Player.STATE_BUFFERING && bufferStart != 0) {
          bufferingMs += now - bufferStart;
          bufferStart = 0;
        }
        if (state == Player.STATE_BUFFERING && player.getPlayerError() == null) {
          loadingPill.setVisibility(View.VISIBLE);
          if (loadControl != null && loadControl.isPriming()) {
            loadingTitle.setText("高码率原片预读 " + loadControl.getPrimingProgress() + "%");
          } else {
            loadingTitle.setText(firstFrame ? "正在缓冲…" : "正在缓冲首帧…");
          }
        } else if (state == Player.STATE_READY || state == Player.STATE_ENDED) {
          loadingPill.setVisibility(View.GONE);
          skipPrimingBtn.setVisibility(View.GONE);
        }
        if (state == Player.STATE_ENDED) {
          if (preview) {
            recoveryText.setText("15 秒探索预览已结束");
            recoveryBtnLabel.setText("播放完整视频");
            recoveryCard.setVisibility(View.VISIBLE);
          }
          metric("completed");
          sendProgress(true);
        }
      }

      @Override
      public void onVideoSizeChanged(VideoSize size) {
        videoWidth = size.width;
        videoHeight = size.height;
        if (fullscreen && orientationMode == 0)
          applyOrientation();
        layoutPlayer();
        view.post(() -> {
          if (!closed)
            layoutPlayer();
        });
        inlineStatusBadge.setText(
            (preview ? "探索预览" : "局域网原片") + " · " + size.width + " × " + size.height);
        updateMetaLine();
      }

      @Override
      public void onPlayerError(PlaybackException error) {
        if (!preview && player != null && player.getCurrentPosition() > 0)
          setLocalPosition(player.getCurrentPosition());
        failed("播放失败（" + error.getErrorCodeName() + "）");
      }
    });

    player.setVideoFrameMetadataListener((presentationUs, releaseNs, format, mediaFormat) -> {
      long start = seekStart;
      if (start > 0 && Math.abs(presentationUs / 1000 - seekTarget) < 500) {
        seekStart = 0;
        long latency = SystemClock.elapsedRealtime() - start;
        timer.post(() -> {
          if (!closed)
            metric("seek_frame latency_ms=" + latency);
        });
      }
    });

    long start = preview      ? 0
        : requestedStart >= 0 ? requestedStart
                              : (long) (card.optDouble("position") * 1000);
    if (requestedStart < 0 && start >= card.optDouble("duration") * 1000 - 1000)
      start = 0;
    MediaItem item = source.item();
    if (preview) {
      item = item.buildUpon()
                 .setClippingConfiguration(
                     new MediaItem.ClippingConfiguration.Builder().setEndPositionMs(15000).build())
                 .build();
    }
    player.setMediaItem(item, Math.max(0, start));
    resumeOnReturn = !foreground;
    player.setPlayWhenReady(foreground);
    player.prepare();
    updateAwake();
    if (media.subtitleFailed)
      ui.toast("外挂字幕未能加载，仍可播放原片");
    tick.run();
  }

  private final Runnable tick = new Runnable() {
    @Override
    public void run() {
      if (closed || player == null)
        return;
      long now = SystemClock.elapsedRealtime();
      if (now - lastNetworkTime >= 1500) {
        long bytes = media.bytes.get();
        if (lastNetworkTime > 0)
          lastMeasuredMbps = (bytes - lastNetworkBytes) * 0.008 / (now - lastNetworkTime);
        lastNetworkTime = now;
        lastNetworkBytes = bytes;
        updateMetaLine();
      }

      long duration = Math.max(0L, player.getDuration());
      long pos = Math.max(0L, player.getCurrentPosition());
      long buffered = Math.max(pos, player.getBufferedPosition());
      long diskCachedMs = buffered;

      if (media != null && media.cache != null && duration > 0 && media.length > 0) {
        long byteOffset = media.cache.currentReadOffset();
        if (byteOffset <= 0)
          byteOffset = Math.round((pos / (double) duration) * media.length);
        long aheadBytes = media.cache.cachedSpanAheadBytes(byteOffset);
        long aheadMs = Math.round((aheadBytes / (double) media.length) * duration);
        diskCachedMs = Math.min(duration, Math.max(buffered, pos + aheadMs));
      }

      seekBar.setValues(duration, pos, buffered, diskCachedMs);
      if (!scrubbing)
        posLabel.setText(UiTheme.clockMs(pos));
      durLabel.setText(UiTheme.clockMs(duration));

      if (loadingPill.getVisibility() == View.VISIBLE && loadControl != null
          && loadControl.isPriming()) {
        loadingTitle.setText("高码率原片预读 " + loadControl.getPrimingProgress() + "%");
        loadingMeta.setVisibility(View.VISIBLE);
        loadingMeta.setText(String.format(Locale.ROOT, "%.1f Mbps · 正在填充磁盘蓄水池",
            lastMeasuredMbps));
      } else if (loadingPill.getVisibility() == View.VISIBLE && lastMeasuredMbps > 0.1) {
        loadingMeta.setVisibility(View.VISIBLE);
        loadingMeta.setText(String.format(Locale.ROOT, "%.1f Mbps", lastMeasuredMbps));
      }

      pausedCaption();
      if (player.isPlaying() && now - lastMetric >= 5000) {
        lastMetric = now;
        metric("playing");
      }
      timer.postDelayed(this, 250);
    }
  };

  private void updateMetaLine() {
    if (player == null || media == null)
      return;
    double bufSec = player.getTotalBufferedDuration() / 1000.0;
    String res = videoWidth > 0 ? (videoWidth + "×" + videoHeight + " · ") : "";
    String cacheInfo = media.cache == null ? "流式直连"
        : ("蓄水 " + UiTheme.formatBytes(
               media.cache.cachedSpanAheadBytes(media.cache.currentReadOffset())));
    topMetaView.setText(String.format(Locale.ROOT, "%s%.1f Mbps · %s · 缓冲 %.1fs", res,
        lastMeasuredMbps, cacheInfo, bufSec));

    inlineSpeedVal.setText(String.format(Locale.ROOT, "%.1f Mbps", lastMeasuredMbps));
    inlineBufferVal.setText(String.format(Locale.ROOT, "%.1f 秒", bufSec));
    if (media.cache == null) {
      inlineCacheVal.setText("未使用");
    } else {
      long ahead = media.cache.cachedSpanAheadBytes(media.cache.currentReadOffset());
      long reused = media.cache.hits.get();
      inlineCacheVal.setText(
          UiTheme.formatBytes(ahead) + " / 复用 " + UiTheme.formatBytes(reused));
    }
  }

  private void updatePlayPauseButton() {
    if (player == null || playPauseBtn == null)
      return;
    boolean playing = player.getPlayWhenReady() && player.getPlaybackState() != Player.STATE_ENDED;
    playPauseBtn.setImageResource(playing ? R.drawable.ic_pause : R.drawable.ic_play);
  }

  void toggleControls() {
    if (locked) {
      if (unlockBtn.getVisibility() == View.VISIBLE) {
        timer.removeCallbacks(hideUnlockRunnable);
        unlockBtn.setVisibility(View.GONE);
      } else {
        unlockBtn.setVisibility(View.VISIBLE);
        unlockBtn.setAlpha(1f);
        timer.removeCallbacks(hideUnlockRunnable);
        timer.postDelayed(hideUnlockRunnable, 2200L);
      }
      return;
    }
    setControlsVisible(!controlsVisible);
  }

  private void setControlsVisible(boolean visible) {
    controlsVisible = visible;
    timer.removeCallbacks(autoHideRunnable);
    controlsLayer.animate().cancel();
    if (visible) {
      controlsLayer.setVisibility(View.VISIBLE);
      controlsLayer.animate().alpha(1f).setDuration(180).withEndAction(null).start();
      if (subtitles != null)
        subtitles.setPadding(0, 0, 0, UiTheme.dp(ui, 82));
      resetHideTimer();
    } else {
      controlsLayer.animate().alpha(0f).setDuration(200).withEndAction(() -> {
        if (!controlsVisible)
          controlsLayer.setVisibility(View.GONE);
      }).start();
      if (subtitles != null)
        subtitles.setPadding(0, 0, 0, UiTheme.dp(ui, 16));
    }
  }

  private void resetHideTimer() {
    timer.removeCallbacks(autoHideRunnable);
    if (controlsVisible && !scrubbing && player != null && player.isPlaying())
      timer.postDelayed(autoHideRunnable, CONTROLS_HIDE_DELAY_MS);
  }

  private void setLocked(boolean enable) {
    locked = enable;
    if (enable) {
      setControlsVisible(false);
      unlockBtn.setVisibility(View.VISIBLE);
      unlockBtn.setAlpha(1f);
      timer.removeCallbacks(hideUnlockRunnable);
      timer.postDelayed(hideUnlockRunnable, 2000L);
    } else {
      timer.removeCallbacks(hideUnlockRunnable);
      unlockBtn.setVisibility(View.GONE);
      setControlsVisible(true);
    }
  }

  private void cycleAspectRatio() {
    if (view == null)
      return;
    if (resizeMode == AspectRatioFrameLayout.RESIZE_MODE_FIT) {
      resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM;
      ui.toast("画幅：填满裁切");
    } else if (resizeMode == AspectRatioFrameLayout.RESIZE_MODE_ZOOM) {
      resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FILL;
      ui.toast("画幅：拉伸铺满");
    } else {
      resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT;
      ui.toast("画幅：原始比例适应");
    }
    view.setResizeMode(resizeMode);
    resetHideTimer();
  }

  private void showOrientationSheet() {
    timer.removeCallbacks(autoHideRunnable);
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("全屏屏幕方向");
    String[] labels = {"跟随视频宽高自动旋转", "跟随手机重力感应", "锁定横屏", "锁定竖屏"};
    for (int i = 0; i < labels.length; i++) {
      final int modeIdx = i;
      boolean selected = orientationMode == i;
      LinearLayout row = UiTheme.pillButton(ui, labels[i], selected ? R.drawable.ic_check : 0,
          selected ? UiTheme.ACCENT_SOFT : UiTheme.SURFACE,
          selected ? UiTheme.ACCENT : UiTheme.TEXT_PRIMARY,
          selected ? UiTheme.ACCENT : UiTheme.STROKE, () -> {
            orientationMode = modeIdx;
            sheet.dismiss();
            if (!fullscreen)
              setFullscreen(true);
            else
              applyOrientation();
          });
      LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
      lp.bottomMargin = UiTheme.dp(ui, 8);
      sheet.body.addView(row, lp);
    }
    sheet.setOnDismissListener(this::resetHideTimer);
  }

  private void showSpeedSheet() {
    if (player == null)
      return;
    timer.removeCallbacks(autoHideRunnable);
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("选择播放倍速");
    float current = player.getPlaybackParameters().speed;
    float[] speeds = {0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f, 3.0f};
    UiTheme.FlowLayout flow = new UiTheme.FlowLayout(ui, 10, 10);
    for (float s : speeds) {
      boolean active = Math.abs(current - s) < 0.02f;
      String lbl = String.format(Locale.ROOT, "%.2g×", s);
      LinearLayout chip = UiTheme.pillButton(ui, lbl, active ? R.drawable.ic_check : 0,
          active ? UiTheme.ACCENT : UiTheme.SURFACE,
          active ? UiTheme.ACCENT_DARK : UiTheme.TEXT_PRIMARY,
          active ? 0 : UiTheme.STROKE, () -> {
            if (player != null)
              player.setPlaybackSpeed(s);
            sheet.dismiss();
          });
      flow.addView(chip);
    }
    sheet.body.addView(flow, new LinearLayout.LayoutParams(-1, -2));
    sheet.setOnDismissListener(this::resetHideTimer);
  }

  private void showTracksSheet() {
    if (player == null)
      return;
    timer.removeCallbacks(autoHideRunnable);
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("字幕与音轨");
    Tracks tracks = player.getCurrentTracks();

    TextView subHead = UiTheme.text(ui, "字幕轨道", 13f, UiTheme.TEXT_SECONDARY, true);
    subHead.setPadding(0, 0, 0, UiTheme.dp(ui, 8));
    sheet.body.addView(subHead);

    boolean textDisabled = player.getTrackSelectionParameters().disabledTrackTypes.contains(
        C.TRACK_TYPE_TEXT) || !tracks.isTypeSelected(C.TRACK_TYPE_TEXT);

    LinearLayout offBtn = UiTheme.pillButton(ui, "关闭字幕", textDisabled ? R.drawable.ic_check : 0,
        textDisabled ? UiTheme.ACCENT_SOFT : UiTheme.SURFACE,
        textDisabled ? UiTheme.ACCENT : UiTheme.TEXT_PRIMARY,
        textDisabled ? UiTheme.ACCENT : UiTheme.STROKE, () -> {
          TrackSelectionParameters next = player.getTrackSelectionParameters()
                                              .buildUpon()
                                              .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                                              .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                                              .build();
          player.setTrackSelectionParameters(next);
          sheet.dismiss();
        });
    LinearLayout.LayoutParams offLp = new LinearLayout.LayoutParams(-1, -2);
    offLp.bottomMargin = UiTheme.dp(ui, 8);
    sheet.body.addView(offBtn, offLp);

    int textCount = 0;
    for (Tracks.Group group : tracks.getGroups()) {
      if (group.getType() != C.TRACK_TYPE_TEXT)
        continue;
      for (int i = 0; i < group.length; i++) {
        if (!group.isTrackSupported(i))
          continue;
        textCount++;
        final int idx = i;
        Format fmt = group.getTrackFormat(i);
        boolean selected = group.isTrackSelected(i);
        String name = fmt.label != null ? fmt.label
            : (fmt.language != null ? fmt.language : ("字幕轨道 " + textCount));
        LinearLayout row = UiTheme.pillButton(ui, name, selected ? R.drawable.ic_check : 0,
            selected ? UiTheme.ACCENT_SOFT : UiTheme.SURFACE,
            selected ? UiTheme.ACCENT : UiTheme.TEXT_PRIMARY,
            selected ? UiTheme.ACCENT : UiTheme.STROKE, () -> {
              TrackSelectionParameters next =
                  player.getTrackSelectionParameters()
                      .buildUpon()
                      .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                      .setOverrideForType(
                          new TrackSelectionOverride(group.getMediaTrackGroup(), idx))
                      .build();
              player.setTrackSelectionParameters(next);
              sheet.dismiss();
            });
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.bottomMargin = UiTheme.dp(ui, 8);
        sheet.body.addView(row, lp);
      }
    }
    if (textCount == 0) {
      TextView none = UiTheme.text(ui, "当前视频无内嵌或外挂字幕", 13f, UiTheme.TEXT_MUTED, false);
      none.setPadding(0, 0, 0, UiTheme.dp(ui, 12));
      sheet.body.addView(none);
    }

    TextView audioHead = UiTheme.text(ui, "音轨选择", 13f, UiTheme.TEXT_SECONDARY, true);
    audioHead.setPadding(0, UiTheme.dp(ui, 8), 0, UiTheme.dp(ui, 8));
    sheet.body.addView(audioHead);

    int audioCount = 0;
    for (Tracks.Group group : tracks.getGroups()) {
      if (group.getType() != C.TRACK_TYPE_AUDIO)
        continue;
      for (int i = 0; i < group.length; i++) {
        if (!group.isTrackSupported(i))
          continue;
        audioCount++;
        final int idx = i;
        Format fmt = group.getTrackFormat(i);
        boolean selected = group.isTrackSelected(i);
        String label = (fmt.label != null ? fmt.label : ("音轨 " + audioCount))
            + (fmt.language != null ? (" · " + fmt.language) : "");
        LinearLayout row = UiTheme.pillButton(ui, label, selected ? R.drawable.ic_check : 0,
            selected ? UiTheme.ACCENT_SOFT : UiTheme.SURFACE,
            selected ? UiTheme.ACCENT : UiTheme.TEXT_PRIMARY,
            selected ? UiTheme.ACCENT : UiTheme.STROKE, () -> {
              TrackSelectionParameters next =
                  player.getTrackSelectionParameters()
                      .buildUpon()
                      .setOverrideForType(
                          new TrackSelectionOverride(group.getMediaTrackGroup(), idx))
                      .build();
              player.setTrackSelectionParameters(next);
              sheet.dismiss();
            });
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.bottomMargin = UiTheme.dp(ui, 8);
        sheet.body.addView(row, lp);
      }
    }
    sheet.setOnDismissListener(this::resetHideTimer);
  }

  private void openQuickBookmark() {
    if (player == null || media == null || media.tag == null || media.tag.length() < 66) {
      ui.toast("原片版本尚未核验，暂不能记书签");
      return;
    }
    long atMs = Math.max(0L, player.getCurrentPosition());
    String version = media.tag.substring(1, 65);
    boolean wasPlaying = player.getPlayWhenReady();
    if (wasPlaying)
      player.pause();
    DetailSheets.showBookmarkSheet(ui, api, card, atMs, version, () -> {
      if (wasPlaying && !closed && player != null) {
        if (foreground)
          player.play();
        else
          resumeOnReturn = true;
      }
    });
  }

  private void toggleFavorite() {
    boolean next = !card.optBoolean("favorite");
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
          } catch (JSONException ignored) {
          }
          inlineFavIcon.setImageResource(
              next ? R.drawable.ic_star_filled : R.drawable.ic_star_outline);
          inlineFavIcon.setColorFilter(next ? UiTheme.AMBER : UiTheme.TEXT_PRIMARY);
          inlineFavText.setText(next ? "已收藏" : "收藏");
          inlineFavText.setTextColor(next ? UiTheme.AMBER : UiTheme.TEXT_PRIMARY);
          ui.refreshVisibleCards();
        });
      } catch (Exception e) {
        ui.runOnUiThread(() -> ui.toast("收藏未保存"));
      }
    });
  }

  private void handleRecoveryClick() {
    if (preview && player != null && player.getPlaybackState() == Player.STATE_ENDED) {
      ui.replaceTopWithPlayer(card, false, -1, "", null);
      return;
    }
    ui.replaceTopWithPlayer(
        card, preview, expectedVersion.isEmpty() ? -1 : requestedStart, expectedVersion, null);
  }

  private void handleBack() {
    if (locked) {
      toggleControls();
      return;
    }
    if (fullscreen) {
      setFullscreen(false);
      return;
    }
    ui.popOverlay(false);
  }

  private int inlineHeight() {
    float ratio = displayRatio();
    int w = ui.getResources().getDisplayMetrics().widthPixels;
    int h = ui.getResources().getDisplayMetrics().heightPixels;
    return Math.max(UiTheme.dp(ui, 210), Math.min(h * 2 / 3, Math.round(w * ratio)));
  }

  private float displayRatio() {
    float ratio = videoWidth > 0 && videoHeight > 0 ? videoHeight / (float) videoWidth : 9f / 16f;
    return quarterTurns % 2 == 0 ? ratio : 1f / ratio;
  }

  private void transformPicture() {
    if (view == null || videoWidth <= 0 || videoHeight <= 0)
      return;
    View surface = view.getVideoSurfaceView();
    if (!(surface instanceof TextureView))
      return;
    TextureView texture = (TextureView) surface;
    int width = texture.getWidth(), height = texture.getHeight();
    if (width == 0 || height == 0)
      return;
    Matrix matrix = new Matrix();
    if (quarterTurns % 2 == 1)
      matrix.setScale(height / (float) width, width / (float) height, width / 2f, height / 2f);
    matrix.postRotate(-90f * quarterTurns, width / 2f, height / 2f);
    texture.setTransform(matrix);
  }

  void setFullscreen(boolean enable) {
    if (fullscreen == enable || view == null)
      return;
    fullscreen = enable;
    Window window = ui.getWindow();
    View decor = window.getDecorView();
    if (enable) {
      savedOrientation = ui.getRequestedOrientation();
      savedFlags = decor.getSystemUiVisibility();
      if (Build.VERSION.SDK_INT >= 28) {
        WindowManager.LayoutParams lp = window.getAttributes();
        savedCutoutMode = lp.layoutInDisplayCutoutMode;
        lp.layoutInDisplayCutoutMode =
            WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        window.setAttributes(lp);
      }
      inlinePanel.setVisibility(View.GONE);
      applyOrientation();
      decor.setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
          | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    } else {
      inlinePanel.setVisibility(View.VISIBLE);
      ui.setRequestedOrientation(savedOrientation);
      decor.setSystemUiVisibility(savedFlags);
      if (Build.VERSION.SDK_INT >= 28) {
        WindowManager.LayoutParams lp = window.getAttributes();
        lp.layoutInDisplayCutoutMode = savedCutoutMode;
        window.setAttributes(lp);
      }
    }
    fullscreenBtn.setImageResource(
        enable ? R.drawable.ic_fullscreen_exit : R.drawable.ic_fullscreen);
    layoutPlayer();
    view.post(this::layoutPlayer);
  }

  private void applyOrientation() {
    int direction = orientationMode == 1 ? ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR
        : orientationMode == 3 || (orientationMode == 0 && videoHeight > videoWidth)
        ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
        : ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE;
    if (ui.getRequestedOrientation() != direction)
      ui.setRequestedOrientation(direction);
  }

  private void layoutPlayer() {
    if (view == null)
      return;
    playerHost.setLayoutParams(new LinearLayout.LayoutParams(-1, fullscreen ? -1 : inlineHeight()));
    AspectRatioFrameLayout frame = view.findViewById(androidx.media3.ui.R.id.exo_content_frame);
    if (frame != null && videoWidth > 0 && videoHeight > 0)
      frame.setAspectRatio(1f / displayRatio());
    transformPicture();
  }

  private void pausedCaption() {
    if (closed || player == null || player.getPlayWhenReady() || !sidecarSelected
        || subtitles == null || media == null) {
      pausedText = null;
      return;
    }
    String text = media.textAt(player.getCurrentPosition());
    if (text.equals(pausedText))
      return;
    pausedText = text;
    subtitles.setCues(text.isEmpty()
            ? Collections.emptyList()
            : Collections.singletonList(new Cue.Builder().setText(text).build()));
    subtitles.setContentDescription(text);
  }

  private void metric(String event) {
    if (player == null || media == null)
      return;
    DecoderCounters stats = player.getVideoDecoderCounters();
    if (stats != null)
      stats.ensureUpdated();
    Log.i("CineInsightPerf",
        event + " elapsed_ms=" + (SystemClock.elapsedRealtime() - opened) + " position_ms="
            + player.getCurrentPosition() + " bytes=" + media.bytes + " ranges=" + media.ranges
            + " rendered=" + (stats == null ? 0 : stats.renderedOutputBufferCount)
            + " dropped=" + (stats == null ? 0 : stats.droppedBufferCount) + " stalls=" + stalls
            + " buffering_ms=" + bufferingMs
            + " cache_read=" + (media.cache == null ? 0 : media.cache.hits.get())
            + " buffered_ms=" + player.getTotalBufferedDuration());
  }

  private void sendProgress(boolean end) {
    if (preview || player == null || !played)
      return;
    long duration = player.getDuration();
    int pos = (int) (end ? duration : player.getCurrentPosition());
    if (duration <= 0 || pos < 0 || pos == lastSent)
      return;
    lastSent = pos;
    setLocalPosition(pos);
    String endpoint =
        LanClient.API + "item/" + card.optString("kind") + "/" + card.optLong("id") + "/progress";
    ui.writes.execute(() -> {
      try {
        api.json(endpoint,
            new JSONObject()
                .put("position", pos / 1000.0)
                .put("duration", duration / 1000.0)
                .put("completed", end));
        ui.runOnUiThread(() -> {
          ui.refreshVisibleCards();
          if (onProgressUpdated != null)
            onProgressUpdated.run();
        });
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (!closed)
            ui.toast("播放进度未同步");
        });
      }
    });
  }

  private void setLocalPosition(long ms) {
    try {
      card.put("position", ms / 1000.0);
    } catch (JSONException ignored) {
    }
  }

  private void updateAwake() {
    if (player == null || closed)
      return;
    boolean screenKeep = foreground && player.getPlayWhenReady()
        && player.getPlaybackState() != Player.STATE_ENDED && player.getPlayerError() == null;
    if (view != null)
      view.setKeepScreenOn(screenKeep);
    // Keep filling the 128 MiB disk reservoir even when paused while player is in foreground!
    if (media != null && media.cache != null)
      media.cache.foreground(foreground && !closed);
  }

  private void failed(String reason) {
    ui.runOnUiThread(() -> {
      if (closed)
        return;
      loadingPill.setVisibility(View.GONE);
      topMetaView.setText("播放出错");
      inlineStatusBadge.setText("无法打开：" + reason);
      recoveryText.setText(reason);
      recoveryBtnLabel.setText("重试播放");
      recoveryCard.setVisibility(View.VISIBLE);
    });
  }

  @Override
  public View root() {
    return root;
  }

  @Override
  public boolean onBackPressed() {
    if (locked) {
      toggleControls();
      return true;
    }
    if (fullscreen) {
      setFullscreen(false);
      return true;
    }
    return false;
  }

  @Override
  public void onPause() {
    if (!foreground)
      return;
    foreground = false;
    if (player != null) {
      resumeOnReturn = player.getPlayWhenReady()
          && player.getPlaybackState() != Player.STATE_ENDED && player.getPlayerError() == null;
      player.pause();
      sendProgress(player.getPlaybackState() == Player.STATE_ENDED);
    }
    updateAwake();
  }

  @Override
  public void onResume() {
    foreground = true;
    if (player != null && resumeOnReturn) {
      resumeOnReturn = false;
      player.play();
    }
    updateAwake();
  }

  @Override
  public void onConfigurationChanged(Configuration config) {
    layoutPlayer();
  }

  @Override
  public void onDestroy() {
    if (closed)
      return;
    setFullscreen(false);
    onPause();
    closed = true;
    if (gestures != null)
      gestures.release();
    if (media != null && media.cache != null)
      media.cache.close();
    if (prewarmed != null) {
      if (prewarmed.cache != null)
        prewarmed.cache.close();
      prewarmed = null;
    }
    Window window = ui.getWindow();
    WindowManager.LayoutParams params = window.getAttributes();
    params.screenBrightness = initialBrightness;
    window.setAttributes(params);
    timer.removeCallbacksAndMessages(null);
    if (player != null) {
      metric("closed");
      view.setPlayer(null);
      player.release();
      player = null;
    }
  }
}
