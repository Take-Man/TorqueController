import AppKit
import Foundation
import Testing
import TorqueEngine
@testable import TorqueController

@MainActor @Test func valuesAreSavedAndReportedAsChanges() {
    let settings = makeSettings()
    let model = makeModel(settings)
    var changes: [SettingsModel.Change] = []
    model.onChange = { changes.append($0) }

    model.setOpacity(0.5, of: .flick)
    model.setScale(1.3, of: .qwerty)
    model.ripples = false
    model.keepsInScreen = false
    model.setCorner(.topLeft, enabled: true)
    model.setCorner(.bottomRight, enabled: false)
    model.dwell = 1.5
    model.flickAutoShow = false
    model.flickAutoHide = true
    model.enablesElectronApps = false
    model.mirrorsCandidates = false

    #expect(changes == [.opacity, .layout, .ripples, .layout, .corners, .corners, .dwell, .focusPolicy, .focusPolicy, .electronApps, .mirrorsCandidates])
    // 保存先は今までの UserDefaults のキーのまま
    let restored = PanelSettings(defaults: settings.defaults)
    #expect(restored.opacity(of: .flick) == 0.5)
    #expect(restored.scale(of: .qwerty) == 1.3)
    #expect(!restored.ripples)
    #expect(!restored.keepsInScreen)
    #expect(restored.corners == [.topLeft])
    #expect(restored.dwell == 1.5)
    #expect(settings.defaults.object(forKey: "flickAutoShow") as? Bool == false)
    #expect(settings.defaults.bool(forKey: "flickAutoHide"))
    #expect(settings.defaults.object(forKey: "enableElectronApps") as? Bool == false)
    #expect(!restored.mirrorsCandidates)

    let reopened = makeModel(restored)
    #expect(reopened.opacity(of: .flick) == 0.5)
    #expect(reopened.corners == [.topLeft])
    #expect(!reopened.flickAutoShow)
}

@MainActor @Test func cornersCanBeCleared() {
    let model = makeModel()
    model.setCorner(.bottomRight, enabled: false)
    #expect(model.corners.isEmpty)
    #expect(makeModel(model.store).corners.isEmpty)
}

@MainActor @Test func resetPositionsForgetsSavedOrigins() {
    let settings = makeSettings()
    settings.setOrigin(NSPoint(x: 10, y: 20), of: .compact)
    let model = makeModel(settings)
    var changes: [SettingsModel.Change] = []
    model.onChange = { changes.append($0) }
    model.resetPositions()
    #expect(settings.origin(of: .compact) == nil)
    #expect(changes == [.layout])
}

@MainActor @Test func gripMenuAndModelStayInSync() throws {
    let delegate = AppDelegate(model: makeModel())
    let menu = delegate.makePanelMenu(for: .compact)
    let opacity = try #require(menu.items.first { $0.title == "不透明度" }?.submenu)
    let index = try #require(opacity.items.firstIndex { $0.title == "75%" })
    opacity.performActionForItem(at: index)
    #expect(delegate.model.opacity(of: .compact) == 0.75)

    // 設定画面からの変更は、次に開く持ち手のメニューの印になる
    delegate.model.setScale(1.5, of: .compact)
    let scale = try #require(delegate.makePanelMenu(for: .compact).items.first { $0.title == "倍率" }?.submenu)
    #expect(scale.items.filter { $0.state == .on }.map(\.title) == ["150%"])
}

@MainActor @Test func changesAreAppliedToPanels() throws {
    let delegate = AppDelegate(model: makeModel())
    let learningURL = makeShortcutsURL().deletingLastPathComponent().appendingPathComponent("learning.json")
    delegate.setUpPanels(converter: nil, learningURL: learningURL)
    let flick = try #require(delegate.flickPanel)
    let compact = try #require(delegate.compactPanel)
    defer {
        flick.setVisible(false)
        compact.setPanelsVisible(false)
        compact.panel.orderOut(nil)
    }
    let model = delegate.model

    model.setOpacity(0.5, of: .flick)
    #expect(flick.panel.alphaValue == 0.5)
    model.setOpacity(0.75, of: .qwerty)
    #expect(compact.qwerty.panel.alphaValue == 0.75)

    let width = compact.panel.frame.width
    model.setScale(2, of: .compact)
    #expect(compact.panel.frame.width == width * 2)

    model.ripples = false
    #expect(flick.panel.rippleView?.isEnabled == false)
    #expect(compact.panel.rippleView?.isEnabled == false)

    model.mirrorsCandidates = false
    #expect(!flick.mirrorsCandidates)

    model.flickAutoShow = false
    model.flickAutoHide = true
    #expect(!delegate.focusPolicy.autoShow)
    #expect(delegate.focusPolicy.autoHide)

    model.enablesElectronApps = false
    #expect(!delegate.focusMonitor.enablesElectronApps)

    model.setCorner(.topLeft, enabled: true)
    model.dwell = 2
    #expect(delegate.cornerMonitor.corners == [.topLeft, .bottomRight])
    #expect(delegate.cornerMonitor.dwellDuration == 2)
}

@MainActor @Test func shortcutEditsAreSavedAndValidated() throws {
    let url = makeShortcutsURL()
    let model = makeModel(shortcutsURL: url)
    var changes: [SettingsModel.Change] = []
    model.onChange = { changes.append($0) }
    #expect(model.shortcuts.map(\.text) == Shortcut.defaults)

    #expect(model.addShortcut(Shortcut(modifiers: [.shift, .command], key: .character("4"))) == .duplicate)
    #expect(model.addShortcut(Shortcut(modifiers: [], key: .character("k"))) == .noModifier)
    #expect(changes.isEmpty)

    #expect(model.addShortcut(Shortcut(modifiers: [.command], key: .named(.escape))) == nil)
    model.removeShortcuts(at: [0])
    model.moveShortcuts(from: [model.shortcuts.count - 1], to: 0)
    #expect(changes == [.shortcuts, .shortcuts, .shortcuts])
    #expect(model.shortcuts.first?.label == "⌘⎋")
    #expect(ShortcutStore.load(from: url) == model.shortcuts)

    model.resetShortcuts()
    #expect(ShortcutStore.load(from: url).map(\.text) == Shortcut.defaults)
}

@MainActor @Test func loginItemIsOffByDefaultAndReportsFailures() {
    let item = FakeLoginItem()
    let model = makeModel(loginItem: item)
    #expect(!model.launchesAtLogin)
    model.setLaunchesAtLogin(true)
    #expect(model.launchesAtLogin)
    model.setLaunchesAtLogin(false)
    #expect(!model.launchesAtLogin)

    item.failure = CocoaError(.featureUnsupported)
    model.setLaunchesAtLogin(true)
    #expect(!model.launchesAtLogin)
    #expect(model.loginError != nil)
}

@MainActor @Test func learningCountAndClearGoThroughFlickPanel() throws {
    let url = makeShortcutsURL().deletingLastPathComponent().appendingPathComponent("learning.json")
    var learning = LearningModel()
    learning.record(reading: "きょう", surface: "今日")
    learning.record(reading: "あした", surface: "明日")
    try learning.save(to: url)

    let delegate = AppDelegate(model: makeModel())
    delegate.setUpPanels(converter: nil, learningURL: url)
    defer {
        delegate.flickPanel?.setVisible(false)
        delegate.compactPanel?.setPanelsVisible(false)
        delegate.compactPanel?.panel.orderOut(nil)
    }
    #expect(delegate.model.learningCount == 2)
    delegate.model.clearLearning()
    #expect(delegate.model.learningCount == 0)
    #expect(try LearningModel.load(from: url).entryCount == 0)
}
