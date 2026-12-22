import Foundation
import JavaScriptCore

/// 插件系统（iOS 端实现说明）：
/// 桌面端以 DLL 形式加载第三方插件（同进程同权限，加载前警告）；
/// iOS / App Store 不允许应用在运行时加载任意原生动态库，因此这里使用系统自带的
/// JavaScriptCore 提供等价能力的轻量插件：Documents/plugins/*.js。
///
/// 安全模型与参考实现一致：第三方代码以与主程序相同的权限运行，加载前必须向用户显示警告。
///
/// 插件脚本可使用的主机 API（全局对象 host）：
///   host.playPause()            播放/暂停
///   host.next() / host.prev()   下一首/上一首（手动顺序）
///   host.playIndex(i)           播放列表第 i 首
///   host.seek(seconds)          跳转
///   host.status(text)           在状态栏显示提示
///   host.playlistCount()        列表数量
///   host.trackTitle() / host.trackArtist()  当前曲目信息
///   host.currentIndex()         当前索引
///   host.addButton(title)       注册一个插件按钮（显示在主界面底部插件栏），返回序号
/// 插件可选实现：var pluginName = "名称"; function init() {}; function onButton(index) {};
///              function shutdown() {}
final class PluginManager {

    struct PluginButton {
        let title: String
        let pluginIndex: Int
        let buttonIndex: Int
    }

    static let shared = PluginManager()

    private var contexts: [JSContext] = []
    private(set) var pluginFiles: [URL] = []
    private(set) var loadedNames: [String] = []
    private(set) var loadedFiles: Set<String> = []
    private(set) var buttons: [PluginButton] = []
    private var pendingButtonTitles: [String] = []
    private var lastError: String = ""

    var onPluginsChanged: (() -> Void)?

    private init() {}

