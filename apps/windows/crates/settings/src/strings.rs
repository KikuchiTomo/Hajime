#![forbid(unsafe_code)]

//! 画面に出す文言．macOS の設定の画面(apps/macos/Hajime/UI/UIStrings.swift)と同じ文言を，同じまとまりの名前で置く．
//! Windows で言い方が違うもの(キーの名前，Mac と PC など)だけを変える

/// UIStrings.Learned(学習した内容のページ)
pub mod learned {
    pub const PAGE: &str = "学習した内容";
    pub const READING: &str = "読み";
    pub const TEXT: &str = "語句";
    pub const EMPTY: &str = "学習した内容はありません";
    pub const NOTE: &str =
        "変換で確定した語句と、選び直した変換の記録です。最近使ったものから順に表示します。";

    pub fn correction(rejected: &str, text: &str) -> String {
        format!("{rejected} → {text}")
    }

    pub fn count(count: u32) -> String {
        format!("{count} 回")
    }
}

/// UIStrings.Settings
pub mod settings {
    pub const WINDOW_TITLE: &str = "Hajime IME の設定";
    pub const IMPORT_DICTIONARY: &str = "インポート…";
    pub const EXPORT_DICTIONARY: &str = "エクスポート…";
    pub const EXPORT_FILE_NAME: &str = "hajime-user-dictionary.txt";
    pub const IMPORT_FAILED: &str =
        "インポートできませんでした。ファイルのサイズか形式が正しくありません";
    pub const EXPORT_FAILED: &str = "エクスポートできませんでした";
    pub fn imported(count: u32) -> String {
        format!("{} 単語を追加しました", super::thousands(count))
    }
    pub const OK: &str = "OK";
    pub const CANCEL: &str = "キャンセル";
    pub const SAVE: &str = "保存";
    pub const INPUT_TAB: &str = "入力";
    pub const CONVERSION_TAB: &str = "変換";
    pub const DICTIONARY_TAB: &str = "ユーザー辞書";
    pub const APPEARANCE_TAB: &str = "外観";
    pub const USAGE_TAB: &str = "統計";
    pub const APPS_TAB: &str = "除外設定";
    pub const ROMAJI_TAB: &str = "ローマ字";
    pub const INPUT_GROUP: &str = "入力と変換";
    pub const DICTIONARY_GROUP: &str = "辞書と記号";
    pub const APPEARANCE_GROUP: &str = "見た目";
    pub const DATA_GROUP: &str = "データ";
    pub const ABOUT_GROUP: &str = "このアプリについて";
    pub const LOADING: &str = "読み込み中…";
    pub const INPUT_STYLE_SECTION: &str = "入力方式";
    pub const CHARACTERS: &str = "文字";
    pub const PUNCTUATION: &str = "句読点";
    pub const BRACKETS: &str = "[ ] キーで入力する括弧";
    pub const AUTO_CLOSING_BRACKETS: &str = "閉じ括弧を自動で入力";
    pub const SLASH: &str = "/ キーで入力する文字";
    pub const SPACE_WIDTH: &str = "スペース幅";
    pub const ALPHANUMERIC_SPACING: &str = "日本語と英数字の間にスペースを入力";
    pub const NUMBER_WIDTH: &str = "数字幅";
    pub const NUMBER_SEPARATORS: &str = "数字のあとはピリオドとカンマ";
    pub const ALPHANUMERIC_HYPHEN: &str = "英数字のあとはハイフン";
    pub const KEYS: &str = "動作";
    pub const PUNCTUATION_COMMITS: &str = "句読点で確定";
    pub const QUESTION_EXCLAMATION_COMMITS: &str = "？と！で確定";
    pub const KEYPAD_CALCULATION: &str = "テンキーの Enter で計算";
    pub const CYCLES_LETTER_CASE: &str = "英数キーで大文字・小文字を切り替え";
    pub const NUMBER_KEY_SELECTION: &str = "数字キーで候補を選択";
    pub const SHOWS_MODE_INDICATOR: &str = "入力モードの切り替えを表示";
    pub const CONVERSION: &str = "変換";
    pub const SPECIAL_CONVERSION: &str = "特殊変換";
    pub const DATE_CONVERSION: &str = "日付と時刻に変換";
    pub const HOMOPHONE_NOTES: &str = "意味と同音語を表示";
    pub const MEANING: &str = "意味の表示";
    pub const MEANING_PLACEMENT: &str = "意味の位置";
    pub const MEANING_SENSE_LIMIT: &str = "意味の数";
    pub const SHOWS_PART_OF_SPEECH: &str = "品詞を表示";
    pub const SHOWS_USAGE_EXAMPLES: &str = "用例を表示";
    pub const SHOWS_HOMOPHONES: &str = "同音語を表示";
    pub const MISUSE_NOTES: &str = "誤用の注釈を表示";
    pub const PROOFREADING: &str = "校正支援";
    pub const SYMBOL_CONVERSION: &str = "記号に変換";
    pub const EMOJI_SECTION: &str = "絵文字";
    pub const EMOJI_CONVERSION: &str = "文節を絵文字に変換";
    pub const EMOJI_WORD_CONVERSION: &str = "単語を絵文字に変換";
    /// 項目名の横に出す，その設定で出る候補の見本(読みと候補)
    pub const EMOJI_CONVERSION_EXAMPLE: (&str, &str) = ("びーる", "🍺");
    pub const EMOJI_WORD_CONVERSION_EXAMPLE: (&str, &str) = ("ねこが", "🐈が");
    pub const EMOJI_CANDIDATE_POSITION: &str = "絵文字の位置";
    pub const EMOJI_CANDIDATE_COUNT: &str = "絵文字の数";
    pub const SHOWS_EMOJI_NAMES: &str = "絵文字の名前を表示";
    pub const LATEX_CONVERSION: &str = "LaTeX のコマンドに変換";
    pub const NUMBER_FORMS: &str = "数字の表記";
    pub const VALUE_CONVERSION: &str = "単位・進数・色の値を変換";
    pub const NUMBER_FORM_CONVERSION: &str = "数字を丸数字などに変換";
    pub const NUMBER_FORM_GROUPED: &str = "3 桁区切り";
    pub const NUMBER_FORM_CIRCLED: &str = "丸数字";
    pub const NUMBER_FORM_PARENTHESIZED: &str = "括弧付きとピリオド付きの数字";
    pub const NUMBER_FORM_KANJI: &str = "漢数字";
    pub const NUMBER_FORM_ROMAN: &str = "ローマ数字";
    pub const LEARNING: &str = "学習";
    pub const CONTEXT_LEARNING: &str = "文脈学習";
    pub const CONTEXT_LEARNING_NOTE: &str = "直した変換を，前後の語が同じときに先に表示します";
    pub const ZENZAI_MODEL: &str = "Zenzai モデル";
    /// 併用を選んだときに出す，入力中と変換で使うモデル
    pub const ZENZAI_COMBINED_NOTE: &str = "入力中: 速さを優先 / 変換: 精度を優先";
    pub const CANDIDATE_RERANKING: &str = "Zenzai で候補を並べ替え";
    pub const JINEN_MODEL: &str = "Jinen モデル";
    pub const RESET_LEARNING: &str = "学習結果を消去";
    pub const SAVE_FAILED: &str = "設定を保存できませんでした";
    pub const RESTORE_DEFAULTS: &str = "すべての設定を既定に戻す";
    pub const LEARNING_RESET: &str = "学習結果を消去しました";
    pub const RECORDS_USAGE: &str = "入力の統計を記録";
    pub const USAGE_NOTE: &str = "入力した文字は記録しません";
    pub const FIRST_CANDIDATE_RATE: &str = "第 1 候補のまま確定した割合";
    pub const COMMITS: &str = "確定回数";
    pub const CONVERSIONS_OPENED: &str = "Space で変換した回数";
    pub const SEGMENTS_CHANGED: &str = "再選択した文節数";
    pub const READING_CORRECTIONS: &str = "タイプミスを修正した回数 / 取り消した回数";
    pub const ENGLISH_CORRECTIONS: &str = "英単語を修正した回数 / 取り消した回数";
    pub const RESET_USAGE: &str = "統計を消去";
    /// UIStrings.Settings.fontSize から値を除いたもの
    pub const FONT_SIZE_NAME: &str = "候補の文字サイズ";
    pub const WORD_CLASS: &str = "品詞";
    /// 品詞の一覧の組の見出し(macOS の UIStrings.Settings.personNameGroup・otherWordClasses)
    pub const PERSON_NAME_GROUP: &str = "人名";
    pub const OTHER_WORD_CLASSES: &str = "その他";
    pub const COMMENT: &str = "コメント";
    pub const COMMENT_PROMPT: &str = "コメント(省略可)";
    pub const ABBREVIATION_NOTE: &str = "読みのみを変換したときに表示します";

    /// 絵文字の位置の値(macOS の UIStrings.Settings.emojiCandidatePositionValue)
    pub fn emoji_candidate_position(value: f64) -> String {
        format!("{value} 番目")
    }

    /// UIStrings.Settings.fontSize(スライダーの名前に今の値を付ける)
    pub fn font_size(size: f64) -> String {
        format!("{FONT_SIZE_NAME}: {} pt", size.round() as i64)
    }
    pub const ADD: &str = "追加";
    pub const ESCAPE_SWITCHES_TO_DIRECT: &str = "Esc で英数に切り替え";
    pub const ROMAJI_KEYS: &str = "入力";
    pub const READING: &str = "読み";
    pub const WORD: &str = "単語";
    pub const DICTIONARY_EMPTY: &str = "登録した単語はありません";
    pub const ROMAJI_KANA: &str = "出力";
    pub const ROMAJI_EMPTY: &str = "追加したローマ字はありません";
    pub const ROMAJI_TABLE: &str = "ローマ字テーブル";
    pub const CUSTOM_ROMAJI_TABLE: &str = "カスタムのローマ字テーブル";
    pub const ROMAJI_NEXT: &str = "次の入力";
    pub const ROMAJI_TABLE_STANDARD_NOTE: &str =
        "標準のテーブルに、下の一覧のルールを追加して使います";
    pub const ROMAJI_TABLE_AZIK_NOTE: &str = "拡張ローマ字入力「AZIK」のテーブルに、下の一覧のルールを追加して使います。「;」で「っ」、「q」で「ん」を入力します。英単語の自動判別と入力ミスの補正は働きません";
    pub const ROMAJI_TABLE_TSUKI_NOTE: &str = "かなの配列「月配列 2-263 式」のテーブルに、下の一覧のルールを追加して使います。「d」か「k」のあとに打つと、シフト側のかなを入力します。英単語の自動判別と入力ミスの補正は働きません";
    pub const ROMAJI_TABLE_CUSTOM_NOTE: &str = "インポートしたテーブルだけを使います。ファイルは Google 日本語入力と同じ形式(入力・出力・次の入力)のほか、DvorakJ・やまぶき R の配列ファイルも読み込めます(同時打鍵の配列は「親指シフト入力」で使います)";
    pub const ROMAJI_TABLE_EMPTY: &str =
        "テーブルに行がありません。行を追加するまでは標準のテーブルを使います";
    pub const ROMAJI_TABLE_USE_STANDARD: &str = "標準に戻す";
    pub const ROMAJI_TABLE_CAUTION: &str = "句読点・括弧・記号のキーの行がテーブルにあると、「句読点」「括弧」「記号」の設定より優先されます。英単語の自動判別と入力ミスの補正は、カスタムのテーブルでは働きません";
    pub const ROMAJI_TABLE_IMPORT_EMPTY: &str =
        "読み込める行がないため、テーブルは変更していません";

    /// UIStrings.Settings.romajiTableImported(読み込んだ行と，形式が合わずに飛ばした行の数)
    pub fn romaji_table_imported(added: u32, skipped: u32, note: Option<&str>) -> String {
        let added = super::thousands(added);
        if skipped == 0 {
            format!("{added} 行を読み込みました")
        } else if let Some(note) = note.filter(|note| !note.is_empty()) {
            format!(
                "{added} 行を読み込みました({} 行はスキップ: {note})",
                super::thousands(skipped)
            )
        } else {
            format!(
                "{added} 行を読み込みました({} 行は形式が合わないためスキップ)",
                super::thousands(skipped)
            )
        }
    }

    /// UIStrings.Settings.ruleListTooLarge(一覧のファイルの大きさの上限を MB で入れる)
    pub fn rule_list_too_large(limits: &crate::catalog::Limits) -> String {
        format!(
            "ファイルが大きすぎます(上限 {} MB)",
            limits.rule_list_file_bytes / (1024 * 1024)
        )
    }
    pub const REMOVE: &str = "削除";
}

/// UIStrings.Menu
pub mod menu {
    pub const LIVE_CONVERSION: &str = "ライブ変換";
}

/// UIStrings.Choice
pub mod choice {
    pub const INPUT_STYLE: &str = "入力方式";
    pub const KEYBOARD_LAYOUT: &str = "キー配列";
    pub const THUMB_SHIFT_KEYS: &str = "親指キー";
    pub const THUMB_SHIFT_LAYOUT: &str = "親指シフト入力の配列";
    pub const THUMB_SHIFT_WINDOW: &str = "同時打鍵の判定時間";
    pub const ENGLISH_INPUT_LIVE_CONVERSION: &str = "英字入力のライブ変換";
    /// 項目名の横に出す，その設定で出る候補の見本(打った文字と候補)
    pub const ENGLISH_INPUT_LIVE_CONVERSION_EXAMPLE: (&str, &str) = ("kyouha", "今日は");
    pub const ENGLISH_AUTO_EXAMPLE: (&str, &str) = ("zoom dekaigi", "zoom で会議");
    pub const READING_WINDOW: &str = "入力中の読みを表示";
    pub const VARIANT_ROW: &str = "候補の上に文字種の行を表示";
    pub const KEY_HINTS: &str = "キーの案内を表示";
    pub const FEWER_ITEMS: &str = "表示項目を減らす";
    pub const BRANCH_STARTS_ON_TRUNK: &str = "変換の直後に文節を選択";
    pub const BRANCH_HINTS_ALWAYS: &str = "ツリー表示のキーの案内を常に表示";
    pub const BRANCH_SEGMENTS: &str = "ツリー表示に一度に表示する文節数";
    pub const BRANCH_WINDOW_WIDTH: &str = "ツリー表示のウィンドウ幅";
    pub const CONVERTING_ARROW_STYLE: &str = "変換中の → キーの動き";
    pub const BRANCH_SHRINK_DELAY: &str = "ツリー表示を縮めるまでの時間";

