#![forbid(unsafe_code)]

//! エンジン(hajime-engine-host)への頼みを，設定の読み書きのインターフェース(SettingsStore)と操作(学習の消去・統計)にする．
//! パイプでの受け渡しは Engine の実装(app)が受け持ち，ここは要求と応答の形だけを扱う

use crate::files::FileTask;
use crate::options;
use crate::pages::DictionaryList;
use crate::store::{Fields, SettingsStore, StoreError};
use crate::usage::Usage;
use ipc::{
    ContrastIssue, DictionaryAddResult, DictionaryEntry, ErrorCode, FileFailure, ImportKind,
    ImportPreview, KeymapReport, LearnedEntry, LinkedDictionaryEditFailure, LinkedDictionaryInfo,
    PreviewWord, RequestBody, ResponseBody, SymbolItem, SymbolKind, SymbolSaveResult, SyncStatus,
    TargetEntry,
};

/// 追加の語彙の要求の結果
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VocabularyOutcome {
    State(ipc::ExtraVocabularyState),
    /// 入れられなかった・消せなかった
    Failed(FileFailure),
    /// 動いているエンジンが，追加の語彙の要求を知らない前のバージョン
    Unsupported,
}

/// 学習した内容を 1 回の要求で消す数
const LEARNED_CHUNK: usize = 100;

/// リンクしたファイルの要求の結果
#[derive(Debug, Clone, PartialEq)]
pub enum LinkedOutcome {
    /// 一覧と状態，リンクできる数の上限
    List {
        dictionaries: Vec<LinkedDictionaryInfo>,
        limit: usize,
    },
    /// 一覧を変えられなかった(同じファイルをリンク済み，上限に達している，など)
    Failed(LinkedDictionaryEditFailure),
    /// エンジンがリンクしたファイルを読んでいる途中で，頼みを受けられなかった
    /// (ほかの頼みを処理している，または読み終える前にエンジンが待つのをやめた)．エンジンは動いている
    Busy,
    /// 動いているエンジンが，リンクしたファイルの要求を知らない前のバージョン
    Unsupported,
}

/// 応答が返らなかった理由
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NoReply {
    /// 待つ時間のうちに応答が無かった
    TimedOut,
    /// 応答の前に接続が切れた，またはつながらなかった
    Closed,
}

/// 要求を 1 つ送って応答を待つインターフェース．応答が無い(つながらない・時間切れ)ときは None
pub trait Engine {
    fn request(&self, body: RequestBody) -> Option<ResponseBody>;

    /// あとのバージョンで足した要求を送る．その要求を知らない前のバージョンのエンジンは，要求を読めずに
    /// 応答を返さないまま接続を閉じる(core の EngineRequestLoop)．つながらないのと見分けられるよう，
    /// 応答が無いときは理由を返す．既定は理由を見分けず，時間切れとして返す
    fn request_added(&self, body: RequestBody) -> Result<ResponseBody, NoReply> {
        self.request(body).ok_or(NoReply::TimedOut)
    }

    /// ファイルの読み書きを頼む．読み終えるまで時間がかかるので，ふつうの要求より長く待つ
    fn request_file(&self, body: RequestBody) -> Option<ResponseBody> {
        self.request(body)
    }

    /// ファイルの読み書きを頼み，応答を done に渡す．応答は別のスレッドで待ってよい(待つあいだ画面を止めない．
    /// macOS の辞書の取り込みと同じ)．既定はその場で待つ
    fn request_file_later(&self, body: RequestBody, done: Done) {
        done(self.request_file(body));
    }
}

/// 別のスレッドで待った応答を受け取るもの
pub type Done = Box<dyn FnOnce(Option<ResponseBody>) + Send>;

/// 単語の登録で受け取った語と読み(入力先で選んでいた文字か入力中の語なので，Debug では中身を出さない)．分からなければ空
#[derive(Clone, Default, PartialEq, Eq)]
pub struct WordRegistration {
    pub word: String,
    pub reading: String,
}

impl std::fmt::Debug for WordRegistration {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("WordRegistration")
            .field("wordLength", &self.word.chars().count())
            .field("readingLength", &self.reading.chars().count())
            .finish()
    }
}

/// ファイルの読み書きの結果
#[derive(Debug, Clone, PartialEq)]
pub enum FileOutcome {
    Done,
    /// 読んだキー設定のファイル(表はまだ置き換えない．中身を確かめてから置き換える)
    KeymapFile(ipc::KeymapFile),
    /// 読み込んで足した件数と，形が合わずに飛ばした件数(数えない読み込みでは 0)．
    /// note は，飛ばした行の理由と数の文(配列の表のファイルの読み込みだけ)
    Imported {
        added: u32,
        skipped: u32,
        note: Option<String>,
    },
    Failed(FileFailure),
}

/// 取り込む前に読めなかった理由(ファイルの理由か，エンジンとのやり取り)
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ImportFailure {
    File(FileFailure),
    Store(StoreError),
}

pub struct EngineStore<E: Engine> {
    engine: E,
}

impl<E: Engine> EngineStore<E> {
    pub fn new(engine: E) -> Self {
        Self { engine }
    }

    fn send(&self, body: RequestBody) -> Result<ResponseBody, StoreError> {
        match self.engine.request(body) {
            None => Err(StoreError::Unavailable),
            Some(ResponseBody::Error {
                code: ErrorCode::TooLarge,
            }) => Err(StoreError::TooLarge),
            Some(ResponseBody::Error { .. }) => Err(StoreError::Rejected),
            Some(response) => Ok(response),
        }
    }

    fn done(&self, body: RequestBody) -> Result<(), StoreError> {
        match self.send(body)? {
            ResponseBody::Done => Ok(()),
            _ => Err(StoreError::Malformed),
        }
    }

