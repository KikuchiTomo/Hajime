import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimeTestSupport
import Testing

/// リンクした辞書と取り込んだ辞書の代わり
@MainActor
private final class RegisteredWords: LinkedDictionaryReading, DictionaryLookup {
    let entries: [UserDictionaryEntry]
    private let imported: [DictionaryWord]
    init(linked: [UserDictionaryEntry], imported: [DictionaryWord]) {
        entries = linked
        self.imported = imported
    }
    func words(reading: String, in dictionary: ImportedDictionary) -> [DictionaryWord] { imported.filter { $0.reading == reading } }
}

/// 本物の Zenzai で日本語の打ち間違いを直す．モデルが要るので，環境変数 HAJIME_ZENZAI_MODEL にモデルの場所があるときだけ動かす
@Suite("日本語の打ち間違い(Zenzai)", .serialized, .enabled(if: ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"] != nil))
@MainActor
struct ReadingCorrectionTests {
    // 計算の部品(ggml の AVX2・AVX-512 など)が違うと，言語モデルの点の差は 0.7 ほどまで動く(2026-12-23)．
    // 直すか示すかを確かめる文は，どの部品でも結果が変わらないように，境目(DefaultSettings.correctionThresholds)から離れたものにする

    @Test("Space で変換すると打ち間違いを直す", arguments: [
        ("watashuhagakuseidesu", "学生"),
        ("arigatpugozaimasu", "ありがとう"),
    ])
    func corrects(keys: String, expected: String) throws {
        let marked = try convert(keys)
        #expect(marked.contains(expected))
    }

    /// 既知の未対応．「ようですね」も文の途中までは自然に読めるので，言語モデルの差は 5.4(「よいですね」が 217 倍)しか付かない．
    /// 1 打を隣のキーと間違える確率は約 870 分の 1 で，合わせると直す確率は 20% になり，「もしかして」の 50% に届かない．
    /// 文の終わりらしさ(ReadingCorrection.endScore)も，どちらの読みもほぼ同じ．境目を下げると，正しい文への案内が増える(20% でふつうの文 500 行の 7 → 17)．
    /// 文全体の意味を見て読みの点を付けられるようになったときに見直す
    @Test("どの部分も自然に読める打ち間違いは，まだ直さない(既知の未対応)")
    func naturalSlip() throws {
        let marked = try convert("kyounotenkihayoudesune")
        withKnownIssue("読みの点の差が小さい") {
            #expect(marked.contains("良いですね"))
        }
    }

    @Test("正しく打った語は直さない", arguments: ["konnnichiha", "henkann", "nihongonyuuryoku"])
    func keeps(keys: String) throws {
        let session = try makeSession()
        let before = live(session, keys)
        let after = marked(session.handle(KeyEvent(.space), context: InputContext()).actions)
        #expect(after == before || after == nil, "\(keys)")
    }

    @Test("R-20: 手の置き場所がずれたまま打った文は，設定をオンにすると直す", arguments: [
        ("stohsypi", "ありがとう"), ("arogatpi", "ありがとう"), ("yotodikuonrhsidimsdu", "よろしくおねがいします"),
        ("ohsyouhoxsimsdu", "おはようございます"), ("kyouhssmrfrdu", "きょうはあめです"),
        // 子音で終わる並びは，続きを打つかもしれないので止まっただけでは見直さない．Space のあとに直す
        ("lpmmmotojs", "こんにちは"), ("konnniyihs", "こんにちは"), ("oyukstrdsms", "おつかれさま"), ("synunasebb", "すみません"),
        ("arugatiygizaunasy", "ありがとうございます"), ("surtiywiijyrunasy", "しりょうをおくります"),
    ])
    func handShift(keys: String, expected: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        var settings = DefaultSettings.settings
        settings.handShiftCorrection = true
        let converter = engine.makeSession()
        let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(settings), typoService: service)
        _ = live(session, keys)
        var actions = session.settle(context: InputContext())
        if let request = session.correctionRequest {
            session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
        }
        actions += session.review(context: InputContext())
        if keys.last.map({ !"aiueo".contains($0) }) == true {
            actions = session.handle(KeyEvent(.space), context: InputContext()).actions
            if let request = session.lateCorrectionRequest {
                let corrections = await service.corrections(forKeys: request.keys, leftContext: request.leftContext)
                actions += session.applyLateCorrections(corrections, context: InputContext())
            }
        }
        #expect(marked(actions) == converter.candidates(for: expected).first?.text, "\(keys) → \(marked(actions) ?? "-")")
    }

    /// 登録した読みと，それを文の中で打ったキー．どれも，よく使う語と 1 打しか違わない
    @Test("R-02: ユーザー辞書・リンクした辞書・取り込んだ辞書に登録した読みは，そのとおりに打てば直しも示しもしない", arguments: [
        ("にっぽう", "日報 {date}", ["nippou", "nippouwokaku", "kyounonippouwokaku", "kinounonippouhakaita"]),
        ("おつかれさ", "お疲れさまでした．", ["otukaresa", "otukaresatokaku", "kaigidehaotukaresawoiretekudasai"]),
        ("よろしこ", "よろしくお願いします", ["yorosiko", "saigoniyorosikowoireru", "yorosikotokaku"]),
        ("ごめんなさ", "申し訳ございません", ["gomennnasa", "gomennnasawotukau"]),
        ("かいぎしす", "会議システム", ["kaigisisu", "kaigisisuwohiraku", "asitanokaigisisuha"]),
    ])
    func keepsRegistered(reading: String, word: String, typed: [String]) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        for source in ["ユーザー辞書", "リンク", "取り込み", "登録なし"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
            let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
            engine.apply(.zenzaiAndJinen)
            let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
            var settings = Settings.zenzaiAndJinen
            let entry = UserDictionaryEntry(reading: reading, word: word)
            if source == "ユーザー辞書" { settings.userDictionary = [entry] }
            if source == "取り込み" { settings.importedDictionaries = [ImportedDictionary(id: "e", name: "社内", wordCount: 1)] }
            engine.apply(settings)
            let linked = RegisteredWords(linked: source == "リンク" ? [entry] : [], imported: source == "取り込み" ? [DictionaryWord(reading: reading, word: word)] : [])
            if source == "リンク" { engine.setLinkedDictionaryEntries([entry]) }
            for keys in typed {
                let store = FakeSettings(settings)
                let converter = SupplementedConverter(engine.makeSession(), settings: store, calendar: FakeCalendar(), dictionaries: linked, linkedDictionaries: linked)
                let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: store, typoService: service)
                _ = live(session, keys)
                var actions = session.settle(context: InputContext())
                if let request = session.correctionRequest {
                    session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
                }
                actions += session.review(context: InputContext())
                let corrected = actions.contains { if case .setMarkedText(let text) = $0 { text.segments.contains { $0.style == .correction } } else { false } }
                let note = actions.compactMap { if case .showNote(let shown) = $0 { shown.text } else { nil } }.last
                print("登録 \(source) \(keys): 直した=\(corrected) 案内=\(note ?? "-") 文=\(marked(actions) ?? "-")")
                // 登録していないときの結果は，比べるために出すだけ(打ち間違いとして直してよい)
                guard source != "登録なし" else { continue }
                #expect(!corrected && note?.hasPrefix("もしかして") != true, "\(source) \(keys): \(note ?? "") \(marked(actions) ?? "-")")
            }
        }
    }

    @Test("R-02: 一度打ったとおりに確定した語(直されたら Esc で戻して確定)は，次に打っても直さない", arguments: [
        "nippou", "otukaresa", "yorosiko", "kaigisisu", "kyounonippouwokaku", "hinasannha", "konotaipoha", "nakanodesu",
    ])
    func keepsCommitted(keys: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        let store = FakeSettings(DefaultSettings.settings)
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: store, typoService: service,
                                   rejections: SettingsCorrectionRejections(settings: store))
        for time in 1...2 {
            _ = live(session, keys)
            var actions = session.settle(context: InputContext())
            if let request = session.correctionRequest {
                session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
            }
            actions += session.review(context: InputContext())
            let corrected = actions.contains { if case .setMarkedText(let text) = $0 { text.segments.contains { $0.style == .correction } } else { false } }
            let note = actions.compactMap { if case .showNote(let shown) = $0 { shown.text } else { nil } }.last
            print("確定 \(time) 回目 \(keys): 直した=\(corrected) 案内=\(note ?? "-") 文=\(marked(actions) ?? "-")")
            if time == 2 { #expect(!corrected, "\(keys)") }
            if corrected { _ = session.handle(KeyEvent(.escape), context: InputContext()) }
            _ = session.handle(KeyEvent(.enter), context: InputContext())
        }
    }

    @Test("R-02: 修正レベルが「高」でも，直した名前は Esc で打ったままに戻り，確定すると覚えて，次から直さない", arguments: [
        "asitahaburenndonnbearugugakuru", "kyouhaburenndonnbearugugakuru", "patorikkunuxyuzye", "kyouhapatorikkunuxyuzyegakuru",
    ])
    func rejectedAtHighSensitivity(keys: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        var settings = DefaultSettings.settings
        settings.correctionSensitivity = .aggressive
        let store = FakeSettings(settings)
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: store, typoService: service,
                                   rejections: SettingsCorrectionRejections(settings: store))
        /// 打って止まったあとに，直した所の印が付いているか
        func corrects() async -> Bool {
            var actions = keys.flatMap { session.handle(KeyEvent(.character($0)), context: InputContext()).actions }
            actions += session.settle(context: InputContext())
            if let request = session.correctionRequest {
                session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
            }
            actions += session.review(context: InputContext())
            let last = actions.compactMap { if case .setMarkedText(let text) = $0 { text } else { nil } }.last
            return last?.segments.contains { $0.style == .correction } == true
        }
        #expect(await corrects(), "この試験は，1 度目に直ることが前提")
        let reverted = session.handle(KeyEvent(.escape), context: InputContext()).actions
        #expect(marked(reverted) != nil)
        _ = session.handle(KeyEvent(.enter), context: InputContext())
        #expect(!store.current.correction.exceptions.isEmpty)
        #expect(await corrects() == false, "覚えた語句: \(store.current.correction.exceptions)")
    }

    /// 正しく打ったのに，前の版で自動で別の語に変わった文(改題して → 開催して，マージが → 卍が)
    private static let typedCorrectly = """
        kaidaisite kaidaisuru kaidaiwo kaidaino raibutaiposita konotaipoha mataraibutaipoka konoraibutaipoha ma-ziga hinasannha emoiga matarimowaka
        konoma-ziha konoemoiha matama-zika nakanodesu konotaipaha pearonnsitesimatta tyarisitesimatta tasukusitesimatta konou-ba-ha matarisukeka
        rebyu-sita pearonnga deguresita yuunakunngakita mataasainnka emoisita ohukaisitesimatta
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// 短い返事と，2〜5 キーの短い語
    private static let shortWords = """
        ee ii oo aa uu hai iie unn iya e a hou dou ie sou deha uun hee po yaru
        tte kome nde tui mou morai zari gara yome chuu ri sa mono oka ari ooku ora sugi yoku sinn
        uru oke aru chawa erabe komo ann kusa kaki node dake sann ne kurya mitai made ke mairu yonn eraba
        taro ika iki sha tou iro su mata ruru yaro ga dase jou simae kono tai ssho suri ppou siyo
        gare tigao owaru kamo dai pou naosa mote omoi kika zaru re miyo nite yara mirya oro omoo teki nee
        dosi simau ai surya noni iri iwaku daro ja garu keru suu besi yobe kire nara chau zu simao yaku
        nn kikya nu ttena wa tatte mawa tara itasu tto yuke motu nai erabu kiru mai ze ssu sei yo
        sono hosi owara kaka bakka taku kai nare kou nya koma kakya zo ori ka jaro oosi kata be kure
        baai ninn nari toiu kii inn kusai gari mazi yuku posi nanka ru garo yokya wai monn kura beku yuko
        zutu ba iko yomya nuko wara oki meku kya sinya owari chann tigau onn oko poki tigae suro iti dasu
        go yasui idu kkya oku komi suru morao dano suki simo ki oi nante
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// Space では，打ち終えたとみて短い入力も見直す(訂正を裏で求める係が無いとき)
    @Test("正しく打った文と短い語を，Space で変換しても打ち間違いとして直さない(ee → で，改題して → 開催して)")
    func keepsTypedCorrectly() throws {
        for keys in Self.typedCorrectly + Self.shortWords {
            let session = try makeSession()
            _ = live(session, keys)
            let actions = session.handle(KeyEvent(.space), context: InputContext()).actions
            let corrected = actions.contains { if case .setMarkedText(let text) = $0 { text.segments.contains { $0.style == .correction } } else { false } }
            #expect(!corrected, "\(keys) → \(marked(actions) ?? "-")")
        }
    }

    @Test("別の変換器で求めた訂正で，報告された打ち間違いを直す(打ち忘れ・余分な母音・入れ替わり)", arguments: [
        ("kyouhaitenkidesune", "kyouhaiitenkidesune"),
        ("kyouhaiteknidesune", "kyouhaiitenkidesune"),
        ("tututasakanagaookikatta", "tuttasakanagaookikatta"),
    ])
    func service(typed: String, expected: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let service = ZenzaiTypoService(zenzai: try ZenzaiModel.verified(at: URL(fileURLWithPath: path)), memoryDirectory: directory, versionString: "typo")
        let corrections = await service.corrections(forKeys: [typed], leftContext: nil)
        #expect(corrections[typed]?.first?.keys == expected)
    }

    @Test("英語の混ざる文は，打鍵が止まって見直しても，Space で変換しても英単語を日本語に直さない", arguments: [
        ("pythongasugoi", "pythonがすごい"),
        ("gitwotukau", "gitを使う"),
        ("konoIMEha", "このIMEは"),
        ("AAAmade", "AAAまで"),
    ])
    func keepsEnglish(keys: String, expected: String) throws {
        let lexicon = FakeLexicon(words: ["python", "git"])
        let reviewed = try makeSession(lexicon: lexicon)
        _ = live(reviewed, keys)
        let settled = marked(reviewed.settle(context: InputContext()) + reviewed.review(context: InputContext()))
        #expect(settled == nil || settled == expected, "\(keys)")
        var committed = ""
        for action in reviewed.handle(KeyEvent(.enter), context: InputContext()).actions {
            if case .commit(let text) = action { committed += text }
        }
        #expect(committed == expected)

        let converted = try makeSession(lexicon: lexicon)
        _ = live(converted, keys)
        _ = converted.handle(KeyEvent(.space), context: InputContext())
        committed = ""
        for action in converted.handle(KeyEvent(.enter), context: InputContext()).actions {
            if case .commit(let text) = action { committed += text }
        }
        #expect(committed == expected)
    }

    @Test("アプリと同じ道筋(打つ → 止まる → 別の変換器で訂正を求める → 見直す)で直すか示す", arguments: [
        "kyouhaitenkidesune", "kyouhaiteknidesune", "densyaninotutabakari", "siryouwookirimasu",
        "arigatpugozaimasu", "yorosikuonagaisimasu", "konnnitiwa", "tkitou", "nankatkitou", "wakeranai", "sorehawakeranaidesu",
        // 「nn」のあとの母音を打ち間違えた文(honno → honwo)と，ローマ字として読めない並びを英単語にした文(がくsり)
        "honnoyondekudasai", "watasihagakusridesita", "konichiha",
        // そこで文が終われない読みと，覚え違い
        "sumimasengaosietekudasaii", "arigatougozaimasi", "konoAPIhabenridesyu", "yomizurai", "karegasouyutta", "huinkigaii",
    ])
    func appFlow(keys: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: FakeSettings(), typoService: service)
        _ = live(session, keys)
        var actions = session.settle(context: InputContext())
        let request = session.correctionRequest
        #expect(request != nil, "\(keys): 訂正を求めない")
        if let request {
            let corrections = await service.corrections(forKeys: request.keys, leftContext: request.leftContext)
            session.provideCorrections(corrections)
        }
        actions += session.review(context: InputContext())
        let note = actions.compactMap { if case .showNote(let shown) = $0 { shown.text } else { nil } }.last
        let corrected = actions.contains { if case .setMarkedText(let text) = $0 { text.segments.contains { $0.style == .correction } } else { false } }
        print("通し \(keys): 直した=\(corrected) 案内=\(note ?? "-") 文=\(marked(actions) ?? "-")")
        #expect(corrected || note?.hasPrefix("もしかして") == true, "\(keys)")
    }

    @Test("アプリと同じ道筋で，打ってすぐ Space を押しても，裏で求めた訂正が届いたら変換を直すか，直した候補を「修正」の印つきで出す", arguments: [
        ("kyouhaitenkidesune", "いい"), ("densyaninotutabakari", "乗った"), ("arigatpugozaimasu", "ありがとう"), ("wakeranai", "分からない"),
        ("sorehawakeranaidesu", "分からない"), ("siryouwookirimasu", "送り"), ("nankatkitou", "適当"),
    ])
    func spaceRightAfterTyping(keys: String, expected: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: FakeSettings(), typoService: service)
        _ = live(session, keys)
        // 止まらずに Space を押す．変換はすぐに出る
        let space = session.handle(KeyEvent(.space), context: InputContext())
        #expect(space.actions.contains { if case .showLattice = $0 { true } else { false } }, "\(keys): 変換がすぐ出ない")
        #expect(space.actions.contains(.awaitCorrections), "\(keys): 訂正を頼まない")
        let request = try #require(session.lateCorrectionRequest)
        let corrections = await service.corrections(forKeys: request.keys, leftContext: request.leftContext)
        let late = session.applyLateCorrections(corrections, context: InputContext())
        // 印は注目している文節の候補にだけ付くので，→ で文節を移りながら集める
        var panels = late
        for _ in 0..<4 { panels += session.handle(KeyEvent(.right), context: InputContext()).actions }
        let lattices = panels.compactMap { if case .showLattice(let panel) = $0 { panel } else { nil } }
        let corrected = late.contains { if case .setMarkedText(let text) = $0 { text.segments.contains { $0.style == .correction } } else { false } }
        // 示すだけのときは，選んでいる候補を変えずに，その文節へ直した候補を足す
        let offered = lattices.flatMap(\.columns).flatMap { zip($0.alternatives, $0.alternativeNotes) }.filter { $0.1 == "修正" }.map(\.0)
        print("Space すぐ \(keys): 直した=\(corrected) 修正の候補=\(offered) 文=\(marked(late) ?? "-")")
        #expect(marked(late)?.contains(expected) == true || offered.contains { $0.contains(expected) }, "\(keys)")
    }

    @Test("直した語句だけに補正の印を付ける(入力中の文字・分岐図)", arguments: [
        ("asitahaahmedesu", "雨", "雨です"),
    ])
    func marksCorrectedWord(keys: String, word: String, clause: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        var settings = DefaultSettings.settings
        settings.initialFocus = .automatic
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: FakeSettings(settings), typoService: service)
        _ = live(session, keys)
        var actions = session.settle(context: InputContext())
        if let request = session.correctionRequest {
            session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
        }
        actions += session.review(context: InputContext())
        let text = try #require(actions.compactMap { if case .setMarkedText(let text) = $0 { text } else { nil } }.last)
        let corrected = text.segments.filter { $0.style == .correction }.map(\.text)
        #expect(corrected == [word], "\(keys): \(text.segments.map { "\($0.text):\($0.style)" })")
        let lattice = session.handle(KeyEvent(.space), context: InputContext()).actions
            .compactMap { if case .showLattice(let panel) = $0 { panel } else { nil } }.last
        #expect(lattice?.columns.filter(\.isCorrected).map(\.text) == [clause])
    }

    @Test("綴りを直した英単語は，打鍵が止まって日本語の見直しをしても英単語のまま(日本語として直せないとき)", arguments: [
        ("pthon", "pthon", "python"), ("pthonga", "pthon", "pythonが"), ("pyhtonwotukau", "pyhton", "pythonを使う"),
        ("jvascriptdekaku", "jvascript", "javascriptで書く"),
    ])
    func englishMisspellingKept(keys: String, typo: String, expected: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        // macOS の綴りの候補と同じく，英単語の一部(jvascri の scri)にも候補を返す
        var suggestions = Self.macSuggestions
        suggestions[typo] = [String(expected.prefix { $0.isASCII })]
        let lexicon = FakeLexicon(words: Self.macWords, suggestions: suggestions)
        let session = InputSession(converter: engine.makeSession(), lexicon: lexicon, settings: FakeSettings(), typoService: service)
        let typed = live(session, keys)
        var actions = session.settle(context: InputContext())
        if let request = session.correctionRequest {
            session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
        }
        actions += session.review(context: InputContext())
        let text = marked(actions) ?? typed ?? ""
        #expect(text.hasPrefix(String(expected.prefix { $0.isASCII })) && !text.contains { $0.isASCII && $0.isUppercase }, "\(keys) → \(text)")
    }

    /// macOS の綴りの候補(NSSpellChecker)が返す値．macOS で確かめたもの
    private static let macWords: Set<String> = ["javascript", "script", "scrip"]
    private static let macSuggestions: [String: [String]] = [
        "jvascript": ["javascript"], "scri": ["sari", "seri", "scry", "scar", "scare", "score"],
        "script": ["scrips", "scrip", "scripts"], "scrip": ["scrim", "scrap", "strip", "scrimp", "scrips", "script"],
    ]

    private func makeSession(lexicon: FakeLexicon = FakeLexicon()) throws -> InputSession {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: try ZenzaiModel.verified(at: URL(fileURLWithPath: path)))
        engine.apply(.zenzaiAndJinen)
        return InputSession(converter: engine.makeSession(), lexicon: lexicon, settings: FakeSettings())
    }

    private func convert(_ keys: String) throws -> String {
        let session = try makeSession()
        _ = live(session, keys)
        return marked(session.handle(KeyEvent(.space), context: InputContext()).actions) ?? ""
    }

    @Test("英単語の綴りの候補があっても，日本語の打ち間違いとして直せるなら日本語にする", arguments: [
        ("arigatpugozaimasu", "ありがとうございます"), ("yorpsikuonegaisimasu", "よろしくお願いします"),
        // 英単語の綴りの誤りのあとに日本語が続くもの．英単語全体(jvascript)には macOS と同じ候補を返す
        ("jvascriptdekaku", "javascriptで書く"),
    ])
    func japaneseWinsOverEnglishSpelling(keys: String, expected: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        // macOS の綴りの候補のように，読めない並びのどの部分にも 1 字違いの英単語を返す(tkito → bkito)
        let tails = (1...keys.count).map { String(keys.suffix($0)) } + (1...keys.count).map { String(keys.prefix($0)) }
        var suggestions = Dictionary(uniqueKeysWithValues: Set(tails).map { ($0, ["b" + $0.dropFirst()]) })
        suggestions.merge(Self.macSuggestions) { _, mac in mac }
        let lexicon = FakeLexicon(words: Self.macWords, suggestions: suggestions)
        let session = InputSession(converter: engine.makeSession(), lexicon: lexicon, settings: FakeSettings(), typoService: service)
        let typed = live(session, keys)
        var actions = session.settle(context: InputContext())
        if let request = session.correctionRequest {
            session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
        }
        actions += session.review(context: InputContext())
        let text = marked(actions) ?? typed ?? ""
        #expect(text == expected, "\(keys) → \(text)")
    }

    @Test("前の行に直らないまま確定した同じ誤りがあっても，「もしかして」で示す(自動では直さない)")
    func suggestsDespiteSameErrorInLeftContext() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "typo", zenzai: model)
        engine.apply(.zenzaiAndJinen)
        let service = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        let context = InputContext(precedingText: "昨日は雨でした\n今日は遺伝機ですね\n")
        let session = InputSession(converter: engine.makeSession(), lexicon: FakeLexicon(), settings: FakeSettings(), typoService: service)
        for key in "kyouhaitenkidesune" { _ = session.handle(KeyEvent(.character(key)), context: context) }
        var actions = session.settle(context: context)
        if let request = session.correctionRequest {
            session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
        }
        actions += session.review(context: context)
        let note = actions.compactMap { if case .showNote(let shown) = $0 { shown.text } else { nil } }.last
        let corrected = actions.contains { if case .setMarkedText(let text) = $0 { text.segments.contains { $0.style == .correction } } else { false } }
        #expect(!corrected)
        #expect(note?.hasPrefix("もしかして") == true, "\(note ?? "-")")
    }

    @Test("打っているあいだに前もって求めても，途中で取り消しても，求めた訂正は前もって求めないときと同じ", arguments: [
        ("kyounotenkihayoudesune", nil as String?),
        ("watashuhagakuseidesu", "昨日は雨でした"),
        ("tututasakanagaookikatta", nil),
    ])
    func prefetchKeepsResults(keys: String, leftContext: String?) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"])
        let model = try ZenzaiModel.verified(at: URL(fileURLWithPath: path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-typo-\(UUID().uuidString)")
        let plain = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        let prefetched = ZenzaiTypoService(zenzai: model, memoryDirectory: directory, versionString: "typo")
        // 1 キーごとに前もって求め，次のキーが来たように途中で取り消す．最後だけ求め終える
        for length in DefaultSettings.minimumKeysForLiveCorrection...keys.count {
            let prefix = String(keys.prefix(length))
            let task = Task { await prefetched.prefetch(forKeys: [prefix], leftContext: leftContext) }
            if length < keys.count {
                try? await Task.sleep(for: .milliseconds(20))
                task.cancel()
            }
            await task.value
        }
        let expected = await plain.corrections(forKeys: [keys], leftContext: leftContext)
        let actual = await prefetched.corrections(forKeys: [keys], leftContext: leftContext)
        let expectedCorrections = try #require(expected[keys])
        let actualCorrections = try #require(actual[keys])
        // 候補(キー・読み・手間)は同じ．Zenzai の点数は，llama.cpp が前に求めた途中の計算(KV キャッシュ)を
        // 使い回すかどうかで浮動小数の端が揺れるので，揺れの幅(scoreTolerance)までは同じとみなす
        #expect(actualCorrections.count == expectedCorrections.count, "\(keys)")
        for correction in expectedCorrections {
            let other = actualCorrections.first { $0.keys == correction.keys }
            #expect(other.map { Self.isSame($0, correction) } == true, "\(keys)")
        }
        // 直すか，示すか，何もしないかの判定も同じ
        let rule = ReadingCorrectionRule(level: .standard)
        let typed = try #require(expectedCorrections.first { $0.isUnchanged })
        let reading = KanaWidth.hiragana(from: typed.reading)
        #expect(rule.decision(among: actualCorrections, reading: reading).map(Self.decisionKey) == rule.decision(among: expectedCorrections, reading: reading).map(Self.decisionKey), "\(keys)")
    }

    /// Zenzai の点数の揺れとみなす幅．直す・示すの境目(確率の比)に効かないほど小さい
    private static let scoreTolerance = 0.01

    private static func isSame(_ lhs: ReadingCorrection, _ rhs: ReadingCorrection) -> Bool {
        func close(_ a: Double?, _ b: Double?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            return (a - b).magnitude <= Self.scoreTolerance
        }
        return lhs.keys == rhs.keys && lhs.reading == rhs.reading && lhs.cost == rhs.cost
            && close(lhs.score, rhs.score) && close(lhs.contextFreeScore, rhs.contextFreeScore)
    }

    private static func decisionKey(_ decision: ReadingCorrectionRule.Decision) -> String {
        switch decision {
        case .apply(let correction): "apply " + correction.keys
        case .suggest(let correction): "suggest " + correction.keys
        }
    }

    private func live(_ session: InputSession, _ keys: String) -> String? {
        var result: String?
        for key in keys { result = marked(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) ?? result }
        return result
    }

    private func marked(_ actions: [ClientAction]) -> String? {
        actions.compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } }.last
    }
}
