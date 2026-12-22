package com.makasounder.mobile.core;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.List;

/**
 * 在线服务客户端，参照实现 src/online.cpp + http_client.cpp。
 * 仅使用 java.net.HttpURLConnection，不依赖第三方库；兼容 Android 4.x 与桌面 JVM。
 * 协议：GET /api/ping、POST /api/login、POST /api/register、GET /api/search?q=、
 * GET /api/download/{id}、GET /api/stream/{id}、GET /api/lyrics/{id}[/versions|/v/{vid}]、
 * POST /api/lyrics/upload、POST /api/lyrics/like、POST /api/upload（X-Filename 头）。
 */
public final class OnlineService {
    public static final class Auth {
        public String token = "";
        public String username = "";
    }

    private String server = "";
    private String token = "";
    private String username = "";
    private int timeoutMs = 15000;

    public void setServer(String baseUrl) {
        server = baseUrl == null ? "" : Utilities.trim(baseUrl);
        token = "";
        username = "";
    }

    public String server() { return server; }
    public void setToken(String t) { token = t == null ? "" : t; }
    public String token() { return token; }
    public void setUsername(String u) { username = u == null ? "" : u; }
    public String username() { return username; }
    public boolean isLoggedIn() { return !token.isEmpty(); }
    public boolean isConfigured() { return !server.isEmpty(); }
    public void clearToken() { token = ""; username = ""; }
    public void setTimeoutMs(int ms) { timeoutMs = ms; }

    private String absoluteUrl(String path) {
        if (path.startsWith("http://") || path.startsWith("https://")) return path;
        String base = server;
        while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
        if (!path.startsWith("/")) path = "/" + path;
        return base + path;
    }

    private HttpURLConnection open(String path, String method) throws IOException {
        URL url = new URL(absoluteUrl(path));
        HttpURLConnection conn = (HttpURLConnection) url.openConnection();
        conn.setConnectTimeout(timeoutMs);
        conn.setReadTimeout(timeoutMs);
        conn.setRequestMethod(method);
        conn.setUseCaches(false);
        conn.setRequestProperty("User-Agent", "MAKASOUNDER-Mobile/1.0");
        if (!token.isEmpty()) conn.setRequestProperty("Authorization", "Bearer " + token);
        return conn;
    }

    private static final class Resp {
        int code;
        byte[] bytes;
        String text() { return new String(bytes, Utilities.UTF8); }
    }

    private Resp readResponse(HttpURLConnection conn) throws IOException {
        int code = conn.getResponseCode();
        InputStream in = code >= 400 ? conn.getErrorStream() : conn.getInputStream();
        byte[] bytes = new byte[0];
        if (in != null) {
            try {
                ByteArrayOutputStream bos = new ByteArrayOutputStream();
                byte[] buf = new byte[8192];
                int r;
                while ((r = in.read(buf)) > 0) {
                    bos.write(buf, 0, r);
                    if (bos.size() > 64 * 1024 * 1024) break;
                }
                bytes = bos.toByteArray();
            } finally {
                try { in.close(); } catch (Exception ignored) {}
            }
        }
        Resp r = new Resp();
        r.code = code;
        r.bytes = bytes;
        return r;
    }

    private byte[] requestBytes(String path, String method, byte[] body, String contentType,
                                String extraHeader, String extraValue) throws IOException {
        HttpURLConnection conn = open(path, method);
        try {
            if (body != null) {
                conn.setDoOutput(true);
                if (contentType != null) conn.setRequestProperty("Content-Type", contentType);
                if (extraHeader != null) conn.setRequestProperty(extraHeader, extraValue);
                OutputStream out = conn.getOutputStream();
                try { out.write(body); } finally { out.close(); }
            } else if (extraHeader != null) {
                conn.setRequestProperty(extraHeader, extraValue);
            }
            int code = conn.getResponseCode();
            InputStream in = code >= 400 ? conn.getErrorStream() : conn.getInputStream();
            byte[] data = new byte[0];
            if (in != null) {
                try {
                    ByteArrayOutputStream bos = new ByteArrayOutputStream();
                    byte[] buf = new byte[8192];
                    int r;
                    while ((r = in.read(buf)) > 0) {
                        bos.write(buf, 0, r);
                        if (bos.size() > 64 * 1024 * 1024) break;
                    }
                    data = bos.toByteArray();
                } finally {
                    try { in.close(); } catch (Exception ignored) {}
                }
            }
            if (code < 200 || code >= 300) {
                String msg = "";
                try {
                    JsonValue j = JsonValue.parse(new String(data, Utilities.UTF8));
                    msg = j.string("error");
                } catch (Exception ignored) {}
                if (msg.isEmpty()) msg = "HTTP " + code;
                throw new IOException(msg);
            }
            return data;
        } finally {
            conn.disconnect();
        }
    }

