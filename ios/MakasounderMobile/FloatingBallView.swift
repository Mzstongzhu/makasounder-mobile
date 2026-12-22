import UIKit

/// 应用内悬浮歌词球：参照实现 ui_float.cpp / Android 版 FloatingBallController.java 的理念。
///  - 置顶小窗，拖到屏幕边缘松手后约 240ms 缓动收成圆形封面球（贴边缩略）；
///  - 点击球临时展开数秒后自动缩回；拖拽时保持展开；
///  - 长按弹出菜单（收起/展开、贴边缩略开关、重置位置、返回主界面）。
///
/// 说明：iOS 不允许普通应用在其他 App 之上绘制系统级悬浮窗（不同于 Android 的
/// SYSTEM_ALERT_WINDOW），因此悬浮球在本应用窗口内生效；全局控制由锁屏/控制中心的
/// “正在播放”（MPNowPlayingInfoCenter + MPRemoteCommandCenter）承担。
final class FloatingBallView: UIView, UIGestureRecognizerDelegate {

    private let settings = Settings.shared
    private let player = PlayerEngine.shared

    private let compactSize: CGFloat = 64
    private let expandedW: CGFloat = 320
    private let expandedH: CGFloat = 112
    private let edgeMargin: CGFloat = 8
    private let peekDuration: TimeInterval = 4.5

    private let coverView = UIImageView()
    private let infoPanel = UIView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let lyricLabel = UILabel()
    private let prevButton = UIButton(type: .custom)
    private let playButton = UIButton(type: .custom)
    private let nextButton = UIButton(type: .custom)

    private(set) var compactNow: Bool = true
    private var animating: Bool = false
    private var compactOrigin: CGPoint = .zero
    private var peekTimer: Timer?
    private var dragStartOrigin: CGPoint = .zero
    private var didDrag: Bool = false
    private weak var host: UIViewController?

    // MARK: - 构造

