import com.makasounder.mobile.core.*;

import java.io.File;
import java.util.*;

/** 在线接口联调测试：需要先启动实现 /api/* 协议的测试服务端（--port 18080 --music ...）。 */
public class OnlineSelfTest {
    static int passed = 0, failed = 0;

    static void check(boolean cond, String name) {
        if (cond) { passed++; System.out.println("  [PASS] " + name); }
        else { failed++; System.out.println("  [FAIL] " + name); }
    }

    public static void main(String[] args) throws Exception {
        String base = args.length > 0 ? args[0] : "http://127.0.0.1:18080";
        OnlineService os = new OnlineService();
        os.setServer(base);
        os.testConnection();
        System.out.println("  [PASS] /api/ping 连接成功");

        List<OnlineTrack> lib = os.library();
        check(lib.size() >= 2, "曲库列表数量: " + lib.size());
        OnlineTrack song = null;
        for (OnlineTrack t : lib) {
            if ("测试歌曲".equals(t.title)) song = t;
        }
        check(song != null, "曲库含测试歌曲");
        if (song == null) return;
        check(song.hasLyrics && song.hasArtwork && song.downloadUrl.contains(song.id) && song.ext.equals(".mp3"), "曲目字段映射");

        List<OnlineTrack> search = os.search("测试");
        check(search.size() >= 1 && search.get(0).id.equals(song.id), "在线搜索");

        File cache = new File("/tmp/mks_online_cache");
        if (cache.exists()) for (File f : cache.listFiles()) f.delete();

        File art = os.downloadArtwork(song, cache);
        check(art != null && art.length() > 0, "封面下载: " + (art == null ? "null" : art.length() + " bytes"));

        File dl1 = os.downloadTrack(song, cache, true);
        check(dl1.isFile() && dl1.length() > 1000, "下载并加入列表（缓存复用）: " + dl1.getName() + " " + dl1.length());
        File dl1again = os.downloadTrack(song, cache, true);
        check(dl1again.getAbsolutePath().equals(dl1.getAbsolutePath()), "reuseCache 命中同一文件");
        File dl2 = os.downloadTrack(song, cache, false);
        check(dl2.isFile() && !dl2.getAbsolutePath().equals(dl1.getAbsolutePath()), "播放下载每次独立文件: " + dl2.getName());

        // 登录 / 注册
        String user = "tester" + (System.currentTimeMillis() % 100000);
        OnlineService.Auth auth = os.register(user, "pass1234");
        check(auth.token.length() > 5 && auth.username.equals(user), "注册并登录");
        OnlineService os2 = new OnlineService();
        os2.setServer(base);
        os2.login(user, "pass1234");
        check(os2.isLoggedIn(), "独立客户端登录");
        try {
            OnlineService bad = new OnlineService();
            bad.setServer(base);
            bad.login(user, "wrongpass");
            check(false, "错误密码应失败");
        } catch (Exception e) {
            check(true, "错误密码被拒绝: " + e.getMessage());
        }

        String baseLrc = os.lyricContent(song.id, "");
        check(baseLrc.contains("同名歌词"), "无歌词版本时回退本地 .lrc: " + baseLrc.trim());

        os.uploadLyrics(song.id, "[00:01.00]用户歌词A\r\n[00:02.00]第二句");
        List<LyricVersion> versions = os.lyricVersions(song.id);
        check(versions.size() == 1 && versions.get(0).author.equals(user), "上传歌词后版本列表: " + versions.size());
        String v1 = versions.get(0).id;
        String content = os.lyricContent(song.id, v1);
        check(content.contains("用户歌词A"), "读取指定版本歌词");

        int likes1 = os.likeLyrics(song.id, v1);
        check(likes1 == 1, "点赞 +1: " + likes1);
        int likes0 = os.likeLyrics(song.id, v1);
        check(likes0 == 0, "再次点赞取消: " + likes0);
        os.likeLyrics(song.id, v1);

        Thread.sleep(1100);
        os.uploadLyrics(song.id, "[00:01.00]用户歌词B");
        versions = os.lyricVersions(song.id);
        check(versions.size() == 2, "第二份歌词版本");
        // 客户端排序规则：赞多优先，同赞取最早
        Collections.sort(versions, new Comparator<LyricVersion>() {
            public int compare(LyricVersion a, LyricVersion b) {
                if (a.likes != b.likes) return b.likes - a.likes;
                long x = a.created, y = b.created;
                return x < y ? -1 : (x > y ? 1 : 0);
            }
        });
        check(versions.get(0).id.equals(v1) && versions.get(0).likes == 1, "歌词版本排序：赞多优先");
        String best = os.lyricContent(song.id, "");
        check(best.contains("用户歌词A"), "默认歌词为点赞最多的版本");

        // 上传音乐到待审核
        File uploadSrc = dl1;
        os.uploadTrack(uploadSrc);
        check(true, "上传音乐请求成功（待审核）");

        System.out.println("\n结果: " + passed + " 通过, " + failed + " 失败");
        if (failed > 0) System.exit(1);
    }
}
