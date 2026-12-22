package com.makasounder.mobile.compat;

import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;

import java.lang.reflect.Constructor;
import java.lang.reflect.Method;

/**
 * 媒体会话兼容层（API 21+）：把 MediaSession / MediaMetadata / PlaybackState 的
 * 所有引用隔离在本类内部，通过反射访问。主类只持有本类实例（本类自身只用 API 8
 * 类型），因此 API 8 加载主类时不会解析到 MediaSession 等高版本类。
 *
 * 低版本（API < 21）时所有方法都是空操作，媒体控制中心功能自然不可用，
 * 但播放/歌词/在线等核心功能不受影响（保兼容稳定优先）。
 */
public final class MediaCenter {
    private final Context ctx;
    private final MediaCallback callback;
    private Object session; // 实际类型 android.media.session.MediaSession

    /** 媒体键回调接口；主类实现它把控制转发给播放引擎。 */
    public interface MediaCallback {
        void onPlay();
        void onPause();
        void onSkipToNext();
        void onSkipToPrevious();
        void onStop();
        void onSeekTo(long ms);
    }

    public MediaCenter(Context ctx, MediaCallback callback) {
        this.ctx = ctx;
        this.callback = callback;
    }

    /** 仅 API 21+ 创建会话；失败不影响其它功能。 */
    public void init(final PendingIntentHolder activityIntent) {
        if (!Api.has(21)) return;
        try {
            final Class<?> cbCls = Class.forName("android.media.session.MediaSession$Callback");
            final Object cb = java.lang.reflect.Proxy.newProxyInstance(
                    cbCls.getClassLoader(), new Class<?>[]{cbCls},
                    new java.lang.reflect.InvocationHandler() {
                        public Object invoke(Object proxy, Method method, Object[] args) {
                            String name = method.getName();
                            try {
                                if ("onPlay".equals(name)) callback.onPlay();
                                else if ("onPause".equals(name)) callback.onPause();
                                else if ("onSkipToNext".equals(name)) callback.onSkipToNext();
                                else if ("onSkipToPrevious".equals(name)) callback.onSkipToPrevious();
                                else if ("onStop".equals(name)) callback.onStop();
                                else if ("onSeekTo".equals(name) && args != null && args.length > 0) {
                                    callback.onSeekTo(((Long) args[0]).longValue());
                                }
                            } catch (Throwable ignored) {}
                            return null;
                        }
                    });
            Class<?> msCls = Class.forName("android.media.session.MediaSession");
            Constructor<?> k = msCls.getConstructor(Context.class, String.class);
            session = k.newInstance(ctx, "MAKASOUNDER");
            int flags = Api.intField("android.media.session.MediaSession", "FLAG_HANDLES_MEDIA_BUTTONS", 1)
                    | Api.intField("android.media.session.MediaSession", "FLAG_HANDLES_TRANSPORT_CONTROLS", 2);
            invoke(session, msCls, "setFlags", new Class<?>[]{int.class}, flags);
            if (activityIntent != null && activityIntent.get() != null) {
                try {
                    Class<?> piCls = Class.forName("android.app.PendingIntent");
                    invoke(session, msCls, "setSessionActivity", new Class<?>[]{piCls}, activityIntent.get());
                } catch (Throwable ignored) {}
            }
            invoke(session, msCls, "setCallback", new Class<?>[]{cbCls}, cb);
        } catch (Throwable ignored) {
            session = null;
        }
    }

