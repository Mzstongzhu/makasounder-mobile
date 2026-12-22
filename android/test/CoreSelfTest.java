import com.makasounder.mobile.core.*;

import java.io.*;
import java.util.*;

/** 核心模块自测：在普通桌面 JVM 上验证移植后的解析/歌词/播放逻辑。 */
public class CoreSelfTest {
    static int passed = 0;
    static int failed = 0;

    static void check(boolean cond, String name) {
        if (cond) { passed++; System.out.println("  [PASS] " + name); }
        else { failed++; System.out.println("  [FAIL] " + name); }
    }

    static byte[] concat(byte[]... arrs) {
        int n = 0;
        for (byte[] a : arrs) n += a.length;
        byte[] out = new byte[n];
        int p = 0;
        for (byte[] a : arrs) { System.arraycopy(a, 0, out, p, a.length); p += a.length; }
        return out;
    }

    static byte[] le32(long v) {
        return new byte[]{(byte) v, (byte) (v >> 8), (byte) (v >> 16), (byte) (v >> 24)};
    }

    static byte[] be32(long v) {
        return new byte[]{(byte) (v >> 24), (byte) (v >> 16), (byte) (v >> 8), (byte) v};
    }

    static byte[] be16(int v) {
        return new byte[]{(byte) (v >> 8), (byte) v};
    }

    static byte[] syncsafe(int v) {
        return new byte[]{(byte) ((v >> 21) & 0x7F), (byte) ((v >> 14) & 0x7F),
                (byte) ((v >> 7) & 0x7F), (byte) (v & 0x7F)};
    }

    static byte[] ascii(String s) {
        try { return s.getBytes("ISO-8859-1"); } catch (Exception e) { return new byte[0]; }
    }

    static byte[] utf8(String s) {
        try { return s.getBytes("UTF-8"); } catch (Exception e) { return new byte[0]; }
    }

    static byte[] id3Frame(String id, byte[] payload) {
        return concat(ascii(id), be32(payload.length), new byte[]{0, 0}, payload);
    }

    static byte[] textFrame(String id, String text) {
        return id3Frame(id, concat(new byte[]{3}, utf8(text)));
    }

