#![forbid(unsafe_code)]

//! 設定の項目の名前と，値の範囲・上限．core の DefaultSettings から作った写し(protocol/settings-catalog.json)を読む．
//! 既定値は写さず，エンジンに頼んで読む

use serde::Deserialize;

const SOURCE: &str = include_str!("../../../../../protocol/settings-catalog.json");

/// 値を選べる範囲(下限と上限)
#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
pub struct Range(pub f64, pub f64);

impl Range {
    pub fn lower(&self) -> f64 {
        self.0
    }

    pub fn upper(&self) -> f64 {
        self.1
    }

    pub fn clamp(&self, value: f64) -> f64 {
        value.clamp(self.0, self.1)
    }
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Ranges {
    pub candidates_per_page: Range,
    pub candidate_grid_columns: Range,
    pub live_conversion_delay: Range,
    pub live_conversion_skip_length: Range,
    pub suggestion_skip_count: Range,
    pub english_skip_length: Range,
    pub correction_delay: Range,
    pub rereading_delay: Range,
    pub prediction_delay: Range,
    pub review_correction_timeout: Range,
    pub late_correction_timeout: Range,
    pub mode_indicator_duration: Range,
    pub candidate_font_size: Range,
    pub custom_theme_corner_radius: Range,
    pub association_limit: Range,
    pub thumb_shift_window: Range,
    pub meaning_sense_limit: Range,
    pub branch_segments_per_group: Range,
    pub branch_shrink_delay: Range,
    pub emoji_candidate_position: Range,
    pub emoji_candidate_count: Range,
    pub common_english_word_position: Range,
    pub other_english_word_position: Range,
    pub other_english_word_minimum_length: Range,
    pub palette_columns: Range,
    pub palette_rows: Range,
    pub palette_cell_size: Range,
    pub palette_scale: Range,
    pub palette_frequent_rows: Range,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Limits {
    pub settings_file_bytes: u64,
    pub usage_file_bytes: u64,
    pub rule_list_file_bytes: u64,
    pub user_dictionary_file_bytes: u64,
    pub profile_rule_file_bytes: u64,
    pub romaji_keys_length: usize,
    pub romaji_kana_length: usize,
    pub romaji_rules: usize,
    pub romaji_input_length: usize,
    pub romaji_output_length: usize,
    pub romaji_next_length: usize,
    pub romaji_table_rows: usize,
    pub symbol_rules: usize,
    pub correction_rules: usize,
    pub exception_length: usize,
    pub word_language_entries: usize,
    pub word_language_word_length: usize,
    pub user_dictionary_entries: usize,
    pub commands: usize,
    pub macros: usize,
    pub user_dictionary_reading_length: usize,
    pub user_dictionary_word_length: usize,
    pub profile_rules: usize,
    pub application_identifier_length: usize,
    pub custom_themes: usize,
    pub theme_name_length: usize,
    pub imported_dictionaries: usize,
    pub linked_dictionaries: usize,
    pub association_dictionaries: usize,
    pub keymap_entries: usize,
    pub correction_rule_typed_minimum: usize,
    pub correction_rule_typed_maximum: usize,
    pub correction_rule_word_length: usize,
    pub symbol_sequence_minimum: usize,
    pub symbol_input_length: usize,
    pub symbol_output_length: usize,
    pub english_terms: usize,
    pub english_term_minimum: usize,
    pub english_term_maximum: usize,
    pub hidden_predictions: usize,
    pub hidden_prediction_length: usize,
}

/// 設定の画面がエンジンを待つ時間(秒)
#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Timing {
    /// 応答を待つ時間
    pub response_timeout: f64,
    /// つながらないときにつなぎ直す間隔
    pub reconnect_interval: f64,
    /// ファイルの読み込み・書き出しを待つ時間
    pub file_timeout: f64,
    /// エンジンがリンクしたファイルの更新を確認する間隔(DefaultSettings.linkedDictionaryCheckInterval)．
    /// 一覧を出しているあいだ，同じ間隔で状態を読み直す
    pub linked_dictionary_check_interval: f64,
}

impl Timing {
    pub fn response_timeout(&self) -> std::time::Duration {
        std::time::Duration::from_secs_f64(self.response_timeout.max(0.0))
    }

