#!/usr/bin/env bash
# Packages an unsigned device .app bundle into BiliMusic-unsigned.ipa with SHA256 and BUILD_INFO sidecars.
# Usage: package-unsigned-ipa.sh <path/to/BiliMusic.app> <output-directory>
set -euo pipefail

APP_PATH="${1:-}"
OUT_DIR="${2:-}"
if [ -z "$APP_PATH" ] || [ -z "$OUT_DIR" ]; then
  echo "usage: $0 <path/to/BiliMusic.app> <output-directory>" >&2
  exit 2
fi
if [ ! -d "$APP_PATH" ]; then
  echo "App bundle not found: $APP_PATH" >&2
  exit 1
fi
APP_BUNDLE_NAME="$(basename "$APP_PATH")"
if [ "$APP_BUNDLE_NAME" != "BiliMusic.app" ]; then
  echo "Expected BiliMusic.app, got: $APP_BUNDLE_NAME" >&2
  exit 1
fi
APP_NAME="${APP_BUNDLE_NAME%.app}"
if [ -d "$APP_PATH/_CodeSignature" ]; then
  echo "Refusing to package a signed app bundle: $APP_PATH" >&2
  exit 1
fi

PLIST="$APP_PATH/Info.plist"
EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
if [ ! -f "$APP_PATH/$EXECUTABLE" ]; then
  echo "Executable missing from app bundle: $APP_PATH/$EXECUTABLE" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT
mkdir -p "$STAGE_DIR/Payload"
cp -R "$APP_PATH" "$STAGE_DIR/Payload/"
find "$STAGE_DIR/Payload" -name '.DS_Store' -delete
chmod +x "$STAGE_DIR/Payload/$APP_BUNDLE_NAME/$EXECUTABLE"

IPA_NAME="BiliMusic-unsigned.ipa"
IPA_PATH="$OUT_DIR/$IPA_NAME"
rm -f "$IPA_PATH"
(cd "$STAGE_DIR" && zip -qry "$IPA_PATH" Payload)

SHA256="$(shasum -a 256 "$IPA_PATH" | awk '{print $1}')"
SIZE_BYTES="$(stat -f%z "$IPA_PATH")"
printf '%s  %s\n' "$SHA256" "$IPA_NAME" > "$OUT_DIR/$IPA_NAME.sha256"

XCODE_SUMMARY="unknown"
if command -v xcodebuild >/dev/null 2>&1; then
  XCODE_SUMMARY="$(xcodebuild -version 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')"
fi
GIT_COMMIT_VALUE="${GITHUB_SHA:-$(git rev-parse HEAD 2>/dev/null || echo unknown)}"
GIT_REF_VALUE="${GITHUB_REF_NAME:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)}"
RUN_ID_VALUE="${GITHUB_RUN_ID:-local}"
RUN_URL_VALUE=""
if [ -n "${GITHUB_SERVER_URL:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ] && [ -n "${GITHUB_RUN_ID:-}" ]; then
  RUN_URL_VALUE="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
fi

{
  printf 'APP_NAME=%s\n' "$APP_NAME"
  printf 'BUNDLE_ID=%s\n' "$BUNDLE_ID"
  printf 'VERSION=%s\n' "$VERSION"
  printf 'BUILD=%s\n' "$BUILD"
  printf 'IPA_NAME=%s\n' "$IPA_NAME"
  printf 'IPA_SIZE_BYTES=%s\n' "$SIZE_BYTES"
  printf 'IPA_SHA256=%s\n' "$SHA256"
  printf 'SIGNED=no\n'
  printf 'PACKAGED_AT_UTC=%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  printf 'GIT_COMMIT=%s\n' "$GIT_COMMIT_VALUE"
  printf 'GIT_REF=%s\n' "$GIT_REF_VALUE"
  printf 'RUN_ID=%s\n' "$RUN_ID_VALUE"
  printf 'RUN_URL=%s\n' "$RUN_URL_VALUE"
  printf 'XCODE=%s\n' "$XCODE_SUMMARY"
} > "$OUT_DIR/BUILD_INFO.txt"

echo "Packaged: $IPA_PATH"
echo "SHA256: $SHA256"
echo "Size: $SIZE_BYTES bytes"
