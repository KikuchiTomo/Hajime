#![forbid(unsafe_code)]

//! 見本のエンジン(--offline)．エンジンにつながずに，見本の値(fixtures/sample.json)で設定の画面を開く．
//! 書いた値は覚えるだけで，設定のファイルにもエンジンにも届かない(画面の確かめと見本の撮影のため)．
//! 見本の値は core の既定値(Settings.swift・DefaultSettings.swift)を写したもので，既定値の出どころではない

use crate::engine::Engine;
use crate::store::Fields;
use ipc::{
    ContrastIssue, ContrastPair, DictionaryAddResult, DictionaryEntry, FileFailure, KeymapReport,
    LearnedEntry, LinkedDictionaryEditFailure, LinkedDictionaryInfo, PreviewWord, RequestBody,
    ResponseBody, SymbolItem, SymbolKind, SymbolOrigin, SymbolSaveResult, SyncGroupState,
    SyncStatus, WordClass,
};
use serde_json::Value;
use std::sync::Mutex;

const SOURCE: &str = include_str!("../fixtures/sample.json");

struct State {
    current: Fields,
    defaults: Fields,
    dictionary: Vec<DictionaryEntry>,
    learned: Vec<LearnedEntry>,
    symbol_keys: Vec<SymbolItem>,
    sequences: Vec<SymbolItem>,
    readings: Vec<SymbolItem>,
    usage: Fields,
    first_candidate_rate: Option<f64>,
    sync: SyncStatus,
    /// リンクしたファイルの一覧と，リンクできる数の上限(目録の値)
    linked: Vec<LinkedDictionaryInfo>,
    linked_limit: usize,
}

pub struct SampleEngine {
    state: Mutex<State>,
}

impl Default for SampleEngine {
    fn default() -> Self {
        Self::new()
    }
}

impl SampleEngine {
    pub fn new() -> Self {
        let source: Value = serde_json::from_str(SOURCE).unwrap_or(Value::Null);
        let object = |value: &Value| value.as_object().cloned().unwrap_or_default();
        let defaults = object(&source["defaults"]);
        let mut current = defaults.clone();
        current.extend(object(&source["changes"]));
        let extras = &source["extras"];
        let dictionary =
            serde_json::from_value(extras["userDictionary"].clone()).unwrap_or_default();
        let symbols = |kind: &str| -> Vec<SymbolItem> {
            extras["symbols"][kind]
                .as_array()
                .map(|rows| rows.iter().filter_map(symbol).collect())
                .unwrap_or_default()
        };
        let sync = serde_json::from_value(extras["sync"].clone()).unwrap_or(SyncStatus {
            is_enabled: false,
            folder_path: None,
            folder_name: None,
            groups: Vec::new(),
            local_fields: Vec::new(),
            last_synced_at: None,
            is_syncing: false,
            problem: None,
        });
        Self {
            state: Mutex::new(State {
                current,
                defaults,
                dictionary,
                learned: serde_json::from_value(extras["learned"].clone()).unwrap_or_default(),
                symbol_keys: symbols("key"),
                sequences: symbols("sequence"),
                readings: symbols("reading"),
                usage: object(&extras["usage"]["values"]),
                first_candidate_rate: extras["usage"]["firstCandidateRate"].as_f64(),
                sync,
                linked: serde_json::from_value(extras["linkedDictionaries"].clone())
                    .unwrap_or_default(),
                linked_limit: crate::catalog::Catalog::load()
                    .map_or(0, |catalog| catalog.limits.linked_dictionaries),
            }),
        }
    }
}

/// 見本の記号の行(入力・記号・有効か・出どころ)
fn symbol(row: &Value) -> Option<SymbolItem> {
    Some(SymbolItem {
        input: row[0].as_str()?.to_string(),
        output: row[1].as_str()?.to_string(),
        is_enabled: row[2].as_bool()?,
        origin: match row[3].as_str()? {
            "changed" => SymbolOrigin::Changed,
            "added" => SymbolOrigin::Added,
            _ => SymbolOrigin::Standard,
        },
    })
}

