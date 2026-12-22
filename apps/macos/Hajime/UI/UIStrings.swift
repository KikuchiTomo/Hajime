import HajimeApplication
import HajimeDomain

/// 画面に出す文言の置き場所．多言語にするときは Localizable.xcstrings に移す
enum UIStrings {
    /// 打っているあいだの続く語句の予測のウィンドウ
    enum Prediction {
        /// VoiceOver で読み上げる文
        static func announcement(_ text: String) -> String { "予測 \(text)" }
    }

    enum Candidate {
        static func variantsPosition(_ index: Int, _ total: Int) -> String { "文字種 \(index) / \(total)" }
        static func position(_ index: Int, _ total: Int) -> String { "\(index) / \(total)" }
        /// 語の意味のカードに入らなかった同音語の数
        static func more(_ count: Int) -> String { "+\(count)" }
        /// 意味が 2 つ以上あるときの，意味の番号(語の意味のカードの角丸の四角に入れる)
        static func senseNumber(_ number: Int) -> String { "\(number)" }
        /// コマンドの候補を読み上げる文(「コマンド、Claude を開く」)
        static func commandAnnouncement(_ title: String) -> String { "\(CandidatePanel.commandAnnotation)、\(title)" }
        /// ユーザー辞書の語のコメントを，候補に続けて読み上げる文(「ピヨ株式会社、コメント、東京都千代田区…」)
        static func commentAnnouncement(_ text: String, comment: String) -> String { "\(text)、コメント、\(comment)" }
    }

    /// 連想変換(R-18)
    enum Association {
        static let section = "連想変換"
        static let enabled = "連想変換"
        static let limit = "連想の候補数"
        static let hint = "連想の案内を表示"
        static let dictionaries = "連想辞書"
        static let empty = "連想辞書はありません"
        static let importFile = "連想辞書をインポート…"
        static let tooMany = "インポートできる連想辞書は \(DefaultSettings.maximumAssociationDictionaries) 個までです"
        static let importFailed = "ファイルのサイズまたは形式が正しくないため、連想辞書をインポートできませんでした。"
        static let note = "上の辞書ほど優先"
        /// 読み込めるファイルの例の行(同じ意味の単語を「,」で区切った 1 行)
        static let fileExample = "美しい,綺麗,麗しい"
        static func imported(_ count: Int) -> String { "\(count.formatted()) 件をインポートしました" }
        static func summary(_ dictionary: AssociationDictionary) -> String { "\(dictionary.groupCount.formatted()) 件" }
        /// 連想の一覧の見出しの前に置く言葉
        static let headingPrefix = "連想"
        static func groupPosition(_ index: Int, _ total: Int) -> String { "\(index) / \(total)" }
        /// 連想の一覧の足元の案内．キーはキー設定の表で，変換中にそのコマンドに割り当てた最初のキー(R-17)
        static func hints(for keymap: Keymap) -> [KeyHint] {
            KeyHint.make(IndicatorLabels.associationHints, keymap: keymap)
        }
    }

    /// 取り込んだ辞書(R-16)
    /// 手のずれ・うろ覚えの語・動的なユーザー辞書・コマンド・変換マクロ(R-02・R-16・R-18・R-22)
    enum Extras {
        static let handShift = "手の位置のずれを修正(試験的)"
        /// 項目名の横に出す，その設定で出る候補の見本(打った文字と候補)
        static let looseReadingsExample = DefaultSettings.looseReadingsExample
        static let phoneticSpellingExample = DefaultSettings.phoneticSpellingExample
        static let handShiftExample = DefaultSettings.handShiftExample
        static let englishTermCandidatesExample = DefaultSettings.englishTermCandidatesExample
        static let handShiftNote = "片手か両手が 1 キー横にずれた状態で入力した文を修正します。"
        static let looseReadings = "誤って記憶したカタカナ語の候補"
        static let looseReadingsNote = "「\(looseReadingsExample.reading)」から「\(looseReadingsExample.candidate)」のように、読みを誤って覚えている単語を候補に表示します。"
        static let phoneticSpelling = "発音から推定した英単語の候補"
        static let phoneticSpellingNote = "「\(phoneticSpellingExample.reading)」から「\(phoneticSpellingExample.candidate)」のように、発音どおりに綴った英単語の正しい綴りを候補に表示します。"
        static let englishTermCandidates = "英単語を候補に表示"
        static let englishWordCandidates = "文中の英単語も候補に表示"
        static let commonEnglishWordPosition = "よく使う英単語の位置"
        static let otherEnglishWordPosition = "そのほかの英単語の位置"
        static let otherEnglishWordMinimumLength = "そのほかの英単語の文字数"
        static let englishWordHidden = "表示しない"
        /// 英単語の位置の値(「2 番目」)．そのほかの英単語の範囲の上の端は「表示しない」
        static func englishWordPositionValue(_ position: Int) -> String {
            position < DefaultSettings.hiddenEnglishWordPosition ? "\(position) 番目" : englishWordHidden
        }
        /// そのほかの英単語の文字数の値(「5 文字以上」)
        static func englishWordLengthValue(_ length: Int) -> String { "\(length) 文字以上" }
        static let englishTerms = "追加した単語"
        static let englishTermsSection = "英単語"
        static let englishTermPlaceholder = "表記どおりの単語"
        /// 英語の語の欄の入力の例
        static let englishTermPrompt = "例: OpenAI"
        static let englishTermsEmpty = "追加した単語はありません"
        static let invalidEnglishTerm = "単語は \(DefaultSettings.englishTermLengthRange.lowerBound)〜\(DefaultSettings.englishTermLengthRange.upperBound) 文字の英字にしてください"
        static let dynamicDictionary = "書式の展開"
        static let commandsPage = "コマンド"
        static let commandsSection = "コマンド"
        static let launcherCommands = "読みでコマンドを実行"
        /// コマンドを同期しないことを示す 1 行
        static let commandsStoredLocally = "この Mac にのみ保存"
        static let commandReading = "読み"
        static let commandTitle = "名前"
        static let commandKind = "動作"
        static let commandTarget = "対象"
        static let commandsEmpty = "コマンドはありません"
        static let addCommand = "コマンドを追加…"
        static let editCommand = "編集…"
        static let removeCommand = "削除"
        static let chooseApplication = "アプリを選択…"
        static let chooseFile = "ファイルを選択…"
        static let invalidCommand = "読み・名前・対象を確認してください"
        static let tooManyCommands = "これ以上コマンドを追加できません"
        static let save = "保存"
        static let cancel = "キャンセル"
        static let targetPlaceholderURL = "https://"
        static let targetPlaceholderShortcut = "ショートカットの名前"
        static let macrosSection = "変換マクロ"
        static let conversionMacros = "連想変換で変換マクロも表示"
        static let macroPattern = "書式"
        static let macrosEmpty = "変換マクロはありません"
        static let invalidMacro = "{text} か {reading} を含めてください"
        static let macroSkipsSameReading = "読み付きのマクロを省略"
        static let tryMacros = "変換マクロを試す"
        static let tryMacroWord = "試す単語"
        static let tryMacroReading = "読み"
        static let macroShortcuts = "マクロのショートカット(変換中)"
        static let macroShortcut = "ショートカット"
        static let macroShortcutClear = "ショートカットを外す"
        static let macroShortcutNeedsModifier = "修飾キーと組み合わせてください"
        static let macroShortcutOverlapsMacro = "キーが上のマクロと重複しているため、ショートカットは動作しません"

        static func macroShortcutOverlapsKeymap(_ command: String) -> String {
            "キーがキー設定の「\(command)」と重複しているため、ショートカットは動作しません"
        }

        static func label(for kind: LauncherCommand.Kind) -> String {
            switch kind {
            case .openApplication: "アプリを開く"
            case .openURL: "Web ページを開く"
            case .openFile: "ファイルを開く"
            case .runShortcut: "ショートカットを実行"
            }
        }
    }

    /// 単語と変換マクロに書ける書き方のチップ(R-21・R-22．TemplateReference)．見出しは短い言葉だけにし，意味はチップにポインターを載せたときに出す．
    /// まとまりとチップは Windows の strings.rs の templates と同じ(tools/check/check_strings.py が確かめる)
    enum Templates {
        /// 単語に書ける書き方(ユーザー辞書)
        static let word = TemplateReference(groups)
        /// 変換マクロに書ける書き方．単語に書けるものに，選んでいる語と読みを足す
        static let macro = TemplateReference([textGroup] + groups)
        /// 欄の右の「{ }」のボタン(チップを開け閉めする)の読み上げとツールチップ
        static let button = "書式"
        static let buttonHelp = "日付・時刻・乱数などの書式"

        private static let textGroup = TemplateReference.Group(title: "単語", kind: .syntax, items: [
            .init("{text}", "選択中の単語"),
            .init("{reading}", "読み"),
            .init("{reading|katakana}", "読みのカタカナ"),
            .init("{reading|romaji}", "読みのローマ字"),
        ])

