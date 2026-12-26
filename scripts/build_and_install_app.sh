#!/usr/bin/env bash

set -euo pipefail

APP_NAME="析微影策"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_APP_PATH="${PROJECT_ROOT}/build/bin/${APP_NAME}.app"
INSTALL_APP_PATH="/Applications/${APP_NAME}.app"
TMP_DIR_ROOT="${TMPDIR:-/tmp}"
SKIP_BUILD=0
BUILD_ONLY=0
SKIP_SPEECH_ASSETS=0
SKIP_TRANSLATION_ASSETS=0
WAILS_ARGS=()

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
  $(basename "$0") [--skip-build | --build-only] [--skip-speech-assets] [--skip-translation-assets] [wails build 参数...]

说明:
  1. 自动初始化或复用本机签名配置，再执行 wails build（默认使用 Go 1.24.9）
  2. 产出 ${BUILD_APP_PATH}、打包已构建的超分/JPEG运行时并完成签名验证
     JPEG 前置构建：bash scripts/build_image_tools.sh
  3. 检查日/韩/英/中文本机语音资源，已安装的跳过，缺少的调用 install_speech_assets.sh 补装
     检查日→中、韩→中、英→中的本机字幕翻译资源，按需请求 macOS 下载并自动复查
     下载中可能没有弹窗，可在「系统设置 → 通用 → 语言与地区 → 翻译语言」查看
     使用本次构建的系统字幕组件；准备失败时停止，保留已安装应用
  4. 关闭正在运行的 ${APP_NAME}，将新包替换到 ${INSTALL_APP_PATH}
  5. --build-only 在第 2 步结束，不检查或安装语言资源、不替换已安装应用
     --skip-speech-assets 跳过语音资源检查与补装，仍正常安装应用
     --skip-translation-assets 跳过翻译资源检查与补装，仍正常安装应用

示例:
  $(basename "$0")
  $(basename "$0") -clean
  $(basename "$0") --build-only
  $(basename "$0") --skip-build
  $(basename "$0") --skip-speech-assets
EOF
}

ensure_macos() {
  [[ "$(uname -s)" == "Darwin" ]] || fail "该脚本仅支持 macOS。"
}

resolve_wails() {
  if command -v wails >/dev/null 2>&1; then
    command -v wails
    return
  fi

  if [[ -x "${HOME}/go/bin/wails" ]]; then
    printf '%s\n' "${HOME}/go/bin/wails"
    return
  fi

  fail "未找到 wails CLI，请先安装并确保 PATH 可用，或确认 ${HOME}/go/bin/wails 存在。"
}

should_use_sudo() {
  [[ ! -w "/Applications" ]] || [[ -e "${INSTALL_APP_PATH}" && ! -w "${INSTALL_APP_PATH}" ]]
}

run_install_cmd() {
  if should_use_sudo; then
    sudo "$@"
  else
    "$@"
  fi
}

