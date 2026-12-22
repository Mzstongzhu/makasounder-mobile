package com.makasounder.mobile.app;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;

import com.makasounder.mobile.core.Utilities;
import com.makasounder.mobile.plugin.MakaHost;
import com.makasounder.mobile.plugin.MakaPlugin;
import com.makasounder.mobile.plugin.MakaPluginInfo;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.List;
import java.util.jar.Attributes;
import java.util.jar.JarFile;
import java.util.jar.Manifest;

import dalvik.system.DexClassLoader;

/**
 * 插件管理器（Android 版对应 plugins/*.dll 加载器）。
 * 把含 classes.dex 的插件 jar 放到应用插件目录后，经安全确认后加载；
 * 插件与主程序同进程、同权限运行，可控制播放、读取列表、注册按钮。
 */
public final class PluginManager {
    public interface ButtonSink {
        void addPluginButton(String text, Runnable onClick);
    }

    public static final class LoadedPlugin {
        public File jar;
        public MakaPlugin plugin;
        public MakaPluginInfo info;
    }

    public static final class PluginButton {
        public String text;
        public Runnable onClick;
    }

    private final Context ctx;
    private final MakaApp app;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final List<LoadedPlugin> loaded = new ArrayList<LoadedPlugin>();
    private final List<PluginButton> buttons = new ArrayList<PluginButton>();
    private ButtonSink sink;

    public PluginManager(Context context) {
        this.ctx = context.getApplicationContext();
        this.app = MakaApp.get(context);
    }

    public File pluginDir() {
        return app.pluginsDir;
    }

    public void setButtonSink(ButtonSink s) {
        sink = s;
        if (s != null) {
            for (PluginButton b : buttons) s.addPluginButton(b.text, b.onClick);
        }
    }

    public List<PluginButton> buttons() { return buttons; }
    public List<LoadedPlugin> loaded() { return loaded; }

    public List<File> scanJars() {
        List<File> jars = new ArrayList<File>();
        File dir = pluginDir();
        File[] files = dir == null ? null : dir.listFiles();
        if (files == null) return jars;
        for (File f : files) {
            if (f.isFile() && f.getName().toLowerCase().endsWith(".jar")) jars.add(f);
        }
        return jars;
    }

    private static String readPluginClass(File jar) {
        JarFile jf = null;
        try {
            jf = new JarFile(jar);
            Manifest mf = jf.getManifest();
            if (mf == null) return "";
            Attributes attrs = mf.getMainAttributes();
            for (Object k : attrs.keySet()) {
                String key = String.valueOf(k);
                if (key.equalsIgnoreCase("Maka-Plugin-Class")) return attrs.get(k).toString().trim();
            }
        } catch (Throwable ignored) {
        } finally {
            if (jf != null) try { jf.close(); } catch (Throwable ignored) {}
        }
        return "";
    }

    /** 加载插件目录中的全部 jar，返回失败描述（每项 "文件名: 错误"）。 */
    public List<String> loadAll() {
        List<String> errors = new ArrayList<String>();
        File runtimeDir = new File(ctx.getFilesDir(), "plugins_runtime");
        File optDir = new File(ctx.getFilesDir(), "dex_opt");
        if (!runtimeDir.exists()) runtimeDir.mkdirs();
        if (!optDir.exists()) optDir.mkdirs();

        for (File jar : scanJars()) {
            String className;
            try {
                className = readPluginClass(jar);
                if (className.isEmpty()) {
                    errors.add(jar.getName() + "  缺少 Maka-Plugin-Class 清单属性");
                    continue;
                }
                // 复制到内部目录并设为只读（Android 14+ 要求动态加载代码文件只读）
                File runtimeJar = new File(runtimeDir, jar.getName());
                FileOutputStream fos = new FileOutputStream(runtimeJar);
                InputStream in = new java.io.FileInputStream(jar);
                try { Utilities.copy(in, fos); } finally {
                    try { in.close(); } catch (Throwable ignored) {}
                    try { fos.close(); } catch (Throwable ignored) {}
                }
                runtimeJar.setReadOnly();

                DexClassLoader loader = new DexClassLoader(runtimeJar.getAbsolutePath(),
                        optDir.getAbsolutePath(), null, ctx.getClassLoader());
                Class<?> cls = Class.forName(className, true, loader);
                Object obj = cls.newInstance();
                if (!(obj instanceof MakaPlugin)) {
                    errors.add(jar.getName() + "  入口类未实现 MakaPlugin 接口");
                    continue;
                }
                MakaPlugin plugin = (MakaPlugin) obj;
                MakaPluginInfo info = plugin.info();
                if (info == null) info = new MakaPluginInfo();
                if (info.name == null || info.name.isEmpty()) info.name = jar.getName();
                plugin.init(host);
                LoadedPlugin lp = new LoadedPlugin();
                lp.jar = jar;
                lp.plugin = plugin;
                lp.info = info;
                loaded.add(lp);
            } catch (Throwable e) {
                errors.add(jar.getName() + "  " + (e.getMessage() == null ? e.toString() : e.getMessage()));
            }
        }
        return errors;
    }

    public void shutdownAll() {
        for (LoadedPlugin lp : loaded) {
            try { lp.plugin.shutdown(); } catch (Throwable ignored) {}
        }
        loaded.clear();
        buttons.clear();
    }

    private final MakaHost host = new MakaHost() {
        public void playPause() {
            main.post(new Runnable() {
                public void run() { app.player.togglePlayPause(); }
            });
        }

        public void next() {
            main.post(new Runnable() {
                public void run() { app.player.playNextManual(); }
            });
        }

        public void prev() {
            main.post(new Runnable() {
                public void run() { app.player.playPrev(); }
            });
        }

        public void seek(final double seconds) {
            main.post(new Runnable() {
                public void run() { app.player.seekToSec(seconds); }
            });
        }

        public double getPosition() { return app.player.getPositionSec(); }
        public double getDuration() { return app.player.getDurationSec(); }
        public boolean isPlaying() { return app.player.isPlaying(); }
        public int getPlaylistCount() { return app.player.playlist.size(); }

        public String getTrackTitle(int index) {
            if (index < 0 || index >= app.player.playlist.size()) return "";
            return app.player.playlist.get(index).displayTitle();
        }

        public String getTrackArtist(int index) {
            if (index < 0 || index >= app.player.playlist.size()) return "";
            return app.player.playlist.get(index).displayArtist();
        }

        public int getCurrentIndex() { return app.player.currentIndex; }

        public boolean playIndex(final int index) {
            main.post(new Runnable() {
                public void run() { app.player.playIndex(index, true); }
            });
            return index >= 0 && index < app.player.playlist.size();
        }

        public void setStatusText(String text) { app.player.setExternalStatus(text); }
        public Context getContext() { return ctx; }

        public void addButton(final String text, final Runnable onClick) {
            main.post(new Runnable() {
                public void run() {
                    PluginButton b = new PluginButton();
                    b.text = text;
                    b.onClick = onClick;
                    buttons.add(b);
                    if (sink != null) sink.addPluginButton(text, onClick);
                }
            });
        }
    };
}
