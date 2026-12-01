package com.cineinsight.viewer;

import android.app.Activity;
import android.app.DatePickerDialog;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Rect;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.text.TextUtils;
import android.util.AtomicFile;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.widget.AbsListView;
import android.widget.BaseAdapter;
import android.widget.FrameLayout;
import android.widget.GridView;
import android.widget.HorizontalScrollView;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Calendar;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONObject;

public final class ViewerActivity extends Activity {
  interface OverlayScreen {
    View root();
    boolean onBackPressed();
    void onPause();
    void onResume();
    void onConfigurationChanged(Configuration config);
    void onDestroy();
  }

  private static final int NAV_HOME = 0;
  private static final int NAV_DISCOVER = 1;
  private static final int NAV_EXPLORE = 2;
  private static final int NAV_LIBRARY = 3;
  private static final int NAV_MORE = 4;

  final ExecutorService network = Executors.newFixedThreadPool(3);
  final ExecutorService writes = Executors.newSingleThreadExecutor();
  final ExecutorService transfers = Executors.newSingleThreadExecutor();
  ImageStore images;

  final ArrayList<JSONObject> items = new ArrayList<>();
  private final ArrayDeque<OverlayScreen> overlayStack = new ArrayDeque<>();
  private final ArrayDeque<UiTheme.BottomSheetOverlay> activeSheets = new ArrayDeque<>();
  private final ArrayDeque<EntityReturn> entityTrail = new ArrayDeque<>();

  private final class EntityReturn {
    final JSONObject owner;
    final List<JSONObject> ownerPlaylist;
    final int ownerPlaylistIndex;
    final boolean ownerPreview;
    final String activeTab = tab;
    final String activeFilter = filter;
    final String query = term;
    final String groupName = parentName;
    final String previous = returnTab;
    final String caption = listTitle;
    final long group = parent;
    final int index = savedIndex;
    final int offset = nextOffset;
    final boolean additional = more;
    final ArrayList<JSONObject> cards = new ArrayList<>(items);

    EntityReturn(VideoDetailScreen ownerScreen) {
      if (ownerScreen != null) {
        this.owner = ownerScreen.card;
        this.ownerPlaylist = ownerScreen.playlistSnapshot();
        this.ownerPlaylistIndex = ownerScreen.currentPlaylistIndex();
        this.ownerPreview = ownerScreen.isPreviewMode();
      } else {
        this.owner = null;
        this.ownerPlaylist = null;
        this.ownerPlaylistIndex = 0;
        this.ownerPreview = false;
      }
    }

    void restore() {
      epoch++;
      tab = activeTab;
      filter = activeFilter;
      term = query;
      parentName = groupName;
      returnTab = previous;
      listTitle = caption;
      parent = group;
      savedIndex = index;
      nextOffset = offset;
      more = additional;
      loading = false;
      items.clear();
      items.addAll(cards);
      updateMainChrome();
      adapter.notifyDataSetChanged();
      grid.setSelection(savedIndex);
      showListStatus();
      if (owner != null)
        openVideoDetail(owner, ownerPreview, ownerPlaylist, ownerPlaylistIndex);
    }
  }

  LanClient client;
  private FrameLayout stageRoot;
  private LinearLayout pairStage;
  private LinearLayout mainStage;

  private LinearLayout headerBar;
  private TextView heading;
  private ImageButton backEntityBtn;
  private ImageButton searchBtn;
  private ImageButton refreshBtn;
  private LinearLayout subSegmentRow;
  private LinearLayout filterRow;
  private TextView statusText;
  private LinearLayout clearCacheChip;
  private GridView grid;
  private LinearLayout loadMoreBar;
  private LinearLayout bottomNav;
  private Cards adapter;

