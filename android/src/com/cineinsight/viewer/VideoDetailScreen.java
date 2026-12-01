package com.cineinsight.viewer;

import android.content.pm.ActivityInfo;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.Rect;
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
import android.view.ViewOutlineProvider;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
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
import androidx.media3.ui.SubtitleView;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class VideoDetailScreen implements ViewerActivity.OverlayScreen {
  private static final long CONTROLS_HIDE_DELAY_MS = 3500L;
  private static final int AUTO_NEXT_SECONDS = 5;

  final ViewerActivity ui;
  final LanClient api;
  JSONObject card;
  private final List<JSONObject> playlist = new ArrayList<>();
  private int playlistIndex;

  private boolean previewMode;
  boolean closed;
  boolean foreground;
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

  private int mediaEpoch;
  private int detailsEpoch;
  private long opened = SystemClock.elapsedRealtime();
  private long pendingStartMs = -1;
  private String expectedVersion = "";
  private String version = "";
  private JSONObject lastInfo;

  private long bufferStart;
  private long bufferingMs;
  private long lastMetric;
  private volatile long seekStart;
  private volatile long seekTarget;
  private String pausedText;

  private final Handler timer = new Handler(Looper.getMainLooper());
  private final Rect lastSafeInsets = new Rect();

  final LinearLayout root;
  final FrameLayout playerHost;
  private GesturePlayerView view;
  private ImageView posterBackdrop;
  private SubtitleView subtitles;
  private PlaybackGestures gestures;

  private LinearLayout controlsLayer;
  private LinearLayout topBar;
  private LinearLayout bottomBar;
  private TextView topTitleView;
  private TextView topMetaView;
  private ImageButton lockBtn;
  private ImageButton unlockBtn;
  private ImageButton prevBtn;
  private ImageButton playPauseBtn;
  private ImageButton nextBtn;
  private ImageButton fullscreenBtn;
  private TextView speedBtn;
  private TextView posLabel;
  private TextView durLabel;
  private TextView scrubTooltip;
  private CinemaSeekBar seekBar;

  private LinearLayout loadingPill;
  private TextView loadingTitle;
  private LinearLayout recoveryCard;
  private TextView recoveryText;
  private LinearLayout recoveryBtn;
  private TextView recoveryBtnLabel;

  private LinearLayout nextEpisodeCard;
  private TextView nextEpisodeText;
  private int nextCountdownRemaining;

  private ScrollView detailScroll;
  private LinearLayout detailContent;
  private TextView titleView;
  private LinearLayout fullVersionBtn;
  private TextView originalTitleView;
  private UiTheme.FlowLayout specsFlow;
  private LinearLayout quickActionsRow;
  private LinearLayout dynamicSections;
  private ImageView favActionIcon;
  private TextView favActionLabel;
  private ImageView cacheActionIcon;
  private TextView cacheActionLabel;

  private PlaybackCache.Download download;
  private int downloadPercent = -1;
  private int cachedPercent;

  PlayerMedia media;
  ExoPlayer player;

  private final Runnable autoHideRunnable = () -> {
    if (!closed && controlsVisible && !scrubbing && player != null && player.isPlaying())
      setControlsVisible(false);
  };

  private final Runnable hideUnlockRunnable = () -> {
    if (!closed && locked && unlockBtn.getVisibility() == View.VISIBLE)
      unlockBtn.animate().alpha(0f).setDuration(180)
          .withEndAction(() -> unlockBtn.setVisibility(View.GONE)).start();
  };

  private final Runnable nextCountdownTick = new Runnable() {
    @Override
    public void run() {
      if (closed || !foreground || !hasNext()) {
        cancelNextCountdown();
        return;
      }
      if (nextCountdownRemaining <= 0) {
        cancelNextCountdown();
        switchToEpisode(playlistIndex + 1);
        return;
      }
      updateNextCountdownText();
      nextCountdownRemaining--;
      timer.postDelayed(this, 1000L);
    }
  };

  private final Runnable tick = new Runnable() {
    @Override
    public void run() {
      if (closed || player == null)
        return;
      long now = SystemClock.elapsedRealtime();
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

      pausedCaption();
      if (player.isPlaying() && now - lastMetric >= 5000) {
        lastMetric = now;
        metric("playing");
      }
      timer.postDelayed(this, 250);
    }
  };

  VideoDetailScreen(ViewerActivity ui, LanClient api, JSONObject card, boolean fromExplore) {
    this(ui, api, card, fromExplore, null, 0);
  }

  VideoDetailScreen(ViewerActivity ui, LanClient api, JSONObject card, boolean fromExplore,
      List<JSONObject> playlist, int playlistIndex) {
    this.ui = ui;
    this.api = api;
    this.previewMode = fromExplore;
    this.foreground = ui.resumed;
    this.initialBrightness = ui.getWindow().getAttributes().screenBrightness;

    if (playlist != null && !playlist.isEmpty()) {
      this.playlist.addAll(playlist);
      this.playlistIndex = Math.max(0, Math.min(this.playlist.size() - 1, playlistIndex));
      this.card = card != null ? card : this.playlist.get(this.playlistIndex);
    } else {
      this.playlist.add(card);
      this.playlistIndex = 0;
      this.card = card;
    }
    if (this.card != null && this.card.has("bookmark_start_ms"))
      this.pendingStartMs = this.card.optLong("bookmark_start_ms", -1);

    root = UiTheme.box(ui, true);
    root.setBackgroundColor(UiTheme.BG);
    root.setClickable(true);

    playerHost = new FrameLayout(ui);
    playerHost.setBackgroundColor(Color.BLACK);
    root.addView(playerHost, new LinearLayout.LayoutParams(-1, inlineHeight()));

    buildPlayerSurface();
    buildControlsOverlay();
    gestures = new PlaybackGestures(this, playerHost);
    view.gestures = gestures;
    buildCenterOverlays();
    buildDetailSection();

    root.setOnApplyWindowInsetsListener((v, insets) -> {
      lastSafeInsets.set(UiTheme.safeInsets(insets));
      applySafeInsets();
      return insets;
    });

    updatePrevNextButtons();
    loadDetails();
    startMediaLoad();
  }

  List<JSONObject> playlistSnapshot() {
    return new ArrayList<>(playlist);
  }

  int currentPlaylistIndex() {
    return playlistIndex;
  }

  boolean isPreviewMode() {
    return previewMode;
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

    posterBackdrop = new ImageView(ui);
    posterBackdrop.setScaleType(ImageView.ScaleType.CENTER_CROP);
    posterBackdrop.setBackgroundColor(Color.BLACK);
    ui.images.bindThumb(posterBackdrop, api.asset(card, true), 0);
    playerHost.addView(posterBackdrop, new FrameLayout.LayoutParams(-1, -1));

    if (view.getVideoSurfaceView() instanceof TextureView) {
      TextureView texture = (TextureView) view.getVideoSurfaceView();
      texture.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> transformPicture());
    }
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

    topMetaView = UiTheme.text(ui, "", 11.5f, UiTheme.TEXT_SECONDARY, false);
    topMetaView.setSingleLine(true);
    topMetaView.setEllipsize(TextUtils.TruncateAt.END);
    titleCol.addView(topMetaView);
    updateTopMeta();
    topBar.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));

    ImageButton rotateBtn = UiTheme.iconButton(ui, R.drawable.ic_rotate_left, 36, 19,
        UiTheme.TEXT_PRIMARY, 0x33000000, 0, "画面向左旋转 90°", () -> {
          quarterTurns = (quarterTurns + 1) % 4;
          layoutPlayer();
          metric("picture_rotation degrees=" + ((360 - quarterTurns * 90) % 360));
          resetHideTimer();
        });
    topBar.addView(rotateBtn);

    ImageButton aspectBtn = UiTheme.iconButton(ui, R.drawable.ic_aspect, 36, 19,
        UiTheme.TEXT_PRIMARY, 0x33000000, 0, "切换画幅", this::cycleAspectRatio);
    topBar.addView(aspectBtn);

    ImageButton orientBtn = UiTheme.iconButton(ui, R.drawable.ic_screen_rotation, 36, 19,
        UiTheme.TEXT_PRIMARY, 0x33000000, 0, "屏幕方向", this::showOrientationSheet);
    topBar.addView(orientBtn);

    lockBtn = UiTheme.iconButton(ui, R.drawable.ic_lock, 36, 18, UiTheme.TEXT_PRIMARY,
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
          cancelNextCountdown();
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

    prevBtn = UiTheme.iconButton(ui, R.drawable.ic_skip_previous, 34, 20, UiTheme.TEXT_PRIMARY,
        0x00000000, 0, "上一部", this::playPrevious);
    actionRow.addView(prevBtn);

    actionRow.addView(UiTheme.iconButton(ui, R.drawable.ic_replay_10, 34, 20,
        UiTheme.TEXT_PRIMARY, 0x00000000, 0, "快退 10 秒", () -> {
          cancelNextCountdown();
          if (player != null)
            player.seekBack();
          resetHideTimer();
        }));

    playPauseBtn = UiTheme.iconButton(ui, R.drawable.ic_pause, 40, 22, UiTheme.ACCENT_DARK,
        UiTheme.ACCENT, 0, "播放/暂停", () -> {
          cancelNextCountdown();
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
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 40), UiTheme.dp(ui, 40));
    ppLp.leftMargin = UiTheme.dp(ui, 4);
    ppLp.rightMargin = UiTheme.dp(ui, 4);
    actionRow.addView(playPauseBtn, ppLp);

    actionRow.addView(UiTheme.iconButton(ui, R.drawable.ic_forward_10, 34, 20,
        UiTheme.TEXT_PRIMARY, 0x00000000, 0, "快进 10 秒", () -> {
          cancelNextCountdown();
          if (player != null)
            player.seekForward();
          resetHideTimer();
        }));

    nextBtn = UiTheme.iconButton(ui, R.drawable.ic_skip_next, 34, 20, UiTheme.TEXT_PRIMARY,
        0x00000000, 0, "下一部", this::playNext);
    actionRow.addView(nextBtn);

    View midSpacer = new View(ui);
    actionRow.addView(midSpacer, new LinearLayout.LayoutParams(0, 1, 1f));

    speedBtn = UiTheme.text(ui, "1.0×", 12f, UiTheme.TEXT_PRIMARY, true);
    speedBtn.setBackground(UiTheme.interactiveBg(
        ui, 0x33FFFFFF, UiTheme.STROKE, 999, UiTheme.RIPPLE_LIGHT));
    speedBtn.setPadding(
        UiTheme.dp(ui, 9), UiTheme.dp(ui, 5), UiTheme.dp(ui, 9), UiTheme.dp(ui, 5));
    UiTheme.attachPressSpring(speedBtn);
    speedBtn.setOnClickListener(v -> showSpeedSheet());
    LinearLayout.LayoutParams spBtnLp = new LinearLayout.LayoutParams(-2, -2);
    spBtnLp.rightMargin = UiTheme.dp(ui, 4);
    actionRow.addView(speedBtn, spBtnLp);

    ImageButton subBtn = UiTheme.iconButton(ui, R.drawable.ic_subtitles, 32, 18,
        UiTheme.TEXT_PRIMARY, 0x22FFFFFF, 0, "字幕与音轨", this::showTracksSheet);
    LinearLayout.LayoutParams subLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 32), UiTheme.dp(ui, 32));
    subLp.rightMargin = UiTheme.dp(ui, 4);
    actionRow.addView(subBtn, subLp);

    ImageButton quickBmBtn = UiTheme.iconButton(ui, R.drawable.ic_bookmark, 32, 17,
        UiTheme.TEXT_PRIMARY, 0x22FFFFFF, 0, "添加书签", this::openQuickBookmark);
    quickBmBtn.setTag("quickBookmark");
    quickBmBtn.setVisibility(previewMode ? View.GONE : View.VISIBLE);
    LinearLayout.LayoutParams qbmLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 32), UiTheme.dp(ui, 32));
    qbmLp.rightMargin = UiTheme.dp(ui, 4);
    actionRow.addView(quickBmBtn, qbmLp);

    fullscreenBtn = UiTheme.iconButton(ui, R.drawable.ic_fullscreen, 34, 19,
        UiTheme.TEXT_PRIMARY, 0x22FFFFFF, 0, "全屏", () -> setFullscreen(!fullscreen));
    actionRow.addView(fullscreenBtn);

    bottomBar.addView(actionRow);
    controlsLayer.addView(bottomBar, new LinearLayout.LayoutParams(-1, -2));

    playerHost.addView(controlsLayer, new FrameLayout.LayoutParams(-1, -1));
  }

  private void buildCenterOverlays() {
    loadingPill = UiTheme.box(ui, false);
    loadingPill.setGravity(Gravity.CENTER_VERTICAL);
    loadingPill.setBackground(
        UiTheme.cardBg(ui, UiTheme.SURFACE_GLASS, 18, UiTheme.STROKE_STRONG));
    loadingPill.setPadding(
        UiTheme.dp(ui, 18), UiTheme.dp(ui, 12), UiTheme.dp(ui, 18), UiTheme.dp(ui, 12));

    ProgressBar spinner = new ProgressBar(ui);
    spinner.setIndeterminateTintList(ColorStateList.valueOf(UiTheme.ACCENT));
    LinearLayout.LayoutParams spLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 20), UiTheme.dp(ui, 20));
    spLp.rightMargin = UiTheme.dp(ui, 10);
    loadingPill.addView(spinner, spLp);

    loadingTitle = UiTheme.text(ui, "正在连接原片…", 14f, UiTheme.TEXT_PRIMARY, true);
    loadingPill.addView(loadingTitle);
    playerHost.addView(loadingPill, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

    recoveryCard = UiTheme.box(ui, true);
    recoveryCard.setGravity(Gravity.CENTER_HORIZONTAL);
    recoveryCard.setClickable(true);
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

    nextEpisodeCard = UiTheme.box(ui, true);
    nextEpisodeCard.setGravity(Gravity.CENTER_HORIZONTAL);
    nextEpisodeCard.setClickable(true);
    nextEpisodeCard.setBackground(
        UiTheme.cardBg(ui, UiTheme.SURFACE_GLASS, 18, UiTheme.STROKE_STRONG));
    nextEpisodeCard.setPadding(
        UiTheme.dp(ui, 20), UiTheme.dp(ui, 16), UiTheme.dp(ui, 20), UiTheme.dp(ui, 16));
    nextEpisodeCard.setVisibility(View.GONE);

    nextEpisodeText = UiTheme.text(ui, "", 14f, UiTheme.TEXT_PRIMARY, true);
    nextEpisodeText.setGravity(Gravity.CENTER);
    nextEpisodeText.setMaxLines(2);
    nextEpisodeText.setEllipsize(TextUtils.TruncateAt.END);
    LinearLayout.LayoutParams ntLp = new LinearLayout.LayoutParams(-2, -2);
    ntLp.bottomMargin = UiTheme.dp(ui, 12);
    nextEpisodeCard.addView(nextEpisodeText, ntLp);

    LinearLayout nextBtns = UiTheme.box(ui, false);
    nextBtns.setGravity(Gravity.CENTER);
    LinearLayout playNextNowBtn = UiTheme.pillButton(ui, "立即播放", R.drawable.ic_skip_next,
        UiTheme.ACCENT, UiTheme.ACCENT_DARK, 0, () -> {
          cancelNextCountdown();
          if (hasNext())
            switchToEpisode(playlistIndex + 1);
        });
    LinearLayout.LayoutParams pnnLp = new LinearLayout.LayoutParams(-2, -2);
    pnnLp.rightMargin = UiTheme.dp(ui, 10);
    nextBtns.addView(playNextNowBtn, pnnLp);

    LinearLayout cancelNextBtn = UiTheme.pillButton(ui, "取消", 0, UiTheme.SURFACE_ELEVATED,
        UiTheme.TEXT_SECONDARY, UiTheme.STROKE, this::cancelNextCountdown);
    nextBtns.addView(cancelNextBtn);
    nextEpisodeCard.addView(nextBtns);
    playerHost.addView(nextEpisodeCard, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

    unlockBtn = UiTheme.iconButton(ui, R.drawable.ic_unlock, 46, 22, UiTheme.TEXT_PRIMARY,
        UiTheme.SURFACE_GLASS, UiTheme.STROKE_STRONG, "解锁屏幕", () -> setLocked(false));
    unlockBtn.setVisibility(View.GONE);
    FrameLayout.LayoutParams ulLp =
        new FrameLayout.LayoutParams(-2, -2, Gravity.START | Gravity.CENTER_VERTICAL);
    ulLp.leftMargin = UiTheme.dp(ui, 18);
    playerHost.addView(unlockBtn, ulLp);
  }

  private void buildDetailSection() {
    detailScroll = new ScrollView(ui);
    detailScroll.setVerticalScrollBarEnabled(false);
    detailContent = UiTheme.box(ui, true);
    detailContent.setPadding(
        UiTheme.dp(ui, 16), UiTheme.dp(ui, 14), UiTheme.dp(ui, 16), UiTheme.dp(ui, 28));
    detailScroll.addView(detailContent, new FrameLayout.LayoutParams(-1, -2));

    LinearLayout titleRow = UiTheme.box(ui, false);
    titleRow.setGravity(Gravity.CENTER_VERTICAL);
    titleView = UiTheme.text(ui, card.optString("title"), 21f, UiTheme.TEXT_PRIMARY, true);
    titleView.setLineSpacing(UiTheme.dpF(ui, 3), 1f);
    titleRow.addView(titleView, new LinearLayout.LayoutParams(0, -2, 1f));

    fullVersionBtn = UiTheme.pillButton(ui, "播放完整版", R.drawable.ic_play, UiTheme.ACCENT,
        UiTheme.ACCENT_DARK, 0, () -> switchPreviewToFull(-1, ""));
    fullVersionBtn.setVisibility(previewMode ? View.VISIBLE : View.GONE);
    LinearLayout.LayoutParams fvLp = new LinearLayout.LayoutParams(-2, -2);
    fvLp.leftMargin = UiTheme.dp(ui, 10);
    titleRow.addView(fullVersionBtn, fvLp);
    detailContent.addView(titleRow);

    originalTitleView = UiTheme.text(ui, "", 13.5f, UiTheme.TEXT_SECONDARY, false);
    originalTitleView.setPadding(0, UiTheme.dp(ui, 4), 0, 0);
    originalTitleView.setVisibility(View.GONE);
    detailContent.addView(originalTitleView);

    specsFlow = new UiTheme.FlowLayout(ui, 8, 6);
    LinearLayout.LayoutParams sfLp = new LinearLayout.LayoutParams(-1, -2);
    sfLp.topMargin = UiTheme.dp(ui, 10);
    sfLp.bottomMargin = UiTheme.dp(ui, 16);
    detailContent.addView(specsFlow, sfLp);

    quickActionsRow = UiTheme.box(ui, false);
    HorizontalScrollView quickStrip = new HorizontalScrollView(ui);
    quickStrip.setHorizontalScrollBarEnabled(false);
    quickStrip.addView(quickActionsRow);
    LinearLayout.LayoutParams qsLp = new LinearLayout.LayoutParams(-1, -2);
    qsLp.bottomMargin = UiTheme.dp(ui, 18);
    detailContent.addView(quickStrip, qsLp);

    renderQuickActions(null);

    dynamicSections = UiTheme.box(ui, true);
    dynamicSections.addView(
        UiTheme.text(ui, "正在读取完整视频资料…", 13.5f, UiTheme.TEXT_MUTED, false));
    detailContent.addView(dynamicSections);

    root.addView(detailScroll, new LinearLayout.LayoutParams(-1, 0, 1f));
  }

  private void applySafeInsets() {
    topBar.setPadding(
        UiTheme.dp(ui, 10) + lastSafeInsets.left,
        UiTheme.dp(ui, 10) + lastSafeInsets.top,
        UiTheme.dp(ui, 10) + lastSafeInsets.right,
        UiTheme.dp(ui, 16));
    bottomBar.setPadding(
        UiTheme.dp(ui, 12) + lastSafeInsets.left,
        UiTheme.dp(ui, 14),
        UiTheme.dp(ui, 12) + lastSafeInsets.right,
        UiTheme.dp(ui, 10) + (fullscreen ? lastSafeInsets.bottom : 0));

    FrameLayout.LayoutParams ulLp = (FrameLayout.LayoutParams) unlockBtn.getLayoutParams();
    int targetLeft = UiTheme.dp(ui, 18) + lastSafeInsets.left;
    if (ulLp.leftMargin != targetLeft) {
      ulLp.leftMargin = targetLeft;
      unlockBtn.setLayoutParams(ulLp);
    }

    if (gestures != null)
      gestures.applySafeInsets(lastSafeInsets);

    detailContent.setPadding(
        UiTheme.dp(ui, 16) + lastSafeInsets.left,
        UiTheme.dp(ui, 14),
        UiTheme.dp(ui, 16) + lastSafeInsets.right,
        UiTheme.dp(ui, 28) + lastSafeInsets.bottom);

    if (!fullscreen && playerHost.getLayoutParams().height != inlineHeight())
      layoutPlayer();
  }

  private void loadDetails() {
    if (closed || ui.isFinishing() || ui.isDestroyed())
      return;
    final int dEpoch = ++detailsEpoch;
    final long videoId = card.optLong("id");
    ui.network.execute(() -> {
      try {
        JSONObject info = api.json(LanClient.API + "details/video/" + videoId, null);
        ui.runOnUiThread(() -> {
          if (closed || dEpoch != detailsEpoch)
            return;
          lastInfo = info;
          version = info.optString("version");
          String resolvedTitle = info.optString("title", card.optString("title"));
          titleView.setText(resolvedTitle);
          topTitleView.setText(resolvedTitle);
          try {
            card.put("title", resolvedTitle);
            card.put("detail", info.optString("description"));
            if (info.has("position"))
              card.put("position", info.optDouble("position"));
            if (info.has("favorite"))
              card.put("favorite", info.optBoolean("favorite"));
          } catch (JSONException ignored) {
          }

          String orig = info.optString("original_title");
          if (!orig.isEmpty() && !orig.equals(resolvedTitle)) {
            originalTitleView.setText(orig);
            originalTitleView.setVisibility(View.VISIBLE);
          } else {
            originalTitleView.setVisibility(View.GONE);
          }

          renderSpecs(info);
          renderQuickActions(info);
          renderSections(info);
          inspectOfflineCache(info);
          ui.refreshVisibleCards();
        });
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (closed || dEpoch != detailsEpoch)
            return;
          boolean missing =
              error instanceof LanClient.Failure && ((LanClient.Failure) error).status == 404;
          dynamicSections.removeAllViews();
          TextView err = UiTheme.text(ui,
              missing ? "电脑未提供该条目的完整详情，请确认原片仍在库并更新桌面端。"
                      : "未能读取完整资料，点击此处重试",
              13.5f, UiTheme.DANGER, false);
          err.setPadding(0, UiTheme.dp(ui, 8), 0, UiTheme.dp(ui, 8));
          err.setOnClickListener(v -> loadDetails());
          dynamicSections.addView(err);
        });
      }
    });
  }

  private void inspectOfflineCache(JSONObject info) {
    if (info == null || version.length() != 64 || download != null)
      return;
    long size = info.optLong("size");
    if (size <= 0)
      return;
    final int dEpoch = detailsEpoch;
    final long videoId = card.optLong("id");
    final String ver = version;
    ui.transfers.execute(() -> {
      int pct = PlaybackCache.inspectCachedPercent(
          ui.getApplicationContext(), api, videoId, ver, size);
      ui.runOnUiThread(() -> {
        if (closed || dEpoch != detailsEpoch || download != null)
          return;
        cachedPercent = pct;
        updateCacheButtonUi();
      });
    });
  }

  private void renderSpecs(JSONObject info) {
    specsFlow.removeAllViews();
    int year = info.optInt("year");
    if (year > 0)
      specsFlow.addView(specChip(String.valueOf(year)));
    int w = info.optInt("width"), h = info.optInt("height");
    if (w > 0 && h > 0)
      specsFlow.addView(specChip(w + "×" + h));
    double duration = info.optDouble("duration", card.optDouble("duration", 0));
    if (duration > 0)
      specsFlow.addView(specChip(UiTheme.clock(duration)));
    long size = info.optLong("size");
    if (size > 0)
      specsFlow.addView(specChip(UiTheme.formatBytes(size)));
    int plays = info.optInt("plays");
    if (plays > 0)
      specsFlow.addView(specChip(plays + " 次播放"));
  }

  private TextView specChip(String label) {
    TextView tv = UiTheme.text(ui, label, 12f, UiTheme.TEXT_SECONDARY, true);
    tv.setBackground(UiTheme.cardBg(ui, UiTheme.SURFACE, 8, UiTheme.STROKE));
    tv.setPadding(UiTheme.dp(ui, 9), UiTheme.dp(ui, 4), UiTheme.dp(ui, 9), UiTheme.dp(ui, 4));
    return tv;
  }

  private void renderQuickActions(JSONObject info) {
    quickActionsRow.removeAllViews();

    boolean isFav = card.optBoolean("favorite");
    View[] favRefs = addQuickAction(
        isFav ? R.drawable.ic_star_filled : R.drawable.ic_star_outline,
        isFav ? "已收藏" : "收藏", isFav, this::toggleFavorite);
    favActionIcon = (ImageView) favRefs[0];
    favActionLabel = (TextView) favRefs[1];
    if (isFav)
      favActionIcon.setColorFilter(UiTheme.AMBER);

    if (info != null) {
      boolean watched = info.optBoolean("watched");
      addQuickAction(R.drawable.ic_eye, watched ? "已看" : "标为已看", watched, () -> {
        JSONObject body = new JSONObject();
        try {
          body.put("watched", !watched);
        } catch (JSONException ignored) {
        }
        DetailSheets.submitAction(ui, api, card, "watched", body, this::loadDetails);
      });

      boolean hasRating = !info.isNull("rating");
      String ratingLabel = hasRating ? info.optString("rating") + " 分" : "评分";
      addQuickAction(R.drawable.ic_star_filled, ratingLabel, hasRating,
          () -> DetailSheets.showRatingSheet(ui, api, card, info, this::loadDetails));

      addQuickAction(R.drawable.ic_tag, "标签", false,
          () -> DetailSheets.showTagSheet(ui, api, card, info, this::loadDetails));

      if (info.optBoolean("queue_available")) {
        addQuickAction(R.drawable.ic_queue, "待播队列", false,
            () -> DetailSheets.submitAction(ui, api, card, "queue", new JSONObject(),
                () -> ui.toast("已加入桌面待播队列")));
      }
    }

    View[] cacheRefs = addQuickAction(R.drawable.ic_download, "离线缓存", false,
        this::handleCacheButtonClick);
    cacheActionIcon = (ImageView) cacheRefs[0];
    cacheActionLabel = (TextView) cacheRefs[1];
    updateCacheButtonUi();

    if (info != null && info.has("display_title")) {
      addQuickAction(R.drawable.ic_edit, "编辑资料", false,
          () -> DetailSheets.showEditMetadataSheet(ui, api, card, info, this::loadDetails));
    }

    if (version.length() == 64) {
      addQuickAction(R.drawable.ic_trash, "删除", false, true, this::openTrashSheet);
    }

    addQuickAction(R.drawable.ic_more, "更多", false, this::showMoreSheet);
  }

  private View[] addQuickAction(
      int iconRes, String label, boolean active, Runnable onClick) {
    return addQuickAction(iconRes, label, active, false, onClick);
  }

  private View[] addQuickAction(
      int iconRes, String label, boolean active, boolean danger, Runnable onClick) {
    LinearLayout col = UiTheme.box(ui, true);
    col.setGravity(Gravity.CENTER_HORIZONTAL);
    col.setClickable(true);
    col.setFocusable(true);
    col.setPadding(UiTheme.dp(ui, 6), UiTheme.dp(ui, 2), UiTheme.dp(ui, 6), UiTheme.dp(ui, 2));
    UiTheme.attachPressSpring(col);
    col.setOnClickListener(v -> onClick.run());

    FrameLayout circle = new FrameLayout(ui);
    int bg = danger ? UiTheme.DANGER_SOFT : (active ? UiTheme.ACCENT_SOFT : UiTheme.SURFACE);
    int stroke = danger ? UiTheme.DANGER : (active ? UiTheme.ACCENT : UiTheme.STROKE);
    int iconColor = danger ? UiTheme.DANGER : (active ? UiTheme.ACCENT : UiTheme.TEXT_PRIMARY);
    int textColor = danger ? UiTheme.DANGER : (active ? UiTheme.ACCENT : UiTheme.TEXT_SECONDARY);
    circle.setBackground(UiTheme.interactiveBg(ui, bg, stroke, 999, UiTheme.RIPPLE_LIGHT));
    ImageView icon = UiTheme.icon(ui, iconRes, 20, iconColor);
    circle.addView(icon, new FrameLayout.LayoutParams(
        UiTheme.dp(ui, 20), UiTheme.dp(ui, 20), Gravity.CENTER));

    LinearLayout.LayoutParams cLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 46), UiTheme.dp(ui, 46));
    cLp.bottomMargin = UiTheme.dp(ui, 6);
    col.addView(circle, cLp);

    TextView tv = UiTheme.text(ui, label, 11.5f, textColor, active);
    tv.setSingleLine(true);
    col.addView(tv);

    LinearLayout.LayoutParams itemLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 68), -2);
    quickActionsRow.addView(col, itemLp);
    return new View[] {icon, tv};
  }

  private void renderSections(JSONObject info) {
    dynamicSections.removeAllViews();

    String desc = info.optString("description");
    if (!desc.isEmpty()) {
      addSectionHeader("简介", null, null);
      TextView descTv = UiTheme.text(ui, desc, 14f, UiTheme.TEXT_SECONDARY, false);
      descTv.setLineSpacing(UiTheme.dpF(ui, 4), 1f);
      descTv.setMaxLines(4);
      descTv.setEllipsize(TextUtils.TruncateAt.END);
      final boolean[] expanded = {false};
      descTv.setOnClickListener(v -> {
        expanded[0] = !expanded[0];
        descTv.setMaxLines(expanded[0] ? Integer.MAX_VALUE : 4);
      });
      LinearLayout.LayoutParams dLp = new LinearLayout.LayoutParams(-1, -2);
      dLp.bottomMargin = UiTheme.dp(ui, 18);
      dynamicSections.addView(descTv, dLp);
    }

    JSONArray tags = info.optJSONArray("tags");
    addSectionHeader("标签", "＋ 管理标签",
        () -> DetailSheets.showTagSheet(ui, api, card, info, this::loadDetails));
    UiTheme.FlowLayout tagFlow = new UiTheme.FlowLayout(ui, 8, 8);
    if (tags != null && tags.length() > 0) {
      for (int i = 0; i < tags.length(); i++) {
        JSONObject tag = tags.optJSONObject(i);
        if (tag == null)
          continue;
        int color = UiTheme.SURFACE;
        try {
          color = (Color.parseColor(tag.optString("color")) & 0x00FFFFFF) | 0x55000000;
        } catch (Exception ignored) {
        }
        tagFlow.addView(UiTheme.pillButton(ui, tag.optString("name"), 0, color,
            UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> {
              if (player != null)
                player.pause();
              ui.browseEntity("tag", tag);
            }));
      }
    } else {
      tagFlow.addView(UiTheme.text(ui, "暂无标签，点击右上角管理", 13f, UiTheme.TEXT_MUTED, false));
    }
    LinearLayout.LayoutParams tfLp = new LinearLayout.LayoutParams(-1, -2);
    tfLp.bottomMargin = UiTheme.dp(ui, 18);
    dynamicSections.addView(tagFlow, tfLp);

    renderMarkers(info, "chapters", "章节导航", false);
    renderMarkers(info, "bookmarks", "片段书签", true);

    renderEntityRail(info, "people", "人物", "person");
    renderEntityRail(info, "collections", "所属作品集", "collection");

    renderPosterRail(info, "versions", "其他版本");
    renderPosterRail(info, "related", "相关推荐");

    JSONArray history = info.optJSONArray("history");
    if (history != null && history.length() > 0) {
      addSectionHeader("观看记录 · 最近 " + history.length() + " 次", null, null);
      LinearLayout hRow = UiTheme.box(ui, false);
      for (int i = 0; i < history.length(); i++) {
        TextView chip = specChip(history.optString(i));
        LinearLayout.LayoutParams cLp = new LinearLayout.LayoutParams(-2, -2);
        cLp.rightMargin = UiTheme.dp(ui, 8);
        hRow.addView(chip, cLp);
      }
      HorizontalScrollView hScroll = new HorizontalScrollView(ui);
      hScroll.setHorizontalScrollBarEnabled(false);
      hScroll.addView(hRow);
      LinearLayout.LayoutParams hsLp = new LinearLayout.LayoutParams(-1, -2);
      hsLp.bottomMargin = UiTheme.dp(ui, 18);
      dynamicSections.addView(hScroll, hsLp);
    }
  }

  private void renderMarkers(
      JSONObject info, String key, String label, boolean isBookmark) {
    JSONArray list = info.optJSONArray(key);
    int size = list == null ? 0 : list.length();
    if (!isBookmark && size == 0)
      return;

    String actionLabel = isBookmark && version.length() == 64 ? "＋ 在当前位置记书签" : null;
    Runnable actionRun = isBookmark && version.length() == 64 ? this::openQuickBookmark : null;

    addSectionHeader(label + (size > 0 ? " · " + size : ""), actionLabel, actionRun);
    if (size == 0) {
      TextView empty = UiTheme.text(ui, "暂无书签，可在播放器或此处添加", 13f, UiTheme.TEXT_MUTED, false);
      empty.setPadding(0, 0, 0, UiTheme.dp(ui, 16));
      dynamicSections.addView(empty);
      return;
    }

    LinearLayout row = UiTheme.box(ui, false);
    for (int i = 0; i < size; i++) {
      JSONObject m = list.optJSONObject(i);
      if (m == null)
        continue;
      boolean current = m.optBoolean("current");
      long startMs = m.optLong("start_ms");
      String title = m.optString("title");
      if (title.isEmpty())
        title = isBookmark ? "书签片段" : ("章节 " + (i + 1));

      LinearLayout cardView = UiTheme.box(ui, true);
      cardView.setClickable(true);
      cardView.setFocusable(true);
      cardView.setBackground(UiTheme.interactiveBg(
          ui, UiTheme.SURFACE, UiTheme.STROKE, 12, UiTheme.RIPPLE_LIGHT));
      cardView.setPadding(
          UiTheme.dp(ui, 12), UiTheme.dp(ui, 10), UiTheme.dp(ui, 12), UiTheme.dp(ui, 10));
      UiTheme.attachPressSpring(cardView);

      LinearLayout top = UiTheme.box(ui, false);
      top.setGravity(Gravity.CENTER_VERTICAL);
      TextView stamp = UiTheme.text(ui, UiTheme.clockMs(startMs), 12f,
          current ? UiTheme.ACCENT : UiTheme.TEXT_MUTED, true);
      stamp.setBackground(UiTheme.pillBg(
          ui, current ? UiTheme.ACCENT_SOFT : UiTheme.SURFACE_ELEVATED, 0));
      stamp.setPadding(
          UiTheme.dp(ui, 7), UiTheme.dp(ui, 2), UiTheme.dp(ui, 7), UiTheme.dp(ui, 2));
      top.addView(stamp);
      if (!current) {
        TextView stale = UiTheme.text(ui, " 原片已变", 11f, UiTheme.DANGER, false);
        top.addView(stale);
      }
      cardView.addView(top);

      TextView nameTv = UiTheme.text(ui, title, 13.5f, UiTheme.TEXT_PRIMARY, true);
      nameTv.setMaxLines(2);
      nameTv.setEllipsize(TextUtils.TruncateAt.END);
      nameTv.setPadding(0, UiTheme.dp(ui, 6), 0, 0);
      cardView.addView(nameTv);

      cardView.setOnClickListener(v -> {
        if (!current) {
          ui.toast("原片已变化，未套用旧时间");
          return;
        }
        seekToMarker(startMs);
      });

      LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(UiTheme.dp(ui, 152), -2);
      lp.rightMargin = UiTheme.dp(ui, 10);
      row.addView(cardView, lp);
    }
    HorizontalScrollView strip = new HorizontalScrollView(ui);
    strip.setHorizontalScrollBarEnabled(false);
    strip.addView(row);
    LinearLayout.LayoutParams sLp = new LinearLayout.LayoutParams(-1, -2);
    sLp.bottomMargin = UiTheme.dp(ui, 18);
    dynamicSections.addView(strip, sLp);
  }

  private void renderEntityRail(
      JSONObject info, String field, String label, String kind) {
    JSONArray list = info.optJSONArray(field);
    if (list == null || list.length() == 0)
      return;
    addSectionHeader(label, null, null);
    LinearLayout row = UiTheme.box(ui, false);
    for (int i = 0; i < list.length(); i++) {
      JSONObject item = list.optJSONObject(i);
      if (item == null)
        continue;
      String name = item.optString("name", item.optString("title"));
      LinearLayout pill = UiTheme.pillButton(ui, name, 0, UiTheme.SURFACE,
          UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> {
            if (player != null)
              player.pause();
            ui.browseEntity(kind, item);
          });
      LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
      lp.rightMargin = UiTheme.dp(ui, 8);
      row.addView(pill, lp);
    }
    HorizontalScrollView strip = new HorizontalScrollView(ui);
    strip.setHorizontalScrollBarEnabled(false);
    strip.addView(row);
    LinearLayout.LayoutParams sLp = new LinearLayout.LayoutParams(-1, -2);
    sLp.bottomMargin = UiTheme.dp(ui, 18);
    dynamicSections.addView(strip, sLp);
  }

  private void renderPosterRail(JSONObject info, String key, String label) {
    JSONArray list = info.optJSONArray(key);
    if (list == null || list.length() == 0)
      return;
    addSectionHeader(label, null, null);
    LinearLayout row = UiTheme.box(ui, false);
    for (int i = 0; i < list.length(); i++) {
      JSONObject item = list.optJSONObject(i);
      if (item == null)
        continue;
      LinearLayout cardBox = UiTheme.box(ui, true);
      cardBox.setClickable(true);
      cardBox.setFocusable(true);
      cardBox.setBackground(UiTheme.interactiveBg(
          ui, UiTheme.SURFACE, UiTheme.STROKE, 12, UiTheme.RIPPLE_LIGHT));
      cardBox.setPadding(
          UiTheme.dp(ui, 6), UiTheme.dp(ui, 6), UiTheme.dp(ui, 6), UiTheme.dp(ui, 8));
      UiTheme.attachPressSpring(cardBox);

      FrameLayout thumbFrame = new FrameLayout(ui);
      thumbFrame.setBackground(UiTheme.cardBg(ui, UiTheme.SURFACE_ELEVATED, 9, 0));
      thumbFrame.setClipToOutline(true);
      thumbFrame.setOutlineProvider(ViewOutlineProvider.BACKGROUND);

      ImageView img = new ImageView(ui);
      img.setScaleType(ImageView.ScaleType.CENTER_CROP);
      ui.images.bindThumb(img, api.asset(item, true), 9);
      thumbFrame.addView(img, new FrameLayout.LayoutParams(-1, -1));

      double dur = item.optDouble("duration", 0);
      if (dur > 0) {
        TextView durBadge = UiTheme.text(ui, UiTheme.clock(dur), 10.5f, UiTheme.TEXT_PRIMARY, true);
        durBadge.setBackground(UiTheme.pillBg(ui, 0xB805070A, 0));
        durBadge.setPadding(
            UiTheme.dp(ui, 6), UiTheme.dp(ui, 2), UiTheme.dp(ui, 6), UiTheme.dp(ui, 2));
        FrameLayout.LayoutParams dbLp =
            new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.END);
        dbLp.rightMargin = UiTheme.dp(ui, 5);
        dbLp.bottomMargin = UiTheme.dp(ui, 6);
        thumbFrame.addView(durBadge, dbLp);
      }

      double pos = item.optDouble("position", 0);
      if (pos > 1 && dur > 0) {
        View prog = new View(ui);
        prog.setBackgroundColor(UiTheme.ACCENT);
        int wPx = UiTheme.dp(ui, 136);
        int fill = (int) Math.max(2, Math.min(wPx, Math.round(wPx * (pos / dur))));
        thumbFrame.addView(prog, new FrameLayout.LayoutParams(fill, UiTheme.dp(ui, 3), Gravity.BOTTOM));
      }

      cardBox.addView(
          thumbFrame, new LinearLayout.LayoutParams(UiTheme.dp(ui, 136), UiTheme.dp(ui, 82)));

      TextView nameTv = UiTheme.text(ui, item.optString("title"), 12.5f, UiTheme.TEXT_PRIMARY, true);
      nameTv.setMaxLines(2);
      nameTv.setEllipsize(TextUtils.TruncateAt.END);
      nameTv.setPadding(UiTheme.dp(ui, 2), UiTheme.dp(ui, 6), UiTheme.dp(ui, 2), 0);
      cardBox.addView(nameTv, new LinearLayout.LayoutParams(UiTheme.dp(ui, 136), -2));

      cardBox.setOnClickListener(v -> ui.openVideoDetail(item, false));

      LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
      lp.rightMargin = UiTheme.dp(ui, 10);
      row.addView(cardBox, lp);
    }
    HorizontalScrollView strip = new HorizontalScrollView(ui);
    strip.setHorizontalScrollBarEnabled(false);
    strip.addView(row);
    LinearLayout.LayoutParams sLp = new LinearLayout.LayoutParams(-1, -2);
    sLp.bottomMargin = UiTheme.dp(ui, 18);
    dynamicSections.addView(strip, sLp);
  }

  private void addSectionHeader(String title, String actionLabel, Runnable action) {
    LinearLayout row = UiTheme.box(ui, false);
    row.setGravity(Gravity.CENTER_VERTICAL);
    row.setPadding(0, 0, 0, UiTheme.dp(ui, 10));
    TextView tv = UiTheme.text(ui, title, 16f, UiTheme.TEXT_PRIMARY, true);
    row.addView(tv, new LinearLayout.LayoutParams(0, -2, 1f));
    if (actionLabel != null && action != null) {
      TextView act = UiTheme.text(ui, actionLabel, 13f, UiTheme.ACCENT, true);
      act.setPadding(
          UiTheme.dp(ui, 10), UiTheme.dp(ui, 4), UiTheme.dp(ui, 10), UiTheme.dp(ui, 4));
      act.setBackground(UiTheme.interactiveBg(
          ui, UiTheme.ACCENT_SOFT, 0, 999, UiTheme.RIPPLE_ACCENT));
      UiTheme.attachPressSpring(act);
      act.setOnClickListener(v -> action.run());
      row.addView(act);
    }
    dynamicSections.addView(row);
  }

  private void startMediaLoad() {
    final int epEpoch = ++mediaEpoch;
    final boolean isPreview = previewMode;
    final long startOverride = pendingStartMs;
    final JSONObject targetCard = card;
    final String expectedVer = expectedVersion;

    recoveryCard.setVisibility(View.GONE);
    nextEpisodeCard.setVisibility(View.GONE);
    loadingTitle.setText("正在连接原片…");
    loadingPill.setVisibility(View.VISIBLE);

    ui.network.execute(() -> {
      try {
        PlayerMedia candidate =
            new PlayerMedia(api, targetCard, ui.getApplicationContext(), isPreview);
        ui.runOnUiThread(() -> {
          if (closed || epEpoch != mediaEpoch) {
            if (candidate.cache != null)
              candidate.cache.close();
            return;
          }
          if (!expectedVer.isEmpty() && !candidate.tag.equals("\"" + expectedVer + "\"")) {
            if (candidate.cache != null)
              candidate.cache.close();
            pendingStartMs = -1;
            expectedVersion = "";
            loadDetails();
            failed("原片已变化，已刷新详情，请重试或重新选择时间点");
            return;
          }
          pendingStartMs = -1;
          expectedVersion = "";
          prepare(candidate, isPreview, startOverride);
        });
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (!closed && epEpoch == mediaEpoch)
            failed(error.getMessage() == null ? "无法连接电脑原片" : error.getMessage());
        });
      }
    });
  }

  private void prepare(PlayerMedia source, boolean isPreview, long startOverride) {
    media = source;
    double durationSeconds = card.optDouble("duration", 0);
    boolean highBitrate =
        !isPreview && durationSeconds > 0 && source.length / durationSeconds >= 25_000_000 / 8.0;
    LanLoadControl loadControl =
        new LanLoadControl(highBitrate, Runtime.getRuntime().maxMemory());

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
          hidePosterBackdrop();
          loadingPill.setVisibility(View.GONE);
          metric("first_frame");
          updateAwake();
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
          timer.post(VideoDetailScreen.this::pausedCaption);
        }
        if (!group.cues.isEmpty())
          metric("caption_visible");
      }

      @Override
      public void onIsPlayingChanged(boolean running) {
        if (running && !played) {
          played = true;
          loadingPill.setVisibility(View.GONE);
          metric("playback_started");
        }
        updatePlayPauseButton();
        updateAwake();
        if (running) {
          cancelNextCountdown();
          resetHideTimer();
        }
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
          loadingTitle.setText(firstFrame ? "正在缓冲…" : "正在准备播放…");
          loadingPill.setVisibility(View.VISIBLE);
        } else if (state == Player.STATE_READY || state == Player.STATE_ENDED) {
          loadingPill.setVisibility(View.GONE);
          if (state == Player.STATE_READY)
            updateAwake();
        }
        if (state == Player.STATE_ENDED) {
          if (isPreview) {
            recoveryText.setText("15 秒探索预览已结束");
            recoveryBtnLabel.setText("播放完整视频");
            recoveryCard.setVisibility(View.VISIBLE);
          } else if (hasNext()) {
            startNextCountdown();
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
        updateTopMeta();
      }

      @Override
      public void onPlayerError(PlaybackException error) {
        if (!isPreview && player != null && player.getCurrentPosition() > 0)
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

    long start = isPreview      ? 0
        : startOverride >= 0    ? startOverride
                                : (long) (card.optDouble("position", 0) * 1000);
    double cardDurMs = card.optDouble("duration", 0) * 1000.0;
    if (startOverride < 0 && cardDurMs > 1000.0 && start >= cardDurMs - 1000.0)
      start = 0;
    MediaItem item = source.item();
    if (isPreview) {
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
    timer.removeCallbacks(tick);
    if (foreground)
      tick.run();
  }

  private void hidePosterBackdrop() {
    if (posterBackdrop == null)
      return;
    posterBackdrop.animate().cancel();
    posterBackdrop.setTag(null);
    posterBackdrop.setVisibility(View.GONE);
  }

  private void showPosterBackdrop() {
    if (posterBackdrop == null)
      return;
    posterBackdrop.animate().cancel();
    posterBackdrop.setAlpha(1f);
    posterBackdrop.setVisibility(View.VISIBLE);
    ui.images.bindThumb(posterBackdrop, api.asset(card, true), 0);
  }

  private void releaseCurrentPlayer(boolean syncProgress) {
    cancelNextCountdown();
    timer.removeCallbacks(tick);
    timer.removeCallbacks(autoHideRunnable);
    if (gestures != null)
      gestures.resetInteraction();
    if (player != null) {
      if (syncProgress)
        sendProgress(player.getPlaybackState() == Player.STATE_ENDED);
      metric("closed");
      view.setPlayer(null);
      player.release();
      player = null;
    }
    if (media != null && media.cache != null)
      media.cache.close();
    media = null;
  }

  private void resetPlaybackState() {
    opened = SystemClock.elapsedRealtime();
    firstFrame = false;
    played = false;
    sidecarSelected = false;
    pausedText = null;
    lastSent = -1;
    stalls = 0;
    bufferStart = 0;
    bufferingMs = 0;
    lastMetric = 0;
    seekStart = 0;
    seekTarget = 0;
    videoWidth = 0;
    videoHeight = 0;
    quarterTurns = 0;
    speedBtn.setText("1.0×");
    posLabel.setText("0:00");
    durLabel.setText("0:00");
    seekBar.setValues(0, 0, 0, 0);
    updatePlayPauseButton();
  }

  private boolean hasPrev() {
    return playlistIndex > 0 && playlistIndex < playlist.size();
  }

  private boolean hasNext() {
    return playlistIndex >= 0 && playlistIndex + 1 < playlist.size();
  }

  private void updatePrevNextButtons() {
    if (prevBtn != null) {
      boolean en = hasPrev();
      prevBtn.setEnabled(en);
      prevBtn.setAlpha(en ? 1f : 0.35f);
    }
    if (nextBtn != null) {
      boolean en = hasNext();
      nextBtn.setEnabled(en);
      nextBtn.setAlpha(en ? 1f : 0.35f);
    }
  }

  private void playPrevious() {
    if (hasPrev()) {
      switchToEpisode(playlistIndex - 1);
      resetHideTimer();
    }
  }

  private void playNext() {
    if (hasNext()) {
      switchToEpisode(playlistIndex + 1);
      resetHideTimer();
    }
  }

  private void switchToEpisode(int targetIndex) {
    if (closed || targetIndex < 0 || targetIndex >= playlist.size())
      return;
    ui.dismissAllSheets();
    stopDownload();
    releaseCurrentPlayer(true);
    resetPlaybackState();

    playlistIndex = targetIndex;
    card = playlist.get(targetIndex);
    previewMode = false;
    expectedVersion = "";
    pendingStartMs = card.has("bookmark_start_ms") ? card.optLong("bookmark_start_ms", -1) : -1;
    version = "";
    lastInfo = null;
    cachedPercent = 0;

    fullVersionBtn.setVisibility(View.GONE);
    View qbm = bottomBar.findViewWithTag("quickBookmark");
    if (qbm != null)
      qbm.setVisibility(View.VISIBLE);

    topTitleView.setText(card.optString("title"));
    titleView.setText(card.optString("title"));
    originalTitleView.setVisibility(View.GONE);
    specsFlow.removeAllViews();
    dynamicSections.removeAllViews();
    dynamicSections.addView(
        UiTheme.text(ui, "正在读取完整视频资料…", 13.5f, UiTheme.TEXT_MUTED, false));
    renderQuickActions(null);
    updateTopMeta();
    updatePrevNextButtons();
    showPosterBackdrop();
    layoutPlayer();
    detailScroll.scrollTo(0, 0);

    loadDetails();
    startMediaLoad();
  }

  private void switchPreviewToFull(long startAtMs, String expectedVer) {
    if (closed)
      return;
    stopDownload();
    releaseCurrentPlayer(false);
    resetPlaybackState();
    previewMode = false;
    expectedVersion = expectedVer == null ? "" : expectedVer;
    pendingStartMs = startAtMs;
    fullVersionBtn.setVisibility(View.GONE);
    View qbm = bottomBar.findViewWithTag("quickBookmark");
    if (qbm != null)
      qbm.setVisibility(View.VISIBLE);
    updateTopMeta();
    showPosterBackdrop();
    startMediaLoad();
  }

  private void reloadMediaAt(long startAtMs, String expectedVer) {
    if (closed)
      return;
    releaseCurrentPlayer(false);
    resetPlaybackState();
    pendingStartMs = startAtMs;
    expectedVersion = expectedVer == null ? "" : expectedVer;
    showPosterBackdrop();
    startMediaLoad();
  }

  private void seekToMarker(long startMs) {
    cancelNextCountdown();
    recoveryCard.setVisibility(View.GONE);
    if (previewMode) {
      switchPreviewToFull(startMs, version);
      return;
    }
    if (player != null) {
      if (media != null && media.tag != null && media.tag.length() >= 66
          && !version.isEmpty() && !media.tag.equals("\"" + version + "\"")) {
        ui.toast("原片已变化，正在重新核验");
        reloadMediaAt(startMs, version);
        return;
      }
      player.seekTo(Math.max(0L, startMs));
      player.play();
      updateAwake();
      resetHideTimer();
    } else {
      reloadMediaAt(startMs, version);
    }
  }

  private void startNextCountdown() {
    if (!hasNext() || closed)
      return;
    timer.removeCallbacks(nextCountdownTick);
    nextCountdownRemaining = AUTO_NEXT_SECONDS;
    nextEpisodeCard.setVisibility(View.VISIBLE);
    nextCountdownTick.run();
  }

  private void updateNextCountdownText() {
    if (!hasNext())
      return;
    String nextTitle = playlist.get(playlistIndex + 1).optString("title", "下一部");
    nextEpisodeText.setText(
        "即将播放下一部 · " + nextTitle + " (" + nextCountdownRemaining + "s)");
  }

  private void cancelNextCountdown() {
    timer.removeCallbacks(nextCountdownTick);
    if (nextEpisodeCard != null)
      nextEpisodeCard.setVisibility(View.GONE);
  }

  private void updateTopMeta() {
    if (topMetaView == null)
      return;
    if (previewMode) {
      topMetaView.setText("探索预览 · 15 秒");
      topMetaView.setVisibility(View.VISIBLE);
    } else if (videoWidth > 0 && videoHeight > 0) {
      topMetaView.setText(videoWidth + " × " + videoHeight);
      topMetaView.setVisibility(View.VISIBLE);
    } else {
      topMetaView.setText("");
      topMetaView.setVisibility(View.GONE);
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
    String ver = null;
    if (media != null && media.tag != null && media.tag.length() >= 66)
      ver = media.tag.substring(1, 65);
    else if (version.length() == 64)
      ver = version;
    if (ver == null) {
      ui.toast("原片版本尚未核验，暂不能记书签");
      return;
    }
    final JSONObject targetCard = card;
    final ExoPlayer targetPlayer = player;
    long atMs = targetPlayer != null ? Math.max(0L, targetPlayer.getCurrentPosition())
                                     : Math.max(0L, Math.round(targetCard.optDouble("position", 0) * 1000.0));
    final boolean wasPlaying = targetPlayer != null && targetPlayer.getPlayWhenReady();
    if (wasPlaying)
      targetPlayer.pause();
    UiTheme.BottomSheetOverlay sheet = DetailSheets.showBookmarkSheet(ui, api, targetCard, atMs, ver, () -> {
      if (!closed && card == targetCard)
        loadDetails();
    });
    sheet.setOnDismissListener(() -> {
      if (wasPlaying && !closed && player != null && player == targetPlayer) {
        if (foreground)
          player.play();
        else
          resumeOnReturn = true;
      }
    });
  }

  private void toggleFavorite() {
    final JSONObject targetCard = card;
    boolean next = !targetCard.optBoolean("favorite");
    String endpoint = LanClient.API + "item/" + targetCard.optString("kind") + "/"
        + targetCard.optLong("id") + "/favorite";
    ui.writes.execute(() -> {
      try {
        api.json(endpoint, new JSONObject().put("favorite", next));
        ui.runOnUiThread(() -> {
          if (closed)
            return;
          try {
            targetCard.put("favorite", next);
          } catch (JSONException ignored) {
          }
          if (targetCard == card) {
            if (favActionIcon != null) {
              favActionIcon.setImageResource(
                  next ? R.drawable.ic_star_filled : R.drawable.ic_star_outline);
              favActionIcon.setColorFilter(next ? UiTheme.AMBER : UiTheme.TEXT_PRIMARY);
            }
            if (favActionLabel != null) {
              favActionLabel.setText(next ? "已收藏" : "收藏");
              favActionLabel.setTextColor(next ? UiTheme.ACCENT : UiTheme.TEXT_SECONDARY);
            }
          }
          ui.refreshVisibleCards();
        });
      } catch (Exception e) {
        ui.runOnUiThread(() -> {
          if (!closed)
            ui.toast("收藏未保存");
        });
      }
    });
  }

  private void updateCacheButtonUi() {
    if (cacheActionLabel == null || cacheActionIcon == null)
      return;
    if (download != null) {
      cacheActionLabel.setKeepScreenOn(true);
      cacheActionLabel.setText(downloadPercent >= 0 ? ("缓存中 " + downloadPercent + "%") : "准备缓存…");
      cacheActionLabel.setTextColor(UiTheme.ACCENT);
      cacheActionIcon.setColorFilter(UiTheme.ACCENT);
    } else if (cachedPercent >= 100) {
      cacheActionLabel.setKeepScreenOn(false);
      cacheActionLabel.setText("已缓存");
      cacheActionLabel.setTextColor(UiTheme.ACCENT);
      cacheActionIcon.setColorFilter(UiTheme.ACCENT);
    } else {
      cacheActionLabel.setKeepScreenOn(false);
      cacheActionLabel.setText("离线缓存");
      cacheActionLabel.setTextColor(UiTheme.TEXT_SECONDARY);
      cacheActionIcon.setColorFilter(UiTheme.TEXT_PRIMARY);
    }
  }

  private void handleCacheButtonClick() {
    if (download != null) {
      stopDownload();
      return;
    }
    if (cachedPercent >= 100) {
      ui.toast("本片已离线缓存");
      return;
    }
    DetailSheets.showConfirmSheet(ui, "离线缓存整片？",
        "可将原片缓存在手机私有目录，离开详情或切到后台会暂停，已存部分保留。下次播放仍需连接电脑核验权限。",
        "开始缓存", false, this::startDownload);
  }

  void stopDownload() {
    PlaybackCache.Download run = download;
    if (run != null) {
      run.stop();
      download = null;
      downloadPercent = -1;
      updateCacheButtonUi();
    }
  }

  private void startDownload() {
    PlaybackCache.Download run = new PlaybackCache.Download();
    download = run;
    downloadPercent = -1;
    updateCacheButtonUi();
    final JSONObject targetCard = card;
    ui.transfers.execute(() -> {
      String result;
      boolean done = false;
      try {
        if (run.stopped)
          return;
        PlayerMedia source =
            new PlayerMedia(api, targetCard, ui.getApplicationContext(), false);
        if (source.cache == null)
          throw new IOException("手机可用空间不足");
        try {
          source.cache.fill(run, percent -> ui.runOnUiThread(() -> {
            if (download == run && !closed) {
              downloadPercent = percent;
              updateCacheButtonUi();
            }
          }));
        } finally {
          source.cache.close();
        }
        done = !run.stopped;
        result = done ? "整片已缓存" : "";
      } catch (IOException error) {
        result = "缓存未完成："
            + (error.getMessage() != null && error.getMessage().startsWith("原片超过")
                    ? error.getMessage()
                    : "请检查网络和手机空间，已有部分会保留");
      }
      final String message = result;
      final boolean finished = done;
      ui.runOnUiThread(() -> {
        if (download == run && !closed) {
          download = null;
          downloadPercent = -1;
          if (finished)
            cachedPercent = 100;
          updateCacheButtonUi();
          if (!message.isEmpty())
            ui.toast(message);
        }
      });
    });
  }

  private void showMoreSheet() {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("更多操作");

    LinearLayout clearCacheBtn = UiTheme.pillButton(ui, "清除此片播放缓存", R.drawable.ic_refresh,
        UiTheme.SURFACE, UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> {
          sheet.dismiss();
          DetailSheets.showConfirmSheet(ui, "清除此片播放缓存？",
              "只清除这部手机已缓存的片段，不会修改电脑原片或播放断点。", "清除缓存", false,
              () -> {
                stopDownload();
                if (media != null && media.cache != null)
                  media.cache.foreground(false);
                final long vid = card.optLong("id");
                ui.transfers.execute(() -> {
                  try {
                    PlaybackCache.forget(ui, api, vid);
                    ui.runOnUiThread(() -> {
                      if (!closed && card.optLong("id") == vid) {
                        cachedPercent = 0;
                        updateCacheButtonUi();
                      }
                      ui.toast("此片播放缓存已清除");
                    });
                  } catch (IOException error) {
                    ui.runOnUiThread(() -> ui.toast("清除失败"));
                  }
                });
              });
        });
    LinearLayout.LayoutParams cLp = new LinearLayout.LayoutParams(-1, -2);
    cLp.bottomMargin = UiTheme.dp(ui, 10);
    sheet.body.addView(clearCacheBtn, cLp);

    if (version.length() == 64) {
      LinearLayout trashBtn = UiTheme.pillButton(ui, "删除视频", R.drawable.ic_trash,
          UiTheme.DANGER_SOFT, UiTheme.DANGER, UiTheme.DANGER, () -> {
            sheet.dismiss();
            openTrashSheet();
          });
      sheet.body.addView(trashBtn, new LinearLayout.LayoutParams(-1, -2));
    } else {
      sheet.body.addView(UiTheme.text(ui, "原片版本校验中或暂不可用，无法执行删除", 12.5f,
          UiTheme.TEXT_MUTED, false));
    }
  }

  private void openTrashSheet() {
    if (version.length() != 64) {
      ui.toast("原片版本校验中或暂不可用，稍后再试");
      return;
    }
    final JSONObject targetCard = card;
    final long targetVid = targetCard.optLong("id");
    final String targetVer = version;
    DetailSheets.showTrashSheet(ui, api, targetCard, targetVer, () -> {
      stopDownload();
      if (player != null && card == targetCard)
        player.pause();
    }, () -> {
      if (!closed && card == targetCard) {
        releaseCurrentPlayer(false);
        if (ui.isTopOverlay(this) && card.optLong("id") == targetVid)
          ui.popOverlay(true);
      }
    });
  }

  private void handleRecoveryClick() {
    if (previewMode && player != null && player.getPlaybackState() == Player.STATE_ENDED) {
      switchPreviewToFull(-1, "");
      return;
    }
    reloadMediaAt(pendingStartMs >= 0 ? pendingStartMs : -1, expectedVersion);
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
    return Math.max(UiTheme.dp(ui, 220) + lastSafeInsets.top,
        Math.min(h * 2 / 3, Math.round(w * ratio)));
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
      detailScroll.setVisibility(View.GONE);
      applyOrientation();
      decor.setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
          | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    } else {
      detailScroll.setVisibility(View.VISIBLE);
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
    applySafeInsets();
    layoutPlayer();
    root.requestApplyInsets();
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
    int targetH = fullscreen ? -1 : inlineHeight();
    ViewGroup.LayoutParams hostLp = playerHost.getLayoutParams();
    if (hostLp == null || hostLp.height != targetH)
      playerHost.setLayoutParams(new LinearLayout.LayoutParams(-1, targetH));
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
    if (previewMode || player == null || !played)
      return;
    long duration = player.getDuration();
    int pos = (int) (end ? duration : player.getCurrentPosition());
    if (duration <= 0 || pos < 0 || pos == lastSent)
      return;
    lastSent = pos;
    setLocalPosition(pos);
    final int epEpoch = mediaEpoch;
    String endpoint =
        LanClient.API + "item/" + card.optString("kind") + "/" + card.optLong("id") + "/progress";
    ui.writes.execute(() -> {
      try {
        api.json(endpoint,
            new JSONObject()
                .put("position", pos / 1000.0)
                .put("duration", duration / 1000.0)
                .put("completed", end));
        ui.runOnUiThread(ui::refreshVisibleCards);
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (!closed && epEpoch == mediaEpoch && lastSent == pos)
            lastSent = -1;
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
    // Start 128 MiB background disk reservoir only after first frame or READY; keep filling when paused in foreground.
    boolean canWarm = foreground && !closed && !previewMode
        && (firstFrame || player.getPlaybackState() == Player.STATE_READY);
    if (media != null && media.cache != null)
      media.cache.foreground(canWarm);
  }

  private void failed(String reason) {
    ui.runOnUiThread(() -> {
      if (closed)
        return;
      loadingPill.setVisibility(View.GONE);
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
    timer.removeCallbacks(tick);
    cancelNextCountdown();
    stopDownload();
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
    if (fullscreen) {
      ui.getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
          | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }
    if (player != null && resumeOnReturn) {
      resumeOnReturn = false;
      player.play();
    }
    updateAwake();
    if (!closed && player != null) {
      timer.removeCallbacks(tick);
      tick.run();
    }
    if (!closed && lastInfo != null)
      inspectOfflineCache(lastInfo);
  }

  @Override
  public void onConfigurationChanged(Configuration config) {
    layoutPlayer();
    root.requestApplyInsets();
  }

  @Override
  public void onDestroy() {
    if (closed)
      return;
    setFullscreen(false);
    onPause();
    closed = true;
    mediaEpoch++;
    detailsEpoch++;
    cancelNextCountdown();
    if (gestures != null)
      gestures.release();
    Window window = ui.getWindow();
    WindowManager.LayoutParams params = window.getAttributes();
    params.screenBrightness = initialBrightness;
    window.setAttributes(params);
    timer.removeCallbacksAndMessages(null);
    releaseCurrentPlayer(false);
  }
}
