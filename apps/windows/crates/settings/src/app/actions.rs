#![forbid(unsafe_code)]

//! 部品の操作(page::Event)を，設定の読み書きとエンジンへの頼みにする．
//! モーダルのウィンドウ(知らせ・ファイルを選ぶウィンドウ)は状態を借りている間に出さず，After にして手続きの外で出す

use super::ffi::os::WM_APP;
use super::ffi::{self, Window};
use super::page::{DictionaryAction, Event, ThemeAction};
use super::window::{with_app, App, LINKED_TIMER};
use super::Store;
use crate::engine::{FileOutcome, LinkedOutcome, VocabularyOutcome};
use crate::files::FileTask;
use crate::list::{Item, ListSpec};
use crate::model::SettingsModel;
use crate::options;
use crate::pages::{Action, DictionaryList, Page, TryKind, MACROS_PATH};
use crate::store::StoreError;
use crate::strings::{
    association, dictionaries, features, keys, learned, more, rule_list, settings,
    sync as sync_text, windows as text,
};
use ipc::{
    DictionaryAddResult, DictionaryEntry, FileFailure, RequestBody, SymbolItem, SymbolKind,
    SymbolOrigin, SymbolSaveResult, SyncStatus, WordClass,
};
use std::borrow::Cow;
use std::sync::{Arc, Mutex};

/// 辞書を取り込み終えた知らせ(別のスレッドからウィンドウに送る)
pub(super) const WM_DICTIONARY_IMPORTED: u32 = WM_APP + 40;

/// 辞書を取り込んだ結果の受け箱(一覧と結果)
pub(super) type ImportInbox = Arc<Mutex<Option<(DictionaryList, Result<FileOutcome, StoreError>)>>>;

/// 取り込む前に中身を読み終えた知らせ(別のスレッドからウィンドウに送る)
pub(super) const WM_IMPORT_PREVIEWED: u32 = WM_APP + 41;

/// 取り込む前に読んだ結果の受け箱(取り込み・ファイル・結果)
pub(super) type PreviewInbox = Arc<
    Mutex<
        Option<(
            super::import_sheet::ImportAction,
            String,
            Result<ipc::ImportPreview, crate::engine::ImportFailure>,
        )>,
    >,
>;

/// リンクしたファイルの頼み(追加・オンとオフの切り替え・読み直し)の応答が届いた知らせ(別のスレッドからウィンドウに送る)
pub(super) const WM_LINKED_DICTIONARIES: u32 = WM_APP + 42;

/// 追加の語彙を入れ終えた知らせ(別のスレッドからウィンドウに送る)と，その結果の受け箱
pub(super) const WM_EXTRA_VOCABULARY: u32 = WM_APP + 43;
pub(super) type VocabularyInbox = Arc<Mutex<Option<Result<VocabularyOutcome, StoreError>>>>;

/// リンクしたファイルの頼みの結果の受け箱
pub(super) type LinkedInbox = Arc<Mutex<Option<Result<LinkedOutcome, StoreError>>>>;

/// ウィンドウの外に出してから行うこと(借りている間にモーダルのウィンドウを出さない)
pub enum After {
    Message {
        text: Cow<'static, str>,
        warning: bool,
    },
    /// 件数などを含む知らせ
    Notice(String),
    /// コマンドのシートの行き先を選ぶウィンドウを出す(application ならアプリの実行ファイルだけを出す)
    ChooseCommandTarget {
        application: bool,
    },
    OpenSettingsFile,
    /// 初期設定ウィザードを開く(同じ実行ファイルを --setup か --tour で起動する)
    OpenSetup {
        tour: bool,
    },
    /// URL を既定のブラウザで開く
    OpenUrl(String),
    /// ファイルを選ぶウィンドウを出してから，読み込む・書き出す
    File(FileTask),
    /// 読んだキー設定のファイルの中身を見せて確かめ，承知されたら keymap の項目をその値にする
    ConfirmKeymapFile {
        text: String,
        keymap: serde_json::Value,
    },
    /// フォルダを選ぶウィンドウを出してから，同期のフォルダにする
    ChooseSyncFolder,
    /// 辞書のファイルを選ぶウィンドウを出してから，リンクする
    ChooseLinkedDictionary,
    /// 追加の語彙のファイルを選ぶウィンドウを出す
    ChooseExtraVocabulary,
    /// 試した語をどちらの一覧に足すかを選ぶメニューを出してから，その一覧に足す．
    /// anchor はメニューの左上(画面の座標．キーボードで開いたときのタグの左下)．None ならポインターの位置に出す
    ChooseWordList {
        word: String,
        anchor: Option<(i32, i32)>,
    },
    /// 色を選ぶウィンドウを出してから，path の色を変える
    ChooseColor {
        path: &'static str,
        current: String,
    },
    /// アプリの実行ファイルを選ぶウィンドウを出してから(いくつも選べる)，一覧に足す
    ChooseApp {
        path: &'static str,
    },
    /// ファイルを選ぶウィンドウを出してから，辞書を取り込む
    ImportDictionary {
        list: DictionaryList,
        replacing: Option<String>,
    },
    /// アプリの実行ファイルを選ぶウィンドウ(いくつでも選べる)を出してから，辞書(id)の選んだアプリに足す
    ChooseDictionaryApps {
        list: DictionaryList,
        id: String,
    },
}

pub fn run_after(window: Window, after: Option<After>) {
    match after {
        Some(After::Message { text, warning }) => {
            ffi::message(window, settings::WINDOW_TITLE, &text, warning)
        }
        Some(After::Notice(text)) => ffi::message(window, settings::WINDOW_TITLE, &text, false),
        Some(After::ConfirmKeymapFile { text, keymap }) => {
            if !ffi::confirm(window, settings::WINDOW_TITLE, &text) {
                return;
            }
            let after = with_app(|app| app.replace_keymap(keymap)).flatten();
            run_after(window, after);
        }
        Some(After::OpenSetup { tour }) => {
            let argument = if tour { super::TOUR } else { super::SETUP };
            // 見本の値で開いた画面からは，ウィザードも見本の値で開く(利用者の設定に触れない)
            if with_app(|app| app.offline).unwrap_or(false) {
                super::launch_settings(&[argument, super::OFFLINE]);
            } else {
                super::launch_settings(&[argument]);
            }
        }
        Some(After::OpenUrl(url)) => ffi::open_url(&url),
        Some(After::OpenSettingsFile) => {
            // 見本の値で開いたときは，利用者の設定のファイルを開かない
            if with_app(|app| app.offline).unwrap_or(false) {
                return;
            }
            if let Some(path) = settings_file().filter(|path| path.exists()) {
                ffi::open_with_default_app(&path);
            }
        }
        Some(After::ChooseApp { path }) => {
            let filter = crate::files::APP_FILTER;
            let files = ffi::choose_files(window, filter.name, filter.pattern);
            if files.is_empty() {
                return;
            }
            // 除外設定はアプリを実行ファイルの名前(小文字)で見分ける
            let names: Vec<String> = files
                .iter()
                .filter_map(|file| std::path::Path::new(file).file_name())
                .map(|name| name.to_string_lossy().to_lowercase())
                .collect();
            // 選んだアプリは，表の下で選んでいる動作でそのまま足す(macOS の ExclusionsPage と同じ)
            let after = with_app(|app| {
                let after = app.add_apps(path, &names);
                ffi::invalidate(app.window);
                after
            })
            .flatten();
            run_after(window, after);
        }
        Some(After::ChooseCommandTarget { application }) => {
            let (name, pattern) = if application {
                let filter = crate::files::APP_FILTER;
                (filter.name, filter.pattern)
            } else {
                (text::ALL_FILES, "*.*")
            };
            let Some(file) = ffi::choose_file(window, true, "", name, pattern) else {
                return;
            };
            with_app(|app| app.sheet_choose(&file));
        }
        Some(After::ImportDictionary { list, replacing }) => {
            let filter = crate::files::TEXT_FILTER;
            let Some(path) = ffi::choose_file(window, true, "", filter.name, filter.pattern) else {
                return;
            };
            let action = super::import_sheet::ImportAction::Dictionary { list, replacing };
            let after = with_app(|app| app.preview_import(action, path)).flatten();
            run_after(window, after);
        }
        Some(After::ChooseDictionaryApps { list, id }) => {
            let filter = crate::files::APP_FILTER;
            let files = ffi::choose_files(window, filter.name, filter.pattern);
            if files.is_empty() {
                return;
            }
            let after = with_app(|app| {
                let index = app.model.as_ref().and_then(|model| {
                    crate::dictionaries::entries(list, model.value(list.path()))
                        .iter()
                        .position(|entry| entry.id == id)
                })?;
                app.handle(Event::DictionaryList {
                    list,
                    action: DictionaryAction::AddApps(files),
                    index: Some(index),
                })
            })
            .flatten();
            run_after(window, after);
        }
        Some(After::ChooseWordList { word, anchor }) => {
            // 押したときはポインターの位置に，キーボードで開いたときはタグの下にメニューを出す
            let items = [features::ENGLISH_WORDS, features::JAPANESE_WORDS];
            let Some(chosen) = ffi::choose_menu(window, &items, anchor) else {
                return;
            };
            let after = with_app(|app| {
                let event = app.view.word_list_add(word, chosen == 0)?;
                app.handle(event)
            })
            .flatten();
            run_after(window, after);
        }
        Some(After::ChooseColor { path, current }) => {
            let Some(chosen) = ffi::choose_color(window, crate::themes::rgb(&current)) else {
                return;
            };
            let value = serde_json::Value::String(crate::themes::hex_of(chosen));
            let after = with_app(|app| {
                app.handle(Event::Set {
                    path,
                    value,
                    clears: None,
                })
            })
            .flatten();
            run_after(window, after);
        }
        Some(After::ChooseSyncFolder) => {
            // 同期に使うフォルダの例として，OneDrive があればそこから開く
            let one_drive = std::env::var("OneDrive")
                .ok()
                .filter(|path| std::path::Path::new(path).is_dir());
            let Some(path) = ffi::choose_folder(window, one_drive.as_deref()) else {
                return;
            };
            let after =
                with_app(|app| app.request_sync(RequestBody::SetSyncFolder { path })).flatten();
            run_after(window, after);
        }
        Some(After::ChooseLinkedDictionary) => {
            let filter = crate::files::TEXT_FILTER;
            let Some(path) = ffi::choose_file(window, true, "", filter.name, filter.pattern) else {
                return;
            };
            let after =
                with_app(|app| app.request_linked(RequestBody::AddLinkedDictionary { path }))
                    .flatten();
            run_after(window, after);
        }
        Some(After::ChooseExtraVocabulary) => {
            let filter = crate::files::VOCABULARY_FILTER;
            let Some(path) = ffi::choose_file(window, true, "", filter.name, filter.pattern) else {
                return;
            };
            let after = with_app(|app| app.install_vocabulary(path)).flatten();
            run_after(window, after);
        }
        Some(After::File(task)) => {
            let Some(name) = with_app(|app| task.default_name(&app.catalog)) else {
                return;
            };
            let filter = task.filter();
            let Some(path) =
                ffi::choose_file(window, task.is_import(), &name, filter.name, filter.pattern)
            else {
                return;
            };
            // 辞書のファイルは取り込む前に中身を見せる(シートで「取り込む」を押したら取り込む)
            let after = if task == FileTask::ImportUserDictionary {
                with_app(|app| {
                    app.preview_import(super::import_sheet::ImportAction::UserDictionary, path)
                })
                .flatten()
            } else {
                with_app(|app| app.run_file(task, path)).flatten()
            };
            run_after(window, after);
        }
        None => {}
    }
    with_app(|app| ffi::invalidate(app.window));
}

