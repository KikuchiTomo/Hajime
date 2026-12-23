#![forbid(unsafe_code)]

//! 場面のウィンドウ(pages.json の p)を，製品の候補のウィンドウの中身(ipc の型)にする．描くのは candidate-ui で，
//! 本物の候補と同じ見た目になる．キーボードや設定の画面のような，製品に部品の無い絵は drawing のまま返す(描くのは app::wizard)

use super::player::{key_text, Get};
use super::{Guide, Page};
use candidate_ui::palette::sample as palettes;
use candidate_ui::scene::sample;
use ipc::{
    BranchColumn, BranchDetail, BranchMap, BranchStation, BranchStationKind, CandidateEntry,
    CandidateFocus, CandidateList, CandidateVariant, CommandKind, HomophoneNote, HomophoneSense,
    KeyHint, MeaningPlacement, Note, NoteTone, PaletteCell, PalettePanel, PalettePosition,
    PalettePreviewFields, PaletteRow, PartOfSpeech, Prediction,
};
use serde_json::Value;

/// 舞台に出すもの
#[derive(Debug, Clone, PartialEq)]
pub enum Panel {
    Tree(Box<BranchMap>),
    List(Box<CandidateList>),
    Palette(Box<PalettePanel>),
    Note(Note),
    Prediction(Prediction),
    Reading(String),
    /// 製品に部品の無い絵(k の名前と中身)
    Drawing(Value),
}

const PARTS_OF_SPEECH: [PartOfSpeech; 11] = [
    PartOfSpeech::Noun,
    PartOfSpeech::Verb,
    PartOfSpeech::Adjective,
    PartOfSpeech::AdjectivalNoun,
    PartOfSpeech::Adverb,
    PartOfSpeech::Prenominal,
    PartOfSpeech::Conjunction,
    PartOfSpeech::Interjection,
    PartOfSpeech::Pronoun,
    PartOfSpeech::Prefix,
    PartOfSpeech::Suffix,
];

/// 場面の値と，キーの名前を引く先
pub struct Context<'a> {
    pub guide: &'a Guide,
    pub page: &'a Page,
    pub get: Get<'a>,
}

fn text(value: &Value, name: &str) -> String {
    value.get(name).map(key_text).unwrap_or_default()
}

fn texts(value: Option<&Value>) -> Vec<String> {
    value
        .and_then(Value::as_array)
        .map(|list| list.iter().map(key_text).collect())
        .unwrap_or_default()
}

fn index(value: &Value, name: &str) -> Option<u32> {
    value
        .get(name)
        .and_then(Value::as_i64)
        .and_then(|index| u32::try_from(index).ok())
}

/// index 番目の候補の札(ann)か説明(det)
fn noted(source: &Value, name: &str, index: usize) -> Option<String> {
    source
        .get(name)
        .and_then(|notes| notes.get(index.to_string()))
        .map(key_text)
}

/// index 番目の候補がコマンドなら，起動するものの種類(cmd)
fn command(source: &Value, index: usize) -> Option<CommandKind> {
    let kind = source.get("cmd")?.get(index.to_string())?;
    serde_json::from_value(kind.clone()).ok()
}

