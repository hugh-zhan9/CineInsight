package com.cineinsight.viewer;

import android.content.res.ColorStateList;
import android.graphics.Color;
import android.os.Handler;
import android.os.Looper;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class DetailSheets {
  interface InputCallback {
    void onSubmit(String value);
  }

  private static JSONObject data(Object... values) {
    JSONObject result = new JSONObject();
    try {
      for (int n = 0; n < values.length; n += 2) result.put((String) values[n], values[n + 1]);
    } catch (JSONException e) {
      throw new IllegalArgumentException(e);
    }
    return result;
  }

  static EditText styledInput(
      ViewerActivity ui, String hint, String initial, boolean secret, boolean multiline) {
    EditText field = new EditText(ui);
    field.setHint(hint);
    field.setHintTextColor(UiTheme.TEXT_MUTED);
    field.setTextColor(UiTheme.TEXT_PRIMARY);
    field.setTextSize(15f);
    field.setBackground(UiTheme.cardBg(ui, UiTheme.SURFACE, 12, UiTheme.STROKE));
    field.setPadding(
        UiTheme.dp(ui, 14), UiTheme.dp(ui, 11), UiTheme.dp(ui, 14), UiTheme.dp(ui, 11));
    if (multiline) {
      field.setSingleLine(false);
      field.setMinLines(3);
      field.setMaxLines(6);
      field.setGravity(Gravity.TOP | Gravity.START);
    } else {
      field.setSingleLine(true);
    }
    if (secret)
      field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
    if (initial != null)
      field.setText(initial);
    return field;
  }

  static void showInputSheet(ViewerActivity ui, String title, String hint, String initial,
      boolean secret, String confirmLabel, InputCallback callback) {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet(title);
    EditText input = styledInput(ui, hint, initial, secret, false);
    LinearLayout.LayoutParams inLp = new LinearLayout.LayoutParams(-1, -2);
    inLp.bottomMargin = UiTheme.dp(ui, 14);
    sheet.body.addView(input, inLp);

    LinearLayout actions = UiTheme.box(ui, false);
    actions.setGravity(Gravity.END);
    LinearLayout cancel = UiTheme.pillButton(
        ui, "取消", 0, UiTheme.SURFACE, UiTheme.TEXT_SECONDARY, UiTheme.STROKE, sheet::dismiss);
    LinearLayout.LayoutParams cLp = new LinearLayout.LayoutParams(-2, -2);
    cLp.rightMargin = UiTheme.dp(ui, 10);
    actions.addView(cancel, cLp);

    LinearLayout ok = UiTheme.pillButton(
        ui, confirmLabel, R.drawable.ic_check, UiTheme.ACCENT, UiTheme.ACCENT_DARK, 0, () -> {
          String value = input.getText().toString().trim();
          sheet.dismiss();
          callback.onSubmit(value);
        });
    actions.addView(ok);
    sheet.body.addView(actions);
    input.post(() -> {
      input.requestFocus();
      input.setSelection(input.getText().length());
    });
  }

  static void showConfirmSheet(ViewerActivity ui, String title, String message,
      String confirmLabel, boolean danger, Runnable onConfirm) {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet(title);
    TextView msg = UiTheme.text(ui, message, 14f, UiTheme.TEXT_SECONDARY, false);
    msg.setLineSpacing(UiTheme.dpF(ui, 4), 1f);
    LinearLayout.LayoutParams mLp = new LinearLayout.LayoutParams(-1, -2);
    mLp.bottomMargin = UiTheme.dp(ui, 16);
    sheet.body.addView(msg, mLp);

    LinearLayout actions = UiTheme.box(ui, false);
    actions.setGravity(Gravity.END);
    LinearLayout cancel = UiTheme.pillButton(
        ui, "取消", 0, UiTheme.SURFACE, UiTheme.TEXT_SECONDARY, UiTheme.STROKE, sheet::dismiss);
    LinearLayout.LayoutParams cLp = new LinearLayout.LayoutParams(-2, -2);
    cLp.rightMargin = UiTheme.dp(ui, 10);
    actions.addView(cancel, cLp);

    int bg = danger ? UiTheme.DANGER : UiTheme.ACCENT;
    int fg = danger ? 0xFF1A0707 : UiTheme.ACCENT_DARK;
    LinearLayout ok = UiTheme.pillButton(ui, confirmLabel, 0, bg, fg, 0, () -> {
      sheet.dismiss();
      onConfirm.run();
    });
    actions.addView(ok);
    sheet.body.addView(actions);
  }

  static void showConnectionSheet(
      ViewerActivity ui, LanClient client, Runnable onEditIp, Runnable onRePair) {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("局域网连接");
    LinearLayout infoCard = UiTheme.box(ui, true);
    infoCard.setBackground(UiTheme.cardBg(ui, UiTheme.SURFACE, 14, UiTheme.STROKE));
    infoCard.setPadding(
        UiTheme.dp(ui, 14), UiTheme.dp(ui, 12), UiTheme.dp(ui, 14), UiTheme.dp(ui, 12));
    infoCard.addView(
        UiTheme.text(ui, "已配对电脑：" + client.host, 15f, UiTheme.TEXT_PRIMARY, true));
    TextView sub = UiTheme.text(
        ui, "HTTPS · 固定证书指纹校验。更换 Wi-Fi 后可修改地址，仍只信任原电脑。", 13f,
        UiTheme.TEXT_SECONDARY, false);
    sub.setPadding(0, UiTheme.dp(ui, 6), 0, 0);
    infoCard.addView(sub);
    LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(-1, -2);
    cardLp.bottomMargin = UiTheme.dp(ui, 14);
    sheet.body.addView(infoCard, cardLp);

    LinearLayout actions = UiTheme.box(ui, false);
    LinearLayout editBtn = UiTheme.pillButton(ui, "修改电脑 IP", R.drawable.ic_edit,
        UiTheme.ACCENT, UiTheme.ACCENT_DARK, 0, () -> {
          sheet.dismiss();
          onEditIp.run();
        });
    LinearLayout.LayoutParams eLp = new LinearLayout.LayoutParams(0, -2, 1f);
    eLp.rightMargin = UiTheme.dp(ui, 8);
    actions.addView(editBtn, eLp);

    LinearLayout pairBtn = UiTheme.pillButton(ui, "重新导入配对", R.drawable.ic_link,
        UiTheme.SURFACE, UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> {
          sheet.dismiss();
          onRePair.run();
        });
    actions.addView(pairBtn, new LinearLayout.LayoutParams(0, -2, 1f));
    sheet.body.addView(actions);
  }

  static UiTheme.BottomSheetOverlay showBookmarkSheet(ViewerActivity ui, LanClient api,
      JSONObject card, long atMs, String version, Runnable onSaved) {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("在当前断点记书签");
    LinearLayout badge = UiTheme.box(ui, false);
    badge.setGravity(Gravity.CENTER_VERTICAL);
    badge.setBackground(UiTheme.pillBg(ui, UiTheme.ACCENT_SOFT, UiTheme.ACCENT));
    badge.setPadding(UiTheme.dp(ui, 12), UiTheme.dp(ui, 6), UiTheme.dp(ui, 12), UiTheme.dp(ui, 6));
    ImageView icon = UiTheme.icon(ui, R.drawable.ic_bookmark, 15, UiTheme.ACCENT);
    LinearLayout.LayoutParams iLp =
        new LinearLayout.LayoutParams(UiTheme.dp(ui, 15), UiTheme.dp(ui, 15));
    iLp.rightMargin = UiTheme.dp(ui, 6);
    badge.addView(icon, iLp);
    badge.addView(
        UiTheme.text(ui, "时间点 " + UiTheme.clockMs(atMs), 13f, UiTheme.ACCENT, true));
    LinearLayout.LayoutParams bLp = new LinearLayout.LayoutParams(-2, -2);
    bLp.bottomMargin = UiTheme.dp(ui, 12);
    sheet.body.addView(badge, bLp);

    EditText titleInput = styledInput(ui, "输入书签标题（可选）", "", false, false);
    LinearLayout.LayoutParams inLp = new LinearLayout.LayoutParams(-1, -2);
    inLp.bottomMargin = UiTheme.dp(ui, 14);
    sheet.body.addView(titleInput, inLp);

    LinearLayout saveBtn = UiTheme.pillButton(ui, "保存书签", R.drawable.ic_check, UiTheme.ACCENT,
        UiTheme.ACCENT_DARK, 0, () -> {
          String title = titleInput.getText().toString().trim();
          sheet.dismiss();
          String endpoint = LanClient.API + "item/" + card.optString("kind") + "/"
              + card.optLong("id") + "/bookmark";
          ui.writes.execute(() -> {
            try {
              api.json(endpoint,
                  data("title", title, "start_ms", atMs, "version", version));
              ui.runOnUiThread(() -> {
                ui.toast("书签已保存");
                if (onSaved != null)
                  onSaved.run();
              });
            } catch (Exception e) {
              ui.runOnUiThread(() -> ui.toast("书签未保存，请确认原片未变化"));
            }
          });
        });
    sheet.body.addView(saveBtn, new LinearLayout.LayoutParams(-1, -2));
    return sheet;
  }

  static void showRatingSheet(ViewerActivity ui, LanClient api, JSONObject card, JSONObject info,
      Runnable onSaved) {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("个人评分");
    final double[] current = {info.isNull("rating") ? 0.0 : info.optDouble("rating", 0.0)};
    final boolean[] hasRating = {!info.isNull("rating")};

    TextView scoreView = UiTheme.text(ui,
        hasRating[0] ? String.format(Locale.ROOT, "%.1f 分", current[0]) : "未评分", 32f,
        UiTheme.AMBER, true);
    scoreView.setGravity(Gravity.CENTER);
    LinearLayout.LayoutParams sLp = new LinearLayout.LayoutParams(-1, -2);
    sLp.bottomMargin = UiTheme.dp(ui, 10);
    sheet.body.addView(scoreView, sLp);

    LinearLayout starsRow = UiTheme.box(ui, false);
    starsRow.setGravity(Gravity.CENTER);
    final ImageView[] stars = new ImageView[10];
    SeekBar seekBar = new SeekBar(ui);
    seekBar.setMax(20);
    seekBar.setProgressTintList(ColorStateList.valueOf(UiTheme.AMBER));
    seekBar.setThumbTintList(ColorStateList.valueOf(UiTheme.AMBER));
    seekBar.setProgressBackgroundTintList(ColorStateList.valueOf(0x33FFFFFF));

    Runnable refreshUi = () -> {
      if (!hasRating[0]) {
        scoreView.setText("未评分");
        scoreView.setTextColor(UiTheme.TEXT_MUTED);
      } else {
        scoreView.setText(String.format(Locale.ROOT, "%.1f 分", current[0]));
        scoreView.setTextColor(UiTheme.AMBER);
      }
      int filled = hasRating[0] ? (int) Math.round(current[0]) : 0;
      for (int i = 0; i < 10; i++) {
        boolean on = i < filled;
        stars[i].setImageResource(on ? R.drawable.ic_star_filled : R.drawable.ic_star_outline);
        stars[i].setColorFilter(on ? UiTheme.AMBER : UiTheme.TEXT_MUTED);
      }
    };

    for (int i = 0; i < 10; i++) {
      final int idx = i + 1;
      ImageView star = UiTheme.icon(ui, R.drawable.ic_star_outline, 26, UiTheme.TEXT_MUTED);
      star.setPadding(UiTheme.dp(ui, 2), UiTheme.dp(ui, 4), UiTheme.dp(ui, 2), UiTheme.dp(ui, 4));
      star.setOnClickListener(v -> {
        hasRating[0] = true;
        current[0] = idx * 1.0;
        seekBar.setProgress(idx * 2);
        refreshUi.run();
      });
      stars[i] = star;
      starsRow.addView(star, new LinearLayout.LayoutParams(UiTheme.dp(ui, 30), UiTheme.dp(ui, 34)));
    }
    LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(-1, -2);
    rowLp.bottomMargin = UiTheme.dp(ui, 12);
    sheet.body.addView(starsRow, rowLp);

    seekBar.setProgress(hasRating[0] ? (int) Math.round(current[0] * 2) : 0);
    seekBar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
      public void onProgressChanged(SeekBar bar, int progress, boolean fromUser) {
        if (fromUser) {
          hasRating[0] = true;
          current[0] = progress / 2.0;
          refreshUi.run();
        }
      }
      public void onStartTrackingTouch(SeekBar bar) {}
      public void onStopTrackingTouch(SeekBar bar) {}
    });
    LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(-1, -2);
    barLp.bottomMargin = UiTheme.dp(ui, 18);
    sheet.body.addView(seekBar, barLp);
    refreshUi.run();

    LinearLayout actions = UiTheme.box(ui, false);
    LinearLayout clearBtn = UiTheme.pillButton(ui, "清除评分", 0, UiTheme.SURFACE,
        UiTheme.TEXT_SECONDARY, UiTheme.STROKE, () -> {
          sheet.dismiss();
          submitAction(ui, api, card, "rating", data("clear", true), onSaved);
        });
    LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, -2, 1f);
    clp.rightMargin = UiTheme.dp(ui, 10);
    actions.addView(clearBtn, clp);

    LinearLayout saveBtn = UiTheme.pillButton(ui, "保存评分", R.drawable.ic_check, UiTheme.ACCENT,
        UiTheme.ACCENT_DARK, 0, () -> {
          sheet.dismiss();
          JSONObject body =
              hasRating[0] ? data("rating", current[0]) : data("clear", true);
          submitAction(ui, api, card, "rating", body, onSaved);
        });
    actions.addView(saveBtn, new LinearLayout.LayoutParams(0, -2, 1f));
    sheet.body.addView(actions);
  }

  static void showEditMetadataSheet(ViewerActivity ui, LanClient api, JSONObject card,
      JSONObject info, Runnable onSaved) {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("编辑视频资料");
    String oldDisplay = info.isNull("display_title") ? "" : info.optString("display_title");
    String oldOriginal = info.isNull("original_title") ? "" : info.optString("original_title");
    String oldYear = info.isNull("year") ? "" : info.optString("year");
    String oldDesc = info.isNull("description") ? "" : info.optString("description");

    EditText displayInput = styledInput(ui, "显示标题（留空使用文件名）", oldDisplay, false, false);
    EditText originalInput = styledInput(ui, "原片名称", oldOriginal, false, false);
    EditText yearInput = styledInput(ui, "年份（如 2024）", oldYear, false, false);
    yearInput.setInputType(InputType.TYPE_CLASS_NUMBER);
    EditText descInput = styledInput(ui, "简介与备注", oldDesc, false, true);

    addLabeledField(ui, sheet.body, "显示标题", displayInput);
    addLabeledField(ui, sheet.body, "原名", originalInput);
    addLabeledField(ui, sheet.body, "年份", yearInput);
    addLabeledField(ui, sheet.body, "简介", descInput);

    LinearLayout saveBtn = UiTheme.pillButton(ui, "保存更改", R.drawable.ic_check, UiTheme.ACCENT,
        UiTheme.ACCENT_DARK, 0, () -> {
          String newDisplay = displayInput.getText().toString().trim();
          String newOriginal = originalInput.getText().toString().trim();
          String newYear = yearInput.getText().toString().trim();
          String newDesc = descInput.getText().toString().trim();

          List<JSONObject> changes = new ArrayList<>();
          if (!newDisplay.equals(oldDisplay.trim()))
            changes.add(data("field", "display_title", "before", oldDisplay, "value", newDisplay));
          if (!newOriginal.equals(oldOriginal.trim()))
            changes.add(
                data("field", "original_title", "before", oldOriginal, "value", newOriginal));
          if (!newYear.equals(oldYear.trim()))
            changes.add(data("field", "year", "before", oldYear, "value", newYear));
          if (!newDesc.equals(oldDesc.trim()))
            changes.add(data("field", "description", "before", oldDesc, "value", newDesc));

          if (changes.isEmpty()) {
            sheet.dismiss();
            return;
          }
          sheet.dismiss();
          String endpoint = LanClient.API + "item/" + card.optString("kind") + "/"
              + card.optLong("id") + "/metadata";
          ui.writes.execute(() -> {
            try {
              for (JSONObject body : changes) api.json(endpoint, body);
              ui.runOnUiThread(() -> {
                ui.toast("资料已保存");
                if (onSaved != null)
                  onSaved.run();
              });
            } catch (Exception e) {
              ui.runOnUiThread(() -> ui.toast("部分资料未保存，请刷新后重试"));
            }
          });
        });
    sheet.body.addView(saveBtn, new LinearLayout.LayoutParams(-1, -2));
  }

  private static void addLabeledField(
      ViewerActivity ui, LinearLayout parent, String label, EditText field) {
    TextView lbl = UiTheme.text(ui, label, 12.5f, UiTheme.TEXT_SECONDARY, true);
    lbl.setPadding(UiTheme.dp(ui, 2), 0, 0, UiTheme.dp(ui, 6));
    parent.addView(lbl);
    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
    lp.bottomMargin = UiTheme.dp(ui, 12);
    parent.addView(field, lp);
  }

  static void showTagSheet(ViewerActivity ui, LanClient api, JSONObject card, JSONObject info,
      Runnable onChanged) {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("管理视频标签");
    Handler debounce = new Handler(Looper.getMainLooper());

    EditText searchInput = styledInput(ui, "搜索或输入新标签名称…", "", false, false);
    LinearLayout.LayoutParams sLp = new LinearLayout.LayoutParams(-1, -2);
    sLp.bottomMargin = UiTheme.dp(ui, 12);
    sheet.body.addView(searchInput, sLp);

    TextView attachedLabel = UiTheme.text(ui, "已关联标签", 13f, UiTheme.TEXT_SECONDARY, true);
    attachedLabel.setPadding(0, 0, 0, UiTheme.dp(ui, 8));
    sheet.body.addView(attachedLabel);

    UiTheme.FlowLayout attachedFlow = new UiTheme.FlowLayout(ui, 8, 8);
    LinearLayout.LayoutParams afLp = new LinearLayout.LayoutParams(-1, -2);
    afLp.bottomMargin = UiTheme.dp(ui, 14);
    sheet.body.addView(attachedFlow, afLp);

    TextView candidatesLabel = UiTheme.text(ui, "片库标签", 13f, UiTheme.TEXT_SECONDARY, true);
    candidatesLabel.setPadding(0, 0, 0, UiTheme.dp(ui, 8));
    sheet.body.addView(candidatesLabel);

    UiTheme.FlowLayout candidatesFlow = new UiTheme.FlowLayout(ui, 8, 8);
    sheet.body.addView(candidatesFlow, new LinearLayout.LayoutParams(-1, -2));

    final List<JSONObject> activeList = new ArrayList<>();
    JSONArray initialTags = info.optJSONArray("tags");
    if (initialTags != null) {
      for (int i = 0; i < initialTags.length(); i++) {
        JSONObject t = initialTags.optJSONObject(i);
        if (t != null)
          activeList.add(t);
      }
    }
    final boolean[] closed = {false};
    sheet.setOnDismissListener(() -> {
      closed[0] = true;
      debounce.removeCallbacksAndMessages(null);
    });

    final Runnable[] reloadTags = new Runnable[1];
    Runnable renderAttached = () -> {
      attachedFlow.removeAllViews();
      if (activeList.isEmpty()) {
        attachedFlow.addView(UiTheme.text(ui, "暂无标签", 13f, UiTheme.TEXT_MUTED, false));
        return;
      }
      for (JSONObject tag : activeList) {
        boolean auto = tag.optBoolean("automatic");
        int chipColor = UiTheme.SURFACE;
        try {
          chipColor = (Color.parseColor(tag.optString("color")) & 0x00FFFFFF) | 0x55000000;
        } catch (Exception ignored) {
        }
        String text = tag.optString("name") + (auto ? " · 自动" : "");
        LinearLayout chip = UiTheme.pillButton(ui, text, auto ? 0 : R.drawable.ic_close,
            chipColor, UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> {
              if (auto) {
                ui.toast("自动标签不可在此移除");
                return;
              }
              submitAction(ui, api, card, "tag",
                  data("tag_id", tag.optLong("id"), "attached", false), () -> {
                    activeList.remove(tag);
                    if (reloadTags[0] != null)
                      reloadTags[0].run();
                    if (onChanged != null)
                      onChanged.run();
                  });
            });
        attachedFlow.addView(chip);
      }
    };

    reloadTags[0] = () -> {
      renderAttached.run();
      String term = searchInput.getText().toString().trim();
      candidatesFlow.removeAllViews();
      candidatesFlow.addView(UiTheme.text(ui, "加载标签中…", 13f, UiTheme.TEXT_MUTED, false));
      long videoId = card.optLong("id");
      ui.network.execute(() -> {
        try {
          JSONObject resp = api.json(
              LanClient.API + "details/video/" + videoId + "?tag_search=" + LanClient.esc(term),
              null);
          ui.runOnUiThread(() -> {
            if (closed[0])
              return;
            candidatesFlow.removeAllViews();
            Set<Long> attachedIds = new HashSet<>();
            boolean exactMatch = false;
            for (JSONObject a : activeList) {
              attachedIds.add(a.optLong("id"));
              if (a.optString("name").equalsIgnoreCase(term))
                exactMatch = true;
            }
            JSONArray opts = resp.optJSONArray("items");
            if (opts != null) {
              for (int i = 0; i < opts.length(); i++) {
                JSONObject item = opts.optJSONObject(i);
                if (item != null && item.optString("name").equalsIgnoreCase(term))
                  exactMatch = true;
              }
            }
            if (!term.isEmpty() && !exactMatch) {
              LinearLayout createChip = UiTheme.pillButton(ui, "＋ 新建并添加：" + term, 0,
                  UiTheme.ACCENT, UiTheme.ACCENT_DARK, 0, () -> {
                    submitAction(ui, api, card, "tag", data("name", term, "attached", true),
                        () -> {
                          searchInput.setText("");
                          refreshActiveFromServer(ui, api, videoId, activeList, () -> {
                            if (!closed[0])
                              reloadTags[0].run();
                            if (onChanged != null)
                              onChanged.run();
                          });
                        });
                  });
              candidatesFlow.addView(createChip);
            }
            if (opts != null) {
              for (int i = 0; i < opts.length(); i++) {
                JSONObject opt = opts.optJSONObject(i);
                if (opt == null)
                  continue;
                long tid = opt.optLong("id");
                if (attachedIds.contains(tid))
                  continue;
                LinearLayout chip = UiTheme.pillButton(ui, "＋ " + opt.optString("name"), 0,
                    UiTheme.SURFACE, UiTheme.TEXT_PRIMARY, UiTheme.STROKE, () -> {
                      submitAction(ui, api, card, "tag",
                          data("tag_id", tid, "attached", true), () -> {
                            activeList.add(opt);
                            if (!closed[0])
                              reloadTags[0].run();
                            if (onChanged != null)
                              onChanged.run();
                          });
                    });
                candidatesFlow.addView(chip);
              }
            }
            if (candidatesFlow.getChildCount() == 0) {
              candidatesFlow.addView(
                  UiTheme.text(ui, "无更多匹配标签", 13f, UiTheme.TEXT_MUTED, false));
            }
          });
        } catch (Exception e) {
          ui.runOnUiThread(() -> {
            if (!closed[0]) {
              candidatesFlow.removeAllViews();
              candidatesFlow.addView(
                  UiTheme.text(ui, "读取标签失败", 13f, UiTheme.DANGER, false));
            }
          });
        }
      });
    };

    final Runnable pendingSearch = () -> {
      if (!closed[0])
        reloadTags[0].run();
    };
    searchInput.addTextChangedListener(new TextWatcher() {
      public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
      public void onTextChanged(CharSequence s, int start, int before, int count) {}
      public void afterTextChanged(Editable s) {
        debounce.removeCallbacks(pendingSearch);
        debounce.postDelayed(pendingSearch, 240);
      }
    });
    reloadTags[0].run();
  }

  private static void refreshActiveFromServer(ViewerActivity ui, LanClient api, long videoId,
      List<JSONObject> activeList, Runnable done) {
    ui.network.execute(() -> {
      try {
        JSONObject info = api.json(LanClient.API + "details/video/" + videoId, null);
        JSONArray tags = info.optJSONArray("tags");
        ui.runOnUiThread(() -> {
          activeList.clear();
          if (tags != null) {
            for (int i = 0; i < tags.length(); i++) {
              JSONObject t = tags.optJSONObject(i);
              if (t != null)
                activeList.add(t);
            }
          }
          done.run();
        });
      } catch (Exception ignored) {
      }
    });
  }

  static void showTrashSheet(ViewerActivity ui, LanClient api, JSONObject card, String version,
      Runnable onStopDownload, Runnable onRemoved) {
    UiTheme.BottomSheetOverlay sheet = ui.openSheet("移除或移入废纸篓");
    Runnable[] showChoices = new Runnable[1];
    Runnable[] showConfirm = new Runnable[1];

    showChoices[0] = () -> {
      sheet.body.removeAllViews();
      sheet.titleView.setText("选择移除方式");
      LinearLayout recordCard = makeChoiceCard(ui, "仅从片库移除（保留电脑原文件）",
          "只移除片库索引记录，电脑硬盘里的视频文件保持原样。", false,
          () -> showConfirm[0].run());
      LinearLayout.LayoutParams rLp = new LinearLayout.LayoutParams(-1, -2);
      rLp.bottomMargin = UiTheme.dp(ui, 10);
      sheet.body.addView(recordCard, rLp);

      LinearLayout trashCard = makeChoiceCard(ui, "将电脑原文件移入系统废纸篓",
          "把电脑上的视频文件移到系统废纸篓；不会永久删除，可在桌面回收站查看。", true, () -> {
            sheet.body.removeAllViews();
            sheet.titleView.setText("确认移入废纸篓");
            addConfirmRemovalBody(
                ui, api, card, version, true, sheet, onStopDownload, onRemoved, showChoices[0]);
          });
      sheet.body.addView(trashCard, new LinearLayout.LayoutParams(-1, -2));
    };

    showConfirm[0] = () -> {
      sheet.body.removeAllViews();
      sheet.titleView.setText("确认仅从片库移除");
      addConfirmRemovalBody(
          ui, api, card, version, false, sheet, onStopDownload, onRemoved, showChoices[0]);
    };

    showChoices[0].run();
  }

  private static LinearLayout makeChoiceCard(ViewerActivity ui, String title, String subtitle,
      boolean danger, Runnable onClick) {
    LinearLayout card = UiTheme.box(ui, true);
    card.setClickable(true);
    card.setFocusable(true);
    card.setBackground(UiTheme.interactiveBg(ui,
        danger ? UiTheme.DANGER_SOFT : UiTheme.SURFACE,
        danger ? UiTheme.DANGER : UiTheme.STROKE, 14, UiTheme.RIPPLE_LIGHT));
    card.setPadding(
        UiTheme.dp(ui, 16), UiTheme.dp(ui, 14), UiTheme.dp(ui, 16), UiTheme.dp(ui, 14));
    card.addView(
        UiTheme.text(ui, title, 15f, danger ? UiTheme.DANGER : UiTheme.TEXT_PRIMARY, true));
    TextView sub = UiTheme.text(ui, subtitle, 12.5f, UiTheme.TEXT_SECONDARY, false);
    sub.setPadding(0, UiTheme.dp(ui, 5), 0, 0);
    card.addView(sub);
    UiTheme.attachPressSpring(card);
    card.setOnClickListener(v -> onClick.run());
    return card;
  }

  private static void addConfirmRemovalBody(ViewerActivity ui, LanClient api, JSONObject card,
      String version, boolean moveFile, UiTheme.BottomSheetOverlay sheet,
      Runnable onStopDownload, Runnable onRemoved, Runnable onBack) {
    TextView msg = UiTheme.text(ui,
        card.optString("title") + "\n\n"
            + (moveFile ? "将把电脑上的原文件移入系统废纸篓，不会永久删除。"
                        : "只删除片库记录，电脑原文件保留在原路径。"),
        14f, UiTheme.TEXT_SECONDARY, false);
    msg.setLineSpacing(UiTheme.dpF(ui, 4), 1f);
    LinearLayout.LayoutParams mLp = new LinearLayout.LayoutParams(-1, -2);
    mLp.bottomMargin = UiTheme.dp(ui, 16);
    sheet.body.addView(msg, mLp);

    LinearLayout actions = UiTheme.box(ui, false);
    LinearLayout backBtn = UiTheme.pillButton(
        ui, "返回上一步", 0, UiTheme.SURFACE, UiTheme.TEXT_SECONDARY, UiTheme.STROKE, onBack);
    LinearLayout.LayoutParams bLp = new LinearLayout.LayoutParams(0, -2, 1f);
    bLp.rightMargin = UiTheme.dp(ui, 10);
    actions.addView(backBtn, bLp);

    LinearLayout confirmBtn = UiTheme.pillButton(ui,
        moveFile ? "移入废纸篓" : "仅移除记录", R.drawable.ic_trash,
        moveFile ? UiTheme.DANGER : UiTheme.ACCENT,
        moveFile ? 0xFF1A0707 : UiTheme.ACCENT_DARK, 0, () -> {
          sheet.dismiss();
          if (onStopDownload != null)
            onStopDownload.run();
          long id = card.optLong("id");
          ui.writes.execute(() -> {
            try {
              api.json(LanClient.API + "item/" + card.optString("kind") + "/" + id + "/trash",
                  data("mode", moveFile ? "trash" : "record", "version", version));
              boolean cleared;
              try {
                ui.transfers.submit(() -> {
                  PlaybackCache.forget(ui, api, id);
                  return null;
                }).get();
                cleared = true;
              } catch (Exception err) {
                cleared = false;
              }
              final String notice =
                  cleared ? "已移除，可在电脑回收站查看" : "已从片库移除，请在手机首页清除播放缓存";
              ui.runOnUiThread(() -> {
                ui.toast(notice);
                if (onRemoved != null)
                  onRemoved.run();
              });
            } catch (Exception e) {
              ui.runOnUiThread(() -> ui.toast("未能删除，请重新核对资料或在电脑处理"));
            }
          });
        });
    actions.addView(confirmBtn, new LinearLayout.LayoutParams(0, -2, 1f));
    sheet.body.addView(actions);
  }

  static void submitAction(ViewerActivity ui, LanClient api, JSONObject card, String action,
      JSONObject body, Runnable onSuccess) {
    String endpoint =
        LanClient.API + "item/" + card.optString("kind") + "/" + card.optLong("id") + "/" + action;
    ui.writes.execute(() -> {
      try {
        api.json(endpoint, body);
        ui.runOnUiThread(() -> {
          if (ui.isFinishing() || ui.isDestroyed())
            return;
          if (onSuccess != null)
            onSuccess.run();
        });
      } catch (Exception e) {
        ui.runOnUiThread(() -> ui.toast("未保存，请刷新资料并重试"));
      }
    });
  }
}
