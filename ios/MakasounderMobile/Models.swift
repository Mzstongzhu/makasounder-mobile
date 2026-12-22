import Foundation

/// 播放列表条目，对应 App::Track / Android 版 core/Track.java。
struct Track: Codable {
    var path: String = ""
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var year: String = ""
    var genre: String = ""
    var codec: String = ""
    var durationSec: Double = 0.0
    var hasArtwork: Bool = false
    var isOnline: Bool = false
    var onlineTrackId: String = ""
    var onlineUrl: String = ""
    var onlineExt: String = ""

    var displayTitle: String {
        return title.isEmpty ? Utilities.stemOf(Utilities.fileNameOf(path)) : title
    }

    var displayArtist: String {
        return artist
    }

    var isOnlineTrack: Bool {
        return isOnline || !onlineTrackId.isEmpty
    }

    /// 用于在排序后重新定位当前播放条目（对应 Java 版按对象引用查找）。
    var identity: String {
        if isOnlineTrack { return "online:" + onlineTrackId + ":" + title }
        return "local:" + path
    }

    static func fromLocalFile(_ path: String) -> Track {
        var t = Track()
        t.path = path
        t.title = Utilities.stemOf(Utilities.fileNameOf(path))
        return t
    }

    static func fromOnline(_ ot: OnlineTrack, serverUrl: String) -> Track {
        var t = Track()
        t.isOnline = true
        t.onlineTrackId = ot.id
        var base = serverUrl
        while base.hasSuffix("/") { base.removeLast() }
        var dl = ot.downloadUrl
        if !dl.isEmpty && !dl.hasPrefix("http://") && !dl.hasPrefix("https://") {
            dl = base + dl
        }
        t.onlineUrl = dl
        t.onlineExt = ot.ext
        t.title = ot.title
        t.artist = ot.artist
        t.album = ot.album
        t.hasArtwork = ot.hasArtwork
        return t
    }
}

/// 服务器曲目信息，对应 OnlineTrack。
struct OnlineTrack {
    var id: String = ""
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var duration: String = ""
    var downloadUrl: String = ""
    var streamUrl: String = ""
    var ext: String = ""
    var hasLyrics: Bool = false
    var hasArtwork: Bool = false

    var displayLine: String {
        var s = title
        if !artist.isEmpty { s += "  ·  " + artist }
        if !album.isEmpty { s += "  ·  " + album }
        if !duration.isEmpty { s += "  (" + duration + ")" }
        return s
    }

    static func from(json: [String: Any]) -> OnlineTrack? {
        var t = OnlineTrack()
        t.id = Models.str(json["id"])
        if t.id.isEmpty { return nil }
        t.title = Models.str(json["title"])
        t.artist = Models.str(json["artist"])
        t.album = Models.str(json["album"])
        t.duration = Models.str(json["duration"])
        t.downloadUrl = Models.str(json["download"])
        t.streamUrl = Models.str(json["stream"])
        t.ext = Models.str(json["ext"])
        t.hasLyrics = Models.num(json["lyrics"]) != 0
        t.hasArtwork = Models.num(json["artwork"]) != 0
        return t
    }
}

/// 歌词版本，对应 lyric_version.h / core/LyricVersion.java。
struct LyricVersion {
    var id: String = ""
    var track: String = ""
    var author: String = ""
    var likes: Int = 0
    var created: Int64 = 0

    var displayLine: String {
        let who = author.isEmpty ? "匿名" : author
        return "👍 \(likes) · \(who) · \(LyricVersion.formatDate(created))"
    }

    static func formatDate(_ epochSeconds: Int64) -> String {
        if epochSeconds <= 0 { return "未知时间" }
        let date = Date(timeIntervalSince1970: TimeInterval(epochSeconds))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    static func from(json: [String: Any]) -> LyricVersion {
        var v = LyricVersion()
        v.id = Models.str(json["id"])
        v.track = Models.str(json["track"])
        v.author = Models.str(json["author"])
        v.likes = Int(Models.num(json["likes"]))
        v.created = Int64(Models.num(json["created"]))
        return v
    }
}

/// JSON 字典取值辅助：兼容服务端数字/字符串混用（对应 JsonValue 的宽松解析）。
enum Models {
    static func str(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    static func num(_ any: Any?) -> Double {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) ?? 0 }
        return 0
    }
}

/// 网络 / 业务错误，localizedDescription 直接展示给用户。
struct OnlineError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { return message }
}
