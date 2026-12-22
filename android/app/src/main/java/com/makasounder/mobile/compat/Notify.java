package com.makasounder.mobile.compat;

import android.app.Notification;
import android.app.PendingIntent;
import android.content.Context;
import android.graphics.Bitmap;

import java.lang.reflect.Constructor;
import java.lang.reflect.Method;

/**
 * 通知构建兼容层：全部通过反射操作 Notification.Builder / Action / MediaStyle。
 * 本类自身只引用 API 8 存在的类型（Notification/PendingIntent/Context/Bitmap + 反射），
 * 因此可以在 API 8 stub 下编译，也不会在主类里埋下 VerifyError 隐患。
 */
public final class Notify {
    private Notify() {}

    /**
     * @param smallIcon    小图标（android.R.drawable.*，API 1 存在）
     * @param actionIcons  每个按钮图标；null 表示无按钮（API 8-10 自动忽略）
     * @param actionLabels 每个按钮文字
     * @param actionInts   每个按钮 PendingIntent
     * @param largeIcon    大图标/封面，可为 null
     * @param mediaToken   MediaSession.Token（Object），可为 null；仅 API 21+ MediaStyle 使用
     */
    public static Notification build(Context ctx, String channelId, int smallIcon,
                                     CharSequence title, CharSequence text, PendingIntent content,
                                     boolean playing, Bitmap largeIcon,
                                     int[] actionIcons, String[] actionLabels, PendingIntent[] actionInts,
                                     Object mediaToken) {
        if (Api.has(11)) {
            return buildModern(ctx, channelId, smallIcon, title, text, content, playing,
                    largeIcon, actionIcons, actionLabels, actionInts, mediaToken);
        }
        return buildLegacy(ctx, smallIcon, title, text, content);
    }

    /** API 8-10：仅标题/内容/点击，无 action 按钮（系统通知栏本身不支持）。 */
    @SuppressWarnings("deprecation")
    private static Notification buildLegacy(Context ctx, int smallIcon, CharSequence title,
                                            CharSequence text, PendingIntent content) {
        Notification n = new Notification(smallIcon, text, System.currentTimeMillis());
        try {
            Method m = Notification.class.getMethod("setLatestEventInfo",
                    Context.class, CharSequence.class, CharSequence.class, PendingIntent.class);
            m.invoke(n, ctx, title, text, content);
        } catch (Throwable ignored) {}
        return n;
    }

