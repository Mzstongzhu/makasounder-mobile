package com.makasounder.mobile.compat;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;

import java.lang.reflect.Field;
import java.lang.reflect.Method;

/**
 * API 8 兼容层的核心工具：集中所有高版本常量与反射调用。
 *
 * 为什么需要它：Android 2.x 的 Dalvik 在【类加载时】验证类里所有方法引用的类型，
 * 只要方法体里出现 API 8 不存在的类（哪怕被 SDK_INT 分支保护），加载类就抛
 * VerifyError。因此主类一律不直接引用高版本类/常量，全部通过本类的反射或
 * 数字常量间接访问；本类自身只用 API 8 存在的类型（Context/Intent/反射）。
 */
public final class Api {
    private Api() {}

    // ---- 版本 ----
    public static int level() { return android.os.Build.VERSION.SDK_INT; }
    public static boolean has(int api) { return level() >= api; }

    // ---- 高版本常量：一律用查证过的字面量，避免静态引用高版本类字段 ----
    public static final int KEYCODE_HEADSETHOOK = 79;
    public static final int KEYCODE_MEDIA_NEXT = 87;
    public static final int KEYCODE_MEDIA_PREVIOUS = 88;
    public static final int KEYCODE_MEDIA_STOP = 86;
    public static final int KEYCODE_MEDIA_FAST_FORWARD = 90;
    public static final int KEYCODE_MEDIA_REWIND = 89;
    public static final int KEYCODE_MEDIA_PLAY_PAUSE = 85;
    public static final int KEYCODE_MEDIA_PLAY = 126;   // API 11+
    public static final int KEYCODE_MEDIA_PAUSE = 127;  // API 11+

    public static final int PENDING_INTENT_FLAG_IMMUTABLE = 0x04000000; // 67108864
    public static final int TYPE_APPLICATION_OVERLAY = 2038;
    public static final int GRAVITY_END = 8388613;
    public static final int GRAVITY_START = 8388611;
    public static final int STOP_FOREGROUND_DETACH = 2;
    public static final int STOP_FOREGROUND_REMOVE = 1;
    public static final int VISIBILITY_PUBLIC = 1;
    public static final String CATEGORY_TRANSPORT = "transport";
    public static final int PRIORITY_LOW = -1;
    public static final int IMPORTANCE_LOW = 2;
    public static final String ACTION_OPEN_DOCUMENT = "android.intent.action.OPEN_DOCUMENT";
    public static final String ACTION_OPEN_DOCUMENT_TREE = "android.intent.action.OPEN_DOCUMENT_TREE";
    public static final String EXTRA_ALLOW_MULTIPLE = "android.intent.extra.ALLOW_MULTIPLE";
    public static final String ACTION_MANAGE_OVERLAY_PERMISSION = "android.settings.action.MANAGE_OVERLAY_PERMISSION";
    public static final String PERM_READ_MEDIA_AUDIO = "android.permission.READ_MEDIA_AUDIO";
    public static final String PERM_READ_EXTERNAL_STORAGE = "android.permission.READ_EXTERNAL_STORAGE";
    public static final String PERM_POST_NOTIFICATIONS = "android.permission.POST_NOTIFICATIONS";
    public static final int PERMISSION_GRANTED = PackageManager.PERMISSION_GRANTED; // = -1, API 1 常量

    // ---- 反射工具（不引用任何高版本类） ----

    /** 取类的 static final int/String 常量（当不想写死字面量时）。 */
    public static int intField(String cls, String field, int fallback) {
        try {
            Class<?> c = Class.forName(cls);
            Field f = c.getField(field);
            return f.getInt(null);
        } catch (Throwable t) { return fallback; }
    }

    /** 取类的 static final String 常量（当不想写死字面量时）。 */
    public static String intFieldStr(String cls, String field, String fallback) {
        try {
            Class<?> c = Class.forName(cls);
            Field f = c.getField(field);
            Object v = f.get(null);
            return v instanceof String ? (String) v : fallback;
        } catch (Throwable t) { return fallback; }
    }