    /// ファイルを読み込む・書き出す(path は利用者がウィンドウで選んだ場所)
    pub fn run_file(&self, task: FileTask, path: String) -> Result<FileOutcome, StoreError> {
        match self.engine.request_file(task.request(path)) {
            None => Err(StoreError::Unavailable),
            Some(ResponseBody::Done) => Ok(FileOutcome::Done),
            Some(ResponseBody::Imported {
                added,
                skipped,
                note,
            }) => Ok(FileOutcome::Imported {
                added,
                skipped,
                note,
            }),
            Some(ResponseBody::KeymapFile { file }) => Ok(FileOutcome::KeymapFile(file)),
            Some(ResponseBody::FileFailed { reason }) => Ok(FileOutcome::Failed(reason)),
            Some(ResponseBody::Error {
                code: ErrorCode::TooLarge,
            }) => Err(StoreError::TooLarge),
            Some(ResponseBody::Error { .. }) => Err(StoreError::Rejected),
            Some(_) => Err(StoreError::Malformed),
        }
    }

    /// 2 つの AI モデルの状態(変換に使うモデル・合議の相手．core の SettingsFields.modelStatusesName)．
    /// 答えを読めないとき・この項目を知らない前の版のエンジンのときは None
    pub fn model_statuses(&self) -> Option<(String, String)> {
        const NAME: &str = "languageModelStatuses";
        let response = self
            .send(RequestBody::ReadSettingsFields {
                names: vec![NAME.to_string()],
                defaults: false,
            })
            .ok()?;
        let ResponseBody::SettingsFields { values } = response else {
            return None;
        };
        let fields = parse(&values).ok()?;
        let status = |name: &str| Some(fields.get(NAME)?.get(name)?.as_str()?.to_string());
        Some((status("main")?, status("second")?))
    }

    /// 起動したときにエンジンが読めず，脇に置いた設定のファイルの名前(core の SettingsFields.setAsideFileName)．
    /// エンジンは設定の画面に一度だけ答える．無いとき・答えを読めないとき・この項目を知らない前の版のエンジンのときは None
    pub fn set_aside_file(&self) -> Option<String> {
        const NAME: &str = "setAsideSettingsFile";
        let response = self
            .send(RequestBody::ReadSettingsFields {
                names: vec![NAME.to_string()],
                defaults: false,
            })
            .ok()?;
        let ResponseBody::SettingsFields { values } = response else {
            return None;
        };
        parse(&values)
            .ok()?
            .get(NAME)?
            .as_str()
            .filter(|name| !name.is_empty())
            .map(str::to_string)
    }

    pub fn reset_learning(&self) -> Result<(), StoreError> {
        self.done(RequestBody::ResetLearning)
    }

    pub fn reset_usage(&self) -> Result<(), StoreError> {
        self.done(RequestBody::ResetUsage)
    }

    /// パレットで使った文字の記録を消す(ピン留めと肌の色は残す)
    pub fn reset_palette_history(&self) -> Result<(), StoreError> {
        self.done(RequestBody::ResetPaletteHistory)
    }

    /// 英字で打った文の語ごとに，英語のまま入るか日本語になるかを試す
    pub fn preview_language(
        &self,
        text: &str,
        preceding: &str,
    ) -> Result<Vec<PreviewWord>, StoreError> {
        match self.send(RequestBody::PreviewLanguage {
            text: text.to_string(),
            preceding_text: (!preceding.is_empty()).then(|| preceding.to_string()),
        })? {
            ResponseBody::LanguagePreview { words } => Ok(words),
            _ => Err(StoreError::Malformed),
        }
    }

    /// 試す語と読みに変換マクロを当てた結果．draft があれば(変換マクロの欄に書いている途中の形)その形だけを当てる
    pub fn preview_macros(
        &self,
        text: &str,
        reading: &str,
        draft: &str,
    ) -> Result<Vec<String>, StoreError> {
        match self.send(RequestBody::PreviewMacros {
            text: text.to_string(),
            reading: reading.to_string(),
            pattern: (!draft.trim().is_empty()).then(|| draft.to_string()),
        })? {
            ResponseBody::MacroPreview { results } => Ok(results),
            _ => Err(StoreError::Malformed),
        }
    }

    /// 登録した単語をすべて読む．1 回に返す数はエンジンが決めるので，返らなかった分を続けて頼む
    pub fn read_user_dictionary(&self) -> Result<Vec<DictionaryEntry>, StoreError> {
        let mut entries = Vec::new();
        loop {
            let offset = u32::try_from(entries.len()).map_err(|_| StoreError::TooLarge)?;
            match self.send(RequestBody::ReadUserDictionary {
                offset,
                limit: u32::MAX,
            })? {
                ResponseBody::UserDictionary {
                    entries: page,
                    total,
                } => {
                    let done = page.is_empty();
                    entries.extend(page);
                    if done || entries.len() >= total as usize {
                        return Ok(entries);
                    }
                }
                _ => return Err(StoreError::Malformed),
            }
        }
    }

    /// 学習した内容の一覧をすべて読む(エンジンが分けて返す)
    pub fn read_learned(&self) -> Result<Vec<LearnedEntry>, StoreError> {
        let mut entries = Vec::new();
        loop {
            let offset = u32::try_from(entries.len()).map_err(|_| StoreError::TooLarge)?;
            match self.send(RequestBody::ReadLearned {
                offset,
                limit: u32::MAX,
            })? {
                ResponseBody::Learned {
                    entries: page,
                    total,
                } => {
                    let done = page.is_empty();
                    entries.extend(page);
                    if done || entries.len() >= total as usize {
                        return Ok(entries);
                    }
                }
                _ => return Err(StoreError::Malformed),
            }
        }
    }

    /// 選んだ内容の学習を消す．1 つの要求が大きくなりすぎないよう，分けて頼む
    pub fn remove_learned(&self, entries: Vec<LearnedEntry>) -> Result<(), StoreError> {
        for chunk in entries.chunks(LEARNED_CHUNK) {
            self.done(RequestBody::RemoveLearned {
                entries: chunk.to_vec(),
            })?;
        }
        Ok(())
    }

