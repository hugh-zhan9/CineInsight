#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d -t studio_tests.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export DEVELOPER_DIR

# 1. Pure logic & recipe contract tests
xcrun swiftc \
  -O \
  -o "$TMP_DIR/StudioLogicTests" \
  "$ROOT_DIR/macos/CineInsightMac/Models/CoreModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Models/FeatureModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Models/VideoEditModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioTimelineModel.swift" \
  "$ROOT_DIR/macos/Tests/StudioLogicTests/main.swift"

"$TMP_DIR/StudioLogicTests"

# 2. Offscreen NSWindow hitTest & click verification for StudioTimelineView (Rules D.13, D.14)
xcrun clang -c -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -DGL_SILENCE_DEPRECATION=1 \
  -I "$ROOT_DIR/native/playback/include" \
  "$ROOT_DIR/macos/CineInsightMac/Player/MPVNativeBridge.m" \
  -o "$TMP_DIR/MPVNativeBridge.o"

xcrun swiftc -O -target arm64-apple-macos15.0 \
  -import-objc-header "$ROOT_DIR/macos/CineInsightMac/Player/CineInsightMac-Bridging-Header.h" \
  -I "$ROOT_DIR/native/playback/include" \
  -framework AppKit -framework SwiftUI -framework OpenGL -framework QuartzCore -framework AVFoundation -framework AVKit -framework Security \
  "$TMP_DIR/MPVNativeBridge.o" \
  "$ROOT_DIR/macos/CineInsightMac/DesignSystem/CinemaTheme.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Models/CoreModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Models/FeatureModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Models/VideoEditModels.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Core/KeychainStore.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Core/TLSPinningDelegate.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Core/ImageCache.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Core/APIClient.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Core/APIClient+VideoEdit.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Player/LocalMediaRelay.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSharedComponents.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioTimelineModel.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioPlayerController.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioEditorSession.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioCanvasStageView.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioTimelineView.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioInspectorView.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioExportSheetView.swift" \
  "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioEditorView.swift" \
  "$ROOT_DIR/macos/Tests/StudioHitTestCheck/main.swift" \
  -o "$TMP_DIR/StudioHitTestCheck"

"$TMP_DIR/StudioHitTestCheck"
