import HajimeConverter
import HajimeDomain

/// 辞書の語の品詞の番号と読みから，候補の語の印(文節に分ける印・崩れた候補を見分ける印・固有名詞の種類)を付ける．
/// 番号の意味は辞書の品詞の表(PartOfSpeechTable)から読む．どのエンジンの候補にも同じ決まりで付ける
struct PartOfSpeechMarks: Sendable {
    let table: PartOfSpeechTable
    /// 右の品詞の番号ごとに，予測の終わりになれるか(引くたびに範囲を探さないよう，前もって求める)
    private let usableForPrediction: [Bool]

    init(table: PartOfSpeechTable) {
        self.table = table
        usableForPrediction = (0...max(0, table.maximumClass)).map { !PartOfSpeechTable.contains(table.predictionUnusableRight, $0) }
    }

    /// 辞書 0.6.2(azooKey の辞書の品詞の番号)の印．azooKey の辞書の形のファイル(読みの索引・表記の索引)から作った語と，今のエンジンの候補に付ける
    static let azooKey = PartOfSpeechMarks(table: .azooKey)

    /// 語ひとつの印．ruby は読み(カタカナ)
    func word(text: String, ruby: String, leftClass: Int, rightClass: Int) -> Candidate.Word {
        let has = PartOfSpeechTable.contains
        return .init(text: text, readingCount: ruby.count, startsWithParticle: has(table.particle, leftClass),
                     endsWithParticle: has(table.particle, rightClass), startsWithNoun: has(table.noun, leftClass),
                     startsWithPredicate: has(table.predicate, leftClass),
                     startsWithConjunctiveParticle: has(table.conjunctiveParticle, leftClass),
                     endsWithSentenceFinalParticle: has(table.sentenceFinalParticle, rightClass),
                     isFunctionWord: has(table.functionWord, leftClass) && has(table.functionWord, rightClass),
                     isCommonNoun: leftClass == table.commonNoun,
                     endsWithSokuon: ruby.last.map("ッっ".contains) ?? false, nameKind: nameKind(text: text, leftClass: leftClass),
                     endsWithInflectedWord: has(table.inflectedWord, rightClass),
                     cannotModifyNoun: cannotModifyNoun(text: text, rightClass: rightClass))
    }

    /// 後ろの名詞にかからない形で終わる語か．辞書では「早く」「一緒に」にも名詞の ID が付くことがあるので，漢字のあとが「く」「に」で終わる名詞は副詞とみる
    func cannotModifyNoun(text: String, rightClass: Int) -> Bool {
        PartOfSpeechTable.contains(table.cannotModifyNoun, rightClass)
            || (PartOfSpeechTable.contains(table.noun, rightClass) && EmojiRelevance.containsKanji(text) && (text.hasSuffix("く") || text.hasSuffix("に")))
    }

    /// 固有名詞の種類．辞書には「斎藤さん」のように敬称や助詞をつないだ語もあるので，語の頭の品詞で決める．辞書に無い読みのままの語と数も固有名詞の ID を持つので，漢字を含む語だけにする
    func nameKind(text: String, leftClass: Int) -> NameKind? {
        guard text.unicodeScalars.contains(where: \.properties.isIdeographic) else { return nil }
        if PartOfSpeechTable.contains(table.person, leftClass) { return .person }
        return switch leftClass {
        case table.organization: .organization
        case table.place: .place
        case table.properNoun: .other
        default: nil
        }
    }

    /// 助詞か助動詞の品詞か
    func isFunctionWord(_ classID: Int) -> Bool {
        PartOfSpeechTable.contains(table.functionWord, classID)
    }

    /// 利用者が登録した語の品詞に当たる辞書の品詞の ID．表に無い品詞は一般名詞にする(短縮よみは文の中の語にしないので使わない)
    func partOfSpeechID(for wordClass: WordClass) -> Int {
        table.wordClasses[wordClass.rawValue] ?? table.commonNoun
    }

    /// 右の品詞の ID の語が，予測の終わりになれるか．活用の途中の形(「食べな」「食べれば」「食べよ」)はなれない．範囲外の ID もなれない
    func isUsableForPrediction(rightClass: Int) -> Bool {
        usableForPrediction.indices.contains(rightClass) && usableForPrediction[rightClass]
    }
}