        private static let groups: [TemplateReference.Group] = [
            .init(title: "日時", kind: .syntax, items: [
                .init("{date}", "今日の日付"),
                .init("{time}", "今の時刻"),
                .init("{datetime}", "今の日時"),
                .init("{date:M月D日(ddd)}", "書式指定の日付"),
                .init("{time:A K時m分}", "書式指定の時刻"),
                .init("{utc}", "協定世界時の日時"),
                .init("{unixtime}", "UNIX 時間(秒)"),
            ]),
            .init(title: "日時の計算", kind: .syntax, items: [
                .init("{date+1d}", "明日"),
                .init("{date-1d}", "昨日"),
                .init("{date+1w}", "1 週間後"),
                .init("{date+1M}", "1 か月後"),
                .init("{date+1y}", "1 年後"),
                .init("{time+30m}", "30 分後"),
                .init("{time+2h}", "2 時間後"),
                .init("{date+3b}", "3 営業日後(土日と祝日を除く)"),
                .init("{date@fri}", "今週の金曜日"),
                .init("{date+1w@mon}", "来週の月曜日"),
                .init("{date@1}", "今月 1 日"),
                .init("{date@end}", "今月末"),
                .init("{date+1M@1}", "来月 1 日"),
            ]),
            .init(title: "暦", kind: .syntax, items: [
                .init("{date:GGE年M月D日}", "和暦"),
                .init("{date:GGEE年}", "1 年を「元年」と書く和暦"),
                .init("{date:GGEE年M月D日|kansuji}", "漢数字の和暦"),
                .init("{date:FFFF年度}", "年度(4 月始まり)"),
                .init("{date:NN}", "和風月名"),
                .init("{date:JJ}", "干支"),
                .init("{holiday}", "祝日の名前(祝日でなければ空)"),
                .init("{holiday:平日}", "祝日の名前(祝日でなければ「平日」)"),
            ]),
            .init(title: "数", kind: .syntax, items: [
                .init("{days:12/25}", "12 月 25 日までの日数"),
                .init("{days:2027-03-31}", "2027 年 3 月 31 日までの日数"),
                .init("{age:1990-04-01}", "1990 年 4 月 1 日生まれの満年齢"),
                .init("{date:DDD}", "年の何日目か"),
                .init("{date:WW}", "週番号(ISO 8601)"),
                .init("{date:Q}", "四半期"),
            ]),
            .init(title: "挨拶", kind: .syntax, items: [
                .init("{season}", "その月の時候の挨拶"),
                .init("{greeting}", "時刻に合った挨拶"),
            ]),
            .init(title: "乱数", kind: .syntax, items: [
                .init("{uuid}", "UUID", codeValue: true),
                .init("{uuid|lower}", "小文字の UUID", codeValue: true),
                .init("{random:1-6}", "1〜6 の整数"),
                .init("{alnum:8}", "英数字 8 文字", codeValue: true),
                .init("{hex:8}", "16 進数 8 桁", codeValue: true),
                .init("{pick:はい,いいえ}", "ランダムに 1 つ"),
            ]),
            .init(title: "括弧", kind: .syntax, items: [
                .init("{{", "「{」の文字"),
                .init("}}", "「}」の文字"),
            ]),
            .init(title: "変換", kind: .filter, items: [
                .init("|upper", "大文字", sample: "{date:MMM|upper}"),
                .init("|lower", "小文字", sample: "{date:EEE|lower}"),
                .init("|capitalize", "先頭のみ大文字", sample: "{date:EEE|lower|capitalize}"),
                .init("|katakana", "カタカナ", sample: "{greeting|katakana}"),
                .init("|hiragana", "ひらがな", sample: "{greeting|katakana|hiragana}"),
                .init("|halfwidth", "半角カタカナ", sample: "{greeting|halfwidth}"),
                .init("|fullwidth", "全角英数", sample: "{date|fullwidth}"),
                .init("|ascii", "半角英数", sample: "{date|fullwidth|ascii}"),
                .init("|romaji", "ローマ字", sample: "{greeting|romaji}"),
                .init("|snake", "スネークケース", sample: "{date:MMMM EEEE|snake}", codeValue: true),
                .init("|camel", "キャメルケース", sample: "{date:MMMM EEEE|camel}", codeValue: true),
                .init("|pascal", "パスカルケース", sample: "{date:MMMM EEEE|pascal}", codeValue: true),
                .init("|kebab", "ケバブケース", sample: "{date:MMMM EEEE|kebab}", codeValue: true),
                .init("|url", "URL エンコード", sample: "{date:NN|url}", codeValue: true),
                .init("|length", "文字数", sample: "{greeting|length}"),
                .init("|kansuji", "漢数字", sample: "{date:YYYY|kansuji}"),
                .init("|kanjidigits", "漢数字(位取りなし)", sample: "{date:YYYY|kanjidigits}"),
                .init("|daiji", "大字", sample: "{date:YYYY|daiji}"),
                .init("|comma", "3 桁区切り", sample: "{unixtime|comma}"),
                .init("|circled", "丸数字", sample: "{date:D|circled}"),
                .init("|html", "HTML エスケープ", sample: "{pick:<b>|html}", codeValue: true),
                .init("|base64", "Base64", sample: "{date|base64}", codeValue: true),
                .init("|upper|fullwidth", "左から順に適用", sample: "{date:MMM|upper|fullwidth}"),
            ]),
            .init(title: "書式", kind: .formatSymbol, items: [
                .init("YYYY", "年", sample: "{date:YYYY}"),
                .init("YY", "年(下 2 桁)", sample: "{date:YY}"),
                .init("MM", "月(2 桁)", sample: "{date:MM}"),
                .init("M", "月", sample: "{date:M}"),
                .init("MMMM", "英語の月", sample: "{date:MMMM}"),
                .init("MMM", "英語の月(略)", sample: "{date:MMM}"),
                .init("DD", "日(2 桁)", sample: "{date:DD}"),
                .init("D", "日", sample: "{date:D}"),
                .init("DDDD", "年の何日目か(3 桁)", sample: "{date:DDDD}"),
                .init("DDD", "年の何日目か", sample: "{date:DDD}"),
                .init("dddd", "曜日", sample: "{date:dddd}"),
                .init("ddd", "曜日(略)", sample: "{date:ddd}"),
                .init("EEEE", "英語の曜日", sample: "{date:EEEE}"),
                .init("EEE", "英語の曜日(略)", sample: "{date:EEE}"),
                .init("hh", "時(24 時間制、2 桁)", sample: "{time:hh}"),
                .init("h", "時(24 時間制)", sample: "{time:h}"),
                .init("KK", "時(12 時間制、2 桁)", sample: "{time:KK}"),
                .init("K", "時(12 時間制)", sample: "{time:K}"),
                .init("A", "午前・午後", sample: "{time:A}"),
                .init("AA", "AM・PM", sample: "{time:AA}"),
                .init("mm", "分(2 桁)", sample: "{time:mm}"),
                .init("m", "分", sample: "{time:m}"),
                .init("ss", "秒(2 桁)", sample: "{time:ss}"),
                .init("s", "秒", sample: "{time:s}"),
                .init("GG", "元号", sample: "{date:GG}"),
                .init("E", "元号の年", sample: "{date:E}"),
                .init("EE", "元号の年(1 年は「元」)", sample: "{date:EE}"),
                .init("FFFF", "年度(4 月始まり)", sample: "{date:FFFF}"),
                .init("FF", "年度(下 2 桁)", sample: "{date:FF}"),
                .init("NN", "和風月名", sample: "{date:NN}"),
                .init("JJ", "干支", sample: "{date:JJ}"),
                .init("WW", "週番号(2 桁)", sample: "{date:WW}"),
                .init("W", "週番号", sample: "{date:W}"),
                .init("Q", "四半期", sample: "{date:Q}"),
                .init("ZZ", "時間帯", sample: "{time:ZZ}"),
                .init("'Q'", "' で囲んだ文字はそのまま出力", sample: "{date:'Q'Q}"),
            ]),
        ]
    }

    /// 専門用語の辞書(R-29)．分野の名前は core の TermField.name(分岐図と同じ名前)
    enum Terms {
        static let enabled = "専門用語辞書を使用"
        static let fields = "分野"
    }

    /// 辞書のファイルを取り込む前に中身を見せるシート(ImportPreview)
    enum ImportPreview {
        static let line = "行"
        static let all = "すべて"
        static let defaulted = "名詞で登録"
        static let unreadable = "形式エラー"
        static let meaning = "意味"
        static let words = "単語"
        static func filter(_ name: String, _ count: Int) -> String { "\(name) \(count.formatted())" }
        /// 品詞の列が無い・知らない品詞の行に添えるツールチップ
        static let defaultedHelp = "品詞がないため名詞で登録"
        static let unreadableHelp = "形式エラーのためスキップ"
        /// 表の行の読み上げ(行の番号・列の値・意味を「、」でつなぐ)
        static func row(line: Int, values: [String]) -> String {
            (["\(line.formatted()) 行目"] + values).joined(separator: "、")
        }
        static func format(_ format: HajimeDomain.ImportPreview.Format) -> String {
            switch format {
            case .tabSeparated: "タブ区切り"
            case .commaSeparated: "カンマ区切り"
            case .skk: "SKK"
            case .propertyList: "macOS のユーザ辞書"
            }
        }
        static func importButton(_ count: Int, _ kind: HajimeDomain.ImportPreview.Kind) -> String {
            kind == .association ? "\(count.formatted()) 件をインポート" : "\(count.formatted()) 単語をインポート"
        }
    }

    enum Dictionaries {
        static let userWords = "登録した単語"
        static let imported = "インポートした辞書"
        static let terms = "専門用語"
        static let empty = "インポートした辞書はありません"
        static let importFile = "辞書をインポート…"
        static let reimport = "再読み込み…"
        static let name = "名前"
        static let field = "分野"
        static let fieldPrompt = "電気・法律など"
        static let condition = "使用条件"
        static let always = "常に"
        static let apps = "指定したアプリ"
        static let context = "文脈に応じて"
        static let addApp = "アプリを追加…"
        static let moveUp = "優先度を上げる"
        static let moveDown = "優先度を下げる"
        static let showDetails = "詳細を表示"
        static let hideDetails = "詳細を隠す"
        static let tooMany = "インポートできる辞書は \(DefaultSettings.maximumImportedDictionaries) 個までです"
        static let importFailed = "ファイルのサイズまたは形式が正しくないため、辞書をインポートできませんでした。"
        static let note = "上の辞書ほど優先"
        static func imported(_ count: Int) -> String { "\(count.formatted()) 単語をインポートしました" }

        static func summary(_ dictionary: ImportedDictionary) -> String {
            let condition = switch dictionary.condition {
            case .always: always
            case .apps(let apps): "\(Dictionaries.apps) \(apps.count) 個"
            case .context: context
            }
            let field = dictionary.field.isEmpty ? "" : "\(dictionary.field)・"
            return "\(field)\(dictionary.wordCount.formatted()) 単語・\(condition)"
        }
    }

    /// 追加の語彙(利用者が選んだファイルから入れる大きい辞書)
    enum ExtraVocabulary {
        static let title = "拡張辞書"
        static let installing = "ファイルを確認しています…"
        static let add = "ファイルから追加…"
        static let remove = "拡張辞書を削除"
        static let note = "配布しているファイル(hajime-dictionary-…-large.tar.gz)を選択してください。"

        static let notInstalled = "拡張辞書は追加されていません"
        static let inUse = "使用中"
        static let startsNextTime = "拡張辞書は次の起動から使用できます。"
        static let endsNextTime = "拡張辞書は次の起動時に削除されます。"
        static let rejected = "拡張辞書が破損しているため、再度追加してください。"
        static let notVocabulary = "このファイルは、この Hajime IME では使用できません"
        static let unreadable = "ファイルを読み込めません"
        static let writeFailed = "拡張辞書を追加できないため、ディスクの空き容量を確認してください。"

        static func label(for state: ExtraVocabularyStatus.State) -> String {
            switch state {
            case .notInstalled: notInstalled
            case .inUse: inUse
            case .startsNextTime: startsNextTime
            case .endsNextTime: endsNextTime
            case .rejected: rejected
            }
        }

        static func message(for failure: SettingsFileFailure) -> String {
            switch failure {
            case .notVocabulary: notVocabulary
            case .writeFailed: writeFailed
            default: unreadable
            }
        }
    }

    /// リンクしたファイル(利用者が管理する辞書のファイルを読み取り専用で参照する．R-32)
    enum LinkedDictionaries {
        static let title = "リンクしたファイル"
        static let empty = "リンクしたファイルはありません"
        static let addFile = "ファイルを追加…"
        static let reload = "今すぐ再読み込み"
        static let disabled = "無効"
        static let notRead = "まだ読み込んでいません"
        static let missing = "ファイルが見つかりません"
        static let unreadable = "ファイルを読み込めません"
        static let tooLarge = "ファイルが大きすぎます"
        static let tooManyEntries = "単語が多すぎます"
        static let invalidPath = "このファイルはリンクできません"
        static let alreadyLinked = "このファイルはすでにリンクしています"
        /// 一覧の下の説明．確認の間隔は書き写さず，DefaultSettings の値から作る(Windows と Linux は目録の同じ値から作る．strings.rs の linked::note)
        static let note = "上書き動作は行いません。ファイルが編集されると\(interval(DefaultSettings.linkedDictionaryCheckInterval))で変換候補として反映されます。"
        static let tooMany = "リンクできるファイルは \(DefaultSettings.maximumLinkedDictionaries) 個までです"

        /// 確認の間隔(秒)の言い方．分で割り切れる長さは分，ほかは秒で言う(strings.rs の linked::interval と同じ決まり)
        static func interval(_ seconds: Double) -> String {
            let seconds = Int(seconds)
            return seconds >= 60 && seconds.isMultiple(of: 60) ? "約 \(seconds / 60) 分" : "約 \(seconds) 秒"
        }

        /// 一覧の行に添える状態(単語の数・読み飛ばした行の数・最後に読んだ時刻)．
        /// 読めなかったときは，読み込んだとは書かず，確認した時刻と使い続けている前回の単語の数を出す
        static func summary(_ status: LinkedDictionaryStatus, isEnabled: Bool) -> String {
            guard isEnabled else { return disabled }
            guard let lastReadAt = status.lastReadAt else { return notRead }
            let time = lastReadAt.formatted(date: .abbreviated, time: .shortened)
            guard status.failure == nil else {
                return status.entryCount > 0 ? "\(time) に確認・前回の \(status.entryCount.formatted()) 単語を使用中" : "\(time) に確認"
            }
            let skipped = status.skippedLineCount > 0 ? "・\(status.skippedLineCount.formatted()) 行をスキップ" : ""
            return "\(status.entryCount.formatted()) 単語\(skipped)・\(time) に読み込み"
        }

        static func message(for failure: LinkedDictionaryFailure) -> String {
            switch failure {
            case .invalidPath: invalidPath
            case .missing: missing
            case .unreadable: unreadable
            case .tooLarge: tooLarge
            case .tooManyEntries: tooManyEntries
            }
        }

        static func message(for failure: HajimeApplication.LinkedDictionaries.EditFailure) -> String {
            switch failure {
            case .invalidPath, .unknownDictionary: invalidPath
            case .alreadyLinked: alreadyLinked
            case .tooMany: tooMany
            case .writeFailed: Settings.saveFailed
            }
        }
    }