    /** API 11+：反射构建 Notification.Builder。 */
    private static Notification buildModern(Context ctx, String channelId, int smallIcon,
                                            CharSequence title, CharSequence text, PendingIntent content,
                                            boolean playing, Bitmap largeIcon,
                                            int[] actionIcons, String[] actionLabels, PendingIntent[] actionInts,
                                            Object mediaToken) {
        try {
            Class<?> cb = Class.forName("android.app.Notification$Builder");
            Object b;
            if (Api.has(26)) {
                Constructor<?> k = cb.getConstructor(Context.class, String.class);
                b = k.newInstance(ctx, channelId);
            } else {
                Constructor<?> k = cb.getConstructor(Context.class);
                b = k.newInstance(ctx);
            }
            invoke(b, cb, "setSmallIcon", new Class<?>[]{int.class}, smallIcon);
            invoke(b, cb, "setContentTitle", new Class<?>[]{CharSequence.class}, title);
            invoke(b, cb, "setContentText", new Class<?>[]{CharSequence.class}, text);
            invoke(b, cb, "setContentIntent", new Class<?>[]{PendingIntent.class}, content);
            invoke(b, cb, "setOngoing", new Class<?>[]{boolean.class}, playing);
            invoke(b, cb, "setOnlyAlertOnce", new Class<?>[]{boolean.class}, true);

            if (Api.has(21)) {
                invoke(b, cb, "setVisibility", new Class<?>[]{int.class}, Api.VISIBILITY_PUBLIC);
                invoke(b, cb, "setCategory", new Class<?>[]{String.class}, Api.CATEGORY_TRANSPORT);
                if (largeIcon != null) {
                    invoke(b, cb, "setLargeIcon", new Class<?>[]{Bitmap.class}, largeIcon);
                }
            }
            if (Api.has(16)) {
                invoke(b, cb, "setPriority", new Class<?>[]{int.class}, Api.PRIORITY_LOW);
            }

            // action 按钮：16+ 用 Action.Builder；11-15 用旧式 addAction(int,CharSequence,PendingIntent)
            if (actionIcons != null && actionLabels != null && actionInts != null) {
                int n = Math.min(actionIcons.length, Math.min(actionLabels.length, actionInts.length));
                for (int i = 0; i < n; i++) {
                    if (Api.has(16)) {
                        Object action = buildAction(actionIcons[i], actionLabels[i], actionInts[i]);
                        if (action != null) {
                            Class<?> actionCls = Class.forName("android.app.Notification$Action");
                            invoke(b, cb, "addAction", new Class<?>[]{actionCls}, action);
                        }
                    } else {
                        invoke(b, cb, "addAction",
                                new Class<?>[]{int.class, CharSequence.class, PendingIntent.class},
                                actionIcons[i], actionLabels[i], actionInts[i]);
                    }
                }
            }

            // MediaStyle（API 21）：关联媒体会话，紧凑视图显示前三按钮
            if (Api.has(21) && mediaToken != null) {
                try {
                    Class<?> ms = Class.forName("android.app.Notification$MediaStyle");
                    Object style = ms.getConstructor().newInstance();
                    invoke(style, ms, "setShowActionsInCompactView", new Class<?>[]{int[].class},
                            new int[]{0, 1, 2});
                    invoke(style, ms, "setMediaSession", new Class<?>[]{mediaToken.getClass()}, mediaToken);
                    Class<?> styleCls = Class.forName("android.app.Notification$Style");
                    invoke(b, cb, "setStyle", new Class<?>[]{styleCls}, style);
                } catch (Throwable ignored) {}
            }

            return (Notification) invoke(b, cb, "build", new Class<?>[]{});
        } catch (Throwable t) {
            return null;
        }
    }

    private static Object buildAction(int icon, CharSequence label, PendingIntent pi) {
        try {
            Class<?> ab = Class.forName("android.app.Notification$Action$Builder");
            Constructor<?> k = ab.getConstructor(int.class, CharSequence.class, PendingIntent.class);
            Object builder = k.newInstance(icon, label, pi);
            Method build = ab.getMethod("build");
            return build.invoke(builder);
        } catch (Throwable t) {
            return null;
        }
    }

    private static Object invoke(Object target, Class<?> targetCls, String name, Class<?>[] sig, Object... args) {
        try {
            Method m = targetCls.getMethod(name, sig);
            return m.invoke(target, args);
        } catch (Throwable t) {
            return null;
        }
    }

    /** 通知渠道创建（API 26+），反射实现。 */
    public static void createChannel(Context ctx, NotificationManagerHolder nm, String id,
                                     CharSequence name, CharSequence desc) {
        if (!Api.has(26)) return;
        try {
            Class<?> chCls = Class.forName("android.app.NotificationChannel");
            Constructor<?> k = chCls.getConstructor(String.class, CharSequence.class, int.class);
            Object ch = k.newInstance(id, name, Api.IMPORTANCE_LOW);
            invoke(ch, chCls, "setDescription", new Class<?>[]{CharSequence.class}, desc);
            invoke(ch, chCls, "setShowBadge", new Class<?>[]{boolean.class}, false);
            Object manager = nm.get();
            if (manager != null) {
                invoke(manager, manager.getClass(), "createNotificationChannel",
                        new Class<?>[]{chCls}, ch);
            }
        } catch (Throwable ignored) {}
    }

    /** NotificationManager 的简单持有者，避免在 compat 层签名里出现高版本类型。 */
    public interface NotificationManagerHolder {
        Object get();
    }
}
