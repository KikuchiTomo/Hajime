#![forbid(unsafe_code)]

//! ファイルの読み込みと書き出し(macOS の SettingsWindowController の importRuleList などと同じ操作)．
//! 画面はファイルを選ぶだけで，読み書きはエンジンが行う(設定の形と上限をエンジンだけが知るため)

use crate::catalog::Catalog;
use crate::strings::{keys, more, settings, windows};
use ipc::{FileFailure, RequestBody, RuleList};
use std::borrow::Cow;

/// ファイルとやり取りする操作
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileTask {
    ImportSettings,
    ExportSettings,
    ImportUserDictionary,
    ExportUserDictionary,
    ImportProfileRules,
    ExportProfileRules,
    ImportRuleList(RuleList),
    ExportRuleList(RuleList),
    /// キー設定の表のファイル(読み込みは中身を確かめてから置き換える)
    ImportKeymap,
    ExportKeymap,
}

/// ファイルを選ぶウィンドウに出す種類(名前と，「;」で区切った拡張子の型)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FileFilter {
    pub name: &'static str,
    pub pattern: &'static str,
}

const JSON: FileFilter = FileFilter {
    name: windows::JSON_FILES,
    pattern: "*.json",
};
/// アプリの実行ファイル(除外設定のアプリを選んで足す)
pub const APP_FILTER: FileFilter = FileFilter {
    name: windows::APP_FILES,
    pattern: APP_PATTERN,
};
#[cfg(not(target_os = "linux"))]
const APP_PATTERN: &str = "*.exe";
/// Linux の実行ファイルには決まった拡張子が無いので，すべてのファイルから選ぶ
#[cfg(target_os = "linux")]
const APP_PATTERN: &str = "*";

/// 辞書と一覧のテキストのファイル
pub const TEXT_FILTER: FileFilter = TEXT;

/// 追加の語彙の配布物
pub const VOCABULARY_FILTER: FileFilter = FileFilter {
    name: windows::VOCABULARY_FILES,
    pattern: "*.tar.gz;*.gz",
};

const TEXT: FileFilter = FileFilter {
    name: windows::TEXT_FILES,
    pattern: "*.txt;*.tsv;*.csv",
};
/// 配列の表のファイル(ローマ字テーブルの読み込み．やまぶき R の .yab も選べる)
const LAYOUT: FileFilter = FileFilter {
    name: windows::LAYOUT_FILES,
    pattern: "*.txt;*.tsv;*.csv;*.yab",
};
const CSV: FileFilter = FileFilter {
    name: windows::CSV_FILES,
    pattern: "*.csv;*.txt",
};

impl FileTask {
    /// 読み込む(開くウィンドウ)なら true，書き出す(保存のウィンドウ)なら false
    pub fn is_import(self) -> bool {
        matches!(
            self,
            FileTask::ImportSettings
                | FileTask::ImportUserDictionary
                | FileTask::ImportProfileRules
                | FileTask::ImportRuleList(_)
                | FileTask::ImportKeymap
        )
    }

    pub fn filter(self) -> FileFilter {
        match self {
            FileTask::ImportSettings | FileTask::ExportSettings => JSON,
            FileTask::ImportProfileRules | FileTask::ExportProfileRules => CSV,
            FileTask::ImportRuleList(RuleList::RomajiTable) => LAYOUT,
            // キー設定のファイルは拡張子がさまざま(.txt・.tsv・.csv)
            FileTask::ImportKeymap | FileTask::ExportKeymap => TEXT,
            _ => TEXT,
        }
    }

    /// 書き出すときの既定のファイルの名前(読み込みでは空)
    pub fn default_name(self, catalog: &Catalog) -> String {
        match self {
            FileTask::ExportSettings => more::EXPORT_SETTINGS_FILE_NAME.to_string(),
            FileTask::ExportUserDictionary => settings::EXPORT_FILE_NAME.to_string(),
            FileTask::ExportProfileRules => more::EXPORT_CSV_FILE_NAME.to_string(),
            FileTask::ExportRuleList(list) => catalog.export_file_name(list).unwrap_or_default(),
            FileTask::ExportKeymap => keys::EXPORT_FILE_NAME.to_string(),
            _ => String::new(),
        }
    }