    init(host: UIViewController) {
        super.init(frame: CGRect(x: 0, y: 0, width: expandedW, height: expandedH))
        self.host = host
        compactNow = settings.floatCompact
        backgroundColor = .clear
        layer.cornerRadius = 20
        layer.masksToBounds = true
        backgroundColor = UIColor(white: 0.08, alpha: 0.88)
        layer.borderWidth = 1
        layer.borderColor = UIColor(white: 1.0, alpha: 0.18).cgColor

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = UIColor(white: 0.25, alpha: 1)
        addSubview(coverView)

        infoPanel.backgroundColor = .clear
        addSubview(infoPanel)

        titleLabel.textColor = .white
        titleLabel.font = UIFont.boldSystemFont(ofSize: 15)
        titleLabel.lineBreakMode = .byTruncatingTail
        infoPanel.addSubview(titleLabel)

        artistLabel.textColor = UIColor(white: 0.82, alpha: 1)
        artistLabel.font = UIFont.systemFont(ofSize: 12)
        artistLabel.lineBreakMode = .byTruncatingTail
        infoPanel.addSubview(artistLabel)

        lyricLabel.textColor = UIColor(red: 0.45, green: 0.85, blue: 1.0, alpha: 1)
        lyricLabel.font = UIFont.systemFont(ofSize: 12)
        lyricLabel.lineBreakMode = .byTruncatingTail
        infoPanel.addSubview(lyricLabel)

        configureButton(prevButton, title: "◀◀")
        configureButton(playButton, title: "▶")
        configureButton(nextButton, title: "▶▶")
        prevButton.addTarget(self, action: #selector(onPrev), for: .touchUpInside)
        playButton.addTarget(self, action: #selector(onPlay), for: .touchUpInside)
        nextButton.addTarget(self, action: #selector(onNext), for: .touchUpInside)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = self
        addGestureRecognizer(pan)

        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        longPress.minimumPressDuration = 0.55
        longPress.delegate = self
        addGestureRecognizer(longPress)

        addSubviewToWindowIfPossible()
        placeInitial()
        refreshFromPlayer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        peekTimer?.invalidate()
    }

    private func configureButton(_ b: UIButton, title: String) {
        b.setTitle(title, for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        b.backgroundColor = UIColor(white: 1.0, alpha: 0.14)
        b.layer.cornerRadius = 14
        infoPanel.addSubview(b)
    }

    // MARK: - 挂载与初始位置

    private func addSubviewToWindowIfPossible() {
        guard let window = host?.view.window ?? UIApplication.shared.windows.first else { return }
        window.addSubview(self)
    }

    private func placeInitial() {
        guard let bounds = currentBounds() else { return }
        let safeTop: CGFloat = 80
        if settings.hasFloatPos {
            compactOrigin = CGPoint(x: CGFloat(settings.floatX), y: CGFloat(settings.floatY))
        } else {
            compactOrigin = CGPoint(x: bounds.width - compactSize - edgeMargin, y: safeTop)
        }
        clampOrigin(&compactOrigin, size: CGSize(width: compactSize, height: compactSize))
        if compactNow {
            frame = CGRect(origin: compactOrigin, size: CGSize(width: compactSize, height: compactSize))
            applySubviews(compact: true, size: frame.size, radius: compactSize / 2)
        } else {
            let origin = expandedOrigin(from: compactOrigin, bounds: bounds)
            frame = CGRect(origin: origin, size: CGSize(width: expandedW, height: expandedH))
            applySubviews(compact: false, size: frame.size, radius: 20)
        }
    }

    /// 屏幕旋转/尺寸变化时由主界面调用，保证悬浮球仍在屏幕内。
    func handleBoundsChange() {
        guard let bounds = currentBounds() else { return }
        if animating { return }
        if compactNow {
            clampOrigin(&compactOrigin, size: CGSize(width: compactSize, height: compactSize))
            frame = CGRect(origin: compactOrigin, size: CGSize(width: compactSize, height: compactSize))
            applySubviews(compact: true, size: frame.size, radius: compactSize / 2)
        } else {
            var o = frame.origin
            clampOrigin(&o, size: CGSize(width: expandedW, height: expandedH))
            frame = CGRect(origin: o, size: CGSize(width: expandedW, height: expandedH))
            applySubviews(compact: false, size: frame.size, radius: 20)
        }
        _ = bounds
    }

    private func currentBounds() -> CGRect? {
        if let w = window ?? UIApplication.shared.windows.first {
            return w.bounds
        }
        return nil
    }

    private func clampOrigin(_ origin: inout CGPoint, size: CGSize) {
        guard let bounds = currentBounds() else { return }
        let maxX = max(edgeMargin, bounds.width - size.width - edgeMargin)
        let maxY = max(edgeMargin, bounds.height - size.height - edgeMargin)
        origin.x = min(max(edgeMargin, origin.x), maxX)
        origin.y = min(max(edgeMargin, origin.y), maxY)
    }

    /// 由贴边后的紧凑位置推导展开时的位置（保持贴边一侧不越界）。
    private func expandedOrigin(from compactOrigin: CGPoint, bounds: CGRect) -> CGPoint {
        let onRightHalf = compactOrigin.x + compactSize / 2 > bounds.width / 2
        var x = onRightHalf ? bounds.width - expandedW - edgeMargin : edgeMargin
        var y = compactOrigin.y + compactSize / 2 - expandedH / 2
        if x < edgeMargin { x = edgeMargin }
        y = min(max(edgeMargin, y), max(edgeMargin, bounds.height - expandedH - edgeMargin))
        return CGPoint(x: x, y: y)
    }

    private func collapsedOrigin(fromExpandedOrigin origin: CGPoint, bounds: CGRect) -> CGPoint {
        let onRightHalf = origin.x + expandedW / 2 > bounds.width / 2
        let x = onRightHalf ? bounds.width - compactSize - edgeMargin : edgeMargin
        var y = origin.y + expandedH / 2 - compactSize / 2
        y = min(max(edgeMargin, y), max(edgeMargin, bounds.height - compactSize - edgeMargin))
        return CGPoint(x: x, y: y)
    }

    // MARK: - 布局与 240ms 缓动动画

    private func applySubviews(compact: Bool, size: CGSize, radius: CGFloat) {
        layer.cornerRadius = radius
        if compact {
            coverView.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            coverView.layer.cornerRadius = size.width / 2
            infoPanel.alpha = 0
        } else {
            coverView.frame = CGRect(x: 10, y: 10, width: size.height - 20, height: size.height - 20)
            coverView.layer.cornerRadius = (size.height - 20) / 2
            infoPanel.alpha = 1
            let panelW = size.width - 92
            infoPanel.frame = CGRect(x: 82, y: 0, width: panelW, height: size.height)
            titleLabel.frame = CGRect(x: 0, y: 8, width: panelW, height: 20)
            artistLabel.frame = CGRect(x: 0, y: 29, width: panelW, height: 16)
            lyricLabel.frame = CGRect(x: 0, y: 49, width: panelW, height: 17)
            let btnW: CGFloat = 56
            let btnH: CGFloat = 28
            let gap: CGFloat = 14
            let totalW = btnW * 3 + gap * 2
            let startX = (size.width - totalW) / 2
            let btnY = size.height - btnH - 8
            prevButton.frame = CGRect(x: startX, y: btnY, width: btnW, height: btnH)
            playButton.frame = CGRect(x: startX + btnW + gap, y: btnY, width: btnW, height: btnH)
            nextButton.frame = CGRect(x: startX + (btnW + gap) * 2, y: btnY, width: btnW, height: btnH)
        }
    }

    private func animateTo(compact: Bool, origin targetOrigin: CGPoint, persist: Bool, completion: (() -> Void)? = nil) {
        if animating {
            completion?()
            return
        }
        animating = true
        compactNow = compact
        let endSize = compact ? CGSize(width: compactSize, height: compactSize)
                             : CGSize(width: expandedW, height: expandedH)
        let endFrame = CGRect(origin: targetOrigin, size: endSize)
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: {
            self.frame = endFrame
            self.applySubviews(compact: compact, size: endSize, radius: compact ? self.compactSizeRadius() : 20)
        }, completion: { _ in
            self.animating = false
            if compact {
                self.compactOrigin = targetOrigin
            }
            if persist {
                self.persistPosition()
            }
            completion?()
        })
    }

    private func compactSizeRadius() -> CGFloat {
        return compactSize / 2
    }

    private func persistPosition() {
        let origin = compactNow ? frame.origin : collapsedOrigin(fromExpandedOrigin: frame.origin, bounds: currentBounds() ?? frame)
        settings.hasFloatPos = true
        settings.floatX = Double(origin.x)
        settings.floatY = Double(origin.y)
        settings.floatCompact = compactNow
    }

    // MARK: - 交互

    @objc private func onTap(_ gesture: UITapGestureRecognizer) {
        if didDrag {
            didDrag = false
            return
        }
        if compactNow {
            peekExpand()
        }
    }

    /// 临时展开数秒（对应桌面版悬停临时展开 / 移开缩回）。
    func peekExpand() {
        guard compactNow, let bounds = currentBounds() else { return }
        peekTimer?.invalidate()
        let origin = expandedOrigin(from: compactOrigin, bounds: bounds)
        animateTo(compact: false, origin: origin, persist: false)
        if settings.peekOnHover {
            let timer = Timer(timeInterval: peekDuration, repeats: false) { [weak self] _ in
                self?.collapseBack()
            }
            RunLoop.main.add(timer, forMode: .common)
            peekTimer = timer
        }
    }

    /// 收回为贴边缩略球（用户触摸按钮/拖动后延迟执行，避免打断操作）。
    func collapseBack(after delay: TimeInterval = 0) {
        peekTimer?.invalidate()
        peekTimer = nil
        guard !compactNow else { return }
        let action = { [weak self] in
            guard let self = self else { return }
            guard let bounds = self.currentBounds() else { return }
            if self.settings.snapEnabled {
                let origin = self.collapsedOrigin(fromExpandedOrigin: self.frame.origin, bounds: bounds)
                self.animateTo(compact: true, origin: origin, persist: true)
            } else {
                // 不贴边缩略：保持展开，仅保存位置
                self.persistPosition()
            }
        }
        if delay <= 0 {
            action()
        } else {
            let timer = Timer(timeInterval: delay, repeats: false) { _ in action() }
            RunLoop.main.add(timer, forMode: .common)
            peekTimer = timer
        }
    }

    @objc private func onPan(_ gesture: UIPanGestureRecognizer) {
        guard let bounds = currentBounds() else { return }
        switch gesture.state {
        case .began:
            peekTimer?.invalidate()
            peekTimer = nil
            didDrag = true
            dragStartOrigin = frame.origin
        case .changed:
            let t = gesture.translation(in: superview)
            var newFrame = self.frame
            newFrame.origin.x = dragStartOrigin.x + t.x
            newFrame.origin.y = dragStartOrigin.y + t.y
            var o = newFrame.origin
            clampOrigin(&o, size: newFrame.size)
            self.frame = CGRect(origin: o, size: newFrame.size)
        case .ended, .cancelled, .failed:
            let velocity = gesture.velocity(in: superview)
            if settings.snapEnabled {
                // 贴边缩略：以滑动速度方向决定贴左/贴右，松手后 240ms 收成圆形封面球
                let towardRight: Bool
                if abs(velocity.x) > 150 {
                    towardRight = velocity.x > 0
                } else {
                    towardRight = frame.midX > bounds.width / 2
                }
                var y = frame.midY - compactSize / 2
                y = min(max(edgeMargin, y), max(edgeMargin, bounds.height - compactSize - edgeMargin))
                let x = towardRight ? bounds.width - compactSize - edgeMargin : edgeMargin
                let target = CGPoint(x: x, y: y)
                animateTo(compact: true, origin: target, persist: true)
            } else {
                compactNow = false
                var o = frame.origin
                clampOrigin(&o, size: frame.size)
                frame = CGRect(origin: o, size: frame.size)
                applySubviews(compact: false, size: frame.size, radius: 20)
                persistPosition()
            }
        default:
            break
        }
    }

    @objc private func onLongPress(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began {
            showMenu()
        }
    }

    private func showMenu() {
        peekTimer?.invalidate()
        guard let host = host else { return }
        let sheet = UIAlertController(title: "悬浮歌词球", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: compactNow ? "展开面板" : "收起为贴边球", style: .default) { [weak self] _ in
            guard let self = self, let bounds = self.currentBounds() else { return }
            if self.compactNow {
                let origin = self.expandedOrigin(from: self.compactOrigin, bounds: bounds)
                self.animateTo(compact: false, origin: origin, persist: true)
            } else {
                let origin = self.collapsedOrigin(fromExpandedOrigin: self.frame.origin, bounds: bounds)
                if self.settings.snapEnabled {
                    self.animateTo(compact: true, origin: origin, persist: true)
                } else {
                    self.compactOrigin = origin
                    self.animateTo(compact: true, origin: origin, persist: true)
                }
            }
        })
        let snapTitle = settings.snapEnabled ? "关闭“贴边缩略”" : "开启“贴边缩略”"
        sheet.addAction(UIAlertAction(title: snapTitle, style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.settings.snapEnabled = !self.settings.snapEnabled
            if !self.settings.snapEnabled && self.compactNow {
                self.peekTimer?.invalidate()
                if let bounds = self.currentBounds() {
                    let origin = self.expandedOrigin(from: self.compactOrigin, bounds: bounds)
                    self.animateTo(compact: false, origin: origin, persist: true)
                }
            }
        })
        sheet.addAction(UIAlertAction(title: "重置位置到右上角", style: .default) { [weak self] _ in
            guard let self = self, let bounds = self.currentBounds() else { return }
            let target = CGPoint(x: bounds.width - self.compactSize - self.edgeMargin, y: 96)
            if self.compactNow {
                self.animateTo(compact: true, origin: target, persist: true)
            } else {
                self.compactOrigin = target
                let origin = self.expandedOrigin(from: target, bounds: bounds)
                self.animateTo(compact: false, origin: origin, persist: true)
            }
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: { [weak self] _ in
            if self?.compactNow == false { self?.collapseBack(after: 0.2) }
        }))
        // iPad 兼容：actionSheet 需要 sourceView
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = self
            pop.sourceRect = bounds
        }
        host.present(sheet, animated: true, completion: nil)
    }

    @objc private func onPrev() {
        player.playPrev()
        refreshFromPlayer()
        scheduleCollapseIfPeeking()
    }

    @objc private func onPlay() {
        player.togglePlayPause()
        refreshFromPlayer()
        scheduleCollapseIfPeeking()
    }

    @objc private func onNext() {
        player.playNext()
        refreshFromPlayer()
        scheduleCollapseIfPeeking()
    }

    private func scheduleCollapseIfPeeking() {
        if !compactNow && peekTimer != nil {
            collapseBack(after: peekDuration)
        }
    }

    // MARK: - 刷新显示

    func refreshFromPlayer() {
        titleLabel.text = player.currentTrack?.displayTitle ?? "未播放"
        artistLabel.text = player.currentTrack?.displayArtist ?? ""
        lyricLabel.text = player.lyrics.currentLine(at: player.position)?.text ?? ""
        playButton.setTitle(player.isPlaying ? "II" : "▶", for: .normal)
        if let art = player.artwork {
            coverView.image = art
        } else {
            coverView.image = UIImage(named: "placeholder")
        }
        if player.isLoadingTrack {
            lyricLabel.text = "加载中…"
        }
    }

    func updateLyricLine(_ text: String) {
        lyricLabel.text = text
    }

    func setVisible(_ visible: Bool) {
        isHidden = !visible
    }

    // MARK: - UIGestureRecognizerDelegate

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UITapGestureRecognizer || gestureRecognizer is UILongPressGestureRecognizer {
            let p = gestureRecognizer.location(in: self)
            if !compactNow {
                for b in [prevButton, playButton, nextButton] {
                    if b.frame.contains(convert(p, to: infoPanel)) {
                        return false
                    }
                }
            }
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UIPanGestureRecognizer || otherGestureRecognizer is UIPanGestureRecognizer {
            return gestureRecognizer is UITapGestureRecognizer || otherGestureRecognizer is UITapGestureRecognizer
        }
        return false
    }
}
