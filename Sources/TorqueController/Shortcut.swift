import CoreGraphics
import Foundation

enum Modifier: CaseIterable, Hashable {
    case command, shift, option, control

    var symbol: String {
        switch self {
        case .command: "⌘"
        case .shift: "⇧"
        case .option: "⌥"
        case .control: "⌃"
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .command: .maskCommand
        case .shift: .maskShift
        case .option: .maskAlternate
        case .control: .maskControl
        }
    }

    /// 常に左側のキーコード。AirController は右 command の単独押しを使うので、衝突させない。
    var leftKeyCode: CGKeyCode {
        switch self {
        case .command: 55
        case .shift: 56
        case .option: 58
        case .control: 59
        }
    }

    /// macOS のメニューでの並び。
    static let menuOrder: [Modifier] = [.control, .option, .shift, .command]

    /// 設定ファイルでの名前。
    var name: String {
        switch self {
        case .command: "command"
        case .shift: "shift"
        case .option: "option"
        case .control: "control"
        }
    }

    init?(name: String) {
        switch name {
        case "command", "cmd": self = .command
        case "shift": self = .shift
        case "option", "alt": self = .option
        case "control", "ctrl": self = .control
        default: return nil
        }
    }
}

/// ショートカットのキー。QWERTY パネルの文字(シフトなしの元の文字)か、名前のあるキー。
enum ShortcutKey: Hashable {
    case character(String)
    case named(TextSender.Key)

    /// 設定ファイルでの名前。
    private static let names: [(String, TextSender.Key)] = [
        ("escape", .escape), ("delete", .delete), ("return", .enter), ("tab", .tab), ("space", .space),
        ("left", .leftArrow), ("right", .rightArrow), ("up", .upArrow), ("down", .downArrow),
    ]

    /// 設定ファイルの書き方から作る。小文字の1文字か、名前。
    init?(text: String) {
        if let (_, key) = Self.names.first(where: { $0.0 == text }) {
            self = .named(key)
        } else if text.count == 1, text != "+", !text.contains(where: \.isWhitespace) {
            self = .character(text)
        } else {
            return nil
        }
    }

    var text: String {
        switch self {
        case .character(let character): character
        case .named(let key): Self.names.first { $0.1 == key }?.0 ?? ""
        }
    }

    /// 画面に出す表記。英字は大文字、名前のあるキーは記号。
    var label: String {
        switch self {
        case .character(let character): character.uppercased()
        case .named(let key):
            switch key {
            case .escape: "⎋"
            case .delete: "⌫"
            case .enter: "↩"
            case .tab: "⇥"
            case .space: "␣"
            case .leftArrow: "←"
            case .rightArrow: "→"
            case .upArrow: "↑"
            case .downArrow: "↓"
            }
        }
    }

    /// 設定画面で選べるキー。QWERTY パネルにあるキー(シフトを除く)と Esc、矢印の順。
    static let choices: [ShortcutKey] = {
        QwertyKey.rows.flatMap(\.keys).compactMap(\.shortcutKey)
            + [.named(.escape), .named(.leftArrow), .named(.rightArrow), .named(.upArrow), .named(.downArrow)]
    }()
}

extension QwertyKey {
    /// ショートカットとして設定するときのキー。シフトは修飾キーなので対象外。
    var shortcutKey: ShortcutKey? {
        switch self {
        case .character(let base, _): .character(base)
        case .delete: .named(.delete)
        case .enter: .named(.enter)
        case .space: .named(.space)
        case .tab: .named(.tab)
        case .shift: nil
        }
    }
}

/// 設定済みのショートカット。修飾キーの組み合わせは順序なしで等価に扱う。
struct Shortcut: Hashable {
    let modifiers: Set<Modifier>
    let key: ShortcutKey

    init(modifiers: Set<Modifier>, key: ShortcutKey) {
        self.modifiers = modifiers
        self.key = key
    }

    /// 「command+shift+4」「command+escape」の形から作る。修飾キーのないものは作らない。
    init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let last = parts.last, let key = ShortcutKey(text: last) else { return nil }
        let modifiers = parts.dropLast().map(Modifier.init(name:))
        guard !modifiers.contains(nil) else { return nil }
        self.modifiers = Set(modifiers.compactMap { $0 })
        self.key = key
    }

    /// 設定ファイルの書き方。修飾キーは command、shift、option、control の順。
    var text: String {
        (Modifier.allCases.filter(modifiers.contains).map(\.name) + [key.text]).joined(separator: "+")
    }

    /// 「⌘C」の形の表記。修飾キーは macOS のメニューと同じ ⌃⌥⇧⌘ の順。
    var label: String {
        Modifier.menuOrder.filter(modifiers.contains).map(\.symbol).joined() + key.label
    }

    static let defaults = [
        "command+x", "command+c", "command+v", "command+s", "command+q", "command+z",
        "command+shift+3", "command+shift+4", "command+shift+z", "control+c",
    ]
}

/// ショートカットの設定ファイル。設定画面から編集する。
enum ShortcutStore {
    private struct File: Codable {
        var shortcuts: [String]
    }

