package com.makasounder.mobile.compat;

import android.os.Handler;

/**
 * 轻量补间动画（API 1）：用 Handler 逐帧回调实现 ease-out，替代 API 11 的
 * ValueAnimator，让悬浮球贴边缩略动画在 Android 2.2 上也能工作。
 */
public final class Anim {
    private Anim() {}

    public interface Step { void onStep(float t); }
    public interface End { void onEnd(); }

    /**
     * @param duration 时长毫秒
     * @param step     每帧回调，t 为 0→1 的 ease-out 进度
     * @param end      结束回调（可为 null）
     */
    public static void easeOut(final Handler handler, long duration, final Step step, final End end) {
        final long start = System.currentTimeMillis();
        final long dur = duration <= 0 ? 1 : duration;
        handler.post(new Runnable() {
            public void run() {
                long elapsed = System.currentTimeMillis() - start;
                float t = elapsed / (float) dur;
                if (t >= 1f) {
                    step.onStep(1f);
                    if (end != null) end.onEnd();
                } else {
                    float eased = (float) (1.0 - Math.pow(1.0 - t, 3.0));
                    step.onStep(eased);
                    handler.postDelayed(this, 16);
                }
            }
        });
    }
}
