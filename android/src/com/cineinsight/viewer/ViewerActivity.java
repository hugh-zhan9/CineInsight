package com.cineinsight.viewer;

import android.app.*;
import android.content.Intent;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.text.InputType;
import android.util.LruCache;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import javax.net.ssl.HttpsURLConnection;
import org.json.*;

public final class ViewerActivity extends Activity {
  static final int BG = 0xff101419, PANEL = 0xff1e2630, FG = 0xffecf0f2, MUTED = 0xffa4b3bf,
                   ACCENT = 0xffa9e3cf;
  static final String[] KEYS = {
      "home", "discover", "explore", "videos", "people", "collections", "images", "lists", "recap"};
  static final String[] LABELS = {
      "首页", "发现", "探索", "视频", "人物", "作品集", "图片", "片单", "回顾"};
  final ExecutorService network = Executors.newFixedThreadPool(3);
  final ExecutorService writes = Executors.newSingleThreadExecutor();
  final ExecutorService transfers = Executors.newSingleThreadExecutor();
  final ThreadPoolExecutor art = new ThreadPoolExecutor(3, 3, 0, TimeUnit.SECONDS,
      new ArrayBlockingQueue<>(36), new ThreadPoolExecutor.DiscardOldestPolicy());
  final LruCache<String, Bitmap> cache = new LruCache<String, Bitmap>(12 << 20) {
    protected int sizeOf(String key, Bitmap value) {
      return value.getByteCount();
    }
  };
  final ArrayList<JSONObject> items = new ArrayList<>();
  final ArrayDeque<JSONObject> detailTrail = new ArrayDeque<>();
  final ArrayDeque<EntityReturn> entityTrail = new ArrayDeque<>();
  final class EntityReturn {
    final JSONObject owner = detail.card;
    final String activeTab = tab, activeFilter = filter, query = term, groupName = parentName,
                 previous = returnTab, caption = listTitle;
    final long group = parent;
    final int index = savedIndex, offset = nextOffset;
    final boolean additional = more;
    final ArrayList<JSONObject> cards = new ArrayList<>(items);
    final ArrayDeque<JSONObject> trail = new ArrayDeque<>(detailTrail);
    void restore() {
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
      detailTrail.clear();
      detailTrail.addAll(trail);
      present(owner, false, false);
    }
  }
  LanClient client;
  LinearLayout root, content, tools;
  GridView grid;
  TextView heading, status;
  Button next;
  Cards adapter;
  ViewerDetail detail;
  String tab = "home", filter = "", term = "", parentName = "", returnTab = "";
  long parent = 0;
  int epoch, columns = 2, savedIndex, nextOffset;
  boolean loading, more, resumed;
  String listTitle = "";

