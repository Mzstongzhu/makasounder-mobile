# MAKASOUNDER Mobile — 旧设备 iOS 版（Objective-C + Theos）

为了让 **老设备 / 老系统** 也能安装 MAKASOUNDER，本目录是独立的 **Objective-C + UIKit** 原生实现，使用 **Theos + Clang 11.1.0** 在 Linux 上交叉编译：

| 项目 | 值 |
| --- | --- |
| 最低系统 | **iOS 7.0**（`LC_VERSION_MIN_IPHONEOS 7.0`，`MinimumOSVersion = 7.0`） |
| 架构 | **armv7 + arm64**（单个通用二进制 `Mach-O universal binary`） |
| 设备 | iPhone 4s / 5 / 5c / 5s 及以后、iPad 2 及以后、iPod touch 5/6（受限于设备可升级到的最高 iOS） |
| Bundle ID | `com.makasounder.mobile`，显示名 `MAKASOUNDER`，可执行文件 `MakasounderLegacy` |
| 界面 | 纯 UIKit 手写布局（无 Storyboard、无 Swift、无第三方库） |
| 播放 | AVFoundation `AVPlayer` → 清理 ID3 标签临时副本重试 → `AVAudioPlayer` 回退 |
| 插件 | 系统 JavaScriptCore 执行 `Documents/plugins/*.js`（与 Swift 版一致） |
| 签名 | `ldid` ad-hoc 签名，IPA 可用 Sideloadly / AltStore / 爱思助手以 Apple ID 重签安装 |

> 与 `ios/` 目录的 Swift 版关系：`ios/` 是面向 iOS 12+ 的现代 Swift / Xcode 工程；`ios-legacy/` 是面向 **iOS 7.0+ / armv7** 的 Objective-C / Theos 工程，两者 Bundle ID 与功能一致，按设备系统二选一即可。

---

## 0. 直接构建（Linux，无需 Mac / Xcode）

```bash
cd ios-legacy

# 首次：准备 Theos + Clang 11.1.0 iOS 工具链 + ldid + iPhoneOS 9.3 SDK 并自动修补
THEOS=/opt/theos bash setup_toolchain.sh

# 构建（armv7 + arm64，ad-hoc 签名 IPA）
THEOS=/opt/theos bash build_ipa.sh
# 产物：ios-legacy/build/MAKASOUNDER-legacy-1.0.0.ipa
```

- `THEOS` 可改为任意有写权限的目录，例如 `THEOS=$HOME/theos`；安装到 `/opt/theos` 等目录时用 `sudo` 运行 `setup_toolchain.sh`。
- 如果本机已按照 Theos 官方文档装好 LLVM 11.1 工具链与 iPhoneOS 9.3 SDK，可直接 `THEOS=... bash build_ipa.sh`。
- 脚本会清理旧 `.theos/` 中间文件并运行：
  `make package PACKAGE_FORMAT=ipa FINALPACKAGE=...`（`Makefile` 中 `TARGET = iphone:clang:9.3:7.0`、`ARCHS = armv7 arm64`）。

### GitHub Actions（推荐，无需本机配环境）

仓库已提供 `.github/workflows/ios-legacy-ipa.yml`：推送到 `ios-legacy/**` 或在 Actions 页面手动 **Run workflow**，Ubuntu runner 会自动安装 Theos 工具链、交叉编译、校验并上传 artifact **`MAKASOUNDER-ios-legacy-ipa`**（内含 `MAKASOUNDER-legacy-1.0.0.ipa`）。工具链与 SDK 会缓存，后续构建约 1–2 分钟。

### 工具链组成与 SDK 修补说明

`setup_toolchain.sh` 全部自动化、可重复执行：