build_app() {
  local wails_bin="$1"
  local build_ldflags="${CGO_LDFLAGS:-}"
  local build_toolchain="${GOTOOLCHAIN:-auto}"

  if (( SKIP_BUILD == 1 )); then
    log "跳过构建，直接使用现有产物"
    return
  fi

  if [[ "${build_ldflags}" != *"UniformTypeIdentifiers"* ]]; then
    build_ldflags="${build_ldflags:+${build_ldflags} }-framework UniformTypeIdentifiers"
  fi

  if [[ "${build_toolchain}" == "auto" ]]; then
    build_toolchain="go1.24.9"
  fi

  bash "${SCRIPT_DIR}/build_apple_ai.sh"

  log "开始执行 Wails 构建（${build_toolchain}）"
  (
    cd "${PROJECT_ROOT}"
    export CGO_LDFLAGS="${build_ldflags}"
    export GOTOOLCHAIN="${build_toolchain}"
    if [[ "$(declare -p WAILS_ARGS 2>/dev/null || true)" == "declare -a"* ]] && (( ${#WAILS_ARGS[@]} > 0 )); then
      "${wails_bin}" build "${WAILS_ARGS[@]}"
    else
      "${wails_bin}" build
    fi
  )
}

# 超分 sidecar 不由 wails build 产出，构建完要手动放进 Resources。
# 只带二进制和许可证，模型由用户在设置里按需下载（P-012 后续裁决）。
bundle_apple_ai() {
  local source_dir="${PROJECT_ROOT}/build/apple-ai"
  local target_dir="${BUILD_APP_PATH}/Contents/Resources/apple-ai"
  if [[ ! -x "${source_dir}/CineInsightAppleAI.app/Contents/MacOS/cineinsight-apple-ai" ]]; then
    # SDK 低于 15 时 build_apple_ai.sh 不构建组件（见该脚本）：不打包，应用里相关功能显示不可用。
    local sdk_version sdk_major
    sdk_version="$(xcrun --show-sdk-version 2>/dev/null || true)"
    sdk_major="${sdk_version%%.*}"
    if [[ ! "${sdk_major}" =~ ^[0-9]+$ ]] || (( sdk_major < 15 )); then
      log "跳过苹果系统字幕与视觉组件（当前 SDK ${sdk_version:-未知}，至少需要 macOS 15 SDK）"
      return
    fi
    fail "缺少苹果系统字幕组件，请先执行 scripts/build_apple_ai.sh"
  fi
  # 按组件实际编译所用的 SDK 提示：低于 26 的 SDK 构建出的组件只含 macOS 15 接口。
  local helper_sdk
  helper_sdk="$(otool -l "${source_dir}/CineInsightAppleAI.app/Contents/MacOS/cineinsight-apple-ai" 2>/dev/null | awk '/LC_BUILD_VERSION/ { found = 1 } found && $1 == "sdk" { print $2; exit }' || true)"
  if [[ "${helper_sdk%%.*}" =~ ^[0-9]+$ ]] && (( ${helper_sdk%%.*} < 26 )); then
    log "提示：苹果系统组件用 macOS ${helper_sdk} SDK 构建，只含 macOS 15 接口；macOS 26+ 用户也会使用较早的系统识别引擎与隐藏窗口翻译"
  fi
  mkdir -p "${target_dir}"
  ditto "${source_dir}" "${target_dir}"
}

bundle_enhance_runtime() {
  local source_dir="${PROJECT_ROOT}/build/enhance-runtime"
  local target_dir="${BUILD_APP_PATH}/Contents/Resources/enhance-runtime"

  if [[ ! -f "${source_dir}/manifest.json" ]]; then
    log "未找到超分运行时（${source_dir}），跳过；应用内会显示"超分不可用"。"
    log "需要它就先跑：scripts/build_enhance_runtime.sh"
    return
  fi
  log "打包超分运行时"
  rm -rf "${target_dir}"
  mkdir -p "$(dirname "${target_dir}")"
  ditto "${source_dir}" "${target_dir}"
}

wait_for_app_exit() {
  local retries=0

  while pgrep -x "${APP_NAME}" >/dev/null 2>&1; do
    if (( retries >= 20 )); then
      fail "${APP_NAME} 仍未退出，请手动关闭后重试。"
    fi
    sleep 1
    retries=$((retries + 1))
  done
}

prepare_speech_assets() {
  local helper="${BUILD_APP_PATH}/Contents/Resources/apple-ai/CineInsightAppleAI.app/Contents/MacOS/cineinsight-apple-ai"
  local languages="ja,ko,en,zh"
  local missing

  if (( SKIP_SPEECH_ASSETS == 1 )); then
    log "跳过语音资源检查与补装（--skip-speech-assets）"
    return
  fi
  if [[ ! -x "${helper}" ]]; then
    log "跳过语音资源检查：本次构建不含苹果系统识别组件"
    return
  fi

  log "检查本机语音资源（日/韩/英/中文）"
  missing="$(python3 "${SCRIPT_DIR}/speech_assets.py" missing --helper "${helper}" --languages "${languages}")" ||
    fail "无法读取本机语音资源状态，尚未替换已安装应用；可修复后重试，或用 --skip-speech-assets 跳过。"
  if [[ -z "${missing}" ]]; then
    log "语音资源已安装，无需补装"
    return
  fi

  log "补装缺少的语音资源：${missing}（可能需要等待系统下载）"
  bash "${SCRIPT_DIR}/install_speech_assets.sh" --helper "${helper}" --languages "${languages}" ||
    fail "语音资源准备未完成，尚未替换已安装应用；可重试，或用 --skip-speech-assets 跳过。"
  missing="$(python3 "${SCRIPT_DIR}/speech_assets.py" missing --helper "${helper}" --languages "${languages}")" ||
    fail "无法确认语音资源安装结果，尚未替换已安装应用。"
  [[ -z "${missing}" ]] || fail "仍缺少语音资源：${missing}，尚未替换已安装应用。请按补装脚本提示处理，或用 --skip-speech-assets 跳过。"
  log "语音资源准备完成"
}

prepare_translation_assets() {
  local helper="${BUILD_APP_PATH}/Contents/Resources/apple-ai/CineInsightAppleAI.app/Contents/MacOS/cineinsight-apple-ai"

  if (( SKIP_TRANSLATION_ASSETS == 1 )); then
    log "跳过字幕翻译资源检查与补装（--skip-translation-assets）"
    return
  fi
  if [[ ! -x "${helper}" ]]; then
    log "跳过字幕翻译资源检查：本次构建不含苹果系统字幕组件"
    return
  fi

  log "检查本机字幕翻译资源（日→中、韩→中、英→中）"
  python3 "${SCRIPT_DIR}/translation_assets.py" --helper "${helper}" ||
    fail "字幕翻译资源准备未完成，尚未替换已安装应用。可用 bash scripts/build_and_install_app.sh --skip-build 重试安装，或加 --skip-translation-assets 跳过翻译检查。"
  log "字幕翻译资源准备完成"
}

replace_installed_app() {
  local temp_dir temp_app backup_app

  temp_dir="$(mktemp -d "${TMP_DIR_ROOT%/}/${APP_NAME}.install.XXXXXX")"
  temp_app="${temp_dir}/${APP_NAME}.app"
  backup_app="${temp_dir}/${APP_NAME}.app.backup"
  trap "rm -rf -- \"${temp_dir}\"" EXIT

  log "复制新包到临时目录"
  ditto "${BUILD_APP_PATH}" "${temp_app}"

  log "停止正在运行的旧应用"
  pkill -x "${APP_NAME}" 2>/dev/null || true
  wait_for_app_exit

  if [[ -e "${INSTALL_APP_PATH}" ]]; then
    log "备份旧应用"
    run_install_cmd mv "${INSTALL_APP_PATH}" "${backup_app}"
  fi

  log "安装新应用到 /Applications"
  if ! run_install_cmd ditto "${temp_app}" "${INSTALL_APP_PATH}"; then
    if [[ -e "${backup_app}" ]]; then
      log "安装失败，恢复旧应用"
      run_install_cmd rm -rf "${INSTALL_APP_PATH}"
      run_install_cmd mv "${backup_app}" "${INSTALL_APP_PATH}"
    fi
    fail "安装新应用失败。"
  fi

  if [[ -e "${backup_app}" ]]; then
    run_install_cmd rm -rf "${backup_app}"
  fi

  trap - EXIT
  rm -rf "${temp_dir}"
}

launch_installed_app() {
  log "启动已安装的新应用"
  open -n -a "${INSTALL_APP_PATH}"
}

main() {
  local wails_bin

  ensure_macos

  while (( $# > 0 )); do
    case "$1" in
      --skip-build)
        SKIP_BUILD=1
        shift
        ;;
      --build-only)
        BUILD_ONLY=1
        shift
        ;;
      --skip-speech-assets)
        SKIP_SPEECH_ASSETS=1
        shift
        ;;
      --skip-translation-assets)
        SKIP_TRANSLATION_ASSETS=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        WAILS_ARGS+=("$1")
        shift
        ;;
    esac
  done

  if (( SKIP_BUILD == 1 && BUILD_ONLY == 1 )); then
    fail "--skip-build 与 --build-only 不能同时使用。"
  fi

  wails_bin="$(resolve_wails)"
  log "准备本机签名配置（首次创建，后续复用）"
  python3 "${SCRIPT_DIR}/macos_signing.py" setup
  build_app "${wails_bin}"

  [[ -d "${BUILD_APP_PATH}" ]] || fail "未找到构建产物: ${BUILD_APP_PATH}"

  python3 "${SCRIPT_DIR}/bundle_native_playback.py" "${BUILD_APP_PATH}"
  bundle_enhance_runtime
  bundle_apple_ai
  python3 "${SCRIPT_DIR}/bundle_image_tools.py" "${BUILD_APP_PATH}"
  python3 "${SCRIPT_DIR}/macos_signing.py" sign "${BUILD_APP_PATH}"

  if (( BUILD_ONLY == 1 )); then
    log "构建完成：${BUILD_APP_PATH}"
    return
  fi

  prepare_speech_assets
  prepare_translation_assets
  replace_installed_app
  launch_installed_app
  log "完成，已替换 ${INSTALL_APP_PATH}"
}

main "$@"