/// 設定のファイルの置き場所(エンジンの HajimePersistence と同じ %APPDATA%\haji.men\IME\settings.json)
fn settings_file() -> Option<std::path::PathBuf> {
    std::env::var_os("APPDATA").map(|base| {
        std::path::PathBuf::from(base)
            .join("haji.men")
            .join("IME")
            .join("settings.json")
    })
}

impl App {
    /// 開いているページが設定の値のほかに出すもの(統計・登録した単語)を読む
    pub(super) fn read_extras(&mut self) {
        let Some(model) = &self.model else { return };
        match self.view.page {
            Page::Usage => {
                if let Ok(usage) = model.store().read_usage() {
                    self.extras.usage = usage;
                }
            }
            Page::Appearance => {
                self.check_theme();
                self.check_draft();
            }
            Page::Sync => {
                if let Ok(status) = model.store().read_sync() {
                    self.show_sync(&status);
                }
            }
            Page::About => {
                (self.extras.main_model, self.extras.second_model) =
                    model.store().model_statuses().unwrap_or_default();
            }
            Page::Learned => {
                if let Ok(entries) = model.store().read_learned() {
                    self.extras.learned = entries
                        .iter()
                        .map(|entry| {
                            let text = match &entry.rejected {
                                Some(rejected) => learned::correction(rejected, &entry.text),
                                None => entry.text.clone(),
                            };
                            vec![entry.reading.clone(), text, learned::count(entry.count)]
                        })
                        .collect();
                    self.learned = entries;
                }
            }
            Page::Symbols => {
                // 記号のキーの一覧を知らない前のバージョンのエンジンは接続を閉じるので，最後に読む
                for kind in [SymbolKind::Sequence, SymbolKind::Reading, SymbolKind::Key] {
                    if let Ok(items) = model.store().read_symbol_items(kind) {
                        *self.extras.symbol_rows_mut(kind) = items.iter().map(symbol_row).collect();
                        match kind {
                            SymbolKind::Key => self.symbol_keys = items,
                            SymbolKind::Sequence => self.sequences = items,
                            SymbolKind::Reading => self.readings = items,
                        }
                    }
                }
            }
            Page::Dictionary => {
                if let Ok(entries) = model.store().read_user_dictionary() {
                    self.extras.dictionary = entries
                        .iter()
                        .map(|entry| {
                            vec![
                                entry.reading.clone(),
                                entry.word.clone(),
                                word_class_label(entry.word_class).to_string(),
                                entry.comment.clone().unwrap_or_default(),
                            ]
                        })
                        .collect();
                    self.dictionary = entries;
                }
                self.read_linked();
                self.read_vocabulary();
            }
            _ => {}
        }
        self.watch_linked();
    }

    /// リンクしたファイルの一覧を出しているか(ユーザー辞書のページで，切り替えがリンクしたファイル)
    fn shows_linked(&self) -> bool {
        self.view.page == Page::Dictionary
            && self
                .view_values
                .get(crate::pages::DICTIONARY_TAB)
                .and_then(serde_json::Value::as_str)
                == Some(crate::pages::DICTIONARY_TAB_LINKED)
    }

    /// リンクしたファイルの一覧を出しているあいだだけ，状態を読み直すタイマーを動かす．
    /// エンジンは同じ間隔でファイルの更新を確認するので，その結果(単語の数・読んだ時刻・読めなかった理由)が画面に届く
    /// (macOS の watchLinkedDictionaries)．前のバージョンのエンジンには読みに行かない(聞くたびに接続が切れる)
    pub(super) fn watch_linked(&mut self) {
        let watches = self.shows_linked()
            && self.model.is_some()
            && self.linked_activity != crate::linked::Activity::Unsupported;
        if watches {
            let interval = self
                .catalog
                .timing
                .linked_dictionary_check_interval()
                .as_millis();
            ffi::set_timer(
                self.window,
                LINKED_TIMER,
                u32::try_from(interval).unwrap_or(u32::MAX),
            );
        } else {
            ffi::kill_timer(self.window, LINKED_TIMER);
        }
    }

    /// 状態を読み直すタイマーが来た(LINKED_TIMER)
    pub(super) fn poll_linked(&mut self) {
        if !self.shows_linked() || self.model.is_none() {
            ffi::kill_timer(self.window, LINKED_TIMER);
            return;
        }
        // ファイルの読み書きの応答を待っているあいだは読まない(エンジンは要求を順に受けるので，読み終えるまで画面が止まる)
        if self.extras.importing_dictionary {
            return;
        }
        self.read_linked();
        // 前のバージョンのエンジンだと分かったら，読み直すのをやめる
        self.watch_linked();
        self.refresh();
        ffi::invalidate(self.window);
    }

    /// リンクしたファイルの一覧と状態を読んで画面の値にする．
    /// 読めなかったときは前の一覧のままにする．つながらないときは，ほかの頼みがつなぎ直しに回すので，ここでは切れた扱いにしない
    fn read_linked(&mut self) {
        // 応答を待っている頼みがあれば，届いた応答が一覧を持っている
        if self.linked_activity == crate::linked::Activity::Reading {
            return;
        }
        let Some(model) = &self.model else { return };
        match model.store().read_linked_dictionaries() {
            Ok(LinkedOutcome::List {
                dictionaries,
                limit,
            }) => {
                // 前のバージョンのエンジンが新しいものに替わった
                self.linked_activity = crate::linked::Activity::Ready;
                self.show_linked(dictionaries, limit);
            }
            // リンクしたファイルの要求を知らない前のバージョンのエンジン．一覧と操作のボタンを出さず，更新が要ることを出す
            Ok(LinkedOutcome::Unsupported) => {
                self.linked_activity = crate::linked::Activity::Unsupported;
                self.show_linked(Vec::new(), 0);
            }
            Ok(LinkedOutcome::Failed(_) | LinkedOutcome::Busy) | Err(_) => {}
        }
    }

    /// 頼みが失敗したときの後始末．つながらないならつなぎ直しに回し，ほかは書けなかったと知らせる
    pub(super) fn failure(&mut self, error: StoreError) -> Option<After> {
        if error == StoreError::Unavailable {
            self.disconnect();
            return None;
        }
        if let Some(model) = self.model.as_mut() {
            if model.reload().is_err() {
                self.disconnect();
                return None;
            }
        }
        Some(failed())
    }

    /// いくつかの語のうち一部だけを変えられた．変えられた分を画面に出してから知らせる
    fn partial_failure(&mut self, error: StoreError) -> Option<After> {
        let after = self.failure(error);
        if self.model.is_some() {
            self.read_extras();
            self.refresh();
        }
        after
    }

    pub(super) fn handle(&mut self, event: Event) -> Option<After> {
        if let Event::ListAdd {
            spec,
            limit,
            item,
            replacing,
        } = &event
        {
            return self.add_to_list(spec, limit.limit(&self.catalog), item, *replacing);
        }
        if let Event::ChooseApp { path } = event {
            return Some(After::ChooseApp { path });
        }
        if let Event::OpenUrl(url) = event {
            return Some(After::OpenUrl(url));
        }
        if let Event::EditCommand(index) = event {
            self.open_command_sheet(index);
            return None;
        }
        if let Event::ListMove {
            spec,
            index,
            offset,
        } = event
        {
            return self.move_in_list(&spec, index, offset);
        }
        if let Event::ListSet {
            spec,
            index,
            field,
            value,
        } = event
        {
            return self.set_in_list(&spec, index, field, &value);
        }
        if let Event::TemplatePanel { target, open } = event {
            // 開いているかをページごとに覚える(見本のエンジンで開いたときは覚えない)
            if open {
                self.templates_open.insert(target);
            } else {
                self.templates_open.remove(&target);
            }
            if !self.offline {
                ffi::set_user_switch(target.storage_name(), open);
            }
            self.refresh();
            self.arrange();
            return None;
        }
        if event == Event::Relayout {
            // 書き方のチップのまとまりを切り替えたら，そのまとまりの今の値を読み直す
            self.refresh();
            self.arrange();
            return None;
        }
        if matches!(
            event,
            Event::SymbolSave { .. } | Event::SymbolRemove { .. } | Event::SymbolToggle { .. }
        ) {
            return self.edit_symbols(event);
        }
        // 同期の値は設定のファイルの項目ではないので，同期の要求にして頼む
        if let Event::Set { path, value, .. } = &event {
            // 画面の中だけの値(開いている一覧など)は書かずに覚える
            if crate::pages::is_view_path(path) {
                self.view_values.insert((*path).to_string(), value.clone());
                // リンクしたファイルの一覧に切り替えたら，状態を読み直す(エンジンが確認した結果を映す)
                if *path == crate::pages::DICTIONARY_TAB {
                    if self.shows_linked() {
                        self.read_linked();
                    }
                    self.watch_linked();
                }
                self.refresh();
                return None;
            }
            if crate::sync::is_sync_path(path) {
                let body = crate::sync::request(path, value)?;
                return self.request_sync(body);
            }
            // リンクしたファイルのオン・オフも設定のファイルの項目ではないので，エンジンに頼む
            if crate::linked::is_linked_path(path) {
                let body = crate::linked::request(path, value, &self.linked)?;
                return self.request_linked(body);
            }
            // カスタムテーマの名前・色・形・書体は編集の画面の下書きに書く(保存するまで設定のファイルに書かない)
            if crate::themes::is_theme_path(path) {
                return self.edit_draft(path, value);
            }
        }
        match event {
            Event::ThemeList {
                action,
                index,
                name: _,
            } => self.theme_list(action, index),
            Event::ThemeEditor(action) => self.editor_action(action),
            Event::Action(Action::CreateTheme) => self.theme_list(ThemeAction::Create, None),
            Event::Action(Action::DuplicateCurrentTheme) => {
                self.theme_list(ThemeAction::DuplicateCurrent, None)
            }
            Event::ChooseColor { path, current } => Some(After::ChooseColor { path, current }),
            Event::ChooseWordList { word, chip } => Some(After::ChooseWordList {
                word,
                anchor: self
                    .focus_visible()
                    .then(|| self.screen_below(chip))
                    .flatten(),
            }),
            other => self.handle_other(other),
        }
    }