/// 辞書 0.6.2(azooKey の辞書の品詞の番号．azooKey の CIDData と同じ番号)の品詞の表．品詞の表を入れていない辞書に使う
extension PartOfSpeechTable {
    public static let azooKey = PartOfSpeechTable(
        begin: DefaultSettings.converterBeginClass, end: DefaultSettings.converterEndClass, unknown: DefaultSettings.converterUnknownClass,
        asTyped: DefaultSettings.converterAsTypedClass, asTypedMeaning: DefaultSettings.converterAsTypedMeaning, noMeaning: DefaultSettings.converterNoMeaning,
        commonNoun: DefaultSettings.converterCommonNounClass, yearMeaning: DefaultSettings.converterYearMeaning,
        attaching: DefaultSettings.converterAttachingClasses, suffix: DefaultSettings.converterSuffixClasses, prefix: DefaultSettings.converterPrefixClasses,
        unlearned: DefaultSettings.converterUnlearnedClasses, contentWord: DefaultSettings.converterContentWordClasses,
        standing: DefaultSettings.converterStandingClasses, shareAttaching: DefaultSettings.converterShareAttachingClasses,
        stem: DefaultSettings.converterStemClasses, shareNoun: DefaultSettings.converterNounClasses, host: DefaultSettings.converterHostClasses,
        particle: [AzooKeyClasses.particleIDs], functionWord: [AzooKeyClasses.functionWordIDs], noun: [AzooKeyClasses.nounIDs],
        properNoun: AzooKeyClasses.properNounID, person: [AzooKeyClasses.personIDs], organization: AzooKeyClasses.organizationID,
        place: AzooKeyClasses.placeID, predicate: AzooKeyClasses.predicateIDs, sentenceFinalParticle: [AzooKeyClasses.sentenceFinalParticleIDs],
        conjunctiveParticle: [AzooKeyClasses.conjunctiveParticleIDs], inflectedWord: AzooKeyClasses.inflectedWordIDs,
        cannotModifyNoun: AzooKeyClasses.cannotModifyNounIDs, number: AzooKeyClasses.numberID, maximumClass: AzooKeyClasses.maximumClassID,
        predictionUnusableRight: PartOfSpeechTable.ranges(of: AzooKeyClasses.predictionUnusableRightClasses),
        wordClasses: AzooKeyClasses.wordClassIDs)
}

/// 辞書 0.6.2 の品詞の番号(PartOfSpeechTable.azooKey の中身)
private enum AzooKeyClasses {
    /// 利用者が登録した語の品詞に当たる番号．名前の無い ID は本体の辞書の語の ID(サ変名詞は「勉強」，形容動詞は「綺麗」，
    /// 副詞は「迚も」，感動詞は「ああ」)に合わせた
    static let wordClassIDs: [String: Int] = [
        WordClass.noun.rawValue: commonNounID, WordClass.abbreviation.rawValue: commonNounID, WordClass.properNoun.rawValue: properNounID,
        WordClass.personName.rawValue: 1289, WordClass.surname.rawValue: 1290, WordClass.givenName.rawValue: 1291,
        WordClass.organization.rawValue: organizationID, WordClass.place.rawValue: placeID, WordClass.symbol.rawValue: 5,
        WordClass.suruNoun.rawValue: 1283, WordClass.adjectivalNoun.rawValue: 1287, WordClass.adverb.rawValue: 1281, WordClass.interjection.rawValue: 3,
    ]
    /// 数字の語の品詞
    static let numberID = 1295

    /// 予測の終わりになれない右の品詞(連用タ接続・仮定縮約・未然形・未然特殊・未然ウ接続・未然ヌ接続・体言接続特殊・仮定形・命令 yo．
    /// 辞書 0.6.2 の品詞の名前から決めた一覧)

