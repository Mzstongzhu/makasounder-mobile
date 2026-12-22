package com.makasounder.mobile.core;

/** 曲目元数据，对应 TrackInfo / ArtworkBlob。 */
public final class ArtworkBlob {
    public byte[] bytes;
    public String mime = "";
    public int pictureType = 0;

    public boolean valid() {
        return bytes != null && bytes.length > 0;
    }
}
