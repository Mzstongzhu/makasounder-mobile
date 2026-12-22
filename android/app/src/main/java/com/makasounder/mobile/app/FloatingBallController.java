package com.makasounder.mobile.app;

import com.makasounder.mobile.compat.Api;

import android.app.AlertDialog;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

/**
 * 悬浮歌词球：参照实现 ui_float.cpp 的理念。
 *  - 置顶无标题栏小窗，拖到屏幕边缘松手后约 240ms 缓动收成圆形封面球；
 *  - 点击球临时展开，数秒后自动缩回；把球拖离边缘则保留展开；
 *  - 长按弹出菜单：返回主界面 / 展开收起 / 贴边缩略开关 / 重置位置 / 退出。
 * 使用系统 WindowManager 覆盖层（旧系统 TYPE_PHONE，Android 8+ TYPE_APPLICATION_OVERLAY）。
 */
public final class FloatingBallController implements PlayerEngine.Listener {
    private static FloatingBallController instance;

    private final Context ctx;
    private final PlayerEngine player;
    private final Settings settings;
    private final WindowManager wm;
    private final Handler main = new Handler(Looper.getMainLooper());

    private FrameLayout root;
    private CoverView cover;
    private LinearLayout infoPanel;
    private TextView titleView;
    private TextView artistView;
    private TextView lyricView;
    private Button prevBtn;
    private Button playBtn;
    private Button nextBtn;
    private TextView shrinkBtn;
    private WindowManager.LayoutParams lp;

    private boolean shown = false;
    private boolean compact = false;
    private boolean animating = false;
    private int compactSize;
    private int expandedW;
    private int expandedH;
    private int coverSize;
    private float density;

    private int screenW;
    private int screenH;
    private Runnable peekCollapse;
    private final Runnable ticker = new Runnable() {
        public void run() {
            if (!shown) return;
            refreshTexts();
            if (!compact && !animating) main.postDelayed(this, 500);
        }
    };

    private float downRawX, downRawY;
    private float dropRawX, dropRawY;
    private int startX, startY;
    private boolean dragging;
    private static final int EDGE_NONE = 0;
    private static final int EDGE_LEFT = 1;
    private static final int EDGE_RIGHT = 2;
    private static final int EDGE_TOP = 3;
    private static final int EDGE_BOTTOM = 4;

    private FloatingBallController(Context context) {
        this.ctx = context.getApplicationContext();
        MakaApp app = MakaApp.get(this.ctx);
        this.player = app.player;
        this.settings = app.settings;
        this.wm = (WindowManager) this.ctx.getSystemService(Context.WINDOW_SERVICE);
        this.density = this.ctx.getResources().getDisplayMetrics().density;
        this.compactSize = dp(64);
        this.expandedW = dp(300);
        this.expandedH = dp(108);
        this.coverSize = dp(56);
    }

    public static synchronized FloatingBallController get(Context ctx) {
        if (instance == null) instance = new FloatingBallController(ctx);
        return instance;
    }

    public static boolean canDrawOverlay(Context ctx) {
        return Api.canDrawOverlays(ctx);
    }

