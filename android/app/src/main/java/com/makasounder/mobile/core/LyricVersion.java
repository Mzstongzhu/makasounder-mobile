package com.makasounder.mobile.core;

/** 歌词版本，对应 lyric_version.h。 */
public final class LyricVersion {
    public String id = "";
    public String track = "";
    public String author = "";
    public int likes = 0;
    public long created = 0;

    public String displayLine() {
        return "👍 " + likes + " · " + (author.isEmpty() ? "匿名" : author) + " · " + formatDate(created);
    }

    private static String formatDate(long epochSeconds) {
        if (epochSeconds <= 0) return "未知时间";
        try {
            java.text.SimpleDateFormat f = new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.US);
            return f.format(new java.util.Date(epochSeconds * 1000L));
        } catch (Exception e) {
            return "未知时间";
        }
    }
}
