# MAKASOUNDER Mobile（iOS 原生版）

> 需要兼容 **iOS 7.0–11.4 / armv7（如 iPhone 4s、iPhone 5）** 的老设备？请使用仓库根目录的 [`ios-legacy/`](../ios-legacy/README.md)（Objective-C + Theos 交叉编译，最低 iOS 7.0，armv7+arm64，Linux 即可构建 IPA）。本目录 `ios/` 是面向 iOS 12.0+ 的现代 Swift / Xcode 工程。

iOS 版是原生 Swift / UIKit 实现，仅使用系统框架：

- 界面：UIKit 原生控件（`MainViewController`、`SettingsViewController`、`LyricMakerViewController`）
- 播放：AVFoundation（`AVPlayer`）+ `AVAudioPlayer` 回退；MediaPlayer 框架（`MPNowPlayingInfoCenter`/`MPRemoteCommandCenter`）锁屏与控制中心
- 插件：系统 JavaScriptCore（`PluginManager`），不加载原生动态库
- 网络：`URLSession` 调用与 `docs/SERVER.md` 一致的 `/api/*` 协议

工程：`MakasounderMobile.xcodeproj`（含共享 scheme），Bundle ID `com.makasounder.mobile`，显示名 `MAKASOUNDER`，部署目标 **iOS 12.0**（iPhone 5s 及以后 64 位设备）。

> ⚠️ iOS SDK 与 `codesign` 只随 Xcode 在 macOS 上提供，本仓库生成环境是 Linux 沙盒，**无法在本机运行 Xcode 产出 IPA**。已做的验证：Linux 版 Swift 5.10 对全部 Swift 文件语法解析通过；不依赖 UIKit 的核心文件（Utilities / Models / Lyrics / PlaybackLogic / Settings / OnlineService / TagReader）类型检查通过。UIKit / AVFoundation 相关文件尚未经过编译器类型检查，首次在 macOS 构建时如有个别 API 签名差异，请按 Xcode 报错修正。

---

## 0. 如何得到 IPA

### 方式 A：GitHub Actions（无需 Mac，推荐）

仓库根目录已包含 `.github/workflows/ios-ipa.yml`：

1. 将项目推送到 GitHub（公开或私有仓库均可；私有仓库同样有 macOS runner 免费额度）。
2. 打开仓库 **Actions → iOS IPA → Run workflow**（推送到 `ios/**` 时也会自动触发）。
3. 等待约 2–5 分钟，在该次运行页面下载 artifact **`MakasounderMobile-ipa`**，解压得到 `MakasounderMobile-1.0.0.ipa`。

工作流执行 `xcodebuild`（`CODE_SIGNING_ALLOWED=NO`）→ `codesign --force --deep --sign -`（ad-hoc 签名）→ 打包 `Payload/` 为 IPA，并同时上传 `xcodebuild.log` 便于排查。

### 方式 B：自己的 Mac

```bash
# 无开发者账号：ad-hoc 签名 IPA（用于 Sideloadly / AltStore / TrollStore）
bash ios/build_ipa.sh
# 产物：ios/build/MakasounderMobile-1.0.0.ipa

# 有开发者账号：证书签名 IPA（development / ad-hoc / app-store-connect）
DEVELOPMENT_TEAM=XXXXXXXXXX EXPORT_METHOD=development bash ios/build_ipa.sh
```

脚本在 `ios/` 目录下执行 `xcodebuild`，把 `.app` 放进 `Payload/` 后 `zip` 成 `.ipa`；有 `DEVELOPMENT_TEAM` 时改用 `xcodebuild archive` + `-exportArchive`（自动签名，需要 Xcode 已登录 Apple ID 或已安装证书/描述文件）。

### 方式 C：Xcode 直接跑

1. 在 macOS 上打开 `MakasounderMobile.xcodeproj`（Xcode 15 及以上）。
2. 选择 `MakasounderMobile` target → Signing & Capabilities 选择 Team（自动签名）；改 Bundle ID 时同步改 `PRODUCT_BUNDLE_IDENTIFIER`。
3. 选择真机或模拟器，点击 Run（⌘R）。

