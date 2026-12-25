/// 拡張ローマ字入力の表のうち，子音のあとの 1 打で，母音・「ん」の付いた音・二重母音まで打つもの(ACT・DvorakJP・gACT10)と，
/// 母音や二重母音を 1 つのキーに置く SKY 配列．
///
/// 表は 1 行が「頭 あ〜お段 例外…」．頭に母音のキーなどを続けた綴り(Finals)を規則で作り，例外の「キー=かな」で置き換える．
/// 段の欄が「-」なら例外だけ，例外の「キー=」は規則の綴りを外すこと，「キー=かな|次の入力」は次の入力のある行を表す
extension RomajiTable {
    /// 子音のあとに打つキーの割り当て
    private struct Finals {
        /// あ・い・う・え・お段の母音のキーと，そのあとに「ん」が付く音のキー
        let vowels: String
        let nasals: String
        /// 二重母音のキー(キー，段，続くかな)
        let diphthongs: [(key: Character, row: Int, tail: String)]

        /// 母音のキーの上の段(い段・う段の二重母音は配列によって違う)
        static let dvorakJP = Finals(vowels: "aiueo", nasals: ";xkjq", diphthongs: [("'", 0, "い"), (".", 3, "い"), (",", 4, "う")])
        static let act = Finals(vowels: "aiueo", nasals: ";xkjq", diphthongs: [("'", 0, "い"), ("p", 2, "う"), (".", 3, "い"), (",", 4, "う"), ("y", 2, "い")])
        static let gACT10 = Finals(vowels: "agfds", nasals: "zbvcx", diphthongs: [("q", 0, "い"), ("t", 2, "い"), ("r", 2, "う"), ("e", 3, "い"), ("w", 4, "う")])

        func rows(head: String, stems: [String]) -> [(key: Character, kana: String)] {
            zip(vowels, stems).filter { !$0.1.isEmpty }.map { (key: $0.0, kana: $0.1) }
                + zip(nasals, stems).filter { !$0.1.isEmpty }.map { (key: $0.0, kana: $0.1 + "ん") }
                + diphthongs.filter { !stems[$0.row].isEmpty }.map { (key: $0.key, kana: stems[$0.row] + $0.tail) }
        }
    }

    /// 表の書式を行にする
    private static func rows(_ sheet: String, finals: Finals) -> [RomajiRule] {
        sheet.split(separator: "\n").flatMap { line -> [RomajiRule] in
            let columns = line.split(separator: " ")
            let head = columns[0] == "-" ? "" : String(columns[0])
            var rows: [Character: RomajiRule] = [:]
            if columns[1] != "-" {
                let stems = columns[1].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                for (key, kana) in finals.rows(head: head, stems: stems) { rows[key] = RomajiRule(keys: head + String(key), kana: kana) }
            }
            for exception in columns.dropFirst(2) {
                guard let key = exception.first else { continue }
                let output = exception.dropFirst(2).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                rows[key] = exception.count == 2 ? nil : RomajiRule(keys: head + String(key), kana: output[0], next: output.count == 2 ? output[1] : "")
            }
            return rows.sorted { $0.key < $1.key }.map(\.value)
        }
    }

    /// 標準の表の行のうち specified と重ならないものに，specified を足したもの．specified の綴りで始まるもっと長い標準の綴りは外す(AZIK と同じ)
    private static func overlaying(_ specified: [RomajiRule]) -> [RomajiRule] {
        let keys = Set(specified.map(\.keys))
        let standardRows = RomajiTable.standard.entries.map { RomajiRule(keys: $0.key, kana: $0.value) } + standardResolutionRows
        let kept = standardRows.filter { row in !keys.contains(row.keys) && !row.keys.indices.dropFirst().contains { keys.contains(String(row.keys[..<$0])) } }
        return kept.sorted { $0.keys < $1.keys } + specified
    }

    // MARK: ACT(木村清 氏の考案)

