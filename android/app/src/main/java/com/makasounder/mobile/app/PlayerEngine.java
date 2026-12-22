package com.makasounder.mobile.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.AudioManager;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

import com.makasounder.mobile.R;
import com.makasounder.mobile.core.LrcParser;
import com.makasounder.mobile.core.LyricService;
import com.makasounder.mobile.core.OnlineService;
import com.makasounder.mobile.core.OnlineTrack;
import com.makasounder.mobile.core.PlaybackLogic;
import com.makasounder.mobile.core.TagReader;
import com.makasounder.mobile.core.Track;
import com.makasounder.mobile.core.TrackInfo;
import com.makasounder.mobile.core.Utilities;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * 移动版播放引擎：
 *  - 播放后端使用系统自带 MediaPlayer（对应“优先系统解码器”的思路），
 *    失败时生成只含音频帧的临时 MP3 副本重试（参照实现 MakeCleanMp3）。
 *  - 元数据、歌词、封面、在线下载均与参考实现逻辑一致。
 * 所有公开方法应在主线程调用。
 */
public final class PlayerEngine {
    public interface Listener {
        void onPlayerChanged(int flags);
    }

    public static final int FLAG_STATE = 1;
    public static final int FLAG_TRACK = 2;
    public static final int FLAG_PLAYLIST = 4;
    public static final int FLAG_LYRICS = 8;
    public static final int FLAG_MODE = 16;

    private final Context ctx;
    public final Settings settings;
    private final OnlineService online;
    private final File cacheDir;
    private final File lyricsDir;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final CopyOnWriteArrayList<Listener> listeners = new CopyOnWriteArrayList<Listener>();
    private final AudioManager audioManager;

    private MediaPlayer player;
    private boolean prepared = false;
    private boolean playing = false;
    private boolean pausedByFocus = false;
    private long lastPositionMs = 0;
    private double durationSec = 0;
    private int generation = 0;
    private File currentCleanFile;
    private File currentSourceFile;

    public final List<Track> playlist = new ArrayList<Track>();
    public int currentIndex = -1;
    public int playMode = 0;
    public int sortMode = 0;
    public final List<Integer> recentHistory = new ArrayList<Integer>();
    public TrackInfo currentInfo = new TrackInfo();
    public final LyricService lyrics = new LyricService();
    public Bitmap artworkBitmap;
    private Bitmap placeholder;
    public String statusText = "就绪";
    /** 列表为空时按播放键的兜底动作（由 Activity 设置为打开文件选择器）。 */
    public Runnable onEmptyPlaylistPlay;

    private final AudioManager.OnAudioFocusChangeListener focusListener =
            new AudioManager.OnAudioFocusChangeListener() {
                public void onAudioFocusChange(int change) {
                    if (change == AudioManager.AUDIOFOCUS_LOSS
                            || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                        if (playing) {
                            pausedByFocus = change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT;
                            pauseInternal();
                        }
                    } else if (change == AudioManager.AUDIOFOCUS_GAIN && pausedByFocus) {
                        pausedByFocus = false;
                        playInternal();
                    }
                }
            };

    private final BroadcastReceiver noisyReceiver = new BroadcastReceiver() {
        public void onReceive(Context context, Intent intent) {
            if (AudioManager.ACTION_AUDIO_BECOMING_NOISY.equals(intent.getAction())) {
                if (playing) pauseInternal();
            }
        }
    };