    enum Branch {
        /// 打ち間違いを直した文節に添えるタグ
        static let corrected = "修正"
        /// 選んでいる候補の取り込んだ辞書
        static func dictionarySource(_ name: String) -> String { "辞書: \(name)" }
        /// 選んでいる文節の境目の上に置く案内(区切り・分割)
        static func boundaryHints(for keymap: Keymap) -> [KeyHint] {
            KeyHint.make(IndicatorLabels.branchBoundaryHints, keymap: keymap)
        }
        /// 文字種の枝の先に置く案内
        static func variantHint(for keymap: Keymap) -> KeyHint? {
            KeyHint.make([IndicatorLabels.branchVariantHint], keymap: keymap).first
        }
        /// 候補の下に置く案内(再入力・表形式)
        static func candidateHints(for keymap: Keymap) -> [KeyHint] {
            KeyHint.make(IndicatorLabels.branchCandidateHints, keymap: keymap)
        }
        /// 候補の先の小さな幹の先に置く案内．key は連想変換のキーの名前
        static func expandHint(key: String) -> KeyHint { KeyHint(key: key, label: IndicatorLabels.branchExpandLabel) }
        /// 畳んでいる先の枝(表示項目を減らす設定)を開く案内．連想変換のキーが割り当てられていなければ nil
        static func expandHint(for keymap: Keymap) -> KeyHint? {
            KeyHint.make([IndicatorLabels.branchExpandHint], keymap: keymap).first
        }
        /// 候補の先の小さな幹の，語の意味の見出し
        static let meaningTitle = IndicatorLabels.branchMeaningTitle
        /// 文節を区切っているときの足元の案内．数字で区切る位置を選び，Esc でやめる(InputSession.handleSplit)．
        /// count は区切れる位置の数
        static func splitHints(count: Int) -> [KeyHint] {
            IndicatorLabels.splitHints(count: count).map { KeyHint(key: $0.key, label: $0.label) }
        }
        static func position(first: Int, last: Int, total: Int) -> String {
            first == last ? "\(first) / \(total)" : "\(first)–\(last) / \(total)"
        }
    }

    /// キー設定(R-17)
    enum Keys {
        /// キーの名前(macOS のメニューと同じ記号)．core の KeyStroke.label と同じにする
        static func name(of stroke: KeyStroke) -> String { stroke.label }

        /// 「←」と「→」のように修飾キーだけが同じ 2 つのキーは「←→」とまとめる
        static func pair(_ first: String, _ second: String) -> String {
            let arrows: Set<Character> = ["←", "→"]
            if let a = first.last, let b = second.last, arrows.contains(a), arrows.contains(b), first.dropLast() == second.dropLast() {
                return String(first.dropLast()) + "←→"
            }
            return [first, second].filter { !$0.isEmpty }.joined(separator: IndicatorLabels.keySeparator)
        }

        static func label(for state: KeymapState) -> String {
            switch state {
            case .anywhere: "いつでも"
            case .idle: "未入力"
            case .composing: "入力中"
            case .converting: "変換中"
            case .direct: "英数"
            }
        }

        static func label(for group: KeymapCommand.Group) -> String {
            switch group {
            case .mode: "入力モード"
            case .characters: "スペース"
            case .composing: "入力"
            case .scripts: "文字種"
            case .candidates: "候補"
            case .segments: "文節"
            case .commit: "確定と取り消し"
            case .learning: "学習"
            case .tools: "その他"
            }
        }

        static func label(for command: KeymapCommand) -> String {
            switch command {
            case .japaneseMode: "日本語入力に切り替え"
            case .directMode: "英数入力に切り替え"
            case .toggleMode: "日本語と英数の切り替え"
            case .nextInputStyle: "入力方式の切り替え"
            case .romajiStyle: Choice.label(for: .romaji)
            case .kanaStyle: Choice.label(for: .kana)
            case .englishStyle: Choice.label(for: .english)
            case .englishAutoStyle: Choice.label(for: .englishAuto)
            case .thumbShiftStyle: Choice.label(for: .thumbShift)
            case .cancelAndDirectMode: "取り消して英数入力に切り替え"
            case .insertSpace: "スペースを入力"
            case .insertAlternateSpace: "逆の幅のスペースを入力"
            case .insertHalfwidthSpace: "半角スペースを入力"
            case .insertFullwidthSpace: "全角スペースを入力"
            case .convert: "変換"
            case .convertWithoutLearning: "学習なしで変換"
            case .deleteBackward: "左の文字を削除"
            case .insertBoundary: "現在位置で区切る"
            case .acceptSuggestion: "もしかして補正・予測を選択"
            case .revertSuggestion: "候補の入れ替えを取り消し"
            case .reconvert: "再変換"
            case .toHiragana: "全文をひらがなに変換"
            case .toKatakana: "全文を全角カタカナに変換"
            case .toHalfwidthKatakana: "全文を半角カタカナに変換"
            case .toFullwidthAlphanumeric: "全文を全角英数に変換"
            case .toHalfwidthAlphanumeric: "全文を半角英数に変換"
            case .switchKanaType: "かなの種類を切り替え"
            case .segmentToHiragana: "文節をひらがなに変換"
            case .segmentToKatakana: "文節を全角カタカナに変換"
            case .segmentToHalfwidthKatakana: "文節を半角カタカナに変換"
            case .nextCandidate: "次の候補"
            case .previousCandidate: "前の候補"
            case .nextCandidatePage: "次の候補ページ"
            case .previousCandidatePage: "前の候補ページ"
            case .firstCandidate: "先頭の候補"
            case .lastCandidate: "末尾の候補"
            case .associate: "連想変換"
            case .expandCandidates: "候補を表に展開"
            case .enterBranch: "意味・連想・マクロへ移動"
            case .nextSegment: "右の文節"
            case .previousSegment: "左の文節"
            case .firstSegment: "先頭の文節"
            case .lastSegment: "末尾の文節"
            case .nextUncertainSegment: "次の誤りやすい文節"
            case .previousUncertainSegment: "前の誤りやすい文節"
            case .jumpToSegment1: "1 番目の文節"
            case .jumpToSegment2: "2 番目の文節"
            case .jumpToSegment3: "3 番目の文節"
            case .jumpToSegment4: "4 番目の文節"
            case .jumpToSegment5: "5 番目の文節"
            case .jumpToSegment6: "6 番目の文節"
            case .jumpToSegment7: "7 番目の文節"
            case .jumpToSegment8: "8 番目の文節"
            case .extendSegment: "文節を伸ばす"
            case .shrinkSegment: "文節を縮める"
            case .extendSegmentToWord: "文節を単語単位で伸ばす"
            case .shrinkSegmentToWord: "文節を単語単位で縮める"
            case .splitSegment: "文節を区切る"
            case .editSegment: "文節を再入力"
            case .commit: "確定"
            case .commitFirstSegment: "先頭の文節のみ確定"
            case .cancel: "取り消し"
            case .backToReading: "全文を読みに戻す"
            case .resumeEditing: "読みに戻して末尾から編集"
            case .undoConversionEdit: "直前の変更を取り消し"
            case .undoPrediction: "予測の確定を取り消し"
            case .undoCommit: "確定を取り消し"
            case .forgetCandidate: "候補を学習から削除"
            case .forgetLastCommit: "最後の学習を取り消し"
            case .hidePrediction: "予測から除外"
            case .openSettings: "設定を開く"
            case .toggleLiveConversion: "ライブ変換の切り替え"
            case .handwriting: "手書き入力"
            case .emojiPalette: "絵文字のパレット"
            case .symbolPalette: "記号のパレット"
            case .kaomojiPalette: "顔文字のパレット"
            case .kanjiPalette: "漢字のパレット"
            case .registerWord: "単語の登録"
            case .openUserDictionary: "ユーザー辞書を開く"
            case .openMenu: "入力メニューを開く"
            }
        }

        /// コマンドの説明(選ぶときの補足)．名前で分かるものは nil
        static func help(for command: KeymapCommand) -> String? {
            switch command {
            case .nextInputStyle: "ローマ字 → かな → 英字 → 英字(自動)"
            case .insertSpace: "スペースの幅は「スペース幅」の設定に従います。"
            case .insertAlternateSpace: nil
            case .convert: "英単語の修正直後は、修正前の表記に戻ります。"
            case .convertWithoutLearning: "確定した内容は学習されません。"
            case .acceptSuggestion: "別の候補の表示中は、文節がその候補に置き換わります。"
            case .switchKanaType: "ひらがな → 全角カタカナ → 半角カタカナ"
            case .nextCandidate: "入力中は、変換が開始されます。"
            case .previousCandidate: "入力中は、変換が開始され、文字種が選択されます。"
            case .nextUncertainSegment, .previousUncertainSegment: "入力中は、別の候補がある文節に移動します。"
            case .extendSegmentToWord, .shrinkSegmentToWord: nil
            case .splitSegment: "文節の区切り位置は数字キーで選択します。"
            case .editSegment: nil
            case .cancel: "変換中は読みに戻り、入力中は読みが削除されます。"
            case .resumeEditing: nil
            case .undoConversionEdit: "候補と文節の区切りの変更が 1 つずつ取り消されます。"
            case .undoPrediction: nil
            case .undoCommit: "確定した文字が確定前の変換に戻ります。"
            case .hidePrediction: "表示中の予測が「予測に表示しない語句」に追加されます。"
            case .handwriting: "この操作は、「手書き入力」がオンの場合に使用できます。"
            case .emojiPalette, .symbolPalette, .kaomojiPalette, .kanjiPalette: "この操作は、「絵文字と記号のパレット」がオンの場合に使用できます。"
            case .associate: "選択中の文節の類義語と関連語が一覧に表示されます。"
            case .registerWord: "選択中の文字がユーザー辞書の登録欄に入力されます。"
            case .englishAutoStyle: "zoom dekaigi → zoom で会議"
            case .romajiStyle, .kanaStyle, .englishStyle, .thumbShiftStyle: nil
            case .insertBoundary, .revertSuggestion, .reconvert, .commitFirstSegment, .backToReading, .segmentToHiragana, .segmentToKatakana,
                 .segmentToHalfwidthKatakana, .forgetCandidate, .forgetLastCommit, .openMenu, .expandCandidates, .enterBranch, .jumpToSegment1,
                 .jumpToSegment2, .jumpToSegment3, .jumpToSegment4, .jumpToSegment5, .jumpToSegment6, .jumpToSegment7, .jumpToSegment8: nil
            case .japaneseMode, .directMode, .toggleMode, .cancelAndDirectMode, .insertHalfwidthSpace, .insertFullwidthSpace, .deleteBackward,
                 .toHiragana, .toKatakana, .toHalfwidthKatakana, .toFullwidthAlphanumeric, .toHalfwidthAlphanumeric, .nextCandidatePage,
                 .previousCandidatePage, .firstCandidate, .lastCandidate, .nextSegment, .previousSegment, .firstSegment, .lastSegment,
                 .extendSegment, .shrinkSegment, .commit, .openSettings, .toggleLiveConversion, .openUserDictionary: nil
            }
        }

        static func label(for preset: KeymapPreset) -> String {
            switch preset {
            case .standard: "標準"
            case .windows: "Windows 風"
            case .mac: "Mac 風"
            case .emacs: "Emacs 風"
            case .vim: "Vim 風"
            case .atok: "ATOK 風"
            }
        }

