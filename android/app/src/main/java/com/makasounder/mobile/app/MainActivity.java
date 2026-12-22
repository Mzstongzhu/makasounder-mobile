package com.makasounder.mobile.app;

import com.makasounder.mobile.compat.Api;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.provider.OpenableColumns;
import android.text.InputType;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.AdapterView;
import android.widget.BaseAdapter;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import com.makasounder.mobile.R;
import com.makasounder.mobile.core.LrcParser;
import com.makasounder.mobile.core.LyricVersion;
import com.makasounder.mobile.core.OnlineTrack;
import com.makasounder.mobile.core.Track;
import com.makasounder.mobile.core.Utilities;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;

/**
 * 主界面：原生系统控件实现（无 WebView / 无第三方 UI 框架）。
 * 布局对应在线版：上方正在播放面板 + 歌词/进度/控制/播放模式/排序；
 * 下方按标签页切换 播放列表 / 歌词 / 曲库 / 搜索 / 上传 / 插件 / 设置。
 */
public class MainActivity extends Activity implements PlayerEngine.Listener {
    private static final int REQ_PICK_FILES = 11;
    private static final int REQ_PICK_FOLDER = 12;
    private static final int REQ_PICK_UPLOAD = 13;
    private static final int REQ_PERMISSIONS = 14;
    private static final int PAGE_SIZE = 100;

    private static final int TAB_PLAYLIST = 0;
    private static final int TAB_LYRICS = 1;
    private static final int TAB_LIBRARY = 2;
    private static final int TAB_SEARCH = 3;
    private static final int TAB_UPLOAD = 4;
    private static final int TAB_PLUGINS = 5;
    private static final int TAB_SETTINGS = 6;
    private static final String[] TAB_NAMES = {"播放列表", "歌词", "曲库", "搜索", "上传", "插件", "设置"};

    private MakaApp app;
    private PlayerEngine player;
    private com.makasounder.mobile.core.OnlineService online;
    private Settings settings;

    private TextView titleView, artistView, lyricLabel, timeLabel, statusLabel, sourceLabel, pageLabel;
    private ImageView coverView;
    private SeekBar seekBar;
    private Button playBtn, modeBtn, sortBtn;
    private LinearLayout tabRow, pluginBar;
    private HorizontalScrollView pluginScroll;
    private final LinearLayout[] pages = new LinearLayout[TAB_NAMES.length];
    private final TextView[] tabViews = new TextView[TAB_NAMES.length];
    private int currentTab = TAB_PLAYLIST;
    private boolean userSeeking = false;

    private ListView playlistList;
    private PlaylistAdapter playlistAdapter;
    private ListView lyricList;
    private LyricsAdapter lyricAdapter;
    private ListView libraryList, searchList;
    private LibraryAdapter libraryAdapter;
    private SearchAdapter searchAdapter;
    private TextView searchStatus, uploadFileLabel, uploadStatus, pluginStatus, pluginInfoText;
    private ListView searchResultsView;

    private final List<OnlineTrack> libraryAll = new ArrayList<OnlineTrack>();
    private int libraryPage = 0;
    private final List<OnlineTrack> searchResults = new ArrayList<OnlineTrack>();
    private int selectedSearch = -1;
    private Uri uploadUri;
    private String uploadName = "";

    // 设置页
    private EditText serverEt, userEt, passEt;
    private TextView serverStatus, volumeLabel;
    private SeekBar volumeSeek;
    private CheckBox snapCheck;

    private boolean lyricSectionDirty = true;
    private String lyricSignature = "";
    private int lastLyricIndex = -2;

    private final Handler ui = new Handler();
    private final Runnable ticker = new Runnable() {
        public void run() {
            updateProgress();
            ui.postDelayed(this, 500);
        }
    };

    // ------------------------------------------------------------ lifecycle

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        app = MakaApp.get(this);
        player = app.player;
        online = app.online;
        settings = app.settings;

        player.onEmptyPlaylistPlay = new Runnable() {
            public void run() { pickFiles(); }
        };

        buildUi();
        bindSettings();
        wirePluginSink();
        selectTab(TAB_PLAYLIST);

        autoScanAppMusicDir(false);
        requestNotificationPermissionIfNeeded();
        handleIntent(getIntent());