    public PlayerEngine(MakaApp app) {
        this.ctx = app;
        this.settings = app.settings;
        this.online = app.online;
        this.cacheDir = app.cacheDir;
        this.lyricsDir = new File(ctx.getFilesDir(), "lyrics");
        if (!lyricsDir.exists()) lyricsDir.mkdirs();
        this.audioManager = (AudioManager) ctx.getSystemService(Context.AUDIO_SERVICE);
        this.playMode = settings.playMode;
        this.sortMode = settings.sortMode;

        List<Track> saved = Settings.loadPlaylist(ctx);
        if (saved != null) playlist.addAll(saved);

        try { placeholder = BitmapFactory.decodeResource(ctx.getResources(), R.drawable.placeholder); } catch (Throwable ignored) {}
        try {
            ctx.registerReceiver(noisyReceiver, new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY));
        } catch (Throwable ignored) {}
    }

    // ------------------------------------------------------------ listeners

    public void addListener(Listener l) {
        if (l != null && !listeners.contains(l)) listeners.add(l);
    }

    public void removeListener(Listener l) {
        listeners.remove(l);
    }

    public void notifyChanged(final int flags) {
        main.post(new Runnable() {
            public void run() {
                for (Listener l : listeners) {
                    try { l.onPlayerChanged(flags); } catch (Throwable ignored) {}
                }
            }
        });
    }

    // ------------------------------------------------------------ basics

    public boolean isPlaying() { return playing; }
    public boolean isPrepared() { return prepared; }
    public double getDurationSec() { return durationSec; }
    public int getVolumePercent() { return settings.volume; }
    public Track currentTrack() {
        if (currentIndex < 0 || currentIndex >= playlist.size()) return null;
        return playlist.get(currentIndex);
    }
    public String currentTitle() {
        Track t = currentTrack();
        return t == null ? "" : t.displayTitle();
    }
    public String currentArtist() {
        Track t = currentTrack();
        return t == null ? "" : t.displayArtist();
    }
    public String currentAlbum() {
        Track t = currentTrack();
        return t == null ? "" : (t.album == null ? "" : t.album);
    }
    public Bitmap getArtwork() { return artworkBitmap != null ? artworkBitmap : placeholder; }
    public Bitmap getPlaceholder() { return placeholder; }

    public long getPositionMs() {
        if (player != null && prepared) {
            try {
                int p = player.getCurrentPosition();
                lastPositionMs = p;
                return p;
            } catch (Throwable ignored) {}
        }
        return lastPositionMs;
    }

    public double getPositionSec() { return getPositionMs() / 1000.0; }

    public LrcParser.LyricLine currentLyricLine() {
        return lyrics.currentLine(getPositionSec());
    }

    public String currentLyricText() {
        LrcParser.LyricLine line = currentLyricLine();
        if (line != null && line.text != null && !line.text.isEmpty()) return line.text;
        return lyrics.hasAny() ? "♪" : "暂无歌词";
    }

    private void setStatus(String text) {
        statusText = text == null ? "" : text;
    }

    // ------------------------------------------------------------ audio focus

    private void requestFocus() {
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                // 使用旧重载在 26+ 已废弃但仍可用；避免额外 API 依赖
                audioManager.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC,
                        AudioManager.AUDIOFOCUS_GAIN);
            } else {
                audioManager.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC,
                        AudioManager.AUDIOFOCUS_GAIN);
            }
        } catch (Throwable ignored) {}
    }

    private void abandonFocus() {
        try { audioManager.abandonAudioFocus(focusListener); } catch (Throwable ignored) {}
    }

    // ------------------------------------------------------------ playback control

    public void togglePlayPause() {
        if (playlist.isEmpty()) {
            if (onEmptyPlaylistPlay != null) onEmptyPlaylistPlay.run();
            return;
        }
        if (currentIndex < 0) {
            playIndex(0, true);
            return;
        }
        if (player == null || !prepared) {
            playIndex(currentIndex, true);
            return;
        }
        if (durationSec > 0 && getPositionSec() >= durationSec - 0.25 && !playing) {
            playIndex(currentIndex, true);
            return;
        }
        if (playing) {
            pauseInternal();
            setStatus("已暂停：" + currentTitle());
        } else {
            playInternal();
            setStatus("正在播放：" + currentTitle());
        }
        notifyChanged(FLAG_STATE);
    }

    private void playInternal() {
        if (player == null || !prepared) return;
        requestFocus();
        try {
            player.start();
            playing = true;
            pausedByFocus = false;
            PlaybackService.beginPlayback(ctx);
        } catch (Throwable e) {
            setStatus("播放操作失败：" + e.getMessage());
        }
    }

    private void pauseInternal() {
        if (player != null && prepared && playing) {
            try { player.pause(); } catch (Throwable ignored) {}
        }
        playing = false;
        abandonFocus();
        notifyChanged(FLAG_STATE);
        PlaybackService.ensureNotification(ctx);
    }

    public void seekToSec(double seconds) {
        if (seconds < 0) seconds = 0;
        if (durationSec > 0 && seconds > durationSec) seconds = durationSec;
        long ms = (long) (seconds * 1000.0);
        lastPositionMs = ms;
        if (player != null && prepared) {
            try { player.seekTo((int) ms); } catch (Throwable ignored) {}
        }
        notifyChanged(FLAG_STATE);
    }

    public void setVolumePercent(int percent) {
        int v = Utilities.clamp(percent, 0, 100);
        settings.volume = v;
        settings.save();
        applyVolumeToPlayer();
        notifyChanged(FLAG_STATE);
    }

    private void applyVolumeToPlayer() {
        if (player == null) return;
        float v = settings.volume / 100.0f;
        try { player.setVolume(v, v); } catch (Throwable ignored) {}
    }

    public void setPlayMode(int mode) {
        playMode = Utilities.clamp(mode, 0, 3);
        settings.playMode = playMode;
        settings.save();
        String[] names = {"顺序播放", "单曲循环", "随机播放", "伪随机（iPod）"};
        setStatus("播放模式：" + names[playMode]);
        notifyChanged(FLAG_MODE);
    }

    public void setSortMode(int mode) {
        sortMode = Utilities.clamp(mode, 0, 2);
        settings.sortMode = sortMode;
        settings.save();
        Track playingTrack = currentTrack();
        String[] names = {"自定义", "字典序", "随机"};
        if (sortMode == PlaybackLogic.SORT_RANDOM || sortMode == PlaybackLogic.SORT_LEXICO) {
            PlaybackLogic.applySort(playlist, sortMode, PlaybackLogic.runtimeSeed(currentIndex, true));
            recentHistory.clear();
            if (playingTrack != null) {
                for (int i = 0; i < playlist.size(); i++) {
                    if (playlist.get(i) == playingTrack) { currentIndex = i; break; }
                }
            }
        }
        setStatus("排序：" + names[sortMode]);
        savePlaylist();
        notifyChanged(FLAG_PLAYLIST | FLAG_MODE);
    }

    // ------------------------------------------------------------ playlist ops

    public void savePlaylist() {
        Settings.savePlaylist(ctx, playlist, playMode, sortMode);
    }

    public boolean addTrack(Track t, boolean notify) {
        if (t == null) return false;
        for (Track existing : playlist) {
            if (!t.path.isEmpty() && existing.path.equals(t.path)) return false;
            if (t.isOnlineTrack() && existing.onlineTrackId.equals(t.onlineTrackId) && !t.onlineTrackId.isEmpty()) {
                return false;
            }
        }
        playlist.add(t);
        if (notify) {
            savePlaylist();
            notifyChanged(FLAG_PLAYLIST);
        }
        return true;
    }

    public void addLocalFile(String path) {
        addTrack(Track.fromLocalFile(path), true);
    }

    public void removeTrack(int index) {
        if (index < 0 || index >= playlist.size()) return;
        boolean wasCurrent = index == currentIndex;
        playlist.remove(index);
        if (wasCurrent) {
            stopPlaybackInternal();
            currentIndex = -1;
            currentInfo = new TrackInfo();
            lyrics.clear();
            artworkBitmap = null;
        } else if (index < currentIndex) {
            currentIndex--;
        }
        recentHistory.clear();
        savePlaylist();
        notifyChanged(FLAG_PLAYLIST | FLAG_TRACK);
    }

    public void clearPlaylist() {
        stopPlaybackInternal();
        playlist.clear();
        currentIndex = -1;
        recentHistory.clear();
        currentInfo = new TrackInfo();
        lyrics.clear();
        artworkBitmap = null;
        setStatus("已清空播放列表");
        savePlaylist();
        notifyChanged(FLAG_PLAYLIST | FLAG_TRACK | FLAG_LYRICS | FLAG_STATE);
    }

    private void releasePlayer() {
        if (player != null) {
            try { player.reset(); } catch (Throwable ignored) {}
            try { player.release(); } catch (Throwable ignored) {}
            player = null;
        }
        prepared = false;
    }

    public void stopPlaybackInternal() {
        generation++;
        releasePlayer();
        playing = false;
        pausedByFocus = false;
        lastPositionMs = 0;
        abandonFocus();
        removeCleanFile();
        PlaybackService.ensureNotification(ctx);
    }

    private void removeCleanFile() {
        if (currentCleanFile != null) {
            try { if (currentCleanFile.exists()) currentCleanFile.delete(); } catch (Throwable ignored) {}
            currentCleanFile = null;
        }
    }

    // ------------------------------------------------------------ play index (with online refresh)

    public void playIndex(int index, boolean autoplay) {
        if (index < 0 || index >= playlist.size()) return;
        final int gen = ++generation;
        final Track track = playlist.get(index);
        if (track.isOnlineTrack() && !track.onlineUrl.isEmpty()) {
            setStatus("在线播放：正在获取 " + track.displayTitle() + " …");
            notifyChanged(FLAG_STATE);
            final String oldPath = track.path;
            new Thread(new Runnable() {
                public void run() {
                    try {
                        OnlineTrack item = new OnlineTrack();
                        item.id = track.onlineTrackId;
                        item.title = track.displayTitle();
                        item.artist = track.displayArtist();
                        item.downloadUrl = track.onlineUrl;
                        if (track.onlineExt != null && !track.onlineExt.isEmpty()) item.ext = track.onlineExt;
                        File fresh = online.downloadTrack(item, cacheDir, false);
                        final String newPath = fresh.getAbsolutePath();
                        main.post(new Runnable() {
                            public void run() {
                                if (gen != generation) return;
                                if (!oldPath.isEmpty() && !oldPath.equals(newPath)) {
                                    try { new File(oldPath).delete(); } catch (Throwable ignored) {}
                                }
                                track.path = newPath;
                                startTrackAt(index, autoplay, gen);
                            }
                        });
                    } catch (final Exception e) {
                        main.post(new Runnable() {
                            public void run() {
                                if (gen != generation) return;
                                setStatus("在线播放失败：" + (e.getMessage() == null ? "下载失败" : e.getMessage()));
                                notifyChanged(FLAG_STATE);
                            }
                        });
                    }
                }
            }).start();
            return;
        }
        startTrackAt(index, autoplay, gen);
    }

    /** 在线搜索“流式播放”：下载到临时缓存、加入播放列表并播放（对应 PlayOnlineTrack）。 */
    public void playOnlineTrack(final OnlineTrack t) {
        if (t == null) return;
        final int gen = ++generation;
        setStatus("正在获取：" + t.title);
        notifyChanged(FLAG_STATE);
        new Thread(new Runnable() {
            public void run() {
                try {
                    File f = online.downloadTrack(t, cacheDir, false);
                    final Track track = new Track();
                    track.path = f.getAbsolutePath();
                    track.title = t.title;
                    track.artist = t.artist;
                    track.album = t.album;
                    track.isOnline = true;
                    track.onlineTrackId = t.id;
                    track.onlineUrl = t.downloadUrl;
                    track.onlineExt = t.ext;
                    track.hasArtwork = t.hasArtwork;
                    final String lyric = safeLyric(t.id);
                    main.post(new Runnable() {
                        public void run() {
                            if (gen != generation) return;
                            playlist.add(track);
                            savePlaylist();
                            notifyChanged(FLAG_PLAYLIST);
                            startTrackAt(playlist.size() - 1, true, gen);
                        }
                    });
                } catch (final Exception e) {
                    main.post(new Runnable() {
                        public void run() {
                            setStatus("在线播放失败：" + (e.getMessage() == null ? "下载失败" : e.getMessage()));
                            notifyChanged(FLAG_STATE);
                        }
                    });
                }
            }
        }).start();
    }

    private String safeLyric(String trackId) {
        if (trackId == null || trackId.isEmpty()) return "";
        try { return online.lyricContent(trackId, ""); } catch (Exception e) { return ""; }
    }

    private void startTrackAt(final int index, final boolean autoplay, final int gen) {
        if (index < 0 || index >= playlist.size()) return;
        final Track track = playlist.get(index);
        currentIndex = index;
        PlaybackLogic.addRecentHistory(recentHistory, index);
        currentInfo = new TrackInfo();
        lyrics.clear();
        artworkBitmap = null;
        lastPositionMs = 0;
        durationSec = track.durationSec;
        setStatus("正在加载：" + track.displayTitle());
        notifyChanged(FLAG_TRACK | FLAG_LYRICS | FLAG_STATE);

        new Thread(new Runnable() {
            public void run() {
                final TrackInfo info;
                final File playable;
                try {
                    playable = resolvePlayableFile(track);
                } catch (Exception e) {
                    main.post(new Runnable() {
                        public void run() {
                            if (gen != generation) return;
                            setStatus("无法播放：" + track.displayTitle() + " · 无法读取文件");
                            notifyChanged(FLAG_STATE);
                        }
                    });
                    return;
                }
                if (playable == null) {
                    main.post(new Runnable() {
                        public void run() {
                            if (gen != generation) return;
                            setStatus("无法播放：" + track.displayTitle() + " · 无法读取文件");
                            notifyChanged(FLAG_STATE);
                        }
                    });
                    return;
                }
                info = new TagReader().read(playable, true, true);
                if (info.title != null && !info.title.isEmpty()) track.title = info.title;
                if (!info.artist.isEmpty()) track.artist = info.artist;
                if (!info.album.isEmpty()) track.album = info.album;
                track.durationSec = info.durationSec;
                track.hasArtwork = info.hasArtwork;
                track.codec = info.codec;

                final LyricService tmpLyrics = new LyricService();
                if (track.isOnlineTrack() && !track.onlineTrackId.isEmpty()) {
                    String onlineLrc = safeLyric(track.onlineTrackId);
                    if (onlineLrc != null && !onlineLrc.trim().isEmpty()) {
                        tmpLyrics.loadTextForOnline(onlineLrc);
                    }
                } else {
                    tmpLyrics.loadForTrack(track.path, info.title, info.embeddedLyrics,
                            new LyricService.SidecarFinder() {
                                public String findLrc(String audioUri, String fileName) {
                                    return findSidecarText(track, fileName);
                                }
                            });
                }

                Bitmap art = null;
                if (info.artwork.valid()) {
                    art = decodeArtwork(info.artwork.bytes);
                } else if (track.isOnlineTrack() && track.hasArtwork) {
                    OnlineTrack ot = new OnlineTrack();
                    ot.id = track.onlineTrackId;
                    ot.hasArtwork = true;
                    File af = online.downloadArtwork(ot, cacheDir);
                    if (af != null && af.isFile()) {
                        try { art = BitmapFactory.decodeFile(af.getAbsolutePath()); } catch (Throwable ignored) {}
                    }
                }

                final Bitmap finalArt = art;
                main.post(new Runnable() {
                    public void run() {
                        if (gen != generation) return;
                        currentInfo = info;
                        artworkBitmap = finalArt;
                        lyrics.clear();
                        if (tmpLyrics.hasAny()) copyLyrics(tmpLyrics, lyrics);
                        openPlayerFile(playable, autoplay, gen, 0);
                    }
                });
            }
        }).start();
    }

    private static void copyLyrics(LyricService from, LyricService to) {
        to.clear();
        if (from.rawText() == null || from.rawText().isEmpty()) return;
        to.loadTextForOnline(from.rawText());
        to.setSource(from.source());
        to.setTimed(from.isTimed());
    }

    private void openPlayerFile(final File file, final boolean autoplay, final int gen, final int attempt) {
        if (gen != generation) return;
        releasePlayer();
        currentSourceFile = file;
        try {
            MediaPlayer mp = new MediaPlayer();
            mp.setAudioStreamType(AudioManager.STREAM_MUSIC);
            mp.setDataSource(file.getAbsolutePath());
            mp.setOnCompletionListener(new MediaPlayer.OnCompletionListener() {
                public void onCompletion(MediaPlayer m) {
                    if (gen != generation) return;
                    onTrackCompleted();
                }
            });
            mp.setOnErrorListener(new MediaPlayer.OnErrorListener() {
                public boolean onError(MediaPlayer m, int what, int extra) {
                    if (gen != generation) return true;
                    onPlayerError(what, extra, file, autoplay, gen, attempt);
                    return true;
                }
            });
            mp.prepare();
            player = mp;
            prepared = true;
            double d = mp.getDuration() / 1000.0;
            if (d > 0) durationSec = d;
            Track t = currentTrack();
            if (t != null && d > 0) t.durationSec = d;
            applyVolumeToPlayer();
            if (autoplay) {
                playInternal();
                setStatus("正在播放：" + currentTitle());
            } else {
                playing = false;
                setStatus("已就绪：" + currentTitle());
            }
            if (!lyrics.hasAny()) statusText += " · 未找到歌词";
            savePlaylist();
            notifyChanged(FLAG_TRACK | FLAG_LYRICS | FLAG_STATE);
        } catch (Throwable e) {
            onPlayerError(-1, 0, file, autoplay, gen, attempt);
        }
    }

    private void onPlayerError(final int what, final int extra, final File file,
                               final boolean autoplay, final int gen, final int attempt) {
        if (gen != generation) return;
        releasePlayer();
        playing = false;
        if (attempt == 0) {
            setStatus("尝试使用清理标签后的临时副本…");
            notifyChanged(FLAG_STATE);
            new Thread(new Runnable() {
                public void run() {
                    final File clean = makeCleanMp3(file);
                    main.post(new Runnable() {
                        public void run() {
                            if (gen != generation) return;
                            if (clean != null) {
                                removeCleanFile();
                                currentCleanFile = clean;
                                openPlayerFile(clean, autoplay, gen, 1);
                            } else {
                                setStatus("无法播放：" + currentTitle() + " · 解码失败");
                                notifyChanged(FLAG_STATE);
                            }
                        }
                    });
                }
            }).start();
            return;
        }
        setStatus("无法播放：" + currentTitle() + " · 解码失败");
        notifyChanged(FLAG_STATE);
    }

    private void onTrackCompleted() {
        playing = false;
        lastPositionMs = (long) (durationSec * 1000);
        int count = playlist.size();
        if (count <= 0) return;
        int next = PlaybackLogic.pickNextIndex(playMode, currentIndex, count, recentHistory,
                PlaybackLogic.runtimeSeed(currentIndex, false), false);
        if (next < 0) return;
        playIndex(next, true);
        notifyChanged(FLAG_STATE);
    }

    public void playNextManual() {
        if (playlist.isEmpty()) return;
        int next = PlaybackLogic.manualNextIndex(currentIndex, playlist.size());
        if (next >= 0) playIndex(next, true);
    }

    public void playPrev() {
        if (playlist.isEmpty()) return;
        int prev = PlaybackLogic.manualPrevIndex(currentIndex, playlist.size());
        if (prev >= 0) playIndex(prev, true);
    }

    // ------------------------------------------------------------ file helpers

    /** content:// 转本地缓存文件；普通路径直接返回。 */
    private File resolvePlayableFile(Track track) throws Exception {
        String p = track.path;
        if (p == null) return null;
        if (p.startsWith("content://")) {
            String ext = Utilities.extensionOf(track.path);
            if (ext.isEmpty()) ext = ".mp3";
            File cached = new File(cacheDir, "src_" + Integer.toHexString(p.hashCode()) + ext);
            if (cached.isFile() && cached.length() > 0) return cached;
            InputStream in = ctx.getContentResolver().openInputStream(Uri.parse(p));
            if (in == null) return null;
            File tmp = new File(cacheDir, cached.getName() + ".tmp");
            try {
                Utilities.copy(in, new FileOutputStream(tmp));
            } finally {
                try { in.close(); } catch (Exception ignored) {}
            }
            if (cached.exists()) cached.delete();
            if (!tmp.renameTo(cached)) {
                Utilities.copy(new java.io.FileInputStream(tmp), new FileOutputStream(cached));
                tmp.delete();
            }
            return cached;
        }
        if (p.startsWith("file://")) p = p.substring(7);
        File f = new File(p);
        return f.isFile() ? f : null;
    }

    /** 生成只含 MPEG 音频帧的临时副本（参照实现 MakeCleanMp3）。 */
    private File makeCleanMp3(File src) {
        RandomAccessFile in = null;
        try {
            in = new RandomAccessFile(src, "r");
            long size = in.length();
            if (size < 32) return null;
            byte[] header = new byte[10];
            in.seek(0);
            in.readFully(header);
            if (header[0] != 'I' || header[1] != 'D' || header[2] != '3') return null;
            long tagSize = Utilities.syncSafe32(header, 6);
            long audioStart = 10 + tagSize;
            if (audioStart >= size) return null;
            byte[] scan = Utilities.readAt(in, audioStart, (int) Math.min(64 * 1024, size - audioStart));
            if (scan == null) return null;
            long found = -1;
            for (int i = 0; i + 4 <= scan.length; i++) {
                if ((scan[i] & 0xFF) == 0xFF && (scan[i + 1] & 0xE0) == 0xE0) {
                    int version = (scan[i + 1] >> 3) & 3;
                    int layer = (scan[i + 1] >> 1) & 3;
                    int bitrate = (scan[i + 2] >> 4) & 0x0F;
                    int rate = (scan[i + 2] >> 2) & 3;
                    if (version != 1 && layer != 0 && bitrate != 0 && bitrate != 15 && rate != 3) {
                        found = audioStart + i;
                        break;
                    }
                }
            }
            if (found < 0) return null;
            long audioEnd = size;
            if (audioEnd >= 128) {
                byte[] tag = Utilities.readAt(in, audioEnd - 128, 3);
                if (tag != null && tag.length == 3 && tag[0] == 'T' && tag[1] == 'A' && tag[2] == 'G') {
                    audioEnd -= 128;
                }
            }
            if (audioEnd <= found + 16) return null;
            File out = new File(cacheDir, "mks_clean_" + Integer.toHexString(src.getAbsolutePath().hashCode()) + ".mp3");
            in.seek(found);
            FileOutputStream fos = new FileOutputStream(out);
            try {
                byte[] buf = new byte[65536];
                long remaining = audioEnd - found;
                while (remaining > 0) {
                    int r = in.read(buf, 0, (int) Math.min(buf.length, remaining));
                    if (r <= 0) break;
                    fos.write(buf, 0, r);
                    remaining -= r;
                }
            } finally {
                fos.close();
            }
            return out;
        } catch (Exception e) {
            return null;
        } finally {
            if (in != null) {
                try { in.close(); } catch (Exception ignored) {}
            }
        }
    }

    // ------------------------------------------------------------ lyrics sidecar

    public File appLyricsFile(String name) {
        String safe = name == null ? "" : name;
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < safe.length(); i++) {
            char c = safe.charAt(i);
            if (c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' || c == '>' || c == '|') c = '_';
            sb.append(c);
        }
        return new File(lyricsDir, sb.toString() + ".lrc");
    }

    private String findSidecarText(Track track, String fileName) {
        if (fileName == null || fileName.isEmpty()) return null;
        // 1) 音频同目录（对应同名 .lrc 查找，大小写不敏感）
        String p = track.path;
        if (p != null && !p.startsWith("content://")) {
            if (p.startsWith("file://")) p = p.substring(7);
            File dir = new File(p).getParentFile();
            if (dir != null && dir.isDirectory()) {
                File direct = new File(dir, fileName + ".lrc");
                if (direct.isFile()) return readText(direct);
                String wanted = (fileName + ".lrc").toLowerCase();
                File[] files = dir.listFiles();
                if (files != null) {
                    for (File f : files) {
                        if (f.isFile() && f.getName().toLowerCase().equals(wanted)) return readText(f);
                    }
                }
            }
        }
        // 2) 应用歌词目录（歌词制作器在受限存储下保存的位置）
        File appLrc = appLyricsFile(fileName);
        if (appLrc.isFile()) return readText(appLrc);
        return null;
    }

    private static String readText(File f) {
        try { return Utilities.readTextFile(f, 4 * 1024 * 1024); } catch (Exception e) { return null; }
    }

    /** 歌词制作器保存 LRC 时调用：优先写音频同目录，受限时写入应用歌词目录。 */
    public File saveLrcForTrack(Track track, String content) throws Exception {
        File written = null;
        if (track != null) {
            String p = track.path;
            if (p != null && !p.startsWith("content://")) {
                if (p.startsWith("file://")) p = p.substring(7);
                File audio = new File(p);
                File dir = audio.getParentFile();
                if (dir != null) {
                    File sibling = new File(dir, Utilities.stemOf(audio.getName()) + ".lrc");
                    try {
                        Utilities.writeFile(sibling, content.getBytes(Utilities.UTF8));
                        written = sibling;
                    } catch (Exception ignored) {}
                }
            }
            try {
                File app = appLyricsFile(Utilities.stemOf(Utilities.fileNameOf(
                        track.path.startsWith("content://") ? track.displayTitle() : track.path)));
                Utilities.writeFile(app, content.getBytes(Utilities.UTF8));
                if (written == null) written = app;
            } catch (Exception ignored) {}
        }
        if (written == null) throw new Exception("无法写入歌词文件");
        return written;
    }

    public void reloadLyricsForCurrent() {
        Track t = currentTrack();
        if (t == null) return;
        if (t.isOnlineTrack()) {
            final String tid = t.onlineTrackId;
            new Thread(new Runnable() {
                public void run() {
                    final String lrc = safeLyric(tid);
                    main.post(new Runnable() {
                        public void run() {
                            lyrics.clear();
                            if (lrc != null && !lrc.trim().isEmpty()) lyrics.loadTextForOnline(lrc);
                            notifyChanged(FLAG_LYRICS);
                        }
                    });
                }
            }).start();
            return;
        }
        LyricService ls = new LyricService();
        ls.loadForTrack(t.path, currentInfo.title, currentInfo.embeddedLyrics,
                new LyricService.SidecarFinder() {
                    public String findLrc(String audioUri, String fileName) {
                        return findSidecarText(currentTrack(), fileName);
                    }
                });
        lyrics.clear();
        if (ls.hasAny()) copyLyrics(ls, lyrics);
        notifyChanged(FLAG_LYRICS);
    }

    private Bitmap decodeArtwork(byte[] bytes) {
        if (bytes == null || bytes.length == 0) return null;
        try {
            BitmapFactory.Options bounds = new BitmapFactory.Options();
            bounds.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(bytes, 0, bytes.length, bounds);
            int sample = 1;
            int max = Math.max(bounds.outWidth, bounds.outHeight);
            while (max / sample > 512) sample *= 2;
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inSampleSize = sample;
            return BitmapFactory.decodeByteArray(bytes, 0, bytes.length, opts);
        } catch (Throwable t) {
            return null;
        }
    }

    /** 后台读取一首本地曲目的标签并更新列表显示（用于新添加的 content URI 曲目）。 */
    public void enrichTrackInBackground(final Track t) {
        if (t == null || t.isOnlineTrack()) return;
        new Thread(new Runnable() {
            public void run() {
                try {
                    File f = resolvePlayableFile(t);
                    if (f == null) return;
                    final TrackInfo info = new TagReader().read(f, false, false);
                    main.post(new Runnable() {
                        public void run() {
                            if (info.title != null && !info.title.isEmpty() && !info.title.equals(t.title)) t.title = info.title;
                            if (!info.artist.isEmpty()) t.artist = info.artist;
                            if (!info.album.isEmpty()) t.album = info.album;
                            if (info.durationSec > 0) t.durationSec = info.durationSec;
                            t.codec = info.codec;
                            savePlaylist();
                            notifyChanged(FLAG_PLAYLIST);
                        }
                    });
                } catch (Throwable ignored) {}
            }
        }).start();
    }

    /** 批量后台补全本地曲目标签（单线程顺序处理，避免一次添加大量文件时线程爆炸）。 */
    public void enrichTracksInBackground(final List<Track> tracks) {
        if (tracks == null || tracks.isEmpty()) return;
        new Thread(new Runnable() {
            public void run() {
                for (final Track t : tracks) {
                    if (t == null || t.isOnlineTrack()) continue;
                    try {
                        File f = resolvePlayableFile(t);
                        if (f == null) continue;
                        final TrackInfo info = new TagReader().read(f, false, false);
                        main.post(new Runnable() {
                            public void run() {
                                if (info.title != null && !info.title.isEmpty()) t.title = info.title;
                                if (!info.artist.isEmpty()) t.artist = info.artist;
                                if (!info.album.isEmpty()) t.album = info.album;
                                if (info.durationSec > 0) t.durationSec = info.durationSec;
                                t.codec = info.codec;
                                notifyChanged(FLAG_PLAYLIST);
                            }
                        });
                    } catch (Throwable ignored) {}
                }
                main.post(new Runnable() {
                    public void run() { savePlaylist(); }
                });
            }
        }).start();
    }

    /** 供插件设置状态栏文字。 */
    public void setExternalStatus(final String text) {
        main.post(new Runnable() {
            public void run() {
                setStatus(text);
                notifyChanged(FLAG_STATE);
            }
        });
    }

    /** 歌词版本切换或上传后，直接用新的在线歌词文本刷新当前歌词。 */
    public void applyOnlineLyrics(String text) {
        lyrics.clear();
        if (text != null && !text.trim().isEmpty()) lyrics.loadTextForOnline(text);
        notifyChanged(FLAG_LYRICS);
    }

    public void shutdown() {
        generation++;
        releasePlayer();
        removeCleanFile();
        try { ctx.unregisterReceiver(noisyReceiver); } catch (Throwable ignored) {}
    }
}
