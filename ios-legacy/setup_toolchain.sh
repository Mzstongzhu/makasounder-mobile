#!/usr/bin/env bash
# 在 Linux（Ubuntu 22.04 等）上准备 MAKASOUNDER iOS 旧设备版（Objective-C + Theos）交叉编译工具链。
#
# 组成：
#   1. Theos（含 submodules）
#   2. L1ghtmann LLVM/Clang 11.1.0 iOS 交叉工具链（标签 test-210562a）
#   3. Procursus ldid（ad-hoc 签名）
#   4. iPhoneOS 9.3 SDK（theos/sdks 稀疏检出）并按 ipad-monitor 的方式修补
#      - 补全 libSystem.B.tbd（来自 mstg/iOS-full-sdk）
#      - System.framework 去掉 liblaunch 依赖
#      - .tbd 架构列表去掉模拟器架构（i386/x86_64），避免链接时混入模拟器 stub
#      - 删除 PrivateFrameworks/JavaScriptCore.framework 空存根（只有 .tbd 没有头文件，
#        会遮蔽 PublicFrameworks 里真正的 JavaScriptCore）
#      - 移除工具链自带但缺少 libplist 的 plistutil（不影响打包，Info.plist 保持 XML）
#
# 用法：
#   THEOS=$HOME/theos bash ios-legacy/setup_toolchain.sh
# 若安装到 /opt/theos 等需要 root 权限的目录，请用 sudo 运行并设 THEOS=/opt/theos。
set -euo pipefail

THEOS="${THEOS:-/opt/theos}"
TOOLCHAIN_TAG="test-210562a"
TOOLCHAIN_URL="https://github.com/L1ghtmann/llvm-project/releases/download/${TOOLCHAIN_TAG}/iOSToolchain-x86_64.tar.xz"
LDID_URL="https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus7/ldid_linux_x86_64"
LIBSYSTEM_URL="https://raw.githubusercontent.com/mstg/iOS-full-sdk/master/iPhoneOS9.3.sdk/usr/lib/libSystem.tbd"
LIBSYSTEM_SHA256="ceb0f748e1ebda73887f66ce77bb8ce8b13fe00b02aba2937f859a6b33f781d3"
SDK_NAME="iPhoneOS9.3.sdk"
SDK_DIR="$THEOS/sdks/$SDK_NAME"
TC_DIR="$THEOS/toolchain/linux/iphone"

if [ "$(id -u)" -eq 0 ]; then SUDO=""; else SUDO="sudo"; fi

echo "==> [1/5] 安装系统依赖"
if command -v apt-get >/dev/null 2>&1; then
    $SUDO apt-get update -y
    $SUDO apt-get install -y --no-install-recommends \
        git curl ca-certificates rsync fakeroot zip unzip xz-utils python3 make perl
elif command -v dnf >/dev/null 2>&1; then
    $SUDO dnf install -y git curl ca-certificates rsync fakeroot zip unzip xz python3 make perl
fi

echo "==> [2/5] 安装 Theos -> $THEOS"
if [ ! -d "$THEOS/.git" ]; then
    $SUDO mkdir -p "$(dirname "$THEOS")"
    $SUDO git clone --recursive https://github.com/theos/theos.git "$THEOS"
fi
if [ -d "$THEOS/.git" ]; then
    git -C "$THEOS" submodule update --init --recursive || true
fi

echo "==> [3/5] 安装 Clang 11.1.0 iOS 交叉工具链与 ldid"
if [ ! -x "$TC_DIR/bin/clang" ]; then
    TMP=$(mktemp -d)
    echo "    下载 $TOOLCHAIN_URL"
    curl -fL --retry 3 --retry-delay 2 -o "$TMP/tc.tar.xz" "$TOOLCHAIN_URL"
    mkdir -p "$TMP/x"
    tar -xJf "$TMP/tc.tar.xz" -C "$TMP/x"
    if [ -x "$TMP/x/iphone/bin/clang" ]; then
        SRC="$TMP/x/iphone"
    elif [ -x "$TMP/x/linux/iphone/bin/clang" ]; then
        SRC="$TMP/x/linux/iphone"
    elif [ -x "$TMP/x/bin/clang" ]; then
        SRC="$TMP/x"
    else
        echo "无法识别工具链压缩包目录结构：" >&2
        find "$TMP/x" -maxdepth 3 >&2
        rm -rf "$TMP"
        exit 1
    fi
    $SUDO mkdir -p "$THEOS/toolchain/linux"
    $SUDO rm -rf "$TC_DIR"
    $SUDO cp -a "$SRC" "$TC_DIR"
    rm -rf "$TMP"
