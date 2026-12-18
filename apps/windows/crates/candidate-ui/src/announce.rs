#![forbid(unsafe_code)]

//! ナレーターに読み上げてもらう文(macOS の CandidatePanelController が VoiceOver に渡すものと同じ)．
//! 候補の一覧は選んでいる候補か文字種，分岐図は注目している文節，案内はその文，パレットは選んでいる文字の名前と知らせ

use crate::strings;
use ipc::{BranchMap, CandidateFocus, CandidateList, HomophoneNote, PalettePanel};

/// 意味と使い分けを 1 行の文にしたもの(macOS の HomophoneNote.text)．「撮る(動詞): 撮影する。例「写真を撮る」　ほかに 取る・採る」．
/// 意味が 2 つ以上なら「1. 」「2. 」と番号を付ける．品詞が無ければ括弧を付けず，ほかの語が無ければ「ほかに」を付けない
fn homophone(note: &HomophoneNote) -> String {
    let senses = note
        .senses
        .iter()
        .enumerate()
        .map(|(index, sense)| {
            let number = if note.senses.len() > 1 {
                format!("{}. ", index + 1)
            } else {
                String::new()
            };
            let example = sense
                .example
                .as_deref()
                .map_or(String::new(), |text| format!("。例「{text}」"));
            format!("{number}{}{example}", sense.meaning)
        })
        .collect::<Vec<_>>()
        .join("　");
    let others = if note.others.is_empty() {
        String::new()
    } else {
        format!("　ほかに {}", note.others.join("・"))
    };
    let heading = match note.part_of_speech {
        Some(part) => format!("{}({})", note.word, strings::part_of_speech(part)),
        None => note.word.clone(),
    };
    format!("{heading}: {senses}{others}")
}

/// 選んでいるものの文に，使い分けがあれば続ける
fn with_homophone(text: String, note: Option<&HomophoneNote>) -> String {
    match note {
        Some(note) => format!("{text}、{}", homophone(note)),
        None => text,
    }
}

/// 選んでいる候補の文に，ユーザー辞書の語のコメントがあれば続ける
fn with_comment(text: String, comment: Option<&str>) -> String {
    match comment {
        Some(comment) => strings::comment_announcement(&text, comment),
        None => text,
    }
}

/// コマンドの候補を読み上げる文(「コマンド、Claude を開く」．macOS の UIStrings.Candidate.commandAnnouncement)
fn command(title: &str) -> String {
    format!("{}、{title}", strings::COMMAND)
}

pub fn candidates(list: &CandidateList) -> Option<String> {
    match list.focus {
        CandidateFocus::Candidate => list
            .selected_entry
            .and_then(|index| list.entries.get(index as usize))
            .map(|entry| {
                let text = match entry.command {
                    Some(_) => command(&entry.text),
                    None => entry.text.clone(),
                };
                // ユーザー辞書の語のコメントがあれば続けて読む(タグを押すとコメントを入れられる)
                let text = with_comment(text, crate::scene::entry_comment(entry));
                with_homophone(text, list.homophone.as_ref())
            }),
        CandidateFocus::Variants => list
            .selected_variant
            .and_then(|index| list.variants.get(index as usize))
            .map(|variant| variant.label.clone()),
    }
}

pub fn branch_map(map: &BranchMap) -> Option<String> {
    map.columns
        .iter()
        .find(|column| column.is_focused)
        .map(|column| {
            // コマンドの候補を選んでいれば，その名前を「コマンド」と続けて読む(幹の文字には印が付いている)
            let selected = column.selected_alternative.map(|index| index as usize);
            let chosen = selected.and_then(|index| {
                let kinds = column.alternative_commands.as_ref()?;
                kinds.get(index).copied().flatten()?;
                column.alternatives.get(index)
            });
            let text = chosen.map_or_else(|| column.text.clone(), |title| command(title));
            // ユーザー辞書の語のコメントがあれば続けて読む(タグを押すとコメントを入れられる)
            let comment =
                selected.and_then(|index| crate::scene::alternative_comment(column, index));
            with_homophone(with_comment(text, comment), column.homophone.as_ref())
        })
}

/// パレットで選んでいる文字の名前と，文字が無いときの知らせ(macOS の PaletteController.announce と同じ)．
/// 説明の欄に Unicode の名前を出していれば，欄では省いた部分も含めて全体を読む
pub fn palette(panel: &PalettePanel) -> Option<String> {
    let selected = panel.selection.as_ref().and_then(|position| {
        panel
            .rows
            .iter()
            .find(|row| row.index == position.row)?
            .cells
            .get(position.column as usize)
            .map(|cell| cell.name.as_str())
    });
    let unicode_name = panel
        .preview
        .as_ref()
        .map(|preview| preview.english_name.as_str())
        .filter(|name| !name.is_empty());
    let parts: Vec<&str> = selected
        .into_iter()
        .chain(unicode_name)
        .chain(panel.message.as_deref())
        .collect();
    (!parts.is_empty()).then(|| parts.join("、"))
}