    private String postJson(String path, String json) throws IOException {
        byte[] data = requestBytes(path, "POST", json.getBytes(Utilities.UTF8),
                "application/json; charset=utf-8", null, null);
        return new String(data, Utilities.UTF8);
    }

    public void testConnection() throws IOException {
        requestBytes("/api/ping", "GET", null, null, null, null);
    }

    public Auth login(String user, String password) throws IOException {
        String body = "{\"username\":\"" + Utilities.escapeJson(user) + "\",\"password\":\""
                + Utilities.escapeJson(password) + "\"}";
        String text = postJson("/api/login", body);
        JsonValue json = JsonValue.parse(text);
        Auth auth = new Auth();
        auth.token = json.string("token");
        auth.username = json.string("username");
        if (auth.token.isEmpty()) throw new IOException("服务器未返回 token");
        if (auth.username.isEmpty()) auth.username = user;
        token = auth.token;
        username = auth.username;
        return auth;
    }

    public Auth register(String user, String password) throws IOException {
        String body = "{\"username\":\"" + Utilities.escapeJson(user) + "\",\"password\":\""
                + Utilities.escapeJson(password) + "\"}";
        postJson("/api/register", body);
        return login(user, password);
    }

    public List<OnlineTrack> search(String query) throws IOException {
        List<OnlineTrack> results = new ArrayList<OnlineTrack>();
        if (query == null || query.isEmpty()) return results;
        byte[] data = requestBytes("/api/search?q=" + Utilities.urlEncode(query), "GET", null, null, null, null);
        parseTrackArray(new String(data, Utilities.UTF8), results);
        return results;
    }

    public List<OnlineTrack> library() throws IOException {
        List<OnlineTrack> results = new ArrayList<OnlineTrack>();
        byte[] data = requestBytes("/api/search?q=", "GET", null, null, null, null);
        parseTrackArray(new String(data, Utilities.UTF8), results);
        return results;
    }

    private static void parseTrackArray(String text, List<OnlineTrack> results) {
        JsonValue json = JsonValue.parse(text);
        if (!json.isArray()) return;
        for (JsonValue item : json.arrayValue) {
            OnlineTrack t = new OnlineTrack();
            t.id = item.string("id");
            t.title = item.string("title");
            t.artist = item.string("artist");
            t.album = item.string("album");
            t.duration = item.string("duration");
            t.downloadUrl = item.string("download");
            t.streamUrl = item.string("stream");
            t.ext = item.string("ext");
            t.hasLyrics = item.number("lyrics", 0) != 0;
            t.hasArtwork = item.number("artwork", 0) != 0;
            if (t.id.isEmpty()) continue;
            results.add(t);
        }
    }

