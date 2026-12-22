import Foundation
import HajimeDomain
import Testing

@Suite("キー設定の表のファイル(R-17)")
struct KeymapFileTests {
    // 以下の表はすべてこのテストのために自分で作った小さいもの

    @Test("書き出した表を読むと同じ行に戻る")
    func roundTrip() {
        for preset in KeymapPreset.allCases {
            let file = KeymapFile.read(KeymapFile.text(for: preset.keymap))
            #expect(file.format == .hajime)
            #expect(file.entries == preset.keymap.entries)
            #expect(file.skipped.isEmpty)
        }
    }

    @Test("Hajime IME の形式: 読めない行・知らないコマンド・状態で効かないコマンドは理由を付けて返す")
    func hajimeSkips() {
        let text = "# hajime-keymap\n# メモ\ncomposing\tEnter\tcommit\nbad row\ncomposing\tCtrl Q\tnoSuchCommand\nidle\tF2\tcommit\n\ncomposing\tNoKey\tcommit\n"
        let file = KeymapFile.read(text)
        #expect(file.entries == [KeymapEntry(.composing, KeyStroke(.enter), .commit)])
        #expect(file.skipped.map(\.reason) == [.malformedRow, .unsupportedCommand, .unavailableCommand, .malformedRow])
        #expect(file.skipped.map(\.line) == [4, 5, 6, 8])
        #expect(file.skipped[0].text == "bad row")
        #expect(file.note == "形式が正しくない 2 行、対応していないコマンド 1 行、その状態では使えないコマンド 1 行")
    }

    @Test("Google 日本語入力の形式: 対応づけられる行だけ取り込み，残りは数と内容を返す")
    func mozcFormat() {
        let text = [
            "status\tkey\tcommand",
            "DirectInput\tHankaku/Zenkaku\tIMEOn",
            "Precomposition\tHankaku/Zenkaku\tIMEOff",
            "Composition\tSpace\tConvert",
            "Composition\tCtrl Shift a\tConvertToFullKatakana",
            "Composition\tF7\tConvertToFullKatakana",
            "Composition\tEnter\tCommit",
            "Composition\tLeft\tMoveCursorLeft",
            "Composition\tON\tIMEOn",
            "Conversion\tSpace\tConvert",
            "Conversion\tRight\tSegmentFocusRight",
            "Conversion\tESC\tCancel",
            "Prediction\tDown\tPredictAndConvert",
            "Suggestion\tTab\tCommitFirstSuggestion",
            "DirectInput\tCtrl z\tReconvert",
            "Precomposition\tCtrl z\tUndo",
            "Strange\tSpace\tConvert",
        ].joined(separator: "\n")
        let file = KeymapFile.read(text)
        #expect(file.format == .mozc)
        #expect(file.entries == [
            KeymapEntry(.direct, KeyStroke(.hankakuZenkaku), .japaneseMode),
            KeymapEntry(.idle, KeyStroke(.hankakuZenkaku), .directMode),
            KeymapEntry(.composing, KeyStroke(.space), .convert),
            KeymapEntry(.composing, KeyStroke(.character("a"), shift: true, control: true), .toKatakana),
            KeymapEntry(.composing, KeyStroke(.function(7)), .toKatakana),
            KeymapEntry(.composing, KeyStroke(.enter), .commit),
            KeymapEntry(.converting, KeyStroke(.space), .nextCandidate),
            KeymapEntry(.converting, KeyStroke(.right), .nextSegment),
            KeymapEntry(.converting, KeyStroke(.escape), .cancel),
            KeymapEntry(.idle, KeyStroke(.character("z"), control: true), .undoCommit),
        ])
        #expect(file.skipped.map(\.reason) == [
            .unsupportedCommand, .unsupportedKey, .unsupportedState, .unsupportedState, .unavailableCommand, .malformedRow,
        ])
        #expect(file.skipped.map(\.line) == [8, 9, 13, 14, 15, 17])
        #expect(file.skipped[1].text == "Composition\tON\tIMEOn")
    }

    @Test("Mozc の形式は，先頭の行が無くても状態の名前で見分ける")
    func mozcWithoutHeader() {
        #expect(KeymapFile.read("Composition\tEnter\tCommit\n").format == .mozc)
        #expect(KeymapFile.read("composing\tEnter\tcommit\n").format == .hajime)
    }

    @Test("行の数の上限を超えた分は取り込まず数える")
    func limit() {
        let rows = (0..<(DefaultSettings.maximumKeymapEntries + 3)).map { _ in "composing\tEnter\tcommit" }
        let file = KeymapFile.read(rows.joined(separator: "\n"))
        #expect(file.entries.count == DefaultSettings.maximumKeymapEntries)
        #expect(file.skipped.filter { $0.reason == .overLimit }.count == 3)
    }

    @Test("読み込んだ行を今の検査(重なり・文字を打てなくなる行・確定と取り消しのキー)にかけられる")
    func inspection() {
        let file = KeymapFile.read("composing\tEnter\tcommit\ncomposing\tEnter\tcancel\ncomposing\ta\tconvert\n")
        let keymap = Keymap(file.entries)
        #expect(keymap.overlap(at: 0) != nil)
        #expect(keymap.entries[2].blocksTyping)
        #expect(!keymap.missingEssentials.isEmpty)
    }
}