    fn handle_other(&mut self, event: Event) -> Option<After> {
        if let Event::DictionaryList {
            list,
            action,
            index,
        } = event
        {
            return self.edit_dictionary_list(list, action, index);
        }
        match &event {
            Event::Action(Action::SyncNow) => return self.request_sync(RequestBody::SyncNow),
            Event::Action(Action::ChooseSyncFolder) => return Some(After::ChooseSyncFolder),
            Event::Action(Action::AddLinkedDictionary) => {
                return Some(After::ChooseLinkedDictionary)
            }
            Event::Action(Action::ReloadLinkedDictionaries) => {
                return self.request_linked(RequestBody::ReloadLinkedDictionaries)
            }
            Event::Action(Action::RemoveLinkedDictionary(index)) => {
                // リンクを外すだけで，ファイルは削除しない
                let id = self.linked.get(*index)?.id.clone();
                return self.request_linked(RequestBody::RemoveLinkedDictionary { id });
            }
            Event::Action(Action::AddExtraVocabulary) => return Some(After::ChooseExtraVocabulary),
            Event::Action(Action::RemoveExtraVocabulary) => {
                let result = self.model.as_ref()?.store().remove_extra_vocabulary();
                return self.show_vocabulary_outcome(result);
            }
            Event::Action(Action::OpenSetup) => return Some(After::OpenSetup { tour: false }),
            Event::Action(Action::OpenTour) => return Some(After::OpenSetup { tour: true }),
            Event::Action(Action::ShowTargets) => {
                return match self.model.as_ref()?.store().targets() {
                    Ok(targets) => Some(After::Notice(crate::targets::report(&targets))),
                    Err(error) => self.failure(error),
                }
            }
            Event::Action(Action::CheckForUpdates) => {
                super::update::start_check(self);
                return None;
            }
            Event::Action(Action::OpenKeys) => {
                self.open_page(Page::Keys);
                return None;
            }
            Event::SyncToggleFields(indices) => {
                let changes: Vec<RequestBody> = indices
                    .iter()
                    .filter_map(|index| self.sync_rows.get(*index))
                    .map(|row| RequestBody::SetSyncLocalField {
                        field: row.field.clone(),
                        is_local: !row.local,
                    })
                    .collect();
                let mut after = None;
                for body in changes {
                    after = self.request_sync(body);
                    if after.is_some() {
                        break;
                    }
                }
                return after;
            }
            _ => {}
        }
        let model = self.model.as_mut()?;
        let result = match event {
            Event::Set {
                path,
                value,
                clears,
            } => model.set_clearing(path, value, clears),
            Event::Reset(path) => model.reset(path),
            Event::ListRemove { spec, indices } => {
                let list = spec.remove(model.value(spec.path), &indices);
                model.set(spec.path, list)
            }
            Event::ListDuplicate { spec, indices } => {
                let list = spec.duplicate(model.value(spec.path), &indices);
                model.set(spec.path, list)
            }
            Event::ListToggle { spec, indices } => {
                let list = spec.toggle_enabled(model.value(spec.path), &indices);
                model.set(spec.path, list)
            }
            Event::ListAdd { .. }
            | Event::SymbolSave { .. }
            | Event::SymbolRemove { .. }
            | Event::SymbolToggle { .. }
            | Event::SyncToggleFields(_)
            | Event::DictionaryList { .. }
            | Event::ThemeList { .. }
            | Event::ThemeEditor(_)
            | Event::ChooseColor { .. }
            | Event::ChooseWordList { .. }
            | Event::ChooseApp { .. }
            | Event::OpenUrl(_)
            | Event::EditCommand(_)
            | Event::ListMove { .. }
            | Event::ListSet { .. }
            | Event::Relayout
            | Event::TemplatePanel { .. }
            | Event::Action(
                Action::SyncNow
                | Action::ChooseSyncFolder
                | Action::OpenSetup
                | Action::OpenTour
                | Action::ShowTargets
                | Action::CheckForUpdates
                | Action::CreateTheme
                | Action::DuplicateCurrentTheme
                | Action::OpenKeys
                | Action::AddLinkedDictionary
                | Action::ReloadLinkedDictionaries
                | Action::RemoveLinkedDictionary(_)
                | Action::AddExtraVocabulary
                | Action::RemoveExtraVocabulary,
            ) => return None,
            Event::DictionaryAdd { item, replacing } => {
                let entry = DictionaryEntry {
                    reading: item.first().cloned().unwrap_or_default(),
                    word: item.get(1).cloned().unwrap_or_default(),
                    word_class: item.get(2).and_then(|value| word_class(value)),
                    comment: item
                        .get(3)
                        .map(|comment| comment.trim().to_string())
                        .filter(|comment| !comment.is_empty()),
                };
                // 書き換えるときは，新しい単語を登録できてから元の単語を消す(登録できなければ元のまま)．
                // 読みと単語が同じなら，エンジンが品詞を書き換えるので消さない
                let old = replacing
                    .and_then(|index| self.dictionary.get(index).cloned())
                    .filter(|old| old.reading != entry.reading || old.word != entry.word);
                let result = model.store().add_user_dictionary_entry(entry);
                if let (Ok(DictionaryAddResult::Added), Some(old)) = (&result, old) {
                    if let Err(error) = model.store().remove_user_dictionary_entry(old) {
                        // 新しい単語は登録できているので，一覧を読み直してから知らせる
                        return self.partial_failure(error);
                    }
                }
                let result = match result {
                    Err(error) => return self.failure(error),
                    Ok(result) => result,
                };
                let after = match result {
                    DictionaryAddResult::Added => {
                        self.view.clear_list_inputs("");
                        None
                    }
                    DictionaryAddResult::AlreadyRegistered => {
                        Some(rule_list::ALREADY_REGISTERED.into())
                    }
                    DictionaryAddResult::Invalid => {
                        Some(crate::strings::limited::invalid_entry(&self.catalog.limits).into())
                    }
                    DictionaryAddResult::Full => Some(rule_list::FULL.into()),
                };
                self.read_extras();
                self.refresh();
                return after.map(|text| After::Message {
                    text,
                    warning: true,
                });
            }
            Event::LearnedRemove(indices) => {
                let entries: Vec<_> = indices
                    .iter()
                    .filter_map(|index| self.learned.get(*index).cloned())
                    .collect();
                if let Err(error) = model.store().remove_learned(entries) {
                    return self.failure(error);
                }
                self.read_extras();
                self.refresh();
                return None;
            }
            Event::DictionaryRemove(indices) => {
                let entries: Vec<DictionaryEntry> = indices
                    .iter()
                    .filter_map(|index| self.dictionary.get(*index).cloned())
                    .collect();
                // 消せなかった語があっても残りは消す
                let error = entries
                    .into_iter()
                    .filter_map(|entry| model.store().remove_user_dictionary_entry(entry).err())
                    .last();
                if let Some(error) = error {
                    return self.partial_failure(error);
                }
                self.read_extras();
                self.refresh();
                return None;
            }
            Event::Preview {
                kind: TryKind::Macros,
                text,
                preceding,
                draft,
            } => {
                // 試す欄にはオンの形をすべて当てた結果を並べ，書いている途中の形の結果は形の欄のすぐ下に出す
                let shown = macro_preview(model, &text, &preceding);
                self.extras.macro_preview.clone_from(&shown);
                self.view.show_preview(TryKind::Macros, &shown);
                let result = draft_result(model, &text, &preceding, &draft);
                let problems = draft_problems(model, &text, &preceding, &draft);
                let resized = self.view.show_result(MACROS_PATH, &result, problems);
                // 一覧の行に添える結果も，試す語と読みで求め直す
                let results = macro_results(model, &text, &preceding);
                if results != self.extras.macro_results {
                    self.extras.macro_results = results;
                    self.refresh();
                }
                // 結果の行を出す・消すので置き直す
                if resized {
                    self.arrange();
                }
                return None;
            }
            Event::DraftResult { path, draft } => {
                // 書き方の無い単語と，書き方を値にしない設定(スイッチがオフ)では結果を出さない(そのまま入る)
                let dynamic = model
                    .value("dynamicDictionary")
                    .and_then(serde_json::Value::as_bool)
                    == Some(true);
                let (result, problems) = if dynamic && draft.contains('{') {
                    (
                        draft_result(model, "", "", &draft),
                        draft_problems(model, "", "", &draft),
                    )
                } else {
                    (String::new(), Vec::new())
                };
                if self.view.show_result(path, &result, problems) {
                    // 結果の行を出す・消すので置き直す
                    self.arrange();
                }
                return None;
            }
            Event::Preview {
                kind: TryKind::Language,
                text,
                preceding,
                ..
            } => {
                let shown = language_preview(model, &text, &preceding);
                self.view.show_preview(TryKind::Language, &shown);
                // 結果のタグを押せるよう，置き場所を測り直す
                self.arrange();
                return None;
            }
            Event::Action(Action::RestoreDefaults) => model.restore_defaults(),
            Event::Action(Action::RestoreKeymap) => load_preset(model, STANDARD_PRESET),
            Event::Action(Action::AddMissingKeys) => add_missing_keys(model),
            // 行は消さない．カスタムを選び直せば同じテーブルに戻る
            Event::Action(Action::UseStandardRomajiTable) => model.set(
                crate::pages::ROMAJI_TABLE,
                serde_json::Value::String(crate::pages::ROMAJI_TABLE_STANDARD.into()),
            ),
            Event::LoadPreset(preset) => load_preset(model, preset),
            Event::Action(Action::ResetLearning) => {
                if let Err(error) = model.store().reset_learning() {
                    return self.failure(error);
                }
                // 学習のページに出している一覧も読み直す
                self.read_extras();
                self.refresh();
                return Some(After::Message {
                    text: settings::LEARNING_RESET.into(),
                    warning: false,
                });
            }
            Event::Action(Action::OpenSettingsFile) => return Some(After::OpenSettingsFile),
            Event::Action(Action::File(task)) => return Some(After::File(task)),
            Event::Action(Action::ResetPaletteHistory) => {
                if let Err(error) = model.store().reset_palette_history() {
                    return self.failure(error);
                }
                return Some(After::Message {
                    text: text::PALETTE_HISTORY_CLEARED.into(),
                    warning: false,
                });
            }
            Event::Action(Action::ResetUsage) => {
                if let Err(error) = model.store().reset_usage() {
                    return self.failure(error);
                }
                self.read_extras();
                self.refresh();
                return None;
            }
        };
        // 書けなかったときは今の値を読み直して部品を戻す
        let after = match result {
            Err(error) => self.failure(error),
            Ok(()) => None,
        };
        self.refresh();
        after
    }

