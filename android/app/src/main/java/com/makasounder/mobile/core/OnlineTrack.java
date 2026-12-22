package com.makasounder.mobile.core;

/** 服务器曲目信息，对应 OnlineTrack。 */
public final class OnlineTrack {
    public String id = "";
    public String title = "";
    public String artist = "";
    public String album = "";
    public String duration = "";
    public String downloadUrl = "";
    public String streamUrl = "";
    public String ext = "";
    public boolean hasLyrics = false;
    public boolean hasArtwork = false;
    public String cachedPath = "";

    public String displayLine() {
        StringBuilder sb = new StringBuilder(title);
        if (!artist.isEmpty()) sb.append("  ·  ").append(artist);
        if (!album.isEmpty()) sb.append("  ·  ").append(album);
        if (!duration.isEmpty()) sb.append("  (").append(duration).append(")");
        return sb.toString();
    }
}