1. **Theos**：`https://github.com/theos/theos.git`（含 submodules）。
2. **Clang 11.1.0 iOS 交叉工具链**：`L1ghtmann/llvm-project` 发布标签 `test-210562a` 的 `iOSToolchain-x86_64.tar.xz`。
3. **ldid**：`ProcursusTeam/ldid` `v2.1.5-procursus7` 的 `ldid_linux_x86_64`，安装为 `$THEOS/bin/ldid`。
4. **iPhoneOS 9.3 SDK**：`theos/sdks` 稀疏检出（`--filter=blob:none --sparse`，只下载 `iPhoneOS9.3.sdk`），然后修补：
   - 用 `mstg/iOS-full-sdk` 的 `iPhoneOS9.3.sdk/usr/lib/libSystem.tbd`（sha256 `ceb0f748…f781d3`）补为 `usr/lib/libSystem.B.tbd`，解决 `_memcmp` / `__Unwind_Resume` 等符号未定义；
   - `System.framework/System.tbd` 去掉 `liblaunch.dylib` 依赖；
   - 所有 `.tbd` 主 `archs:` 列表去掉 `i386, x86_64`，避免 ld 混入 iOS 模拟器 stub（`built for iOS Simulator` 警告）；
   - 删除 `PrivateFrameworks/JavaScriptCore.framework`（只有无头文件的 `.tbd` 存根，会遮蔽公有 `JavaScriptCore.framework` 导致 `JavaScriptCore/JavaScriptCore.h not found`）；
   - 移除工具链里缺少 `libplist` 的 `plistutil`（Theos 会跳过 plist 二进制化，XML `Info.plist` 同样有效）。

### 产物校验

对 `build/MAKASOUNDER-legacy-1.0.0.ipa` 解包检查：

```bash
unzip -l MAKASOUNDER-legacy-1.0.0.ipa
unzip -q MAKASOUNDER-legacy-1.0.0.ipa -d /tmp/ipa
file /tmp/ipa/Payload/MakasounderLegacy.app/MakasounderLegacy
#   Mach-O universal binary with 2 architectures: armv7 + arm64
otool -l /tmp/ipa/Payload/MakasounderLegacy.app/MakasounderLegacy | grep -A3 LC_VERSION_MIN_IPHONEOS
#   version 7.0, sdk 9.3（两个架构各一份）
ldid -h /tmp/ipa/Payload/MakasounderLegacy.app/MakasounderLegacy
```

当前仓库内已构建验证的产物：

- `ios-legacy/build/MAKASOUNDER-legacy-1.0.0.ipa`（约 1.1 MB，含 24 个尺寸图标、14 张启动图、`Info.plist`、armv7+arm64 可执行文件、`LC_CODE_SIGNATURE` 签名）：老设备/老系统使用。
- `ios-legacy/build/MAKASOUNDER-legacy-1.0.0-arm64.ipa`（约 827 KB，纯 arm64、`MinimumOSVersion 11.0`、移除 `UIRequiredDeviceCapabilities: [armv7]`、补齐 `DTPlatformName` 等字段并重新 ad-hoc 签名）：**现代 iPhone/iPad 重签安装时优先使用这个包**，可规避部分重签工具处理 universal binary 或旧能力字段时的“无法验证完整性”问题。

生成 arm64 变体：

```bash
cd ios-legacy
./build_arm64_ipa.sh   # 产物：build/MAKASOUNDER-legacy-1.0.0-arm64.ipa
```

---

## 1. 安装到设备

IPA 为 **ad-hoc 签名**（`ldid`），未越狱设备不能直接双击安装，请任选：

- **Sideloadly / AltStore / 爱思助手（电脑端）**：用 IPA + 自己的 Apple ID 重签安装（免费账号 7 天有效期，需在“设置 → 通用 → VPN与设备管理”信任开发者描述文件）。重签时可改 Bundle ID。
- **TrollStore**（仅支持的系统版本）：可尝试直接安装 ad-hoc 签名 IPA。
- **越狱设备**：用 Filza / AppSync / `appinst` 等安装，或解包 `Payload/MakasounderLegacy.app` 放到 `/Applications` 后 `ldid -S` 并 `uicache`。
- 有付费 Apple Developer 账号时，也可用 Xcode / Sideloadly 以你的证书签名后安装。

### 现代设备重签安装排查

