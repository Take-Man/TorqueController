import AppKit
import Observation
import ServiceManagement

/// ログイン時の起動。テストで差し替える。
@MainActor
protocol LoginItem {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

/// このアプリ自身をログイン項目にする。
struct MainAppLoginItem: LoginItem {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// 設定の値を1か所で持つ。設定画面、メニュー、持ち手のメニューは全てここを読み書きするので、表示が常に一致する。
/// 値は今までの保存先(UserDefaults、shortcuts.json、learning.json)にそのまま書き、変えたことを onChange で伝える。
@MainActor
@Observable
final class SettingsModel {
    /// 変わった値の種類。受け取った側がパネルに反映する。
    enum Change: Equatable {
        case corners, dwell, layout, opacity, ripples, focusPolicy, electronApps, mirrorsCandidates, shortcuts
    }

    @ObservationIgnored let store: PanelSettings
    @ObservationIgnored let shortcutsURL: URL
    @ObservationIgnored private let loginItem: LoginItem
    @ObservationIgnored var onChange: ((Change) -> Void)?
    /// 学習の件数を数える。変換を持つフリックパネルができてから差し込む。
    @ObservationIgnored var countLearning: () -> Int = { 0 }
    /// 学習を全て消す。
    @ObservationIgnored var eraseLearning: () throws -> Void = {}

    init(store: PanelSettings, shortcutsURL: URL = ShortcutStore.defaultURL, loginItem: LoginItem = MainAppLoginItem()) {
        self.store = store
        self.shortcutsURL = shortcutsURL
        self.loginItem = loginItem
        corners = store.corners
        dwell = store.dwell
        ripples = store.ripples
        keepsInScreen = store.keepsInScreen
        flickAutoShow = store.flickAutoShow
        flickAutoHide = store.flickAutoHide
        enablesElectronApps = store.enablesElectronApps
        mirrorsCandidates = store.mirrorsCandidates
        scales = Dictionary(uniqueKeysWithValues: PanelID.allCases.map { ($0, store.scale(of: $0)) })
        opacities = Dictionary(uniqueKeysWithValues: PanelID.allCases.map { ($0, store.opacity(of: $0)) })
        shortcuts = ShortcutStore.load(from: shortcutsURL)
        loginStatus = loginItem.status
    }

    // MARK: - 一般

    var corners: Set<ScreenCorner> {
        didSet { store.corners = corners; onChange?(.corners) }
    }

    var dwell: TimeInterval {
        didSet { store.dwell = dwell; onChange?(.dwell) }
    }

    func setCorner(_ corner: ScreenCorner, enabled: Bool) {
        if enabled {
            corners.insert(corner)
        } else {
            corners.remove(corner)
        }
    }

    private(set) var loginStatus: SMAppService.Status
    /// ログイン時の起動を切り替えられなかったときの説明。
    private(set) var loginError: String?

    var launchesAtLogin: Bool { loginStatus == .enabled }

    func setLaunchesAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled {
                try loginItem.register()
            } else {
                try loginItem.unregister()
            }
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = loginItem.status
    }

    /// システム設定の「ログイン項目」で変えられることがあるので、設定画面を開くたびに読み直す。
    func refreshLoginStatus() {
        loginStatus = loginItem.status
    }

    // MARK: - パネル

    private(set) var scales: [PanelID: CGFloat]
    private(set) var opacities: [PanelID: CGFloat]

    func scale(of panel: PanelID) -> CGFloat {
        scales[panel] ?? 1
    }

    func setScale(_ scale: CGFloat, of panel: PanelID) {
        store.setScale(scale, of: panel)
        scales[panel] = store.scale(of: panel)
        onChange?(.layout)
    }

    func opacity(of panel: PanelID) -> CGFloat {
        opacities[panel] ?? 1
    }

    func setOpacity(_ opacity: CGFloat, of panel: PanelID) {
        store.setOpacity(opacity, of: panel)
        opacities[panel] = store.opacity(of: panel)
        onChange?(.opacity)
    }

    var ripples: Bool {
        didSet { store.ripples = ripples; onChange?(.ripples) }
    }

    var keepsInScreen: Bool {
        didSet { store.keepsInScreen = keepsInScreen; onChange?(.layout) }
    }

    func resetPositions() {
        for panel in PanelID.allCases {
            store.setOrigin(nil, of: panel)
        }
        onChange?(.layout)
    }

    // MARK: - フリック

    var flickAutoShow: Bool {
        didSet { store.flickAutoShow = flickAutoShow; onChange?(.focusPolicy) }
    }

    var flickAutoHide: Bool {
        didSet { store.flickAutoHide = flickAutoHide; onChange?(.focusPolicy) }
    }

    var enablesElectronApps: Bool {
        didSet { store.enablesElectronApps = enablesElectronApps; onChange?(.electronApps) }
    }

    var mirrorsCandidates: Bool {
        didSet { store.mirrorsCandidates = mirrorsCandidates; onChange?(.mirrorsCandidates) }
    }

    // MARK: - ショートカット

    private(set) var shortcuts: [Shortcut]
    /// shortcuts.json に書けなかったときの説明。
    private(set) var shortcutSaveError: String?

    /// 追加できないときは理由を返し、何も変えない。
    @discardableResult
    func addShortcut(_ shortcut: Shortcut) -> ShortcutStore.AddError? {
        if let problem = ShortcutStore.problem(adding: shortcut, to: shortcuts) {
            return problem
        }
        shortcuts.append(shortcut)
        shortcutsChanged()
        return nil
    }

    func removeShortcuts(at offsets: IndexSet) {
        shortcuts.remove(atOffsets: offsets)
        shortcutsChanged()
    }

    func moveShortcuts(from source: IndexSet, to destination: Int) {
        shortcuts.move(fromOffsets: source, toOffset: destination)
        shortcutsChanged()
    }

    func resetShortcuts() {
        shortcuts = ShortcutStore.parse(Shortcut.defaults)
        shortcutsChanged()
    }

    private func shortcutsChanged() {
        do {
            try ShortcutStore.save(shortcuts, to: shortcutsURL)
            shortcutSaveError = nil
        } catch {
            shortcutSaveError = error.localizedDescription
        }
        onChange?(.shortcuts)
    }

    // MARK: - 学習

    private(set) var learningCount = 0
    private(set) var learningError: String?

    func refreshLearningCount() {
        learningCount = countLearning()
    }

    func clearLearning() {
        do {
            try eraseLearning()
            learningError = nil
        } catch {
            learningError = error.localizedDescription
        }
        refreshLearningCount()
    }
}
