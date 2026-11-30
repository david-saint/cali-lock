#!/usr/bin/env bash
set -euo pipefail

# Generates or refreshes Apps/CaliLockiOS/CaliLockiOS.xcodeproj from project.yml using XcodeGen.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "error: xcodegen is required (brew install xcodegen)" >&2
  exit 1
fi

cd "${IOS_DIR}"
xcodegen generate --spec project.yml
echo "Generated ${IOS_DIR}/CaliLockiOS.xcodeproj"
