package com.makasounder.mobile.core;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 轻量 JSON 解析器，对应 src/json.cpp。
 * 使用 Java 字符串，服务端返回的 UTF-8 响应体先按 UTF-8 解码后传入。
 */
public final class JsonValue {
    public static final int TYPE_NULL = 0;
    public static final int TYPE_BOOL = 1;
    public static final int TYPE_NUMBER = 2;
    public static final int TYPE_STRING = 3;
    public static final int TYPE_ARRAY = 4;
    public static final int TYPE_OBJECT = 5;

    public int type = TYPE_NULL;
    public boolean boolValue = false;
    public double numberValue = 0.0;
    public String stringValue = "";
    public List<JsonValue> arrayValue = new ArrayList<JsonValue>();
    public Map<String, JsonValue> objectValue = new LinkedHashMap<String, JsonValue>();

    public boolean isObject() { return type == TYPE_OBJECT; }
    public boolean isArray() { return type == TYPE_ARRAY; }
    public boolean isString() { return type == TYPE_STRING; }
    public boolean isNumber() { return type == TYPE_NUMBER; }

    public JsonValue get(String key) {
        if (type != TYPE_OBJECT) return null;
        return objectValue.get(key);
    }

    public String string(String key) {
        JsonValue v = get(key);
        if (v == null || v.type != TYPE_STRING) return "";
        return v.stringValue;
    }

    public double number(String key, double fallback) {
        JsonValue v = get(key);
        if (v == null || v.type != TYPE_NUMBER) return fallback;
        return v.numberValue;
    }

    public static JsonValue parse(String text) {
        return new Parser(text == null ? "" : text).parseValue();
    }

    private static final class Parser {
        private final String text;
        private int pos = 0;

        Parser(String text) { this.text = text; }

        void skipWhitespace() {
            while (pos < text.length()) {
                char c = text.charAt(pos);
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n') pos++;
                else break;
            }
        }

        boolean consume(char c) {
            if (pos < text.length() && text.charAt(pos) == c) {
                pos++;
                return true;
            }
            return false;
        }

        JsonValue parseValue() {
            skipWhitespace();
            if (pos >= text.length()) return new JsonValue();
            char c = text.charAt(pos);
            if (c == '{') return parseObject();
            if (c == '[') return parseArray();
            if (c == '"') return parseString();
            if (c == '-' || c == '+' || (c >= '0' && c <= '9')) return parseNumber();
            if (text.startsWith("true", pos)) {
                pos += 4;
                JsonValue v = new JsonValue();
                v.type = TYPE_BOOL;
                v.boolValue = true;
                return v;
            }
            if (text.startsWith("false", pos)) {
                pos += 5;
                JsonValue v = new JsonValue();
                v.type = TYPE_BOOL;
                v.boolValue = false;
                return v;
            }
            if (text.startsWith("null", pos)) {
                pos += 4;
                return new JsonValue();
            }
            return new JsonValue();
        }

        JsonValue parseObject() {
            JsonValue value = new JsonValue();
            value.type = TYPE_OBJECT;
            if (!consume('{')) return value;
            skipWhitespace();
            if (consume('}')) return value;
            while (true) {
                skipWhitespace();
                JsonValue key = parseString();
                skipWhitespace();
                consume(':');
                JsonValue member = parseValue();
                value.objectValue.put(key.stringValue, member);
                skipWhitespace();
                if (consume(',')) continue;
                if (consume('}')) break;
                skipWhitespace();
                if (!consume(',')) break;
            }
            return value;
        }

        JsonValue parseArray() {
            JsonValue value = new JsonValue();
            value.type = TYPE_ARRAY;
            if (!consume('[')) return value;
            skipWhitespace();
            if (consume(']')) return value;
            while (true) {
                skipWhitespace();
                value.arrayValue.add(parseValue());
                skipWhitespace();
                if (consume(',')) continue;
                if (consume(']')) break;
                skipWhitespace();
                if (!consume(',')) break;
            }
            return value;
        }

        JsonValue parseString() {
            JsonValue value = new JsonValue();
            value.type = TYPE_STRING;
            if (!consume('"')) return value;
            StringBuilder result = new StringBuilder();
            while (pos < text.length()) {
                char c = text.charAt(pos++);
                if (c == '"') {
                    value.stringValue = result.toString();
                    return value;
                }
                if (c == '\\' && pos < text.length()) {
                    char escaped = text.charAt(pos++);
                    switch (escaped) {
                        case '"': result.append('"'); break;
                        case '\\': result.append('\\'); break;
                        case '/': result.append('/'); break;
                        case 'b': result.append('\b'); break;
                        case 'f': result.append('\f'); break;
                        case 'n': result.append('\n'); break;
                        case 'r': result.append('\r'); break;
                        case 't': result.append('\t'); break;
                        case 'u': {
                            if (pos + 4 <= text.length()) {
                                String hex = text.substring(pos, pos + 4);
                                pos += 4;
                                try {
                                    result.append((char) Integer.parseInt(hex, 16));
                                } catch (NumberFormatException ignored) {}
                            }
                            break;
                        }
                        default: result.append(escaped); break;
                    }
                } else {
                    result.append(c);
                }
            }
            value.stringValue = result.toString();
            return value;
        }

        JsonValue parseNumber() {
            JsonValue value = new JsonValue();
            value.type = TYPE_NUMBER;
            int start = pos;
            if (pos < text.length() && (text.charAt(pos) == '-' || text.charAt(pos) == '+')) pos++;
            while (pos < text.length()) {
                char c = text.charAt(pos);
                if ((c >= '0' && c <= '9') || c == '.' || c == 'e' || c == 'E' || c == '+' || c == '-') pos++;
                else break;
            }
            try {
                value.numberValue = Double.parseDouble(text.substring(start, pos));
            } catch (NumberFormatException e) {
                value.numberValue = 0.0;
            }
            return value;
        }
    }
}
