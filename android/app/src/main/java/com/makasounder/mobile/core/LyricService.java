package com.makasounder.mobile.core;

import java.util.ArrayList;
import java.util.List;

/**
 * 歌词服务：歌词回退链
 * 内嵌同步歌词 -> 同名 .lrc -> 标题标签对应的 .lrc -> 内嵌纯文本
 * 与参考实现 src/lyrics.cpp 一致。
 */
public final class LyricService {
    public interface SidecarFinder {
        /** 在音频同目录寻找 fileName + ".lrc"，返回文本；找不到返回 null。 */
        String findLrc(String audioUri, String fileName);
    }

    private final List<LrcParser.LyricLine> lines = new ArrayList<LrcParser.LyricLine>();
    private String rawText = "";
    private String source = "";
    private boolean timed = false;

    public void clear() {
        lines.clear();
        rawText = "";
        source = "";
        timed = false;
    }

    private boolean loadText(String text, String sourceName, boolean forceTimed) {
        LrcParser.LrcParseResult parsed = LrcParser.parse(text);
        if (parsed.lines.isEmpty()) return false;
        rawText = text;
        source = sourceName;
        timed = parsed.timed || forceTimed;
        lines.clear();
        for (LrcParser.LyricLine line : parsed.lines) {
            lines.add(new LrcParser.LyricLine(parsed.timed ? line.timeMs : -1, line.text));
        }
        return true;
    }

    public boolean loadTextForOnline(String text) {
        return loadText(text, "在线歌词", false);
    }

    public boolean loadForTrack(String audioUri, String titleTag, String embeddedText, SidecarFinder finder) {
        clear();
        String unsyncedFallback = null;
        if (embeddedText != null && !embeddedText.isEmpty()) {
            LrcParser.LrcParseResult parsed = LrcParser.parse(embeddedText);
            if (parsed.timed) {
                if (loadText(embeddedText, "内嵌同步歌词", true)) return true;
            } else if (!parsed.lines.isEmpty()) {
                unsyncedFallback = embeddedText;
            }
        }

        String stem = Utilities.stemOf(Utilities.fileNameOf(audioUri));
        String sidecarText = finder == null ? null : finder.findLrc(audioUri, stem);
        if (sidecarText != null && loadText(sidecarText, "同名 LRC", false)) return true;

        if (titleTag != null && !titleTag.isEmpty() && !titleTag.equals(stem)) {
            String titleText = finder == null ? null : finder.findLrc(audioUri, titleTag);
            if (titleText != null && loadText(titleText, "标题 LRC", false)) return true;
        }

        if (unsyncedFallback != null) {
            return loadText(unsyncedFallback, "内嵌歌词 · 未打轴", false);
        }
        return false;
    }

    public int indexAtMs(long positionMs) {
        if (lines.isEmpty() || !timed) return -1;
        int low = 0;
        int high = lines.size() - 1;
        int answer = -1;
        while (low <= high) {
            int mid = (low + high) / 2;
            int t = lines.get(mid).timeMs;
            if (t >= 0 && t <= positionMs) {
                answer = mid;
                low = mid + 1;
            } else {
                high = mid - 1;
            }
        }
        return answer;
    }

    public int indexAt(double positionSeconds) {
        return indexAtMs((long) (positionSeconds * 1000.0));
    }

    public LrcParser.LyricLine lineAt(int index) {
        if (index < 0 || index >= lines.size()) return null;
        return lines.get(index);
    }

    public LrcParser.LyricLine currentLine(double positionSeconds) {
        return lineAt(indexAt(positionSeconds));
    }

    public boolean hasAny() { return !lines.isEmpty(); }
    public boolean isTimed() { return timed; }
    public int lineCount() { return lines.size(); }
    public List<LrcParser.LyricLine> lines() { return lines; }
    public String rawText() { return rawText; }
    public String source() { return source; }

    public void setSource(String s) { source = s; }
    public void setTimed(boolean t) { timed = t; }
    public void setRawText(String t) { rawText = t; }
}
