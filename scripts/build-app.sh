#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="AntigravityBar"
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
INSTALL=false
LAUNCH=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=true ;;
    --launch) LAUNCH=true ;;
  esac
done

echo "==> Building ${APP_NAME} (release)..."
cd "${ROOT_DIR}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-module-cache}"
export SWIFT_MODULE_CACHE_PATH="${SWIFT_MODULE_CACHE_PATH:-/tmp/swift-module-cache}"
swift build -c release --disable-sandbox -Xswiftc -module-cache-path -Xswiftc "${SWIFT_MODULE_CACHE_PATH}"

BIN_PATH="$(swift build -c release --disable-sandbox --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
  echo "Error: built binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${ROOT_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi
if [[ -f "${ROOT_DIR}/Resources/Assets.car" ]]; then
  cp "${ROOT_DIR}/Resources/Assets.car" "${APP_BUNDLE}/Contents/Resources/Assets.car"
fi
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

# Ad-hoc sign so macOS notifications & LaunchAgent treat it as a valid bundle
codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true

echo "==> Built: ${APP_BUNDLE}"

if [[ "${INSTALL}" == "true" ]]; then
  echo "==> Installing to /Applications/${APP_NAME}.app..."
  pkill -x "${APP_NAME}" >/dev/null 2>&1 || true
  sleep 0.5
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "${APP_BUNDLE}" "/Applications/${APP_NAME}.app"
  codesign --force --deep --sign - "/Applications/${APP_NAME}.app" >/dev/null 2>&1 || true
  echo "==> Installed to /Applications/${APP_NAME}.app"
fi

if [[ "${LAUNCH}" == "true" ]]; then
  TARGET="${APP_BUNDLE}"
  if [[ -d "/Applications/${APP_NAME}.app" ]]; then
    TARGET="/Applications/${APP_NAME}.app"
  fi
  echo "==> Launching ${TARGET}..."
  open -n "${TARGET}"
fi