    /// 分岐図に一度に出す文節の数の表示．0 は区切らずにすべて出す
    pub fn branch_segment_count(value: f64) -> String {
        if value == 0.0 {
            "すべて".to_string()
        } else {
            format!("{value} 文節")
        }
    }
    pub const TYPO_CORRECTION: &str = "タイプミスの修正";
    pub const YEN_KEY: &str = "¥ キーで入力する文字";
    pub const THEME: &str = "テーマ";
    pub const PRESENTATION: &str = "候補の表示";
    pub const INITIAL_FOCUS: &str = "最初に選択する文節";
    pub const SUGGESTION_DISPLAY: &str = "入力中の候補";
    pub const PREDICTION_DISPLAY: &str = "入力中の予測";
    pub const PREDICTION_PREFERS_HISTORY: &str = "入力履歴の予測を優先";
    pub const PREDICTION_FROM_CORRECTION: &str = "タイプミス修正後の読みからも予測";
    pub const PREDICTION_DELAY: &str = "予測までの待ち時間";
    pub const PREDICTION_KEEPS_COMPOSING: &str = "予測の選択後も入力を継続";
    pub const HIDDEN_PREDICTIONS: &str = "予測に表示しない語句";
    pub const HIDDEN_PREDICTION_PLACEHOLDER: &str = "語句";
    pub const HIDDEN_PREDICTIONS_EMPTY: &str = "予測に表示しない語句はありません";
}

/// UIStrings.Features
pub mod features {
    pub const KEYPAD_DIRECT: &str = "テンキーの数字を半角で確定";
    pub const OKURIGANA: &str = "送り仮名";
    pub const NOTATION: &str = "表記";
    pub const PREFERS_KATAKANA: &str = "カタカナ語を優先";
    pub const CALCULATION: &str = "計算";
    pub const POSTAL_CODE: &str = "郵便番号から住所に変換";
    pub const HANDWRITING: &str = "手書き入力";
    pub const MISREADINGS: &str = "読み違いの候補";
    pub const LANGUAGE_PAGE: &str = "英語と日本語";
    pub const ENGLISH_WORDS: &str = "常に英語で入力する単語";
    pub const JAPANESE_WORDS: &str = "常に日本語に変換する単語";
    pub const LANGUAGE_RULES: &str = "判別ルール";
    pub const TRY_LANGUAGE: &str = "試す";
    pub const LANGUAGE_JUDGING: &str = "判別方法";
    pub const USES_CONTEXT: &str = "直前の単語で判別";
    /// 「前の単語で判別」の横に出す見本(前が日本語なら英字の語も日本語にする．macOS の UIStrings.Features.usesContextExample)
    pub const USES_CONTEXT_EXAMPLE: (&str, &str) = ("試合に make", "試合に負け");
    pub const AVOIDS_OFFENSIVE: &str = "不適切な変換を避ける";
    pub const WORD_PLACEHOLDER: &str = "英字の単語";
    pub const LANGUAGE_RULE_WORD: &str = "単語";
    pub const LANGUAGE_RULE_CONTEXT: &str = "直前";
    pub const LANGUAGE_RULE_RESULT: &str = "結果";
    pub const TRY_PLACEHOLDER: &str = "英字の文";
    pub const TRY_PRECEDING: &str = "直前の文字列";
    pub const ENGLISH_WORDS_EMPTY: &str = "常に英語で入力する単語はありません";
    pub const JAPANESE_WORDS_EMPTY: &str = "常に日本語に変換する単語はありません";
    pub const CORRECTION_PAGE: &str = "補正";
    pub const CORRECTS_ENGLISH: &str = "英単語";
    pub const EXCEPTIONS: &str = "修正しない語句";
    pub const RULES: &str = "置き換え";
    pub const SYMBOLS_PAGE: &str = "記号";
    pub const SYMBOL_KEYS: &str = "記号のキー";
    pub const SYMBOL_KEY: &str = "キー";
    pub const SYMBOL_KEYS_NOTE: &str =
        "チェックを外した記号は、半角のまま入力します。エディタとターミナルでは常に半角です。";
    pub const SEQUENCES: &str = "連続入力";
    pub const READINGS: &str = "読み入力";
    pub const SEARCH: &str = "検索";
    pub const INPUT: &str = "入力";
    pub const OUTPUT: &str = "記号";
    pub const READING_INPUT: &str = "読み";
    pub const READING_OUTPUT: &str = "空白で区切った記号";
    pub const SYMBOLS_EMPTY: &str = "ルールはありません";
    pub const CHANGED: &str = "変更あり";
    pub const ADDED: &str = "追加";
    pub const CORRECTION_KINDS: &str = "修正の対象";
    pub const CORRECTS_JAPANESE: &str = "日本語のタイプミス";
    pub const CORRECTS_REPEATED_KEYS: &str = "キーの二重入力";
    pub const EXCEPTION_PLACEHOLDER: &str = "英字か読み";
    pub const TYPED: &str = "入力した英字";
    pub const REPLACEMENT: &str = "置き換える語句";
    pub const RULES_EMPTY: &str = "置き換えはありません";
    pub const EXCEPTIONS_EMPTY: &str = "修正しない語句はありません";
    pub const RESTORE_DEFAULT: &str = "既定に戻す";
}

/// UIStrings.Extras
pub mod extras {
    pub const HAND_SHIFT: &str = "手の位置のずれを修正(試験的)";
    pub const HAND_SHIFT_NOTE: &str = "片手か両手が 1 キー横にずれた状態で入力した文を修正します。";
    pub const LOOSE_READINGS: &str = "うろ覚えのカタカナ語の候補";
    pub const LOOSE_READINGS_NOTE: &str =
        "「しゃんぶー」から「シャンプー」のように、読みを誤って覚えている単語を候補に表示します。";
    pub const PHONETIC_SPELLING: &str = "発音どおりに綴った英単語の候補";
    /// 項目名の横に出す，その設定で出る候補の見本(打った文字と候補)．core の DefaultSettings の同じ名前の見本と同じ値(make check で比べる)
    pub const LOOSE_READINGS_EXAMPLE: (&str, &str) = ("しゃんぶー", "シャンプー");
    pub const PHONETIC_SPELLING_EXAMPLE: (&str, &str) = ("ここあ", "cocoa");
    /// 両手が 1 キー右にずれたまま「arigatou」を打った並び
    pub const HAND_SHIFT_EXAMPLE: (&str, &str) = ("stohsypi", "ありがとう");
    pub const ENGLISH_TERM_CANDIDATES_EXAMPLE: (&str, &str) = ("api", "API");
    pub const PHONETIC_SPELLING_NOTE: &str =
        "「ここあ」から「cocoa」のように、発音どおりに綴った英単語の正しい綴りを候補に表示します。";
    pub const ENGLISH_TERM_CANDIDATES: &str = "英単語辞書を使用";
    pub const ENGLISH_WORD_CANDIDATES: &str = "英単語も候補に表示";
    pub const COMMON_ENGLISH_WORD_POSITION: &str = "よく使う英単語の位置";
    pub const OTHER_ENGLISH_WORD_POSITION: &str = "そのほかの英単語の位置";
    pub const OTHER_ENGLISH_WORD_MINIMUM_LENGTH: &str = "そのほかの英単語の文字数";
    pub const OTHER_ENGLISH_WORD_NOTE: &str = "「そのほかの英単語」の位置と文字数は、文の途中の英単語に使います。入力の先頭の英単語は、この設定にかかわらず候補に表示します。";
    pub const ENGLISH_WORD_HIDDEN: &str = "表示しない";

    /// 英単語の位置の値(macOS の UIStrings.Extras.englishWordPositionValue)．
    /// そのほかの英単語の範囲の上の端(hidden)は「表示しない」
    pub fn english_word_position(value: f64, hidden: bool) -> String {
        if hidden {
            ENGLISH_WORD_HIDDEN.to_string()
        } else {
            format!("{value} 番目")
        }
    }

    /// そのほかの英単語の文字数の値(macOS の UIStrings.Extras.englishWordLengthValue)
    pub fn english_word_length(value: f64) -> String {
        format!("{value} 文字以上")
    }
    pub const ENGLISH_TERMS: &str = "追加した単語";
    pub const ENGLISH_TERMS_SECTION: &str = "英単語辞書";
    pub const ENGLISH_TERM_PLACEHOLDER: &str = "表記どおりの単語";
    pub const ENGLISH_TERM_PROMPT: &str = "例: OpenAI";
    pub const ENGLISH_TERMS_EMPTY: &str = "追加した単語はありません";
    pub const DYNAMIC_DICTIONARY: &str = "書式の展開";
    pub const COMMANDS_PAGE: &str = "コマンド";
    pub const COMMANDS_SECTION: &str = "コマンド";
    pub const LAUNCHER_COMMANDS: &str = "読みでコマンドを実行";
    pub const COMMAND_READING: &str = "読み";
    pub const COMMAND_TITLE: &str = "名前";
    pub const COMMAND_KIND: &str = "動作";
    pub const COMMAND_TARGET: &str = "対象";
    pub const COMMANDS_EMPTY: &str = "コマンドはありません";
    pub const ADD_COMMAND: &str = "コマンドを追加…";
    pub const EDIT_COMMAND: &str = "編集…";
    pub const REMOVE_COMMAND: &str = "削除";
    pub const CHOOSE_APPLICATION: &str = "アプリを選択…";
    pub const CHOOSE_FILE: &str = "ファイルを選択…";
    pub const INVALID_COMMAND: &str = "読み・名前・対象を確認してください";
    pub const TOO_MANY_COMMANDS: &str = "これ以上コマンドを追加できません";
    pub const SAVE: &str = "保存";
    pub const CANCEL: &str = "キャンセル";
    pub const TARGET_PLACEHOLDER_U_R_L: &str = "https://";
    pub const TARGET_PLACEHOLDER_SHORTCUT: &str = "ショートカットの名前";
    pub const MACROS_SECTION: &str = "変換マクロ";
    pub const CONVERSION_MACROS: &str = "連想変換のキーで変換マクロを表示";
    pub const MACRO_PATTERN: &str = "書式";
    pub const MACRO_SHORTCUT: &str = "ショートカット";
    pub const MACRO_SHORTCUT_NEEDS_MODIFIER: &str =
        "文字だけのキーは打てなくなるので割り当てられません．修飾キーと組み合わせてください";
    pub const MACROS_EMPTY: &str = "変換マクロはありません";
    pub const INVALID_MACRO: &str = "{text} か {reading} を含めてください";
    pub const MACRO_SKIPS_SAME_READING: &str = "かなの単語は読み付きを省略";
    pub const TRY_MACROS: &str = "変換マクロを試す";
    pub const TRY_MACRO_WORD: &str = "試す単語";
    pub const TRY_MACRO_READING: &str = "読み";
}

/// 数を 3 桁ずつ「,」で区切る(macOS の formatted() と同じ見た目．1,234)
pub fn thousands(count: u32) -> String {
    let digits = count.to_string();
    let mut grouped = String::with_capacity(digits.len() + digits.len() / 3);
    for (index, digit) in digits.chars().enumerate() {
        if index > 0 && (digits.len() - index).is_multiple_of(3) {
            grouped.push(',');
        }
        grouped.push(digit);
    }
    grouped
}

/// UIStrings.ImportPreview(辞書のファイルを取り込む前に中身を見せるシート)
pub mod import_preview {
    use ipc::{ImportFormat, ImportKind};

    pub const LINE: &str = "行";
    pub const ALL: &str = "すべて";
    pub const DEFAULTED: &str = "名詞で登録";
    pub const UNREADABLE: &str = "形式エラー";
    pub const MEANING: &str = "意味";
    pub const WORDS: &str = "単語";
    /// 品詞の列が無い・知らない品詞の行に添えるツールチップ
    pub const DEFAULTED_HELP: &str = "品詞がないため名詞で登録";
    pub const UNREADABLE_HELP: &str = "形式エラーのためスキップ";

    pub fn filter(name: &str, count: u32) -> String {
        format!("{name} {}", super::thousands(count))
    }

    /// 表の行の読み上げ(行の番号・列の値・意味を「、」でつなぐ)
    pub fn row(line: u32, values: &[&str]) -> String {
        let mut parts = vec![format!("{} 行目", super::thousands(line))];
        parts.extend(values.iter().map(|value| (*value).to_string()));
        parts.join("、")
    }

    pub fn format(format: ImportFormat) -> &'static str {
        match format {
            ImportFormat::TabSeparated => "タブ区切り",
            ImportFormat::CommaSeparated => "カンマ区切り",
            ImportFormat::Skk => "SKK",
            ImportFormat::PropertyList => "macOS のユーザ辞書",
        }
    }

    pub fn import_button(count: u32, kind: ImportKind) -> String {
        let count = super::thousands(count);
        if kind == ImportKind::Association {
            format!("{count} 件をインポート")
        } else {
            format!("{count} 単語をインポート")
        }
    }
}

/// UIStrings.Templates(単語と変換マクロに書ける書き方のチップ．まとまりとチップは macOS と同じで，tools/check/check_strings.py が確かめる．
/// チップに添える値は Windows だけのもので，2026/04/01(水) 09:30:15 の値(macOS は今の値を出す)．{text} と {reading} は見本の語「東京」)
pub mod templates {
    use crate::template_reference::{Group, Item, Kind};

    /// 欄の右の「{ }」のボタン(チップを開け閉めする)の読み上げとツールチップ
    pub const BUTTON: &str = "書式";
    pub const BUTTON_HELP: &str = "日付・時刻・乱数などの書式";

    /// 単語に書ける書き方(ユーザー辞書)
    pub const WORD: &[Group] = &[
        DATE_TIME, SHIFT, CALENDAR, NUMBERS, GREETINGS, RANDOM, BRACES, FILTERS, SYMBOLS,
    ];
    /// 変換マクロに書ける書き方．単語に書けるものに，選んでいる語と読みを足す
    pub const MACRO: &[Group] = &[
        TEXT, DATE_TIME, SHIFT, CALENDAR, NUMBERS, GREETINGS, RANDOM, BRACES, FILTERS, SYMBOLS,
    ];