    pub fn add_user_dictionary_entry(
        &self,
        entry: DictionaryEntry,
    ) -> Result<DictionaryAddResult, StoreError> {
        match self.send(RequestBody::AddUserDictionaryEntry { entry })? {
            ResponseBody::DictionaryAdded { result } => Ok(result),
            _ => Err(StoreError::Malformed),
        }
    }

    pub fn remove_user_dictionary_entry(&self, entry: DictionaryEntry) -> Result<(), StoreError> {
        self.done(RequestBody::RemoveUserDictionaryEntry { entry })
    }

    /// 単語の登録(入力メニューかキー)でエンジンが持っている語と読みを受け取る．エンジンは一度渡すと消す．
    /// 持っていない・語も読みも空なら None
    pub fn take_word_registration(&self) -> Result<Option<WordRegistration>, StoreError> {
        match self.send(RequestBody::TakeWordRegistration)? {
            ResponseBody::WordRegistration { word, reading } => {
                let registration = WordRegistration {
                    word: word.unwrap_or_default(),
                    reading: reading.unwrap_or_default(),
                };
                Ok((registration != WordRegistration::default()).then_some(registration))
            }
            _ => Err(StoreError::Malformed),
        }
    }

    /// 辞書のファイルを取り込む(replacing を渡すとその辞書を取り込み直す)．取り込んだ件数か失敗の理由を返す
    pub fn import_dictionary(
        &self,
        list: DictionaryList,
        path: String,
        replacing: Option<String>,
    ) -> Result<FileOutcome, StoreError> {
        let response = self
            .engine
            .request_file(import_request(list, path, replacing));
        import_outcome(response)
    }

    /// 辞書のファイルを取り込み，結果を done に渡す．大きな辞書は読むのに時間がかかるので，応答は別のスレッドで待つ
    pub fn import_dictionary_later(
        &self,
        list: DictionaryList,
        path: String,
        replacing: Option<String>,
        done: Box<dyn FnOnce(Result<FileOutcome, StoreError>) + Send>,
    ) {
        self.engine.request_file_later(
            import_request(list, path, replacing),
            Box::new(move |response| done(import_outcome(response))),
        );
    }

    /// 取り込む前に，ファイルの中身の読み方(列と行ごとに取り込めるか)を求め，done に渡す(何も登録しない)．
    /// 大きな辞書は読むのに時間がかかるので，応答は別のスレッドで待つ
    pub fn preview_import_later(
        &self,
        kind: ImportKind,
        path: String,
        done: Box<dyn FnOnce(Result<ImportPreview, ImportFailure>) + Send>,
    ) {
        self.engine.request_file_later(
            RequestBody::PreviewImport { kind, path },
            Box::new(move |response| {
                done(match response {
                    Some(ResponseBody::ImportPreview { preview }) => Ok(preview),
                    Some(ResponseBody::FileFailed { reason }) => Err(ImportFailure::File(reason)),
                    None => Err(ImportFailure::Store(StoreError::Unavailable)),
                    Some(ResponseBody::Error {
                        code: ErrorCode::TooLarge,
                    }) => Err(ImportFailure::Store(StoreError::TooLarge)),
                    Some(_) => Err(ImportFailure::Store(StoreError::Malformed)),
                })
            }),
        );
    }

    /// 辞書を一覧と索引から消す
    pub fn remove_dictionary(
        &self,
        list: DictionaryList,
        id: String,
    ) -> Result<FileOutcome, StoreError> {
        let body = match list {
            DictionaryList::Imported => RequestBody::RemoveDictionary { id },
            DictionaryList::Association => RequestBody::RemoveAssociationDictionary { id },
        };
        match self.engine.request_file(body) {
            None => Err(StoreError::Unavailable),
            Some(ResponseBody::Done) => Ok(FileOutcome::Done),
            Some(ResponseBody::FileFailed { reason }) => Ok(FileOutcome::Failed(reason)),
            Some(ResponseBody::Error { .. }) => Err(StoreError::Rejected),
            Some(_) => Err(StoreError::Malformed),
        }
    }

    /// カスタムテーマ(設定のファイルと同じ形)の読みにくい組み合わせ
    pub fn check_custom_theme(
        &self,
        theme: &serde_json::Value,
    ) -> Result<Vec<ContrastIssue>, StoreError> {
        let theme = serde_json::to_string(theme).map_err(|_| StoreError::Malformed)?;
        match self.send(RequestBody::CheckCustomTheme { theme })? {
            ResponseBody::ThemeReport { issues } => Ok(issues),
            _ => Err(StoreError::Malformed),
        }
    }

    /// 同期の状態を読む
    pub fn read_sync(&self) -> Result<SyncStatus, StoreError> {
        self.sync(RequestBody::ReadSync)
    }

    /// 同期の設定を変える・今すぐ同期する(setSync…・syncNow)．変えたあとの状態を返す
    pub fn sync(&self, body: RequestBody) -> Result<SyncStatus, StoreError> {
        match self.send(body)? {
            ResponseBody::SyncStatus { status } => Ok(status),
            _ => Err(StoreError::Malformed),
        }
    }

    /// 直近に入力先になったアプリの種類を読む(新しい順)．この要求を知らない前のバージョンのエンジンでは Unavailable
    pub fn targets(&self) -> Result<Vec<TargetEntry>, StoreError> {
        match self.send(RequestBody::ReadTargets)? {
            ResponseBody::Targets { targets } => Ok(targets),
            _ => Err(StoreError::Malformed),
        }
    }

