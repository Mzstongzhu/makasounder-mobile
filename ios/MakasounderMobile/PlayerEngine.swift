import Foundation
import AVFoundation
import MediaPlayer
import UIKit

protocol PlayerEngineDelegate: AnyObject {
    func playerStateChanged()
    func playerTrackChanged()
    func playerLyricsChanged()
    func playerProgressChanged(position: Double, duration: Double)
    func playerError(_ message: String)
}

/// 播放引擎：对应 src/audio.cpp + app.cpp 的播放核心。
/// 回退链：AVPlayer → 清理 ID3 标签临时副本重试 → AVAudioPlayer（系统解码器，对应“优先系统解码器”理念）。
/// 在线曲目每次播放前重新获取独立临时文件（与参考实现一致）；列表排序/播放模式/最近历史算法与桌面版逐项一致。
final class PlayerEngine: NSObject, AVAudioPlayerDelegate {

    static let shared = PlayerEngine()

    weak var delegate: PlayerEngineDelegate?
    let online = OnlineService()
    let settings = Settings.shared

    private(set) var playlist: [Track] = []
    private(set) var currentIndex: Int = -1
    private(set) var isPlaying: Bool = false
    private(set) var isLoadingTrack: Bool = false
    private(set) var position: Double = 0.0
    private(set) var duration: Double = 0.0
    private(set) var artwork: UIImage? = nil
    private(set) var lyrics = LyricService()
    private(set) var currentMetadata: TrackMetadata? = nil
    private(set) var statusText: String = ""
    private(set) var playMode: Int = PlaybackLogic.PLAY_SEQUENTIAL
    private(set) var sortMode: Int = PlaybackLogic.SORT_CUSTOM
    private(set) var recentHistory: [Int] = []

    /// 列表为空时按下播放键的回调（对应弹窗询问目录，移动端由界面决定添加方式）。
    var onEmptyPlaylistPlay: (() -> Void)?

    private var avPlayer: AVPlayer?
    private var avItem: AVPlayerItem?
    private var statusObs: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var audioPlayer: AVAudioPlayer?
    private var progressTimer: Timer?
    private var loadGen: Int = 0
    private var currentFileURL: URL? = nil
    private var allowFallbackNow: Bool = false
    private var fallbackURL: URL? = nil
    private var lastOnlineTemp: URL? = nil
    private var activeStreamTrack: Track? = nil

    private override init() {
        super.init()
        playMode = settings.playMode
        sortMode = settings.sortMode
        online.setServer(settings.serverUrl)
        if !settings.serverToken.isEmpty {
            online.setToken(settings.serverToken)
            online.setUsername(settings.serverUser)
        }
        setupAudioSession()
        setupRemoteCommands()
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleRouteChange(_:)),
                                               name: AVAudioSession.routeChangeNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - 系统音频会话与远程控制

