import UIKit

/// 原生“歌词制作器”：第一遍边听边逐行输入歌词，第二遍回到开头逐行打轴。
/// 参照实现 ui_main.cpp 的 MakerDialogProc（与 Android 版 LyricMakerActivity 对应）：
///  - 添加行录入歌词（按行拆分）；
///  - “打轴”把当前播放时间写入选中行并自动跳到下一行；
///  - 支持拖动进度条、撤销、删除、双击已打轴行试听、保存 LRC（含未打轴行与覆盖确认）。
final class LyricMakerViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    private struct MakerLine {
        var ms: Int
        var text: String
    }

    private let player = PlayerEngine.shared
    private var lines: [MakerLine] = []
    private var undoStack: [(Int, Int)] = []
    private var selected: Int = -1
    private var lastTapIndex: Int = -1
    private var lastTapTime: TimeInterval = 0
    private var seeking: Bool = false

    private let timeLabel = UILabel()
    private let slider = UISlider()
    private let infoLabel = UILabel()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let textView = UITextView()
    private let playButton = UIButton(type: .system)
    private var timer: Timer?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "歌词制作器"
        view.backgroundColor = .white
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))

        timeLabel.font = UIFont.systemFont(ofSize: 15)
        timeLabel.text = "0:00 / 0:00"
        view.addSubview(timeLabel)

        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.addTarget(self, action: #selector(sliderTouchDown), for: .touchDown)
        slider.addTarget(self, action: #selector(sliderValueChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(sliderTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        view.addSubview(slider)

        infoLabel.font = UIFont.systemFont(ofSize: 12)
        infoLabel.textColor = .darkGray
        infoLabel.numberOfLines = 0
        view.addSubview(infoLabel)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 44
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "line")
        view.addSubview(tableView)

        textView.font = UIFont.systemFont(ofSize: 15)
        textView.layer.borderColor = UIColor(white: 0.8, alpha: 1).cgColor
        textView.layer.borderWidth = 1
        textView.layer.cornerRadius = 6
        textView.text = ""
        view.addSubview(textView)

        let row1 = UIStackView(arrangedSubviews: [
            makeButton("添加行", #selector(addLines)),
            makeButton("打轴", #selector(tapLine)),
            makeButton("从头开始", #selector(startSecondPass))
        ])
        row1.axis = .horizontal
        row1.distribution = .fillEqually
        row1.spacing = 4
        view.addSubview(row1)

        playButton.setTitle("播放", for: .normal)
        playButton.titleLabel?.font = UIFont.systemFont(ofSize: 13)
        playButton.addTarget(self, action: #selector(togglePlay), for: .touchUpInside)
        let row2 = UIStackView(arrangedSubviews: [
            playButton,
            makeButton("撤销", #selector(undoLast)),
            makeButton("删除", #selector(deleteSelected)),
            makeButton("保存 LRC", #selector(saveLrc))
        ])
        row2.axis = .horizontal
        row2.distribution = .fillEqually
        row2.spacing = 4
        view.addSubview(row2)

        loadInitialLines()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let t = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
            self?.updateTime()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
        timer = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = view.safeAreaInsets.top
        let bottom = view.bounds.height - view.safeAreaInsets.bottom
        let w = view.bounds.width
        var y = top + 8
        timeLabel.frame = CGRect(x: 12, y: y, width: w - 24, height: 22)
        y += 24
        slider.frame = CGRect(x: 12, y: y, width: w - 24, height: 30)
        y += 34
        infoLabel.frame = CGRect(x: 12, y: y, width: w - 24, height: 20)
        y += 22
        let rowH: CGFloat = 40
        let inputH: CGFloat = 76
        let tableH = max(80, bottom - y - inputH - rowH * 2 - 20)
        tableView.frame = CGRect(x: 0, y: y, width: w, height: tableH)
        y += tableH + 4
        textView.frame = CGRect(x: 12, y: y, width: w - 24, height: inputH)
        y += inputH + 6
        var foundFirst: UIStackView? = nil
        var foundSecond: UIStackView? = nil
        for sub in view.subviews {
            guard let sv = sub as? UIStackView else { continue }
            if sv.arrangedSubviews.first === playButton { foundSecond = sv }
            else { foundFirst = sv }
        }
        foundFirst?.frame = CGRect(x: 8, y: y, width: w - 16, height: rowH)
        foundSecond?.frame = CGRect(x: 8, y: y + rowH + 4, width: w - 16, height: rowH)
    }

    private func makeButton(_ title: String, _ action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    @objc private func close() {
        dismiss(animated: true, completion: nil)
    }

    // MARK: - 数据

    private func loadInitialLines() {
        lines = player.lyrics.lines.map { MakerLine(ms: $0.timeMs, text: $0.text) }
        undoStack = []
        selected = lines.isEmpty ? -1 : 0
        refreshList()
    }

    private func assignedCount() -> Int {
        return lines.filter { $0.ms >= 0 }.count
    }

    private func refreshList() {
        tableView.reloadData()
        infoLabel.text = "已录入 \(lines.count) 行 · 已打轴 \(assignedCount()) 行"
        if selected >= 0 && selected < lines.count {
            tableView.selectRow(at: IndexPath(row: selected, section: 0), animated: false, scrollPosition: .none)
            let target = max(0, selected - 4)
            if target < lines.count {
                tableView.scrollToRow(at: IndexPath(row: target, section: 0), at: .top, animated: false)
            }
        }
    }

    private func updateTime() {
        let dur = player.duration
        if player.isLoadingTrack || dur <= 0 {
            if player.currentTrack == nil {
                timeLabel.text = "请先播放歌曲，再打轴"
                playButton.setTitle("播放", for: .normal)
            }
            if dur <= 0 && player.currentTrack == nil { return }
        }
        let pos = player.position
        if !seeking {
            timeLabel.text = Utilities.formatTime(pos) + " / " + Utilities.formatTime(dur)
            if dur > 0 {
                slider.value = Float(max(0, min(1, pos / dur)))
            }
        }
        playButton.setTitle(player.isPlaying ? "暂停" : "播放", for: .normal)
    }

    private func toast(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    // MARK: - 进度条

    @objc private func sliderTouchDown() {
        seeking = true
    }

    @objc private func sliderValueChanged() {
        if seeking && player.duration > 0 {
            let sec = player.duration * Double(slider.value)
            timeLabel.text = Utilities.formatTime(sec) + " / " + Utilities.formatTime(player.duration)
        }
    }

    @objc private func sliderTouchUp() {
        seeking = false
        if player.duration > 0 {
            player.seek(to: player.duration * Double(slider.value))
        }
    }

    // MARK: - 第一遍：添加行 / 第二遍：打轴

    @objc private func addLines() {
        let value = textView.text ?? ""
        if value.isEmpty { textView.becomeFirstResponder(); toast("请先输入歌词行"); return }
        let parts = value.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var added = 0
        for part in parts {
            let t = Utilities.trim(part)
            if t.isEmpty { continue }
            lines.append(MakerLine(ms: -1, text: t))
            added += 1
        }
        if added == 0 {
            toast("请先输入歌词行")
            return
        }
        selected = lines.count - 1
        textView.text = ""
        refreshList()
    }

    @objc private func tapLine() {
        if player.currentTrack == nil {
            toast("请先播放歌曲，再按当前时间打轴")
            return
        }
        if lines.isEmpty {
            toast("请先输入歌词行")
            return
        }
        if selected < 0 || selected >= lines.count { selected = 0 }
        undoStack.append((selected, lines[selected].ms))
        lines[selected].ms = Int(player.position * 1000.0 + 0.5)
        if selected + 1 < lines.count { selected += 1 }
        refreshList()
    }

    @objc private func startSecondPass() {
        if player.currentTrack == nil {
            toast("请先播放歌曲，再从头开始打轴")
            return
        }
        if lines.isEmpty {
            toast("请先输入歌词行")
            return
        }
        player.seek(to: 0.0)
        if !player.isPlaying { player.togglePlayPause() }
        var first = 0
        for i in 0..<lines.count {
            if lines[i].ms < 0 { first = i; break }
        }
        selected = first
        refreshList()
    }

    @objc private func togglePlay() {
        player.togglePlayPause()
        updateTime()
    }

    @objc private func undoLast() {
        if undoStack.isEmpty {
            toast("没有可撤销的打轴")
            return
        }
        let last = undoStack.removeLast()
        if last.0 >= 0 && last.0 < lines.count {
            lines[last.0].ms = last.1
            selected = last.0
            refreshList()
        }
    }

    @objc private func deleteSelected() {
        if selected < 0 || selected >= lines.count {
            toast("请先选中一行")
            return
        }
        lines.remove(at: selected)
        undoStack = []
        if lines.isEmpty { selected = -1 }
        else if selected >= lines.count { selected = lines.count - 1 }
        refreshList()
    }

    // MARK: - 保存 LRC

    @objc private func saveLrc() {
        guard let track = player.currentTrack else {
            toast("当前没有播放歌曲")
            return
        }
        let assigned = assignedCount()
        if assigned == 0 {
            let alert = UIAlertController(title: "保存 LRC", message: "还没有打轴的歌词行。请先完成第二遍打轴。", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
            present(alert, animated: true, completion: nil)
            return
        }
        let unassigned = lines.count - assigned
        if unassigned > 0 {
            let alert = UIAlertController(title: "保存 LRC",
                                          message: "还有 \(unassigned) 行没有时间轴，保存时会忽略这些行。继续吗？",
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
            alert.addAction(UIAlertAction(title: "保存", style: .default, handler: { [weak self] _ in
                self?.checkOverwriteAndSave(track)
            }))
            present(alert, animated: true, completion: nil)
        } else {
            checkOverwriteAndSave(track)
        }
    }

    private func lrcTargetExists(_ track: Track) -> Bool {
        if !track.isOnlineTrack && !track.path.isEmpty {
            var p = track.path
            if p.hasPrefix("file://") { p = String(p.dropFirst(7)) }
            let audio = URL(fileURLWithPath: p)
            let sibling = audio.deletingLastPathComponent().appendingPathComponent(Utilities.stemOf(audio.lastPathComponent) + ".lrc")
            if FileManager.default.fileExists(atPath: sibling.path) { return true }
        }
        let name = Utilities.stemOf(track.isOnlineTrack ? track.displayTitle : Utilities.fileNameOf(track.path))
        let appLrc = Utilities.lyricsDir().appendingPathComponent(name + ".lrc")
        return FileManager.default.fileExists(atPath: appLrc.path)
    }

    private func checkOverwriteAndSave(_ track: Track) {
        if lrcTargetExists(track) {
            let alert = UIAlertController(title: "保存 LRC", message: "同名 LRC 已存在，要覆盖吗？", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
            alert.addAction(UIAlertAction(title: "覆盖", style: .default, handler: { [weak self] _ in
                self?.doSave()
            }))
            present(alert, animated: true, completion: nil)
        } else {
            doSave()
        }
    }

    private func doSave() {
        var sb = ""
        for l in lines {
            if l.ms < 0 { continue }
            sb += LrcParser.formatTimestamp(l.ms) + l.text + "\r\n"
        }
        if let saved = player.saveLrc(sb) {
            player.reloadLyricsForCurrent()
            let alert = UIAlertController(title: "保存 LRC", message: "已保存：" + saved.path, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
            present(alert, animated: true, completion: nil)
        } else {
            let alert = UIAlertController(title: "保存 LRC", message: "保存失败：无法写入歌词文件", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
            present(alert, animated: true, completion: nil)
        }
    }

    // MARK: - UITableView

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return lines.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "line", for: indexPath)
        cell.textLabel?.numberOfLines = 1
        if indexPath.row < lines.count {
            let l = lines[indexPath.row]
            let stamp = LrcParser.formatTimestamp(l.ms)
            let text = l.text.isEmpty ? "（空行）" : l.text
            cell.textLabel?.text = "\(stamp)  \(text)"
            cell.textLabel?.font = UIFont.systemFont(ofSize: 14)
            cell.textLabel?.textColor = l.ms >= 0 ? .black : UIColor(white: 0.5, alpha: 1)
            if indexPath.row == selected {
                cell.backgroundColor = UIColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 0.18)
            } else {
                cell.backgroundColor = .white
            }
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let now = Date().timeIntervalSince1970
        let doubleTap = indexPath.row == lastTapIndex && (now - lastTapTime) < 0.45
        lastTapTime = now
        lastTapIndex = indexPath.row
        selected = indexPath.row
        refreshList()
        if doubleTap && indexPath.row < lines.count && lines[indexPath.row].ms >= 0 {
            player.seek(to: Double(lines[indexPath.row].ms) / 1000.0)
            if !player.isPlaying { player.togglePlayPause() }
        }
    }
}
