#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Crisp"
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
ICON_COMPOSER_BUNDLE="${ROOT_DIR}/macos/Crisp/IconPackage/Crisp.icon"
UNIVERSAL=0

for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
  esac
done

export MACOSX_DEPLOYMENT_TARGET="26.0"

echo "==> [1/4] Building Rust crisp-core static library & crisp CLI (MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET})..."
cd "${ROOT_DIR}"
if [[ "${UNIVERSAL}" -eq 1 ]]; then
  cargo build --release --workspace --target aarch64-apple-darwin
  cargo build --release --workspace --target x86_64-apple-darwin
  mkdir -p "${ROOT_DIR}/target/release"
  lipo -create \
    "${ROOT_DIR}/target/aarch64-apple-darwin/release/libcrisp_core.a" \
    "${ROOT_DIR}/target/x86_64-apple-darwin/release/libcrisp_core.a" \
    -output "${ROOT_DIR}/target/release/libcrisp_core.a"
  lipo -create \
    "${ROOT_DIR}/target/aarch64-apple-darwin/release/crisp" \
    "${ROOT_DIR}/target/x86_64-apple-darwin/release/crisp" \
    -output "${ROOT_DIR}/target/release/crisp"
else
  cargo build --release --workspace
fi

echo "==> [2/4] Building Native macOS 26/27 Liquid Glass UI..."
cd "${ROOT_DIR}/macos/Crisp"
if [[ "${UNIVERSAL}" -eq 1 ]]; then
  swift build -c release --arch arm64 --arch x86_64
  SWIFT_BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/${APP_NAME}"
else
  swift build -c release
  SWIFT_BIN="$(swift build -c release --show-bin-path)/${APP_NAME}"
fi

echo "==> [3/4] Compiling app-icon-gen Crisp.icon bundle (Assets.car + Crisp.icns)..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

TMP_ACTOOL="$(mktemp -d)"
xcrun actool \
  --compile "${APP_BUNDLE}/Contents/Resources" \
  --platform macosx \
  --minimum-deployment-target 26.0 \
  --app-icon Crisp \
  --output-partial-info-plist "${TMP_ACTOOL}/partial.plist" \
  "${ICON_COMPOSER_BUNDLE}" >/dev/null
rm -rf "${TMP_ACTOOL}"

echo "==> [4/4] Assembling & Ad-hoc Signing ${APP_BUNDLE}..."
cp "${SWIFT_BIN}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/target/release/crisp" "${APP_BUNDLE}/Contents/MacOS/crisp-cli"
cp "${ROOT_DIR}/macos/Crisp/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/crisp-cli"

codesign --force --deep --sign - "${APP_BUNDLE}"

echo "✓ Built ${APP_BUNDLE} ($(du -sh "${APP_BUNDLE}" | cut -f1))"
