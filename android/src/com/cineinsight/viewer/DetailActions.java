package com.cineinsight.viewer;

import android.app.AlertDialog;
import android.graphics.Color;
import android.text.InputType;
import android.view.View;
import android.widget.*;
import java.util.ArrayList;
import org.json.*;

final class DetailActions {
  final VideoInfo owner;
  final ViewerActivity ui;
  final ViewerDetail detail;
  final LinearLayout sections;
  boolean saving;
  DetailActions(VideoInfo owner) {
    this.owner = owner;
    ui = owner.ui;
    detail = owner.detail;
    sections = owner.sections;
  }
  JSONObject data(Object... values) {
    JSONObject result = new JSONObject();
    try {
      for (int n = 0; n < values.length; n += 2) result.put((String) values[n], values[n + 1]);
    } catch (JSONException e) {
      throw new IllegalArgumentException(e);
    }
    return result;
  }
  void write(String action, JSONObject body) {
    if (saving)
      return;
    saving = true;
    ui.writes.execute(() -> {
      try {
        detail.api.json(detail.action(action), body);
        ui.runOnUiThread(() -> {
          saving = false;
          if (!detail.closed) {
            ui.toast("已保存");
            owner.load();
          }
        });
      } catch (Exception e) {
        ui.runOnUiThread(() -> {
          saving = false;
          if (!detail.closed)
            ui.toast("未保存，请刷新资料并重试");
        });
      }
    });
  }
  LinearLayout row(String title) {
    TextView header = ui.text(title, 16, ViewerActivity.FG);
    header.setPadding(0, ui.dp(12), 0, ui.dp(4));
    sections.addView(header);
    LinearLayout row = ui.box(false);
    sections.addView(ui.strip(row));
    return row;
  }
  void action(LinearLayout row, String title, Runnable run) {
    Button button = ui.button(title, run);
    button.setAllCaps(false);
    row.addView(button);
  }
  String name(JSONArray items, int index) {
    JSONObject entity = items.optJSONObject(index);
    return entity == null ? items.optString(index)
                          : entity.optString("name", entity.optString("title"));
  }
  void render(JSONObject info) {
    sections.removeAllViews();
    LinearLayout controls = row("观看操作");
    boolean watched = info.optBoolean("watched");
    action(controls, watched ? "已看 · 标为未看" : "标记已看",
        () -> write("watched", data("watched", !watched)));
    String rating = info.isNull("rating") ? "未评分" : info.optString("rating") + " 分";
    action(controls, "评分 · " + rating, () -> {
      String[] labels = new String[22];
      labels[0] = "清除评分";
      for (int i = 1; i < labels.length; i++) labels[i] = ((i - 1) / 2.0) + " 分";
      new AlertDialog.Builder(ui)
          .setTitle("个人评分（满分 10 分）")
          .setItems(labels,
              (d, index)
                  -> write("rating",
                      index == 0 ? data("clear", true) : data("rating", (index - 1) / 2.0)))
          .setNegativeButton("取消", null)
          .show();
    });
    if (info.optBoolean("queue_available"))
      action(controls, "加入桌面待播", () -> write("queue", data()));
    if (info.has("display_title"))
      action(controls, "编辑资料…", () -> {
        String[] names = {"显示标题", "原名", "简介", "年份"},
                 fields = {"display_title", "original_title", "description", "year"};
        new AlertDialog.Builder(ui)
            .setTitle("编辑资料")
            .setItems(names,
                (dialog, index) -> {
                  String field = fields[index];
                  String old = info.isNull(field) ? "" : info.optString(field);
                  EditText input = new EditText(ui);
                  input.setSingleLine(index != 2);
                  if (index == 3)
                    input.setInputType(InputType.TYPE_CLASS_NUMBER);
                  input.setText(old);
                  new AlertDialog.Builder(ui)
                      .setTitle(names[index])
                      .setView(input)
                      .setPositiveButton("保存",
                          (d, n)
                              -> write("metadata",
                                  data("field", field, "before", old, "value",
                                      input.getText().toString())))
                      .setNegativeButton("取消", null)
                      .show();
                })
            .show();
      });
    LinearLayout tags = row("标签");
    action(tags, "＋ 添加标签", () -> tagSearch(""));
    JSONArray active = info.optJSONArray("tags");
    if (active != null)
      for (int i = 0; i < active.length(); i++) {
        JSONObject tag = active.optJSONObject(i);
        if (tag == null) {
          tags.addView(ui.text(name(active, i), 14, ViewerActivity.MUTED));
          continue;
        }
        Button chip = ui.button(tag.optString("name"), () -> ui.browseEntity("tag", tag));
        chip.setAllCaps(false);
        int color = ViewerActivity.PANEL;
        try {
          color = (Color.parseColor(tag.optString("color")) & 0x00ffffff) | 0x66000000;
        } catch (IllegalArgumentException ignored) {
        }
        chip.setBackground(ui.surface(color, 16));
        tags.addView(chip);
      }
    if (active != null && active.length() > 0)
      action(tags, "管理关联…", () -> {
        ArrayList<JSONObject> manual = new ArrayList<>();
        for (int i = 0; i < active.length(); i++) {
          JSONObject t = active.optJSONObject(i);
          if (t != null && !t.optBoolean("automatic"))
            manual.add(t);
        }
        if (manual.isEmpty()) {
          ui.toast("自动标签不可在此移除");
          return;
        }
        String[] names = new String[manual.size()];
        for (int i = 0; i < names.length; i++) names[i] = manual.get(i).optString("name");
        new AlertDialog.Builder(ui)
            .setTitle("选择要从本片移除的标签")
            .setItems(names,
                (d, i)
                    -> new AlertDialog.Builder(ui)
                        .setTitle("从本片移除“" + names[i] + "”？")
                        .setMessage("只解除这部视频的关联，不删除片库标签。")
                        .setPositiveButton("移除关联",
                            (dlg, j)
                                -> write("tag",
                                    data("tag_id", manual.get(i).optLong("id"), "attached", false)))
                        .setNegativeButton("取消", null)
                        .show())
            .show();
      });
    entities(info, "people", "人物", "person");
    entities(info, "collections", "作品集", "collection");
    markers(info, "chapters", "章节", false);
    markers(info, "bookmarks", "片段书签", true);
    videos(info, "versions", "其他版本");
    videos(info, "related", "相关推荐");
    JSONArray history = info.optJSONArray("history");
    if (history != null && history.length() > 0) {
      LinearLayout row = row("观看记录 · 最近 " + history.length() + " 次");
      action(row, "查看记录", () -> {
        String[] times = new String[history.length()];
        for (int i = 0; i < times.length; i++) times[i] = history.optString(i);
        new AlertDialog.Builder(ui)
            .setTitle("最近观看记录")
            .setItems(times, null)
            .setNegativeButton("关闭", null)
            .show();
      });
    }
  }
  void tagSearch(String term) {
    ui.network.execute(() -> {
      try {
        JSONObject response = detail.api.json(LanClient.API + "details/video/"
                + detail.card.optLong("id") + "?tag_search=" + LanClient.esc(term),
            null);
        ui.runOnUiThread(() -> {
          if (detail.closed)
            return;
          JSONArray options = response.optJSONArray("items");
          int count = options == null ? 0 : options.length();
          String[] names = new String[count + (term.isEmpty() ? 1 : 2)];
          names[0] = term.isEmpty() ? "搜索 / 新建标签…" : "重新搜索…";
          if (!term.isEmpty())
            names[1] = "新建并添加：" + term;
          int offset = names.length - count;
          for (int i = 0; i < count; i++) names[i + offset] = name(options, i);
          new AlertDialog.Builder(ui)
              .setTitle(response.optBoolean("more") ? "添加标签（搜索可查更多）" : "添加标签")
              .setItems(names,
                  (d, i) -> {
                    if (i == 0) {
                      ui.input("搜索或新建标签", term, false, v -> tagSearch(v.trim()));
                    } else if (i < offset) {
                      write("tag", data("name", term, "attached", true));
                    } else
                      write("tag",
                          data("tag_id", options.optJSONObject(i - offset).optLong("id"),
                              "attached", true));
                  })
              .setNegativeButton("取消", null)
              .show();
        });
      } catch (Exception e) {
        ui.runOnUiThread(() -> {
          if (!detail.closed)
            ui.toast("无法读取标签，请检查桌面版本");
        });
      }
    });
  }
  void entities(JSONObject info, String field, String label, String kind) {
    JSONArray list = info.optJSONArray(field);
    if (list == null || list.length() == 0)
      return;
    LinearLayout row = row(label);
    for (int i = 0; i < list.length(); i++) {
      JSONObject item = list.optJSONObject(i);
      if (item != null)
        action(row, name(list, i), () -> ui.browseEntity(kind, item));
      else
        row.addView(ui.text(name(list, i), 14, ViewerActivity.MUTED));
    }
  }
  void videos(JSONObject info, String key, String label) {
    JSONArray list = info.optJSONArray(key);
    if (list == null || list.length() == 0)
      return;
    LinearLayout row = row(label);
    for (int i = 0; i < list.length(); i++) {
      JSONObject item = list.optJSONObject(i);
      if (item != null)
        action(row, item.optString("title"), () -> ui.related(detail.card, item));
    }
  }
  void markers(JSONObject info, String key, String label, boolean bookmarks) {
    JSONArray list = info.optJSONArray(key);
    int size = list == null ? 0 : list.length();
    if (!bookmarks && size == 0)
      return;
    LinearLayout row = row(label);
    if (bookmarks && owner.version.length() == 64)
      action(row, "＋ 在断点记书签", () -> {
        long at = Math.max(0, Math.round(detail.card.optDouble("position", 0) * 1000));
        ui.input("书签名称 · " + ViewerActivity.clock(at / 1000.), "", false,
            title
            -> write("bookmark", data("title", title, "start_ms", at, "version", owner.version)));
      });
    if (size == 0)
      return;
    action(row, "查看 " + (info.optBoolean("more_" + key) ? "前 " : "") + size + " 项", () -> {
      String[] names = new String[size];
      for (int i = 0; i < size; i++) {
        JSONObject m = list.optJSONObject(i);
        names[i] = ViewerActivity.clock(m.optLong("start_ms") / 1000.) + "  " + m.optString("title")
            + (m.optBoolean("current") ? "" : " · 原片已变");
      }
      new AlertDialog.Builder(ui)
          .setTitle(label)
          .setItems(names,
              (d, i) -> {
                JSONObject m = list.optJSONObject(i);
                if (!m.optBoolean("current")) {
                  ui.toast("原片已变化，未套用旧时间");
                  return;
                }
                ui.present(detail.card, true, false, m.optLong("start_ms"), owner.version);
              })
          .setNegativeButton("关闭", null)
          .show();
    });
  }
}
