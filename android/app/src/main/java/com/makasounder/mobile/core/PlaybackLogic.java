package com.makasounder.mobile.core;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;

/**
 * 播放模式与列表排序，参照通用播放逻辑实现 src/app.cpp：
 *   播放模式 0 顺序 1 单曲循环 2 随机 3 伪随机（iPod 风格智能洗牌，避开最近播放）
 *   排序模式 0 自定义 1 字典序（标题、艺术家） 2 随机
 * 手动上一首/下一首永远按当前列表顺序走，不受播放模式影响。
 */
public final class PlaybackLogic {
    public static final int PLAY_SEQUENTIAL = 0;
    public static final int PLAY_REPEAT_ONE = 1;
    public static final int PLAY_SHUFFLE = 2;
    public static final int PLAY_PSEUDO_RANDOM = 3;

    public static final int SORT_CUSTOM = 0;
    public static final int SORT_LEXICO = 1;
    public static final int SORT_RANDOM = 2;

    public static final int RECENT_HISTORY_LIMIT = 30;

    private PlaybackLogic() {}

    /** 32 位 LCG，返回 state >>> 8（与 C++ unsigned NextRandom 完全一致）。 */
    public static long nextRandom(long[] stateRef) {
        long state = stateRef[0] & 0xFFFFFFFFL;
        state = (state * 1664525L + 1013904223L) & 0xFFFFFFFFL;
        stateRef[0] = state;
        return state >>> 8;
    }

    public static void addRecentHistory(List<Integer> recentHistory, int index) {
        if (index < 0) return;
        for (int i = 0; i < recentHistory.size(); i++) {
            if (recentHistory.get(i) == index) {
                recentHistory.remove(i);
                break;
            }
        }
        recentHistory.add(0, index);
        while (recentHistory.size() > RECENT_HISTORY_LIMIT) {
            recentHistory.remove(recentHistory.size() - 1);
        }
    }

    public static long runtimeSeed(int currentIndex, boolean plusOne) {
        long ticks = System.currentTimeMillis() & 0xFFFFFFFFL;
        long time = System.currentTimeMillis() / 1000L;
        long idx = plusOne ? (currentIndex + 1) : currentIndex;
        return (ticks ^ (time << 32)) ^ ((idx * 2654435761L) & 0xFFFFFFFFL);
    }

    /**
     * 自动切歌时选择下一首索引（对应 PickNextIndex）。
     * manual=true 时单曲循环不生效（手动下一首按列表走）。
     */
    public static int pickNextIndex(int playMode, int currentIndex, int count,
                                    List<Integer> recentHistory, long seed, boolean manual) {
        if (count <= 0) return -1;
        if (playMode == PLAY_REPEAT_ONE && !manual) return currentIndex;
        if (playMode == PLAY_SEQUENTIAL || playMode == PLAY_REPEAT_ONE) {
            int next = currentIndex + 1;
            return next >= count ? 0 : next;
        }
        if (playMode == PLAY_SHUFFLE) {
            if (count == 1) return 0;
            long[] state = new long[]{seed ^ ((currentIndex * 2654435761L) & 0xFFFFFFFFL)};
            for (int attempt = 0; attempt < 32; attempt++) {
                int candidate = (int) (nextRandom(state) % count);
                if (candidate != currentIndex) return candidate;
            }
            return (currentIndex + 1) % count;
        }
        // 伪随机（iPod 智能洗牌）
        if (count == 1) return 0;
        long[] state = new long[]{seed ^ (((currentIndex + 1) * 2654435761L) & 0xFFFFFFFFL)};
        long bestScore = -1;
        int best = (currentIndex + 1) % count;
        int probes = Math.min(count * 3, 200);
        for (int attempt = 0; attempt < probes; attempt++) {
            int candidate = (int) (nextRandom(state) % count);
            if (candidate == currentIndex) continue;
            long score = 0;
            boolean seen = false;
            for (int k = 0; k < recentHistory.size(); k++) {
                if (recentHistory.get(k) == candidate) {
                    seen = true;
                    long recency = recentHistory.size() - k;
                    score -= recency * 1000;
                    break;
                }
            }
            if (!seen) score += 100000;
            score += nextRandom(state) % 1000;
            if (score > bestScore) {
                bestScore = score;
                best = candidate;
            }
        }
        return best;
    }

    /** 手动“下一首 / 上一首”：永远按当前列表顺序走（对应 PlayNext / PlayPrev）。 */
    public static int manualNextIndex(int currentIndex, int count) {
        if (count <= 0) return -1;
        int next = currentIndex + 1;
        return next >= count ? 0 : next;
    }

    public static int manualPrevIndex(int currentIndex, int count) {
        if (count <= 0) return -1;
        int prev = currentIndex - 1;
        return prev < 0 ? count - 1 : prev;
    }

    /** 应用排序模式，直接修改 playlist。返回排序后的列表。 */
    public static List<Track> applySort(List<Track> playlist, int sortMode, long seed) {
        if (sortMode == SORT_RANDOM) {
            long[] state = new long[]{seed};
            int n = playlist.size();
            List<Integer> order = new ArrayList<Integer>(n);
            for (int i = 0; i < n; i++) order.add(i);
            for (int i = n; i > 1; i--) {
                int j = (int) (nextRandom(state) % i);
                Integer tmp = order.get(i - 1);
                order.set(i - 1, order.get(j));
                order.set(j, tmp);
            }
            List<Track> sorted = new ArrayList<Track>(n);
            for (int idx : order) sorted.add(playlist.get(idx));
            playlist.clear();
            playlist.addAll(sorted);
        } else if (sortMode == SORT_LEXICO) {
            Collections.sort(playlist, new Comparator<Track>() {
                public int compare(Track a, Track b) {
                    String ta = Utilities.toLower(a.displayTitle());
                    String tb = Utilities.toLower(b.displayTitle());
                    int c = ta.compareTo(tb);
                    if (c != 0) return c;
                    return Utilities.toLower(a.displayArtist()).compareTo(Utilities.toLower(b.displayArtist()));
                }
            });
        }
        return playlist;
    }
}