fn fields(values: &Fields) -> ResponseBody {
    ResponseBody::SettingsFields {
        values: serde_json::to_string(values).unwrap_or_default(),
    }
}

fn pick(source: &Fields, names: &[String]) -> Fields {
    names
        .iter()
        .map(|name| {
            (
                name.clone(),
                source.get(name).cloned().unwrap_or(Value::Null),
            )
        })
        .collect()
}

impl Engine for SampleEngine {
    fn request(&self, body: RequestBody) -> Option<ResponseBody> {
        let mut state = self.state.lock().ok()?;
        let state = &mut *state;
        Some(match body {
            RequestBody::ReadSettingsFields { names, defaults } => {
                let source = if defaults {
                    &state.defaults
                } else {
                    &state.current
                };
                fields(&pick(source, &names))
            }
            RequestBody::WriteSettingsFields { values } => {
                let values: Fields = serde_json::from_str(&values).ok()?;
                state.current.extend(values.clone());
                fields(&values)
            }
            RequestBody::ReadKeymapPreset { .. } => {
                fields(&pick(&state.defaults, &["keymap".to_string()]))
            }
            // 見本でも，同じ状態・同じキーの行は下の行が使われ，上の行は使われない(画面で行の印を確かめるため)．
            // 確定・取り消しのキーが無ければ知らせる(「既定のキーを追加」を確かめるため)
            RequestBody::CheckKeymap { values } => ResponseBody::KeymapReport {
                report: KeymapReport {
                    rows: hidden_rows(&values),
                    missing: missing_essentials(&values),
                },
            },
            RequestBody::CheckCustomTheme { theme } => ResponseBody::ThemeReport {
                issues: serde_json::from_str(&theme)
                    .map(|theme| contrast_issues(&theme))
                    .unwrap_or_default(),
            },
            RequestBody::ReadUsage => ResponseBody::Usage {
                values: serde_json::to_string(&state.usage).unwrap_or_default(),
                first_candidate_rate: state.first_candidate_rate,
            },
            RequestBody::ResetUsage => {
                state.usage.clear();
                state.first_candidate_rate = None;
                ResponseBody::Done
            }
            RequestBody::ResetLearning | RequestBody::ResetPaletteHistory => ResponseBody::Done,
            RequestBody::PreviewLanguage { text, .. } => ResponseBody::LanguagePreview {
                words: text
                    .split_whitespace()
                    .map(|word| PreviewWord {
                        typed: word.to_string(),
                        shown: word.to_string(),
                        language: "english".to_string(),
                    })
                    .collect(),
            },
            // 見本では {text} と {reading} だけを差し込む(ほかの書き方はエンジンが置き換える)
            RequestBody::PreviewMacros {
                text,
                reading,
                pattern,
            } => {
                let (word, reading) = if text.trim().is_empty() {
                    ("東京", "とうきょう")
                } else {
                    (text.trim(), reading.trim())
                };
                let apply = |form: &str| form.replace("{text}", word).replace("{reading}", reading);
                let results = match pattern {
                    Some(pattern) => vec![apply(&pattern)],
                    None => state
                        .current
                        .get("macros")
                        .and_then(Value::as_array)
                        .into_iter()
                        .flatten()
                        .filter(|macro_| macro_["isEnabled"].as_bool().unwrap_or(true))
                        .filter_map(|macro_| macro_["pattern"].as_str().map(apply))
                        .collect(),
                };
                ResponseBody::MacroPreview { results }
            }
            RequestBody::ReadLearned { offset, .. } => {
                let start = (offset as usize).min(state.learned.len());
                ResponseBody::Learned {
                    entries: state.learned[start..].to_vec(),
                    total: u32::try_from(state.learned.len()).unwrap_or(u32::MAX),
                }
            }
            RequestBody::RemoveLearned { entries } => {
                state.learned.retain(|entry| !entries.contains(entry));
                ResponseBody::Done
            }
            RequestBody::ReadUserDictionary { offset, limit } => {
                let start = (offset as usize).min(state.dictionary.len());
                let end = start
                    .saturating_add(limit as usize)
                    .min(state.dictionary.len());
                ResponseBody::UserDictionary {
                    entries: state.dictionary[start..end].to_vec(),
                    total: u32::try_from(state.dictionary.len()).unwrap_or(u32::MAX),
                }
            }
            // エンジンと同じく，読みと単語の組で 1 語とみなし，同じ組を別の品詞で足すと品詞を書き換える
            RequestBody::AddUserDictionaryEntry { mut entry } => {
                entry.word_class = entry.word_class.or(Some(WordClass::Noun));
                let same = state.dictionary.iter_mut().find(|existing| {
                    existing.reading == entry.reading && existing.word == entry.word
                });
                let result = match same {
                    Some(existing) if *existing == entry => DictionaryAddResult::AlreadyRegistered,
                    Some(existing) => {
                        existing.word_class = entry.word_class;
                        existing.comment = entry.comment;
                        DictionaryAddResult::Added
                    }
                    None => {
                        state.dictionary.push(entry);
                        DictionaryAddResult::Added
                    }
                };
                ResponseBody::DictionaryAdded { result }
            }
            RequestBody::RemoveUserDictionaryEntry { entry } => {
                state.dictionary.retain(|existing| {
                    existing.reading != entry.reading || existing.word != entry.word
                });
                ResponseBody::Done
            }
            RequestBody::ReadSymbolItems { kind } => ResponseBody::SymbolItems {
                items: symbols(state, kind).clone(),
            },
            RequestBody::SaveSymbolRule {
                kind,
                input,
                output,
                is_enabled,
                replacing,
            } => {
                let items = symbols(state, kind);
                let key = replacing.unwrap_or_else(|| input.clone());
                let origin = match items.iter().find(|item| item.input == key) {
                    Some(item) if item.origin == SymbolOrigin::Added => SymbolOrigin::Added,
                    Some(_) => SymbolOrigin::Changed,
                    None => SymbolOrigin::Added,
                };
                items.retain(|item| item.input != key);
                items.push(SymbolItem {
                    input,
                    output,
                    is_enabled,
                    origin,
                });
                ResponseBody::SymbolSaved {
                    result: SymbolSaveResult::Saved,
                }
            }
            RequestBody::RemoveSymbolRules { kind, inputs } => {
                symbols(state, kind).retain(|item| !inputs.contains(&item.input));
                ResponseBody::Done
            }
            RequestBody::ReadSync | RequestBody::SyncNow => ResponseBody::SyncStatus {
                status: state.sync.clone(),
            },
            RequestBody::ReadTargets => ResponseBody::Targets { targets: vec![] },
            RequestBody::ReadLinkedDictionaries | RequestBody::ReloadLinkedDictionaries => {
                linked(state)
            }
            // 見本ではファイルを読まない(まだ読んでいないファイルとして一覧に足す)
            RequestBody::AddLinkedDictionary { path } => {
                if state.linked.iter().any(|entry| entry.path == path) {
                    linked_failed(LinkedDictionaryEditFailure::AlreadyLinked)
                } else if state.linked.len() >= state.linked_limit {
                    linked_failed(LinkedDictionaryEditFailure::TooMany)
                } else {
                    let id = format!("sample-{path}");
                    state.linked.push(LinkedDictionaryInfo {
                        id,
                        path,
                        is_enabled: true,
                        entry_count: 0,
                        skipped_line_count: 0,
                        last_read_at: None,
                        failure: None,
                    });
                    linked(state)
                }
            }
            RequestBody::RemoveLinkedDictionary { id } => {
                if state.linked.iter().any(|entry| entry.id == id) {
                    state.linked.retain(|entry| entry.id != id);
                    linked(state)
                } else {
                    linked_failed(LinkedDictionaryEditFailure::UnknownDictionary)
                }
            }
            RequestBody::SetLinkedDictionaryEnabled { id, enabled } => {
                match state.linked.iter_mut().find(|entry| entry.id == id) {
                    Some(entry) => {
                        entry.is_enabled = enabled;
                        linked(state)
                    }
                    None => linked_failed(LinkedDictionaryEditFailure::UnknownDictionary),
                }
            }
            RequestBody::SetSyncEnabled { enabled } => {
                state.sync.is_enabled = enabled;
                ResponseBody::SyncStatus {
                    status: state.sync.clone(),
                }
            }
            RequestBody::SetSyncScope { group, scope } => {
                if let Some(entry) = state
                    .sync
                    .groups
                    .iter_mut()
                    .find(|entry| entry.group == group)
                {
                    entry.scope = scope;
                } else {
                    state.sync.groups.push(SyncGroupState {
                        group,
                        scope,
                        fields: Vec::new(),
                    });
                }
                ResponseBody::SyncStatus {
                    status: state.sync.clone(),
                }
            }
            RequestBody::SetSyncLocalField { field, is_local } => {
                state
                    .sync
                    .local_fields
                    .retain(|existing| *existing != field);
                if is_local {
                    state.sync.local_fields.push(field);
                }
                ResponseBody::SyncStatus {
                    status: state.sync.clone(),
                }
            }
            // 見本では単語の登録を頼まれない(登録の欄は空のまま開く)
            RequestBody::TakeWordRegistration => ResponseBody::WordRegistration {
                word: None,
                reading: None,
            },
            // 見本では追加の語彙を入れない(状態だけを出す)
            RequestBody::ReadExtraVocabulary | RequestBody::RemoveExtraVocabulary => {
                ResponseBody::ExtraVocabulary {
                    info: ipc::ExtraVocabularyInfo {
                        state: ipc::ExtraVocabularyState::NotInstalled,
                        version: String::new(),
                        file_name: String::new(),
                        word_count: 0,
                    },
                }
            }
            RequestBody::InstallExtraVocabulary { .. } => ResponseBody::FileFailed {
                reason: FileFailure::NotVocabulary,
            },
            // 辞書は見本の一覧から消すだけ(索引のファイルは無い)
            RequestBody::RemoveDictionary { id } => {
                remove_dictionary(state, "importedDictionaries", &id)
            }
            RequestBody::RemoveAssociationDictionary { id } => {
                remove_dictionary(state, "associationDictionaries", &id)
            }
            // 辞書の取り込みは見本ではファイルを読まない(読めなかったことにする)
            RequestBody::ImportDictionary { .. }
            | RequestBody::ImportAssociationDictionary { .. } => ResponseBody::FileFailed {
                reason: FileFailure::Unreadable,
            },
            // ファイルの読み書きは見本では行わない(何も変えずに済んだことにする)
            RequestBody::ImportRuleList { .. }
            | RequestBody::ImportProfileRules { .. }
            | RequestBody::ImportUserDictionary { .. }
            | RequestBody::ImportSettings { .. } => ResponseBody::Imported {
                added: 0,
                skipped: 0,
                note: None,
            },
            _ => ResponseBody::Done,
        })
    }
}