命令行：

```bash
xcodebuild -project MakasounderMobile.xcodeproj -scheme MakasounderMobile \
  -configuration Release -sdk iphoneos -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

### 安装到 iPhone

- **Sideloadly / AltStore / 爱思助手**：用 `MakasounderMobile-1.0.0.ipa` + 自己的 Apple ID 重签安装（免费账号 7 天需重签；需在“设置 → 通用 → VPN与设备管理”信任描述文件）。
- **TrollStore**（仅支持的系统版本）：可尝试直接安装 ad-hoc 签名的 IPA。
- **TestFlight / App Store**：需付费 Apple Developer 账号，用方式 B 的 `EXPORT_METHOD=app-store-connect` 或在 Xcode 配置 Team 后 Archive 上传。

## 1. 构建与运行

1. 在 macOS 上双击打开 `MakasounderMobile.xcodeproj`（Xcode 15 及以上）。
2. 选择 `MakasounderMobile` target → Signing & Capabilities：
   - 选择你的 Team（自动签名）；如需改 Bundle ID，请同步修改 `PRODUCT_BUNDLE_IDENTIFIER`。
   - 最低部署版本：默认 12.0。
3. 选择真机或模拟器，点击 Run（⌘R）。
4. 真机安装后用“文件”App 把音乐放入 **我的 iPhone → MAKASOUNDER → Music**，应用启动会自动扫描；也可以点“添加音乐”/“添加文件夹”。

## 2. 源码文件

| 文件 | 职责 |
| --- | --- |
| `AppDelegate.swift` | 应用生命周期、后台音频、处理“用 MAKASOUNDER 打开”文件 |
| `MainViewController.swift` | 主界面：正在播放面板、6 个功能页 + 设置、曲库/搜索/上传/插件/歌词交互 |
| `SettingsViewController.swift` | 服务器地址、测试连接/登录/注册/退出、音量、悬浮球选项、关于与许可 |
| `LyricMakerViewController.swift` | 两遍式歌词制作器（添加行、打轴、从头开始、撤销、删除、双击试听、保存 LRC） |
| `FloatingBallView.swift` | 应用内悬浮歌词球（64pt 圆形封面、240ms 缓动贴边、点击临时展开 4.5s、长按菜单） |
| `PlayerEngine.swift` | 播放引擎：列表、播放模式/排序、回退链、在线下载/流式、歌词刷新、后台/远程控制 |
| `OnlineService.swift` | 在线协议客户端（与 Android `OnlineService.java` 采用同一协议） |
| `TagReader.swift` | 轻量元数据解析：ID3v2.2/2.3/2.4、ID3v1、FLAC、Ogg/Opus、MP4/M4A、WAV、APEv2、MP3 时长估算、去标签副本 |
| `Lyrics.swift` | LRC 解析器与歌词回退链服务 |
| `PlaybackLogic.swift` | 播放模式（含 32 位 LCG 伪随机智能洗牌）与排序算法 |
| `PluginManager.swift` | JavaScriptCore 插件宿主（`Documents/plugins/*.js`） |
| `Models.swift` / `Settings.swift` / `Utilities.swift` | 数据模型、UserDefaults 设置与列表持久化、文本/文件工具 |
| `LaunchScreen.storyboard` / `Info.plist` / `Assets.xcassets` | 启动屏、权限与文件关联声明、图标与占位图 |

## 3. 功能说明

- **播放回退链**：AVPlayer → 生成去除 ID3 标签的临时副本重试（`TagReader.makeCleanMp3`）→ `AVAudioPlayer`，遵循“系统解码器优先 + 清理标签副本”的设计。
- **后台播放**：`AVAudioSession` 类别 `.playback`，`Info.plist` 的 `UIBackgroundModes: audio`；耳机拔出自动暂停；中断结束后按系统建议恢复。
- **锁屏 / 控制中心**：`MPNowPlayingInfoCenter` 显示标题、歌手、时长、进度、封面；`MPRemoteCommandCenter` 响应播放/暂停/上一首/下一首。
- **文件关联与文件共享**：`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`，支持“文件”App 直接访问 `Documents`；`CFBundleDocumentTypes` 注册音频类型，其他 App 分享音频到 MAKASOUNDER 会复制到 `Documents/Music` 并加入列表。
- **悬浮歌词球**：窗口内浮层，行为参数与桌面版一致（贴边缩略 64pt 球、动画 240ms ease-out、点击临时展开、长按菜单：展开/收起、贴边缩略开关、重置位置）。
  - iOS 不允许普通应用跨应用绘制系统悬浮窗，因此退出到其他 App 后请使用锁屏/控制中心的“正在播放”。
- **歌词制作器**：打开时载入当前歌词行；第一遍“添加行”录入；第二遍“从头开始”回到 0 并选中第一条未打轴行，“打轴”写入当前播放毫秒并跳到下一行；支持撤销、删除、双击已打轴行试听；保存时对未打轴行与同名文件覆盖进行确认，写入同目录 `<音频名>.lrc`（受限时写 `Documents/Lyrics`）。
- **在线功能**：设置页配置服务器地址（支持 `http://` 局域网服务器，已开启 ATS 允许明文，公网请用 HTTPS）；曲库每页 100 首；搜索结果可“流式播放”（直接播放 `/api/stream/{id}`，不落盘）或“下载并加入列表”（缓存复用）。播放在线曲目时每次重新拉取独立临时文件，避免听到旧缓存。
- **元数据**：`TagReader` 解析内嵌封面、标题、歌手、专辑、年份、流派、内嵌 USLT/SYLT 歌词、MP3 时长估算；无封面时使用 `placeholder`。

## 4. iOS 插件（JavaScriptCore）

插件目录：**“文件”App → MAKASOUNDER → plugins/*.js**（`Documents/plugins`）。

在“插件”页点击“刷新列表”，再点“加载全部插件”，确认安全警告后执行。插件与主程序同权限，可调用宿主 API：

| API | 说明 |
| --- | --- |
| `host.playPause()` | 播放/暂停 |
| `host.next()` / `host.prev()` | 下一首/上一首（手动顺序） |
| `host.playIndex(i)` | 播放列表第 `i` 首 |
| `host.seek(seconds)` | 跳转 |
| `host.status(text)` | 在界面显示提示 |
| `host.playlistCount()` / `host.currentIndex()` | 列表数量 / 当前索引 |
| `host.trackTitle()` / `host.trackArtist()` | 当前曲目信息 |
| `host.addButton(title)` | 在底部插件栏注册按钮，返回序号 |

插件脚本可选定义 `var pluginName = "..."`、`function init()`、`function onButton(index)`、`function shutdown()`。

最小示例 `hello.js`：

```javascript
var pluginName = "Hello";
function init() {
  host.addButton("打个招呼");
}
function onButton(index) {
  host.status("你好，来自插件！当前：" + host.trackTitle());
}
function shutdown() {}
```

> 说明：iOS 禁止运行时加载任意原生动态库，故以系统 JavaScriptCore 实现“轻量、可扩展、加载前警告”的插件机制。Android 版提供原生 jar 插件（见 `android/plugins/README.md`）。

## 5. 系统要求与已知差异

- 部署目标 iOS 12.0；使用 UIKit / AVFoundation / MediaPlayer / JavaScriptCore 等系统框架，无 CocoaPods / SwiftPM 第三方依赖。`ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES = YES`。
- 支持格式取决于 AVFoundation 系统解码器（MP3、AAC/M4A、WAV、AIFF、CAF；iOS 支持 FLAC；不支持 Ogg Vorbis / Opus / APE / WavPack 播放，但仍可解析其标签/歌词）。
- 后台持续播放受系统音频会话与省电策略约束；来电/其他音频打断会按系统规则暂停或恢复。
- 本应用不内置任何音乐内容；在线功能只连接你配置的服务器；演示服务端不安全，仅供测试（见 `docs/SERVER.md`）。