如果系统提示 **“无法安装 MAKASOUNDER，因为无法验证其完整性”**：

1. **先删除主屏上已有的 MAKASOUNDER 图标**，再安装重签版。旧版若使用不同证书/不同 Bundle ID 签名，覆盖安装会被系统拒绝。
2. 现代设备（iOS 11+，A9 及以后）请优先选择 **`MAKASOUNDER-legacy-1.0.0-arm64.ipa`** 重签，不要用通用二架构包；该变体已移除旧 `armv7` 能力字段，并补齐 iPhoneOS 平台字段。
3. 安装后若提示“未受信任的开发者”，到 **设置 → 通用 → VPN与设备管理 → 对应开发者 App** 点“信任”；若系统安装了描述文件，也需在“描述文件”中信任。
4. 使用手机端爱思“IPA 工具箱”重签时，请点 **“下载 IPA”** 取得重签后的文件，再通过 Sideloadly/AltStore/电脑端爱思安装；部分工具箱的“安装”按钮会安装缓存中的原包，导致完整性校验失败。
5. 仍失败时优先用 **Sideloadly 或 AltStore** 重签安装（比手机端工具箱更稳定）；支持 TrollStore 的系统可直接尝试 TrollStore。

> 系统要求 iOS 7.0 及以上。iOS 7 设备（如 iPhone 4s 的 iOS 7.0–7.1.2、iPhone 5 的 iOS 7）使用本 `ios-legacy` 通用包；iOS 11+ 现代设备建议使用上面的 arm64 变体重签；iOS 12+ 设备也可以用 `ios/` 的 Swift 版。

---

## 2. 目录与源码

```
ios-legacy/
├─ Makefile                 Theos 工程（TARGET 9.3:7.0，ARCHS armv7 arm64，GO_EASY_ON_ME=1）
├─ control                  包名/版本/依赖（firmware >= 7.0）
├─ setup_toolchain.sh       Linux 工具链自动安装与 SDK 修补
├─ build_ipa.sh             一键交叉编译并产出通用 IPA
├─ build_arm64_ipa.sh       从通用 IPA 生成现代设备用的纯 arm64 重签包
├─ Resources/
│  ├─ Info.plist            Bundle 信息、iOS 8+ UILaunchImages、图标、文件共享、ATS、文档类型
│  ├─ Icon*.png             24 个旧设备图标（29/40/50/57/58/60/72/76/80/87/114/120/144/152/180/…）
│  └─ Default*.png          14 张启动图（3.5"/4"/4.7"/5.5"/iPad 横竖屏）
└─ App/
   ├─ main.m / MSAppDelegate.*    UIApplicationMain、主窗口、冷启动/运行中文件关联
   ├─ MSMainViewController.*      主界面：播放面板 + 7 个功能页（播放列表/歌词/曲库/搜索/上传/插件/设置）
   ├─ MSLyricMakerViewController.* 两遍式歌词制作器
   ├─ MSFloatingBall.*            应用内悬浮歌词球（缩小按钮、贴边缩成半透明圆球、长按菜单）
   ├─ MSPlayerEngine.*            播放引擎：AVPlayer/AVAudioPlayer、回退链、后台会话、远程控制、在线流/下载
   ├─ MSOnlineService.*           在线协议客户端（/api/*，同步封装 NSURLSession）
   ├─ MSTagReader.*               轻量标签解析（ID3v2.2/2.3/2.4、ID3v1、APEv2、FLAC、Ogg/Opus、MP4、WAV、MP3 时长）
   ├─ MSLyrics.*                  LRC 解析器与歌词回退链
   ├─ MSPlaybackLogic.*           4 种播放模式（含 32 位 LCG 伪随机智能洗牌）、3 种排序、手动上/下一首
   ├─ MSPluginManager.*           JavaScriptCore 插件宿主（MSPluginHost 通过 JSExport 暴露宿主 API）
   ├─ MSModels.* / MSSettings.*   数据模型与 NSUserDefaults 设置/列表持久化
   ├─ MSUtilities.*              编码/文本/路径/时间/文件工具
   └─ MSUI.*                      跨系统弹窗封装（iOS 8+ UIAlertController / iOS 7 UIAlertView+UIActionSheet）
```