/// 見本のリンクしたファイルの一覧
fn linked(state: &State) -> ResponseBody {
    ResponseBody::LinkedDictionaries {
        dictionaries: state.linked.clone(),
        limit: u32::try_from(state.linked_limit).unwrap_or(u32::MAX),
    }
}

fn linked_failed(reason: LinkedDictionaryEditFailure) -> ResponseBody {
    ResponseBody::LinkedDictionaryFailed { reason }
}

/// 見本の辞書の一覧(path)から id の辞書を外す
fn remove_dictionary(state: &mut State, path: &str, id: &str) -> ResponseBody {
    let Some(Value::Array(list)) = state.current.get_mut(path) else {
        return ResponseBody::FileFailed {
            reason: FileFailure::UnknownDictionary,
        };
    };
    let before = list.len();
    list.retain(|element| element.get("id").and_then(Value::as_str) != Some(id));
    if list.len() == before {
        return ResponseBody::FileFailed {
            reason: FileFailure::UnknownDictionary,
        };
    }
    ResponseBody::Done
}

/// カスタムテーマの読みにくい組み合わせ(core の CustomTheme.lowContrastPairs を写したもの．見本の画面で印を確かめる)
fn contrast_issues(theme: &Value) -> Vec<ContrastIssue> {
    /// DefaultSettings.minimumTextContrast と minimumMarkContrast
    const TEXT: f64 = 4.5;
    const MARK: f64 = 3.0;
    let luminance = |name: &str| {
        let (red, green, blue) = crate::themes::rgb(theme.get(name)?.as_str()?)?;
        let linear = |channel: u8| {
            let value = f64::from(channel) / 255.0;
            if value <= 0.04045 {
                value / 12.92
            } else {
                ((value + 0.055) / 1.055).powf(2.4)
            }
        };
        Some(0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue))
    };
    let ratio = |front: &str, back: &str| {
        let (a, b) = (luminance(front)?, luminance(back)?);
        Some((a.max(b) + 0.05) / (a.min(b) + 0.05))
    };
    [
        (ContrastPair::Text, "text", "surface", TEXT),
        (ContrastPair::TextDetail, "textDetail", "surface", TEXT),
        (ContrastPair::TextMuted, "textMuted", "surface", TEXT),
        (
            ContrastPair::SelectionText,
            "selectionText",
            "selection",
            TEXT,
        ),
        (ContrastPair::Correction, "correction", "surface", MARK),
    ]
    .into_iter()
    .filter_map(|(pair, front, back, minimum)| {
        let ratio = ratio(front, back)?;
        (ratio < minimum).then_some(ContrastIssue {
            pair,
            ratio,
            minimum,
        })
    })
    .collect()
}