        // キー設定のページ
        static let tab = "キー設定"
        static let state = "状態"
        static let key = "キー"
        static let command = "操作"
        static let allStates = "すべての状態"
        static let searchPrompt = "操作やキーで検索"
        static let searchByKey = "キーで検索"
        static let searchByKeyHelp = "押したキーで絞り込み"
        static let presetMenu = "プリセットを読み込む"
        static let customPreset = "カスタム"
        static func currentPreset(_ name: String) -> String { "プリセット: \(name)" }
        static let loadPresetTitle = "プリセットを読み込みますか？"
        static func loadPresetMessage(_ name: String) -> String { "現在のキー設定は「\(name)」に置き換えられます。" }
        static let load = "読み込む"
        static let cancel = "キャンセル"
        static let restore = "既定に戻す"
        static let restoreTitle = "既定のキー設定に戻しますか？"
        static let restoreMessage = "追加した行と変更した行は削除されます。"
        static let newRow = "新しい行"
        static let add = "追加"
        static let remove = "削除"
        static let duplicate = "複製"
        static let press = "キーを押してください"
        static let record = "キーを記録"
        static let stopRecording = "記録を停止"
        static let chooseKey = "キーを選択"
        static let specialKeys = "特殊キー"
        static let functionKeys = "ファンクションキー"
        static let modifiers = "修飾キー"
        static let control = "⌃ Control"
        static let option = "⌥ Option"
        static let shift = "⇧ Shift"
        static let commandKey = "⌘ Command"
        static let clearKeyFilter = "絞り込みを解除"
        static let noMatches = "一致する行はありません"
        static func rowCount(_ shown: Int, _ total: Int) -> String { shown == total ? "\(total) 行" : "\(shown) / \(total) 行" }
        static func hidden(by winners: String) -> String { "同じキーの行があるため無効: \(winners)" }
        static func partlyHidden(states: String, by winners: String) -> String { "\(states)では次の行が優先: \(winners)" }
        static let plainCharacter = "この状態ではこの文字を入力できなくなります"
        static let capsLockNote = "CapsLock の点灯中は、英数入力が大文字になります。システム設定の入力ソースで、CapsLock での切り替えをオフにしてください。"
        static func duplicateWarning(_ row: String) -> String { "同じキーの行より優先します: \(row)" }
        static func missing(state: String, command: String) -> String { "\(state)に「\(command)」のキーがありません" }
        static let addStandardKeys = "既定のキーを追加"
        static let fileMenu = "ファイル"
        static let importFile = "インポート…"
        static let exportFile = "エクスポート…"
        static let exportFileName = "keymap.tsv"
        static let importFileTitle = "キー設定をインポートしますか？"
        static let importFileFailed = "ファイルのサイズまたは形式が正しくないため、キー設定をインポートできませんでした。"
        static let exportFileFailed = "キー設定をエクスポートできませんでした"
        static let replace = "置き換える"
        static func fileSummary(name: String, format: KeymapFile.Format, accepted: Int, skipped: Int) -> String {
            let kind = format == .mozc ? "Google 日本語入力の形式" : "Hajime IME の形式"
            return "\(name)(\(kind)): 読み込める行 \(accepted) 行、読み込めない行 \(skipped) 行。置き換えると、現在のキー設定は削除されます。"
        }
        static let inspectionTitle = "読み込むキー設定の確認"
        static let inspectionClean = "問題は見つかりませんでした"
        static func inspectionHidden(_ count: Int) -> String { "同じキーの行があるため無効になる行: \(count) 行" }
        static func inspectionBlocking(_ count: Int) -> String { "文字を入力できなくなる行: \(count) 行" }
        static let skippedTitle = "読み込めない行"
        static func skippedRow(line: Int, text: String, reason: String) -> String {
            line > 0 ? "\(line) 行目: \(text)(\(reason))" : "\(reason)(\(text.isEmpty ? "上限を超えた行" : text))"
        }

        /// 行を 1 行の文にする(警告の中で行を示す)
        static func describe(_ entry: KeymapEntry) -> String {
            "\(label(for: entry.state))・\(name(of: entry.stroke))・\(label(for: entry.command))"
        }

        /// 特別なキーとして選べるキー(押して記録しにくいもの)
        static let specialKeyChoices: [KeyStroke.Key] = [
            .escape, .enter, .tab, .space, .backspace, .delete, .up, .down, .left, .right, .home, .end, .pageUp, .pageDown,
            .eisu, .kana, .hankakuZenkaku, .henkan, .muhenkan, .leftOption, .rightOption, .leftCommand, .rightCommand, .capsLock,
        ]
    }
    enum ModeIndicator {
        static func label(for mode: InputMode) -> String { IndicatorLabels.label(for: mode) }
        static func label(for style: InputStyle) -> String { IndicatorLabels.label(for: style) }
    }

    /// 決まりの一覧(RuleListEditor)
    enum RuleList {
        static let update = "更新"
        static let edit = "編集"
        static let enabled = "有効"
        /// 一覧の行を入れたときの結果の列(変換マクロ)
        static let result = "結果"
        /// 列の見出しを押したときの読み上げの案内
        static let sortHint = "並べ替え"
        static func overwrites(_ key: String) -> String { "「\(key)」を上書きします" }
        static let alreadyRegistered = "すでに登録されています"
        static let changesKind = "登録済みの単語の品詞とコメントを書き換えます"
        static let full = "これ以上は追加できません"
        static let noMatches = "一致する項目はありません"
    }

    /// 設定の画面の並び(ページ・節・詳細設定)だけで使う文言
    enum Arrange {
        /// 節の下の，細かい調整を入れる折りたたみ
        static let details = "詳細設定"
        static let livePage = "ライブ変換と予測"
        static let candidatesPage = "候補"
        static let conversionPage = "変換"
        static let emojiAndSymbolsPage = "絵文字と記号"
        static let palettePage = "パレット"
        static let commandsPage = "コマンドと変換マクロ"
        static let learningPage = "学習"
        /// 節の見出し
        static let punctuationAndSymbols = "句読点と記号"
        static let letters = "英字"
        static let commit = "確定"
        static let keypad = "テンキー"
        static let inputMode = "入力モード"
        static let prediction = "予測"
        static let display = "表示"
        static let tree = "ツリー表示"
        static let listAndGrid = "一覧と表"
        static let order = "並び順"
        static let meaning = "意味と同音語"
        static let expression = "表現の指摘"
        static let uncertain = "誤変換の可能性"
        static let remembered = "誤って記憶した語句の候補"
        static let experimental = "試験的な機能"
        static let englishCandidates = "英単語の候補"
        static let editors = "エディタとターミナル"
        static let games = "ゲーム"
        static let symbols = "記号"
        static let learnedList = "学習した内容"
        /// 見出しで分かる言葉を省いた，ページの中での項目の名前．検索・同期の一覧・読み上げでは省かない名前を使う
        static let keypadDirect = "数字を半角で確定"
        static let keypadCalculation = "Enter で計算"
        static let showsModeIndicator = "切り替えを表示"
        static let modeIndicatorDuration = "表示時間"
        static let predictionKeepsComposing = "選択時に確定しない"
        static let predictionDelay = "待ち時間"
        static let predictionPrefersHistory = "入力履歴を優先"
        static let presentation = "表示方法"
        static let branchCandidates = "候補数"
        static let fewerItems = "簡略化"
        static let branchSegments = "文節数"
        static let branchWidth = "幅"
        static let branchShrinkDelay = "縮小の待ち時間"
        static let branchHintsAlways = "キーの案内を常に表示"
        static let meaningPlacement = "位置"
        static let meaningSenseLimit = "数"
        static let rereading = "別の候補を表示"
        static let rereadingDelay = "待ち時間"
        static let misreadings = "読み違い"
        static let looseReadings = "カタカナ語"
        static let phoneticSpelling = "英単語"
        static let handShift = "手の位置のずれを修正"
        static let restrainsLiveConversion = "入力停止後に変換"
        static let autoDirectMode = "英数入力に切り替え"
        static let returnsToDirect = "Enter・Esc で英数に戻す"
        static let emojiPosition = "位置"
        static let emojiCount = "数"
        static let emojiNames = "名前を表示"
        static let preset = "プリセット"
        static let clearLearned = "すべて消去"
        static let syncEnabled = "有効"
        static let suggestion = "入力中の候補"
        static let associative = "連想変換"
        static let predictionDisplay = "表示"
        static let suggestionDisplay = "表示"
        static let associationEnabled = "有効"
        static let associationHint = "案内を表示"
        static let associationLimit = "候補数"
        static let operation = "操作"
        static let precisionAndOrder = "精度と並び順"
        static let live = "ライブ変換"
        static let keyHints = "キーの案内"
        static let numberKeySelection = "数字キーで選択"
        static let segmentEditKeepsConverting = "再入力時に確定しない"
        static let listCandidates = "候補数"
        static let variantRow = "文字種を表示"
        static let listSegmentAlternatives = "一部が異なる候補"
        static let meaningEnabled = "表示"
        static let segmentOrder = "文脈で並べ替え"
        static let candidateOrder = "2 番目以降も並べ替え"
        static let branchStartsOnTrunk = "変換直後に文節を選択"
        static let date = "日付と時刻"
        static let postalCode = "郵便番号から住所"
        static let numberForms = "数字の表記"
        static let parenthesizedNumbers = "括弧・ピリオド付き"
        static let values = "単位・進数・色の値"
        static let proofreading = "ら抜き言葉・二重敬語"
        static let misuse = "誤用"
        static let dimsAgreedText = "ほかの部分を薄く表示"
        static let liveEnabled = "有効"
        static let liveDelay = "待ち時間"
        static let liveSkipLength = "変換しない文字数"
        static let englishSkipLength = "変換しない文字数"
        static let englishTermsShown = "英単語を表示"
        static let englishWordsInSentence = "文中の英単語も表示"
        static let commonWordPosition = "よく使う単語の位置"
        static let otherWordPosition = "ほかの単語の位置"
        static let otherWordLength = "ほかの単語の文字数"
        static let inputStyleSection = "入力方式"
        static let correctionSection = "修正"
        static let paletteSection = "パレット"
        static let paletteHistory = "履歴"
        static let paletteKeys = "開くキー"
        static let inputStyle = "方式"
        static let alphanumericSpacing = "英数字との間に空白"
        static let numberSeparators = "数字の後の句読点"
        static let alphanumericHyphen = "英数字の後の長音"
        static let punctuationCommits = "句読点"
        static let questionExclamationCommits = "？と！"
        static let cyclesLetterCase = "大文字・小文字を切り替え"
        static let predictionFromCorrection = "修正後の読みでも予測"
        static let suggestionSkipCount = "非表示にする候補数"
        static let correctionScope = "修正する単語"
        static let lateCorrectionTimeout = "変換後の制限時間"
        static let terminalCommands = "コマンドを英字で入力"
        static let escapeToDirect = "Esc で英数入力"
        static let conversionMacros = "連想変換に表示"
        static let macroSkipsSameReading = "読み付きを省略"
        static let paletteEnabled = "有効"
        static let paletteRecordsHistory = "記録"
        static let paletteClearHistory = "消去"
        static let paletteEmojiKey = "絵文字"
        static let paletteSymbolKey = "記号"
        static let paletteKaomojiKey = "顔文字"
        static let paletteKanjiKey = "漢字"
        static let paletteUnicodeName = "Unicode 名を表示"
        static let latex = "LaTeX に変換"
        static let macroSkipsNote = "かなのみの単語では、読みを付けるマクロを表示しません。"
        static let rereadingNote = "誤変換の可能性がある文節に、別の候補を表示する試験的な機能です。"
    }

    /// 設定の検索で見つけるための，画面に出さない言葉．名前を変える前の呼び方と，よく使われるほかの呼び方
    enum SearchAlias {
        static let input = ["空白", "全角", "半角", "括弧", "バックスラッシュ"]
        static let live = ["予測変換", "入力を継続"]
        static let candidates = ["表示項目を減らす", "Zenzai で候補を並べ替え", "文節違いの候補"]
        static let conversion = ["校正支援", "Zenzai", "Jinen", "精度を優先", "速さを優先", "本則", "許容", "変換の見直し"]
        static let symbols = ["記号に変換", "連続入力", "読み入力"]
        static let learned = ["学習結果", "文脈学習", "学習した内容"]
        static let correction = ["補正", "修正", "うろ覚え", "発音どおり", "自動補正", "修正の基準", "もしかして", "打ち間違い", "入力ミス", "誤変換"]
        static let language = ["英単語辞書", "常に英語で入力する単語", "常に日本語に変換する単語"]
        static let palette = ["使用履歴", "パレットの外観", "パレットの倍率", "絵文字のパレットを開くキー", "記号のパレットを開くキー", "顔文字のパレットを開くキー", "漢字のパレットを開くキー"]
        static let keys = ["コマンド", "半角空白", "全角空白", "空白を入力", "ショートカット"]
        static let apps = ["除外設定", "アプリごとの設定", "IME を使わない", "IME オフ", "IME オン", "IME のオン・オフを記憶", "ゲーム", "ターミナル", "エディタ"]
        static let dictionary = ["追加の語彙", "専門用語"]
        static let appearance = ["候補の文字サイズ", "フォントサイズ"]
        static let usage = ["入力の統計を記録", "第 1 候補"]
    }