    /// エンジンに頼む要求
    pub fn request(self, path: String) -> RequestBody {
        match self {
            FileTask::ImportSettings => RequestBody::ImportSettings { path },
            FileTask::ExportSettings => RequestBody::ExportSettings { path },
            FileTask::ImportUserDictionary => RequestBody::ImportUserDictionary { path },
            FileTask::ExportUserDictionary => RequestBody::ExportUserDictionary { path },
            FileTask::ImportProfileRules => RequestBody::ImportProfileRules { path },
            FileTask::ExportProfileRules => RequestBody::ExportProfileRules { path },
            FileTask::ImportRuleList(list) => RequestBody::ImportRuleList { list, path },
            FileTask::ExportRuleList(list) => RequestBody::ExportRuleList { list, path },
            FileTask::ImportKeymap => RequestBody::ReadKeymapFile { path },
            FileTask::ExportKeymap => RequestBody::ExportKeymap { path },
        }
    }

    /// 読み込めた件数の知らせ．ローマ字テーブルは置き換えるので，読み込んだ行と飛ばした行(skipped)の数を知らせる
    pub fn imported(self, added: u32, skipped: u32, note: Option<&str>) -> String {
        match self {
            FileTask::ImportUserDictionary => settings::imported(added),
            FileTask::ImportRuleList(RuleList::RomajiTable) => {
                settings::romaji_table_imported(added, skipped, note)
            }
            _ => more::imported_rules(added),
        }
    }