    /// ACT の表に，利用者が足した綴りを重ねた表．Dvorak 配列の上で使う
    public static func act(adding rules: [RomajiRule]) -> RomajiTable {
        tableDriven(base: overlaying(actRows), rows: rules, isValid: \.isValid, isCustom: true)
    }

    /// 「ACTリファレンス」(http://www1.vecceed.ne.jp/~bemu/act/act_ref.html)の変換テーブルと，「ACT総合解説書」の外来語・小書きの綴り．
    /// 行は shunti IME(MIT License)の表による．リファレンスの表と 1 行ずつ合うことを確かめ，解説書の「しゅく(shh)」「じゅく(zmm)」を足した
    static let actRows: [RomajiRule] = rows("""
    - あ,い,う,え,お '=っ p= .= ,= y=
    c か,き,く,け,こ c=きゅう l=きょう r=から d=かた t=こと n=こく s=かく b=かんがえ
    s さ,し,す,せ,そ t=しゅう s=しょう f=さり g=され c=した r=する d=され m=しも z=それぞれ
    t た,ち,つ,て,と t=ちゅう s=ちょう f=とり g=として c=ついて r=ところ l=とく d=という n=との b=たび m=ため v=とき z=てき
    n な,に,ぬ,ね,の t=にゅう s=にょう f=なり c=について r=なる l=なった d=など n=ん b=なければ m=なくても w=なくては z=なく
    h は,ひ,ふ,へ,ほ t=ひゅう s=ひょう g=ふる c=ひゅう r=ひとり l=ひょう d=ほど h=ひと z=ひじょう
    m ま,み,む,め,も w=みゅー z=みょう c=みゅー r=まる l=みょう d=まで t=また n=もの s=ます m=おも
    y や,い,ゆ,いぇ,よ g=ゆう h=ゆ m=ゆん v=よん z=やん f=より c=いう r=よる l=やる d=よい t=よって n=よく s=やく b=ゆび w=いわれ x= j= .=
    r ら,り,る,れ,ろ c=りゅう l=りょう r=られ n=らん
    w わ,うぃ,う,うぇ,を q=うぉん p=うぅ ,=うぉー z=うぉー r=われ t=わたし n=われわれ
    g が,ぎ,ぐ,げ,ご c=ぎゅう l=ぎょう t=ごと n=ごく s=がく
    z ざ,じ,ず,ぜ,ぞ w=じゅう z=じょう c=じゅう r=ざる t=ずつ n=ぞく s=ざく
    d だ,ぢ,づ,で,ど g=だが c=でき r=である l=でしょう d=ので t=だち s=です m=でも
    b ば,び,ぶ,べ,ぼ w=びゅう z=びょう c=びゅう r=ばら l=びょう h=ぶつ t=べつ
    p ぱ,ぴ,ぷ,ぺ,ぽ c=ぴゅう l=ぴょう s=ぱ d=ぴ h=ぷ t=ぺ z=ぱん b=ぴん m=ぷん w=ぺん v=ぽん f=ぷり g=ぷる r=ぷろ
    cg きゃ,きぃ,きゅ,きぇ,きょ r=きょく l=きゃく
    sh しゃ,し,しゅ,しぇ,しょ x=しぃん n=しょく s=しゃく t=しゅつ h=しゅく
    th ちゃ,ちぃ,ちゅ,ちぇ,ちょ n=ちょく s=ちゃく
    nh にゃ,にぃ,にゅ,にぇ,にょ n=にょく s=にゃく
    hn ひゃ,ひぃ,ひゅ,ひぇ,ひょ s=ひゃく
    mv みゃ,みぃ,みゅ,みぇ,みょ v=みょく z=みゃく
    rg りゃ,りぃ,りゅ,りぇ,りょ r=りょく l=りゃく
    gr ぎゃ,ぎぃ,ぎゅ,ぎぇ,ぎょ r=ぎょく l=ぎゃく
    zm じゃ,じぃ,じゅ,じぇ,じょ v=じょく z=じゃく w=じゅつ m=じゅく
    dn ぢゃ,ぢぃ,ぢゅ,ぢぇ,ぢょ
    bv びゃ,びぃ,びゅ,びぇ,びょ v=びょく z=びゃく
    pn ぴゃ,ぴぃ,ぴゅ,ぴぇ,ぴょ s=ぴゃく
    f ふぁ,ふぃ,ふ,ふぇ,ふぉ ,=ふぉー c=ふゅー l=ふぉー f=ふり g=ふる r=ふる n=ふぁん m=ふむ y=
    v ゔぁ,ゔぃ,ゔ,ゔぇ,ゔぉ p=ゔー ,=ゔぉー w=ゔゅー z=ゔぉー m=ことな v=おなじ y=
    sn - t=しなくて b=しなければ m=しなくても w=しなくては
    tw ,てぃ,てゅ,,とぅ x= k= q= p= ,= y=
    db ,でぃ,でゅ,,どぅ x= k= q= p= ,= y=
    wm - o=うぉ
    l ぁ,ぃ,ぅ,ぇ,ぉ ;= x= k= j= q= '= p= .= ,= y=
    ly ゃ,,ゅ,,ょ ;= k= q= '= p= ,= y=
    lt - u=っ
    lk - a=ゕ e=ゖ
    lw - a=ゎ
    """, finals: .act)