    const TEXT: Group = Group {
        title: "単語",
        kind: Kind::Syntax,
        items: &[
            Item::new("{text}", "選択中の単語", "東京"),
            Item::new("{reading}", "読み", "とうきょう"),
            Item::new("{reading|katakana}", "読みのカタカナ", "トウキョウ"),
            Item::new("{reading|romaji}", "読みのローマ字", "toukyou"),
        ],
    };
    const DATE_TIME: Group = Group {
        title: "日時",
        kind: Kind::Syntax,
        items: &[
            Item::new("{date}", "今日の日付", "2026/04/01"),
            Item::new("{time}", "今の時刻", "09:30"),
            Item::new("{datetime}", "今の日時", "2026/04/01 09:30:15"),
            Item::new("{date:M月D日(ddd)}", "書式指定の日付", "4月1日(水)"),
            Item::new("{time:A K時m分}", "書式指定の時刻", "午前 9時30分"),
            Item::new("{utc}", "協定世界時の日時", "2026-04-01T00:30:15Z"),
            Item::new("{unixtime}", "UNIX 時間（秒）", "1775003415"),
        ],
    };
    const SHIFT: Group = Group {
        title: "日時の計算",
        kind: Kind::Syntax,
        items: &[
            Item::new("{date+1d}", "明日", "2026/04/02"),
            Item::new("{date-1d}", "昨日", "2026/03/31"),
            Item::new("{date+1w}", "1 週間後", "2026/04/08"),
            Item::new("{date+1M}", "1 か月後", "2026/05/01"),
            Item::new("{date+1y}", "1 年後", "2027/04/01"),
            Item::new("{time+30m}", "30 分後", "10:00"),
            Item::new("{time+2h}", "2 時間後", "11:30"),
            Item::new("{date+3b}", "3 営業日後（土日と祝日を除く）", "2026/04/06"),
            Item::new("{date@fri}", "今週の金曜日", "2026/04/03"),
            Item::new("{date+1w@mon}", "来週の月曜日", "2026/04/06"),
            Item::new("{date@1}", "今月 1 日", "2026/04/01"),
            Item::new("{date@end}", "今月末", "2026/04/30"),
            Item::new("{date+1M@1}", "来月 1 日", "2026/05/01"),
        ],
    };
    const CALENDAR: Group = Group {
        title: "暦",
        kind: Kind::Syntax,
        items: &[
            Item::new("{date:GGE年M月D日}", "和暦", "令和8年4月1日"),
            Item::new("{date:GGEE年}", "1 年を「元年」と書く和暦", "令和8年"),
            Item::new(
                "{date:GGEE年M月D日|kansuji}",
                "漢数字の和暦",
                "令和八年四月一日",
            ),
            Item::new("{date:FFFF年度}", "年度（4 月始まり）", "2026年度"),
            Item::new("{date:NN}", "和風月名", "卯月"),
            Item::new("{date:JJ}", "干支", "丙午"),
            Item::new("{holiday}", "祝日の名前（祝日でなければ空）", ""),
            Item::new(
                "{holiday:平日}",
                "祝日の名前（祝日でなければ「平日」）",
                "平日",
            ),
        ],
    };
    const NUMBERS: Group = Group {
        title: "数",
        kind: Kind::Syntax,
        items: &[
            Item::new("{days:12/25}", "12 月 25 日までの日数", "268"),
            Item::new("{days:2027-03-31}", "2027 年 3 月 31 日までの日数", "364"),
            Item::new("{age:1990-04-01}", "1990 年 4 月 1 日生まれの満年齢", "36"),
            Item::new("{date:DDD}", "年の何日目か", "91"),
            Item::new("{date:WW}", "週番号（ISO 8601）", "14"),
            Item::new("{date:Q}", "四半期", "2"),
        ],
    };
    const GREETINGS: Group = Group {
        title: "挨拶",
        kind: Kind::Syntax,
        items: &[
            Item::new("{season}", "その月の時候の挨拶", "陽春の候"),
            Item::new("{greeting}", "時刻に合った挨拶", "おはようございます"),
        ],
    };
    const RANDOM: Group = Group {
        title: "乱数",
        kind: Kind::Syntax,
        items: &[
            Item::new("{uuid}", "UUID", "3F2504E0-4F89-11D3-9A0C-0305E82C3301").code_value(),
            Item::new(
                "{uuid|lower}",
                "小文字の UUID",
                "3f2504e0-4f89-11d3-9a0c-0305e82c3301",
            )
            .code_value(),
            Item::new("{random:1-6}", "1〜6 の整数", "4"),
            Item::new("{alnum:8}", "英数字 8 文字", "8TYwkwUz").code_value(),
            Item::new("{hex:8}", "16 進数 8 桁", "68e2aff0").code_value(),
            Item::new("{pick:はい,いいえ}", "ランダムに 1 つ", "はい"),
        ],
    };
    const BRACES: Group = Group {
        title: "括弧",
        kind: Kind::Syntax,
        items: &[
            Item::new("{{", "「{」の文字", "{"),
            Item::new("}}", "「}」の文字", "}"),
        ],
    };
    const FILTERS: Group = Group {
        title: "変換",
        kind: Kind::Filter,
        items: &[
            Item::with_sample("|upper", "大文字", "{date:MMM|upper}", "APR"),
            Item::with_sample("|lower", "小文字", "{date:EEE|lower}", "wed"),
            Item::with_sample(
                "|capitalize",
                "先頭だけ大文字",
                "{date:EEE|lower|capitalize}",
                "Wed",
            ),
            Item::with_sample(
                "|katakana",
                "カタカナ",
                "{greeting|katakana}",
                "オハヨウゴザイマス",
            ),
            Item::with_sample(
                "|hiragana",
                "ひらがな",
                "{greeting|katakana|hiragana}",
                "おはようございます",
            ),
            Item::with_sample(
                "|halfwidth",
                "半角カタカナ",
                "{greeting|halfwidth}",
                "ｵﾊﾖｳｺﾞｻﾞｲﾏｽ",
            ),
            Item::with_sample(
                "|fullwidth",
                "全角英数",
                "{date|fullwidth}",
                "２０２６／０４／０１",
            ),
            Item::with_sample("|ascii", "半角英数", "{date|fullwidth|ascii}", "2026/04/01"),
            Item::with_sample(
                "|romaji",
                "ローマ字",
                "{greeting|romaji}",
                "ohayougozaimasu",
            ),
            Item::with_sample(
                "|snake",
                "スネークケース",
                "{date:MMMM EEEE|snake}",
                "april_wednesday",
            )
            .code_value(),
            Item::with_sample(
                "|camel",
                "キャメルケース",
                "{date:MMMM EEEE|camel}",
                "aprilWednesday",
            )
            .code_value(),
            Item::with_sample(
                "|pascal",
                "パスカルケース",
                "{date:MMMM EEEE|pascal}",
                "AprilWednesday",
            )
            .code_value(),
            Item::with_sample(
                "|kebab",
                "ケバブケース",
                "{date:MMMM EEEE|kebab}",
                "april-wednesday",
            )
            .code_value(),
            Item::with_sample(
                "|url",
                "URL エンコード",
                "{date:NN|url}",
                "%E5%8D%AF%E6%9C%88",
            )
            .code_value(),
            Item::with_sample("|length", "文字数", "{greeting|length}", "9"),
            Item::with_sample("|kansuji", "漢数字", "{date:YYYY|kansuji}", "二千二十六"),
            Item::with_sample(
                "|kanjidigits",
                "漢数字(位取りなし)",
                "{date:YYYY|kanjidigits}",
                "二〇二六",
            ),
            Item::with_sample("|daiji", "大字", "{date:YYYY|daiji}", "弐千弐拾六"),
            Item::with_sample("|comma", "3 桁区切り", "{unixtime|comma}", "1,775,003,415"),
            Item::with_sample("|circled", "丸数字", "{date:D|circled}", "①"),
            Item::with_sample("|html", "HTML エスケープ", "{pick:<b>|html}", "&lt;b&gt;")
                .code_value(),
            Item::with_sample("|base64", "Base64", "{date|base64}", "MjAyNi8wNC8wMQ==")
                .code_value(),
            Item::with_sample(
                "|upper|fullwidth",
                "左から順に適用",
                "{date:MMM|upper|fullwidth}",
                "ＡＰＲ",
            ),
        ],
    };
    const SYMBOLS: Group = Group {
        title: "書式",
        kind: Kind::FormatSymbol,
        items: &[
            Item::with_sample("YYYY", "年", "{date:YYYY}", "2026"),
            Item::with_sample("YY", "年（下 2 桁）", "{date:YY}", "26"),
            Item::with_sample("MM", "月（2 桁）", "{date:MM}", "04"),
            Item::with_sample("M", "月", "{date:M}", "4"),
            Item::with_sample("MMMM", "英語の月", "{date:MMMM}", "April"),
            Item::with_sample("MMM", "英語の月（略）", "{date:MMM}", "Apr"),
            Item::with_sample("DD", "日（2 桁）", "{date:DD}", "01"),
            Item::with_sample("D", "日", "{date:D}", "1"),
            Item::with_sample("DDDD", "年の何日目か（3 桁）", "{date:DDDD}", "091"),
            Item::with_sample("DDD", "年の何日目か", "{date:DDD}", "91"),
            Item::with_sample("dddd", "曜日", "{date:dddd}", "水曜日"),
            Item::with_sample("ddd", "曜日（略）", "{date:ddd}", "水"),
            Item::with_sample("EEEE", "英語の曜日", "{date:EEEE}", "Wednesday"),
            Item::with_sample("EEE", "英語の曜日（略）", "{date:EEE}", "Wed"),
            Item::with_sample("hh", "時（24 時間制、2 桁）", "{time:hh}", "09"),
            Item::with_sample("h", "時（24 時間制）", "{time:h}", "9"),
            Item::with_sample("KK", "時（12 時間制、2 桁）", "{time:KK}", "09"),
            Item::with_sample("K", "時（12 時間制）", "{time:K}", "9"),
            Item::with_sample("A", "午前・午後", "{time:A}", "午前"),
            Item::with_sample("AA", "AM・PM", "{time:AA}", "AM"),
            Item::with_sample("mm", "分（2 桁）", "{time:mm}", "30"),
            Item::with_sample("m", "分", "{time:m}", "30"),
            Item::with_sample("ss", "秒（2 桁）", "{time:ss}", "15"),
            Item::with_sample("s", "秒", "{time:s}", "15"),
            Item::with_sample("GG", "元号", "{date:GG}", "令和"),
            Item::with_sample("E", "元号の年", "{date:E}", "8"),
            Item::with_sample("EE", "元号の年（1 年は「元」）", "{date:EE}", "8"),
            Item::with_sample("FFFF", "年度（4 月始まり）", "{date:FFFF}", "2026"),
            Item::with_sample("FF", "年度（下 2 桁）", "{date:FF}", "26"),
            Item::with_sample("NN", "和風月名", "{date:NN}", "卯月"),
            Item::with_sample("JJ", "干支", "{date:JJ}", "丙午"),
            Item::with_sample("WW", "週番号（2 桁）", "{date:WW}", "14"),
            Item::with_sample("W", "週番号", "{date:W}", "14"),
            Item::with_sample("Q", "四半期", "{date:Q}", "2"),
            Item::with_sample("ZZ", "時間帯", "{time:ZZ}", "+09:00"),
            Item::with_sample("'Q'", "' で囲んだ文字はそのまま出力", "{date:'Q'Q}", "Q2"),
        ],
    };
}

/// UIStrings.More
pub mod more {
    pub const CHECKS_FOR_UPDATES: &str = "更新を自動で確認";
    pub const CHECKS_FOR_UPDATES_NOTE: &str = "オンにすると、1 日に 1 回まで、新しいバージョンが出ていないかを haji.men に問い合わせます。送るのは「更新を確認」と同じ要求だけで、入力した文字・読み・設定・利用者を識別できる情報は送りません。新しいバージョンがあれば、通知で 1 度だけ知らせます。オフのあいだは、「更新を確認」を押したとき以外は通信しません。";
    pub const ALPHABET_WIDTH: &str = "英字幅";
    pub const SHIFT_STARTS_ALPHABET: &str = "Shift で英字入力";
    pub const MODE_INDICATOR_DURATION: &str = "入力モードの表示時間";
    pub const CANDIDATES: &str = "候補";
    pub const EXCLUSIONS_EMPTY: &str = "アプリはありません";
    pub const TERMINAL_COMMANDS: &str = "ターミナルでコマンドを英字で入力";
    pub const RESTRAINS_LIVE_CONVERSION_IN_CODE: &str = "エディタとターミナルでライブ変換を控える";
    pub const AUTO_DIRECT_MODE_IN_GAMES: &str = "ゲームでは自動で英数入力に切り替え";
    pub const RETURNS_TO_DIRECT_IN_GAMES: &str = "ゲームでは Enter と Esc で英数入力に戻す";
    pub const BEHAVIOR: &str = "動作";
    pub const APPS: &str = "アプリ";
    pub const BRANCH_CANDIDATES: &str = "ツリー表示の候補数";
    pub const LIST_CANDIDATES: &str = "一覧の候補数";
    pub const GRID_COLUMNS: &str = "表の列数";
    pub const EXPANDS_GRID_ON_PAGING: &str = "ページ送りで表に展開";
    /// 表に広げたときの大きさ(一覧の候補数の行 × 列数．UIStrings.More.gridSize)
    pub fn grid_size(rows: f64, columns: f64) -> String {
        format!("{rows} 行 × {columns} 列")
    }
    pub const CONTEXTUAL_SEGMENT_CANDIDATES: &str = "文脈で候補を並べ替え";
    pub const LIST_SEGMENT_ALTERNATIVES: &str = "文節違いの候補を表示";
    pub const LIST_SEGMENT_ALTERNATIVES_EXAMPLE: (&str, &str) = ("資料を送る", "資料を贈る");
    pub const LIVE_CONVERSION_DELAY: &str = "変換までの待ち時間";
    pub const LIVE_CONVERSION_SKIP_LENGTH: &str = "ライブ変換しない文字数";
    pub const ENGLISH_SKIP_LENGTH: &str = "英単語に変換しない文字数";
    pub const SUGGESTION_SKIP_COUNT: &str = "入力中の候補を省略する件数";
    pub const TYPO: &str = "タイプミス";
    pub const CORRECTION_SENSITIVITY: &str = "修正の基準";
    pub const SHOWS_SUGGESTIONS: &str = "「もしかして」を表示";
    pub const CORRECTION_DELAY: &str = "見直しまでの待ち時間";
    pub const REVIEW_CORRECTION_TIMEOUT: &str = "見直しの時間の上限";
    pub const LATE_CORRECTION_TIMEOUT: &str = "変換後の修正の時間の上限";
    pub const REMEMBERS_REJECTED_CORRECTIONS: &str = "自動修正のキャンセルを学習";
    pub const REREADING_SECTION: &str = "変換の見直し";
    pub const REREADING: &str = "迷いやすい変換に別の候補を表示(試験的)";
    pub const REREADING_DELAY: &str = "別の候補を表示するまでの待ち時間";
    pub const DIMS_AGREED_TEXT: &str = "別の候補を出しているあいだ，そろった所を薄くする";
    pub const THEME: &str = "テーマ";
    pub const CUSTOM_THEMES: &str = "カスタムテーマ";
    pub const DUPLICATE: &str = "現在のテーマを複製";
    pub const DELETE_THEME: &str = "削除";
    pub const THEME_NAME: &str = "名前";
    pub const COLORS: &str = "色";
    pub const SURFACE: &str = "背景";
    pub const TEXT: &str = "文字";
    pub const TEXT_MUTED: &str = "補助の文字";
    pub const SELECTION: &str = "選択";
    pub const SELECTION_TEXT: &str = "選択中の文字";
    pub const CORRECTION: &str = "修正の下線";
    pub const LINE: &str = "枠線とツリーの線";
    pub const SHAPE: &str = "形";
    pub const CORNER_RADIUS: &str = "角の丸み";
    pub const BRANCH_STYLE: &str = "ツリーの線";
    pub const THEME_FONT: &str = "テーマに合わせる";
    pub const FONT_STYLE: &str = "スタイル";
    pub const DUPLICATE_THEME: &str = "複製";
    pub const CREATE_THEME: &str = "カスタムテーマを作成…";
    pub const EDIT_THEME: &str = "編集…";
    pub const NEW_THEME_NAME: &str = "新しいテーマ";
    pub const NO_CUSTOM_THEMES: &str = "カスタムテーマはありません";
    pub const PREVIEW: &str = "プレビュー";
    pub const READABILITY: &str = "読みやすさ";
    pub const INVALID_THEME: &str = "名前を入力してください";

