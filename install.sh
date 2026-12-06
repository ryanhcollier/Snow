#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="SnowClockWallpaper"
BUILD_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
INSTALL_DIR="${HOME}/Applications"
INSTALL_BUNDLE="${INSTALL_DIR}/${APP_NAME}.app"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "Error: 'swiftc' not found. Install Xcode Command Line Tools first:"
    echo "  xcode-select --install"
    exit 1
fi

echo "Building ${APP_NAME}.app..."
rm -rf "${BUILD_BUNDLE}"
mkdir -p "${BUILD_BUNDLE}/Contents/MacOS"
mkdir -p "${BUILD_BUNDLE}/Contents/Resources"

swiftc -O \
    -framework AppKit \
    -framework CoreGraphics \
    -framework QuartzCore \
    "${SCRIPT_DIR}/SnowClockWallpaper.swift" \
    -o "${BUILD_BUNDLE}/Contents/MacOS/${APP_NAME}"

cp "${SCRIPT_DIR}/Info.plist" "${BUILD_BUNDLE}/Contents/Info.plist"

echo "Installing to ${INSTALL_BUNDLE}..."
mkdir -p "${INSTALL_DIR}"
pkill -x "${APP_NAME}" >/dev/null 2>&1 || true
rm -rf "${INSTALL_BUNDLE}"
cp -R "${BUILD_BUNDLE}" "${INSTALL_BUNDLE}"

echo "Launching ${APP_NAME}..."
open "${INSTALL_BUNDLE}"

echo "Done! Look for the snowflake icon in your menu bar."
echo "Tip: Click the snowflake icon -> 'Launch at Login' to start automatically."