    /// 辞書の一覧の操作．名前などの書き換え・切り替え・並べ替えは設定の値を書き，取り込みと削除はエンジンに頼む
    fn edit_dictionary_list(
        &mut self,
        list: DictionaryList,
        action: DictionaryAction,
        index: Option<usize>,
    ) -> Option<After> {
        let importing = self.extras.importing_dictionary;
        let model = self.model.as_mut()?;
        let path = list.path();
        let current = model.value(path).cloned();
        let entries = crate::dictionaries::entries(list, current.as_ref());
        let chosen = index.and_then(|index| entries.get(index));
        let changed = match (&action, index) {
            // 取り込んでいるあいだは次の取り込みを始めない(macOS はボタンを使えなくする)
            (DictionaryAction::Import | DictionaryAction::Reimport, _) if importing => return None,
            (DictionaryAction::Import, _) => {
                let limit = match list {
                    DictionaryList::Imported => self.catalog.limits.imported_dictionaries,
                    DictionaryList::Association => self.catalog.limits.association_dictionaries,
                };
                if entries.len() >= limit {
                    return Some(After::Notice(match list {
                        DictionaryList::Imported => dictionaries::too_many(limit),
                        DictionaryList::Association => association::too_many(limit),
                    }));
                }
                return Some(After::ImportDictionary {
                    list,
                    replacing: None,
                });
            }
            (DictionaryAction::Reimport, _) => {
                let entry = chosen.filter(|entry| !entry.is_bundled)?;
                return Some(After::ImportDictionary {
                    list,
                    replacing: Some(entry.id.clone()),
                });
            }
            (DictionaryAction::Remove, _) => {
                // 同梱の辞書は消せない(オフにはできる)
                let entry = chosen.filter(|entry| !entry.is_bundled)?;
                let outcome = model.store().remove_dictionary(list, entry.id.clone());
                return self.finish_dictionary(list, outcome, false);
            }
            (DictionaryAction::Rename(name), Some(index)) => {
                crate::dictionaries::renamed(current.as_ref(), index, name)?
            }
            (DictionaryAction::SetField(field), Some(index)) => {
                crate::dictionaries::with_field(current.as_ref(), index, field)?
            }
            (DictionaryAction::SetCondition(condition), Some(index)) => {
                crate::dictionaries::with_condition(current.as_ref(), index, condition)?
            }
            (DictionaryAction::ChooseApps, _) => {
                return Some(After::ChooseDictionaryApps {
                    list,
                    id: chosen?.id.clone(),
                })
            }
            (DictionaryAction::AddApps(files), Some(index)) => {
                // エンジンは入力先のアプリを実行ファイルの名前で見分ける．名前にできないファイルがあれば知らせる
                let names: Vec<String> = files
                    .iter()
                    .filter_map(|file| crate::dictionaries::app_name(file))
                    .collect();
                let invalid = names.len() < files.len();
                let value = crate::dictionaries::with_apps(current.as_ref(), index, &names)?;
                let result = model.set(path, value);
                let after = result.err().and_then(|error| self.failure(error));
                self.refresh();
                return after.or_else(|| {
                    invalid.then(|| After::Message {
                        text: text::INVALID_APP.into(),
                        warning: true,
                    })
                });
            }
            (DictionaryAction::RemoveApp(app), Some(index)) => {
                crate::dictionaries::without_app(current.as_ref(), index, *app)?
            }
            (DictionaryAction::Toggle, Some(index)) => {
                crate::dictionaries::toggle(current.as_ref(), index)?
            }
            (DictionaryAction::MoveUp, Some(index)) => {
                crate::dictionaries::moved(current.as_ref(), index, -1)?
            }
            (DictionaryAction::MoveDown, Some(index)) => {
                crate::dictionaries::moved(current.as_ref(), index, 1)?
            }
            _ => return None,
        };
        let result = model.set(path, changed);
        let after = result.err().and_then(|error| self.failure(error));
        self.refresh();
        after
    }

    /// 選んだファイルを辞書として取り込み始める．エンジンが読み終えるのは別のスレッドで待ち(大きな辞書は数秒かかる)，
    /// 待つあいだは取り込むボタンの横に輪を回す(macOS の isImportingDictionary)
    fn import_dictionary(
        &mut self,
        list: DictionaryList,
        path: String,
        replacing: Option<String>,
    ) -> Option<After> {
        if self.extras.importing_dictionary {
            return None;
        }
        // つながっていなければ始めない(始めたことにすると，知らせが届かず輪が止まらない)
        self.model.as_ref()?;
        let inbox = Arc::clone(&self.dictionary_import);
        let window = self.window.0 as isize;
        self.extras.importing_dictionary = true;
        self.refresh();
        self.model.as_ref()?.store().import_dictionary_later(
            list,
            path,
            replacing,
            Box::new(move |outcome| {
                if let Ok(mut slot) = inbox.lock() {
                    *slot = Some((list, outcome));
                }
                ffi::post(Window(window as *mut _), WM_DICTIONARY_IMPORTED, 0, 0);
            }),
        );
        None
    }

    /// 取り込む前に中身を読む．読み終えたら WM_IMPORT_PREVIEWED でシートを出す(何も登録しない)
    pub(super) fn preview_import(
        &mut self,
        action: super::import_sheet::ImportAction,
        path: String,
    ) -> Option<After> {
        if self.extras.importing_dictionary {
            return None;
        }
        self.model.as_ref()?;
        let inbox = Arc::clone(&self.import_preview);
        let window = self.window.0 as isize;
        let kind = action.kind();
        self.extras.importing_dictionary = true;
        self.refresh();
        let reply_path = path.clone();
        self.model.as_ref()?.store().preview_import_later(
            kind,
            path,
            Box::new(move |outcome| {
                if let Ok(mut slot) = inbox.lock() {
                    *slot = Some((action, reply_path, outcome));
                }
                ffi::post(Window(window as *mut _), WM_IMPORT_PREVIEWED, 0, 0);
            }),
        );
        None
    }

    /// 取り込む前に読み終えた(WM_IMPORT_PREVIEWED)．読めたらシートを出し，読めなければ知らせる
    pub(super) fn finish_preview(&mut self) -> Option<After> {
        let (action, path, outcome) = self.import_preview.lock().ok()?.take()?;
        self.extras.importing_dictionary = false;
        self.resume_reload();
        match outcome {
            Ok(preview) => {
                self.open_import_sheet(super::import_sheet::PendingImport {
                    path,
                    preview,
                    action,
                });
                None
            }
            Err(crate::engine::ImportFailure::Store(error)) => self.failure(error),
            Err(crate::engine::ImportFailure::File(_)) => Some(After::Message {
                text: match action {
                    super::import_sheet::ImportAction::UserDictionary => settings::IMPORT_FAILED,
                    super::import_sheet::ImportAction::Dictionary {
                        list: DictionaryList::Imported,
                        ..
                    } => dictionaries::IMPORT_FAILED,
                    super::import_sheet::ImportAction::Dictionary {
                        list: DictionaryList::Association,
                        ..
                    } => association::IMPORT_FAILED,
                }
                .into(),
                warning: true,
            }),
        }
    }

    /// シートで「取り込む」を押した．見せたファイルを取り込む
    pub(super) fn commit_import(&mut self) -> Option<After> {
        let sheet = self.close_import_sheet()?;
        let path = sheet.pending.path;
        match sheet.pending.action {
            super::import_sheet::ImportAction::UserDictionary => {
                self.run_file(FileTask::ImportUserDictionary, path)
            }
            super::import_sheet::ImportAction::Dictionary { list, replacing } => {
                self.import_dictionary(list, path, replacing)
            }
        }
    }

    /// 辞書を取り込み終えた(WM_DICTIONARY_IMPORTED)．輪を止め，結果を知らせる
    pub(super) fn finish_import(&mut self) -> Option<After> {
        let (list, outcome) = self.dictionary_import.lock().ok()?.take()?;
        self.extras.importing_dictionary = false;
        let after = self.finish_dictionary(list, outcome, true);
        self.resume_reload();
        after
    }

    /// 応答を待っているあいだに後に回した設定の読み直し(ウィンドウが前面に来たとき)を行う．無ければ画面だけを直す
    fn resume_reload(&mut self) {
        if std::mem::take(&mut self.reload_deferred) && self.model.is_some() {
            self.reload();
        } else {
            self.refresh();
        }
    }