impl Context<'_> {
    fn on(&self, name: &str) -> bool {
        (self.get)(name).and_then(|value| value.as_bool()) == Some(true)
    }

    fn number(&self, name: &str) -> Option<u32> {
        (self.get)(name)
            .and_then(|value| value.as_f64())
            .map(|value| value as u32)
    }

    fn is(&self, name: &str, wanted: &str) -> bool {
        (self.get)(name).as_ref().and_then(Value::as_str) == Some(wanted)
    }

    /// 入力モードの切り替え方
    fn switch(&self) -> String {
        (self.get)(super::values::SWITCH)
            .as_ref()
            .map(key_text)
            .unwrap_or_default()
    }

    fn key(&self, key: &str) -> String {
        self.guide.key_label(key, &self.switch()).to_string()
    }

    fn hints(&self, panel: &Value) -> Option<Vec<KeyHint>> {
        let pair = texts(panel.get("hint"));
        let [key, label] = pair.as_slice() else {
            return None;
        };
        Some(vec![KeyHint {
            keys: self.key(key),
            label: label.clone(),
        }])
    }

    /// 選んでいる語の意味(出さない設定の項目は入れない)
    fn meaning(&self, panel: &Value) -> Option<HomophoneNote> {
        let mean = panel.get("mean").filter(|_| self.on("homophoneNotes"))?;
        let part = text(mean, "pos");
        let limit = self.number("meaningSenseLimit").unwrap_or(u32::MAX) as usize;
        Some(HomophoneNote {
            word: text(mean, "w"),
            part_of_speech: PARTS_OF_SPEECH
                .into_iter()
                .find(|known| candidate_ui::strings::part_of_speech(*known) == part)
                .filter(|_| self.on("showsPartOfSpeech")),
            senses: mean
                .get("d")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .take(limit)
                .map(|sense| {
                    let pair = texts(Some(sense));
                    HomophoneSense {
                        meaning: pair.first().cloned().unwrap_or_default(),
                        example: pair
                            .get(1)
                            .cloned()
                            .filter(|_| self.on("showsUsageExamples")),
                    }
                })
                .collect(),
            others: if self.on("showsHomophones") {
                texts(mean.get("h"))
            } else {
                vec![]
            },
        })
    }

    /// 知らせ(「修正」「もしかして」)
    fn note(&self, source: &Value) -> Note {
        let filled = |name: &str| Some(text(source, name)).filter(|text| !text.is_empty());
        Note {
            tone: match text(source, "tone").as_str() {
                "fix" => NoteTone::Correction,
                "info" => NoteTone::Info,
                _ => NoteTone::Suggestion,
            },
            title: text(source, "title"),
            subject: filled("text"),
            key: filled("key").map(|key| self.key(&key)),
            key_action: filled("act"),
            text: String::new(),
        }
    }

    fn meaning_placement(&self) -> MeaningPlacement {
        if self.is("meaningPlacement", "below") {
            MeaningPlacement::Below
        } else {
            MeaningPlacement::Side
        }
    }

    pub fn panel(&self, source: &Value) -> Panel {
        match text(source, "k").as_str() {
            "tree" => Panel::Tree(Box::new(self.tree(source))),
            "list" => Panel::List(Box::new(self.list(source))),
            "grid" => Panel::List(Box::new(self.grid(source))),
            "palette" => Panel::Palette(Box::new(self.palette(source))),
            "note" => Panel::Note(self.note(source)),
            "predict" => Panel::Prediction(Prediction {
                typed: text(source, "typed"),
                completion: text(source, "text"),
                key: Some(self.key("Tab")),
            }),
            "reading" => Panel::Reading(text(source, "text")),
            _ => Panel::Drawing(source.clone()),
        }
    }

    /// ツリー表示．lv は選んでいる段(trunk 文節・cand 候補・variant 文字種・detail 先の枝)
    fn tree(&self, source: &Value) -> BranchMap {
        let level = text(source, "lv");
        let focus = index(source, "f").unwrap_or(0) as usize;
        let selected = index(source, "s").unwrap_or(0);
        let limit = self
            .number("branchCandidatesPerPage")
            .unwrap_or(u32::MAX)
            .max(selected + 1) as usize;
        let alternatives: Vec<String> = texts(source.get("a")).into_iter().take(limit).collect();
        // n は候補の全体の数．ページの位置の点に使う
        let total = index(source, "n").unwrap_or(alternatives.len() as u32);
        let few = source.get("few").and_then(Value::as_bool) == Some(true) && level != "variant";
        let variants = if few { vec![] } else { texts(source.get("v")) };
        let notes = |name: &str| -> Vec<Option<String>> {
            (0..alternatives.len())
                .map(|index| noted(source, name, index))
                .collect()
        };
        let edits = source.get("edit").and_then(Value::as_bool) == Some(true);
        let columns = texts(source.get("seg"))
            .into_iter()
            .enumerate()
            .map(|(column, segment)| {
                let is_uncertain = index(source, "u") == Some(column as u32);
                if column != focus {
                    return BranchColumn {
                        is_uncertain,
                        ..sample::column(&segment)
                    };
                }
                // 幹には，選んでいる候補か文字種を出す
                let shown = match level.as_str() {
                    "cand" => alternatives.get(selected as usize).cloned(),
                    "variant" => variants.get(selected as usize).cloned(),
                    _ => None,
                }
                .unwrap_or(segment);
                BranchColumn {
                    // 打ち直している文節では，前の候補を薄く出し，どれも選ばない
                    selected_alternative: (level != "variant" && total > 0 && !edits)
                        .then_some(if level == "trunk" { 0 } else { selected }),
                    alternative_commands: Some(
                        (0..alternatives.len())
                            .map(|index| command(source, index))
                            .collect(),
                    ),
                    alternative_notes: notes("ann"),
                    alternative_details: Some(notes("det")),
                    alternatives: alternatives.clone(),
                    variants: variants.clone(),
                    selected_variant: (level == "variant").then_some(selected),
                    is_focused: true,
                    is_uncertain,
                    homophone: self.meaning(source),
                    usage_note: source.get("use").map(key_text),
                    is_editing: edits.then_some(true),
                    ..sample::column(&shown)
                }
            })
            .collect();
        BranchMap {
            columns,
            // 位置は，ページの最初の候補
            position: index(source, "pos").unwrap_or(1),
            total,
            hints: self.hints(source).unwrap_or_default(),
            trunk_focused: (level.is_empty() || level == "trunk").then_some(true),
            collapses_variants: few.then_some(true),
            meaning_placement: Some(self.meaning_placement()),
            detail: if few {
                None
            } else {
                self.detail(
                    source,
                    if level == "detail" {
                        alternatives.as_slice()
                    } else {
                        &[]
                    },
                    selected,
                )
            },
            collapses_detail: (few && !self.stations(source).is_empty()).then_some(true),
            page_size: source
                .get("n")
                .and_then(|_| self.number("branchCandidatesPerPage")),
            note: source.get("note").map(|note| self.note(note)),
            // ここから下は，見本に出さないもの
            association: None,
            association_hint: None,
            association_key: None,
            placed_hints: None,
            hints_on_hold: None,
            group_start: None,
            group_end: None,
            continues_before: None,
            continues_after: None,
            keeps_width: None,
            conversion_id: None,
        }
    }

    /// 選んでいる候補の先に出る丸(st)．出さない設定の丸は除く
    fn stations(&self, source: &Value) -> Vec<BranchStation> {
        let kinds = [
            (BranchStationKind::Meaning, "homophoneNotes"),
            (BranchStationKind::Association, "association"),
            (BranchStationKind::Macro, "conversionMacros"),
        ];
        let shown = texts(source.get("st"));
        kinds
            .into_iter()
            .zip(&self.guide.panel.stations)
            .filter(|((_, setting), title)| shown.contains(title) && self.on(setting))
            .map(|((kind, _), title)| BranchStation {
                kind,
                title: title.clone(),
            })
            .collect()
    }

    /// 候補の先の枝．d があれば，その t が今いる丸(st の中の位置)で，items が中身
    fn detail(&self, source: &Value, candidates: &[String], selected: u32) -> Option<BranchDetail> {
        let stations = self.stations(source);
        if stations.is_empty() {
            return None;
        }
        let inside = source.get("d").unwrap_or(&Value::Null);
        // t は st の中の位置．出さない設定の丸を除いた並びの中の位置にする
        let current = index(inside, "t")
            .and_then(|current| texts(source.get("st")).into_iter().nth(current as usize))
            .and_then(|title| stations.iter().position(|station| station.title == title))
            .map(|position| position as u32);
        let items = if current.is_some() {
            texts(inside.get("items"))
        } else {
            vec![]
        };
        Some(BranchDetail {
            current,
            stations,
            selected_item: index(inside, "s").filter(|_| !items.is_empty()),
            label: text(inside, "head"),
            group: index(inside, "g").unwrap_or(1),
            group_count: index(inside, "gn").unwrap_or(1),
            position: 1,
            total: index(inside, "n").unwrap_or(items.len() as u32),
            page_size: items.len() as u32,
            items,
            candidates: candidates.to_vec(),
            selected_candidate: (!candidates.is_empty()).then_some(selected),
        })
    }

    /// 一覧．s が -1 なら，まだ選んでいない(入力中の候補)
    fn list(&self, source: &Value) -> CandidateList {
        let selected = index(source, "s");
        let entries: Vec<CandidateEntry> = texts(source.get("a"))
            .into_iter()
            .enumerate()
            .map(|(index, entry)| CandidateEntry {
                text: entry,
                annotation: noted(source, "ann", index),
                corrected_start: None,
                corrected_length: None,
                command: command(source, index),
                has_comment: None,
                detail: noted(source, "det", index),
            })
            .collect();
        let variants = if self.on("showsVariantRow") && selected.is_some() {
            self.guide
                .panel
                .variants
                .iter()
                .map(|label| CandidateVariant {
                    label: label.clone(),
                    is_available: true,
                })
                .collect()
        } else {
            vec![]
        };
        CandidateList {
            variants,
            selected_variant: None,
            selected_entry: selected,
            focus: CandidateFocus::Candidate,
            position: selected.map_or(0, |index| index + 1),
            total: index(source, "n").unwrap_or(entries.len() as u32),
            entries,
            hints: self.hints(source),
            homophone: self.meaning(source),
            meaning_placement: Some(self.meaning_placement()),
            note: source.get("note").map(|note| self.note(note)),
            association: None,
            association_hint: None,
            association_key: None,
            shows_numbers: None,
            column_length: None,
            is_editing: None,
        }
    }

    /// 表に展開した候補．列の数と 1 列の候補の数は設定のとおり
    fn grid(&self, source: &Value) -> CandidateList {
        let rows = self.number("listCandidatesPerPage").unwrap_or(9).max(1);
        let columns = self.number("candidateGridColumns").unwrap_or(4).max(1);
        let Some(grid) = &self.page.grid else {
            return self.list(source);
        };
        let shown: Vec<Value> = grid
            .entries
            .iter()
            .take((rows * columns) as usize)
            .map(|entry| Value::String(entry.clone()))
            .collect();
        CandidateList {
            column_length: Some(rows),
            total: grid.total,
            variants: vec![],
            ..self.list(&serde_json::json!({"a": shown, "s": source.get("s")}))
        }
    }

    /// パレット．マス目の中身だけを場面のものにし，ほかは製品の見本と同じにする
    fn palette(&self, source: &Value) -> PalettePanel {
        let mode = text(source, "mode");
        let base = match mode.as_str() {
            "symbol" => palettes::symbol(),
            "kaomoji" => palettes::kaomoji(),
            "kanji" => palettes::kanji(),
            _ => palettes::emoji(),
        };
        let is_wide = mode == "kaomoji";
        let columns = self.number("paletteColumns").unwrap_or(base.columns).max(1);
        // 顔文字は 1 マスが広い
        let per_row = index(source, "cols")
            .or(base.cells_per_row.filter(|_| is_wide))
            .unwrap_or(columns);
        let selected = index(source, "s").unwrap_or(0);
        let pinned = index(source, "pin");
        let heading = text(source, "head");
        let cells: Vec<PaletteCell> = texts(source.get("a"))
            .into_iter()
            .enumerate()
            .map(|(index, cell)| PaletteCell {
                name: cell.clone(),
                text: cell,
                is_pinned: pinned == Some(index as u32),
            })
            .collect();
        let rows: Vec<PaletteRow> = cells
            .chunks(per_row as usize)
            .enumerate()
            .map(|(index, cells)| PaletteRow {
                index: index as u32,
                cells: cells.to_vec(),
                starts_section: index == 0,
                section_title: heading.clone(),
            })
            .collect();
        let info = texts(source.get("info"));
        let shows_preview = self.on("paletteShowsPreview") && info.len() >= 2;
        let fields = PalettePreviewFields {
            unicode_name: false,
            readings: self.on("paletteShowsReadings"),
            shortcodes: false,
            code_points: false,
        };
        let preview =
            base.preview
                .clone()
                .filter(|_| shows_preview)
                .map(|kept| ipc::PalettePreview {
                    text: info[0].clone(),
                    japanese_name: info[1].clone(),
                    english_name: String::new(),
                    english_name_source: None,
                    name_source: None,
                    shortcodes: vec![],
                    readings: texts(source.get("readings"))
                        .into_iter()
                        .filter(|_| fields.readings)
                        .collect(),
                    on_readings: Some(texts(source.get("on"))).filter(|list| !list.is_empty()),
                    kun_readings: Some(texts(source.get("kun"))).filter(|list| !list.is_empty()),
                    code_points: String::new(),
                    is_pinned: pinned.is_some(),
                    ..kept
                });
        PalettePanel {
            query: text(source, "q"),
            heading,
            row_count: rows.len() as u32,
            visible_rows: rows.len() as u32,
            rows,
            first_row: 0,
            columns,
            cells_per_row: (per_row != columns).then_some(per_row),
            selection: Some(PalettePosition {
                row: selected / per_row,
                column: selected % per_row,
            }),
            preview,
            shows_preview,
            preview_fields: Some(fields),
            hints: vec![],
            message: None,
            motion: None,
            skin_tone_picker: None,
            cell_size: (self.get)("paletteCellSize")
                .and_then(|value| value.as_f64())
                .unwrap_or(base.cell_size),
            scale: (self.get)("paletteScale").and_then(|value| value.as_f64()),
            ..base
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::onboarding::player::{frames, Pace};
    use ipc::PaletteKind;
    use serde_json::json;

    /// 既定の設定で，ページの場面に出るウィンドウ(change があれば，その設定だけ変える)
    fn panels(id: &str, change: Option<(&str, Value)>) -> Vec<Panel> {
        let guide = Guide::load().unwrap();
        let page = &guide.pages[guide.page_index(id).unwrap()];
        let sample: Value =
            serde_json::from_str(include_str!("../../fixtures/sample.json")).unwrap();
        let defaults = &sample["defaults"];
        let get = |name: &str| match &change {
            Some((changed, value)) if *changed == name => Some(value.clone()),
            _ if name.starts_with('@') => Some(json!("win")),
            _ => defaults.get(name).cloned(),
        };
        let context = Context {
            guide: &guide,
            page,
            get: &get,
        };
        frames(page, &get, &Pace::tokens())
            .iter()
            .filter_map(|frame| frame.panel.as_ref().map(|panel| context.panel(panel)))
            .collect()
    }

    #[test]
    fn コマンドの候補には起動するものの種類が付く() {
        let source = json!({ "a": ["予約", "会議室の予約を開く"], "cmd": { "1": "openURL" } });
        assert_eq!(command(&source, 0), None);
        assert_eq!(command(&source, 1), Some(CommandKind::OpenURL));
    }

    #[test]
    fn ツリー表示は選んでいる候補を幹に出し_候補の数は設定に合わせる() {
        let Some(Panel::Tree(map)) = panels("theme", None).pop() else {
            panic!("ツリー表示ではない")
        };
        assert_eq!(map.columns[1].text, "観る");
        assert_eq!(map.columns[1].selected_alternative, Some(1));
        assert_eq!(map.trunk_focused, None);
        let Some(Panel::Tree(few)) =
            panels("theme", Some(("branchCandidatesPerPage", json!(3)))).pop()
        else {
            panic!("ツリー表示ではない")
        };
        assert_eq!(few.columns[1].alternatives.len(), 3);
    }

    #[test]
    fn 意味は設定で出さない項目を入れない() {
        let note = |change| {
            panels("meaning", change)
                .into_iter()
                .rev()
                .find_map(|panel| match panel {
                    Panel::Tree(map) => map.columns[1].homophone.clone(),
                    _ => None,
                })
                .unwrap()
        };
        let all = note(None);
        assert_eq!(all.part_of_speech, Some(PartOfSpeech::Verb));
        assert!(!all.senses.is_empty());
        assert!(all.senses[0].example.is_some());
        assert_eq!(note(Some(("meaningSenseLimit", json!(1)))).senses.len(), 1);
        assert!(note(Some(("showsUsageExamples", json!(false)))).senses[0]
            .example
            .is_none());
        assert!(note(Some(("showsHomophones", json!(false))))
            .others
            .is_empty());
    }

    #[test]
    fn 表は列の数の設定に合わせる() {
        let grid = |columns: u32| {
            let shown = panels("grid", Some(("candidateGridColumns", json!(columns))));
            let Some(Panel::List(list)) = shown.into_iter().next_back() else {
                panic!("表ではない")
            };
            list
        };
        assert_eq!(grid(4).entries.len(), 36);
        assert_eq!(grid(2).entries.len(), 18);
        assert_eq!(grid(2).column_length, Some(9));
    }

    #[test]
    fn パレットの種類と選んでいる文字() {
        let kinds: Vec<PaletteKind> = panels("symbol-palette", None)
            .into_iter()
            .filter_map(|panel| match panel {
                Panel::Palette(panel) => panel
                    .modes
                    .iter()
                    .find(|mode| mode.is_selected)
                    .map(|mode| mode.kind),
                _ => None,
            })
            .collect();
        assert!(kinds.contains(&PaletteKind::Symbol) && kinds.contains(&PaletteKind::Kaomoji));
        let Some(Panel::Palette(pinned)) = panels("symbol-palette", None).pop() else {
            panic!("パレットではない")
        };
        let selection = pinned.selection.unwrap();
        let cell = &pinned.rows[selection.row as usize].cells[selection.column as usize];
        assert_eq!((cell.text.as_str(), cell.is_pinned), ("m(_ _)m", true));
    }

    #[test]
    fn 絵で描くのは製品に部品の無い種類だけ() {
        let guide = Guide::load().unwrap();
        for page in &guide.pages {
            for panel in panels(&page.id, None) {
                if let Panel::Drawing(source) = panel {
                    let kind = text(&source, "k");
                    assert!(
                        [
                            "kb", "swkeys", "thumb", "form", "rule", "settings", "table", "file",
                            "chips", "toast", "hand", "game", "calcapp", "ai", "privacy", "sync"
                        ]
                        .contains(&kind.as_str()),
                        "{}: {kind}",
                        page.id
                    );
                }
            }
        }
    }
}
