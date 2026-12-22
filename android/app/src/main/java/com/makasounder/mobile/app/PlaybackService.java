package com.makasounder.mobile.app;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;

import com.makasounder.mobile.compat.Api;
import com.makasounder.mobile.compat.MediaCenter;
import com.makasounder.mobile.compat.Notify;

/**
 * 后台播放服务与通知栏控制（对应桌面版的媒体键与置顶播放状态）。
 * 兼容 Android 2.2+：所有高版本 API 通过 compat 层反射访问，主类不静态引用
 * API 8 不存在的系统类，避免 2.x Dalvik 类加载时的 VerifyError。
 */
public class PlaybackService extends Service implements PlayerEngine.Listener {
    public static final String ACTION_START = "com.makasounder.mobile.action.START";
    public static final String ACTION_REFRESH = "com.makasounder.mobile.action.REFRESH";
    public static final String ACTION_TOGGLE = "com.makasounder.mobile.action.TOGGLE";
    public static final String ACTION_PREV = "com.makasounder.mobile.action.PREV";
    public static final String ACTION_NEXT = "com.makasounder.mobile.action.NEXT";
    public static final String ACTION_STOP = "com.makasounder.mobile.action.STOP";
    public static final String ACTION_FLOAT = "com.makasounder.mobile.action.FLOAT";

    private static final int NOTIFICATION_ID = 1001;
    private static volatile PlaybackService instance;
    private static Handler mainHandler;
    private static final String CHANNEL_ID = "makasounder_playback";

    private PlayerEngine player;
    private NotificationManager notificationManager;
    private MediaCenter mediaCenter;
    private boolean isForeground = false;

    /** 悬浮球状态变化后刷新通知栏的“悬浮窗”操作按钮。 */
    public static void refreshFloatState() {
        final PlaybackService s = instance;
        if (s == null) return;
        if (mainHandler == null) mainHandler = new Handler(Looper.getMainLooper());
        mainHandler.post(new Runnable() {
            public void run() {
                if (s == instance) s.updateNotification();
            }
        });
    }

    public static void beginPlayback(Context ctx) {
        try {
            Intent i = new Intent(ctx, PlaybackService.class);
            i.setAction(ACTION_START);
            Api.startService(ctx, i, Api.has(26));
        } catch (Throwable ignored) {}
    }

    public static void ensureNotification(Context ctx) {
        try {
            Intent i = new Intent(ctx, PlaybackService.class);
            i.setAction(ACTION_REFRESH);
            ctx.startService(i);
        } catch (Throwable ignored) {}
    }

    @Override
    public void onCreate() {
        super.onCreate();
        instance = this;
        player = MakaApp.get(this).player;
        player.addListener(this);
        notificationManager = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        createChannel();
        mediaCenter = new MediaCenter(this, new MediaCenter.MediaCallback() {
            public void onPlay() {
                if (!player.isPlaying()) player.togglePlayPause();
                notifySessionChanged();
            }
            public void onPause() {
                if (player.isPlaying()) player.togglePlayPause();
                notifySessionChanged();
            }
            public void onSkipToNext() { player.playNextManual(); }
            public void onSkipToPrevious() { player.playPrev(); }
            public void onStop() { player.stopPlaybackInternal(); }
            public void onSeekTo(long ms) { player.seekToSec(ms / 1000.0); }
        });
        mediaCenter.init(new MediaCenter.PendingIntentHolder() {
            public Object get() { return contentPending(); }
        });
    }

    private void createChannel() {
        if (!Api.has(26) || notificationManager == null) return;
        Notify.createChannel(this, new Notify.NotificationManagerHolder() {
            public Object get() { return notificationManager; }
        }, CHANNEL_ID, "播放控制", "MAKASOUNDER 播放控制与状态");
    }

    /** 媒体会话回调后立刻刷新一次通知/会话状态。 */
    private void notifySessionChanged() {
        if (mainHandler == null) mainHandler = new Handler(Looper.getMainLooper());
        mainHandler.post(new Runnable() {
            public void run() { if (instance == PlaybackService.this) updateNotification(); }
        });
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? ACTION_REFRESH : intent.getAction();
        if (action == null) action = ACTION_REFRESH;

        if (ACTION_START.equals(action) || ACTION_TOGGLE.equals(action)
                || ACTION_PREV.equals(action) || ACTION_NEXT.equals(action)) {
            enterForeground();
        }

        if (ACTION_TOGGLE.equals(action)) {
            player.togglePlayPause();
        } else if (ACTION_PREV.equals(action)) {
            player.playPrev();
        } else if (ACTION_NEXT.equals(action)) {
            player.playNextManual();
        } else if (ACTION_STOP.equals(action)) {
            player.stopPlaybackInternal();
        } else if (ACTION_FLOAT.equals(action)) {
            handleFloatAction();
        }

        updateNotification();
        if (!player.isPlaying()) {
            leaveForegroundKeepNotification();
        }
        return START_STICKY;
    }

