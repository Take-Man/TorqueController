import Foundation
import Testing
@testable import TorqueController

@Test func duplicateIgnoresModifierOrder() throws {
    let list = [try #require(Shortcut("command+shift+4"))]
    let reordered = try #require(Shortcut("shift+command+4"))
    #expect(ShortcutStore.problem(adding: reordered, to: list) == .duplicate)
    let built = Shortcut(modifiers: [.shift, .command], key: .character("4"))
    #expect(ShortcutStore.problem(adding: built, to: list) == .duplicate)
    #expect(ShortcutStore.problem(adding: Shortcut(modifiers: [.command], key: .character("4")), to: list) == nil)
}

@Test func shortcutWithoutModifierIsRejected() {
    #expect(ShortcutStore.problem(adding: Shortcut(modifiers: [], key: .character("a")), to: []) == .noModifier)
    #expect(ShortcutStore.problem(adding: Shortcut(modifiers: [], key: .named(.escape)), to: []) == .noModifier)
    #expect(Shortcut("escape") == nil)
}

@Test func labelUsesMenuOrderAndKeySymbols() throws {
    #expect(try #require(Shortcut("command+c")).label == "⌘C")
    #expect(try #require(Shortcut("command+shift+option+control+a")).label == "⌃⌥⇧⌘A")
    #expect(try #require(Shortcut("command+escape")).label == "⌘⎋")
    #expect(try #require(Shortcut("control+left")).label == "⌃←")
    #expect(try #require(Shortcut("option+delete")).label == "⌥⌫")
}

@Test func textIsCanonicalAndRoundTrips() throws {
    #expect(try #require(Shortcut("shift+cmd+4")).text == "command+shift+4")
    for key in ShortcutKey.choices {
        let shortcut = Shortcut(modifiers: [.control, .command], key: key)
        #expect(Shortcut(shortcut.text) == shortcut, "\(shortcut.text)")
    }
}

@Test func keyChoicesAreQwertyKeysEscapeAndArrows() {
    let qwerty = QwertyKey.rows.flatMap(\.keys).filter { $0 != .shift }
    #expect(ShortcutKey.choices.count == qwerty.count + 5)
    #expect(Set(ShortcutKey.choices).count == ShortcutKey.choices.count)
    #expect(ShortcutKey.choices.contains(.named(.escape)))
    #expect(ShortcutKey.choices.contains(.named(.upArrow)))
    #expect(ShortcutKey.choices.contains(.named(.tab)))
    #expect(ShortcutKey.choices.contains(.character("q")))
    #expect(!ShortcutKey.choices.contains(.character("Q")))
}

@Test func saveAndLoadKeepOrder() throws {
    let url = makeShortcutsURL()
    let list = ShortcutStore.parse(["control+c", "command+escape", "command+shift+3", "option+up"])
    try ShortcutStore.save(list, to: url)
    #expect(ShortcutStore.load(from: url) == list)
    let json = try String(contentsOf: url, encoding: .utf8)
    #expect(json.contains("\"command+escape\""))
}

@Test func loadSkipsInvalidAndDuplicateLines() throws {
    let url = makeShortcutsURL()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(#"{"shortcuts": ["command+c", "c", "shift+command+4", "command+shift+4", "hyper+x"]}"#.utf8).write(to: url)
    #expect(ShortcutStore.load(from: url).map(\.text) == ["command+c", "command+shift+4"])
}

@Test func missingFileIsCreatedWithDefaults() {
    let url = makeShortcutsURL()
    #expect(ShortcutStore.load(from: url).map(\.text) == Shortcut.defaults)
    #expect(FileManager.default.fileExists(atPath: url.path))
}

@Test func namedKeysShowSymbolsInRadial() throws {
    let radial = ShortcutRadial(origin: .command, shortcuts: ShortcutStore.parse(["command+escape", "command+left"]))
    #expect(radial.roots.map(\.label) == ["⎋", "←"])
}
