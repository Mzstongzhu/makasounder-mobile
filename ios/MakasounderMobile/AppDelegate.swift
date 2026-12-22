import UIKit

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = .white
        window.rootViewController = MainViewController()
        window.makeKeyAndVisible()
        self.window = window
        // 初始化播放引擎：配置 AVAudioSession（后台播放）与锁屏/控制中心远程控制
        _ = PlayerEngine.shared
        return true
    }

    /// 由“文件”App、AirDrop 或其他应用“用 MAKASOUNDER 打开”音频时触发（对应文件关联）。
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        importIncoming(url)
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        Settings.shared.savePlaylist(PlayerEngine.shared.playlist)
    }

    private func importIncoming(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if !Utilities.isSupportedAudioName(url.lastPathComponent) { return }
        let dir = Utilities.musicDir()
        var dest = dir.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            let stem = Utilities.stemOf(url.lastPathComponent)
            let ext = Utilities.extOf(url.lastPathComponent)
            var n = 1
            while FileManager.default.fileExists(atPath: dest.path) {
                let name = ext.isEmpty ? "\(stem)_\(n)" : "\(stem)_\(n).\(ext)"
                dest = dir.appendingPathComponent(name)
                n += 1
            }
        }
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            let track = Track.fromLocalFile(dest.path)
            PlayerEngine.shared.addTracks([track], autoplayIfEmpty: true)
        } catch {
            // 复制失败时静默忽略（例如源文件不可读）
        }
    }
}
