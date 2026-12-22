package com.makasounder.mobile.plugin;

import android.content.Context;

/**
 * 宿主 API，对应 plugin_api.h 的 MkHostApi。
 * 插件与主程序同进程、同权限，请只加载可信来源的插件。
 */
public interface MakaHost {
    // 播放控制
    void playPause();
    void next();
    void prev();
    void seek(double seconds);
    double getPosition();
    double getDuration();
    boolean isPlaying();

    // 播放列表
    int getPlaylistCount();
    String getTrackTitle(int index);
    String getTrackArtist(int index);
    int getCurrentIndex();
    boolean playIndex(int index);

    // 状态与界面扩展
    void setStatusText(String text);
    Context getContext();
    /** 在主界面插件区添加按钮（对应 AddButton）。 */
    void addButton(String text, Runnable onClick);
}