    private static String sanitizeFileName(String name) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < name.length(); i++) {
            char c = name.charAt(i);
            if (c == '\\' || c == '/' || c == ':' || c == '*' || c == '?' || c == '"'
                    || c == '<' || c == '>' || c == '|') c = '_';
            sb.append(c);
        }
        String s = sb.toString();
        if (s.length() > 80) s = s.substring(0, 80);
        return s;
    }

    /**
     * 下载曲目到缓存目录。reuseCache=true（下载并加入列表）复用已有缓存；
     * reuseCache=false（播放时）每次写入独立临时文件，避免听到上一首旧缓存。
     */
    public File downloadTrack(OnlineTrack track, File cacheDir, boolean reuseCache) throws IOException {
        if (track.downloadUrl == null || track.downloadUrl.isEmpty()) {
            throw new IOException("该曲目没有可下载的地址");
        }
        if (!cacheDir.exists()) cacheDir.mkdirs();
        String filename = sanitizeFileName(track.title.isEmpty() ? track.id : track.title);
        String ext = Utilities.toLower(track.ext);
        if (ext.isEmpty()) ext = ".mp3";
        if (!ext.startsWith(".")) ext = "." + ext;
        File save = new File(cacheDir, filename + "_" + track.id + ext);
        if (reuseCache && save.isFile() && save.length() > 0) return save;
        if (!reuseCache) {
            save = new File(cacheDir, filename + "_" + track.id + "_p" + androidProcessId()
                    + "_" + Long.toHexString(System.currentTimeMillis()) + ext);
        }
        File tmp = new File(cacheDir, "mks_dl_" + Long.toHexString(System.currentTimeMillis())
                + "_" + ((int) (Math.random() * 100000)) + ".tmp");
        HttpURLConnection conn = open(track.downloadUrl, "GET");
        try {
            int code = conn.getResponseCode();
            if (code < 200 || code >= 300) throw new IOException("HTTP " + code);
            InputStream in = conn.getInputStream();
            FileOutputStream out = new FileOutputStream(tmp);
            try {
                byte[] buf = new byte[65536];
                int r;
                while ((r = in.read(buf)) > 0) out.write(buf, 0, r);
                out.flush();
            } finally {
                try { in.close(); } catch (Exception ignored) {}
                try { out.close(); } catch (Exception ignored) {}
            }
        } catch (IOException e) {
            tmp.delete();
            throw new IOException(e.getMessage() == null ? "下载失败" : e.getMessage());
        } finally {
            conn.disconnect();
        }
        if (save.exists()) save.delete();
        if (!tmp.renameTo(save)) {
            // 某些文件系统 rename 不可用，退化为复制
            try {
                byte[] data = Utilities.readFile(tmp, 512 * 1024 * 1024);
                Utilities.writeFile(save, data);
                tmp.delete();
            } catch (IOException e) {
                tmp.delete();
                throw new IOException("无法写入缓存");
            }
        }
        return save;
    }

    private static int androidProcessId() {
        // 不引用 android.os.Process，保持纯 Java 可测试
        return 1;
    }

    public String downloadLyrics(OnlineTrack track) throws IOException {
        if (!track.hasLyrics) return "";
        return lyricContent(track.id, "");
    }

    public String lyricContent(String trackId, String versionId) throws IOException {
        String path = (versionId == null || versionId.isEmpty())
                ? "/api/lyrics/" + trackId
                : "/api/lyrics/" + trackId + "/v/" + versionId;
        HttpURLConnection conn = open(path, "GET");
        try {
            int code = conn.getResponseCode();
            InputStream in = code >= 400 ? conn.getErrorStream() : conn.getInputStream();
            byte[] data = new byte[0];
            if (in != null) {
                try {
                    ByteArrayOutputStream bos = new ByteArrayOutputStream();
                    byte[] buf = new byte[8192];
                    int r;
                    while ((r = in.read(buf)) > 0) bos.write(buf, 0, r);
                    data = bos.toByteArray();
                } finally {
                    try { in.close(); } catch (Exception ignored) {}
                }
            }
            if (code < 200 || code >= 300) return "";
            return new String(data, Utilities.UTF8);
        } finally {
            conn.disconnect();
        }
    }

    public List<LyricVersion> lyricVersions(String trackId) throws IOException {
        List<LyricVersion> out = new ArrayList<LyricVersion>();
        byte[] data = requestBytes("/api/lyrics/" + trackId + "/versions", "GET", null, null, null, null);
        JsonValue j = JsonValue.parse(new String(data, Utilities.UTF8));
        if (!j.isArray()) return out;
        for (JsonValue item : j.arrayValue) {
            LyricVersion v = new LyricVersion();
            v.id = item.string("id");
            v.track = item.string("track");
            v.author = item.string("author");
            v.likes = (int) item.number("likes", 0);
            v.created = (long) item.number("created", 0);
            out.add(v);
        }
        return out;
    }

    public void uploadLyrics(String trackId, String content) throws IOException {
        String body = "{\"track\":\"" + Utilities.escapeJson(trackId) + "\",\"content\":\""
                + Utilities.escapeJson(content) + "\"}";
        postJson("/api/lyrics/upload", body);
    }

    public int likeLyrics(String trackId, String versionId) throws IOException {
        String body = "{\"track\":\"" + Utilities.escapeJson(trackId) + "\",\"version\":\""
                + Utilities.escapeJson(versionId) + "\"}";
        String text = postJson("/api/lyrics/like", body);
        JsonValue j = JsonValue.parse(text);
        return (int) j.number("likes", 0);
    }

    public void uploadTrack(File localPath) throws IOException {
        if (!localPath.isFile()) throw new IOException("无法读取文件");
        if (localPath.length() > 512L * 1024 * 1024) throw new IOException("文件超过 512 MB");
        byte[] data = Utilities.readFile(localPath, 512 * 1024 * 1024);
        requestBytes("/api/upload", "POST", data, "application/octet-stream",
                "X-Filename", localPath.getName());
    }

    /** 下载封面到缓存目录，返回文件；失败返回 null。 */
    public File downloadArtwork(OnlineTrack track, File cacheDir) {
        if (!track.hasArtwork) return null;
        if (!cacheDir.exists()) cacheDir.mkdirs();
        File save = new File(cacheDir, track.id + ".jpg");
        if (save.isFile() && save.length() > 0) return save;
        HttpURLConnection conn = null;
        try {
            conn = open("/api/artwork/" + track.id, "GET");
            int code = conn.getResponseCode();
            if (code < 200 || code >= 300) return null;
            InputStream in = conn.getInputStream();
            FileOutputStream out = new FileOutputStream(save);
            try {
                byte[] buf = new byte[16384];
                int r;
                while ((r = in.read(buf)) > 0) out.write(buf, 0, r);
            } finally {
                try { in.close(); } catch (Exception ignored) {}
                try { out.close(); } catch (Exception ignored) {}
            }
            return save;
        } catch (Exception e) {
            save.delete();
            return null;
        } finally {
            if (conn != null) conn.disconnect();
        }
    }
}
