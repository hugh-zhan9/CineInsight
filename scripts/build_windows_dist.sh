#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/dist/windows-amd64"
EMBED_DIR="${ROOT_DIR}/cmd/cineinsightd/webdist"
BACKUP_DIR=""

cleanup() {
  if [[ -n "${BACKUP_DIR}" && -d "${BACKUP_DIR}" ]]; then
    rm -rf "${EMBED_DIR}"
    mv "${BACKUP_DIR}" "${EMBED_DIR}"
  fi
}
trap cleanup EXIT

mkdir -p "${OUT_DIR}"

if [[ -f "${ROOT_DIR}/web/package.json" ]]; then
  echo "[1/3] Building Web SPA (web/dist)..."
  (
    cd "${ROOT_DIR}/web"
    if [[ ! -d node_modules ]]; then
      if [[ -f package-lock.json ]]; then
        npm ci
      else
        npm install
      fi
    fi
    npm run build
  )
  if [[ -d "${ROOT_DIR}/web/dist" ]]; then
    BACKUP_DIR="$(mktemp -d)"
    rm -rf "${BACKUP_DIR}"
    mv "${EMBED_DIR}" "${BACKUP_DIR}"
    cp -R "${ROOT_DIR}/web/dist" "${EMBED_DIR}"
  fi
else
  echo "[1/3] web/package.json not found; embedding default webdist placeholder."
fi

echo "[2/3] Cross-compiling cineinsightd.exe (windows/amd64, CGO_ENABLED=0)..."
(
  cd "${ROOT_DIR}"
  CGO_ENABLED=0 GOOS=windows GOARCH=amd64 \
    go build -trimpath -ldflags="-s -w" -o "${OUT_DIR}/cineinsightd.exe" ./cmd/cineinsightd
)

echo "[3/3] Writing Windows launcher batch script..."
printf '@echo off\r\nchcp 65001 >nul\r\nstart "" "%%~dp0cineinsightd.exe" --open-browser\r\n' > "${OUT_DIR}/启动析微影策.bat"

echo "Done! Windows distribution ready at: ${OUT_DIR}"
ls -lh "${OUT_DIR}"