    public static void requestOverlayPermission(Context ctx) {
        if (Api.has(23)) {
            try {
                Intent i = new Intent(Api.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:" + ctx.getPackageName()));
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                ctx.startActivity(i);
            } catch (Throwable t) {
                Toast.makeText(ctx, "请在系统设置中开启“显示在其他应用上层”权限", Toast.LENGTH_LONG).show();
            }
        }
    }

    private int dp(int v) {
        return (int) (v * density + 0.5f);
    }

    private void updateScreenSize() {
        DisplayMetrics dm = ctx.getResources().getDisplayMetrics();
        screenW = dm.widthPixels;
        screenH = dm.heightPixels;
    }

    public boolean isShown() { return shown; }

    public boolean show() {
        if (shown) {
            root.setVisibility(View.VISIBLE);
            refreshAll();
            return true;
        }
        if (!canDrawOverlay(ctx)) {
            requestOverlayPermission(ctx);
            return false;
        }
        updateScreenSize();
        buildViews();
        lp = new WindowManager.LayoutParams();
        if (Api.has(26)) lp.type = Api.TYPE_APPLICATION_OVERLAY;
        else lp.type = WindowManager.LayoutParams.TYPE_PHONE;
        lp.format = android.graphics.PixelFormat.TRANSLUCENT;
        lp.flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS;
        lp.gravity = Gravity.TOP | Gravity.LEFT;
        compact = settings.floatCompact;
        int w = compact ? compactSize : expandedW;
        int h = compact ? compactSize : expandedH;
        lp.width = w;
        lp.height = h;
        if (settings.hasFloatPos) {
            lp.x = settings.floatX;
            lp.y = settings.floatY;
        } else {
            lp.x = screenW - w;
            lp.y = screenH / 3;
        }
        clampPosition();
        try {
            wm.addView(root, lp);
        } catch (Throwable t) {
            Toast.makeText(ctx, "无法显示悬浮窗：" + t.getMessage(), Toast.LENGTH_LONG).show();
            return false;
        }
        shown = true;
        player.addListener(this);
        applyLayout(compact);
        refreshAll();
        main.removeCallbacks(ticker);
        main.post(ticker);
        PlaybackService.refreshFloatState();
        return true;
    }

    public void hide() {
        if (!shown) return;
        main.removeCallbacks(ticker);
        main.removeCallbacks(peekCollapse);
        player.removeListener(this);
        try { wm.removeView(root); } catch (Throwable ignored) {}
        shown = false;
        PlaybackService.refreshFloatState();
    }

    public boolean isCompact() { return compact; }

    // ------------------------------------------------------------ view building

    private void buildViews() {
        root = new FrameLayout(ctx);
        root.setClipChildren(false);

        cover = new CoverView(ctx);
        infoPanel = new LinearLayout(ctx);
        infoPanel.setOrientation(LinearLayout.VERTICAL);
        infoPanel.setPadding(dp(6), dp(8), dp(10), dp(6));

        LinearLayout topRow = new LinearLayout(ctx);
        topRow.setOrientation(LinearLayout.VERTICAL);
        titleView = new TextView(ctx);
        titleView.setTextSize(14);
        titleView.setTextColor(0xFF222222);
        titleView.setSingleLine(true);
        titleView.setEllipsize(TextUtils.TruncateAt.END);
        artistView = new TextView(ctx);
        artistView.setTextSize(11);
        artistView.setTextColor(0xFF777777);
        artistView.setSingleLine(true);
        artistView.setEllipsize(TextUtils.TruncateAt.END);
        lyricView = new TextView(ctx);
        lyricView.setTextSize(12);
        lyricView.setTextColor(0xFF3A6EA5);
        lyricView.setSingleLine(true);
        lyricView.setEllipsize(TextUtils.TruncateAt.END);
        topRow.addView(titleView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        topRow.addView(artistView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        topRow.addView(lyricView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        LinearLayout buttons = new LinearLayout(ctx);
        buttons.setOrientation(LinearLayout.HORIZONTAL);
        prevBtn = smallButton("上一首");
        playBtn = smallButton("播放");
        nextBtn = smallButton("下一首");
        buttons.addView(prevBtn);
        buttons.addView(playBtn);
        buttons.addView(nextBtn);
        topRow.addView(buttons);

        infoPanel.addView(topRow, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        root.addView(cover);
        root.addView(infoPanel);

        // 缩小按钮：右上角半透明圆形按钮，点击立刻贴边收成半透明封面球
        shrinkBtn = new TextView(ctx);
        shrinkBtn.setText("−");
        shrinkBtn.setTextSize(18);
        shrinkBtn.setTextColor(0xFFFFFFFF);
        shrinkBtn.setGravity(Gravity.CENTER);
        shrinkBtn.setIncludeFontPadding(false);
        shrinkBtn.setContentDescription("缩小为悬浮球");
        GradientDrawable shrinkBg = new GradientDrawable();
        shrinkBg.setShape(GradientDrawable.OVAL);
        shrinkBg.setColor(0x66222222);
        shrinkBtn.setBackgroundDrawable(shrinkBg);
        FrameLayout.LayoutParams shrinkLp = new FrameLayout.LayoutParams(
                dp(26), dp(26), Gravity.TOP | Api.GRAVITY_END);
        shrinkLp.topMargin = dp(5);
        shrinkLp.rightMargin = dp(5);
        root.addView(shrinkBtn, shrinkLp);
        shrinkBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                if (shown && !compact && !animating) collapseToEdge();
            }
        });

        prevBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { player.playPrev(); }
        });
        playBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { player.togglePlayPause(); }
        });
        nextBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { player.playNextManual(); }
        });

        View.OnTouchListener drag = new View.OnTouchListener() {
            public boolean onTouch(View v, MotionEvent e) {
                return handleTouch(v, e);
            }
        };
        root.setOnTouchListener(drag);
        cover.setOnTouchListener(drag);
        titleView.setOnTouchListener(drag);
        artistView.setOnTouchListener(drag);
        lyricView.setOnTouchListener(drag);
        topRow.setOnTouchListener(drag);

        View.OnLongClickListener menu = new View.OnLongClickListener() {
            public boolean onLongClick(View v) {
                showMenu();
                return true;
            }
        };
        root.setOnLongClickListener(menu);
        cover.setOnLongClickListener(menu);
        titleView.setOnLongClickListener(menu);
        artistView.setOnLongClickListener(menu);
    }

    private Button smallButton(String text) {
        Button b = new Button(ctx);
        b.setText(text);
        b.setTextSize(11);
        Api.setAllCaps(b, false);
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, dp(34), 1f);
        p.setMargins(dp(2), dp(2), dp(2), 0);
        b.setLayoutParams(p);
        b.setPadding(0, 0, 0, 0);
        b.setMinWidth(0);
        b.setMinimumWidth(0);
        b.setMinHeight(0);
        b.setMinimumHeight(0);
        return b;
    }

    // ------------------------------------------------------------ layout & animation

    private void applyLayout(boolean compactMode) {
        if (root == null) return;
        FrameLayout.LayoutParams coverLp;
        if (compactMode) {
            infoPanel.setVisibility(View.GONE);
            if (shrinkBtn != null) shrinkBtn.setVisibility(View.GONE);
            ViewGroup.LayoutParams cur = root.getLayoutParams();
            if (cur != null) {
                cur.width = compactSize;
                cur.height = compactSize;
            }
            coverLp = new FrameLayout.LayoutParams(compactSize, compactSize);
            root.setBackgroundColor(Color.TRANSPARENT);
        } else {
            infoPanel.setVisibility(View.VISIBLE);
            if (shrinkBtn != null) shrinkBtn.setVisibility(View.VISIBLE);
            ViewGroup.LayoutParams cur = root.getLayoutParams();
            if (cur != null) {
                cur.width = expandedW;
                cur.height = expandedH;
            }
            GradientDrawable bg = new GradientDrawable();
            bg.setColor(0xFFFFFFFF);
            bg.setCornerRadius(dp(14));
            bg.setStroke(Math.max(1, dp(1)), 0xFFD0D0D0);
            root.setBackgroundDrawable(bg);
            coverLp = new FrameLayout.LayoutParams(coverSize, coverSize);
            coverLp.leftMargin = dp(8);
            coverLp.topMargin = (expandedH - coverSize) / 2;
            FrameLayout.LayoutParams infoLp = new FrameLayout.LayoutParams(
                    expandedW - coverSize - dp(46), expandedH);
            infoLp.leftMargin = coverSize + dp(14);
            infoPanel.setLayoutParams(infoLp);
        }
        cover.setLayoutParams(coverLp);
        cover.setCompactStyle(compactMode);
        if (shown && lp != null) {
            try { wm.updateViewLayout(root, lp); } catch (Throwable ignored) {}
        }
    }

    private void animateTo(final boolean toCompact, final int targetX, final int targetY, final boolean persist) {
        if (root == null || lp == null || animating) return;
        animating = true;
        main.removeCallbacks(peekCollapse);
        infoPanel.setVisibility(View.GONE);
        final int startX = lp.x, startY = lp.y, startW = lp.width, startH = lp.height;
        final int endW = toCompact ? compactSize : expandedW;
        final int endH = toCompact ? compactSize : expandedH;
        com.makasounder.mobile.compat.Anim.easeOut(main, 240,
                new com.makasounder.mobile.compat.Anim.Step() {
                    public void onStep(float eased) {
                        lp.width = Math.round(startW + (endW - startW) * eased);
                        lp.height = Math.round(startH + (endH - startH) * eased);
                        lp.x = Math.round(startX + (targetX - startX) * eased);
                        lp.y = Math.round(startY + (targetY - startY) * eased);
                        try { wm.updateViewLayout(root, lp); } catch (Throwable ignored) {}
                    }
                },
                new com.makasounder.mobile.compat.Anim.End() {
                    public void onEnd() {
                        animating = false;
                        compact = toCompact;
                        lp.x = targetX;
                        lp.y = targetY;
                        applyLayout(compact);
                        if (persist) {
                            settings.floatCompact = compact;
                            settings.hasFloatPos = true;
                            settings.floatX = lp.x;
                            settings.floatY = lp.y;
                            settings.save();
                        }
                        refreshAll();
                        main.removeCallbacks(ticker);
                        main.post(ticker);
                        PlaybackService.refreshFloatState();
                    }
                });
    }

    private void clampPosition() {
        int w = lp.width > 0 ? lp.width : (compact ? compactSize : expandedW);
        int h = lp.height > 0 ? lp.height : (compact ? compactSize : expandedH);
        if (lp.x < 0) lp.x = 0;
        if (lp.y < 0) lp.y = 0;
        if (lp.x + w > screenW) lp.x = Math.max(0, screenW - w);
        if (lp.y + h > screenH) lp.y = Math.max(0, screenH - h);
    }

    // ------------------------------------------------------------ touch / drag / snap

    private boolean handleTouch(View v, MotionEvent e) {
        if (animating || lp == null) return false;
        switch (e.getAction()) {
            case MotionEvent.ACTION_DOWN:
                main.removeCallbacks(peekCollapse);
                downRawX = e.getRawX();
                downRawY = e.getRawY();
                startX = lp.x;
                startY = lp.y;
                dragging = false;
                return true;
            case MotionEvent.ACTION_MOVE: {
                float dx = e.getRawX() - downRawX;
                float dy = e.getRawY() - downRawY;
                float slop = 6 * density;
                if (!dragging && (Math.abs(dx) > slop || Math.abs(dy) > slop)) dragging = true;
                if (dragging) {
                    lp.x = startX + (int) dx;
                    lp.y = startY + (int) dy;
                    try { wm.updateViewLayout(root, lp); } catch (Throwable ignored) {}
                }
                return true;
            }
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_CANCEL:
                dropRawX = e.getRawX();
                dropRawY = e.getRawY();
                if (dragging) {
                    dragging = false;
                    handleDrop();
                } else {
                    handleTap();
                }
                return true;
            default:
                break;
        }
        return false;
    }

    /** 判断窗口是否贴近屏幕边缘（阈值 16dp，对应 NearEdge）。 */
    private boolean nearEdge() {
        int threshold = dp(16);
        int w = lp.width, h = lp.height;
        int dl = Math.abs(lp.x);
        int dr = Math.abs(screenW - (lp.x + w));
        int dt = Math.abs(lp.y);
        int db = Math.abs(screenH - (lp.y + h));
        int best = Math.min(Math.min(dl, dr), Math.min(dt, db));
        return best <= threshold;
    }

    /**
     * 松手时判断是否“靠边”：左右任意半边都生效。
     * 既接受窗口本身贴边（28dp 内），也接受手指拖到屏幕左右边缘（48dp 内），
     * 优先吸附左右边缘，其次才是上下边缘。
     */
    private int detectEdge() {
        int winTh = dp(28);
        int ptrTh = dp(48);
        float px = dropRawX, py = dropRawY;
        boolean hasPtr = px > 0 && py > 0;
        boolean left = lp.x <= winTh || (hasPtr && px <= ptrTh);
        boolean right = (screenW - (lp.x + lp.width)) <= winTh || (hasPtr && px >= screenW - ptrTh);
        if (left || right) {
            if (left && right) {
                if (hasPtr && Math.abs(px - screenW / 2f) > dp(6)) {
                    return px < screenW / 2f ? EDGE_LEFT : EDGE_RIGHT;
                }
                return (lp.x + lp.width / 2) < screenW / 2 ? EDGE_LEFT : EDGE_RIGHT;
            }
            return left ? EDGE_LEFT : EDGE_RIGHT;
        }
        boolean top = lp.y <= winTh || (hasPtr && py <= ptrTh);
        boolean bottom = (screenH - (lp.y + lp.height)) <= winTh || (hasPtr && py >= screenH - ptrTh);
        if (top || bottom) {
            if (top && bottom) {
                return (lp.y + lp.height / 2) < screenH / 2 ? EDGE_TOP : EDGE_BOTTOM;
            }
            return top ? EDGE_TOP : EDGE_BOTTOM;
        }
        return EDGE_NONE;
    }

    private void handleDrop() {
        if (settings.snapEnabled) {
            int edge = detectEdge();
            if (edge != EDGE_NONE) {
                int cx = lp.x + lp.width / 2;
                int cy = lp.y + lp.height / 2;
                int tx = lp.x, ty = lp.y;
                switch (edge) {
                    case EDGE_LEFT:
                        tx = 0;
                        ty = cy - compactSize / 2;
                        break;
                    case EDGE_RIGHT:
                        tx = screenW - compactSize;
                        ty = cy - compactSize / 2;
                        break;
                    case EDGE_TOP:
                        ty = 0;
                        tx = cx - compactSize / 2;
                        break;
                    case EDGE_BOTTOM:
                        ty = screenH - compactSize;
                        tx = cx - compactSize / 2;
                        break;
                    default:
                        break;
                }
                if (tx < 0) tx = 0;
                if (ty < 0) ty = 0;
                if (tx > screenW - compactSize) tx = screenW - compactSize;
                if (ty > screenH - compactSize) ty = screenH - compactSize;
                if (!compact || tx != lp.x || ty != lp.y) {
                    animateTo(true, tx, ty, true);
                } else {
                    // 已经是贴边圆球：只保存位置
                    settings.floatCompact = true;
                    settings.hasFloatPos = true;
                    settings.floatX = lp.x;
                    settings.floatY = lp.y;
                    settings.save();
                    refreshAll();
                }
                return;
            }
        }
        // 拖离边缘：保持/恢复展开
        if (compact) {
            clampPosition();
            int tx = Math.max(0, Math.min(lp.x, screenW - expandedW));
            int ty = Math.max(0, Math.min(lp.y, screenH - expandedH));
            animateTo(false, tx, ty, true);
            return;
        }
        clampPosition();
        try { wm.updateViewLayout(root, lp); } catch (Throwable ignored) {}
        settings.floatCompact = false;
        settings.hasFloatPos = true;
        settings.floatX = lp.x;
        settings.floatY = lp.y;
        settings.save();
        PlaybackService.refreshFloatState();
    }

    private void handleTap() {
        if (compact) {
            // 点击圆球临时展开，几秒后自动缩回（对应悬停临时展开、移开缩回）
            expandTemporarily();
        }
        // 展开状态下点击空白处不再自动缩回，避免误触；可用缩小按钮或通知栏收起。
    }

    private boolean isDocked() {
        return settings.floatCompact || nearEdge();
    }

    private void expandTemporarily() {
        if (animating) return;
        int tx = lp.x;
        if (tx + expandedW > screenW) tx = screenW - expandedW;
        if (tx < 0) tx = 0;
        int ty = lp.y;
        if (ty + expandedH > screenH) ty = screenH - expandedH - dp(4);
        if (ty < 0) ty = 0;
        final int finalTx = tx, finalTy = ty;
        animateTo(false, tx, ty, false);
        main.postDelayed(peekCollapse = new Runnable() {
            public void run() {
                if (!shown || animating || !compact && !isDocked()) return;
                // 自动缩回最近的边缘
                int cx = finalTx < screenW / 2 ? 0 : screenW - compactSize;
                int cy = Math.max(0, Math.min(finalTy, screenH - compactSize));
                animateTo(true, cx, cy, true);
            }
        }, 4500);
    }

    private void collapseToEdge() {
        if (root == null || lp == null) return;
        if (animating) {
            main.postDelayed(new Runnable() {
                public void run() { collapseToEdge(); }
            }, 260);
            return;
        }
        int cx = (lp.x + lp.width / 2) < screenW / 2 ? 0 : screenW - compactSize;
        int cy = Math.max(0, Math.min(lp.y, screenH - compactSize));
        animateTo(true, cx, cy, true);
    }

    /** 通知栏“解锁悬浮球”：把圆球（或隐藏状态）展开为完整悬浮窗并保持展开。 */
    public void unlock() {
        if (!shown) {
            if (!show()) return;
        }
        if (root == null || lp == null) return;
        if (animating) {
            main.postDelayed(new Runnable() {
                public void run() { unlock(); }
            }, 260);
            return;
        }
        if (compact) {
            int tx = lp.x;
            if (tx + expandedW > screenW) tx = screenW - expandedW;
            if (tx < 0) tx = 0;
            int ty = lp.y;
            if (ty + expandedH > screenH) ty = screenH - expandedH;
            if (ty < 0) ty = 0;
            animateTo(false, tx, ty, true);
        } else {
            refreshAll();
            PlaybackService.refreshFloatState();
        }
    }

    /** 通知栏“缩为悬浮球”：把展开的悬浮窗收成贴边半透明圆球。 */
    public void collapse() {
        if (!shown || root == null) return;
        if (animating) {
            main.postDelayed(new Runnable() {
                public void run() { collapse(); }
            }, 260);
            return;
        }
        if (!compact) collapseToEdge();
        else PlaybackService.refreshFloatState();
    }

    // ------------------------------------------------------------ menu

    private void showMenu() {
        main.removeCallbacks(peekCollapse);
        final String[] items = new String[]{
                "返回主界面",
                compact ? "展开悬浮窗" : "收为小窗",
                (settings.snapEnabled ? "✓ " : "  ") + "拖动到边缘自动缩略",
                "重置位置",
                "退出 MAKASOUNDER"
        };
        new AlertDialog.Builder(ctx)
                .setTitle("MAKASOUNDER 悬浮窗")
                .setItems(items, new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int which) {
                        switch (which) {
                            case 0: {
                                Intent i = new Intent(ctx, MainActivity.class);
                                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
                                ctx.startActivity(i);
                                break;
                            }
                            case 1:
                                if (compact) unlock();
                                else collapseToEdge();
                                break;
                            case 2:
                                settings.snapEnabled = !settings.snapEnabled;
                                settings.save();
                                if (!settings.snapEnabled && compact) {
                                    int tx = Math.max(0, Math.min(lp.x, screenW - expandedW));
                                    int ty = Math.max(0, Math.min(lp.y, screenH - expandedH));
                                    animateTo(false, tx, ty, true);
                                }
                                break;
                            case 3:
                                settings.hasFloatPos = true;
                                settings.floatX = dp(16);
                                settings.floatY = screenH / 4;
                                settings.save();
                                animateTo(false, settings.floatX, settings.floatY, true);
                                break;
                            case 4:
                                hide();
                                player.stopPlaybackInternal();
                                try { ctx.stopService(new Intent(ctx, PlaybackService.class)); } catch (Throwable ignored) {}
                                System.exit(0);
                                break;
                            default:
                                break;
                        }
                    }
                }).show();
    }

    // ------------------------------------------------------------ refresh

    private void refreshAll() {
        if (!shown || root == null) return;
        refreshTexts();
        cover.setBitmap(player.getArtwork());
    }

    private void refreshTexts() {
        if (!shown || root == null) return;
        String title = player.currentTitle();
        titleView.setText(title == null || title.isEmpty() ? "MAKASOUNDER" : title);
        artistView.setText(player.currentArtist());
        lyricView.setText(player.currentLyricText());
        playBtn.setText(player.isPlaying() ? "暂停" : "播放");
        cover.setBitmap(player.getArtwork());
    }

    @Override
    public void onPlayerChanged(int flags) {
        main.post(new Runnable() {
            public void run() { refreshAll(); }
        });
    }

    // ------------------------------------------------------------ circular cover view

    public static final class CoverView extends View {
        private Bitmap bitmap;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private BitmapShader shader;
        private final Matrix matrix = new Matrix();
        private final RectF dest = new RectF();
        private final Paint notePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint ringPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private boolean compactStyle = false;

        public CoverView(Context context) {
            super(context);
            bgPaint.setColor(0xFFE8E8E8);
            notePaint.setColor(0xFFAAAAAA);
            notePaint.setTextAlign(Paint.Align.CENTER);
            ringPaint.setStyle(Paint.Style.STROKE);
            ringPaint.setColor(0x80FFFFFF);
        }

        public void setCompactStyle(boolean c) {
            if (compactStyle == c) return;
            compactStyle = c;
            invalidate();
        }

        public void setBitmap(Bitmap b) {
            if (bitmap == b) return;
            bitmap = b;
            rebuild();
            invalidate();
        }

        @Override
        protected void onSizeChanged(int w, int h, int oldw, int oldh) {
            super.onSizeChanged(w, h, oldw, oldh);
            rebuild();
        }

        private void rebuild() {
            int w = getWidth(), h = getHeight();
            if (bitmap == null || bitmap.isRecycled() || w <= 0 || h <= 0) {
                shader = null;
                return;
            }
            int size = Math.min(w, h);
            float scale = Math.max((float) size / bitmap.getWidth(), (float) size / bitmap.getHeight());
            float dw = bitmap.getWidth() * scale;
            float dh = bitmap.getHeight() * scale;
            matrix.reset();
            matrix.setScale(scale, scale);
            matrix.postTranslate((size - dw) / 2f, (size - dh) / 2f);
            shader = new BitmapShader(bitmap, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
            shader.setLocalMatrix(matrix);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            int w = getWidth(), h = getHeight();
            int size = Math.min(w, h);
            float cx = w / 2f, cy = h / 2f;
            float stroke = compactStyle ? Math.max(1f, size * 0.035f) : 0f;
            float r = size / 2f - stroke;
            if (r < 0) r = 0;
            if (shader != null) {
                paint.setShader(shader);
                // 缩略成圆球时半透明（约 70% 不透明度），展开时完全不透明
                paint.setAlpha(compactStyle ? 180 : 255);
                canvas.drawCircle(cx, cy, r, paint);
            } else {
                bgPaint.setColor(compactStyle ? 0x99E8E8E8 : 0xFFE8E8E8);
                canvas.drawCircle(cx, cy, r, bgPaint);
                notePaint.setAlpha(compactStyle ? 170 : 255);
                notePaint.setTextSize(size * 0.4f);
                canvas.drawText("♪", cx, cy + size * 0.14f, notePaint);
            }
            if (compactStyle) {
                ringPaint.setStrokeWidth(stroke);
                canvas.drawCircle(cx, cy, size / 2f - stroke / 2f, ringPaint);
            }
        }
    }
}