    enum Settings {
        static let windowTitle = "Hajime IME の設定"
        static let appName = "Hajime IME"
        static let ok = "OK"
        static let cancel = "キャンセル"
        static let save = "保存"
        static let inputTab = "入力"
        static let conversionTab = "変換"
        static let dictionaryTab = "ユーザー辞書"
        static let appearanceTab = "外観"
        static let usageTab = "統計"
        static let appsTab = "アプリ毎の設定"
        static let romajiTab = "ローマ字"
        // 左の一覧の見出し
        static let inputGroup = "入力と変換"
        static let dictionaryGroup = "辞書と記号"
        static let appearanceGroup = "見た目"
        static let dataGroup = "データ"
        static let aboutGroup = "このアプリについて"
        static let loading = "読み込み中…"
        static let romajiKeys = "入力"
        static let romajiKana = "出力"
        static let romajiEmpty = "追加したローマ字はありません"
        static let romajiTable = "ローマ字テーブル"
        /// 項目ごとの同期の一覧に出す，カスタムのテーブルの行の名前
        static let customRomajiTable = "カスタムのローマ字テーブル"
        static let chordLayout = "インポートした同時打鍵の配列"
        static func label(for choice: RomajiTableChoice) -> String {
            switch choice {
            case .standard: "標準"
            case .azik: "AZIK"
            case .tsuki: "月配列 2-263 式"
            case .custom: "カスタム"
            }
        }
        static let romajiNext = "次の入力"
        static let romajiTableAZIKNote = "「;」で「っ」、「q」で「ん」を入力でき、英単語の自動判別とタイプミスの修正は無効になります。"
        static let romajiTableTsukiNote = "「d」か「k」に続くキーでシフト側のかなを入力でき、英単語の自動判別とタイプミスの修正は無効になります。"
        static let romajiTableCustomNote = "テーブルにある行のみが使用され、DvorakJ・やまぶき R の配列ファイルもインポートできます。"
        static let romajiTableEmpty = "テーブルが空のため、標準のテーブルを使用しています"
        static let romajiTableUseStandard = "標準に戻す"
        static let romajiTableCaution = "テーブルの句読点・括弧・記号は、ほかの設定より優先され、英単語の自動判別とタイプミスの修正は無効になります。"
        static let romajiTableImportEmpty = "読み込める行がないため、テーブルは変更していません"
        /// note は，飛ばした行の理由と数(配列の表のファイルの読み込みが返す)．無ければ形式が合わない行として知らせる
        static func romajiTableImported(_ added: Int, skipped: Int, note: String = "") -> String {
            if skipped == 0 { return "\(added.formatted()) 行を読み込みました" }
            let reason = note.isEmpty ? "形式が合わないためスキップ" : "スキップ: \(note)"
            return "\(added.formatted()) 行を読み込みました(\(skipped.formatted()) 行は\(reason))"
        }
        /// 一覧のファイルの大きさの上限を MB で入れる
        static let ruleListTooLarge = "ファイルが大きすぎます(上限 \(DefaultSettings.maximumRuleListFileBytes / (1024 * 1024)) MB)"
        static let invalidRomajiRow = "入力と次の入力は空白と英大文字を除く文字で、入力は \(DefaultSettings.maximumRomajiInputLength) 文字、次の入力は \(DefaultSettings.maximumRomajiNextLength) 文字、出力は \(DefaultSettings.maximumRomajiOutputLength) 文字までにしてください。出力と次の入力の両方を空にはできません。"
        static let dictionaryEmpty = "登録した単語はありません"
        static let invalidRomaji = "入力は英小文字・「-」・「'」で \(DefaultSettings.maximumRomajiKeysLength) 文字まで、出力は \(DefaultSettings.maximumRomajiKanaLength) 文字までにしてください"
        static let escapeSwitchesToDirect = "Esc で英数に切り替え"
        static let bundlePrefix = "バンドル ID"
        static let profile = "モード"

        static func label(for profile: AppProfile) -> String {
            switch profile {
            case .standard: "標準"
            case .programming: "記号は半角"
            case .terminal: "コマンドは英字"
            case .direct: "IME を使用しない"
            case .imeOff: "英数入力で開始"
            case .imeOn: "日本語入力で開始"
            case .remembersMode: "前回のモードで開始"
            }
        }
        static let recordsUsage = "統計を記録"
        static let usageNote = "入力した文字は記録されません。"
        static let firstCandidateRate = "第 1 候補の確定率"
        static let commits = "確定回数"
        static let conversionsOpened = "Space で変換した回数"
        static let segmentsChanged = "再選択した文節数"
        static let readingCorrections = "タイプミスの修正 / 取り消し"
        static let englishCorrections = "英単語の修正 / 取り消し"
        static let resetUsage = "統計を消去"
        static let inputStyleSection = "入力方式"
        static let characters = "文字"
        static let punctuation = "句読点"
        static let brackets = "[ ] キーの文字"
        static let autoClosingBrackets = "閉じ括弧を自動で入力"
        static let slash = "/ キーの文字"
        static let spaceWidth = "スペース幅"
        static let alphanumericSpacing = "日本語と英数字の間にスペースを入力"
        static let numberWidth = "数字幅"
        static let numberSeparators = "数字のあとはピリオドとカンマ"
        static let alphanumericHyphen = "英数字のあとはハイフン"
        static let numberSeparatorsExample = DefaultSettings.numberSeparatorsExample
        static let alphanumericHyphenExample = DefaultSettings.alphanumericHyphenExample
        static let keys = "動作"
        static let punctuationCommits = "句読点で確定"
        static let questionExclamationCommits = "？と！で確定"
        static let keypadCalculation = "テンキーの Enter で計算"
        static let cyclesLetterCase = "英数キーで大文字・小文字を切り替え"
        static let numberKeySelection = "数字キーで候補を選択"
        static let showsModeIndicator = "入力モードの切り替えを表示"
        static let conversion = "基本"
        static let specialConversion = "特殊変換"
        static let dateConversion = "日付と時刻に変換"
        static let homophoneNotes = "意味と同音語を表示"
        static let meaning = "意味の表示"
        static let meaningPlacement = "意味の位置"
        static let meaningSenseLimit = "意味の数"
        static let showsPartOfSpeech = "品詞を表示"
        static let showsUsageExamples = "用例を表示"
        static let showsHomophones = "同音語を表示"
        static let misuseNotes = "誤用を指摘"
        static let proofreading = "ら抜き言葉・二重敬語などを指摘"
        static let symbolConversion = "記号に変換"
        static let emojiSection = "絵文字"
        static let emojiConversion = "文節を絵文字に変換"
        static let emojiWordConversion = "単語を絵文字に変換"
        /// 項目名の横に出す，その設定で出る候補の見本(読みと候補)
        static let emojiConversionExample = DefaultSettings.emojiConversionExample
        static let emojiWordConversionExample = DefaultSettings.emojiWordConversionExample
        static let emojiCandidatePosition = "絵文字の位置"
        static let emojiCandidateCount = "絵文字の数"
        static let showsEmojiNames = "絵文字の名前を表示"
        /// 絵文字の位置の値(「4 番目」)
        static func emojiCandidatePositionValue(_ position: Int) -> String { "\(position) 番目" }
        static let latexConversion = "LaTeX のコマンドに変換"
        static let numberForms = "数字の表記"
        static let valueConversion = "単位・進数・色の値を変換"
        static let numberFormConversion = "数字を丸数字などに変換"
        static let numberFormGrouped = "3 桁区切り"
        static let numberFormCircled = "丸数字"
        static let numberFormParenthesized = "括弧・ピリオド付きの数字"
        static let numberFormKanji = "漢数字"
        static let numberFormRoman = "ローマ数字"
        static let learning = "学習"
        static let contextLearning = "再選択した候補を優先"
        static let zenzaiModel = "変換モード"
        /// 併用を選んだときに出す，入力中と変換で使うモデル
        static let zenzaiCombinedNote = "入力中は速度、変換時は精度が優先されます。"
        static let candidateReranking = "2 番目以降の候補も文脈で並べ替え"
        static let jinenModel = "Jinen モデルを併用"
        static let resetLearning = "学習した内容を消去"
        static let reading = "読み"
        static let word = "単語"
        static let add = "追加"
        static let remove = "削除"
        static let importDictionary = "インポート…"
        static let exportDictionary = "エクスポート…"
        static let exportFileName = "hajime-user-dictionary.txt"
        static let comment = "コメント"
        static let commentPrompt = "コメント(省略可)"
        static let wordClass = "品詞"
        static let personNameGroup = "人名"
        static let otherWordClasses = "その他"
        static let abbreviationNote = "短縮よみは、読みのみの変換時に候補に表示されます。"

        static func label(for wordClass: WordClass) -> String {
            switch wordClass {
            case .noun: "名詞"
            case .personName: "人名(姓と名)"
            case .surname: "人名(姓のみ)"
            case .givenName: "人名(名のみ)"
            case .place: "地名"
            case .symbol: "顔文字・記号"
            case .abbreviation: "短縮よみ"
            case .properNoun: "固有名詞"
            case .organization: "組織名"
            case .suruNoun: "サ変名詞(〜する)"
            case .adjectivalNoun: "形容動詞(〜な)"
            case .adverb: "副詞"
            case .interjection: "感動詞"
            }
        }
        static let appearance = "外観"
        static let restoreDefaults = "すべての設定を既定に戻す"
        static let saveFailed = "設定を保存できませんでした"
        static func setAside(_ name: String) -> String { "設定ファイルにエラーがあるため、既定の設定で起動し、元のファイルを「\(name)」に保存しました。" }
        static let learningReset = "学習した内容を消去しました"
        static let dictionaryFull = "ユーザー辞書に登録できるのは \(DefaultSettings.maximumUserDictionaryEntries.formatted()) 件までです"
        static let invalidEntry = "読みはひらがなで \(DefaultSettings.maximumUserDictionaryReadingLength) 文字まで、単語は \(DefaultSettings.maximumUserDictionaryWordLength) 文字までにしてください"
        static let importFailed = "ファイルのサイズまたは形式が正しくないため、インポートできませんでした。"
        static let exportFailed = "エクスポートできませんでした"
        static func imported(_ count: Int) -> String { "\(count.formatted()) 単語を追加しました" }
        static let fontSizeName = "文字サイズ"
        static func fontSize(_ size: Int) -> String { "\(fontSizeName): \(size) pt" }

        static func label(for placement: MeaningPlacement) -> String {
            switch placement {
            case .side: "吹き出し"
            case .below: "候補の下"
            }
        }

        static func label(for style: PunctuationStyle) -> String { style.comma + style.period }
        static func label(for style: BracketStyle) -> String { style.open + style.close }
        static func label(for style: SlashStyle) -> String { style.text }

        static func label(for spacing: AlphanumericSpacing) -> String {
            switch spacing {
            case .off: "しない"
            case .letters: "英字のみ"
            case .lettersAndDigits: "英字と数字"
            }
        }

        static func label(for width: CharacterWidth) -> String {
            switch width {
            case .halfwidth: "半角"
            case .fullwidth: "全角"
            }
        }

        /// 「自動」には，起動のあとに決めた結果(automaticResult．small・xsmall・使わない)があれば括弧で添える
        static func label(for choice: JinenModelChoice, automaticResult: String?) -> String {
            switch choice {
            case .automatic: automaticResult.map { "自動(\($0))" } ?? "自動"
            case .small: "small"
            case .xsmall: "xsmall"
            case .off: "オフ"
            }
        }

        static func label(for choice: ZenzaiModelChoice) -> String {
            switch choice {
            case .accurate: "精度優先"
            case .fast: "速度優先"
            case .combined: "自動"
            }
        }

        static func label(for mode: LearningMode) -> String {
            switch mode {
            case .enabled: "学習する"
            case .readOnly: "学習結果のみ使用"
            case .disabled: "学習しない"
            }
        }
    }