    enum AddError: Error, Equatable {
        case noModifier
        case duplicate
    }

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TorqueController/shortcuts.json")
    }

    /// ファイルがなければ初期設定で作る。読めない行は飛ばす。ファイルが壊れていれば初期設定を使い、上書きはしない。
    static func load(from url: URL) -> [Shortcut] {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? save(parse(Shortcut.defaults), to: url)
        }
        do {
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
            return parse(file.shortcuts)
        } catch {
            NSLog("ショートカットの設定を読めません: %@", String(describing: error))
            return parse(Shortcut.defaults)
        }
    }

    /// 読めない行と、前にあるものと重なる行は飛ばす。
    static func parse(_ texts: [String]) -> [Shortcut] {
        var result: [Shortcut] = []
        for text in texts {
            guard let shortcut = Shortcut(text) else {
                NSLog("ショートカットの書き方が違います: %@", text)
                continue
            }
            if !result.contains(shortcut) {
                result.append(shortcut)
            }
        }
        return result
    }

    static func save(_ shortcuts: [Shortcut], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(File(shortcuts: shortcuts.map(\.text))).write(to: url, options: .atomic)
    }

    /// 追加できないなら理由を返す。修飾キーの組み合わせは順序なしで同じとみなす。
    static func problem(adding shortcut: Shortcut, to list: [Shortcut]) -> AddError? {
        if shortcut.modifiers.isEmpty { return .noModifier }
        if list.contains(shortcut) { return .duplicate }
        return nil
    }
}

/// 修飾キーからのドラッグで出す、階層型の同心円の配置。左側90度はキャンセルで、残り270度を、
/// その先にあるショートカットの数に比例して割り当てる。位置は 0(左上の境界)から時計回りに 270(左下の境界)で表す。
struct ShortcutRadial {
    static let centerRadius: CGFloat = 18
    /// 1段のときの全体の半径。フリックのガイドと同じ大きさ。
    static let baseRadius: CGFloat = 64
    /// 段が1つ増えるごとに、全体の半径を baseRadius のこの割合だけ広げる。2段で1.5倍になる。
    private static let extraRadiusPerRing: CGFloat = 0.5
    static let span: CGFloat = 270

    struct Node: Equatable {
        enum Kind: Equatable {
            case key(Shortcut)
            case modifier(Modifier)
        }

        let kind: Kind
        let start: CGFloat
        let end: CGFloat
        let ring: Int
        let children: [Node]

        var label: String {
            switch kind {
            case .key(let shortcut): shortcut.key.label
            case .modifier(let modifier): modifier.symbol
            }
        }
    }

    enum Selection: Equatable {
        case center
        case cancel
        /// 外側へたどった項目の列。
        case path([Node])
    }

    let origin: Modifier
    let roots: [Node]
    /// 外側まで開いたときの半径。
    let maxRadius: CGFloat
    /// 1段の幅。全ての段で同じ。
    let ringWidth: CGFloat

    init(origin: Modifier, shortcuts: [Shortcut]) {
        self.origin = origin
        roots = Self.nodes(held: [origin], shortcuts: shortcuts, start: 0, span: Self.span, ring: 0)
        let depth = max(1, Self.depth(of: roots))
        maxRadius = Self.baseRadius * (1 + Self.extraRadiusPerRing * CGFloat(depth - 1))
        ringWidth = (maxRadius - Self.centerRadius) / CGFloat(depth)
    }

    private static func nodes(held: Set<Modifier>, shortcuts: [Shortcut], start: CGFloat, span: CGFloat, ring: Int) -> [Node] {
        var entries: [(kind: Node.Kind, weight: Int, held: Set<Modifier>)] = []
        for shortcut in shortcuts where shortcut.modifiers == held {
            entries.append((.key(shortcut), 1, held))
        }
        for modifier in Modifier.allCases where !held.contains(modifier) {
            let next = held.union([modifier])
            let count = shortcuts.filter { next.isSubset(of: $0.modifiers) }.count
            if count > 0 {
                entries.append((.modifier(modifier), count, next))
            }
        }

        let total = entries.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return [] }
        var position = start
        return entries.map { entry in
            let width = span * CGFloat(entry.weight) / CGFloat(total)
            defer { position += width }
            var children: [Node] = []
            if case .modifier = entry.kind {
                children = nodes(held: entry.held, shortcuts: shortcuts, start: position, span: width, ring: ring + 1)
            }
            return Node(kind: entry.kind, start: position, end: position + width, ring: ring, children: children)
        }
    }

    /// 実際に描く半径。項目がなければ、中心とキャンセルの領域だけ。
    var drawnRadius: CGFloat {
        roots.isEmpty ? Self.centerRadius + ringWidth / 2 : maxRadius
    }

    /// 押した位置からの移動量で選ぶ。y は上が正。円の外でも、方向と段の数で必ずどれかに決まる。
    func selection(offset: CGVector) -> Selection {
        let distance = hypot(offset.dx, offset.dy)
        if distance < Self.centerRadius { return .center }
        let angle = atan2(offset.dy, offset.dx) * 180 / .pi
        guard abs(angle) < 135 else { return .cancel }
        let position = 135 - angle
        let reach = Int((distance - Self.centerRadius) / ringWidth)

        var path: [Node] = []
        var nodes = roots
        while let node = nodes.first(where: { position >= $0.start && position < $0.end }) {
            path.append(node)
            guard node.ring < reach else { break }
            nodes = node.children
        }
        return .path(path)
    }

    /// 今の選択で表示する項目。1列目の全てと、選んでいる修飾キーの先の列。
    func visibleNodes(for selection: Selection) -> [Node] {
        var result = roots
        if case .path(let path) = selection {
            for node in path {
                result += node.children
            }
        }
        return result
    }

    private static func depth(of nodes: [Node]) -> Int {
        nodes.map { 1 + depth(of: $0.children) }.max() ?? 0
    }
}

extension Set where Element == Modifier {
    var flags: CGEventFlags {
        reduce(into: CGEventFlags()) { $0.insert($1.flag) }
    }
}
