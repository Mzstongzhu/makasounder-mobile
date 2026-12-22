package com.makasounder.mobile.plugin;

/**
 * MAKASOUNDER 移动版插件 ABI（Android）。
 * 与参考实现 DLL 插件对应：插件与主程序同进程运行，拥有相同权限。
 * 插件实现本接口，并打包为含 classes.dex 的 jar 放入应用插件目录。
 * 详见 mobile/android/plugins/README.md。
 */
public interface MakaPlugin {
    /** 插件信息（名称、版本、作者、描述）。 */
    MakaPluginInfo info();

    /** 宿主加载插件时调用；可在此注册侧边栏按钮。 */
    void init(MakaHost host) throws Exception;

    /** 宿主退出或卸载插件时调用。 */
    void shutdown();
}
