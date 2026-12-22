#!/usr/bin/env bash
# 构建 MAKASOUNDER 旧设备 iOS 版（Objective-C + Theos，armv7 + arm64，最低 iOS 7.0）。
# 可在 Linux 上运行（需先准备 Theos 工具链，见同目录 setup_toolchain.sh 或 README.md）。
#
# 产物：ios-legacy/build/MAKASOUNDER-legacy-1.0.0.ipa（ad-hoc 签名，Sideloadly/AltStore 重签安装）
set -euo pipefail
cd "$(dirname "$0")"

THEOS="${THEOS:-/opt/theos}"
export THEOS
export PATH="$THEOS/bin:$THEOS/toolchain/linux/iphone/bin:$PATH"

if [ ! -x "$THEOS/toolchain/linux/iphone/bin/clang" ] || [ ! -d "$THEOS/sdks/iPhoneOS9.3.sdk" ]; then
    echo "未找到 Theos 工具链或 iPhoneOS9.3.sdk（THEOS=$THEOS）。" >&2
    echo "请先运行：THEOS=$THEOS bash $(dirname "$0")/setup_toolchain.sh" >&2
    exit 1
fi

# 若 plistutil 不可用（例如缺少 libplist），退回到非 FINAL 打包：跳过 Info.plist 二进制化，仍生成有效 IPA。
FINAL=1
if ! command -v plistutil >/dev/null 2>&1 || ! plistutil -h >/dev/null 2>&1; then
    FINAL=0
fi

rm -rf packages
make clean >/dev/null 2>&1 || true
echo "==> make package PACKAGE_FORMAT=ipa FINALPACKAGE=$FINAL"
make package PACKAGE_FORMAT=ipa FINALPACKAGE="$FINAL"

IPA="$(ls packages/*.ipa 2>/dev/null | head -1 || true)"
if [ -z "$IPA" ] || [ ! -f "$IPA" ]; then
    echo "未找到生成的 IPA（packages/）" >&2
    exit 1
fi

mkdir -p build
cp -f "$IPA" build/MAKASOUNDER-legacy-1.0.0.ipa
echo "==> IPA: $(pwd)/build/MAKASOUNDER-legacy-1.0.0.ipa"
ls -lh build/MAKASOUNDER-legacy-1.0.0.ipa
file build/MAKASOUNDER-legacy-1.0.0.ipa