fn symbols(state: &mut State, kind: SymbolKind) -> &mut Vec<SymbolItem> {
    match kind {
        SymbolKind::Key => &mut state.symbol_keys,
        SymbolKind::Sequence => &mut state.sequences,
        SymbolKind::Reading => &mut state.readings,
    }
}

/// 同じ状態・同じキーの行のうち，下に同じ行がある行(使われない行)
/// 確定・取り消しのキーが無い状態とコマンド(core の Keymap.missingEssentials)．
/// 見本なので，同じキーのほかの行に負けるかは見ず，その状態か いつでも の行があればキーがあるとみなす．
/// 変換中の取り消しは，直前の変更の取り消しのキーがあれば足りる
fn missing_essentials(values: &str) -> Vec<ipc::KeymapMissing> {
    let rows = serde_json::from_str::<Fields>(values)
        .ok()
        .and_then(|fields| fields.get("keymap").and_then(Value::as_array).cloned())
        .unwrap_or_default();
    let has = |state: &str, command: &str| {
        rows.iter().any(|row| {
            let text = |name: &str| row.get(name).and_then(Value::as_str).unwrap_or("");
            (text("state") == state || text("state") == "anywhere") && text("command") == command
        })
    };
    let mut missing = Vec::new();
    for state in ["composing", "converting"] {
        for command in ["commit", "cancel"] {
            let substitutes: &[&str] = if state == "converting" && command == "cancel" {
                &["cancel", "undoConversionEdit"]
            } else {
                &[command]
            };
            if !substitutes.iter().any(|substitute| has(state, substitute)) {
                missing.push(ipc::KeymapMissing {
                    state: state.to_string(),
                    command: command.to_string(),
                });
            }
        }
    }
    missing
}

