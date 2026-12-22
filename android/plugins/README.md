# MAKASOUNDER Android 插件开发说明

MAKASOUNDER 通过插件扩展功能（同进程、同权限，加载前警告）。Android 版以 **jar（内含 `classes.dex`）** 实现原生插件：

- 插件与主程序运行在**同一进程、拥有相同权限**，可以读写文件、访问网络、执行任意代码；
- 宿主在加载前会弹出**安全警告**，只加载你信任来源的插件；
- 插件由宿主复制到应用内部目录并设为只读后，通过 `DexClassLoader` 加载（符合 Android 14 对动态代码只读的要求）。

> iOS 端由于系统禁止运行时加载任意原生动态库，插件采用 JavaScriptCore 脚本（见 `ios/README.md`）。

---

## 1. 插件目录

```
Android/data/com.makasounder.mobile/files/plugins/*.jar
```

（即应用外部文件目录 `getExternalFilesDir(null)/plugins`，首次启动自动创建；可用 `adb push` 或部分文件管理器写入。）

放入后在应用“插件”页点击“刷新”，再点“加载插件”，确认安全警告后生效。插件通过 `MakaHost.addButton(text, onClick)` 注册的按钮会出现在主界面底部插件栏。

## 2. 插件 ABI

接口位于应用包 `com.makasounder.mobile.plugin`：

```java
public interface MakaPlugin {
    MakaPluginInfo info();                 // 名称/版本/作者/描述
    void init(MakaHost host) throws Exception; // 宿主加载时调用，可在此 addButton
    void shutdown();                       // 宿主退出/卸载时调用
}

public final class MakaPluginInfo {
    public String name = "";
    public String version = "";
    public String author = "";
    public String description = "";
}

public interface MakaHost {
    void playPause();
    void next();
    void prev();
    void seek(double seconds);
    double getPosition();
    double getDuration();
    boolean isPlaying();

    int getPlaylistCount();
    String getTrackTitle(int index);
    String getTrackArtist(int index);
    int getCurrentIndex();
    boolean playIndex(int index);

    void setStatusText(String text);
    android.content.Context getContext();
    void addButton(String text, Runnable onClick);
}
```

接口设计贴近移动端播放引擎，宿主 API 见 `MakaHost`、插件信息见 `MakaPluginInfo`。

## 3. 最小示例

`HelloPlugin.java`：

```java
package com.example.hello;

import com.makasounder.mobile.plugin.MakaHost;
import com.makasounder.mobile.plugin.MakaPlugin;
import com.makasounder.mobile.plugin.MakaPluginInfo;

public class HelloPlugin implements MakaPlugin {
    private MakaHost host;

    @Override
    public MakaPluginInfo info() {
        MakaPluginInfo i = new MakaPluginInfo();
        i.name = "Hello 插件";
        i.version = "1.0";
        i.author = "Example";
        i.description = "演示插件：添加按钮并显示当前曲目";
        return i;
    }

    @Override
    public void init(final MakaHost host) throws Exception {
        this.host = host;
        host.addButton("打个招呼", new Runnable() {
            @Override public void run() {
                int idx = host.getCurrentIndex();
                String title = idx >= 0 ? host.getTrackTitle(idx) : "（未播放）";
                host.setStatusText("你好，来自插件！当前：" + title);
            }
        });
        host.addButton("下一首", new Runnable() {
            @Override public void run() {
                if (host.getPlaylistCount() > 0) host.next();
            }
        });
    }

    @Override
    public void shutdown() {
        // 释放插件资源（可选）
    }
}
```

## 4. 构建插件 jar（无 Gradle）

需要：JDK 8+、Android SDK（`platforms/android-34/android.jar`）、`d8`、`jar`。

```bash
SDK=/path/to/android-sdk
PLATFORM=$SDK/platforms/android-34/android.jar
BT=$SDK/build-tools/34.0.0

# 1) 编译：classpath 需要 android.jar 以及宿主编译产物（含 plugin 接口）
#    可先在仓库 android/ 目录执行 ./build.sh，得到 android/build/classes
mkdir -p out/classes out/dex
javac -encoding UTF-8 -source 8 -target 8 \
  -classpath "$PLATFORM:<仓库路径>/android/build/classes" \
  -d out/classes src/com/example/hello/HelloPlugin.java

# 2) 转为 dex
$BT/d8 --release --lib "$PLATFORM" --min-api 14 --output out/dex \
  $(find out/classes -name '*.class')

# 3) 写清单并打包 jar
cat > out/MANIFEST.MF <<'EOF'
Manifest-Version: 1.0
Maka-Plugin-Class: com.example.hello.HelloPlugin

EOF
jar cfm out/hello-plugin.jar out/MANIFEST.MF -C out/dex classes.dex

# 4) 安装到设备
adb push out/hello-plugin.jar /sdcard/Android/data/com.makasounder.mobile/files/plugins/
```

要点：

- `Maka-Plugin-Class` 必须是实现 `MakaPlugin` 的入口类全名；
- jar 内必须有根目录 `classes.dex`；编译用的 `MakaPlugin` / `MakaHost` 类**不要**打进插件的 dex（由宿主 `DexClassLoader` 的父加载器提供）；
- 修改清单后注意 `MANIFEST.MF` 末尾空行，`jar` 工具会自动处理换行；
- 插件调试可结合 `adb logcat` 查看异常；加载失败时应用会列出失败原因（如缺少清单属性、入口类未实现接口等）。

## 5. 安全提醒

插件不是沙箱：没有权限隔离，没有 API 白名单。**请只加载你信任的插件**，不要从不明来源下载插件 jar。宿主加载前会显示警告对话框，用户取消则不会加载。
