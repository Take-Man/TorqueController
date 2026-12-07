import Foundation
import ServiceManagement
@testable import TorqueController

/// テストごとに空の UserDefaults を使う。
func makeSettings() -> PanelSettings {
    let name = "torque-test-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return PanelSettings(defaults: defaults)
}

/// 一時フォルダの shortcuts.json の置き場所。ファイルはまだない。
func makeShortcutsURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("torque-test-\(UUID().uuidString)")
        .appendingPathComponent("shortcuts.json")
}

/// ログイン項目の登録を記録するだけの代役。
@MainActor final class FakeLoginItem: LoginItem {
    var status: SMAppService.Status = .notRegistered
    var failure: Error?

    func register() throws {
        if let failure { throw failure }
        status = .enabled
    }

    func unregister() throws {
        if let failure { throw failure }
        status = .notRegistered
    }
}

@MainActor func makeModel(_ settings: PanelSettings = makeSettings(), shortcutsURL: URL = makeShortcutsURL(), loginItem: LoginItem = FakeLoginItem()) -> SettingsModel {
    SettingsModel(store: settings, shortcutsURL: shortcutsURL, loginItem: loginItem)
}
