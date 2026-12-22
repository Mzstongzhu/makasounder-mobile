import Foundation

/// 歌词行与 LRC 解析器，参照通用歌词解析实现 src/lyrics.cpp（与 Android 版 core/LrcParser.java 一致）。
struct LyricLine {
    var timeMs: Int = -1
    var text: String = ""
}

struct LrcParseResult {
    var lines: [LyricLine] = []
    var timed: Bool = false
    var offsetMs: Int = 0
}

enum LrcParser {

    private static func isDigit(_ c: Character) -> Bool {
        return c >= "0" && c <= "9"
    }

    private static func looksLikeTimeTag(_ inside: String) -> Bool {
        let chars = Array(inside)
        if chars.count < 4 { return false }
        guard let colon = chars.firstIndex(of: ":") else { return false }
        if colon <= 0 { return false }
        for i in 0..<colon {
            if !isDigit(chars[i]) { return false }
        }
        if colon + 1 >= chars.count || !isDigit(chars[colon + 1]) { return false }
        return true
    }

    /// 解析 "mm:ss.xx" / "mm:ss.xxx" / "mm:ss:xx"（冒号分隔小数亦兼容），返回毫秒；失败返回 nil。
    private static func parseTimestamp(_ inside: String) -> Int? {
        let chars = Array(inside)
        guard let colon = chars.firstIndex(of: ":") else { return nil }
        var minutes = 0
        for i in 0..<colon {
            if !isDigit(chars[i]) { return nil }
            minutes = minutes * 10 + Int(String(chars[i]))!
        }
        let rest = Array(chars[(colon + 1)...])
        if rest.isEmpty { return nil }
        var dot = -1
        for i in 0..<rest.count {
            if rest[i] == "." || rest[i] == ":" { dot = i; break }
        }
        var seconds = 0
        var fraction = 0
        var fractionDigits = 0
        if dot < 0 {
            for c in rest {
                if !isDigit(c) { return nil }
                seconds = seconds * 10 + Int(String(c))!
            }
        } else {
            for i in 0..<dot {
                if !isDigit(rest[i]) { return nil }
                seconds = seconds * 10 + Int(String(rest[i]))!
            }
            var i = dot + 1
            while i < rest.count {
                let c = rest[i]
                if !isDigit(c) { return nil }
                if fractionDigits < 3 {
                    fraction = fraction * 10 + Int(String(c))!
                    fractionDigits += 1
                }
                i += 1
            }
            if fractionDigits == 1 { fraction *= 100 }
            else if fractionDigits == 2 { fraction *= 10 }
        }
        return (minutes * 60 + seconds) * 1000 + fraction
    }

    static func parse(_ text: String) -> LrcParseResult {
        var result = LrcParseResult()
        var offsetMs = 0
        var stamps: [(Int, String)] = []
        var plainLines: [String] = []

        for rawLine in Utilities.splitLines(text) {
            var line = rawLine
            if line.hasSuffix("\r") { line.removeLast() }
            line = Utilities.trim(line)
            if line.isEmpty { continue }

            if line.hasPrefix("[") {
                if let close = line.firstIndex(of: "]"), close != line.startIndex {
                    let inside = String(line[line.index(after: line.startIndex)..<close])
                    if let colon = inside.firstIndex(of: ":"), !looksLikeTimeTag(inside) {
                        let key = Utilities.trim(String(inside[..<colon])).lowercased()
                        let value = Utilities.trim(String(inside[inside.index(after: colon)...]))
                        if key == "offset" {
                            if let v = Int(value) { offsetMs = v }
                        }
                    }
                }
            }

            var foundStamps: [Int] = []
            var idx = line.startIndex
            while idx < line.endIndex && line[idx] == "[" {
                let afterOpen = line.index(after: idx)
                guard let close = line[afterOpen...].firstIndex(of: "]") else { break }
                let inside = String(line[afterOpen..<close])
                if let ms = parseTimestamp(inside) {
                    foundStamps.append(ms)
                    idx = line.index(after: close)
                    while idx < line.endIndex && line[idx] == " " {
                        idx = line.index(after: idx)
                    }
                } else {
                    break
                }
            }
            if !foundStamps.isEmpty {
                let lyricText = Utilities.trim(String(line[idx...]))
                for s in foundStamps {
                    stamps.append((s, lyricText))
                }
            } else if !line.hasPrefix("[") {
                plainLines.append(line)
            }
        }

        if !stamps.isEmpty {
            let sorted = stamps.enumerated().sorted { a, b in
                if a.element.0 != b.element.0 { return a.element.0 < b.element.0 }
                return a.offset < b.offset
            }
            for item in sorted {
                let ms = max(0, item.element.0 + offsetMs)
                result.lines.append(LyricLine(timeMs: ms, text: item.element.1))
            }
            result.timed = true
        } else if !plainLines.isEmpty {
            for line in plainLines {
                result.lines.append(LyricLine(timeMs: -1, text: line))
            }
        }
        result.offsetMs = offsetMs
        return result
    }