    /// 初期設定(初めて使うときに 1 回だけ開く案内)
    enum Onboarding {
        static let windowTitle = "Hajime IME へようこそ"
        static let recommended = "推奨"
        static let back = "戻る"
        static let next = "次へ"
        static let skip = "あとで設定する"
        static let finish = "はじめる"
        static func step(_ index: Int, of count: Int) -> String { "\(index) / \(count)" }
        static let redo = "初期設定をやり直す"
        static let redoLabel = "初期設定"

        // a. 英数とかなの切り替え
        static let modeTitle = "英数とかなの切り替え"

        // 入力モードの表示(macOS だけ)
        static let indicatorTitle = "入力モードの表示"
        static let indicatorHajime = "Hajime IME の表示"
        static let indicatorSystem = "macOS の表示"
        static let hideSystemIndicator = "macOS の表示を隠す"
        /// ターミナルで実行するコマンド．macOS が入力位置の下に出す入力ソースの表示を止める(利用者が自分で実行する)
        static let hideSystemIndicatorCommand = "defaults write -g TSMLanguageIndicatorEnabled -bool false"
        static let hideSystemIndicatorNote = "ターミナルで実行し、ログインし直すと反映されます。"
        static let copy = "コピー"
        static let copied = "コピーしました"
        static func label(for style: ModeSwitchStyle) -> String {
            switch style {
            case .separate: "英数キーとかなキーで分ける"
            case .single: "1 つのキーで切り替え"
            }
        }

        // 更新の確認
        static let updatesTitle = "更新の確認"
        static let updatesDetail = "オンにすると、1 日に 1 回まで haji.men に接続して確認します。入力した文字・読み・設定・利用者を識別できる情報は送信しません。"
        static let updatesAutomatic = "自動で確認する"
        static let updatesAutomaticDetail = "新しいバージョンがあれば通知します。"
        static let updatesManual = "自動では確認しない"
        static let updatesManualDetail = "あとから設定の「情報」で変更できます。"

        // アプリごとの入力モード
        static let appModesTitle = "アプリごとの入力モード"
        static let appModesDetail = "設定の「除外設定」で、アプリごとに選択できます。"
        /// 実演でアプリを切り替えるときに出す名前
        static let demoNotes = "メモ"
        static let demoTerminal = "ターミナル"
        /// 実演で押すキーの名前(キーキャップに出す)
        static let demoKeyKana = "かな"
        static let demoKeyEisu = "英数"

        // b. 自動補正
        static let correctionTitle = "自動補正"
        static let correctionOff = "修正しない"
        static func detail(for sensitivity: CorrectionSensitivity) -> String {
            switch sensitivity {
            case .cautious: "確実なタイプミスだけを修正し、確実でないものは「もしかして」で知らせます。"
            case .standard: "よくあるタイプミスを修正します。"
            case .aggressive: "タイプミスの可能性があれば修正します。"
            }
        }

        // c. 外観
        static let themeTitle = "外観"
        static let themeDetail = "色やフォントは、あとから設定で変更できます。"

        // d. ライブ変換
        static let liveTitle = "ライブ変換"
        static let liveOn = "ライブ変換を使う"
        static let liveOff = "使わない"
        static let liveDelay = "変換までの待ち時間"

        // e. 候補の出し方
        static let presentationTitle = "候補の表示"
        static func detail(for presentation: CandidatePresentation) -> String {
            switch presentation {
            case .automatic: "文節ごとの候補をツリー表示します。"
            case .segmentList: "選択中の文節の候補を一覧表示します。"
            case .list: "文全体の候補を一覧表示します。"
            }
        }
        static let initialFocus = "最初に選択する文節"

        // f. 入力する文字
        static let charactersTitle = "入力する文字"

        // g. 機能の紹介
        static let featuresTitle = "便利な機能"
        static let extrasTitle = "そのほかの機能"
        static let macros = "変換マクロ"
        static let macrosDetail = "変換中に Shift + Space を押すと、単語を「」で囲んだ形や、ルビを付けた形を選べます。"
        static let dynamicDictionary = "書式の展開"
        static let dynamicDictionaryDetail = "単語に {datetime:YYYY/MM/DD} などを記述すると、入力時の値に変わります。"
        static let commands = "コマンド"
        static let commandsDetail = "登録した読みを変換して候補を選ぶと、アプリや Web ページが開きます。設定の「コマンド」で登録できます。"
        static let commandsExample = "Claude を開く"
        static let association = "連想変換"
        static let associationDetail = "Shift + Space で、類義語と関連語を表示します。"
        static let calculation = "計算"
        static let calculationDetail = "「1+2*3=」と入力すると、計算結果を候補に表示します。"
        static let postalCode = "郵便番号"
        static let postalCodeDetail = "郵便番号を住所に変換します。"
        static let date = "日付と時刻"
        static let dateDetail = "「きょう」「いま」「なう」を日付と時刻に変換します。"
    }

    enum Menu {
        static let openSettings = "設定を開く…"
        static let liveConversion = "ライブ変換"
        /// 止めているあいだは印を付ける．止めているあいだは学習も文脈学習も記録しない(設定には書かず，再起動で学習に戻る)
        static let learningPause = "学習を一時停止"
        static let handwriting = "手書き入力"
        static let palette = "絵文字と記号"
        static let reconvert = "再変換"
        static let checkForUpdates = "更新を確認…"
        static let registerWord = "単語の登録…"
        static let userDictionary = "ユーザー辞書…"
    }

    /// 設定の画面の選択肢の名前
    enum Choice {
        static let inputStyle = "入力方式"
        static let keyboardLayout = "キー配列"
        static let englishInputLiveConversion = "英字入力のライブ変換"
        /// 項目名の横に出す，その設定で出る候補の見本(打った文字と候補)
        static let englishInputLiveConversionExample = DefaultSettings.englishInputLiveConversionExample
        static let englishAutoExample = DefaultSettings.englishAutoExample

        static func label(for style: InputStyle) -> String {
            switch style {
            case .romaji: "ローマ字入力"
            case .kana: "かな入力"
            case .english: "英字入力"
            case .englishAuto: "英字入力(自動)"
            case .thumbShift: "親指シフト入力"
            }
        }

        static let thumbShiftKeys = "親指キー"
        static let thumbShiftLayout = "親指シフトの配列"
        static let thumbShiftWindow = "同時打鍵の判定時間"
        static func milliseconds(_ value: Int) -> String { "\(value) ミリ秒" }

        /// 親指キーの左と右．macOS の JIS キーボードでは，無変換の位置が英数，変換の位置がかな
        static func label(for keys: ThumbShiftKeys) -> String {
            switch keys {
            case .muhenkanHenkan: "英数 / かな"
            case .spaceHenkan: "Space / かな"
            case .muhenkanSpace: "英数 / Space"
            }
        }

        static func label(for layout: ThumbShiftLayoutChoice) -> String {
            switch layout {
            case .nicola: "NICOLA"
            case .asuka: "飛鳥"
            case .tron: "TRON"
            case .shinGeta: "新下駄"
            case .shinJIS: "新 JIS (JIS X 6004)"
            }
        }

        static func label(for layout: KeyboardLayout) -> String {
            switch layout {
            case .system: "システム設定に従う"
            case .abc: "ABC"
            case .us: "US"
            case .dvorak: "Dvorak"
            case .dvorakQwertyCommand: "Dvorak - QWERTY ⌘"
            case .colemak: "Colemak"
            case .onishi: "大西配列"
            case .colemakDH: "Colemak-DH"
            case .workman: "Workman"
            }
        }

        static let variantRow = "候補の上に文字種を表示"
        static let keyHints = "キーの案内を表示"
        static let readingWindow = "入力中の読みを表示"
        static let fewerItems = "ツリー表示を簡略化"
        static let branchHintsAlways = "ツリー表示のキーの案内を常に表示"
        static let branchStartsOnTrunk = "変換の直後に文節を選択"
        static let branchSegments = "ツリー表示の文節数"
        static func branchSegmentCount(_ value: Int) -> String { value == 0 ? "すべて" : "\(value) 文節" }
        static let branchWindowWidth = "ツリー表示の幅"
        static let branchShrinkDelay = "ツリー表示を縮めるまでの時間"

        static func label(for width: BranchWindowWidth) -> String {
            switch width {
            case .fit: "内容に合わせる"
            case .fixed: "固定"
            }
        }
        static let convertingArrowStyle = "変換中の → キー"
        /// 「自動」を選んでいるときに出す，→ キーの動き
        static let convertingArrowNote = "「自動」では、意味・連想・マクロがない場合、選択位置が次の文節に移動します。"

        static func label(for style: ConvertingArrowStyle) -> String {
            switch style {
            case .automatic: "自動"
            case .segment: "次の文節へ"
            case .branch: "意味・連想・マクロへ"
            }
        }
        static let typoCorrection = "タイプミスの修正"
        static let yenKey = "¥ キーの文字"
        static let theme = "テーマ"
        static let presentation = "候補の表示"
        static let initialFocus = "最初に選択する文節"
        static let suggestionDisplay = "入力中の候補"
        static let predictionDisplay = "入力中の予測"
        static let predictionPrefersHistory = "入力履歴の予測を優先"
        static let predictionFromCorrection = "修正後の読みからも予測"
        static let predictionDelay = "予測の待ち時間"
        static let predictionKeepsComposing = "予測の選択時に確定しない"
        static let segmentEditEnterKeepsConverting = "文節の再入力時に確定しない"
        static let hiddenPredictions = "予測に表示しない語句"
        static let hiddenPredictionPlaceholder = "語句"
        static let hiddenPredictionsEmpty = "登録した語句はありません"
        static let invalidHiddenPrediction = "語句は \(DefaultSettings.maximumHiddenPredictionLength) 文字までにしてください"

        static func label(for display: SuggestionDisplay) -> String {
            switch display {
            case .off: "オフ"
            case .whenLiveConversionOff: "ライブ変換がオフのとき"
            case .always: "常に"
            }
        }

        static func label(for display: PredictionDisplay) -> String {
            switch display {
            case .off: "オフ"
            case .whenLiveConversionOff: "ライブ変換がオフのとき"
            case .always: "常に"
            case .afterPause: "入力停止時"
            }
        }

        static func label(for focus: InitialFocus) -> String {
            switch focus {
            case .start: "先頭"
            case .end: "末尾"
            case .automatic: "自動"
            }
        }

        static func label(for presentation: CandidatePresentation) -> String {
            switch presentation {
            case .automatic: "ツリー表示"
            case .segmentList: "文節の一覧"
            case .list: "文全体の一覧"
            }
        }

        static func label(for level: TypoCorrectionLevel) -> String {
            switch level {
            case .off: "オフ"
            case .conservative: "英単語のみ"
            case .standard: "英単語と日本語"
            }
        }

        static func label(for policy: YenKeyPolicy) -> String {
            switch policy {
            case .alwaysBackslash: "常に \\"
            case .alwaysYen: "常に ¥"
            case .backslashInProgramming: "エディタとターミナルのみ \\"
            }
        }

        /// 選べる外観．native は標準と同じ見た目なので並べない(古い設定のファイルにあっても標準として読む)
        static let themes: [ThemePreference] = [.automatic, .indigo, .indigoNight, .washi, .nordic, .neon, .terminal, .contrast, .platinum, .desk]

        static func label(for theme: ThemePreference) -> String {
            switch theme {
            case .automatic, .native: "標準"
            case .platinum: "プラチナ"
            case .desk: "夜のデスク"
            case .washi: "和紙"
            case .neon: "ネオン"
            case .terminal: "ターミナル"
            case .nordic: "北欧"
            case .contrast: "高コントラスト"
            case .indigo: "インディゴ"
            case .indigoNight: "夜のインディゴ"
            }
        }
    }

    /// 学習した内容のページ
    enum Learned {
        static let page = "学習した内容"
        static let reading = "読み"
        static let text = "語句"
        static let empty = "学習した内容はありません"

        static func correction(from rejected: String, to text: String) -> String { "\(rejected) → \(text)" }
        static func count(_ count: Int) -> String { "\(count) 回" }
    }