    /// リンクしたファイルの一覧と状態を読む．
    /// この要求を知らない前のバージョンのエンジンは，応答を返さずに接続を閉じる．そのあとも前からある要求に答えるなら，
    /// エンジンは動いているので，つながらない扱いにせず Unsupported を返す(手元側は次の要求でつなぎ直す)
    pub fn read_linked_dictionaries(&self) -> Result<LinkedOutcome, StoreError> {
        match self
            .engine
            .request_added(RequestBody::ReadLinkedDictionaries)
        {
            Ok(response) => linked_outcome(Some(response)),
            Err(NoReply::Closed) if self.engine.request(RequestBody::ReadSync).is_some() => {
                Ok(LinkedOutcome::Unsupported)
            }
            Err(_) => Err(StoreError::Unavailable),
        }
    }

    /// 追加の語彙の状態を読む．要求を知らない前のバージョンのエンジンの見分け方は read_linked_dictionaries と同じ
    pub fn read_extra_vocabulary(&self) -> Result<VocabularyOutcome, StoreError> {
        match self.engine.request_added(RequestBody::ReadExtraVocabulary) {
            Ok(response) => vocabulary_outcome(Some(response)),
            Err(NoReply::Closed) if self.engine.request(RequestBody::ReadSync).is_some() => {
                Ok(VocabularyOutcome::Unsupported)
            }
            Err(_) => Err(StoreError::Unavailable),
        }
    }

    /// 追加の語彙を消す(エンジンは次に起動したときに消す)
    pub fn remove_extra_vocabulary(&self) -> Result<VocabularyOutcome, StoreError> {
        vocabulary_outcome(self.engine.request(RequestBody::RemoveExtraVocabulary))
    }

    /// 追加の語彙のファイルを入れる．エンジンが確認して展開し終えるまで，応答を別のスレッドで待つ
    pub fn install_extra_vocabulary_later(
        &self,
        path: String,
        done: Box<dyn FnOnce(Result<VocabularyOutcome, StoreError>) + Send>,
    ) {
        self.engine.request_file_later(
            RequestBody::InstallExtraVocabulary { path },
            Box::new(move |response| done(vocabulary_outcome(response))),
        );
    }

    /// リンクしたファイルを足す・外す・オンとオフを切り替える・読み直す．変えたあとの一覧か，変えられなかった理由を返す．
    /// エンジンがファイルを読んでから答える要求(crate::linked::reads_file)は，ファイルの読み書きと同じ時間だけ待つ
    /// (つながらないネットワークドライブなどでは，エンジンが読むのをやめるまで応答が返らない)
    pub fn linked(&self, body: RequestBody) -> Result<LinkedOutcome, StoreError> {
        let response = if crate::linked::reads_file(&body) {
            self.engine.request_file(body)
        } else {
            self.engine.request(body)
        };
        linked_outcome(response)
    }

    /// エンジンがファイルを読んでから答える要求(追加・オンとオフの切り替え・読み直し)を頼み，結果を done に渡す．
    /// 応答は別のスレッドで待つ(待つあいだ画面を止めない)
    pub fn linked_later(
        &self,
        body: RequestBody,
        done: Box<dyn FnOnce(Result<LinkedOutcome, StoreError>) + Send>,
    ) {
        self.engine.request_file_later(
            body,
            Box::new(move |response| done(linked_outcome(response))),
        );
    }

    /// 記号の一覧(既定の決まりに利用者の決まりを重ねたもの)
    pub fn read_symbol_items(&self, kind: SymbolKind) -> Result<Vec<SymbolItem>, StoreError> {
        match self.send(RequestBody::ReadSymbolItems { kind })? {
            ResponseBody::SymbolItems { items } => Ok(items),
            _ => Err(StoreError::Malformed),
        }
    }

    /// 記号の決まりを重ねる(既定の決まりを変える・足す・有効にする・無効にする)
    pub fn save_symbol_rule(
        &self,
        kind: SymbolKind,
        input: String,
        output: String,
        is_enabled: bool,
        replacing: Option<String>,
    ) -> Result<SymbolSaveResult, StoreError> {
        match self.send(RequestBody::SaveSymbolRule {
            kind,
            input,
            output,
            is_enabled,
            replacing,
        })? {
            ResponseBody::SymbolSaved { result } => Ok(result),
            _ => Err(StoreError::Malformed),
        }
    }

    /// 重ねた記号の決まりを外す(既定の決まりは既定に戻り，足した決まりは消える)
    pub fn remove_symbol_rules(
        &self,
        kind: SymbolKind,
        inputs: Vec<String>,
    ) -> Result<(), StoreError> {
        self.done(RequestBody::RemoveSymbolRules { kind, inputs })
    }

    /// キー設定のひな形を，keymap の項目として読む
    pub fn read_keymap_preset(&self, preset: &str) -> Result<Fields, StoreError> {
        match self.send(RequestBody::ReadKeymapPreset {
            preset: preset.to_string(),
        })? {
            ResponseBody::SettingsFields { values } => parse(&values),
            _ => Err(StoreError::Malformed),
        }
    }

    /// keymap の項目の表の問題を調べる
    pub fn check_keymap(&self, values: &Fields) -> Result<KeymapReport, StoreError> {
        let values = serde_json::to_string(values).map_err(|_| StoreError::Malformed)?;
        match self.send(RequestBody::CheckKeymap { values })? {
            ResponseBody::KeymapReport { report } => Ok(report),
            _ => Err(StoreError::Malformed),
        }
    }

    pub fn read_usage(&self) -> Result<Usage, StoreError> {
        match self.send(RequestBody::ReadUsage)? {
            ResponseBody::Usage {
                values,
                first_candidate_rate,
            } => Ok(Usage {
                counts: parse(&values)?,
                first_candidate_rate,
            }),
            _ => Err(StoreError::Malformed),
        }
    }
}

impl<E: Engine> SettingsStore for EngineStore<E> {
    fn read(&self, names: &[String], defaults: bool) -> Result<Fields, StoreError> {
        match self.send(RequestBody::ReadSettingsFields {
            names: names.to_vec(),
            defaults,
        })? {
            ResponseBody::SettingsFields { values } => parse(&values),
            _ => Err(StoreError::Malformed),
        }
    }