    static func formatTimestamp(_ timeMs: Int) -> String {
        if timeMs < 0 { return "--:--.--" }
        let minutes = timeMs / 60000
        let seconds = (timeMs / 1000) % 60
        let hundredths = (timeMs % 1000) / 10
        return String(format: "[%02d:%02d.%02d]", minutes, seconds, hundredths)
    }

    static func splitPlainLines(_ text: String) -> [String] {
        var out: [String] = []
        for line in Utilities.splitLines(text) {
            let t = Utilities.trim(line)
            if !t.isEmpty { out.append(t) }
        }
        return out
    }
}

/// 歌词服务：回退链 内嵌同步歌词 → 同名 .lrc → 标题 .lrc → 内嵌纯文本，
/// 与参考实现 src/lyrics.cpp、Android 版 core/LyricService.java 一致。
final class LyricService {
    private(set) var lines: [LyricLine] = []
    private(set) var rawText: String = ""
    private(set) var source: String = ""
    private(set) var timed: Bool = false

    func clear() {
        lines = []
        rawText = ""
        source = ""
        timed = false
    }

    @discardableResult
    private func loadText(_ text: String, _ sourceName: String, forceTimed: Bool) -> Bool {
        let parsed = LrcParser.parse(text)
        if parsed.lines.isEmpty { return false }
        rawText = text
        source = sourceName
        timed = parsed.timed || forceTimed
        lines = parsed.lines.map { LyricLine(timeMs: parsed.timed ? $0.timeMs : -1, text: $0.text) }
        return true
    }

    @discardableResult
    func loadTextForOnline(_ text: String) -> Bool {
        return loadText(text, "在线歌词", forceTimed: false)
    }

    /// finder: 传入 (音频文件 URL, 查找名称)，返回 .lrc 文本或 nil。
    @discardableResult
    func loadForTrack(audioURL: URL, titleTag: String, embeddedText: String?,
                      finder: ((URL, String) -> String?)?) -> Bool {
        clear()
        var unsyncedFallback: String? = nil
        if let embedded = embeddedText, !embedded.isEmpty {
            let parsed = LrcParser.parse(embedded)
            if parsed.timed {
                if loadText(embedded, "内嵌同步歌词", forceTimed: true) { return true }
            } else if !parsed.lines.isEmpty {
                unsyncedFallback = embedded
            }
        }
        let stem = Utilities.stemOf(audioURL.lastPathComponent)
        if let sidecar = finder?(audioURL, stem), loadText(sidecar, "同名 LRC", forceTimed: false) {
            return true
        }
        if !titleTag.isEmpty && titleTag != stem {
            if let titleText = finder?(audioURL, titleTag), loadText(titleText, "标题 LRC", forceTimed: false) {
                return true
            }
        }
        if let fallback = unsyncedFallback {
            return loadText(fallback, "内嵌歌词 · 未打轴", forceTimed: false)
        }
        return false
    }

    func indexAtMs(_ positionMs: Int) -> Int {
        if lines.isEmpty || !timed { return -1 }
        var low = 0
        var high = lines.count - 1
        var answer = -1
        while low <= high {
            let mid = (low + high) / 2
            let t = lines[mid].timeMs
            if t >= 0 && t <= positionMs {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    func indexAt(seconds: Double) -> Int {
        return indexAtMs(Int(seconds * 1000.0))
    }

    func currentLine(at seconds: Double) -> LyricLine? {
        let idx = indexAt(seconds: seconds)
        if idx < 0 || idx >= lines.count { return nil }
        return lines[idx]
    }

    var hasAny: Bool { return !lines.isEmpty }

    func copy(from other: LyricService) {
        lines = other.lines
        rawText = other.rawText
        source = other.source
        timed = other.timed
    }

    func setSource(_ s: String) { source = s }
    func setTimed(_ t: Bool) { timed = t }
    func setRawText(_ t: String) { rawText = t }
}
