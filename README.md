# MAKASOUNDER Mobile（Android / iOS 原生音乐播放器）

MAKASOUNDER 是一个**独立的手机端音乐播放器开源项目**，包含 **Android 原生版**、**iOS 现代 Swift 版** 与 **iOS 旧设备 Objective-C 版**：

- **Android**：原生 Java（`minSdkVersion 8` / **Android 2.2** 起，`targetSdkVersion 34`），无 Gradle、无 AndroidX、无第三方库，单个 APK 约 **342 KB**。
- **iOS 现代版（`ios/`）**：原生 Swift / UIKit（`IPHONEOS_DEPLOYMENT_TARGET = 12.0` 起，覆盖 iPhone 5s 及以后 64 位设备），仅使用系统框架（AVFoundation、MediaPlayer、JavaScriptCore），无任何第三方依赖，用 Xcode / GitHub Actions(macOS) 构建。
- **iOS 旧设备版（`ios-legacy/`）**：原生 **Objective-C / UIKit + Theos** 交叉编译（**最低 iOS 7.0**，**armv7 + arm64** 通用二进制），覆盖 iPhone 4s / 5 / 5c / 5s 及以后的老设备，在 Linux 上即可直接构建 IPA。

设计理念：**原生控件、无 Electron / 无 WebView、轻量、离线优先、只连接用户自行配置的服务器**。采用 **WTFPL v2** 开源（见 [`LICENSE`](LICENSE)），许可边界与免责见 [`docs/LICENSING.md`](docs/LICENSING.md) 与 [`DISCLAIMER.md`](DISCLAIMER.md)。

本软件及Readme文档由Hunyuan AI Flash和我这个测试者呈现

---

## 目录结构

```
makasounder-mobile/
├─ LICENSE                 WTFPL v2 许可证
├─ DISCLAIMER.md           免责声明
├─ docs/
│  ├─ LICENSING.md         许可边界：哪里可以、哪里不可以；第三方组件说明
│  └─ SERVER.md            在线服务 HTTP 协议与 DEMO 服务端安全提示
├─ android/
│  ├─ build.sh             无 Gradle 构建脚本：aapt2 → javac → d8 → zipalign → apksigner
│  ├─ app/src/main/java/com/makasounder/mobile/
│  │  ├─ core/             纯 Java 核心：标签解析、LRC 解析、歌词回退、在线协议、播放模式/排序
│  │  ├─ app/              Activity、播放引擎、前台服务、悬浮球、歌词制作器、设置、插件管理器
│  │  └─ plugin/           插件 ABI：MakaPlugin / MakaHost / MakaPluginInfo
│  ├─ app/build/outputs/apk/MAKASOUNDER-mobile-1.0.0.apk   已构建并签名的安装包
│  ├─ plugins/README.md    Android 插件开发说明
│  └─ test/                桌面 JVM 自测（CoreSelfTest 46 项 / OnlineSelfTest 20 项）
├─ .github/workflows/
│  ├─ ios-ipa.yml          GitHub Actions（macOS runner）构建 Swift 版 IPA（iOS 12+）
│  └─ ios-legacy-ipa.yml   GitHub Actions（Ubuntu runner）构建旧设备版 IPA（iOS 7+，armv7+arm64）
├─ ios/                    现代 Swift 版（Xcode 工程，iOS 12+）
│  ├─ README.md            iOS 构建与说明
│  ├─ build_ipa.sh         macOS 本机构建 IPA 脚本（无需账号的 ad-hoc 版 / 带开发者证书版）
│  ├─ MakasounderMobile.xcodeproj/   可直接用 Xcode 打开的工程（含共享 scheme）
│  └─ MakasounderMobile/   Swift 源码、Info.plist、LaunchScreen、Assets.xcassets
└─ ios-legacy/             旧设备 Objective-C 版（Theos 工程，iOS 7.0+，armv7+arm64）
   ├─ README.md            旧设备版兼容设计、构建、安装与限制
   ├─ Makefile / control   Theos 工程配置（TARGET 9.3:7.0，ARCHS armv7 arm64）
   ├─ setup_toolchain.sh   Linux 自动安装 Theos + Clang 11.1.0 + ldid + iPhoneOS 9.3 SDK 并修补
   ├─ build_ipa.sh         一键构建 build/MAKASOUNDER-legacy-1.0.0.ipa
   ├─ App/                 Objective-C 源码（AppDelegate、主界面、歌词制作器、播放引擎、标签解析、悬浮球、插件等）
   └─ Resources/           Info.plist、旧设备图标、启动图
```

