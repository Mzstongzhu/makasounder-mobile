#!/usr/bin/env bash
# 在 macOS + Xcode 上构建 iOS IPA。
#
# 默认（无需开发者账号）：
#   bash ios/build_ipa.sh
#   产物：ios/build/MakasounderMobile-1.0.0.ipa
#   这是 ad-hoc 签名（或未签名）的 IPA，可用 Sideloadly / AltStore 通过自己的
#   Apple ID 重签安装（免费账号 7 天有效期），或用于 TrollStore 等支持的设备。
#
# 有开发者账号时（生成可用证书签名的 IPA，用于 TestFlight/真机/分发）：
#   DEVELOPMENT_TEAM=XXXXXXXXXX EXPORT_METHOD=development bash ios/build_ipa.sh
#   EXPORT_METHOD 可选：development / ad-hoc / app-store-connect
#   需要本机 Xcode 已登录对应 Apple ID，或已安装证书与描述文件。
set -euo pipefail
cd "$(dirname "$0")"

PROJECT="MakasounderMobile.xcodeproj"
SCHEME="MakasounderMobile"
CONFIG="${CONFIG:-Release}"
BUILD_DIR="build"
IPA_NAME="MakasounderMobile-1.0.0.ipa"
BUNDLE_ID="${BUNDLE_ID:-com.makasounder.mobile}"

mkdir -p "$BUILD_DIR"

if [ -n "${DEVELOPMENT_TEAM:-}" ]; then
  EXPORT_METHOD="${EXPORT_METHOD:-development}"
  echo "==> 归档（使用开发者团队 $DEVELOPMENT_TEAM）"
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIG" \
    -sdk iphoneos \
    -archivePath "$BUILD_DIR/MakasounderMobile.xcarchive" \
    -derivedDataPath "$BUILD_DIR/DerivedDataSigned" \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
    CODE_SIGN_STYLE=Automatic \
    -allowProvisioningUpdates \
    archive

  cat > "$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>${EXPORT_METHOD}</string>
    <key>teamID</key>
    <string>${DEVELOPMENT_TEAM}</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>compileBitcode</key>
    <false/>
</dict>
</plist>
PLIST

  rm -rf "$BUILD_DIR/export"
  echo "==> 导出 IPA（method=$EXPORT_METHOD）"
  xcodebuild -exportArchive \
    -archivePath "$BUILD_DIR/MakasounderMobile.xcarchive" \
    -exportPath "$BUILD_DIR/export" \
    -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
    -allowProvisioningUpdates

  FOUND="$(find "$BUILD_DIR/export" -maxdepth 1 -name '*.ipa' | head -1)"
  if [ -z "$FOUND" ]; then
    echo "未找到导出的 IPA，请查看上方 xcodebuild 输出。" >&2
    exit 1
  fi
  cp "$FOUND" "$BUILD_DIR/$IPA_NAME"
  echo "完成：ios/$BUILD_DIR/$IPA_NAME"
  exit 0
fi

echo "==> 构建未签名/Ad-hoc 版（不需要开发者账号）"
rm -rf "$BUILD_DIR/DerivedData" "$BUILD_DIR/Payload" "$BUILD_DIR/$IPA_NAME"
set -o pipefail
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIG" \
  -sdk iphoneos \
  -derivedDataPath "$BUILD_DIR/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="" \
  DEVELOPMENT_TEAM="" \
  build 2>&1 | tee "$BUILD_DIR/xcodebuild.log"

APP="$BUILD_DIR/DerivedData/Build/Products/$CONFIG-iphoneos/MakasounderMobile.app"
if [ ! -d "$APP" ]; then
  echo "未找到构建产物：$APP" >&2
  exit 1
fi

if command -v codesign >/dev/null 2>&1; then
  echo "==> Ad-hoc 签名"
  codesign --force --deep --sign - "$APP" || true
fi

mkdir -p "$BUILD_DIR/Payload"
cp -R "$APP" "$BUILD_DIR/Payload/"
(cd "$BUILD_DIR" && rm -f "$IPA_NAME" && zip -qry "$IPA_NAME" Payload)
echo "完成：ios/$BUILD_DIR/$IPA_NAME"
echo "提示：该 IPA 未用开发者证书签名，请用 Sideloadly / AltStore 以自己的 Apple ID 重签后安装。"
