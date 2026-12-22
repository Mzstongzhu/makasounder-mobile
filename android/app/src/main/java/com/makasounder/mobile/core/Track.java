package com.makasounder.mobile.core;

/**
 * 播放列表条目。对应 App::Track。
 * 本地曲目 path 为文件路径 / content URI；在线曲目 path 为缓存文件路径，
 * isOnline=true 时每次播放前都会重新从服务器获取（与参考实现一致）。
 */
public final class Track {
    public String path = "";
    public String title = "";
    public String artist = "";
    public String album = "";
    public String year = "";
    public String genre = "";
    public String codec = "";
    public double durationSec = 0.0;
    public boolean hasArtwork = false;
    public boolean isOnline = false;
    public String onlineTrackId = "";
    public String onlineUrl = "";
    public String onlineExt = "";

    public String displayTitle() {
        return title == null || title.isEmpty() ? Utilities.stemOf(Utilities.fileNameOf(path)) : title;
    }

    public String displayArtist() {
        return artist == null ? "" : artist;
    }

    public boolean isOnlineTrack() {
        return isOnline || (onlineTrackId != null && !onlineTrackId.isEmpty());
    }

    public static Track fromLocalFile(String path) {
        Track t = new Track();
        t.path = path;
        t.title = Utilities.stemOf(Utilities.fileNameOf(path));
        t.codec = "";
        return t;
    }

    public static Track fromOnline(OnlineTrack ot, String serverUrl) {
        Track t = new Track();
        t.isOnline = true;
        t.onlineTrackId = ot.id;
        String base = serverUrl == null ? "" : serverUrl;
        while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
        String dl = ot.downloadUrl == null ? "" : ot.downloadUrl;
        if (!dl.startsWith("http://") && !dl.startsWith("https://") && !dl.isEmpty()) dl = base + dl;
        t.onlineUrl = dl;
        t.onlineExt = ot.ext;
        t.title = ot.title;
        t.artist = ot.artist;
        t.album = ot.album;
        t.hasArtwork = ot.hasArtwork;
        return t;
    }
}