---

## 功能特性（三端对照）

| 功能 | Android 版 | iOS 现代版（Swift 12+） | iOS 旧设备版（ObjC 7+） |
| --- | --- | --- | --- |
| 原生控件界面（无 Electron/WebView） | ✅ 原生 View/ListView/SeekBar | ✅ 原生 UIKit | ✅ 原生 UIKit（手写布局，无 Storyboard） |
| 播放回退链 | ✅ MediaPlayer → 清理 ID3 标签临时副本 → 重试 | ✅ AVPlayer → 清理标签临时副本 → AVAudioPlayer | ✅ 同一回退链（`MSPlayerEngine`） |
| 内置轻量元数据解析（不依赖 TagLib） | ✅ ID3v2.2/2.3/2.4（APIC/PIC/USLT/SYLT/ID3v1）、FLAC、Ogg/Opus、MP4/M4A、WAV、APEv2 | ✅ 同名 Swift 实现（TagReader.swift） | ✅ 同名 Objective-C 实现（MSTagReader） |
| 歌词回退链：内嵌同步 → 同名 `.lrc` → 标题 `.lrc` → 内嵌纯文本 | ✅ | ✅ | ✅ |
| 4 种播放模式：顺序 / 单曲 / 随机 / 伪随机智能洗牌 | ✅ 32 位 LCG 与最近历史权重算法 | ✅ 同一算法 | ✅ 同一算法（`MSPlaybackLogic`） |
| 3 种排序：自定义 / 字典序 / 随机 | ✅ | ✅ | ✅ |
| 手动上/下一首始终按列表顺序 | ✅ | ✅ | ✅ |
| 原生歌词制作器（两遍式、打轴、撤销、删除、双击试听、保存 LRC） | ✅ LyricMakerActivity | ✅ LyricMakerViewController | ✅ MSLyricMakerViewController |
| 悬浮歌词球：贴边 240ms 缓动收成圆形封面球、临时展开、菜单 | ✅ 系统级悬浮窗（SYSTEM_ALERT_WINDOW；圆形缩小按钮 + 左右靠边即缩成半透明圆球 + 通知栏解锁/收起） | ⚠️ 应用内悬浮球 + 锁屏/控制中心“正在播放” | ⚠️ 应用内悬浮球（缩小按钮 + 贴边缩成半透明圆球 + 长按菜单）+ 锁屏/正在播放 |
| 启动自动扫描目录、添加文件/文件夹（超 200 首提醒见说明） | ✅ 扫描应用 Music 目录 + 文件选择器/文件夹选择器（SAF） | ✅ Documents/Music 自动扫描 + 文件选择器 + iOS 14+ 文件夹导入 | ✅ Documents/Music 自动扫描 + 文档选择器 + 从系统共享接收文件夹/ZIP |
| 文件关联 / “用播放器打开” | ✅ ACTION_VIEW / ACTION_SEND | ✅ CFBundleDocumentTypes / “用 MAKASOUNDER 打开” | ✅ CFBundleDocumentTypes / “用 MAKASOUNDER 打开”（含冷启动） |
| 耳机/媒体键控制 | ✅ MediaButtonReceiver + MediaSession / MediaStyle 通知（系统媒体控制中心、锁屏媒体卡片、耳机/蓝牙键；API 21+，2.x 上仅保留媒体键） | ✅ MPRemoteCommandCenter + 锁屏控制 | ✅ MPRemoteCommandCenter（iOS 9+）+ `remoteControlReceivedWithEvent:`（iOS 7/8） |
| 设置持久化 | ✅ SharedPreferences | ✅ UserDefaults | ✅ NSUserDefaults |
| 插件系统（第三方代码同进程同权限，加载前警告） | ✅ jar + classes.dex，`DexClassLoader` | ✅ JavaScriptCore 脚本插件 | ✅ JavaScriptCore 脚本插件（`MSPluginManager`） |
| 在线曲库（每页 100 首）、搜索、流式播放、下载并加入列表 | ✅ | ✅ | ✅ |
| 上传音乐提交审核 | ✅ | ✅ | ✅ |
| 在线歌词版本（赞多优先、同赞取最早）、使用版本、点赞、上传歌词 | ✅ | ✅ | ✅ |
| 仅连接用户自行配置的服务器 | ✅ | ✅ | ✅ |

