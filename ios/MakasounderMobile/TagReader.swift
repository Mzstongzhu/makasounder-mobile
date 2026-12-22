import Foundation

/// 从音频文件解析出的元数据。
struct TrackMetadata {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var year: String = ""
    var genre: String = ""
    var codec: String = ""
    var durationSec: Double = 0.0
    var artworkData: Data? = nil
    var embeddedLyrics: String? = nil
}

/// 内置轻量元数据解析器，参照实现 src/metadata.cpp（与 Android 版 core/TagReader.java 对应）：
/// ID3v2.2 / v2.3 / v2.4（APIC / PIC / USLT / SYLT / ID3v1）、FLAC、Ogg Vorbis、Opus、
/// MP4 / M4A、WAV、APEv2。不依赖任何第三方库。
enum TagReader {

    static let maxTagRead = 48 * 1024 * 1024

    static func read(_ url: URL) -> TrackMetadata {
        var info = TrackMetadata()
        let name = url.lastPathComponent
        let ext = Utilities.extOf(name)
        info.codec = sniffCodec(ext)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        if fileSize <= 0 {
            info.title = Utilities.stemOf(name)
            return info
        }

        var data: Data
        var endBytes: [UInt8]
        if fileSize <= 64 * 1024 * 1024 {
            guard let d = try? Data(contentsOf: url) else {
                info.title = Utilities.stemOf(name)
                return info
            }
            data = d
            let arr = [UInt8](d)
            endBytes = Array(arr.suffix(min(arr.count, 160 * 1024)))
        } else {
            guard let fh = try? FileHandle(forReadingFrom: url) else {
                info.title = Utilities.stemOf(name)
                return info
            }
            defer { try? fh.close() }
            data = fh.readData(ofLength: 16 * 1024 * 1024)
            fh.seek(toFileOffset: UInt64(max(0, fileSize - 160 * 1024)))
            endBytes = [UInt8](fh.readData(ofLength: 160 * 1024))
        }

        let b = [UInt8](data)
        let limit = min(b.count, maxTagRead)
        var parsedSpecific = false

        if startsWith(b, 0, "fLaC") {
            readFlac(&info, b, limit)
            parsedSpecific = true
        } else if startsWith(b, 0, "OggS") {
            readOgg(&info, b, limit)
            parsedSpecific = true
        } else if startsWith(b, 0, "RIFF") {
            readWav(&info, b, limit)
            parsedSpecific = true
        } else if startsWith(b, 4, "ftyp") {
            readMp4(&info, b, limit)
            parsedSpecific = true
        }

        var audioStart = 0
        if startsWith(b, 0, "ID3"), b.count >= 10 {
            let tagSize = Utilities.syncsafe32(b, 6)
            audioStart = 10 + tagSize + ((b[5] & 0x10) != 0 ? 10 : 0)
            if audioStart > fileSize { audioStart = fileSize }
            readId3v2(&info, b)
        }

        if !parsedSpecific && ext == "mp3" {
            info.codec = "MP3"
            if info.durationSec <= 0.0 {
                info.durationSec = estimateMp3Duration(b, audioStart, fileSize, endBytes)
            }
        }
        if ext == "wma" && info.codec == "WMA" {
            // ASF 容器：仅识别扩展名，标签由 AVFoundation 播放，不影响歌词/快速元数据
        }

        readId3v1(&info, endBytes)
        if info.artworkData == nil && (ext == "ape" || ext == "wv") {
            readApeTag(&info, endBytes)
        }
        if info.title.isEmpty { info.title = Utilities.stemOf(name) }
        info.title = Utilities.cleanTagText(info.title)
        info.artist = Utilities.cleanTagText(info.artist)
        info.album = Utilities.cleanTagText(info.album)
        info.year = Utilities.cleanTagText(info.year)
        info.genre = Utilities.cleanTagText(info.genre)
        if let lrc = info.embeddedLyrics {
            let cleaned = Utilities.cleanTagText(lrc.replacingOccurrences(of: "\r\n", with: "\n"))
            info.embeddedLyrics = cleaned.isEmpty ? nil : lrc
        }
        return info
    }

    static func sniffCodec(_ ext: String) -> String {
        switch ext {
        case "mp3": return "MP3"
        case "flac": return "FLAC"
        case "wav": return "WAV"
        case "m4a", "m4b", "mp4": return "AAC / M4A"
        case "aac": return "AAC"
        case "ogg", "oga": return "OGG"
        case "opus": return "OPUS"
        case "wma": return "WMA"
        case "ape": return "APE"
        case "wv": return "WavPack"
        case "aiff", "aif": return "AIFF"
        case "caf": return "CAF"
        default: return "AUDIO"
        }
    }

