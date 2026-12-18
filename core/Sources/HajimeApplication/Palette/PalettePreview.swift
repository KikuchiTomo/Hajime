import HajimeDomain

extension PalettePanel.Preview {
    /// 選んでいる文字の説明．名前は同梱のデータの値(CLDR の名前)と Unicode の文字の名前から決め，どこで定めた名前かを添える．
    /// text は入れる文字(肌の色を当てたもの)．出さない設定の項目は空にする
    public init(item: PaletteItem, text: String, fields: PalettePanel.PreviewFields, isPinned: Bool) {
        let name = item.japaneseName.isEmpty ? item.englishName : item.japaneseName
        // 見出しが英語の名前のとき，同じ名前を 2 度出さない
        let unicodeName = (fields.unicodeName ? Self.unicodeName(of: item) : nil).flatMap { $0.name == name ? nil : $0 }
        self.init(
            text: text, name: name, nameSource: Self.nameSource(of: item),
            unicodeName: unicodeName?.name ?? "", unicodeNameSource: unicodeName?.source,
            readings: fields.readings ? Self.readings(of: item, name: name) : [],
            shortcodes: fields.shortcodes ? item.shortcodes.map { ":\($0):" } : [],
            // 顔文字は符号位置を並べても長いだけで役に立たないので出さない
            codePoints: fields.codePoints && item.kind != .kaomoji ? text.unicodeScalars.map { "U+" + String($0.value, radix: 16, uppercase: true) } : [],
            isPinned: isPinned)
    }

    /// 見出しの名前を定めたところ．データの「名前の出どころ」の列(tools/palette/build.py)のとおりに，CLDR の名前か Hajime IME が付けた名前かを示す．
    /// 顔文字の名前は読みなので示さない．列の無い前の形のデータでは，絵文字だけ CLDR と示す(絵文字の名前はすべて CLDR の短い名前)
    private static func nameSource(of item: PaletteItem) -> String? {
        guard item.kind != .kaomoji, !item.japaneseName.isEmpty || !item.englishName.isEmpty else { return nil }
        switch item.nameSource ?? (item.kind == .emoji ? .cldr : nil) {
        case .cldr: return PaletteStrings.cldrSource
        case .hajime: return PaletteStrings.hajimeSource
        case nil: return nil
        }
    }

    /// Unicode の名前．異体字セレクタを除いて 1 つの符号位置なら UCD の名前(Swift の Unicode のデータ．Windows のエンジンでも同じ)．
    /// 並びと，Swift の Unicode のデータより新しい絵文字は，データの英語の名前(CLDR の英語の短い名前)．顔文字には名前が無い
    private static func unicodeName(of item: PaletteItem) -> (name: String, source: String)? {
        guard item.kind != .kaomoji else { return nil }
        let scalars = item.text.unicodeScalars.filter { !$0.properties.isVariationSelector }
        if scalars.count == 1, let name = scalars.first?.properties.name {
            return (name, PaletteStrings.unicodeSource)
        }
        // 記号の英語の名前は CLDR の名前と UCD の名前を小文字にしたものが混ざっているので，絵文字だけ使う
        guard item.kind == .emoji, !item.englishName.isEmpty else { return nil }
        return (item.englishName, PaletteStrings.cldrSource)
    }

    /// 説明に出す読み．名前の読みを先にし，見出しの名前と同じもの(かなの名前とそのひらがな)は除く
    private static func readings(of item: PaletteItem, name: String) -> [String] {
        let spelledName = KanaWidth.hiragana(from: name)
        var unique: [String] = []
        for reading in [item.nameReading] + item.readings where !reading.isEmpty && reading != name && reading != spelledName && !unique.contains(reading) {
            unique.append(reading)
        }
        return Array(unique.prefix(DefaultSettings.palettePreviewReadings))
    }
}

extension PalettePanel.Preview {
    /// 選んでいる漢字の説明．見出しに部首と部首を除いた画数(「魚部 8 画」)を出して総画数を添え，データに音読み(カタカナ)・訓読み・コードポイントを出す．
    /// 読みは設定の「読み」，コードポイントは設定の「コードポイント」に従う
    public init(kanji: Kanji, radical: KanjiRadical?, fields: PalettePanel.PreviewFields, isPinned: Bool) {
        let place = [radical.map { PaletteStrings.radical($0.text) }, PaletteStrings.strokes(kanji.residualStrokes)].compactMap { $0 }
        self.init(
            text: kanji.text, name: place.joined(separator: " "), nameSource: PaletteStrings.totalStrokes(kanji.strokes),
            codePoints: fields.codePoints ? kanji.text.unicodeScalars.map { "U+" + String($0.value, radix: 16, uppercase: true) } : [],
            onReadings: fields.readings ? kanji.onReadings.map(KanaWidth.katakana(from:)) : [],
            kunReadings: fields.readings ? kanji.kunReadings : [],
            isPinned: isPinned)
    }

    /// 選んでいる索引のマス(部首)の説明．見出しに部首の名前(「水部」)と別の形(氵)を出して部首の画数を添え，データに名前の読みを出す
    public init(radical: KanjiRadical, fields: PalettePanel.PreviewFields) {
        self.init(text: radical.text, name: ([PaletteStrings.radical(radical.text)] + radical.variants).joined(separator: " "),
                  nameSource: PaletteStrings.strokes(radical.strokes), readings: fields.readings ? radical.names : [], canPin: false)
    }

    /// 選んでいる索引のマス(総画数)の説明．見出しに画数を出し，その画数の漢字の数を添える
    public init(strokeCount: Int, kanjiCount: Int) {
        self.init(text: String(strokeCount), name: PaletteStrings.strokes(strokeCount), nameSource: PaletteStrings.kanjiCount(kanjiCount), canPin: false)
    }
}
