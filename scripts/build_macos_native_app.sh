#!/usr/bin/env bash
set -euo pipefail

APP_NAME="析微影策"
SCHEME="CineInsightMac"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MACOS_DIR="${PROJECT_ROOT}/macos"
DERIVED_DIR="${PROJECT_ROOT}/build/macos-derived"
OUTPUT_DIR="${PROJECT_ROOT}/build/macos"
OUTPUT_APP="${OUTPUT_DIR}/${APP_NAME}.app"
INSTALL_APP="/Applications/${APP_NAME}.app"
# Optional override for prebuilt runtimes when building from an isolated worktree without local build/ artifacts.
RUNTIME_ASSETS_DIR="${CINEINSIGHT_BUILD_ASSETS_DIR:-}"

BUILD_ONLY=1
AD_HOC_SIGN=0
SKIP_SIGNING=0
CONFIGURATION="Release"

log() {
  printf '==> %s\n' "$*"
}

fail() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<EOF
用法:
  $(basename "$0") [--build-only | --install] [--debug] [--ad-hoc] [--skip-signing]

说明:
  1. 使用 xcodegen 从 macos/project.yml 生成 macos/CineInsightMac.xcodeproj
  2. 使用 Xcode 编译纯原生 darwin/arm64 SwiftUI + AppKit + libmpv 客户端（${APP_NAME}.app）
  3. 自动打包随附运行时（若存在）：
     - cineinsightd (Contents/MacOS/cineinsightd)
     - native-playback/lib/*.dylib (libmpv.2.dylib 及依赖与许可证)
     - CineInsightAppleAI.app (Contents/Resources/apple-ai/)
     - enhance-runtime (Contents/Resources/enhance-runtime/)
     - image-tools (Contents/Resources/image-tools/)
  4. 执行代码签名与 codesign --verify --deep --strict 校验
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --build-only) BUILD_ONLY=1; shift ;;
    --install) BUILD_ONLY=0; shift ;;
    --debug) CONFIGURATION="Debug"; shift ;;
    --ad-hoc) AD_HOC_SIGN=1; shift ;;
    --skip-signing) SKIP_SIGNING=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "未知参数: $1" ;;
  esac
done

[[ "$(uname -s)" == "Darwin" ]] || fail "该脚本仅支持 macOS。"
command -v xcodegen >/dev/null 2>&1 || fail "未找到 xcodegen，请先安装（brew install xcodegen）。"

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

log "1/5 使用 xcodegen 生成 Xcode 工程"
(
  cd "${MACOS_DIR}"
  xcodegen generate --spec project.yml
)

log "2/5 使用 xcodebuild 编译 ${APP_NAME}.app (${CONFIGURATION} / arm64)"
xcodebuild \
  -project "${MACOS_DIR}/CineInsightMac.xcodeproj" \
  -scheme "${SCHEME}" \
  -configuration "${CONFIGURATION}" \
  -arch arm64 \
  -derivedDataPath "${DERIVED_DIR}" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  build

BUILT_APP="${DERIVED_DIR}/Build/Products/${CONFIGURATION}/${APP_NAME}.app"
[[ -d "${BUILT_APP}" ]] || fail "未找到编译产物: ${BUILT_APP}"

mkdir -p "${OUTPUT_DIR}"
rm -rf "${OUTPUT_APP}"
ditto "${BUILT_APP}" "${OUTPUT_APP}"

log "3/5 装配后台引擎与原生运行时组件"

# 3a. cineinsightd daemon binary (compile if cmd/cineinsightd exists, or copy prebuilt)
bundle_daemon() {
  local target="${OUTPUT_APP}/Contents/MacOS/cineinsightd"
  local prebuilt=""
  for candidate in \
    "${PROJECT_ROOT}/build/bin/cineinsightd" \
    ${RUNTIME_ASSETS_DIR:+"${RUNTIME_ASSETS_DIR}/bin/cineinsightd"}; do
    if [[ -x "${candidate}" ]]; then
      prebuilt="${candidate}"
      break
    fi
  done

  if [[ -f "${PROJECT_ROOT}/cmd/cineinsightd/main.go" ]]; then
    local embed_dir="${PROJECT_ROOT}/cmd/cineinsightd/webdist"
    local embed_backup=""
    if [[ -f "${PROJECT_ROOT}/web/package.json" ]] && command -v npm >/dev/null 2>&1; then
      log "构建内嵌暗黑影院 Web SPA (web/dist)"
      (
        cd "${PROJECT_ROOT}/web"
        if [[ ! -d node_modules ]]; then
          if [[ -f package-lock.json ]]; then
            npm ci
          else
            npm install
          fi
        fi
        npm run build
      )
      if [[ -d "${PROJECT_ROOT}/web/dist" ]]; then
        embed_backup="$(mktemp -d)"
        rm -rf "${embed_backup}"
        mv "${embed_dir}" "${embed_backup}"
        cp -R "${PROJECT_ROOT}/web/dist" "${embed_dir}"
      fi
    fi
    log "编译 darwin/arm64 cineinsightd 并写入 App Bundle"
    local build_rc=0
    (
      cd "${PROJECT_ROOT}"
      local min_macos="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
      export MACOSX_DEPLOYMENT_TARGET="${min_macos}"
      export CGO_CFLAGS="${CGO_CFLAGS:+"${CGO_CFLAGS} "}-mmacosx-version-min=${min_macos}"
      export CGO_LDFLAGS="${CGO_LDFLAGS:+"${CGO_LDFLAGS} "}-mmacosx-version-min=${min_macos}"
      CGO_ENABLED=1 GOOS=darwin GOARCH=arm64 go build -tags netcgo -trimpath -o "${target}" ./cmd/cineinsightd
    ) || build_rc=$?
    if [[ -n "${embed_backup}" && -d "${embed_backup}" ]]; then
      rm -rf "${embed_dir}"
      mv "${embed_backup}" "${embed_dir}"
    fi
    (( build_rc == 0 )) || fail "编译 cineinsightd 失败"
    chmod 0755 "${target}"
  elif [[ -n "${prebuilt}" ]]; then
    log "复制预编译 cineinsightd: ${prebuilt}"
    cp "${prebuilt}" "${target}"
    chmod 0755 "${target}"
  else
    log "提示：未检测到 cmd/cineinsightd 或预编译二进制，跳过写入 cineinsightd（运行时将连接外部或本机已启动引擎）"
  fi
}

# 3b. Native libmpv playback runtime
bundle_native_playback() {
  local src=""
  if [[ -f "${PROJECT_ROOT}/build/native-playback/runtime/manifest.json" ]]; then
    src="${PROJECT_ROOT}/build/native-playback/runtime"
  elif [[ -n "${RUNTIME_ASSETS_DIR}" && -f "${RUNTIME_ASSETS_DIR}/native-playback/runtime/manifest.json" ]]; then
    src="${RUNTIME_ASSETS_DIR}/native-playback/runtime"
  fi

  if [[ -z "${src}" ]]; then
    log "提示：未找到 native-playback 运行时，跳过（将使用开发回退或 AVKit）"
    return
  fi

  local dst="${OUTPUT_APP}/Contents/Resources/native-playback"
  log "打包原生 libmpv 运行时: ${src}"
  rm -rf "${dst}"
  mkdir -p "$(dirname "${dst}")"
  ditto "${src}" "${dst}"
}

# 3c. CineInsightAppleAI.app (Apple Speech / Translation / Vision helper)
bundle_apple_ai() {
  local src=""
  if [[ -x "${PROJECT_ROOT}/build/apple-ai/CineInsightAppleAI.app/Contents/MacOS/cineinsight-apple-ai" ]]; then
    src="${PROJECT_ROOT}/build/apple-ai"
  elif [[ -n "${RUNTIME_ASSETS_DIR}" && -x "${RUNTIME_ASSETS_DIR}/apple-ai/CineInsightAppleAI.app/Contents/MacOS/cineinsight-apple-ai" ]]; then
    src="${RUNTIME_ASSETS_DIR}/apple-ai"
  fi

  if [[ -z "${src}" ]]; then
    log "提示：未找到 CineInsightAppleAI.app，跳过"
    return
  fi

  local dst="${OUTPUT_APP}/Contents/Resources/apple-ai"
  log "打包 CineInsightAppleAI.app"
  rm -rf "${dst}"
  mkdir -p "${dst}"
  ditto "${src}" "${dst}"
}

# 3d. Real-ESRGAN Vulkan / MoltenVK enhance-runtime
bundle_enhance_runtime() {
  local src=""
  if [[ -f "${PROJECT_ROOT}/build/enhance-runtime/manifest.json" ]]; then
    src="${PROJECT_ROOT}/build/enhance-runtime"
  elif [[ -n "${RUNTIME_ASSETS_DIR}" && -f "${RUNTIME_ASSETS_DIR}/enhance-runtime/manifest.json" ]]; then
    src="${RUNTIME_ASSETS_DIR}/enhance-runtime"
  fi

  if [[ -z "${src}" ]]; then
    log "提示：未找到 enhance-runtime，跳过"
    return
  fi

  local dst="${OUTPUT_APP}/Contents/Resources/enhance-runtime"
  log "打包 enhance-runtime"
  rm -rf "${dst}"
  mkdir -p "$(dirname "${dst}")"
  ditto "${src}" "${dst}"
}

# 3e. Lossless JPEG / JXL image-tools
bundle_image_tools() {
  local src_prefix=""
  if [[ -x "${PROJECT_ROOT}/build/image-tools/bin/jpegtran" ]]; then
    src_prefix="${PROJECT_ROOT}/build/image-tools"
  elif [[ -n "${RUNTIME_ASSETS_DIR}" && -x "${RUNTIME_ASSETS_DIR}/image-tools/bin/jpegtran" ]]; then
    src_prefix="${RUNTIME_ASSETS_DIR}/image-tools"
  fi

  if [[ -z "${src_prefix}" ]]; then
    log "提示：未找到 image-tools，跳过"
    return
  fi

  log "打包 image-tools"
  python3 "${SCRIPT_DIR}/bundle_image_tools.py" "${OUTPUT_APP}" \
    --jpegtran "${src_prefix}/bin/jpegtran" \
    --cjxl "${src_prefix}/bin/cjxl" \
    --djxl "${src_prefix}/bin/djxl"
}

bundle_daemon
bundle_native_playback
bundle_apple_ai
bundle_enhance_runtime
bundle_image_tools

log "4/5 代码签名与完整性校验"
if (( SKIP_SIGNING == 1 )); then
  log "跳过签名（--skip-signing）"
else
  SIGNING_CFG="${HOME}/Library/Application Support/CineInsight/build-signing.json"
  if (( AD_HOC_SIGN == 0 )) && [[ -f "${SIGNING_CFG}" ]]; then
    log "使用本机固定签名证书（scripts/macos_signing.py）"
    python3 "${SCRIPT_DIR}/macos_signing.py" sign "${OUTPUT_APP}"
  else
    log "执行 ad-hoc 深度签名"
    # Sign nested binaries & dylibs bottom-up before signing the outer bundle
    find "${OUTPUT_APP}/Contents" -type f \( -name "*.dylib" -o -perm -111 \) | while IFS= read -r bin; do
      if file "${bin}" | grep -q "Mach-O"; then
        codesign --force --sign - "${bin}" >/dev/null
      fi
    done
    if [[ -d "${OUTPUT_APP}/Contents/Resources/apple-ai/CineInsightAppleAI.app" ]]; then
      codesign --force --sign - "${OUTPUT_APP}/Contents/Resources/apple-ai/CineInsightAppleAI.app" >/dev/null
    fi
    codesign --force --sign - "${OUTPUT_APP}"
    codesign --verify --deep --strict "${OUTPUT_APP}"
  fi
fi

log "5/5 完成：${OUTPUT_APP}"
if (( BUILD_ONLY == 0 )); then
  log "安装到 ${INSTALL_APP}"
  rm -rf "${INSTALL_APP}"
  ditto "${OUTPUT_APP}" "${INSTALL_APP}"
  log "已安装：${INSTALL_APP}"
fi