    // MARK: DvorakJP(アキーズ 氏の考案)

    /// DvorakJP の表に，利用者が足した綴りを重ねた表．Dvorak 配列の上で使う
    public static func dvorakJP(adding rules: [RomajiRule]) -> RomajiTable {
        tableDriven(base: overlaying(dvorakJPRows), rows: rules, isValid: \.isValid, isCustom: true)
    }

    /// 作者のページ(http://www7.plala.or.jp/dvorakjp/dvorakjp.htm)の配列図と説明から起こした．
    /// か行は c．拗音は，図の青いキー(f g c d h t b m)のあとに n，黄色いキー(p r l n s w v z j x)のあとに h
    static let dvorakJPRows: [RomajiRule] = rows("""
    c か,き,く,け,こ
    cn きゃ,きぃ,きゅ,きぇ,きょ
    gn ぎゃ,ぎぃ,ぎゅ,ぎぇ,ぎょ
    dn ぢゃ,ぢぃ,ぢゅ,ぢぇ,ぢょ
    tn ちゃ,ちぃ,ちゅ,ちぇ,ちょ
    bn びゃ,びぃ,びゅ,びぇ,びょ
    mn みゃ,みぃ,みゅ,みぇ,みょ
    fn ふゃ,ふぃ,ふゅ,ふぇ,ふょ
    ph ぴゃ,ぴぃ,ぴゅ,ぴぇ,ぴょ
    rh りゃ,りぃ,りゅ,りぇ,りょ
    zh じゃ,じぃ,じゅ,じぇ,じょ
    vh ゔゃ,ゔぃ,ゔゅ,ゔぇ,ゔょ
    lh ゃ,ぃ,ゅ,ぇ,ょ
    xh ゃ,ぃ,ゅ,ぇ,ょ
    hn ひゃ,ひぃ,ひゅ,ひぇ,ひょ
    nh にゃ,にぃ,にゅ,にぇ,にょ
    jh じゃ,じぃ,じゅ,じぇ,じょ
    wh うぁ,うぃ,うぅ,うぇ,うぉ
    k か,き,く,け,こ k=
    s さ,し,す,せ,そ
    t た,ち,つ,て,と
    n な,に,ぬ,ね,の
    h は,ひ,ふ,へ,ほ
    m ま,み,む,め,も
    r ら,り,る,れ,ろ
    g が,ぎ,ぐ,げ,ご
    z ざ,じ,ず,ぜ,ぞ
    d だ,ぢ,づ,で,ど
    b ば,び,ぶ,べ,ぼ
    p ぱ,ぴ,ぷ,ぺ,ぽ
    y や,,ゆ,,よ
    f ふぁ,ふぃ,ふ,ふぇ,ふぉ
    v ゔぁ,ゔぃ,ゔ,ゔぇ,ゔぉ
    j じゃ,じ,じゅ,じぇ,じょ j=
    sh しゃ,し,しゅ,しぇ,しょ
    ch ちゃ,ち,ちゅ,ちぇ,ちょ
    ts つぁ,つぃ,つ,つぇ,つぉ
    w - '=わい ;=わん a=わ
    ky きゃ,きぃ,きゅ,きぇ,きょ
    gy ぎゃ,ぎぃ,ぎゅ,ぎぇ,ぎょ
    sy しゃ,しぃ,しゅ,しぇ,しょ
    zy じゃ,じぃ,じゅ,じぇ,じょ
    ty ちゃ,ちぃ,ちゅ,ちぇ,ちょ
    dy ぢゃ,ぢぃ,ぢゅ,ぢぇ,ぢょ
    ny にゃ,にぃ,にゅ,にぇ,にょ
    hy ひゃ,ひぃ,ひゅ,ひぇ,ひょ
    by びゃ,びぃ,びゅ,びぇ,びょ
    py ぴゃ,ぴぃ,ぴゅ,ぴぇ,ぴょ
    my みゃ,みぃ,みゅ,みぇ,みょ
    ry りゃ,りぃ,りゅ,りぇ,りょ
    """, finals: .dvorakJP)