fi
if [ ! -x "$THEOS/bin/ldid" ]; then
    $SUDO mkdir -p "$THEOS/bin"
    TMP=$(mktemp -d)
    curl -fL --retry 3 --retry-delay 2 -o "$TMP/ldid" "$LDID_URL"
    $SUDO install -m 0755 "$TMP/ldid" "$THEOS/bin/ldid"
    rm -rf "$TMP"
fi

echo "==> [4/5] 获取 $SDK_NAME"
if [ ! -f "$SDK_DIR/System/Library/Frameworks/UIKit.framework/UIKit.tbd" ] || \
   [ ! -f "$SDK_DIR/System/Library/Frameworks/Foundation.framework/Foundation.tbd" ]; then
    TMP=$(mktemp -d)
    echo "    稀疏检出 theos/sdks 中的 $SDK_NAME（仅下载该 SDK）"
    git clone --depth 1 --filter=blob:none --sparse https://github.com/theos/sdks.git "$TMP/sdks"
    git -C "$TMP/sdks" sparse-checkout set "$SDK_NAME"
    $SUDO mkdir -p "$THEOS/sdks"
    $SUDO rm -rf "$SDK_DIR"
    $SUDO cp -a "$TMP/sdks/$SDK_NAME" "$SDK_DIR"
    rm -rf "$TMP"
fi

echo "==> [5/5] 修补 SDK（可重复执行）"
TMP=$(mktemp -d)
curl -fL --retry 3 --retry-delay 2 -o "$TMP/libSystem.tbd" "$LIBSYSTEM_URL"
GOT_SHA=$(sha256sum "$TMP/libSystem.tbd" | awk '{print $1}')
if [ "$GOT_SHA" != "$LIBSYSTEM_SHA256" ]; then
    echo "libSystem.tbd 校验和不匹配：$GOT_SHA" >&2
    rm -rf "$TMP"
    exit 1
fi
$SUDO mkdir -p "$SDK_DIR/usr/lib"
$SUDO cp -f "$TMP/libSystem.tbd" "$SDK_DIR/usr/lib/libSystem.B.tbd"
rm -rf "$TMP"

SYSTEM_TBD="$SDK_DIR/System/Library/Frameworks/System.framework/System.tbd"
if [ -f "$SYSTEM_TBD" ]; then
    $SUDO sed -i 's|/usr/lib/system/liblaunch.dylib, ||' "$SYSTEM_TBD"
fi
# 仅处理每个 .tbd 中第一个 "archs:" 行（主架构列表，含 i386/x86_64 模拟器架构）
$SUDO find "$SDK_DIR" -name '*.tbd' -type f -exec sed -i -E \
    '0,/^archs:/ s/^(archs: *\[ *armv7, armv7s, arm64), i386, x86_64 \]/\1 ]/' {} +

# 私有框架目录里的 JavaScriptCore 只是无头文件的 .tbd 存根，会遮蔽公有框架
$SUDO rm -rf "$SDK_DIR/System/Library/PrivateFrameworks/JavaScriptCore.framework"

# 工具链自带的 plistutil 缺少 libplist-2.0.so.4，移除后 Theos 会跳过 plist 二进制化（XML 同样可用）
if [ -f "$TC_DIR/bin/plistutil" ] && ! "$TC_DIR/bin/plistutil" -h >/dev/null 2>&1; then
    $SUDO mv -f "$TC_DIR/bin/plistutil" "$TC_DIR/bin/plistutil.broken"
fi

echo "==> 完成"
"$TC_DIR/bin/clang" --version | head -1
"$THEOS/bin/ldid" 2>&1 | head -1 || true
echo "THEOS=$THEOS"
