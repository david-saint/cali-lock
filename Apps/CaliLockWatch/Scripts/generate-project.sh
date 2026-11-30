#!/usr/bin/env bash
set -euo pipefail

# Generates or refreshes Apps/CaliLockWatch/CaliLockWatch.xcodeproj from project.yml using XcodeGen.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WATCH_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "error: xcodegen is required (brew install xcodegen)" >&2
  exit 1
fi

cd "${WATCH_DIR}"
xcodegen generate --spec project.yml
echo "Generated ${WATCH_DIR}/CaliLockWatch.xcodeproj"