    // MARK: gACT10(木村清 氏の考案)

    /// gACT10 の表に，利用者が足した綴りを重ねた表．QWERTY の上で使い，標準の綴りは入らない
    public static func gACT10(adding rules: [RomajiRule]) -> RomajiTable {
        tableDriven(base: gACT10Rows, rows: rules, isValid: \.isValid, isCustom: true)
    }

    /// 作者が Google 日本語入力用に配っている表「gACT10.dat」(2010.12．http://www1.vecceed.ne.jp/~bemu/gact/gact10_doc.html)の行．
    /// 打ちかけは，作者の表のとおり「か行」「きy」のように見せる
    static let gACT10Rows: [RomajiRule] = rows("""
    - - q=|拡 w=、 e=。 r=|っ :=ー a=あ g=い f=う d=え s=お z=あん b=いん v=うん c=えん x=おん y=|や行 u=|が行 i=|か行 o=|ら行 p=|ぱ行 h=|だ行 j=|は行 k=|た行 l=|な行 ;=|さ行 n=|ば行 m=|ま行 ,=|わ行 .=|ふぁ行 /=|ざ行 t=|ヴぁ行
    っ - a=ぁ g=ぃ f=ぅ d=ぇ s=ぉ ,=ゎ y=|ゃ行 q=った t=っち r=っつ e=って w=っと
    ゃ行 - a=ゃ f=ゅ s=ょ
    か行 か,き,く,け,こ y=から u=|きy i=きゅう o=|くr p=きょう h=かた j=|カく k=こと l=|カつ n=かんがえ m=かも
    さ行 さ,し,す,せ,そ u=|しまs i=|しt o=|すr h=|されr j=|しy k=しゅう l=させ ;=しょう m=|サく /=それぞれ n=|サき ,=|サつ
    た行 た,ち,つ,て,と y=|つy o=|とr h=という j=|ちy k=ちゅう l=として ;=ちょう n=|タき m=|タく .=いただ ,=|てy
    な行 な,に,ぬ,ね,の y=ながら u=なか i=について o=|なr h=など j=|にy k=にゅう l=ん ;=にょう n=なければ m=|ナく /=なった ,=なくて
    は行 は,ひ,ふ,へ,ほ i=|ハつ o=|ふr p=|ハく h=ほど j=ひと k=ひゅう l=|ひy ;=ひょう n=|はなs /=ひじょう
    ま行 ま,み,む,め,も i=もの o=|まr p=|まs h=まで k=|マつ l=また n=もうしあげ m=おも .=|みy /=みょう ,=みゅー ;=|マく
    や行 - a=や g=よい f=ゆ d=よって s=よ z=やん v=ゆん c=いわれ x=よん q=やい t=ゆい r=ゆう e=えい w=よう y=いう u=よこ i=やま o=|よr p=|やr h=|やすk ;=|ヤく n=ゆび
    ら行 ら,り,る,れ,ろ u=|りy i=りゅう p=りょう h=られ j=|ラく k=|ラつ n=れば
    わ行 わ,うぃ,,うぇ,を x=うぉん w=うぉー i=|わかr j=|ワく k=わたし l=|わr m=うぉ /=うぉー
    が行 が,ぎ,ぐ,げ,ご u=|ぐr i=ぎゅう o=|ぎy p=ぎょう k=ごと l=|ガつ ;=|ガく
    ざ行 ざ,じ,ず,ぜ,ぞ h=|ザき j=|ザく k=|ザつ l=|ずr m=|じy .=|ざr /=じょう ,=じゅう
    だ行 だ,ぢ,づ,で,ど u=だが i=でき o=|どr p=|ダく h=ので j=では k=|であr l=|ぢy ;=|でs n=|でy m=でも
    ば行 ば,び,ぶ,べ,ぼ o=|ぶr p=|ばr k=|バつ .=|びy /=びょう ,=びゅう i=べき ;=|バく
    ぱ行 ぱ,ぴ,ぷ,ぺ,ぽ u=|ぴy i=ぴゅう o=|ぷr p=ぴょう k=|パつ j=|パく
    ふぁ行 ふぁ,ふぃ,ふゅ,ふぇ,ふぉ r=ふゅー w=ふぉー i=ふゅー p=ふぉー .=おなじ
    ヴぁ行 ゔぁ,ゔぃ,ゔゅ,ゔぇ,ゔぉ r=ゔゅー w=ゔぉー /=ゔぉー ,=ゔゅー
    きy きゃ,きぃ,きゅ,きぇ,きょ o=きょく p=きゃく l=こころ
    しy しゃ,しぃ,しゅ,しぇ,しょ j=しゅく k=しゅつ l=しょく ;=しゃく
    ちy ちゃ,ちぃ,ちゅ,ちぇ,ちょ l=ちょく ;=ちゃく o=ところ
    にy にゃ,にぃ,にゅ,にぇ,にょ l=にょく ;=にゃく j=においては k=において m=においても
    ひy ひゃ,ひぃ,ひゅ,ひぇ,ひょ l=はな ;=ひゃく
    みy みゃ,みぃ,みゅ,みぇ,みょ r=みゅー .=みょく /=みゃく
    りy りゃ,りぃ,りゅ,りぇ,りょ o=りょく p=りゃく
    ぎy ぎゃ,ぎぃ,ぎゅ,ぎぇ,ぎょ o=ぎょく p=ぎゃく
    じy じゃ,じぃ,じゅ,じぇ,じょ m=じゅく .=じょく /=じゃく ,=じゅつ
    ぢy ぢゃ,ぢぃ,ぢゅ,ぢぇ,ぢょ h=だけでな
    びy びゃ,びぃ,びゅ,びぇ,びょ /=びゃく
    ぴy ぴゃ,ぴぃ,ぴゅ,ぴぇ,ぴょ p=ぴゃく
    てy - g=てぃ f=てゅ s=とぅ b=てぃん v=てゅん
    つy つぁ,つぃ,つぅ,つぇ,つぉ t= r=
    でy - g=でぃ f=でゅ s=どぅ b=でぃん v=でゅん
    くr くら,くり,くる,くれ,くろ
    すr すら,すり,する,すれ,すろ
    とr とら,とり,とる,とれ,とろ c=とれい
    なr なら,なり,なる,なれ,なろ
    ふr ふら,ふり,ふる,ふれ,ふろ
    まr まら,まり,まる,まれ,まろ
    やr やら,やり,やる,やれ,やろ
    よr よら,より,よる,よれ,よろ
    わr わら,わり,わる,われ,わろ
    ぐr ぐら,ぐり,ぐる,ぐれ,ぐろ
    ずr ずら,ずり,ずる,ずれ,ずろ
    どr どら,どり,どる,どれ,どろ
    ぶr ぶら,ぶり,ぶる,ぶれ,ぶろ
    ぷr ぷら,ぷり,ぷる,ぷれ,ぷろ
    カく - a=かく g=きく f=くく d=けく s=こく o=すくな
    サく - a=さく g=しく f=すく d=せく s=そく
    タく - a=たく g=ちく f=つく d=てく s=とく
    ナく - a=なく g=にく f=ぬく d=ねく s=のく
    ハく - a=はく g=ひく f=ふく d=へく s=ほく
    マく - a=まく g=みく f=むく d=めく s=もく
    ヤく - a=やく f=ゆく s=よく
    ラく - a=らく g=りく f=るく d=れく s=ろく
    ワく - a=わく
    ガく - a=がく g=ぎく f=ぐく d=げく s=ごく
    ザく - a=ざく g=じく f=ずく d=ぜく s=ぞく
    ダく - a=だく g=ぢく f=づく d=でく s=どく
    バく - a=ばく g=びく f=ぶく d=べく s=ぼく
    パく - a=ぱく g=ぴく f=ぷく d=ぺく s=ぽく
    カつ - a=かつ g=きつ f=くつ d=けつ s=こつ
    サき - a=さき g=しき f=すき d=せき s=そき
    サつ - a=さつ g=しつ f=すつ d=せつ s=そつ
    ガつ - a=がつ g=ぎつ f=ぐつ d=げつ s=ごつ
    ザつ - a=ざつ g=じつ f=ずつ d=ぜつ s=ぞつ
    バつ - a=ばつ g=びつ f=ぶつ d=べつ s=ぼつ
    ハつ - a=はつ g=ひつ f=ふつ d=へつ s=ほつ
    パつ - a=ぱつ g=ぴつ f=ぷつ d=ぺつ s=ぽつ
    マつ - a=まつ g=みつ f=むつ d=めつ s=もつ
    ラつ - a=らつ g=りつ f=るつ d=れつ s=ろつ
    タき - a=たき g=ちき f=つき d=てき s=とき
    ザき - a=ざき g=じき f=ずき d=ぜき s=ぞき
    ざr - a=ざら g=ざり f=ざる d=ざれ s=ざろ
    されr - a=された f=される d=されて s=されろ w=されよう
    しt - a=した g=しち f=しつ d=して s=しと
    しまs - a=しました f=します d=しまして c=しません w=しましょう
    でs - a=でした f=です d=でして w=でしょう
    であr - a=であった g=であり f=である d=であって z=であらん q=であった w=であろう k=|であっt
    であっt - a=であった d=であって
    はなs - a=はなさ g=はなし f=はなす d=はなせ s=はなそ z=はなさん w=はなそう
    まs - a=ました g=まし f=ます d=まして c=ません w=ましょう
    やすk - a=やすか g=やすき f=やすく d=やすけ s=やすこ b=やすい t=やすい
    わかr - a=わから g=わかり f=わかる d=わかれ s=わかろ z=わからん v=わかるん w=わかろう
    拡 - f=→ d=↓ s=← e=↑ /=～ y=|○ u=|△ i=|□ o=|☆ h=|（） j=|［］ k=|〈〉 l=|「」 ;=|〝〟 n=|・ m=|？ .=|ヽ p=|※
    ○ - y=|●
    ● - y=|◎
    ◎ - y=|○
    △ - u=|▲
    ▲ - u=|▽
    ▽ - u=|▼
    ▼ - u=|△
    □ - i=|■
    ■ - i=|◇
    ◇ - i=|◆
    ◆ - i=|□
    ☆ - o=|★
    ★ - o=|☆
    （） - h=|〔〕
    〔〕 - h=|（）
    ［］ - j=|｛｝
    ｛｝ - j=|［］
    〈〉 - k=|《》
    《》 - k=|〈〉
    「」 - l=|『』
    『』 - l=|【】
    【】 - l=|「」
    〝〟 - ;=|“”
    “” - ;=|‘’
    ‘’ - ;=|〝〟
    ・ - n=|：
    ： - n=|・
    ？ - m=|！
    ！ - m=|？
    ヽ - .=|ヾ
    ヾ - .=|ゝ
    ゝ - .=|〃
    〃 - .=|仝
    仝 - .=|々
    々 - .=|ヽ
    ※ - p=|〒
    〒 - p=|※
    """, finals: .gACT10)