/// 同じ文を続けて読ませない．出したものを覚えておき，ウィンドウを消したら忘れる
#[derive(Debug, Default)]
pub struct Announcer {
    last: Option<String>,
}

impl Announcer {
    /// 読み上げる文．前と同じなら None
    pub fn next(&mut self, text: Option<String>) -> Option<String> {
        let text = text.filter(|text| !text.is_empty())?;
        if self.last.as_ref() == Some(&text) {
            return None;
        }
        self.last = Some(text.clone());
        Some(text)
    }

    pub fn reset(&mut self) {
        self.last = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ipc::{BranchColumn, CandidateEntry, CandidateVariant, HomophoneSense};

    fn list(focus: CandidateFocus) -> CandidateList {
        CandidateList {
            is_editing: None,
            association: None,
            association_hint: None,
            association_key: None,
            homophone: None,
            shows_numbers: None,
            variants: vec![CandidateVariant {
                label: "カタカナ".into(),
                is_available: true,
            }],
            selected_variant: Some(0),
            entries: vec![
                CandidateEntry {
                    text: "変換".into(),
                    annotation: None,
                    corrected_start: None,
                    corrected_length: None,
                    command: None,
                    has_comment: None,
                    detail: None,
                },
                CandidateEntry {
                    text: "返還".into(),
                    annotation: None,
                    corrected_start: None,
                    corrected_length: None,
                    command: None,
                    has_comment: None,
                    detail: None,
                },
            ],
            selected_entry: Some(1),
            focus,
            position: 2,
            total: 2,
            note: None,
            meaning_placement: None,
            column_length: None,
            hints: None,
        }
    }

    #[test]
    fn 選んでいる候補か文字種を読む() {
        assert_eq!(
            candidates(&list(CandidateFocus::Candidate)).as_deref(),
            Some("返還")
        );
        assert_eq!(
            candidates(&list(CandidateFocus::Variants)).as_deref(),
            Some("カタカナ")
        );
    }

    #[test]
    fn 使い分けがあれば候補に続けて読む() {
        let mut list = list(CandidateFocus::Candidate);
        list.homophone = Some(HomophoneNote {
            word: "返還".into(),
            senses: vec![HomophoneSense {
                meaning: "元の持ち主に返す".into(),
                example: Some("領土を返還する".into()),
            }],
            others: vec!["変換".into(), "偏官".into()],
            part_of_speech: Some(ipc::PartOfSpeech::Noun),
        });
        assert_eq!(
            candidates(&list).as_deref(),
            Some("返還、返還(名詞): 元の持ち主に返す。例「領土を返還する」　ほかに 変換・偏官")
        );
    }

    #[test]
    fn 意味が2つ以上なら番号を付けほかの語が無ければほかにを付けない() {
        let mut list = list(CandidateFocus::Candidate);
        list.homophone = Some(HomophoneNote {
            word: "動く".into(),
            senses: vec![
                HomophoneSense {
                    meaning: "位置が変わる".into(),
                    example: Some("車が動く".into()),
                },
                HomophoneSense {
                    meaning: "働く".into(),
                    example: None,
                },
            ],
            others: vec![],
            part_of_speech: None,
        });
        assert_eq!(
            candidates(&list).as_deref(),
            Some("返還、動く: 1. 位置が変わる。例「車が動く」　2. 働く")
        );
    }

    #[test]
    fn 分岐図は注目している文節を読む() {
        let column = |text: &str, focused: bool| BranchColumn {
            is_editing: None,
            text: text.into(),
            alternatives: vec![],
            selected_alternative: None,
            variants: vec![],
            selected_variant: None,
            is_focused: focused,
            is_uncertain: false,
            is_decided: false,
            is_corrected: None,
            preview: None,
            shorter: None,
            longer: None,
            usage_note: None,
            homophone: None,
            alternative_notes: vec![],
            alternative_commands: None,
            alternative_comments: None,
            alternative_details: None,
            source_name: None,
            split: None,
            jump_key: None,
            variant_keys: None,
        };
        let map = BranchMap {
            association: None,
            association_hint: None,
            association_key: None,
            columns: vec![column("今日は", false), column("晴れ", true)],
            position: 1,
            total: 1,
            note: None,
            hints: vec![],
            meaning_placement: None,
            collapses_variants: None,
            collapses_detail: None,
            placed_hints: None,
            trunk_focused: None,
            page_size: None,
            hints_on_hold: None,
            group_start: None,
            group_end: None,
            continues_before: None,
            continues_after: None,
            keeps_width: None,
            detail: None,
            conversion_id: None,
        };
        assert_eq!(branch_map(&map).as_deref(), Some("晴れ"));

        // コマンドを選んでいれば，幹の印の付いた文字ではなく「コマンド」と名前を読む
        let mut command = column("▶ サイト", true);
        command.alternatives = vec!["クロード".into(), "サイト".into()];
        command.selected_alternative = Some(1);
        command.alternative_commands = Some(vec![None, Some(ipc::CommandKind::OpenURL)]);
        let map = BranchMap {
            columns: vec![command],
            ..map
        };
        assert_eq!(branch_map(&map).as_deref(), Some("コマンド、サイト"));
    }

    #[test]
    fn コマンドの候補は_コマンドと名前を読む() {
        let mut list = list(CandidateFocus::Candidate);
        list.entries[1].command = Some(ipc::CommandKind::OpenApplication);
        list.entries[1].text = "Claude を開く".into();
        assert_eq!(
            candidates(&list).as_deref(),
            Some("コマンド、Claude を開く")
        );
    }

    #[test]
    fn ユーザー辞書の語のコメントは候補に続けて読む() {
        let mut list = list(CandidateFocus::Candidate);
        list.entries[1].annotation = Some("千代田区千代田1-1".into());
        list.entries[1].has_comment = Some(true);
        assert_eq!(
            candidates(&list).as_deref(),
            Some("返還、コメント、千代田区千代田1-1")
        );
        // コメントでないタグは読まない
        list.entries[1].has_comment = None;
        assert_eq!(candidates(&list).as_deref(), Some("返還"));
    }

    #[test]
    fn 分岐図で選んでいる枝にコメントがあれば続けて読む() {
        let mut column = BranchColumn {
            is_editing: None,
            text: "ピヨ株式会社".into(),
            alternatives: vec!["会社".into(), "ピヨ株式会社".into()],
            selected_alternative: Some(1),
            variants: vec![],
            selected_variant: None,
            is_focused: true,
            is_uncertain: false,
            is_decided: false,
            is_corrected: None,
            preview: None,
            shorter: None,
            longer: None,
            usage_note: None,
            homophone: None,
            alternative_notes: vec![None, Some("ぴよ".into())],
            alternative_commands: None,
            alternative_comments: Some(vec![false, true]),
            alternative_details: None,
            source_name: None,
            split: None,
            jump_key: None,
            variant_keys: None,
        };
        let map = |column: BranchColumn| BranchMap {
            association: None,
            association_hint: None,
            association_key: None,
            columns: vec![column],
            position: 1,
            total: 2,
            note: None,
            hints: vec![],
            meaning_placement: None,
            collapses_variants: None,
            collapses_detail: None,
            placed_hints: None,
            trunk_focused: None,
            page_size: None,
            hints_on_hold: None,
            group_start: None,
            group_end: None,
            continues_before: None,
            continues_after: None,
            keeps_width: None,
            detail: None,
            conversion_id: None,
        };
        assert_eq!(
            branch_map(&map(column.clone())).as_deref(),
            Some("ピヨ株式会社、コメント、ぴよ")
        );
        // コメントの無い枝を選んでいれば読まない
        column.selected_alternative = Some(0);
        column.text = "会社".into();
        assert_eq!(branch_map(&map(column)).as_deref(), Some("会社"));
    }

    #[test]
    fn 同じ文は続けて読まず_消したら忘れる() {
        let mut announcer = Announcer::default();
        assert_eq!(announcer.next(Some("返還".into())).as_deref(), Some("返還"));
        assert_eq!(announcer.next(Some("返還".into())), None);
        assert_eq!(announcer.next(Some("変換".into())).as_deref(), Some("変換"));
        announcer.reset();
        assert_eq!(announcer.next(Some("変換".into())).as_deref(), Some("変換"));
        assert_eq!(announcer.next(None), None);
    }

    #[test]
    fn パレットは選んでいる文字の名前と知らせを読む() {
        let mut panel = crate::palette::sample::search();
        panel.rows[0].cells[0].name = "おじぎする人".into();
        // 説明の Unicode の名前も，欄で省いた部分を含めて読む
        assert_eq!(
            palette(&panel).as_deref(),
            Some("おじぎする人、PERSON BOWING DEEPLY")
        );
        panel.preview = None;
        assert_eq!(palette(&panel).as_deref(), Some("おじぎする人"));
        panel.message = Some("読み込み中…".into());
        assert_eq!(
            palette(&panel).as_deref(),
            Some("おじぎする人、読み込み中…")
        );
        panel.selection = None;
        assert_eq!(palette(&panel).as_deref(), Some("読み込み中…"));
        panel.message = None;
        assert_eq!(palette(&panel), None);
    }
}
