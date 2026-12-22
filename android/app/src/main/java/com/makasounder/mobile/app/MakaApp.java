package com.makasounder.mobile.app;

import android.app.Application;
import android.content.Context;

import com.makasounder.mobile.core.OnlineService;

import java.io.File;

/** 应用入口：维护全局单例（设置、播放引擎、在线服务、缓存目录）。 */
public class MakaApp extends Application {
    private static MakaApp instance;

    public Settings settings;
    public PlayerEngine player;
    public PluginManager plugins;
    public OnlineService online;
    public File cacheDir;
    public File pluginsDir;
    public File musicDir;

    @Override
    public void onCreate() {
        super.onCreate();
        instance = this;
        settings = new Settings();
        settings.load(this);

        cacheDir = new File(getFilesDir(), "cache");
        if (!cacheDir.exists()) cacheDir.mkdirs();

        File ext = getExternalFilesDir(null);
        File base = ext != null ? ext : getFilesDir();
        pluginsDir = new File(base, "plugins");
        if (!pluginsDir.exists()) pluginsDir.mkdirs();

        // 应用专属音乐目录（无需存储权限即可被扫描，对应“程序所在目录”自动扫描）
        musicDir = new File(base, "Music");
        if (!musicDir.exists()) musicDir.mkdirs();

        online = new OnlineService();
        online.setServer(settings.serverUrl);
        if (!settings.serverToken.isEmpty()) {
            online.setToken(settings.serverToken);
            online.setUsername(settings.serverUser);
        }

        player = new PlayerEngine(this);
        plugins = new PluginManager(this);
    }

    public static MakaApp get(Context context) {
        return (MakaApp) context.getApplicationContext();
    }
}