    /// 終わったときの知らせ(件数の無いもの)．無ければ知らせない
    pub fn done(self) -> Option<&'static str> {
        match self {
            FileTask::ImportSettings => Some(more::SETTINGS_IMPORTED),
            // 書き出せたことが分かるよう知らせる(macOS の exportSettings と同じ)
            FileTask::ExportSettings => Some(more::SETTINGS_EXPORTED),
            _ => None,
        }
    }

    /// できなかった理由ごとの知らせ．ローマ字テーブルの読み込みは，読み込める行が無い・大きすぎるを分けて知らせる
    pub fn failed_because(self, reason: FileFailure, catalog: &Catalog) -> Cow<'static, str> {
        match (self, reason) {
            (FileTask::ImportRuleList(RuleList::RomajiTable), FileFailure::Empty) => {
                settings::ROMAJI_TABLE_IMPORT_EMPTY.into()
            }
            (FileTask::ImportRuleList(RuleList::RomajiTable), FileFailure::TooLarge) => {
                settings::rule_list_too_large(&catalog.limits).into()
            }
            _ => self.failed().into(),
        }
    }

    /// できなかったときの知らせ
    pub fn failed(self) -> &'static str {
        match self {
            FileTask::ImportSettings => more::SETTINGS_IMPORT_FAILED,
            FileTask::ExportSettings => more::SETTINGS_EXPORT_FAILED,
            FileTask::ImportProfileRules => more::CSV_FAILED,
            FileTask::ImportKeymap => keys::IMPORT_FILE_FAILED,
            task if task.is_import() => settings::IMPORT_FAILED,
            _ => settings::EXPORT_FAILED,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 読み込みと書き出しを見分けて要求にする() {
        let task = FileTask::ImportRuleList(RuleList::Romaji);
        assert!(task.is_import());
        assert!(!FileTask::ExportSettings.is_import());
        assert_eq!(
            task.request("C:\\a.tsv".into()),
            RequestBody::ImportRuleList {
                list: RuleList::Romaji,
                path: "C:\\a.tsv".into()
            }
        );
    }

    #[test]
    fn 書き出しの既定の名前は目録と文言から決める() {
        let catalog = Catalog::load().unwrap();
        assert_eq!(
            FileTask::ExportRuleList(RuleList::Romaji).default_name(&catalog),
            "romaji.tsv"
        );
        assert_eq!(
            FileTask::ExportSettings.default_name(&catalog),
            more::EXPORT_SETTINGS_FILE_NAME
        );
        assert!(FileTask::ImportSettings.default_name(&catalog).is_empty());
    }

    #[test]
    fn キー設定のファイルは読み込みで中身を確かめ_書き出しの名前を決める() {
        let catalog = Catalog::load().unwrap();
        assert!(FileTask::ImportKeymap.is_import());
        assert!(!FileTask::ExportKeymap.is_import());
        assert_eq!(
            FileTask::ImportKeymap.request("C:\\k.tsv".into()),
            RequestBody::ReadKeymapFile {
                path: "C:\\k.tsv".into()
            }
        );
        assert_eq!(
            FileTask::ExportKeymap.request("C:\\k.tsv".into()),
            RequestBody::ExportKeymap {
                path: "C:\\k.tsv".into()
            }
        );
        assert_eq!(FileTask::ExportKeymap.default_name(&catalog), "keymap.tsv");
        assert_eq!(FileTask::ImportKeymap.failed(), keys::IMPORT_FILE_FAILED);
    }

    #[test]
    fn 設定を書き出せたら知らせる() {
        assert_eq!(
            FileTask::ExportSettings.done(),
            Some(more::SETTINGS_EXPORTED)
        );
        assert_eq!(
            FileTask::ImportSettings.done(),
            Some(more::SETTINGS_IMPORTED)
        );
    }

    #[test]
    fn 失敗の知らせを操作ごとに選ぶ() {
        assert_eq!(
            FileTask::ImportSettings.failed(),
            more::SETTINGS_IMPORT_FAILED
        );
        assert_eq!(
            FileTask::ExportUserDictionary.failed(),
            settings::EXPORT_FAILED
        );
        assert_eq!(
            FileTask::ImportRuleList(RuleList::Exceptions).failed(),
            settings::IMPORT_FAILED
        );
        assert_eq!(
            FileTask::ImportUserDictionary.imported(3, 0, None),
            "3 単語を追加しました"
        );
        assert_eq!(
            FileTask::ImportProfileRules.imported(2, 1, None),
            "2 件を追加しました"
        );
    }

    #[test]
    fn ローマ字テーブルの読み込みは行の数と理由を知らせる() {
        let catalog = Catalog::load().unwrap();
        let task = FileTask::ImportRuleList(RuleList::RomajiTable);
        assert_eq!(task.imported(1200, 0, None), "1,200 行を読み込みました");
        assert_eq!(
            task.imported(3, 2, None),
            "3 行を読み込みました(2 行は形式が合わないためスキップ)"
        );
        // 飛ばした行の理由が付いてくるときは，その理由を知らせる
        assert_eq!(
            task.imported(
                120,
                4,
                Some("操作キーなどの指定で，文字を出す行ではない 3 行，対応していない節 1 行")
            ),
            "120 行を読み込みました(4 行はスキップ: 操作キーなどの指定で，文字を出す行ではない 3 行，対応していない節 1 行)"
        );
        assert_eq!(
            task.failed_because(FileFailure::Empty, &catalog),
            settings::ROMAJI_TABLE_IMPORT_EMPTY
        );
        assert_eq!(
            task.failed_because(FileFailure::TooLarge, &catalog),
            format!(
                "ファイルが大きすぎます(上限 {} MB)",
                catalog.limits.rule_list_file_bytes / (1024 * 1024)
            )
        );
        // ほかの理由と，ほかの一覧はいつもの知らせ
        assert_eq!(
            task.failed_because(FileFailure::Unreadable, &catalog),
            settings::IMPORT_FAILED
        );
        assert_eq!(
            FileTask::ImportRuleList(RuleList::Romaji).failed_because(FileFailure::Empty, &catalog),
            settings::IMPORT_FAILED
        );
    }
}
