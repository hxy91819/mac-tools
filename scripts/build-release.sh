#!/usr/bin/env bash
# 构建发布产物：xcodebuild archive 出 mac-tools.app，打包为 zip，生成 sha256。
#
# 用法:
#   scripts/build-release.sh --version v0.1.0 [--output dist]
#
# 产物:
#   <output>/mac-tools-<version>-macos-universal.zip
#   <output>/sha256sums.txt
#
# 说明: 不做代码签名/公证（需 Development Team + Apple Developer 账号）。
#       产物为 ad-hoc 签名的 .app zip，适合内部/测试分发；
#       正式 Mac App Store 或 Gatekeeper 通过需后续加 notarytool 步骤。
set -euo pipefail

version=""
output="dist"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) version="$2"; shift 2 ;;
    --output)  output="$2";  shift 2 ;;
    -h|--help)
      echo "Usage: scripts/build-release.sh --version <tag> [--output dist]"
      exit 0 ;;
    *) echo "ERROR: unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$version" ]] || { echo "ERROR: --version required" >&2; exit 2; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/mac-tools/mac-tools.xcodeproj"
ARCHIVE_PATH="$ROOT/build/mac-tools.xcarchive"
APP_NAME="MacTools"
SCHEME="mac-tools"

echo "INFO: version=$version"
echo "INFO: project=$PROJECT"

# 清理旧产物
rm -rf "$ARCHIVE_PATH"
rm -rf "$ROOT/build/Release"
mkdir -p "$output"

# Archive（Release 配置，universal macOS: arm64 + x86_64）
echo "=== xcodebuild archive ==="
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -archivePath "$ARCHIVE_PATH" \
  -destination 'generic/platform=macOS' \
  archive \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_REQUIRED=NO

# 从 archive 导出 .app
echo "=== export app ==="
APP_IN_ARCHIVE="$ARCHIVE_PATH/Products/Applications/$APP_NAME.app"
[[ -d "$APP_IN_ARCHIVE" ]] || { echo "ERROR: app not found in archive at $APP_IN_ARCHIVE" >&2; exit 1; }

STAGE_DIR="$ROOT/build/Release/stage"
mkdir -p "$STAGE_DIR"
cp -R "$APP_IN_ARCHIVE" "$STAGE_DIR/"

ZIP_NAME="MacTools-${version}-macos-universal.zip"
( cd "$STAGE_DIR" && zip -qry "$ROOT/$output/$ZIP_NAME" "$APP_NAME.app" )

# sha256
( cd "$ROOT/$output" && shasum -a 256 "$ZIP_NAME" > sha256sums.txt )

echo "=== 产物 ==="
ls -la "$ROOT/$output/"
echo "INFO: artifact=$output/$ZIP_NAME"
