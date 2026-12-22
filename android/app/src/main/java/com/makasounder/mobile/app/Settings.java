package com.makasounder.mobile.app;

import android.content.Context;
import android.content.SharedPreferences;

import com.makasounder.mobile.core.JsonValue;
import com.makasounder.mobile.core.Track;
import com.makasounder.mobile.core.Utilities;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/**
 * 设置与播放列表持久化。对应 %APPDATA%\MAKASOUNDER\settings.ini，
 * 在 Android 上使用 SharedPreferences（键名保持一致）加 filesDir/playlist.json。
 */
public final class Settings {
    private static final String PREF = "makasounder_settings";

    private SharedPreferences prefs;

    public int volume = 70;
    public boolean snapEnabled = true;
    public boolean peekEnabled = true;
    public boolean doubleClickFloat = false;
    public boolean hasFloatPos = false;
    public int floatX = 0;
    public int floatY = 0;
    public boolean floatCompact = false;
    public String lastDir = "";
    public String serverUrl = "";
    public String serverToken = "";
    public String serverUser = "";
    public int playMode = 0;
    public int sortMode = 0;

    public void load(Context ctx) {
        prefs = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
        volume = Utilities.clamp(prefs.getInt("volume", 70), 0, 100);
        snapEnabled = prefs.getBoolean("snap", true);
        peekEnabled = prefs.getBoolean("peek", true);
        doubleClickFloat = prefs.getBoolean("double_click_float", false);
        hasFloatPos = prefs.getBoolean("has_float_pos", false);
        floatX = prefs.getInt("float_x", 0);
        floatY = prefs.getInt("float_y", 0);
        floatCompact = prefs.getBoolean("float_compact", false);
        lastDir = prefs.getString("last_dir", "");
        serverUrl = prefs.getString("server_url", "");
        serverToken = prefs.getString("server_token", "");
        serverUser = prefs.getString("server_user", "");
        playMode = Utilities.clamp(prefs.getInt("play_mode", 0), 0, 3);
        sortMode = Utilities.clamp(prefs.getInt("sort_mode", 0), 0, 2);
    }

    public void save() {
        if (prefs == null) return;
        android.content.SharedPreferences.Editor ed = prefs.edit();
        ed.putInt("volume", volume)
                .putBoolean("snap", snapEnabled)
                .putBoolean("peek", peekEnabled)
                .putBoolean("double_click_float", doubleClickFloat)
                .putBoolean("has_float_pos", hasFloatPos)
                .putInt("float_x", floatX)
                .putInt("float_y", floatY)
                .putBoolean("float_compact", floatCompact)
                .putString("last_dir", lastDir == null ? "" : lastDir)
                .putString("server_url", serverUrl == null ? "" : serverUrl)
                .putString("server_token", serverToken == null ? "" : serverToken)
                .putString("server_user", serverUser == null ? "" : serverUser)
                .putInt("play_mode", playMode)
                .putInt("sort_mode", sortMode);
        // commit() 自 API 1 可用；apply() 是 API 9，Android 2.2 上不存在
        ed.commit();
    }

    public static File playlistFile(Context ctx) {
        return new File(ctx.getFilesDir(), "playlist.json");
    }

    public static void savePlaylist(Context ctx, List<Track> playlist, int playMode, int sortMode) {
        try {
            StringBuilder sb = new StringBuilder();
            sb.append("{\"tracks\":[");
            for (int i = 0; i < playlist.size(); i++) {
                Track t = playlist.get(i);
                if (i > 0) sb.append(',');
                sb.append('{');
                sb.append("\"path\":\"").append(Utilities.escapeJson(t.path)).append("\",");
                sb.append("\"title\":\"").append(Utilities.escapeJson(t.title)).append("\",");
                sb.append("\"artist\":\"").append(Utilities.escapeJson(t.artist)).append("\",");
                sb.append("\"album\":\"").append(Utilities.escapeJson(t.album)).append("\",");
                sb.append("\"year\":\"").append(Utilities.escapeJson(t.year)).append("\",");
                sb.append("\"genre\":\"").append(Utilities.escapeJson(t.genre)).append("\",");
                sb.append("\"codec\":\"").append(Utilities.escapeJson(t.codec)).append("\",");
                sb.append("\"duration\":").append(t.durationSec).append(',');
                sb.append("\"hasArtwork\":").append(t.hasArtwork).append(',');
                sb.append("\"isOnline\":").append(t.isOnline).append(',');
                sb.append("\"onlineTrackId\":\"").append(Utilities.escapeJson(t.onlineTrackId)).append("\",");
                sb.append("\"onlineUrl\":\"").append(Utilities.escapeJson(t.onlineUrl)).append("\",");
                sb.append("\"onlineExt\":\"").append(Utilities.escapeJson(t.onlineExt)).append("\"");
                sb.append('}');
            }
            sb.append("],\"playMode\":").append(playMode).append(",\"sortMode\":").append(sortMode).append('}');
            Utilities.writeFile(playlistFile(ctx), sb.toString().getBytes(Utilities.UTF8));
        } catch (Exception ignored) {}
    }

    public static List<Track> loadPlaylist(Context ctx) {
        List<Track> out = new ArrayList<Track>();
        try {
            File f = playlistFile(ctx);
            if (!f.isFile()) return out;
            JsonValue root = JsonValue.parse(Utilities.readTextFile(f, 16 * 1024 * 1024));
            JsonValue arr = root.get("tracks");
            if (arr == null || !arr.isArray()) return out;
            for (JsonValue j : arr.arrayValue) {
                Track t = new Track();
                t.path = j.string("path");
                t.title = j.string("title");
                t.artist = j.string("artist");
                t.album = j.string("album");
                t.year = j.string("year");
                t.genre = j.string("genre");
                t.codec = j.string("codec");
                t.durationSec = j.number("duration", 0);
                t.hasArtwork = j.get("hasArtwork") != null && j.get("hasArtwork").boolValue;
                t.isOnline = j.get("isOnline") != null && j.get("isOnline").boolValue;
                t.onlineTrackId = j.string("onlineTrackId");
                t.onlineUrl = j.string("onlineUrl");
                t.onlineExt = j.string("onlineExt");
                if (!t.path.isEmpty() || !t.onlineTrackId.isEmpty()) out.add(t);
            }
        } catch (Exception ignored) {}
        return out;
    }
}
