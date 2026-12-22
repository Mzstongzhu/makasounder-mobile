package com.makasounder.mobile.core;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.nio.charset.Charset;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * 通用工具：文本编码探测、Base64、URL 编码、JSON 转义、时间格式化等。
 * 纯 Java 实现，不依赖 Android API，可在桌面 JVM 上做单元测试。
 */
public final class Utilities {
    public static final Charset UTF8 = Charset.forName("UTF-8");
    public static final Charset LATIN1 = Charset.forName("ISO-8859-1");
    public static final Charset GB18030 = Charset.forName("GB18030");

    private Utilities() {}

    public static String trim(String s) {
        if (s == null) return "";
        int b = 0, e = s.length();
        while (b < e && Character.isWhitespace(s.charAt(b))) b++;
        while (e > b && Character.isWhitespace(s.charAt(e - 1))) e--;
        return s.substring(b, e);
    }

    public static String toLower(String s) {
        return s == null ? "" : s.toLowerCase(Locale.ROOT);
    }

    public static List<String> splitLines(String text) {
        List<String> out = new ArrayList<String>();
        if (text == null) return out;
        StringBuilder cur = new StringBuilder();
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == '\r' || c == '\n') {
                out.add(cur.toString());
                cur.setLength(0);
                if (c == '\r' && i + 1 < text.length() && text.charAt(i + 1) == '\n') i++;
            } else {
                cur.append(c);
            }
        }
        if (cur.length() > 0) out.add(cur.toString());
        return out;
    }

    /** 与 Windows 版 DecodeTextFileBytes 等价：BOM -> 严格 UTF-8 -> GB18030（简体中文旧 LRC）。 */
    public static String decodeTextBytes(byte[] bytes) {
        if (bytes == null || bytes.length == 0) return "";
        int n = bytes.length;
        if (n >= 3 && (bytes[0] & 0xFF) == 0xEF && (bytes[1] & 0xFF) == 0xBB && (bytes[2] & 0xFF) == 0xBF) {
            return new String(bytes, 3, n - 3, UTF8);
        }
        if (n >= 2 && (bytes[0] & 0xFF) == 0xFF && (bytes[1] & 0xFF) == 0xFE) {
            return new String(bytes, 2, n - 2, Charset.forName("UTF-16LE"));
        }
        if (n >= 2 && (bytes[0] & 0xFF) == 0xFE && (bytes[1] & 0xFF) == 0xFF) {
            return new String(bytes, 2, n - 2, Charset.forName("UTF-16BE"));
        }
        if (isValidUtf8(bytes, 0, n)) return new String(bytes, UTF8);
        try {
            return new String(bytes, GB18030);
        } catch (Exception e) {
            return new String(bytes, UTF8);
        }
    }

    public static boolean isValidUtf8(byte[] data, int off, int len) {
        int i = off;
        int end = off + len;
        while (i < end) {
            int c = data[i] & 0xFF;
            if (c < 0x80) {
                i++;
            } else if ((c & 0xE0) == 0xC0) {
                if (i + 1 >= end || (data[i + 1] & 0xC0) != 0x80) return false;
                if (c < 0xC2) return false;
                i += 2;
            } else if ((c & 0xF0) == 0xE0) {
                if (i + 2 >= end || (data[i + 1] & 0xC0) != 0x80 || (data[i + 2] & 0xC0) != 0x80) return false;
                i += 3;
            } else if ((c & 0xF8) == 0xF0) {
                if (i + 3 >= end || (data[i + 1] & 0xC0) != 0x80 || (data[i + 2] & 0xC0) != 0x80
                        || (data[i + 3] & 0xC0) != 0x80) return false;
                i += 4;
            } else {
                return false;
            }
        }
        return true;
    }

    public static byte[] readAll(InputStream in, int maxBytes) throws IOException {
        try {
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[65536];
            int total = 0;
            int r;
            while ((r = in.read(buf)) > 0) {
                total += r;
                if (total > maxBytes) throw new IOException("文件过大");
                bos.write(buf, 0, r);
            }
            return bos.toByteArray();
        } finally {
            try { in.close(); } catch (Exception ignored) {}
        }
    }

    public static byte[] readFile(File f, int maxBytes) throws IOException {
        return readAll(new FileInputStream(f), maxBytes);
    }

    public static String readTextFile(File f, int maxBytes) throws IOException {
        return decodeTextBytes(readFile(f, maxBytes));
    }

    public static void writeFile(File f, byte[] data) throws IOException {
        File parent = f.getParentFile();
        if (parent != null && !parent.exists()) parent.mkdirs();
        FileOutputStream out = new FileOutputStream(f);
        try {
            out.write(data);
        } finally {
            out.close();
        }
    }

    public static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buf = new byte[65536];
        int r;
        while ((r = in.read(buf)) > 0) out.write(buf, 0, r);
    }

    public static String escapeJson(String s) {
        if (s == null) return "";
        StringBuilder out = new StringBuilder(s.length() + 16);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"': out.append("\\\""); break;
                case '\\': out.append("\\\\"); break;
                case '\n': out.append("\\n"); break;
                case '\r': out.append("\\r"); break;
                case '\t': out.append("\\t"); break;
                case '\b': out.append("\\b"); break;
                case '\f': out.append("\\f"); break;
                default:
                    if (c < 0x20) {
                        out.append(String.format(Locale.US, "\\u%04x", (int) c));
                    } else {
                        out.append(c);
                    }
            }
        }
        return out.toString();
    }

    public static String urlEncode(String text) {
        byte[] data = (text == null ? "" : text).getBytes(UTF8);
        StringBuilder out = new StringBuilder(data.length * 2);
        for (int i = 0; i < data.length; i++) {
            int b = data[i] & 0xFF;
            boolean unreserved = (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z')
                    || (b >= '0' && b <= '9') || b == '-' || b == '_' || b == '.' || b == '~';
            if (unreserved) {
                out.append((char) b);
            } else {
                out.append('%');
                out.append(Character.toUpperCase(Character.forDigit((b >> 4) & 0xF, 16)));
                out.append(Character.toUpperCase(Character.forDigit(b & 0xF, 16)));
            }
        }
        return out.toString();
    }

    public static byte[] base64Decode(String input) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        int val = 0;
        int bits = -8;
        for (int i = 0; i < input.length(); i++) {
            char c = input.charAt(i);
            if (c == '=') break;
            int decoded = -1;
            if (c >= 'A' && c <= 'Z') decoded = c - 'A';
            else if (c >= 'a' && c <= 'z') decoded = c - 'a' + 26;
            else if (c >= '0' && c <= '9') decoded = c - '0' + 52;
            else if (c == '+') decoded = 62;
            else if (c == '/') decoded = 63;
            else continue;
            val = (val << 6) | decoded;
            bits += 6;
            if (bits >= 0) {
                out.write((val >> bits) & 0xFF);
                bits -= 8;
            }
        }
        return out.toByteArray();
    }

    public static String formatTime(double seconds, boolean withHours) {
        if (seconds != seconds || seconds < 0) seconds = 0;
        int total = (int) (seconds + 0.5);
        int h = total / 3600;
        int m = (total / 60) % 60;
        int s = total % 60;
        if (withHours || h > 0) return String.format(Locale.US, "%d:%02d:%02d", h, m, s);
        return String.format(Locale.US, "%d:%02d", m, s);
    }

    public static String formatTimeMs(long ms) {
        return formatTime(ms / 1000.0, false);
    }

    public static String extensionOf(String path) {
        if (path == null) return "";
        String p = path;
        int slash = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
        int dot = p.lastIndexOf('.');
        if (dot <= slash + 0) return "";
        return toLower(p.substring(dot));
    }

    public static String stemOf(String path) {
        if (path == null) return "";
        String p = path;
        int slash = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
        int dot = p.lastIndexOf('.');
        if (dot <= slash) return p.substring(slash + 1);
        return p.substring(slash + 1, dot);
    }

    public static String fileNameOf(String path) {
        if (path == null) return "";
        int slash = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
        return path.substring(slash + 1);
    }

    public static String dirNameOf(String path) {
        if (path == null) return "";
        int slash = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
        return slash <= 0 ? "" : path.substring(0, slash);
    }

    public static boolean isSupportedAudioName(String name) {
        String ext = extensionOf(name);
        return ext.equals(".mp3") || ext.equals(".flac") || ext.equals(".wav")
                || ext.equals(".m4a") || ext.equals(".m4b") || ext.equals(".mp4")
                || ext.equals(".aac") || ext.equals(".ogg") || ext.equals(".oga")
                || ext.equals(".opus") || ext.equals(".wma") || ext.equals(".ape")
                || ext.equals(".wv") || ext.equals(".aif") || ext.equals(".aiff");
    }

    public static boolean startsWith(String s, String prefix) {
        return s != null && prefix != null && s.startsWith(prefix);
    }

    public static int clamp(int v, int lo, int hi) {
        return v < lo ? lo : (v > hi ? hi : v);
    }

    /** 从文件指定位置读取，失败返回 null。 */
    public static byte[] readAt(RandomAccessFile raf, long pos, int len) {
        try {
            if (pos < 0 || len < 0 || pos > raf.length()) return null;
            if (pos + len > raf.length()) len = (int) (raf.length() - pos);
            if (len <= 0) return new byte[0];
            byte[] out = new byte[len];
            raf.seek(pos);
            raf.readFully(out);
            return out;
        } catch (IOException e) {
            return null;
        }
    }

    public static long readU32LE(byte[] d, int p) {
        return ((long) (d[p] & 0xFF)) | ((long) (d[p + 1] & 0xFF) << 8)
                | ((long) (d[p + 2] & 0xFF) << 16) | ((long) (d[p + 3] & 0xFF) << 24);
    }

    public static long readU32BE(byte[] d, int p) {
        return ((long) (d[p] & 0xFF) << 24) | ((long) (d[p + 1] & 0xFF) << 16)
                | ((long) (d[p + 2] & 0xFF) << 8) | ((long) (d[p + 3] & 0xFF));
    }

    public static int readU24BE(byte[] d, int p) {
        return ((d[p] & 0xFF) << 16) | ((d[p + 1] & 0xFF) << 8) | (d[p + 2] & 0xFF);
    }

    public static int readU24LE(byte[] d, int p) {
        return (d[p] & 0xFF) | ((d[p + 1] & 0xFF) << 8) | ((d[p + 2] & 0xFF) << 16);
    }

    public static long readU64LE(byte[] d, int p) {
        long v = 0;
        for (int i = 7; i >= 0; i--) v = (v << 8) | (d[p + i] & 0xFFL);
        return v;
    }

    public static long readU64BE(byte[] d, int p) {
        long v = 0;
        for (int i = 0; i < 8; i++) v = (v << 8) | (d[p + i] & 0xFFL);
        return v;
    }

    public static long syncSafe32(byte[] d, int p) {
        return ((long) (d[p] & 0x7F) << 21) | ((long) (d[p + 1] & 0x7F) << 14)
                | ((long) (d[p + 2] & 0x7F) << 7) | (d[p + 3] & 0x7F);
    }

    public static String isoBytesToText(byte[] data, int off, int len) {
        // 与 Windows 版 CP_ACP（简体中文 936）接近：先严格 UTF-8，否则 GB18030
        if (len <= 0) return "";
        byte[] copy = new byte[len];
        System.arraycopy(data, off, copy, 0, len);
        String s = new String(copy, Charset.forName("ISO-8859-1"));
        // ID3 编码 0 在中文 Windows 上实际是 GBK；若只含 Latin-1 高位字符，尝试按 GB18030 解码
        boolean high = false;
        for (int i = 0; i < len; i++) {
            if ((copy[i] & 0xFF) >= 0x80) { high = true; break; }
        }
        if (!high) return s;
        try {
            String gb = new String(copy, GB18030);
            return gb;
        } catch (Exception e) {
            return s;
        }
    }

    public static String cleanTagText(String text) {
        if (text == null) return "";
        StringBuilder out = new StringBuilder(text.length());
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c != 0) out.append(c);
        }
        String t = trim(out.toString());
        int end = t.length();
        while (end > 0 && t.charAt(end - 1) == 0) end--;
        return end == t.length() ? t : t.substring(0, end);
    }
}
