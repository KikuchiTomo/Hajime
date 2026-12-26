import HajimeDomain

/// 辞書の語の品詞の番号と読みから，候補の語の印(文節に分ける印・崩れた候補を見分ける印・固有名詞の種類)を付ける．
/// 品詞の番号は辞書 0.6.2 の並び(azooKey の CIDData と同じ番号)．どのエンジンの候補にも同じ決まりで付ける
enum PartOfSpeechMarks {
    /// 語ひとつの印．ruby は読み(カタカナ)
    static func word(text: String, ruby: String, leftClass: Int, rightClass: Int) -> Candidate.Word {
        .init(text: text, readingCount: ruby.count, startsWithParticle: particleIDs.contains(leftClass),
              endsWithParticle: particleIDs.contains(rightClass), startsWithNoun: nounIDs.contains(leftClass),
              startsWithPredicate: predicateIDs.contains { $0.contains(leftClass) },
              startsWithConjunctiveParticle: conjunctiveParticleIDs.contains(leftClass),
              endsWithSentenceFinalParticle: sentenceFinalParticleIDs.contains(rightClass),
              isFunctionWord: functionWordIDs.contains(leftClass) && functionWordIDs.contains(rightClass),
              isCommonNoun: leftClass == commonNounID,
              endsWithSokuon: ruby.last.map("ッっ".contains) ?? false, nameKind: nameKind(text: text, leftClass: leftClass),
              endsWithInflectedWord: inflectedWordIDs.contains { $0.contains(rightClass) },
              cannotModifyNoun: cannotModifyNoun(text: text, rightClass: rightClass))
    }

    /// 後ろの名詞にかからない形で終わる語か．辞書では「早く」「一緒に」にも名詞の ID が付くことがあるので，漢字のあとが「く」「に」で終わる名詞は副詞とみる
    static func cannotModifyNoun(text: String, rightClass: Int) -> Bool {
        cannotModifyNounIDs.contains { $0.contains(rightClass) }
            || (nounIDs.contains(rightClass) && EmojiRelevance.containsKanji(text) && (text.hasSuffix("く") || text.hasSuffix("に")))
    }

    /// 固有名詞の種類．辞書には「斎藤さん」のように敬称や助詞をつないだ語もあるので，語の頭の品詞で決める．辞書に無い読みのままの語と数も固有名詞の ID を持つので，漢字を含む語だけにする
    static func nameKind(text: String, leftClass: Int) -> NameKind? {
        guard text.unicodeScalars.contains(where: \.properties.isIdeographic) else { return nil }
        return switch leftClass {
        case personIDs: .person
        case organizationID: .organization
        case placeID: .place
        case properNounID: .other
        default: nil
        }
    }

    /// 利用者が登録した語の品詞に当たる辞書の品詞の ID．名前の無い ID は本体の辞書の語の ID(サ変名詞は「勉強」，形容動詞は「綺麗」，
    /// 副詞は「迚も」，感動詞は「ああ」)に合わせた．短縮よみは文の中の語にしないので使わない
    static func partOfSpeechID(for wordClass: WordClass) -> Int {
        switch wordClass {
        case .noun, .abbreviation: commonNounID
        case .properNoun: properNounID
        case .personName: 1289
        case .surname: 1290
        case .givenName: 1291
        case .organization: organizationID
        case .place: placeID
        case .symbol: 5
        case .suruNoun: 1283
        case .adjectivalNoun: 1287
        case .adverb: 1281
        case .interjection: 3
        }
    }

    /// 助詞
    static let particleIDs = 147...368
    /// 助詞(147〜368)と助動詞(369〜554)．かなで書くのがふつうなので，かなのまま残っても語にならなかったとはみなさない
    static let functionWordIDs = 147...554
    static let nounIDs = 1280...1316
    /// 一般名詞・固有名詞・人名(一般・姓・名)・組織・地名
    static let commonNounID = 1285
    static let properNounID = 1288
    static let personIDs = 1289...1291
    static let organizationID = 1292
    static let placeID = 1293
    /// 名詞のほかの自立語の品詞の ID の範囲．品詞の ID は品詞の名前の順に並ぶ．hajime-playground --words で語ごとの ID を見て確かめた
    /// (形容詞 19・20・35・43，接続詞 555，動詞 619・772・817，副詞 1281・1282，連体詞 1315)．助詞は 147〜368，助動詞は 369〜554
    static let predicateIDs: [ClosedRange<Int>] = [10...146, 555...1279, 1280...1284, 1315...1315]
    /// 助詞のうち，終助詞(ね 279・よ 288・わ 291)と接続助詞(て 307・で 308・ので 316・ば 318)の範囲．同じく語ごとの ID を見て決めた
    static let sentenceFinalParticleIDs = 263...295
    static let conjunctiveParticleIDs = 296...330
    /// 活用する自立語と補助の語: 形容詞(11〜146)と動詞(561〜1280)
    static let inflectedWordIDs: [ClosedRange<Int>] = [11...146, 561...1280]
    /// 後ろの名詞にかからない形．形容詞の連用形(自立 35・36・49・51，接尾 89〜91・104，非自立 129・130・145)，助動詞の連用形(たく 399・400・451，なく 481)，
    /// 言い切りの じゃ 430・だ 453・です 459〜461・ます 491・492，接続助詞の て・で 307・308，副詞 1281・1282
    static let cannotModifyNounIDs: [ClosedRange<Int>] = [
        35...36, 49...49, 51...51, 89...91, 104...104, 129...130, 145...145, 399...400, 430...430, 451...451, 453...453, 459...461, 481...481, 491...492,
        307...308, 1281...1282,
    ]
}
