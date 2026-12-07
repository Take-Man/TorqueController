import AppKit
import TorqueEngine

/// 倍率と不透明度のメニュー項目が持つ値。
private final class PanelChoice {
    let panel: PanelID
    let value: CGFloat

    init(panel: PanelID, value: CGFloat) {
        self.panel = panel
        self.value = value
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private lazy var statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private static let keyboardGap = Theme.Space.panelGap
    private static let qwertyLift = Theme.Space.qwertyLift
    private(set) var flickPanel: FlickPanel?
    private(set) var compactPanel: CompactPanel?
    private var permissionTimer: Timer?
    let focusMonitor = FocusMonitor()
    private(set) var focusPolicy = FocusPolicy()
    private var isDictionaryLoaded = false
    let model: SettingsModel
    private var settings: PanelSettings { model.store }
    let cornerMonitor = CornerMonitor()
    private var arePanelsVisible = true
    private lazy var settingsWindow = SettingsWindowController(model: model)

    init(model: SettingsModel) {
        self.model = model
        super.init()
        model.onChange = { [weak self] change in self?.apply(change) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        FloatingPanel.onRightClick = { [weak self] event, view in self?.showAppMenu(event, in: view) }

        setUpPanels(converter: loadConverter(), learningURL: LearningModel.defaultURL)
        cornerMonitor.onTrigger = { [weak self] in self?.togglePanels() }
        cornerMonitor.start()
        noticeHotCornerConflictOnce()

        focusMonitor.onObserve = { [weak self] kind, elementChanged in
            guard let self, self.focusPolicy.observe(kind: kind, elementChanged: elementChanged) else { return }
            self.applyFocusPolicy()
        }
        focusMonitor.start()

        // 未許可なら、初回だけ macOS の許可ダイアログを出す
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshPermissionState()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                (NSApp.delegate as? AppDelegate)?.refreshPermissionState()
            }
        }
    }

    /// パネルを作り、保存した設定を反映して出す。監視はまだ始めない。
    func setUpPanels(converter: Converter?, learningURL: URL) {
        focusPolicy.autoShow = model.flickAutoShow
        focusPolicy.autoHide = model.flickAutoHide

        let origin = FlickPanel.initialOrigin()
        let flickPanel = FlickPanel(
            origin: NSPoint(x: origin.x + CompactPanel.width + Self.keyboardGap, y: origin.y),
            converter: converter,
            learningURL: learningURL
        )
        flickPanel.onMoved = { [weak self] origin in self?.settings.setOrigin(origin, of: .flick) }
        flickPanel.onGripClicked = { [weak self] view in self?.showPanelMenu(for: .flick, from: view) }
        flickPanel.constrain = { [weak self] origin in self?.constrained(origin, of: .flick) ?? origin }
        flickPanel.mirrorsCandidates = model.mirrorsCandidates
        flickPanel.onLearningChanged = { [weak self] in self?.model.refreshLearningCount() }
        flickPanel.show()
        self.flickPanel = flickPanel
        model.countLearning = { [weak flickPanel] in flickPanel?.learningCount ?? 0 }
        model.eraseLearning = { [weak flickPanel] in try flickPanel?.clearLearning() }
        model.refreshLearningCount()

        let compactPanel = CompactPanel(
            origin: origin,
            qwertyOrigin: NSPoint(x: origin.x, y: origin.y + FlickPanel.panelHeight + Self.qwertyLift),
            shortcuts: model.shortcuts
        )
        compactPanel.onToggleFlick = { [weak self] in
            self?.focusPolicy.userToggledFlick()
            self?.applyFocusPolicy()
        }
        compactPanel.onMoved = { [weak self] panel, origin in self?.settings.setOrigin(origin, of: panel) }
        compactPanel.onGripClicked = { [weak self] panel, view in self?.showPanelMenu(for: panel, from: view) }
        compactPanel.constrain = { [weak self] panel, origin in self?.constrained(origin, of: panel) ?? origin }
        compactPanel.show()
        self.compactPanel = compactPanel
        applyLayout()
        applyOpacity()
        applyRipples()
        applyFocusPolicy()

        cornerMonitor.corners = model.corners
        cornerMonitor.dwellDuration = model.dwell
        focusMonitor.enablesElectronApps = model.enablesElectronApps
    }

    /// 設定の変更をパネルに反映する。
    private func apply(_ change: SettingsModel.Change) {
        switch change {
        case .corners: cornerMonitor.corners = model.corners
        case .dwell: cornerMonitor.dwellDuration = model.dwell
        case .layout: applyLayout()
        case .opacity: applyOpacity()
        case .ripples: applyRipples()
        case .focusPolicy:
            focusPolicy.autoShow = model.flickAutoShow
            focusPolicy.autoHide = model.flickAutoHide
        case .electronApps: focusMonitor.enablesElectronApps = model.enablesElectronApps
        case .mirrorsCandidates: flickPanel?.mirrorsCandidates = model.mirrorsCandidates
        case .shortcuts: compactPanel?.setShortcuts(model.shortcuts)
        }
    }