    fn write(&self, values: &Fields) -> Result<Fields, StoreError> {
        let values = serde_json::to_string(values).map_err(|_| StoreError::Malformed)?;
        match self.send(RequestBody::WriteSettingsFields { values })? {
            ResponseBody::SettingsFields { values } => parse(&values),
            _ => Err(StoreError::Malformed),
        }
    }
}

/// 試した結果を 1 行の文にする(「make → make(英語)」を全角の空白で区切る)
pub fn preview_text(words: &[PreviewWord]) -> PreviewShown {
    // macOS の resultChip と同じく，タグは入る文字と，その下に英語か日本語かを小さく出す
    let mut shown = PreviewShown::default();
    for word in words {
        let language = options::WORD_LANGUAGES
            .iter()
            .find(|(value, _)| *value == word.language)
            .map_or(word.language.as_str(), |(_, label)| label);
        shown.chips.push(word.shown.clone());
        shown.typed.push(word.typed.clone());
        shown
            .labels
            .push(Some((language.to_string(), word.language == JAPANESE)));
    }
    shown
}

/// 日本語の値(PreviewWord.language)．日本語のタグはアクセントの色で出す(macOS の .tint)
const JAPANESE: &str = "japanese";

/// 試した結果の出し方．chips はタグにして折り返して並べる語(macOS の WrappingStack)，line はタグにしない 1 行．
/// labels はタグの 2 行目(英語か日本語かと，日本語か)．chips と同じ並びで，無ければ 1 行のタグ．
/// typed はタグごとの打った語(英語と日本語の試す欄．タグを押して一覧に足す)．押せないタグでは空
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PreviewShown {
    pub chips: Vec<String>,
    pub line: String,
    pub labels: Vec<Option<(String, bool)>>,
    pub typed: Vec<String>,
}

/// 辞書を取り込む要求
fn import_request(list: DictionaryList, path: String, replacing: Option<String>) -> RequestBody {
    match list {
        DictionaryList::Imported => RequestBody::ImportDictionary { path, replacing },
        DictionaryList::Association => RequestBody::ImportAssociationDictionary { path, replacing },
    }
}

/// 辞書を取り込んだ応答を，取り込んだ件数か失敗の理由にする
fn import_outcome(response: Option<ResponseBody>) -> Result<FileOutcome, StoreError> {
    match response {
        None => Err(StoreError::Unavailable),
        Some(ResponseBody::DictionaryImported { dictionary }) => Ok(FileOutcome::Imported {
            added: dictionary.word_count,
            skipped: 0,
            note: None,
        }),
        Some(ResponseBody::AssociationImported { dictionary }) => Ok(FileOutcome::Imported {
            added: dictionary.group_count,
            skipped: 0,
            note: None,
        }),
        Some(ResponseBody::FileFailed { reason }) => Ok(FileOutcome::Failed(reason)),
        Some(ResponseBody::Error { .. }) => Err(StoreError::Rejected),
        Some(_) => Err(StoreError::Malformed),
    }
}

/// リンクしたファイルの要求への応答を，一覧か，変えられなかった理由にする
fn vocabulary_outcome(response: Option<ResponseBody>) -> Result<VocabularyOutcome, StoreError> {
    match response {
        None => Err(StoreError::Unavailable),
        Some(ResponseBody::ExtraVocabulary { info }) => Ok(VocabularyOutcome::State(info.state)),
        Some(ResponseBody::FileFailed { reason }) => Ok(VocabularyOutcome::Failed(reason)),
        Some(ResponseBody::Error { .. }) => Err(StoreError::Rejected),
        Some(_) => Err(StoreError::Malformed),
    }
}

fn linked_outcome(response: Option<ResponseBody>) -> Result<LinkedOutcome, StoreError> {
    match response {
        None => Err(StoreError::Unavailable),
        Some(ResponseBody::LinkedDictionaries {
            dictionaries,
            limit,
        }) => Ok(LinkedOutcome::List {
            dictionaries,
            limit: usize::try_from(limit).unwrap_or(usize::MAX),
        }),
        Some(ResponseBody::LinkedDictionaryFailed { reason }) => Ok(LinkedOutcome::Failed(reason)),
        // ほかのリンクしたファイルの頼みを処理しているあいだと，読み終える前にエンジンが待つのをやめたとき(protocol/README.md)
        Some(ResponseBody::FileFailed {
            reason: FileFailure::Busy,
        }) => Ok(LinkedOutcome::Busy),
        Some(ResponseBody::Error {
            code: ErrorCode::TooLarge,
        }) => Err(StoreError::TooLarge),
        Some(ResponseBody::Error { .. }) => Err(StoreError::Rejected),
        Some(_) => Err(StoreError::Malformed),
    }
}

