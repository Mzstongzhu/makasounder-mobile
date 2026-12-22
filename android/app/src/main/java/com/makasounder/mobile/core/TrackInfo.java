package com.makasounder.mobile.core;

public final class TrackInfo {
    public String title = "";
    public String artist = "";
    public String album = "";
    public String year = "";
    public String genre = "";
    public String codec = "";
    public double durationSec = 0.0;
    public int bitrateKbps = 0;
    public boolean hasArtwork = false;
    public ArtworkBlob artwork = new ArtworkBlob();
    public String embeddedLyrics = "";
    public boolean embeddedLyricsTimed = false;
}
