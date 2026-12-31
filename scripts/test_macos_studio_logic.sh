#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d -t studio_tests.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export DEVELOPER_DIR

# Each target compiles independently. Run two at a time so local compilers do not overload the machine.

build_and_run_logic() {
  xcrun swiftc \
    -Onone \
    -o "$TMP_DIR/StudioLogicTests" \
    "$ROOT_DIR/macos/CineInsightMac/Models/CoreModels.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Models/FeatureModels.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Models/VideoEditModels.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioTimelineModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioExportModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSourceCleanupModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Library/LibrarySelectionModel.swift" \
    "$ROOT_DIR/macos/Tests/StudioLogicTests/main.swift"
  "$TMP_DIR/StudioLogicTests"
}

build_and_run_phase1_hittest() {
  xcrun clang -c -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -DGL_SILENCE_DEPRECATION=1 \
    -I "$ROOT_DIR/native/playback/include" \
    "$ROOT_DIR/macos/CineInsightMac/Player/MPVNativeBridge.m" \
    -o "$TMP_DIR/MPVNativeBridge.o"

  xcrun swiftc -Onone -target arm64-apple-macos15.0 \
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
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioExportModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioPlayerController.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioDraftSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioEditorSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioCanvasStageView.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioTimelineView.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioInspectorView.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioCommonExportSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioExportSheetView.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioEditorView.swift" \
    "$ROOT_DIR/macos/Tests/StudioHitTestCheck/main.swift" \
    -o "$TMP_DIR/StudioHitTestCheck"
  "$TMP_DIR/StudioHitTestCheck"
}

build_and_run_phase2_check() {
  xcrun swiftc -Onone -target arm64-apple-macos15.0 \
    -framework AppKit -framework SwiftUI -framework AVFoundation -framework AVKit -framework Security \
    "$ROOT_DIR/macos/CineInsightMac/DesignSystem/CinemaTheme.swift" \
    "$ROOT_DIR/macos/CineInsightMac/DesignSystem/CinemaComponents.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Models/CoreModels.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Models/FeatureModels.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Models/VideoEditModels.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Core/KeychainStore.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Core/TLSPinningDelegate.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Core/ImageCache.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Core/APIClient.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Core/APIClient+VideoEdit.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Player/LocalMediaRelay.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Library/LibrarySelectionModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Library/VideoDetailView.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSharedComponents.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioTimelineModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioExportModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioDraftSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSeriesEditorModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSeriesEditorSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSeriesEditorView.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioCommonExportSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSourceCleanupModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSourceCleanupSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioHDPickerSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioMergeDiscoverySection.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioHubView.swift" \
    "$ROOT_DIR/macos/Tests/StudioSeriesCheck/Phase2CompatShim.swift" \
    "$ROOT_DIR/macos/Tests/StudioPhase2Check/main.swift" \
    -o "$TMP_DIR/StudioPhase2Check"
  "$TMP_DIR/StudioPhase2Check"
}

build_and_run_series_check() {
  xcrun swiftc -Onone -target arm64-apple-macos15.0 \
    -framework AppKit -framework SwiftUI -framework AVFoundation -framework AVKit -framework Security \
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
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioExportModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioDraftSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioCommonExportSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSeriesEditorModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSeriesEditorSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioSeriesEditorView.swift" \
    "$ROOT_DIR/macos/Tests/StudioSeriesCheck/main.swift" \
    -o "$TMP_DIR/StudioSeriesCheck"
  "$TMP_DIR/StudioSeriesCheck"
}

build_and_run_merge_check() {
  xcrun clang -c -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -DGL_SILENCE_DEPRECATION=1 \
    -I "$ROOT_DIR/native/playback/include" \
    "$ROOT_DIR/macos/CineInsightMac/Player/MPVNativeBridge.m" \
    -o "$TMP_DIR/MPVNativeBridgeMerge.o"

  xcrun swiftc -Onone -D DEBUG -target arm64-apple-macos15.0 \
    -import-objc-header "$ROOT_DIR/macos/CineInsightMac/Player/CineInsightMac-Bridging-Header.h" \
    -I "$ROOT_DIR/native/playback/include" \
    -framework AppKit -framework SwiftUI -framework OpenGL -framework QuartzCore -framework AVFoundation -framework AVKit -framework Security \
    "$TMP_DIR/MPVNativeBridgeMerge.o" \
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
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioExportModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioDraftSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioCommonExportSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioMergeModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioMergeSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioMergeClipPickerSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioMergeExportSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioMergeEditorView.swift" \
    "$ROOT_DIR/macos/Tests/StudioMergeCheck/main.swift" \
    -o "$TMP_DIR/StudioMergeCheck"
  "$TMP_DIR/StudioMergeCheck"
}

build_and_run_hd_check() {
  xcrun clang -c -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -DGL_SILENCE_DEPRECATION=1 \
    -I "$ROOT_DIR/native/playback/include" \
    "$ROOT_DIR/macos/CineInsightMac/Player/MPVNativeBridge.m" \
    -o "$TMP_DIR/MPVNativeBridgeHD.o"

  xcrun swiftc -Onone -target arm64-apple-macos15.0 \
    -import-objc-header "$ROOT_DIR/macos/CineInsightMac/Player/CineInsightMac-Bridging-Header.h" \
    -I "$ROOT_DIR/native/playback/include" \
    -framework AppKit -framework SwiftUI -framework OpenGL -framework QuartzCore -framework AVFoundation -framework AVKit -framework Security \
    "$TMP_DIR/MPVNativeBridgeHD.o" \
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
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioExportModel.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioDraftSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioCommonExportSheet.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioHDPlayback.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioHDEditorSession.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioHDComparison.swift" \
    "$ROOT_DIR/macos/CineInsightMac/Features/Studio/StudioHDEditorView.swift" \
    "$ROOT_DIR/macos/Tests/StudioHDCheck/"*.swift -o "$TMP_DIR/StudioHDCheck"
  "$TMP_DIR/StudioHDCheck"
}

# macOS ships bash 3.2 (no `wait -n`), so run fixed pairs.
STATUS=0
run_pair() {
  "build_and_run_$1" >"$TMP_DIR/$1.log" 2>&1 &
  local first=$!
  local second=""
  if [ $# -gt 1 ]; then
    "build_and_run_$2" >"$TMP_DIR/$2.log" 2>&1 &
    second=$!
  fi
  wait "$first" || STATUS=1
  cat "$TMP_DIR/$1.log"
  if [ -n "$second" ]; then
    wait "$second" || STATUS=1
    cat "$TMP_DIR/$2.log"
  fi
}

run_pair logic phase1_hittest
run_pair phase2_check merge_check
run_pair hd_check series_check

exit "$STATUS"
