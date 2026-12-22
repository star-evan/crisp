#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Crisp"
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
UNIVERSAL=0

for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
  esac
done

export MACOSX_DEPLOYMENT_TARGET="14.0"

echo "==> [1/4] Building Rust crisp-core static library (MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET})..."
cd "${ROOT_DIR}"
if [[ "${UNIVERSAL}" -eq 1 ]]; then
  cargo build --release --target aarch64-apple-darwin
  cargo build --release --target x86_64-apple-darwin
  mkdir -p "${ROOT_DIR}/target/release"
  lipo -create \
    "${ROOT_DIR}/target/aarch64-apple-darwin/release/libcrisp_core.a" \
    "${ROOT_DIR}/target/x86_64-apple-darwin/release/libcrisp_core.a" \
    -output "${ROOT_DIR}/target/release/libcrisp_core.a"
else
  cargo build --release
fi

echo "==> [2/4] Building Native Swift AppKit UI..."
cd "${ROOT_DIR}/macos/Crisp"
if [[ "${UNIVERSAL}" -eq 1 ]]; then
  swift build -c release --arch arm64 --arch x86_64
  SWIFT_BIN="${ROOT_DIR}/macos/Crisp/.build/apple/Products/Release/${APP_NAME}"
else
  swift build -c release
  SWIFT_BIN="${ROOT_DIR}/macos/Crisp/.build/release/${APP_NAME}"
fi

echo "==> [3/4] Generating macOS AppIcon.icns..."
ICON_PATH="${ROOT_DIR}/macos/Crisp/Resources/AppIcon.icns"
if [[ ! -f "${ICON_PATH}" ]]; then
  swift "${ROOT_DIR}/scripts/generate-icon.swift" "${ICON_PATH}"
fi

echo "==> [4/4] Assembling & Ad-hoc Signing ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${SWIFT_BIN}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/macos/Crisp/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp "${ICON_PATH}" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

codesign --force --deep --sign - "${APP_BUNDLE}"

echo "✓ Built ${APP_BUNDLE} ($(du -sh "${APP_BUNDLE}" | cut -f1))"