    private void handleFloatAction() {
        try {
            FloatingBallController fb = FloatingBallController.get(this);
            if (!fb.isShown() || fb.isCompact()) fb.unlock();
            else fb.collapse();
        } catch (Throwable ignored) {}
    }

    private String floatActionLabel() {
        try {
            FloatingBallController fb = FloatingBallController.get(this);
            if (!fb.isShown()) return "显示悬浮窗";
            return fb.isCompact() ? "解锁悬浮球" : "缩为悬浮球";
        } catch (Throwable t) {
            return "悬浮窗";
        }
    }

    private void enterForeground() {
        try {
            Notification n = buildNotification();
            if (n != null) startForeground(NOTIFICATION_ID, n);
            isForeground = true;
        } catch (Throwable ignored) {}
    }

    private void leaveForegroundKeepNotification() {
        if (!isForeground) return;
        try {
            Api.stopForeground(this, Api.STOP_FOREGROUND_DETACH);
        } catch (Throwable ignored) {}
        isForeground = false;
    }

    private PendingIntent servicePending(String action, int requestCode) {
        Intent i = new Intent(this, PlaybackService.class);
        i.setAction(action);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Api.has(23)) flags |= Api.PENDING_INTENT_FLAG_IMMUTABLE;
        return (PendingIntent) Api.pendingService(this, requestCode, i, flags, Api.has(26));
    }

    private PendingIntent contentPending() {
        Intent i = new Intent(this, MainActivity.class);
        i.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Api.has(23)) flags |= Api.PENDING_INTENT_FLAG_IMMUTABLE;
        return PendingIntent.getActivity(this, 0, i, flags);
    }

    private Notification buildNotification() {
        String title = player.currentTitle();
        if (title == null || title.isEmpty()) title = "MAKASOUNDER";
        String artist = player.currentArtist();
        if (artist == null) artist = "";
        String lyric = player.currentLyricText();
        String text = artist.isEmpty() ? lyric : (artist + " · " + lyric);
        boolean playing = player.isPlaying();

        int[] icons = new int[]{
                android.R.drawable.ic_media_previous,
                playing ? android.R.drawable.ic_media_pause : android.R.drawable.ic_media_play,
                android.R.drawable.ic_media_next,
                android.R.drawable.ic_menu_view
        };
        String[] labels = new String[]{"上一首", playing ? "暂停" : "播放", "下一首", floatActionLabel()};
        PendingIntent[] intents = new PendingIntent[]{
                servicePending(ACTION_PREV, 1),
                servicePending(ACTION_TOGGLE, 2),
                servicePending(ACTION_NEXT, 3),
                servicePending(ACTION_FLOAT, 4)
        };
        return Notify.build(this, CHANNEL_ID, android.R.drawable.ic_media_play,
                title, text, contentPending(), playing, player.artworkBitmap,
                icons, labels, intents, mediaCenter != null ? mediaCenter.token() : null);
    }

    private void updateNotification() {
        // 先同步 MediaSession 状态与元数据，再发送通知
        if (mediaCenter != null) {
            mediaCenter.update(player.isPlaying(), player.isPrepared(),
                    player.getPositionMs(), (long) (player.getDurationSec() * 1000.0),
                    player.currentTitle(), player.currentArtist(), player.currentAlbum(),
                    player.artworkBitmap);
        }
        try {
            Notification n = buildNotification();
            if (n != null && notificationManager != null) notificationManager.notify(NOTIFICATION_ID, n);
        } catch (Throwable ignored) {}
    }

    @Override
    public void onPlayerChanged(int flags) {
        updateNotification();
        if (!player.isPlaying()) leaveForegroundKeepNotification();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }

    @Override
    public void onDestroy() {
        if (instance == this) instance = null;
        if (player != null) player.removeListener(this);
        if (mediaCenter != null) mediaCenter.release();
        try {
            Api.stopForeground(this, Api.STOP_FOREGROUND_REMOVE);
        } catch (Throwable ignored) {}
        super.onDestroy();
    }
}