    pub fn copy_name(name: &str) -> String {
        format!("{name} のコピー")
    }

    pub fn themes_full(limit: usize) -> String {
        format!("カスタムテーマは {limit} 個までです")
    }

    pub fn confirm_delete_theme(name: &str) -> String {
        format!("「{name}」を削除しますか？")
    }

    /// 読みにくい組み合わせの知らせ(UIStrings.More.lowContrast と同じ文)
    pub fn low_contrast(name: &str, ground: &str, ratio: f64, minimum: f64) -> String {
        format!("{name}と{ground} {ratio:.1}:1(推奨 {minimum:.1}:1 以上)")
    }
    pub const FONT: &str = "フォント";
    pub const BACKUP: &str = "バックアップ";
    pub const ADD_APPS: &str = "アプリを追加…";
    pub const IMPORT_CSV: &str = "CSV をインポート…";
    pub const EXPORT_CSV: &str = "CSV をエクスポート…";
    pub const EXPORT_CSV_FILE_NAME: &str = "hajime-exclusions.csv";
    pub fn imported_rules(count: u32) -> String {
        format!("{count} 件を追加しました")
    }
    pub const CSV_FAILED: &str =
        "インポートできませんでした。CSV ファイルのサイズか形式が正しくありません";
    pub const EXPORT_SETTINGS: &str = "設定をエクスポート…";
    pub const IMPORT_SETTINGS: &str = "設定をインポート…";
    pub const EXPORT_SETTINGS_FILE_NAME: &str = "hajime-settings.json";
    pub const SETTINGS_IMPORTED: &str = "設定をインポートしました";

    /// 読めなかった設定のファイルを脇に置いて，既定の設定で起動したことの知らせ(macOS の UIStrings.Settings.setAside と同じ文)
    pub fn set_aside(name: &str) -> String {
        format!("設定ファイルのエラーのため既定の設定で起動しました。元のファイルは「{name}」に保存しました")
    }
    pub const SETTINGS_EXPORTED: &str = "設定をエクスポートしました";
    pub const SETTINGS_IMPORT_FAILED: &str =
        "インポートできませんでした。ファイルのサイズか形式が正しくありません";
    pub const SETTINGS_EXPORT_FAILED: &str = "エクスポートできませんでした";
    pub const ABOUT: &str = "情報";
    pub const VERSION: &str = "バージョン";
    pub const CHECK_FOR_UPDATES: &str = "更新を確認";
    pub const ACKNOWLEDGEMENTS: &str = "謝辞";
    pub const NOTICES_MISSING: &str = "謝辞のファイルが見つかりません";
    /// 謝辞の項目のライセンスの全文を開く(macOS の UIStrings.More.licenseText)
    pub const LICENSE_TEXT: &str = "ライセンス全文";

    pub fn seconds(value: f64) -> String {
        format!("{value:.1} 秒")
    }

    /// ライブ変換しない文字数・英単語にしない文字数の表示．0 はオフ
    pub fn skip_length(value: f64) -> String {
        if value == 0.0 {
            "オフ".to_string()
        } else {
            format!("{value} 文字以下")
        }
    }

    /// 親指シフト入力の同時打鍵の判定時間の表示(macOS の UIStrings.Choice.milliseconds)
    pub fn milliseconds(value: f64) -> String {
        format!("{value} ミリ秒")
    }

    /// 入力中の候補を表示しない件数の表示．0 はオフ(macOS の UIStrings.More.skipCount)
    pub fn skip_count(value: f64) -> String {
        if value == 0.0 {
            "オフ".to_string()
        } else {
            format!("{value} 件以下")
        }
    }
}

/// UIStrings.Keys(キー設定のページの名前と，検索に使うコマンド・状態・ひな形の名前)
pub mod keys {
    /// 絞り込んで行が無くなったとき
    pub const NO_MATCHES: &str = "一致する行はありません";
    pub const SEARCH_PROMPT: &str = "コマンドやキーで検索";
    pub const SEARCH_BY_KEY: &str = "キーで検索";
    pub const SEARCH_BY_KEY_HELP: &str = "押したキーで絞り込み";
    /// 押したキーで絞り込んでいるあいだのチップ(押すと外す．UIStrings.Keys.clearKeyFilter)
    pub const CLEAR_KEY_FILTER: &str = "絞り込みを解除";
    pub const TAB: &str = "キー設定";
    pub const PRESET_MENU: &str = "プリセットを読み込む";
    pub const CUSTOM_PRESET: &str = "カスタム";
    pub fn current_preset(name: &str) -> String {
        format!("プリセット: {name}")
    }
    pub const STATE: &str = "状態";
    pub const KEY: &str = "キー";
    pub const COMMAND: &str = "コマンド";
    pub const LOAD: &str = "読み込む";
    pub const RESTORE: &str = "既定に戻す";
    pub const DUPLICATE: &str = "複製";
    pub const PRESS: &str = "キーを押してください";
    pub const RECORD: &str = "キーを記録";
    pub const STOP_RECORDING: &str = "記録を停止";
    /// キーの欄の右の，押して記録しにくいキーと修飾キーを選ぶメニュー(UIStrings.Keys.chooseKey)
    pub const CHOOSE_KEY: &str = "キーを選択";

    /// メニューの中の修飾キーの項目．付いていれば外す，付いていなければ付ける
    pub fn modifier_item(name: &str, on: bool) -> String {
        if on {
            format!("{name} を外す")
        } else {
            format!("{name} を付ける")
        }
    }
    pub const LOAD_PRESET_TITLE: &str = "プリセットを読み込みますか？";
    /// キー設定のファイルを書き出すときの既定の名前(UIStrings.Keys.exportFileName)
    pub const EXPORT_FILE_NAME: &str = "keymap.tsv";
    pub const IMPORT_FILE_FAILED: &str =
        "キー設定のファイルを読み込めませんでした。ファイルのサイズか形式が正しくないか、取り込める行がありません";
    pub const IMPORT_FILE_TITLE: &str = "キー設定のファイルを読み込みますか？";
    pub const INSPECTION_TITLE: &str = "読み込んだ表の検査";
    pub const INSPECTION_CLEAN: &str =
        "使われない行、文字を打てなくなる行、確定・取り消しのキーの不足はありません";
    pub const SKIPPED_TITLE: &str = "取り込めない行";
    /// 確かめの文に並べる取り込めない行の数の上限(それより多い分は数だけ知らせる)
    pub const SKIPPED_SHOWN: usize = 8;

    /// UIStrings.Keys.fileSummary．format は core の KeymapFile.Format の値
    pub fn file_summary(name: &str, format: &str, accepted: u32, skipped: usize) -> String {
        let kind = if format == "mozc" {
            "Google 日本語入力の形式"
        } else {
            "Hajime IME の形式"
        };
        format!(
            "{name}（{kind}）: 取り込める行 {accepted} 行、取り込めない行 {skipped} 行。置き換えると現在の表は消えます。"
        )
    }
    pub fn inspection_hidden(count: usize) -> String {
        format!("同じキーの行に負けて使われない行: {count} 行")
    }
    pub fn inspection_blocking(count: usize) -> String {
        format!("文字を打てなくなる行: {count} 行")
    }
    pub fn skipped_more(count: usize) -> String {
        format!("ほか {count} 行")
    }
    /// 取り込めない理由の文(core の KeymapFile.Reason.label)
    pub fn skipped_reason(reason: &str) -> &str {
        match reason {
            "malformedRow" => "形が合わない",
            "unsupportedState" => "対応していない状態",
            "unsupportedKey" => "対応していないキー",
            "unsupportedCommand" => "対応していないコマンド",
            "unavailableCommand" => "その状態では効かないコマンド",
            "overLimit" => "行の数の上限を超えた",
            _ => "読めない",
        }
    }
    pub fn skipped_row(line: u32, text: &str, reason: &str) -> String {
        let reason = skipped_reason(reason);
        if line > 0 {
            format!("{line} 行目: {text}（{reason}）")
        } else {
            format!("{reason}（上限を超えた行）")
        }
    }
    pub const RESTORE_TITLE: &str = "既定の表に戻しますか？";
    pub const RESTORE_MESSAGE: &str = "追加した行と変更した行は削除されます。";
    pub const ALL_STATES: &str = "すべての状態";

    /// UIStrings.Keys.rowCount(出している行の数と，すべての行の数)
    pub fn row_count(shown: usize, total: usize) -> String {
        if shown == total {
            format!("{total} 行")
        } else {
            format!("{shown} / {total} 行")
        }
    }
    pub const PLAIN_CHARACTER: &str = "この状態ではこの文字を入力できなくなります";
    pub const ADD_STANDARD_KEYS: &str = "既定のキーを追加";

    /// 足す前の新しい行と同じ状態・同じキーの行があるとき(UIStrings.Keys.duplicateWarning)
    pub fn duplicate_warning(row: &str) -> String {
        format!("同じキーの行より優先します: {row}")
    }

    pub fn load_preset_message(name: &str) -> String {
        format!("現在のキー設定を「{name}」で置き換えます。")
    }

    pub fn hidden(winners: &str) -> String {
        format!("同じキーの行があるため無効: {winners}")
    }

    pub fn partly_hidden(states: &str, winners: &str) -> String {
        format!("{states}では次の行が優先: {winners}")
    }

    pub fn missing(state: &str, command: &str) -> String {
        format!("{state}に「{command}」のキーがありません")
    }

