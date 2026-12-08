#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_FILE="$SCRIPT_DIR/CineInsight.xcodeproj"
BUILD_DIR="$SCRIPT_DIR/build"
DERIVED_DATA="$BUILD_DIR/DerivedData"
OUT_DIR="$SCRIPT_DIR/out"
OUT_IPA="$OUT_DIR/CineInsight.ipa"

BUNDLE_ID=""
SIMULATOR=0

usage() {
  cat <<'EOF'
Usage: ./build_ipa.sh [options]

Options:
  --bundle-id <id>   Override PRODUCT_BUNDLE_IDENTIFIER for this build
  --simulator        Build for iphonesimulator (compile verification, skips IPA)
  -h, --help         Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bundle-id)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "Error: --bundle-id requires a non-empty value." >&2
        exit 1
      fi
      BUNDLE_ID="$2"
      shift 2
      ;;
    --simulator)
      SIMULATOR=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# Auto-select full Xcode if active developer dir points to CommandLineTools.
ACTIVE_DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
if [[ -z "${DEVELOPER_DIR:-}" ]] && [[ -z "$ACTIVE_DEV_DIR" || "$ACTIVE_DEV_DIR" == *"CommandLineTools"* ]]; then
  if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    echo "Using DEVELOPER_DIR=$DEVELOPER_DIR"
  fi
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Error: xcodegen not found. Install it with: brew install xcodegen" >&2
  exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "Error: xcodebuild not found. Install Xcode and select it with xcode-select." >&2
  exit 1
fi

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "Error: xcodebuild is not usable (active developer dir: ${DEVELOPER_DIR:-$ACTIVE_DEV_DIR})." >&2
  exit 1
fi

echo "==> Generating Xcode project via XcodeGen..."
(cd "$SCRIPT_DIR" && xcodegen generate)

mkdir -p "$BUILD_DIR"

BUILD_ARGS=(
  -project "$PROJECT_FILE"
  -scheme CineInsight
  -configuration Release
  -derivedDataPath "$DERIVED_DATA"
  -clonedSourcePackagesDirPath "$BUILD_DIR/SourcePackages"
  CODE_SIGN_IDENTITY=
  CODE_SIGNING_REQUIRED=NO
  CODE_SIGNING_ALLOWED=NO
)

if [[ -n "$BUNDLE_ID" ]]; then
  BUILD_ARGS+=("PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID")
fi

if [[ "$SIMULATOR" -eq 1 ]]; then
  echo "==> Building CineInsight (Release / iphonesimulator)..."
  xcodebuild "${BUILD_ARGS[@]}" \
    -sdk iphonesimulator \
    -destination "generic/platform=iOS Simulator" \
    build

  APP_PATH="$DERIVED_DATA/Build/Products/Release-iphonesimulator/CineInsight.app"
  echo ""
  echo "Simulator build succeeded: $APP_PATH"
  exit 0
fi

echo "==> Building CineInsight (Release / iphoneos, unsigned)..."
xcodebuild "${BUILD_ARGS[@]}" \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  build

APP_PATH="$DERIVED_DATA/Build/Products/Release-iphoneos/CineInsight.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: Built app bundle not found at $APP_PATH" >&2
  exit 1
fi

echo "==> Packaging unsigned IPA..."
rm -rf "$BUILD_DIR/Payload"
mkdir -p "$BUILD_DIR/Payload" "$OUT_DIR"
ditto "$APP_PATH" "$BUILD_DIR/Payload/CineInsight.app"

# MPVKit statically links libmpv/FFmpeg into the main executable, leaving unreferenced
# stub .framework bundles in Frameworks/. Prune unreferenced ones for cleaner sideloading.
BIN_PATH="$BUILD_DIR/Payload/CineInsight.app/CineInsight"
FW_DIR="$BUILD_DIR/Payload/CineInsight.app/Frameworks"
if [[ -d "$FW_DIR" ]]; then
  LINKED_LIBS="$(otool -L "$BIN_PATH" 2>/dev/null || true)"
  for fw in "$FW_DIR"/*.framework; do
    [[ -d "$fw" ]] || continue
    fw_name="$(basename "$fw" .framework)"
    if ! printf '%s\n' "$LINKED_LIBS" | grep -q "/${fw_name}.framework/"; then
      rm -rf "$fw"
    fi
  done
  rmdir "$FW_DIR" 2>/dev/null || true
fi

rm -f "$OUT_IPA"
(cd "$BUILD_DIR" && zip -qry "$OUT_IPA" Payload)

IPA_SIZE="$(du -h "$OUT_IPA" | awk '{print $1}')"
echo ""
echo "Unsigned IPA created:"
echo "  Path: $OUT_IPA"
echo "  Size: $IPA_SIZE"
echo "  Install: Sideload via AltStore / SideStore / Sideloadly, or open ios/CineInsight.xcodeproj in Xcode and run with a free Apple ID."
