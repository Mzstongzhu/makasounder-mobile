#!/usr/bin/env bash
# 无 Gradle 的轻量构建脚本：aapt2 -> javac -> d8 -> zipalign -> apksigner
# 需要：JDK 8+、Android SDK build-tools 34.0.0、platform android-34
set -e
cd "$(dirname "$0")"
ANDROID_HOME="${ANDROID_HOME:-/root/android-sdk}"
if [ -z "$ANDROID_HOME" ] && [ -f local.properties ]; then
  ANDROID_HOME=$(sed -n 's/^sdk.dir=//p' local.properties)
fi
BUILD_TOOLS="${BUILD_TOOLS:-$ANDROID_HOME/build-tools/34.0.0}"
PLATFORM="${PLATFORM:-$ANDROID_HOME/platforms/android-34/android.jar}"
OUT="${OUT:-build}"

rm -rf "$OUT"
mkdir -p "$OUT/gen" "$OUT/classes" "$OUT/dex" "$OUT/res"

echo "[1/7] aapt2 compile + link"
"$BUILD_TOOLS/aapt2" compile --dir app/src/main/res -o "$OUT/res.zip"
"$BUILD_TOOLS/aapt2" link -o "$OUT/unsigned.apk" \
  -I "$PLATFORM" \
  --manifest app/src/main/AndroidManifest.xml \
  -R "$OUT/res.zip" \
  -A app/src/main/assets \
  --java "$OUT/gen" \
  --min-sdk-version 8 --target-sdk-version 34 \
  --version-code 1 --version-name 1.0.0 \
  --auto-add-overlay

echo "[2/7] javac"
find app/src/main/java "$OUT/gen" -name '*.java' > "$OUT/sources.txt"
javac -encoding UTF-8 -source 8 -target 8 -Xlint:-options \
  -bootclasspath "$PLATFORM" -d "$OUT/classes" @"$OUT/sources.txt"

echo "[3/7] d8"
find "$OUT/classes" -name '*.class' > "$OUT/classes.txt"
"$BUILD_TOOLS/d8" --release --lib "$PLATFORM" --min-api 8 --output "$OUT/dex" @"$OUT/classes.txt"

echo "[4/7] 打包 classes.dex"
(cd "$OUT/dex" && zip -q -j "../unsigned.apk" classes.dex)

echo "[5/7] zipalign"
"$BUILD_TOOLS/zipalign" -f 4 "$OUT/unsigned.apk" "$OUT/aligned.apk"

echo "[6/7] 签名"
KEYSTORE="${KEYSTORE:-$OUT/debug.keystore}"
if [ ! -f "$KEYSTORE" ]; then
  keytool -genkeypair -v -keystore "$KEYSTORE" -storepass android -keypass android \
    -alias makasounder -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=MAKASOUNDER Mobile,O=MAKASOUNDER,C=CN" >/dev/null 2>&1
fi
mkdir -p app/build/outputs/apk
APK="app/build/outputs/apk/MAKASOUNDER-mobile-1.0.0.apk"
"$BUILD_TOOLS/apksigner" sign --ks "$KEYSTORE" --ks-pass pass:android --key-pass pass:android \
  --v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true \
  --out "$APK" "$OUT/aligned.apk"
"$BUILD_TOOLS/apksigner" verify --print-certs "$APK" | head -3

echo "[7/7] 完成: $APK"
ls -lh "$APK"
