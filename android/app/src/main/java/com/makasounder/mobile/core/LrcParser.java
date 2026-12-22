package com.makasounder.mobile.core;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;

/** 歌词行与 LRC 解析器，参照通用歌词解析实现 src/lyrics.cpp。 */
public final class LrcParser {
    public static final class LyricLine {
        public int timeMs = -1;
        public String text;

        public LyricLine(int timeMs, String text) {
            this.timeMs = timeMs;
            this.text = text == null ? "" : text;
        }
    }

    public static final class LrcParseResult {
        public final List<LyricLine> lines = new ArrayList<LyricLine>();
        public boolean timed = false;
        public int offsetMs = 0;
    }

    private LrcParser() {}

    private static boolean looksLikeTimeTag(String inside) {
        if (inside.length() < 4) return false;
        int colon = inside.indexOf(':');
        if (colon <= 0) return false;
        for (int i = 0; i < colon; i++) {
            if (!Character.isDigit(inside.charAt(i))) return false;
        }
        if (colon + 1 >= inside.length() || !Character.isDigit(inside.charAt(colon + 1))) return false;
        return true;
    }

    private static int parseTimestamp(String inside, int[] out) {
        int colon = inside.indexOf(':');
        if (colon < 0) return 0;
        int minutes = 0;
        for (int i = 0; i < colon; i++) {
            char c = inside.charAt(i);
            if (!Character.isDigit(c)) return 0;
            minutes = minutes * 10 + (c - '0');
        }
        String rest = inside.substring(colon + 1);
        if (rest.isEmpty()) return 0;
        int dot = -1;
        for (int i = 0; i < rest.length(); i++) {
            char c = rest.charAt(i);
            if (c == '.' || c == ':') { dot = i; break; }
        }
        int seconds = 0;
        int fraction = 0;
        int fractionDigits = 0;
        if (dot < 0) {
            for (int i = 0; i < rest.length(); i++) {
                char c = rest.charAt(i);
                if (!Character.isDigit(c)) return 0;
                seconds = seconds * 10 + (c - '0');
            }
        } else {
            for (int i = 0; i < dot; i++) {
                char c = rest.charAt(i);
                if (!Character.isDigit(c)) return 0;
                seconds = seconds * 10 + (c - '0');
            }
            for (int i = dot + 1; i < rest.length(); i++) {
                char c = rest.charAt(i);
                if (!Character.isDigit(c)) return 0;
                if (fractionDigits < 3) {
                    fraction = fraction * 10 + (c - '0');
                    fractionDigits++;
                }
            }
            if (fractionDigits == 1) fraction *= 100;
            else if (fractionDigits == 2) fraction *= 10;
        }
        out[0] = (minutes * 60 + seconds) * 1000 + fraction;
        return 1;
    }

    public static LrcParseResult parse(String text) {
        LrcParseResult result = new LrcParseResult();
        int offsetMs = 0;
        List<int[]> stampList = new ArrayList<int[]>();
        List<String> entryText = new ArrayList<String>();
        List<String> plainLines = new ArrayList<String>();

        for (String rawLine : Utilities.splitLines(text)) {
            String line = rawLine;
            if (!line.isEmpty() && line.charAt(line.length() - 1) == '\r') {
                line = line.substring(0, line.length() - 1);
            }
            line = Utilities.trim(line);
            if (line.isEmpty()) continue;

            if (line.charAt(0) == '[') {
                int close = line.indexOf(']');
                if (close > 0) {
                    String inside = line.substring(1, close);
                    int colon = inside.indexOf(':');
                    if (colon >= 0 && !looksLikeTimeTag(inside)) {
                        String key = Utilities.toLower(Utilities.trim(inside.substring(0, colon)));
                        String value = Utilities.trim(inside.substring(colon + 1));
                        if (key.equals("offset")) {
                            try {
                                offsetMs = Integer.parseInt(value.trim());
                            } catch (NumberFormatException ignored) {}
                        }
                    }
                }
            }

            List<Integer> stamps = new ArrayList<Integer>();
            int cursor = 0;
            while (cursor < line.length() && line.charAt(cursor) == '[') {
                int close = line.indexOf(']', cursor + 1);
                if (close < 0) break;
                String inside = line.substring(cursor + 1, close);
                int[] stamp = new int[1];
                if (parseTimestamp(inside, stamp) != 0) {
                    stamps.add(stamp[0]);
                    cursor = close + 1;
                    while (cursor < line.length() && line.charAt(cursor) == ' ') cursor++;
                } else {
                    break;
                }
            }
            if (!stamps.isEmpty()) {
                String lyricText = Utilities.trim(cursor < line.length() ? line.substring(cursor) : "");
                for (int stamp : stamps) {
                    stampList.add(new int[]{stamp});
                    entryText.add(lyricText);
                }
            } else {
                if (!line.isEmpty() && line.charAt(0) != '[') plainLines.add(line);
            }
        }

        if (!stampList.isEmpty()) {
            final List<Integer> order = new ArrayList<Integer>();
            for (int i = 0; i < stampList.size(); i++) order.add(i);
            Collections.sort(order, new Comparator<Integer>() {
                public int compare(Integer a, Integer b) {
                    int ta = stampList.get(a)[0];
                    int tb = stampList.get(b)[0];
                    return ta < tb ? -1 : (ta > tb ? 1 : 0);
                }
            });
            for (int idx : order) {
                int ms = Math.max(0, stampList.get(idx)[0] + offsetMs);
                result.lines.add(new LyricLine(ms, entryText.get(idx)));
            }
            result.timed = true;
        } else if (!plainLines.isEmpty()) {
            for (String line : plainLines) {
                result.lines.add(new LyricLine(-1, line));
            }
        }
        result.offsetMs = offsetMs;
        return result;
    }

    public static String formatTimestamp(int timeMs) {
        if (timeMs < 0) return "--:--.--";
        int total = timeMs;
        int minutes = total / 60000;
        int seconds = (total / 1000) % 60;
        int hundredths = (total % 1000) / 10;
        return String.format(java.util.Locale.US, "[%02d:%02d.%02d]", minutes, seconds, hundredths);
    }

    public static List<String> splitPlainLines(String text) {
        List<String> result = new ArrayList<String>();
        for (String line : Utilities.splitLines(text)) {
            String t = Utilities.trim(line);
            if (!t.isEmpty()) result.add(t);
        }
        return result;
    }
}