    /// 状態(KeymapState)の値と名前
    pub const STATES: &[(&str, &str)] = &[
        ("anywhere", "いつでも"),
        ("idle", "未入力"),
        ("composing", "入力中"),
        ("converting", "変換中"),
        ("direct", "英数"),
    ];
    /// ひな形(KeymapPreset)の値と名前
    pub const PRESETS: &[(&str, &str)] = &[
        ("standard", "標準"),
        ("windows", "Windows 風"),
        ("mac", "Mac 風"),
        ("emacs", "Emacs 風"),
        ("vim", "Vim 風"),
        ("atok", "ATOK 風"),
    ];
    /// コマンド(KeymapCommand)の値と名前．並びは core の KeymapCommand と同じ
    pub const COMMANDS: &[(&str, &str)] = &[
        ("japaneseMode", "日本語入力に切り替え"),
        ("directMode", "英数入力に切り替え"),
        ("toggleMode", "日本語と英数の切り替え"),
        ("nextInputStyle", "入力方式の切り替え"),
        ("romajiStyle", "ローマ字入力"),
        ("kanaStyle", "かな入力"),
        ("englishStyle", "英字入力"),
        ("englishAutoStyle", "英字入力(自動)"),
        ("thumbShiftStyle", "親指シフト入力"),
        ("insertSpace", "空白を入力"),
        ("insertAlternateSpace", "逆の幅の空白を入力"),
        ("insertHalfwidthSpace", "半角空白を入力"),
        ("insertFullwidthSpace", "全角空白を入力"),
        ("convert", "変換"),
        ("convertWithoutLearning", "学習を使わずに変換"),
        ("deleteBackward", "左の文字を削除"),
        ("insertBoundary", "現在位置で区切る"),
        ("acceptSuggestion", "「もしかして」に修正・予測を確定"),
        ("revertSuggestion", "別の候補への入れ替えを戻す"),
        ("toHiragana", "全文をひらがなに変換"),
        ("toKatakana", "全文を全角カタカナに変換"),
        ("toHalfwidthKatakana", "全文を半角カタカナに変換"),
        ("toFullwidthAlphanumeric", "全文を全角英数に変換"),
        ("toHalfwidthAlphanumeric", "全文を半角英数に変換"),
        ("switchKanaType", "かなの種類を切り替え"),
        ("segmentToHiragana", "文節をひらがなに変換"),
        ("segmentToKatakana", "文節を全角カタカナに変換"),
        ("segmentToHalfwidthKatakana", "文節を半角カタカナに変換"),
        ("nextCandidate", "次の候補"),
        ("previousCandidate", "前の候補"),
        ("nextCandidatePage", "次の候補ページ"),
        ("previousCandidatePage", "前の候補ページ"),
        ("firstCandidate", "先頭の候補"),
        ("lastCandidate", "末尾の候補"),
        ("nextSegment", "右の文節"),
        ("previousSegment", "左の文節"),
        ("firstSegment", "先頭の文節"),
        ("lastSegment", "末尾の文節"),
        ("nextUncertainSegment", "誤りやすい次の文節"),
        ("previousUncertainSegment", "誤りやすい前の文節"),
        ("jumpToSegment1", "1 番目の文節"),
        ("jumpToSegment2", "2 番目の文節"),
        ("jumpToSegment3", "3 番目の文節"),
        ("jumpToSegment4", "4 番目の文節"),
        ("jumpToSegment5", "5 番目の文節"),
        ("jumpToSegment6", "6 番目の文節"),
        ("jumpToSegment7", "7 番目の文節"),
        ("jumpToSegment8", "8 番目の文節"),
        ("extendSegment", "文節を伸ばす"),
        ("shrinkSegment", "文節を縮める"),
        ("extendSegmentToWord", "文節を単語単位で伸ばす"),
        ("shrinkSegmentToWord", "文節を単語単位で縮める"),
        ("splitSegment", "文節を区切る"),
        ("editSegment", "文節を再入力"),
        ("commit", "確定"),
        ("commitFirstSegment", "先頭の文節だけ確定"),
        ("cancel", "取り消し"),
        ("cancelAndDirectMode", "取り消して英数入力に切り替え"),
        ("backToReading", "全文を読みに戻す"),
        ("resumeEditing", "読みに戻して末尾から編集"),
        ("undoConversionEdit", "直前の変更を取り消し"),
        ("undoPrediction", "予測の確定を取り消し"),
        ("undoCommit", "確定を取り消し"),
        ("forgetCandidate", "候補を学習から削除"),
        ("forgetLastCommit", "最後の学習を取り消し"),
        ("hidePrediction", "予測から除外"),
        ("openSettings", "設定を開く"),
        ("toggleLiveConversion", "ライブ変換の切り替え"),
        ("handwriting", "手書き入力"),
        ("emojiPalette", "絵文字のパレット"),
        ("symbolPalette", "記号のパレット"),
        ("kaomojiPalette", "顔文字のパレット"),
        ("kanjiPalette", "漢字のパレット"),
        ("registerWord", "単語の登録"),
        ("openUserDictionary", "ユーザー辞書を開く"),
        ("openMenu", "入力メニューを開く"),
        ("reconvert", "再変換"),
        ("associate", "連想変換"),
        ("expandCandidates", "候補を表に展開"),
        ("enterBranch", "意味・連想・マクロへ移動"),
    ];
    /// コマンドの説明(UIStrings.Keys.help(for:))．名前で分かるコマンドは並べない
    pub const COMMAND_HELP: &[(&str, &str)] = &[
        ("nextInputStyle", "ローマ字 → かな → 英字 → 英字(自動)"),
        ("englishAutoStyle", "zoom dekaigi → zoom で会議"),
        ("insertSpace", "「スペース幅」の幅の空白を入力します"),
        (
            "insertAlternateSpace",
            "「スペース幅」と逆の幅の空白を入力します",
        ),
        ("convert", "英単語を修正した直後は、修正前に戻します"),
        (
            "convertWithoutLearning",
            "学習を使わずに変換し、学習もしません",
        ),
        ("insertBoundary", "現在の位置で文節を区切ります"),
        (
            "acceptSuggestion",
            "「もしかして」の読みに修正します。別の候補の表示中は入れ替えます",
        ),
        (
            "revertSuggestion",
            "「変換の見直し」の別の候補に入れ替えた文節を、元に戻します",
        ),
        ("switchKanaType", "ひらがな → 全角カタカナ → 半角カタカナ"),
        ("nextCandidate", "入力中は変換を開始します"),
        (
            "previousCandidate",
            "入力中は変換を開始し、文字種を選択します",
        ),
        (
            "nextUncertainSegment",
            "誤変換の多い文節に移動します。入力中は、別の候補がある文節に移動します",
        ),
        (
            "previousUncertainSegment",
            "誤変換の多い文節に移動します。入力中は、別の候補がある文節に移動します",
        ),
        ("jumpToSegment1", "ツリー表示のその位置の文節に移動します"),
        ("jumpToSegment2", "ツリー表示のその位置の文節に移動します"),
        ("jumpToSegment3", "ツリー表示のその位置の文節に移動します"),
        ("jumpToSegment4", "ツリー表示のその位置の文節に移動します"),
        ("jumpToSegment5", "ツリー表示のその位置の文節に移動します"),
        ("jumpToSegment6", "ツリー表示のその位置の文節に移動します"),
        ("jumpToSegment7", "ツリー表示のその位置の文節に移動します"),
        ("jumpToSegment8", "ツリー表示のその位置の文節に移動します"),
        (
            "extendSegmentToWord",
            "文節の末尾を単語の区切りまで移動します",
        ),
        (
            "shrinkSegmentToWord",
            "文節の末尾を単語の区切りまで移動します",
        ),
        ("splitSegment", "区切りの番号を数字キーで選択して分割します"),
        ("editSegment", "選択中の文節の読みを再入力します"),
        ("commitFirstSegment", "先頭の文節のみ確定します"),
        ("cancel", "変換中は読みに戻し、入力中は読みを削除します"),
        ("backToReading", "全文を読みに戻します"),
        ("resumeEditing", "読みに戻り、末尾から入力を継続します"),
        (
            "undoConversionEdit",
            "直前の候補と区切りの変更を取り消します",
        ),
        (
            "undoPrediction",
            "確定した予測を取り消し、補完前の読みに戻します",
        ),
        ("undoCommit", "確定を取り消し、確定前の変換に戻します"),
        ("segmentToHiragana", "選択中の文節のみ変換します"),
        ("segmentToKatakana", "選択中の文節のみ変換します"),
        ("segmentToHalfwidthKatakana", "選択中の文節のみ変換します"),
        ("forgetCandidate", "選択中の候補を学習から削除します"),
        ("forgetLastCommit", "最後に確定した語句の学習を取り消します"),
        (
            "hidePrediction",
            "表示中の予測を「予測に表示しない語句」に追加します",
        ),
        ("handwriting", "「手書き入力」がオンのときに使用可能です"),
        (
            "emojiPalette",
            "「絵文字と記号のパレット」がオンのときに使用可能です",
        ),
        (
            "symbolPalette",
            "「絵文字と記号のパレット」がオンのときに使用可能です",
        ),
        (
            "kaomojiPalette",
            "「絵文字と記号のパレット」がオンのときに使用可能です",
        ),
        (
            "kanjiPalette",
            "「絵文字と記号のパレット」がオンのときに使用可能です",
        ),
        ("reconvert", "確定した文字を再変換します"),
        ("associate", "選択中の文節の類義語と関連語を一覧表示します"),
        ("registerWord", "選択中の文字でユーザー辞書の登録を開きます"),
        ("openMenu", "入力メニューを入力位置に表示します"),
        ("expandCandidates", "候補を表に展開します"),
        (
            "enterBranch",
            "選択中の候補の意味・連想・変換マクロへ移動します",
        ),
    ];
}

/// UIStrings.RuleList
pub mod rule_list {
    pub const UPDATE: &str = "更新";
    pub const ENABLED: &str = "有効";
    pub const RESULT: &str = "結果";
    pub const FULL: &str = "これ以上は追加できません";
    pub const ALREADY_REGISTERED: &str = "すでに登録されています";
    pub const CHANGES_KIND: &str = "登録済みの単語の品詞とコメントを書き換えます";
    pub fn overwrites(key: &str) -> String {
        format!("「{key}」を上書きします")
    }
    pub const NO_MATCHES: &str = "一致する項目はありません";
    pub const EDIT: &str = "編集";
}

/// UIStrings.Terms
pub mod terms {
    pub const ENABLED: &str = "専門用語辞書を使用";
    pub const FIELDS: &str = "分野";

    /// 分野の id と名前(core の TermField と同じ並びと名前．tools/check/check_strings.py が確かめる)
    pub const FIELD_NAMES: &[(&str, &str)] = &[
        ("computing", "情報技術"),
        ("medicine", "医学"),
        ("biology", "生物学"),
        ("chemistry", "化学"),
        ("physics", "物理学"),
        ("mathematics", "数学"),
        ("earth", "地学・天文学"),
        ("engineering", "工学"),
        ("architecture", "建築"),
        ("law", "法律・政治"),
        ("economics", "経済・金融"),
        ("business", "ビジネス"),
        ("linguistics", "言語学"),
        ("philosophy", "哲学・思想"),
        ("religion", "宗教・神話"),
        ("music", "音楽"),
        ("design", "美術・デザイン"),
        ("food", "料理・食品"),
        ("sports", "スポーツ"),
        ("games", "囲碁・将棋・ゲーム"),
        ("military", "軍事"),
        ("agriculture", "農林水産"),
        ("performingArts", "芸能・映像"),
        ("history", "歴史・考古学"),
    ];
}

/// UIStrings.Dictionaries
pub mod dictionaries {
    pub const USER_WORDS: &str = "登録した単語";
    pub const IMPORTED: &str = "インポートした辞書";
    pub const TERMS: &str = "専門用語";
    pub const EMPTY: &str = "インポートした辞書はありません";
    pub const IMPORT_FILE: &str = "辞書をインポート…";
    pub const REIMPORT: &str = "再読み込み…";
    pub const NAME: &str = "名前";
    pub const FIELD: &str = "分野";
    pub const FIELD_PROMPT: &str = "電気・法律など";
    pub const CONDITION: &str = "使う場面";
    pub const ALWAYS: &str = "常に";
    pub const APPS: &str = "指定したアプリ";
    pub const CONTEXT: &str = "文脈に応じて";
    pub const ADD_APP: &str = "アプリを追加…";
    pub const MOVE_UP: &str = "優先度を上げる";
    pub const MOVE_DOWN: &str = "優先度を下げる";
    pub const SHOW_DETAILS: &str = "詳細を表示";
    pub const HIDE_DETAILS: &str = "詳細を隠す";
    pub const IMPORT_FAILED: &str =
        "辞書をインポートできませんでした。ファイルのサイズか形式が正しくありません";
    pub const NOTE: &str = "上の辞書ほど優先";

    pub fn too_many(limit: usize) -> String {
        format!("インポートできる辞書は {limit} 個までです")
    }

    pub fn imported(count: u32) -> String {
        format!("{} 単語をインポートしました", super::thousands(count))
    }

    /// 一覧の内容の列(分野・語の数・使う場面)．UIStrings.Dictionaries.summary と同じ形
    pub fn summary(field: &str, words: u64, condition: &str) -> String {
        let field = if field.is_empty() {
            String::new()
        } else {
            format!("{field}・")
        };
        format!(
            "{field}{} 単語・{condition}",
            super::thousands(u32::try_from(words).unwrap_or(u32::MAX))
        )
    }

    /// 選んだアプリの使う場面(「選んだアプリ 2 個」)
    pub fn apps_condition(count: usize) -> String {
        format!("{APPS} {count} 個")
    }
}

/// UIStrings.LinkedDictionaries(リンクしたファイル．利用者が管理する辞書のファイルを読み取り専用で参照する．R-32)
pub mod linked {
    pub const TITLE: &str = "リンクしたファイル";
    pub const EMPTY: &str = "リンクしたファイルはありません";
    pub const ADD_FILE: &str = "ファイルを追加…";
    pub const RELOAD: &str = "今すぐ読み直す";
    pub const DISABLED: &str = "無効";
    pub const NOT_READ: &str = "まだ読み込んでいません";
    pub const MISSING: &str = "ファイルが見つかりません";
    pub const UNREADABLE: &str = "ファイルを読み込めません";
    pub const TOO_LARGE: &str = "ファイルが大きすぎます";
    pub const TOO_MANY_ENTRIES: &str = "単語が多すぎます";
    pub const INVALID_PATH: &str = "このファイルはリンクできません";
    pub const ALREADY_LINKED: &str = "このファイルはすでにリンクしています";

    /// 一覧の下の説明．確認の間隔は目録の値(DefaultSettings.linkedDictionaryCheckInterval の写し)から作る．
    /// macOS の UIStrings.LinkedDictionaries.note も同じ文に DefaultSettings の値を差し込む
    pub fn note(check_interval: std::time::Duration) -> String {
        format!(
            "ファイルは Hajime IME からは書き換えません。ファイルの更新は{}ごとに確認します。形式はユーザー辞書のインポートと同じです",
            interval(check_interval)
        )
    }

    /// 確認の間隔の言い方．分で割り切れる長さは分，ほかは秒で言う(UIStrings.LinkedDictionaries.interval と同じ決まり)
    pub fn interval(interval: std::time::Duration) -> String {
        let seconds = interval.as_secs();
        if seconds >= 60 && seconds.is_multiple_of(60) {
            format!("約 {} 分", seconds / 60)
        } else {
            format!("約 {seconds} 秒")
        }
    }

    pub fn too_many(limit: usize) -> String {
        format!("リンクできるファイルは {limit} 個までです")
    }

    /// 状態の行に出す文(単語の数・読み飛ばした行の数・最後に読んだ時刻)．UIStrings.LinkedDictionaries.summary と同じ形
    pub fn summary(words: u32, skipped: u32, read_at: &str) -> String {
        let skipped = if skipped > 0 {
            format!("・{} 行をスキップ", super::thousands(skipped))
        } else {
            String::new()
        };
        format!(
            "{} 単語{skipped}・{read_at} に読み込み",
            super::thousands(words)
        )
    }

    /// 読めなかったときに状態の行に出す文(確認した時刻と，使い続けている前回の単語の数)．UIStrings.LinkedDictionaries.summary と同じ形
    pub fn checked(words: u32, checked_at: &str) -> String {
        if words > 0 {
            format!(
                "{checked_at} に確認・前回の {} 単語を使用中",
                super::thousands(words)
            )
        } else {
            format!("{checked_at} に確認")
        }
    }
}

/// UIStrings.ExtraVocabulary(追加の語彙)
pub mod vocabulary {
    pub const TITLE: &str = "追加の語彙";
    pub const NOT_INSTALLED: &str = "追加していません";
    pub const IN_USE: &str = "使用中";
    pub const STARTS_NEXT_TIME: &str = "追加しました。次に Hajime IME が起動したときから使います";
    pub const ENDS_NEXT_TIME: &str = "次に Hajime IME が起動したときに削除します";
    pub const REJECTED: &str =
        "追加した語彙を確認できなかったため、付属の辞書を使っています。追加し直してください";
    pub const INSTALLING: &str = "ファイルを確認しています…";
    pub const ADD: &str = "ファイルから追加…";
    pub const REMOVE: &str = "追加の語彙を削除";
    pub const NOTE: &str = "地名、人名、作品名、会社名などの語を大幅に増やします。増えた語は、変換の候補に表示されます。配布しているファイル(hajime-dictionary-…-large.tar.gz)を選んでください。この操作では通信しません";
    pub const NOT_VOCABULARY: &str = "このファイルは使えません。このバージョンの Hajime IME に対応する追加の語彙のファイルか確認してください";
    pub const UNREADABLE: &str = "ファイルを読み込めません";
    pub const WRITE_FAILED: &str = "追加できませんでした。ディスクの空き容量を確認してください";
}

/// UIStrings.Palette(絵文字と記号のパレット．R-26)
pub mod palette {
    pub const PAGE: &str = "絵文字と記号";
    pub const BEHAVIOR: &str = "パレット";
    pub const LOOK: &str = "パレットの外観";
    pub const ENABLED: &str = "絵文字と記号のパレット";
    pub const CLOSES_AFTER_INSERT: &str = "入力後にパレットを閉じる";
    pub const RECORDS_HISTORY: &str = "使用履歴を記録";
    pub const COLUMNS: &str = "パレットの列数";
    pub const ROWS: &str = "パレットの行数";
    pub const CELL_SIZE: &str = "パレットのマスの大きさ";
    pub const SCALE: &str = "パレットの倍率";
    pub const SHOWS_PREVIEW: &str = "パレットに文字の説明を表示";
    pub const SHOWS_UNICODE_NAME: &str = "説明に Unicode の名前を表示";
    pub const SHOWS_READINGS: &str = "説明に読みを表示";
    pub const SHOWS_SHORTCODES: &str = "説明にショートコードを表示";
    pub const SHOWS_CODE_POINTS: &str = "説明にコードポイントを表示";
    pub const FREQUENT_ROWS: &str = "よく使う文字の行数";
    pub const CLEAR_HISTORY: &str = "使用履歴を消去";
    pub const CLEAR_HISTORY_QUESTION: &str = "使用履歴を消去しますか？";
    pub const EMOJI_KEY: &str = "絵文字のパレットを開くキー";
    pub const SYMBOL_KEY: &str = "記号のパレットを開くキー";
    pub const KAOMOJI_KEY: &str = "顔文字のパレットを開くキー";
    pub const KANJI_KEY: &str = "漢字のパレットを開くキー";
    pub const NO_KEY: &str = "なし";
    pub const CLEAR_HISTORY_NOTE: &str = "ピン留めと肌の色の設定は残ります";
    pub const OPEN_KEYS: &str = "キー設定を開く";

