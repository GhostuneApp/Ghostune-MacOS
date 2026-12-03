#!/usr/bin/env bash
# Fetches what Ghostune for Mac needs to build but does not keep in git:
#   - Python.xcframework for macOS (BeeWare Python-Apple-support)
#   - yt-dlp and certifi, embedded in the app
set -euo pipefail

PYTHON_VERSION="3.14"
SUPPORT_BUILD="b14"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor/python"
PACKAGES="$ROOT/Python/app_packages"

if [ -d "$VENDOR/Python.xcframework" ]; then
  echo "• Python.xcframework already present, skipping"
else
  echo "• Downloading Python $PYTHON_VERSION for macOS ($SUPPORT_BUILD)…"
  url="https://github.com/beeware/Python-Apple-support/releases/download/${PYTHON_VERSION}-${SUPPORT_BUILD}/Python-${PYTHON_VERSION}-macOS-support.${SUPPORT_BUILD}.tar.gz"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fL --progress-bar -o "$tmp/python.tar.gz" "$url"
  mkdir -p "$VENDOR"
  tar -xzf "$tmp/python.tar.gz" -C "$VENDOR"
fi

echo "• Installing yt-dlp and certifi into Python/app_packages…"
python3 -m pip install --quiet --no-deps --no-compile --upgrade \
  --target "$PACKAGES" yt-dlp certifi

if command -v xcodegen >/dev/null 2>&1; then
  echo "• Generating the Xcode project…"
  (cd "$ROOT" && xcodegen generate --quiet)
fi

echo "✓ Ready. Open Ghostune.xcodeproj and run the Ghostune scheme."