    // MARK: SKY 配列(白鳥嘉勇・小橋史彦 両氏の考案)

    /// SKY 配列の表に，利用者が足した綴りを重ねた表．QWERTY の上で使う
    public static func sky(adding rules: [RomajiRule]) -> RomajiTable {
        tableDriven(base: skyRows, rows: rules, isValid: \.isValid, isCustom: true)
    }

    /// 左手に子音，右手に母音・二重母音・「ん」の付いた母音を置く．配列は論文(1987)をもとにした公開の表(DvorakJ に付いている表と shunti IME の表)で一致する並び．
    /// 「ー」と，論文に無い f・x・v のキーは，木村泉「ワープロ徹底操縦法」(1991)の拡張による
    static let skyRows: [RomajiRule] = {
        let letters: [Character: Character] = ["n": "a", "t": "s", "s": "d", "k": "f", "y": "g", "p": "z", "d": "x", "z": "c", "g": "v", "b": "b",
                                               "w": "w", "r": "e", "m": "r", "h": "t", "f": "[", "x": "^", "v": "¥"]
        let vowels: [Character: Character] = ["a": "j", "i": "l", "u": "h", "e": ";", "o": "k"]
        // 母音の段と，その段に続く音を打つキー
        let extended: [(vowel: Character, key: String, tail: String)] = [
            ("a", "u", "い"), ("u", "y", "う"), ("e", "p", "い"), ("o", "i", "う"),
            ("a", "m", "ん"), ("i", ".", "ん"), ("u", "n", "ん"), ("e", "/", "ん"), ("o", ",", "ん"),
        ]
        var rows: [RomajiRule] = []
        for (spelling, kana) in RomajiTable.standard.entries.sorted(by: { $0.key < $1.key }) {
            guard let last = spelling.last, let vowel = vowels[last] else { continue }
            let consonants = spelling.dropLast().map { letters[$0] }
            guard !consonants.contains(nil) else { continue }
            let head = String(consonants.compactMap { $0 })
            rows.append(RomajiRule(keys: head + String(vowel), kana: kana))
            // 小さいかなには続けない
            guard spelling.first != "x" else { continue }
            rows += extended.filter { $0.vowel == last }.map { RomajiRule(keys: head + $0.key, kana: kana + $0.tail) }
        }
        // 同じ子音を続けると「っ」，n を 2 回で「ん」
        rows += letters.filter { $0.key != "n" }.sorted { $0.key < $1.key }.map { RomajiRule(keys: "\($0.value)\($0.value)", kana: "っ", next: String($0.value)) }
        return rows + [RomajiRule(keys: "aa", kana: "ん"), RomajiRule(keys: "q", kana: "、"), RomajiRule(keys: "o", kana: "。"),
                       RomajiRule(keys: ":", kana: "ー"), RomajiRule(keys: "'", kana: "ー"), RomajiRule(keys: "_", kana: "・")]
    }()
}
