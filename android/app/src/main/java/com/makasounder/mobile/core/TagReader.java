package com.makasounder.mobile.core;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.Charset;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;

/**
 * 内置轻量元数据解析器，参照通用播放器设计实现 src/metadata.cpp：
 * ID3v2.2 / v2.3 / v2.4（APIC / PIC / USLT / SYLT / ID3v1）、FLAC、Ogg Vorbis、Opus、
 * MP4 / M4A、WAV、APEv2。
 * 不依赖 TagLib 或任何第三方库。
 */
public final class TagReader {
    private static final int MAX_TAG_READ = 48 * 1024 * 1024;
    private static final Charset UTF16LE = Charset.forName("UTF-16LE");
    private static final Charset UTF16BE = Charset.forName("UTF-16BE");
    private static final Charset UTF8 = Utilities.UTF8;

    private RandomAccessFile raf;
    private long fileSize;

    public TrackInfo read(File file, boolean withArtwork, boolean withLyrics) {
        TrackInfo info = new TrackInfo();
        info.codec = sniffCodec(Utilities.extensionOf(file.getName()));
        if (!file.isFile()) {
            info.title = Utilities.stemOf(file.getName());
            return info;
        }
        RandomAccessFile r = null;
        try {
            r = new RandomAccessFile(file, "r");
            raf = r;
            fileSize = r.length();
            byte[] magic = Utilities.readAt(r, 0, (int) Math.min(12, fileSize));
            if (magic == null) magic = new byte[0];

            boolean parsedSpecific = false;
            if (magic.length >= 4 && startsWith(magic, "fLaC")) {
                readFlac(info, withArtwork, withLyrics);
                parsedSpecific = true;
            } else if (magic.length >= 4 && startsWith(magic, "OggS")) {
                readOgg(info, withArtwork, withLyrics);
                parsedSpecific = true;
            } else if (magic.length >= 4 && startsWith(magic, "RIFF")) {
                readWav(info);
                parsedSpecific = true;
            } else if (magic.length >= 8 && startsWith(magic, 4, "ftyp")) {
                readMp4(info, withArtwork, withLyrics);
                parsedSpecific = true;
            }

            long audioStart = 0;
            if (magic.length >= 3 && magic[0] == 'I' && magic[1] == 'D' && magic[2] == '3') {
                if (magic.length >= 10) {
                    long tagSize = Utilities.syncSafe32(magic, 6);
                    audioStart = 10 + tagSize;
                    if ((magic[5] & 0x10) != 0) audioStart += 10;
                    if (audioStart > fileSize) audioStart = fileSize;
                }
                readId3v2(info, withArtwork, withLyrics);
            }

            String ext = Utilities.extensionOf(file.getName());
            if (!parsedSpecific && (ext.equals(".mp3") || (magic.length >= 2 && (magic[0] & 0xFF) == 0xFF))) {
                info.codec = "MP3";
                if (info.durationSec <= 0.0) info.durationSec = estimateMp3Duration(audioStart);
            }
            if (!parsedSpecific && ext.equals(".wma")) info.codec = "WMA";

            readId3v1(info);

            if ((withArtwork && !info.artwork.valid()) || ext.equals(".ape") || ext.equals(".wv")) {
                readApeTag(info, withArtwork);
            }
            if (info.title.isEmpty()) info.title = Utilities.stemOf(file.getName());
            info.title = Utilities.cleanTagText(info.title);
            info.artist = Utilities.cleanTagText(info.artist);
            info.album = Utilities.cleanTagText(info.album);
            info.hasArtwork = info.artwork.valid();
            return info;
        } catch (Exception e) {
            if (info.title.isEmpty()) info.title = Utilities.stemOf(file.getName());
            return info;
        } finally {
            if (r != null) {
                try { r.close(); } catch (IOException ignored) {}
            }
        }
    }

    // ------------------------------------------------------------------ helpers

    private static boolean startsWith(byte[] data, String s) {
        return startsWith(data, 0, s);
    }

    private static boolean startsWith(byte[] data, int off, String s) {
        if (data.length < off + s.length()) return false;
        for (int i = 0; i < s.length(); i++) {
            if ((data[off + i] & 0xFF) != (s.charAt(i) & 0xFF)) return false;
        }
        return true;
    }

    private static String sniffCodec(String ext) {
        if (ext.equals(".mp3")) return "MP3";
        if (ext.equals(".flac")) return "FLAC";
        if (ext.equals(".wav")) return "WAV";
        if (ext.equals(".m4a") || ext.equals(".m4b") || ext.equals(".mp4")) return "AAC / M4A";
        if (ext.equals(".aac")) return "AAC";
        if (ext.equals(".ogg") || ext.equals(".oga")) return "OGG";
        if (ext.equals(".opus")) return "OPUS";
        if (ext.equals(".wma")) return "WMA";
        if (ext.equals(".ape")) return "APE";
        if (ext.equals(".wv")) return "WavPack";
        if (ext.equals(".aiff") || ext.equals(".aif")) return "AIFF";
        return "AUDIO";
    }

    private static String decodeId3Text(byte[] data, int off, int size, int encoding) {
        if (data == null || size <= 0) return "";
        if (encoding == 0) {
            return Utilities.cleanTagText(Utilities.isoBytesToText(data, off, size));
        }
        if (encoding == 1) {
            if (size >= 2 && (data[off] & 0xFF) == 0xFF && (data[off + 1] & 0xFF) == 0xFE) {
                return Utilities.cleanTagText(new String(data, off + 2, size - 2, UTF16LE));
            }
            if (size >= 2 && (data[off] & 0xFF) == 0xFE && (data[off + 1] & 0xFF) == 0xFF) {
                return Utilities.cleanTagText(new String(data, off + 2, size - 2, UTF16BE));
            }
            return Utilities.cleanTagText(new String(data, off, size, UTF16LE));
        }
        if (encoding == 2) {
            return Utilities.cleanTagText(new String(data, off, size, UTF16BE));
        }
        if (encoding == 3) {
            return Utilities.cleanTagText(new String(data, off, size, UTF8));
        }
        return "";
    }

