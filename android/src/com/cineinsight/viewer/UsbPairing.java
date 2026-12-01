package com.cineinsight.viewer;

import android.content.*;
import android.database.Cursor;
import android.net.Uri;
import android.os.*;
import android.util.AtomicFile;
import java.io.*;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

public final class UsbPairing extends ContentProvider {
  static File file(Context context) {
    return new File(context.getFilesDir(), "desktop.json");
  }
  static void save(Context context, byte[] bytes) throws Exception {
    new LanClient(new JSONObject(new String(bytes, StandardCharsets.UTF_8)), context);
    AtomicFile target = new AtomicFile(file(context));
    FileOutputStream output = target.startWrite();
    try {
      output.write(bytes);
      target.finishWrite(output);
    } catch (IOException error) {
      target.failWrite(output);
      throw error;
    }
  }
  public boolean onCreate() {
    return true;
  }
  public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
    if (Binder.getCallingUid() != 2000 || !"/desktop".equals(uri.getPath())
        || !mode.startsWith("w"))
      throw new SecurityException();
    try {
      ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createReliablePipe();
      new Thread(() -> {
        try (InputStream input = new ParcelFileDescriptor.AutoCloseInputStream(pipe[0])) {
          save(getContext(), LanClient.bytes(input, 4096));
        } catch (Exception ignored) {
        }
      }, "usb-pair").start();
      return pipe[1];
    } catch (IOException error) {
      throw new FileNotFoundException();
    }
  }
  public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) {
    throw new UnsupportedOperationException();
  }
  public String getType(Uri uri) {
    return "application/json";
  }
  public Uri insert(Uri uri, ContentValues values) {
    throw new UnsupportedOperationException();
  }
  public int delete(Uri uri, String selection, String[] args) {
    throw new UnsupportedOperationException();
  }
  public int update(Uri uri, ContentValues values, String selection, String[] args) {
    throw new UnsupportedOperationException();
  }
}
