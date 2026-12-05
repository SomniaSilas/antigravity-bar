#!/usr/bin/env bash
set -euo pipefail

REPO="SomniaSilas/antigravity-bar"
TAG="${1:-v1.0.0}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

APP_ZIP_URL="https://github.com/${REPO}/releases/download/${TAG}/AntigravityBar-${TAG}-macOS-arm64.zip"
PLUGIN_ZIP_URL="https://github.com/${REPO}/releases/download/${TAG}/antigravity-menubar-plugin-${TAG}.zip"

echo "==> Downloading Antigravity Bar (${TAG})..."
curl -fsSL "${APP_ZIP_URL}" -o "${TMP_DIR}/app.zip"
curl -fsSL "${PLUGIN_ZIP_URL}" -o "${TMP_DIR}/plugin.zip"

echo "==> Installing AntigravityBar.app to /Applications..."
pkill -x AntigravityBar >/dev/null 2>&1 || true
sleep 0.5
rm -rf /Applications/AntigravityBar.app
ditto -xk "${TMP_DIR}/app.zip" /Applications
xattr -cr /Applications/AntigravityBar.app >/dev/null 2>&1 || true

echo "==> Installing companion Antigravity plugin..."
PLUGIN_DIR="${HOME}/.gemini/config/plugins/antigravity-menubar"
rm -rf "${PLUGIN_DIR}"
mkdir -p "${PLUGIN_DIR}"
ditto -xk "${TMP_DIR}/plugin.zip" "${PLUGIN_DIR}"

echo "==> Launching Antigravity Bar..."
open /Applications/AntigravityBar.app

echo ""
echo "Done! Look at the top macOS menu bar for the Oxalis icon, or press Option+Space."
