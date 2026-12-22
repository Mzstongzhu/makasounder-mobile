package com.makasounder.mobile.app;

import com.makasounder.mobile.compat.Api;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.os.Bundle;
import android.os.Handler;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.AdapterView;
import android.widget.BaseAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import com.makasounder.mobile.core.LrcParser;
import com.makasounder.mobile.core.Track;
import com.makasounder.mobile.core.Utilities;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/**
 * 原生“歌词制作器”：第一遍边听边逐行输入歌词，第二遍回到开头逐行打轴。
 * 参照实现 ui_main.cpp 的 MakerDialogProc：
 *  - 回车/添加行录入歌词；
 *  - “打轴”把当前播放时间写入选中行并自动跳到下一行（对应 F8/回车）；
 *  - 支持拖动顶部进度条、撤销、删除、双击已打轴行试听、保存 LRC。
 */
public class LyricMakerActivity extends Activity implements PlayerEngine.Listener {
    private static final class MakerLine {
        int ms;
        String text;
        MakerLine(int ms, String text) { this.ms = ms; this.text = text; }
    }

    private PlayerEngine player;
    private final List<MakerLine> lines = new ArrayList<MakerLine>();
    private final List<int[]> undo = new ArrayList<int[]>();
    private int selected = -1;

    private TextView timeView;
    private SeekBar seekBar;
    private Button playButton;
    private TextView infoView;
    private ListView listView;
    private EditText input;
    private LineAdapter adapter;
    private boolean seeking = false;
    private long lastClickTime = 0;
    private int lastClickIndex = -1;