    pub fn reconnect_interval(&self) -> std::time::Duration {
        std::time::Duration::from_secs_f64(self.reconnect_interval.max(0.0))
    }

    pub fn file_timeout(&self) -> std::time::Duration {
        std::time::Duration::from_secs_f64(self.file_timeout.max(0.0))
    }

    pub fn linked_dictionary_check_interval(&self) -> std::time::Duration {
        std::time::Duration::from_secs_f64(self.linked_dictionary_check_interval.max(0.0))
    }
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Catalog {
    /// 設定のファイルの項目の名前(Settings の CodingKeys)
    pub fields: Vec<String>,
    pub ranges: Ranges,
    /// 秒の項目を選ぶ刻み(DefaultSettings.secondsStep)
    pub seconds_step: f64,
    /// 打ち間違いを探す時間の上限を選ぶ刻み(DefaultSettings.correctionTimeoutStep)
    pub correction_timeout_step: f64,
    /// 連想の候補数を選ぶ刻み(DefaultSettings.associationLimitStep)
    pub association_limit_step: f64,
    /// 同時打鍵の判定時間を選ぶ刻み(DefaultSettings.thumbShiftWindowStep)
    pub thumb_shift_window_step: f64,
    /// パレットのマスの大きさを選ぶ刻み(DefaultSettings.paletteCellSizeStep)
    pub palette_cell_size_step: f64,
    /// パレットの倍率を選ぶ刻み(DefaultSettings.paletteScaleStep)
    pub palette_scale_step: f64,
    pub limits: Limits,
    pub timing: Timing,
    /// 一覧を書き出すファイルの既定の名前(RuleList の名前ごと)
    pub export_file_names: std::collections::BTreeMap<String, String>,
    /// 自動で更新できないときに開く最新のリリースのページ(DefaultSettings.latestReleaseURL)
    #[serde(rename = "latestReleaseURL")]
    pub latest_release_url: String,
    /// 更新の確認(R-19)
    pub update: Update,
    /// キー設定のコマンドを置ける状態(KeymapCommand.states．「いつでも」はどのコマンドも置ける)．
    /// 無ければどのコマンドもどの状態に置ける
    #[serde(default)]
    pub keymap_command_states: std::collections::BTreeMap<String, Vec<String>>,
}

/// 更新の確認に使う場所と上限(DefaultSettings の updateManifestURL など)
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Update {
    /// 最新のバージョンと配布物の場所・SHA-256・変更点(latest.json)
    #[serde(rename = "manifestURL")]
    pub manifest_url: String,
    /// 配布物の場所(latest.json の files の値)の前に付ける URL
    #[serde(rename = "downloadBaseURL")]
    pub download_base_url: String,
    pub manifest_bytes: u64,
    pub package_bytes: u64,
    /// 秒
    pub manifest_timeout: f64,
    /// 秒
    pub download_timeout: f64,
    /// 更新を勧めるときに出す変更点の長さの上限(文字数)
    pub notes_length: usize,
    /// 自動で確かめるときにエンジンが設定の画面を起動する引数(DefaultSettings.updateAutoCheckArgument)
    pub auto_check_argument: String,
    /// 自動で確かめる間隔(秒．DefaultSettings.updateAutoCheckInterval)
    pub auto_check_interval: f64,
    /// 確かめた時刻と知らせた版を覚えるファイルの名前(DefaultSettings.updateNoticeFileName)
    pub notice_file_name: String,
    /// 知らせを出してから，選ばれるのを待つ時間(秒．DefaultSettings.updateNoticeLifetime)
    pub notice_lifetime: f64,
}

impl Update {
    pub fn manifest_timeout(&self) -> std::time::Duration {
        std::time::Duration::from_secs_f64(self.manifest_timeout.max(0.0))
    }