    private func applyFocusPolicy() {
        let isSecure = focusPolicy.kind == .secure
        // 隠すときの変換の終了で記録しないよう、先に切り替える
        flickPanel?.setSecureFocused(isSecure)
        flickPanel?.setVisible(arePanelsVisible && focusPolicy.flickVisible)
        compactPanel?.setFlickVisible(focusPolicy.flickVisible)
        compactPanel?.setSecureFocused(isSecure)
    }

    /// 保存した位置と倍率でパネルを置く。動かしていないパネルは、倍率に合わせた初期位置に置く。
    private func applyLayout() {
        guard let compactPanel, let flickPanel else { return }
        let base = FlickPanel.initialOrigin()
        let screens = NSScreen.screens.map(\.frame)

        func origin(_ panel: PanelID, size: NSSize, fallback: NSPoint) -> NSPoint {
            let scale = model.scale(of: panel)
            var result = fallback
            if let saved = settings.origin(of: panel) {
                let frame = NSRect(origin: saved, size: NSSize(width: size.width * scale, height: size.height * scale))
                if PanelSettings.isReachable(frame, screens: screens) {
                    result = saved
                }
            }
            return constrained(result, of: panel)
        }

        let compactScale = model.scale(of: .compact)
        let flickScale = model.scale(of: .flick)
        let compactOrigin = origin(.compact, size: NSSize(width: CompactPanel.width, height: CompactPanel.height), fallback: base)
        compactPanel.setPlacement(origin: compactOrigin, scale: compactScale)

        let flickOrigin = origin(
            .flick,
            size: NSSize(width: FlickPanel.panelWidth, height: FlickPanel.panelHeight),
            fallback: NSPoint(x: compactOrigin.x + CompactPanel.width * compactScale + Self.keyboardGap, y: compactOrigin.y)
        )
        flickPanel.setPlacement(origin: flickOrigin, scale: flickScale)

        let top = max(compactOrigin.y + CompactPanel.height * compactScale, flickOrigin.y + FlickPanel.panelHeight * flickScale)
        let qwertyOrigin = origin(
            .qwerty,
            size: compactPanel.qwertyLogicalSize,
            fallback: NSPoint(x: compactOrigin.x, y: top + Self.qwertyLift * flickScale)
        )
        compactPanel.setQwertyPlacement(origin: qwertyOrigin, scale: model.scale(of: .qwerty))
    }

    /// 設定が有効なら、パネルとガイドが画面に収まる位置に直す。
    private func constrained(_ origin: NSPoint, of panel: PanelID) -> NSPoint {
        guard model.keepsInScreen, let compactPanel, let flickPanel else { return origin }
        let scale = model.scale(of: panel)
        let logical: CGRect
        switch panel {
        case .compact: logical = compactPanel.logicalExtent
        case .flick: logical = flickPanel.logicalExtent
        case .qwerty: logical = CGRect(origin: .zero, size: compactPanel.qwertyLogicalSize)
        }
        let extent = CGRect(x: logical.minX * scale, y: logical.minY * scale, width: logical.width * scale, height: logical.height * scale)
        let location = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main
        guard let bounds = screen?.frame else { return origin }
        return PanelSettings.clampedOrigin(origin, extent: extent, bounds: bounds)
    }

    private func applyOpacity() {
        compactPanel?.setOpacity(model.opacity(of: .compact))
        compactPanel?.qwerty.setOpacity(model.opacity(of: .qwerty))
        flickPanel?.setOpacity(model.opacity(of: .flick))
    }

    private func applyRipples() {
        compactPanel?.setRipplesEnabled(model.ripples)
        flickPanel?.setRipplesEnabled(model.ripples)
    }

    private func showPanelMenu(for panel: PanelID, from view: NSView) {
        makePanelMenu(for: panel).popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
    }