    /** 调用对象上的一个方法，参数与返回值都用 Object，规避编译期类型引用。 */
    public static Object call(Object target, String method, Class<?>[] sig, Object... args) {
        try {
            Method m = target.getClass().getMethod(method, sig);
            return m.invoke(target, args);
        } catch (Throwable t) { return null; }
    }

    /** 调用类的静态方法。 */
    public static Object callStatic(String cls, String method, Class<?>[] sig, Object... args) {
        try {
            Class<?> c = Class.forName(cls);
            Method m = c.getMethod(method, sig);
            return m.invoke(null, args);
        } catch (Throwable t) { return null; }
    }

    // ---- 常用能力的反射封装 ----

    /** android.provider.Settings.canDrawOverlays(Context)，API 23+；低版本视为已授权。 */
    public static boolean canDrawOverlays(Context ctx) {
        if (!has(23)) return true;
        Object r = callStatic("android.provider.Settings", "canDrawOverlays",
                new Class<?>[]{Context.class}, ctx);
        return r instanceof Boolean ? (Boolean) r : false;
    }

    /** Context.checkSelfPermission(String)，API 23+；低版本视为已授权。 */
    public static int checkSelfPermission(Context ctx, String perm) {
        if (!has(23)) return PERMISSION_GRANTED;
        Object r = call(ctx, "checkSelfPermission", new Class<?>[]{String.class}, perm);
        return r instanceof Integer ? (Integer) r : PERMISSION_GRANTED;
    }

    /** Activity.requestPermissions(String[],int)，API 23+；低版本什么也不做。 */
    public static void requestPermissions(Object activity, String[] perms, int req) {
        if (!has(23)) return;
        call(activity, "requestPermissions", new Class<?>[]{String[].class, int.class}, perms, req);
    }

    /** Context.startForegroundService(Intent)，API 26+；低版本回退 startService。 */
    public static void startService(Context ctx, Intent i, boolean foreground) {
        if (foreground && has(26)) {
            Object r = call(ctx, "startForegroundService", new Class<?>[]{Intent.class}, i);
            if (r == null) return;
        }
        ctx.startService(i);
    }

    /** PendingIntent.getForegroundService，API 26+；低版本回退 getService。 */
    public static Object pendingService(Context ctx, int req, Intent i, int flags, boolean foreground) {
        if (foreground && has(26)) {
            try {
                Class<?> pi = Class.forName("android.app.PendingIntent");
                Method m = pi.getMethod("getForegroundService",
                        new Class<?>[]{Context.class, int.class, Intent.class, int.class});
                return m.invoke(null, ctx, req, i, flags);
            } catch (Throwable ignored) {}
        }
        return android.app.PendingIntent.getService(ctx, req, i, flags);
    }

    /** ContentResolver.takePersistableUriPermission(Uri,int)，API 21+；低版本忽略。 */
    public static void takePersistableUri(Object resolver, Object uri, int flags) {
        if (!has(21)) return;
        try {
            Class<?> uric = Class.forName("android.net.Uri");
            Method m = resolver.getClass().getMethod("takePersistableUriPermission",
                    new Class<?>[]{uric, int.class});
            m.invoke(resolver, uri, flags);
        } catch (Throwable ignored) {}
    }

    /**
     * Service.stopForeground(int)，API 24+；低版本回退 stopForeground(boolean)。
     * 用反射调用 int 版本，避免主类引用 API 24 才有的重载。
     */
    public static void stopForeground(android.app.Service svc, int code) {
        if (has(24)) {
            call(svc, "stopForeground", new Class<?>[]{int.class}, code);
            return;
        }
        // API 8-23：DETACH=false（保留通知），REMOVE=true（移除通知）
        svc.stopForeground(code == STOP_FOREGROUND_REMOVE);
    }

    /** TextView.setAllCaps(boolean)，API 14+；低版本忽略（按钮默认大写来自主题，不影响功能）。 */
    public static void setAllCaps(Object view, boolean caps) {
        if (!has(14)) return;
        call(view, "setAllCaps", new Class<?>[]{boolean.class}, caps);
    }

    /** Intent.getClipData()，API 16+；低版本返回 null（用 getData() 兜底）。 */
    public static Object clipData(Intent intent) {
        if (!has(16)) return null;
        return call(intent, "getClipData", new Class<?>[]{});
    }
}
