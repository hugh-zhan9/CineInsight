package com.cineinsight.viewer;

import android.net.Uri;
import androidx.media3.common.*;
import androidx.media3.datasource.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.atomic.AtomicLong;
import javax.net.ssl.HttpsURLConnection;
import org.json.*;

final class PlayerMedia {
  static final String SIDECAR = "viewer-srt", SIDECAR_LABEL = "同名 SRT · 双语";
  final LanClient client;
  final String path, tag;
  final long length;
  final Uri video, subtitle = Uri.parse("cineinsight:captions");
  byte[] captions;
  private JSONArray timedCues = new JSONArray();
  boolean subtitleFailed;
  PlaybackCache cache;
  final AtomicLong bytes = new AtomicLong(), ranges = new AtomicLong();
  final AtomicLong firstRequestMs = new AtomicLong();
  PlayerMedia(LanClient client, JSONObject card, android.content.Context context, boolean preview)
      throws IOException {
    this.client = client;
    path = client.asset(card, false);
    video = Uri.parse("https://" + client.host + ":" + BuildConfig.VIEWER_PORT + path);
    HttpsURLConnection head = client.open(path);
    try {
      head.setRequestMethod("HEAD");
      client.check(head);
      length = head.getContentLengthLong();
      tag = head.getHeaderField("ETag");
      if (length <= 0 || tag == null || !tag.matches("\"[a-f0-9]{64}\""))
        throw new IOException("桌面服务不支持原片校验");
      try (InputStream ignored = head.getInputStream()) {
      } catch (IOException ignored) {
      }
    } catch (IOException error) {
      head.disconnect();
      throw error;
    }
    if (!preview) {
      try {
        cache = new PlaybackCache(PlaybackCache.get(context),
            PlaybackCache.prefix(client, card.optLong("id")) + tag, video, length, Source::new);
      } catch (IOException unavailable) {
        cache = null;
      }
    }
    try {
      JSONObject reply = client.json(LanClient.API + "subtitle/video/" + card.optLong("id")
              + "?version=" + tag.substring(1, 65),
          null);
      JSONArray cues = reply.optJSONArray("cues");
      if (cues != null && cues.length() > 0) {
        StringBuilder vtt = new StringBuilder("WEBVTT\n\n");
        for (int index = 0; index < cues.length(); index++) {
          JSONObject cue = cues.getJSONObject(index);
          vtt.append(stamp(cue.getLong("start_ms")))
              .append(" --> ")
              .append(stamp(cue.getLong("end_ms")))
              .append('\n')
              .append(cue.getString("text")
                      .replace("&", "&amp;")
                      .replace("<", "&lt;")
                      .replace(">", "&gt;"))
              .append("\n\n");
        }
        captions = vtt.toString().getBytes(StandardCharsets.UTF_8);
        timedCues = cues;
      }
    } catch (Exception error) {
      subtitleFailed = true;
    }
  }
  private static String stamp(long ms) {
    return String.format(Locale.ROOT, "%02d:%02d:%02d.%03d", ms / 3600000, ms / 60000 % 60,
        ms / 1000 % 60, ms % 1000);
  }
  String textAt(long ms) {
    int low = 0, high = timedCues.length();
    while (low < high) {
      int middle = (low + high) >>> 1;
      if (timedCues.optJSONObject(middle).optLong("start_ms") <= ms)
        low = middle + 1;
      else
        high = middle;
    }
    JSONObject cue = low == 0 ? null : timedCues.optJSONObject(low - 1);
    return cue != null && ms < cue.optLong("end_ms") ? cue.optString("text") : "";
  }
  MediaItem item() {
    MediaItem.Builder builder = new MediaItem.Builder().setUri(video);
    if (captions != null)
      builder.setSubtitleConfigurations(
          Collections.singletonList(new MediaItem.SubtitleConfiguration.Builder(subtitle)
                  .setMimeType(MimeTypes.TEXT_VTT)
                  .setId(SIDECAR)
                  .setLabel(SIDECAR_LABEL)
                  .setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                  .build()));
    return builder.build();
  }
  DataSource.Factory factory() {
    if (cache == null)
      return Source::new;
    return () -> new DataSource() {
      DataSource current;
      public void addTransferListener(TransferListener listener) {}
      public long open(DataSpec spec) throws IOException {
        current = spec.uri.equals(video) ? cache.blocks() : new Source();
        return current.open(spec);
      }
      public int read(byte[] data, int offset, int size) throws IOException {
        return current.read(data, offset, size);
      }
      public Uri getUri() {
        return current == null ? null : current.getUri();
      }
      public void close() throws IOException {
        if (current != null)
          current.close();
        current = null;
      }
    };
  }
  private final class Source extends BaseDataSource {
    HttpsURLConnection conn;
    InputStream input;
    Uri uri;
    long remaining;
    Source() {
      super(true);
    }
    public long open(DataSpec spec) throws IOException {
      transferInitializing(spec);
      if (spec.uri.equals(subtitle) && captions != null) {
        if (spec.position > captions.length)
          throw new EOFException();
        remaining = Math.min(captions.length - spec.position,
            spec.length == C.LENGTH_UNSET ? Long.MAX_VALUE : spec.length);
        input = new ByteArrayInputStream(captions, (int) spec.position, (int) remaining);
      } else {
        if (!spec.uri.equals(video) || spec.position >= length)
          throw new IOException("媒体源无效");
        remaining = Math.min(
            length - spec.position, spec.length == C.LENGTH_UNSET ? Long.MAX_VALUE : spec.length);
        long end = spec.position + remaining - 1;
        firstRequestMs.compareAndSet(0, android.os.SystemClock.elapsedRealtime());
        conn = client.open(path);
        try {
          conn.setRequestProperty("Range", "bytes=" + spec.position + "-" + end);
          conn.setRequestProperty("If-Match", tag);
          client.check(conn);
          if (conn.getResponseCode() != 206 || !tag.equals(conn.getHeaderField("ETag"))
              || !("bytes " + spec.position + "-" + end + "/" + length)
                  .equals(conn.getHeaderField("Content-Range")))
            throw new IOException("原片已变化或不支持分段播放");
          input = conn.getInputStream();
          ranges.incrementAndGet();
        } catch (IOException error) {
          conn.disconnect();
          conn = null;
          throw error;
        }
      }
      uri = spec.uri;
      transferStarted(spec);
      return remaining;
    }
    public int read(byte[] data, int offset, int size) throws IOException {
      if (size == 0)
        return 0;
      if (remaining == 0)
        return C.RESULT_END_OF_INPUT;
      int count = input.read(data, offset, (int) Math.min(remaining, size));
      if (count < 0)
        throw new EOFException();
      remaining -= count;
      if (conn != null) {
        long total = bytes.addAndGet(count);
        if (total >= (32L << 20) && total - count < (32L << 20)) {
          long ms = Math.max(1, android.os.SystemClock.elapsedRealtime() - firstRequestMs.get());
          android.util.Log.i("CineInsightPerf",
              "initial_download bytes=" + total + " wall_ms=" + ms
                  + " mbps=" + (total * 8.0 / ms / 1000));
        }
      }
      bytesTransferred(count);
      return count;
    }
    public Uri getUri() {
      return uri;
    }
    public void close() throws IOException {
      try {
        if (input != null)
          input.close();
      } finally {
        if (conn != null && remaining > 0)
          conn.disconnect();
        if (uri != null)
          transferEnded();
        conn = null;
        input = null;
        uri = null;
      }
    }
  }
}