> 三端/各版本的播放模式、排序、最近历史、LRC 解析、歌词回退链和在线协议采用一致实现，并通过桌面 JVM 测试验证（Android 侧 66 项断言全过）。

---

## Android 版

### 安装包

构建产物：`android/app/build/outputs/apk/MAKASOUNDER-mobile-1.0.0.apk`

- 包名：`com.makasounder.mobile`，版本 `1.0.0 (1)`
- 兼容：`minSdkVersion 8`（**Android 2.2 Froyo** 及以上）至 Android 14（targetSdk 34）。为兼容 2.x，采用官方 compat 隔离模式：所有高版本 API 通过 `compat/` 包的反射/独立类访问，主类不静态引用任何 API 8 不存在的系统类。
- 权限：`INTERNET`、旧系统 `READ_EXTERNAL_STORAGE (≤32)`、`READ_MEDIA_AUDIO (33+)`、`FOREGROUND_SERVICE`、`POST_NOTIFICATIONS (33+)`、`SYSTEM_ALERT_WINDOW`（仅悬浮球使用，可在设置中拒绝）。
- 签名：`./build.sh` 自动生成测试用 debug keystore 并签名（v1 + v2 + v3 验证通过）。正式分发请通过环境变量 `KEYSTORE` 指定你自己的 keystore。

### 构建

依赖：JDK 8+、Android SDK `platforms;android-34` 与 `build-tools;34.0.0`，`zip`、`keytool`。

```bash
cd android
ANDROID_HOME=/path/to/android-sdk ./build.sh
```

脚本不使用 Gradle：`aapt2 compile/link` → `javac -source 8 -target 8` → `d8 --min-api 8` → 打包 `classes.dex` → `zipalign` → `apksigner`。

### 兼容性设计（新老系统）

- 主界面不依赖 AndroidX / Material；ListView、SeekBar、TextView 等均为系统原生控件。
- 通知：API 26+ 使用通知渠道，API 11–25 使用 `Notification.Builder`，API 8–10 使用最基础的通知（标题/内容/点击，无 action 按钮——系统通知栏本身不支持）。全部通过 `compat/Notify.java` 反射构建。
- **Android 2.x 兼容架构**：Dalvik 在 2.x 是【类加载时】验证整个类，只要方法体里出现 API 8 不存在的类（哪怕被 `SDK_INT` 分支保护），加载即 `VerifyError`。因此：
  - 所有高版本类/常量（`MediaSession`、`Notification.Builder`、`DocumentsContract`、`ClipData`、`ValueAnimator`、`Settings.canDrawOverlays` 等）都集中在 `compat/` 包，用反射或字面量常量间接访问；
  - 媒体会话隔离在 `compat/MediaCenter.java`（API 21+ 才反射创建，低版本全部空操作）；
  - 悬浮球贴边动画从 `ValueAnimator` 改为 `compat/Anim.java` 的 Handler 插值（API 1 可用），2.x 上动画同样生效；
  - 运行时权限、`apply()`、`setAllCaps` 等均降级为 API 8 可用的等价实现。