fn parse(values: &str) -> Result<Fields, StoreError> {
    serde_json::from_str(values).map_err(|_| StoreError::Malformed)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    /// 決めた応答を返し，受けた要求を覚える
    struct Scripted {
        response: Option<ResponseBody>,
        requests: RefCell<Vec<RequestBody>>,
    }

    impl Engine for &Scripted {
        fn request(&self, body: RequestBody) -> Option<ResponseBody> {
            self.requests.borrow_mut().push(body);
            self.response.clone()
        }
    }

    fn scripted(response: Option<ResponseBody>) -> Scripted {
        Scripted {
            response,
            requests: RefCell::new(Vec::new()),
        }
    }

    #[test]
    fn 項目を名前で読む() {
        let engine = scripted(Some(ResponseBody::SettingsFields {
            values: r#"{"liveConversion":true}"#.to_string(),
        }));
        let store = EngineStore::new(&engine);
        let fields = store.read(&["liveConversion".to_string()], true).unwrap();
        assert_eq!(fields["liveConversion"], serde_json::json!(true));
        assert_eq!(
            engine.requests.borrow()[0],
            RequestBody::ReadSettingsFields {
                names: vec!["liveConversion".to_string()],
                defaults: true
            }
        );
    }

    #[test]
    fn 大きすぎる応答は分けて読み直せるように知らせる() {
        let engine = scripted(Some(ResponseBody::Error {
            code: ErrorCode::TooLarge,
        }));
        let store = EngineStore::new(&engine);
        assert_eq!(store.read(&[], false), Err(StoreError::TooLarge));
    }

    #[test]
    fn 応答が無ければつながらない() {
        let engine = scripted(None);
        assert_eq!(
            EngineStore::new(&engine).reset_learning(),
            Err(StoreError::Unavailable)
        );
    }

    #[test]
    fn ファイルの読み込みの結果を件数か失敗の理由にする() {
        let task = FileTask::ImportRuleList(ipc::RuleList::Romaji);
        let engine = scripted(Some(ResponseBody::Imported {
            added: 3,
            skipped: 1,
            note: None,
        }));
        let store = EngineStore::new(&engine);
        assert_eq!(
            store.run_file(task, "C:\\r.tsv".into()),
            Ok(FileOutcome::Imported {
                added: 3,
                skipped: 1,
                note: None,
            })
        );
        assert_eq!(
            engine.requests.borrow()[0],
            task.request("C:\\r.tsv".into())
        );
        let engine = scripted(Some(ResponseBody::FileFailed {
            reason: FileFailure::TooLarge,
        }));
        assert_eq!(
            EngineStore::new(&engine).run_file(task, String::new()),
            Ok(FileOutcome::Failed(FileFailure::TooLarge))
        );
        let engine = scripted(None);
        assert_eq!(
            EngineStore::new(&engine).run_file(FileTask::ExportSettings, String::new()),
            Err(StoreError::Unavailable)
        );
    }

    #[test]
    fn 記号の決まりを書き換える要求と結果() {
        let engine = scripted(Some(ResponseBody::SymbolSaved {
            result: SymbolSaveResult::Full,
        }));
        let store = EngineStore::new(&engine);
        assert_eq!(
            store.save_symbol_rule(SymbolKind::Sequence, "->".into(), "⇒".into(), false, None),
            Ok(SymbolSaveResult::Full)
        );
        assert_eq!(
            engine.requests.borrow()[0],
            RequestBody::SaveSymbolRule {
                kind: SymbolKind::Sequence,
                input: "->".into(),
                output: "⇒".into(),
                is_enabled: false,
                replacing: None
            }
        );
        let engine = scripted(Some(ResponseBody::Done));
        assert_eq!(
            EngineStore::new(&engine).read_symbol_items(SymbolKind::Reading),
            Err(StoreError::Malformed)
        );
    }

    #[test]
    fn 辞書の取り込みと削除は一覧ごとの要求にする() {
        let engine = scripted(Some(ResponseBody::AssociationImported {
            dictionary: ipc::AssociationDictionaryInfo {
                id: "a".into(),
                name: "類語".into(),
                group_count: 7,
            },
        }));
        let store = EngineStore::new(&engine);
        assert_eq!(
            store.import_dictionary(DictionaryList::Association, "C:\\a.txt".into(), None),
            Ok(FileOutcome::Imported {
                added: 7,
                skipped: 0,
                note: None,
            })
        );
        assert_eq!(
            engine.requests.borrow()[0],
            RequestBody::ImportAssociationDictionary {
                path: "C:\\a.txt".into(),
                replacing: None
            }
        );
        // 別のスレッドで待つ取り込みも，同じ要求と結果にする
        let later = std::sync::Arc::new(std::sync::Mutex::new(None));
        let slot = std::sync::Arc::clone(&later);
        store.import_dictionary_later(
            DictionaryList::Imported,
            "C:\\b.txt".into(),
            Some("b".into()),
            Box::new(move |outcome| *slot.lock().unwrap() = Some(outcome)),
        );
        assert_eq!(
            engine.requests.borrow()[1],
            RequestBody::ImportDictionary {
                path: "C:\\b.txt".into(),
                replacing: Some("b".into())
            }
        );
        assert_eq!(
            *later.lock().unwrap(),
            Some(Ok(FileOutcome::Imported {
                added: 7,
                skipped: 0,
                note: None,
            }))
        );
        let engine = scripted(None);
        assert_eq!(
            EngineStore::new(&engine).import_dictionary(
                DictionaryList::Imported,
                "C:\\c.txt".into(),
                None
            ),
            Err(StoreError::Unavailable)
        );
        let engine = scripted(Some(ResponseBody::Done));
        assert_eq!(
            EngineStore::new(&engine).remove_dictionary(DictionaryList::Imported, "x".into()),
            Ok(FileOutcome::Done)
        );
        assert_eq!(
            engine.requests.borrow()[0],
            RequestBody::RemoveDictionary { id: "x".into() }
        );
    }

    fn linked_list() -> ResponseBody {
        ResponseBody::LinkedDictionaries {
            dictionaries: vec![LinkedDictionaryInfo {
                id: "a".into(),
                path: "C:\\words\\terms.tsv".into(),
                is_enabled: true,
                entry_count: 3,
                skipped_line_count: 0,
                last_read_at: None,
                failure: None,
            }],
            limit: 4,
        }
    }

    /// ふつうの要求とファイルの要求のどちらで頼まれたかを覚える
    struct Timed {
        response: Option<ResponseBody>,
        short: RefCell<Vec<RequestBody>>,
        long: RefCell<Vec<RequestBody>>,
    }

    impl Engine for &Timed {
        fn request(&self, body: RequestBody) -> Option<ResponseBody> {
            self.short.borrow_mut().push(body);
            self.response.clone()
        }

        fn request_file(&self, body: RequestBody) -> Option<ResponseBody> {
            self.long.borrow_mut().push(body);
            self.response.clone()
        }
    }

    fn timed(response: Option<ResponseBody>) -> Timed {
        Timed {
            response,
            short: RefCell::new(Vec::new()),
            long: RefCell::new(Vec::new()),
        }
    }

    #[test]
    fn リンクしたファイルを読む要求はファイルの待ち時間で待つ() {
        let engine = timed(Some(linked_list()));
        let store = EngineStore::new(&engine);
        let slow = [
            RequestBody::AddLinkedDictionary {
                path: "C:\\words\\terms.tsv".into(),
            },
            RequestBody::SetLinkedDictionaryEnabled {
                id: "a".into(),
                enabled: true,
            },
            RequestBody::SetLinkedDictionaryEnabled {
                id: "a".into(),
                enabled: false,
            },
            RequestBody::ReloadLinkedDictionaries,
        ];
        for body in slow.clone() {
            assert!(matches!(
                store.linked(body),
                Ok(LinkedOutcome::List { limit: 4, .. })
            ));
        }
        assert_eq!(*engine.long.borrow(), slow);
        assert!(engine.short.borrow().is_empty());
        // 一覧を読む・リンクを外す要求は，エンジンがすぐに答えるので，ふつうの待ち時間で待つ
        assert!(store.read_linked_dictionaries().is_ok());
        assert!(store
            .linked(RequestBody::RemoveLinkedDictionary { id: "a".into() })
            .is_ok());
        assert_eq!(
            *engine.short.borrow(),
            vec![
                RequestBody::ReadLinkedDictionaries,
                RequestBody::RemoveLinkedDictionary { id: "a".into() }
            ]
        );
        assert_eq!(engine.long.borrow().len(), slow.len());
        // 別のスレッドで待つ頼みも，ファイルの待ち時間で待つ
        let later = std::sync::Arc::new(std::sync::Mutex::new(None));
        let slot = std::sync::Arc::clone(&later);
        store.linked_later(
            RequestBody::ReloadLinkedDictionaries,
            Box::new(move |outcome| *slot.lock().unwrap() = Some(outcome)),
        );
        assert_eq!(engine.long.borrow().len(), slow.len() + 1);
        assert!(matches!(
            *later.lock().unwrap(),
            Some(Ok(LinkedOutcome::List { limit: 4, .. }))
        ));
    }

    #[test]
    fn リンクしたファイルの応答を一覧か理由にする() {
        let outcome = |response: Option<ResponseBody>| {
            let engine = timed(response);
            EngineStore::new(&engine).linked(RequestBody::ReloadLinkedDictionaries)
        };
        assert_eq!(
            outcome(Some(ResponseBody::LinkedDictionaryFailed {
                reason: LinkedDictionaryEditFailure::TooMany
            })),
            Ok(LinkedOutcome::Failed(LinkedDictionaryEditFailure::TooMany))
        );
        // エンジンがほかのファイルを読んでいる，または読み終える前に待つのをやめた．つながらない扱いにしない
        assert_eq!(
            outcome(Some(ResponseBody::FileFailed {
                reason: FileFailure::Busy
            })),
            Ok(LinkedOutcome::Busy)
        );
        // 応答が無い(待ち時間のうちに読み終えなかった・つながらない)
        assert_eq!(outcome(None), Err(StoreError::Unavailable));
        assert_eq!(
            outcome(Some(ResponseBody::Error {
                code: ErrorCode::TooLarge
            })),
            Err(StoreError::TooLarge)
        );
        assert_eq!(
            outcome(Some(ResponseBody::Error {
                code: ErrorCode::Malformed
            })),
            Err(StoreError::Rejected)
        );
        assert_eq!(
            outcome(Some(ResponseBody::Done)),
            Err(StoreError::Malformed)
        );
        assert_eq!(
            outcome(Some(ResponseBody::FileFailed {
                reason: FileFailure::Unreadable
            })),
            Err(StoreError::Malformed)
        );
    }

    /// リンクしたファイルの要求を知らない前のバージョンのエンジン．その要求には応答を返さずに接続を閉じ，
    /// 前からある要求には答える．alive が偽なら，どの要求にも答えない(動いていない)
    struct Older {
        alive: bool,
        requests: RefCell<Vec<RequestBody>>,
    }

    impl Engine for &Older {
        fn request(&self, body: RequestBody) -> Option<ResponseBody> {
            self.requests.borrow_mut().push(body.clone());
            match body {
                RequestBody::ReadLinkedDictionaries => None,
                _ if self.alive => Some(ResponseBody::Done),
                _ => None,
            }
        }

        fn request_added(&self, body: RequestBody) -> Result<ResponseBody, NoReply> {
            self.request(body).ok_or(NoReply::Closed)
        }
    }

    #[test]
    fn 要求を知らない前のバージョンのエンジンは_つながらない扱いにしない() {
        let older = Older {
            alive: true,
            requests: RefCell::new(Vec::new()),
        };
        assert_eq!(
            EngineStore::new(&older).read_linked_dictionaries(),
            Ok(LinkedOutcome::Unsupported)
        );
        // 接続が切れたあと，前からある要求でエンジンが動いているかを確かめる
        assert_eq!(
            *older.requests.borrow(),
            vec![RequestBody::ReadLinkedDictionaries, RequestBody::ReadSync]
        );
        // エンジンが動いていなければ，つながらない
        let stopped = Older {
            alive: false,
            requests: RefCell::new(Vec::new()),
        };
        assert_eq!(
            EngineStore::new(&stopped).read_linked_dictionaries(),
            Err(StoreError::Unavailable)
        );
        // 待ち時間が切れただけ(エンジンが忙しい)のときは，前のバージョンとみなさず，確かめにも行かない
        let busy = scripted(None);
        assert_eq!(
            EngineStore::new(&busy).read_linked_dictionaries(),
            Err(StoreError::Unavailable)
        );
        assert_eq!(
            *busy.requests.borrow(),
            vec![RequestBody::ReadLinkedDictionaries]
        );
        // 一覧が返れば，そのまま出す
        let engine = scripted(Some(linked_list()));
        assert!(matches!(
            EngineStore::new(&engine).read_linked_dictionaries(),
            Ok(LinkedOutcome::List { limit: 4, .. })
        ));
    }

    #[test]
    fn 統計を読む() {
        let engine = scripted(Some(ResponseBody::Usage {
            values: r#"{"commits":4}"#.to_string(),
            first_candidate_rate: Some(0.5),
        }));
        let usage = EngineStore::new(&engine).read_usage().unwrap();
        assert_eq!(usage.text(crate::pages::Stat::Commits), "4");
        assert_eq!(usage.first_candidate_rate, Some(0.5));
    }

    #[test]
    fn 試した結果をタグにする() {
        let words = vec![
            PreviewWord {
                typed: "make".into(),
                shown: "make".into(),
                language: "english".into(),
            },
            PreviewWord {
                typed: "sushi".into(),
                shown: "すし".into(),
                language: "japanese".into(),
            },
        ];
        // タグは入る文字と，2 行目の英語か日本語か(日本語はアクセントの色)
        let shown = preview_text(&words);
        assert_eq!(shown.chips, vec!["make", "すし"]);
        assert_eq!(
            shown.labels,
            vec![
                Some(("英語".to_string(), false)),
                Some(("日本語".to_string(), true))
            ]
        );
    }

    #[test]
    fn 前の文字列が空なら送らない() {
        let engine = scripted(Some(ResponseBody::LanguagePreview { words: Vec::new() }));
        EngineStore::new(&engine)
            .preview_language("make", "")
            .unwrap();
        assert_eq!(
            engine.requests.borrow()[0],
            RequestBody::PreviewLanguage {
                text: "make".into(),
                preceding_text: None
            }
        );
    }

    #[test]
    fn 変換マクロを試す_書いている途中の形だけを送る() {
        let engine = scripted(Some(ResponseBody::MacroPreview {
            results: vec!["【東京】".into()],
        }));
        let store = EngineStore::new(&engine);
        assert_eq!(
            store.preview_macros("東京", "とうきょう", " ").unwrap(),
            vec!["【東京】".to_string()]
        );
        assert_eq!(
            engine.requests.borrow()[0],
            RequestBody::PreviewMacros {
                text: "東京".into(),
                reading: "とうきょう".into(),
                pattern: None
            }
        );
    }

    /// 登録した単語を total 個持ち，頼まれた範囲を返す
    struct Dictionary {
        total: usize,
    }

    impl Engine for Dictionary {
        fn request(&self, body: RequestBody) -> Option<ResponseBody> {
            let RequestBody::ReadUserDictionary { offset, limit } = body else {
                return None;
            };
            let start = (offset as usize).min(self.total);
            let end = (start + limit as usize).min(self.total);
            Some(ResponseBody::UserDictionary {
                entries: (start..end)
                    .map(|index| DictionaryEntry {
                        reading: format!("よみ{index}"),
                        word: format!("語{index}"),
                        word_class: None,
                        comment: None,
                    })
                    .collect(),
                total: self.total as u32,
            })
        }
    }

    #[test]
    fn 登録した単語を分けてすべて読む() {
        let store = EngineStore::new(Dictionary { total: 1203 });
        let entries = store.read_user_dictionary().unwrap();
        assert_eq!(entries.len(), 1203);
        assert_eq!(entries[1202].word, "語1202");
        assert!(EngineStore::new(Dictionary { total: 0 })
            .read_user_dictionary()
            .unwrap()
            .is_empty());
    }

    #[test]
    fn 単語の登録の語と読みを受け取る() {
        let engine = scripted(Some(ResponseBody::WordRegistration {
            word: Some("山田".into()),
            reading: Some("やまだ".into()),
        }));
        let store = EngineStore::new(&engine);
        assert_eq!(
            store.take_word_registration(),
            Ok(Some(WordRegistration {
                word: "山田".into(),
                reading: "やまだ".into()
            }))
        );
        assert_eq!(
            engine.requests.borrow()[0],
            RequestBody::TakeWordRegistration
        );
        // 読みが分からなければ語だけを入れる
        let engine = scripted(Some(ResponseBody::WordRegistration {
            word: Some("Hajime".into()),
            reading: None,
        }));
        assert_eq!(
            EngineStore::new(&engine).take_word_registration(),
            Ok(Some(WordRegistration {
                word: "Hajime".into(),
                reading: String::new()
            }))
        );
        // 持っていない・空なら入れない
        for (word, reading) in [(None, None), (Some(String::new()), Some(String::new()))] {
            let engine = scripted(Some(ResponseBody::WordRegistration { word, reading }));
            assert_eq!(EngineStore::new(&engine).take_word_registration(), Ok(None));
        }
        // 設定の画面のほかからの要求として断られたとき・古いエンジン
        let engine = scripted(Some(ResponseBody::Error {
            code: ErrorCode::Malformed,
        }));
        assert_eq!(
            EngineStore::new(&engine).take_word_registration(),
            Err(StoreError::Rejected)
        );
    }

    #[test]
    fn 単語の登録の語と読みは_debug_に出さない() {
        let registration = WordRegistration {
            word: "山田".into(),
            reading: "やまだ".into(),
        };
        let shown = format!("{registration:?}");
        assert!(!shown.contains("山田"));
        assert!(!shown.contains("やまだ"));
    }

    #[test]
    fn 違う応答は読めない() {
        let engine = scripted(Some(ResponseBody::Done));
        assert_eq!(
            EngineStore::new(&engine).read_usage(),
            Err(StoreError::Malformed)
        );
    }
}
