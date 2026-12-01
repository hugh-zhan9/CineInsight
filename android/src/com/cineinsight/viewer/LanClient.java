package com.cineinsight.viewer;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.RouteInfo;
import android.os.SystemClock;
import android.util.Base64;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.cert.*;
import javax.net.ssl.*;
import org.json.JSONObject;

final class LanClient {
  static final String API = "/short-api/android/v1/";
  private static final long NETWORK_CACHE_TTL_MS = 10_000L;

  final String host;
  final JSONObject pair;
  private final String key;
  private final SSLSocketFactory sockets;
  private final HostnameVerifier verifier;
  private final ConnectivityManager connectivity;
  private final InetAddress peer;
  private volatile String cookie = "";
  private volatile Network cachedLan;
  private volatile long cachedLanAt;

  LanClient(JSONObject config, Context context) throws Exception {
    host = config.getString("host");
    key = config.getString("key");
    pair = config;
    if (!host.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}") || !key.matches("[a-f0-9]{64}"))
      throw new IOException("配对信息无效");
    InetAddress address = InetAddress.getByName(host);
    peer = address;
    connectivity = (ConnectivityManager) context.getApplicationContext().getSystemService(
        Context.CONNECTIVITY_SERVICE);
    if (!host.equals(address.getHostAddress())
        || !(address.isSiteLocalAddress() || address.isLinkLocalAddress()
            || address.isLoopbackAddress()))
      throw new IOException("只接受局域网 IPv4 地址");
    final byte[] pin = Base64.decode(config.getString("cert_sha256"), Base64.DEFAULT);
    if (pin.length != 32)
      throw new IOException("证书指纹无效");
    X509TrustManager trust = new X509TrustManager() {
      public X509Certificate[] getAcceptedIssuers() {
        return new X509Certificate[0];
      }
      public void checkClientTrusted(X509Certificate[] chain, String auth)
          throws CertificateException {
        throw new CertificateException();
      }
      public void checkServerTrusted(X509Certificate[] chain, String auth)
          throws CertificateException {
        try {
          if (chain == null || chain.length == 0
              || !MessageDigest.isEqual(
                  pin, MessageDigest.getInstance("SHA-256").digest(chain[0].getEncoded())))
            throw new CertificateException("电脑证书与配对记录不符");
          chain[0].checkValidity();
        } catch (java.security.NoSuchAlgorithmException error) {
          throw new CertificateException(error);
        }
      }
    };
    SSLContext tls = SSLContext.getInstance("TLS");
    tls.init(null, new TrustManager[] {trust}, null);
    sockets = tls.getSocketFactory();
    verifier = (name, session) -> name.equals(host);
  }

  void invalidateNetworkCache() {
    cachedLan = null;
    cachedLanAt = 0;
  }

  private Network resolveLanNetwork() {
    if (peer.isLoopbackAddress() || connectivity == null)
      return null;
    long now = SystemClock.elapsedRealtime();
    Network cached = cachedLan;
    if (cached != null && now - cachedLanAt < NETWORK_CACHE_TTL_MS)
      return cached;
    NetworkCapabilities active =
        connectivity.getNetworkCapabilities(connectivity.getActiveNetwork());
    if (active == null || active.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
      cachedLan = null;
      cachedLanAt = 0;
      return null;
    }
    Network resolved = null;
    for (Network network : connectivity.getAllNetworks()) {
      NetworkCapabilities caps = connectivity.getNetworkCapabilities(network);
      LinkProperties links = connectivity.getLinkProperties(network);
      if (caps == null || links == null || !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
          || !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN))
        continue;
      for (RouteInfo route : links.getRoutes()) {
        InetAddress gw = route.getGateway();
        if ((gw == null || gw.isAnyLocalAddress()) && route.matches(peer)) {
          resolved = network;
          break;
        }
      }
      if (resolved != null)
        break;
    }
    cachedLan = resolved;
    cachedLanAt = now;
    return resolved;
  }

  HttpsURLConnection open(String path) throws IOException {
    if (!(path.startsWith(API) || path.equals("/short-api/auth")))
      throw new IOException("无效端点");
    URL url = new URL("https", host, BuildConfig.VIEWER_PORT, path);
    Network lan = resolveLanNetwork();
    HttpsURLConnection conn;
    try {
      conn = (HttpsURLConnection) (lan != null ? lan.openConnection(url, Proxy.NO_PROXY)
                                               : url.openConnection(Proxy.NO_PROXY));
    } catch (IOException error) {
      invalidateNetworkCache();
      throw error;
    }
    conn.setSSLSocketFactory(sockets);
    conn.setHostnameVerifier(verifier);
    conn.setInstanceFollowRedirects(false);
    conn.setUseCaches(false);
    conn.setConnectTimeout(5000);
    conn.setReadTimeout(20000);
    conn.setRequestProperty("X-CineInsight-Viewer", key);
    if (!cookie.isEmpty())
      conn.setRequestProperty("Cookie", cookie);
    return conn;
  }

  static byte[] bytes(InputStream source, int max) throws IOException {
    try (InputStream input = source; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
      byte[] buffer = new byte[16384];
      int count;
      while ((count = input.read(buffer)) != -1) {
        if (out.size() + count > max)
          throw new IOException("响应超出限制");
        out.write(buffer, 0, count);
      }
      return out.toByteArray();
    }
  }

  static final class Failure extends IOException {
    final int status;
    Failure(int status, String message) {
      super(message);
      this.status = status;
    }
  }

  void check(HttpsURLConnection conn) throws IOException {
    int status = conn.getResponseCode();
    if (status >= 200 && status < 300)
      return;
    String message = "桌面端返回 " + status;
    try {
      InputStream errStream = conn.getErrorStream();
      if (errStream != null) {
        message =
            new JSONObject(new String(bytes(errStream, 16384), StandardCharsets.UTF_8))
                .optString("message", message);
      }
    } catch (Exception ignored) {
    }
    throw new Failure(status, message);
  }

  JSONObject json(String path, JSONObject body) throws Exception {
    HttpsURLConnection conn = open(path);
    try {
      if (body != null) {
        conn.setRequestMethod("POST");
        conn.setDoOutput(true);
        conn.setRequestProperty("Content-Type", "application/json");
        try (OutputStream out = conn.getOutputStream()) {
          out.write(body.toString().getBytes(StandardCharsets.UTF_8));
        }
      }
      check(conn);
      String header = conn.getHeaderField("Set-Cookie");
      if (header != null && path.equals("/short-api/auth"))
        cookie = header.split(";", 2)[0];
      int maxBytes = path.startsWith(API + "subtitle/") ? (12 << 20) : (2 << 20);
      return new JSONObject(
          new String(bytes(conn.getInputStream(), maxBytes), StandardCharsets.UTF_8));
    } catch (IOException error) {
      invalidateNetworkCache();
      conn.disconnect();
      throw error;
    } catch (Exception error) {
      conn.disconnect();
      throw error;
    }
  }

  static String esc(String input) throws Exception {
    return URLEncoder.encode(input, "UTF-8");
  }

  String asset(JSONObject card, boolean thumb) {
    return API + (thumb ? "thumb/" : "media/") + card.optString("kind") + "/" + card.optLong("id");
  }
}
