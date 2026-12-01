package com.cineinsight.viewer;

import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewOutlineProvider;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class VideoDetailScreen implements ViewerActivity.OverlayScreen {
  final ViewerActivity ui;
  final LanClient api;
  final JSONObject card;
  private final boolean fromExplore;

  private boolean closed;
  private boolean foreground;
  private String version = "";
  private JSONObject lastInfo;

  private PlaybackCache.Download download;
  private PlayerMedia warmMedia;
  private boolean warmCancelled;
  private boolean warmAttempted;

  private final FrameLayout root;
  private final ScrollView scroll;
  private final LinearLayout body;
  private ImageButton favButton;
  private ImageButton moreButton;
  private TextView titleView;
  private TextView originalTitleView;
  private UiTheme.FlowLayout specsFlow;
  private FrameLayout playBtnFrame;
  private TextView playBtnLabel;
  private View playProgressBar;
  private View playProgressBg;
  private LinearLayout previewBtn;
  private LinearLayout quickActionsRow;
  private LinearLayout dynamicSections;
  private TextView cacheActionLabel;
  private ImageView cacheActionIcon;

  VideoDetailScreen(
      ViewerActivity ui, LanClient api, JSONObject card, boolean fromExplore) {
    this.ui = ui;
    this.api = api;
    this.card = card;
    this.fromExplore = fromExplore;
    this.foreground = ui.resumed;

    root = new FrameLayout(ui);
    root.setBackgroundColor(UiTheme.BG);
    root.setClickable(true);

    scroll = new ScrollView(ui);
    scroll.setVerticalScrollBarEnabled(false);
    body = UiTheme.box(ui, true);
    scroll.addView(body, new FrameLayout.LayoutParams(-1, -2));
    root.addView(scroll, new FrameLayout.LayoutParams(-1, -1));

    buildHeroHeader();
    buildPrimarySection();
    load();
  }

  private void buildHeroHeader() {
    FrameLayout hero = new FrameLayout(ui);
    hero.setBackgroundColor(UiTheme.SURFACE);

    ImageView poster = new ImageView(ui);
    poster.setScaleType(ImageView.ScaleType.CENTER_CROP);
    ui.images.bindThumb(poster, api.asset(card, true), 0);
    hero.addView(poster, new FrameLayout.LayoutParams(-1, -1));

    View topScrim = new View(ui);
    topScrim.setBackground(UiTheme.gradient(GradientDrawable.Orientation.TOP_BOTTOM,
        new int[] {0xB805070A, 0x3305070A, 0x0005070A}, 0));
    hero.addView(topScrim, new FrameLayout.LayoutParams(-1, UiTheme.dp(ui, 92), Gravity.TOP));

    View bottomScrim = new View(ui);
    bottomScrim.setBackground(UiTheme.gradient(GradientDrawable.Orientation.BOTTOM_TOP,
        new int[] {UiTheme.BG, 0xCC0A0D12, 0x330A0D12, 0x000A0D12}, 0));
    hero.addView(
        bottomScrim, new FrameLayout.LayoutParams(-1, UiTheme.dp(ui, 130), Gravity.BOTTOM));

    LinearLayout topBar = UiTheme.box(ui, false);
    topBar.setGravity(Gravity.CENTER_VERTICAL);
    topBar.setPadding(
        UiTheme.dp(ui, 14), UiTheme.dp(ui, 12), UiTheme.dp(ui, 14), UiTheme.dp(ui, 12));

    topBar.addView(UiTheme.iconButton(ui, R.drawable.ic_back, 40, 22, UiTheme.TEXT_PRIMARY,
        0x66141A23, UiTheme.STROKE, "返回", () -> ui.popOverlay(false)));

    View spacer = new View(ui);
    topBar.addView(spacer, new LinearLayout.LayoutParams(0, 1, 1f));

    boolean fav = card.optBoolean("favorite");
    favButton = UiTheme.iconButton(ui,
        fav ? R.drawable.ic_star_filled : R.drawable.ic_star_outline, 40, 20,
        fav ? UiTheme.AMBER : UiTheme.TEXT_PRIMARY, 0x66141A23, UiTheme.STROKE,
        fav ? "★ 已收藏" : "☆ 收藏", this::toggleFavorite);
    LinearLayout.LayoutParams favLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 40), UiTheme.dp(ui, 40));
    favLp.rightMargin = UiTheme.dp(ui, 10);
    topBar.addView(favButton, favLp);

    moreButton = UiTheme.iconButton(ui, R.drawable.ic_more, 40, 20, UiTheme.TEXT_PRIMARY,
        0x66141A23, UiTheme.STROKE, "更多操作", this::showMoreSheet);
    topBar.addView(moreButton);

    hero.addView(topBar, new FrameLayout.LayoutParams(-1, -2, Gravity.TOP));
    body.addView(hero, new LinearLayout.LayoutParams(-1, UiTheme.dp(ui, 250)));
  }

  private void buildPrimarySection() {
    LinearLayout content = UiTheme.box(ui, true);
    content.setPadding(
        UiTheme.dp(ui, 16), UiTheme.dp(ui, 4), UiTheme.dp(ui, 16), UiTheme.dp(ui, 28));

    titleView = UiTheme.text(ui, card.optString("title"), 24f, UiTheme.TEXT_PRIMARY, true);
    titleView.setLineSpacing(UiTheme.dpF(ui, 3), 1f);
    content.addView(titleView);

    originalTitleView = UiTheme.text(ui, "", 13.5f, UiTheme.TEXT_SECONDARY, false);
    originalTitleView.setPadding(0, UiTheme.dp(ui, 4), 0, 0);
    originalTitleView.setVisibility(View.GONE);
    content.addView(originalTitleView);

    specsFlow = new UiTheme.FlowLayout(ui, 8, 6);
    LinearLayout.LayoutParams sfLp = new LinearLayout.LayoutParams(-1, -2);
    sfLp.topMargin = UiTheme.dp(ui, 10);
    sfLp.bottomMargin = UiTheme.dp(ui, 16);
    content.addView(specsFlow, sfLp);

    // Primary CTA Row
    LinearLayout ctaRow = UiTheme.box(ui, false);
    ctaRow.setGravity(Gravity.CENTER_VERTICAL);

    playBtnFrame = new FrameLayout(ui);
    playBtnFrame.setClickable(true);
    playBtnFrame.setFocusable(true);
    playBtnFrame.setBackground(
        UiTheme.interactiveBg(ui, UiTheme.ACCENT, 0, 14, 0x33000000));
    playBtnFrame.setClipToOutline(true);
    playBtnFrame.setOutlineProvider(ViewOutlineProvider.BACKGROUND);
    UiTheme.attachPressSpring(playBtnFrame);
    playBtnFrame.setOnClickListener(v -> startPlayback(false, -1, ""));

    LinearLayout playInner = UiTheme.box(ui, false);
    playInner.setGravity(Gravity.CENTER);
    playInner.setPadding(
        UiTheme.dp(ui, 16), UiTheme.dp(ui, 13), UiTheme.dp(ui, 16), UiTheme.dp(ui, 13));
    ImageView playIcon = UiTheme.icon(ui, R.drawable.ic_play, 20, UiTheme.ACCENT_DARK);
    LinearLayout.LayoutParams piLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 20), UiTheme.dp(ui, 20));
    piLp.rightMargin = UiTheme.dp(ui, 8);
    playInner.addView(playIcon, piLp);
    playBtnLabel = UiTheme.text(ui, "播放原片", 15.5f, UiTheme.ACCENT_DARK, true);
    playInner.addView(playBtnLabel);
    playBtnFrame.addView(playInner, new FrameLayout.LayoutParams(-1, -2));

    playProgressBg = new View(ui);
    playProgressBg.setBackgroundColor(0x28000000);
    playProgressBg.setVisibility(View.GONE);
    playBtnFrame.addView(
        playProgressBg, new FrameLayout.LayoutParams(-1, UiTheme.dp(ui, 3), Gravity.BOTTOM));

    playProgressBar = new View(ui);
    playProgressBar.setBackgroundColor(UiTheme.ACCENT_DARK);
    playProgressBar.setVisibility(View.GONE);
    playBtnFrame.addView(
        playProgressBar, new FrameLayout.LayoutParams(0, UiTheme.dp(ui, 3), Gravity.BOTTOM));

    ctaRow.addView(playBtnFrame, new LinearLayout.LayoutParams(0, -2, 1f));

    if (fromExplore) {
      previewBtn = UiTheme.pillButton(ui, "预览 15 秒", R.drawable.ic_play, UiTheme.SURFACE_ELEVATED,
          UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> startPlayback(true, -1, ""));
      LinearLayout.LayoutParams pvLp = new LinearLayout.LayoutParams(-2, -1);
      pvLp.leftMargin = UiTheme.dp(ui, 10);
      ctaRow.addView(previewBtn, pvLp);
    }

    LinearLayout.LayoutParams ctaLp = new LinearLayout.LayoutParams(-1, -2);
    ctaLp.bottomMargin = UiTheme.dp(ui, 16);
    content.addView(ctaRow, ctaLp);

    // Quick Actions Strip
    quickActionsRow = UiTheme.box(ui, false);
    HorizontalScrollView quickStrip = new HorizontalScrollView(ui);
    quickStrip.setHorizontalScrollBarEnabled(false);
    quickStrip.addView(quickActionsRow);
    LinearLayout.LayoutParams qsLp = new LinearLayout.LayoutParams(-1, -2);
    qsLp.bottomMargin = UiTheme.dp(ui, 18);
    content.addView(quickStrip, qsLp);

    dynamicSections = UiTheme.box(ui, true);
    dynamicSections.addView(
        UiTheme.text(ui, "正在读取完整视频资料…", 13.5f, UiTheme.TEXT_MUTED, false));
    content.addView(dynamicSections);

    body.addView(content);
  }

  private void startPlayback(boolean preview, long startMs, String expectedVer) {
    PlayerMedia warmed = null;
    if (!preview && startMs < 0)
      warmed = takeWarmMedia();
    else
      disposeWarmMedia();
    ui.openPlayer(card, preview, startMs, expectedVer, warmed);
  }

  private void startSilentPrewarm(JSONObject info) {
    if (warmAttempted || closed || !foreground || download != null || version.length() != 64
        || ui.isFinishing() || ui.isDestroyed())
      return;
    warmAttempted = true;
    warmCancelled = false;
    final double pos = card.optDouble("position", info.optDouble("position", 0));
    final double duration = info.optDouble("duration", 0);
    ui.transfers.execute(() -> {
      try {
        PlayerMedia source =
            new PlayerMedia(api, card, ui.getApplicationContext(), false);
        ui.runOnUiThread(() -> {
          if (closed || !foreground || warmCancelled || download != null || warmMedia != null
              || ui.isFinishing() || ui.isDestroyed()) {
            if (source.cache != null)
              source.cache.close();
            return;
          }
          if (source.cache != null) {
            long byteOffset = 0;
            if (duration > 0 && pos > 1 && pos < duration - 1)
              byteOffset = Math.round((pos / duration) * source.length);
            source.cache.warmStart(byteOffset);
          }
          warmMedia = source;
        });
      } catch (Exception ignored) {
      }
    });
  }

  private PlayerMedia takeWarmMedia() {
    warmCancelled = true;
    PlayerMedia m = warmMedia;
    warmMedia = null;
    return m;
  }

  private void disposeWarmMedia() {
    warmCancelled = true;
    PlayerMedia m = warmMedia;
    warmMedia = null;
    if (m != null && m.cache != null)
      m.cache.close();
  }

  void load() {
    if (closed || ui.isFinishing() || ui.isDestroyed())
      return;
    ui.network.execute(() -> {
      try {
        JSONObject info =
            api.json(LanClient.API + "details/video/" + card.optLong("id"), null);
        ui.runOnUiThread(() -> {
          if (closed)
            return;
          lastInfo = info;
          version = info.optString("version");
          String resolvedTitle = info.optString("title", card.optString("title"));
          titleView.setText(resolvedTitle);
          try {
            card.put("title", resolvedTitle);
            card.put("detail", info.optString("description"));
            if (info.has("position"))
              card.put("position", info.optDouble("position"));
            if (info.has("favorite"))
              card.put("favorite", info.optBoolean("favorite"));
          } catch (JSONException ignored) {
          }
          updateFavIcon(card.optBoolean("favorite"));

          String orig = info.optString("original_title");
          if (!orig.isEmpty() && !orig.equals(resolvedTitle)) {
            originalTitleView.setText(orig);
            originalTitleView.setVisibility(View.VISIBLE);
          } else {
            originalTitleView.setVisibility(View.GONE);
          }

          renderSpecs(info);
          renderPlayCta(info);
          renderQuickActions(info);
          renderSections(info);
          ui.refreshVisibleCards();
          startSilentPrewarm(info);
        });
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (closed)
            return;
          boolean missing =
              error instanceof LanClient.Failure && ((LanClient.Failure) error).status == 404;
          dynamicSections.removeAllViews();
          TextView err = UiTheme.text(ui,
              missing ? "电脑未提供该条目的完整详情，请确认原片仍在库并更新桌面端。"
                      : "未能读取完整资料，点击此处重试",
              13.5f, UiTheme.DANGER, false);
          err.setPadding(0, UiTheme.dp(ui, 8), 0, UiTheme.dp(ui, 8));
          err.setOnClickListener(v -> load());
          dynamicSections.addView(err);
        });
      }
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

  private void renderPlayCta(JSONObject info) {
    double pos = card.optDouble("position", info.optDouble("position", 0));
    double duration = info.optDouble("duration", card.optDouble("duration", 0));
    if (pos > 1 && duration > 0 && pos < duration - 1) {
      playBtnLabel.setText("继续播放 · " + UiTheme.clock(pos));
      playProgressBg.setVisibility(View.VISIBLE);
      playProgressBar.setVisibility(View.VISIBLE);
      playBtnFrame.post(() -> {
        int totalW = playBtnFrame.getWidth();
        if (totalW > 0) {
          int fillW = (int) Math.max(0, Math.min(totalW, Math.round(totalW * (pos / duration))));
          playProgressBar.setLayoutParams(
              new FrameLayout.LayoutParams(fillW, UiTheme.dp(ui, 3), Gravity.BOTTOM));
        }
      });
    } else {
      playBtnLabel.setText("播放原片");
      playProgressBg.setVisibility(View.GONE);
      playProgressBar.setVisibility(View.GONE);
    }
  }

  private void renderQuickActions(JSONObject info) {
    quickActionsRow.removeAllViews();
    boolean watched = info.optBoolean("watched");
    addQuickAction(R.drawable.ic_eye, watched ? "已看" : "标为已看", watched, () -> {
      JSONObject body = new JSONObject();
      try {
        body.put("watched", !watched);
      } catch (JSONException ignored) {
      }
      DetailSheets.submitAction(ui, api, card, "watched", body, this::load);
    });

    boolean hasRating = !info.isNull("rating");
    String ratingLabel = hasRating ? info.optString("rating") + " 分" : "评分";
    addQuickAction(R.drawable.ic_star_filled, ratingLabel, hasRating,
        () -> DetailSheets.showRatingSheet(ui, api, card, info, this::load));

    addQuickAction(R.drawable.ic_tag, "标签", false,
        () -> DetailSheets.showTagSheet(ui, api, card, info, this::load));

    if (info.optBoolean("queue_available")) {
      addQuickAction(R.drawable.ic_queue, "待播队列", false,
          () -> DetailSheets.submitAction(ui, api, card, "queue", new JSONObject(),
              () -> ui.toast("已加入桌面待播队列")));
    }

    View[] cacheRefs = addQuickAction(R.drawable.ic_download,
        download != null ? "正在缓存" : "缓存整片", download != null,
        this::handleCacheButtonClick);
    cacheActionIcon = (ImageView) cacheRefs[0];
    cacheActionLabel = (TextView) cacheRefs[1];

    if (info.has("display_title")) {
      addQuickAction(R.drawable.ic_edit, "编辑资料", false,
          () -> DetailSheets.showEditMetadataSheet(ui, api, card, info, this::load));
    }
  }

  private View[] addQuickAction(
      int iconRes, String label, boolean active, Runnable onClick) {
    LinearLayout col = UiTheme.box(ui, true);
    col.setGravity(Gravity.CENTER_HORIZONTAL);
    col.setClickable(true);
    col.setFocusable(true);
    col.setPadding(UiTheme.dp(ui, 6), UiTheme.dp(ui, 2), UiTheme.dp(ui, 6), UiTheme.dp(ui, 2));
    UiTheme.attachPressSpring(col);
    col.setOnClickListener(v -> onClick.run());

    FrameLayout circle = new FrameLayout(ui);
    circle.setBackground(UiTheme.interactiveBg(ui,
        active ? UiTheme.ACCENT_SOFT : UiTheme.SURFACE,
        active ? UiTheme.ACCENT : UiTheme.STROKE, 999, UiTheme.RIPPLE_LIGHT));
    ImageView icon = UiTheme.icon(
        ui, iconRes, 20, active ? UiTheme.ACCENT : UiTheme.TEXT_PRIMARY);
    circle.addView(icon, new FrameLayout.LayoutParams(
        UiTheme.dp(ui, 20), UiTheme.dp(ui, 20), Gravity.CENTER));

    LinearLayout.LayoutParams cLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 46), UiTheme.dp(ui, 46));
    cLp.bottomMargin = UiTheme.dp(ui, 6);
    col.addView(circle, cLp);

    TextView tv = UiTheme.text(
        ui, label, 11.5f, active ? UiTheme.ACCENT : UiTheme.TEXT_SECONDARY, active);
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

    // Tags
    JSONArray tags = info.optJSONArray("tags");
    addSectionHeader("标签", "＋ 管理标签",
        () -> DetailSheets.showTagSheet(ui, api, card, info, this::load));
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
            UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> ui.browseEntity("tag", tag)));
      }
    } else {
      tagFlow.addView(UiTheme.text(ui, "暂无标签，点击右上角管理", 13f, UiTheme.TEXT_MUTED, false));
    }
    LinearLayout.LayoutParams tfLp = new LinearLayout.LayoutParams(-1, -2);
    tfLp.bottomMargin = UiTheme.dp(ui, 18);
    dynamicSections.addView(tagFlow, tfLp);

    // Chapters & Bookmarks
    renderMarkers(info, "chapters", "章节导航", false);
    renderMarkers(info, "bookmarks", "片段书签", true);

    // People & Collections
    renderEntityRail(info, "people", "人物", "person");
    renderEntityRail(info, "collections", "所属作品集", "collection");

    // Versions & Related
    renderPosterRail(info, "versions", "其他版本");
    renderPosterRail(info, "related", "相关推荐");

    // Recent watch history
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

    String actionLabel = isBookmark && version.length() == 64 ? "＋ 在断点记书签" : null;
    Runnable actionRun = isBookmark && version.length() == 64 ? () -> {
      long at = Math.max(0L, Math.round(card.optDouble("position", 0) * 1000.0));
      DetailSheets.showBookmarkSheet(ui, api, card, at, version, this::load);
    } : null;

    addSectionHeader(label + (size > 0 ? " · " + size : ""), actionLabel, actionRun);
    if (size == 0) {
      TextView empty = UiTheme.text(ui, "暂无书签，可在播放器或断点处添加", 13f, UiTheme.TEXT_MUTED, false);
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
        startPlayback(false, startMs, version);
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
          UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> ui.browseEntity(kind, item));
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

  private void updateFavIcon(boolean favorite) {
    favButton.setImageResource(favorite ? R.drawable.ic_star_filled : R.drawable.ic_star_outline);
    favButton.setColorFilter(favorite ? UiTheme.AMBER : UiTheme.TEXT_PRIMARY);
    favButton.setContentDescription(favorite ? "★ 已收藏" : "☆ 收藏");
  }

  private void toggleFavorite() {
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
          } catch (JSONException ignored) {
          }
          updateFavIcon(next);
          favButton.setEnabled(true);
          ui.refreshVisibleCards();
        });
      } catch (Exception e) {
        ui.runOnUiThread(() -> {
          if (!closed) {
            favButton.setEnabled(true);
            ui.toast("收藏未保存");
          }
        });
      }
    });
  }

  private void handleCacheButtonClick() {
    if (download != null) {
      stopDownload();
      return;
    }
    DetailSheets.showConfirmSheet(ui, "缓存在本机？",
        "网络持续慢于片源码率时，可提前将原片缓存至手机应用私有目录；离开详情或切到后台会暂停，已存部分保留。下次播放仍需连接电脑核验权限。",
        "开始缓存", false, this::startDownload);
  }

  void stopDownload() {
    PlaybackCache.Download run = download;
    if (run != null) {
      run.stop();
      download = null;
      if (cacheActionLabel != null) {
        cacheActionLabel.setKeepScreenOn(false);
        cacheActionLabel.setText("继续缓存");
        cacheActionLabel.setTextColor(UiTheme.TEXT_SECONDARY);
      }
      if (cacheActionIcon != null)
        cacheActionIcon.setColorFilter(UiTheme.TEXT_PRIMARY);
    }
  }

  private void startDownload() {
    disposeWarmMedia();
    PlaybackCache.Download run = new PlaybackCache.Download();
    download = run;
    if (cacheActionLabel != null) {
      cacheActionLabel.setKeepScreenOn(true);
      cacheActionLabel.setText("核验原片…");
      cacheActionLabel.setTextColor(UiTheme.ACCENT);
    }
    if (cacheActionIcon != null)
      cacheActionIcon.setColorFilter(UiTheme.ACCENT);
    ui.transfers.execute(() -> {
      String result;
      try {
        if (run.stopped)
          return;
        PlayerMedia source =
            new PlayerMedia(api, card, ui.getApplicationContext(), false);
        if (source.cache == null)
          throw new IOException("手机可用空间不足");
        source.cache.fill(run, percent -> ui.runOnUiThread(() -> {
          if (download == run && !closed && cacheActionLabel != null)
            cacheActionLabel.setText("已缓存 " + percent + "%");
        }));
        result = "整片已缓存，可以播放";
      } catch (IOException error) {
        result = "缓存未完成："
            + (error.getMessage() != null && error.getMessage().startsWith("原片超过")
                    ? error.getMessage()
                    : "请检查网络和手机空间，已有部分会保留");
      }
      final String message = result;
      ui.runOnUiThread(() -> {
        if (download == run && !closed) {
          download = null;
          if (cacheActionLabel != null) {
            cacheActionLabel.setKeepScreenOn(false);
            boolean done = message.startsWith("整片已缓存");
            cacheActionLabel.setText(done ? "已缓存" : "继续缓存");
            cacheActionLabel.setTextColor(done ? UiTheme.ACCENT : UiTheme.TEXT_SECONDARY);
          }
          if (cacheActionIcon != null)
            cacheActionIcon.setColorFilter(
                message.startsWith("整片已缓存") ? UiTheme.ACCENT : UiTheme.TEXT_PRIMARY);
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
                disposeWarmMedia();
                ui.transfers.execute(() -> {
                  try {
                    PlaybackCache.forget(ui, api, card.optLong("id"));
                    ui.runOnUiThread(() -> {
                      if (cacheActionLabel != null)
                        cacheActionLabel.setText("缓存整片");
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
      LinearLayout trashBtn = UiTheme.pillButton(ui, "删除视频…", R.drawable.ic_trash,
          UiTheme.DANGER_SOFT, UiTheme.DANGER, UiTheme.DANGER, () -> {
            sheet.dismiss();
            DetailSheets.showTrashSheet(ui, api, card, version, () -> {
              stopDownload();
              disposeWarmMedia();
            }, () -> {
              if (!closed)
                ui.popOverlay(true);
            });
          });
      sheet.body.addView(trashBtn, new LinearLayout.LayoutParams(-1, -2));
    } else {
      sheet.body.addView(UiTheme.text(ui, "原片版本校验中或暂不可用，无法执行删除", 12.5f,
          UiTheme.TEXT_MUTED, false));
    }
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
  public void onPause() {
    foreground = false;
    stopDownload();
    disposeWarmMedia();
  }

  @Override
  public void onResume() {
    foreground = true;
    warmAttempted = false;
    if (lastInfo != null && !closed) {
      renderPlayCta(lastInfo);
      updateFavIcon(card.optBoolean("favorite"));
      load();
    }
  }

  @Override
  public void onConfigurationChanged(Configuration config) {}

  @Override
  public void onDestroy() {
    foreground = false;
    closed = true;
    stopDownload();
    disposeWarmMedia();
  }
}
