#!/usr/bin/env bash
# 从通用 IPA 生成仅 arm64 的现代设备重签包：
# - 提取 arm64 slice，避免部分重签工具处理 universal binary 时出现完整性校验失败
# - 移除 UIRequiredDeviceCapabilities: [armv7]（A12+ 设备安装检查可能受此字段影响）
# - MinimumOSVersion 提升到 11.0，并补齐 iPhoneOS 平台字段
# - 重新生成 ad-hoc LC_CODE_SIGNATURE
set -e
cd "$(dirname "$0")"

THEOS="${THEOS:-/opt/theos}"
LIPO="${LIPO:-$THEOS/toolchain/linux/iphone/bin/llvm-lipo}"
LDID="${LDID:-$THEOS/bin/ldid}"
SRC="${1:-build/MAKASOUNDER-legacy-1.0.0.ipa}"
OUT="${2:-build/MAKASOUNDER-legacy-1.0.0-arm64.ipa}"

if [ ! -f "$SRC" ]; then
  echo "缺少通用 IPA：$SRC（请先运行 build_ipa.sh）" >&2
  exit 1
fi
if [ ! -x "$LIPO" ] || [ ! -x "$LDID" ]; then
  echo "缺少 Theos 工具链：$LIPO / $LDID" >&2
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
unzip -q "$SRC" -d "$TMP"
APP="$TMP/Payload/MakasounderLegacy.app"
BIN="$APP/MakasounderLegacy"

"$LIPO" "$BIN" -thin arm64 -output "$BIN.arm64"
mv "$BIN.arm64" "$BIN"
chmod 755 "$BIN"

python3 - "$APP/Info.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, 'rb') as f:
    d = plistlib.load(f)
d.pop('UIRequiredDeviceCapabilities', None)
d['MinimumOSVersion'] = '11.0'
d['DTPlatformName'] = 'iphoneos'
d['DTSDKName'] = 'iphoneos9.3'
d['DTCompiler'] = 'com.apple.compilers.llvm.clang.1_0'
with open(p, 'wb') as f:
    plistlib.dump(d, f, fmt=plistlib.FMT_XML, sort_keys=False)
PY

"$LDID" -S "$BIN"
mkdir -p "$(dirname "$OUT")"
OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
rm -f "$OUT"
(cd "$TMP" && zip -q -r "$OUT_ABS" Payload)

echo "已生成现代设备重签包：$OUT"
file "$BIN"