    private static int terminatorSize(int encoding) {
        return (encoding == 1 || encoding == 2) ? 2 : 1;
    }

    /** 读取以编码单元 0 结尾的字符串，推进 posRef[0]。 */
    private static void readTerminatedString(byte[] data, int size, int[] posRef, int encoding,
                                             StringBuilder out) {
        int term = terminatorSize(encoding);
        int start = posRef[0];
        int i = posRef[0];
        if (term == 2) {
            while (i + 1 < size) {
                if (data[i] == 0 && data[i + 1] == 0) break;
                i += 2;
            }
            if (i + 1 >= size) {
                posRef[0] = size;
                out.append(decodeId3Text(data, start, size - start, encoding));
                return;
            }
            out.append(decodeId3Text(data, start, i - start, encoding));
            posRef[0] = i + 2;
        } else {
            while (i < size && data[i] != 0) i++;
            out.append(decodeId3Text(data, start, i - start, encoding));
            posRef[0] = i < size ? i + 1 : size;
        }
    }

    private static void readMimeTerminated(byte[] data, int size, int[] posRef, StringBuilder out) {
        int start = posRef[0];
        while (posRef[0] < size && data[posRef[0]] != 0) posRef[0]++;
        out.append(new String(data, start, posRef[0] - start, Utilities.LATIN1));
        if (posRef[0] < size) posRef[0]++;
    }

    private static byte[] deunsync(byte[] data, int off, int size) {
        byte[] out = new byte[size];
        int n = 0;
        for (int i = 0; i < size; i++) {
            out[n++] = data[off + i];
            if ((data[off + i] & 0xFF) == 0xFF && i + 1 < size && data[off + i + 1] == 0x00) i++;
        }
        if (n == out.length) return out;
        byte[] trimmed = new byte[n];
        System.arraycopy(out, 0, trimmed, 0, n);
        return trimmed;
    }

    private static String makeLrcFromSylt(byte[] data, int off, int size) {
        if (size < 7) return "";
        int encoding = data[off] & 0xFF;
        int pos = 6; // encoding + language(3) + timestamp format + content type
        StringBuilder desc = new StringBuilder();
        int[] p = new int[]{off + pos};
        readTerminatedString(data, off + size, p, encoding, desc);
        pos = p[0] - off;
        if (pos >= size) return "";
        final List<int[]> times = new ArrayList<int[]>();
        final List<String> texts = new ArrayList<String>();
        while (pos < size) {
            StringBuilder text = new StringBuilder();
            p[0] = off + pos;
            readTerminatedString(data, off + size, p, encoding, text);
            pos = p[0] - off;
            if (pos + 4 > size) break;
            int timeMs = (int) Utilities.readU32BE(data, off + pos);
            pos += 4;
            if (text.length() > 0 || timeMs >= 0) {
                times.add(new int[]{timeMs});
                texts.add(text.toString());
            }
            if (pos >= size) break;
        }
        List<Integer> order = new ArrayList<Integer>();
        for (int i = 0; i < times.size(); i++) order.add(i);
        Collections.sort(order, new Comparator<Integer>() {
            public int compare(Integer a, Integer b) {
                int ta = times.get(a)[0];
                int tb = times.get(b)[0];
                return ta < tb ? -1 : (ta > tb ? 1 : 0);
            }
        });
        StringBuilder result = new StringBuilder();
        for (int idx : order) {
            result.append(LrcParser.formatTimestamp(times.get(idx)[0]));
            result.append(texts.get(idx));
            result.append("\r\n");
        }
        return result.toString();
    }

    private static int bitrateFromIndex(int version, int layer, int index) {
        int[] v1l1 = {0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448};
        int[] v1l2 = {0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384};
        int[] v1l3 = {0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320};
        int[] v2l1 = {0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256};
        int[] v2l23 = {0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160};
        if (index <= 0 || index >= 15) return 0;
        if (version == 1) {
            if (layer == 1) return v1l1[index];
            if (layer == 2) return v1l2[index];
            return v1l3[index];
        }
        if (layer == 1) return v2l1[index];
        return v2l23[index];
    }

    private static int sampleRateFromIndex(int version, int index) {
        int[] rates = {44100, 48000, 32000};
        if (index < 0 || index > 2) return 0;
        int base = rates[index];
        if (version == 2) return base / 2;
        if (version == 0) return base / 4;
        return base;
    }