    /// UIStrings.Palette.cellSizeValue(スライダーの名前に今の値を付ける)
    pub fn cell_size_value(size: f64) -> String {
        format!("{CELL_SIZE}: {} pt", size.round() as i64)
    }

    /// UIStrings.Palette.scaleValue(スライダーの名前に今の倍率を % で付ける)
    pub fn scale_value(scale: f64) -> String {
        format!("{SCALE}: {}%", (scale * 100.0).round() as i64)
    }
}

/// UIStrings.Association
pub mod association {
    pub const SECTION: &str = "連想変換";
    pub const ENABLED: &str = "連想変換";
    pub const LIMIT: &str = "連想の候補数";
    pub const HINT: &str = "連想の案内を表示";
    pub const DICTIONARIES: &str = "連想辞書";
    pub const EMPTY: &str = "連想辞書はありません";
    pub const IMPORT_FILE: &str = "連想辞書をインポート…";
    pub const IMPORT_FAILED: &str =
        "連想辞書をインポートできませんでした。ファイルのサイズか形式が正しくありません";
    pub const NOTE: &str = "上の辞書ほど優先";
    /// 読み込めるファイルの例の行(同じ意味の単語を「,」で区切った 1 行)
    pub const FILE_EXAMPLE: &str = "美しい,綺麗,麗しい";

    pub fn too_many(limit: usize) -> String {
        format!("インポートできる連想辞書は {limit} 個までです")
    }

    pub fn imported(count: u32) -> String {
        format!("{} 件をインポートしました", super::thousands(count))
    }

    pub fn summary(groups: u64) -> String {
        format!(
            "{} 件",
            super::thousands(u32::try_from(groups).unwrap_or(u32::MAX))
        )
    }
}

/// UIStrings.Sync
pub mod sync {
    pub const PAGE: &str = "同期";
    pub const ENABLED: &str = "同期";
    pub const FOLDER: &str = "フォルダ";
    pub const NO_FOLDER: &str = "未選択";
    pub const CHOOSE_FOLDER: &str = "フォルダを選択…";
    pub const LAST_SYNCED: &str = "最終同期";
    pub const SYNC_NOW: &str = "今すぐ同期";
    pub const SCOPES: &str = "同期する項目";
    pub const FAILED: &str = "同期できませんでした";
    pub const UNREADABLE: &str = "同期ファイルを読み込めないため、同期を停止しています";
    pub const ITEMS: &str = "項目ごとに選択";

    /// 項目(Settings の CodingKeys の名前)の表示名(UIStrings.Sync.label(forField:))
    pub const FIELD_LABELS: &[(&str, &str)] = &[
        ("inputStyle", "入力方式"),
        ("customRomaji", "ローマ字"),
        ("romajiTable", "ローマ字テーブル"),
        ("romajiTableRows", "カスタムのローマ字テーブル"),
        ("chordLayoutRows", "取り込んだ同時打鍵の配列"),
        ("liveConversion", "ライブ変換"),
        ("englishInputLiveConversion", "英字入力のライブ変換"),
        ("wordLanguage", "英語と日本語"),
        ("yenKey", "¥ キーで入力する文字"),
        ("punctuation", "句読点"),
        ("brackets", "[ ] キーで入力する括弧"),
        ("autoClosingBrackets", "閉じ括弧を自動で入力"),
        ("slash", "/ キーで入力する文字"),
        ("spaceWidth", "スペース幅"),
        ("alphanumericSpacing", "日本語と英数字の間にスペースを入力"),
        ("numberWidth", "数字幅"),
        ("alphabetWidth", "英字幅"),
        ("shiftStartsAlphabet", "Shift で英字入力"),
        ("numberSeparators", "数字のあとはピリオドとカンマ"),
        ("alphanumericHyphen", "英数字のあとはハイフン"),
        ("punctuationCommits", "句読点で確定"),
        ("keypadDirect", "テンキーの数字を半角で確定"),
        ("questionExclamationCommits", "？と！で確定"),
        ("keypadCalculation", "テンキーの Enter で計算"),
        ("cyclesLetterCase", "英数キーで大文字・小文字を切り替え"),
        ("typoCorrection", "タイプミスの修正"),
        ("candidatePresentation", "候補の表示"),
        ("initialFocus", "最初に選択する文節"),
        ("suggestionDisplay", "入力中の候補"),
        ("predictionDisplay", "入力中の予測"),
        ("predictionPrefersHistory", "入力履歴の予測を優先"),
        ("hiddenPredictions", "予測に表示しない語句"),
        (
            "predictionFromCorrection",
            "タイプミス修正後の読みからも予測",
        ),
        ("predictionDelay", "予測までの待ち時間"),
        ("predictionKeepsComposing", "予測の選択後も入力を継続"),
        ("suggestionSkipCount", "入力中の候補を省略する件数"),
        ("listCandidatesPerPage", "一覧の候補数"),
        ("branchCandidatesPerPage", "ツリー表示の候補数"),
        ("candidateGridColumns", "表の列数"),
        ("expandsGridOnPaging", "ページ送りで表に展開"),
        ("contextualSegmentCandidates", "文脈で候補を並べ替え"),
        ("listSegmentAlternatives", "文節違いの候補を表示"),
        ("liveConversionDelay", "変換までの待ち時間"),
        ("liveConversionSkipLength", "ライブ変換しない文字数"),
        ("englishSkipLength", "英単語に変換しない文字数"),
        ("correctionDelay", "見直しまでの待ち時間"),
        ("rereading", "迷いやすい変換に別の候補を表示(試験的)"),
        ("rereadingDelay", "別の候補を表示するまでの待ち時間"),
        (
            "dimsAgreedText",
            "別の候補を出しているあいだ，そろった所を薄くする",
        ),
        ("reviewCorrectionTimeout", "見直しの時間の上限"),
        ("lateCorrectionTimeout", "変換後の修正の時間の上限"),
        ("remembersRejectedCorrections", "自動修正のキャンセルを学習"),
        ("correctionSensitivity", "修正の基準"),
        ("showsSuggestions", "「もしかして」を表示"),
        ("correction", "補正"),
        ("okuriganaStyle", "送り仮名"),
        ("calculation", "計算"),
        ("postalCodeConversion", "郵便番号から住所に変換"),
        ("handwriting", "手書き入力"),
        ("homophoneNotes", "意味と同音語を表示"),
        ("meaningPlacement", "意味の位置"),
        ("meaningSenseLimit", "意味の数"),
        ("showsPartOfSpeech", "品詞を表示"),
        ("showsUsageExamples", "用例を表示"),
        ("showsHomophones", "同音語を表示"),
        ("misuseNotes", "誤用の注釈を表示"),
        ("proofreading", "校正支援"),
        ("misreadings", "読み違いの候補"),
        ("prefersKatakana", "カタカナ語を優先"),
        ("showsReadingWindow", "入力中の読みを表示"),
        ("showsVariantRow", "候補の上に文字種の行を表示"),
        ("showsKeyHints", "キーの案内を表示"),
        ("showsFewerItems", "表示項目を減らす"),
        ("alwaysShowsBranchHints", "ツリー表示のキーの案内を常に表示"),
        ("branchStartsOnTrunk", "変換の直後に文節を選択"),
        ("branchSegmentsPerGroup", "ツリー表示に一度に表示する文節数"),
        ("branchWindowWidth", "ツリー表示のウィンドウ幅"),
        ("convertingArrowStyle", "変換中の → キーの動き"),
        ("branchShrinkDelay", "ツリー表示を縮めるまでの時間"),
        ("numberKeySelection", "数字キーで候補を選択"),
        ("dateConversion", "日付と時刻に変換"),
        ("symbolConversion", "記号に変換"),
        ("emojiConversion", "文節を絵文字に変換"),
        ("emojiWordConversion", "単語を絵文字に変換"),
        ("emojiCandidatePosition", "絵文字の位置"),
        ("emojiCandidateCount", "絵文字の数"),
        ("showsEmojiNames", "絵文字の名前を表示"),
        ("latexConversion", "LaTeX のコマンドに変換"),
        ("valueConversion", "単位・進数・色の値を変換"),
        ("numberFormConversion", "数字を丸数字などに変換"),
        ("numberFormGrouped", "3 桁区切り"),
        ("numberFormCircled", "丸数字"),
        ("numberFormParenthesized", "括弧付きとピリオド付きの数字"),
        ("numberFormKanji", "漢数字"),
        ("numberFormRoman", "ローマ数字"),
        ("learning", "学習"),
        ("contextLearning", "文脈学習"),
        ("zenzaiModel", "Zenzai モデル"),
        ("candidateReranking", "Zenzai で候補を並べ替え"),
        ("jinenModel", "Jinen モデル"),
        ("theme", "テーマ"),
        ("candidateFontSize", "候補の文字サイズ"),
        ("showsModeIndicator", "入力モードの切り替えを表示"),
        ("modeIndicatorDuration", "入力モードの表示時間"),
        ("customThemes", "カスタムテーマ"),
        ("customThemeID", "使用するカスタムテーマ"),
        ("escapeSwitchesToDirect", "Esc で英数に切り替え"),
        ("terminalCommands", "ターミナルでコマンドを英字で入力"),
        ("profileRules", "除外設定"),
        (
            "restrainsLiveConversionInCode",
            "エディタとターミナルでライブ変換を控える",
        ),
        (
            "autoDirectModeInGames",
            "ゲームでは自動で英数入力に切り替え",
        ),
        (
            "returnsToDirectInGames",
            "ゲームでは Enter と Esc で英数入力に戻す",
        ),
        ("association", "連想変換"),
        ("associationLimit", "連想の候補数"),
        ("showsAssociationHint", "連想の案内を表示"),
        ("recordsUsage", "入力の統計を記録"),
        ("keyboardLayout", "キー配列"),
        ("thumbShiftKeys", "親指キー"),
        ("thumbShiftLayout", "親指シフト入力の配列"),
        ("thumbShiftWindow", "同時打鍵の判定時間"),
        ("keymap", "キー設定"),
        ("symbolRules", "記号"),
        ("userDictionary", "ユーザー辞書"),
        ("importedDictionaries", "インポートした辞書"),
        ("associationDictionaries", "連想辞書"),
        ("termDictionary", "専門用語辞書を使用"),
        ("termFields", "専門用語辞書の分野"),
        ("macroSkipsSameReading", "かなの単語は読み付きを省略"),
        ("englishTermCandidates", "英単語辞書を使用"),
        ("englishWordCandidates", "英単語も候補に表示"),
        ("commonEnglishWordPosition", "よく使う英単語の位置"),
        ("otherEnglishWordPosition", "そのほかの英単語の位置"),
        ("otherEnglishWordMinimumLength", "そのほかの英単語の文字数"),
        ("englishTerms", "追加した単語"),
        ("palette", "絵文字と記号のパレット"),
        ("paletteClosesAfterInsert", "入力後にパレットを閉じる"),
        ("checksForUpdates", "更新を自動で確認"),
        ("paletteRecordsHistory", "使用履歴を記録"),
        ("paletteColumns", "パレットの列数"),
        ("paletteRows", "パレットの行数"),
        ("paletteCellSize", "パレットのマスの大きさ"),
        ("paletteScale", "パレットの倍率"),
        ("paletteShowsPreview", "パレットに文字の説明を表示"),
        ("paletteShowsUnicodeName", "説明に Unicode の名前を表示"),
        ("paletteShowsReadings", "説明に読みを表示"),
        ("paletteShowsShortcodes", "説明にショートコードを表示"),
        ("paletteShowsCodePoints", "説明にコードポイントを表示"),
        ("paletteFrequentRows", "よく使う文字の行数"),
    ];

    pub fn field_label(name: &str) -> &str {
        FIELD_LABELS
            .iter()
            .find(|(field, _)| *field == name)
            .map_or(name, |(_, label)| label)
    }
}