    pub fn download_timeout(&self) -> std::time::Duration {
        std::time::Duration::from_secs_f64(self.download_timeout.max(0.0))
    }

    pub fn notice_lifetime(&self) -> std::time::Duration {
        std::time::Duration::from_secs_f64(self.notice_lifetime.max(0.0))
    }
}

impl Catalog {
    pub fn load() -> Result<Self, serde_json::Error> {
        serde_json::from_str(SOURCE)
    }

    /// 一覧を書き出すファイルの既定の名前
    pub fn export_file_name(&self, list: ipc::RuleList) -> Option<String> {
        let key = serde_json::to_value(list).ok()?;
        self.export_file_names.get(key.as_str()?).cloned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 写しを読める() {
        let catalog = Catalog::load().unwrap();
        assert!(catalog.fields.iter().any(|name| name == "liveConversion"));
        assert!(
            catalog.ranges.candidates_per_page.lower() < catalog.ranges.candidates_per_page.upper()
        );
        assert!(catalog.limits.custom_themes > 0);
        assert!(catalog.timing.response_timeout().as_secs_f64() > 0.0);
    }

    /// 画面はこの一覧にある項目だけをエンジンから読む．一覧に無い項目は，行があっても値が読めず，いつもオフに見える
    #[test]
    fn 設定の画面で変える項目はすべて読む一覧にある() {
        /// 設定の項目ではなく，エンジンに別に聞くもの(同期の状態，リンクしたファイル)
        const ASKED: [&str; 2] = ["linked", "sync"];
        let catalog = Catalog::load().unwrap();
        let missing: std::collections::BTreeSet<&str> = crate::pages::BUILT
            .iter()
            .filter_map(|page| crate::pages::sections(*page))
            .flatten()
            .flat_map(|section| section.rows)
            .filter(|row| row.has_value() && !crate::pages::is_view_path(row.path))
            .map(|row| crate::model::field_name(row.path))
            .filter(|field| !ASKED.contains(field))
            .filter(|field| !catalog.fields.iter().any(|name| name == field))
            .collect();
        assert!(
            missing.is_empty(),
            "make settings-catalog で protocol/settings-catalog.json を作り直してください: {missing:?}"
        );
    }

    #[test]
    fn 更新を確認で開くページは_https() {
        let catalog = Catalog::load().unwrap();
        assert!(catalog.latest_release_url.starts_with("https://"));
        assert!(catalog.update.manifest_url.starts_with("https://"));
        assert!(catalog.update.download_base_url.starts_with("https://"));
        assert!(catalog.update.download_base_url.ends_with('/'));
        assert!(catalog.update.manifest_bytes > 0 && catalog.update.package_bytes > 0);
    }

    #[test]
    fn 自動の確認の項目を読める() {
        let catalog = Catalog::load().unwrap();
        let update = &catalog.update;
        assert!(update.auto_check_argument.starts_with("--"));
        assert!(update.auto_check_interval > 0.0);
        assert!(!update.notice_file_name.is_empty());
        assert!(update.notice_lifetime().as_secs_f64() > 0.0);
        assert!(catalog.fields.iter().any(|name| name == "checksForUpdates"));
    }

    #[test]
    fn 範囲に収める() {
        let range = Range(0.1, 1.5);
        assert_eq!(range.clamp(3.0), 1.5);
        assert_eq!(range.clamp(-1.0), 0.1);
    }

    #[test]
    fn キー設定のコマンドを置ける状態を読む() {
        let catalog = Catalog::load().unwrap();
        // 変換は入力中だけ，確定は入力中と変換中(KeymapCommand.states)
        assert_eq!(
            catalog.keymap_command_states.get("convert"),
            Some(&vec!["composing".to_string()])
        );
        assert!(catalog.keymap_command_states["commit"].contains(&"converting".to_string()));
        assert!(!catalog.keymap_command_states["commit"].contains(&"idle".to_string()));
    }
}
