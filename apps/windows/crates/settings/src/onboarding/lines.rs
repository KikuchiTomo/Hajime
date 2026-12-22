#![forbid(unsafe_code)]

//! 見出しと説明の折り返し．1 行に収まらなければ，文ごとに行を分け，まだ収まらない文は語の切れ目で折り返す．
//! 最後の行に 1〜2 文字だけが残らないよう，前の行の終わりの語を下ろす．OS の折り返しは字の数で切るので，語の途中で切れる．
//! macOS の OnboardingLines(HajimeDomain/Onboarding)と同じ規則で，同じ行になることを design/onboarding/lines.json で確かめる

/// 最後の行の，いちばん短い幅(行の幅に掛ける)
const SHORTEST_LAST: f32 = 0.2;
/// 行の頭に置けない字(前の語に付ける)
const CLOSING: &str = "、。・」』）)？！ー〜～";
/// 語の終わりになる仮名(助詞と活用の終わり)．「切り替え」「取り消し」「割り当て」のような語の中では切らない
const PARTICLES: &str = "はがをにでとものへやらてたるいなくす";

fn is_hiragana(letter: char) -> bool {
    ('ぁ'..='ゖ').contains(&letter)
}

/// before と after のあいだで行を変えられるか．previous は before の前の字
fn breaks(previous: Option<char>, before: char, after: char) -> bool {
    if CLOSING.contains(after) || after == ' ' {
        return false;
    }
    match before {
        '、' | '。' | '・' | '」' => true,
        // 「2 種類」の数と，「Shift で」の助詞は離さない
        ' ' => !is_hiragana(after) && !previous.is_some_and(|letter| letter.is_ascii_digit()),
        // 「この機能」は離さない
        'の' if previous == Some('こ') => false,
        _ => PARTICLES.contains(before) && !is_hiragana(after),
    }
}

/// 語(行を変えられる所で切ったもの)．つなぐと元の文になる
fn phrases(text: &str) -> Vec<String> {
    let mut phrases = vec![String::new()];
    let letters: Vec<char> = text.chars().collect();
    for (index, letter) in letters.iter().enumerate() {
        if index > 0 {
            let previous = index.checked_sub(2).map(|at| letters[at]);
            if breaks(previous, letters[index - 1], *letter) {
                phrases.push(String::new());
            }
        }
        if let Some(phrase) = phrases.last_mut() {
            phrase.push(*letter);
        }
    }
    phrases
}

/// 文(「。」で終わる)ごとに分ける
fn sentences(text: &str) -> Vec<&str> {
    text.split_inclusive('。').map(str::trim).collect()
}

/// text を幅 width に収まる行に分ける．measure は 1 行の幅
pub fn lines(text: &str, width: f32, measure: &dyn Fn(&str) -> f32) -> Vec<String> {
    if measure(text) <= width {
        return vec![text.to_string()];
    }
    sentences(text)
        .into_iter()
        .flat_map(|sentence| sentence_lines(sentence, width, measure))
        .collect()
}