    func refreshFiles() {
        let dir = Utilities.pluginsDir()
        if let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            pluginFiles = items.filter { $0.lowercased().hasSuffix(".js") }
                .sorted()
                .map { dir.appendingPathComponent($0) }
        } else {
            pluginFiles = []
        }
    }

    var isAnyLoaded: Bool { return !contexts.isEmpty }

    var statusDescription: String {
        if pluginFiles.isEmpty { return "插件目录为空：把 .js 插件放入“文件”App → MAKASOUNDER → plugins 后点击刷新。" }
        var lines: [String] = []
        lines.append("发现 \(pluginFiles.count) 个插件脚本：")
        for f in pluginFiles { lines.append("  · " + f.lastPathComponent) }
        if !loadedNames.isEmpty { lines.append("已加载：" + loadedNames.joined(separator: "、")) }
        if !lastError.isEmpty { lines.append("最近错误：" + lastError) }
        return lines.joined(separator: "\n")
    }

    /// 卸载全部已加载插件（调用其 shutdown()，失败忽略）。
    func unloadAll() {
        for ctx in contexts {
            _ = ctx.evaluateScript("(typeof shutdown === 'function') && shutdown()")
        }
        contexts = []
        loadedNames = []
        loadedFiles = []
        buttons = []
        pendingButtonTitles = []
        onPluginsChanged?()
    }

    /// 加载全部插件（调用前界面必须已经弹出安全警告并得到用户确认）。
    @discardableResult
    func loadAll() -> String {
        refreshFiles()
        var log: [String] = []
        for file in pluginFiles {
            let result = load(file: file)
            log.append(result)
        }
        onPluginsChanged?()
        return log.joined(separator: "\n")
    }

    private func load(file: URL) -> String {
        guard let source = try? String(contentsOf: file, encoding: .utf8) else {
            lastError = "无法读取 " + file.lastPathComponent
            return "✗ \(file.lastPathComponent)：无法读取"
        }
        guard let ctx = JSContext() else {
            lastError = "无法创建脚本环境"
            return "✗ \(file.lastPathComponent)：无法创建脚本环境"
        }
        pendingButtonTitles = []
        let pluginIndex = contexts.count
        let weakManager = WeakBox(self)

        ctx.exceptionHandler = { _, exception in
            weakManager.value?.lastError = exception?.toString() ?? "未知脚本错误"
        }

        let host = JSValue(newObjectIn: ctx)!
        func expose<T>(_ name: String, _ block: T) {
            host.setObject(unsafeBitCast(block, to: AnyObject.self), forKeyedSubscript: name as NSString)
        }
        let playPause: @convention(block) () -> Void = {
            DispatchQueue.main.async { PlayerEngine.shared.togglePlayPause() }
        }
        let next: @convention(block) () -> Void = {
            DispatchQueue.main.async { PlayerEngine.shared.playNext() }
        }
        let prev: @convention(block) () -> Void = {
            DispatchQueue.main.async { PlayerEngine.shared.playPrev() }
        }
        let playIndex: @convention(block) (Double) -> Void = { index in
            DispatchQueue.main.async { PlayerEngine.shared.playIndex(Int(index), manual: true) }
        }
        let seek: @convention(block) (Double) -> Void = { seconds in
            DispatchQueue.main.async { PlayerEngine.shared.seek(to: seconds) }
        }
        let status: @convention(block) (String) -> Void = { text in
            DispatchQueue.main.async { PlayerEngine.shared.setStatus(text) }
        }
        let playlistCount: @convention(block) () -> Int = {
            return PlayerEngine.shared.playlist.count
        }
        let trackTitle: @convention(block) () -> String = {
            return PlayerEngine.shared.currentTrack?.displayTitle ?? ""
        }
        let trackArtist: @convention(block) () -> String = {
            return PlayerEngine.shared.currentTrack?.displayArtist ?? ""
        }
        let currentIndex: @convention(block) () -> Int = {
            return PlayerEngine.shared.currentIndex
        }
        let addButton: @convention(block) (String) -> Int = { title in
            weakManager.value?.pendingButtonTitles.append(title)
            return (weakManager.value?.pendingButtonTitles.count ?? 1) - 1
        }
        expose("playPause", playPause)
        expose("next", next)
        expose("prev", prev)
        expose("playIndex", playIndex)
        expose("seek", seek)
        expose("status", status)
        expose("playlistCount", playlistCount)
        expose("trackTitle", trackTitle)
        expose("trackArtist", trackArtist)
        expose("currentIndex", currentIndex)
        expose("addButton", addButton)
        ctx.setObject(host, forKeyedSubscript: "host" as NSString)

        _ = ctx.evaluateScript(source, withSourceURL: file)
        if let ex = ctx.exception {
            lastError = file.lastPathComponent + "：" + (ex.toString() ?? "脚本错误")
            return "✗ \(file.lastPathComponent)：\(ex.toString() ?? "脚本错误")"
        }
        _ = ctx.evaluateScript("(typeof init === 'function') && init()")
        if let ex = ctx.exception {
            lastError = file.lastPathComponent + "：" + (ex.toString() ?? "初始化错误")
            return "✗ \(file.lastPathComponent)：\(ex.toString() ?? "初始化错误")"
        }
        var name = file.deletingPathExtension().lastPathComponent
        if let n = ctx.objectForKeyedSubscript("pluginName"), !n.isUndefined, let s = n.toString(), !s.isEmpty {
            name = s
        }
        contexts.append(ctx)
        loadedNames.append(name)
        loadedFiles.insert(file.lastPathComponent)
        for (i, title) in pendingButtonTitles.enumerated() {
            buttons.append(PluginButton(title: title, pluginIndex: pluginIndex, buttonIndex: i))
        }
        pendingButtonTitles = []
        return "✓ \(name)（\(file.lastPathComponent)）"
    }

    /// 触发某个已加载插件的按钮回调 onButton(index)。
    func invokeButton(_ button: PluginButton) {
        guard button.pluginIndex >= 0 && button.pluginIndex < contexts.count else { return }
        let ctx = contexts[button.pluginIndex]
        lastError = ""
        _ = ctx.evaluateScript("(typeof onButton === 'function') && onButton(\(button.buttonIndex))")
        if ctx.exception != nil || !lastError.isEmpty {
            let msg = lastError.isEmpty ? (ctx.exception?.toString() ?? "脚本错误") : lastError
            PlayerEngine.shared.setStatus("插件错误：" + msg)
            lastError = ""
        }
    }

    /// 原生扩展挂钩：后续可由原生代码追加按钮（对应 Android 版 ButtonSink）。
    func clearError() { lastError = "" }

    private final class WeakBox {
        weak var value: PluginManager?
        init(_ v: PluginManager) { value = v }
    }
}
