#!/usr/bin/env bash
set -euo pipefail

REPO="star-evan/crisp"
APP_NAME="Crisp.app"
DEST_DIR="/Applications"
ASSET_NAME="Crisp-macos-universal.zip"
DOWNLOAD_URL="https://github.com/${REPO}/releases/latest/download/${ASSET_NAME}"
SHA_URL="https://github.com/${REPO}/releases/latest/download/${ASSET_NAME}.sha256"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: Crisp is for macOS only." >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

echo "Downloading latest Crisp..."
curl -fL --progress-bar "${DOWNLOAD_URL}" -o "${TMP_DIR}/${ASSET_NAME}"

if curl -fsSL "${SHA_URL}" -o "${TMP_DIR}/${ASSET_NAME}.sha256" 2>/dev/null; then
  EXPECTED_SHA="$(awk '{print $1}' "${TMP_DIR}/${ASSET_NAME}.sha256")"
  ACTUAL_SHA="$(shasum -a 256 "${TMP_DIR}/${ASSET_NAME}" | awk '{print $1}')"
  if [[ -n "${EXPECTED_SHA}" && "${EXPECTED_SHA}" != "${ACTUAL_SHA}" ]]; then
    echo "Error: SHA-256 mismatch (expected ${EXPECTED_SHA}, got ${ACTUAL_SHA})." >&2
    exit 1
  fi
fi

echo "Extracting ${APP_NAME}..."
ditto -x -k "${TMP_DIR}/${ASSET_NAME}" "${TMP_DIR}/extracted"

if [[ ! -d "${TMP_DIR}/extracted/${APP_NAME}" ]]; then
  echo "Error: ${APP_NAME} not found inside archive." >&2
  exit 1
fi

pkill -x Crisp >/dev/null 2>&1 || true
sleep 0.3

if [[ -w "${DEST_DIR}" ]]; then
  rm -rf "${DEST_DIR}/${APP_NAME}"
  ditto "${TMP_DIR}/extracted/${APP_NAME}" "${DEST_DIR}/${APP_NAME}"
  xattr -cr "${DEST_DIR}/${APP_NAME}" 2>/dev/null || true
else
  sudo rm -rf "${DEST_DIR}/${APP_NAME}"
  sudo ditto "${TMP_DIR}/extracted/${APP_NAME}" "${DEST_DIR}/${APP_NAME}"
  sudo xattr -cr "${DEST_DIR}/${APP_NAME}" 2>/dev/null || true
fi

echo "Installed to ${DEST_DIR}/${APP_NAME}. Launching Crisp..."
open -a "${DEST_DIR}/${APP_NAME}"