        PlaybackService.ensureNotification(this);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleIntent(intent);
    }

    @Override
    protected void onStart() {
        super.onStart();
        player.addListener(this);
        refreshUi(true);
    }

    @Override
    protected void onResume() {
        super.onResume();
        ui.removeCallbacks(ticker);
        ui.post(ticker);
    }

    @Override
    protected void onPause() {
        ui.removeCallbacks(ticker);
        super.onPause();
    }

    @Override
    protected void onStop() {
        player.removeListener(this);
        super.onStop();
    }

    // ------------------------------------------------------------ ui helpers

    private int dp(float v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }

    private LinearLayout vertical() {
        LinearLayout l = new LinearLayout(this);
        l.setOrientation(LinearLayout.VERTICAL);
        return l;
    }

    private LinearLayout horizontal() {
        LinearLayout l = new LinearLayout(this);
        l.setOrientation(LinearLayout.HORIZONTAL);
        return l;
    }

    private Button makeButton(String text) {
        Button b = new Button(this);
        b.setText(text);
        b.setTextSize(12);
        Api.setAllCaps(b, false);
        b.setPadding(dp(4), 0, dp(4), 0);
        b.setMinWidth(0);
        b.setMinimumWidth(0);
        b.setMinHeight(0);
        b.setMinimumHeight(0);
        return b;
    }

    private Button barButton(String text, LinearLayout parent, float weight) {
        Button b = makeButton(text);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(42), weight);
        lp.setMargins(dp(2), dp(2), dp(2), dp(2));
        parent.addView(b, lp);
        return b;
    }

    private TextView labelView(String text, float size, int color) {
        TextView tv = new TextView(this);
        tv.setText(text);
        tv.setTextSize(size);
        tv.setTextColor(color);
        return tv;
    }

    private LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    private LinearLayout.LayoutParams matchWeight(float weight) {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, weight);
    }

    // ------------------------------------------------------------ build ui

    private void buildUi() {
        LinearLayout root = vertical();
        root.setBackgroundColor(0xFFF2F3F5);

        // ---- 正在播放面板 ----
        LinearLayout now = vertical();
        now.setBackgroundColor(0xFFFFFFFF);
        now.setPadding(dp(10), dp(8), dp(10), dp(6));

        LinearLayout nowTop = horizontal();
        coverView = new ImageView(this);
        coverView.setScaleType(ImageView.ScaleType.CENTER_CROP);
        LinearLayout.LayoutParams coverLp = new LinearLayout.LayoutParams(dp(64), dp(64));
        coverLp.setMargins(0, 0, dp(10), 0);
        nowTop.addView(coverView, coverLp);

        LinearLayout nowTexts = vertical();
        titleView = labelView("MAKASOUNDER", 16, 0xFF1F2328);
        titleView.setSingleLine(true);
        titleView.setEllipsize(TextUtils.TruncateAt.MARQUEE);
        titleView.setMarqueeRepeatLimit(-1);
        titleView.setSelected(true);
        artistView = labelView("", 12, 0xFF666666);
        artistView.setSingleLine(true);
        artistView.setEllipsize(TextUtils.TruncateAt.END);
        lyricLabel = labelView("暂无歌词", 13, 0xFF3A6EA5);
        lyricLabel.setSingleLine(true);
        lyricLabel.setEllipsize(TextUtils.TruncateAt.END);
        nowTexts.addView(titleView, matchWrap());
        nowTexts.addView(artistView, matchWrap());
        nowTexts.addView(lyricLabel, matchWrap());
        nowTop.addView(nowTexts, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        now.addView(nowTop, matchWrap());

        LinearLayout seekRow = horizontal();
        seekRow.setGravity(Gravity.CENTER_VERTICAL);
        seekBar = new SeekBar(this);
        seekBar.setMax(1000);
        seekBar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar sb, int progress, boolean fromUser) {
                if (fromUser && player.getDurationSec() > 0) {
                    double sec = player.getDurationSec() * progress / 1000.0;
                    timeLabel.setText(Utilities.formatTime(sec, false) + " / "
                            + Utilities.formatTime(player.getDurationSec(), false));
                }
            }
            public void onStartTrackingTouch(SeekBar sb) { userSeeking = true; }
            public void onStopTrackingTouch(SeekBar sb) {
                userSeeking = false;
                if (player.getDurationSec() > 0) {
                    player.seekToSec(player.getDurationSec() * sb.getProgress() / 1000.0);
                }
            }
        });
        seekRow.addView(seekBar, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        timeLabel = labelView("0:00 / 0:00", 11, 0xFF666666);
        timeLabel.setPadding(dp(6), 0, 0, 0);
        seekRow.addView(timeLabel);
        now.addView(seekRow, matchWrap());

        LinearLayout controlRow = horizontal();
        Button prevBtn = barButton("上一首", controlRow, 1f);
        playBtn = barButton("播放", controlRow, 1.3f);
        Button nextBtn = barButton("下一首", controlRow, 1f);
        Button volBtn = barButton("音量", controlRow, 0.8f);
        Button floatBtn = barButton("悬浮窗", controlRow, 0.9f);
        prevBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { player.playPrev(); }
        });
        playBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { player.togglePlayPause(); }
        });
        nextBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { player.playNextManual(); }
        });
        volBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { showVolumeDialog(); }
        });
        floatBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                FloatingBallController fb = FloatingBallController.get(MainActivity.this);
                if (fb.show()) {
                    moveTaskToBack(true);
                } else {
                    Toast.makeText(MainActivity.this, "请授予“显示在其他应用上层”权限后，再点击“悬浮窗”", Toast.LENGTH_LONG).show();
                }
            }
        });
        now.addView(controlRow, matchWrap());

        LinearLayout modeRow = horizontal();
        modeBtn = barButton("模式：顺序播放", modeRow, 1f);
        sortBtn = barButton("排序：自定义", modeRow, 1f);
        modeBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { showModeDialog(); }
        });
        sortBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { showSortDialog(); }
        });
        now.addView(modeRow, matchWrap());
        root.addView(now, matchWrap());

        // ---- 标签栏 ----
        HorizontalScrollView tabScroll = new HorizontalScrollView(this);
        tabScroll.setHorizontalScrollBarEnabled(false);
        tabRow = horizontal();
        tabRow.setBackgroundColor(0xFFFFFFFF);
        for (int i = 0; i < TAB_NAMES.length; i++) {
            final int idx = i;
            TextView tv = new TextView(this);
            tv.setText(TAB_NAMES[i]);
            tv.setTextSize(14);
            tv.setPadding(dp(14), dp(9), dp(14), dp(9));
            tv.setOnClickListener(new View.OnClickListener() {
                public void onClick(View v) { selectTab(idx); }
            });
            tabRow.addView(tv);
            tabViews[i] = tv;
        }
        tabScroll.addView(tabRow);
        root.addView(tabScroll, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        // ---- 插件按钮区 ----
        pluginScroll = new HorizontalScrollView(this);
        pluginScroll.setHorizontalScrollBarEnabled(false);
        pluginScroll.setVisibility(View.GONE);
        pluginBar = horizontal();
        pluginBar.setBackgroundColor(0xFFEAF2FB);
        pluginScroll.addView(pluginBar);
        root.addView(pluginScroll, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        // ---- 内容区 ----
        FrameLayout content = new FrameLayout(this);
        LinearLayout.LayoutParams contentLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        contentLp.setMargins(dp(6), dp(4), dp(6), dp(4));
        root.addView(content, contentLp);

        pages[TAB_PLAYLIST] = buildPlaylistPage();
        pages[TAB_LYRICS] = buildLyricsPage();
        pages[TAB_LIBRARY] = buildLibraryPage();
        pages[TAB_SEARCH] = buildSearchPage();
        pages[TAB_UPLOAD] = buildUploadPage();
        pages[TAB_PLUGINS] = buildPluginsPage();
        pages[TAB_SETTINGS] = buildSettingsPage();
        for (int i = 0; i < pages.length; i++) {
            pages[i].setVisibility(i == TAB_PLAYLIST ? View.VISIBLE : View.GONE);
            content.addView(pages[i], new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        }

        statusLabel = labelView("就绪", 11, 0xFF555555);
        statusLabel.setBackgroundColor(0xFFE7E7E7);
        statusLabel.setPadding(dp(8), dp(4), dp(8), dp(4));
        statusLabel.setSingleLine(true);
        statusLabel.setEllipsize(TextUtils.TruncateAt.END);
        root.addView(statusLabel, matchWrap());

        setContentView(root);
    }

    private LinearLayout buildPlaylistPage() {
        LinearLayout page = vertical();
        page.setBackgroundColor(0xFFFFFFFF);
        LinearLayout bar = horizontal();
        Button addFile = barButton("添加音乐", bar, 1f);
        Button addFolder = barButton("添加文件夹", bar, 1f);
        Button scanBtn = barButton("扫描设备", bar, 1f);
        Button clearBtn = barButton("清空", bar, 0.8f);
        addFile.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { pickFiles(); }
        });
        addFolder.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { pickFolder(); }
        });
        scanBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { scanDeviceMusic(true); }
        });
        clearBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { confirmClearPlaylist(); }
        });
        page.addView(bar, matchWrap());

        playlistList = new ListView(this);
        playlistList.setDividerHeight(0);
        playlistAdapter = new PlaylistAdapter();
        playlistList.setAdapter(playlistAdapter);
        playlistList.setOnItemClickListener(new AdapterView.OnItemClickListener() {
            public void onItemClick(AdapterView<?> parent, View view, int position, long id) {
                player.playIndex(position, true);
            }
        });
        playlistList.setOnItemLongClickListener(new AdapterView.OnItemLongClickListener() {
            public boolean onItemLongClick(AdapterView<?> parent, View view, int position, long id) {
                showTrackMenu(position);
                return true;
            }
        });
        page.addView(playlistList, matchWeight(1f));
        return page;
    }

    private LinearLayout buildLyricsPage() {
        LinearLayout page = vertical();
        page.setBackgroundColor(0xFFFFFFFF);
        sourceLabel = labelView("歌词来源：无", 12, 0xFF666666);
        sourceLabel.setPadding(dp(8), dp(6), dp(8), dp(6));
        page.addView(sourceLabel, matchWrap());
        lyricList = new ListView(this);
        lyricList.setDividerHeight(0);
        lyricAdapter = new LyricsAdapter();
        lyricList.setAdapter(lyricAdapter);
        page.addView(lyricList, matchWeight(1f));

        LinearLayout bar = horizontal();
        Button maker = barButton("歌词制作器", bar, 1f);
        Button versions = barButton("歌词版本", bar, 1f);
        Button uploadLrc = barButton("上传歌词", bar, 1f);
        maker.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                Track t = player.currentTrack();
                if (t == null) {
                    Toast.makeText(MainActivity.this, "请先播放一首本地歌曲", Toast.LENGTH_SHORT).show();
                    return;
                }
                if (t.isOnlineTrack()) {
                    Toast.makeText(MainActivity.this, "在线曲目的歌词来自服务器，请使用“上传歌词”", Toast.LENGTH_LONG).show();
                    return;
                }
                startActivity(new Intent(MainActivity.this, LyricMakerActivity.class));
            }
        });
        versions.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { openLyricVersions(); }
        });
        uploadLrc.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { openLyricUpload(); }
        });
        page.addView(bar, matchWrap());
        return page;
    }

    private LinearLayout buildLibraryPage() {
        LinearLayout page = vertical();
        page.setBackgroundColor(0xFFFFFFFF);
        LinearLayout bar = horizontal();
        Button prev = barButton("上一页", bar, 1f);
        pageLabel = labelView("第 1 / 1 页", 12, 0xFF333333);
        pageLabel.setGravity(Gravity.CENTER);
        pageLabel.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.4f));
        bar.addView(pageLabel);
        Button next = barButton("下一页", bar, 1f);
        Button refresh = barButton("刷新", bar, 0.8f);
        prev.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                if (libraryPage > 0) { libraryPage--; refreshLibraryPage(); }
            }
        });
        next.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                int total = totalLibraryPages();
                if (libraryPage + 1 < total) { libraryPage++; refreshLibraryPage(); }
            }
        });
        refresh.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { loadLibrary(true); }
        });
        page.addView(bar, matchWrap());

        libraryList = new ListView(this);
        libraryAdapter = new LibraryAdapter();
        libraryList.setAdapter(libraryAdapter);
        libraryList.setOnItemClickListener(new AdapterView.OnItemClickListener() {
            public void onItemClick(AdapterView<?> parent, View view, int position, long id) {
                int global = libraryPage * PAGE_SIZE + position;
                if (global >= 0 && global < libraryAll.size()) loadLibraryIntoPlaylist(global);
            }
        });
        page.addView(libraryList, matchWeight(1f));
        return page;
    }

    private LinearLayout buildSearchPage() {
        LinearLayout page = vertical();
        page.setBackgroundColor(0xFFFFFFFF);
        LinearLayout bar = horizontal();
        final EditText query = new EditText(this);
        query.setHint("输入关键词搜索");
        query.setSingleLine(true);
        query.setTextSize(14);
        bar.addView(query, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button go = barButton("搜索", bar, 0.6f);
        page.addView(bar, matchWrap());
        searchStatus = labelView("输入关键词搜索", 12, 0xFF666666);
        searchStatus.setPadding(dp(8), dp(4), dp(8), dp(4));
        page.addView(searchStatus, matchWrap());

        searchList = new ListView(this);
        searchAdapter = new SearchAdapter();
        searchList.setAdapter(searchAdapter);
        searchList.setOnItemClickListener(new AdapterView.OnItemClickListener() {
            public void onItemClick(AdapterView<?> parent, View view, int position, long id) {
                selectedSearch = position;
                searchAdapter.notifyDataSetChanged();
            }
        });
        page.addView(searchList, matchWeight(1f));

        LinearLayout actions = horizontal();
        Button playStream = barButton("流式播放", actions, 1f);
        Button downloadAdd = barButton("下载并加入列表", actions, 1.4f);
        go.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { doSearch(query.getText().toString()); }
        });
        playStream.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                if (selectedSearch < 0 || selectedSearch >= searchResults.size()) {
                    Toast.makeText(MainActivity.this, "请先选中一首搜索结果", Toast.LENGTH_SHORT).show();
                    return;
                }
                OnlineTrack t = searchResults.get(selectedSearch);
                searchStatus.setText("正在流式播放：" + t.title);
                player.playOnlineTrack(t);
            }
        });
        downloadAdd.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                if (selectedSearch < 0 || selectedSearch >= searchResults.size()) {
                    Toast.makeText(MainActivity.this, "请先选中一首搜索结果", Toast.LENGTH_SHORT).show();
                    return;
                }
                downloadAndAdd(searchResults.get(selectedSearch));
            }
        });
        page.addView(actions, matchWrap());
        return page;
    }

    private LinearLayout buildUploadPage() {
        LinearLayout page = vertical();
        page.setBackgroundColor(0xFFFFFFFF);
        page.setPadding(dp(10), dp(10), dp(10), dp(10));
        TextView tip = labelView("上传音乐提交审核：提交后不会立刻进入曲库，需要服主审核通过。\n（需要先在“设置”中登录服务器账号）", 13, 0xFF444444);
        page.addView(tip, matchWrap());
        Button choose = makeButton("选择音频文件");
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMargins(0, dp(10), 0, dp(6));
        page.addView(choose, lp);
        uploadFileLabel = labelView("尚未选择文件", 13, 0xFF666666);
        page.addView(uploadFileLabel, matchWrap());
        Button submit = makeButton("提交审核");
        LinearLayout.LayoutParams lp2 = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp2.setMargins(0, dp(10), 0, dp(6));
        page.addView(submit, lp2);
        uploadStatus = labelView("", 13, 0xFF3A6EA5);
        page.addView(uploadStatus, matchWrap());
        choose.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { pickUploadFile(); }
        });
        submit.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { submitUpload(); }
        });
        return page;
    }

    private LinearLayout buildPluginsPage() {
        LinearLayout page = vertical();
        page.setBackgroundColor(0xFFFFFFFF);
        page.setPadding(dp(10), dp(10), dp(10), dp(10));
        TextView dir = labelView("插件目录：\n" + app.pluginsDir.getAbsolutePath()
                + "\n\n把插件 jar（含 classes.dex，清单中带 Maka-Plugin-Class）放入该目录后，点击“加载插件”。\n"
                + "⚠ 插件与主程序同进程、同权限运行，只加载可信来源的插件。", 13, 0xFF444444);
        page.addView(dir, matchWrap());
        Button load = makeButton("加载插件…");
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMargins(0, dp(10), 0, dp(6));
        page.addView(load, lp);
        pluginStatus = labelView("", 13, 0xFF3A6EA5);
        page.addView(pluginStatus, matchWrap());
        ScrollView sv = new ScrollView(this);
        pluginInfoText = labelView("", 12, 0xFF555555);
        pluginInfoText.setPadding(0, dp(8), 0, 0);
        sv.addView(pluginInfoText);
        page.addView(sv, matchWeight(1f));
        load.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { promptLoadPlugins(); }
        });
        return page;
    }

    private LinearLayout buildSettingsPage() {
        ScrollView sv = new ScrollView(this);
        LinearLayout box = vertical();
        box.setBackgroundColor(0xFFFFFFFF);
        box.setPadding(dp(10), dp(10), dp(10), dp(10));

        box.addView(labelView("服务器设置", 15, 0xFF1F2328), matchWrap());
        box.addView(labelView("服务器地址（例如 http://192.168.1.100:8080）", 12, 0xFF666666), matchWrap());
        serverEt = new EditText(this);
        serverEt.setSingleLine(true);
        serverEt.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        box.addView(serverEt, matchWrap());
        box.addView(labelView("用户名", 12, 0xFF666666), matchWrap());
        userEt = new EditText(this);
        userEt.setSingleLine(true);
        box.addView(userEt, matchWrap());
        box.addView(labelView("密码（仅用于登录/注册，不会保存）", 12, 0xFF666666), matchWrap());
        passEt = new EditText(this);
        passEt.setSingleLine(true);
        passEt.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        box.addView(passEt, matchWrap());

        LinearLayout serverBtns = horizontal();
        Button test = barButton("测试连接", serverBtns, 1f);
        Button login = barButton("登录", serverBtns, 0.8f);
        Button register = barButton("注册", serverBtns, 0.8f);
        Button logout = barButton("退出登录", serverBtns, 1f);
        box.addView(serverBtns, matchWrap());
        serverStatus = labelView("未登录（公开服务器可直接搜索）", 12, 0xFF3A6EA5);
        serverStatus.setPadding(0, dp(4), 0, dp(4));
        box.addView(serverStatus, matchWrap());
        test.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { testServer(); }
        });
        login.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { authServer(false); }
        });
        register.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { authServer(true); }
        });
        logout.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                online.clearToken();
                settings.serverToken = "";
                settings.serverUser = "";
                settings.save();
                serverStatus.setText("已退出登录");
            }
        });

        View divider = new View(this);
        divider.setBackgroundColor(0xFFDDDDDD);
        LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1);
        dlp.setMargins(0, dp(10), 0, dp(10));
        box.addView(divider, dlp);

        box.addView(labelView("播放与悬浮窗", 15, 0xFF1F2328), matchWrap());
        volumeLabel = labelView("音量：70%", 13, 0xFF333333);
        box.addView(volumeLabel, matchWrap());
        volumeSeek = new SeekBar(this);
        volumeSeek.setMax(100);
        volumeSeek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar sb, int progress, boolean fromUser) {
                if (!fromUser) return;
                volumeLabel.setText("音量：" + progress + "%");
                player.setVolumePercent(progress);
            }
            public void onStartTrackingTouch(SeekBar sb) {}
            public void onStopTrackingTouch(SeekBar sb) {}
        });
        box.addView(volumeSeek, matchWrap());

        snapCheck = new CheckBox(this);
        snapCheck.setText("悬浮窗拖到屏幕边缘自动缩成圆形封面球");
        snapCheck.setTextSize(13);
        snapCheck.setOnCheckedChangeListener(new android.widget.CompoundButton.OnCheckedChangeListener() {
            public void onCheckedChanged(android.widget.CompoundButton buttonView, boolean isChecked) {
                settings.snapEnabled = isChecked;
                settings.save();
            }
        });
        box.addView(snapCheck, matchWrap());

        Button save = makeButton("保存设置");
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        slp.setMargins(0, dp(10), 0, dp(10));
        box.addView(save, slp);
        save.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { applySettingsFromUi(); }
        });

        TextView about = labelView("MAKASOUNDER 移动版 1.0.0\n"
                + "轻量原生音乐播放器（离线 + 在线曲库）\n"
                + "Copyright © 2026 MAKASOUNDER · WTFPL v2\n"
                + "遵循 WTFPL v2；不含任何音乐内容，播放使用系统解码器。\n"
                + "在线功能仅与你配置的服务器通信；离线使用不联网。", 11, 0xFF777777);
        about.setPadding(0, dp(6), 0, dp(6));
        box.addView(about, matchWrap());

        sv.addView(box);
        LinearLayout page = vertical();
        page.addView(sv, matchWeight(1f));
        return page;
    }

    private void wirePluginSink() {
        app.plugins.setButtonSink(new PluginManager.ButtonSink() {
            public void addPluginButton(final String text, final Runnable onClick) {
                runOnUiThread(new Runnable() {
                    public void run() {
                        final Button b = makeButton(text);
                        b.setOnClickListener(new View.OnClickListener() {
                            public void onClick(View v) { onClick.run(); }
                        });
                        pluginBar.addView(b, new LinearLayout.LayoutParams(
                                ViewGroup.LayoutParams.WRAP_CONTENT, dp(40)));
                        pluginScroll.setVisibility(View.VISIBLE);
                    }
                });
            }
        });
    }

    private void selectTab(int index) {
        if (index < 0 || index >= pages.length) return;
        currentTab = index;
        for (int i = 0; i < pages.length; i++) {
            pages[i].setVisibility(i == index ? View.VISIBLE : View.GONE);
            tabViews[i].setTextColor(i == index ? 0xFFFFFFFF : 0xFF333333);
            tabViews[i].setBackgroundColor(i == index ? 0xFF3A6EA5 : 0x00000000);
        }
        if (index == TAB_LYRICS) rebuildLyricsSection();
        if (index == TAB_LIBRARY && libraryAll.isEmpty() && online.isConfigured()) loadLibrary(false);
    }

    // ------------------------------------------------------------ settings

    private void bindSettings() {
        serverEt.setText(settings.serverUrl);
        userEt.setText(settings.serverUser);
        passEt.setText("");
        serverStatus.setText(online.isLoggedIn()
                ? ("已登录：" + online.username())
                : "未登录（公开服务器可直接搜索）");
        volumeLabel.setText("音量：" + settings.volume + "%");
        volumeSeek.setProgress(settings.volume);
        snapCheck.setChecked(settings.snapEnabled);
    }

    private void applySettingsFromUi() {
        String url = Utilities.trim(serverEt.getText().toString());
        if (!url.equals(online.server())) {
            online.setServer(url);
            settings.serverUrl = url;
            settings.serverToken = "";
            settings.serverUser = "";
        }
        settings.volume = volumeSeek.getProgress();
        settings.snapEnabled = snapCheck.isChecked();
        settings.save();
        Toast.makeText(this, "设置已保存", Toast.LENGTH_SHORT).show();
    }

    private void testServer() {
        final String url = Utilities.trim(serverEt.getText().toString());
        if (url.isEmpty()) {
            serverStatus.setText("请先填写服务器地址");
            return;
        }
        if (!url.equals(online.server())) {
            online.setServer(url);
            settings.serverUrl = url;
            settings.serverToken = "";
            settings.serverUser = "";
            settings.save();
        }
        serverStatus.setText("正在测试连接…");
        new Thread(new Runnable() {
            public void run() {
                try {
                    online.testConnection();
                    ui.post(new Runnable() {
                        public void run() { serverStatus.setText("连接成功"); }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            serverStatus.setText("连接失败：" + (e.getMessage() == null ? "无法连接" : e.getMessage()));
                        }
                    });
                }
            }
        }).start();
    }

    private void authServer(final boolean register) {
        final String url = Utilities.trim(serverEt.getText().toString());
        final String user = Utilities.trim(userEt.getText().toString());
        final String pass = passEt.getText().toString();
        if (url.isEmpty()) { serverStatus.setText("请先填写服务器地址"); return; }
        if (user.isEmpty() || pass.isEmpty()) { serverStatus.setText("请填写用户名和密码"); return; }
        if (!url.equals(online.server())) {
            online.setServer(url);
        }
        serverStatus.setText(register ? "正在注册…" : "正在登录…");
        new Thread(new Runnable() {
            public void run() {
                try {
                    if (register) online.register(user, pass);
                    else online.login(user, pass);
                    ui.post(new Runnable() {
                        public void run() {
                            settings.serverUrl = url;
                            settings.serverToken = online.token();
                            settings.serverUser = online.username();
                            settings.save();
                            serverStatus.setText("已登录：" + online.username());
                            Toast.makeText(MainActivity.this, "已登录：" + online.username(), Toast.LENGTH_SHORT).show();
                        }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            serverStatus.setText("失败：" + (e.getMessage() == null ? "未知错误" : e.getMessage()));
                        }
                    });
                }
            }
        }).start();
    }

    // ------------------------------------------------------------ dialogs

    private void showModeDialog() {
        final String[] names = {"顺序播放", "单曲循环", "随机播放", "伪随机（iPod）"};
        new AlertDialog.Builder(this)
                .setTitle("播放模式")
                .setSingleChoiceItems(names, player.playMode, new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int which) {
                        player.setPlayMode(which);
                        d.dismiss();
                    }
                })
                .setNegativeButton("取消", null)
                .show();
    }

    private void showSortDialog() {
        final String[] names = {"自定义顺序", "字典序", "随机顺序"};
        new AlertDialog.Builder(this)
                .setTitle("列表排序")
                .setSingleChoiceItems(names, player.sortMode, new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int which) {
                        player.setSortMode(which);
                        d.dismiss();
                    }
                })
                .setNegativeButton("取消", null)
                .show();
    }

    private void showVolumeDialog() {
        LinearLayout box = vertical();
        box.setPadding(dp(16), dp(8), dp(16), dp(4));
        final TextView label = labelView("音量：" + player.getVolumePercent() + "%", 14, 0xFF222222);
        final SeekBar sb = new SeekBar(this);
        sb.setMax(100);
        sb.setProgress(player.getVolumePercent());
        sb.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar s, int progress, boolean fromUser) {
                if (fromUser) {
                    label.setText("音量：" + progress + "%");
                    player.setVolumePercent(progress);
                }
            }
            public void onStartTrackingTouch(SeekBar s) {}
            public void onStopTrackingTouch(SeekBar s) {}
        });
        box.addView(label, matchWrap());
        box.addView(sb, matchWrap());
        new AlertDialog.Builder(this)
                .setTitle("音量")
                .setView(box)
                .setPositiveButton("完成", null)
                .show();
    }

    private void showTrackMenu(final int position) {
        if (position < 0 || position >= player.playlist.size()) return;
        final Track t = player.playlist.get(position);
        new AlertDialog.Builder(this)
                .setTitle(t.displayTitle())
                .setItems(new String[]{"播放", "从播放列表移除"}, new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int which) {
                        if (which == 0) player.playIndex(position, true);
                        else player.removeTrack(position);
                    }
                })
                .show();
    }

    private void confirmClearPlaylist() {
        if (player.playlist.isEmpty()) return;
        new AlertDialog.Builder(this)
                .setTitle("清空播放列表")
                .setMessage("确定要清空全部 " + player.playlist.size() + " 首歌曲吗？")
                .setPositiveButton("清空", new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) { player.clearPlaylist(); }
                })
                .setNegativeButton("取消", null)
                .show();
    }

    // ------------------------------------------------------------ import files

    private void pickFiles() {
        try {
            Intent i = new Intent(Api.has(19)
                    ? Api.ACTION_OPEN_DOCUMENT : Intent.ACTION_GET_CONTENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            i.setType("audio/*");
            if (Api.has(18)) i.putExtra(Api.EXTRA_ALLOW_MULTIPLE, true);
            startActivityForResult(i, REQ_PICK_FILES);
        } catch (Throwable e) {
            Toast.makeText(this, "无法打开文件选择器", Toast.LENGTH_SHORT).show();
        }
    }

    private void pickFolder() {
        if (!Api.has(21)) {
            Toast.makeText(this, "Android 5.0 以下请使用“扫描设备”", Toast.LENGTH_LONG).show();
            return;
        }
        try {
            Intent i = new Intent(Api.ACTION_OPEN_DOCUMENT_TREE);
            startActivityForResult(i, REQ_PICK_FOLDER);
        } catch (Throwable e) {
            Toast.makeText(this, "无法打开文件夹选择器", Toast.LENGTH_SHORT).show();
        }
    }

    private void pickUploadFile() {
        try {
            Intent i = new Intent(Intent.ACTION_GET_CONTENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            i.setType("audio/*");
            startActivityForResult(i, REQ_PICK_UPLOAD);
        } catch (Throwable e) {
            Toast.makeText(this, "无法打开文件选择器", Toast.LENGTH_SHORT).show();
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (resultCode != RESULT_OK || data == null) return;
        if (requestCode == REQ_PICK_FILES) {
            List<Uri> uris = new ArrayList<Uri>();
            Object clip = Api.clipData(data);
            if (clip != null) {
                try {
                    int count = ((Integer) Api.call(clip, "getItemCount", new Class<?>[]{})).intValue();
                    for (int i = 0; i < count; i++) {
                        Object item = Api.call(clip, "getItemAt", new Class<?>[]{int.class}, i);
                        Uri u = (Uri) Api.call(item, "getUri", new Class<?>[]{});
                        if (u != null) uris.add(u);
                    }
                } catch (Throwable ignored) {}
            }
            if (uris.isEmpty() && data.getData() != null) {
                uris.add(data.getData());
            }
            List<Track> added = new ArrayList<Track>();
            for (Uri u : uris) {
                if (Api.has(19)) {
                    try {
                        Api.takePersistableUri(getContentResolver(), u, Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    } catch (Throwable ignored) {}
                }
                Track t = Track.fromLocalFile(u.toString());
                String name = queryDisplayName(u);
                if (!name.isEmpty()) t.title = Utilities.stemOf(name);
                if (player.addTrack(t, false)) added.add(t);
            }
            finishAdding(added, true, true);
        } else if (requestCode == REQ_PICK_FOLDER) {
            final Uri treeUri = data.getData();
            if (treeUri == null) return;
            try {
                Api.takePersistableUri(getContentResolver(), treeUri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
            } catch (Throwable ignored) {}
            Toast.makeText(this, "正在扫描文件夹…", Toast.LENGTH_SHORT).show();
            new Thread(new Runnable() {
                public void run() {
                    final List<FileImportHelper.FoundFile> found = FileImportHelper.scanTree(MainActivity.this, treeUri);
                    final List<Track> tracks = new ArrayList<Track>();
                    for (FileImportHelper.FoundFile f : found) {
                        Track t = Track.fromLocalFile(f.uri);
                        if (!f.name.isEmpty()) t.title = Utilities.stemOf(f.name);
                        tracks.add(t);
                    }
                    ui.post(new Runnable() {
                        public void run() { offerTracks(tracks, true, true); }
                    });
                }
            }).start();
        } else if (requestCode == REQ_PICK_UPLOAD) {
            uploadUri = data.getData();
            uploadName = queryDisplayName(uploadUri);
            if (uploadName.isEmpty()) uploadName = "upload.mp3";
            uploadFileLabel.setText("已选择：" + uploadName);
            uploadStatus.setText("");
        }
    }

    private String queryDisplayName(Uri uri) {
        if (uri == null) return "";
        Cursor c = null;
        try {
            c = getContentResolver().query(uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null);
            if (c != null && c.moveToFirst()) {
                String s = c.getString(0);
                return s == null ? "" : s;
            }
        } catch (Throwable ignored) {
        } finally {
            if (c != null) try { c.close(); } catch (Throwable ignored) {}
        }
        return "";
    }

    private boolean existsInPlaylist(Track t) {
        for (Track e : player.playlist) {
            if (!t.path.isEmpty() && e.path.equals(t.path)) return true;
            if (t.isOnlineTrack() && !t.onlineTrackId.isEmpty() && t.onlineTrackId.equals(e.onlineTrackId)) return true;
        }
        return false;
    }

    private void finishAdding(List<Track> tracks, boolean enrich, boolean userInitiated) {
        if (tracks.isEmpty()) {
            if (userInitiated) Toast.makeText(this, "没有新的音频文件", Toast.LENGTH_SHORT).show();
            return;
        }
        player.savePlaylist();
        player.notifyChanged(PlayerEngine.FLAG_PLAYLIST);
        if (enrich) {
            List<Track> need = new ArrayList<Track>();
            for (Track t : tracks) if (t.path.startsWith("content://")) need.add(t);
            if (!need.isEmpty()) player.enrichTracksInBackground(need);
        }
        player.statusText = "已添加 " + tracks.size() + " 首音频";
        statusLabel.setText(player.statusText);
        if (userInitiated) Toast.makeText(this, "已添加 " + tracks.size() + " 首音频", Toast.LENGTH_SHORT).show();
    }

    private void offerTracks(final List<Track> candidates, final boolean enrich, final boolean userInitiated) {
        final List<Track> fresh = new ArrayList<Track>();
        for (Track t : candidates) {
            if (!existsInPlaylist(t)) {
                boolean dup = false;
                for (Track f : fresh) {
                    if (!t.path.isEmpty() && f.path.equals(t.path)) { dup = true; break; }
                }
                if (!dup) fresh.add(t);
            }
        }
        if (fresh.isEmpty()) {
            if (userInitiated) Toast.makeText(this, "没有发现新的音频文件", Toast.LENGTH_SHORT).show();
            return;
        }
        if (fresh.size() > 200) {
            new AlertDialog.Builder(this)
                    .setTitle("发现大量音频")
                    .setMessage("一次发现 " + fresh.size() + " 首新音频，是否全部加入播放列表？")
                    .setPositiveButton("加入", new DialogInterface.OnClickListener() {
                        public void onClick(DialogInterface d, int w) {
                            List<Track> added = new ArrayList<Track>();
                            for (Track t : fresh) if (player.addTrack(t, false)) added.add(t);
                            finishAdding(added, enrich, true);
                        }
                    })
                    .setNegativeButton("否", null)
                    .show();
            return;
        }
        List<Track> added = new ArrayList<Track>();
        for (Track t : fresh) if (player.addTrack(t, false)) added.add(t);
        finishAdding(added, enrich, userInitiated);
    }

    private void autoScanAppMusicDir(boolean userInitiated) {
        List<String> paths = FileImportHelper.scanDirectory(app.musicDir);
        List<Track> found = new ArrayList<Track>();
        for (String p : paths) found.add(Track.fromLocalFile(p));
        offerTracks(found, false, userInitiated);
    }

    // ------------------------------------------------------------ device scan & permissions

    private boolean hasStoragePermission() {
        if (!Api.has(23)) return true;
        if (Api.has(33)) {
            return Api.checkSelfPermission(this, Api.PERM_READ_MEDIA_AUDIO) == Api.PERMISSION_GRANTED;
        }
        return Api.checkSelfPermission(this, Api.PERM_READ_EXTERNAL_STORAGE) == Api.PERMISSION_GRANTED;
    }

    private boolean pendingScanAfterPermission = false;

    private void scanDeviceMusic(boolean userInitiated) {
        if (!hasStoragePermission()) {
            pendingScanAfterPermission = userInitiated;
            if (Api.has(23)) {
                if (Api.has(33)) {
                    Api.requestPermissions(this, new String[]{Api.PERM_READ_MEDIA_AUDIO}, REQ_PERMISSIONS);
                } else {
                    Api.requestPermissions(this, new String[]{Api.PERM_READ_EXTERNAL_STORAGE}, REQ_PERMISSIONS);
                }
            }
            return;
        }
        if (userInitiated) Toast.makeText(this, "正在扫描设备音乐…", Toast.LENGTH_SHORT).show();
        new Thread(new Runnable() {
            public void run() {
                final List<FileImportHelper.FoundFile> found = FileImportHelper.scanMediaStore(MainActivity.this);
                final List<Track> tracks = new ArrayList<Track>();
                for (FileImportHelper.FoundFile f : found) {
                    Track t = Track.fromLocalFile(f.uri);
                    if (!f.name.isEmpty()) t.title = Utilities.stemOf(f.name);
                    tracks.add(t);
                }
                ui.post(new Runnable() {
                    public void run() { offerTracks(tracks, true, true); }
                });
            }
        }).start();
    }

    private void requestNotificationPermissionIfNeeded() {
        if (Api.has(33)) {
            try {
                if (Api.checkSelfPermission(this, Api.PERM_POST_NOTIFICATIONS) != Api.PERMISSION_GRANTED) {
                    Api.requestPermissions(this, new String[]{Api.PERM_POST_NOTIFICATIONS}, REQ_PERMISSIONS + 1);
                }
            } catch (Throwable ignored) {}
        }
    }

    // 注意：不标注 @Override —— onRequestPermissionsResult 是 API 23 方法，
    // Android 2.x 的 Activity 无此方法，反射派发时本方法仍会被调用（普通方法覆盖不触发 verify）。
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        // API 23+ 系统会通过反射派发到此方法；低版本无 super 实现，无需调用。
        if (requestCode == REQ_PERMISSIONS) {
            if (hasStoragePermission()) {
                scanDeviceMusic(true);
            } else {
                Toast.makeText(this, "未授予读取音频权限，无法扫描设备音乐；仍可用“添加音乐 / 添加文件夹”", Toast.LENGTH_LONG).show();
            }
            pendingScanAfterPermission = false;
        }
    }

    // ------------------------------------------------------------ online: search / library / upload

    private void doSearch(final String rawQuery) {
        final String query = Utilities.trim(rawQuery);
        if (query.isEmpty()) return;
        if (!online.isConfigured()) {
            searchStatus.setText("请先在“设置”中配置服务器");
            return;
        }
        searchStatus.setText("搜索中…");
        new Thread(new Runnable() {
            public void run() {
                try {
                    final List<OnlineTrack> results = online.search(query);
                    ui.post(new Runnable() {
                        public void run() {
                            searchResults.clear();
                            searchResults.addAll(results);
                            selectedSearch = -1;
                            searchAdapter.notifyDataSetChanged();
                            searchStatus.setText("找到 " + results.size() + " 首");
                        }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            searchStatus.setText("搜索失败：" + (e.getMessage() == null ? "网络错误" : e.getMessage()));
                        }
                    });
                }
            }
        }).start();
    }

    private void downloadAndAdd(final OnlineTrack t) {
        searchStatus.setText("下载中…");
        new Thread(new Runnable() {
            public void run() {
                try {
                    final File f = online.downloadTrack(t, app.cacheDir, true);
                    ui.post(new Runnable() {
                        public void run() {
                            Track track = Track.fromLocalFile(f.getAbsolutePath());
                            if (!t.title.isEmpty()) track.title = t.title;
                            if (!t.artist.isEmpty()) track.artist = t.artist;
                            if (!t.album.isEmpty()) track.album = t.album;
                            if (player.addTrack(track, true)) {
                                player.enrichTrackInBackground(track);
                                searchStatus.setText("已加入播放列表：" + t.title);
                            } else {
                                searchStatus.setText("已在播放列表中：" + t.title);
                            }
                        }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            searchStatus.setText("下载失败：" + (e.getMessage() == null ? "网络错误" : e.getMessage()));
                        }
                    });
                }
            }
        }).start();
    }

    private int totalLibraryPages() {
        int total = (libraryAll.size() + PAGE_SIZE - 1) / PAGE_SIZE;
        return Math.max(1, total);
    }

    private void loadLibrary(boolean force) {
        if (!online.isConfigured()) {
            pageLabel.setText("请先配置服务器");
            return;
        }
        pageLabel.setText("加载中…");
        new Thread(new Runnable() {
            public void run() {
                try {
                    final List<OnlineTrack> all = online.library();
                    ui.post(new Runnable() {
                        public void run() {
                            libraryAll.clear();
                            libraryAll.addAll(all);
                            libraryPage = 0;
                            refreshLibraryPage();
                            player.statusText = "曲库共 " + all.size() + " 首";
                            statusLabel.setText(player.statusText);
                        }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            pageLabel.setText("加载失败：" + (e.getMessage() == null ? "网络错误" : e.getMessage()));
                        }
                    });
                }
            }
        }).start();
    }

    private void refreshLibraryPage() {
        int total = totalLibraryPages();
        if (libraryPage < 0) libraryPage = 0;
        if (libraryPage >= total) libraryPage = total - 1;
        pageLabel.setText("第 " + (libraryPage + 1) + " / " + total + " 页 · 共 " + libraryAll.size() + " 首");
        libraryAdapter.notifyDataSetChanged();
    }

    private void loadLibraryIntoPlaylist(int startIndex) {
        if (libraryAll.isEmpty()) return;
        player.stopPlaybackInternal();
        player.playlist.clear();
        player.recentHistory.clear();
        for (OnlineTrack ot : libraryAll) {
            player.playlist.add(Track.fromOnline(ot, online.server()));
        }
        player.savePlaylist();
        player.notifyChanged(PlayerEngine.FLAG_PLAYLIST);
        int start = Utilities.clamp(startIndex, 0, player.playlist.size() - 1);
        player.playIndex(start, true);
        selectTab(TAB_PLAYLIST);
    }

    private void submitUpload() {
        if (uploadUri == null) {
            uploadStatus.setText("请先选择文件");
            return;
        }
        if (!online.isLoggedIn()) {
            uploadStatus.setText("请先登录");
            return;
        }
        uploadStatus.setText("上传中…");
        new Thread(new Runnable() {
            public void run() {
                File tmp = new File(app.cacheDir, "upload_" + System.currentTimeMillis() + "_"
                        + uploadName.replaceAll("[^a-zA-Z0-9._-]", "_"));
                try {
                    java.io.InputStream in = getContentResolver().openInputStream(uploadUri);
                    if (in == null) throw new Exception("无法读取文件");
                    FileOutputStream out = new FileOutputStream(tmp);
                    try { Utilities.copy(in, out); } finally {
                        try { in.close(); } catch (Throwable ignored) {}
                        try { out.close(); } catch (Throwable ignored) {}
                    }
                    online.uploadTrack(tmp);
                    ui.post(new Runnable() {
                        public void run() { uploadStatus.setText("已提交，等待服主审核"); }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            uploadStatus.setText("上传失败：" + (e.getMessage() == null ? "网络错误" : e.getMessage()));
                        }
                    });
                } finally {
                    try { tmp.delete(); } catch (Throwable ignored) {}
                }
            }
        }).start();
    }

    // ------------------------------------------------------------ online lyrics

    private void openLyricVersions() {
        final Track t = player.currentTrack();
        if (t == null || !t.isOnlineTrack() || t.onlineTrackId.isEmpty()) {
            Toast.makeText(this, "只有在线曲目支持歌词版本", Toast.LENGTH_SHORT).show();
            return;
        }
        if (!online.isLoggedIn() && !online.isConfigured()) {
            Toast.makeText(this, "请先配置服务器", Toast.LENGTH_SHORT).show();
            return;
        }
        final String trackId = t.onlineTrackId;
        new Thread(new Runnable() {
            public void run() {
                try {
                    final List<LyricVersion> versions = online.lyricVersions(trackId);
                    Collections.sort(versions, new Comparator<LyricVersion>() {
                        public int compare(LyricVersion a, LyricVersion b) {
                            if (a.likes != b.likes) return b.likes - a.likes;
                            return a.created < b.created ? -1 : (a.created > b.created ? 1 : 0);
                        }
                    });
                    ui.post(new Runnable() {
                        public void run() {
                            showVersionsDialog(trackId, versions, 0);
                        }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            Toast.makeText(MainActivity.this,
                                    "获取歌词版本失败：" + (e.getMessage() == null ? "网络错误" : e.getMessage()),
                                    Toast.LENGTH_LONG).show();
                        }
                    });
                }
            }
        }).start();
    }

    private void showVersionsDialog(final String trackId, final List<LyricVersion> versions, int checked) {
        if (versions.isEmpty()) {
            Toast.makeText(this, "这首歌还没有在线歌词版本，可以点“上传歌词”贡献一份", Toast.LENGTH_LONG).show();
            return;
        }
        final int[] choice = new int[]{Math.max(0, Math.min(checked, versions.size() - 1))};
        String[] items = new String[versions.size()];
        for (int i = 0; i < versions.size(); i++) items[i] = versions.get(i).displayLine();
        new AlertDialog.Builder(this)
                .setTitle("歌词版本")
                .setSingleChoiceItems(items, choice[0], new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int which) { choice[0] = which; }
                })
                .setPositiveButton("使用此版本", new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) {
                        useLyricVersion(trackId, versions.get(choice[0]));
                    }
                })
                .setNeutralButton("点赞", new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) {
                        likeLyricVersion(trackId, versions, choice[0]);
                    }
                })
                .setNegativeButton("取消", null)
                .show();
    }

    private void useLyricVersion(final String trackId, final LyricVersion v) {
        Toast.makeText(this, "正在切换歌词版本…", Toast.LENGTH_SHORT).show();
        new Thread(new Runnable() {
            public void run() {
                try {
                    final String content = online.lyricContent(trackId, v.id);
                    ui.post(new Runnable() {
                        public void run() {
                            player.applyOnlineLyrics(content);
                            Toast.makeText(MainActivity.this, "已切换到该版本", Toast.LENGTH_SHORT).show();
                        }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            Toast.makeText(MainActivity.this, "切换失败：" + e.getMessage(), Toast.LENGTH_SHORT).show();
                        }
                    });
                }
            }
        }).start();
    }

    private void likeLyricVersion(final String trackId, final List<LyricVersion> versions, final int index) {
        final LyricVersion v = versions.get(index);
        new Thread(new Runnable() {
            public void run() {
                try {
                    final int likes = online.likeLyrics(trackId, v.id);
                    // 刷新版本列表
                    List<LyricVersion> fresh = online.lyricVersions(trackId);
                    Collections.sort(fresh, new Comparator<LyricVersion>() {
                        public int compare(LyricVersion a, LyricVersion b) {
                            if (a.likes != b.likes) return b.likes - a.likes;
                            return a.created < b.created ? -1 : (a.created > b.created ? 1 : 0);
                        }
                    });
                    int nextChecked = 0;
                    for (int i = 0; i < fresh.size(); i++) if (fresh.get(i).id.equals(v.id)) nextChecked = i;
                    final List<LyricVersion> finalFresh = fresh;
                    final int fc = nextChecked;
                    ui.post(new Runnable() {
                        public void run() {
                            Toast.makeText(MainActivity.this, "当前赞数：" + likes, Toast.LENGTH_SHORT).show();
                            showVersionsDialog(trackId, finalFresh, fc);
                        }
                    });
                } catch (final Exception e) {
                    ui.post(new Runnable() {
                        public void run() {
                            Toast.makeText(MainActivity.this,
                                    "点赞失败：" + (e.getMessage() == null ? "请先登录" : e.getMessage()),
                                    Toast.LENGTH_LONG).show();
                        }
                    });
                }
            }
        }).start();
    }

    private void openLyricUpload() {
        final Track t = player.currentTrack();
        if (t == null || !t.isOnlineTrack() || t.onlineTrackId.isEmpty()) {
            Toast.makeText(this, "只有在线曲目支持上传歌词", Toast.LENGTH_SHORT).show();
            return;
        }
        final String trackId = t.onlineTrackId;
        final EditText edit = new EditText(this);
        edit.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        edit.setMinLines(8);
        edit.setGravity(Gravity.TOP);
        if (player.lyrics.hasAny()) edit.setText(player.lyrics.rawText());
        edit.setHint("[00:12.00]在这里编辑歌词…");
        new AlertDialog.Builder(this)
                .setTitle("上传歌词：" + t.displayTitle())
                .setView(edit)
                .setPositiveButton("上传", new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) {
                        final String content = edit.getText().toString();
                        if (content.trim().isEmpty()) {
                            Toast.makeText(MainActivity.this, "歌词内容不能为空", Toast.LENGTH_SHORT).show();
                            return;
                        }
                        Toast.makeText(MainActivity.this, "正在上传歌词…", Toast.LENGTH_SHORT).show();
                        new Thread(new Runnable() {
                            public void run() {
                                try {
                                    online.uploadLyrics(trackId, content);
                                    ui.post(new Runnable() {
                                        public void run() {
                                            Toast.makeText(MainActivity.this, "歌词已上传", Toast.LENGTH_SHORT).show();
                                            player.reloadLyricsForCurrent();
                                        }
                                    });
                                } catch (final Exception e) {
                                    ui.post(new Runnable() {
                                        public void run() {
                                            Toast.makeText(MainActivity.this,
                                                    "上传失败：" + (e.getMessage() == null ? "网络错误" : e.getMessage()),
                                                    Toast.LENGTH_LONG).show();
                                        }
                                    });
                                }
                            }
                        }).start();
                    }
                })
                .setNegativeButton("取消", null)
                .show();
    }

    // ------------------------------------------------------------ plugins

    private void promptLoadPlugins() {
        final List<File> jars = app.plugins.scanJars();
        if (jars.isEmpty()) {
            new AlertDialog.Builder(this)
                    .setTitle("插件")
                    .setMessage("未发现插件。\n\n请把插件 jar 放入：\n" + app.pluginsDir.getAbsolutePath())
                    .setPositiveButton("好", null)
                    .show();
            return;
        }
        new AlertDialog.Builder(this)
                .setTitle("安全警告")
                .setMessage("插件是第三方代码，加载后与主程序运行在同一进程、拥有相同权限：\n\n"
                        + "· 可读写文件、访问网络\n· 可修改界面、控制播放\n· 可执行任意代码\n\n"
                        + "只加载你能确认来源的插件。仍要加载吗？")
                .setPositiveButton("加载", new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) {
                        doLoadPlugins();
                    }
                })
                .setNegativeButton("否（默认）", null)
                .show();
    }

    private void doLoadPlugins() {
        pluginStatus.setText("正在加载插件…");
        new Thread(new Runnable() {
            public void run() {
                final List<String> errors = app.plugins.loadAll();
                ui.post(new Runnable() {
                    public void run() {
                        StringBuilder info = new StringBuilder();
                        for (PluginManager.LoadedPlugin lp : app.plugins.loaded()) {
                            info.append("● ").append(lp.info.name);
                            if (lp.info.version != null && !lp.info.version.isEmpty()) info.append("  v").append(lp.info.version);
                            if (lp.info.author != null && !lp.info.author.isEmpty()) info.append("  ·  ").append(lp.info.author);
                            if (lp.info.description != null && !lp.info.description.isEmpty()) info.append("\n    ").append(lp.info.description);
                            info.append("\n");
                        }
                        for (String err : errors) info.append("✗ ").append(err).append("\n");
                        pluginInfoText.setText(info.toString());
                        pluginStatus.setText("已加载 " + app.plugins.loaded().size() + " 个插件"
                                + (errors.isEmpty() ? "" : "，" + errors.size() + " 个失败"));
                    }
                });
            }
        }).start();
    }

    // ------------------------------------------------------------ refresh & progress

    @Override
    public void onPlayerChanged(int flags) {
        runOnUiThread(new Runnable() {
            public void run() { refreshUi(false); }
        });
    }

    private void refreshUi(boolean full) {
        Track cur = player.currentTrack();
        titleView.setText(cur == null ? "MAKASOUNDER" : cur.displayTitle());
        artistView.setText(cur == null ? "" : cur.displayArtist());
        lyricLabel.setText(player.currentLyricText());
        Bitmap art = player.getArtwork();
        if (art != null) coverView.setImageBitmap(art);
        else coverView.setImageResource(R.drawable.placeholder);
        playBtn.setText(player.isPlaying() ? "暂停" : "播放");

        String[] modes = {"顺序播放", "单曲循环", "随机播放", "伪随机（iPod）"};
        String[] sorts = {"自定义", "字典序", "随机"};
        modeBtn.setText("模式：" + modes[Utilities.clamp(player.playMode, 0, 3)]);
        sortBtn.setText("排序：" + sorts[Utilities.clamp(player.sortMode, 0, 2)]);
        statusLabel.setText(player.statusText == null ? "" : player.statusText);

        playlistAdapter.notifyDataSetChanged();
        updateProgress();

        String sig = buildLyricSignature(cur);
        if (full || lyricSectionDirty || !sig.equals(lyricSignature)) {
            lyricSectionDirty = false;
            lyricSignature = sig;
            rebuildLyricsSection();
        }
        if (currentTab == TAB_LIBRARY) refreshLibraryPage();
    }

    private String buildLyricSignature(Track cur) {
        String path = cur == null ? "" : cur.path;
        int count = player.lyrics.lineCount();
        String src = player.lyrics.source();
        boolean timed = player.lyrics.isTimed();
        return path + "|" + count + "|" + src + "|" + timed;
    }

    private void rebuildLyricsSection() {
        if (lyricAdapter == null) return;
        lyricAdapter.setLines(player.lyrics.lines());
        lyricAdapter.setHighlight(-1);
        lastLyricIndex = -2;
        if (player.lyrics.hasAny()) {
            sourceLabel.setText("歌词来源：" + player.lyrics.source()
                    + (player.lyrics.isTimed() ? "（同步）" : "（未打轴）"));
        } else {
            Track cur = player.currentTrack();
            sourceLabel.setText(cur == null ? "歌词来源：无" : "歌词来源：无（未找到歌词）");
        }
        lyricAdapter.notifyDataSetChanged();
        lyricList.setSelection(0);
    }

    private void updateProgress() {
        double dur = player.getDurationSec();
        double pos = player.getPositionSec();
        if (!userSeeking) {
            if (dur > 0) {
                seekBar.setProgress((int) Math.round(Math.max(0, Math.min(1, pos / dur)) * 1000));
            } else {
                seekBar.setProgress(0);
            }
            timeLabel.setText(Utilities.formatTime(pos, false) + " / "
                    + Utilities.formatTime(dur, false));
        }
        lyricLabel.setText(player.currentLyricText());
        playBtn.setText(player.isPlaying() ? "暂停" : "播放");

        if (player.lyrics.isTimed()) {
            int idx = player.lyrics.indexAt(pos);
            if (idx != lastLyricIndex) {
                lastLyricIndex = idx;
                if (lyricAdapter != null) {
                    lyricAdapter.setHighlight(idx);
                    lyricAdapter.notifyDataSetChanged();
                    if (idx >= 0) {
                        int top = Math.max(0, idx - 2);
                        lyricList.setSelection(top);
                    }
                }
            }
        } else if (lastLyricIndex != -2 && player.lyrics.hasAny()) {
            // 未打轴歌词：不自动高亮
            lastLyricIndex = -1;
        }
    }

    // ------------------------------------------------------------ intents

    private void handleIntent(Intent intent) {
        if (intent == null) return;
        Uri uri = null;
        String action = intent.getAction();
        if (Intent.ACTION_VIEW.equals(action)) {
            uri = intent.getData();
        } else if (Intent.ACTION_SEND.equals(action)) {
            uri = (Uri) intent.getParcelableExtra(Intent.EXTRA_STREAM);
        }
        if (uri == null) return;
        String name = queryDisplayName(uri);
        if (!name.isEmpty() && !Utilities.isSupportedAudioName(name)) return;
        Track t = Track.fromLocalFile(uri.toString());
        if (!name.isEmpty()) t.title = Utilities.stemOf(name);
        if (player.addTrack(t, true)) {
            player.enrichTrackInBackground(t);
            player.playIndex(player.playlist.size() - 1, true);
        } else {
            for (int i = 0; i < player.playlist.size(); i++) {
                if (player.playlist.get(i).path.equals(t.path)) {
                    player.playIndex(i, true);
                    break;
                }
            }
        }
        selectTab(TAB_PLAYLIST);
    }

    // ------------------------------------------------------------ adapters

    private final class PlaylistAdapter extends BaseAdapter {
        public int getCount() { return player.playlist.size(); }
        public Object getItem(int position) { return player.playlist.get(position); }
        public long getItemId(int position) { return position; }

        public View getView(int position, View convertView, ViewGroup parent) {
            LinearLayout row;
            TextView t1, t2;
            if (convertView instanceof LinearLayout) {
                row = (LinearLayout) convertView;
                t1 = (TextView) row.getChildAt(0);
                t2 = (TextView) row.getChildAt(1);
            } else {
                row = vertical();
                row.setPadding(dp(10), dp(7), dp(10), dp(7));
                t1 = new TextView(MainActivity.this);
                t1.setTextSize(15);
                t2 = new TextView(MainActivity.this);
                t2.setTextSize(12);
                row.addView(t1, matchWrap());
                row.addView(t2, matchWrap());
            }
            Track t = player.playlist.get(position);
            t1.setText((position == player.currentIndex ? "▶ " : "") + t.displayTitle()
                    + (t.isOnlineTrack() ? "  [在线]" : ""));
            StringBuilder sub = new StringBuilder();
            if (!t.displayArtist().isEmpty()) sub.append(t.displayArtist());
            if (t.album != null && !t.album.isEmpty()) {
                if (sub.length() > 0) sub.append(" · ");
                sub.append(t.album);
            }
            if (t.durationSec > 0) {
                if (sub.length() > 0) sub.append(" · ");
                sub.append(Utilities.formatTime(t.durationSec, false));
            }
            if (sub.length() == 0) sub.append(t.codec == null ? "" : t.codec);
            t2.setText(sub.toString());
            boolean current = position == player.currentIndex;
            t1.setTextColor(current ? 0xFF1F5FA8 : 0xFF222222);
            t2.setTextColor(current ? 0xFF3A6EA5 : 0xFF888888);
            row.setBackgroundColor(current ? 0xFFEAF2FB : 0xFFFFFFFF);
            return row;
        }
    }

    private final class LyricsAdapter extends BaseAdapter {
        private List<LrcParser.LyricLine> lines = new ArrayList<LrcParser.LyricLine>();
        private int highlight = -1;

        public void setLines(List<LrcParser.LyricLine> src) {
            lines = new ArrayList<LrcParser.LyricLine>();
            if (src != null) lines.addAll(src);
        }

        public void setHighlight(int idx) { highlight = idx; }
        public int getCount() { return lines.size(); }
        public Object getItem(int position) { return lines.get(position); }
        public long getItemId(int position) { return position; }

        public View getView(int position, View convertView, ViewGroup parent) {
            TextView tv;
            if (convertView instanceof TextView) tv = (TextView) convertView;
            else {
                tv = new TextView(MainActivity.this);
                tv.setTextSize(15);
                tv.setPadding(dp(14), dp(8), dp(14), dp(8));
                tv.setGravity(Gravity.CENTER_HORIZONTAL);
            }
            boolean on = position == highlight;
            tv.setText(lines.get(position).text);
            tv.setTextColor(on ? 0xFF1F5FA8 : 0xFF444444);
            tv.setTextSize(on ? 17 : 15);
            tv.setTypeface(null, on ? android.graphics.Typeface.BOLD : android.graphics.Typeface.NORMAL);
            return tv;
        }
    }

    private final class LibraryAdapter extends BaseAdapter {
        public int getCount() {
            int start = libraryPage * PAGE_SIZE;
            return Math.max(0, Math.min(PAGE_SIZE, libraryAll.size() - start));
        }
        public Object getItem(int position) { return libraryAll.get(libraryPage * PAGE_SIZE + position); }
        public long getItemId(int position) { return position; }

        public View getView(int position, View convertView, ViewGroup parent) {
            TextView tv;
            if (convertView instanceof TextView) tv = (TextView) convertView;
            else {
                tv = new TextView(MainActivity.this);
                tv.setTextSize(14);
                tv.setPadding(dp(12), dp(10), dp(12), dp(10));
            }
            int idx = libraryPage * PAGE_SIZE + position;
            tv.setText((idx + 1) + ". " + libraryAll.get(idx).displayLine());
            return tv;
        }
    }

    private final class SearchAdapter extends BaseAdapter {
        public int getCount() { return searchResults.size(); }
        public Object getItem(int position) { return searchResults.get(position); }
        public long getItemId(int position) { return position; }

        public View getView(int position, View convertView, ViewGroup parent) {
            TextView tv;
            if (convertView instanceof TextView) tv = (TextView) convertView;
            else {
                tv = new TextView(MainActivity.this);
                tv.setTextSize(14);
                tv.setPadding(dp(12), dp(10), dp(12), dp(10));
            }
            tv.setText(searchResults.get(position).displayLine());
            tv.setTextColor(position == selectedSearch ? 0xFF1F5FA8 : 0xFF222222);
            tv.setBackgroundColor(position == selectedSearch ? 0xFFEAF2FB : 0xFFFFFFFF);
            return tv;
        }
    }
}