    /// 取り込み・削除の結果を知らせ，設定を読み直す
    fn finish_dictionary(
        &mut self,
        list: DictionaryList,
        outcome: Result<FileOutcome, StoreError>,
        importing: bool,
    ) -> Option<After> {
        let outcome = match outcome {
            Err(error) => return self.failure(error),
            Ok(outcome) => outcome,
        };
        if self.model.as_mut()?.reload().is_err() {
            self.disconnect();
            return None;
        }
        self.refresh();
        let import_failed = match list {
            DictionaryList::Imported => dictionaries::IMPORT_FAILED,
            DictionaryList::Association => association::IMPORT_FAILED,
        };
        match outcome {
            FileOutcome::Imported { added: count, .. } => Some(After::Notice(match list {
                DictionaryList::Imported => dictionaries::imported(count),
                DictionaryList::Association => association::imported(count),
            })),
            FileOutcome::Failed(FileFailure::WriteFailed) => Some(failed()),
            FileOutcome::Failed(_) if importing => Some(After::Message {
                text: import_failed.into(),
                warning: true,
            }),
            FileOutcome::Failed(_) | FileOutcome::Done | FileOutcome::KeymapFile(_) => None,
        }
    }

    /// カスタムテーマごとに読みやすさをエンジンに確かめてもらう(一覧の行の注意の印．macOS の CustomThemeRow の lowContrastPairs)
    fn check_theme(&mut self) {
        self.extras.theme_warnings.clear();
        let Some(model) = &self.model else { return };
        let entries = crate::themes::entries(model.value(crate::themes::THEMES));
        self.extras.theme_warnings = entries
            .iter()
            .map(|entry| {
                model
                    .store()
                    .check_custom_theme(&entry.value)
                    .is_ok_and(|issues| !issues.is_empty())
            })
            .collect();
    }

    /// 今使っているテーマ(カスタムテーマか既成のテーマ)を写したカスタムテーマ．id と名前は新しくする
    /// (macOS の SettingsModel の draftCustomTheme・duplicateCurrentTheme の source)
    fn current_theme_copy(
        &self,
        id: String,
        name: impl FnOnce(&str) -> String,
    ) -> Option<serde_json::Value> {
        let model = self.model.as_ref()?;
        let entries = crate::themes::entries(model.value(crate::themes::THEMES));
        let active = model
            .value(crate::themes::ACTIVE)
            .and_then(serde_json::Value::as_str)
            .and_then(|active| entries.iter().find(|entry| entry.id == active));
        let theme_name = model
            .value(crate::themes::BASE_THEME)
            .and_then(serde_json::Value::as_str)
            .unwrap_or("automatic")
            .to_string();
        let source_name = active.map_or_else(
            || options::label_of(options::THEMES, &theme_name).to_string(),
            |entry| entry.name.clone(),
        );
        let name: String = name(&source_name)
            .chars()
            .take(self.catalog.limits.theme_name_length)
            .collect();
        let theme = match active {
            Some(entry) => crate::themes::copy(&entry.value, id, name)?,
            None => preset_theme(&theme_name, id, name, self.theme.dark),
        };
        Some(serde_json::Value::Object(theme))
    }

    /// カスタムテーマの一覧の操作(macOS の AppearancePage と SettingsModel の draftCustomTheme など)
    fn theme_list(&mut self, action: ThemeAction, index: Option<usize>) -> Option<After> {
        let limit = self.catalog.limits.custom_themes;
        let name_limit = self.catalog.limits.theme_name_length;
        let entries = crate::themes::entries(self.model.as_ref()?.value(crate::themes::THEMES));
        let chosen = index.and_then(|index| entries.get(index));
        let full = entries.len() >= limit;
        // 複製したテーマ(保存して使う．macOS の SettingsModel.duplicate)
        let copy = match action {
            // 今のテーマを写した下書きを編集の画面で開く．保存するまで一覧に足さない(macOS の draftCustomTheme)
            ThemeAction::Create => {
                if full {
                    return Some(After::Notice(more::themes_full(limit)));
                }
                let draft = self.current_theme_copy(crate::themes::new_id(seed()), |_| {
                    more::NEW_THEME_NAME.to_string()
                })?;
                self.open_theme_editor(draft, true);
                return None;
            }
            ThemeAction::Edit => {
                self.open_theme_editor(chosen?.value.clone(), false);
                return None;
            }
            ThemeAction::Use => {
                let id = serde_json::Value::String(chosen?.id.clone());
                let model = self.model.as_mut()?;
                if let Err(error) = model.set(crate::themes::ACTIVE, id) {
                    return self.failure(error);
                }
                self.refresh();
                return None;
            }
            ThemeAction::Delete => {
                let entry = chosen?;
                let model = self.model.as_mut()?;
                let mut changes = vec![(
                    crate::themes::THEMES,
                    crate::themes::removed(model.value(crate::themes::THEMES), &entry.id)?,
                )];
                if model
                    .value(crate::themes::ACTIVE)
                    .and_then(serde_json::Value::as_str)
                    == Some(entry.id.as_str())
                {
                    changes.push((crate::themes::ACTIVE, serde_json::Value::Null));
                }
                if let Err(error) = model.set_all(&changes) {
                    return self.failure(error);
                }
                self.check_theme();
                self.refresh();
                return None;
            }
            ThemeAction::DuplicateCurrent => {
                self.current_theme_copy(crate::themes::new_id(seed()), more::copy_name)?
            }
            ThemeAction::Duplicate => {
                let entry = chosen?;
                let name = more::copy_name(&entry.name)
                    .chars()
                    .take(name_limit)
                    .collect();
                serde_json::Value::Object(crate::themes::copy(
                    &entry.value,
                    crate::themes::new_id(seed()),
                    name,
                )?)
            }
        };
        let model = self.model.as_mut()?;
        let changed = match crate::themes::saved(
            model.value(crate::themes::THEMES),
            &copy,
            limit,
            name_limit,
        ) {
            Ok(changed) => changed,
            Err(crate::themes::SaveError::Full) => {
                return Some(After::Notice(more::themes_full(limit)))
            }
            Err(crate::themes::SaveError::Name) => {
                return Some(After::Message {
                    text: more::INVALID_THEME.into(),
                    warning: true,
                })
            }
        };
        let id = copy.get("id").cloned().unwrap_or(serde_json::Value::Null);
        if let Err(error) = model.set_all(&[
            (crate::themes::THEMES, changed),
            (crate::themes::ACTIVE, id),
        ]) {
            return self.failure(error);
        }
        self.check_theme();
        self.refresh();
        None
    }

    /// 同期の状態を画面の値にする
    fn show_sync(&mut self, status: &SyncStatus) {
        self.sync_values = crate::sync::values(status);
        self.extras.sync_folder = status
            .folder_name
            .clone()
            .unwrap_or_else(|| sync_text::NO_FOLDER.to_string());
        self.extras.last_synced = status
            .last_synced_at
            .as_deref()
            .and_then(crate::sync::parse_time)
            .map(|time| crate::sync::format_time(ffi::local_time(time).unwrap_or(time)))
            .unwrap_or_else(|| NO_TIME.to_string());
        self.sync_rows = crate::sync::field_rows(status);
        self.extras.sync_fields = crate::sync::field_table(&self.sync_rows);
    }

    /// リンクしたファイルの一覧と状態を画面の値にする．ファイルの名前とフォルダは別の行に出すので，パスを分けておく
    fn show_linked(&mut self, dictionaries: Vec<ipc::LinkedDictionaryInfo>, limit: usize) {
        let (folders, files): (Vec<String>, Vec<String>) = dictionaries
            .iter()
            .map(|dictionary| {
                let (folder, file) = crate::linked::split_path(&dictionary.path);
                (folder.to_string(), file.to_string())
            })
            .unzip();
        self.extras.linked_files = files;
        self.extras.linked_folders = folders;
        self.extras.linked_status = dictionaries
            .iter()
            .map(|dictionary| crate::linked::status(dictionary, ffi::local_time))
            .collect();
        self.linked = dictionaries;
        self.linked_limit = limit;
        self.update_linked_values();
    }

    /// 一覧と頼みの様子(応答を待っているか)から，部品が読む値を作り直す
    fn update_linked_values(&mut self) {
        self.linked_values = crate::linked::values(
            &self.linked,
            self.linked_limit,
            self.catalog.limits.linked_dictionaries,
            self.linked_activity,
        );
    }

    /// リンクしたファイルの要求をエンジンに頼み，返った一覧を画面に出す．変えられなかったときは理由を知らせる．
    /// エンジンがファイルを読んでから答える要求(追加・オンとオフの切り替え・読み直し)は，応答を別のスレッドで待つ．
    /// つながらないネットワークドライブなどでは応答まで時間がかかるので，画面を止めず，エンジンが切れた扱いにもしない
    pub(super) fn request_linked(&mut self, body: RequestBody) -> Option<After> {
        // 応答を待っているあいだは次の頼みを受けない(ボタンとスイッチも使えなくしている)
        if self.model.is_none() || self.linked_activity != crate::linked::Activity::Ready {
            return None;
        }
        if !crate::linked::reads_file(&body) {
            let result = self.model.as_ref()?.store().linked(body);
            return self.show_linked_outcome(result);
        }
        self.linked_activity = crate::linked::Activity::Reading;
        self.update_linked_values();
        self.refresh();
        let inbox = Arc::clone(&self.linked_reply);
        let window = self.window.0 as isize;
        self.model.as_ref()?.store().linked_later(
            body,
            Box::new(move |outcome| {
                if let Ok(mut slot) = inbox.lock() {
                    *slot = Some(outcome);
                }
                ffi::post(Window(window as *mut _), WM_LINKED_DICTIONARIES, 0, 0);
            }),
        );
        None
    }

    /// リンクしたファイルの頼みの応答が届いた(WM_LINKED_DICTIONARIES)．一覧を映し，変えられなかったときは理由を知らせる
    pub(super) fn finish_linked(&mut self) -> Option<After> {
        let outcome = self.linked_reply.lock().ok()?.take()?;
        if self.linked_activity == crate::linked::Activity::Reading {
            self.linked_activity = crate::linked::Activity::Ready;
        }
        self.update_linked_values();
        let after = match outcome {
            // 待つ時間のうちに応答が無かった．エンジンが一覧を答えるなら，ファイルを読むのに時間がかかっているだけなので，
            // つながらない扱いにせず，時間がかかっていることを知らせる
            Err(StoreError::Unavailable) => {
                let listed = self
                    .model
                    .as_ref()
                    .map(|model| model.store().read_linked_dictionaries());
                match listed {
                    Some(Ok(LinkedOutcome::List {
                        dictionaries,
                        limit,
                    })) => {
                        self.show_linked(dictionaries, limit);
                        Some(linked_busy())
                    }
                    _ => self.failure(StoreError::Unavailable),
                }
            }
            outcome => self.show_linked_outcome(outcome),
        };
        self.resume_reload();
        after
    }