    /// 設定の画面で足したページと項目
    /// 足した機能の項目の名前(テンキー・記号・補正・送り仮名・計算・読み違い)
    /// 絵文字と記号のパレット(R-26)の設定の項目
    enum Palette {
        static let enabled = "絵文字と記号のパレット"
        static let closesAfterInsert = "入力後に閉じる"
        static let recordsHistory = "履歴を記録"
        static let columns = "列数"
        static let rows = "行数"
        static let cellSize = "マスの大きさ"
        static let scale = "倍率"
        static let showsPreview = "文字の説明を表示"
        static let showsUnicodeName = "Unicode の名前を表示"
        static let showsReadings = "読みを表示"
        static let showsShortcodes = "ショートコードを表示"
        static let showsCodePoints = "コードポイントを表示"
        /// 説明の欄の項目名．englishNameLabel は UCD の名前の無い並び(国旗など)で代わりに出す英語の名前
        static let unicodeNameLabel = "Unicode"
        static let englishNameLabel = "英語名"
        static let readingsLabel = "読み"
        /// 漢字の音読みと訓読み
        static let onReadingsLabel = "音読み"
        static let kunReadingsLabel = "訓読み"
        static let shortcodesLabel = "ショートコード"
        static let codePointsLabel = "コードポイント"
        static let frequentRows = "よく使う文字の行数"
        static let page = "絵文字と記号"
        static let behavior = "パレット"
        static let look = "外観"
        static let emojiKey = "絵文字を開くキー"
        static let symbolKey = "記号を開くキー"
        static let kaomojiKey = "顔文字を開くキー"
        static let kanjiKey = "漢字を開くキー"
        static let noKey = "なし"
        static let clearHistory = "履歴を消去"
        static let clearHistoryQuestion = "履歴を消去しますか？"
        static let clearHistoryNote = "ピン留めと肌の色の設定は残ります。"
        static let openKeys = "キー設定を開く"
        static func cellSizeValue(_ size: Int) -> String { "\(cellSize): \(size) pt" }
        static func scaleValue(_ percent: Int) -> String { "\(scale): \(percent)%" }
    }

    enum Features {
        static let keypadDirect = "テンキーの数字を半角で確定"

        static let okurigana = "送り仮名"
        static let notation = "表記"
        static let prefersKatakana = "カタカナ語を優先"

        static func label(for style: OkuriganaStyle) -> String {
            switch style {
            case .standard: "行う"
            case .allowed: "行なう"
            case .engine: "指定しない"
            }
        }

        static let calculation = "計算"
        static let postalCode = "郵便番号を住所に変換"
        static let handwriting = "手書き入力"
        static let handwritingTitle = "手書き入力"
        static let handwritingClear = "消去"
        static let handwritingPrompt = "ここに文字を書いてください"
        static let misreadings = "読み違いの候補"

        // 英語と日本語
        static let languagePage = "英語と日本語"
        static let languageJudging = "判別方法"
        static let usesContext = "直前の単語で判別"
        static let usesContextExample = DefaultSettings.usesContextExample
        static let avoidsOffensive = "不適切な変換を避ける"
        static let englishWords = "常に英語にする単語"
        static let japaneseWords = "常に日本語にする単語"
        static let wordPlaceholder = "英字の単語"
        static let languageRules = "判別ルール"
        static let languageRuleWord = "単語"
        static let languageRuleContext = "直前"
        static let languageRuleResult = "結果"
        static let tryLanguage = "試す"
        static let tryPlaceholder = "英字の文"
        static let tryPreceding = "直前の文字列"
        static let invalidWord = "単語は \(DefaultSettings.maximumWordLanguageWordLength) 文字までの英字にしてください"
        static let alreadyListed = "すでに一覧にあります"
        static let englishWordsEmpty = "登録した単語はありません"
        static let japaneseWordsEmpty = "登録した単語はありません"

        static func label(for language: WordLanguage) -> String {
            switch language {
            case .english: "英語"
            case .japanese: "日本語"
            }
        }

        static func label(for context: WordLanguageContext) -> String {
            switch context {
            case .sentenceStart: "文頭"
            case .afterEnglish: "英語"
            case .afterJapanese: "日本語"
            }
        }

        // 補正
        static let correctionPage = "タイプミス"
        static let correctionKinds = "修正の対象"
        static let correctsEnglish = "英単語"
        static let correctsJapanese = "日本語"
        static let correctsRepeatedKeys = "キーの二重入力"
        static let exceptions = "修正しない語句"
        static let exceptionPlaceholder = "英字か読み"
        static let rules = "置き換え"
        static let typed = "入力した英字"
        static let replacement = "置き換える語句"
        static let invalidRule = "入力した英字は \(DefaultSettings.correctionRuleTypedLength.lowerBound)〜\(DefaultSettings.correctionRuleTypedLength.upperBound) 文字の英字、置き換える語句は \(DefaultSettings.maximumCorrectionRuleWordLength) 文字までにしてください"
        static let invalidException = "語句は \(DefaultSettings.maximumExceptionLength) 文字までにしてください"
        static let rulesEmpty = "置き換えはありません"
        static let exceptionsEmpty = "登録した語句はありません"

        // 記号
        static let symbolsPage = "記号"
        static let symbolKeys = "記号のキー"
        static let symbolKey = "キー"
        static let symbolKeysNote = "エディタとターミナルでは、記号は常に半角になります。"
        static let sequences = "記号の組み合わせ"
        static let readings = "読みによる入力"
        static let input = "入力"
        static let output = "記号"
        static let readingInput = "読み"
        static let readingOutput = "スペースで区切った記号"
        static let search = "検索"
        static let invalidSymbolKey = "キーは一覧にある記号 1 文字、記号は \(DefaultSettings.maximumSymbolOutputLength) 文字までにしてください"
        static let invalidSymbol = "入力は英字と数字以外の \(DefaultSettings.symbolSequenceInputLength.lowerBound)〜\(DefaultSettings.symbolSequenceInputLength.upperBound) 文字にしてください"
        static let invalidReadingSymbol = "読みは \(DefaultSettings.symbolSequenceInputLength.upperBound) 文字まで、記号は \(DefaultSettings.maximumSymbolOutputLength) 文字までにしてください"
        static let symbolsEmpty = "ルールはありません"
        static let restoreDefault = "既定に戻す"
        static let changed = "変更あり"
        static let added = "追加"
    }

    enum More {
        // 入力
        static let alphabetWidth = "英字幅"
        static let shiftStartsAlphabet = "Shift で英字入力"
        static let shiftStartsAlphabetNote = "Shift を押して入力を開始した単語は英字のままになります。"
        static let modeIndicatorDuration = "入力モードの表示時間"
        static func seconds(_ value: Double) -> String { String(format: "%.1f 秒", value) }

        // 変換
        static let candidates = "候補"
        static let branchCandidates = "ツリー表示の候補数"
        static let listCandidates = "一覧の候補数"
        static let gridColumns = "表の列数"
        static let expandsGridOnPaging = "ページ送りで表に展開"
        /// 表に広げたときの大きさ(一覧の候補数の行 × 列数)
        static func gridSize(rows: Int, columns: Int) -> String { "\(rows) 行 × \(columns) 列" }
        static let contextualSegmentCandidates = "文脈で候補を並べ替え"
        static let listSegmentAlternatives = "一部の文節が異なる候補も表示"
        static let listSegmentAlternativesExample = DefaultSettings.listSegmentAlternativesExample
        static let liveConversionDelay = "ライブ変換の待ち時間"
        static let liveConversionSkipLength = "ライブ変換しない文字数"
        static let englishSkipLength = "英単語に変換しない文字数"
        static func skipLength(_ value: Int) -> String { value == 0 ? "オフ" : "\(value) 文字以下" }
        static let suggestionSkipCount = "候補が少ないときは非表示"
        static func skipCount(_ value: Int) -> String { value == 0 ? "オフ" : "\(value) 件以下" }
        static let typo = "タイプミス"
        static let correctionSensitivity = "修正レベル"
        static let showsSuggestions = "もしかして補正"
        static let correctionDelay = "見直しの待ち時間"
        static let reviewCorrectionTimeout = "見直しの制限時間"
        static let lateCorrectionTimeout = "変換後の修正の制限時間"
        static let remembersRejectedCorrections = "修正の取り消しを学習"
        static let rereadingSection = "変換の見直し"
        static let rereading = "誤変換の可能性の表示(試験的)"
        static let rereadingDelay = "別の候補の待ち時間"
        static let dimsAgreedText = "別の候補がない部分を薄く表示"

        static func label(for sensitivity: CorrectionSensitivity) -> String {
            switch sensitivity {
            case .cautious: "低"
            case .standard: "標準"
            case .aggressive: "高"
            }
        }

        // 除外設定
        /// 一覧の並びの意味を示す 1 行
        static let exclusionsOrder = "上の行ほど優先"
        static let addApps = "アプリを追加…"
        static let exclusionsEmpty = "アプリはありません"
        static let importCSV = "CSV をインポート…"
        static let exportCSV = "CSV をエクスポート…"
        static let exportCSVFileName = "hajime-exclusions.csv"
        static let terminalCommands = "ターミナルでコマンドを英字で入力"
        static let restrainsLiveConversionInCode = "ターミナルなどで入力停止後に変換"
        static let autoDirectModeInGames = "ゲームでは英数入力に切り替え"
        static let returnsToDirectInGames = "ゲームで Enter・Esc 後に英数入力"
        static let behavior = "動作"
        static let apps = "アプリ"
        static func importedRules(_ count: Int) -> String { "\(count) 件を追加しました" }
        static let csvFailed = "ファイルのサイズまたは形式が正しくないため、インポートできませんでした。"
        static let noBundleID = "バンドル ID がないアプリは追加できません"

        // 外観
        static let theme = "テーマ"
        static let customThemes = "カスタムテーマ"
        static let duplicate = "現在のテーマを複製"
        static let deleteTheme = "削除"
        static let themeName = "名前"
        static let colors = "色"
        static let surface = "背景"
        static let text = "文字"
        static let textDetail = "説明の文字"
        static let textMuted = "補助の文字"
        static let selection = "選択中の背景"
        static let selectionText = "選択中の文字"
        static let correction = "修正の下線"
        static let line = "枠線とツリーの線"
        static let shape = "形"
        static let cornerRadius = "角の丸み"
        static let branchStyle = "ツリーの線"
        static let font = "フォント"
        static let themeFont = "テーマに合わせる"
        static let fontStyle = "スタイル"
        static func copyName(_ name: String) -> String { "\(name) のコピー" }
        static let createTheme = "カスタムテーマを作成…"
        static let editTheme = "編集…"
        static let duplicateTheme = "複製"
        static let newThemeName = "新しいテーマ"
        static let noCustomThemes = "カスタムテーマはありません"
        static let preview = "プレビュー"
        static let readability = "読みやすさ"
        static let invalidTheme = "名前を入力してください"
        static var themesFull: String { "カスタムテーマは \(DefaultSettings.maximumCustomThemes) 個までです" }
        static func confirmDeleteTheme(_ name: String) -> String { "「\(name)」を削除しますか？" }

        /// 読みにくい組み合わせの知らせ
        static func lowContrast(_ pair: CustomTheme.ContrastPair, ratio: Double) -> String {
            let name = switch pair {
            case .text: text
            case .textDetail: textDetail
            case .textMuted: textMuted
            case .selectionText: selectionText
            case .correction: correction
            }
            let ground = pair == .selectionText ? selection : surface
            return String(format: "%@と%@ %.1f:1(推奨 %.1f:1 以上)", name, ground, ratio, pair.minimum)
        }

        static func label(for style: CustomTheme.BranchStyle) -> String {
            switch style {
            case .curved: "曲線"
            case .straight: "直線"
            }
        }

        // バックアップ
        static let backup = "バックアップ"
        static let exportSettings = "設定をエクスポート…"
        static let importSettings = "設定をインポート…"
        static let exportSettingsFileName = "hajime-settings.json"
        static let settingsImported = "設定をインポートしました"
        static let settingsExported = "設定をエクスポートしました"
        static let settingsImportFailed = "ファイルのサイズまたは形式が正しくないため、設定をインポートできませんでした。"
        static let settingsExportFailed = "エクスポートできませんでした"