fn sentence_lines(text: &str, width: f32, measure: &dyn Fn(&str) -> f32) -> Vec<String> {
    let shown = |line: &[String]| line.concat().trim().to_string();
    let mut lines: Vec<Vec<String>> = vec![Vec::new()];
    for phrase in phrases(text) {
        let mut candidate = lines.last().cloned().unwrap_or_default();
        candidate.push(phrase.clone());
        let is_first = candidate.len() == 1;
        if is_first || measure(&shown(&candidate)) <= width {
            if let Some(line) = lines.last_mut() {
                *line = candidate;
            }
        } else {
            lines.push(vec![phrase]);
        }
    }
    // 短い最後の行に，前の行の終わりの語を下ろす
    while lines.len() > 1 {
        let last = lines.len() - 1;
        if measure(&shown(&lines[last])) >= width * SHORTEST_LAST || lines[last - 1].len() < 2 {
            break;
        }
        let Some(moved) = lines[last - 1].pop() else {
            break;
        };
        lines[last].insert(0, moved);
    }
    lines.iter().map(|line| shown(line)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::onboarding::Guide;
    use serde_json::json;

    /// 行の正解．文か規則を変えたら `make onboarding` で作り直す
    const LINES: &str = "../../../../design/onboarding/lines.json";
    /// 右側の幅(980 − 500 − 24 × 2)と，補足の文の幅
    const SIDE: f32 = 432.0;
    const NOTE: f32 = 419.0;
    const TITLE_SIZE: f32 = 28.0;
    const BODY_SIZE: f32 = 14.0;
    const NOTE_SIZE: f32 = 12.0;

    /// 書体の字の幅のモデル(字の大きさに掛ける): 漢字とカタカナ，ひらがな，英数字と記号
    struct Face {
        name: &'static str,
        kanji: f32,
        kana: f32,
        latin: f32,
    }

    /// 等幅の仮名の書体(ヒラギノ・Noto Sans CJK JP)と，仮名の詰まった書体(Yu Gothic UI)，英字の広い・狭い書体
    const FACES: [Face; 4] = [
        Face {
            name: "ヒラギノ角ゴ",
            kanji: 1.0,
            kana: 1.0,
            latin: 0.62,
        },
        Face {
            name: "Noto Sans CJK JP",
            kanji: 1.0,
            kana: 1.0,
            latin: 0.56,
        },
        Face {
            name: "Yu Gothic UI",
            kanji: 0.95,
            kana: 0.82,
            latin: 0.54,
        },
        Face {
            name: "Yu Gothic UI(広め)",
            kanji: 1.0,
            kana: 0.9,
            latin: 0.58,
        },
    ];

    fn width(text: &str, face: &Face, size: f32) -> f32 {
        text.chars()
            .map(|letter| match letter {
                letter if is_hiragana(letter) => face.kana,
                letter if letter.is_ascii() => face.latin,
                _ => face.kanji,
            })
            .sum::<f32>()
            * size
    }

    /// 画面に出る文(名前，文，字の大きさ，幅)．キーの名前は，Windows と macOS の両方で調べる
    fn texts(guide: &Guide) -> Vec<(String, String, f32, f32)> {
        let mac = |text: &str| {
            [
                ("{Ctrl+", "⌃+"),
                ("Opt+", "⌥+"),
                ("Shift+", "⇧+"),
                ("{", ""),
                ("}", ""),
            ]
            .iter()
            .fold(text.to_string(), |text, (from, to)| text.replace(from, to))
        };
        let mut texts = Vec::new();
        for page in &guide.pages {
            texts.push((page.id.clone(), page.title.clone(), TITLE_SIZE, SIDE));
            for body in [guide.plain(&page.body), mac(&page.body)] {
                texts.push((page.id.clone(), body, BODY_SIZE, SIDE));
            }
            for note in page.os.values() {
                texts.push((page.id.clone(), guide.plain(note), NOTE_SIZE, NOTE));
                texts.push((page.id.clone(), mac(note), NOTE_SIZE, NOTE));
            }
        }
        for text in [&guide.ui.quick_note, &guide.ui.save_failed] {
            texts.push(("ui".into(), text.clone(), NOTE_SIZE, NOTE));
        }
        texts
    }

    #[test]
    fn どの書体でも_最後の行に数文字だけを残さず_行からはみ出さない() {
        let guide = Guide::load().unwrap();
        let mut bad = Vec::new();
        for (id, text, size, available) in texts(&guide) {
            for face in &FACES {
                let measure = |line: &str| width(line, face, size);
                let broken = lines(&text, available, &measure);
                let short = broken.len() > 1 && broken.iter().any(|line| line.chars().count() < 5);
                let wide = broken.iter().any(|line| measure(line) > available);
                if short || wide {
                    bad.push(format!("{id}({}): {}", face.name, broken.join(" / ")));
                }
            }
        }
        assert!(bad.is_empty(), "{}", bad.join("\n"));
    }

    #[test]
    fn 見出しと_1_文の説明は_1_行に収まる() {
        let guide = Guide::load().unwrap();
        let mut bad = Vec::new();
        for (id, text, size, available) in texts(&guide) {
            for face in &FACES {
                let measure = |line: &str| width(line, face, size);
                for sentence in sentences(&text) {
                    if measure(sentence) > available {
                        bad.push(format!("{id}({}): {sentence}", face.name));
                    }
                }
            }
        }
        assert!(bad.is_empty(), "{}", bad.join("\n"));
    }

    #[test]
    fn 語の切れ目で折り返す() {
        // 1 字を 1 とする
        let measure = |line: &str| line.chars().count() as f32;
        assert_eq!(
            lines("入力モードは、キーで切り替わります。", 16.0, &measure),
            ["入力モードは、キーで", "切り替わります。"]
        );
        // 2 つの文は，文ごとに行を分ける
        assert_eq!(
            lines(
                "設定が完了しました。説明は、次の章にあります。",
                16.0,
                &measure
            ),
            ["設定が完了しました。", "説明は、次の章にあります。"]
        );
        // 数と，キーの名前のあとの助詞は離さない
        assert_eq!(
            phrases("候補は 2 種類で、Shift で選択"),
            ["候補は ", "2 種類で、", "Shift で", "選択"]
        );
        assert_eq!(lines("短い文です。", 16.0, &measure), ["短い文です。"]);
    }

    #[test]
    fn 行の並びは正解と同じ() {
        let guide = Guide::load().unwrap();
        // わざと狭い幅でも比べ，折り返しの規則がずれていないことを確かめる
        let face = &FACES[1];
        let rows: Vec<String> = texts(&guide)
            .into_iter()
            .flat_map(|(_, text, ..)| {
                [30.0_f32, 18.0].map(|available| {
                    let broken = lines(&text, available, &|line| width(line, face, 1.0));
                    json!({"text": text, "width": available, "lines": broken}).to_string()
                })
            })
            .collect();
        let shown = format!("[\n{}\n]\n", rows.join(",\n"));
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(LINES);
        if std::env::var_os("HAJIME_WRITE_ONBOARDING_FRAMES").is_some() {
            std::fs::write(&path, &shown).unwrap();
        }
        assert_eq!(std::fs::read_to_string(&path).unwrap(), shown);
    }
}