### 构建期检查

- 所有 Objective-C 源文件均通过 Clang 11.1.0 以 `-target armv7-apple-ios7.0` 与 `-target arm64-apple-ios7.0` 双架构编译、链接。
- 链接框架仅系统框架：`UIKit Foundation CoreGraphics QuartzCore AVFoundation MediaPlayer CoreMedia AudioToolbox JavaScriptCore ImageIO`。
- 已修正的兼容/编译问题：`UIBarButtonSystemItemClose`（iOS 13+）改为文字按钮；`UIApplicationOpenURLOptionsKey`（SDK 9.3 无）改为 `NSDictionary *`；`_pages[i].hidden` 旧 SDK 无轻量泛型改为显式 `(UIView *)` 转型；`JavaScriptCore` 头文件被私有框架存根遮蔽；补齐 `playNextAuto` 实现等。
- 说明：本工程在 Linux 沙盒内交叉编译并完成 Mach-O / 签名 / Info.plist 静态校验，**未能在真实 iOS 7 设备上运行验证**（沙盒无 iOS 设备/模拟器）。如真机遇到系统 API 行为差异，可提供控制台日志继续修正。

---

## 3. 兼容性设计（iOS 7 → 现代 iOS）

| 能力 | iOS 7 | iOS 8 | iOS 9+ | iOS 11+ |
| --- | --- | --- | --- | --- |
| 弹窗 / 菜单 | `UIAlertView`、`UIActionSheet`（显示前设代理并全局持有） | `UIAlertController`（iPad 自动设置 popover 锚点，避免崩溃） | 同左 | 同左 |
| 文件选择导入 | 不支持 `UIDocumentPicker`：通过 iTunes 文件共享 / 文件工具放入 `Documents/Music` 后“扫描目录” | `UIDocumentPickerViewController` import 模式（`documentPicker:didPickDocumentAtURL:`） | 同左 | 新增 `documentPicker:didPickDocumentsAtURLs:` 回调并处理 security-scoped URL |
| 锁屏 / 耳机控制 | `remoteControlReceivedWithEvent:`（`UIResponder` 事件） | 同左 | `MPRemoteCommandCenter` 注册 play/pause/toggle/next/prev；两套并存 | 同左 |
| 正在播放信息 | `MPNowPlayingInfoCenter` | 同左 | 同左 | 同左 |
| 启动图 | `Default*.png` | `UILaunchImages` + `Default*.png` | 同左 | 同左 |
| 明文 HTTP 服务器 | 系统默认允许 | 系统默认允许 | `NSAppTransportSecurity.NSAllowsArbitraryLoads = YES` | 同左 |
| 文件共享 | `UIFileSharingEnabled` / `Application supports iTunes file sharing` | 同左 | 同左 | “文件”App 可访问 `Documents` |

- **运行期判断**：`UIAlertController` / `UIDocumentPickerViewController` / `MPRemoteCommandCenter` / `edgesForExtendedLayout` / `startAccessingSecurityScopedResource` 等均用 `NSClassFromString` 或 `respondsToSelector:` 判断，不依赖弱链接。
- **后台播放**：`Info.plist` 声明 `UIBackgroundModes: audio`，`MSPlayerEngine` 初始化时设置 `AVAudioSessionCategoryPlayback`；来电/耳机拔出（`AVAudioSessionRouteChangeReasonOldDeviceUnavailable`）自动暂停，中断结束后按系统建议恢复。
- **布局**：`MSMainViewController` 不用 Storyboard/Auto Layout 约束，`viewDidLayoutSubviews` 中按屏幕宽高重排，兼容 3.5"（320×480）、4"（320×568）、4.7"、5.5"、iPad 与横屏；`topInset` 根据状态栏高度预留 20pt。

### 功能设计与 Android 版对照