        // 情報
        static let about = "情報"
        static let version = "バージョン"
        /// バージョンの表示(ADR 0008．Windows と同じ「v0.1.0 (macOS)」の形)
        static func versionValue(_ version: String) -> String { "v\(version) (macOS)" }
        static let checkForUpdates = "更新を確認"
        static let checksForUpdates = "更新を自動で確認"
        /// 2 つの AI モデルの状態
        static let models = "AI モデル"
        static let zenzai = "Zenzai"
        static let jinen = "Jinen"
        static func modelStatus(_ status: LanguageModelStatus) -> String {
            switch status {
            case .available: "使用可能"
            case .unused: "使用しない"
            case .missing: "ファイルなし"
            case .failed: "読み込みに失敗"
            }
        }
        static let acknowledgements = "謝辞"
        static let noticesMissing = "謝辞のファイルが見つかりません"
        static let licenseText = "ライセンス全文"
    }
}

extension UIStrings {
    /// 同期のページ
    enum Sync {
        static let page = "同期"
        static let enabled = "同期"
        static let folder = "フォルダ"
        static let noFolder = "未選択"
        static let chooseFolder = "フォルダを選択…"
        static let lastSynced = "最終同期"
        static let syncNow = "今すぐ同期"
        static let scopes = "同期する項目"
        static let failed = "同期できませんでした"
        static let unreadable = "同期ファイルを読み込めないため、同期は停止しています"
        static let items = "項目毎に選択"

        /// 項目(Settings の CodingKeys の名前)の表示名
        static func label(forField name: String) -> String {
            fieldLabels[name] ?? name
        }

        /// 設定の画面の項目と同じ名前にする
        private static let fieldLabels: [String: String] = [
            "inputStyle": Choice.inputStyle, "customRomaji": Settings.romajiTab, "liveConversion": Menu.liveConversion,
            "romajiTable": Settings.romajiTable, "romajiTableRows": Settings.customRomajiTable, "chordLayoutRows": Settings.chordLayout,
            "englishInputLiveConversion": Choice.englishInputLiveConversion, "wordLanguage": Features.languagePage, "yenKey": Choice.yenKey,
            "punctuation": UIStrings.Settings.punctuation, "brackets": UIStrings.Settings.brackets, "slash": UIStrings.Settings.slash,
            "autoClosingBrackets": UIStrings.Settings.autoClosingBrackets,
            "spaceWidth": UIStrings.Settings.spaceWidth, "alphanumericSpacing": UIStrings.Settings.alphanumericSpacing,
             "numberWidth": UIStrings.Settings.numberWidth,
            "alphabetWidth": More.alphabetWidth, "shiftStartsAlphabet": More.shiftStartsAlphabet,
            "numberSeparators": UIStrings.Settings.numberSeparators, "alphanumericHyphen": UIStrings.Settings.alphanumericHyphen,
            "punctuationCommits": UIStrings.Settings.punctuationCommits,
            "keypadDirect": Features.keypadDirect, "questionExclamationCommits": UIStrings.Settings.questionExclamationCommits,
            "keypadCalculation": UIStrings.Settings.keypadCalculation, "cyclesLetterCase": UIStrings.Settings.cyclesLetterCase,
            "typoCorrection": Choice.typoCorrection, "candidatePresentation": Choice.presentation, "initialFocus": Choice.initialFocus,
            "suggestionDisplay": Choice.suggestionDisplay, "predictionDisplay": Choice.predictionDisplay, "predictionPrefersHistory": Choice.predictionPrefersHistory,
            "predictionFromCorrection": Choice.predictionFromCorrection, "hiddenPredictions": Choice.hiddenPredictions, "suggestionSkipCount": More.suggestionSkipCount,
            "predictionDelay": Choice.predictionDelay, "predictionKeepsComposing": Choice.predictionKeepsComposing,
            "segmentEditEnterKeepsConverting": Choice.segmentEditEnterKeepsConverting,
            "listCandidatesPerPage": More.listCandidates, "branchCandidatesPerPage": More.branchCandidates, "candidateGridColumns": More.gridColumns, "expandsGridOnPaging": More.expandsGridOnPaging,
            "contextualSegmentCandidates": More.contextualSegmentCandidates, "listSegmentAlternatives": More.listSegmentAlternatives,
            "liveConversionDelay": More.liveConversionDelay, "liveConversionSkipLength": More.liveConversionSkipLength, "englishSkipLength": More.englishSkipLength, "correctionDelay": More.correctionDelay, "rereading": More.rereading, "rereadingDelay": More.rereadingDelay, "dimsAgreedText": More.dimsAgreedText, "reviewCorrectionTimeout": More.reviewCorrectionTimeout,
            "lateCorrectionTimeout": More.lateCorrectionTimeout, "remembersRejectedCorrections": More.remembersRejectedCorrections, "correctionSensitivity": More.correctionSensitivity,
            "showsSuggestions": More.showsSuggestions, "correction": Features.correctionPage, "okuriganaStyle": Features.okurigana,
            "calculation": Features.calculation, "postalCodeConversion": Features.postalCode,
            "handwriting": Features.handwriting, "homophoneNotes": UIStrings.Settings.homophoneNotes, "misuseNotes": UIStrings.Settings.misuseNotes,
            "meaningPlacement": UIStrings.Settings.meaningPlacement, "meaningSenseLimit": UIStrings.Settings.meaningSenseLimit,
            "showsPartOfSpeech": UIStrings.Settings.showsPartOfSpeech, "showsUsageExamples": UIStrings.Settings.showsUsageExamples,
            "showsHomophones": UIStrings.Settings.showsHomophones,
            "proofreading": UIStrings.Settings.proofreading, "misreadings": Features.misreadings, "prefersKatakana": Features.prefersKatakana,
            "showsVariantRow": Choice.variantRow, "showsReadingWindow": Choice.readingWindow, "showsKeyHints": Choice.keyHints, "showsFewerItems": Choice.fewerItems, "branchStartsOnTrunk": Choice.branchStartsOnTrunk, "branchSegmentsPerGroup": Choice.branchSegments, "branchWindowWidth": Choice.branchWindowWidth, "convertingArrowStyle": Choice.convertingArrowStyle, "branchShrinkDelay": Choice.branchShrinkDelay, "alwaysShowsBranchHints": Choice.branchHintsAlways, "numberKeySelection": UIStrings.Settings.numberKeySelection,
            "dateConversion": UIStrings.Settings.dateConversion, "symbolConversion": UIStrings.Settings.symbolConversion,
            "emojiConversion": UIStrings.Settings.emojiConversion, "emojiWordConversion": UIStrings.Settings.emojiWordConversion,
            "emojiCandidatePosition": UIStrings.Settings.emojiCandidatePosition,
            "emojiCandidateCount": UIStrings.Settings.emojiCandidateCount, "showsEmojiNames": UIStrings.Settings.showsEmojiNames,
            "latexConversion": UIStrings.Settings.latexConversion,
            "valueConversion": UIStrings.Settings.valueConversion, "numberFormConversion": UIStrings.Settings.numberFormConversion, "numberFormCircled": UIStrings.Settings.numberFormCircled,
            "numberFormGrouped": UIStrings.Settings.numberFormGrouped,
            "numberFormParenthesized": UIStrings.Settings.numberFormParenthesized, "numberFormKanji": UIStrings.Settings.numberFormKanji,
            "numberFormRoman": UIStrings.Settings.numberFormRoman, "learning": UIStrings.Settings.learning, "contextLearning": UIStrings.Settings.contextLearning, "zenzaiModel": UIStrings.Settings.zenzaiModel,
            "candidateReranking": UIStrings.Settings.candidateReranking, "jinenModel": UIStrings.Settings.jinenModel,
            "theme": More.theme, "candidateFontSize": "候補の文字サイズ", "showsModeIndicator": UIStrings.Settings.showsModeIndicator,
            "modeIndicatorDuration": More.modeIndicatorDuration, "customThemes": More.customThemes, "customThemeID": "使用するカスタムテーマ",
            "escapeSwitchesToDirect": UIStrings.Settings.escapeSwitchesToDirect, "terminalCommands": More.terminalCommands,
            "profileRules": UIStrings.Settings.appsTab, "restrainsLiveConversionInCode": More.restrainsLiveConversionInCode,
            "autoDirectModeInGames": More.autoDirectModeInGames, "returnsToDirectInGames": More.returnsToDirectInGames,
            "association": Association.enabled, "associationLimit": Association.limit, "showsAssociationHint": Association.hint,
            "recordsUsage": UIStrings.Settings.recordsUsage, "checksForUpdates": More.checksForUpdates, "keyboardLayout": Choice.keyboardLayout, "keymap": Keys.tab,
            "thumbShiftKeys": Choice.thumbShiftKeys, "thumbShiftLayout": Choice.thumbShiftLayout, "thumbShiftWindow": Choice.thumbShiftWindow,
            "symbolRules": Features.symbolsPage, "userDictionary": UIStrings.Settings.dictionaryTab,
            "importedDictionaries": Dictionaries.imported, "associationDictionaries": Association.dictionaries,
            "termDictionary": Terms.enabled, "termFields": "専門用語辞書の分野",
            "handShiftCorrection": Extras.handShift, "looseReadings": Extras.looseReadings, "phoneticSpelling": Extras.phoneticSpelling,
            "dynamicDictionary": Extras.dynamicDictionary, "conversionMacros": Extras.conversionMacros, "macros": Extras.macrosSection,
            "macroSkipsSameReading": Extras.macroSkipsSameReading,
            "launcherCommands": Extras.launcherCommands, "commands": Extras.commandsPage,
            "englishTermCandidates": Extras.englishTermCandidates, "englishWordCandidates": Extras.englishWordCandidates, "englishTerms": Extras.englishTerms,
            "commonEnglishWordPosition": Extras.commonEnglishWordPosition, "otherEnglishWordPosition": Extras.otherEnglishWordPosition,
            "otherEnglishWordMinimumLength": Extras.otherEnglishWordMinimumLength,
            "palette": Palette.enabled, "paletteClosesAfterInsert": "入力後にパレットを閉じる", "paletteRecordsHistory": "使用履歴を記録",
            "paletteColumns": "パレットの列数", "paletteRows": "パレットの行数", "paletteCellSize": "パレットのマスの大きさ", "paletteScale": "パレットの倍率",
            "paletteShowsPreview": "パレットに文字の説明を表示", "paletteFrequentRows": Palette.frequentRows,
            "paletteShowsUnicodeName": "説明に Unicode の名前を表示", "paletteShowsReadings": "説明に読みを表示",
            "paletteShowsShortcodes": "説明にショートコードを表示", "paletteShowsCodePoints": "説明にコードポイントを表示",
        ]

        static func label(for scope: SyncScope) -> String {
            switch scope {
            case .synced: "同期する"
            case .local: "この Mac のみ"
            }
        }

        static func label(for group: SyncGroup) -> String {
            switch group {
            case .input: "入力"
            case .keyboard: "キー配列"
            case .keys: "キー設定"
            case .conversion: "変換"
            case .correction: "タイプミス"
            case .symbols: "記号"
            case .dictionary: "ユーザー辞書"
            case .importedDictionaries: "インポートした辞書"
            case .associationDictionaries: "連想辞書"
            case .appearance: "外観"
            case .exclusions: "アプリ毎の設定"
            case .usage: "統計"
            case .commands: "コマンド"
            case .updates: "更新の確認"
            }
        }
    }
}

extension KeyHint {
    /// 共通の案内の表(IndicatorLabels)から，キー設定の表で変換中にそのコマンドに割り当てた最初のキーを入れて作る．キーの無い案内は出さない
    static func make(_ table: [IndicatorLabels.Hint], keymap: Keymap) -> [KeyHint] {
        table.map { hint in
            let strokes = hint.strokes(in: keymap)
            let first = strokes.first.map(UIStrings.Keys.name(of:)) ?? ""
            return KeyHint(key: hint.second == nil ? first : UIStrings.Keys.pair(first, strokes.second.map(UIStrings.Keys.name(of:)) ?? ""), label: hint.label)
        }
        .filter { !$0.key.isEmpty }
    }
}