    private double estimateMp3Duration(long audioStart) {
        long audioEnd = fileSize;
        if (fileSize >= 128) {
            byte[] tag = Utilities.readAt(raf, fileSize - 128, 3);
            if (tag != null && tag.length == 3 && tag[0] == 'T' && tag[1] == 'A' && tag[2] == 'G') {
                audioEnd -= 128;
            }
        }
        if (audioStart >= audioEnd) return 0.0;
        int want = (int) Math.min(audioEnd - audioStart, 512 * 1024);
        byte[] head = Utilities.readAt(raf, audioStart, want);
        if (head == null || head.length < 4) return 0.0;
        int frameAt = 0;
        boolean found = false;
        for (int i = 0; i + 4 <= head.length; i++) {
            if ((head[i] & 0xFF) == 0xFF && (head[i + 1] & 0xE0) == 0xE0) {
                int versionBits = (head[i + 1] >> 3) & 3;
                int layerBits = (head[i + 1] >> 1) & 3;
                int bitrateIndex = (head[i + 2] >> 4) & 0x0F;
                int rateIndex = (head[i + 2] >> 2) & 3;
                if (versionBits != 1 && layerBits != 0 && bitrateIndex != 0 && bitrateIndex != 15
                        && rateIndex != 3) {
                    frameAt = i;
                    found = true;
                    break;
                }
            }
        }
        if (!found) return 0.0;
        int versionBits = (head[frameAt + 1] >> 3) & 3;
        int layerBits = (head[frameAt + 1] >> 1) & 3;
        int version = versionBits == 3 ? 1 : (versionBits == 2 ? 2 : 0);
        int layer = 4 - layerBits;
        int bitrateIndex = (head[frameAt + 2] >> 4) & 0x0F;
        int rateIndex = (head[frameAt + 2] >> 2) & 3;
        int sampleRate = sampleRateFromIndex(version, rateIndex);
        int bitrate = bitrateFromIndex(version, layer, bitrateIndex);
        int samplesPerFrame = layer == 1 ? 384 : (layer == 3 && version != 1 ? 576 : 1152);

        for (int i = frameAt; i + 12 < head.length && i < frameAt + 220; i++) {
            boolean xing = head[i] == 'X' && head[i + 1] == 'i' && head[i + 2] == 'n' && head[i + 3] == 'g';
            boolean infoTag = head[i] == 'I' && head[i + 1] == 'n' && head[i + 2] == 'f' && head[i + 3] == 'o';
            if (xing || infoTag) {
                long flags = Utilities.readU32BE(head, i + 4);
                int pos = i + 8;
                if ((flags & 1) != 0) {
                    if (pos + 4 <= head.length) {
                        long frames = Utilities.readU32BE(head, pos);
                        if (sampleRate > 0 && frames > 0) {
                            return (double) frames * samplesPerFrame / sampleRate;
                        }
                    }
                }
                break;
            }
        }
        if (bitrate > 0) {
            long bytes = audioEnd - audioStart;
            return (double) bytes * 8.0 / (bitrate * 1000.0);
        }
        return 0.0;
    }

    // ------------------------------------------------------------------ ID3v2

