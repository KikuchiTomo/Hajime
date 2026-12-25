@testable import HajimeDomain
import Testing

/// ぼかした字の一覧(Windows と Linux の show::soft の試験と同じことを確かめる)
@Suite("初期設定の舞台のぼかした字")
struct StageSoftTests {
    private func put(_ sheet: StageSoftSheet, _ character: Character, blur: Double, alpha: Double = 1) -> [StageSprite] {
        var out: [StageSprite] = []
        sheet.put(&out, character, 40, 30, wide: 20, tall: 20, turn: 0, blur: blur, StageTokens.white.opacity(alpha))
        return out
    }

    @Test("字の中のいちばん太い所は，字の範囲の中にあり，画の太さがある", arguments: Array("はじめる始あA"))
    func heart(character: Character) throws {
        let face = try StageFaces.repository().heavy
        let glyph = try #require(face.glyph(character))
        let (x, y, distance) = stageHeart(glyph, face)
        #expect(distance > 0.02)
        #expect((0...glyph.advance).contains(x) && abs(y + face.middle) < 0.6)
    }

    @Test("ぼけの段のあいだは 2 枚を重ねて，段の外は 1 枚で描く")
    func levels() throws {
        let sheet = StageSoftSheet(try StageFaces.repository().heavy, "ああA")
        #expect(put(sheet, "A", blur: 0).count == 1)
        #expect(put(sheet, "A", blur: 1).count == 1)
        let between = put(sheet, "A", blur: 0.1)
        #expect(between.count == 2 && abs(between.map(\.color.alpha).reduce(0, +) - 1) < 1e-9)
        // 同じ字は 1 行にまとめるので，2 つめの字は 2 行め(絵の下の半分)
        let row = try #require(put(sheet, "A", blur: 0).first)
        #expect(row.from.y >= Double(sheet.sprites.picture.height / 2))
    }

    @Test("一覧に無い字と，見えない濃さは描かない")
    func invisible() throws {
        let sheet = StageSoftSheet(try StageFaces.repository().heavy, "あ")
        #expect(put(sheet, "い", blur: 0.1).isEmpty)
        #expect(put(sheet, "あ", blur: 0.1, alpha: stageFaintest / 2).isEmpty)
    }
}