    /// リンクしたファイルの頼みの結果を画面に出す．変えられなかったときは理由を知らせる
    fn show_linked_outcome(&mut self, outcome: Result<LinkedOutcome, StoreError>) -> Option<After> {
        match outcome {
            Err(error) => self.failure(error),
            Ok(LinkedOutcome::List {
                dictionaries,
                limit,
            }) => {
                self.show_linked(dictionaries, limit);
                self.refresh();
                None
            }
            Ok(LinkedOutcome::Failed(reason)) => Some(After::Notice(crate::linked::failed(
                reason,
                self.catalog.limits.linked_dictionaries,
            ))),
            // エンジンがファイルを読んでいる途中．頼んだ操作は行われていないかもしれないので，今の一覧を読み直して映す
            Ok(LinkedOutcome::Busy) => {
                self.read_linked();
                self.refresh();
                Some(linked_busy())
            }
            // 一覧を読むとき(read_linked)にだけ返る
            Ok(LinkedOutcome::Unsupported) => None,
        }
    }

    /// 追加の語彙の状態を読んで画面の値にする．読めなかったときは前のままにする
    fn read_vocabulary(&mut self) {
        // 入れ終えるのを待っているあいだは，届いた応答が状態を持っている
        if self.vocabulary == crate::vocabulary::Activity::Installing {
            return;
        }
        let Some(model) = &self.model else { return };
        match model.store().read_extra_vocabulary() {
            Ok(VocabularyOutcome::State(state)) => {
                self.vocabulary = crate::vocabulary::Activity::Known(state);
            }
            Ok(VocabularyOutcome::Unsupported) => {
                self.vocabulary = crate::vocabulary::Activity::Unsupported;
            }
            Ok(VocabularyOutcome::Failed(_)) | Err(_) => {}
        }
    }

    /// 選んだ追加の語彙のファイルを入れる．エンジンが確認し終えるまで別のスレッドで待つ
    pub(super) fn install_vocabulary(&mut self, path: String) -> Option<After> {
        if self.model.is_none() || self.vocabulary == crate::vocabulary::Activity::Installing {
            return None;
        }
        self.vocabulary = crate::vocabulary::Activity::Installing;
        self.refresh();
        let inbox = Arc::clone(&self.vocabulary_reply);
        let window = self.window.0 as isize;
        self.model.as_ref()?.store().install_extra_vocabulary_later(
            path,
            Box::new(move |outcome| {
                if let Ok(mut slot) = inbox.lock() {
                    *slot = Some(outcome);
                }
                ffi::post(Window(window as *mut _), WM_EXTRA_VOCABULARY, 0, 0);
            }),
        );
        None
    }

    /// 追加の語彙を入れ終えた(WM_EXTRA_VOCABULARY)
    pub(super) fn finish_vocabulary(&mut self) -> Option<After> {
        let outcome = self.vocabulary_reply.lock().ok()?.take()?;
        self.vocabulary = crate::vocabulary::Activity::Unknown;
        // 待つ時間のうちに応答が無くても，エンジンが状態を答えるなら，確認に時間がかかっているだけなので切れた扱いにしない
        if outcome == Err(StoreError::Unavailable) {
            self.read_vocabulary();
            if self.vocabulary != crate::vocabulary::Activity::Unknown {
                self.refresh();
                return Some(After::Message {
                    text: text::VOCABULARY_SLOW.into(),
                    warning: true,
                });
            }
        }
        let after = self.show_vocabulary_outcome(outcome);
        if std::mem::take(&mut self.reload_deferred) && self.model.is_some() {
            self.reload();
        }
        after
    }

    fn show_vocabulary_outcome(
        &mut self,
        outcome: Result<VocabularyOutcome, StoreError>,
    ) -> Option<After> {
        match outcome {
            Err(error) => self.failure(error),
            Ok(VocabularyOutcome::State(state)) => {
                self.vocabulary = crate::vocabulary::Activity::Known(state);
                self.refresh();
                None
            }
            Ok(VocabularyOutcome::Failed(reason)) => {
                self.read_vocabulary();
                self.refresh();
                Some(After::Message {
                    text: crate::vocabulary::failed(reason).into(),
                    warning: true,
                })
            }
            Ok(VocabularyOutcome::Unsupported) => None,
        }
    }

    /// 同期の要求をエンジンに頼み，返った状態を画面に出す
    pub(super) fn request_sync(&mut self, body: RequestBody) -> Option<After> {
        let result = self.model.as_ref()?.store().sync(body);
        match result {
            Err(error) => self.failure(error),
            Ok(status) => {
                self.show_sync(&status);
                self.refresh();
                None
            }
        }
    }

