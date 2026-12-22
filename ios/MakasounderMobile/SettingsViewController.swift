import UIKit

/// 设置页：在线服务器/账号、音量、悬浮球选项、关于与许可声明。
final class SettingsViewController: UIViewController, UITextFieldDelegate {

    private let player = PlayerEngine.shared
    private let settings = Settings.shared

    private let scrollView = UIScrollView()
    private let stack = UIStackView()

    private let serverField = UITextField()
    private let userField = UITextField()
    private let passField = UITextField()
    private let accountStatus = UILabel()
    private let volumeSlider = UISlider()
    private let volumeLabel = UILabel()
    private let snapSwitch = UISwitch()
    private let peekSwitch = UISwitch()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "设置"
        view.backgroundColor = UIColor(white: 0.96, alpha: 1)
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "完成", style: .done, target: self, action: #selector(done))

        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        view.addSubview(scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 10
        stack.alignment = .fill
        scrollView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -28)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(tap)

        buildServerSection()
        buildPlaybackSection()
        buildFloatSection()
        buildAboutSection()
    }

    private func sectionTitle(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = UIFont.boldSystemFont(ofSize: 15)
        l.textColor = .darkGray
        return l
    }

    private func hintLabel(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = UIFont.systemFont(ofSize: 12)
        l.textColor = .gray
        l.numberOfLines = 0
        return l
    }

    private func styleField(_ field: UITextField, _ placeholder: String) {
        field.placeholder = placeholder
        field.borderStyle = .roundedRect
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.font = UIFont.systemFont(ofSize: 14)
        field.delegate = self
    }

    private func makeRow(_ buttons: [UIButton]) -> UIStackView {
        let row = UIStackView(arrangedSubviews: buttons)
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.spacing = 6
        return row
    }

    private func smallButton(_ title: String, _ action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.layer.borderWidth = 1
        b.layer.borderColor = UIColor(red: 0, green: 0.48, blue: 1, alpha: 0.6).cgColor
        b.layer.cornerRadius = 7
        b.heightAnchor.constraint(equalToConstant: 36).isActive = true
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    // MARK: - 在线服务

    private func buildServerSection() {
        stack.addArrangedSubview(sectionTitle("在线服务（HTTP /api/* 协议）"))
        styleField(serverField, "服务器地址，例如 http://192.168.1.10:18080")
        styleField(userField, "用户名")
        styleField(passField, "密码")
        passField.isSecureTextEntry = true
        serverField.keyboardType = .URL
        serverField.text = settings.serverUrl
        userField.text = settings.serverUser

        accountStatus.font = UIFont.systemFont(ofSize: 12)
        accountStatus.textColor = .gray
        accountStatus.numberOfLines = 0
        accountStatus.text = settings.serverToken.isEmpty ? "未登录" : ("已登录：" + settings.serverUser)

        stack.addArrangedSubview(serverField)
        stack.addArrangedSubview(userField)
        stack.addArrangedSubview(passField)
        stack.addArrangedSubview(makeRow([
            smallButton("测试连接", #selector(testConnection)),
            smallButton("登录", #selector(login)),
            smallButton("注册", #selector(register)),
            smallButton("退出登录", #selector(logout))
        ]))
        stack.addArrangedSubview(accountStatus)
        stack.addArrangedSubview(hintLabel("说明：在线功能只会连接你上方填写的服务器。随仓库提供的 server.py 是仅供测试的不安全 DEMO，请勿在公网直接暴露，也不要使用重要密码。"))
    }

    private func currentServer() -> String {
        return Utilities.trim(serverField.text ?? "")
    }

    private func showMessage(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    @objc private func testConnection() {
        dismissKeyboard()
        let server = currentServer()
        if server.isEmpty { showMessage("测试连接", "请先填写服务器地址"); return }
        player.ensureServer(server)
        accountStatus.text = "正在连接…"
        player.testConnection { [weak self] result in
            switch result {
            case .success:
                self?.accountStatus.text = "连接成功"
            case .failure(let error):
                self?.accountStatus.text = "连接失败：" + error.localizedDescription
            }
        }
    }

    @objc private func login() {
        dismissKeyboard()
        let server = currentServer()
        let user = Utilities.trim(userField.text ?? "")
        let pass = passField.text ?? ""
        if server.isEmpty || user.isEmpty || pass.isEmpty {
            showMessage("登录", "请填写服务器、用户名和密码")
            return
        }
        player.ensureServer(server)
        accountStatus.text = "正在登录…"
        player.performLogin(user: user, password: pass) { [weak self] result in
            switch result {
            case .success(let name):
                self?.passField.text = ""
                self?.accountStatus.text = "已登录：" + name
            case .failure(let error):
                self?.accountStatus.text = "登录失败：" + error.localizedDescription
            }
        }
    }

    @objc private func register() {
        dismissKeyboard()
        let server = currentServer()
        let user = Utilities.trim(userField.text ?? "")
        let pass = passField.text ?? ""
        if server.isEmpty || user.isEmpty || pass.isEmpty {
            showMessage("注册", "请填写服务器、用户名和密码")
            return
        }
        player.ensureServer(server)
        accountStatus.text = "正在注册并登录…"
        player.performRegister(user: user, password: pass) { [weak self] result in
            switch result {
            case .success(let name):
                self?.passField.text = ""
                self?.accountStatus.text = "已注册并登录：" + name
            case .failure(let error):
                self?.accountStatus.text = "注册失败：" + error.localizedDescription
            }
        }
    }

    @objc private func logout() {
        player.logout()
        accountStatus.text = "未登录"
    }

    // MARK: - 播放与音量

    private func buildPlaybackSection() {
        stack.addArrangedSubview(sectionTitle("播放"))
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 8
        let label = UILabel()
        label.text = "音量"
        label.font = UIFont.systemFont(ofSize: 14)
        label.widthAnchor.constraint(equalToConstant: 40).isActive = true
        volumeSlider.minimumValue = 0
        volumeSlider.maximumValue = 100
        volumeSlider.value = Float(settings.volumePercent)
        volumeSlider.addTarget(self, action: #selector(volumeChanged), for: .valueChanged)
        volumeLabel.font = UIFont.systemFont(ofSize: 13)
        volumeLabel.textColor = .darkGray
        volumeLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        volumeLabel.textAlignment = .right
        volumeLabel.text = "\(settings.volumePercent)%"
        row.addArrangedSubview(label)
        row.addArrangedSubview(volumeSlider)
        row.addArrangedSubview(volumeLabel)
        stack.addArrangedSubview(row)
    }

    @objc private func volumeChanged() {
        let p = Int(volumeSlider.value)
        volumeLabel.text = "\(p)%"
        player.setVolumePercent(p)
    }

    // MARK: - 悬浮球

    private func buildFloatSection() {
        stack.addArrangedSubview(sectionTitle("悬浮歌词球"))
        let snapRow = UIStackView()
        snapRow.axis = .horizontal
        let snapLabel = UILabel()
        snapLabel.text = "贴边缩略（松手后 240ms 收成圆形封面球）"
        snapLabel.font = UIFont.systemFont(ofSize: 14)
        snapLabel.numberOfLines = 0
        snapSwitch.isOn = settings.snapEnabled
        snapRow.addArrangedSubview(snapLabel)
        snapRow.addArrangedSubview(snapSwitch)
        stack.addArrangedSubview(snapRow)

        let peekRow = UIStackView()
        peekRow.axis = .horizontal
        let peekLabel = UILabel()
        peekLabel.text = "点击球临时展开后自动缩回"
        peekLabel.font = UIFont.systemFont(ofSize: 14)
        peekLabel.numberOfLines = 0
        peekSwitch.isOn = settings.peekOnHover
        peekRow.addArrangedSubview(peekLabel)
        peekRow.addArrangedSubview(peekSwitch)
        stack.addArrangedSubview(peekRow)

        stack.addArrangedSubview(hintLabel("提示：iOS 不允许普通应用在其他 App 之上绘制系统级悬浮窗，因此悬浮球在 MAKASOUNDER 窗口内显示；切到其他 App 后可通过锁屏/控制中心的“正在播放”控制播放。"))
    }

    // MARK: - 关于与许可

    private func buildAboutSection() {
        stack.addArrangedSubview(sectionTitle("关于与许可"))
        let text = UITextView()
        text.isEditable = false
        text.isScrollEnabled = false
        text.backgroundColor = .white
        text.layer.cornerRadius = 8
        text.font = UIFont.systemFont(ofSize: 12)
        text.textColor = UIColor(white: 0.2, alpha: 1)
        text.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        let utf8 = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        text.text = """
        MAKASOUNDER Mobile \(utf8)（iOS 原生版）
        原生、轻量、无 Electron/WebView 的手机音乐播放器。

        【许可证】本体采用 WTFPL v2（Do What The Fuck You Want To Public License），完整 LICENSE 随项目分发。

        【免责声明】本软件不包含任何音乐内容；在线功能仅连接用户自行配置的服务器；仓库附带的服务端为不安全 DEMO，仅供测试；使用第三方音乐与服务时请遵守当地法律与版权规定。

        【第三方组件】播放与音频会话使用系统 AVFoundation；插件脚本运行于系统 JavaScriptCore；不打包任何第三方解码库，播放使用系统 AVFoundation，插件脚本运行于系统 JavaScriptCore。
        """
        stack.addArrangedSubview(text)
    }

    // MARK: - 收尾

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func done() {
        let server = currentServer()
        if server != settings.serverUrl {
            // 地址变化会重置登录态；仅在用户确认过的地址上登录后才会带 token
            player.updateServerUrl(server)
        }
        settings.snapEnabled = snapSwitch.isOn
        settings.peekOnHover = peekSwitch.isOn
        dismiss(animated: true, completion: nil)
    }
}
