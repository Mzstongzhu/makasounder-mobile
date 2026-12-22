import UIKit
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// 主界面：顶部正在播放面板 + 水平标签栏（播放列表 / 歌词 / 曲库 / 搜索 / 上传 / 插件 / 设置）。
/// 全部使用系统原生控件，无 WebView、无第三方库，延续参考实现轻量、原生控件的理念。
final class MainViewController: UIViewController, UITableViewDataSource, UITableViewDelegate,
        PlayerEngineDelegate, UIDocumentPickerDelegate, UITextFieldDelegate {

    private enum Page: Int {
        case playlist = 0
        case lyrics
        case library
        case search
        case upload
        case plugins
    }

    private enum PickerMode {
        case addMusic
        case addFolder
        case pickUpload
    }

    private let player = PlayerEngine.shared
    private let settings = Settings.shared
    private let pluginManager = PluginManager.shared

    private var currentPage: Page = .playlist
    private var pickerMode: PickerMode = .addMusic

    // 页面数据
    private var libraryAll: [OnlineTrack] = []
    private var libraryPage = 0
    private let libraryPageSize = 100
    private var searchResults: [OnlineTrack] = []
    private var selectedSearchIndex = -1
    private var uploadFile: URL?
    private var uploadStatus = ""
    private var uploadInProgress = false

    // 组件
    private var floatingBall: FloatingBallView?
    private let playerPanel = UIStackView()
    private let coverView = UIImageView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let lyricLabel = UILabel()
    private let timeLabel = UILabel()
    private let durationLabel = UILabel()
    private let progressSlider = UISlider()
    private let playButton = UIButton(type: .system)
    private let modeButton = UIButton(type: .system)
    private let sortButton = UIButton(type: .system)
    private let floatButton = UIButton(type: .system)

    private let tabScroll = UIScrollView()
    private let tabStack = UIStackView()
    private var tabButtons: [UIButton] = []
    private let actionScroll = UIScrollView()
    private let actionStack = UIStackView()
    private let searchField = UITextField()
    private var searchHeightConstraint: NSLayoutConstraint!
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let pluginScroll = UIScrollView()
    private let pluginStack = UIStackView()
    private var pluginHeightConstraint: NSLayoutConstraint!

    // 状态
    private var lastLyricIndex = -1
    private var sliderTracking = false
    private var transientStatus: String?
    private var statusClearWork: DispatchWorkItem?

    private let tabTitles = ["播放列表", "歌词", "曲库", "搜索", "上传", "插件", "设置"]

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        buildPlayerPanel()
        buildTabs()
        buildActionBar()
        buildSearchField()
        buildTableView()
        buildPluginBar()
        layoutMain()
        player.delegate = self
        pluginManager.onPluginsChanged = { [weak self] in
            self?.reloadPluginBar()
            self?.tableView.reloadData()
            self?.updateEmptyHint()
        }
        restorePlaylistAndScan()
        reloadPluginBar()
        setPage(.playlist)
        updatePlayerPanel()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if floatingBall == nil {
            floatingBall = FloatingBallView(host: self)
        }
        floatingBall?.refreshFromPlayer()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let header = tableView.tableHeaderView {
            var f = header.frame
            if abs(f.size.width - tableView.bounds.width) > 0.5 {
                f.size.width = tableView.bounds.width
                header.frame = f
                tableView.tableHeaderView = header
            }
        }
        floatingBall?.handleBoundsChange()
    }

    deinit {
        statusClearWork?.cancel()
    }

    // MARK: - 构建界面

    private func buildPlayerPanel() {
        playerPanel.axis = .vertical
        playerPanel.spacing = 5
        playerPanel.isLayoutMarginsRelativeArrangement = true
        playerPanel.layoutMargins = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        view.addSubview(playerPanel)

        // 第一行：封面 + 标题/歌手/歌词
        let row1 = UIStackView()
        row1.axis = .horizontal
        row1.spacing = 10
        row1.alignment = .center

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.layer.cornerRadius = 8
        coverView.backgroundColor = UIColor(white: 0.88, alpha: 1)
        coverView.image = UIImage(named: "placeholder")
        coverView.translatesAutoresizingMaskIntoConstraints = false
        coverView.widthAnchor.constraint(equalToConstant: 58).isActive = true
        coverView.heightAnchor.constraint(equalToConstant: 58).isActive = true
        let coverTap = UITapGestureRecognizer(target: self, action: #selector(onCoverTapped))
        coverView.isUserInteractionEnabled = true
        coverView.addGestureRecognizer(coverTap)
        row1.addArrangedSubview(coverView)

        let textCol = UIStackView()
        textCol.axis = .vertical
        textCol.spacing = 1
        titleLabel.font = UIFont.boldSystemFont(ofSize: 16)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.text = "未播放"
        artistLabel.font = UIFont.systemFont(ofSize: 12)
        artistLabel.textColor = .darkGray
        artistLabel.lineBreakMode = .byTruncatingTail
        lyricLabel.font = UIFont.systemFont(ofSize: 13)
        lyricLabel.textColor = UIColor(red: 0.0, green: 0.42, blue: 0.86, alpha: 1)
        lyricLabel.lineBreakMode = .byTruncatingTail
        lyricLabel.numberOfLines = 1
        textCol.addArrangedSubview(titleLabel)
        textCol.addArrangedSubview(artistLabel)
        textCol.addArrangedSubview(lyricLabel)
        row1.addArrangedSubview(textCol)
        playerPanel.addArrangedSubview(row1)

        // 第二行：进度条
        let row2 = UIStackView()
        row2.axis = .horizontal
        row2.spacing = 6
        row2.alignment = .center
        timeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        timeLabel.text = "00:00"
        timeLabel.textColor = .darkGray
        durationLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        durationLabel.text = "00:00"
        durationLabel.textColor = .darkGray
        durationLabel.textAlignment = .right
        timeLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        durationLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        progressSlider.minimumValue = 0
        progressSlider.maximumValue = 1
        progressSlider.addTarget(self, action: #selector(onSliderDown), for: .touchDown)
        progressSlider.addTarget(self, action: #selector(onSliderChanged), for: .valueChanged)
        progressSlider.addTarget(self, action: #selector(onSliderUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        row2.addArrangedSubview(timeLabel)
        row2.addArrangedSubview(progressSlider)
        row2.addArrangedSubview(durationLabel)
        playerPanel.addArrangedSubview(row2)

        // 第三行：传输控制 + 模式/排序/悬浮球
        let row3 = UIStackView()
        row3.axis = .horizontal
        row3.spacing = 6
        row3.distribution = .fillEqually
        let prevBtn = makePanelButton("⏮", #selector(onPrev))
        let nextBtn = makePanelButton("⏭", #selector(onNext))
        playButton.titleLabel?.font = UIFont.systemFont(ofSize: 15)
        playButton.setTitle("▶", for: .normal)
        playButton.layer.borderColor = UIColor(white: 0.82, alpha: 1).cgColor
        playButton.layer.borderWidth = 1
        playButton.layer.cornerRadius = 7
        playButton.addTarget(self, action: #selector(onPlayPause), for: .touchUpInside)
        modeButton.titleLabel?.font = UIFont.systemFont(ofSize: 12)
        modeButton.addTarget(self, action: #selector(onMode), for: .touchUpInside)
        sortButton.titleLabel?.font = UIFont.systemFont(ofSize: 12)
        sortButton.addTarget(self, action: #selector(onSort), for: .touchUpInside)
        floatButton.titleLabel?.font = UIFont.systemFont(ofSize: 12)
        floatButton.setTitle("悬浮球", for: .normal)
        floatButton.addTarget(self, action: #selector(onFloatToggle), for: .touchUpInside)
        row3.addArrangedSubview(prevBtn)
        row3.addArrangedSubview(playButton)
        row3.addArrangedSubview(nextBtn)
        row3.addArrangedSubview(modeButton)
        row3.addArrangedSubview(sortButton)
        row3.addArrangedSubview(floatButton)
        row3.heightAnchor.constraint(equalToConstant: 34).isActive = true
        playerPanel.addArrangedSubview(row3)
    }

    private func makePanelButton(_ title: String, _ action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15)
        b.layer.borderColor = UIColor(white: 0.82, alpha: 1).cgColor
        b.layer.borderWidth = 1
        b.layer.cornerRadius = 7
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    private func buildTabs() {
        tabScroll.showsHorizontalScrollIndicator = false
        tabStack.axis = .horizontal
        tabStack.spacing = 4
        tabStack.alignment = .center
        view.addSubview(tabScroll)
        tabScroll.addSubview(tabStack)
        for (i, title) in tabTitles.enumerated() {
            let b = UIButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = UIFont.systemFont(ofSize: 13)
            b.tag = i
            b.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
            b.layer.cornerRadius = 6
            b.addTarget(self, action: #selector(onTab(_:)), for: .touchUpInside)
            b.heightAnchor.constraint(equalToConstant: 30).isActive = true
            tabStack.addArrangedSubview(b)
            tabButtons.append(b)
        }
    }

    private func buildActionBar() {
        actionScroll.showsHorizontalScrollIndicator = false
        actionStack.axis = .horizontal
        actionStack.spacing = 6
        actionStack.alignment = .center
        view.addSubview(actionScroll)
        actionScroll.addSubview(actionStack)
    }

    private func buildSearchField() {
        searchField.placeholder = "搜索在线曲库：歌名 / 歌手"
        searchField.borderStyle = .roundedRect
        searchField.font = UIFont.systemFont(ofSize: 14)
        searchField.returnKeyType = .search
        searchField.autocorrectionType = .no
        searchField.autocapitalizationType = .none
        searchField.delegate = self
        searchField.isHidden = true
        view.addSubview(searchField)
    }

    private func buildTableView() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 54
        tableView.tableFooterView = UIView(frame: .zero)
        tableView.keyboardDismissMode = .onDrag
        view.addSubview(tableView)
    }

    private func buildPluginBar() {
        pluginScroll.showsHorizontalScrollIndicator = false
        pluginScroll.backgroundColor = UIColor(white: 0.96, alpha: 1)
        pluginStack.axis = .horizontal
        pluginStack.spacing = 6
        pluginStack.alignment = .center
        view.addSubview(pluginScroll)
        pluginScroll.addSubview(pluginStack)
    }

    private func layoutMain() {
        let guide = view.safeAreaLayoutGuide
        playerPanel.translatesAutoresizingMaskIntoConstraints = false
        tabScroll.translatesAutoresizingMaskIntoConstraints = false
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        actionScroll.translatesAutoresizingMaskIntoConstraints = false
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        searchField.translatesAutoresizingMaskIntoConstraints = false
        tableView.translatesAutoresizingMaskIntoConstraints = false
        pluginScroll.translatesAutoresizingMaskIntoConstraints = false
        pluginStack.translatesAutoresizingMaskIntoConstraints = false

        searchHeightConstraint = searchField.heightAnchor.constraint(equalToConstant: 0)
        pluginHeightConstraint = pluginScroll.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            playerPanel.topAnchor.constraint(equalTo: guide.topAnchor, constant: 2),
            playerPanel.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 10),
            playerPanel.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -10),

            tabScroll.topAnchor.constraint(equalTo: playerPanel.bottomAnchor, constant: 2),
            tabScroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 8),
            tabScroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -8),
            tabScroll.heightAnchor.constraint(equalToConstant: 34),
            tabStack.topAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.topAnchor),
            tabStack.bottomAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.bottomAnchor),
            tabStack.leadingAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.leadingAnchor),
            tabStack.trailingAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.trailingAnchor),
            tabStack.heightAnchor.constraint(equalTo: tabScroll.frameLayoutGuide.heightAnchor),

            actionScroll.topAnchor.constraint(equalTo: tabScroll.bottomAnchor, constant: 2),
            actionScroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 8),
            actionScroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -8),
            actionScroll.heightAnchor.constraint(equalToConstant: 38),
            actionStack.topAnchor.constraint(equalTo: actionScroll.contentLayoutGuide.topAnchor),
            actionStack.bottomAnchor.constraint(equalTo: actionScroll.contentLayoutGuide.bottomAnchor),
            actionStack.leadingAnchor.constraint(equalTo: actionScroll.contentLayoutGuide.leadingAnchor),
            actionStack.trailingAnchor.constraint(equalTo: actionScroll.contentLayoutGuide.trailingAnchor),
            actionStack.heightAnchor.constraint(equalTo: actionScroll.frameLayoutGuide.heightAnchor),

            searchField.topAnchor.constraint(equalTo: actionScroll.bottomAnchor, constant: 2),
            searchField.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -10),
            searchHeightConstraint,

            tableView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 2),
            tableView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: pluginScroll.topAnchor),

            pluginScroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            pluginScroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            pluginScroll.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            pluginHeightConstraint,
            pluginStack.topAnchor.constraint(equalTo: pluginScroll.contentLayoutGuide.topAnchor),
            pluginStack.bottomAnchor.constraint(equalTo: pluginScroll.contentLayoutGuide.bottomAnchor),
            pluginStack.leadingAnchor.constraint(equalTo: pluginScroll.contentLayoutGuide.leadingAnchor, constant: 8),
            pluginStack.trailingAnchor.constraint(equalTo: pluginScroll.contentLayoutGuide.trailingAnchor, constant: -8),
            pluginStack.heightAnchor.constraint(equalTo: pluginScroll.frameLayoutGuide.heightAnchor)
        ])
    }

    // MARK: - 启动恢复

    private func restorePlaylistAndScan() {
        var saved = settings.loadPlaylist()
        saved = saved.filter { t in
            if t.isOnlineTrack {
                return !t.onlineTrackId.isEmpty
            }
            return !t.path.isEmpty && FileManager.default.fileExists(atPath: t.path)
        }
        player.restorePlaylist(saved)
        _ = scanMusicDirectory(silent: true)
    }

    @discardableResult
    private func scanMusicDirectory(silent: Bool) -> Int {
        let dir = Utilities.musicDir()
        var tracks: [Track] = []
        if let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles]) {
            for case let url as URL in en {
                if Utilities.isSupportedAudioName(url.lastPathComponent) {
                    tracks.append(Track.fromLocalFile(url.path))
                }
            }
        }
        tracks.sort { $0.path < $1.path }
        let before = player.playlist.count
        player.addTracks(tracks, autoplayIfEmpty: true)
        let added = player.playlist.count - before
        if !silent {
            showStatusText("扫描完成：新加入 \(added) 首（目录 Documents/Music）")
        }
        return added
    }

    // MARK: - 页面切换与公共刷新

    private func setPage(_ page: Page) {
        currentPage = page
        updateSearchVisibility()
        updateLyricsHeader()
        rebuildActions()
        refreshTabStyles()
        lastLyricIndex = -1
        tableView.reloadData()
        updateEmptyHint()
        if page == .library && libraryAll.isEmpty && player.online.isConfigured && !player.online.isLoggedIn {
            // 曲库接口无需登录即可访问
        }
    }

    private func updateSearchVisibility() {
        let show = (currentPage == .search)
        searchField.isHidden = !show
        searchHeightConstraint.constant = show ? 36 : 0
    }

    private func refreshTabStyles() {
        for (i, b) in tabButtons.enumerated() {
            if i == tabTitles.count - 1 {
                b.backgroundColor = UIColor(white: 0.92, alpha: 1)
                b.setTitleColor(.darkGray, for: .normal)
                continue
            }
            let selected = (i == currentPage.rawValue)
            b.backgroundColor = selected ? UIColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 1)
                                         : UIColor(white: 0.93, alpha: 1)
            b.setTitleColor(selected ? .white : .darkGray, for: .normal)
        }
    }

    private func updateLyricsHeader() {
        guard currentPage == .lyrics else {
            tableView.tableHeaderView = nil
            return
        }
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: max(1, tableView.bounds.width), height: 26))
        label.backgroundColor = UIColor(white: 0.95, alpha: 1)
        label.font = UIFont.systemFont(ofSize: 12)
        label.textColor = .darkGray
        label.textAlignment = .center
        let l = player.lyrics
        if l.hasAny {
            label.text = "歌词来源：\(l.source) · " + (l.timed ? "同步歌词" : "未打轴")
        } else {
            label.text = "当前曲目暂无歌词"
        }
        tableView.tableHeaderView = label
    }

    private func rebuildActions() {
        for v in actionStack.arrangedSubviews {
            actionStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        var items: [(String, Selector?)] = []
        switch currentPage {
        case .playlist:
            items = [("添加音乐", #selector(addMusic)), ("添加文件夹", #selector(addFolder)),
                     ("扫描", #selector(scanAction)), ("清空", #selector(clearPlaylist))]
        case .lyrics:
            items = [("制作器", #selector(openMaker)), ("版本", #selector(openVersions)),
                     ("上传", #selector(openUploadLyrics)), ("刷新", #selector(refreshLyrics))]
        case .library:
            let totalPages = max(1, (libraryAll.count + libraryPageSize - 1) / libraryPageSize)
            items = [("刷新", #selector(refreshLibrary)),
                     ("上一页", libraryPage > 0 ? #selector(prevLibraryPage) : nil),
                     ("第\(min(libraryPage + 1, totalPages))/\(totalPages)页", nil),
                     ("下一页", (libraryPage + 1) * libraryPageSize < libraryAll.count ? #selector(nextLibraryPage) : nil)]
        case .search:
            items = [("搜索", #selector(doSearch)), ("流式播放", #selector(streamSelected)),
                     ("下载并加入列表", #selector(downloadSelected))]
        case .upload:
            items = [("选择文件", #selector(pickUploadFile)), ("提交审核", #selector(submitUpload))]
        case .plugins:
            items = [("刷新列表", #selector(refreshPlugins)), ("加载全部插件", #selector(loadPluginsWithWarning)),
                     ("插件说明", #selector(pluginsHelp))]
        }
        for (title, action) in items {
            let b = UIButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = UIFont.systemFont(ofSize: 13)
            b.layer.borderWidth = 1
            b.layer.borderColor = UIColor(red: 0, green: 0.48, blue: 1, alpha: 0.55).cgColor
            b.layer.cornerRadius = 7
            b.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
            b.heightAnchor.constraint(equalToConstant: 30).isActive = true
            if let act = action {
                b.addTarget(self, action: act, for: .touchUpInside)
            } else {
                b.isEnabled = false
                b.setTitleColor(.gray, for: .disabled)
                b.layer.borderColor = UIColor(white: 0.85, alpha: 1).cgColor
            }
            actionStack.addArrangedSubview(b)
        }
    }

    private func reloadPluginBar() {
        for v in pluginStack.arrangedSubviews {
            pluginStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let buttons = pluginManager.buttons
        pluginHeightConstraint.constant = buttons.isEmpty ? 0 : 42
        for (i, pb) in buttons.enumerated() {
            let b = UIButton(type: .system)
            b.setTitle("插件：" + pb.title, for: .normal)
            b.titleLabel?.font = UIFont.systemFont(ofSize: 13)
            b.layer.cornerRadius = 7
            b.layer.borderWidth = 1
            b.layer.borderColor = UIColor(white: 0.75, alpha: 1).cgColor
            b.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
            b.heightAnchor.constraint(equalToConstant: 30).isActive = true
            b.tag = i
            b.addTarget(self, action: #selector(onPluginButton(_:)), for: .touchUpInside)
            pluginStack.addArrangedSubview(b)
        }
    }

    private func updateEmptyHint() {
        var msg = ""
        switch currentPage {
        case .playlist:
            if player.playlist.isEmpty {
                msg = "播放列表为空。\n点击“添加音乐”“添加文件夹”，或把音频放入“文件”App → MAKASOUNDER → Music 后点击“扫描”。"
            }
        case .lyrics:
            if player.lyrics.lines.isEmpty {
                msg = "当前曲目暂无歌词。\n点击“制作器”边听边制作歌词，在线曲目可点击“刷新”。"
            }
        case .library:
            if libraryAll.isEmpty {
                msg = "尚未加载在线曲库。\n请先在“设置”中填写服务器，再点击“刷新”。"
            }
        case .search:
            if searchResults.isEmpty {
                msg = "输入关键词后点击“搜索”。\n搜索结果可流式播放，或下载并加入播放列表。"
            }
        case .upload:
            msg = ""
        case .plugins:
            if pluginManager.pluginFiles.isEmpty {
                msg = "plugins 目录下没有 .js 插件。\n把插件脚本放入“文件”App → MAKASOUNDER → plugins 后点击“刷新列表”。"
            }
        }
        if msg.isEmpty || currentRowCount() > 0 {
            tableView.backgroundView = nil
            return
        }
        let label = UILabel()
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .gray
        label.font = UIFont.systemFont(ofSize: 14)
        label.text = msg
        tableView.backgroundView = label
    }

    // MARK: - 表格数据

    private func currentRowCount() -> Int {
        switch currentPage {
        case .playlist:
            return player.playlist.count
        case .lyrics:
            return player.lyrics.lines.count
        case .library:
            let start = libraryPage * libraryPageSize
            if start >= libraryAll.count { return 0 }
            return min(libraryPageSize, libraryAll.count - start)
        case .search:
            return searchResults.count
        case .upload:
            return 5
        case .plugins:
            return pluginManager.pluginFiles.count
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return currentRowCount()
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "cell")
        let row = indexPath.row
        cell.accessoryType = .none
        cell.backgroundColor = .white
        cell.textLabel?.font = UIFont.systemFont(ofSize: 15)
        cell.textLabel?.textColor = .black
        cell.detailTextLabel?.textColor = .darkGray
        cell.detailTextLabel?.numberOfLines = 1

        switch currentPage {
        case .playlist:
            if row < player.playlist.count {
                let t = player.playlist[row]
                let playing = (row == player.currentIndex && !(player.currentTrack?.isOnlineTrack ?? false))
                cell.textLabel?.text = (playing ? "♫ " : "") + t.displayTitle
                cell.textLabel?.textColor = playing ? UIColor(red: 0, green: 0.45, blue: 0.9, alpha: 1) : .black
                var sub = t.displayArtist
                if t.isOnlineTrack { sub += (sub.isEmpty ? "" : "  ·  ") + "在线" }
                if t.durationSec > 0 {
                    sub += (sub.isEmpty ? "" : "  ·  ") + Utilities.formatTime(t.durationSec)
                }
                cell.detailTextLabel?.text = sub
            }
        case .lyrics:
            let lines = player.lyrics.lines
            if row < lines.count {
                let l = lines[row]
                let nowIdx = player.lyrics.indexAt(seconds: player.position)
                if l.timeMs >= 0 {
                    cell.textLabel?.text = LrcParser.formatTimestamp(l.timeMs) + "  " + (l.text.isEmpty ? "（空行）" : l.text)
                } else {
                    cell.textLabel?.text = l.text.isEmpty ? "（空行）" : l.text
                }
                if row == nowIdx {
                    cell.textLabel?.font = UIFont.boldSystemFont(ofSize: 15)
                    cell.textLabel?.textColor = UIColor(red: 0, green: 0.45, blue: 0.9, alpha: 1)
                } else {
                    cell.textLabel?.font = UIFont.systemFont(ofSize: 14)
                    cell.textLabel?.textColor = .black
                }
                cell.detailTextLabel?.text = ""
            }
        case .library:
            let idx = libraryPage * libraryPageSize + row
            if idx < libraryAll.count {
                let t = libraryAll[idx]
                cell.textLabel?.text = t.displayLine
                cell.detailTextLabel?.text = "点按：载入曲库并播放"
            }
        case .search:
            if row < searchResults.count {
                let t = searchResults[row]
                cell.textLabel?.text = t.displayLine
                cell.detailTextLabel?.text = (row == selectedSearchIndex ? "已选中 · " : "") + "点按选中"
                cell.backgroundColor = row == selectedSearchIndex ? UIColor(red: 0, green: 0.48, blue: 1, alpha: 0.12) : .white
            }
        case .upload:
            let rows = uploadRows()
            if row < rows.count {
                let item = rows[row]
                cell.textLabel?.text = item.0
                cell.detailTextLabel?.text = item.1
                cell.textLabel?.font = UIFont.boldSystemFont(ofSize: 14)
            }
        case .plugins:
            if row < pluginManager.pluginFiles.count {
                let url = pluginManager.pluginFiles[row]
                cell.textLabel?.text = url.lastPathComponent
                let loaded = pluginManager.loadedFiles.contains(url.lastPathComponent)
                cell.detailTextLabel?.text = loaded ? "JavaScript 插件 · 已加载" : "JavaScript 插件 · 未加载"
                cell.accessoryType = .detailButton
            }
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        handleRowSelection(indexPath)
    }

    private func handleRowSelection(_ indexPath: IndexPath) {
        let row = indexPath.row
        switch currentPage {
        case .playlist:
            if row < player.playlist.count {
                player.playIndex(row, manual: true)
            }
        case .lyrics:
            let lines = player.lyrics.lines
            if row < lines.count {
                let l = lines[row]
                if l.timeMs >= 0 {
                    player.seek(to: Double(l.timeMs) / 1000.0)
                }
            }
        case .library:
            let idx = libraryPage * libraryPageSize + row
            if idx < libraryAll.count {
                player.loadOnlineLibrary(libraryAll, startAt: idx)
                setPage(.playlist)
                showStatusText("已载入曲库并开始播放")
            }
        case .search:
            if row < searchResults.count {
                selectedSearchIndex = row
                tableView.reloadData()
            }
        case .upload:
            break
        case .plugins:
            if row < pluginManager.pluginFiles.count {
                let url = pluginManager.pluginFiles[row]
                showAlert("插件脚本", "文件：\(url.path)\n\n全局 API：host.playPause() / host.next() / host.prev() / host.playIndex(i) / host.seek(秒) / host.status(文本) / host.addButton(标题)，并实现 function onButton(index)。")
            }
        }
    }

    func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        if currentPage == .plugins {
            handleRowSelection(indexPath)
        }
    }

    private func uploadRows() -> [(String, String)] {
        let fileText = uploadFile?.lastPathComponent ?? "（未选择）"
        let loginText = player.online.isLoggedIn ? ("已登录：" + player.online.username) : "未登录（请先在设置中登录）"
        let state = uploadInProgress ? "上传中…" : (uploadStatus.isEmpty ? "未提交" : uploadStatus)
        return [
            ("上传音乐（提交后进入待审核）", "服务端管理员审核通过后才会出现在曲库"),
            ("当前文件", fileText),
            ("账号状态", loginText),
            ("状态", state),
            ("提示", "只上传你有权分享的音频；本应用不内置任何音乐内容")
        ]
    }

    // MARK: - 顶部面板更新

    private func updatePlayerPanel() {
        if let t = player.currentTrack {
            titleLabel.text = t.displayTitle
            artistLabel.text = t.displayArtist.isEmpty ? "未知艺术家" : t.displayArtist
        } else {
            titleLabel.text = "未播放"
            artistLabel.text = "添加音乐开始聆听"
        }
        if let art = player.artwork {
            coverView.image = art
        } else {
            coverView.image = UIImage(named: "placeholder")
        }
        playButton.setTitle(player.isPlaying ? "❚❚" : "▶", for: .normal)
        modeButton.setTitle(PlaybackLogic.playModeName(player.playMode), for: .normal)
        sortButton.setTitle(PlaybackLogic.sortModeName(player.sortMode), for: .normal)
        updateLyricDisplay()
    }

    private func updateLyricDisplay() {
        if let s = transientStatus {
            lyricLabel.textColor = UIColor(red: 0.85, green: 0.35, blue: 0.0, alpha: 1)
            lyricLabel.text = s
            return
        }
        lyricLabel.textColor = UIColor(red: 0.0, green: 0.42, blue: 0.86, alpha: 1)
        if player.isLoadingTrack {
            lyricLabel.text = "加载中…"
            return
        }
        if let line = player.lyrics.currentLine(at: player.position) {
            lyricLabel.text = line.text
        } else if let t = player.currentTrack, !t.displayArtist.isEmpty {
            lyricLabel.text = "♪ " + t.displayArtist
        } else {
            lyricLabel.text = ""
        }
    }

    private func showStatusText(_ text: String) {
        transientStatus = text
        updateLyricDisplay()
        statusClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.transientStatus = nil
            self?.updateLyricDisplay()
        }
        statusClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: work)
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    private func showConfirm(_ title: String, _ message: String, okTitle: String, _ onOK: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: okTitle, style: .default, handler: { _ in onOK() }))
        present(alert, animated: true, completion: nil)
    }

    // MARK: - PlayerEngineDelegate

    func playerStateChanged() {
        if !player.statusText.isEmpty {
            let s = player.statusText
            player.clearStatus()
            showStatusText(s)
        }
        updatePlayerPanel()
        if currentPage == .lyrics { updateLyricsHeader() }
        // 上传页显示的登录状态可能变化
        if currentPage == .upload { tableView.reloadData() }
    }

    func playerTrackChanged() {
        updatePlayerPanel()
        floatingBall?.refreshFromPlayer()
        if currentPage == .playlist || currentPage == .lyrics {
            if currentPage == .lyrics { updateLyricsHeader() }
            tableView.reloadData()
            updateEmptyHint()
        }
    }

    func playerLyricsChanged() {
        lastLyricIndex = -1
        updateLyricDisplay()
        updateLyricsHeader()
        floatingBall?.refreshFromPlayer()
        if currentPage == .lyrics {
            tableView.reloadData()
            updateEmptyHint()
        }
    }

    func playerProgressChanged(position: Double, duration: Double) {
        if !sliderTracking {
            progressSlider.value = duration > 0 ? Float(position / duration) : 0
        }
        timeLabel.text = Utilities.formatTime(position)
        durationLabel.text = Utilities.formatTime(duration)
        updateLyricDisplay()
        floatingBall?.updateLyricLine(player.lyrics.currentLine(at: position)?.text ?? "")
        if currentPage == .lyrics {
            let idx = player.lyrics.indexAt(seconds: position)
            if idx != lastLyricIndex {
                lastLyricIndex = idx
                tableView.reloadData()
                if idx >= 0 && idx < currentRowCount() {
                    tableView.scrollToRow(at: IndexPath(row: idx, section: 0), at: .middle, animated: true)
                }
            }
        }
    }

    func playerError(_ message: String) {
        showAlert("播放提示", message)
    }

    // MARK: - 顶部按钮与滑块

    @objc private func onCoverTapped() {
        floatingBall?.peekExpand()
    }

    @objc private func onPlayPause() {
        player.togglePlayPause()
    }

    @objc private func onPrev() {
        player.playPrev()
    }

    @objc private func onNext() {
        player.playNext()
    }

    @objc private func onMode() {
        player.cyclePlayMode()
    }

    @objc private func onSort() {
        player.cycleSortMode()
        if currentPage == .playlist {
            tableView.reloadData()
        }
    }

    @objc private func onFloatToggle() {
        if floatingBall == nil {
            floatingBall = FloatingBallView(host: self)
        }
        guard let ball = floatingBall else { return }
        ball.setVisible(ball.isHidden)
        if !ball.isHidden {
            ball.refreshFromPlayer()
            showStatusText("悬浮球已显示（可拖动、点击展开、长按菜单）")
        } else {
            showStatusText("悬浮球已隐藏")
        }
    }

    @objc private func onSliderDown() {
        sliderTracking = true
    }

    @objc private func onSliderChanged() {
        if sliderTracking && player.duration > 0 {
            timeLabel.text = Utilities.formatTime(player.duration * Double(progressSlider.value))
        }
    }

    @objc private func onSliderUp() {
        sliderTracking = false
        if player.duration > 0 {
            player.seek(to: player.duration * Double(progressSlider.value))
        }
    }

    @objc private func onTab(_ sender: UIButton) {
        let idx = sender.tag
        if idx == tabTitles.count - 1 {
            openSettings()
            return
        }
        guard let page = Page(rawValue: idx) else { return }
        searchField.resignFirstResponder()
        setPage(page)
    }

    private func openSettings() {
        let vc = SettingsViewController()
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true, completion: nil)
    }

    // MARK: - 播放列表页操作

    @objc private func addMusic() {
        pickerMode = .addMusic
        let picker = UIDocumentPickerViewController(documentTypes: ["public.audio"], in: .import)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        present(picker, animated: true, completion: nil)
    }

    @objc private func addFolder() {
        if #available(iOS 14.0, *) {
            #if canImport(UniformTypeIdentifiers)
            pickerMode = .addFolder
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: false)
            picker.allowsMultipleSelection = false
            picker.delegate = self
            present(picker, animated: true, completion: nil)
            return
            #endif
        }
        if #available(iOS 13.0, *) {
            showAlert("添加文件夹", "当前系统版本请通过“文件”App 把音乐放入 MAKASOUNDER → Music 文件夹，再点击“扫描”。")
        } else {
            showAlert("添加文件夹", "当前系统版本请通过 iTunes 文件共享把音乐放入 MAKASOUNDER 的 Music 文件夹，再点击“扫描”。")
        }
    }

    @objc private func scanAction() {
        _ = scanMusicDirectory(silent: false)
        if currentPage == .playlist {
            tableView.reloadData()
            updateEmptyHint()
        }
    }

    @objc private func clearPlaylist() {
        if player.playlist.isEmpty {
            showAlert("清空播放列表", "播放列表已经是空的")
            return
        }
        showConfirm("清空播放列表", "确定清空播放列表吗？（不会删除音乐文件）", okTitle: "清空") { [weak self] in
            self?.player.removeAllTracks()
            self?.tableView.reloadData()
            self?.updateEmptyHint()
        }
    }

    // MARK: - 文档选择器

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        switch pickerMode {
        case .pickUpload:
            uploadFile = urls.first
            uploadStatus = ""
            if currentPage == .upload { tableView.reloadData() }
        case .addFolder:
            if let dir = urls.first {
                importFolder(dir)
            }
        case .addMusic:
            importAudioFiles(urls)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        // 用户取消，无需处理
    }

    private func uniqueDestination(_ dir: URL, _ fileName: String) -> URL {
        var candidate = dir.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        let stem = Utilities.stemOf(fileName)
        let ext = Utilities.extOf(fileName)
        var n = 1
        while true {
            let name = ext.isEmpty ? "\(stem)_\(n)" : "\(stem)_\(n).\(ext)"
            candidate = dir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    private func copyImportedFile(_ src: URL, into dir: URL) -> URL? {
        let accessed = src.startAccessingSecurityScopedResource()
        defer { if accessed { src.stopAccessingSecurityScopedResource() } }
        let dest = uniqueDestination(dir, src.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: src, to: dest)
            return dest
        } catch {
            return nil
        }
    }

    private func importAudioFiles(_ urls: [URL]) {
        let dir = Utilities.musicDir()
        var added: [Track] = []
        var failed = 0
        for url in urls {
            if !Utilities.isSupportedAudioName(url.lastPathComponent) { continue }
            if let dest = copyImportedFile(url, into: dir) {
                added.append(Track.fromLocalFile(dest.path))
            } else {
                failed += 1
            }
        }
        player.addTracks(added, autoplayIfEmpty: true)
        settings.lastDir = dir.path
        if currentPage == .playlist {
            tableView.reloadData()
            updateEmptyHint()
        }
        if failed > 0 {
            showAlert("添加音乐", "已加入 \(added.count) 首，\(failed) 个文件复制失败。")
        } else {
            showStatusText("已加入 \(added.count) 首音乐到 Documents/Music")
        }
    }

    private func importFolder(_ dir: URL) {
        let accessed = dir.startAccessingSecurityScopedResource()
        defer { if accessed { dir.stopAccessingSecurityScopedResource() } }
        let destDir = Utilities.musicDir()
        var added: [Track] = []
        var failed = 0
        var found: [URL] = []
        if let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles]) {
            for case let url as URL in en {
                if Utilities.isSupportedAudioName(url.lastPathComponent) {
                    found.append(url)
                }
            }
        }
        found.sort { $0.path < $1.path }
        for url in found {
            if let dest = copyImportedFile(url, into: destDir) {
                added.append(Track.fromLocalFile(dest.path))
            } else {
                failed += 1
            }
        }
        player.addTracks(added, autoplayIfEmpty: true)
        settings.lastDir = dir.path
        if currentPage == .playlist {
            tableView.reloadData()
            updateEmptyHint()
        }
        showAlert("添加文件夹", "找到 \(found.count) 个音频，已复制 \(added.count) 首到应用 Music 目录" + (failed > 0 ? "，\(failed) 个失败。" : "。") + "\n\n提示：音乐已复制进应用资料库，原文件夹以后移动也不影响播放。")
    }

    // MARK: - 歌词页操作

    @objc private func openMaker() {
        let vc = LyricMakerViewController()
        let nav = UINavigationController(rootViewController: vc)
        present(nav, animated: true, completion: nil)
    }

    @objc private func refreshLyrics() {
        player.reloadLyricsForCurrent()
        showStatusText("已刷新歌词")
    }

    @objc private func openVersions() {
        guard let t = player.currentTrack else {
            showAlert("歌词版本", "当前没有播放歌曲")
            return
        }
        guard t.isOnlineTrack, !t.onlineTrackId.isEmpty else {
            showAlert("歌词版本", "只有在线曲目支持服务器歌词版本（本地曲目请使用“制作器”或同名 .lrc）。")
            return
        }
        showStatusText("正在获取歌词版本…")
        let tid = t.onlineTrackId
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let versions = try self.player.online.lyricVersions(trackId: tid)
                DispatchQueue.main.async {
                    if versions.isEmpty {
                        self.showAlert("歌词版本", "服务器上还没有该曲目的歌词版本，可以使用“上传”提交第一份歌词。")
                    } else {
                        self.showVersions(versions, trackId: tid, trackTitle: t.displayTitle)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.showAlert("歌词版本", "获取失败：" + error.localizedDescription)
                }
            }
        }
    }

    private func showVersions(_ versions: [LyricVersion], trackId: String, trackTitle: String) {
        let sheet = UIAlertController(title: "歌词版本 · " + trackTitle,
                                      message: "点选一个版本即使用该版本（默认版本由服务器按赞多优先返回）",
                                      preferredStyle: .actionSheet)
        for v in versions {
            let title = "使用：\(v.displayLine())"
            sheet.addAction(UIAlertAction(title: title, style: .default, handler: { [weak self] _ in
                self?.useLyricVersion(v, trackId: trackId)
            }))
        }
        if let first = versions.first {
            sheet.addAction(UIAlertAction(title: "👍 点赞第一项（\(first.author.isEmpty ? "匿名" : first.author)，当前 \(first.likes) 赞）", style: .default, handler: { [weak self] _ in
                self?.likeLyricVersion(first, trackId: trackId, trackTitle: trackTitle)
            }))
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(sheet, animated: true, completion: nil)
    }

    private func useLyricVersion(_ v: LyricVersion, trackId: String) {
        showStatusText("正在读取版本歌词…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let text = self.player.online.lyricContent(trackId: trackId, versionId: v.id)
            DispatchQueue.main.async {
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.showAlert("歌词版本", "读取该版本歌词失败或内容为空")
                    return
                }
                let who = v.author.isEmpty ? "匿名" : v.author
                self.player.applyLyricsText(text, sourceName: "在线歌词 · " + who)
                self.showStatusText("已切换到 \(who) 的歌词版本")
                if self.currentPage == .lyrics {
                    self.updateLyricsHeader()
                    self.tableView.reloadData()
                }
            }
        }
    }

    private func likeLyricVersion(_ v: LyricVersion, trackId: String, trackTitle: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let likes = try self.player.online.likeLyrics(trackId: trackId, versionId: v.id)
                let versions = (try? self.player.online.lyricVersions(trackId: trackId)) ?? []
                DispatchQueue.main.async {
                    self.showStatusText("已点赞，当前 \(likes) 赞")
                    if !versions.isEmpty {
                        self.showVersions(versions, trackId: trackId, trackTitle: trackTitle)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.showAlert("点赞失败", error.localizedDescription)
                }
            }
        }
    }

    @objc private func openUploadLyrics() {
        guard let t = player.currentTrack else {
            showAlert("上传歌词", "当前没有播放歌曲")
            return
        }
        guard t.isOnlineTrack, !t.onlineTrackId.isEmpty else {
            showAlert("上传歌词", "只有在线曲目可以上传歌词到服务器（需要曲目 ID）。")
            return
        }
        let content = player.lyrics.rawText
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showAlert("上传歌词", "当前没有歌词内容可上传。可以用“制作器”制作并保存后再上传。")
            return
        }
        let preview = content.count > 80 ? String(content.prefix(80)) + "…" : content
        showConfirm("上传歌词", "曲目：\(t.displayTitle)\n将上传当前歌词（\(content.count) 字）：\n\(preview)", okTitle: "上传") { [weak self] in
            self?.doUploadLyrics(trackId: t.onlineTrackId, content: content)
        }
    }

    private func doUploadLyrics(trackId: String, content: String) {
        showStatusText("正在上传歌词…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                try self.player.online.uploadLyrics(trackId: trackId, content: content)
                DispatchQueue.main.async {
                    let alert = UIAlertController(title: "上传歌词", message: "上传成功，已作为新的歌词版本保存。", preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
                    self.present(alert, animated: true, completion: nil)
                    self.showStatusText("歌词上传成功")
                }
            } catch {
                DispatchQueue.main.async {
                    self.showAlert("上传歌词失败", error.localizedDescription)
                }
            }
        }
    }

    // MARK: - 曲库页操作

    @objc private func refreshLibrary() {
        if !player.online.isConfigured {
            showAlert("在线曲库", "请先在“设置”中填写服务器地址。")
            return
        }
        showStatusText("正在加载曲库…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let list = try self.player.online.library()
                DispatchQueue.main.async {
                    self.libraryAll = list
                    self.libraryPage = 0
                    self.rebuildActions()
                    self.tableView.reloadData()
                    self.updateEmptyHint()
                    self.showStatusText("曲库共 \(list.count) 首")
                }
            } catch {
                DispatchQueue.main.async {
                    self.showAlert("加载曲库失败", error.localizedDescription)
                    self.showStatusText("加载曲库失败")
                }
            }
        }
    }

    @objc private func prevLibraryPage() {
        if libraryPage > 0 {
            libraryPage -= 1
            rebuildActions()
            tableView.reloadData()
            tableView.setContentOffset(.zero, animated: false)
        }
    }

    @objc private func nextLibraryPage() {
        if (libraryPage + 1) * libraryPageSize < libraryAll.count {
            libraryPage += 1
            rebuildActions()
            tableView.reloadData()
            tableView.setContentOffset(.zero, animated: false)
        }
    }

    // MARK: - 搜索页操作

    @objc private func doSearch() {
        searchField.resignFirstResponder()
        let q = Utilities.trim(searchField.text ?? "")
        if q.isEmpty {
            showAlert("搜索", "请输入歌名或歌手关键词")
            return
        }
        if !player.online.isConfigured {
            showAlert("搜索", "请先在“设置”中填写服务器地址。")
            return
        }
        showStatusText("正在搜索…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let list = try self.player.online.search(q)
                DispatchQueue.main.async {
                    self.searchResults = list
                    self.selectedSearchIndex = list.isEmpty ? -1 : 0
                    self.tableView.reloadData()
                    self.updateEmptyHint()
                    self.showStatusText("搜索到 \(list.count) 首")
                }
            } catch {
                DispatchQueue.main.async {
                    self.showAlert("搜索失败", error.localizedDescription)
                }
            }
        }
    }

    @objc private func streamSelected() {
        guard selectedSearchIndex >= 0 && selectedSearchIndex < searchResults.count else {
            showAlert("流式播放", "请先在搜索结果中点选一首歌")
            return
        }
        let ot = searchResults[selectedSearchIndex]
        player.playStream(ot)
        showStatusText("流式播放：" + ot.title)
    }

    @objc private func downloadSelected() {
        guard selectedSearchIndex >= 0 && selectedSearchIndex < searchResults.count else {
            showAlert("下载", "请先在搜索结果中点选一首歌")
            return
        }
        if !player.online.isConfigured {
            showAlert("下载", "请先在“设置”中填写服务器地址。")
            return
        }
        let ot = searchResults[selectedSearchIndex]
        showStatusText("正在下载：" + ot.title)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let file = try self.player.online.downloadTrack(ot, reuseCache: true)
                DispatchQueue.main.async {
                    var t = Track.fromOnline(ot, serverUrl: self.player.online.server)
                    t.path = file.lastPathComponent
                    self.player.addTracks([t], autoplayIfEmpty: false)
                    if self.currentPage == .playlist {
                        self.tableView.reloadData()
                        self.updateEmptyHint()
                    }
                    self.showStatusText("已下载并加入列表：" + ot.title)
                }
            } catch {
                DispatchQueue.main.async {
                    self.showAlert("下载失败", error.localizedDescription)
                }
            }
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        doSearch()
        return true
    }

    // MARK: - 上传页操作

    @objc private func pickUploadFile() {
        pickerMode = .pickUpload
        let picker = UIDocumentPickerViewController(documentTypes: ["public.audio"], in: .import)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        present(picker, animated: true, completion: nil)
    }

    @objc private func submitUpload() {
        guard let file = uploadFile else {
            showAlert("上传音乐", "请先点击“选择文件”选择一个音频文件。")
            return
        }
        if !player.online.isConfigured {
            showAlert("上传音乐", "请先在“设置”中填写服务器地址。")
            return
        }
        if !player.online.isLoggedIn {
            showAlert("上传音乐", "请先在“设置”中登录后再上传。")
            return
        }
        if uploadInProgress { return }
        uploadInProgress = true
        uploadStatus = "上传中…"
        if currentPage == .upload { tableView.reloadData() }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                try self.player.online.uploadTrack(file)
                DispatchQueue.main.async {
                    self.uploadInProgress = false
                    self.uploadStatus = "已提交，等待管理员审核"
                    if self.currentPage == .upload { self.tableView.reloadData() }
                    self.showStatusText("已提交上传，等待审核")
                }
            } catch {
                DispatchQueue.main.async {
                    self.uploadInProgress = false
                    self.uploadStatus = "上传失败：" + error.localizedDescription
                    if self.currentPage == .upload { self.tableView.reloadData() }
                    self.showAlert("上传失败", error.localizedDescription)
                }
            }
        }
    }

    // MARK: - 插件页操作

    @objc private func refreshPlugins() {
        pluginManager.refreshFiles()
        tableView.reloadData()
        updateEmptyHint()
        showStatusText("插件列表已刷新")
    }

    @objc private func loadPluginsWithWarning() {
        pluginManager.refreshFiles()
        if pluginManager.pluginFiles.isEmpty {
            showAlert("加载插件", "plugins 目录下没有 .js 插件。\n把插件脚本放入“文件”App → MAKASOUNDER → plugins 后刷新列表。")
            return
        }
        let names = pluginManager.pluginFiles.map { $0.lastPathComponent }.joined(separator: "、")
        showConfirm("⚠️ 安全警告",
                    "即将加载以下插件脚本：\n\(names)\n\n插件由第三方编写，将以与 MAKASOUNDER 相同的权限运行，可能读取或修改你的文件、播放列表，或访问网络。请只加载你信任的插件。\n\n继续加载吗？",
                    okTitle: "继续加载") { [weak self] in
            guard let self = self else { return }
            self.pluginManager.unloadAll()
            let log = self.pluginManager.loadAll()
            self.tableView.reloadData()
            self.updateEmptyHint()
            self.showAlert("插件加载结果", log.isEmpty ? "没有可加载的插件" : log)
        }
    }

    @objc private func pluginsHelp() {
        let msg = """
        插件为第三方代码，与主程序同进程、同权限运行，加载前会显示安全警告。由于 iOS 不允许应用在运行时加载任意原生动态库，本项目使用系统自带的 JavaScriptCore 实现轻量插件：Documents/plugins/*.js。

        插件可用的主机 API（全局对象 host）：
        • host.playPause()：播放/暂停
        • host.next() / host.prev()：下一首/上一首（手动顺序）
        • host.playIndex(i)：播放列表第 i 首
        • host.seek(seconds)：跳转到指定秒
        • host.status(text)：在界面显示提示
        • host.playlistCount() / host.currentIndex()
        • host.trackTitle() / host.trackArtist()
        • host.addButton(title)：注册按钮，显示在主界面底部插件栏

        插件可选实现：
        var pluginName = "示例";
        function init() { host.addButton("示例按钮"); }
        function onButton(index) { host.status("来自插件"); }
        function shutdown() {}

        示例：在 plugins 目录创建 hello.js，内容：
        var pluginName = "Hello";
        function init() { host.addButton("打个招呼"); }
        function onButton(index) { host.status("你好，来自插件！"); }
        刷新列表后点击“加载全部插件”，确认安全警告即可在底部看到按钮。
        """
        showAlert("插件说明", msg)
    }

    @objc private func onPluginButton(_ sender: UIButton) {
        let idx = sender.tag
        guard idx >= 0 && idx < pluginManager.buttons.count else { return }
        pluginManager.invokeButton(pluginManager.buttons[idx])
    }
}