  public void onCreate(Bundle saved) {
    super.onCreate(saved);
    getWindow().setStatusBarColor(BG);
    getWindow().setNavigationBarColor(BG);
    loadPair();
  }
  void loadPair() {
    try {
      client = new LanClient(
          new JSONObject(
              new String(new android.util.AtomicFile(UsbPairing.file(this)).readFully(), "UTF-8")),
          this);
      screen();
      load(false);
    } catch (Exception error) {
      client = null;
      pairScreen();
    }
  }
  int dp(int value) {
    return Math.round(value * getResources().getDisplayMetrics().density);
  }
  LinearLayout box(boolean vertical) {
    LinearLayout layout = new LinearLayout(this);
    layout.setOrientation(vertical ? 1 : 0);
    return layout;
  }
  TextView text(String value, int size, int color) {
    TextView view = new TextView(this);
    view.setText(value);
    view.setTextSize(size);
    view.setTextColor(color);
    return view;
  }
  void weight(LinearLayout layout, View view) {
    layout.addView(view,
        layout.getOrientation() == 1 ? new LinearLayout.LayoutParams(-1, 0, 1)
                                     : new LinearLayout.LayoutParams(0, -2, 1));
  }
  Button button(String label, Runnable action) {
    Button button = new Button(this, null, android.R.attr.borderlessButtonStyle);
    button.setText(label);
    button.setTextColor(ACCENT);
    button.setMinWidth(0);
    button.setMinimumWidth(0);
    button.setTextSize(14);
    button.setPadding(dp(10), 0, dp(10), 0);
    button.setOnClickListener(v -> action.run());
    return button;
  }
  GradientDrawable surface(int color, int radius) {
    GradientDrawable shape = new GradientDrawable();
    shape.setColor(color);
    shape.setCornerRadius(dp(radius));
    return shape;
  }
  void base() {
    epoch++;
    art.getQueue().clear();
    root = box(true);
    root.setBackgroundColor(BG);
    root.setPadding(dp(12), dp(10), dp(12), dp(6));
    setContentView(root);
  }
  void pairScreen() {
    base();
    root.addView(text("连接析微影策", 25, FG));
    root.addView(text("让手机与电脑连入同一 Wi-Fi。在 Mac "
            + "上运行安卓安装脚本即可安全配对，也可从文件导入配对资料。",
        16, MUTED));
    root.addView(button("重新读取 USB 配对", this::loadPair));
    root.addView(button("导入配对文件", this::importPair));
  }
  void importPair() {
    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .setType("*/*")
                        .addCategory(Intent.CATEGORY_OPENABLE);
    startActivityForResult(intent, 71);
  }
  protected void onActivityResult(int code, int result, Intent data) {
    super.onActivityResult(code, result, data);
    if (code == 71 && result == RESULT_OK && data != null) {
      try {
        UsbPairing.save(
            this, LanClient.bytes(getContentResolver().openInputStream(data.getData()), 4096));
        cache.evictAll();
        loadPair();
      } catch (Exception error) {
        toast("配对文件无效");
      }
    }
  }
  void toast(String message) {
    Toast.makeText(this, message, Toast.LENGTH_LONG).show();
  }
  String label() {
    for (int index = 0; index < KEYS.length; index++)
      if (KEYS[index].equals(tab))
        return LABELS[index];
    return tab;
  }
  void navigate(String key) {
    detailTrail.clear();
    entityTrail.clear();
    returnTab = "";
    tab = key;
    filter = "";
    term = "";
    parent = 0;
    parentName = "";
    savedIndex = 0;
    screen();
    load(false);
  }
  HorizontalScrollView strip(LinearLayout row) {
    HorizontalScrollView scroll = new HorizontalScrollView(this);
    scroll.setHorizontalScrollBarEnabled(false);
    scroll.addView(row);
    return scroll;
  }
  void screen() {
    base();
    detail = null;
    LinearLayout header = box(false);
    header.setGravity(Gravity.CENTER_VERTICAL);
    heading = text(parent > 0 ? parentName : label(), 26, FG);
    heading.setSingleLine(true);
    weight(header, heading);
    header.addView(button("连接", this::connection));
    root.addView(header);
    LinearLayout tabs = box(false);
    HorizontalScrollView rail = strip(tabs);
    for (int index = 0; index < KEYS.length; index++) {
      final String key = KEYS[index];
      Button choice = button(LABELS[index], () -> navigate(key));
      tabs.addView(choice);
      if (key.equals(tab)) {
        choice.setBackground(surface(PANEL, 18));
        rail.post(() -> rail.scrollTo(choice.getLeft() - dp(90), 0));
      }
    }
    root.addView(rail);
    tools = box(false);
    root.addView(strip(tools));
    controls();
    status = text("", 13, MUTED);
    status.setPadding(dp(4), dp(5), 0, dp(6));
    root.addView(status);
    grid = new GridView(this);
    grid.setNumColumns(gridColumns());
    grid.setHorizontalSpacing(dp(8));
    grid.setVerticalSpacing(dp(8));
    grid.setStretchMode(GridView.STRETCH_COLUMN_WIDTH);
    grid.setCacheColorHint(BG);
    adapter = new Cards();
    grid.setAdapter(adapter);
    grid.setOnItemClickListener((view, cell, index, id) -> open(items.get(index)));
    weight(root, grid);
    next = button("加载更多", () -> load(true));
    root.addView(next);
    next.setVisibility(View.GONE);
    grid.setOnScrollListener(new AbsListView.OnScrollListener() {
      public void onScrollStateChanged(AbsListView list, int state) {}
      public void onScroll(AbsListView list, int first, int count, int total) {
        if (list == grid && tab.equals("home") && first > 0 && count > 0 && total > 0
            && first + count >= total - 2 && more && !loading)
          load(true);
      }
    });
  }
  int gridColumns() {
    return tab.equals("lists") || tab.equals("recap") ? 1 : tab.equals("explore") ? columns : 2;
  }
  void controls() {
    tools.removeAllViews();
    if (parent > 0) {
      tools.addView(button("‹ 返回", this::onBackPressed));
      if (filter.equals("person")) {
        tools.addView(button(tab.equals("videos") ? "看图片" : "看视频", () -> {
          tab = tab.equals("videos") ? "images" : "videos";
          screen();
          load(false);
        }));
      }
    } else if (tab.equals("home")) {
      option("全部视频", "");
      option("继续观看", "resume");
      option("追到哪了", "progress");
      option("今晚看什么", "tonight");
      option("最近添加", "recent");
      option("想看已在库", "watchlist");
      option("本月回顾", "month");
    } else if (tab.equals("videos") || tab.equals("images")) {
      option("全部", "");
      option("收藏", "favorite");
      if (tab.equals("videos"))
        option("继续观看", "resume");
    } else if (tab.equals("lists")) {
      option("想看", "");
      option("榜单", "chart");
      option("观影记录", "diary");
      option("观看书签", "bookmarks");
    } else if (tab.equals("recap")) {
      option("今天", "");
      option("本月", new java.text.SimpleDateFormat("yyyy-MM", Locale.US).format(new Date()));
      option("今年", new java.text.SimpleDateFormat("yyyy", Locale.US).format(new Date()));
      tools.addView(button("选择日期", () -> {
        Calendar now = Calendar.getInstance();
        new DatePickerDialog(this,
            (picker, y, m, d)
                -> setFilter(String.format(Locale.US, "%04d-%02d", y, m + 1)),
            now.get(Calendar.YEAR), now.get(Calendar.MONTH), 1)
            .show();
      }));
    } else if (tab.equals("explore")) {
      option("混合", "");
      option("视频", "video");
      option("图片", "image");
      tools.addView(button("缩放", () -> {
        columns = columns % 3 + 1;
        grid.setNumColumns(columns);
      }));
    }
    if (Arrays.asList("people", "collections", "videos", "images", "lists").contains(tab))
      tools.addView(button(term.isEmpty() ? "搜索" : "搜索: " + term,
          () -> input("搜索" + label(), term, false, value -> {
            term = value;
            controls();
            load(false);
          })));
    tools.addView(button(tab.equals("discover") || tab.equals("explore") || filter.equals("tonight")
            ? "换一批"
            : "刷新",
        () -> load(false)));
    if (tab.equals("home"))
      tools.addView(button("清除播放缓存",
          ()
              -> new AlertDialog.Builder(this)
                  .setTitle("清除手机播放缓存？")
                  .setMessage("只清除这部手机已缓冲的视频，不改动电脑上的文件或断点。")
                  .setNegativeButton("取消", null)
                  .setPositiveButton("清除", (dialog, which) -> transfers.execute(() -> {
                    try {
                      PlaybackCache.clear(this);
                      runOnUiThread(() -> toast("播放缓存已清除"));
                    } catch (IOException error) {
                      runOnUiThread(() -> toast("缓存清除失败"));
                    }
                  }))
                  .show()));
  }
  void option(String name, String value) {
    Button b = button(name, () -> setFilter(value));
    if (value.equals(filter))
      b.setTextColor(FG);
    tools.addView(b);
  }
  void setFilter(String value) {
    filter = value;
    savedIndex = 0;
    controls();
    load(false);
  }
  interface Answer {
    void set(String value);
  }
  void input(String title, String initial, boolean secret, Answer callback) {
    EditText field = new EditText(this);
    field.setSingleLine(true);
    if (secret)
      field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
    field.setText(initial);
    new AlertDialog.Builder(this)
        .setTitle(title)
        .setView(field)
        .setNegativeButton("取消", null)
        .setPositiveButton(
            "确定", (dialog, index) -> callback.set(field.getText().toString().trim()))
        .show();
  }
  void connection() {
    new AlertDialog.Builder(this)
        .setTitle("局域网连接")
        .setMessage("已配对电脑：" + client.host
            + "\nHTTPS · 证书指纹校验。更换 Wi-Fi 后可修改地址，仍只信任原电脑。")
        .setPositiveButton("修改地址",
            (dialog, index)
                -> input("电脑局域网 IPv4", client.host, false,
                    value -> {
                      try {
                        JSONObject changed =
                            new JSONObject(client.pair.toString()).put("host", value);
                        UsbPairing.save(this, changed.toString().getBytes("UTF-8"));
                        loadPair();
                      } catch (Exception error) {
                        toast("局域网地址无效");
                      }
                    }))
        .setNeutralButton("重新配对", (dialog, index) -> importPair())
        .setNegativeButton("关闭", null)
        .show();
  }
  void load(boolean append) {
    if (append && (loading || !more))
      return;
    final int version = ++epoch, offset = append ? nextOffset : 0;
    if (!append) {
      more = false;
      items.clear();
      adapter.notifyDataSetChanged();
      grid.setSelection(0);
    }
    loading = true;
    status.setText("正在读取电脑片库…");
    next.setVisibility(View.GONE);
    final String activeTab = tab, activeFilter = filter, keyword = term;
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
          if (rows != null)
            for (int index = 0; index < rows.length(); index++)
              items.add(rows.optJSONObject(index));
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
        });
      } catch (Exception error) {
        runOnUiThread(() -> {
          if (version != epoch)
            return;
          loading = false;
          status.setText("读取失败 · " + error.getLocalizedMessage());
          if (error instanceof LanClient.Failure && ((LanClient.Failure) error).status == 401)
            pin();
        });
      }
    });
  }
  void pin() {
    input("输入桌面手机访问 PIN", "", true, value -> {
      final LanClient api = client;
      network.execute(() -> {
        try {
          api.json("/short-api/auth", new JSONObject().put("pin", value));
          runOnUiThread(() -> load(false));
        } catch (Exception error) {
          runOnUiThread(() -> toast(error.getMessage()));
        }
      });
    });
  }
  void open(JSONObject card) {
    String kind = card.optString("kind");
    if (kind.equals("person") || kind.equals("collection")) {
      returnTab = tab;
      tab = "videos";
      filter = kind;
      term = "";
      parent = card.optLong("id");
      parentName = card.optString("title");
      screen();
      load(false);
      return;
    }
    if (kind.equals("note")) {
      new AlertDialog.Builder(this)
          .setTitle(card.optString("title"))
          .setMessage(card.optString("detail"))
          .setPositiveButton("关闭", null)
          .show();
      return;
    }
    savedIndex = grid.getFirstVisiblePosition();
    present(card, false, false);
  }
  void present(JSONObject card, boolean playerPage, boolean preview) {
    present(card, playerPage, preview, -1, "");
  }
  void present(JSONObject card, boolean playerPage, boolean preview, long at, String version) {
    if (detail != null)
      detail.close();
    base();
    detail = new ViewerDetail(this, client, card, preview, playerPage);
    detail.requestedStart = at;
    detail.expectedVersion = version;
    detail.show();
  }
  void showListStatus() {
    status.setText((listTitle.isEmpty() ? "" : listTitle + "  ·  ")
        + (items.isEmpty() ? "暂无内容" : "已显示 " + items.size() + " 项"));
    next.setVisibility(more ? View.VISIBLE : View.GONE);
  }
  void leaveDetail(boolean refresh) {
    if (detail == null)
      return;
    detail.close();
    detail = null;
    if (!detailTrail.isEmpty() && !refresh) {
      present(detailTrail.pop(), false, false);
      return;
    }
    detailTrail.clear();
    screen();
    loading = false;
    if (refresh) {
      savedIndex = 0;
      load(false);
    } else {
      showListStatus();
      grid.setSelection(savedIndex);
      savedIndex = 0;
    }
  }
  void related(JSONObject owner, JSONObject target) {
    if (detailTrail.size() >= 20)
      detailTrail.removeLast();
    detailTrail.push(owner);
    present(target, false, false);
  }
  void browseEntity(String kind, JSONObject entity) {
    if (entityTrail.size() >= 8)
      entityTrail.removeLast();
    entityTrail.push(new EntityReturn());
    if (detail != null)
      detail.close();
    detailTrail.clear();
    returnTab = tab;
    tab = "videos";
    filter = kind;
    term = "";
    parent = entity.optLong("id");
    parentName = entity.optString("name");
    savedIndex = 0;
    screen();
    load(false);
  }
  public void onBackPressed() {
    if (detail != null) {
      if (detail.fullscreen) {
        detail.setFullscreen(false);
        return;
      }
      if (detail.playerPage) {
        present(detail.card, false, false);
        return;
      }
      leaveDetail(false);
      return;
    }
    if (parent > 0) {
      if (!entityTrail.isEmpty()) {
        entityTrail.pop().restore();
        return;
      }
      navigate(returnTab);
      return;
    }
    if (!tab.equals("home") && client != null) {
      navigate("home");
      return;
    }
    super.onBackPressed();
  }
  protected void onPause() {
    resumed = false;
    super.onPause();
    if (detail != null)
      detail.pause();
  }
  protected void onResume() {
    super.onResume();
    resumed = true;
    if (detail != null)
      detail.resume();
  }
  public void onConfigurationChanged(android.content.res.Configuration config) {
    super.onConfigurationChanged(config);
    if (detail != null)
      detail.layoutPlayer();
  }
  protected void onDestroy() {
    epoch++;
    if (detail != null)
      detail.close();
    network.shutdown();
    writes.shutdown();
    transfers.shutdown();
    art.shutdownNow();
    cache.evictAll();
    super.onDestroy();
  }
  static String clock(double seconds) {
    int count = (int) seconds;
    return String.format(Locale.US, "%d:%02d", count / 60, count % 60);
  }
  void thumbnail(ImageView view, JSONObject card) {
    String path = client.asset(card, true);
    view.setTag(path);
    view.setImageDrawable(null);
    Bitmap found = cache.get(path);
    if (found != null) {
      view.setImageBitmap(found);
      return;
    }
    final LanClient api = client;
    art.execute(() -> {
      HttpsURLConnection conn = null;
      try {
        conn = api.open(path);
        api.check(conn);
        byte[] data = LanClient.bytes(conn.getInputStream(), 3 << 20);
        Bitmap bitmap = BitmapFactory.decodeByteArray(data, 0, data.length);
        if (bitmap != null) {
          cache.put(path, bitmap);
          runOnUiThread(() -> {
            if (path.equals(view.getTag()))
              view.setImageBitmap(bitmap);
          });
        }
      } catch (Exception ignored) {
      } finally {
        if (conn != null)
          conn.disconnect();
      }
    });
  }
  final class Cards extends BaseAdapter {
    public int getCount() {
      return items.size();
    }
    public Object getItem(int position) {
      return items.get(position);
    }
    public long getItemId(int position) {
      return position;
    }
    public View getView(int position, View old, android.view.ViewGroup parent) {
      LinearLayout cell = (LinearLayout) old;
      if (cell == null) {
        cell = box(true);
        cell.setPadding(dp(8), dp(6), dp(8), dp(8));
        cell.setBackground(surface(PANEL, 10));
        ImageView image = new ImageView(ViewerActivity.this);
        image.setScaleType(ImageView.ScaleType.CENTER_CROP);
        cell.addView(image, -1, dp(91));
        TextView title = text("", 16, FG);
        title.setMaxLines(2);
        title.setEllipsize(android.text.TextUtils.TruncateAt.END);
        cell.addView(title);
        TextView caption = text("", 12, MUTED);
        caption.setSingleLine(true);
        cell.addView(caption);
      }
      JSONObject card = items.get(position);
      String kind = card.optString("kind");
      boolean media = kind.equals("video") || kind.equals("image");
      ImageView image = (ImageView) cell.getChildAt(0);
      image.setVisibility(media ? View.VISIBLE : View.GONE);
      if (media)
        thumbnail(image, card);
      else
        image.setTag(null);
      ((TextView) cell.getChildAt(1)).setText(card.optString("title"));
      String desc = card.optString("detail");
      ((TextView) cell.getChildAt(2))
          .setText(card.optBoolean("favorite") ? "★ 已收藏"
                  : kind.equals("video")       ? "▶ 视频  " + clock(card.optDouble("duration", 0))
                  : kind.equals("image")       ? "图片"
                  : desc.isEmpty()             ? "查看详情 ›"
                                               : desc);
      return cell;
    }
  }
}
