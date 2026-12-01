package com.cineinsight.viewer;

import android.content.pm.ActivityInfo;
import android.graphics.*;
import android.os.*;
import android.view.*;
import android.widget.*;
import androidx.media3.common.*;
import androidx.media3.common.text.Cue;
import androidx.media3.common.text.CueGroup;
import androidx.media3.exoplayer.*;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.ui.*;
import java.util.Collections;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONObject;

final class ViewerDetail {
  final ViewerActivity ui;
  final LanClient api;
  final JSONObject card;
  final boolean preview, playerPage;
  final Handler timer = new Handler(Looper.getMainLooper());
  final long opened = SystemClock.elapsedRealtime();
  boolean closed, foreground = true, fullscreen, firstFrame, played;
  boolean sidecarSelected;
  boolean resumeOnReturn;
  int orientationMode, videoWidth, videoHeight;
  float initialBrightness;
  Button recovery;
  VideoInfo info;
  Button startNow;
  int quarterTurns;
  long requestedStart = -1;
  String expectedVersion = "";
  String pausedText;
  int lastSent = -1, stalls, savedOrientation, savedFlags;
  long bufferStart, bufferingMs, lastMetric;
  long lastNetworkTime, lastNetworkBytes;
  volatile long seekStart, seekTarget;
  Button favorite;
  TextView status;
  TextView throughput;
  PlayerView view;
  PlayerMedia media;
  ExoPlayer player;
  ViewerDetail(
      ViewerActivity ui, LanClient api, JSONObject card, boolean preview, boolean playerPage) {
    this.ui = ui;
    this.api = api;
    this.card = card;
    this.preview = preview;
    this.playerPage = playerPage;
    foreground = ui.resumed;
    initialBrightness = ui.getWindow().getAttributes().screenBrightness;
  }
  void show() {
    boolean isVideo = card.optString("kind").equals("video");
    LinearLayout bar = ui.box(false);
    bar.addView(ui.button("‹ 返回", ui::onBackPressed));
    favorite = ui.button(card.optBoolean("favorite") ? "★ 已收藏" : "☆ 收藏", this::favorite);
    bar.addView(favorite);
    ui.root.addView(bar);
    if (isVideo && !playerPage) {
      info = new VideoInfo(this);
      info.show();
      return;
    }
    if (preview)
      bar.addView(ui.button("播放完整视频", () -> ui.present(card, true, false)));
    if (isVideo)
      bar.addView(ui.button("画幅", () -> {
        if (view != null) {
          boolean zoom = view.getResizeMode() != AspectRatioFrameLayout.RESIZE_MODE_ZOOM;
          view.setResizeMode(zoom ? AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                                  : AspectRatioFrameLayout.RESIZE_MODE_FIT);
          ui.toast(zoom ? "填满画面（裁切）" : "适应画面（不裁切）");
        }
      }));
    if (isVideo)
      video();
    TextView title = ui.text(card.optString("title"), 20, ViewerActivity.FG);
    title.setMaxLines(2);
    ui.root.addView(title);
    status = ui.text(isVideo ? "正在连接原片…" : "正在读取图片…", 14, ViewerActivity.MUTED);
    ui.root.addView(status);
    if (isVideo) {
      throughput = ui.text("", 13, ViewerActivity.MUTED);
      ui.root.addView(throughput);
    }
    if (!isVideo)
      photo();
    String description = card.optString("detail");
    if (!description.isEmpty()) {
      TextView note = ui.text(description, 14, ViewerActivity.MUTED);
      note.setMaxLines(3);
      ui.root.addView(note);
    }
  }
  String action(String name) {
    return LanClient.API + "item/" + card.optString("kind") + "/" + card.optLong("id") + "/" + name;
  }
  void favorite() {
    boolean value = !card.optBoolean("favorite");
    favorite.setEnabled(false);
    ui.network.execute(() -> {
      try {
        api.json(action("favorite"), new JSONObject().put("favorite", value));
        ui.runOnUiThread(() -> {
          if (!closed) {
            try {
              card.put("favorite", value);
            } catch (Exception ignored) {
            }
            favorite.setText(value ? "★ 已收藏" : "☆ 收藏");
            favorite.setEnabled(true);
          }
        });
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (!closed) {
            favorite.setEnabled(true);
            ui.toast("收藏未保存");
          }
        });
      }
    });
  }
  void photo() {
    ZoomPhoto photo = new ZoomPhoto();
    ui.weight(ui.root, photo);
    ui.network.execute(() -> {
      HttpsURLConnection conn = null;
      try {
        conn = api.open(api.asset(card, false));
        api.check(conn);
        byte[] data = LanClient.bytes(conn.getInputStream(), 32 << 20);
        BitmapFactory.Options opt = new BitmapFactory.Options();
        opt.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(data, 0, data.length, opt);
        int sample = 1;
        while (Math.max(opt.outWidth, opt.outHeight) / sample > 2560) sample *= 2;
        opt.inJustDecodeBounds = false;
        opt.inSampleSize = sample;
        Bitmap image = BitmapFactory.decodeByteArray(data, 0, data.length, opt);
        if (image == null)
          throw new java.io.IOException("图片格式不支持");
        ui.runOnUiThread(() -> {
          if (!closed) {
            photo.setImageBitmap(image);
            status.setText("图片已加载 · 双指缩放，双击复位");
          }
        });
      } catch (Exception error) {
        failed(error.getMessage());
      } finally {
        if (conn != null)
          conn.disconnect();
      }
    });
  }
  final class ZoomPhoto extends ImageView {
    final ScaleGestureDetector scaleDetector;
    final GestureDetector gestures;
    float scale = 1, dx, dy;
    ZoomPhoto() {
      super(ui);
      setScaleType(ScaleType.FIT_CENTER);
      scaleDetector =
          new ScaleGestureDetector(ui, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            public boolean onScale(ScaleGestureDetector detector) {
              scale = Math.max(1, Math.min(5, scale * detector.getScaleFactor()));
              bound();
              return true;
            }
          });
      gestures = new GestureDetector(ui, new GestureDetector.SimpleOnGestureListener() {
        public boolean onDown(MotionEvent event) {
          return true;
        }
        public boolean onDoubleTap(MotionEvent event) {
          scale = 1;
          dx = dy = 0;
          bound();
          return true;
        }
        public boolean onScroll(MotionEvent first, MotionEvent last, float x, float y) {
          dx -= x;
          dy -= y;
          bound();
          return true;
        }
      });
    }
    void bound() {
      float maxX = getWidth() * (scale - 1) / 2, maxY = getHeight() * (scale - 1) / 2;
      dx = Math.max(-maxX, Math.min(dx, maxX));
      dy = Math.max(-maxY, Math.min(dy, maxY));
      invalidate();
    }
    protected void onDraw(Canvas canvas) {
      int save = canvas.save();
      canvas.translate(dx, dy);
      canvas.scale(scale, scale, getWidth() / 2f, getHeight() / 2f);
      super.onDraw(canvas);
      canvas.restoreToCount(save);
    }
    public boolean onTouchEvent(MotionEvent event) {
      scaleDetector.onTouchEvent(event);
      gestures.onTouchEvent(event);
      return true;
    }
  }
  int inlineHeight() {
    float ratio = displayRatio();
    return Math.max(ui.dp(130),
        Math.min(ui.getResources().getDisplayMetrics().heightPixels * 2 / 3,
            Math.round((ui.getResources().getDisplayMetrics().widthPixels - ui.dp(24)) * ratio)));
  }
  void video() {
    GesturePlayerView surface =
        (GesturePlayerView) ui.getLayoutInflater().inflate(R.layout.viewer_player, ui.root, false);
    view = surface;
    view.setBackgroundColor(Color.BLACK);
    view.setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING);
    view.setControllerShowTimeoutMs(3200);
    view.setShowNextButton(false);
    view.setShowPreviousButton(false);
    view.setShowRewindButton(true);
    view.setShowFastForwardButton(true);
    view.setShowSubtitleButton(true);
    View shade = view.findViewById(androidx.media3.ui.R.id.exo_controls_background);
    if (shade != null)
      shade.setBackground(new android.graphics.drawable.GradientDrawable(
          android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
          new int[] {0x65000000, 0x10000000, 0x96000000}));
    SubtitleView subtitles = view.getSubtitleView();
    if (subtitles != null) {
      ViewGroup content = (ViewGroup) subtitles.getParent();
      content.removeView(subtitles);
      view.addView(subtitles, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
      content.addOnLayoutChangeListener((part, left, top, right, bottom, oldLeft, oldTop, oldRight,
                                            oldBottom) -> {
        int width = right - left, height = bottom - top;
        if (width > 0 && height > 0
            && (width != oldRight - oldLeft || height != oldBottom - oldTop))
          subtitles.setLayoutParams(new FrameLayout.LayoutParams(width, height, Gravity.CENTER));
      });
      view.setControllerVisibilityListener((PlayerView.ControllerVisibilityListener) visibility
          -> subtitles.setPadding(0, 0, 0, visibility == View.VISIBLE ? ui.dp(85) : 0));
    }
    view.setFullscreenButtonClickListener(this::setFullscreen);
    PlaybackGestures screenTap = new PlaybackGestures(this);
    surface.gestures = screenTap;
    view.setOnTouchListener(screenTap);
    if (view.getVideoSurfaceView() != null)
      view.getVideoSurfaceView().setOnTouchListener(screenTap);
    ui.root.addView(view, new LinearLayout.LayoutParams(-1, inlineHeight()));
    LinearLayout actions = view.findViewById(androidx.media3.ui.R.id.exo_basic_controls);
    android.util.TypedValue style = new android.util.TypedValue();
    ui.getTheme().resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, style, true);
    ImageButton rotate = new ImageButton(ui);
    rotate.setBackgroundResource(style.resourceId);
    rotate.setImageResource(R.drawable.ic_rotate_left);
    rotate.setContentDescription("画面向左旋转 90°");
    rotate.setOnClickListener(clicked -> {
      quarterTurns = (quarterTurns + 1) % 4;
      layoutPlayer();
      metric("picture_rotation degrees=" + ((360 - quarterTurns * 90) % 360));
    });
    actions.addView(rotate,
        Math.max(
            0, actions.indexOfChild(view.findViewById(androidx.media3.ui.R.id.exo_fullscreen))),
        new LinearLayout.LayoutParams(ui.dp(40), -1));
    android.view.TextureView texture = (android.view.TextureView) view.getVideoSurfaceView();
    texture.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> transformPicture());
    barOrientationButton();
    recovery = ui.button("重试播放", () -> {
      if (preview && player != null && player.getPlaybackState() == Player.STATE_ENDED) {
        ui.present(card, true, false);
        return;
      }
      ui.present(
          card, true, preview, expectedVersion.isEmpty() ? -1 : requestedStart, expectedVersion);
    });
    recovery.setBackground(ui.surface(0xd020262a, 14));
    recovery.setVisibility(View.GONE);
    view.getOverlayFrameLayout().addView(
        recovery, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
    ui.network.execute(() -> {
      try {
        PlayerMedia source = new PlayerMedia(api, card, ui.getApplicationContext(), preview);
        ui.runOnUiThread(() -> {
          if (!closed) {
            if (!expectedVersion.isEmpty() && !source.tag.equals("\"" + expectedVersion + "\"")) {
              failed("原片已变化，请返回详情重新核对时间点");
              return;
            }
            prepare(source);
          }
        });
      } catch (Exception error) {
        failed(error.getMessage());
      }
    });
  }
  float displayRatio() {
    float ratio = videoWidth > 0 && videoHeight > 0 ? videoHeight / (float) videoWidth : 9f / 16f;
    return quarterTurns % 2 == 0 ? ratio : 1 / ratio;
  }
  void transformPicture() {
    if (view == null || videoWidth <= 0 || videoHeight <= 0)
      return;
    TextureView texture = (TextureView) view.getVideoSurfaceView();
    int width = texture.getWidth(), height = texture.getHeight();
    if (width == 0 || height == 0)
      return;
    Matrix matrix = new Matrix();
    if (quarterTurns % 2 == 1)
      matrix.setScale(height / (float) width, width / (float) height, width / 2f, height / 2f);
    matrix.postRotate(-90f * quarterTurns, width / 2f, height / 2f);
    texture.setTransform(matrix);
  }
  void barOrientationButton() {
    LinearLayout bar = (LinearLayout) ui.root.getChildAt(0);
    bar.addView(ui.button("屏幕方向",
        ()
            -> new android.app.AlertDialog.Builder(ui)
                .setTitle("全屏方向")
                .setSingleChoiceItems(new String[] {"跟随视频宽高", "跟随手机旋转", "横屏", "竖屏"},
                    orientationMode,
                    (dialog, which) -> {
                      orientationMode = which;
                      dialog.dismiss();
                      if (!fullscreen)
                        setFullscreen(true);
                      else
                        applyOrientation();
                    })
                .show()));
  }
  void setFullscreen(boolean enable) {
    if (fullscreen == enable || view == null)
      return;
    fullscreen = enable;
    View decor = ui.getWindow().getDecorView();
    if (enable) {
      savedOrientation = ui.getRequestedOrientation();
      savedFlags = decor.getSystemUiVisibility();
    }
    for (int index = 0; index < ui.root.getChildCount(); index++) {
      View child = ui.root.getChildAt(index);
      if (child != view)
        child.setVisibility(enable ? View.GONE : View.VISIBLE);
    }
    ui.root.setPadding(enable ? 0 : ui.dp(12), enable ? 0 : ui.dp(10), enable ? 0 : ui.dp(12),
        enable ? 0 : ui.dp(6));
    if (enable)
      applyOrientation();
    else
      ui.setRequestedOrientation(savedOrientation);
    decor.setSystemUiVisibility(enable ? View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                                       : savedFlags);
    view.setFullscreenButtonState(enable);
    layoutPlayer();
    view.post(this::layoutPlayer);
  }
  void applyOrientation() {
    int direction = orientationMode == 1 ? ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR
        : orientationMode == 3 || (orientationMode == 0 && videoHeight > videoWidth)
        ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
        : ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE;
    if (ui.getRequestedOrientation() != direction)
      ui.setRequestedOrientation(direction);
  }
  void layoutPlayer() {
    if (view != null) {
      view.setLayoutParams(new LinearLayout.LayoutParams(-1, fullscreen ? -1 : inlineHeight()));
      AspectRatioFrameLayout frame = view.findViewById(androidx.media3.ui.R.id.exo_content_frame);
      if (videoWidth > 0 && videoHeight > 0)
        frame.setAspectRatio(1 / displayRatio());
      transformPicture();
    }
  }
  void prepare(PlayerMedia source) {
    media = source;
    double durationSeconds = card.optDouble("duration", 0);
    boolean highBitrate =
        !preview && durationSeconds > 0 && source.length / durationSeconds >= 25_000_000 / 8.0;
    LanLoadControl load =
        new LanLoadControl(highBitrate, Runtime.getRuntime().maxMemory(), source, durationSeconds);
    if (highBitrate && source.cache != null) {
      startNow = ui.button("正在预读高码率原片 · 立即播放", () -> {
        load.startNow();
        startNow.setVisibility(View.GONE);
      });
      startNow.setBackground(ui.surface(0xbc141a21, 14));
      startNow.setVisibility(View.GONE);
      view.getOverlayFrameLayout().addView(
          startNow, new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL));
      timer.postDelayed(() -> {
        if (!closed && !played && player != null && player.getPlayerError() == null)
          startNow.setVisibility(View.VISIBLE);
      }, 2500);
    }
    player = new ExoPlayer.Builder(ui)
                 .setLoadControl(load)
                 .setMediaSourceFactory(new DefaultMediaSourceFactory(source.factory()))
                 .setSeekBackIncrementMs(10000)
                 .setSeekForwardIncrementMs(10000)
                 .build();
    player.setAudioAttributes(AudioAttributes.DEFAULT, true);
    player.setHandleAudioBecomingNoisy(true);
    view.setPlayer(player);
    player.addAnalyticsListener(new AnalyticsListener() {
      public void onVideoDecoderInitialized(
          EventTime event, String decoder, long initialized, long duration) {
        metric("decoder=" + decoder);
      }
    });
    player.addListener(new Player.Listener() {
      public void onRenderedFirstFrame() {
        if (!firstFrame) {
          firstFrame = true;
          metric("first_frame");
          timer.postDelayed(() -> {
            if (!closed && player.isPlaying())
              view.hideController();
          }, 2400);
        }
      }
      public void onCues(CueGroup group) {
        pausedText = null;
        if (!closed && view.getSubtitleView() != null) {
          StringBuilder spoken = new StringBuilder();
          for (Cue cue : group.cues)
            if (cue.text != null) {
              if (spoken.length() > 0)
                spoken.append('\n');
              spoken.append(cue.text);
            }
          view.getSubtitleView().setContentDescription(spoken.toString());
          timer.post(ViewerDetail.this::pausedCaption);
        }
        if (!group.cues.isEmpty())
          metric("caption_visible");
      }
      public void onIsPlayingChanged(boolean running) {
        if (running && !played) {
          played = true;
          if (startNow != null)
            startNow.setVisibility(View.GONE);
          metric("playback_started");
        }
        updateAwake();
      }
      public void onPlayWhenReadyChanged(boolean ready, int reason) {
        metric((ready ? "resume" : "pause") + " reason=" + reason);
        updateAwake();
        if (!ready)
          sendProgress(false);
      }
      public void onPlaybackParametersChanged(PlaybackParameters params) {
        metric("speed factor=" + params.speed);
      }
      public void onTracksChanged(Tracks tracks) {
        sidecarSelected = false;
        for (Tracks.Group group : tracks.getGroups())
          if (group.getType() == C.TRACK_TYPE_TEXT)
            for (int index = 0; index < group.length; index++)
              if (group.isTrackSelected(index)) {
                Format format = group.getTrackFormat(index);
                if (PlayerMedia.SIDECAR.equals(format.id)
                    || PlayerMedia.SIDECAR_LABEL.equals(format.label))
                  sidecarSelected = true;
              }
        if (!sidecarSelected && pausedText != null && view.getSubtitleView() != null) {
          view.getSubtitleView().setCues(player.getCurrentCues().cues);
          view.getSubtitleView().setContentDescription(null);
        }
        pausedText = null;
        pausedCaption();
        metric("tracks captions=" + (tracks.isTypeSelected(C.TRACK_TYPE_TEXT) ? 1 : 0));
      }
      public void onPositionDiscontinuity(
          Player.PositionInfo oldPos, Player.PositionInfo newPos, int reason) {
        if (reason == Player.DISCONTINUITY_REASON_SEEK) {
          seekTarget = newPos.positionMs;
          seekStart = SystemClock.elapsedRealtime();
          metric("seek_requested");
        }
      }
      public void onPlaybackStateChanged(int state) {
        updateAwake();
        long now = SystemClock.elapsedRealtime();
        if (state == Player.STATE_BUFFERING && firstFrame && bufferStart == 0) {
          bufferStart = now;
          stalls++;
        } else if (state != Player.STATE_BUFFERING && bufferStart != 0) {
          bufferingMs += now - bufferStart;
          bufferStart = 0;
        }
        if (state == Player.STATE_ENDED) {
          if (preview) {
            recovery.setText("预览结束 · 播放完整视频");
            recovery.setVisibility(View.VISIBLE);
          }
          metric("completed");
          sendProgress(true);
        }
      }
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
        status.setText(
            (preview ? "探索预览" : "局域网原片") + " · " + size.width + " × " + size.height);
      }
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
    if (start >= card.optDouble("duration") * 1000 - 1000)
      start = 0;
    MediaItem item = source.item();
    if (preview)
      item = item.buildUpon()
                 .setClippingConfiguration(
                     new MediaItem.ClippingConfiguration.Builder().setEndPositionMs(15000).build())
                 .build();
    player.setMediaItem(item, Math.max(0, start));
    resumeOnReturn = !foreground;
    player.setPlayWhenReady(foreground);
    player.prepare();
    if (media.subtitleFailed)
      ui.toast("外挂字幕未能加载，仍可播放原片");
    tick.run();
  }
  final Runnable tick = new Runnable() {
    public void run() {
      if (closed || player == null)
        return;
      long now = SystemClock.elapsedRealtime();
      if (now - lastNetworkTime >= 2000 && throughput != null) {
        long bytes = media.bytes.get();
        double rate =
            lastNetworkTime == 0 ? 0 : (bytes - lastNetworkBytes) * .008 / (now - lastNetworkTime);
        throughput.setText(
            String.format(java.util.Locale.ROOT, "网络 %.1f Mbps  ·  可播缓冲 %.1f 秒  ·  %s", rate,
                player.getTotalBufferedDuration() / 1000.,
                media.cache == null ? "未使用磁盘缓存"
                                    : String.format(java.util.Locale.ROOT, "已复用 %.1f MiB",
                                          media.cache.hits.get() / 1048576.)));
        lastNetworkTime = now;
        lastNetworkBytes = bytes;
      }
      pausedCaption();
      if (player.isPlaying() && now - lastMetric >= 5000) {
        lastMetric = now;
        metric("playing");
      }
      timer.postDelayed(this, 250);
    }
  };
  void pausedCaption() {
    if (closed || player == null || player.getPlayWhenReady() || !sidecarSelected
        || view.getSubtitleView() == null) {
      pausedText = null;
      return;
    }
    String text = media.textAt(player.getCurrentPosition());
    if (text.equals(pausedText))
      return;
    pausedText = text;
    view.getSubtitleView().setCues(text.isEmpty()
            ? Collections.emptyList()
            : Collections.singletonList(new Cue.Builder().setText(text).build()));
    view.getSubtitleView().setContentDescription(text);
  }
  void metric(String event) {
    if (player == null)
      return;
    DecoderCounters stats = player.getVideoDecoderCounters();
    if (stats != null)
      stats.ensureUpdated();
    android.util.Log.i("CineInsightPerf",
        event + " elapsed_ms=" + (SystemClock.elapsedRealtime() - opened) + " position_ms="
            + player.getCurrentPosition() + " bytes=" + media.bytes + " ranges=" + media.ranges
            + " rendered=" + (stats == null ? 0 : stats.renderedOutputBufferCount)
            + " dropped=" + (stats == null ? 0 : stats.droppedBufferCount) + " stalls=" + stalls
            + " buffering_ms=" + bufferingMs
            + " cache_read=" + (media.cache == null ? 0 : media.cache.hits.get())
            + " buffered_ms=" + player.getTotalBufferedDuration());
  }
  void sendProgress(boolean end) {
    if (preview || player == null || !played)
      return;
    long duration = player.getDuration();
    int pos = (int) (end ? duration : player.getCurrentPosition());
    if (duration <= 0 || pos < 0 || pos == lastSent)
      return;
    lastSent = pos;
    setLocalPosition(pos);
    ui.writes.execute(() -> {
      try {
        api.json(action("progress"),
            new JSONObject()
                .put("position", pos / 1000.)
                .put("duration", duration / 1000.)
                .put("completed", end));
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (!closed)
            ui.toast("播放进度未同步");
        });
      }
    });
  }
  void failed(String reason) {
    ui.runOnUiThread(() -> {
      if (!closed) {
        status.setText("无法打开：" + reason);
        if (view != null) {
          if (startNow != null)
            startNow.setVisibility(View.GONE);
          view.setCustomErrorMessage(reason);
          recovery.setVisibility(View.VISIBLE);
          view.showController();
        }
      }
    });
  }
  void pause() {
    if (info != null)
      info.stopDownload();
    if (!foreground)
      return;
    foreground = false;
    if (player != null) {
      resumeOnReturn = player.getPlayWhenReady() && player.getPlaybackState() != Player.STATE_ENDED
          && player.getPlayerError() == null;
      player.pause();
      sendProgress(player.getPlaybackState() == Player.STATE_ENDED);
    }
  }
  void setLocalPosition(long ms) {
    try {
      card.put("position", ms / 1000.);
    } catch (org.json.JSONException ignored) {
    }
  }
  void updateAwake() {
    if (player == null || closed)
      return;
    boolean active = foreground && player.getPlayWhenReady()
        && player.getPlaybackState() != Player.STATE_ENDED && player.getPlayerError() == null;
    view.setKeepScreenOn(active);
    if (media.cache != null)
      media.cache.foreground(active);
  }
  void resume() {
    foreground = true;
    if (player != null && resumeOnReturn) {
      resumeOnReturn = false;
      player.play();
    }
    updateAwake();
  }
  void close() {
    if (closed)
      return;
    setFullscreen(false);
    pause();
    closed = true;
    if (media != null && media.cache != null)
      media.cache.close();
    if (playerPage) {
      Window window = ui.getWindow();
      WindowManager.LayoutParams params = window.getAttributes();
      params.screenBrightness = initialBrightness;
      window.setAttributes(params);
    }
    timer.removeCallbacksAndMessages(null);
    if (player != null) {
      metric("closed");
      view.setPlayer(null);
      player.release();
      player = null;
    }
  }
}