    public static void main(String[] args) throws Exception {
        File dir = new File(System.getProperty("java.io.tmpdir"), "mks_core_test_" + System.currentTimeMillis());
        dir.mkdirs();

        System.out.println("== LRC 解析 ==");
        LrcParser.LrcParseResult lrc = LrcParser.parse("[ti:测试]\n[offset:500]\n[00:01.00][00:05.50]副歌\n[00:02.5]第二行\n[00:03]第三行\n纯文本行\n");
        check(lrc.timed, "带时间戳判定为 timed");
        check(lrc.lines.size() == 4, "多时间戳展开为 4 行");
        check(lrc.lines.get(0).timeMs == 1500 && lrc.lines.get(0).text.equals("副歌"), "offset 生效 + 第一行");
        check(lrc.lines.get(1).timeMs == 3000 && lrc.lines.get(1).text.equals("第二行"), "一位小数时间戳");
        check(lrc.lines.get(2).timeMs == 3500, "缺小数时间戳");
        check(lrc.lines.get(3).timeMs == 6000, "第二个时间戳 5.5s + offset");
        LrcParser.LrcParseResult plain = LrcParser.parse("第一句\n\n第二句\n[ar:某人]\n");
        check(!plain.timed && plain.lines.size() == 2 && plain.lines.get(1).text.equals("第二句"), "纯文本歌词");
        check(LrcParser.formatTimestamp(61234).equals("[01:01.23]"), "时间戳格式化");

        System.out.println("== ID3v2.3 / ID3v1 ==");
        byte[] png = new byte[]{(byte) 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4};
        byte[] apic = concat(new byte[]{3}, ascii("image/png"), new byte[]{0, 3}, new byte[]{0}, png);
        byte[] uslt = concat(new byte[]{3}, ascii("eng"), new byte[]{0}, utf8("[00:01.00]内嵌歌词"));
        byte[] id3Frames = concat(
                textFrame("TIT2", "测试歌曲"),
                textFrame("TPE1", "测试歌手"),
                textFrame("TALB", "测试专辑"),
                textFrame("TYER", "2026"),
                textFrame("TLEN", "245000"),
                id3Frame("APIC", apic),
                id3Frame("USLT", uslt));
        byte[] id3 = concat(ascii("ID3"), new byte[]{3, 0, 0}, syncsafe(id3Frames.length), id3Frames);
        // 加一个极简 MPEG 帧头用于时长估算（无 Xing 时按比特率 128kbps 估算）
        byte[] mp3Audio = new byte[16000];
        mp3Audio[0] = (byte) 0xFF; mp3Audio[1] = (byte) 0xFB; mp3Audio[2] = (byte) 0x90; mp3Audio[3] = 0x00;
        byte[] id3v1 = new byte[128];
        id3v1[0] = 'T'; id3v1[1] = 'A'; id3v1[2] = 'G';
        // ID3v1 标题留空，验证不覆盖 v2
        File mp3 = new File(dir, "song.mp3");
        Utilities.writeFile(mp3, concat(id3, mp3Audio, id3v1));
        TrackInfo info = new TagReader().read(mp3, true, true);
        check("测试歌曲".equals(info.title), "ID3v2 TIT2 中文");
        check("测试歌手".equals(info.artist), "ID3v2 TPE1");
        check("测试专辑".equals(info.album), "ID3v2 TALB");
        check("2026".equals(info.year), "ID3v2 TYER");
        check(Math.abs(info.durationSec - 245.0) < 0.01, "TLEN 时长: " + info.durationSec);
        check(info.artwork.valid() && info.artwork.mime.equals("image/png") && info.artwork.bytes.length == png.length, "APIC 封面");
        check(info.embeddedLyrics.contains("内嵌歌词") && !info.embeddedLyricsTimed || info.embeddedLyrics.contains("[00:01.00]"), "USLT 歌词: " + info.embeddedLyrics.replace("\n", "\\n"));
        check(info.hasArtwork, "hasArtwork");

        // 仅 ID3v1 的文件
        byte[] v1only = new byte[128];
        System.arraycopy(ascii("TAG"), 0, v1only, 0, 3);
        byte[] t1 = new byte[30];
        System.arraycopy(utf8("V1Title"), 0, t1, 0, 7);
        System.arraycopy(t1, 0, v1only, 3, 30);
        File mp3v1 = new File(dir, "v1.mp3");
        Utilities.writeFile(mp3v1, concat(mp3Audio, v1only));
        TrackInfo i1 = new TagReader().read(mp3v1, false, false);
        check("V1Title".equals(i1.title), "ID3v1 标题: " + i1.title);

        System.out.println("== ID3v2.4 SYLT ==");
        byte[] syltPayload = concat(new byte[]{0}, ascii("eng"), new byte[]{1, 1}, new byte[]{0},
                ascii("line1"), new byte[]{0}, be32(1000), ascii("line2"), new byte[]{0}, be32(2500));
        byte[] syltFrames = concat(
                concat(ascii("TIT2"), syncsafe(1 + 4), new byte[]{0, 0}, new byte[]{3}, utf8("Sylt")),
                concat(ascii("SYLT"), syncsafe(syltPayload.length), new byte[]{0, 0}, syltPayload));
        byte[] id3v24 = concat(ascii("ID3"), new byte[]{4, 0, 0}, syncsafe(syltFrames.length), syltFrames);
        File syltFile = new File(dir, "sylt.mp3");
        Utilities.writeFile(syltFile, concat(id3v24, mp3Audio));
        TrackInfo si = new TagReader().read(syltFile, false, true);
        check(si.embeddedLyricsTimed, "SYLT 生成同步歌词");
        check(si.embeddedLyrics.contains("[00:01.00]line1") && si.embeddedLyrics.contains("[00:02.50]line2"), "SYLT 内容: " + si.embeddedLyrics.replace("\r", "").replace("\n", " | "));

        System.out.println("== FLAC ==");
        byte[] siBlock = new byte[34];
        long sampleRate = 44100;
        long totalSamples = 441000;
        siBlock[10] = (byte) ((sampleRate >> 12) & 0xFF);
        siBlock[11] = (byte) ((sampleRate >> 4) & 0xFF);
        siBlock[12] = (byte) ((sampleRate & 0xF) << 4);
        siBlock[13] = (byte) ((totalSamples >> 32) & 0x0F);
        siBlock[14] = (byte) ((totalSamples >> 24) & 0xFF);
        siBlock[15] = (byte) ((totalSamples >> 16) & 0xFF);
        siBlock[16] = (byte) ((totalSamples >> 8) & 0xFF);
        siBlock[17] = (byte) (totalSamples & 0xFF);
        byte[] vc = concat(le32(0), le32(2),
                le32(16), ascii("TITLE=FlacSong!"),   // 15 chars? fix below
                le32(19), ascii("ARTIST=FlacArtistX"));
        // 用精确长度重算
        String e1 = "TITLE=FlacSong";
        String e2 = "ARTIST=FlacArtist";
        vc = concat(le32(0), le32(2), le32(e1.length()), utf8(e1), le32(e2.length()), utf8(e2));
        byte[] flacHeader = new byte[]{(byte) 0x84, (byte) ((vc.length >> 16) & 0xFF), (byte) ((vc.length >> 8) & 0xFF), (byte) (vc.length & 0xFF)};
        File flac = new File(dir, "test.flac");
        Utilities.writeFile(flac, concat(ascii("fLaC"), new byte[]{0x00, 0, 0, 34}, siBlock, flacHeader, vc));
        TrackInfo fi = new TagReader().read(flac, true, true);
        check("FLAC".equals(fi.codec), "FLAC codec");
        check("FlacSong".equals(fi.title) && "FlacArtist".equals(fi.artist), "FLAC Vorbis 注释");
        check(Math.abs(fi.durationSec - 10.0) < 0.001, "FLAC STREAMINFO 时长: " + fi.durationSec);

        System.out.println("== MP4 / M4A ==");
        byte[] dataName = concat(be32(1), new byte[]{0, 0, 0, 0}, utf8("M4ASong"));
        byte[] dataAtom = concat(be32(8 + dataName.length), ascii("data"), dataName);
        byte[] atomNam = concat(be32(8 + dataAtom.length), new byte[]{(byte) 0xA9, 'n', 'a', 'm'}, dataAtom);
        byte[] dataArtist = concat(be32(1), new byte[]{0, 0, 0, 0}, utf8("M4AArtist"));
        byte[] dataAtom2 = concat(be32(8 + dataArtist.length), ascii("data"), dataArtist);
        byte[] atomArt = concat(be32(8 + dataAtom2.length), new byte[]{(byte) 0xA9, 'A', 'R', 'T'}, dataAtom2);
        byte[] ilstPayload = concat(atomNam, atomArt);
        byte[] ilst = concat(be32(8 + ilstPayload.length), ascii("ilst"), ilstPayload);
        byte[] metaPayload = concat(new byte[]{0, 0, 0, 0}, ilst);
        byte[] meta = concat(be32(8 + metaPayload.length), ascii("meta"), metaPayload);
        byte[] udta = concat(be32(8 + meta.length), ascii("udta"), meta);
        byte[] mvhd = concat(be32(8 + 20), ascii("mvhd"), new byte[]{0, 0, 0, 0}, be32(0), be32(0), be32(1000), be32(5000));
        byte[] moovPayload = concat(mvhd, udta);
        byte[] moov = concat(be32(8 + moovPayload.length), ascii("moov"), moovPayload);
        byte[] ftypPayload = concat(ascii("isom"), be32(0), ascii("isom"));
        byte[] ftyp = concat(be32(8 + ftypPayload.length), ascii("ftyp"), ftypPayload);
        File m4a = new File(dir, "test.m4a");
        Utilities.writeFile(m4a, concat(ftyp, moov));
        TrackInfo mi = new TagReader().read(m4a, true, false);
        check("AAC / M4A".equals(mi.codec), "MP4 codec");
        check("M4ASong".equals(mi.title) && "M4AArtist".equals(mi.artist), "MP4 ilst 标签: " + mi.title + " / " + mi.artist);
        check(Math.abs(mi.durationSec - 5.0) < 0.001, "MP4 mvhd 时长: " + mi.durationSec);

        System.out.println("== WAV ==");
        byte[] fmt = concat(ascii("fmt "), le32(16), be16(1), be16(1), le32(8000), le32(16000), be16(2), be16(16));
        byte[] infoData = concat(ascii("INFO"), ascii("JUNK"), le32(0), ascii("INAM"), le32(5), ascii("Hello"), new byte[]{0});
        byte[] list = concat(ascii("LIST"), le32(infoData.length), infoData);
        byte[] dataChunk = concat(ascii("data"), le32(16000), new byte[16000]);
        byte[] wave = concat(ascii("RIFF"), le32(4 + fmt.length + list.length + dataChunk.length), ascii("WAVE"), fmt, list, dataChunk);
        File wav = new File(dir, "test.wav");
        Utilities.writeFile(wav, wave);
        TrackInfo wi = new TagReader().read(wav, false, false);
        check("Hello".equals(wi.title), "WAV LIST INFO 标题: " + wi.title);
        check(Math.abs(wi.durationSec - 1.0) < 0.001, "WAV 时长: " + wi.durationSec);

        System.out.println("== 歌词回退链 ==");
        File lrcFile = new File(dir, "song.lrc");
        Utilities.writeFile(lrcFile, utf8("[00:01.00]同名LRC歌词"));
        LyricService ls = new LyricService();
        LyricService.SidecarFinder finder = new LyricService.SidecarFinder() {
            public String findLrc(String audioUri, String name) {
                File f = new File(dir, name + ".lrc");
                if (!f.isFile()) return null;
                try { return Utilities.readTextFile(f, 4 * 1024 * 1024); } catch (Exception e) { return null; }
            }
        };
        boolean okSidecar = ls.loadForTrack(mp3.getAbsolutePath(), "测试歌曲", "[00:05.00]内嵌同步", finder);
        check(okSidecar && "内嵌同步歌词".equals(ls.source()) && ls.isTimed(), "内嵌同步歌词优先");
        LyricService ls2 = new LyricService();
        ls2.loadForTrack(mp3.getAbsolutePath(), "测试歌曲", "", finder);
        check("同名 LRC".equals(ls2.source()) && ls2.lineCount() == 1 && ls2.lines().get(0).text.equals("同名LRC歌词"), "同名 LRC 回退");
        check(ls2.indexAt(1.2) == 0 && ls2.indexAt(0.5) == -1, "歌词时间索引");
        // 标题 LRC：无同名 .lrc，但有 标题.lrc
        File mp3b = new File(dir, "other.mp3");
        Utilities.writeFile(mp3b, mp3Audio);
        File titleLrc = new File(dir, "TITLE.lrc");
        Utilities.writeFile(titleLrc, utf8("[00:02.00]标题歌词"));
        LyricService ls3 = new LyricService();
        ls3.loadForTrack(mp3b.getAbsolutePath(), "TITLE", "", finder);
        check("标题 LRC".equals(ls3.source()), "标题 LRC 回退: " + ls3.source());
        LyricService ls4 = new LyricService();
        ls4.loadForTrack(mp3b.getAbsolutePath(), "NOPE", "纯文本内嵌\n第二行", finder);
        check(ls4.hasAny() && !ls4.isTimed() && "内嵌歌词 · 未打轴".equals(ls4.source()), "内嵌纯文本回退");

        System.out.println("== 播放模式算法 ==");
        check(PlaybackLogic.manualNextIndex(2, 3) == 0 && PlaybackLogic.manualPrevIndex(0, 3) == 2, "手动切歌手动回绕");
        check(PlaybackLogic.pickNextIndex(1, 1, 3, new ArrayList<Integer>(), 1L, false) == 1, "单曲循环自动返回自身");
        check(PlaybackLogic.pickNextIndex(0, 2, 3, new ArrayList<Integer>(), 1L, false) == 0, "顺序播放回绕");
        List<Integer> recent = new ArrayList<Integer>();
        PlaybackLogic.addRecentHistory(recent, 2);
        PlaybackLogic.addRecentHistory(recent, 1);
        PlaybackLogic.addRecentHistory(recent, 2);
        check(recent.size() == 2 && recent.get(0) == 2 && recent.get(1) == 1, "最近历史去重置顶");
        // 伪随机：应优先选未在最近历史中的歌；当前曲目永不立即重复
        List<Integer> rec2 = new ArrayList<Integer>();
        for (int i = 2; i <= 10; i++) PlaybackLogic.addRecentHistory(rec2, i);
        int unseenPicked = 0;
        boolean neverCurrent = true;
        for (long seed = 1; seed <= 100; seed++) {
            int idx = PlaybackLogic.pickNextIndex(3, 1, 11, rec2, seed, false);
            if (idx == 1 || idx < 0 || idx >= 11) neverCurrent = false;
            if (idx == 0) unseenPicked++;
        }
        check(neverCurrent, "伪随机不立即重复当前曲目");
        check(unseenPicked >= 80, "伪随机优先选择未播过的歌 (" + unseenPicked + "/100)");
        // 随机模式不立即重复
        boolean noRepeat = true;
        for (long seed = 1; seed < 200; seed++) {
            if (PlaybackLogic.pickNextIndex(2, 4, 5, new ArrayList<Integer>(), seed, false) == 4) noRepeat = false;
        }
        check(noRepeat, "随机播放不立即重复当前曲目");

        System.out.println("== 列表排序 ==");
        List<Track> tracks = new ArrayList<Track>();
        Track a = new Track(); a.path = "/x/b.mp3"; a.title = "banana"; a.artist = "B";
        Track b = new Track(); b.path = "/x/a.mp3"; b.title = "Apple"; b.artist = "Z";
        Track c = new Track(); c.path = "/x/c.mp3"; c.title = "apple"; c.artist = "A";
        tracks.add(a); tracks.add(b); tracks.add(c);
        PlaybackLogic.applySort(tracks, 1, 1L);
        check(tracks.get(0).title.equals("apple") && tracks.get(0).artist.equals("A") && tracks.get(1).title.equals("Apple") && tracks.get(1).artist.equals("Z"), "字典序：标题不区分大小写，同标题按艺术家");
        List<Track> list2 = new ArrayList<Track>(tracks.subList(0, 3));
        PlaybackLogic.applySort(list2, 2, 12345L);
        check(list2.size() == 3 && list2.containsAll(tracks) && tracks.containsAll(list2), "随机排序保留全部元素");

        System.out.println("== JSON ==");
        JsonValue jv = JsonValue.parse("[{\"id\":\"a1\",\"title\":\"你好\",\"lyrics\":1,\"likes\":3.5,\"ok\":true}]");
        check(jv.isArray() && jv.arrayValue.get(0).string("title").equals("你好")
                && jv.arrayValue.get(0).number("lyrics", 0) == 1 && jv.arrayValue.get(0).string("missing").isEmpty(), "JSON 解析");

        System.out.println("== Base64 / URL 编码 / 文本解码 ==");
        check(new String(Utilities.base64Decode("SGVsbG8="), "UTF-8").equals("Hello"), "Base64 解码");
        check(Utilities.urlEncode("a b&中").equals("a%20b%26%E4%B8%AD"), "URL 编码: " + Utilities.urlEncode("a b&中"));
        String gbkText;
        try {
            gbkText = new String("[00:01.00]中文\n".getBytes("GBK"), "ISO-8859-1");
        } catch (Exception e) { gbkText = ""; }
        byte[] gbkBytes = "[00:01.00]中文".getBytes("GBK");
        check(Utilities.decodeTextBytes(gbkBytes).equals("[00:01.00]中文"), "GBK 歌词文件解码");
        check(Utilities.decodeTextBytes(new byte[]{(byte) 0xEF, (byte) 0xBB, (byte) 0xBF, 'A'}).equals("A"), "UTF-8 BOM");

        System.out.println("\n结果: " + passed + " 通过, " + failed + " 失败");
        if (failed > 0) System.exit(1);
    }

    static int PLAY_MODE(int m) { return m; }
}