    private func setupAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            // 模拟器/特殊环境下可能失败，不阻断界面
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.resume() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.playNext() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.playPrev() }
            return .success
        }
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [:]
        if let t = currentTrack {
            info[MPMediaItemPropertyTitle] = t.displayTitle
            info[MPMediaItemPropertyArtist] = t.displayArtist
        }
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        if let img = artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let userInfo = note.userInfo,
              let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        if rawType == AVAudioSession.InterruptionType.began.rawValue {
            if isPlaying {
                pause()
            }
        } else if rawType == AVAudioSession.InterruptionType.ended.rawValue {
            var shouldResume = false
            if let rawOpts = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                shouldResume = AVAudioSession.InterruptionOptions(rawValue: rawOpts).contains(.shouldResume)
            }
            if shouldResume {
                try? AVAudioSession.sharedInstance().setActive(true)
                resume()
            }
        }
    }

    @objc private func handleRouteChange(_ note: Notification) {
        guard let userInfo = note.userInfo,
              let rawReason = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt else { return }
        if rawReason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            // 耳机拔出：暂停（与常见播放器及参考实现行为一致）
            if isPlaying { pause() }
        }
    }

    // MARK: - 列表管理

    var currentTrack: Track? {
        if let stream = activeStreamTrack { return stream }
        if currentIndex < 0 || currentIndex >= playlist.count { return nil }
        return playlist[currentIndex]
    }

    /// 用新列表整体替换播放列表。
    func setPlaylist(_ tracks: [Track], autoplay: Bool = true) {
        playlist = tracks
        recentHistory = []
        if playlist.isEmpty {
            stop()
            currentIndex = -1
            lyrics = LyricService()
            artwork = nil
            currentMetadata = nil
            position = 0
            duration = 0
            settings.savePlaylist(playlist)
            delegate?.playerTrackChanged()
            delegate?.playerStateChanged()
            delegate?.playerLyricsChanged()
            return
        }
        settings.savePlaylist(playlist)
        if autoplay {
            playIndex(0, manual: false)
        } else {
            currentIndex = 0
            delegate?.playerTrackChanged()
        }
    }

    /// 在线曲库：全部曲目装入列表并从指定曲目开始播放（对应点击曲库条目行为）。
    func loadOnlineLibrary(_ allTracks: [OnlineTrack], startAt: Int) {
        let tracks = allTracks.map { Track.fromOnline($0, serverUrl: online.server) }
        if tracks.isEmpty { return }
        playlist = tracks
        recentHistory = []
        settings.savePlaylist(playlist)
        let idx = (startAt >= 0 && startAt < playlist.count) ? startAt : 0
        playIndex(idx, manual: false)
    }

    /// 去重后追加曲目；列表为空且 autoplay 时自动开始播放。
    func addTracks(_ tracks: [Track], autoplayIfEmpty: Bool = true) {
        if tracks.isEmpty { return }
        var existing = Set<String>()
        for t in playlist { existing.insert(t.identity) }
        var added = 0
        for t in tracks {
            if existing.contains(t.identity) { continue }
            existing.insert(t.identity)
            playlist.append(t)
            added += 1
        }
        if added == 0 { return }
        settings.savePlaylist(playlist)
        if currentIndex < 0 {
            if autoplayIfEmpty {
                playIndex(0, manual: false)
            } else {
                delegate?.playerTrackChanged()
            }
        } else {
            delegate?.playerTrackChanged()
        }
    }

    func removeAllTracks() {
        stop()
        activeStreamTrack = nil
        playlist = []
        currentIndex = -1
        recentHistory = []
        lyrics = LyricService()
        artwork = nil
        currentMetadata = nil
        currentFileURL = nil
        position = 0
        duration = 0
        settings.savePlaylist(playlist)
        delegate?.playerTrackChanged()
        delegate?.playerLyricsChanged()
        delegate?.playerStateChanged()
    }

    // MARK: - 播放控制

    func playIndex(_ index: Int, manual: Bool = false) {
        guard index >= 0 && index < playlist.count else { return }
        activeStreamTrack = nil
        currentIndex = index
        PlaybackLogic.addRecentHistory(&recentHistory, index)
        loadGen += 1
        let gen = loadGen
        lyrics = LyricService()
        artwork = nil
        currentMetadata = nil
        position = 0
        duration = playlist[index].durationSec
        isLoadingTrack = true
        delegate?.playerTrackChanged()
        delegate?.playerLyricsChanged()
        delegate?.playerProgressChanged(position: 0, duration: duration)
        delegate?.playerStateChanged()

        let track = playlist[index]
        if track.isOnlineTrack {
            let obj = OnlineTrack(id: track.onlineTrackId, title: track.title, artist: track.artist,
                                  album: track.album, duration: "", downloadUrl: track.onlineUrl,
                                  streamUrl: "", ext: track.onlineExt, hasLyrics: true,
                                  hasArtwork: track.hasArtwork)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                do {
                    let file = try self.online.downloadTrack(obj, reuseCache: false)
                    DispatchQueue.main.async {
                        if gen != self.loadGen {
                            try? FileManager.default.removeItem(at: file)
                            return
                        }
                        if let old = self.lastOnlineTemp, old != file {
                            try? FileManager.default.removeItem(at: old)
                        }
                        self.lastOnlineTemp = file
                        if index < self.playlist.count && self.playlist[index].onlineTrackId == track.onlineTrackId {
                            self.playlist[index].path = file.lastPathComponent
                        }
                        self.prepareTrack(fileURL: file, trackIndex: index, gen: gen)
                    }
                } catch {
                    DispatchQueue.main.async {
                        if gen == self.loadGen {
                            self.isLoadingTrack = false
                            self.delegate?.playerError("在线曲目获取失败：" + error.localizedDescription)
                            self.delegate?.playerStateChanged()
                        }
                    }
                }
            }
        } else {
            let path = track.path
            var url: URL
            if path.hasPrefix("file://"), let u = URL(string: path) {
                url = u
            } else {
                url = URL(fileURLWithPath: path)
            }
            if !FileManager.default.fileExists(atPath: url.path) {
                isLoadingTrack = false
                delegate?.playerError("文件不存在：" + url.lastPathComponent)
                delegate?.playerStateChanged()
                return
            }
            prepareTrack(fileURL: url, trackIndex: index, gen: gen)
        }
    }

    private func prepareTrack(fileURL: URL, trackIndex: Int, gen: Int) {
        activeStreamTrack = nil
        currentFileURL = fileURL
        let trackSnapshot = (trackIndex >= 0 && trackIndex < playlist.count) ? playlist[trackIndex] : Track()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let meta = TagReader.read(fileURL)
            let ls = LyricService()
            ls.loadForTrack(audioURL: fileURL, titleTag: meta.title, embeddedText: meta.embeddedLyrics) { u, name in
                return self.findSidecarText(audioURL: u, name: name)
            }
            var artImage: UIImage? = nil
            if let data = meta.artworkData { artImage = UIImage(data: data) }
            DispatchQueue.main.async {
                if gen != self.loadGen { return }
                self.currentMetadata = meta
                self.lyrics.copy(from: ls)
                self.artwork = artImage
                if meta.durationSec > 0 { self.duration = meta.durationSec }
                if trackIndex >= 0 && trackIndex < self.playlist.count {
                    var t = self.playlist[trackIndex]
                    if !meta.title.isEmpty { t.title = meta.title }
                    if !meta.artist.isEmpty { t.artist = meta.artist }
                    if !meta.album.isEmpty { t.album = meta.album }
                    if !meta.year.isEmpty { t.year = meta.year }
                    if !meta.genre.isEmpty { t.genre = meta.genre }
                    if !meta.codec.isEmpty { t.codec = meta.codec }
                    if meta.durationSec > 0 { t.durationSec = meta.durationSec }
                    if artImage != nil { t.hasArtwork = true }
                    self.playlist[trackIndex] = t
                    self.settings.savePlaylist(self.playlist)
                }
                self.delegate?.playerTrackChanged()
                self.delegate?.playerLyricsChanged()
                if trackSnapshot.isOnlineTrack {
                    let onlineId = trackSnapshot.onlineTrackId
                    let needArt = trackSnapshot.hasArtwork
                    DispatchQueue.global(qos: .utility).async { [weak self] in
                        guard let self = self else { return }
                        let lrc = self.online.lyricContent(trackId: onlineId, versionId: "")
                        var onlineArt: UIImage? = nil
                        if needArt {
                            let ot = OnlineTrack(id: onlineId, title: trackSnapshot.title, artist: "",
                                                 album: "", duration: "", downloadUrl: "",
                                                 streamUrl: "", ext: "", hasLyrics: false, hasArtwork: true)
                            if let artUrl = self.online.downloadArtwork(ot),
                               let data = try? Data(contentsOf: artUrl) {
                                onlineArt = UIImage(data: data)
                            }
                        }
                        DispatchQueue.main.async {
                            if gen != self.loadGen { return }
                            if !lrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                self.lyrics.loadTextForOnline(lrc)
                                self.delegate?.playerLyricsChanged()
                            }
                            if self.artwork == nil, let oa = onlineArt {
                                self.artwork = oa
                                self.delegate?.playerTrackChanged()
                            }
                        }
                    }
                }
                self.startAudioPlayback(fileURL: fileURL, gen: gen, allowCleanRetry: true)
            }
        }
    }

    private func startAudioPlayback(fileURL: URL, gen: Int, allowCleanRetry: Bool) {
        stopPlayersOnly()
        fallbackURL = fileURL
        allowFallbackNow = allowCleanRetry
        let item = AVPlayerItem(url: fileURL)
        let player = AVPlayer(playerItem: item)
        player.volume = Float(settings.volumePercent) / 100.0
        avPlayer = player
        avItem = item
        statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            if it.status == .failed {
                DispatchQueue.main.async {
                    guard let self = self, gen == self.loadGen else { return }
                    self.handlePlaybackFailure(error: it.error, gen: gen)
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.AVPlayerItemDidPlayToEndTime,
            object: item, queue: .main) { [weak self] _ in
            guard let self = self, gen == self.loadGen else { return }
            self.onTrackCompleted()
        }
        player.play()
        isPlaying = true
        isLoadingTrack = false
        startProgressTimer()
        delegate?.playerStateChanged()
        updateNowPlaying()
    }

    /// 播放失败回退：清理 ID3 标签的临时副本重试一次 → AVAudioPlayer。
    private func handlePlaybackFailure(error: Error?, gen: Int) {
        stopPlayersOnly()
        guard let url = fallbackURL else {
            isPlaying = false
            isLoadingTrack = false
            delegate?.playerError("无法播放：" + (error?.localizedDescription ?? "未知错误"))
            delegate?.playerStateChanged()
            return
        }
        if allowFallbackNow {
            allowFallbackNow = false
            let clean = Utilities.cachesDir().appendingPathComponent("mks_clean_" + UUID().uuidString + ".mp3")
            if TagReader.makeCleanMp3(from: url, to: clean) {
                startAudioPlayback(fileURL: clean, gen: gen, allowCleanRetry: false)
                return
            }
        }
        // 本地文件才可用 AVAudioPlayer；在线临时文件也已是本地文件
        if let ap = try? AVAudioPlayer(contentsOf: url) {
            stopPlayersOnly()
            audioPlayer = ap
            ap.delegate = self
            ap.volume = Float(settings.volumePercent) / 100.0
            ap.prepareToPlay()
            if ap.play() {
                isPlaying = true
                isLoadingTrack = false
                startProgressTimer()
                delegate?.playerStateChanged()
                updateNowPlaying()
                return
            }
        }
        isPlaying = false
        isLoadingTrack = false
        if activeStreamTrack != nil {
            activeStreamTrack = nil
            delegate?.playerTrackChanged()
        }
        delegate?.playerError("无法播放：" + (error?.localizedDescription ?? "未知错误"))
        delegate?.playerStateChanged()
    }

    func togglePlayPause() {
        if currentTrack == nil {
            if !playlist.isEmpty {
                playIndex(0, manual: false)
            } else {
                onEmptyPlaylistPlay?()
            }
            return
        }
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        avPlayer?.pause()
        audioPlayer?.pause()
        isPlaying = false
        delegate?.playerStateChanged()
        updateNowPlaying()
    }

    func resume() {
        if avPlayer != nil {
            avPlayer?.play()
        } else if let ap = audioPlayer {
            ap.play()
        } else {
            // 播放器已被释放：重新载入当前曲目
            if activeStreamTrack != nil { return }
            if currentIndex >= 0 && currentIndex < playlist.count {
                playIndex(currentIndex, manual: false)
            }
            return
        }
        isPlaying = true
        delegate?.playerStateChanged()
        updateNowPlaying()
    }

    func stop() {
        loadGen += 1
        activeStreamTrack = nil
        stopPlayersOnly()
        isPlaying = false
        isLoadingTrack = false
        progressTimer?.invalidate()
        progressTimer = nil
        updateNowPlaying()
    }

    private func stopPlayersOnly() {
        progressTimer?.invalidate()
        progressTimer = nil
        if let obs = statusObs {
            obs.invalidate()
            statusObs = nil
        }
        if let eo = endObserver {
            NotificationCenter.default.removeObserver(eo)
            endObserver = nil
        }
        if let ap = audioPlayer {
            ap.stop()
            ap.delegate = nil
            audioPlayer = nil
        }
        avPlayer?.pause()
        avPlayer = nil
        avItem = nil
    }

    /// 流式播放在线曲目（不下载整首文件，直接由 AVPlayer 请求 /api/stream/{id}）。
    func playStream(_ ot: OnlineTrack) {
        if ot.streamUrl.isEmpty {
            delegate?.playerError("该曲目没有流式播放地址")
            return
        }
        var base = online.server
        while base.hasSuffix("/") { base.removeLast() }
        var urlStr = ot.streamUrl
        if !urlStr.hasPrefix("http://") && !urlStr.hasPrefix("https://") {
            urlStr = base + (urlStr.hasPrefix("/") ? urlStr : "/" + urlStr)
        }
        guard let url = URL(string: urlStr) else {
            delegate?.playerError("流式地址无效")
            return
        }
        activeStreamTrack = Track.fromOnline(ot, serverUrl: online.server)
        loadGen += 1
        let gen = loadGen
        lyrics = LyricService()
        artwork = nil
        currentMetadata = nil
        position = 0
        duration = 0
        isLoadingTrack = true
        delegate?.playerTrackChanged()
        delegate?.playerLyricsChanged()
        delegate?.playerProgressChanged(position: 0, duration: 0)
        delegate?.playerStateChanged()

        let onlineId = ot.id
        let needArt = ot.hasArtwork
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let lrc = self.online.lyricContent(trackId: onlineId, versionId: "")
            var art: UIImage? = nil
            if needArt, let artUrl = self.online.downloadArtwork(ot), let data = try? Data(contentsOf: artUrl) {
                art = UIImage(data: data)
            }
            DispatchQueue.main.async {
                if gen != self.loadGen { return }
                if !lrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.lyrics.loadTextForOnline(lrc)
                    self.delegate?.playerLyricsChanged()
                }
                if let a = art, self.artwork == nil {
                    self.artwork = a
                    self.delegate?.playerTrackChanged()
                }
            }
        }
        startAudioPlayback(fileURL: url, gen: gen, allowCleanRetry: false)
    }

    func playNext() {
        if playlist.isEmpty { activeStreamTrack = nil; stop(); return }
        if currentIndex < 0 {
            playIndex(0, manual: false)
            return
        }
        let next = PlaybackLogic.manualNextIndex(currentIndex, playlist.count)
        if next >= 0 { playIndex(next, manual: true) }
    }

    func playPrev() {
        if playlist.isEmpty { activeStreamTrack = nil; stop(); return }
        if currentIndex < 0 {
            playIndex(0, manual: false)
            return
        }
        let prev = PlaybackLogic.manualPrevIndex(currentIndex, playlist.count)
        if prev >= 0 { playIndex(prev, manual: true) }
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = max(0.0, min(seconds, upper))
        position = target
        if let p = avPlayer {
            p.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                   toleranceBefore: .zero, toleranceAfter: .zero)
        } else if let ap = audioPlayer {
            ap.currentTime = target
        }
        delegate?.playerProgressChanged(position: position, duration: duration)
    }

    func setVolumePercent(_ percent: Int) {
        let p = min(100, max(0, percent))
        settings.volumePercent = p
        let v = Float(p) / 100.0
        avPlayer?.volume = v
        audioPlayer?.volume = v
    }

    // MARK: - 进度与自动切歌

    private func startProgressTimer() {
        progressTimer?.invalidate()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func tick() {
        var pos = 0.0
        var dur = duration
        if let p = avPlayer {
            if let item = p.currentItem {
                let t = CMTimeGetSeconds(item.currentTime())
                if !t.isNaN && t.isFinite { pos = t }
                let d = item.duration.seconds
                if !d.isNaN && d.isFinite && d > 0 { dur = d }
            }
        } else if let ap = audioPlayer {
            pos = ap.currentTime
            if ap.duration > 0 { dur = ap.duration }
        } else {
            return
        }
        if dur > 0 { duration = dur }
        if pos < 0 { pos = 0 }
        if dur > 0 && pos > dur { pos = dur }
        position = pos
        delegate?.playerProgressChanged(position: position, duration: duration)
    }

    private func onTrackCompleted() {
        isPlaying = false
        if activeStreamTrack != nil {
            activeStreamTrack = nil
            stopPlayersOnly()
            delegate?.playerTrackChanged()
            delegate?.playerStateChanged()
            return
        }
        let count = playlist.count
        if count <= 0 { return }
        let next = PlaybackLogic.pickNextIndex(playMode: playMode, currentIndex: currentIndex,
                                               count: count, recentHistory: recentHistory,
                                               seed: PlaybackLogic.runtimeSeed(currentIndex, plusOne: false),
                                               manual: false)
        if next >= 0 {
            playIndex(next, manual: false)
        } else {
            delegate?.playerStateChanged()
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.audioPlayer === player else { return }
            if flag { self.onTrackCompleted() }
        }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.audioPlayer === player else { return }
            self.isPlaying = false
            self.delegate?.playerError("无法播放：" + (error?.localizedDescription ?? "解码失败"))
            self.delegate?.playerStateChanged()
        }
    }

    // MARK: - 播放模式与排序

    func cyclePlayMode() {
        playMode = (playMode + 1) % 4
        settings.playMode = playMode
        statusText = "播放模式：" + PlaybackLogic.playModeName(playMode)
        delegate?.playerStateChanged()
    }

    func setPlayMode(_ mode: Int) {
        playMode = min(3, max(0, mode))
        settings.playMode = playMode
        delegate?.playerStateChanged()
    }

    func cycleSortMode() {
        setSortMode((sortMode + 1) % 3)
    }

    func setSortMode(_ mode: Int) {
        sortMode = min(2, max(0, mode))
        settings.sortMode = sortMode
        if !playlist.isEmpty && (sortMode == PlaybackLogic.SORT_RANDOM || sortMode == PlaybackLogic.SORT_LEXICO) {
            let playingId: String? = currentTrack?.identity
            PlaybackLogic.applySort(&playlist, sortMode: sortMode,
                                    seed: PlaybackLogic.runtimeSeed(currentIndex, plusOne: true))
            recentHistory = []
            if let pid = playingId, let idx = playlist.firstIndex(where: { $0.identity == pid }) {
                currentIndex = idx
            }
            settings.savePlaylist(playlist)
            delegate?.playerTrackChanged()
        }
        statusText = "排序：" + PlaybackLogic.sortModeName(sortMode)
        delegate?.playerStateChanged()
    }

    // MARK: - 歌词

    /// 在音频同目录（大小写不敏感）及应用歌词目录寻找 .lrc。
    func findSidecarText(audioURL: URL, name: String) -> String? {
        let target = (name + ".lrc").lowercased()
        let dir = audioURL.deletingLastPathComponent()
        if let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for item in items {
                if item.lowercased() == target {
                    let u = dir.appendingPathComponent(item)
                    if let d = try? Data(contentsOf: u) {
                        return Utilities.decodeTextBytes(d)
                    }
                }
            }
        }
        let appFile = Utilities.lyricsDir().appendingPathComponent(name + ".lrc")
        if let d = try? Data(contentsOf: appFile) {
            return Utilities.decodeTextBytes(d)
        }
        if let items = try? FileManager.default.contentsOfDirectory(atPath: Utilities.lyricsDir().path) {
            for item in items {
                if item.lowercased() == target {
                    if let d = try? Data(contentsOf: Utilities.lyricsDir().appendingPathComponent(item)) {
                        return Utilities.decodeTextBytes(d)
                    }
                }
            }
        }
        return nil
    }

    func reloadLyricsForCurrent() {
        guard let t = currentTrack else { return }
        if t.isOnlineTrack {
            let tid = t.onlineTrackId
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self = self else { return }
                let lrc = self.online.lyricContent(trackId: tid, versionId: "")
                DispatchQueue.main.async {
                    self.lyrics.clear()
                    let trimmed = lrc.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        self.lyrics.loadTextForOnline(lrc)
                    }
                    self.delegate?.playerLyricsChanged()
                }
            }
            return
        }
        guard let url = currentFileURL else { return }
        let meta = currentMetadata ?? TagReader.read(url)
        let ls = LyricService()
        ls.loadForTrack(audioURL: url, titleTag: meta.title, embeddedText: meta.embeddedLyrics) { [weak self] u, name in
            return self?.findSidecarText(audioURL: u, name: name)
        }
        lyrics.clear()
        if ls.hasAny {
            lyrics.copy(from: ls)
        }
        delegate?.playerLyricsChanged()
    }

    /// 歌词制作器保存：优先写音频同目录同名 .lrc；受限时写应用 Lyrics 目录（始终同时写应用目录以便重启后仍可找到）。
    @discardableResult
    func saveLrc(_ content: String) -> URL? {
        guard let data = content.data(using: .utf8) else { return nil }
        var written: URL? = nil
        if let t = currentTrack, !t.isOnlineTrack, !t.path.isEmpty {
            let audioURL: URL
            if t.path.hasPrefix("file://"), let u = URL(string: t.path) { audioURL = u }
            else { audioURL = URL(fileURLWithPath: t.path) }
            let dir = audioURL.deletingLastPathComponent()
            let sibling = dir.appendingPathComponent(Utilities.stemOf(audioURL.lastPathComponent) + ".lrc")
            if Utilities.writeFile(sibling, data: data) { written = sibling }
        }
        var baseName = "lyrics"
        if let t = currentTrack {
            baseName = Utilities.stemOf(t.isOnlineTrack ? t.displayTitle : Utilities.fileNameOf(t.path))
        }
        let appFile = Utilities.lyricsDir().appendingPathComponent(baseName + ".lrc")
        if Utilities.writeFile(appFile, data: data) && written == nil {
            written = appFile
        }
        return written
    }

    /// 应用指定歌词文本（如在线歌词版本对话框选择“使用此版本”）。
    func applyLyricsText(_ text: String, sourceName: String) {
        lyrics.clear()
        if lyrics.loadTextForOnline(text) {
            lyrics.setSource(sourceName)
        }
        delegate?.playerLyricsChanged()
    }

    // MARK: - 在线账号配置

    func updateServerUrl(_ url: String) {
        let trimmed = Utilities.trim(url)
        settings.serverUrl = trimmed
        online.setServer(trimmed)
        settings.serverToken = ""
        settings.serverUser = ""
    }

    /// 确保在线客户端指向输入框中的地址；仅当地址变化时重置 token。
    func ensureServer(_ url: String) {
        let trimmed = Utilities.trim(url)
        if trimmed != settings.serverUrl {
            updateServerUrl(trimmed)
        }
    }

    func performLogin(user: String, password: String, completion: @escaping (Result<String, Error>) -> Void) {
        let u = Utilities.trim(user)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let auth = try self.online.login(u, password)
                self.settings.serverToken = auth.token
                self.settings.serverUser = auth.username
                DispatchQueue.main.async { completion(.success(auth.username)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func performRegister(user: String, password: String, completion: @escaping (Result<String, Error>) -> Void) {
        let u = Utilities.trim(user)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let auth = try self.online.register(u, password)
                self.settings.serverToken = auth.token
                self.settings.serverUser = auth.username
                DispatchQueue.main.async { completion(.success(auth.username)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func testConnection(completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                try self.online.testConnection()
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func logout() {
        online.clearToken()
        settings.serverToken = ""
        settings.serverUser = ""
    }

    func setStatus(_ text: String) {
        statusText = text
        delegate?.playerStateChanged()
    }

    func clearStatus() {
        statusText = ""
    }

    /// 恢复上次保存的播放列表（不自动播放，仅设置当前条目）。
    func restorePlaylist(_ tracks: [Track]) {
        playlist = tracks
        recentHistory = []
        activeStreamTrack = nil
        currentIndex = tracks.isEmpty ? -1 : 0
        if let t = tracks.first {
            duration = t.durationSec
            artwork = nil
        }
        delegate?.playerTrackChanged()
        delegate?.playerStateChanged()
    }
}
