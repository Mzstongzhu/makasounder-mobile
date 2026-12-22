import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 在线服务客户端，参照实现 server/server.py 协议与 Android 版 core/OnlineService.java。
/// 仅使用系统 URLSession，不依赖第三方库。
/// 协议：GET /api/ping、POST /api/login、POST /api/register、GET /api/search?q=、
/// GET /api/download/{id}、GET /api/stream/{id}、GET /api/lyrics/{id}[/versions|/v/{vid}]、
/// GET /api/artwork/{id}、POST /api/lyrics/upload、POST /api/lyrics/like、
/// POST /api/upload（X-Filename 头）。
///
/// 注意：所有网络方法均为同步阻塞调用，必须在后台线程调用（内部用信号量桥接 URLSession）。
final class OnlineService {

    struct Auth {
        var token: String
        var username: String
    }

    private let session: URLSession
    private let timeout: TimeInterval = 15.0

    private(set) var server: String = ""
    private(set) var token: String = ""
    private(set) var username: String = ""

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = 120
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        session = URLSession(configuration: cfg)
    }

    func setServer(_ baseUrl: String) {
        server = Utilities.trim(baseUrl)
        token = ""
        username = ""
    }

    func setToken(_ t: String) { token = t }
    func setUsername(_ u: String) { username = u }
    var isLoggedIn: Bool { return !token.isEmpty }
    var isConfigured: Bool { return !server.isEmpty }
    func clearToken() { token = ""; username = "" }

    private func absoluteUrl(_ path: String) -> String {
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return path }
        var base = server
        while base.hasSuffix("/") { base.removeLast() }
        var p = path
        if !p.hasPrefix("/") { p = "/" + p }
        return base + p
    }

    // MARK: - 基础请求

    private func makeRequest(_ path: String, method: String) throws -> URLRequest {
        if server.isEmpty && !path.hasPrefix("http") {
            throw OnlineError("未配置服务器地址")
        }
        guard let url = URL(string: absoluteUrl(path)) else {
            throw OnlineError("服务器地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("MAKASOUNDER-Mobile/1.0", forHTTPHeaderField: "User-Agent")
        if !token.isEmpty {
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        return req
    }

    /// 同步执行请求，返回 (HTTP 状态码, 响应体)。
    private func send(_ request: URLRequest) throws -> (Int, Data) {
        let sem = DispatchSemaphore(value: 0)
        var status = 0
        var body = Data()
        var failure: Error?
        let task = session.dataTask(with: request) { data, response, error in
            if let http = response as? HTTPURLResponse { status = http.statusCode }
            body = data ?? Data()
            failure = error
            sem.signal()
        }
        task.resume()
        sem.wait()
        if let e = failure { throw OnlineError(e.localizedDescription) }
        return (status, body)
    }

    private func errorMessage(status: Int, body: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            let msg = Models.str(obj["error"])
            if !msg.isEmpty { return msg }
        }
        return "HTTP \(status)"
    }

    @discardableResult
    private func request(_ path: String, method: String, bodyData: Data? = nil,
                         contentType: String? = nil, extraHeader: String? = nil,
                         extraValue: String? = nil) throws -> Data {
        var req = try makeRequest(path, method: method)
        if let data = bodyData {
            req.httpBody = data
            if let ct = contentType { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        }
        if let h = extraHeader, let v = extraValue {
            req.setValue(v, forHTTPHeaderField: h)
        }
        let (status, data) = try send(req)
        if status < 200 || status >= 300 {
            throw OnlineError(errorMessage(status: status, body: data))
        }
        return data
    }

    @discardableResult
    private func postJson(_ path: String, _ payload: [String: Any]) throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: payload, options: [])
        return try request(path, method: "POST", bodyData: data,
                           contentType: "application/json; charset=utf-8")
    }

    private func parseJsonObject(_ data: Data) -> [String: Any] {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
        return [:]
    }

    private func parseJsonArray(_ data: Data) -> [[String: Any]] {
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] { return arr }
        return []
    }

    // MARK: - 账号与连接

    func testConnection() throws {
        try request("/api/ping", method: "GET")
    }

    func login(_ user: String, _ password: String) throws -> Auth {
        let data = try postJson("/api/login", ["username": user, "password": password])
        let json = parseJsonObject(data)
        let authToken = Models.str(json["token"])
        var name = Models.str(json["username"])
        if authToken.isEmpty { throw OnlineError("服务器未返回 token") }
        if name.isEmpty { name = user }
        token = authToken
        username = name
        return Auth(token: authToken, username: name)
    }

    func register(_ user: String, _ password: String) throws -> Auth {
        try postJson("/api/register", ["username": user, "password": password])
        return try login(user, password)
    }

    // MARK: - 曲库 / 搜索

    func search(_ query: String) throws -> [OnlineTrack] {
        if query.isEmpty { return [] }
        let data = try request("/api/search?q=" + Utilities.urlEncode(query), method: "GET")
        return parseTracks(data)
    }

    func library() throws -> [OnlineTrack] {
        let data = try request("/api/search?q=", method: "GET")
        return parseTracks(data)
    }

    private func parseTracks(_ data: Data) -> [OnlineTrack] {
        var out: [OnlineTrack] = []
        for item in parseJsonArray(data) {
            if let t = OnlineTrack.from(json: item) { out.append(t) }
        }
        return out
    }

    // MARK: - 下载

    private func sanitizeFileName(_ name: String) -> String {
        var out = ""
        for ch in name {
            if ch == "\\" || ch == "/" || ch == ":" || ch == "*" || ch == "?" || ch == "\""
                || ch == "<" || ch == ">" || ch == "|" {
                out.append("_")
            } else {
                out.append(ch)
            }
        }
        if out.count > 80 { out = String(out.prefix(80)) }
        return out
    }

    private func normalizedExt(_ ext: String) -> String {
        var e = ext.lowercased()
        if e.isEmpty { e = ".mp3" }
        if !e.hasPrefix(".") { e = "." + e }
        return e
    }

    /// 下载曲目到缓存目录。reuseCache=true（下载并加入列表）复用已有缓存；
    /// reuseCache=false（播放时）每次写入独立临时文件，避免听到上一首旧缓存。
    func downloadTrack(_ track: OnlineTrack, reuseCache: Bool) throws -> URL {
        if track.downloadUrl.isEmpty { throw OnlineError("该曲目没有可下载的地址") }
        let cacheDir = Utilities.onlineCacheDir()
        let baseName = sanitizeFileName(track.title.isEmpty ? track.id : track.title)
        let ext = normalizedExt(track.ext)
        var save = cacheDir.appendingPathComponent(baseName + "_" + track.id + ext)
        if reuseCache {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: save.path),
               let size = attrs[.size] as? NSNumber, size.int64Value > 0 {
                return save
            }
        } else {
            let stamp = String(Int(Date().timeIntervalSince1970 * 1000), radix: 16)
            save = cacheDir.appendingPathComponent(baseName + "_" + track.id + "_p1_" + stamp + ext)
        }
        let (status, data) = try send(try makeRequest(track.downloadUrl, method: "GET"))
        if status < 200 || status >= 300 { throw OnlineError("HTTP \(status)") }
        let tmp = cacheDir.appendingPathComponent("mks_dl_" + UUID().uuidString + ".tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: save.path) {
                try? FileManager.default.removeItem(at: save)
            }
            try FileManager.default.moveItem(at: tmp, to: save)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw OnlineError("无法写入缓存")
        }
        return save
    }

    func downloadLyrics(_ track: OnlineTrack) -> String {
        if !track.hasLyrics { return "" }
        return lyricContent(trackId: track.id, versionId: "")
    }

    /// 读取歌词内容；失败返回空字符串（与参考实现 lyricContent 一致，不抛错）。
    func lyricContent(trackId: String, versionId: String) -> String {
        let path = versionId.isEmpty
            ? "/api/lyrics/" + trackId
            : "/api/lyrics/" + trackId + "/v/" + versionId
        guard let req = try? makeRequest(path, method: "GET") else { return "" }
        guard let (status, data) = try? send(req) else { return "" }
        if status < 200 || status >= 300 { return "" }
        return String(data: data, encoding: .utf8) ?? Utilities.decodeTextBytes(data)
    }

    func lyricVersions(trackId: String) throws -> [LyricVersion] {
        let data = try request("/api/lyrics/" + trackId + "/versions", method: "GET")
        var out: [LyricVersion] = []
        for item in parseJsonArray(data) {
            out.append(LyricVersion.from(json: item))
        }
        return out
    }

    func uploadLyrics(trackId: String, content: String) throws {
        try postJson("/api/lyrics/upload", ["track": trackId, "content": content])
    }

    func likeLyrics(trackId: String, versionId: String) throws -> Int {
        let data = try postJson("/api/lyrics/like", ["track": trackId, "version": versionId])
        return Int(Models.num(parseJsonObject(data)["likes"]))
    }

    func uploadTrack(_ fileURL: URL) throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw OnlineError("无法读取文件")
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        if size > 512 * 1024 * 1024 { throw OnlineError("文件超过 512 MB") }
        let data = try Data(contentsOf: fileURL)
        try request("/api/upload", method: "POST", bodyData: data,
                    contentType: "application/octet-stream",
                    extraHeader: "X-Filename", extraValue: fileURL.lastPathComponent)
    }

    /// 下载封面到缓存目录，返回文件；失败返回 nil。
    func downloadArtwork(_ track: OnlineTrack) -> URL? {
        if !track.hasArtwork { return nil }
        let save = Utilities.artworkCacheDir().appendingPathComponent(track.id + ".jpg")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: save.path),
           let size = attrs[.size] as? NSNumber, size.int64Value > 0 {
            return save
        }
        do {
            let data = try request("/api/artwork/" + track.id, method: "GET")
            if Utilities.writeFile(save, data: data) { return save }
        } catch {
            // 忽略封面失败
        }
        return nil
    }
}