/// Windows の画面だけの文言
pub mod windows {
    /// キー設定で CapsLock を割り当てた行の知らせ(R-09)．押したあとに，大文字のロックを戻す
    pub const CAPS_LOCK_NOTE: &str = "押しても大文字のロックは残りません。Shift を押しながらなら、これまでどおりロックをかけられます。日本語キーボードの英数キーは、「英数」で割り当ててください。";
    /// キーを選ぶメニューの中の，ファンクションキーの一覧を開く項目(macOS は入れ子のメニューの見出し「ファンクションキー」)
    pub const FUNCTION_KEYS_ITEM: &str = "ファンクションキー…";
    /// 入力欄のすぐ下の，入れたときの結果の頭に置く印(macOS は arrow.turn.down.right の画像)
    pub const RESULT_MARK: &str = "↪ ";
    /// 書き方のチップを開け閉めするボタンの字(macOS は curlybraces の記号)
    pub const TEMPLATE_BUTTON_LABEL: &str = "{ }";
    /// 置き換えられない部分(書き方の誤り)の頭に置く印(macOS は exclamationmark.triangle.fill の画像)
    pub const PROBLEM_MARK: &str = "⚠ ";
    /// Jinen モデルを「自動」にしたときに，エンジンが決めた結果を添える名前の頭(「自動(small)」．macOS の UIStrings.Settings.label(for:automaticResult:))
    pub const JINEN_AUTOMATIC_WITH: &str = "自動";
    /// パレットで使った文字の記録を消したときの知らせ(macOS は消す前に確かめるウィンドウを出す)
    pub const PALETTE_HISTORY_CLEARED: &str = "使用履歴を消去しました";
    /// 製品の名前(情報のページの見出し．macOS は Bundle の名前を出す)
    pub const APP_NAME: &str = "Hajime IME";
    /// 数を 1 段ずつ変えるボタン(読み上げの名前．macOS の Stepper の矢印)
    pub const DECREASE: &str = "減らす";
    /// テーマの見本の文字(macOS の IndicatorLabels の日本語の表示)
    pub const JAPANESE_MODE: &str = "あ";
    pub const INCREASE: &str = "増やす";
    /// 同梱の連想の辞書の内容の欄(件数は数えていないので出さない)
    pub const ASSOCIATION_BUNDLED: &str = "同梱";
    pub const ON: &str = "オン";
    pub const OFF: &str = "オフ";
    pub const OPEN_SETTINGS_FILE: &str = "設定ファイルを開く";
    /// 項目ごとの同期の表の列(macOS は項目ごとのスイッチ)
    pub const SYNC_FIELD: &str = "項目";
    /// 項目ごとの同期の表のまとまりの列
    pub const SYNC_GROUP: &str = "分類";
    pub const SYNC_SCOPE: &str = "範囲";
    pub const TOGGLE_SYNC_SCOPE: &str = "範囲の切り替え";
    /// 記号の一覧の状態の列(macOS は行ごとのオン・オフと印で出す)
    pub const SYMBOL_STATE: &str = "状態";
    /// リンクしたファイルの行の名前(macOS は 1 行にファイルの名前・フォルダ・状態をまとめて出す)
    pub const LINKED_FILE: &str = "ファイル";
    pub const LINKED_FOLDER: &str = "フォルダ";
    pub const LINKED_ENABLED: &str = "このファイルを使う";
    pub const LINKED_STATUS: &str = "状態";
    /// エンジンがリンクしたファイルを読んでいるあいだ，一覧の下に出す(macOS は同じプロセスで読むので輪を回すだけ)
    pub const LINKED_READING: &str = "ファイルを読み込んでいます…";
    /// 追加の語彙のファイルを入れているあいだに，エンジンがほかのファイルを処理していた・待つ時間のうちに終わらなかったとき
    /// (macOS は同じプロセスで行うので起きない)
    pub const VOCABULARY_BUSY: &str =
        "ほかのファイルを処理しています。しばらくしてからもう一度お試しください";
    pub const VOCABULARY_SLOW: &str =
        "ファイルの確認に時間がかかっています。しばらくしてから、このページを開き直してください";
    /// 追加の語彙のファイルを選ぶウィンドウの種類の名前
    pub const VOCABULARY_FILES: &str = "追加の語彙";
    /// エンジンがほかのリンクしたファイルを読んでいて，頼みを受けられなかったとき
    pub const LINKED_BUSY: &str =
        "ファイルの読み込みに時間がかかっています。しばらくしてからもう一度お試しください";
    /// 動いている変換エンジンが，リンクしたファイルの要求を知らない前のバージョンのとき
    /// (更新のあと，エンジンが前のバージョンのまま動いている)．追加と読み直しのボタンの代わりに出す
    pub const LINKED_NEEDS_ENGINE_UPDATE: &str =
        "この機能を使うには、変換エンジンの更新が必要です。サインインし直してください";
    /// コマンドの行き先のファイルを選ぶウィンドウの種類の名前
    pub const ALL_FILES: &str = "すべてのファイル";
    /// 除外設定のアプリの打つ欄の案内(macOS はアプリを選んで足すだけ．Windows は実行ファイルの名前でも足せる)
    pub const APP_EXECUTABLE_PROMPT: &str = "実行ファイル名";
    /// 選んだ記号の決まりを有効・無効にするボタン(macOS は行ごとのオン・オフ)
    pub const TOGGLE_ENABLED: &str = "有効・無効の切り替え";
    /// ファイルを選ぶウィンドウの種類の名前(macOS は種類を名前で出さない)
    pub const JSON_FILES: &str = "JSON ファイル";
    pub const TEXT_FILES: &str = "テキストファイル";
    pub const CSV_FILES: &str = "CSV ファイル";
    pub const LAYOUT_FILES: &str = "配列の表のファイル";
    pub const APP_FILES: &str = "アプリ";

    /// バージョンの表示(ADR 0008．macOS と同じ「v0.1.0 (Windows)」の形．macOS は UIStrings.More.versionValue)
    pub fn version(version: &str) -> String {
        format!("v{version} (Windows)")
    }
    /// キーの欄の例の値(macOS は押して記録するだけなので無い．Windows は打って書くこともできる)
    pub const KEY_EXAMPLE: &str = "Ctrl+Shift+Space";
    /// 読めないキーの書き方
    pub const INVALID_KEY: &str = "キーの表記が正しくありません";
    /// 除外設定の一覧の並びの意味を示す 1 行(macOS の UIStrings.More.exclusionsOrder)
    pub const EXCLUSIONS_ORDER: &str = "上の行ほど優先";
    /// 変換マクロの一覧の下の説明(macOS の UIStrings.Extras.macroShortcutsDetail に，重なりの印の意味を足したもの)
    pub const MACRO_SHORTCUTS_FOOTER: &str = "ショートカットは，変換中に押すと，選んでいる候補にそのマクロをかけた結果を，その文節に採ります．全文は確定しません．印の付いた行は，キー設定の表の変換中のキーか，上にある別のマクロと同じキーです．表と上のマクロが先に効くので，その行のマクロは動きません";
    /// コマンドを同期しないことを示す 1 行(macOS の UIStrings.Extras.commandsStoredLocally の Mac を PC にしたもの)
    pub const COMMANDS_STORED_LOCALLY: &str = "この PC だけに保存";
    /// 不正な実行ファイルの名前(macOS はアプリを選んで足すので無い)
    pub const INVALID_APP: &str = "実行ファイル名に使えない文字があります";
    /// 見分け方の決まりが無いとき(macOS は空の一覧を出すだけ)
    pub const LANGUAGE_RULES_EMPTY: &str = "判別ルールはありません";
    /// 変換エンジン(hajime-engine-host)に設定を頼めないとき
    pub const ENGINE_UNAVAILABLE: &str = "変換エンジンに接続できません";
    /// 変換エンジンにつながらないときの案内(設定の画面がエンジンを起動し，つながるまでつなぎ直す)
    pub const ENGINE_UNAVAILABLE_DETAIL: &str =
        "変換エンジンを起動しています。接続できない場合は、サインインし直してください";
}

/// Linux の画面だけの文言．Windows と言い方が違うもの(OS の名前，ログインのし直し，入力メソッドの加え方，更新のしかた)だけを置く
pub mod linux {
    /// キー設定で CapsLock を割り当てた行の知らせ(R-09)．Linux は大文字のロックを戻せない
    pub const CAPS_LOCK_NOTE: &str = "大文字のロックと点灯は残ります。日本語入力中の文字には影響しませんが、英数入力中はアプリにそのまま渡るので大文字になります。Shift を押しながらなら、これまでどおりロックをかけられます。";
    /// スクリーンリーダーに読み上げてもらう，部品の種類と状態の言い方(app/linux/uia.rs)
    pub mod spoken {
        pub const SEPARATOR: &str = "、";
        pub const BUTTON: &str = "ボタン";
        pub const CHECK_BOX: &str = "チェックボックス";
        pub const COMBO_BOX: &str = "コンボボックス";
        pub const LIST_ITEM: &str = "項目";
        pub const LIST: &str = "一覧";
        pub const DOCUMENT: &str = "";
        pub const EDIT: &str = "入力欄";
        pub const SLIDER: &str = "スライダー";
        pub const RADIO_BUTTON: &str = "ラジオボタン";
        pub const ON: &str = "オン";
        pub const OFF: &str = "オフ";
        pub const SELECTED: &str = "選択";
        pub const NOT_SELECTED: &str = "未選択";
        pub const EXPANDED: &str = "展開";
        pub const COLLAPSED: &str = "折りたたみ";
        pub const DISABLED: &str = "使用不可";
    }

    /// バージョンの表示(ADR 0008．「v0.1.0 (Linux)」の形)
    pub fn version(version: &str) -> String {
        format!("v{version} (Linux)")
    }
    /// 変換エンジンにつながらないときの案内(設定の画面がエンジンを起動し，つながるまでつなぎ直す)
    pub const ENGINE_UNAVAILABLE_DETAIL: &str =
        "変換エンジンを起動しています。接続できない場合は、ログインし直してください";
    /// 動いている変換エンジンが，リンクしたファイルの要求を知らない前のバージョンのとき
    /// (パッケージを更新したあと，ログインし直すまでは前のバージョンのエンジンが動いている)
    pub const LINKED_NEEDS_ENGINE_UPDATE: &str =
        "この機能を使うには、変換エンジンの更新が必要です。ログインし直してください";
    /// 初期設定の最後のページの案内．入力メソッドの一覧は IBus(GNOME の設定)か Fcitx 5 が持つので，両方の加え方を伝える
    /// (Windows は入力方式に自動で加え，タスクバーから設定を開けることを伝える)
    pub const INPUT_METHOD_NOTE: &str = "Hajime IME を使うには、GNOME では「設定」>「キーボード」の入力ソースに「日本語 (Hajime IME)」を、Fcitx 5 では「Fcitx 5 の設定」の入力メソッドに「Hajime IME」を追加してください。";
    /// 「更新を確認」を押したときの問い．Linux 版はパッケージで更新するので，アプリの中では取り込まず，リリースのページを開く
    pub fn update_by_package(current: &str) -> String {
        format!(
            "現在のバージョン: v{current}\nLinux 版は、パッケージを入れ直して更新します。\n最新のリリースのページを開きますか？"
        )
    }
}

/// OS ごとに言い方が違う文言の出し分け．Linux は linux，ほかは windows・windows_wizard の文言を出す
pub mod platform {
    #[cfg(target_os = "linux")]
    pub use super::linux::{
        version, CAPS_LOCK_NOTE, ENGINE_UNAVAILABLE_DETAIL,
        INPUT_METHOD_NOTE as SETUP_FINISHED_NOTE, LINKED_NEEDS_ENGINE_UPDATE,
    };
    #[cfg(not(target_os = "linux"))]
    pub use super::windows::{
        version, CAPS_LOCK_NOTE, ENGINE_UNAVAILABLE_DETAIL, LINKED_NEEDS_ENGINE_UPDATE,
    };
    #[cfg(not(target_os = "linux"))]
    pub use super::windows_wizard::TASKBAR_NOTE as SETUP_FINISHED_NOTE;
}

/// UIStrings.Onboarding(初期設定．macOS と同じ文言)
pub mod wizard {
    pub const WINDOW_TITLE: &str = "Hajime IME へようこそ";
    pub const RECOMMENDED: &str = "推奨";
    pub const BACK: &str = "戻る";
    pub const NEXT: &str = "次へ";
    pub const SKIP: &str = "あとで設定する";
    pub const FINISH: &str = "はじめる";
    /// 設定の画面の「情報」のページからウィザードを開く
    pub const REDO: &str = "初期設定をやり直す";
    /// 情報のページの，ウィザードを開く行の名前
    pub const REDO_LABEL: &str = "初期設定";

    /// 何ページ目か
    pub fn step(index: usize, total: usize) -> String {
        format!("{index} / {total}")
    }

    /// 推奨の値の名前に添える(メニューの項目)
    pub fn recommended(label: &str) -> String {
        format!("{label} ({RECOMMENDED})")
    }

    pub const MODE_TITLE: &str = "英数とかなの切り替え";
    pub const APP_MODES_TITLE: &str = "アプリごとの入力モード";
    pub const APP_MODES_DETAIL: &str = "除外設定でアプリを追加して選択します。";
    pub const DEMO_TERMINAL: &str = "ターミナル";
    pub const CORRECTION_TITLE: &str = "自動補正";
    pub const CORRECTION_OFF: &str = "修正しない";
    pub const THEME_TITLE: &str = "外観";
    pub const THEME_DETAIL: &str = "色やフォントは、あとから設定で変更可能です。";
    pub const LIVE_TITLE: &str = "ライブ変換";
    pub const LIVE_ON: &str = "ライブ変換を使う";
    pub const LIVE_OFF: &str = "使わない";
    pub const LIVE_DELAY: &str = "変換までの待ち時間";
    pub const PRESENTATION_TITLE: &str = "候補の表示";
    pub const INITIAL_FOCUS: &str = "最初に選択する文節";
    pub const CHARACTERS_TITLE: &str = "入力する文字";
    pub const FEATURES_TITLE: &str = "便利な機能";
    pub const EXTRAS_TITLE: &str = "そのほかの機能";
    pub const UPDATES_TITLE: &str = "更新の確認";
    pub const UPDATES_DETAIL: &str = "新しいバージョンが出たときに知らせます。オンにすると、1 日に 1 回まで、haji.men(https://haji.men/download/latest.json)に最新のバージョンを問い合わせます。送るのは「更新を確認」と同じ要求だけで、入力した文字・読み・設定・利用者を識別できる情報は送りません。オフのあいだは、「更新を確認」を押したとき以外は通信しません。";
    pub const UPDATES_AUTOMATIC: &str = "自動で確認する";
    pub const UPDATES_MANUAL: &str = "自動では確認しない";
    pub const MACROS: &str = "変換マクロ";
    pub const MACROS_DETAIL: &str =
        "連想変換と同じ Shift + Space で、選択中の単語を「」で囲む・ルビを付けるなどして表示します。";
    pub const DYNAMIC_DICTIONARY: &str = "書式の展開";
    pub const DYNAMIC_DICTIONARY_DETAIL: &str =
        "単語に {datetime:YYYY/MM/DD} などを記述すると、入力時の値に置換します。";
    pub const COMMANDS: &str = "コマンド";
    pub const COMMANDS_DETAIL: &str = "読みでアプリや Web ページを起動します。候補から選択した場合のみ実行します。設定の「コマンド」で登録します。";
    pub const COMMANDS_EXAMPLE: &str = "Claude を開く";
    pub const ASSOCIATION: &str = "連想変換";
    pub const ASSOCIATION_DETAIL: &str = "Shift + Space で、類義語と関連語を表示します。";
    pub const CALCULATION: &str = "計算";
    pub const CALCULATION_DETAIL: &str = "「1+2*3=」と入力すると、計算結果を候補に表示します。";
    pub const POSTAL_CODE: &str = "郵便番号";
    pub const POSTAL_CODE_DETAIL: &str = "郵便番号を住所に変換します。";
    pub const DATE: &str = "日付と時刻";
    pub const DATE_DETAIL: &str = "「きょう」「いま」「なう」を日付と時刻に変換します。";
}

/// 入力先の情報(Windows だけ．macOS には無い)
pub mod windows_targets {
    pub const LABEL: &str = "入力先の情報";
    pub const SHOW: &str = "表示";
    pub const COPY_HINT: &str = "最近使用したアプリの、入力欄の種類です。ゲームなどの不具合を報告するときに、Ctrl+C でコピーして添付してください。入力した文字は含まれません。";
    pub const EMPTY: &str = "まだ記録がありません。入力できないアプリやゲームに一度切り替えてから、もう一度開いてください。";
    pub const UNKNOWN: &str = "不明";
    pub const HAS_CONTEXT: &str = "入力欄あり";
    pub const NO_CONTEXT: &str = "入力欄なし";
    pub const KEYBOARD_DISABLED: &str = "キーボード無効";
    pub const EMPTY_CONTEXT: &str = "空の入力欄";
    pub const EXCLUSIVE_FULL_SCREEN: &str = "排他のフルスクリーン";
}

