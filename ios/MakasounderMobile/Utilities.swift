import Foundation
import CoreFoundation

/// 基础工具方法，对应 src/common.h / Android 版 core/Utilities.java。
/// 只依赖 Foundation，保持与参考实现一致的轻量理念。
enum Utilities {

    // MARK: - 文本解码（对应 DecodeTextBytes：BOM → 严格 UTF-8 → GB18030 → Latin1）

    private static let gb18030Encoding: String.Encoding = {
        let cf = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }()

    static func decodeTextBytes(_ data: Data) -> String {
        if data.isEmpty { return "" }
        let bytes = [UInt8](data)
        // UTF-8 BOM
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            let sub = data.subdata(in: 3..<data.count)
            if let s = String(data: sub, encoding: .utf8) { return s }
        }
        // UTF-16 BOM
        if bytes.count >= 2 {
            if bytes[0] == 0xFF && bytes[1] == 0xFE {
                let sub = data.subdata(in: 2..<data.count)
                if let s = String(data: sub, encoding: .utf16LittleEndian) { return s }
            }
            if bytes[0] == 0xFE && bytes[1] == 0xFF {
                let sub = data.subdata(in: 2..<data.count)
                if let s = String(data: sub, encoding: .utf16BigEndian) { return s }
            }
        }
        if let s = String(data: data, encoding: .utf8), s.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{FFFD}")) == nil {
            return s
        }
        if let s = String(data: data, encoding: gb18030Encoding) { return s }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    static func trim(_ s: String) -> String {
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 兼容 \r\n、\r、\n 的按行切分（对应 SplitLines）。
    static func splitLines(_ text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized.components(separatedBy: "\n")
    }

    static func cleanTagText(_ s: String) -> String {
        var out = ""
        var lastWasSpace = false
        for ch in s {
            if ch == "\u{0}" { continue }
            if ch == "\n" || ch == "\r" || ch == "\t" {
                if !lastWasSpace { out.append(" ") }
                lastWasSpace = true
                continue
            }
            if ch == " " {
                if !lastWasSpace { out.append(" ") }
                lastWasSpace = true
                continue
            }
            out.append(ch)
            lastWasSpace = false
        }
        return trim(out)
    }

    // MARK: - 时间

    static func formatTime(_ seconds: Double) -> String {
        if seconds.isNaN || seconds < 0 { return "00:00" }
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // MARK: - 文件名 / 扩展名

    static func fileNameOf(_ path: String) -> String {
        if let url = URL(string: path), url.isFileURL {
            return url.lastPathComponent
        }
        let cleaned = path.hasSuffix("/") ? String(path.dropLast()) : path
        if let range = cleaned.range(of: "/", options: .backwards) {
            return String(cleaned[range.upperBound...])
        }
        return cleaned
    }

    static func stemOf(_ name: String) -> String {
        let file = fileNameOf(name)
        guard let dot = file.range(of: ".", options: .backwards) else { return file }
        if dot.lowerBound == file.startIndex { return file }
        return String(file[..<dot.lowerBound])
    }

    static func extOf(_ name: String) -> String {
        let file = fileNameOf(name)
        guard let dot = file.range(of: ".", options: .backwards) else { return "" }
        return String(file[dot.upperBound...]).lowercased()
    }

    private static let supportedExts: Set<String> = [
        "mp3", "flac", "wav", "m4a", "aac", "ogg", "oga", "opus", "ape",
        "wma", "aif", "aiff", "caf", "mp4", "alac"
    ]

    static func isSupportedAudioName(_ name: String) -> Bool {
        return supportedExts.contains(extOf(name))
    }

    // MARK: - URL 编码（RFC 3986，供搜索关键字使用）

    static func urlEncode(_ s: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    // MARK: - 目录

    static func documentsDir() -> URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        ensureDir(url)
        return url
    }

    static func musicDir() -> URL {
        let url = documentsDir().appendingPathComponent("Music", isDirectory: true)
        ensureDir(url)
        return url
    }

    static func lyricsDir() -> URL {
        let url = documentsDir().appendingPathComponent("Lyrics", isDirectory: true)
        ensureDir(url)
        return url
    }

    static func pluginsDir() -> URL {
        let url = documentsDir().appendingPathComponent("plugins", isDirectory: true)
        ensureDir(url)
        return url
    }

    static func cachesDir() -> URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        ensureDir(url)
        return url
    }

    static func onlineCacheDir() -> URL {
        let url = cachesDir().appendingPathComponent("online", isDirectory: true)
        ensureDir(url)
        return url
    }

    static func artworkCacheDir() -> URL {
        let url = cachesDir().appendingPathComponent("artwork", isDirectory: true)
        ensureDir(url)
        return url
    }

    static func ensureDir(_ url: URL) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        }
    }

    /// 写文件（原子写入），失败返回 false。
    @discardableResult
    static func writeFile(_ url: URL, data: Data) -> Bool {
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: - 大端 / 小端读取（供标签解析使用）

    static func u16be(_ b: [UInt8], _ off: Int) -> Int {
        if off + 1 >= b.count { return 0 }
        return (Int(b[off]) << 8) | Int(b[off + 1])
    }

    static func u32be(_ b: [UInt8], _ off: Int) -> UInt32 {
        if off + 3 >= b.count { return 0 }
        return (UInt32(b[off]) << 24) | (UInt32(b[off + 1]) << 16) | (UInt32(b[off + 2]) << 8) | UInt32(b[off + 3])
    }

    static func u32le(_ b: [UInt8], _ off: Int) -> UInt32 {
        if off + 3 >= b.count { return 0 }
        return UInt32(b[off]) | (UInt32(b[off + 1]) << 8) | (UInt32(b[off + 2]) << 16) | (UInt32(b[off + 3]) << 24)
    }

    static func syncsafe32(_ b: [UInt8], _ off: Int) -> Int {
        if off + 3 >= b.count { return 0 }
        return (Int(b[off] & 0x7F) << 21) | (Int(b[off + 1] & 0x7F) << 14)
            | (Int(b[off + 2] & 0x7F) << 7) | Int(b[off + 3] & 0x7F)
    }
}