    private void readId3v2(TrackInfo info, boolean withArtwork, boolean withLyrics) {
        if (fileSize < 10) return;
        byte[] header = Utilities.readAt(raf, 0, 10);
        if (header == null || header.length < 10) return;
        if (header[0] != 'I' || header[1] != 'D' || header[2] != '3') return;
        int major = header[3] & 0xFF;
        int flags = header[5] & 0xFF;
        long tagSize = Utilities.syncSafe32(header, 6);
        if (tagSize == 0) return;
        long payloadSize = Math.min(tagSize, fileSize - 10);
        payloadSize = Math.min(payloadSize, MAX_TAG_READ);
        byte[] tag = Utilities.readAt(raf, 10, (int) payloadSize);
        if (tag == null) return;
        if ((flags & 0x80) != 0) tag = deunsync(tag, 0, tag.length);
        if (tag.length < 4) return;

        int pos = 0;
        if ((flags & 0x40) != 0) {
            if (major == 3 && tag.length >= 4) {
                long ext = Utilities.readU32BE(tag, 0);
                pos = (int) Math.min(4 + ext, tag.length);
            } else if (major == 4 && tag.length >= 4) {
                long ext = Utilities.syncSafe32(tag, 0);
                pos = (int) Math.min(ext, tag.length);
            }
        }

        ArtworkBlob bestArt = null;
        String syltLyrics = "";
        String usltLyrics = "";

        while (pos < tag.length) {
            String frameId;
            long frameSize;
            int frameFlags = 0;
            int frameHeader;
            if (major == 2) {
                if (pos + 6 > tag.length) break;
                if (tag[pos] == 0) break;
                frameId = new String(tag, pos, 3, Utilities.LATIN1);
                frameSize = Utilities.readU24BE(tag, pos + 3);
                frameHeader = 6;
            } else {
                if (pos + 10 > tag.length) break;
                if (tag[pos] == 0) break;
                frameId = new String(tag, pos, 4, Utilities.LATIN1);
                frameSize = major == 4 ? Utilities.syncSafe32(tag, pos + 4) : Utilities.readU32BE(tag, pos + 4);
                frameFlags = ((tag[pos + 8] & 0xFF) << 8) | (tag[pos + 9] & 0xFF);
                frameHeader = 10;
            }
            if (frameSize <= 0 || pos + frameHeader + frameSize > tag.length) break;
            int dataOff = pos + frameHeader;
            int size = (int) frameSize;

            boolean usable = true;
            if (major == 3) {
                if ((frameFlags & 0x00C0) != 0) usable = false;
                if ((frameFlags & 0x0020) != 0) {
                    if (size < 1) usable = false;
                    else { dataOff += 1; size -= 1; }
                }
            } else if (major == 4) {
                int formatFlags = frameFlags & 0xFF;
                if ((formatFlags & 0x0C) != 0) usable = false;
                if ((formatFlags & 0x40) != 0) {
                    if (size < 1) usable = false;
                    else { dataOff += 1; size -= 1; }
                }
                if ((formatFlags & 0x01) != 0) {
                    if (size < 4) usable = false;
                    else { dataOff += 4; size -= 4; }
                }
            }

            byte[] fdata = tag;
            int fbase = dataOff;
            if (major == 4 && usable && (frameFlags & 0x0002) != 0) {
                fdata = deunsync(tag, dataOff, size);
                fbase = 0;
                size = fdata.length;
            }

            if (usable && size >= 1) {
                int enc = fdata[fbase] & 0xFF;
                if (major == 2) {
                    if (frameId.equals("TT2")) setIfEmpty(info, "title", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TP1")) setIfEmpty(info, "artist", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TAL")) setIfEmpty(info, "album", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TYE")) setIfEmpty(info, "year", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TCO")) setIfEmpty(info, "genre", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TLE")) {
                        String len = decodeId3Text(fdata, fbase + 1, size - 1, enc);
                        parseTlen(info, len);
                    }
                } else {
                    if (frameId.equals("TIT2")) setIfEmpty(info, "title", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TPE1")) setIfEmpty(info, "artist", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TALB")) setIfEmpty(info, "album", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TDRC") || frameId.equals("TYER")) setIfEmpty(info, "year", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TCON")) setIfEmpty(info, "genre", decodeId3Text(fdata, fbase + 1, size - 1, enc));
                    else if (frameId.equals("TLEN")) {
                        String len = decodeId3Text(fdata, fbase + 1, size - 1, enc);
                        parseTlen(info, len);
                    }
                }
            }

            if (usable && withLyrics) {
                if (frameId.equals("USLT") || frameId.equals("ULT")) {
                    if (size > 4) {
                        int enc = fdata[fbase] & 0xFF;
                        int[] p = new int[]{fbase + 4};
                        StringBuilder desc = new StringBuilder();
                        readTerminatedString(fdata, fbase + size, p, enc, desc);
                        int textStart = p[0];
                        String text = decodeId3Text(fdata, textStart, fbase + size - textStart, enc);
                        if (!text.isEmpty() && usltLyrics.isEmpty()) usltLyrics = text;
                    }
                } else if (frameId.equals("SYLT") || frameId.equals("SLT")) {
                    if (size > 7 && (fdata[fbase + 4] & 0xFF) == 1) {
                        String lrc = makeLrcFromSylt(fdata, fbase, size);
                        if (!lrc.isEmpty()) syltLyrics = lrc;
                    }
                }
            }

            if (usable && withArtwork) {
                ArtworkBlob art = new ArtworkBlob();
                if ((frameId.equals("APIC") || frameId.equals("PIC")) && size > 4) {
                    int enc = fdata[fbase] & 0xFF;
                    int p = fbase + 1;
                    int end = fbase + size;
                    String mime = "";
                    if (frameId.equals("PIC")) {
                        if (p + 3 <= end) {
                            String fmt = new String(fdata, p, 3, Utilities.LATIN1).toLowerCase(java.util.Locale.ROOT);
                            p += 3;
                            mime = fmt.equals("png") ? "image/png" : "image/jpeg";
                        }
                    } else {
                        StringBuilder m = new StringBuilder();
                        int[] pr = new int[]{p};
                        readMimeTerminated(fdata, end, pr, m);
                        mime = m.toString();
                        p = pr[0];
                    }
                    if (p < end) {
                        art.pictureType = fdata[p++] & 0xFF;
                        int[] pr = new int[]{p};
                        StringBuilder desc = new StringBuilder();
                        readTerminatedString(fdata, end, pr, enc, desc);
                        p = pr[0];
                        if (p < end) {
                            art.bytes = new byte[end - p];
                            System.arraycopy(fdata, p, art.bytes, 0, end - p);
                        }
                    }
                    if (art.mime.isEmpty()) art.mime = mime;
                    if (art.mime.isEmpty()) {
                        if (art.bytes != null && art.bytes.length > 3 && (art.bytes[0] & 0xFF) == 0xFF
                                && (art.bytes[1] & 0xFF) == 0xD8) art.mime = "image/jpeg";
                        else if (art.bytes != null && art.bytes.length > 4 && (art.bytes[0] & 0xFF) == 0x89)
                            art.mime = "image/png";
                        else art.mime = "image/jpeg";
                    }
                    if (art.valid() && (bestArt == null || art.pictureType == 3)) {
                        bestArt = art;
                    }
                }
            }
            pos += frameHeader + (int) frameSize;
        }

        if (!syltLyrics.isEmpty()) {
            info.embeddedLyrics = syltLyrics;
            info.embeddedLyricsTimed = true;
        } else if (!usltLyrics.isEmpty()) {
            info.embeddedLyrics = usltLyrics;
            info.embeddedLyricsTimed = LrcParser.parse(info.embeddedLyrics).timed;
        }
        if (bestArt != null) info.artwork = bestArt;
    }

    private static void parseTlen(TrackInfo info, String len) {
        if (len == null || len.isEmpty()) return;
        try {
            long ms = Long.parseLong(Utilities.trim(len));
            if (ms > 0) info.durationSec = ms / 1000.0;
        } catch (NumberFormatException ignored) {}
    }

    private static void setIfEmpty(TrackInfo info, String field, String value) {
        if (field.equals("title") && info.title.isEmpty()) info.title = value;
        else if (field.equals("artist") && info.artist.isEmpty()) info.artist = value;
        else if (field.equals("album") && info.album.isEmpty()) info.album = value;
        else if (field.equals("year") && info.year.isEmpty()) info.year = value;
        else if (field.equals("genre") && info.genre.isEmpty()) info.genre = value;
    }

    private void readId3v1(TrackInfo info) {
        if (fileSize < 128) return;
        byte[] tag = Utilities.readAt(raf, fileSize - 128, 128);
        if (tag == null || tag.length < 128) return;
        if (tag[0] != 'T' || tag[1] != 'A' || tag[2] != 'G') return;
        String title = field(tag, 3, 30);
        String artist = field(tag, 33, 30);
        String album = field(tag, 63, 30);
        if (info.title.isEmpty() && !title.isEmpty()) info.title = title;
        if (info.artist.isEmpty() && !artist.isEmpty()) info.artist = artist;
        if (info.album.isEmpty() && !album.isEmpty()) info.album = album;
    }

    private static String field(byte[] data, int off, int len) {
        int actual = len;
        while (actual > 0 && (data[off + actual - 1] == 0 || data[off + actual - 1] == ' ')) actual--;
        return Utilities.cleanTagText(Utilities.isoBytesToText(data, off, actual));
    }

    // ------------------------------------------------------------------ Vorbis comments

    private static ArtworkBlob parsePictureBlock(byte[] data, int off, int size) {
        ArtworkBlob blob = new ArtworkBlob();
        if (size < 32) return blob;
        int pos = 0;
        blob.pictureType = (int) Utilities.readU32BE(data, off + pos);
        pos += 4;
        long mimeLen = Utilities.readU32BE(data, off + pos);
        pos += 4;
        if (mimeLen < 0 || pos + mimeLen > size) return new ArtworkBlob();
        blob.mime = new String(data, off + pos, (int) mimeLen, Utilities.LATIN1);
        pos += (int) mimeLen;
        if (pos + 4 > size) return new ArtworkBlob();
        long descLen = Utilities.readU32BE(data, off + pos);
        pos += 4;
        if (descLen < 0 || pos + descLen > size) return new ArtworkBlob();
        pos += (int) descLen;
        if (pos + 20 > size) return new ArtworkBlob();
        pos += 16;
        long imageLen = Utilities.readU32BE(data, off + pos);
        pos += 4;
        if (imageLen <= 0 || imageLen > size - pos) return new ArtworkBlob();
        blob.bytes = new byte[(int) imageLen];
        System.arraycopy(data, off + pos, blob.bytes, 0, (int) imageLen);
        if (blob.mime.isEmpty()) {
            if (blob.bytes.length > 8 && (blob.bytes[0] & 0xFF) == 0x89 && blob.bytes[1] == 'P') blob.mime = "image/png";
            else blob.mime = "image/jpeg";
        }
        return blob;
    }

    private static final class VorbisTags {
        String title = "";
        String artist = "";
        String album = "";
        String lyrics = "";
        ArtworkBlob artwork = new ArtworkBlob();
    }

    private static VorbisTags parseVorbisComments(byte[] data, int off, int size) {
        VorbisTags tags = new VorbisTags();
        int pos = 0;
        if (pos + 4 > size) return null;
        long vendorLen = Utilities.readU32LE(data, off + pos);
        pos += 4;
        if (vendorLen < 0 || vendorLen > size - pos) return null;
        pos += (int) vendorLen;
        if (pos + 4 > size) return null;
        long count = Utilities.readU32LE(data, off + pos);
        pos += 4;
        byte[] pendingPicture = null;
        String pendingMime = "";
        for (long i = 0; i < count && pos + 4 <= size; i++) {
            long len = Utilities.readU32LE(data, off + pos);
            pos += 4;
            if (len < 0 || len > size - pos) break;
            String entry = new String(data, off + pos, (int) len, UTF8);
            pos += (int) len;
            int eq = entry.indexOf('=');
            if (eq < 0) continue;
            String key = entry.substring(0, eq).toUpperCase(java.util.Locale.ROOT);
            String value = entry.substring(eq + 1);
            String wide = Utilities.cleanTagText(value);
            if (key.equals("TITLE") && tags.title.isEmpty()) tags.title = wide;
            else if (key.equals("ARTIST") && tags.artist.isEmpty()) tags.artist = wide;
            else if (key.equals("ALBUM") && tags.album.isEmpty()) tags.album = wide;
            else if ((key.equals("LYRICS") || key.equals("UNSYNCEDLYRICS") || key.equals("SYNCEDLYRICS"))
                    && tags.lyrics.isEmpty()) tags.lyrics = wide;
            else if (key.equals("METADATA_BLOCK_PICTURE") || key.equals("COVERART")) {
                pendingPicture = Utilities.base64Decode(value);
            } else if (key.equals("COVERARTMIME")) {
                pendingMime = value;
            }
        }
        if (pendingPicture != null && pendingPicture.length > 0) {
            if (pendingPicture.length > 8 && (pendingPicture[0] & 0xFF) == 0x89 && pendingPicture[1] == 'P') {
                tags.artwork.bytes = pendingPicture;
                tags.artwork.mime = "image/png";
            } else {
                ArtworkBlob parsed = parsePictureBlock(pendingPicture, 0, pendingPicture.length);
                if (parsed.valid()) {
                    tags.artwork = parsed;
                } else {
                    tags.artwork.bytes = pendingPicture;
                    tags.artwork.mime = pendingMime.isEmpty() ? "image/jpeg" : pendingMime;
                }
            }
        }
        return tags;
    }

    // ------------------------------------------------------------------ FLAC

    private void readFlac(TrackInfo info, boolean withArtwork, boolean withLyrics) {
        info.codec = "FLAC";
        long pos = 4;
        while (pos + 4 <= fileSize) {
            byte[] header = Utilities.readAt(raf, pos, 4);
            if (header == null || header.length < 4) break;
            boolean last = (header[0] & 0x80) != 0;
            int type = header[0] & 0x7F;
            long len = Utilities.readU24BE(header, 1);
            long dataPos = pos + 4;
            if (dataPos + len > fileSize) break;

            if (type == 0 && len >= 34) {
                byte[] si = Utilities.readAt(raf, dataPos, 34);
                if (si != null && si.length == 34) {
                    long sampleRate = ((long) (si[10] & 0xFF) << 12) | ((long) (si[11] & 0xFF) << 4)
                            | ((si[12] & 0xFF) >> 4);
                    long totalSamples = ((long) (si[13] & 0x0F) << 32) | ((long) (si[14] & 0xFF) << 24)
                            | ((long) (si[15] & 0xFF) << 16) | ((long) (si[16] & 0xFF) << 8) | (si[17] & 0xFF);
                    if (sampleRate > 0 && totalSamples > 0) {
                        info.durationSec = (double) totalSamples / sampleRate;
                    }
                }
            } else if (type == 4 && len > 0 && len <= 32L * 1024 * 1024) {
                byte[] block = Utilities.readAt(raf, dataPos, (int) len);
                if (block != null) {
                    VorbisTags tags = parseVorbisComments(block, 0, block.length);
                    if (tags != null) {
                        if (info.title.isEmpty() && !tags.title.isEmpty()) info.title = tags.title;
                        if (info.artist.isEmpty()) info.artist = tags.artist;
                        if (info.album.isEmpty()) info.album = tags.album;
                        if (withLyrics && info.embeddedLyrics.isEmpty()) {
                            info.embeddedLyrics = tags.lyrics;
                            info.embeddedLyricsTimed = LrcParser.parse(tags.lyrics).timed;
                        }
                        if (withArtwork && tags.artwork.valid()) info.artwork = tags.artwork;
                    }
                }
            } else if (type == 6 && withArtwork && len > 32 && len <= 32L * 1024 * 1024) {
                byte[] block = Utilities.readAt(raf, dataPos, (int) len);
                if (block != null) {
                    ArtworkBlob art = parsePictureBlock(block, 0, block.length);
                    if (art.valid() && (!info.artwork.valid() || art.pictureType == 3)) {
                        info.artwork = art;
                    }
                }
            }
            pos = dataPos + len;
            if (last) break;
        }
    }

    // ------------------------------------------------------------------ Ogg Vorbis / Opus

    private void readOgg(TrackInfo info, boolean withArtwork, boolean withLyrics) {
        int headSize = (int) Math.min(fileSize, 2 * 1024 * 1024);
        byte[] head = Utilities.readAt(raf, 0, headSize);
        if (head == null || head.length < 27) return;
        boolean isOpus = false;
        boolean identified = false;
        long sampleRate = 0;
        byte[] packet = new byte[1024 * 1024];
        int packetLen = 0;
        int packetIndex = 0;
        int pos = 0;
        while (pos + 27 <= head.length && packetIndex < 6) {
            if (!(head[pos] == 'O' && head[pos + 1] == 'g' && head[pos + 2] == 'g' && head[pos + 3] == 'S')) break;
            int segments = head[pos + 26] & 0xFF;
            if (pos + 27 + segments > head.length) break;
            int dataPos = pos + 27 + segments;
            int dataLen = 0;
            for (int i = 0; i < segments; i++) dataLen += (head[pos + 27 + i] & 0xFF);
            if (dataPos + dataLen > head.length) break;
            int offset = dataPos;
            for (int i = 0; i < segments; i++) {
                int segLen = head[pos + 27 + i] & 0xFF;
                if (packetLen + segLen <= packet.length) {
                    System.arraycopy(head, offset, packet, packetLen, segLen);
                    packetLen += segLen;
                }
                offset += segLen;
                if (segLen < 255) {
                    if (packetIndex == 0) {
                        if (packetLen >= 16 && startsWith(packet, "\u0001vorbis")) {
                            sampleRate = Utilities.readU32LE(packet, 12);
                            identified = true;
                        } else if (packetLen >= 12 && startsWith(packet, "OpusHead")) {
                            sampleRate = 48000;
                            isOpus = true;
                            identified = true;
                        }
                    } else if (packetLen > 0) {
                        int commentsOff = -1;
                        int commentsLen = 0;
                        if (!isOpus && packetLen >= 10 && startsWith(packet, "\u0003vorbis")) {
                            commentsOff = 7;
                            commentsLen = packetLen - 7;
                        } else if (isOpus && packetLen >= 12 && startsWith(packet, "OpusTags")) {
                            commentsOff = 8;
                            commentsLen = packetLen - 8;
                        }
                        if (commentsOff >= 0 && commentsLen >= 8) {
                            VorbisTags tags = parseVorbisComments(packet, commentsOff, commentsLen);
                            if (tags != null) {
                                if (info.title.isEmpty() && !tags.title.isEmpty()) info.title = tags.title;
                                if (info.artist.isEmpty()) info.artist = tags.artist;
                                if (info.album.isEmpty()) info.album = tags.album;
                                if (withLyrics && info.embeddedLyrics.isEmpty()) {
                                    info.embeddedLyrics = tags.lyrics;
                                    info.embeddedLyricsTimed = LrcParser.parse(tags.lyrics).timed;
                                }
                                if (withArtwork && tags.artwork.valid()) info.artwork = tags.artwork;
                            }
                        }
                    }
                    packetIndex++;
                    packetLen = 0;
                }
            }
            pos = dataPos + dataLen;
        }
        info.codec = isOpus ? "OPUS" : "OGG VORBIS";
        if (!identified || sampleRate == 0) return;

        int tailSize = (int) Math.min(fileSize, 256 * 1024);
        byte[] tail = Utilities.readAt(raf, fileSize - tailSize, tailSize);
        if (tail == null) return;
        for (int i = tail.length; i >= 27; i--) {
            int at = i - 27;
            if (tail[at] == 'O' && tail[at + 1] == 'g' && tail[at + 2] == 'g' && tail[at + 3] == 'S') {
                long granule = Utilities.readU64LE(tail, at + 6);
                if (granule > 0) {
                    info.durationSec = (double) granule / sampleRate;
                    break;
                }
            }
        }
    }

    // ------------------------------------------------------------------ MP4 / M4A

    private static final long FOURCC_MVHD = 0x6D766864L;
    private static final long FOURCC_META = 0x6D657461L;
    private static final long FOURCC_MOOV = 0x6D6F6F76L;
    private static final long FOURCC_UDTA = 0x75647461L;
    private static final long FOURCC_ILST = 0x696C7374L;
    private static final long FOURCC_DATA = 0x64617461L;
    private static final long FOURCC_COVR = 0x636F7672L;
    private static final long FOURCC_NAM = 0xA96E616DL;  // ©nam
    private static final long FOURCC_ART = 0xA9415254L;  // ©ART
    private static final long FOURCC_ALB = 0xA9616C62L;  // ©alb
    private static final long FOURCC_DAY = 0xA9646179L;  // ©day
    private static final long FOURCC_GEN = 0xA967656EL;  // ©gen
    private static final long FOURCC_LYR = 0xA96C7972L;  // ©lyr

    private static final class Mp4Duration {
        double scale = 0;
        long duration = 0;
    }

    private void readMp4(TrackInfo info, boolean withArtwork, boolean withLyrics) {
        info.codec = "AAC / M4A";
        Mp4Duration d = new Mp4Duration();
        walkMp4(0, fileSize, 0, 0, info, withArtwork, withLyrics, d);
        if (d.scale > 0 && d.duration > 0) info.durationSec = d.duration / d.scale;
        if (!info.embeddedLyrics.isEmpty()) {
            info.embeddedLyricsTimed = LrcParser.parse(info.embeddedLyrics).timed;
        }
    }

    private static String mp4TagText(byte[] data, long dataType) {
        if (data.length <= 8) return "";
        int len = data.length - 8;
        if (dataType == 2) {
            return new String(data, 8, len, UTF16BE);
        }
        return new String(data, 8, len, UTF8);
    }

    private void walkMp4(long begin, long end, long parentType, int depth, TrackInfo info,
                         boolean withArtwork, boolean withLyrics, Mp4Duration d) {
        if (depth > 8 || begin >= end) return;
        long pos = begin;
        while (pos + 8 <= end) {
            byte[] hdr = Utilities.readAt(raf, pos, 8);
            if (hdr == null || hdr.length < 8) break;
            long size = Utilities.readU32BE(hdr, 0);
            long type = Utilities.readU32BE(hdr, 4);
            int headerSize = 8;
            if (size == 1) {
                byte[] ext = Utilities.readAt(raf, pos + 8, 8);
                if (ext == null || ext.length < 8) break;
                size = Utilities.readU64BE(ext, 0);
                headerSize = 16;
            } else if (size == 0) {
                size = end - pos;
            }
            if (size < headerSize || pos + size > end) break;
            long dataBegin = pos + headerSize;
            long atomEnd = pos + size;

            if (type == FOURCC_MVHD && atomEnd - dataBegin >= 20) {
                byte[] data = Utilities.readAt(raf, dataBegin, (int) Math.min(64, atomEnd - dataBegin));
                if (data != null && data.length >= 20) {
                    int version = data[0] & 0xFF;
                    if (version == 0 && data.length >= 20) {
                        d.scale = Utilities.readU32BE(data, 12);
                        d.duration = Utilities.readU32BE(data, 16);
                    } else if (version == 1 && data.length >= 32) {
                        d.scale = Utilities.readU32BE(data, 20);
                        d.duration = Utilities.readU64BE(data, 24);
                    }
                }
            } else if (type == FOURCC_META) {
                long childBegin = dataBegin;
                byte[] peek = Utilities.readAt(raf, childBegin, 4);
                if (peek != null && peek.length == 4 && peek[0] == 0 && peek[1] == 0 && peek[2] == 0 && peek[3] == 0) {
                    childBegin += 4;
                }
                walkMp4(childBegin, atomEnd, type, depth + 1, info, withArtwork, withLyrics, d);
            } else if (type == FOURCC_MOOV || type == FOURCC_UDTA || type == FOURCC_ILST || parentType == FOURCC_ILST) {
                walkMp4(dataBegin, atomEnd, type, depth + 1, info, withArtwork, withLyrics, d);
            } else if (type == FOURCC_DATA && parentType != 0) {
                int readLen = (int) Math.min(8L * 1024 * 1024, atomEnd - dataBegin);
                byte[] data = Utilities.readAt(raf, dataBegin, readLen);
                if (data != null && data.length >= 8) {
                    long dataType = Utilities.readU32BE(data, 0);
                    boolean isCover = parentType == FOURCC_COVR;
                    if (parentType == FOURCC_NAM && info.title.isEmpty()) {
                        info.title = Utilities.cleanTagText(mp4TagText(data, dataType));
                    } else if (parentType == FOURCC_ART && info.artist.isEmpty()) {
                        info.artist = Utilities.cleanTagText(mp4TagText(data, dataType));
                    } else if (parentType == FOURCC_ALB && info.album.isEmpty()) {
                        info.album = Utilities.cleanTagText(mp4TagText(data, dataType));
                    } else if (parentType == FOURCC_DAY && info.year.isEmpty()) {
                        info.year = Utilities.cleanTagText(mp4TagText(data, dataType));
                    } else if (parentType == FOURCC_GEN && info.genre.isEmpty()) {
                        info.genre = Utilities.cleanTagText(mp4TagText(data, dataType));
                    } else if (parentType == FOURCC_LYR && withLyrics && info.embeddedLyrics.isEmpty()) {
                        info.embeddedLyrics = Utilities.cleanTagText(mp4TagText(data, dataType));
                    } else if (isCover && withArtwork && data.length > 8) {
                        ArtworkBlob art = new ArtworkBlob();
                        art.bytes = new byte[data.length - 8];
                        System.arraycopy(data, 8, art.bytes, 0, art.bytes.length);
                        art.mime = dataType == 14 ? "image/png" : "image/jpeg";
                        if (art.valid()) info.artwork = art;
                    }
                }
            }
            pos = atomEnd;
        }
    }

    // ------------------------------------------------------------------ WAV

    private void readWav(TrackInfo info) {
        info.codec = "WAV";
        long pos = 12;
        long byteRate = 0;
        long dataSize = 0;
        while (pos + 8 <= fileSize) {
            byte[] header = Utilities.readAt(raf, pos, 8);
            if (header == null || header.length < 8) break;
            long chunkSize = Utilities.readU32LE(header, 4);
            long dataPos = pos + 8;
            if (header[0] == 'f' && header[1] == 'm' && header[2] == 't' && header[3] == ' ' && chunkSize >= 16) {
                byte[] fmt = Utilities.readAt(raf, dataPos, 16);
                if (fmt != null && fmt.length == 16) byteRate = Utilities.readU32LE(fmt, 8);
            } else if (header[0] == 'd' && header[1] == 'a' && header[2] == 't' && header[3] == 'a') {
                dataSize = chunkSize;
                break;
            } else if (header[0] == 'L' && header[1] == 'I' && header[2] == 'S' && header[3] == 'T' && chunkSize > 4) {
                int amount = (int) Math.min(chunkSize, 1024 * 1024);
                byte[] list = Utilities.readAt(raf, dataPos, amount);
                if (list != null && list.length >= 12) {
                    int p = 12;
                    while (p + 8 <= list.length) {
                        long len = Utilities.readU32LE(list, p + 4);
                        if (len < 0 || p + 8 + len > list.length) break;
                        String key = new String(list, p, 4, Utilities.LATIN1);
                        String value = new String(list, p + 8, (int) len, UTF8);
                        int e = value.length();
                        while (e > 0 && value.charAt(e - 1) == 0) e--;
                        value = value.substring(0, e);
                        if (key.equals("INAM") && info.title.isEmpty()) info.title = value;
                        else if (key.equals("IART") && info.artist.isEmpty()) info.artist = value;
                        else if (key.equals("IPRD") && info.album.isEmpty()) info.album = value;
                        p += 8 + (int) len + ((int) len & 1);
                    }
                }
            }
            pos = dataPos + chunkSize + (chunkSize & 1);
        }
        if (byteRate > 0 && dataSize > 0) info.durationSec = (double) dataSize / byteRate;
    }

    // ------------------------------------------------------------------ APEv2

    private void readApeTag(TrackInfo info, boolean withArtwork) {
        if (fileSize < 64) return;
        int tailSize = (int) Math.min(fileSize, 1024 * 1024);
        byte[] tail = Utilities.readAt(raf, fileSize - tailSize, tailSize);
        if (tail == null) return;
        int footer = -1;
        for (int i = tail.length; i >= 32; i--) {
            int at = i - 32;
            if (tail[at] == 'A' && tail[at + 1] == 'P' && tail[at + 2] == 'E' && tail[at + 3] == 'T'
                    && tail[at + 4] == 'A' && tail[at + 5] == 'G' && tail[at + 6] == 'E'
                    && tail[at + 7] == 'X') {
                footer = at;
                break;
            }
        }
        if (footer < 0) return;
        long tagSize = Utilities.readU32LE(tail, footer + 12);
        long itemCount = Utilities.readU32LE(tail, footer + 16);
        if (tagSize < 32 || tagSize > tail.length) return;
        int start = (int) (tail.length - tagSize);
        int pos = start;
        int end = footer;
        for (long i = 0; i < itemCount && pos + 8 <= end; i++) {
            long valueSize = Utilities.readU32LE(tail, pos);
            pos += 8;
            int keyEnd = pos;
            while (keyEnd < end && tail[keyEnd] != 0) keyEnd++;
            if (keyEnd >= end) break;
            String key = new String(tail, pos, keyEnd - pos, Utilities.LATIN1);
            pos = keyEnd + 1;
            if (valueSize < 0 || valueSize > end - pos) break;
            if (key.equals("Title") && info.title.isEmpty()) {
                info.title = new String(tail, pos, (int) valueSize, UTF8);
            } else if (key.equals("Artist") && info.artist.isEmpty()) {
                info.artist = new String(tail, pos, (int) valueSize, UTF8);
            } else if (key.equals("Album") && info.album.isEmpty()) {
                info.album = new String(tail, pos, (int) valueSize, UTF8);
            } else if (withArtwork && Utilities.startsWith(key, "Cover Art") && valueSize > 4) {
                int nameEnd = 0;
                while (nameEnd < valueSize && tail[pos + nameEnd] != 0) nameEnd++;
                if (nameEnd + 1 < valueSize) {
                    ArtworkBlob art = new ArtworkBlob();
                    art.bytes = new byte[(int) valueSize - nameEnd - 1];
                    System.arraycopy(tail, pos + nameEnd + 1, art.bytes, 0, art.bytes.length);
                    art.mime = (art.bytes.length > 4 && (art.bytes[0] & 0xFF) == 0x89) ? "image/png" : "image/jpeg";
                    info.artwork = art;
                }
            }
            pos += (int) valueSize;
        }
    }
}
