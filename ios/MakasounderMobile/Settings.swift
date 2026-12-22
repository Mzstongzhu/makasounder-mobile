import Foundation

/// 设置持久化：UserDefaults，键名与参考实现 settings.ini / Android 版一致。
/// 播放列表保存为 Documents/playlist.json。
final class Settings {
    static let shared = Settings()

    private let defaults = UserDefaults.standard

    private func intValue(_ key: String, _ def: Int) -> Int {
        if defaults.object(forKey: key) == nil { return def }
        return defaults.integer(forKey: key)
    }

    private func boolValue(_ key: String, _ def: Bool) -> Bool {
        if defaults.object(forKey: key) == nil { return def }
        return defaults.bool(forKey: key)
    }

    private func doubleValue(_ key: String, _ def: Double) -> Double {
        if defaults.object(forKey: key) == nil { return def }
        return defaults.double(forKey: key)
    }

    var volumePercent: Int {
        get { return min(100, max(0, intValue("volume", 80))) }
        set {
            defaults.set(min(100, max(0, newValue)), forKey: "volume")
        }
    }

    var snapEnabled: Bool {
        get { return boolValue("snap", true) }
        set { defaults.set(newValue, forKey: "snap") }
    }

    var peekOnHover: Bool {
        get { return boolValue("peek", true) }
        set { defaults.set(newValue, forKey: "peek") }
    }

    var doubleClickFloat: Bool {
        get { return boolValue("double_click_float", false) }
        set { defaults.set(newValue, forKey: "double_click_float") }
    }

    var hasFloatPos: Bool {
        get { return boolValue("has_float_pos", false) }
        set { defaults.set(newValue, forKey: "has_float_pos") }
    }

    var floatX: Double {
        get { return doubleValue("float_x", 16) }
        set { defaults.set(newValue, forKey: "float_x") }
    }

    var floatY: Double {
        get { return doubleValue("float_y", 120) }
        set { defaults.set(newValue, forKey: "float_y") }
    }

    var floatCompact: Bool {
        get { return boolValue("float_compact", true) }
        set { defaults.set(newValue, forKey: "float_compact") }
    }

    var lastDir: String {
        get { return defaults.string(forKey: "last_dir") ?? "" }
        set { defaults.set(newValue, forKey: "last_dir") }
    }

    var serverUrl: String {
        get { return defaults.string(forKey: "server_url") ?? "" }
        set { defaults.set(newValue, forKey: "server_url") }
    }

    var serverToken: String {
        get { return defaults.string(forKey: "server_token") ?? "" }
        set { defaults.set(newValue, forKey: "server_token") }
    }

    var serverUser: String {
        get { return defaults.string(forKey: "server_user") ?? "" }
        set { defaults.set(newValue, forKey: "server_user") }
    }

    var playMode: Int {
        get { return min(3, max(0, intValue("play_mode", PlaybackLogic.PLAY_SEQUENTIAL))) }
        set { defaults.set(min(3, max(0, newValue)), forKey: "play_mode") }
    }

    var sortMode: Int {
        get { return min(2, max(0, intValue("sort_mode", PlaybackLogic.SORT_CUSTOM))) }
        set { defaults.set(min(2, max(0, newValue)), forKey: "sort_mode") }
    }

    // MARK: - 播放列表持久化

    private var playlistUrl: URL {
        return Utilities.documentsDir().appendingPathComponent("playlist.json")
    }

    func savePlaylist(_ tracks: [Track]) {
        do {
            let data = try JSONEncoder().encode(tracks)
            try data.write(to: playlistUrl, options: .atomic)
        } catch {
            // 静默失败：列表持久化失败不影响播放
        }
    }

    func loadPlaylist() -> [Track] {
        guard let data = try? Data(contentsOf: playlistUrl) else { return [] }
        guard let tracks = try? JSONDecoder().decode([Track].self, from: data) else { return [] }
        return tracks
    }
}