fn hidden_rows(values: &str) -> Vec<ipc::KeymapRowIssue> {
    let keymap: Vec<(String, String)> = serde_json::from_str::<Fields>(values)
        .ok()
        .and_then(|fields| fields.get("keymap").and_then(Value::as_array).cloned())
        .unwrap_or_default()
        .iter()
        .map(|row| {
            let text = |name: &str| {
                row.get(name)
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string()
            };
            (text("state"), text("key"))
        })
        .collect();
    keymap
        .iter()
        .enumerate()
        .filter_map(|(index, row)| {
            let winners: Vec<u32> = keymap
                .iter()
                .enumerate()
                .skip(index + 1)
                .filter(|(_, other)| *other == row)
                .filter_map(|(winner, _)| u32::try_from(winner).ok())
                .collect();
            (!winners.is_empty()).then(|| ipc::KeymapRowIssue {
                row: u32::try_from(index).unwrap_or(u32::MAX),
                hidden_by: winners,
                hidden_states: Vec::new(),
                blocks_typing: false,
            })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::engine::EngineStore;
    use crate::store::SettingsStore;

    #[test]
    fn 見本の値には設定のファイルの項目がすべてある() {
        let catalog = crate::catalog::Catalog::load().unwrap();
        let store = EngineStore::new(SampleEngine::new());
        let defaults = store.read(&catalog.fields, true).unwrap();
        for name in &catalog.fields {
            assert!(
                defaults
                    .get(name)
                    .is_some_and(|value| !value.is_null() || name == "customThemeID"),
                "{name}"
            );
        }
    }

    #[test]
    fn 書いた値を覚えて読み返す() {
        let store = EngineStore::new(SampleEngine::new());
        let mut values = Fields::new();
        values.insert("liveConversion".into(), Value::Bool(false));
        store.write(&values).unwrap();
        let read = store.read(&["liveConversion".to_string()], false).unwrap();
        assert_eq!(read["liveConversion"], Value::Bool(false));
        let defaults = store.read(&["liveConversion".to_string()], true).unwrap();
        assert_eq!(defaults["liveConversion"], Value::Bool(true));
        assert!(!store.read_user_dictionary().unwrap().is_empty());
        assert_eq!(store.take_word_registration(), Ok(None));
        assert!(!store
            .read_symbol_items(SymbolKind::Reading)
            .unwrap()
            .is_empty());
    }

    #[test]
    fn 見本のリンクしたファイルを足して切り替えて外す() {
        use crate::engine::LinkedOutcome;
        let store = EngineStore::new(SampleEngine::new());
        let list = |outcome: Result<LinkedOutcome, _>| match outcome {
            Ok(LinkedOutcome::List {
                dictionaries,
                limit,
            }) => (dictionaries, limit),
            other => panic!("一覧が返らない: {other:?}"),
        };
        let (before, limit) = list(store.read_linked_dictionaries());
        assert_eq!(before.len(), 2);
        assert_eq!(
            limit,
            crate::catalog::Catalog::load()
                .unwrap()
                .limits
                .linked_dictionaries
        );
        let path = "C:\\words\\new.tsv".to_string();
        let (added, _) =
            list(store.linked(RequestBody::AddLinkedDictionary { path: path.clone() }));
        assert_eq!(added.len(), 3);
        assert_eq!(added[2].path, path);
        assert_eq!(
            store.linked(RequestBody::AddLinkedDictionary { path }),
            Ok(LinkedOutcome::Failed(
                LinkedDictionaryEditFailure::AlreadyLinked
            ))
        );
        let id = added[2].id.clone();
        let (disabled, _) = list(store.linked(RequestBody::SetLinkedDictionaryEnabled {
            id: id.clone(),
            enabled: false,
        }));
        assert!(!disabled[2].is_enabled);
        let (removed, _) =
            list(store.linked(RequestBody::RemoveLinkedDictionary { id: id.clone() }));
        assert_eq!(removed, before);
        assert_eq!(
            store.linked(RequestBody::RemoveLinkedDictionary { id }),
            Ok(LinkedOutcome::Failed(
                LinkedDictionaryEditFailure::UnknownDictionary
            ))
        );
        // 上限までリンクしたら断る
        for index in before.len()..limit {
            list(store.linked(RequestBody::AddLinkedDictionary {
                path: format!("C:\\words\\{index}.tsv"),
            }));
        }
        assert_eq!(
            store.linked(RequestBody::AddLinkedDictionary {
                path: "C:\\words\\over.tsv".into()
            }),
            Ok(LinkedOutcome::Failed(LinkedDictionaryEditFailure::TooMany))
        );
    }

    #[test]
    fn 見本の辞書を一覧から消す() {
        use crate::engine::FileOutcome;
        use crate::pages::DictionaryList;
        let store = EngineStore::new(SampleEngine::new());
        let path = "importedDictionaries".to_string();
        let count = |store: &EngineStore<SampleEngine>| {
            let values = store.read(std::slice::from_ref(&path), false).unwrap();
            crate::dictionaries::entries(DictionaryList::Imported, values.get(&path)).len()
        };
        let before = count(&store);
        assert!(before >= 2);
        let id = "D0000000-0000-0000-0000-000000000002".to_string();
        assert_eq!(
            store.remove_dictionary(DictionaryList::Imported, id.clone()),
            Ok(FileOutcome::Done)
        );
        assert_eq!(count(&store), before - 1);
        assert_eq!(
            store.remove_dictionary(DictionaryList::Imported, id),
            Ok(FileOutcome::Failed(FileFailure::UnknownDictionary))
        );
        assert_eq!(
            store.import_dictionary(DictionaryList::Imported, "C:\\a.txt".into(), None),
            Ok(FileOutcome::Failed(FileFailure::Unreadable))
        );
    }

    #[test]
    fn 見本のエンジンも読みにくいカスタムテーマを知らせる() {
        let store = EngineStore::new(SampleEngine::new());
        let theme = serde_json::json!({
            "surface": "#FFFFFF", "text": "#000000", "textMuted": "#B0B0B0",
            "selection": "#0A84FF", "selectionText": "#FFFFFF", "correction": "#FF2D55", "line": "#CCCCCC"
        });
        let issues = store.check_custom_theme(&theme).unwrap();
        let pairs: Vec<ContrastPair> = issues.iter().map(|issue| issue.pair).collect();
        assert_eq!(
            pairs,
            vec![ContrastPair::TextMuted, ContrastPair::SelectionText]
        );
        assert!(issues[0].ratio < issues[0].minimum);
    }

    #[test]
    fn 確定と取り消しのキーが無ければ知らせる() {
        let store = EngineStore::new(SampleEngine::new());
        let keymap = store.read(&["keymap".to_string()], true).unwrap()["keymap"].clone();
        let mut values = Fields::new();
        values.insert("keymap".into(), keymap.clone());
        assert!(store.check_keymap(&values).unwrap().missing.is_empty());
        let without_commit: Vec<Value> = keymap
            .as_array()
            .unwrap()
            .iter()
            .filter(|row| row["command"] != "commit")
            .cloned()
            .collect();
        values.insert("keymap".into(), Value::Array(without_commit.clone()));
        let missing = store.check_keymap(&values).unwrap().missing;
        let pairs: Vec<(&str, &str)> = missing
            .iter()
            .map(|item| (item.state.as_str(), item.command.as_str()))
            .collect();
        assert_eq!(pairs, [("composing", "commit"), ("converting", "commit")]);
        // 標準の表のキーを足すと知らせは消える(設定の画面の「既定のキーを追加」)
        let standard = store.read_keymap_preset("standard").unwrap()["keymap"].clone();
        let added =
            crate::keys::with_missing(&Value::Array(without_commit), &missing, &standard).unwrap();
        values.insert("keymap".into(), added);
        assert!(store.check_keymap(&values).unwrap().missing.is_empty());
    }

    #[test]
    fn 同じ状態と同じキーの上の行は使われない() {
        let values = serde_json::json!({"keymap": [
            {"state": "idle", "key": "Ctrl k", "command": "a"},
            {"state": "composing", "key": "Ctrl k", "command": "b"},
            {"state": "idle", "key": "Ctrl k", "command": "c"},
        ]})
        .to_string();
        let rows = super::hidden_rows(&values);
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].row, 0);
        assert_eq!(rows[0].hidden_by, vec![2]);
    }
}