- **播放回退链**：`AVPlayer`（KVO 监听 `status`）失败 → `MSTagReader makeCleanMp3From:to:` 生成去 ID3 临时副本重试一次 → `AVAudioPlayer` 回退 → 仍失败弹“播放错误”。遵循“系统解码器优先 + 清理标签副本”的设计。
- **元数据与歌词**：同 `MSTagReader` 解析标题/歌手/专辑/年份/流派/内嵌封面/USLT/SYLT，歌词回退链为 **内嵌同步 → 同名 `.lrc` → 标题 `.lrc` → 内嵌纯文本**；同步源显示为“内嵌同步歌词 / 同名 LRC / 标题 LRC / 内嵌歌词 · 未打轴”，在线歌词/版本显示“在线歌词 · …”。
- **播放模式**：顺序、单曲循环、随机、伪随机 iPod 智能洗牌（32 位 LCG `state*1664525+1013904223`，最近历史去重置顶 30，未见 +100000、最近 -recency×1000、`+0..999` 扰动），与 Java/Swift 版使用同一算法与常量；手动上/下一首始终按列表顺序。
- **排序**：自定义 / 字典序（按标题、歌手不区分大小写）/ 随机（Fisher–Yates）。
- **歌词制作器**：从当前歌词行初始化；“添加行”支持一次粘贴多行拆分；“第二遍”选中首个未打轴行并从当前位置播放；“打轴”记录当前毫秒并跳到下一个未打轴行；“撤销”最多 80 步；点击已打轴行试听；保存时如有未打轴行会二次确认，先写音频同目录 `<音频名>.lrc`，再写 `Documents/Lyrics/<音频名>.lrc`，随后刷新当前歌词。
- **悬浮歌词球（应用内）**：iOS 不允许普通应用跨 App 绘制系统悬浮窗，因此悬浮球覆盖在应用窗口上（`keyWindow`）。与 Android 版同样的交互：
  - 展开窗右上角有 26×26 半透明圆形「−」缩小按钮，点击后 240ms ease-out 贴边缩为 **64pt 圆形半透明封面球**（封面约 70% 不透明，无封面时为半透明灰圆 + ♪，外圈白色细环）；
  - 拖拽时左右两半屏任意一侧靠边（窗口距边 ≤28pt 或手指松手点距边 ≤48pt）即自动缩略；上下边缘同样支持，左右优先；拖离边缘则展开；
  - 圆球点击临时展开 4.5 秒，超时后仅在仍贴边时自动缩回，已拖离则保持展开；展开后点击空白处不再缩回；
  - 长按菜单：返回主界面 / 展开或收为小窗 / 重置位置 / 隐藏悬浮窗；位置与缩略状态持久化到 `NSUserDefaults`。
- **在线功能**：与 Android 版及 `docs/SERVER.md` 协议一致——`/api/ping`、`/api/login`、`/api/register`、`/api/search`（曲库即空关键词 `?q=`）、`/api/download/{id}`、`/api/stream/{id}`、`/api/lyrics/{id}`、`/api/lyrics/{id}/versions`、`/api/lyrics/{id}/v/{vid}`、`/api/artwork/{id}`、`/api/lyrics/upload`、`/api/lyrics/like`、`/api/upload`（`X-Filename` + `Authorization: Bearer`）。曲库/搜索结果支持流式播放、下载并加入列表；在线歌词支持查看版本（赞多优先、同赞取最早）、使用版本、点赞、上传歌词。
- **设置持久化**：`NSUserDefaults` 键名与 Android/Swift 版相同（`volume` 默认 80、`snap`、`peek`、`double_click_float`、`has_float_pos`、`float_x`、`float_y`、`float_compact`、`last_dir`、`server_url`、`server_token`、`server_user`、`play_mode`、`sort_mode`）；播放列表写 `Documents/playlist.json`。
- **插件**：`Documents/plugins/*.js`，JavaScriptCore `JSContext` 执行，可选 `pluginName` / `init()` / `onButton(index)` / `shutdown()`，宿主 API 与 `ios/README.md` 第 4 节一致（`playPause/next/prev/playIndex/seek/status/playlistCount/trackTitle/trackArtist/currentIndex/addButton`）；加载前弹出安全警告，同进程同权限运行。

