#!/usr/bin/env bash
set -euo pipefail

# Assembles a runnable direct-distributed CaliLock.app bundle from SwiftPM build output.
# Usage:
#   ./Scripts/bundle-app.sh [debug|release] [output_dir] [scratch_path]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_PKG_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG="${1:-debug}"
OUT_DIR="${2:-${APP_PKG_DIR}/build}"
SCRATCH_PATH="${3:-${APP_PKG_DIR}/.build}"

APP_NAME="CaliLock.app"
APP_BUNDLE="${OUT_DIR}/${APP_NAME}"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

EXTRA_ARGS=()
if [[ -n "${SWIFT_BUILD_EXTRA_ARGS:-}" ]]; then
  # shellcheck disable=SC2206
  EXTRA_ARGS=(${SWIFT_BUILD_EXTRA_ARGS})
fi

echo "Building CaliLockMac (${CONFIG})..."
swift build \
  --package-path "${APP_PKG_DIR}" \
  --configuration "${CONFIG}" \
  --scratch-path "${SCRATCH_PATH}" \
  --product CaliLockMac \
  ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}

BIN_DIR="$(swift build \
  --package-path "${APP_PKG_DIR}" \
  --configuration "${CONFIG}" \
  --scratch-path "${SCRATCH_PATH}" \
  --show-bin-path \
  ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"})"

EXECUTABLE="${BIN_DIR}/CaliLockMac"
if [[ ! -x "${EXECUTABLE}" ]]; then
  echo "error: built executable not found at ${EXECUTABLE}" >&2
  exit 1
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${EXECUTABLE}" "${MACOS_DIR}/CaliLockMac"
chmod +x "${MACOS_DIR}/CaliLockMac"
cp "${APP_PKG_DIR}/Info.plist" "${CONTENTS_DIR}/Info.plist"

# Copy SwiftPM resource bundles (including CaliLockCore_CaliLockCore.bundle) into Contents/Resources.
shopt -s nullglob
for bundle in "${BIN_DIR}"/*.bundle; do
  cp -R "${bundle}" "${RESOURCES_DIR}/"
done
shopt -u nullglob

# Compile the Icon Composer app icon (Branding/AppIcon.icon) into Assets.car for macOS 26+ and a masked
# AppIcon.icns fallback for macOS 15. Info.plist names both via CFBundleIconName / CFBundleIconFile.
ICON_SOURCE="${APP_PKG_DIR}/Branding/AppIcon.icon"
if [[ -d "${ICON_SOURCE}" ]]; then
  ICON_LOG="$(mktemp -t calilock-actool)"
  if ! xcrun actool "${ICON_SOURCE}" \
    --compile "${RESOURCES_DIR}" \
    --platform macosx \
    --minimum-deployment-target 15.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$(mktemp -t calilock-icon-plist)" \
    --errors --warnings >"${ICON_LOG}" 2>&1; then
    cat "${ICON_LOG}" >&2
    echo "error: actool failed to compile ${ICON_SOURCE}" >&2
    exit 1
  fi
fi

# Sign with Developer ID / Apple Development + CloudKit entitlements when CODESIGN_IDENTITY is provided;
# otherwise ad-hoc sign locally ($0 Apple Developer requirement) with direct non-sandboxed entitlements.
if command -v codesign >/dev/null 2>&1; then
  if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    if [[ -n "${PROVISIONING_PROFILE:-}" && -f "${PROVISIONING_PROFILE}" ]]; then
      cp "${PROVISIONING_PROFILE}" "${CONTENTS_DIR}/embedded.provisionprofile"
    fi
    ENTITLEMENTS_FILE="${APP_PKG_DIR}/CaliLockMac-CloudKit.entitlements"
    codesign --force --deep --options runtime --sign "${CODESIGN_IDENTITY}" \
      --entitlements "${ENTITLEMENTS_FILE}" \
      "${APP_BUNDLE}"
  else
    codesign --force --deep --sign - \
      --entitlements "${APP_PKG_DIR}/CaliLockMac.entitlements" \
      "${APP_BUNDLE}"
  fi
fi

echo "Assembled ${APP_BUNDLE}"
