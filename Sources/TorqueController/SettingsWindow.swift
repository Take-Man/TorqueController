import AppKit
import SwiftUI

/// macOS 標準の形(上にタブ)の設定ウィンドウ。開くときはアプリを前面にし、閉じたら直前に前面だったアプリに戻す。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?

    init(model: SettingsModel) {
        self.model = model
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // 閉じる前に別のアプリへ移っていれば、そちらを優先する
        defer { previousApp = nil }
        guard NSApp.isActive, let previousApp, !previousApp.isTerminated else { return }
        previousApp.activate()
    }

    private func makeWindow() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: tab.view(model: model))
            host.sizingOptions = .preferredContentSize
            host.title = tab.title
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }
}

enum SettingsTab: CaseIterable {
    case general, panels, flick, shortcuts, learning

    var title: String {
        switch self {
        case .general: "一般"
        case .panels: "パネル"
        case .flick: "フリック"
        case .shortcuts: "ショートカット"
        case .learning: "学習"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .panels: "rectangle.3.group"
        case .flick: "square.grid.3x3"
        case .shortcuts: "command"
        case .learning: "character.book.closed"
        }
    }

    @MainActor
    func view(model: SettingsModel) -> AnyView {
        switch self {
        case .general: AnyView(GeneralSettingsView(model: model))
        case .panels: AnyView(PanelSettingsView(model: model))
        case .flick: AnyView(FlickSettingsView(model: model))
        case .shortcuts: AnyView(ShortcutSettingsView(model: model))
        case .learning: AnyView(LearningSettingsView(model: model))
        }
    }
}

private enum Layout {
    static let width: CGFloat = 500
}

private func percent(_ value: CGFloat) -> String {
    "\(Int((value * 100).rounded()))%"
}