    static let maximumClassID = 1319
    static let predictionUnusableRightClasses: Set<Int> = [
        13, 14, 15, 16, 17, 18, 25, 26, 27, 28, 33, 34, 40, 41, 42, 46, 47, 50, 56, 57, 58, 59, 60, 61,
        62, 63, 64, 74, 75, 76, 77, 78, 79, 86, 87, 88, 93, 94, 95, 99, 100, 103, 107, 108, 109, 110, 111, 112,
        119, 120, 121, 122, 127, 128, 134, 135, 136, 140, 141, 144, 369, 372, 373, 377, 378, 379, 380, 381, 382, 389, 390, 391,
        392, 397, 398, 401, 402, 404, 405, 406, 408, 410, 411, 412, 413, 416, 417, 418, 419, 420, 421, 426, 427, 431, 433, 434,
        437, 438, 441, 442, 443, 447, 448, 450, 452, 455, 457, 462, 463, 464, 470, 471, 472, 476, 477, 480, 483, 489, 490, 493,
        494, 495, 496, 504, 527, 528, 533, 534, 537, 540, 542, 548, 551, 553, 561, 562, 564, 565, 566, 567, 569, 571, 572, 574,
        575, 576, 577, 579, 581, 582, 585, 587, 589, 590, 591, 594, 595, 596, 597, 598, 600, 601, 603, 604, 606, 609, 611, 614,
        617, 618, 620, 621, 622, 624, 626, 627, 629, 630, 631, 634, 636, 638, 641, 642, 644, 647, 648, 650, 653, 654, 656, 659,
        660, 662, 665, 666, 668, 671, 672, 673, 675, 676, 677, 678, 681, 682, 683, 684, 687, 688, 691, 692, 693, 694, 697, 698,
        699, 700, 703, 704, 707, 708, 709, 710, 713, 714, 715, 716, 721, 722, 724, 725, 727, 729, 730, 732, 733, 736, 737, 739,
        740, 742, 744, 745, 747, 748, 750, 752, 753, 755, 756, 758, 760, 761, 763, 764, 766, 768, 769, 770, 771, 774, 775, 776,
        777, 778, 779, 780, 781, 782, 783, 786, 787, 790, 791, 793, 794, 795, 798, 800, 801, 804, 805, 806, 807, 810, 811, 814,
        815, 816, 820, 821, 822, 823, 824, 825, 829, 830, 831, 835, 837, 840, 842, 845, 847, 850, 852, 855, 859, 860, 862, 865,
        866, 868, 869, 871, 872, 873, 875, 877, 878, 880, 881, 884, 885, 887, 888, 889, 890, 891, 893, 895, 896, 898, 899, 900,
        901, 903, 905, 906, 908, 909, 910, 911, 913, 915, 916, 917, 918, 921, 922, 923, 924, 925, 928, 929, 931, 932, 934, 935,
        936, 939, 941, 943, 944, 945, 946, 947, 948, 949, 950, 951, 952, 958, 959, 960, 961, 962, 963, 964, 965, 966, 967, 973,
        974, 975, 976, 977, 983, 984, 985, 986, 987, 988, 989, 990, 995, 996, 997, 998, 999, 1000, 1001, 1002, 1007, 1008, 1009, 1010,
        1015, 1016, 1017, 1018, 1021, 1022, 1023, 1024, 1029, 1030, 1031, 1032, 1033, 1034, 1035, 1036, 1041, 1042, 1043, 1044, 1045, 1046, 1047, 1048,
        1057, 1058, 1060, 1061, 1063, 1065, 1066, 1067, 1068, 1069, 1070, 1071, 1072, 1073, 1074, 1075, 1076, 1077, 1078, 1079, 1080, 1081, 1082, 1083,
        1084, 1085, 1086, 1087, 1088, 1089, 1090, 1104, 1105, 1106, 1107, 1108, 1109, 1110, 1111, 1112, 1113, 1114, 1115, 1116, 1117, 1118, 1119, 1120,
        1121, 1122, 1123, 1124, 1125, 1126, 1127, 1128, 1129, 1130, 1131, 1132, 1133, 1134, 1135, 1136, 1137, 1138, 1139, 1140, 1141, 1142, 1143, 1144,
        1145, 1146, 1147, 1148, 1149, 1150, 1151, 1152, 1153, 1154, 1155, 1156, 1157, 1158, 1159, 1160, 1161, 1162, 1163, 1164, 1165, 1166, 1167, 1168,
        1182, 1183, 1184, 1185, 1186, 1187, 1188, 1189, 1190, 1191, 1192, 1193, 1194, 1208, 1209, 1210, 1211, 1212, 1213, 1214, 1215, 1220, 1221, 1222,
        1223, 1224, 1225, 1226, 1227, 1228, 1229, 1230, 1231, 1240, 1241, 1242, 1243, 1248, 1249, 1250, 1251, 1256, 1257, 1258, 1259, 1260, 1261, 1262,
        1263, 1268, 1269, 1270, 1271, 1276, 1278,
    ]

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