- 系统媒体控制：API 21+ 注册 `MediaSession`（播放/暂停/上一首/下一首/停止/拖动进度，同步标题、歌手、专辑、时长、封面与实时状态），通知使用 `MediaStyle` 绑定会话 token，并向系统提供 MediaSession 回调与 `setSessionActivity`。因此在 Android 11+ 的**快捷设置媒体卡片 / 系统媒体控制中心**、锁屏媒体控件、耳机与蓝牙媒体键中都能看到并直接操作本应用；点击媒体卡片可回到主界面。播放停止后会话自动失活，卡片从控制中心移除。
- 存储：Android 13+ 使用 `READ_MEDIA_AUDIO` 与 MediaStore 扫描；更早系统用 `READ_EXTERNAL_STORAGE` 扫描；应用专属 `Android/data/com.makasounder.mobile/files/Music` 与 `plugins` 无需权限即可扫描。
- 悬浮窗：API 26+ 使用 `TYPE_APPLICATION_OVERLAY`，旧系统使用 `TYPE_PHONE`；无权限时提示前往系统设置授权。
  - 展开窗右上角有半透明圆形「−」缩小按钮，点击立即贴边缩成**半透明圆形封面球**（约 70% 不透明度 + 白色细环）。
  - 拖拽窗口时**左右两半屏任意一侧**靠边即自动缩略：窗口距边缘 ≤28dp 或手指拖到屏幕左右 48dp 边缘区内松手即可；上下边缘同样支持。
  - 通知栏播放通知新增第 4 个操作按钮：圆球状态显示「解锁悬浮球」，点击展开完整悬浮窗并保持展开；展开状态显示「缩为悬浮球」；悬浮窗隐藏时显示「显示悬浮窗」。
  - 圆球点击可临时展开 4.5 秒后自动缩回；展开后点击空白处不再误触缩回（用缩小按钮、长按菜单或通知栏收起）。
- 插件：`DexClassLoader` 自 Android 1.6 起可用（API 8 支持）；加载前复制到内部目录并设为只读以满足 Android 14 要求。
- 文件选择：API 19+ 用 SAF `ACTION_OPEN_DOCUMENT`，API 21+ 支持文件夹树；2.x/4.x 用 `ACTION_GET_CONTENT` 或“扫描设备”走 MediaStore。
- 媒体控制中心（MediaSession/MediaStyle）：仅 API 21+；2.x–4.4 上该能力不可用，但播放、歌词、在线、悬浮球、插件等核心功能完整。

### 使用提示

- 把音乐放入 `Android/data/com.makasounder.mobile/files/Music`，或通过“添加音乐 / 添加文件夹 / 扫描”导入。
- 在线功能：在“设置”页填写服务器地址（如 `http://192.168.1.10:18080`），可测试连接、注册、登录。
- 插件：把按 `android/plugins/README.md` 构建的 `.jar` 放入 `Android/data/com.makasounder.mobile/files/plugins`，在“插件”页加载（会先弹出安全警告）。
- 超过 200 首的批量导入直接加入并继续播放（避免大列表弹窗阻塞）。

### 自测

`android/test/` 提供两个桌面 JVM 测试，不依赖 Android 设备：

- `CoreSelfTest`：元数据解析、LRC 解析与偏移、歌词回退链、播放模式/伪随机、排序、JSON/URL/Base64/GBK 解码等，46 通过 / 0 失败。
- **Android 2.x 兼容性验证**：全部源码用 `android:2.2.1`（API 8）stub jar 编译通过（0 错误）；扫描生产 dex 确认高版本类**全部只以反射字符串出现、无任何静态类型引用**；APK `sdkVersion:'8'`，v1/v2/v3 签名验证通过。沙盒无 2.x 真机，未做真机运行验证。
- `OnlineSelfTest`：连接测试服务端实测全部在线接口（联调脚本见 `docs/SERVER.md`），20 通过 / 0 失败。