private struct GeneralSettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                LabeledContent("オン/オフの隅") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow {
                            cornerToggle(.topLeft)
                            cornerToggle(.topRight)
                        }
                        GridRow {
                            cornerToggle(.bottomLeft)
                            cornerToggle(.bottomRight)
                        }
                    }
                }
                Picker("隅に置く時間", selection: $model.dwell) {
                    ForEach(PanelSettings.dwellChoices, id: \.self) { value in
                        Text(value.formatted(.number.precision(.fractionLength(0...1))) + " 秒").tag(value)
                    }
                }
            } footer: {
                Text("選んだ隅にカーソルを置くと、全パネルを隠す/表示する。隅はいくつ選んでもよく、なしにもできる。")
                    .settingsFootnote()
            }
            Section {
                Toggle("ログイン時に起動", isOn: Binding(
                    get: { model.launchesAtLogin || model.loginStatus == .requiresApproval },
                    set: { model.setLaunchesAtLogin($0) }
                ))
            } footer: {
                if let error = model.loginError {
                    Text("切り替えられませんでした: \(error)").settingsFootnote(error: true)
                } else if model.loginStatus == .requiresApproval {
                    Text("システム設定の「一般 > ログイン項目」で TorqueController を許可すると有効になる。").settingsFootnote()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: Layout.width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cornerToggle(_ corner: ScreenCorner) -> some View {
        Toggle(corner.label, isOn: Binding(
            get: { model.corners.contains(corner) },
            set: { model.setCorner(corner, enabled: $0) }
        ))
        .toggleStyle(.checkbox)
    }
}

private struct PanelSettingsView: View {
    @Bindable var model: SettingsModel
    private let panels: [(PanelID, String)] = [(.compact, "コンパクト"), (.flick, "フリック"), (.qwerty, "QWERTY")]

    var body: some View {
        Form {
            ForEach(panels, id: \.0) { panel, name in
                Section(name) {
                    Picker("不透明度", selection: Binding(
                        get: { model.opacity(of: panel) },
                        set: { model.setOpacity($0, of: panel) }
                    )) {
                        ForEach(PanelSettings.opacityChoices, id: \.self) { Text(percent($0)).tag($0) }
                    }
                    Picker("倍率", selection: Binding(
                        get: { model.scale(of: panel) },
                        set: { model.setScale($0, of: panel) }
                    )) {
                        ForEach(PanelSettings.scaleChoices, id: \.self) { Text(percent($0)).tag($0) }
                    }
                }
            }
            Section {
                Toggle("波紋", isOn: $model.ripples)
                Toggle("画面内に収める", isOn: $model.keepsInScreen)
                LabeledContent("位置") {
                    Button("初期に戻す") { model.resetPositions() }
                }
            } footer: {
                Text("各パネルの持ち手のクリックでも、そのパネルの不透明度と倍率を変えられる。")
                    .settingsFootnote()
            }
        }
        .formStyle(.grouped)
        .frame(width: Layout.width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FlickSettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle("自動で表示", isOn: $model.flickAutoShow)
                Toggle("自動で隠す", isOn: $model.flickAutoHide)
            } footer: {
                Text("文字入力欄にフォーカスしたときにフリックパネルを出し、外れたときに隠す。切替キーでの手動の操作は、次にフォーカスが変わるまで保たれる。")
                    .settingsFootnote()
            }
            Section {
                Toggle("Electron アプリの入力欄も判定する", isOn: $model.enablesElectronApps)
            } footer: {
                Text("Electron で作られたアプリに、入力欄を知らせてもらう設定をする。")
                    .settingsFootnote()
            }
            Section {
                Toggle("隠れる候補を左右反転", isOn: $model.mirrorsCandidates)
            } footer: {
                Text("変換の候補が画面の端で隠れるときに、左へ並べる。")
                    .settingsFootnote()
            }
        }
        .formStyle(.grouped)
        .frame(width: Layout.width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ShortcutSettingsView: View {
    @Bindable var model: SettingsModel
    @State private var modifiers: Set<Modifier> = [.command]
    @State private var key = ShortcutKey.character("a")
    @State private var confirmsReset = false

    private var candidate: Shortcut { Shortcut(modifiers: modifiers, key: key) }

    var body: some View {
        Form {
            Section {
                ForEach(Array(model.shortcuts.enumerated()), id: \.element) { index, shortcut in
                    HStack {
                        Text(shortcut.label)
                            .font(.system(.body, design: .rounded).monospacedDigit())
                        Spacer()
                        Button {
                            model.moveShortcuts(from: [index], to: index - 1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(index == 0)
                        .help("上へ")
                        Button {
                            model.moveShortcuts(from: [index], to: index + 2)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(index == model.shortcuts.count - 1)
                        .help("下へ")
                        Button {
                            model.removeShortcuts(at: [index])
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .help("削除")
                    }
                    .buttonStyle(.borderless)
                }
                .onMove { model.moveShortcuts(from: $0, to: $1) }
            } header: {
                HStack {
                    Text("設定済み")
                    Spacer()
                    Button("初期に戻す…") { confirmsReset = true }
                        .controlSize(.small)
                }
            } footer: {
                Text("この並び順が、修飾キーからドラッグしたときの同心円で英字を置く順になる。")
                    .settingsFootnote()
            }

            Section {
                HStack(spacing: 6) {
                    ForEach(Modifier.menuOrder, id: \.self) { modifier in
                        Toggle(modifier.symbol, isOn: Binding(
                            get: { modifiers.contains(modifier) },
                            set: { isOn in
                                if isOn { modifiers.insert(modifier) } else { modifiers.remove(modifier) }
                            }
                        ))
                        .toggleStyle(.button)
                        .help(modifier.name)
                    }
                    Picker("キー", selection: $key) {
                        ForEach(ShortcutKey.choices, id: \.self) { Text($0.pickerTitle).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    Button("追加") { model.addShortcut(candidate) }
                        .disabled(ShortcutStore.problem(adding: candidate, to: model.shortcuts) != nil)
                }
            } header: {
                Text("追加")
            } footer: {
                switch ShortcutStore.problem(adding: candidate, to: model.shortcuts) {
                case .noModifier:
                    Text("修飾キーを1つ以上選ぶ。").settingsFootnote(error: true)
                case .duplicate:
                    Text("\(candidate.label) はすでにある。").settingsFootnote(error: true)
                case nil:
                    Text("\(candidate.label) を追加する。").settingsFootnote()
                }
                if let error = model.shortcutSaveError {
                    Text("保存できませんでした: \(error)").settingsFootnote(error: true)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: Layout.width, height: 620)
        .confirmationDialog("ショートカットを初期に戻しますか?", isPresented: $confirmsReset) {
            Button("初期に戻す", role: .destructive) { model.resetShortcuts() }
        } message: {
            Text("今の一覧は消え、初期の \(Shortcut.defaults.count) 個に置き換わる。")
        }
    }
}

private struct LearningSettingsView: View {
    @Bindable var model: SettingsModel
    @State private var confirmsClear = false

    var body: some View {
        Form {
            Section {
                LabeledContent("学習データ", value: "\(model.learningCount) 件")
                LabeledContent("消去") {
                    Button("学習データを消去…") { confirmsClear = true }
                        .disabled(model.learningCount == 0)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("変換で選んだ候補の記録(読みと表記の組ごとの回数と、最後に使った日時)。この Mac の中だけに保存している。消すと、候補の順位は辞書どおりに戻る。")
                        .settingsFootnote()
                    if let error = model.learningError {
                        Text("消去できませんでした: \(error)").settingsFootnote(error: true)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: Layout.width)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("学習データを消去しますか?", isPresented: $confirmsClear) {
            Button("消去", role: .destructive) { model.clearLearning() }
        } message: {
            Text("\(model.learningCount) 件の記録を消す。取り消せない。")
        }
    }
}

private extension ShortcutKey {
    /// キーを選ぶ欄での表記。名前のあるキーは名前も添える。
    var pickerTitle: String {
        switch self {
        case .character: label
        case .named(let key):
            switch key {
            case .escape: "⎋ Esc"
            case .delete: "⌫ Delete"
            case .enter: "↩ Return"
            case .tab: "⇥ Tab"
            case .space: "␣ Space"
            case .leftArrow, .rightArrow, .upArrow, .downArrow: label
            }
        }
    }
}

private extension Text {
    func settingsFootnote(error: Bool = false) -> some View {
        font(.footnote).foregroundStyle(error ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
    }
}