    // MARK: - 基础字节工具

    private static func startsWith(_ b: [UInt8], _ off: Int, _ s: String) -> Bool {
        let bytes = Array(s.utf8)
        if b.count < off + bytes.count { return false }
        for i in 0..<bytes.count {
            if b[off + i] != bytes[i] { return false }
        }
        return true
    }

    private static func fourcc(_ b: [UInt8], _ off: Int) -> String {
        var s = ""
        for i in 0..<4 {
            let c = Int(b[off + i])
            if let scalar = UnicodeScalar(c) { s.unicodeScalars.append(scalar) }
        }
        return s
    }

    private static func u16le(_ b: [UInt8], _ off: Int) -> Int {
        if off + 1 >= b.count { return 0 }
        return Int(b[off]) | (Int(b[off + 1]) << 8)
    }

    private static func u24be(_ b: [UInt8], _ off: Int) -> Int {
        if off + 2 >= b.count { return 0 }
        return (Int(b[off]) << 16) | (Int(b[off + 1]) << 8) | Int(b[off + 2])
    }

    private static func u64be(_ b: [UInt8], _ off: Int) -> UInt64 {
        if off + 7 >= b.count { return 0 }
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(b[off + i]) }
        return v
    }

    private static func deunsync(_ b: [UInt8], _ start: Int, _ end: Int) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(max(0, end - start))
        var i = start
        while i < end {
            let c = b[i]
            out.append(c)
            if c == 0xFF && i + 1 < end && b[i + 1] == 0x00 {
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    private static func setIfEmpty(_ dst: inout String, _ value: String) {
        if dst.isEmpty { dst = value }
    }

    // MARK: - ID3 文本解码

    private static func decodeId3Text(_ b: [UInt8], _ off: Int, _ len: Int, _ encoding: Int) -> String {
        if len <= 0 || off < 0 || off >= b.count { return "" }
        let end = min(b.count, off + len)
        if end <= off { return "" }
        let data = Data(b[off..<end])
        switch encoding {
        case 0:
            // 参考实现按 CP_ACP(简体中文 936) 近似：含高位字节时尝试 GB18030/UTF-8
            return Utilities.cleanTagText(Utilities.decodeTextBytes(data))
        case 1:
            if data.count >= 2 {
                let f = [UInt8](data.prefix(2))
                if f[0] == 0xFF && f[1] == 0xFE {
                    return Utilities.cleanTagText(String(data: data.subdata(in: 2..<data.count), encoding: .utf16LittleEndian) ?? "")
                }
                if f[0] == 0xFE && f[1] == 0xFF {
                    return Utilities.cleanTagText(String(data: data.subdata(in: 2..<data.count), encoding: .utf16BigEndian) ?? "")
                }
            }
            return Utilities.cleanTagText(String(data: data, encoding: .utf16LittleEndian) ?? "")
        case 2:
            return Utilities.cleanTagText(String(data: data, encoding: .utf16BigEndian) ?? "")
        default:
            return Utilities.cleanTagText(String(data: data, encoding: .utf8) ?? Utilities.decodeTextBytes(data))
        }
    }

    /// 读取以编码终止符结尾的字符串，返回终止符之后的偏移。
    private static func readTerminated(_ b: [UInt8], _ start: Int, _ end: Int, _ encoding: Int) -> (String, Int) {
        if start >= end { return ("", end) }
        var i = start
        if encoding == 1 || encoding == 2 {
            while i + 1 < end {
                if b[i] == 0 && b[i + 1] == 0 {
                    let s = decodeId3Text(b, start, i - start, encoding)
                    return (s, i + 2)
                }
                i += 2
            }
            return (decodeId3Text(b, start, end - start, encoding), end)
        }
        while i < end {
            if b[i] == 0 {
                let s = decodeId3Text(b, start, i - start, encoding)
                return (s, i + 1)
            }
            i += 1
        }
        return (decodeId3Text(b, start, end - start, encoding), end)
    }

    private static func readCString(_ b: [UInt8], _ start: Int, _ end: Int) -> (String, Int) {
        var i = start
        while i < end {
            if b[i] == 0 {
                return (String(bytes: b[start..<i], encoding: .isoLatin1) ?? "", i + 1)
            }
            i += 1
        }
        return (String(bytes: b[start..<end], encoding: .isoLatin1) ?? "", end)
    }

    // MARK: - ID3v2

    private static func parseTlen(_ info: inout TrackMetadata, _ len: String) {
        if let ms = Int64(Utilities.trim(len)), ms > 0 {
            info.durationSec = Double(ms) / 1000.0
        }
    }

    private static func makeLrcFromSylt(_ data: [UInt8], _ off: Int, _ size: Int) -> String {
        if size < 7 { return "" }
        let encoding = Int(data[off])
        let end = off + size
        // encoding(1) + language(3) + timestampFormat(1) + contentType(1)
        let (_, afterDesc) = readTerminated(data, off + 6, end, encoding)
        var pos = afterDesc
        if pos >= end { return "" }
        var entries: [(Int, String)] = []
        while pos < end {
            let (text, next) = readTerminated(data, pos, end, encoding)
            pos = next
            if pos + 4 > end { break }
            let timeMs = Int(Utilities.u32be(data, pos))
            pos += 4
            entries.append((timeMs, text))
            if pos >= end { break }
        }
        if entries.isEmpty { return "" }
        let sorted = entries.enumerated().sorted { a, b in
            if a.element.0 != b.element.0 { return a.element.0 < b.element.0 }
            return a.offset < b.offset
        }
        var result = ""
        for item in sorted {
            result += LrcParser.formatTimestamp(item.element.0) + item.element.1 + "\r\n"
        }
        return result
    }

    private static func readId3v2(_ info: inout TrackMetadata, _ fileBytes: [UInt8]) {
        if fileBytes.count < 10 { return }
        if !(fileBytes[0] == 0x49 && fileBytes[1] == 0x44 && fileBytes[2] == 0x33) { return }
        let major = Int(fileBytes[3])
        let flags = Int(fileBytes[5])
        let tagSize = Utilities.syncsafe32(fileBytes, 6)
        if tagSize <= 0 { return }
        let payloadEnd = min(fileBytes.count, 10 + min(tagSize, maxTagRead))
        if payloadEnd <= 10 { return }
        var tag = Array(fileBytes[10..<payloadEnd])
        if (flags & 0x80) != 0 {
            tag = deunsync(tag, 0, tag.count)
        }
        if tag.count < 4 { return }

        var pos = 0
        if (flags & 0x40) != 0 {
            if major == 3 && tag.count >= 4 {
                let ext = Int(Utilities.u32be(tag, 0))
                pos = min(4 + ext, tag.count)
            } else if major == 4 && tag.count >= 4 {
                let ext = Utilities.syncsafe32(tag, 0)
                pos = min(ext, tag.count)
            }
        }

        var bestArt: Data? = nil
        var bestArtType = -1
        var syltLyrics = ""
        var usltLyrics = ""

        while pos < tag.count {
            var frameId = ""
            var frameSize = 0
            var frameFlags = 0
            var frameHeader = 0
            if major == 2 {
                if pos + 6 > tag.count { break }
                if tag[pos] == 0 { break }
                frameId = String(bytes: tag[pos..<(pos + 3)], encoding: .isoLatin1) ?? ""
                frameSize = u24be(tag, pos + 3)
                frameHeader = 6
            } else {
                if pos + 10 > tag.count { break }
                if tag[pos] == 0 { break }
                frameId = String(bytes: tag[pos..<(pos + 4)], encoding: .isoLatin1) ?? ""
                frameSize = major == 4 ? Utilities.syncsafe32(tag, pos + 4) : Int(Utilities.u32be(tag, pos + 4))
                frameFlags = (Int(tag[pos + 8]) << 8) | Int(tag[pos + 9])
                frameHeader = 10
            }
            if frameSize <= 0 || pos + frameHeader + frameSize > tag.count { break }
            var dataOff = pos + frameHeader
            var size = frameSize
            var usable = true

            if major == 3 {
                if (frameFlags & 0x00C0) != 0 { usable = false }
                if (frameFlags & 0x0020) != 0 {
                    if size < 1 { usable = false } else { dataOff += 1; size -= 1 }
                }
            } else if major == 4 {
                let formatFlags = frameFlags & 0xFF
                if (formatFlags & 0x0C) != 0 { usable = false }
                if (formatFlags & 0x40) != 0 {
                    if size < 1 { usable = false } else { dataOff += 1; size -= 1 }
                }
                if (formatFlags & 0x01) != 0 {
                    if size < 4 { usable = false } else { dataOff += 4; size -= 4 }
                }
            }

            var fdata = tag
            var fbase = dataOff
            if major == 4 && usable && (frameFlags & 0x0002) != 0 {
                fdata = deunsync(tag, dataOff, dataOff + size)
                fbase = 0
                size = fdata.count
            }

            if usable && size >= 1 {
                let enc = Int(fdata[fbase])
                if major == 2 {
                    switch frameId {
                    case "TT2": setIfEmpty(&info.title, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TP1": setIfEmpty(&info.artist, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TAL": setIfEmpty(&info.album, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TYE": setIfEmpty(&info.year, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TCO": setIfEmpty(&info.genre, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TLE": parseTlen(&info, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    default: break
                    }
                } else {
                    switch frameId {
                    case "TIT2": setIfEmpty(&info.title, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TPE1": setIfEmpty(&info.artist, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TALB": setIfEmpty(&info.album, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TDRC", "TYER": setIfEmpty(&info.year, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TCON": setIfEmpty(&info.genre, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    case "TLEN": parseTlen(&info, decodeId3Text(fdata, fbase + 1, size - 1, enc))
                    default: break
                    }
                }
            }

            if usable {
                if frameId == "USLT" || frameId == "ULT" {
                    if size > 4 {
                        let enc = Int(fdata[fbase])
                        let end = fbase + size
                        let (_, afterDesc) = readTerminated(fdata, fbase + 4, end, enc)
                        if afterDesc < end {
                            let text = decodeId3Text(fdata, afterDesc, end - afterDesc, enc)
                            if !text.isEmpty && usltLyrics.isEmpty { usltLyrics = text }
                        }
                    }
                } else if frameId == "SYLT" || frameId == "SLT" {
                    if size > 7 && Int(fdata[fbase + 4]) == 1 {
                        let lrc = makeLrcFromSylt(fdata, fbase, size)
                        if !lrc.isEmpty { syltLyrics = lrc }
                    }
                } else if frameId == "APIC" || frameId == "PIC" {
                    if size > 4 {
                        let enc = Int(fdata[fbase])
                        var p = fbase + 1
                        let end = fbase + size
                        var mime = ""
                        if frameId == "PIC" {
                            if p + 3 <= end {
                                let fmt = String(bytes: fdata[p..<(p + 3)], encoding: .isoLatin1)?.lowercased() ?? ""
                                p += 3
                                mime = (fmt == "png") ? "image/png" : "image/jpeg"
                            }
                        } else {
                            let (m, next) = readCString(fdata, p, end)
                            mime = m
                            p = next
                        }
                        if p < end {
                            let pictureType = Int(fdata[p])
                            p += 1
                            let (_, afterDesc) = readTerminated(fdata, p, end, enc)
                            p = afterDesc
                            if p < end {
                                let art = Data(fdata[p..<end])
                                var prefer = false
                                if bestArt == nil { prefer = true }
                                if pictureType == 3 { prefer = true }
                                if prefer && !art.isEmpty {
                                    bestArt = art
                                    bestArtType = pictureType
                                }
                            }
                        }
                        _ = mime
                        _ = bestArtType
                    }
                }
            }
            pos += frameHeader + frameSize
        }

        if !syltLyrics.isEmpty {
            info.embeddedLyrics = syltLyrics
        } else if !usltLyrics.isEmpty {
            info.embeddedLyrics = usltLyrics
        }
        if let art = bestArt, info.artworkData == nil {
            info.artworkData = art
        }
    }

    // MARK: - ID3v1 / APEv2

    private static func readId3v1(_ info: inout TrackMetadata, _ endBytes: [UInt8]) {
        if endBytes.count < 128 { return }
        let base = endBytes.count - 128
        if !(endBytes[base] == 0x54 && endBytes[base + 1] == 0x41 && endBytes[base + 2] == 0x47) { return }
        func field(_ off: Int, _ len: Int) -> String {
            let start = base + off
            var end = start + len
            while end > start && endBytes[end - 1] == 0 { end -= 1 }
            if end <= start { return "" }
            return Utilities.decodeTextBytes(Data(endBytes[start..<end]))
        }
        setIfEmpty(&info.title, field(3, 30))
        setIfEmpty(&info.artist, field(33, 30))
        setIfEmpty(&info.album, field(63, 30))
        setIfEmpty(&info.year, field(93, 4))
        // 流派字节（ID3v1 genre index）不映射为字符串，保持参考实现空值处理
    }

    private static func readApeTag(_ info: inout TrackMetadata, _ endBytes: [UInt8]) {
        let needle: [UInt8] = Array("APETAGEX".utf8)
        if endBytes.count < 32 { return }
        var footer = -1
        var i = endBytes.count - 32
        while i >= 0 {
            var match = true
            for k in 0..<8 {
                if endBytes[i + k] != needle[k] { match = false; break }
            }
            if match { footer = i; break }
            i -= 1
        }
        if footer < 0 { return }
        let tagSize = Int(Utilities.u32le(endBytes, footer + 12))
        let itemCount = Int(Utilities.u32le(endBytes, footer + 16))
        let start = footer + 32 - tagSize
        if start < 0 || start >= footer { return }
        var p = start
        var idx = 0
        while idx < itemCount && p + 8 < footer {
            let valueSize = Int(Utilities.u32le(endBytes, p))
            p += 8 // valueSize + flags
            // key 以 0 结尾
            var keyEnd = p
            while keyEnd < footer && endBytes[keyEnd] != 0 { keyEnd += 1 }
            let key = String(bytes: endBytes[p..<keyEnd], encoding: .isoLatin1)?.lowercased() ?? ""
            p = keyEnd + 1
            if p + valueSize > endBytes.count { break }
            let value = Array(endBytes[p..<(p + valueSize)])
            p += valueSize
            if key == "title" { setIfEmpty(&info.title, Utilities.decodeTextBytes(Data(value))) }
            else if key == "artist" { setIfEmpty(&info.artist, Utilities.decodeTextBytes(Data(value))) }
            else if key == "album" { setIfEmpty(&info.album, Utilities.decodeTextBytes(Data(value))) }
            else if key == "year" { setIfEmpty(&info.year, Utilities.decodeTextBytes(Data(value))) }
            else if key == "genre" { setIfEmpty(&info.genre, Utilities.decodeTextBytes(Data(value))) }
            else if key == "lyrics" { if info.embeddedLyrics == nil { info.embeddedLyrics = Utilities.decodeTextBytes(Data(value)) } }
            else if key.hasPrefix("cover art") && info.artworkData == nil {
                // 封面值以文件名 + 0 开头
                if let zero = value.firstIndex(of: 0), zero + 1 < value.count {
                    info.artworkData = Data(value[(zero + 1)...])
                }
            }
            idx += 1
        }
    }

    // MARK: - FLAC

    private static func parseVorbisComment(_ info: inout TrackMetadata, _ b: [UInt8], _ start: Int, _ end: Int) {
        var p = start
        if p + 4 > end { return }
        let vendorLen = Int(Utilities.u32le(b, p))
        p += 4 + vendorLen
        if p + 4 > end { return }
        let count = Int(Utilities.u32le(b, p))
        p += 4
        var n = 0
        while n < count && p + 4 <= end {
            let len = Int(Utilities.u32le(b, p))
            p += 4
            if len < 0 || p + len > end { break }
            let entry = String(bytes: b[p..<(p + len)], encoding: .utf8) ?? Utilities.decodeTextBytes(Data(b[p..<(p + len)]))
            p += len
            if let eq = entry.firstIndex(of: "=") {
                let key = String(entry[..<eq]).uppercased()
                let value = String(entry[entry.index(after: eq)...])
                switch key {
                case "TITLE": setIfEmpty(&info.title, value)
                case "ARTIST": setIfEmpty(&info.artist, value)
                case "ALBUM": setIfEmpty(&info.album, value)
                case "DATE", "YEAR": setIfEmpty(&info.year, value)
                case "GENRE": setIfEmpty(&info.genre, value)
                case "LYRICS", "UNSYNCEDLYRICS":
                    if info.embeddedLyrics == nil { info.embeddedLyrics = value }
                default: break
                }
            }
            n += 1
        }
    }

    private static func readFlac(_ info: inout TrackMetadata, _ b: [UInt8], _ limit: Int) {
        var pos = 4
        while pos + 4 <= limit {
            let header = Int(b[pos])
            let isLast = (header & 0x80) != 0
            let type = header & 0x7F
            let len = (Int(b[pos + 1]) << 16) | (Int(b[pos + 2]) << 8) | Int(b[pos + 3])
            let ds = pos + 4
            let de = min(limit, ds + len)
            if de < ds { break }
            if type == 0 && de - ds >= 18 {
                // STREAMINFO
                let sampleRate = (Int(b[ds + 10]) << 12) | (Int(b[ds + 11]) << 4) | (Int(b[ds + 12]) >> 4)
                let total = (UInt64(b[ds + 13] & 0x0F) << 32) | (UInt64(b[ds + 14]) << 24)
                    | (UInt64(b[ds + 15]) << 16) | (UInt64(b[ds + 16]) << 8) | UInt64(b[ds + 17])
                if sampleRate > 0 && total > 0 {
                    info.durationSec = Double(total) / Double(sampleRate)
                }
            } else if type == 4 {
                parseVorbisComment(&info, b, ds, de)
            } else if type == 6 && info.artworkData == nil {
                var p = ds
                if p + 8 > de { pos = de; if isLast { break }; continue }
                p += 4 // picture type
                let mimeLen = Int(Utilities.u32be(b, p)); p += 4 + mimeLen
                if p + 4 > de { pos = de; if isLast { break }; continue }
                let descLen = Int(Utilities.u32be(b, p)); p += 4 + descLen
                p += 16
                if p + 4 > de { pos = de; if isLast { break }; continue }
                let dataLen = Int(Utilities.u32be(b, p)); p += 4
                if dataLen > 0 && p + dataLen <= de {
                    info.artworkData = Data(b[p..<(p + dataLen)])
                }
            }
            pos = de
            if isLast { break }
        }
    }

    // MARK: - Ogg Vorbis / Opus

    private static func readOgg(_ info: inout TrackMetadata, _ b: [UInt8], _ limit: Int) {
        let scanEnd = min(limit, 1024 * 1024)
        let vorbisMagic: [UInt8] = [0x03, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73] // "\x03vorbis"
        var found = -1
        if scanEnd >= vorbisMagic.count {
            var i = 0
            while i + vorbisMagic.count <= scanEnd {
                var m = true
                for k in 0..<vorbisMagic.count {
                    if b[i + k] != vorbisMagic[k] { m = false; break }
                }
                if m { found = i + vorbisMagic.count; break }
                i += 1
            }
        }
        if found >= 0 {
            parseVorbisComment(&info, b, found, limit)
            return
        }
        // OpusTags
        if let idx = findBytes(b, "OpusTags", 0, scanEnd) {
            parseVorbisComment(&info, b, idx + 8, limit)
        }
    }

    private static func findBytes(_ b: [UInt8], _ s: String, _ from: Int, _ to: Int) -> Int? {
        let needle = Array(s.utf8)
        if needle.isEmpty || to - from < needle.count { return nil }
        var i = from
        while i + needle.count <= to {
            var ok = true
            for k in 0..<needle.count {
                if b[i + k] != needle[k] { ok = false; break }
            }
            if ok { return i }
            i += 1
        }
        return nil
    }

    // MARK: - MP4 / M4A

    private static func readMp4(_ info: inout TrackMetadata, _ b: [UInt8], _ limit: Int) {
        walkMp4(b, 0, limit, &info, 0)
    }

    private static func walkMp4(_ b: [UInt8], _ start: Int, _ end: Int, _ info: inout TrackMetadata, _ depth: Int) {
        if depth > 8 { return }
        var p = start
        while p + 8 <= end {
            var size = Int(Utilities.u32be(b, p))
            let type = fourcc(b, p + 4)
            var headerLen = 8
            if size == 1 {
                if p + 16 > end { break }
                let big = u64be(b, p + 8)
                if big > UInt64(Int.max) { break }
                size = Int(big)
                headerLen = 16
            } else if size == 0 {
                size = end - p
            }
            if size < headerLen || p + size > end { break }
            let cs = p + headerLen
            let ce = p + size

            if type == "moov" || type == "udta" || type == "trak" || type == "mdia" || type == "minf" || type == "stbl" {
                walkMp4(b, cs, ce, &info, depth + 1)
            } else if type == "meta" {
                // meta 为 FullBox：4 字节 version + flags
                walkMp4(b, cs + 4, ce, &info, depth + 1)
            } else if type == "ilst" {
                parseMp4Ilst(b, cs, ce, &info)
            } else if type == "mvhd" {
                parseMvhd(b, cs, ce, &info)
            }
            p = ce
        }
    }

    private static func parseMvhd(_ b: [UInt8], _ p: Int, _ end: Int, _ info: inout TrackMetadata) {
        if p + 4 > end { return }
        let version = Int(b[p])
        if version == 1 {
            if p + 36 <= end {
                let timescale = Int(Utilities.u32be(b, p + 20))
                let duration = u64be(b, p + 24)
                if timescale > 0 && duration > 0 {
                    info.durationSec = Double(duration) / Double(timescale)
                }
            }
        } else {
            if p + 20 <= end {
                let timescale = Int(Utilities.u32be(b, p + 12))
                let duration = Int(Utilities.u32be(b, p + 16))
                if timescale > 0 && duration > 0 {
                    info.durationSec = Double(duration) / Double(timescale)
                }
            }
        }
    }

    private static func parseMp4Ilst(_ b: [UInt8], _ start: Int, _ end: Int, _ info: inout TrackMetadata) {
        var p = start
        while p + 8 <= end {
            let size = Int(Utilities.u32be(b, p))
            if size < 8 || p + size > end { break }
            let name = fourcc(b, p + 4)
            let cs = p + 8
            let ce = p + size
            // 查找内部的 data atom
            var q = cs
            while q + 16 <= ce {
                let dsize = Int(Utilities.u32be(b, q))
                let dtype = fourcc(b, q + 4)
                if dsize < 16 || q + dsize > ce { break }
                if dtype == "data" {
                    let dataType = Int(Utilities.u32be(b, q + 8)) & 0xFFFFFF
                    let payloadStart = q + 16
                    let payloadEnd = q + dsize
                    if payloadEnd > payloadStart {
                        let payload = Data(b[payloadStart..<payloadEnd])
                        switch name {
                        case "©nam": setIfEmpty(&info.title, Utilities.decodeTextBytes(payload))
                        case "©ART": setIfEmpty(&info.artist, Utilities.decodeTextBytes(payload))
                        case "aART": setIfEmpty(&info.artist, Utilities.decodeTextBytes(payload))
                        case "©alb": setIfEmpty(&info.album, Utilities.decodeTextBytes(payload))
                        case "©day": setIfEmpty(&info.year, Utilities.decodeTextBytes(payload))
                        case "©gen": setIfEmpty(&info.genre, Utilities.decodeTextBytes(payload))
                        case "gnre": break
                        case "©lyr":
                            if info.embeddedLyrics == nil { info.embeddedLyrics = Utilities.decodeTextBytes(payload) }
                        case "covr":
                            if info.artworkData == nil && (dataType == 13 || dataType == 14 || dataType == 0 || dataType == 27) {
                                info.artworkData = payload
                            }
                        default: break
                        }
                    }
                }
                q += dsize
            }
            p = ce
        }
    }

    // MARK: - WAV

    private static func readWav(_ info: inout TrackMetadata, _ b: [UInt8], _ limit: Int) {
        if limit < 12 { return }
        var p = 12
        var sampleRate = 0
        var channels = 0
        var bits = 0
        var dataSize = 0
        while p + 8 <= limit {
            let id = fourcc(b, p)
            let size = Int(Utilities.u32le(b, p + 4))
            let cs = p + 8
            var ce = cs + size
            if ce > limit { ce = limit }
            if id == "fmt " && ce - cs >= 16 {
                channels = u16le(b, cs + 2)
                sampleRate = Int(Utilities.u32le(b, cs + 4))
                bits = u16le(b, cs + 14)
            } else if id == "data" {
                dataSize = size
            } else if id == "LIST" && ce - cs >= 4 && fourcc(b, cs) == "INFO" {
                var q = cs + 4
                while q + 8 <= ce {
                    let subId = fourcc(b, q)
                    let subSize = Int(Utilities.u32le(b, q + 4))
                    let ss = q + 8
                    var se = ss + subSize
                    if se > ce { se = ce }
                    if se > ss {
                        var trimmedEnd = se
                        while trimmedEnd > ss && b[trimmedEnd - 1] == 0 { trimmedEnd -= 1 }
                        if trimmedEnd > ss {
                            let text = Utilities.decodeTextBytes(Data(b[ss..<trimmedEnd]))
                            switch subId {
                            case "INAM": setIfEmpty(&info.title, text)
                            case "IART": setIfEmpty(&info.artist, text)
                            case "IPRD": setIfEmpty(&info.album, text)
                            case "ICRD": setIfEmpty(&info.year, text)
                            case "IGNR": setIfEmpty(&info.genre, text)
                            default: break
                            }
                        }
                    }
                    q = ss + subSize + (subSize & 1)
                }
            }
            p = cs + size + (size & 1)
        }
        if sampleRate > 0 && channels > 0 && bits > 0 && dataSize > 0 {
            let bytesPerSec = Double(sampleRate * channels * bits / 8)
            if bytesPerSec > 0 { info.durationSec = Double(dataSize) / bytesPerSec }
        }
    }

    // MARK: - MP3 时长估算（Xing/Info 头 → CBR 比特率）

    private static func sampleRateFromIndex(_ version: Int, _ index: Int) -> Int {
        let table: [Int]
        if version == 1 { table = [44100, 48000, 32000] }
        else if version == 2 { table = [22050, 24000, 16000] }
        else { table = [11025, 12000, 8000] }
        if index < 0 || index >= table.count { return 0 }
        return table[index]
    }

    private static func bitrateFromIndex(_ version: Int, _ layer: Int, _ index: Int) -> Int {
        let l1 = [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448]
        let l2 = [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384]
        let l3 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        let l1low = [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256]
        let l23low = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        if index <= 0 || index >= 15 { return 0 }
        if version == 1 {
            if layer == 1 { return l1[index] }
            if layer == 2 { return l2[index] }
            return l3[index]
        }
        if layer == 1 { return l1low[index] }
        return l23low[index]
    }

    private static func estimateMp3Duration(_ head: [UInt8], _ audioStart: Int, _ fileSize: Int, _ endBytes: [UInt8]) -> Double {
        var audioEnd = fileSize
        if endBytes.count >= 128 {
            let base = endBytes.count - 128
            if endBytes[base] == 0x54 && endBytes[base + 1] == 0x41 && endBytes[base + 2] == 0x47 {
                audioEnd -= 128
            }
        }
        if audioStart >= audioEnd || audioStart < 0 { return 0.0 }
        let want = min(audioEnd - audioStart, 512 * 1024)
        if audioStart >= head.count || want < 4 { return 0.0 }
        let end = min(head.count, audioStart + want)
        var frameAt = -1
        var i = audioStart
        while i + 4 <= end {
            if head[i] == 0xFF && (head[i + 1] & 0xE0) == 0xE0 {
                let versionBits = (Int(head[i + 1]) >> 3) & 3
                let layerBits = (Int(head[i + 1]) >> 1) & 3
                let bitrateIndex = (Int(head[i + 2]) >> 4) & 0x0F
                let rateIndex = (Int(head[i + 2]) >> 2) & 3
                if versionBits != 1 && layerBits != 0 && bitrateIndex != 0 && bitrateIndex != 15 && rateIndex != 3 {
                    frameAt = i
                    break
                }
            }
            i += 1
        }
        if frameAt < 0 || frameAt + 4 > end { return 0.0 }
        let versionBits = (Int(head[frameAt + 1]) >> 3) & 3
        let layerBits = (Int(head[frameAt + 1]) >> 1) & 3
        let version = versionBits == 3 ? 1 : (versionBits == 2 ? 2 : 0)
        let layer = 4 - layerBits
        let bitrateIndex = (Int(head[frameAt + 2]) >> 4) & 0x0F
        let rateIndex = (Int(head[frameAt + 2]) >> 2) & 3
        let sampleRate = sampleRateFromIndex(version, rateIndex)
        let bitrate = bitrateFromIndex(version, layer, bitrateIndex)
        let samplesPerFrame = layer == 1 ? 384 : ((layer == 3 && version != 1) ? 576 : 1152)

        var j = frameAt
        while j + 12 < end && j < frameAt + 220 {
            let xing = head[j] == 0x58 && head[j + 1] == 0x69 && head[j + 2] == 0x6E && head[j + 3] == 0x67
            let infoTag = head[j] == 0x49 && head[j + 1] == 0x6E && head[j + 2] == 0x66 && head[j + 3] == 0x6F
            if xing || infoTag {
                let flags = Utilities.u32be(head, j + 4)
                let pos = j + 8
                if (flags & 1) != 0 && pos + 4 <= end {
                    let frames = Int(Utilities.u32be(head, pos))
                    if sampleRate > 0 && frames > 0 {
                        return Double(frames) * Double(samplesPerFrame) / Double(sampleRate)
                    }
                }
                break
            }
            j += 1
        }
        if bitrate > 0 {
            return Double(audioEnd - audioStart) * 8.0 / (Double(bitrate) * 1000.0)
        }
        return 0.0
    }

    // MARK: - MP3 去标签临时副本（对应回退链中的“清理 ID3 标签临时副本”）

    /// 跳过 ID3v2 头，生成仅含 MPEG 音频帧的临时副本；失败返回 nil。
    static func makeCleanMp3(from sourceURL: URL, to destURL: URL) -> Bool {
        guard let data = try? Data(contentsOf: sourceURL) else { return false }
        let b = [UInt8](data)
        var start = 0
        if b.count >= 10 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33 {
            let tagSize = Utilities.syncsafe32(b, 6)
            start = 10 + tagSize + ((b[5] & 0x10) != 0 ? 10 : 0)
            if start > b.count { return false }
        }
        var end = b.count
        if end >= 128 && b[end - 128] == 0x54 && b[end - 127] == 0x41 && b[end - 126] == 0x47 {
            end -= 128
        }
        if end <= start + 1024 { return false }
        let out = Data(b[start..<end])
        return Utilities.writeFile(destURL, data: out)
    }
}