    /// 記号の決まりを重ねる・外す・切り替える．終わったら一覧を読み直す
    fn edit_symbols(&mut self, event: Event) -> Option<After> {
        let model = self.model.as_ref()?;
        let store = model.store();
        let items = match &event {
            Event::SymbolSave { kind, .. }
            | Event::SymbolRemove { kind, .. }
            | Event::SymbolToggle { kind, .. } => match kind {
                SymbolKind::Key => &self.symbol_keys,
                SymbolKind::Sequence => &self.sequences,
                SymbolKind::Reading => &self.readings,
            },
            _ => return None,
        };
        let edited = match &event {
            Event::SymbolSave { kind, .. }
            | Event::SymbolRemove { kind, .. }
            | Event::SymbolToggle { kind, .. } => *kind,
            _ => return None,
        };
        let selected = |indices: &[usize]| -> Vec<SymbolItem> {
            indices
                .iter()
                .filter_map(|index| items.get(*index).cloned())
                .collect()
        };
        let mut notice = None;
        let saved = matches!(event, Event::SymbolSave { .. });
        let result = match event {
            Event::SymbolSave {
                kind,
                item,
                replacing,
            } => {
                let input = item.first().cloned().unwrap_or_default();
                let output = item.get(1).cloned().unwrap_or_default();
                // 選んで書き換えている決まりは，その入力を置き換える(既定の決まりの入力は変えられない)
                let old = replacing
                    .and_then(|index| items.get(index))
                    .map(|item| item.input.clone());
                // 無効にしていた決まりを書き換えたときも無効のまま
                let enabled = items
                    .iter()
                    .find(|existing| {
                        Some(&existing.input) == old.as_ref() || existing.input == input
                    })
                    .is_none_or(|existing| existing.is_enabled);
                store
                    .save_symbol_rule(kind, input, output, enabled, old)
                    .map(|result| {
                        notice = match result {
                            SymbolSaveResult::Saved => None,
                            SymbolSaveResult::Invalid => {
                                Some(symbol_invalid(kind, &self.catalog.limits).into())
                            }
                            SymbolSaveResult::Full => Some(rule_list::FULL.into()),
                        };
                    })
            }
            Event::SymbolRemove { kind, indices } => {
                let inputs = selected(&indices)
                    .into_iter()
                    .map(|item| item.input)
                    .collect();
                store.remove_symbol_rules(kind, inputs)
            }
            Event::SymbolToggle { kind, indices } => {
                selected(&indices).into_iter().try_for_each(|item| {
                    store
                        .save_symbol_rule(kind, item.input, item.output, !item.is_enabled, None)
                        .map(|_| ())
                })
            }
            _ => Ok(()),
        };
        if let Err(error) = result {
            return self.failure(error);
        }
        if notice.is_none() {
            self.view.clear_symbol_inputs(edited, saved);
        }
        self.read_extras();
        self.refresh();
        notice.map(|text: Cow<'static, str>| After::Message {
            text,
            warning: true,
        })
    }

    /// 選んだファイルを読み込む・書き出す．読み込んだら設定と辞書を読み直す
    fn run_file(&mut self, task: FileTask, path: String) -> Option<After> {
        let path_name = std::path::Path::new(&path)
            .file_name()
            .map(|name| name.to_string_lossy().into_owned())
            .unwrap_or_default();
        let model = self.model.as_mut()?;
        let outcome = model.store().run_file(task, path);
        let outcome = match outcome {
            Err(error) => return self.failure(error),
            Ok(outcome) => outcome,
        };
        if let FileOutcome::KeymapFile(file) = outcome {
            return self.confirm_keymap_file(&path_name, &file);
        }
        if task.is_import() && task != FileTask::ImportKeymap {
            if model.reload().is_err() {
                self.disconnect();
                return None;
            }
            self.read_extras();
            self.refresh();
        }
        match outcome {
            FileOutcome::KeymapFile(_) => None,
            FileOutcome::Done => task.done().map(|text| After::Message {
                text: text.into(),
                warning: false,
            }),
            FileOutcome::Imported {
                added,
                skipped,
                note,
            } => Some(After::Notice(task.imported(
                added,
                skipped,
                note.as_deref(),
            ))),
            FileOutcome::Failed(reason) => Some(After::Message {
                text: task.failed_because(reason, &self.catalog),
                warning: true,
            }),
        }
    }

    /// 読んだキー設定のファイルを，置き換える前に確かめる文にする．
    /// 今ある検査(keymapReport)にかけた結果と，取り込めない行の番号・内容・理由を並べる
    fn confirm_keymap_file(&mut self, name: &str, file: &ipc::KeymapFile) -> Option<After> {
        let model = self.model.as_ref()?;
        let fields: crate::store::Fields = serde_json::from_str(&file.values).ok()?;
        let keymap = fields.get("keymap").cloned()?;
        let report = match model.store().check_keymap(&fields) {
            Ok(report) => report,
            Err(error) => return self.failure(error),
        };
        let entries: Vec<(String, String, String)> = keymap
            .as_array()
            .map(|rows| {
                rows.iter()
                    .map(|row| {
                        let text = |name: &str| {
                            row.get(name)
                                .and_then(serde_json::Value::as_str)
                                .unwrap_or("")
                                .to_string()
                        };
                        (text("state"), text("key"), text("command"))
                    })
                    .collect()
            })
            .unwrap_or_default();
        let hidden = report
            .rows
            .iter()
            .filter(|issue| !issue.hidden_by.is_empty())
            .count();
        let blocking = report
            .rows
            .iter()
            .filter(|issue| issue.blocks_typing)
            .count();
        let mut lines = vec![
            keys::IMPORT_FILE_TITLE.to_string(),
            String::new(),
            keys::file_summary(name, &file.format, file.accepted, file.skipped.len()),
            String::new(),
            format!("{}:", keys::INSPECTION_TITLE),
        ];
        if hidden == 0 && blocking == 0 && report.missing.is_empty() {
            lines.push(keys::INSPECTION_CLEAN.to_string());
        } else {
            if hidden > 0 {
                lines.push(keys::inspection_hidden(hidden));
            }
            if blocking > 0 {
                lines.push(keys::inspection_blocking(blocking));
            }
            // キーの無い確定・取り消しは，状態とコマンドを名前にして並べる
            lines.extend(
                crate::keys::report_lines(&report, &entries)
                    .into_iter()
                    .take(report.missing.len()),
            );
        }
        if !file.skipped.is_empty() {
            lines.push(String::new());
            lines.push(format!("{}:", keys::SKIPPED_TITLE));
            lines.extend(
                file.skipped.iter().take(keys::SKIPPED_SHOWN).map(|row| {
                    keys::skipped_row(row.line, &row.text.replace('\t', " "), &row.reason)
                }),
            );
            if file.skipped.len() > keys::SKIPPED_SHOWN {
                lines.push(keys::skipped_more(file.skipped.len() - keys::SKIPPED_SHOWN));
            }
        }
        Some(After::ConfirmKeymapFile {
            text: lines.join("\n"),
            keymap,
        })
    }

    /// 確かめたキー設定の表で，今の表を置き換える
    pub(super) fn replace_keymap(&mut self, keymap: serde_json::Value) -> Option<After> {
        let model = self.model.as_mut()?;
        if let Err(error) = model.set("keymap", keymap) {
            return self.failure(error);
        }
        self.refresh();
        None
    }

    /// 表の index 番目の行の field 番目の欄を value にし，その行を選んだままにする(除外設定の動作の Picker)
    fn set_in_list(
        &mut self,
        spec: &ListSpec,
        index: usize,
        field: usize,
        value: &str,
    ) -> Option<After> {
        let model = self.model.as_mut()?;
        let list = spec.set_field_at(model.value(spec.path), index, field, value)?;
        if let Err(error) = model.set(spec.path, list) {
            return self.failure(error);
        }
        self.refresh();
        let now = self.now();
        self.view.select_list_row(spec.path, index, now);
        None
    }

    /// 選んだ行を offset だけ動かし，動かした行を選んだままにする(除外設定の優先度．macOS の ExclusionsPage)
    fn move_in_list(&mut self, spec: &ListSpec, index: usize, offset: isize) -> Option<After> {
        let model = self.model.as_mut()?;
        let list = spec.move_by(model.value(spec.path), index, offset)?;
        if let Err(error) = model.set(spec.path, list) {
            return self.failure(error);
        }
        self.refresh();
        let now = self.now();
        if let Some(target) = index.checked_add_signed(offset) {
            self.view.select_list_row(spec.path, target, now);
        }
        None
    }

    /// 選んだアプリ(実行ファイルの名前)を，表の下で選んでいる動作で除外設定に足す．知らせは最初の 1 つだけ出す
    pub(super) fn add_apps(&mut self, path: &'static str, names: &[String]) -> Option<After> {
        let (spec, limit) = self.view.list_spec(path)?;
        let profile = self.view.list_choice(path, 1).unwrap_or_default();
        let mut notice = None;
        for name in names {
            let item = spec.make(&[name.clone(), profile.to_string()]);
            let after = self.add_to_list(&spec, limit.limit(&self.catalog), &item, None);
            if notice.is_none() {
                notice = after;
            }
        }
        notice
    }

    /// シートのコマンドを保存する．書き換えるコマンドは id で引き，同じ位置のまま書き換える(同じ読みの
    /// コマンドがあっても書き換えるのはその 1 つ)．保存できたら true．エンジンが受け付けなければシートに文を出す
    pub(super) fn save_command(&mut self) -> (bool, Option<After>) {
        let Some(sheet) = self.sheet.as_ref() else {
            return (false, None);
        };
        let draft = sheet.draft.clone();
        let index = sheet.index;
        if !draft.is_valid() {
            return (false, None);
        }
        let Some((spec, limit)) = self.view.list_spec(crate::pages::COMMANDS) else {
            return (false, None);
        };
        let limit = limit.limit(&self.catalog);
        let Some(model) = self.model.as_mut() else {
            return (false, None);
        };
        let item = draft.item();
        let current = model.value(spec.path);
        let list = match (&draft.id, index) {
            (Some(id), _) => spec.replace_id(current, id, &item),
            // id の無いコマンド(エンジンが振る前)は行の番号で書き換える
            (None, Some(index)) => spec.replace_at(current, index, &item),
            (None, None) if spec.items(current).len() >= limit => {
                return (
                    false,
                    Some(After::Message {
                        text: rule_list::FULL.into(),
                        warning: true,
                    }),
                );
            }
            (None, None) => Some(spec.upsert(current, &item)),
        };
        // 書き換えるコマンドが消えていたら(同期で変わったなど)，新しく足す
        let list = list.unwrap_or_else(|| spec.upsert(current, &item));
        if let Err(error) = model.set(spec.path, list) {
            return (false, self.failure(error));
        }
        let items = spec.items(model.value(spec.path));
        let kept = items.contains(&item);
        self.refresh();
        if !kept {
            if let Some(sheet) = self.sheet.as_mut() {
                sheet.rejected = true;
            }
            return (false, None);
        }
        // 書き換えた・足したコマンドを選んだままにする(macOS の表は id で選んだ行を残す)
        let row = index.unwrap_or(items.len().saturating_sub(1));
        let now = self.now();
        self.view.select_list_row(spec.path, row, now);
        (true, None)
    }

    /// 一覧に行を足す．上限を超える・形が誤っていて残らないときは知らせる
    fn add_to_list(
        &mut self,
        spec: &ListSpec,
        limit: usize,
        item: &Item,
        replacing: Option<usize>,
    ) -> Option<After> {
        // ほかの OS のアプリの除外設定は，この OS の表に出ない．書いてから知らせると，見えない行だけが残る
        if !spec.is_valid(item) || spec.is_hidden(item) {
            return Some(After::Message {
                text: spec.invalid.resolve(&self.catalog.limits),
                warning: true,
            });
        }
        let model = self.model.as_mut()?;
        // 選んで書き換えている行は，ほかの行と重なるときだけ消してから足す(重なる行に重ねる)
        let current = match replacing {
            Some(index) => Some(spec.remove(model.value(spec.path), &[index])),
            None => model.value(spec.path).cloned(),
        };
        // 書き換える行の欄に無い値(id・isEnabled など)は引き継ぐ
        let base = replacing.and_then(|index| spec.element_at(model.value(spec.path), index));
        let items = spec.items(current.as_ref());
        let is_new = !items.iter().any(|existing| spec.same_key(existing, item));
        if is_new && items.len() >= limit {
            return Some(After::Message {
                text: rule_list::FULL.into(),
                warning: true,
            });
        }
        // いつも英語にする語といつも日本語にする語は，足した語をもう一方から除く(macOS と同じ)
        // 選んだ行の書き換えは，ほかの行と重ならなければ同じ位置のまま書き換える(macOS と同じ．キー設定の表は
        // 下の行が勝つので，末尾へ動かすと効き方が変わる)
        let edited =
            replacing.and_then(|index| spec.replace_at(model.value(spec.path), index, item));
        let mut changes = vec![(
            spec.path,
            edited.unwrap_or_else(|| spec.upsert_with(current.as_ref(), item, base.as_ref())),
        )];
        if let (Some(other), Some(word)) = (spec.exclusive_with, item.first()) {
            changes.push((other, ListSpec::without(model.value(other), word)));
        }
        let result = model.set_all(&changes);
        let kept = spec.contains(model.value(spec.path), item);
        let after = match result {
            Err(error) => self.failure(error),
            Ok(()) if !kept => Some(After::Message {
                text: spec.invalid.resolve(&self.catalog.limits),
                warning: true,
            }),
            Ok(()) => {
                self.view.clear_list_inputs(spec.path);
                None
            }
        };
        self.refresh();
        after
    }
}

/// 英字で打った文の語ごとに，英語のまま入るか日本語になるかを試した結果．文が空か，つながらなければ空
pub fn language_preview(
    model: &SettingsModel<Store>,
    text: &str,
    preceding: &str,
) -> crate::engine::PreviewShown {
    if text.trim().is_empty() {
        return crate::engine::PreviewShown::default();
    }
    model
        .store()
        .preview_language(text, preceding)
        .map(|words| crate::engine::preview_text(&words))
        .unwrap_or_default()
}

/// 試す語と読みに変換マクロを当てた結果．つながらなければ空
pub fn macro_preview(
    model: &SettingsModel<Store>,
    text: &str,
    reading: &str,
) -> crate::engine::PreviewShown {
    model
        .store()
        .preview_macros(text, reading, "")
        .map(|results| crate::engine::PreviewShown {
            chips: results,
            ..Default::default()
        })
        .unwrap_or_default()
}

/// 書いている途中の形(書き方を書いた単語)の中の，置き換えられない部分(書き方の誤り．core の TextTemplate.problems)．
/// 閉じていない { は画面の側で見つけ，知らない名前・読めない引数は，その書き方だけをエンジンに試してもらい，
/// 書き方のまま返ってきたもの
pub fn draft_problems(
    model: &SettingsModel<Store>,
    text: &str,
    reading: &str,
    draft: &str,
) -> Vec<String> {
    use crate::template_reference::{pieces, Piece};
    pieces(draft)
        .into_iter()
        .filter_map(|piece| match piece {
            Piece::Literal(_) => None,
            Piece::Unclosed(text) => Some(text),
            Piece::Placeholder(body) => {
                let token = format!("{{{body}}}");
                (draft_result(model, text, reading, &token) == token).then_some(token)
            }
        })
        .collect()
}

/// 変換マクロの一覧の行ごとの形を，試す語と読みに当てた結果(一覧と同じ並び．読めなければ空)
pub fn macro_results(model: &SettingsModel<Store>, text: &str, reading: &str) -> Vec<String> {
    let patterns: Vec<String> = model
        .value(MACROS_PATH)
        .and_then(serde_json::Value::as_array)
        .map(|items| {
            items
                .iter()
                .map(|item| {
                    item.get("pattern")
                        .and_then(serde_json::Value::as_str)
                        .unwrap_or_default()
                        .to_string()
                })
                .collect()
        })
        .unwrap_or_default();
    patterns
        .iter()
        .map(|pattern| draft_result(model, text, reading, pattern))
        .collect()
}