/// 初期設定の，macOS では関数(UIStrings.Onboarding の detail(for:) など)が返す文言と，Windows だけの文言
/// (Mac の英数キー・かなキーの代わりの無変換キー・変換キーと半角/全角キー，アプリの名前，読み込み・保存の案内)
pub mod windows_wizard {
    /// 英数とかなの切り替え(macOS の ModeSwitchStyle．分けるのが推奨)
    pub const MODE_SEPARATE: &str = "無変換キーと変換キーで分ける";
    pub const MODE_SINGLE: &str = "半角/全角キーで切り替え";

    /// 補正の強さの説明(macOS の UIStrings.Onboarding.detail(for: CorrectionSensitivity))
    pub const CORRECTION_CAUTIOUS_DETAIL: &str =
        "確実な場合のみ修正し、確度が低い場合は「もしかして」を表示します。";
    pub const CORRECTION_STANDARD_DETAIL: &str = "よくあるタイプミスを修正します。";
    pub const CORRECTION_AGGRESSIVE_DETAIL: &str = "タイプミスの可能性があれば修正します。";

    /// 候補の出し方の説明(macOS の UIStrings.Onboarding.detail(for: CandidatePresentation))
    pub const PRESENTATION_AUTOMATIC_DETAIL: &str = "文節ごとの候補をツリー表示します。";
    pub const PRESENTATION_SEGMENT_LIST_DETAIL: &str = "選択中の文節の候補を一覧表示します。";
    pub const PRESENTATION_LIST_DETAIL: &str = "文全体の候補を一覧表示します。";

    /// 実演でアプリを切り替えるときに出す名前(macOS は「メモ」)
    pub const DEMO_NOTES: &str = "メモ帳";
    /// 英数で打つ実演の文字(macOS は「Mac で」)
    pub const DEMO_DIRECT_TEXT: &str = "PC で";
    /// 実演で押すキーの名前(キーキャップに出す．macOS は「かな」「英数」)
    pub const DEMO_KEY_HENKAN: &str = "変換";
    pub const DEMO_KEY_MUHENKAN: &str = "無変換";
    pub const DEMO_KEY_HANKAKU: &str = "半角/全角";
    /// 補正とコマンドの実演の案内(core の Note と同じ文言)
    pub const NOTE_SUGGESTION: &str = "もしかして";
    pub const NOTE_CORRECTION: &str = "修正";
    pub const NOTE_FIX: &str = "修正";
    pub const NOTE_REVERT: &str = "元に戻す";
    pub const NOTE_RUN: &str = "実行";
    pub const KEY_TAB: &str = "Tab";
    pub const KEY_ESCAPE: &str = "Esc";
    pub const KEY_ENTER: &str = "Enter";
    /// コマンドの候補の頭の印(core の DefaultSettings.commandCandidateMark)
    pub const COMMAND_MARK: &str = "▶ ";
    /// 変換マクロの見出しの種類(core の DefaultSettings.macroGroupLabel)
    pub const MACRO_LABEL: &str = "整形";

    /// 最後のページの案内(macOS はメニューバーから設定を開く．Windows はタスクバーのアイコンから)
    pub const TASKBAR_NOTE: &str =
        "設定は、タスクバーの入力モードのアイコンを右クリックしても開けます。";
    /// 実演の舞台の読み上げの名前
    pub const DEMO: &str = "実演";
    pub const LOADING: &str = "設定を読み込んでいます…";
    pub const SAVE_FAILED: &str =
        "設定を保存できませんでした。変換エンジンが起動しているか確認してください。";
}

/// 上限の数を差し込む誤りの文言．数は目録(protocol/settings-catalog.json．DefaultSettings の写し)から入れる．
/// macOS の UIStrings も同じ文に DefaultSettings の値を差し込む
/// 更新の確認(R-19)．Windows だけ(macOS は同梱の更新のアプリが自分の文言を持つ)
/// 更新の自動の確認の知らせ(入力の邪魔にならない OS の通知)
pub mod auto_update {
    pub const TITLE: &str = "Hajime IME の新しいバージョンがあります";
    /// 通知を出すアプリの名前(Linux の通知の送り元)
    pub const APP_NAME: &str = "Hajime IME";
    /// 通知に付ける，選ぶ操作の名前(Linux の通知。Windows の通知は本文を選ぶ)
    pub const ACTION: &str = "更新を確認";

    pub fn body(version: &str) -> String {
        format!("v{version} が出ています．選ぶと「更新を確認」を開きます．")
    }
}

pub mod update {
    pub const TITLE: &str = "更新を確認";
    pub const CHECKING: &str = "更新を確認中…";

    pub fn downloading(percent: Option<u8>) -> String {
        match percent {
            Some(percent) => format!("ダウンロード中… {percent}%"),
            None => "ダウンロード中…".to_string(),
        }
    }

    pub fn up_to_date(version: &str) -> String {
        format!("Hajime IME v{version} は最新のバージョンです。")
    }

    /// 新しいバージョンがあるときの問い．変更点があれば後ろに付ける
    pub fn available(latest: &str, current: &str, notes: &str) -> String {
        let question = format!(
            "Hajime IME v{latest} が利用可能です。現在のバージョン: v{current}\n更新しますか？\n\nインストールには管理者権限と再起動が必要です。"
        );
        if notes.is_empty() {
            question
        } else {
            format!("{question}\n\n変更点\n{notes}")
        }
    }

    pub const CHECK_FAILED: &str = "更新を確認できませんでした。";

    /// 新しいバージョンはあるが，配布物を確かめられない(SHA-256 が公開されていないなど)
    pub fn unverifiable(latest: &str) -> String {
        format!("Hajime IME v{latest} が利用可能です。自動更新はできません。")
    }
    pub const DOWNLOAD_FAILED: &str = "ダウンロードできませんでした。";
    pub const VERIFY_FAILED: &str = "ダウンロードしたファイルを検証できませんでした。";
    pub const INSTALL_FAILED: &str = "インストーラーを起動できませんでした。";
    pub const OPEN_DOWNLOAD_PAGE: &str = "ダウンロードページを開きますか？";
}

pub mod limited {
    use crate::catalog::Limits;

    pub fn invalid_entry(limits: &Limits) -> String {
        format!(
            "読みはひらがなで {} 文字まで、単語は {} 文字までにしてください",
            limits.user_dictionary_reading_length, limits.user_dictionary_word_length
        )
    }

    pub fn invalid_romaji(limits: &Limits) -> String {
        format!(
            "入力は英小文字・「-」・「'」で {} 文字まで、出力は {} 文字までにしてください",
            limits.romaji_keys_length, limits.romaji_kana_length
        )
    }

    /// UIStrings.Settings.invalidRomajiRow(「次の入力」のある行とカスタムのテーブルの行)
    pub fn invalid_romaji_row(limits: &Limits) -> String {
        format!(
            "入力と次の入力は空白と英大文字を除く文字で、入力は {} 文字、次の入力は {} 文字、出力は {} 文字までにしてください。出力と次の入力の両方を空にはできません",
            limits.romaji_input_length, limits.romaji_next_length, limits.romaji_output_length
        )
    }

    pub fn invalid_word(limits: &Limits) -> String {
        format!(
            "単語は {} 文字までの英字にしてください",
            limits.word_language_word_length
        )
    }

    pub fn invalid_rule(limits: &Limits) -> String {
        format!(
            "入力した英字は {}〜{} 文字の英字、置き換える語句は {} 文字までにしてください",
            limits.correction_rule_typed_minimum,
            limits.correction_rule_typed_maximum,
            limits.correction_rule_word_length
        )
    }

    pub fn invalid_exception(limits: &Limits) -> String {
        format!(
            "修正しない語句は {} 文字までにしてください",
            limits.exception_length
        )
    }

    pub fn invalid_symbol_key(limits: &Limits) -> String {
        format!(
            "キーは一覧にある記号 1 文字、記号は {} 文字までにしてください",
            limits.symbol_output_length
        )
    }

    pub fn invalid_symbol(limits: &Limits) -> String {
        format!(
            "連続入力は英字と数字以外の {}〜{} 文字にしてください",
            limits.symbol_sequence_minimum, limits.symbol_input_length
        )
    }

    pub fn invalid_hidden_prediction(limits: &Limits) -> String {
        format!(
            "予測に表示しない語句は {} 文字までにしてください",
            limits.hidden_prediction_length
        )
    }

    pub fn invalid_english_term(limits: &Limits) -> String {
        format!(
            "単語は {}〜{} 文字の英字にしてください",
            limits.english_term_minimum, limits.english_term_maximum
        )
    }

    pub fn invalid_reading_symbol(limits: &Limits) -> String {
        format!(
            "読みは {} 文字まで、記号は {} 文字までにしてください",
            limits.symbol_input_length, limits.symbol_output_length
        )
    }
}

/// 知らせる文言．上限の数を入れるもの(Limited)は，出すときに目録の値で作る
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Text {
    Fixed(&'static str),
    Limited(LimitedText),
}

/// 上限の数を入れる誤りの文言の種類(limited の関数に当たる)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LimitedText {
    Entry,
    Romaji,
    RomajiRow,
    Word,
    Rule,
    Exception,
    SymbolKey,
    Symbol,
    ReadingSymbol,
    EnglishTerm,
    HiddenPrediction,
}

impl Text {
    pub fn resolve(self, limits: &crate::catalog::Limits) -> std::borrow::Cow<'static, str> {
        let make = match self {
            Text::Fixed(text) => return text.into(),
            Text::Limited(LimitedText::Entry) => limited::invalid_entry,
            Text::Limited(LimitedText::Romaji) => limited::invalid_romaji,
            Text::Limited(LimitedText::RomajiRow) => limited::invalid_romaji_row,
            Text::Limited(LimitedText::Word) => limited::invalid_word,
            Text::Limited(LimitedText::Rule) => limited::invalid_rule,
            Text::Limited(LimitedText::Exception) => limited::invalid_exception,
            Text::Limited(LimitedText::SymbolKey) => limited::invalid_symbol_key,
            Text::Limited(LimitedText::Symbol) => limited::invalid_symbol,
            Text::Limited(LimitedText::ReadingSymbol) => limited::invalid_reading_symbol,
            Text::Limited(LimitedText::EnglishTerm) => limited::invalid_english_term,
            Text::Limited(LimitedText::HiddenPrediction) => limited::invalid_hidden_prediction,
        };
        make(limits).into()
    }
}

#[cfg(test)]
mod limits {
    use super::limited;
    use crate::catalog::Catalog;

    /// 誤りの文言に，目録の上限の数がそのまま入るか(数を書き写さない)
    #[test]
    fn 誤りの文言に目録の上限の数を入れる() {
        let limits = Catalog::load().unwrap().limits;
        assert_eq!(
            limited::invalid_romaji(&limits),
            format!(
                "入力は英小文字・「-」・「'」で {} 文字まで、出力は {} 文字までにしてください",
                limits.romaji_keys_length, limits.romaji_kana_length
            )
        );
        assert!(limited::invalid_romaji_row(&limits).contains(&format!(
            "入力は {} 文字、次の入力は {} 文字、出力は {} 文字まで",
            limits.romaji_input_length, limits.romaji_next_length, limits.romaji_output_length
        )));
        assert!(limited::invalid_rule(&limits).starts_with(&format!(
            "入力した英字は {}〜{} 文字",
            limits.correction_rule_typed_minimum, limits.correction_rule_typed_maximum
        )));
        assert!(limited::invalid_entry(&limits).contains(&format!(
            "{} 文字まで、単語は {} 文字まで",
            limits.user_dictionary_reading_length, limits.user_dictionary_word_length
        )));
    }
}

#[cfg(test)]
mod linked_note {
    use super::linked;
    use crate::catalog::Catalog;
    use std::time::Duration;

    /// 確認の間隔を文言に書き写さず，目録の値(DefaultSettings.linkedDictionaryCheckInterval の写し)から作る
    #[test]
    fn リンクしたファイルの説明に目録の確認の間隔を入れる() {
        let interval = Catalog::load()
            .unwrap()
            .timing
            .linked_dictionary_check_interval();
        assert!(!interval.is_zero());
        assert_eq!(
            linked::note(interval),
            format!(
                "ファイルは Hajime IME からは書き換えません。ファイルの更新は{}ごとに確認します。形式はユーザー辞書のインポートと同じです",
                linked::interval(interval)
            )
        );
    }

    #[test]
    fn 確認の間隔は分で割り切れれば分_ほかは秒で言う() {
        assert_eq!(linked::interval(Duration::from_secs(60)), "約 1 分");
        assert_eq!(linked::interval(Duration::from_secs(300)), "約 5 分");
        assert_eq!(linked::interval(Duration::from_secs(30)), "約 30 秒");
        assert_eq!(linked::interval(Duration::from_secs(90)), "約 90 秒");
        assert_eq!(linked::interval(Duration::from_secs(0)), "約 0 秒");
    }
}

#[cfg(test)]
mod examples {
    use super::extras;

    /// 初期設定の説明に書く見本は，項目名の横の見本(core の DefaultSettings と同じ値．make check で比べる)と同じ
    /// (macOS の UIStrings.Extras は見本の値を差し込む)
    #[test]
    fn 試験的な機能の説明の見本は項目名の横の見本と同じ() {
        let (reading, candidate) = extras::LOOSE_READINGS_EXAMPLE;
        assert_eq!(
            extras::LOOSE_READINGS_NOTE,
            format!("「{reading}」から「{candidate}」のように、読みを誤って覚えている単語を候補に表示します。")
        );
        let (reading, candidate) = extras::PHONETIC_SPELLING_EXAMPLE;
        assert_eq!(
            extras::PHONETIC_SPELLING_NOTE,
            format!("「{reading}」から「{candidate}」のように、発音どおりに綴った英単語の正しい綴りを候補に表示します。")
        );
    }
}

#[cfg(test)]
mod numbers {
    use super::thousands;

    #[test]
    fn 数を_3_桁ずつ区切る() {
        assert_eq!(thousands(0), "0");
        assert_eq!(thousands(999), "999");
        assert_eq!(thousands(1_000), "1,000");
        assert_eq!(thousands(1_234_567), "1,234,567");
    }

    #[test]
    fn 取り込む前の表の行は_行の番号と値を読点でつなぐ() {
        assert_eq!(
            super::import_preview::row(4, &["かぶしきがいしゃ", "株式会社", "名詞"]),
            "4 行目、かぶしきがいしゃ、株式会社、名詞"
        );
        assert_eq!(super::import_preview::row(1_200, &[]), "1,200 行目");
    }
}