---

## iOS 版（两条路线）

| | 现代 Swift 版（`ios/`） | 旧设备 Objective-C 版（`ios-legacy/`） |
| --- | --- | --- |
| 最低系统 | iOS 12.0 | **iOS 7.0** |
| 架构 | arm64（+ 模拟器） | **armv7 + arm64** 通用二进制 |
| 语言 / 工程 | Swift 5 + UIKit，Xcode 工程 `MakasounderMobile.xcodeproj` | Objective-C + UIKit，Theos 工程 `Makefile` |
| 构建环境 | macOS + Xcode，或 GitHub Actions `macos-15` | **任意 Linux** + Theos + Clang 11.1.0（无需 Mac），或 GitHub Actions `ubuntu-22.04` |
| 工作流 / artifact | `.github/workflows/ios-ipa.yml` → `MakasounderMobile-ipa` | `.github/workflows/ios-legacy-ipa.yml` → `MAKASOUNDER-ios-legacy-ipa` |
| 产物 | `ios/build/MakasounderMobile-1.0.0.ipa` | `ios-legacy/build/MAKASOUNDER-legacy-1.0.0.ipa`（已在本仓库沙盒构建并校验） |
| 说明文档 | [ios/README.md](ios/README.md) | [ios-legacy/README.md](ios-legacy/README.md) |

### 旧设备版（iOS 7.0+，`ios-legacy/`）

详见 [ios-legacy/README.md](ios-legacy/README.md)。

- 为兼容更老的设备（iPhone 4s / 5 / 5c / 5s 等 armv7/arm64、iOS 7.0 起），采用 **Objective-C + UIKit + Theos**；iPhoneOS 9.3 SDK + Clang 11.1.0 交叉编译，`LC_VERSION_MIN_IPHONEOS 7.0`。
- 已在 Linux 沙盒内完成：工具链准备（`setup_toolchain.sh`）→ 双架构编译链接 → `ldid` ad-hoc 签名 → 打 IPA（`build_ipa.sh`），产物 `ios-legacy/build/MAKASOUNDER-legacy-1.0.0.ipa`（约 1.1 MB，armv7+arm64、全部旧尺寸图标/启动图、`Info.plist`、`LC_CODE_SIGNATURE`）。
- 兼容处理：iOS 7 用 `UIAlertView`/`UIActionSheet`（iOS 8+ 切 `UIAlertController`，iPad 自动设 popover 锚点）；文件选择 iOS 8+ `UIDocumentPicker`（iOS 7 用文件共享 + 扫描），iOS 11+ 新版回调；锁屏控制在 iOS 9+ 用 `MPRemoteCommandCenter`、iOS 7/8 用 `remoteControlReceivedWithEvent:`；所有新 API 均运行时判断。
- **文件夹导入**：除逐个导入外，支持从系统共享接收整个文件夹或 ZIP 压缩包，递归提取音频与同名 `.lrc` 到 `Documents/Music/<名称>/`，保留子目录结构，自动加入播放列表（详见 `ios-legacy/README.md`）。
- **构建（Linux，无需 Mac）**：
  ```bash
  cd ios-legacy
  THEOS=/opt/theos bash setup_toolchain.sh   # 首次：安装 Theos/Clang 11.1.0/ldid/iPhoneOS 9.3 SDK 并修补
  THEOS=/opt/theos bash build_ipa.sh         # 产物：ios-legacy/build/MAKASOUNDER-legacy-1.0.0.ipa
  ```
  或推送到 GitHub 后运行 `.github/workflows/ios-legacy-ipa.yml`（Ubuntu runner）。
