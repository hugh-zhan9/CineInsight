package com.cineinsight.viewer;

import android.app.AlertDialog;
import android.view.View;
import android.widget.*;
import java.util.Locale;
import org.json.*;

final class VideoInfo {
  final ViewerDetail detail;
  final ViewerActivity ui;
  Button remove, play;
  TextView metadata, title;
  LinearLayout sections;
  DetailActions actions;
  Button prepareFile;
  PlaybackCache.Download download;
  String version = "";
  VideoInfo(ViewerDetail detail) {
    this.detail = detail;
    ui = detail.ui;
  }
  void show() {
    ScrollView scroll = new ScrollView(ui);
    LinearLayout body = ui.box(true);
    body.setPadding(ui.dp(8), ui.dp(8), ui.dp(8), ui.dp(24));
    scroll.addView(body);
    ui.weight(ui.root, scroll);
    body.addView(ui.text("视频详情", 15, ViewerActivity.ACCENT));
    title = ui.text(detail.card.optString("title"), 23, ViewerActivity.FG);
    body.addView(title);
    ImageView art = new ImageView(ui);
    art.setScaleType(ImageView.ScaleType.FIT_CENTER);
    body.addView(art, -1, ui.dp(130));
    ui.thumbnail(art, detail.card);
    LinearLayout buttons = ui.box(false);
    body.addView(buttons);
    play = ui.button("播放原片", () -> ui.present(detail.card, true, false));
    buttons.addView(play);
    if (ui.tab.equals("explore"))
      buttons.addView(ui.button("预览 15 秒", () -> ui.present(detail.card, true, true)));
    prepareFile = ui.button("先缓存整片", () -> {
      if (download != null) {
        stopDownload();
        return;
      }
      new AlertDialog.Builder(ui)
          .setTitle("先缓存整片？")
          .setMessage("网络比片源码率慢时，可等完成后再播放。使用本机应用缓存；离开详情或切到后台会"
                      + "停止，已存部分保留。下次播放仍需连接电脑核验权限。")
          .setPositiveButton("开始缓存", (d, i) -> startDownload())
          .setNegativeButton("取消", null)
          .show();
    });
    body.addView(prepareFile);
    metadata = ui.text("正在读取资料…", 16, ViewerActivity.FG);
    body.addView(metadata);
    sections = ui.box(true);
    body.addView(sections);
    actions = new DetailActions(this);
    remove = ui.button("删除视频…", this::chooseRemoval);
    remove.setEnabled(false);
    body.addView(remove);
    body.addView(ui.button("清除此片播放缓存…",
        ()
            -> new AlertDialog.Builder(ui)
                .setTitle("清除此片在手机上的缓存？")
                .setMessage("下次需要重新缓冲，不会修改电脑原片或播放断点。")
                .setNegativeButton("取消", null)
                .setPositiveButton("清除此片缓存",
                    (dialog, which) -> {
                      stopDownload();
                      ui.transfers.execute(() -> {
                        try {
                          PlaybackCache.forget(ui, detail.api, detail.card.optLong("id"));
                          ui.runOnUiThread(() -> {
                            prepareFile.setText("先缓存整片");
                            ui.toast("此片播放缓存已清除");
                          });
                        } catch (java.io.IOException error) {
                          ui.runOnUiThread(() -> ui.toast("清除失败"));
                        }
                      });
                    })
                .show()));
    load();
  }
  void stopDownload() {
    PlaybackCache.Download run = download;
    if (run != null) {
      run.stop();
      download = null;
      prepareFile.setKeepScreenOn(false);
      prepareFile.setText("继续缓存整片");
    }
  }
  void startDownload() {
    PlaybackCache.Download run = new PlaybackCache.Download();
    download = run;
    prepareFile.setKeepScreenOn(true);
    prepareFile.setText("核验原片 · 取消缓存");
    ui.transfers.execute(() -> {
      String result;
      try {
        if (run.stopped)
          return;
        PlayerMedia source =
            new PlayerMedia(detail.api, detail.card, ui.getApplicationContext(), false);
        if (source.cache == null)
          throw new java.io.IOException("手机可用空间不足");
        source.cache.fill(run, percent -> ui.runOnUiThread(() -> {
          if (download == run && !detail.closed)
            prepareFile.setText("已缓存 " + percent + "% · 取消");
        }));
        result = "整片已缓存，可以播放";
      } catch (java.io.IOException error) {
        result = "缓存未完成："
            + (error.getMessage() != null && error.getMessage().startsWith("原片超过")
                    ? error.getMessage()
                    : "请检查网络和手机空间，已有部分会保留");
      }
      final String message = result;
      ui.runOnUiThread(() -> {
        if (download == run && !detail.closed) {
          download = null;
          prepareFile.setKeepScreenOn(false);
          prepareFile.setText(message.startsWith("整片已缓存") ? "整片已缓存" : "继续缓存整片");
          ui.toast(message);
        }
      });
    });
  }
  void load() {
    ui.network.execute(() -> {
      try {
        JSONObject info =
            detail.api.json(LanClient.API + "details/video/" + detail.card.optLong("id"), null);
        ui.runOnUiThread(() -> {
          if (detail.closed)
            return;
          version = info.optString("version");
          title.setText(info.optString("title", detail.card.optString("title")));
          try {
            detail.card.put("title", title.getText().toString());
            detail.card.put("detail", info.optString("description"));
          } catch (JSONException ignored) {
          }
          remove.setEnabled(version.length() == 64);
          double pos = detail.card.optDouble("position", info.optDouble("position"));
          double duration = info.optDouble("duration");
          play.setText(pos > 1 && pos < duration - 1 ? "继续播放" : "播放原片");
          StringBuilder text = new StringBuilder("时长：").append(ViewerActivity.clock(duration));
          if (pos > 1 && pos < duration - 1)
            text.append("    上次看到：").append(ViewerActivity.clock(pos));
          if (info.optInt("width") > 0)
            text.append("\n分辨率：")
                .append(info.optInt("width"))
                .append(" × ")
                .append(info.optInt("height"));
          if (info.optLong("size") > 0)
            text.append(String.format(
                Locale.ROOT, "\n文件大小：%.1f MiB", info.optLong("size") / 1048576.0));
          if (info.optInt("year") > 0)
            text.append("\n年份：").append(info.optInt("year"));
          if (!info.optString("original_title").isEmpty())
            text.append("\n原名：").append(info.optString("original_title"));
          if (!info.optString("description").isEmpty())
            text.append("\n\n").append(info.optString("description"));
          metadata.setText(text);
          actions.render(info);
        });
      } catch (Exception error) {
        ui.runOnUiThread(() -> {
          if (!detail.closed) {
            boolean missing =
                error instanceof LanClient.Failure && ((LanClient.Failure) error).status == 404;
            metadata.setText("时长：" + ViewerActivity.clock(detail.card.optDouble("duration"))
                + "\n" + detail.card.optString("detail") + "\n"
                + (missing ? "电脑未提供该条目的完整详情，请确认原片仍在库并更新桌面端。"
                           : "未能读取完整资料，点此重试"));
            metadata.setOnClickListener(v -> load());
          }
        });
      }
    });
  }
  void chooseRemoval() {
    new AlertDialog.Builder(ui)
        .setTitle("删除方式")
        .setItems(new String[] {"仅从片库移除（保留原文件）", "将电脑原文件移入系统废纸篓"},
            (dialog, which) -> confirm(which == 1))
        .setNegativeButton("取消", null)
        .show();
  }
  void confirm(boolean file) {
    String title = detail.card.optString("title");
    new AlertDialog.Builder(ui)
        .setTitle(file ? "确认将原文件移入电脑废纸篓？" : "确认仅从片库移除？")
        .setMessage(title + "\n\n"
            + (file ? "会移动电脑上的文件；不会永久删除。" : "原文件留在原处。")
            + "可在桌面端回收站查看。")
        .setNegativeButton("取消", null)
        .setPositiveButton(file ? "移入废纸篓" : "仅移除记录",
            (dialog, which) -> {
              remove.setEnabled(false);
              stopDownload();
              String expected = version;
              ui.writes.execute(() -> {
                try {
                  detail.api.json(detail.action("trash"),
                      new JSONObject()
                          .put("mode", file ? "trash" : "record")
                          .put("version", expected));
                  boolean cleared;
                  try {
                    ui.transfers
                        .submit(() -> {
                          PlaybackCache.forget(ui, detail.api, detail.card.optLong("id"));
                          return null;
                        })
                        .get();
                    cleared = true;
                  } catch (Exception error) {
                    cleared = false;
                  }
                  final String notice = cleared ? "已移除，可在电脑回收站查看"
                                                : "已从片库移除，请在手机首页清除播放缓存";
                  ui.runOnUiThread(() -> {
                    if (!detail.closed) {
                      ui.toast(notice);
                      ui.leaveDetail(true);
                    }
                  });
                } catch (Exception error) {
                  ui.runOnUiThread(() -> {
                    if (!detail.closed) {
                      ui.toast("未能删除，请重新核对资料或在电脑处理");
                      load();
                    }
                  });
                }
              });
            })
        .show();
  }
}
