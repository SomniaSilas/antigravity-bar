#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TARGET_DIR="${HOME}/.gemini/config/plugins/antigravity-menubar"

mkdir -p "${HOME}/.gemini/config/plugins"
rm -rf "${TARGET_DIR}"
cp -R "${ROOT_DIR}/plugin" "${TARGET_DIR}"

echo "==> Installed Antigravity plugin to: ${TARGET_DIR}"
echo "    Open Customizations in Antigravity to manage or toggle it."