- **安装**：IPA 为 ad-hoc 签名，用 Sideloadly / AltStore / 爱思助手以 Apple ID 重签安装（免费账号 7 天）；TrollStore 支持的系统可直接尝试；越狱设备可解包到 `/Applications` 后 `ldid -S` 并 `uicache`。
- **已知限制**：悬浮球仅应用内（iOS 禁止跨应用悬浮窗）；FLAC 系统解码从 iOS 11 起（更老系统仍可解析标签/歌词）；Ogg/Opus/APE 不可播放；插件为 JavaScriptCore 脚本；未在真实 iOS 7 设备上运行验证（沙盒无设备，已做交叉编译与 Mach-O/签名/Info.plist 静态校验）。

### 现代版（iOS 12+，`ios/`）

详见 [ios/README.md](ios/README.md)。

- 部署目标 iOS 12.0（iPhone 5s 起的 64 位设备）。工程已设置 `ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES = YES`。
- 特点：AVPlayer 播放 + 清理标签重试 + AVAudioPlayer 回退；后台音频（`UIBackgroundModes: audio`）；锁屏/控制中心 Now Playing；应用内悬浮歌词球；JavaScriptCore 插件；在线协议与 Android 完全一致。
- **如何得到 IPA**（Apple 的 iOS SDK / 签名工具随 Xcode 在 macOS 上提供，本 Linux 沙盒无法直接运行 Xcode）：
  1. **GitHub Actions（无需 Mac）**：推送到 GitHub 后，`.github/workflows/ios-ipa.yml` 会在 `macos-15` runner 上编译并上传 `MakasounderMobile-ipa`（内含 `MakasounderMobile-1.0.0.ipa`）；也可手动 Run workflow。IPA 为 ad-hoc 签名，用 Sideloadly / AltStore 重签安装，TrollStore 支持的系统可尝试直接安装。
  2. **自己的 Mac**：安装 Xcode 后运行 `bash ios/build_ipa.sh`，产物 `ios/build/MakasounderMobile-1.0.0.ipa`；有开发者账号时可 `DEVELOPMENT_TEAM=XXXXXXXXXX EXPORT_METHOD=development bash ios/build_ipa.sh` 导出证书签名版本（TestFlight 用 `app-store-connect`）。
  3. **直接连 Mac 调试**：用 Xcode 打开 `ios/MakasounderMobile.xcodeproj`，在 Signing & Capabilities 选择 Team 后运行（⌘R）。
- 说明：本 Linux 沙盒没有 Xcode，未运行 Xcode 实际构建 Swift 版 IPA；已用 Linux 版 Swift 5.10 对所有 Swift 文件完成**语法解析**，对不依赖 UIKit 的核心文件（Utilities / Models / Lyrics / PlaybackLogic / Settings / OnlineService / TagReader，约 3000 行）完成**类型检查**。若 Actions 首次编译出现个别 UIKit/AVFoundation 签名差异，把日志发来即可继续修正。若你的设备较老（iOS 7–11.4），请优先使用上面的 `ios-legacy` Objective-C 版。

---

## 已知限制