  String tab = "home";
  String filter = "";
  String term = "";
  String parentName = "";
  String returnTab = "";
  String listTitle = "";
  String lastLibraryTab = "videos";
  String lastMoreTab = "lists";
  long parent = 0;
  int epoch;
  int columns = 2;
  int savedIndex;
  int nextOffset;
  int lastPrefetchedEnd;
  int scrollState = AbsListView.OnScrollListener.SCROLL_STATE_IDLE;
  boolean loading;
  boolean more;
  boolean resumed;

  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    getWindow().setStatusBarColor(UiTheme.BG);
    getWindow().setNavigationBarColor(UiTheme.BG);
    images = new ImageStore(this);
    stageRoot = new FrameLayout(this);
    stageRoot.setBackgroundColor(UiTheme.BG);
    setContentView(stageRoot);
    loadPair();
  }

  void loadPair() {
    try {
      client = new LanClient(
          new JSONObject(new String(
              new AtomicFile(UsbPairing.file(this)).readFully(), StandardCharsets.UTF_8)),
          this);
      images.setClient(client);
      showMainStage();
      load(false);
    } catch (Exception error) {
      client = null;
      images.setClient(null);
      showPairStage();
    }
  }

  private void showPairStage() {
    clearOverlays(false);
    if (mainStage != null)
      mainStage.setVisibility(View.GONE);
    if (pairStage == null) {
      pairStage = UiTheme.box(this, true);
      pairStage.setGravity(Gravity.CENTER);
      pairStage.setBackgroundColor(UiTheme.BG);
      pairStage.setPadding(
          UiTheme.dp(this, 24), UiTheme.dp(this, 24), UiTheme.dp(this, 24), UiTheme.dp(this, 24));

      LinearLayout card = UiTheme.box(this, true);
      card.setBackground(
          UiTheme.cardBg(this, UiTheme.SURFACE, 22, UiTheme.STROKE_STRONG));
      card.setPadding(
          UiTheme.dp(this, 24), UiTheme.dp(this, 28), UiTheme.dp(this, 24), UiTheme.dp(this, 24));

      FrameLayout emblem = new FrameLayout(this);
      emblem.setBackground(UiTheme.pillBg(this, UiTheme.ACCENT_SOFT, UiTheme.ACCENT));
      emblem.addView(UiTheme.icon(this, R.drawable.ic_play, 28, UiTheme.ACCENT),
          new FrameLayout.LayoutParams(
              UiTheme.dp(this, 28), UiTheme.dp(this, 28), Gravity.CENTER));
      LinearLayout.LayoutParams eLp =
          new LinearLayout.LayoutParams(UiTheme.dp(this, 56), UiTheme.dp(this, 56));
      eLp.bottomMargin = UiTheme.dp(this, 18);
      card.addView(emblem, eLp);

      TextView title = UiTheme.text(this, "连接析微影策", 24f, UiTheme.TEXT_PRIMARY, true);
      card.addView(title);

      TextView desc = UiTheme.text(this,
          "让手机与电脑连入同一局域网 Wi-Fi。在 Mac 上运行安卓安装脚本即可通过 USB 安全配对，也可手动导入配对文件。",
          14.5f, UiTheme.TEXT_SECONDARY, false);
      desc.setLineSpacing(UiTheme.dpF(this, 5), 1f);
      desc.setPadding(0, UiTheme.dp(this, 10), 0, UiTheme.dp(this, 22));
      card.addView(desc);

      LinearLayout retryBtn = UiTheme.pillButton(this, "重新读取 USB 配对",
          R.drawable.ic_refresh, UiTheme.ACCENT, UiTheme.ACCENT_DARK, 0, this::loadPair);
      LinearLayout.LayoutParams rLp = new LinearLayout.LayoutParams(-1, -2);
      rLp.bottomMargin = UiTheme.dp(this, 10);
      card.addView(retryBtn, rLp);

      LinearLayout importBtn = UiTheme.pillButton(this, "导入配对文件", R.drawable.ic_link,
          UiTheme.SURFACE_ELEVATED, UiTheme.TEXT_PRIMARY, UiTheme.STROKE, this::importPair);
      card.addView(importBtn, new LinearLayout.LayoutParams(-1, -2));

      int maxW = Math.min(getResources().getDisplayMetrics().widthPixels, UiTheme.dp(this, 440));
      pairStage.addView(card, new LinearLayout.LayoutParams(maxW, -2));
      pairStage.setOnApplyWindowInsetsListener((v, insets) -> {
        Rect safe = UiTheme.safeInsets(insets);
        pairStage.setPadding(UiTheme.dp(this, 24) + safe.left, UiTheme.dp(this, 24) + safe.top,
            UiTheme.dp(this, 24) + safe.right, UiTheme.dp(this, 24) + safe.bottom);
        return insets;
      });
      stageRoot.addView(pairStage, new FrameLayout.LayoutParams(-1, -1));
    } else {
      pairStage.setVisibility(View.VISIBLE);
    }
  }

  private void showMainStage() {
    if (pairStage != null)
      pairStage.setVisibility(View.GONE);
    if (mainStage == null) {
      buildMainStage();
      stageRoot.addView(mainStage, 0, new FrameLayout.LayoutParams(-1, -1));
    } else {
      mainStage.setVisibility(View.VISIBLE);
    }
    updateMainChrome();
  }

  private void buildMainStage() {
    mainStage = UiTheme.box(this, true);
    mainStage.setBackgroundColor(UiTheme.BG);

    // Top Header Bar
    headerBar = UiTheme.box(this, false);
    headerBar.setGravity(Gravity.CENTER_VERTICAL);
    headerBar.setPadding(
        UiTheme.dp(this, 16), UiTheme.dp(this, 12), UiTheme.dp(this, 14), UiTheme.dp(this, 8));

    backEntityBtn = UiTheme.iconButton(this, R.drawable.ic_back, 36, 20, UiTheme.TEXT_PRIMARY,
        UiTheme.SURFACE, UiTheme.STROKE, "返回", this::onBackPressed);
    LinearLayout.LayoutParams beLp =
        new LinearLayout.LayoutParams(UiTheme.dp(this, 36), UiTheme.dp(this, 36));
    beLp.rightMargin = UiTheme.dp(this, 10);
    backEntityBtn.setVisibility(View.GONE);
    headerBar.addView(backEntityBtn, beLp);

    heading = UiTheme.text(this, "首页", 24f, UiTheme.TEXT_PRIMARY, true);
    heading.setSingleLine(true);
    heading.setEllipsize(TextUtils.TruncateAt.END);
    headerBar.addView(heading, new LinearLayout.LayoutParams(0, -2, 1f));

    searchBtn = UiTheme.iconButton(this, R.drawable.ic_search, 38, 19, UiTheme.TEXT_PRIMARY,
        UiTheme.SURFACE, UiTheme.STROKE, "搜索", this::openSearchSheet);
    LinearLayout.LayoutParams sbLp =
        new LinearLayout.LayoutParams(UiTheme.dp(this, 38), UiTheme.dp(this, 38));
    sbLp.rightMargin = UiTheme.dp(this, 8);
    headerBar.addView(searchBtn, sbLp);

    refreshBtn = UiTheme.iconButton(this, R.drawable.ic_refresh, 38, 19, UiTheme.TEXT_PRIMARY,
        UiTheme.SURFACE, UiTheme.STROKE, "刷新", () -> load(false));
    LinearLayout.LayoutParams rbLp =
        new LinearLayout.LayoutParams(UiTheme.dp(this, 38), UiTheme.dp(this, 38));
    rbLp.rightMargin = UiTheme.dp(this, 8);
    headerBar.addView(refreshBtn, rbLp);

    ImageButton linkBtn = UiTheme.iconButton(this, R.drawable.ic_link, 38, 19, UiTheme.ACCENT,
        UiTheme.ACCENT_SOFT, UiTheme.ACCENT, "局域网连接", this::openConnectionSheet);
    headerBar.addView(linkBtn);
    mainStage.addView(headerBar);

    // Segmented Sub-Tab Row (for 片库 & 更多)
    subSegmentRow = UiTheme.box(this, false);
    subSegmentRow.setBackground(UiTheme.cardBg(this, UiTheme.SURFACE, 12, UiTheme.STROKE));
    subSegmentRow.setPadding(
        UiTheme.dp(this, 4), UiTheme.dp(this, 4), UiTheme.dp(this, 4), UiTheme.dp(this, 4));
    LinearLayout.LayoutParams segLp = new LinearLayout.LayoutParams(-1, -2);
    segLp.leftMargin = UiTheme.dp(this, 16);
    segLp.rightMargin = UiTheme.dp(this, 16);
    segLp.bottomMargin = UiTheme.dp(this, 8);
    subSegmentRow.setVisibility(View.GONE);
    mainStage.addView(subSegmentRow, segLp);

    // Horizontal Filter Pills
    filterRow = UiTheme.box(this, false);
    filterRow.setPadding(UiTheme.dp(this, 16), 0, UiTheme.dp(this, 16), 0);
    HorizontalScrollView filterScroll = new HorizontalScrollView(this);
    filterScroll.setHorizontalScrollBarEnabled(false);
    filterScroll.addView(filterRow);
    LinearLayout.LayoutParams fsLp = new LinearLayout.LayoutParams(-1, -2);
    fsLp.bottomMargin = UiTheme.dp(this, 8);
    mainStage.addView(filterScroll, fsLp);

    // Status Row
    LinearLayout statusBar = UiTheme.box(this, false);
    statusBar.setGravity(Gravity.CENTER_VERTICAL);
    statusBar.setPadding(
        UiTheme.dp(this, 16), 0, UiTheme.dp(this, 16), UiTheme.dp(this, 8));
    statusText = UiTheme.text(this, "", 12.5f, UiTheme.TEXT_SECONDARY, false);
    statusText.setSingleLine(true);
    statusText.setEllipsize(TextUtils.TruncateAt.END);
    statusBar.addView(statusText, new LinearLayout.LayoutParams(0, -2, 1f));

    clearCacheChip = UiTheme.pillButton(this, "清缓存", R.drawable.ic_trash, UiTheme.SURFACE,
        UiTheme.TEXT_SECONDARY, UiTheme.STROKE, this::confirmClearAllCache);
    clearCacheChip.setPadding(
        UiTheme.dp(this, 10), UiTheme.dp(this, 4), UiTheme.dp(this, 10), UiTheme.dp(this, 4));
    clearCacheChip.setVisibility(View.GONE);
    statusBar.addView(clearCacheChip);
    mainStage.addView(statusBar);

    // Content Area + Floating Bottom Nav
    FrameLayout contentFrame = new FrameLayout(this);

    LinearLayout gridWrap = UiTheme.box(this, true);
    grid = new GridView(this);
    grid.setPadding(
        UiTheme.dp(this, 14), UiTheme.dp(this, 2), UiTheme.dp(this, 14), UiTheme.dp(this, 86));
    grid.setClipToPadding(false);
    grid.setHorizontalSpacing(UiTheme.dp(this, 10));
    grid.setVerticalSpacing(UiTheme.dp(this, 12));
    grid.setStretchMode(GridView.STRETCH_COLUMN_WIDTH);
    grid.setCacheColorHint(UiTheme.BG);
    grid.setSelector(android.R.color.transparent);
    adapter = new Cards();
    grid.setAdapter(adapter);
    grid.setOnItemClickListener((v, cell, idx, id) -> {
      if (idx >= 0 && idx < items.size())
        openItem(items.get(idx));
    });
    grid.setOnScrollListener(new AbsListView.OnScrollListener() {
      @Override
      public void onScrollStateChanged(AbsListView view, int state) {
        scrollState = state;
        if (state == AbsListView.OnScrollListener.SCROLL_STATE_IDLE && !items.isEmpty())
          prefetchAhead(grid.getLastVisiblePosition() + 1);
      }

      @Override
      public void onScroll(AbsListView view, int first, int count, int total) {
        if (view != grid || count <= 0 || total <= 0)
          return;
        if (!items.isEmpty() && scrollState != AbsListView.OnScrollListener.SCROLL_STATE_FLING)
          prefetchAhead(first + count);
        if (more && !loading && first + count >= total - 4
            && (tab.equals("home") || tab.equals("videos") || tab.equals("images")
                   || tab.equals("people") || tab.equals("collections") || tab.equals("lists"))) {
          load(true);
        }
      }
    });
    gridWrap.addView(grid, new LinearLayout.LayoutParams(-1, 0, 1f));

    loadMoreBar = UiTheme.box(this, false);
    loadMoreBar.setGravity(Gravity.CENTER);
    loadMoreBar.setPadding(0, UiTheme.dp(this, 6), 0, UiTheme.dp(this, 78));
    loadMoreBar.setVisibility(View.GONE);
    loadMoreBar.addView(UiTheme.pillButton(this, "加载更多", 0, UiTheme.SURFACE_ELEVATED,
        UiTheme.ACCENT, UiTheme.STROKE, () -> load(true)));
    gridWrap.addView(loadMoreBar, new LinearLayout.LayoutParams(-1, -2));

    contentFrame.addView(gridWrap, new FrameLayout.LayoutParams(-1, -1));

    // Floating Bottom Navigation Dock
    bottomNav = UiTheme.box(this, false);
    bottomNav.setGravity(Gravity.CENTER_VERTICAL);
    bottomNav.setBackground(
        UiTheme.cardBg(this, 0xEE18202C, 24, UiTheme.STROKE_STRONG));
    bottomNav.setElevation(UiTheme.dpF(this, 12));
    bottomNav.setPadding(
        UiTheme.dp(this, 8), UiTheme.dp(this, 4), UiTheme.dp(this, 8), UiTheme.dp(this, 4));
    FrameLayout.LayoutParams navLp =
        new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
    navLp.leftMargin = UiTheme.dp(this, 14);
    navLp.rightMargin = UiTheme.dp(this, 14);
    navLp.bottomMargin = UiTheme.dp(this, 10);
    contentFrame.addView(bottomNav, navLp);

    mainStage.addView(contentFrame, new LinearLayout.LayoutParams(-1, 0, 1f));
    mainStage.setOnApplyWindowInsetsListener((v, insets) -> {
      Rect safe = UiTheme.safeInsets(insets);
      headerBar.setPadding(UiTheme.dp(this, 16) + safe.left, UiTheme.dp(this, 12) + safe.top,
          UiTheme.dp(this, 14) + safe.right, UiTheme.dp(this, 8));
      grid.setPadding(UiTheme.dp(this, 14) + safe.left, UiTheme.dp(this, 2),
          UiTheme.dp(this, 14) + safe.right, UiTheme.dp(this, 84) + safe.bottom);
      loadMoreBar.setPadding(0, UiTheme.dp(this, 6), 0, UiTheme.dp(this, 76) + safe.bottom);
      FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) bottomNav.getLayoutParams();
      int lm = UiTheme.dp(this, 14) + safe.left;
      int rm = UiTheme.dp(this, 14) + safe.right;
      int bm = UiTheme.dp(this, 10) + safe.bottom;
      if (lp.leftMargin != lm || lp.rightMargin != rm || lp.bottomMargin != bm) {
        lp.leftMargin = lm;
        lp.rightMargin = rm;
        lp.bottomMargin = bm;
        bottomNav.setLayoutParams(lp);
      }
      return insets;
    });
  }

  private int activeNavGroup() {
    if (tab.equals("home"))
      return NAV_HOME;
    if (tab.equals("discover"))
      return NAV_DISCOVER;
    if (tab.equals("explore"))
      return NAV_EXPLORE;
    if (tab.equals("lists") || tab.equals("recap"))
      return NAV_MORE;
    return NAV_LIBRARY;
  }

  private String navGroupTitle() {
    if (parent > 0)
      return parentName;
    switch (activeNavGroup()) {
      case NAV_HOME:
        return "首页";
      case NAV_DISCOVER:
        return "发现";
      case NAV_EXPLORE:
        return "探索";
      case NAV_MORE:
        return tab.equals("recap") ? "观影回顾" : "片单与记录";
      default:
        return "片库";
    }
  }

  private void updateMainChrome() {
    if (mainStage == null)
      return;
    heading.setText(navGroupTitle());
    backEntityBtn.setVisibility(parent > 0 ? View.VISIBLE : View.GONE);

    boolean searchable =
        Arrays.asList("people", "collections", "videos", "images", "lists").contains(tab);
    searchBtn.setVisibility(searchable ? View.VISIBLE : View.GONE);
    searchBtn.setColorFilter(term.isEmpty() ? UiTheme.TEXT_PRIMARY : UiTheme.ACCENT);

    clearCacheChip.setVisibility(parent == 0 && tab.equals("home") ? View.VISIBLE : View.GONE);

    rebuildSubSegments();
    rebuildFilters();
    rebuildBottomNav();
    grid.setNumColumns(gridColumns());
  }

  private void rebuildSubSegments() {
    subSegmentRow.removeAllViews();
    int nav = activeNavGroup();
    if (parent > 0 || (nav != NAV_LIBRARY && nav != NAV_MORE)) {
      subSegmentRow.setVisibility(View.GONE);
      return;
    }
    subSegmentRow.setVisibility(View.VISIBLE);
    String[] keys = nav == NAV_LIBRARY ? new String[] {"videos", "images", "people", "collections"}
                                       : new String[] {"lists", "recap"};
    String[] labels = nav == NAV_LIBRARY ? new String[] {"视频", "图片", "人物", "作品集"}
                                         : new String[] {"片单", "回顾"};
    for (int i = 0; i < keys.length; i++) {
      final String k = keys[i];
      boolean selected = k.equals(tab);
      TextView seg = UiTheme.text(this, labels[i], 13f,
          selected ? UiTheme.ACCENT_DARK : UiTheme.TEXT_SECONDARY, selected);
      seg.setGravity(Gravity.CENTER);
      seg.setPadding(0, UiTheme.dp(this, 8), 0, UiTheme.dp(this, 8));
      seg.setBackground(selected ? UiTheme.cardBg(this, UiTheme.ACCENT, 9, 0) : null);
      seg.setOnClickListener(v -> {
        if (!k.equals(tab))
          navigate(k);
      });
      subSegmentRow.addView(seg, new LinearLayout.LayoutParams(0, -2, 1f));
    }
  }

  private void rebuildFilters() {
    filterRow.removeAllViews();
    if (parent > 0) {
      if (filter.equals("person")) {
        addFilterAction(tab.equals("videos") ? "查看关联图片" : "查看关联视频", () -> {
          tab = tab.equals("videos") ? "images" : "videos";
          updateMainChrome();
          load(false);
        });
      }
      return;
    }
    if (tab.equals("home")) {
      addFilterPill("全部视频", "");
      addFilterPill("继续观看", "resume");
      addFilterPill("追到哪了", "progress");
      addFilterPill("今晚看什么", "tonight");
      addFilterPill("最近添加", "recent");
      addFilterPill("想看已在库", "watchlist");
      addFilterPill("本月回顾", "month");
    } else if (tab.equals("videos") || tab.equals("images")) {
      addFilterPill("全部", "");
      addFilterPill("收藏", "favorite");
      if (tab.equals("videos"))
        addFilterPill("继续观看", "resume");
    } else if (tab.equals("explore")) {
      addFilterPill("混合", "");
      addFilterPill("视频", "video");
      addFilterPill("图片", "image");
      addFilterAction("列数 · " + columns + "列", () -> {
        columns = columns % 3 + 1;
        grid.setNumColumns(columns);
        rebuildFilters();
      });
    } else if (tab.equals("lists")) {
      addFilterPill("想看", "");
      addFilterPill("榜单", "chart");
      addFilterPill("观影记录", "diary");
      addFilterPill("观看书签", "bookmarks");
    } else if (tab.equals("recap")) {
      addFilterPill("今天", "");
      addFilterPill("本月", new SimpleDateFormat("yyyy-MM", Locale.US).format(new Date()));
      addFilterPill("今年", new SimpleDateFormat("yyyy", Locale.US).format(new Date()));
      addFilterAction("选择月份", () -> {
        Calendar now = Calendar.getInstance();
        new DatePickerDialog(this,
            (picker, y, m, d) -> setFilter(String.format(Locale.US, "%04d-%02d", y, m + 1)),
            now.get(Calendar.YEAR), now.get(Calendar.MONTH), 1)
            .show();
      });
    }
    if (!term.isEmpty()) {
      addFilterAction("搜索: " + term + " ×", () -> {
        term = "";
        updateMainChrome();
        load(false);
      });
    }
  }

  private void addFilterPill(String label, String value) {
    boolean active = value.equals(filter);
    LinearLayout pill = UiTheme.pillButton(this, label, 0,
        active ? UiTheme.ACCENT_SOFT : UiTheme.SURFACE,
        active ? UiTheme.ACCENT : UiTheme.TEXT_SECONDARY,
        active ? UiTheme.ACCENT : UiTheme.STROKE, () -> setFilter(value));
    pill.setPadding(
        UiTheme.dp(this, 13), UiTheme.dp(this, 7), UiTheme.dp(this, 13), UiTheme.dp(this, 7));
    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
    lp.rightMargin = UiTheme.dp(this, 8);
    filterRow.addView(pill, lp);
  }

  private void addFilterAction(String label, Runnable action) {
    LinearLayout pill = UiTheme.pillButton(this, label, 0, UiTheme.SURFACE_ELEVATED,
        UiTheme.TEXT_PRIMARY, UiTheme.STROKE, action);
    pill.setPadding(
        UiTheme.dp(this, 13), UiTheme.dp(this, 7), UiTheme.dp(this, 13), UiTheme.dp(this, 7));
    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
    lp.rightMargin = UiTheme.dp(this, 8);
    filterRow.addView(pill, lp);
  }

  private void rebuildBottomNav() {
    bottomNav.removeAllViews();
    int activeGroup = activeNavGroup();
    String[] titles = {"首页", "发现", "探索", "片库", "更多"};
    int[] icons = {R.drawable.ic_home, R.drawable.ic_discover, R.drawable.ic_explore,
        R.drawable.ic_library, R.drawable.ic_lists};
    for (int i = 0; i < 5; i++) {
      final int group = i;
      boolean selected = group == activeGroup;
      FrameLayout item = new FrameLayout(this);
      item.setClickable(true);
      item.setFocusable(true);
      item.setContentDescription(titles[i]);
      UiTheme.attachPressSpring(item);

      if (selected) {
        View pill = new View(this);
        pill.setBackground(UiTheme.pillBg(this, UiTheme.ACCENT_SOFT, 0));
        item.addView(pill,
            new FrameLayout.LayoutParams(UiTheme.dp(this, 50), UiTheme.dp(this, 34), Gravity.CENTER));

        View dot = new View(this);
        dot.setBackground(UiTheme.pillBg(this, UiTheme.ACCENT, 0));
        FrameLayout.LayoutParams dotLp = new FrameLayout.LayoutParams(
            UiTheme.dp(this, 4), UiTheme.dp(this, 4), Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        dotLp.bottomMargin = UiTheme.dp(this, 2);
        item.addView(dot, dotLp);
      }

      ImageView iv = UiTheme.icon(
          this, icons[i], 23, selected ? UiTheme.ACCENT : UiTheme.TEXT_SECONDARY);
      item.addView(iv,
          new FrameLayout.LayoutParams(UiTheme.dp(this, 23), UiTheme.dp(this, 23), Gravity.CENTER));

      item.setOnClickListener(v -> {
        switch (group) {
          case NAV_HOME:
            navigate("home");
            break;
          case NAV_DISCOVER:
            navigate("discover");
            break;
          case NAV_EXPLORE:
            navigate("explore");
            break;
          case NAV_LIBRARY:
            navigate(lastLibraryTab);
            break;
          case NAV_MORE:
            navigate(lastMoreTab);
            break;
        }
      });
      LinearLayout.LayoutParams itemLp =
          new LinearLayout.LayoutParams(0, UiTheme.dp(this, 48), 1f);
      itemLp.gravity = Gravity.CENTER;
      bottomNav.addView(item, itemLp);
    }
  }

  private int gridColumns() {
    if (tab.equals("lists") || tab.equals("recap") || tab.equals("people")
        || tab.equals("collections"))
      return 1;
    if (tab.equals("images"))
      return 3;
    if (tab.equals("explore"))
      return columns;
    return 2;
  }

  private void navigate(String key) {
    clearOverlays(false);
    entityTrail.clear();
    returnTab = "";
    tab = key;
    if (key.equals("videos") || key.equals("images") || key.equals("people")
        || key.equals("collections"))
      lastLibraryTab = key;
    else if (key.equals("lists") || key.equals("recap"))
      lastMoreTab = key;
    filter = "";
    term = "";
    parent = 0;
    parentName = "";
    savedIndex = 0;
    updateMainChrome();
    load(false);
  }

  private void setFilter(String value) {
    filter = value;
    savedIndex = 0;
    updateMainChrome();
    load(false);
  }

  private void openSearchSheet() {
    DetailSheets.showInputSheet(this, "搜索" + navGroupTitle(), "输入关键词…", term, false,
        "搜索", value -> {
          term = value;
          updateMainChrome();
          load(false);
        });
  }

  private void openConnectionSheet() {
    if (client == null)
      return;
    DetailSheets.showConnectionSheet(this, client,
        () -> DetailSheets.showInputSheet(this, "修改电脑局域网 IPv4", "例如 192.168.1.100",
            client.host, false, "保存并重连", value -> {
              try {
                JSONObject changed = new JSONObject(client.pair.toString()).put("host", value);
                UsbPairing.save(this, changed.toString().getBytes(StandardCharsets.UTF_8));
                images.clearAll();
                loadPair();
              } catch (Exception error) {
                toast("局域网地址无效");
              }
            }),
        this::importPair);
  }

  private void confirmClearAllCache() {
    DetailSheets.showConfirmSheet(this, "清除手机播放缓存？",
        "只清除这部手机已缓冲的视频片段与本地图片缓存，不改动电脑上的原片或断点。", "全部清除", false,
        () -> transfers.execute(() -> {
          try {
            PlaybackCache.clear(this);
            images.clearAll();
            runOnUiThread(() -> toast("手机缓存已清除"));
          } catch (IOException error) {
            runOnUiThread(() -> toast("缓存清除失败"));
          }
        }));
  }

  void importPair() {
    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .setType("*/*")
                        .addCategory(Intent.CATEGORY_OPENABLE);
    startActivityForResult(intent, 71);
  }

  @Override
  protected void onActivityResult(int code, int result, Intent data) {
    super.onActivityResult(code, result, data);
    if (code == 71 && result == RESULT_OK && data != null && data.getData() != null) {
      try {
        UsbPairing.save(
            this, LanClient.bytes(getContentResolver().openInputStream(data.getData()), 4096));
        images.clearAll();
        loadPair();
      } catch (Exception error) {
        toast("配对文件无效");
      }
    }
  }

  void load(boolean append) {
    if (client == null)
      return;
    if (append && (loading || !more))
      return;
    final int version = ++epoch;
    final int offset = append ? nextOffset : 0;
    if (!append) {
      images.cancelPrefetches();
      lastPrefetchedEnd = 0;
      more = false;
      items.clear();
      adapter.notifyDataSetChanged();
      grid.setSelection(0);
    }
    loading = true;
    statusText.setText("正在读取电脑片库…");
    loadMoreBar.setVisibility(View.GONE);
    final String activeTab = tab;
    final String activeFilter = filter;
    final String keyword = term;
    final long group = parent;
    final LanClient api = client;

    network.execute(() -> {
      try {
        String endpointTab =
            activeTab.equals("home") && (activeFilter.isEmpty() || activeFilter.equals("resume"))
            ? "videos"
            : activeTab;
        JSONObject page = api.json(LanClient.API + "browse?tab=" + endpointTab
                + "&filter=" + LanClient.esc(activeFilter) + "&q=" + LanClient.esc(keyword)
                + "&parent=" + group + "&offset=" + offset,
            null);
        if (activeTab.equals("home") && page.optString("title").equals("继续观看 · 最近入库"))
          throw new IOException("这个首页分区需要更新并重启桌面端；全部视频和继续观看仍可使用");
        runOnUiThread(() -> {
          if (version != epoch)
            return;
          JSONArray rows = page.optJSONArray("items");
          if (rows != null) {
            for (int index = 0; index < rows.length(); index++) {
              JSONObject item = rows.optJSONObject(index);
              if (item != null)
                items.add(item);
            }
          }
          more = page.optBoolean("more");
          nextOffset = page.optInt("next_offset", offset + (rows == null ? 0 : rows.length()));
          if (nextOffset <= offset)
            more = false;
          loading = false;
          adapter.notifyDataSetChanged();
          if (!append && savedIndex > 0) {
            grid.setSelection(savedIndex);
            savedIndex = 0;
          }
          listTitle = page.optString("title");
          showListStatus();
          prefetchAhead(6);
        });
      } catch (Exception error) {
        runOnUiThread(() -> {
          if (version != epoch)
            return;
          loading = false;
          statusText.setText("读取失败 · " + error.getLocalizedMessage());
          if (error instanceof LanClient.Failure && ((LanClient.Failure) error).status == 401)
            promptPin();
        });
      }
    });
  }

  private void promptPin() {
    DetailSheets.showInputSheet(this, "输入桌面手机访问 PIN", "请输入 PIN 码", "", true, "验证",
        value -> {
          final LanClient api = client;
          if (api == null)
            return;
          network.execute(() -> {
            try {
              api.json("/short-api/auth", new JSONObject().put("pin", value));
              runOnUiThread(() -> load(false));
            } catch (Exception error) {
              runOnUiThread(() -> toast(error.getMessage() == null ? "PIN 验证失败" : error.getMessage()));
            }
          });
        });
  }

  private void showListStatus() {
    statusText.setText((listTitle.isEmpty() ? "" : listTitle + " · ")
        + (items.isEmpty() ? "暂无内容" : "已显示 " + items.size() + " 项"));
    loadMoreBar.setVisibility(more ? View.VISIBLE : View.GONE);
  }

  private void prefetchAhead(int startIndex) {
    if (client == null || items.isEmpty())
      return;
    int from = Math.max(0, Math.max(startIndex, lastPrefetchedEnd));
    int end = Math.min(items.size(), Math.max(0, startIndex) + 6);
    if (from >= end)
      return;
    lastPrefetchedEnd = end;
    List<String> paths = new ArrayList<>();
    for (int i = from; i < end; i++) {
      JSONObject c = items.get(i);
      String kind = c.optString("kind");
      if (kind.equals("video") || kind.equals("image"))
        paths.add(client.asset(c, true));
    }
    if (!paths.isEmpty())
      images.prefetch(paths);
  }

  void refreshVisibleCards() {
    if (adapter != null)
      adapter.notifyDataSetChanged();
  }

  private void openItem(JSONObject card) {
    String kind = card.optString("kind");
    if (kind.equals("person") || kind.equals("collection")) {
      savedIndex = grid.getFirstVisiblePosition();
      if (entityTrail.size() >= 8)
        entityTrail.removeLast();
      entityTrail.push(new EntityReturn(null));
      returnTab = tab;
      tab = "videos";
      filter = kind;
      term = "";
      parent = card.optLong("id");
      parentName = card.optString("title");
      savedIndex = 0;
      updateMainChrome();
      load(false);
      return;
    }
    if (kind.equals("note")) {
      DetailSheets.showConfirmSheet(this, card.optString("title"), card.optString("detail"),
          "知道了", false, () -> {});
      return;
    }
    savedIndex = grid.getFirstVisiblePosition();
    if (kind.equals("image")) {
      openPhotoViewer(card);
    } else {
      boolean isBookmarks = tab.equals("lists") && filter.equals("bookmarks");
      List<JSONObject> playlist = new ArrayList<>();
      int targetIdx = -1;
      for (JSONObject item : items) {
        if ("video".equals(item.optString("kind"))) {
          if (targetIdx < 0 && item == card)
            targetIdx = playlist.size();
          JSONObject entry = item;
          if (isBookmarks) {
            try {
              entry = new JSONObject(item.toString());
              long bmMs = Math.max(0L, Math.round(item.optDouble("position", 0) * 1000.0));
              entry.put("bookmark_start_ms", bmMs);
            } catch (Exception ignored) {
            }
          }
          playlist.add(entry);
        }
      }
      if (targetIdx < 0) {
        for (int i = 0; i < playlist.size(); i++) {
          if (playlist.get(i).optLong("id") == card.optLong("id")) {
            targetIdx = i;
            break;
          }
        }
      }
      JSONObject detailCard;
      if (targetIdx >= 0) {
        detailCard = playlist.get(targetIdx);
      } else {
        detailCard = card;
        if (isBookmarks) {
          try {
            detailCard = new JSONObject(card.toString());
            detailCard.put("bookmark_start_ms",
                Math.max(0L, Math.round(card.optDouble("position", 0) * 1000.0)));
          } catch (Exception ignored) {
          }
        }
        targetIdx = 0;
        playlist.add(detailCard);
      }
      openVideoDetail(detailCard, tab.equals("explore"), playlist, targetIdx);
    }
  }

  private void openPhotoViewer(JSONObject tapped) {
    List<JSONObject> photos = new ArrayList<>();
    int targetIdx = 0;
    for (JSONObject item : items) {
      if (item.optString("kind").equals("image")) {
        if (item == tapped || item.optLong("id") == tapped.optLong("id"))
          targetIdx = photos.size();
        photos.add(item);
      }
    }
    if (photos.isEmpty())
      photos.add(tapped);
    pushOverlay(new PhotoViewerScreen(this, client, photos, targetIdx));
  }

  void openVideoDetail(JSONObject card, boolean fromExplore) {
    pushOverlay(new VideoDetailScreen(this, client, card, fromExplore));
  }

  void openVideoDetail(
      JSONObject card, boolean fromExplore, List<JSONObject> playlist, int playlistIndex) {
    pushOverlay(new VideoDetailScreen(this, client, card, fromExplore, playlist, playlistIndex));
  }

  void browseEntity(String kind, JSONObject entity) {
    VideoDetailScreen ownerScreen = null;
    for (OverlayScreen screen : overlayStack) {
      if (screen instanceof VideoDetailScreen) {
        ownerScreen = (VideoDetailScreen) screen;
        break;
      }
    }
    if (entityTrail.size() >= 8)
      entityTrail.removeLast();
    entityTrail.push(new EntityReturn(ownerScreen));

    clearOverlays(false);
    returnTab = tab;
    tab = "videos";
    filter = kind;
    term = "";
    parent = entity.optLong("id");
    parentName = entity.optString("name");
    savedIndex = 0;
    updateMainChrome();
    load(false);
  }

  private void pushOverlay(OverlayScreen screen) {
    dismissAllSheets();
    if (!overlayStack.isEmpty())
      overlayStack.peek().onPause();
    overlayStack.push(screen);
    View v = screen.root();
    stageRoot.addView(v, new FrameLayout.LayoutParams(-1, -1));
    v.requestApplyInsets();
    UiTheme.animatePushEnter(v);
  }

  void popOverlay(boolean refreshList) {
    dismissAllSheets();
    if (overlayStack.isEmpty())
      return;
    OverlayScreen top = overlayStack.pop();
    top.onDestroy();
    View v = top.root();
    v.setClickable(false);
    UiTheme.animatePushExit(v, () -> stageRoot.removeView(v));
    if (!overlayStack.isEmpty() && resumed)
      overlayStack.peek().onResume();
    if (refreshList) {
      savedIndex = 0;
      load(false);
    } else {
      refreshVisibleCards();
    }
  }

  private void clearOverlays(boolean animate) {
    dismissAllSheets();
    while (!overlayStack.isEmpty()) {
      OverlayScreen s = overlayStack.pop();
      s.onDestroy();
      View v = s.root();
      if (animate)
        UiTheme.animatePushExit(v, () -> stageRoot.removeView(v));
      else
        stageRoot.removeView(v);
    }
  }

  UiTheme.BottomSheetOverlay openSheet(String title) {
    final UiTheme.BottomSheetOverlay[] holder = new UiTheme.BottomSheetOverlay[1];
    UiTheme.BottomSheetOverlay sheet = new UiTheme.BottomSheetOverlay(
        this, title, () -> activeSheets.remove(holder[0]));
    holder[0] = sheet;
    activeSheets.push(sheet);
    stageRoot.addView(sheet, new FrameLayout.LayoutParams(-1, -1));
    return sheet;
  }

  boolean isTopOverlay(OverlayScreen screen) {
    return !overlayStack.isEmpty() && overlayStack.peek() == screen;
  }

  void dismissAllSheets() {
    while (!activeSheets.isEmpty()) {
      UiTheme.BottomSheetOverlay sheet = activeSheets.pop();
      sheet.forceDetach();
    }
  }

  void toast(String message) {
    Toast.makeText(this, message, Toast.LENGTH_LONG).show();
  }

  @Override
  public void onBackPressed() {
    if (!activeSheets.isEmpty()) {
      UiTheme.BottomSheetOverlay topSheet = activeSheets.peek();
      topSheet.dismiss();
      return;
    }
    if (!overlayStack.isEmpty()) {
      if (overlayStack.peek().onBackPressed())
        return;
      popOverlay(false);
      return;
    }
    if (parent > 0) {
      if (!entityTrail.isEmpty()) {
        entityTrail.pop().restore();
        return;
      }
      navigate(returnTab.isEmpty() ? "home" : returnTab);
      return;
    }
    if (!tab.equals("home") && client != null) {
      navigate("home");
      return;
    }
    super.onBackPressed();
  }

  @Override
  protected void onPause() {
    resumed = false;
    super.onPause();
    if (!overlayStack.isEmpty())
      overlayStack.peek().onPause();
  }

  @Override
  protected void onResume() {
    super.onResume();
    resumed = true;
    if (!overlayStack.isEmpty())
      overlayStack.peek().onResume();
  }

  @Override
  public void onConfigurationChanged(Configuration config) {
    super.onConfigurationChanged(config);
    if (!overlayStack.isEmpty())
      overlayStack.peek().onConfigurationChanged(config);
  }

  @Override
  protected void onDestroy() {
    epoch++;
    clearOverlays(false);
    network.shutdown();
    writes.shutdown();
    transfers.shutdown();
    if (images != null)
      images.shutdown();
    super.onDestroy();
  }

  private final class Cards extends BaseAdapter {
    private static final int TYPE_MEDIA = 0;
    private static final int TYPE_INFO = 1;

    @Override
    public int getViewTypeCount() {
      return 2;
    }

    @Override
    public int getItemViewType(int position) {
      String kind = items.get(position).optString("kind");
      return (kind.equals("video") || kind.equals("image")) ? TYPE_MEDIA : TYPE_INFO;
    }

    @Override
    public int getCount() {
      return items.size();
    }

    @Override
    public Object getItem(int position) {
      return items.get(position);
    }

    @Override
    public long getItemId(int position) {
      return position;
    }

    @Override
    public View getView(int position, View convertView, ViewGroup parentGroup) {
      JSONObject card = items.get(position);
      int type = getItemViewType(position);
      if (type == TYPE_MEDIA)
        return bindMediaCard(card, convertView);
      return bindInfoCard(card, convertView);
    }

    private View bindMediaCard(JSONObject card, View convertView) {
      LinearLayout cell;
      ImageView thumb;
      ImageView favStar;
      TextView badge;
      View progressFill;
      View progressTrack;
      TextView title;
      TextView sub;
      FrameLayout thumbBox;

      if (convertView == null) {
        cell = UiTheme.box(ViewerActivity.this, true);
        cell.setBackground(UiTheme.interactiveBg(ViewerActivity.this, UiTheme.SURFACE,
            UiTheme.STROKE, 14, UiTheme.RIPPLE_LIGHT));
        cell.setPadding(UiTheme.dp(ViewerActivity.this, 7), UiTheme.dp(ViewerActivity.this, 7),
            UiTheme.dp(ViewerActivity.this, 7), UiTheme.dp(ViewerActivity.this, 10));
        UiTheme.attachPressSpring(cell);

        thumbBox = new FrameLayout(ViewerActivity.this);
        thumbBox.setBackground(UiTheme.cardBg(ViewerActivity.this, UiTheme.SURFACE_ELEVATED, 10, 0));
        thumbBox.setClipToOutline(true);
        thumbBox.setOutlineProvider(ViewOutlineProvider.BACKGROUND);

        thumb = new ImageView(ViewerActivity.this);
        thumb.setScaleType(ImageView.ScaleType.CENTER_CROP);
        thumbBox.addView(thumb, new FrameLayout.LayoutParams(-1, -1));

        favStar = UiTheme.icon(ViewerActivity.this, R.drawable.ic_star_filled, 14, UiTheme.AMBER);
        favStar.setBackground(UiTheme.pillBg(ViewerActivity.this, 0xB005070A, 0));
        int sp = UiTheme.dp(ViewerActivity.this, 4);
        favStar.setPadding(sp, sp, sp, sp);
        FrameLayout.LayoutParams fsLp = new FrameLayout.LayoutParams(
            UiTheme.dp(ViewerActivity.this, 22), UiTheme.dp(ViewerActivity.this, 22),
            Gravity.TOP | Gravity.END);
        fsLp.topMargin = UiTheme.dp(ViewerActivity.this, 6);
        fsLp.rightMargin = UiTheme.dp(ViewerActivity.this, 6);
        thumbBox.addView(favStar, fsLp);

        badge = UiTheme.text(ViewerActivity.this, "", 10.5f, UiTheme.TEXT_PRIMARY, true);
        badge.setBackground(UiTheme.pillBg(ViewerActivity.this, 0xBA05070A, 0));
        badge.setPadding(UiTheme.dp(ViewerActivity.this, 7), UiTheme.dp(ViewerActivity.this, 2),
            UiTheme.dp(ViewerActivity.this, 7), UiTheme.dp(ViewerActivity.this, 2));
        FrameLayout.LayoutParams bLp =
            new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.END);
        bLp.bottomMargin = UiTheme.dp(ViewerActivity.this, 6);
        bLp.rightMargin = UiTheme.dp(ViewerActivity.this, 6);
        thumbBox.addView(badge, bLp);

        progressTrack = new View(ViewerActivity.this);
        progressTrack.setBackgroundColor(0x55FFFFFF);
        thumbBox.addView(progressTrack,
            new FrameLayout.LayoutParams(-1, UiTheme.dp(ViewerActivity.this, 3), Gravity.BOTTOM));

        progressFill = new View(ViewerActivity.this);
        progressFill.setBackgroundColor(UiTheme.ACCENT);
        thumbBox.addView(progressFill,
            new FrameLayout.LayoutParams(0, UiTheme.dp(ViewerActivity.this, 3), Gravity.BOTTOM));

        cell.addView(thumbBox, new LinearLayout.LayoutParams(-1, UiTheme.dp(ViewerActivity.this, 108)));

        title = UiTheme.text(ViewerActivity.this, "", 13.5f, UiTheme.TEXT_PRIMARY, true);
        title.setMaxLines(2);
        title.setEllipsize(TextUtils.TruncateAt.END);
        title.setPadding(
            UiTheme.dp(ViewerActivity.this, 3), UiTheme.dp(ViewerActivity.this, 7),
            UiTheme.dp(ViewerActivity.this, 3), 0);
        cell.addView(title);

        sub = UiTheme.text(ViewerActivity.this, "", 11.5f, UiTheme.TEXT_MUTED, false);
        sub.setSingleLine(true);
        sub.setEllipsize(TextUtils.TruncateAt.END);
        sub.setPadding(
            UiTheme.dp(ViewerActivity.this, 3), UiTheme.dp(ViewerActivity.this, 3),
            UiTheme.dp(ViewerActivity.this, 3), 0);
        cell.addView(sub);

        cell.setTag(new View[] {
            thumbBox, thumb, favStar, badge, progressTrack, progressFill, title, sub});
      } else {
        cell = (LinearLayout) convertView;
        cell.animate().cancel();
        cell.setScaleX(1f);
        cell.setScaleY(1f);
        View[] refs = (View[]) cell.getTag();
        thumbBox = (FrameLayout) refs[0];
        thumb = (ImageView) refs[1];
        favStar = (ImageView) refs[2];
        badge = (TextView) refs[3];
        progressTrack = refs[4];
        progressFill = refs[5];
        title = (TextView) refs[6];
        sub = (TextView) refs[7];
      }

      boolean compactPhoto = tab.equals("images") || (tab.equals("explore") && columns == 3);
      int thumbH = compactPhoto ? UiTheme.dp(ViewerActivity.this, 96)
          : (tab.equals("explore") && columns == 1) ? UiTheme.dp(ViewerActivity.this, 188)
                                                    : UiTheme.dp(ViewerActivity.this, 108);
      if (thumbBox.getLayoutParams().height != thumbH)
        thumbBox.setLayoutParams(new LinearLayout.LayoutParams(-1, thumbH));

      if (client != null)
        images.bindThumb(thumb, client.asset(card, true), 10);

      boolean isVideo = card.optString("kind").equals("video");
      favStar.setVisibility(card.optBoolean("favorite") ? View.VISIBLE : View.GONE);

      double dur = card.optDouble("duration", 0);
      double pos = card.optDouble("position", 0);
      if (isVideo && dur > 0) {
        badge.setVisibility(View.VISIBLE);
        badge.setText(UiTheme.clock(dur));
      } else if (!isVideo && !compactPhoto) {
        badge.setVisibility(View.VISIBLE);
        badge.setText("图片");
      } else {
        badge.setVisibility(View.GONE);
      }

      if (isVideo && pos > 1 && dur > 0) {
        progressTrack.setVisibility(View.VISIBLE);
        progressFill.setVisibility(View.VISIBLE);
        final double ratio = Math.max(0.02, Math.min(1.0, pos / dur));
        int curW = thumbBox.getWidth();
        if (curW > 0) {
          progressFill.setLayoutParams(new FrameLayout.LayoutParams(
              (int) Math.round(curW * ratio), UiTheme.dp(ViewerActivity.this, 3), Gravity.BOTTOM));
        } else {
          thumbBox.post(() -> {
            int w = thumbBox.getWidth();
            if (w > 0) {
              progressFill.setLayoutParams(new FrameLayout.LayoutParams(
                  (int) Math.round(w * ratio), UiTheme.dp(ViewerActivity.this, 3), Gravity.BOTTOM));
            }
          });
        }
      } else {
        progressTrack.setVisibility(View.GONE);
        progressFill.setVisibility(View.GONE);
      }

      title.setText(card.optString("title"));
      title.setMaxLines(compactPhoto ? 1 : 2);

      String detail = card.optString("detail");
      if (compactPhoto) {
        sub.setVisibility(View.GONE);
      } else {
        sub.setVisibility(View.VISIBLE);
        if (pos > 1 && dur > 0)
          sub.setText("继续 · " + UiTheme.clock(pos));
        else if (!detail.isEmpty())
          sub.setText(detail);
        else
          sub.setText(isVideo ? "点击查看详情" : "点击看大图");
      }
      return cell;
    }

    private View bindInfoCard(JSONObject card, View convertView) {
      LinearLayout row;
      ImageView icon;
      TextView title;
      TextView desc;
      ImageView chevron;

      if (convertView == null) {
        row = UiTheme.box(ViewerActivity.this, false);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setBackground(UiTheme.interactiveBg(ViewerActivity.this, UiTheme.SURFACE,
            UiTheme.STROKE, 14, UiTheme.RIPPLE_LIGHT));
        row.setPadding(UiTheme.dp(ViewerActivity.this, 14), UiTheme.dp(ViewerActivity.this, 14),
            UiTheme.dp(ViewerActivity.this, 14), UiTheme.dp(ViewerActivity.this, 14));
        UiTheme.attachPressSpring(row);

        FrameLayout badgeBox = new FrameLayout(ViewerActivity.this);
        badgeBox.setBackground(UiTheme.pillBg(ViewerActivity.this, UiTheme.ACCENT_SOFT, 0));
        icon = UiTheme.icon(ViewerActivity.this, R.drawable.ic_library, 18, UiTheme.ACCENT);
        badgeBox.addView(icon, new FrameLayout.LayoutParams(
            UiTheme.dp(ViewerActivity.this, 18), UiTheme.dp(ViewerActivity.this, 18),
            Gravity.CENTER));
        LinearLayout.LayoutParams bLp = new LinearLayout.LayoutParams(
            UiTheme.dp(ViewerActivity.this, 40), UiTheme.dp(ViewerActivity.this, 40));
        bLp.rightMargin = UiTheme.dp(ViewerActivity.this, 12);
        row.addView(badgeBox, bLp);

        LinearLayout textCol = UiTheme.box(ViewerActivity.this, true);
        title = UiTheme.text(ViewerActivity.this, "", 15.5f, UiTheme.TEXT_PRIMARY, true);
        title.setMaxLines(2);
        title.setEllipsize(TextUtils.TruncateAt.END);
        textCol.addView(title);

        desc = UiTheme.text(ViewerActivity.this, "", 13f, UiTheme.TEXT_SECONDARY, false);
        desc.setMaxLines(2);
        desc.setEllipsize(TextUtils.TruncateAt.END);
        desc.setPadding(0, UiTheme.dp(ViewerActivity.this, 3), 0, 0);
        textCol.addView(desc);

        row.addView(textCol, new LinearLayout.LayoutParams(0, -2, 1f));

        chevron = UiTheme.icon(
            ViewerActivity.this, R.drawable.ic_chevron_right, 20, UiTheme.TEXT_MUTED);
        row.addView(chevron);
        row.setTag(new View[] {icon, title, desc, chevron});
      } else {
        row = (LinearLayout) convertView;
        row.animate().cancel();
        row.setScaleX(1f);
        row.setScaleY(1f);
        View[] refs = (View[]) row.getTag();
        icon = (ImageView) refs[0];
        title = (TextView) refs[1];
        desc = (TextView) refs[2];
        chevron = (ImageView) refs[3];
      }

      String kind = card.optString("kind");
      boolean drillable = kind.equals("person") || kind.equals("collection");
      icon.setImageResource(kind.equals("person") ? R.drawable.ic_discover
              : kind.equals("collection")       ? R.drawable.ic_library
                                                : R.drawable.ic_lists);
      chevron.setVisibility(drillable ? View.VISIBLE : View.GONE);
      title.setText(card.optString("title"));
      String d = card.optString("detail");
      desc.setText(d.isEmpty() ? (drillable ? "点击查看关联作品" : "") : d);
      desc.setVisibility(desc.getText().length() == 0 ? View.GONE : View.VISIBLE);
      return row;
    }
  }
}