    /** 更新播放状态与元数据；低版本空操作。 */
    public void update(boolean playing, boolean prepared, long posMs, long durMs,
                       String title, String artist, String album, Bitmap art) {
        if (!Api.has(21) || session == null) return;
        try {
            // PlaybackState
            Class<?> psCls = Class.forName("android.media.session.PlaybackState");
            Class<?> psbCls = Class.forName("android.media.session.PlaybackState$Builder");
            Object psb = psbCls.getConstructor().newInstance();
            int actions = Api.intField("android.media.session.PlaybackState", "ACTION_PLAY", 4)
                    | Api.intField("android.media.session.PlaybackState", "ACTION_PAUSE", 2)
                    | Api.intField("android.media.session.PlaybackState", "ACTION_PLAY_PAUSE", 2 | 4)
                    | Api.intField("android.media.session.PlaybackState", "ACTION_SKIP_TO_NEXT", 64)
                    | Api.intField("android.media.session.PlaybackState", "ACTION_SKIP_TO_PREVIOUS", 32)
                    | Api.intField("android.media.session.PlaybackState", "ACTION_SEEK_TO", 256)
                    | Api.intField("android.media.session.PlaybackState", "ACTION_STOP", 1);
            invoke(psb, psbCls, "setActions", new Class<?>[]{long.class}, (long) actions);
            int state = intField("android.media.session.PlaybackState",
                    playing ? "STATE_PLAYING" : (prepared ? "STATE_PAUSED" : "STATE_STOPPED"),
                    playing ? 3 : (prepared ? 2 : 1));
            invoke(psb, psbCls, "setState", new Class<?>[]{int.class, long.class, float.class},
                    state, posMs, playing ? 1f : 0f);
            Object playbackState = invoke(psb, psbCls, "build", new Class<?>[]{});
            Class<?> msCls = Class.forName("android.media.session.MediaSession");
            invoke(session, msCls, "setPlaybackState", new Class<?>[]{psCls}, playbackState);

            // MediaMetadata
            Class<?> mmCls = Class.forName("android.media.MediaMetadata");
            Class<?> mmbCls = Class.forName("android.media.MediaMetadata$Builder");
            Object mmb = mmbCls.getConstructor().newInstance();
            invoke(mmb, mmbCls, "putString", new Class<?>[]{String.class, String.class},
                    "android.media.metadata.TITLE", title == null ? "MAKASOUNDER" : title);
            invoke(mmb, mmbCls, "putString", new Class<?>[]{String.class, String.class},
                    "android.media.metadata.ARTIST", artist == null ? "" : artist);
            invoke(mmb, mmbCls, "putString", new Class<?>[]{String.class, String.class},
                    "android.media.metadata.ALBUM", album == null ? "" : album);
            invoke(mmb, mmbCls, "putLong", new Class<?>[]{String.class, long.class},
                    "android.media.metadata.DURATION", durMs > 0 ? durMs : 0);
            if (art != null) {
                invoke(mmb, mmbCls, "putBitmap", new Class<?>[]{String.class, Bitmap.class},
                        "android.media.metadata.ALBUM_ART", art);
            }
            Object metadata = invoke(mmb, mmbCls, "build", new Class<?>[]{});
            invoke(session, msCls, "setMetadata", new Class<?>[]{mmCls}, metadata);
            invoke(session, msCls, "setActive", new Class<?>[]{boolean.class}, playing || prepared);
        } catch (Throwable ignored) {}
    }

    /** 返回 MediaSession.Token（Object），供通知 MediaStyle 绑定；低版本返回 null。 */
    public Object token() {
        if (!Api.has(21) || session == null) return null;
        try {
            Class<?> msCls = Class.forName("android.media.session.MediaSession");
            return invoke(session, msCls, "getSessionToken", new Class<?>[]{});
        } catch (Throwable t) {
            return null;
        }
    }

    public void release() {
        if (session == null) return;
        try {
            Class<?> msCls = Class.forName("android.media.session.MediaSession");
            invoke(session, msCls, "release", new Class<?>[]{});
        } catch (Throwable ignored) {}
        session = null;
    }

    private static int intField(String cls, String field, int fallback) {
        return Api.intField(cls, field, fallback);
    }

    private static Object invoke(Object target, Class<?> cls, String name, Class<?>[] sig, Object... args) {
        try {
            Method m = cls.getMethod(name, sig);
            return m.invoke(target, args);
        } catch (Throwable t) {
            return null;
        }
    }

    /** PendingIntent 持有者，避免在签名里直接出现高版本类型。 */
    public interface PendingIntentHolder {
        Object get();
    }
}
