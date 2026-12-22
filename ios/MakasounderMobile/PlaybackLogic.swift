import Foundation

/// 播放模式与列表排序，参照通用播放逻辑实现 src/app.cpp（与 Android 版 core/PlaybackLogic.java 完全一致）。
///   播放模式 0 顺序 1 单曲循环 2 随机 3 伪随机（iPod 风格智能洗牌，避开最近播放）
///   排序模式 0 自定义 1 字典序（标题、艺术家） 2 随机
/// 手动上一首/下一首永远按当前列表顺序走，不受播放模式影响。
enum PlaybackLogic {
    static let PLAY_SEQUENTIAL = 0
    static let PLAY_REPEAT_ONE = 1
    static let PLAY_SHUFFLE = 2
    static let PLAY_PSEUDO_RANDOM = 3

    static let SORT_CUSTOM = 0
    static let SORT_LEXICO = 1
    static let SORT_RANDOM = 2

    static let RECENT_HISTORY_LIMIT = 30

    /// 32 位 LCG，返回 state >>> 8（与 C++ unsigned NextRandom 完全一致）。
    static func nextRandom(_ state: inout UInt32) -> UInt32 {
        state = state &* 1664525 &+ 1013904223
        return state >> 8
    }

    static func addRecentHistory(_ history: inout [Int], _ index: Int) {
        if index < 0 { return }
        if let found = history.firstIndex(of: index) {
            history.remove(at: found)
        }
        history.insert(index, at: 0)
        while history.count > RECENT_HISTORY_LIMIT {
            history.removeLast()
        }
    }

    static func runtimeSeed(_ currentIndex: Int, plusOne: Bool) -> UInt32 {
        let now = Date().timeIntervalSince1970
        let ticks = UInt32(truncatingIfNeeded: Int64(now * 1000.0))
        let idx = plusOne ? (currentIndex + 1) : currentIndex
        let idxPart = UInt32(truncatingIfNeeded: idx) &* 2654435761
        // 对应 (ticks ^ (time << 32)) ^ (idx * 2654435761)：截断到 32 位后 time << 32 不参与低位。
        return ticks ^ idxPart
    }

    /// 自动切歌时选择下一首索引（对应 PickNextIndex）。
    /// manual=true 时单曲循环不生效（手动下一首按列表走）。
    static func pickNextIndex(playMode: Int, currentIndex: Int, count: Int,
                              recentHistory: [Int], seed: UInt32, manual: Bool) -> Int {
        if count <= 0 { return -1 }
        if playMode == PLAY_REPEAT_ONE && !manual { return currentIndex }
        if playMode == PLAY_SEQUENTIAL || playMode == PLAY_REPEAT_ONE {
            let next = currentIndex + 1
            return next >= count ? 0 : next
        }
        if playMode == PLAY_SHUFFLE {
            if count == 1 { return 0 }
            var state = seed ^ (UInt32(truncatingIfNeeded: currentIndex) &* 2654435761)
            for _ in 0..<32 {
                let candidate = Int(nextRandom(&state) % UInt32(count))
                if candidate != currentIndex { return candidate }
            }
            return (currentIndex + 1) % count
        }
        // 伪随机（iPod 智能洗牌）
        if count == 1 { return 0 }
        var state = seed ^ (UInt32(truncatingIfNeeded: currentIndex + 1) &* 2654435761)
        var bestScore: Int64 = -1
        var best = (currentIndex + 1) % count
        let probes = min(count * 3, 200)
        for _ in 0..<probes {
            let candidate = Int(nextRandom(&state) % UInt32(count))
            if candidate == currentIndex { continue }
            var score: Int64 = 0
            var seen = false
            for (k, h) in recentHistory.enumerated() {
                if h == candidate {
                    seen = true
                    let recency = Int64(recentHistory.count - k)
                    score -= recency * 1000
                    break
                }
            }
            if !seen { score += 100000 }
            score += Int64(nextRandom(&state) % 1000)
            if score > bestScore {
                bestScore = score
                best = candidate
            }
        }
        return best
    }

    /// 手动“下一首 / 上一首”：永远按当前列表顺序走。
    static func manualNextIndex(_ currentIndex: Int, _ count: Int) -> Int {
        if count <= 0 { return -1 }
        let next = currentIndex + 1
        return next >= count ? 0 : next
    }

    static func manualPrevIndex(_ currentIndex: Int, _ count: Int) -> Int {
        if count <= 0 { return -1 }
        let prev = currentIndex - 1
        return prev < 0 ? count - 1 : prev
    }

    /// 应用排序模式（直接修改 playlist）。
    static func applySort(_ playlist: inout [Track], sortMode: Int, seed: UInt32) {
        if sortMode == SORT_RANDOM {
            var state = seed
            let n = playlist.count
            var order = Array(0..<n)
            var i = n
            while i > 1 {
                let j = Int(nextRandom(&state) % UInt32(i))
                order.swapAt(i - 1, j)
                i -= 1
            }
            let sorted = order.map { playlist[$0] }
            playlist = sorted
        } else if sortMode == SORT_LEXICO {
            playlist.sort { a, b in
                let ta = a.displayTitle.lowercased()
                let tb = b.displayTitle.lowercased()
                if ta != tb { return ta < tb }
                return a.displayArtist.lowercased() < b.displayArtist.lowercased()
            }
        }
    }

    static func playModeName(_ mode: Int) -> String {
        switch mode {
        case PLAY_SEQUENTIAL: return "顺序"
        case PLAY_REPEAT_ONE: return "单曲"
        case PLAY_SHUFFLE: return "随机"
        case PLAY_PSEUDO_RANDOM: return "智能"
        default: return "顺序"
        }
    }

    static func sortModeName(_ mode: Int) -> String {
        switch mode {
        case SORT_LEXICO: return "字典"
        case SORT_RANDOM: return "随机"
        default: return "自定义"
        }
    }
}