/// 書いている途中の形(書き方を書いた単語)を，試す語と読みに当てた結果(空なら出さない)．
/// エンジンの変換マクロを試す頼みに形として渡す(単語の書き方も同じ決まりで置き換わる)
pub fn draft_result(
    model: &SettingsModel<Store>,
    text: &str,
    reading: &str,
    draft: &str,
) -> String {
    if draft.trim().is_empty() {
        return String::new();
    }
    model
        .store()
        .preview_macros(text, reading, draft)
        .ok()
        .and_then(|results| results.into_iter().next())
        .unwrap_or_default()
}

/// 入れるたびに変わる書き方の名前(UUID・乱数・選ぶ)．macOS と同じく，ページを開いたときの値を 1 つ出したままにする
const CHANGING_NAMES: &[&str] = &["uuid", "random", "alnum", "hex", "pick"];

/// 書き方のチップに添える今の値(macOS の TemplatePalette)．エンジンが変換マクロを試すときと同じ値(日時・乱数)で置き換える．
/// 変換マクロのチップは試す語と読み(text・reading)を {text} と {reading} に入れる．
/// 入れるたびに変わる書き方は，前に求めた値があればそのまま使う．読めなければ空(チップは決めておいた例を出す)．
/// 値はチップの値を求める書き方(Item::sample)と組にして返す
pub fn template_values(
    model: &SettingsModel<Store>,
    items: &[crate::template_reference::Item],
    (text, reading): (&str, &str),
    previous: &[(&'static str, String)],
) -> Vec<(&'static str, String)> {
    items
        .iter()
        .map(|item| {
            let changing = CHANGING_NAMES
                .iter()
                .any(|name| item.sample.contains(&format!("{{{name}")));
            let before = previous
                .iter()
                .find(|(sample, value)| *sample == item.sample && !value.is_empty());
            let value = match before {
                Some((_, value)) if changing => value.clone(),
                _ => draft_result(model, text, reading, item.sample),
            };
            (item.sample, value)
        })
        .collect()
}

/// 標準のひな形の値(KeymapPreset.standard)
const STANDARD_PRESET: &str = "standard";

/// ひな形を読んで keymap の項目に書く
pub(super) fn load_preset(
    model: &mut SettingsModel<Store>,
    preset: &str,
) -> Result<(), StoreError> {
    let fields = model.store().read_keymap_preset(preset)?;
    let keymap = fields.get("keymap").cloned().ok_or(StoreError::Malformed)?;
    model.set("keymap", keymap)
}

/// キーの無い確定・取り消しに，標準の表のキーを足す(macOS の Keymap.addMissingEssentials)
fn add_missing_keys(model: &mut SettingsModel<Store>) -> Result<(), StoreError> {
    let keymap = model
        .value("keymap")
        .cloned()
        .unwrap_or_else(|| serde_json::Value::Array(Vec::new()));
    let mut values = crate::store::Fields::new();
    values.insert("keymap".to_string(), keymap.clone());
    let report = model.store().check_keymap(&values)?;
    let preset = model.store().read_keymap_preset(STANDARD_PRESET)?;
    let standard = preset.get("keymap").ok_or(StoreError::Malformed)?;
    match crate::keys::with_missing(&keymap, &report.missing, standard) {
        Some(changed) => model.set("keymap", changed),
        None => Ok(()),
    }
}

/// キー設定の表の問題の文と，行ごとの問題(行の印に使う)と，キーの無い確定・取り消しの数(文の先頭からその数の行)．
/// 調べられなければ空
pub fn keymap_report(model: &SettingsModel<Store>) -> (String, Vec<ipc::KeymapRowIssue>, usize) {
    let Some(keymap) = model.value("keymap").cloned() else {
        return (String::new(), Vec::new(), 0);
    };
    let entries: Vec<(String, String, String)> = keymap
        .as_array()
        .map(|rows| {
            rows.iter()
                .map(|row| {
                    let text = |name: &str| {
                        row.get(name)
                            .and_then(serde_json::Value::as_str)
                            .unwrap_or("")
                            .to_string()
                    };
                    (text("state"), text("key"), text("command"))
                })
                .collect()
        })
        .unwrap_or_default();
    let mut values = crate::store::Fields::new();
    values.insert("keymap".to_string(), keymap);
    model
        .store()
        .check_keymap(&values)
        .map(|report| {
            (
                crate::keys::report_lines(&report, &entries).join("\n"),
                report.rows,
                report.missing.len(),
            )
        })
        .unwrap_or_default()
}

/// 今のキー設定の表と同じひな形(keys::PRESETS の番号)．どれとも違えば None(macOS の KeymapPreset.matching)
pub fn matching_preset(model: &SettingsModel<Store>) -> Option<usize> {
    let current = model.value("keymap")?;
    keys::PRESETS.iter().position(|(preset, _)| {
        model
            .store()
            .read_keymap_preset(preset)
            .ok()
            .and_then(|fields| fields.get("keymap").cloned())
            .is_some_and(|keymap| &keymap == current)
    })
}

/// 確かめてから行う操作の題と文
pub fn confirmation(event: &Event) -> Option<(String, String)> {
    let name = |preset: &str| {
        keys::PRESETS
            .iter()
            .find(|(value, _)| *value == preset)
            .map_or(preset, |(_, label)| label)
            .to_string()
    };
    match event {
        Event::LoadPreset(preset) => Some((
            keys::LOAD_PRESET_TITLE.to_string(),
            keys::load_preset_message(&name(preset)),
        )),
        Event::Action(Action::RestoreKeymap) => Some((
            keys::RESTORE_TITLE.to_string(),
            keys::RESTORE_MESSAGE.to_string(),
        )),
        // macOS の PalettePage と同じく，消す前に尋ねる
        Event::Action(Action::ResetPaletteHistory) => Some((
            crate::strings::palette::CLEAR_HISTORY_QUESTION.to_string(),
            crate::strings::palette::CLEAR_HISTORY_NOTE.to_string(),
        )),
        Event::ThemeList {
            action: ThemeAction::Delete,
            name,
            ..
        } => Some((
            settings::WINDOW_TITLE.to_string(),
            more::confirm_delete_theme(name),
        )),
        _ => None,
    }
}

/// 新しいカスタムテーマの id の種(今の時刻)
pub(super) fn seed() -> u128 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |elapsed| elapsed.as_nanos())
}

/// 既成のテーマの色を写したカスタムテーマ(macOS の SettingsModel.customTheme(from:) と同じ)．
/// 色は候補ウィンドウと同じ解き方で，今の画面の明暗の色にする
fn preset_theme(
    theme: &str,
    id: String,
    name: String,
    dark: bool,
) -> serde_json::Map<String, serde_json::Value> {
    use candidate_ui::theme::{Color, ResolvedTheme, SystemLook};
    let resolved = ResolvedTheme::resolve(
        theme,
        None,
        &SystemLook {
            dark,
            ..SystemLook::default()
        },
    );
    let hex = |color: Color| crate::themes::hex(color.red, color.green, color.blue);
    crate::themes::from_colors(
        id,
        name,
        theme,
        [
            ("surface", hex(resolved.surface)),
            ("text", hex(resolved.text)),
            ("textDetail", hex(resolved.text_detail)),
            ("textMuted", hex(resolved.text_muted)),
            ("selection", hex(resolved.selection)),
            ("selectionText", hex(resolved.selection_text)),
            ("correction", hex(resolved.correction)),
            ("line", hex(resolved.line)),
        ],
        // 角を丸めないテーマ(プラチナ・デスク)は 0 にする(macOS の customTheme(from:))
        if resolved.is_rounded() {
            f64::from(resolved.corner_radius)
        } else {
            0.0
        },
    )
}

/// 一度も同期していないときの時刻(macOS の SyncPage と同じ)
const NO_TIME: &str = "—";

/// 記号の一覧の 1 行(入力・記号・状態)．状態は無効と，既定から変えた・足した印
/// 品詞の欄の値(設定のファイルに書く名前)を通信の品詞にする．知らない値なら None(エンジンが名詞にする)
fn word_class(value: &str) -> Option<WordClass> {
    serde_json::from_value(serde_json::Value::String(value.to_string())).ok()
}

/// 表に出す品詞の名前．品詞の無い語(古いエンジンが返したもの)は名詞として出す
fn word_class_label(word_class: Option<WordClass>) -> &'static str {
    let value = word_class
        .and_then(|class| serde_json::to_value(class).ok())
        .and_then(|value| value.as_str().map(str::to_string))
        .unwrap_or_default();
    options::WORD_CLASSES
        .iter()
        .find(|(raw, _)| *raw == value)
        .or(options::WORD_CLASSES.first())
        .map_or("", |(_, label)| label)
}

fn symbol_row(item: &SymbolItem) -> Vec<String> {
    let origin = match item.origin {
        SymbolOrigin::Standard => None,
        SymbolOrigin::Changed => Some(features::CHANGED),
        SymbolOrigin::Added => Some(features::ADDED),
    };
    // 入力・記号・有効の印・タグ(変更あり・追加)．有効は表の「有効」の列，タグは記号の右に小さく出す(macOS と同じ)
    let enabled = if item.is_enabled {
        crate::pages::ENABLED_CELL
    } else {
        ""
    };
    vec![
        item.input.clone(),
        item.output.clone(),
        enabled.to_string(),
        origin.unwrap_or_default().to_string(),
    ]
}

fn symbol_invalid(kind: SymbolKind, limits: &crate::catalog::Limits) -> String {
    match kind {
        SymbolKind::Key => crate::strings::limited::invalid_symbol_key(limits),
        SymbolKind::Sequence => crate::strings::limited::invalid_symbol(limits),
        SymbolKind::Reading => crate::strings::limited::invalid_reading_symbol(limits),
    }
}

fn failed() -> After {
    After::Message {
        text: settings::SAVE_FAILED.into(),
        warning: true,
    }
}

/// エンジンがリンクしたファイルを読むのに時間がかかっていて，頼みを受けられなかった知らせ
fn linked_busy() -> After {
    After::Message {
        text: text::LINKED_BUSY.into(),
        warning: true,
    }
}