---

## 4. 使用方式

1. **导入音乐**：
   - iOS 8+：启动后“播放列表”→“添加音乐”（文档选择器选音频，自动复制到 `Documents/Music`）；上传页“选择音乐文件”同样使用文档选择器。
   - 所有系统：通过 iTunes 文件共享（Finder / iTunes → MAKASOUNDER → 文件）或用“文件”App（iOS 11+）把音乐放到 **我的 iPhone → MAKASOUNDER → Music**，然后点“扫描目录”；同名同名 `.lrc` 放在音频旁边即可自动匹配。
   - 其他 App “用 MAKASOUNDER 打开”音频文件：通过 `CFBundleDocumentTypes` 注册，启动/前台时由 `MSAppDelegate` 复制到 `Music` 并加入列表播放；冷启动通过 `UIApplicationLaunchOptionsURLKey` 处理。
2. **在线功能**：设置页填写服务器地址（如 `http://192.168.1.10:18080`），点“测试连接”，再“注册 / 登录”。请只在可信局域网使用测试服务端（不安全，仅测试；详见 `docs/SERVER.md`）。
3. **插件**：把 `.js` 插件放入 **我的 iPhone → MAKASOUNDER → plugins**（`Documents/plugins`），在“插件”页“刷新”→“加载全部插件”，确认风险提示；插件注册的按钮会出现在底部横向滚动栏。
4. **后台/锁屏**：退到后台或锁屏后音频继续播放（系统音频会话 + 后台模式）；iOS 9+ 在控制中心/锁屏显示“正在播放”并可切歌，iOS 7/8 通过 `remoteControlReceivedWithEvent:` 响应耳机线控与锁屏控制。

---

## 5. 已知限制与差异

1. **悬浮球仅应用内**：iOS 系统不允许第三方 App 在其他 App 之上绘制常驻悬浮窗；离开 MAKASOUNDER 后请用锁屏/控制中心的“正在播放”。（Android 版仍是系统级悬浮窗。）
2. **音频格式取决于系统解码器**：MP3、AAC/M4A、WAV、AIFF、CAF 在所有目标系统可播；**FLAC 系统播放支持从 iOS 11 开始**（iOS 7–10 上 AVPlayer/AVAudioPlayer 可能无法解码 FLAC，但标签/歌词仍可解析）；Ogg Vorbis / Opus / APE / WavPack 系统不支持播放（仍可解析标签与内嵌歌词）。应用不打包任何第三方解码库。
3. **插件不是原生 dylib**：iOS 禁止运行时加载任意原生动态库，插件使用系统 JavaScriptCore 的 JS 脚本（与 Swift 版一致）。
4. **文件选择器最低 iOS 8**：iOS 7 仅支持“扫描目录 / 文件共享 / 用 MAKASOUNDER 打开”；这是系统 API 限制。
5. **构建 SDK 为 9.3**：为了生成兼容 armv7 + iOS 7.0 的二进制，使用 iPhoneOS 9.3 SDK 与 Clang 11.1.0；`MPRemoteCommandCenter`、`UIDocumentPicker` 等较新 API 通过运行时判断或方法派发调用，未使用需要更新 SDK 的符号。
6. **未在真机运行验证**：本沙盒无 iOS 设备/模拟器，已做交叉编译、双架构链接、Mach-O 版本命令、ad-hoc 签名与 Info.plist 静态校验；真机上的系统行为问题需结合设备日志排查。
7. **DEMO 服务端与批量导入**：同根 README——演示服务端仅为不安全测试实现；超过 200 首的批量导入不弹确认（与 Android 版一致）。
8. **许可证与免责声明**：采用 WTFPL v2（`LICENSE` / `DISCLAIMER.md` / `docs/LICENSING.md`）；应用不包含任何音乐内容，在线功能只连接用户配置的服务器；插件与主程序同权限，加载前务必确认来源可信。