1. **iOS 无系统级悬浮窗**：Apple 不允许普通应用在其他 App 上绘制常驻悬浮窗，因此 iOS 悬浮球（Swift 版与 Objective-C 旧设备版）只在 MAKASOUNDER 窗口内显示，同样具备 240ms 缓动贴边缩成半透明圆球、缩小按钮、点击临时展开、长按菜单；跨应用控制由锁屏/控制中心的“正在播放”替代。Android 版保持系统悬浮窗。
2. **iOS 插件不是原生动态库**：iOS 禁止运行时加载任意原生动态库，插件改为 `Documents/plugins/*.js`（JavaScriptCore，API 见 `ios/README.md` / `ios-legacy/README.md`），同样加载前警告、同权限运行。
3. **音频格式**：不打包第三方解码库，播放使用系统解码器（Android MediaPlayer / iOS AVFoundation），因此可播放格式取决于系统（MP3、M4A/AAC、WAV、AIFF、CAF；iOS 11+ 支持 FLAC，iOS 7–10 旧设备上 FLAC 可能无法解码；Ogg/Opus/APE 不可播放）。元数据与歌词解析器仍支持 FLAC、Ogg/Opus、MP4、WAV、APEv2，不依赖系统标签支持。
4. **服务端**：`docs/SERVER.md` 描述的演示服务端仅供测试，存在明文密码/Token 等安全缺陷，请仅在可信局域网测试，不要使用重要密码，不要暴露公网。详见 `docs/SERVER.md` 与 `DISCLAIMER.md`。
5. **歌词保存位置**：优先写音频同目录同名 `.lrc`（应用可写目录内），同时写应用歌词目录（Android `files/lyrics`，iOS `Documents/Lyrics`），保证重启后仍能命中歌词回退链。
6. **批量导入确认**：超过 200 首时直接加入播放列表（避免大列表弹窗阻塞）。
7. **iOS 旧设备版文件选择**：`UIDocumentPickerViewController` 仅 iOS 8+；iOS 7 请通过 iTunes 文件共享 / 文件工具把音乐放进 `Documents/Music` 后点“扫描目录”，或从其他 App “用 MAKASOUNDER 打开”。
8. **真机验证**：本 Linux 沙盒无 Android/iOS 真机。Android 已完成 API 8 全量编译、dex 静态引用扫描、桌面 JVM 自测（46+20 项）、包签名与结构校验；iOS 旧设备版完成双架构交叉编译、链接、签名与 IPA 静态校验。真机特定机型/系统行为需结合日志进一步确认。
9. **Android 2.x 功能降级**：2.2/2.3 上系统媒体控制中心不可用、通知无操作按钮、SAF 文件夹树不可用（改用扫描）；这三项是高版本系统能力，核心播放/歌词/在线/悬浮球/插件均保留。

---

## 发行产物（`releases/`）

仓库 `releases/` 目录附带已构建并校验的安装包，按设备代际分为两个 iOS 版本与一个 Android 版本：

| 文件 | 适用设备 | 说明 |
| --- | --- | --- |
| `MAKASOUNDER-legacy-1.0.2-ios7.ipa` | **旧设备兼容版**（iOS 7.0+，armv7 + arm64） | iPhone 4s / 5 / 5c / 5s 等老设备；支持从系统共享接收文件夹或 ZIP 导入 |
| `MAKASOUNDER-iPhone12-share-1.0.2.ipa` | **新设备版**（iOS 14.0+，纯 arm64） | iPhone 12 及现代 64 位设备；同样支持文件夹 / ZIP 分享导入 |
| `MAKASOUNDER-mobile-1.0.0.apk` | Android 2.2（API 8）+ | 兼容版，覆盖 2.x 到 Android 14 |

> iOS IPA 为 ad-hoc 签名，未越狱设备需用 Sideloadly / AltStore 等以 Apple ID 重签安装；普通 iPhone 无法绕过 Apple 签名机制。详见 [`docs/LICENSING.md`](docs/LICENSING.md)。

---

## 许可证与合规

- 本项目采用 **WTFPL v2**（[`LICENSE`](LICENSE)），免责声明见 [`DISCLAIMER.md`](DISCLAIMER.md)。
- **哪里可以、哪里不可以**：见 [`docs/LICENSING.md`](docs/LICENSING.md) —— 代码本身可自由使用/修改/再分发/商用/闭源/换许可；但内容版权、商标、平台签名规则、第三方库许可、当地法律不在此许可证覆盖范围内。
- 未打包任何第三方解码库（如 BASS、JLayer、FFmpeg、TagLib）；播放使用系统解码器，元数据与歌词使用自研解析器。
- 在线功能仅连接用户配置的服务器，本软件不包含任何音乐内容。
- iOS 旧设备版仅链接系统框架（UIKit / Foundation / AVFoundation / MediaPlayer / JavaScriptCore 等），Theos、Clang、ldid 仅作为构建工具使用，不随应用分发。
