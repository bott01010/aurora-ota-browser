#!/usr/bin/env bash
# 在 macOS 上生成未签名 IPA（需要 Xcode + XcodeGen：brew install xcodegen）
set -euo pipefail

cd "$(dirname "$0")"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "缺少 XcodeGen，请先执行：brew install xcodegen" >&2
  exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "未找到 xcodebuild，请在安装了 Xcode 的 macOS 上运行本脚本" >&2
  exit 1
fi

xcodegen generate

rm -rf build Payload AuroraOTA-unsigned.ipa

xcodebuild \
  -project AuroraOTA.xcodeproj \
  -scheme AuroraOTA \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="" \
  build

APP_PATH=$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name "*.app" | head -n 1)
if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
  echo "未找到 .app 产物，构建失败" >&2
  exit 1
fi

lipo -info "$APP_PATH/AuroraOTA"

mkdir -p Payload
cp -R "$APP_PATH" Payload/
zip -qry -X AuroraOTA-unsigned.ipa Payload
rm -rf Payload

echo "已生成未签名 IPA：$(pwd)/AuroraOTA-unsigned.ipa"
echo "下一步：用 Sideloadly / 爱思助手 / AltStore 使用你的 Apple ID 签名安装到 iPhone"
