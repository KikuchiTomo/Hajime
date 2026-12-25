/// 同梱の配列の表(書式は LayoutSheet)．「紅皿」は，MIT License で公開されているキーボード配列ソフト https://github.com/k-ayaki/benizara の配列の表
extension ChordPreset {
    /// 親指シフトの判定(ThumbShiftJudge)で使う配列
    static let thumbShiftSheets: [ThumbShiftLayoutChoice: String] = [
        // NICOLA-F 配列．「:」「]」のキーを Backspace と Esc にし，濁点を「[」に置く
        // 出典: 紅皿の「NICOLA-F配列.bnz」
        .nicolaF: #"""
        . 1234567890-¥ {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key}
        . qwertyuiop@[ 。 か た こ さ ら ち く つ 、 、 ゛
        . asdfghjkl;:] う し て け せ は と き い ん {backspace} {escape}
        . zxcvbnm,./_ 。 ひ す ふ へ め そ ね ほ {key} ￥
        L 1234567890-¥ ？ ・ ～ 「 」 「 」 （ ） ｛ ｝ ￥
        L qwertyuiop@[ ぁ え り ゃ れ ぱ ぢ ぐ づ ぴ 、 ゜
        L asdfghjkl; を あ な ゅ も ば ど ぎ ぽ ；
        L zxcvbnm,./_ ぅ ー ろ や ぃ ぷ ぞ ぺ ぼ ・ ＿
        R 1234567890-¥ ？ ・ ～ 「 」 「 」 （ ） ｛ ｝ ￥
        R qwertyuiop[ 。 が だ ご ざ よ に る ま ぇ ゜
        R asdfghjkl; ゔ じ で げ ぜ み お の ょ っ
        R zxcvbnm,./_ 。 び ず ぶ べ ぬ ゆ む わ ぉ ￥
        """#,
        // NICOLA 配列・半濁音拡張．Shift の面に拗音と半濁音を足したもの
        // 出典: 紅皿の「NICOLA配列半濁音拡張.bnz」
        .nicolaHandakuon: #"""
        . 1234567890-^¥ {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key}
        . qwertyuiop@[ 。 か た こ さ ら ち く つ ， 、 ゛
        . asdfghjkl;: う し て け せ は と き い ん {key}
        . zxcvbnm,./_ ． ひ す ふ へ め そ ね ほ {key} ￥
        L 1234567890-^¥ ？ ・ ～ 「 」 ［ ］ （ ） ｛ ｝ ＾ ￥
        L qwertyuiop@[ ぁ え り ゃ れ ぱ ぢ ぐ づ ぴ ＠ ゜
        L asdfghjkl;: を あ な ゅ も ば ど ぎ ぽ ； ：
        L zxcvbnm,._ ぅ ー ろ や ぃ ぷ ぞ ぺ ぼ ＿
        R 1234567890-^¥ ？ ・ ～ 「 」 ［ ］ （ ） ｛ ｝ ＾ ￥
        R wertyuiop@[ が だ ご ざ よ に る ま ぇ ＠ ゜
        R asdfghjkl;: ゔ じ で げ ぜ み お の ょ っ ：
        R xcvbnm,./_ び ず ぶ べ ぬ ゆ む わ ぉ ￥
        S qwertyuiop 。 きゃ ちゃ きょ しゃ りゃ ち きゅ ちゅ 、
        S asdfghjkl; ぅ し て け せ ぱ ちょ き ぃ ん
        S zxcvbnm,./_ ． ぴ しゅ ぷ ぺ め しょ ね ぽ ・ ￥
        """#,
        // orz 配列．NICOLA の右手側を 1 キー右にずらし，間に「ー」「ら」「は」「め」を置く
        // 出典: 紅皿の「orzレイアウト.bnz」(http://www.orz-layout.com/)
        .orz: #"""
        . 1234567890-^ {key} {key} {key} {key} {key} ー {6} {7} {8} {9} {0} {key}
        . qwertyuiop@[ 。 か た こ さ ら ら ち く つ ， 、
        . asdfghjkl;:] う し て け せ は は と き い ん {backspace}
        . zxcvbnm,./_ ． ひ す ふ へ め め そ ね ほ ・
        L 1234567890-^ ？ ・ ～ 「 」 ＝ ［ ］ （ ） ｛ ｝
        L qwertyuiop@ ぁ え り ゃ れ ば ぱ ぢ ぐ づ ぴ
        L asdfghjkl;] を あ な ゅ も ば ば ど ぎ ぽ {backspace}
        L zxcvbnm,./ ぅ ー ろ や ぃ ぷ ぷ ぞ ぺ ぼ
        R 1234567890-^ ？ ・ ～ 「 」 ＝ ［ ］ （ ） ｛ ｝
        R wertyuiop@ が だ ご ざ よ よ に る ま ぇ
        R asdfghjkl;:] ゔ じ で げ ぜ み み お の ょ っ {backspace}
        R xcvbnm,./_ び ず ぶ べ ぬ ぬ ゆ む わ ぉ
        """#,
        // JIS かな配列・親指シフト拡張
        // 出典: 紅皿の「JISかな配列拡張.bnz」
        .jisKanaThumb: #"""
        . 1234567890-^¥ ぬ ふ あ う え お や ゆ よ わ ほ へ ー
        . qwertyuiop@ た て い す か ん な に ら せ ゛
        . asdfghjkl;:] ち と し は き く ま の り れ け む
        . zxcvbnm,./_ つ さ そ ひ こ み も ね る め ろ
        L 2-^ ぷ ぼ べ
        L p ぜ
        L fh: ぱ ぐ げ
        L v ぴ
        R 24-^ ぶ ゔ ぽ ぺ
        R qwrt だ で ず が
        R asdfg ぢ ど じ ば ぎ
        R zxcvb づ ざ ぞ び ご
        S 34567890 ぁ ぅ ぇ ぉ ゃ ゅ ょ を
        S et[ ぃ ゕ 「
        S :] ゖ 」
        S z,./ っ 、 。 ・
        """#,
    ]

    /// 同時打鍵の判定(ChordJudge)で使う配列
    static let chordSheets: [ThumbShiftLayoutChoice: String] = [
        // 中指NICOLA．左手のかなは k，右手のかなは d のあとに打つ．「て」は d f，「き」は k j
        // 出典: 作者のページ http://home.j00.itscom.net/cake-smd/wiki/NakayubiNicola.html の配列図
        .nakayubiNicola: #"""
        . qwertyuiop@[ 。 か た こ さ ら ち く つ ， 、 ～
        . asfghjl;: う し け せ は と い ん ゛
        . zxcvbnm,./ ． ひ す ふ へ め そ ね ほ {key}
        >k qwert ぁ え り ゃ れ
        >k asdfgj を あ な ゅ も き
        >k zxcvb ぅ ー ろ や ぃ
        >d yuiop@[ よ に る ま ぇ 「 」
        >d fhjkl;: て み お の ょ っ ゜
        >d nm,./ ぬ ゆ む わ ぉ
        """#,
        // 飛鳥123(作者 Ray)．親指キーの連続シフト
        // 出典: 紅皿の「飛鳥123.bnz」．かなは，やまぶき R 用の公開の表 https://hiyokoya6.hateblo.jp/entry/2019/04/27/220801 とも一致する
        .asuka123: #"""
        . 1234567890-^¥ {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} 、 。
        . qwertyuiop@[ 「 ー {enter} び ％ {delete} {escape} と は ぽ 」 {left}
        . asdfghjkl;:] き し う て ぎ ゆ ん い か た ほ ・
        . zxcvbnm,./_ じ ち に り ぶ ゃ っ ょ ゅ さ {down}
        L= 123457890-^¥ ｛ 「 」 ｝ ゛ ’ ＊ ￥ ・ ＋ ＾ ｜
        L= qwertyuiop@[ ぃ ひ け ぁ ぅ ゔ ！ よ ふ へ ） {right}
        L= asdfghjkl;:] だ あ が ば ぇ ず る す ま で げ {home}
        L= zxcvbnm,./_ ぜ ね せ ぴ ぉ や え 、 。 ？ {up}
        R= 123456890-^ ！ ” ＃ ＄ ％ ＆ ゜ ＞ ＜ ＝ ＿
        R= qwertyuiop@[ （ べ れ ぺ ～ ぢ ぬ ど め ぞ ご {pageup}
        R= asdfghjkl;:] わ お な ら ぷ づ く の こ そ ろ {end}
        R= zxcvbnm,./_ ぱ ぐ み ざ ＊ む を つ も ぼ {pagedown}
        """#,
        // かえでレフティあすか(英かなシフト同置)．親指キーの連続シフト
        // 出典: まとめ Wiki の定義ファイル https://w.atwiki.jp/kaede-asuka-layout/pages/42.html と，紅皿の同名の表
        .kaedeLefty: #"""
        . 1234567890-^¥ {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} － {key} {key}
        . qwertyuiop@[ ば は と ・ ── ％ ぶ じ ー 「 」 ［
        . asdfghjkl;:] た か い ん ゆ ぎ て う し き け ］
        . zxcvbnm,./_ ゅ ょ っ ゃ ぢ に み ち ぴ め ……
        L= 1234567890-^¥ ！ ” ＃ ＄ ％ ＆ ’ （ ） ＋ ＝ ～ ｜
        L= qwertyuiop@[ ご こ そ ぞ ～ ＆ ぱ れ ぷ （ ぽ ｛
        L= asdfghjkl;:] ほ つ の く ぬ づ ら な お わ ろ ｝
        L= zxcvbnm,./ も ど を む ＊ ぐ へ べ ぺ ぼ
        R= 1234567890 ！ ” ＃ ＄ ％ ＆ ゛ ＜ ＞ ゜
        R= qwertyuiop@[ ！ ふ よ ぃ ぇ ぅ ぁ え せ ぜ ） 「
        R= asdfghjkl;:] で ま す る ず ぉ り あ さ だ げ 」
        R= zxcvbnm,./ 。 、 が や ゔ び ね ひ ざ ？
        """#,
        // 蜂蜜小梅配列 2.5.6(最終版)
        // 出典: 作者のやまぶき R 用の定義ファイル http://8x3koume.na.coocan.jp/
        .hachimitsuKoume: #"""
        . 1234567890-^¥ {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} － {key} {key}
        . qwertyuiop@[ 。 な て せ そ ・ お の に 「」{left} 、 （）{left}
        . asdfghjkl;:] こ た か る は ー ん い し と {backspace} {escape}
        . zxcvbnm,./_ ゆ ほ ま ろ ～ っ う す ら へ {key}
        +e w だけ
        +y sdf ゅ ょ ゃ
        +u qwert ひぇ ひゅ ひょ ひゃ ひぃ
        +u zxcvb びぇ びゅ びょ びゃ びぃ
        +i qwerto きぇ きゅ きょ きゃ きぃ いき
        +i zxcvb ぎぇ ぎゅ ぎょ ぎゃ ぎぃ
        +o qert つぇ つぉ つぁ つぃ
        +o asdfg にぇ にゅ にょ にゃ にぃ
        +o zcvb づぇ づぉ づぁ づぃ
        +d sf でも ませ
        +j asdfg ふぇ ふゅ ふぉ ふぁ ふぃ
        +j zxcvb ぶぇ ぶゅ ぶぉ ぶぁ ぶぃ
        +k qwert くぇ くゎ くぉ くぁ くぃ
        +k adjl いぇ を くれ あり
        +k zxcvb ぐぇ ぐゎ ぐぉ ぐぁ ぐぃ
        +l qwert りぇ りゅ りょ りゃ りぃ
        +l asdfg しぇ しゅ しょ しゃ しぃ
        +l zxcvb じぇ じゅ じょ じゃ じぃ
        +; qrt ゑ ゎ ゐ
        +; s とぅ
        +; x どぅ
        +: asdfg ぺ ぷ ぽ ぱ ぴ
        +: zxcvb ぴぇ ぴゅ ぴょ ぴゃ ぴぃ
        +c x まで
        +n qwert みぇ みゅ みょ みゃ みぃ
        +m qwert ぇ ぅ ぉ ぁ ぃ
        +m adg うぇ うぉ うぃ
        +m zxcvb ゔぇ ゔゅ ゔぉ ゔぁ ゔぃ
        +, sg てゅ てぃ
        +, xb. でゅ でぃ いち
        +. qwert ちぇ ちゅ ちょ ちゃ ちぃ
        +. zxcvb ぢぇ ぢゅ ぢょ ぢゃ ぢぃ
        +/ e ぬぉ
        L 1234567890-^¥ ？ ／ ～ 「 」 ＆ ’ ＜ ＞ ＋ ＝ ‘ ｜
        L qwertyuiop@[ ぺ け よ ― … ゑ び ぎ づ 」 ゛ ゜
        L asdfghjkl;:] め や も さ ぅ ぃ ぁ ぐ じ ど ぴ ＊
        L zxcvbnm,./_ ゅ ゃ ふ ょ ぉ ぇ ゔ ず ぢ べ ！
        R 1234567890- ！ ” ＃ ＄ ％ ［ ］ （ ） ｛ ｝
        R qwertyuiop@[ ぱ げ で ぜ ぞ ゐ ひ き つ 「 （） ｛
        R asdfghjkl;:] ご だ が ざ ば む れ く り わ ね ｝
        R zxcvbnm,./_ ぽ ぼ ぶ ぷ ゎ み あ え ち ぬ ？
        """#,
        // シン蜂蜜小梅配列
        // 出典: 紅皿の「シン蜂蜜小梅配列(小指シフトで英大文字).bnz」(http://61degc.seesaa.net/)
        .shinHachimitsuKoume: #"""
        . 1234567890-^¥ {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key}
        . qwertyuiop@[ 。 な て せ そ ・ お の に 「」{left} 、 （）{left}
        . asdfghjkl;:] こ た か る は ー ん い し と {backspace} {escape}
        . zxcvbnm,./_ ゆ ほ ま ろ ～ っ う す ら へ {key}
        +e w だけ
        +y sdf ゅ ょ ゃ
        +u qwert ひぇ ひゅ ひょ ひゃ ひぃ
        +u g ぴ
        +u zxcvb びぇ びゅ びょ びゃ びぃ
        +i qwerto きぇ きゅ きょ きゃ きぃ いき
        +i zxcvb ぎぇ ぎゅ ぎょ ぎゃ ぎぃ
        +o qert つぇ つぉ つぁ つぃ
        +o asdfg にぇ にゅ にょ にゃ にぃ
        +o zcvb づぇ づぉ づぁ づぃ
        +d sfk でも ませ を
        +d ,. 、 。
        +g / ぺ
        +h qwert ぴぇ ぴゅ ぴょ ぴゃ ぴぃ
        +h sdg ！ ？ ぱ
        +h xc ぽ ぷ
        +j asdfg ふぇ ふゅ ふぉ ふぁ ふぃ
        +j zxcvb ぶぇ ぶゅ ぶぉ ぶぁ ぶぃ
        +k qwert くぇ くゎ くぉ くぁ くぃ
        +k ajl いぇ くれ われ
        +k zxcvb ぐぇ ぐゎ ぐぉ ぐぁ ぐぃ
        +l qwert りぇ りゅ りょ りゃ りぃ
        +l asdfg しぇ しゅ しょ しゃ しぃ
        +l zxcvb じぇ じゅ じょ じゃ じぃ
        +; qrt ゑ ゎ ゐ
        +; s とぅ
        +; x どぅ
        +: asdfg ぺ ぷ ぽ ぱ ぴ
        +: zxcvb ぴぇ ぴゅ ぴょ ぴゃ ぴぃ
        +c x まで
        +n qwert みぇ みゅ みょ みゃ みぃ
        +m qwert ぇ ぅ ぉ ぁ ぃ
        +m adg うぇ うぉ うぃ
        +m zxcvb ゔぇ ゔゅ ゔぉ ゔぁ ゔぃ
        +, sg てゅ てぃ
        +, xb. でゅ でぃ あり
        +. qwert ちぇ ちゅ ちょ ちゃ ちぃ
        +. zxcvb ぢぇ ぢゅ ぢょ ぢゃ ぢぃ
        +/ e ぬぉ
        L 1234567890-^¥ ？ ・ ～ 「 」 ＆ ’ ＜ ＞ ＋ ＝ ‘ ｜
        L qweryuiop@[ ぺ け よ ー ゑ び ぎ づ 」 ゛ ゜
        L asdfghjkl;:] め や も さ ぅ ぃ ぁ ぐ じ ど ぴ ＊
        L zxcvbnm,./_ ゅ ゃ ふ ょ ぉ ぇ ゔ ず ぢ べ ！
        R 1234567890- ！ ” ＃ ＄ ％ ［ ］ （ ） ｛ ｝
        R qwertyuiop@[ ぱ げ で ぜ ぞ ゐ ひ き つ 「 （） ｛
        R asdfghjkl;:] ご だ が ざ ば む れ く り わ ね ｝
        R zxcvbnm,./_ ぽ ぼ ぶ ぷ ゎ み あ え ち ぬ ？
        """#,
        // JIS かな改 6.7(作者 MadKod)
        // 出典: 作者のページ https://www.asahi-net.or.jp/~dy5h-kdm/kkai.htm の配列図と，紅皿の「かな改.bnz」
        .kanaKai: #"""
        . 1234567890-^¥ へ ふ ほ ひ え お や ゆ よ わ 、 。 ・
        . qwertyuiop@[ た て の す る み な に ら れ を ー
        . asdfghjkl;:] け と し か き く ん い う つ ゛ ゜
        . zxcvbnm,./_ せ さ そ は こ も ま あ り め ち
        S 1234567890-^¥ ぁ ぃ ぅ ぇ ぉ く ん い う つ ？ ！ ～
        S qwertyuiop@[ ぬ ろ ね む ゛ ゜ む ね ろ ぬ を 「
        S asdfghjkl;:] ち ょ ゅ ゃ っ っ ゃ ゅ ょ ち ゛ 」
        S zxcvbnm,./_ へ ふ ほ ひ え お や ゆ よ わ ＋
        """#,
        // 新50音順配列(作者 南堂久史)
        // 出典: 作者のページ http://hp.vector.co.jp/authors/VA011700/moji/keyboard.htm の配列図と，紅皿の「新50音順配列.bnz」
        .gojuon: #"""
        . 1234567890-^¥ な に ぬ ね の あ い う え お ゃ ゅ ょ
        . qwertyuiop@[ は ひ ふ へ ほ か き く け こ ゛ ゜
        . asdfghjkl;:] ま み む め も さ し す せ そ ん わ
        . zxcvbnm,./_ ら り る れ ろ た ち つ て と を
        S 34567890-^¥ ゕ ゖ っ ぁ ぃ ぅ ぇ ぉ や ゆ よ
        S @[ 『 「
        S ;:] 」 ー 』
        S ,._ 、 。 ・
        """#,
        // ナラコード(作者 奈良總一郎)
        // 出典: 紅皿の「ナラコード.bnz」
        .nara: #"""
        . 1234567890-^¥ の ね ぬ に な っ あ い う え お こう ちゅう
        . qwertyuiop@ ほ へ ふ ひ は ゜ か き く け こ
        . asdfghjkl;: ろ れ る り ら ゛ さ し す せ そ
        . zxcvbnm,./_ を わ よ ゆ や ん た ち つ て と
        S 12467890-^ のう にょう にゅう きゃ ぁ ぃ ぅ ぇ ぉ ごう
        S qryuiop@[ ほう ひょう きゅ きょ きょう ぎょう きゅう ぎゅう ちょう
        S asdfghjkl;:] も め む み ま しゃ しゅ しょう じょう しゅう じゅう どう
        S zxcvbnm,./_ よう ょう ょ ゅ りょく じょ 、 。 ・ りょく とう
        """#,
        // 月配列 U9 完成版(作者 U ジロー)．d か k，s か l を先に打つ
        // 出典: 紅皿の「月U9完成版.bnz」(http://yellow.ribbon.to/~ujiro/)
        .tsukiU9: #"""
        . qwertyuiop@ ゅ と し こ ょ つ ん い か り ー
        . afghj;: は て た く う き ち
        . zxcvbnm,./_ す を に な さ っ る の も へ ・
        >sl qwertyuiop@ ！ ど じ ご ～ づ ぴ ぽ が ？ ＠
        >sl asdfghjkl;: ば げ 。 で だ ぐ ゔ ぼ ぞ ぎ ぢ
        >sl zxcbnm,./_ ず ぱ ぜ ざ び ぷ ぶ ぺ べ ＿
        >dk qwertyuiop@ ぁ ゃ ね ら め ぬ む み え ぇ ＠
        >dk asdfghjkl;: ぃ け 、 あ れ ま お ほ そ ろ ：
        >dk zxcvbnm,./_ ぅ や せ よ ゆ ひ わ ふ ぃ ぉ ￥
        """#,
        // 花配列(作者 冨樫雅文)．d か k を先に打つ
        // 出典: 紅皿の「花配列.bnz」と，DvorakJ に付いている同じ配列の表(http://togasi.my.coocan.jp/hana_no_kuni/)
        .hana: #"""
        . ¥ ぇ
        . qwertyuiop@ ょ て と こ は っ く う る ら ー
        . asfghjl;: す か き た ん れ ゛ ろ り
        . zxcvbnm,./_ さ し な の に い つ 。 、 め え
        >dk ¥ え
        >dk qwertyuiop@ ひ け ぇ ほ へ ゃ ま そ も ぃ 「
        >dk asdfghjkl;: ぁ よ ゅ や ゜ ・ ふ ち む ぉ 」
        >dk zxcvbnm,./ ぅ せ あ わ ゆ ね み を お ぬ
        """#,
        // 下駄配列 1.11(作者 kouy)
        // 出典: 作者のページ http://web1.nazca.co.jp/kouy/geta111.html の配列図と，紅皿の「下駄配列.bnz」
        .geta: #"""
        . qwertyuiop@ ぱ け こ て ー ぽ ん り つ づ ゔ
        . asdfghjkl;: は か し と た く う い の き {backspace}
        . zxcvbnm,./_ せ お に な さ っ る す ら ち ￥
        +@ asdfg ゔぁ ゔぃ ゔゅ ゔぇ ゔぉ
        +k qwert ぁ み え や ぃ
        +k asdfgjl ろ れ も あ よ 。 」
        +k zcvbn ぇ へ ほ ぉ ￥
        +d ryuiop ； ぅ ぬ そ ふ ゎ
        +d sfhjl; 「 、 め わ じ ゆ
        +d vnm,./ ＠ ひ む ゃ ゅ ょ
        +l qwert ゛ げ ご で ぴ
        +l asfg; ば が ど だ ＾
        +l zxcvbm ぜ ね べ ぼ ざ ょ
        +s uiop ぷ ぞ ぶ ゜
        +s hj; ぐ ま ぎ
        +s nm,/ び ぺ ず ぢ
        +i qwertuo くゎ きぇ すぃ しゃ ちゃ ？ ）
        +i afgj くぁ しょ ちょ ：
        +i zxcvb くぃ くぇ くぉ しゅ ちゅ
        +e wryu （ ！ ひゃ きゃ
        +e fhj; ； ひょ きょ ひぇ
        +e nm,./ ひゅ きゅ てゃ てゅ てょ
        +o qwert ぐゎ ぎぇ ずぃ じゃ ぢゃ
        +o afg ぐぁ じょ ぢょ
        +o zxcvb ぐぃ ぐぇ ぐぉ じゅ ぢゅ
        +w yu びゃ ぎゃ
        +w hj; びょ ぎょ びぇ
        +w nm,./ びゅ ぎゅ でゃ でゅ でょ
        +; qrt りぇ りゃ みゃ
        +; afg つぁ りょ みょ
        +; zxcvb つぃ つぇ つぉ りゅ みゅ
        +a yup ぴゃ にゃ ぴぇ
        +a hj ぴょ にょ
        +a nm,./ ぴゅ にゅ いぇ にぇ みぇ
        +j rt しぇ じぇ
        +j fgh を てぃ ・
        +j zxcvbm うぃ うぇ うぉ ふぁ ふぃ ￥
        +f yu ぢぇ ちぇ
        +f gh ・ でぃ
        +f cnm,./ ＠ ふぇ ふぉ とぅ どぅ ふゅ
        +r g ～
        +u h ＊
        +c xv ｛ 、
        +, m. 。 ｝
        """#,
        // 薙刀式 v18(作者 大岡俊彦)．作者の固有名詞の行は入れない(使う人が自分の語を登録するためのもの)
        // 出典: 作者の定義ファイル「薙刀式v18.txt」 https://oookaworks.seesaa.net/article/456099128.html
        .naginata: #"""
        . 1234567890-^¥ {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key} {key}
        . wertyuiop@[ き て し {left} {right} {backspace} る す へ {key} {key}
        . asdfghjkl;:] ろ け と か っ く あ い う ー {key} {key}
        . zxcvbnm,./_ ほ ひ は こ そ た な ん ら れ {key}
        _ 123456789-^¥ {!} {"} {#} {$} {%} {&} {'} {(} {)} {=} {~} {|}
        _ wertyuiop@[ ね り め {shift+left} {shift+right} さ よ え ゆ {`} ｛
        _ asdfghjkl;:] せ み に ま ち や の も つ ふ {*} ｝
        _ zxcvbnm,./_ ほ ひ を 、{commit} ぬ お 。{commit} む わ れ {_}
        _h j {on}
        _g f {off}
        _v m {enter}
        *f uop ざ ず べ
        *f hjl; ぐ が づ ぶ
        *f n だ
        *j wer ぎ で じ
        *j asdg ぜ げ ど ぢ
        *j zxcvb ぼ び ば ご ぞ
        *v p ぺ
        *v ; ぷ
        *m zxc ぽ ぴ ぱ
        ~q iop ょ ぇ ゅ
        ~q sfhjkl ゖ ゕ ゃ ぁ ぃ ぅ
        ~q n. ぉ ゎ
        ~p wer きゅ りゅ しゅ
        ~p sdg みゅ にゅ ちゅ
        ~p x ひゅ
        ~h wer きゃ りゃ しゃ
        ~h sdgj みゃ にゃ ちゃ {on}
        ~h x ひゃ
        ~i wer きょ りょ しょ
        ~i sdg みょ にょ ちょ
        ~i x ひょ
        ~f g {off}
        ~v m {enter}
        ~hj wr ぎゃ じゃ
        ~hj fg ぐぁ ぢゃ
        ~hj xv びゃ くぁ
        ~pj wer ぎゅ でゅ じゅ
        ~pj g ぢゅ
        ~pj x びゅ
        ~ij wr ぎょ じょ
        ~ij g ぢょ
        ~ij x びょ
        ~jo r じぇ
        ~jg o ぢぇ
        ~im x ぴょ
        ~pm e てゅ
        ~pm x ぴゅ
        ~hm x ぴゃ
        ~me k てぃ
        ~je k でぃ
        ~md l とぅ
        ~jd l どぅ
        ~mo r しぇ
        ~mg o ちぇ
        ~vo ; ふぇ
        ~pv ; ふゅ
        ~jv l; つぁ ふぁ
        ~vk o いぇ
        ~vk l; うぃ ふぃ
        ~vn ; ふぉ
        ~hv o くぇ
        ~hv k くぃ
        ~hv n. くぉ くゎ
        ~vl o うぇ
        ~vl n うぉ
        ~fl o ゔぇ
        ~fl ; ゔ
        ~fl n ゔぉ
        ~pf l ゔゅ
        ~jf l ゔぁ
        ~fk l ゔぃ
        ~hf o ぐぇ
        ~hf k ぐぃ
        ~hf n. ぐぉ ぐゎ
        *df yuiop {home} {shift+end}{backspace} {henkan} {delete} {cancel}
        *df hjkl; {enter}{end} {up} {shift+up} {shift+up*7} {katakana}
        *df nm,./ {end} {down} {shift+down} {shift+down*7} {hiragana}
        *jk qwrt {ctrl+end} ／{commit} {ctrl+s} ・
        *jk asdfg ……{commit} 『{commit} ？{commit} 「{commit} （{commit}
        *jk zxcvb ――{commit} 』{commit} ！{commit} 」{commit} ）{commit}
        *cv yuiop {shift+home} {ctrl+x} {henkan} {ctrl+v} {ctrl+z}
        *cv hjkl; {ctrl+c} {left} {right} {shift+left*7} {shift+right*7}
        *cv nm,./ {shift+end} {shift+left} {shift+right} {end}{shift+home} {ctrl+y}
        *m, qwert ｜{commit} 　　　×　　　×　　　×{commit}{enter} {home}{right}{end}{delete*2}{left} {home}{enter}{　}{left} ○{commit}
        *m, asdfg 《{commit} 【{commit} {home}{right}{end}{delete*4}{left} {home}{enter}{　}{　}{　}{left} 　　　{commit}
        *m, zxcvb 》{commit} 】{commit} 」{commit}{enter} 」{commit}{enter}「{commit} 」{commit}{enter}　{commit}
        """#,
        // よだか配列(作者 semialt)
        // 出典: 作者の説明 https://github.com/semialt/yodaka と，紅皿の「よだか配列.bnz」
        .yodaka: #"""
        . qwertyuiop@ に が じ で ば れ よ ま る を {key}
        . asdfghjkl; の か し と は え お う い あ
        . zxcvbnm,./_ な く す て わ っ ん {key} {key} ー ・
        +a yuiop ゔぁ や ま ら わ
        +a hjkl; ね の ぬ に な
        +a nm,./ ねん のん ぬん にん なん
        +s yuiop ゔぃ っ み り うぃ
        +s hjkl; け こ く き か
        +s nm,./ けん こん くん きん かん
        +d yuiop ゔ ゆ む る ん
        +d hjkl; せ そ す し さ
        +d nm,./ せん そん すん しん さん
        +f yuiop ゔぉ よ も ろ を
        +f hjkl; て と つ ち た
        +f nm,./ てん とん つん ちん たん
        +g yuiop ゔぇ いぇ め れ うぇ
        +g hjkl; へ ほ ふ ひ は
        +g nm,./ へん ほん ふん ひん はん
        +z yuiop ゔぁん やん まん らん わん
        +x yiop ゔぃん みん りん うぃん
        +c yuio ゔん ゆん むん るん
        +v yuiop ゔぉん よん もん ろん をん
        +b yuiop ゔぇん いぇん めん れん うぇん
        +as io みゃ りゃ
        +sd io みゅ りゅ
        +df io みょ りょ
        +fg io みぇ りぇ
        +q hjkl; ぺ ぽ ぷ ぴ ぱ
        +q nm,./ ぺん ぽん ぷん ぴん ぱん
        +w iop 、 。 ・
        +w hjkl; げ ご ぐ ぎ が
        +w nm,./ げん ごん ぐん ぎん がん
        +e yuiop@ 『』{left} 「」{left} （）{left} 【】{left} 〈〉{left} ［］{left}
        +e hjkl; ぜ ぞ ず じ ざ
        +e nm,./ ぜん ぞん ずん じん ざん
        +r yuip ‥ ・ … ；
        +r hjkl; で ど づ ぢ だ
        +r nm,./ でん どん づん ぢん だん
        +t hjkl; べ ぼ ぶ び ば
        +t nm,./ べん ぼん ぶん びん ばん
        +l k; ゅ ゃ
        +j hk ぇ ょ
        +l; qwert ぴゃ ぎゃ じゃ ぢゃ びゃ
        +l; asdfg にゃ きゃ しゃ ちゃ ひゃ
        +kl qwert ぴゅ ぎゅ じゅ でゅ びゅ
        +kl asdfg にゅ きゅ しゅ ちゅ ひゅ
        +jk qwert ぴょ ぎょ じょ ぢょ びょ
        +jk asdfg にょ きょ しょ ちょ ひょ
        +hj qwert ぴぇ ぎぇ じぇ ぢぇ びぇ
        +hj asdfg にぇ きぇ しぇ ちぇ ふぇ
        +o ip ぃ ぁ
        +u yi ぉ ぅ
        +op g ふぁ
        +io r でぃ
        +io fg てぃ ふぃ
        +ui f とぅ
        +yu g ふぉ
        """#,
        // かわせみ配列(作者 semialt)
        // 出典: 作者の説明 https://github.com/semialt/kawasemi と，紅皿の「かわせみ配列.bnz」
        .kawasemi: #"""
        . 67890- {key} {key} {key} {key} {key} {key}
        . qwertyuiop@ に が じ で ば れ よ ゆ や を {key}
        . asdfghjkl; の か し と は え お う い あ
        . zxcvbnm,./_ な る ま て わ っ ん {key} {key} ー ・
        +a uio にょ にゅ にゃ
        +a hjkl; ね の ぬ に な
        +a nm,./ ねん のん ぬん にん なん
        +s 7- くぉ くぃ
        +s yuiop くぇ きょ きゅ きゃ くぁ
        +s hjkl; け こ く き か
        +s nm,./ けん こん くん きん かん
        +d - すぃ
        +d yuio しぇ しょ しゅ しゃ
        +d hjkl; せ そ す し さ
        +d nm,./ せん そん すん しん さん
        +f 6789 つぇ つぉ とぅ てぃ
        +f yuiop ちぇ ちょ ちゅ ちゃ つぁ
        +f hjkl; て と つ ち た
        +f nm,./ てん とん つん ちん たん
        +g 789 ふぉ ふゅ ふぃ
        +g yuiop ふぇ ひょ ひゅ ひゃ ふぁ
        +g hjkl; へ ほ ふ ひ は
        +g nm,./ へん ほん ふん ひん はん
        +x uio りょ りゅ りゃ
        +x hjkl; れ ろ る り ら
        +x nm,./ れん ろん るん りん らん
        +c uio みょ みゅ みゃ
        +c hjkl; め も む み ま
        +c nm,./ めん もん むん みん まん
        +v yuiop@ 『』{left} 「」{left} （）{left} 【】{left} 〈〉{left} ［］{left}
        +v jkl; ・ … ／ 《》{left}
        +v ,./ 、 ！ ？
        +b uio ぴょ ぴゅ ぴゃ
        +b hjkl; ぺ ぽ ぷ ぴ ぱ
        +b nm,./ ぺん ぽん ぷん ぴん ぱん
        +q 9 ゐ
        +q yuiop ゖ ょ ゅ ゃ ゎ
        +q hjkl; ぇ ぉ ぅ ぃ ぁ
        +q n,./ ゑ 、 。 ゕ
        +w 790 ぐぉ ぐぃ ぐゎ
        +w yuio@ ぐぇ ぎょ ぎゅ ぎゃ ぐぁ
        +w hjkl; げ ご ぐ ぎ が
        +w nm,./ げん ごん ぐん ぎん がん
        +e 9 ずぃ
        +e yuio じぇ じょ じゅ じゃ
        +e hjkl; ぜ ぞ ず じ ざ
        +e nm,./ ぜん ぞん ずん じん ざん
        +r 89 どぅ でぃ
        +r yuio ぢぇ ぢょ でゅ ぢゃ
        +r hjkl; で ど づ ぢ だ
        +r nm,./ でん どん づん ぢん だん
        +t 789 ゔぉ ゔゅ ゔぃ
        +t yuiop ゔぇ びょ びゅ びゃ ゔぁ
        +t hjkl; べ ぼ ぶ び ば
        +t nm,./ べん ぼん ぶん びん ばん
        """#,
        // ローマ字入力用 QWERTY(もとの考え https://tu3.jp/0846)
        // 出典: 紅皿の「ローマ字入力用QWERTY配列.bnz」
        .romajiChord: #"""
        . qwertyuiop {key} {key} {key} {key} {key} {key} {key} {key} {key} {key}
        . asdfghjkl {key} {key} {key} {key} {key} {key} {key} {key} {key}
        . zxcvbnm {key} {key} {key} {key} {key} {key} {key}
        +a qwrtyp くぁ わ ら た や ぱ
        +a sdfghjkl さ だ ふぁ が は じゃ か ぁ
        +a zxcvbnm ざ ぁ か ゔぁ ば な ま
        +i qwrtp くぃ うぃ り ち ぴ
        +i sdfghjkl し ぢ ふぃ ぎ ひ じ き ぃ
        +i zxcvbnm じ ぃ し ゔぃ び に み
        +u qwrtyp く う る つ ゆ ぷ
        +u sdfghjkl す づ ふ ぐ ふ じゅ く ぅ
        +u zxcvbnm ず ぅ く ゔ ぶ ぬ む
        +e qwrtyp くぇ うぇ れ て いぇ ぺ
        +e sdfghjkl せ で ふぇ げ へ じぇ け ぇ
        +e zxcvbnm ぜ ぇ せ ゔぇ べ ね め
        +o qwrtyp くぉ を ろ と よ ぽ
        +o sdfghjkl そ ど ふぉ ご ほ じょ こ ぉ
        +o zxcvbnm ぞ ぉ こ ゔぉ ぼ の も
        """#,
    ]
}