    private final Handler timer = new Handler();
    private final Runnable tick = new Runnable() {
        public void run() {
            updateTime();
            timer.postDelayed(this, 300);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setTitle("歌词制作器");
        player = MakaApp.get(this).player;
        buildUi();
        loadInitialLines();
    }

    private void loadInitialLines() {
        lines.clear();
        undo.clear();
        for (LrcParser.LyricLine l : player.lyrics.lines()) {
            lines.add(new MakerLine(l.timeMs, l.text));
        }
        selected = lines.isEmpty() ? -1 : 0;
        refreshList();
    }

    private void buildUi() {
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(8), dp(8), dp(8), dp(8));

        timeView = new TextView(this);
        timeView.setTextSize(15);
        timeView.setText("0:00 / 0:00");
        root.addView(timeView);

        seekBar = new SeekBar(this);
        seekBar.setMax(1000);
        seekBar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar sb, int progress, boolean fromUser) {
                if (fromUser && player.getDurationSec() > 0) {
                    double sec = player.getDurationSec() * progress / 1000.0;
                    timeView.setText(Utilities.formatTime(sec, true) + " / "
                            + Utilities.formatTime(player.getDurationSec(), true));
                }
            }
            public void onStartTrackingTouch(SeekBar sb) { seeking = true; }
            public void onStopTrackingTouch(SeekBar sb) {
                seeking = false;
                if (player.getDurationSec() > 0) {
                    player.seekToSec(player.getDurationSec() * sb.getProgress() / 1000.0);
                }
            }
        });
        root.addView(seekBar, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        infoView = new TextView(this);
        infoView.setTextSize(12);
        root.addView(infoView);

        listView = new ListView(this);
        adapter = new LineAdapter();
        listView.setAdapter(adapter);
        listView.setOnItemClickListener(new AdapterView.OnItemClickListener() {
            public void onItemClick(AdapterView<?> parent, View view, int position, long id) {
                long now = System.currentTimeMillis();
                boolean doubleTap = position == lastClickIndex && now - lastClickTime < 450;
                lastClickTime = now;
                lastClickIndex = position;
                selected = position;
                refreshList();
                if (doubleTap && position < lines.size() && lines.get(position).ms >= 0) {
                    player.seekToSec(lines.get(position).ms / 1000.0);
                    if (!player.isPlaying()) player.togglePlayPause();
                }
            }
        });
        root.addView(listView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        input = new EditText(this);
        input.setHint("在第一遍输入歌词，一行一句");
        input.setMinLines(2);
        input.setGravity(Gravity.TOP);
        root.addView(input, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        LinearLayout row1 = new LinearLayout(this);
        row1.setOrientation(LinearLayout.HORIZONTAL);
        Button addBtn = makeButton("添加行", row1);
        Button tapBtn = makeButton("打轴", row1);
        Button startBtn = makeButton("从头开始", row1);
        addBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { addLines(); }
        });
        tapBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { tapLine(); }
        });
        startBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { startSecondPass(); }
        });
        root.addView(row1);

        LinearLayout row2 = new LinearLayout(this);
        row2.setOrientation(LinearLayout.HORIZONTAL);
        playButton = makeButton("播放", row2);
        Button undoBtn = makeButton("撤销", row2);
        Button delBtn = makeButton("删除", row2);
        Button saveBtn = makeButton("保存 LRC", row2);
        playButton.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { player.togglePlayPause(); updateTime(); }
        });
        undoBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { undoLast(); }
        });
        delBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { deleteSelected(); }
        });
        saveBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { saveLrc(); }
        });
        root.addView(row2);

        setContentView(root);
    }

    private int dp(int v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }

    private Button makeButton(String text, LinearLayout parent) {
        Button b = new Button(this);
        b.setText(text);
        b.setTextSize(12);
        Api.setAllCaps(b, false);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(42), 1f);
        lp.setMargins(dp(2), dp(2), dp(2), dp(2));
        b.setLayoutParams(lp);
        b.setPadding(0, 0, 0, 0);
        parent.addView(b);
        return b;
    }

    private int assignedCount() {
        int c = 0;
        for (MakerLine l : lines) if (l.ms >= 0) c++;
        return c;
    }

    private void refreshList() {
        adapter.notifyDataSetChanged();
        infoView.setText("已录入 " + lines.size() + " 行 · 已打轴 " + assignedCount() + " 行");
        if (selected >= 0 && selected < lines.size()) {
            listView.setSelection(Math.max(0, selected - 4));
        }
    }

    private void updateTime() {
        if (player.isPrepared()) {
            double pos = player.getPositionSec();
            double dur = player.getDurationSec();
            if (!seeking) {
                timeView.setText(Utilities.formatTime(pos, true) + " / " + Utilities.formatTime(dur, true));
                if (dur > 0) {
                    seekBar.setProgress((int) Math.round(Math.max(0, Math.min(1, pos / dur)) * 1000));
                }
            }
            playButton.setText(player.isPlaying() ? "暂停" : "播放");
        } else {
            timeView.setText("请先播放歌曲，再打轴");
            playButton.setText("播放");
        }
    }

    private void addLines() {
        String value = input.getText().toString();
        String[] parts = value.split("\\r?\\n");
        int added = 0;
        for (String part : parts) {
            String t = Utilities.trim(part);
            if (t.isEmpty()) continue;
            lines.add(new MakerLine(-1, t));
            added++;
        }
        if (added == 0) {
            Toast.makeText(this, "请先输入歌词行", Toast.LENGTH_SHORT).show();
            return;
        }
        selected = lines.size() - 1;
        input.setText("");
        refreshList();
    }

    private void tapLine() {
        if (!player.isPrepared()) {
            Toast.makeText(this, "请先播放歌曲，再按当前时间打轴", Toast.LENGTH_SHORT).show();
            return;
        }
        if (lines.isEmpty()) {
            Toast.makeText(this, "请先输入歌词行", Toast.LENGTH_SHORT).show();
            return;
        }
        if (selected < 0 || selected >= lines.size()) selected = 0;
        undo.add(new int[]{selected, lines.get(selected).ms});
        lines.get(selected).ms = (int) (player.getPositionSec() * 1000.0 + 0.5);
        if (selected + 1 < lines.size()) selected++;
        refreshList();
    }

    private void startSecondPass() {
        if (!player.isPrepared()) {
            Toast.makeText(this, "请先播放歌曲，再从头开始打轴", Toast.LENGTH_SHORT).show();
            return;
        }
        if (lines.isEmpty()) {
            Toast.makeText(this, "请先输入歌词行", Toast.LENGTH_SHORT).show();
            return;
        }
        player.seekToSec(0.0);
        if (!player.isPlaying()) player.togglePlayPause();
        int first = 0;
        for (int i = 0; i < lines.size(); i++) {
            if (lines.get(i).ms < 0) { first = i; break; }
        }
        selected = first;
        refreshList();
    }

    private void undoLast() {
        if (undo.isEmpty()) {
            Toast.makeText(this, "没有可撤销的打轴", Toast.LENGTH_SHORT).show();
            return;
        }
        int[] last = undo.remove(undo.size() - 1);
        if (last[0] >= 0 && last[0] < lines.size()) {
            lines.get(last[0]).ms = last[1];
            selected = last[0];
            refreshList();
        }
    }

    private void deleteSelected() {
        if (selected < 0 || selected >= lines.size()) {
            Toast.makeText(this, "请先选中一行", Toast.LENGTH_SHORT).show();
            return;
        }
        lines.remove(selected);
        undo.clear();
        if (lines.isEmpty()) selected = -1;
        else if (selected >= lines.size()) selected = lines.size() - 1;
        refreshList();
    }

    private void saveLrc() {
        final Track track = player.currentTrack();
        if (track == null) {
            Toast.makeText(this, "当前没有播放歌曲", Toast.LENGTH_SHORT).show();
            return;
        }
        int assigned = assignedCount();
        if (assigned == 0) {
            Toast.makeText(this, "还没有打轴的歌词行。请先完成第二遍打轴。", Toast.LENGTH_LONG).show();
            return;
        }
        final int unassigned = lines.size() - assigned;
        if (unassigned > 0) {
            new AlertDialog.Builder(this)
                    .setTitle("保存 LRC")
                    .setMessage("还有 " + unassigned + " 行没有时间轴，保存时会忽略这些行。继续吗？")
                    .setPositiveButton("保存", new DialogInterface.OnClickListener() {
                        public void onClick(DialogInterface d, int w) { checkOverwriteAndSave(track); }
                    })
                    .setNegativeButton("取消", null)
                    .show();
        } else {
            checkOverwriteAndSave(track);
        }
    }

    private void checkOverwriteAndSave(final Track track) {
        boolean exists = false;
        String p = track.path;
        try {
            if (p != null && !p.startsWith("content://")) {
                if (p.startsWith("file://")) p = p.substring(7);
                File audio = new File(p);
                File f = new File(audio.getParentFile(), Utilities.stemOf(audio.getName()) + ".lrc");
                if (f.isFile()) exists = true;
            }
            File appLrc = player.appLyricsFile(Utilities.stemOf(Utilities.fileNameOf(
                    p != null && p.startsWith("content://") ? track.displayTitle() : p)));
            if (appLrc.isFile()) exists = true;
        } catch (Throwable ignored) {}
        if (exists) {
            new AlertDialog.Builder(this)
                    .setTitle("保存 LRC")
                    .setMessage("同名 LRC 已存在，要覆盖吗？")
                    .setPositiveButton("覆盖", new DialogInterface.OnClickListener() {
                        public void onClick(DialogInterface d, int w) { doSave(track); }
                    })
                    .setNegativeButton("取消", null)
                    .show();
        } else {
            doSave(track);
        }
    }

    private void doSave(Track track) {
        StringBuilder sb = new StringBuilder();
        for (MakerLine l : lines) {
            if (l.ms < 0) continue;
            sb.append(LrcParser.formatTimestamp(l.ms)).append(l.text).append("\r\n");
        }
        try {
            File saved = player.saveLrcForTrack(track, sb.toString());
            player.reloadLyricsForCurrent();
            Toast.makeText(this, "已保存：" + saved.getAbsolutePath(), Toast.LENGTH_LONG).show();
        } catch (Exception e) {
            Toast.makeText(this, "保存失败：" + e.getMessage(), Toast.LENGTH_LONG).show();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        player.addListener(this);
        timer.post(tick);
    }

    @Override
    protected void onPause() {
        timer.removeCallbacks(tick);
        player.removeListener(this);
        super.onPause();
    }

    @Override
    public void onPlayerChanged(int flags) {
        runOnUiThread(new Runnable() {
            public void run() { updateTime(); }
        });
    }

    private final class LineAdapter extends BaseAdapter {
        public int getCount() { return lines.size(); }
        public Object getItem(int position) { return lines.get(position); }
        public long getItemId(int position) { return position; }

        public View getView(int position, View convertView, ViewGroup parent) {
            TextView tv;
            if (convertView instanceof TextView) {
                tv = (TextView) convertView;
            } else {
                tv = new TextView(LyricMakerActivity.this);
                tv.setTextSize(15);
                tv.setPadding(dp(8), dp(6), dp(8), dp(6));
            }
            MakerLine line = lines.get(position);
            String stamp = line.ms >= 0 ? LrcParser.formatTimestamp(line.ms) : "--:--.--";
            tv.setText(stamp + "  " + (line.text.isEmpty() ? "（空行）" : line.text));
            if (position == selected) {
                tv.setBackgroundColor(0xFF3A6EA5);
                tv.setTextColor(0xFFFFFFFF);
            } else {
                tv.setBackgroundColor(0x00000000);
                tv.setTextColor(0xFF222222);
            }
            return tv;
        }
    }
}