    /// 持ち手のクリックで開く、そのパネル専用のメニュー。
    func makePanelMenu(for panel: PanelID) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(makeOpacityItem("不透明度", for: panel))
        menu.addItem(makeScaleItem("倍率", for: panel))
        return menu
    }

    /// メニューバーのアイコンが隠れていても、右クリックから同じメニューを使えるようにする。
    private func showAppMenu(_ event: NSEvent, in view: NSView) {
        makeAppMenu().popUp(positioning: nil, at: view.convert(event.locationInWindow, from: nil), in: view)
    }

    /// メニューバーと同じ、アプリ全体のメニュー。
    func makeAppMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menuNeedsUpdate(menu)
        return menu
    }

    private func makeScaleItem(_ title: String, for panel: PanelID) -> NSMenuItem {
        makeSubmenu(title, PanelSettings.scaleChoices.map { value in
            (Self.percent(value), PanelChoice(panel: panel, value: value), model.scale(of: panel) == value)
        }, action: #selector(selectScale(_:)))
    }

    private func makeOpacityItem(_ title: String, for panel: PanelID) -> NSMenuItem {
        makeSubmenu(title, PanelSettings.opacityChoices.map { value in
            (Self.percent(value), PanelChoice(panel: panel, value: value), model.opacity(of: panel) == value)
        }, action: #selector(selectOpacity(_:)))
    }

    private static func percent(_ value: CGFloat) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private func togglePanels() {
        arePanelsVisible.toggle()
        compactPanel?.setPanelsVisible(arePanelsVisible)
        applyFocusPolicy()
    }

    /// macOS のホットコーナーと同じ隅だと両方が反応するので、初回に一度だけ案内する。
    private func noticeHotCornerConflictOnce() {
        guard !settings.hotCornerNoticeShown else { return }
        settings.hotCornerNoticeShown = true
        let dock = UserDefaults(suiteName: "com.apple.dock")
        // 値が 1 以下なら、その隅に動作は割り当てられていない
        let conflicts = model.corners.filter { (dock?.integer(forKey: $0.hotCornerKey) ?? 0) > 1 }
        guard !conflicts.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "ホットコーナーと重なっています"
        let names = conflicts.map(\.label).joined(separator: "、")
        alert.informativeText = "\(names)の隅には macOS のホットコーナーが設定されています。隅にカーソルを置くと両方が反応します。TorqueController の設定の「一般」か、システム設定のホットコーナーで、別の隅に変えてください。"
        NSApp.activate()
        alert.runModal()
    }

    private func loadConverter() -> Converter? {
        guard let url = Bundle.main.url(forResource: "torque", withExtension: "dict"),
              let dictionary = try? TorqueDictionary(contentsOf: url)
        else { return nil }
        isDictionaryLoaded = true
        return Converter(dictionary: dictionary, learning: loadLearning())
    }

    /// 壊れた学習ファイルは上書きせず、別名で残して空から始める。
    private func loadLearning() -> LearningModel {
        let url = LearningModel.defaultURL
        guard FileManager.default.fileExists(atPath: url.path) else { return LearningModel() }
        do {
            return try LearningModel.load(from: url)
        } catch {
            NSLog("学習ファイルを読めません: %@", String(describing: error))
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("broken"))
            return LearningModel()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // 問題があるときだけ、先頭に出す
        let isTrusted = AXIsProcessTrusted()
        if !isTrusted {
            addActionItem(to: menu, "アクセシビリティを許可…", #selector(openAccessibilitySettings))
        }
        if !isDictionaryLoaded {
            addInfoItem(to: menu, "辞書を読み込めません(変換不可)")
        }
        if !isTrusted || !isDictionaryLoaded {
            menu.addItem(.separator())
        }

        addActionItem(to: menu, arePanelsVisible ? "全パネルを隠す" : "全パネルを表示", #selector(togglePanelsFromMenu))
        addActionItem(to: menu, "波紋", #selector(toggleRipples)).state = model.ripples ? .on : .off
        menu.addItem(.separator())
        addActionItem(to: menu, "設定…", #selector(openSettings))
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "TorqueController を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
    }

    @discardableResult
    private func addActionItem(to menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    private func makeSubmenu(_ title: String, _ items: [(String, Any, Bool)], action: Selector) -> NSMenuItem {
        let submenu = NSMenu()
        for (label, value, isOn) in items {
            let item = NSMenuItem(title: label, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = isOn ? .on : .off
            submenu.addItem(item)
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    @objc private func togglePanelsFromMenu() {
        togglePanels()
    }

    @objc private func selectScale(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? PanelChoice else { return }
        model.setScale(choice.value, of: choice.panel)
    }

    @objc private func selectOpacity(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? PanelChoice else { return }
        model.setOpacity(choice.value, of: choice.panel)
    }

    @objc private func toggleRipples() {
        model.ripples.toggle()
    }

    @objc func openSettings() {
        model.refreshLoginStatus()
        model.refreshLearningCount()
        settingsWindow.show()
    }

    private func addInfoItem(to menu: NSMenu, _ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    private func refreshPermissionState() {
        let trusted = AXIsProcessTrusted()
        flickPanel?.setEnabled(trusted)
        compactPanel?.setEnabled(trusted)
        statusItem.button?.image = trusted
            ? Self.menuBarIcon
            : NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "TorqueController")
    }

    /// .app の外の実行ファイルにはリソースがないので、記号で代える。
    private static let menuBarIcon: NSImage? = {
        guard let image = Bundle.main.image(forResource: "MenuBarIcon") else {
            return NSImage(systemSymbolName: "keyboard", accessibilityDescription: "TorqueController")
        }
        image.isTemplate = true
        image.accessibilityDescription = "TorqueController"
        return image
    }()

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
