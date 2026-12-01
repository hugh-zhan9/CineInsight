package com.cineinsight.handsetcheck;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.*;
import android.graphics.Rect;
import android.os.Bundle;
import android.util.*;
import android.view.accessibility.AccessibilityNodeInfo;
import java.io.StringWriter;
import org.xmlpull.v1.XmlSerializer;

public final class Snapshot extends Instrumentation {
  private int nodes;
  public void onCreate(Bundle arguments) {
    super.onCreate(arguments);
    start();
  }
  public void onStart() {
    Bundle result = new Bundle();
    try {
      UiAutomation automation =
          getUiAutomation(UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES);
      AccessibilityServiceInfo config = automation.getServiceInfo();
      config.flags |= AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
          | AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS;
      automation.setServiceInfo(config);
      AccessibilityNodeInfo root = automation.getRootInActiveWindow();
      if (root == null
          || !"com.cineinsight.viewer".contentEquals(String.valueOf(root.getPackageName())))
        throw new IllegalStateException();
      StringWriter buffer = new StringWriter();
      XmlSerializer xml = Xml.newSerializer();
      xml.setOutput(buffer);
      visit(root, xml);
      xml.flush();
      result.putString(
          "snapshot", Base64.encodeToString(buffer.toString().getBytes("UTF-8"), Base64.NO_WRAP));
      finish(Activity.RESULT_OK, result);
    } catch (Exception error) {
      finish(Activity.RESULT_CANCELED, result);
    }
  }
  private void visit(AccessibilityNodeInfo node, XmlSerializer xml) throws Exception {
    if (++nodes > 700 || !node.isVisibleToUser())
      return;
    xml.startTag(null, "node");
    Rect rect = new Rect();
    node.getBoundsInScreen(rect);
    xml.attribute(null, "bounds", rect.toShortString());
    xml.attribute(null, "resource-id", String.valueOf(node.getViewIdResourceName()));
    xml.attribute(null, "class", String.valueOf(node.getClassName()));
    xml.attribute(null, "content-desc", bounded(node.getContentDescription()));
    xml.attribute(null, "text", bounded(node.getText()));
    for (int index = 0; index < node.getChildCount(); index++) {
      AccessibilityNodeInfo child = node.getChild(index);
      if (child != null)
        visit(child, xml);
    }
    xml.endTag(null, "node");
  }
  private static String bounded(CharSequence text) {
    return text == null ? "" : text.subSequence(0, Math.min(160, text.length())).toString();
  }
}
