#![forbid(unsafe_code)]

//! 入力位置の下の案内(macOS の NoteView)，モード表示(ModeIndicatorView)，続く語句の予測のウィンドウ(PredictionView)，入力中の読みのウィンドウ(ReadingView)

use super::paint::Painter;
use super::{fitting, Draw, Frame, Look, Measure, Scene};
use crate::theme::Font;
use tokens::size::{candidate, glass, mode_indicator, prediction as spacing, reading as ruby};

/// 枠線(角丸)，外枠とベベル(platinum と desk)の太さ．小さなウィンドウの余白はこの内側から測る
fn edge(look: &Look) -> f32 {
    if look.theme.is_rounded() {
        candidate::FRAME_WIDTH
    } else {
        candidate::FRAME_WIDTH + candidate::BEVEL_WIDTH
    }
}

/// 打ち間違いを直したこと・「もしかして」を知らせる 1 行
pub fn note(note: &ipc::Note, look: &Look, measure: &dyn Measure) -> Scene {
    let mut painter = Painter::new(look, measure);
    let inset = edge(look);
    // 1 行だけの小さなウィンドウの余白(予測のウィンドウ・モード表示と同じ)．中身の高さは足元の行と同じ決め方
    let width = (painter.note_width(note) + (glass::COMPACT_PADDING_X + inset) * 2.0).ceil();
    let content = glass::NOTE_ICON_SIZE
        .max(glass::KEYCAP_HEIGHT)
        .max(measure.height(Font::Label).ceil());
    let height = (content + (glass::COMPACT_PADDING_Y + inset) * 2.0).ceil();
    let body = Frame::new(0.0, 0.0, width, height);
    painter.panel(body);
    painter.note(note, glass::COMPACT_PADDING_X + inset, body.mid_y());
    painter.finish(width, height)
}

/// 打っているあいだの続く語句の予測．変換の候補のウィンドウとは別のウィンドウで，組み立て中の文字の右に出す．
/// 打った部分はふつうの文字の色，補う部分は薄い色で描き，確定のキーをキーキャップで添える
pub fn prediction(prediction: &ipc::Prediction, look: &Look, measure: &dyn Measure) -> Scene {
    let mut painter = Painter::new(look, measure);
    let theme = look.theme;
    let inset = edge(look);
    let typed = painter.width(&prediction.typed, Font::Candidate);
    let completion = painter.width(&prediction.completion, Font::Candidate);
    let key = prediction
        .key
        .as_deref()
        .map_or(0.0, |key| spacing::KEY_GAP + painter.keys_width(key));
    let width = (typed + completion + key + (spacing::PADDING_X + inset) * 2.0).ceil();
    let content = measure
        .height(Font::Candidate)
        .ceil()
        .max(glass::KEYCAP_HEIGHT);
    let height = (content + (spacing::PADDING_Y + inset) * 2.0).ceil();
    let body = Frame::new(0.0, 0.0, width, height);
    painter.panel(body);
    let x = spacing::PADDING_X + inset;
    painter.text(&prediction.typed, Font::Candidate, theme.text, x, body);
    painter.text(
        &prediction.completion,
        Font::Candidate,
        theme.text_muted,
        x + typed,
        body,
    );
    if let Some(key) = prediction.key.as_deref() {
        painter.keys(
            key,
            (x + typed + completion + spacing::KEY_GAP).round(),
            body.mid_y(),
        );
    }
    painter.finish(width, height)
}

/// 入力中の読み(R-31)．変換して見せている組み立て中の文字の読みを，行の上に添える小さな 1 行のウィンドウ．
/// 案内と同じ小さな字で，1 行に収める．幅の上限(size.reading.max-width)を超える読みは，頭を「…」で省いて打ったばかりの終わりの側を見せる．
/// 低いウィンドウなので，角の丸みは高さの半分までにする
pub fn reading(text: &str, look: &Look, measure: &dyn Measure) -> Scene {
    let mut painter = Painter::new(look, measure);
    let theme = look.theme;
    let inset = edge(look);
    let margin = ruby::PADDING_X + inset;
    let shown = fitting::truncated_head(text, ruby::MAX_WIDTH - margin * 2.0, &|text| {
        measure.width(text, Font::Label).ceil()
    });
    let width = (painter.width(&shown, Font::Label) + margin * 2.0).ceil();
    let height = (measure.height(Font::Label).ceil() + (ruby::PADDING_Y + inset) * 2.0).ceil();
    let body = Frame::new(0.0, 0.0, width, height);
    if theme.is_rounded() {
        // すりガラスの背景なら，面と枠線と角の丸みは OS が描く
        if !theme.backdrop {
            painter.draws.push(Draw::RoundRect {
                frame: body.inset(0.5, 0.5),
                radius: theme.corner_radius.min(height / 2.0),
                fill: Some(theme.surface),
                stroke: Some((theme.frame, candidate::FRAME_WIDTH)),
            });
        }
    } else {
        painter.panel(body);
    }
    painter.text(&shown, Font::Label, theme.text, margin, body);
    painter.finish(width, height)
}

/// モード表示(入力モードの「あ」「A」や，切り替えた入力方式)．角丸のテーマは角丸の正方形(文字が長いときは横に伸ばす)，platinum と desk は文字に合わせた四角
pub fn mode(label: &str, look: &Look, measure: &dyn Measure) -> Scene {
    let mut painter = Painter::new(look, measure);
    let text_width = measure.width(label, Font::Mode);
    let (width, height) = if look.theme.is_rounded() {
        (
            glass::MODE_INDICATOR_SIZE
                .max(text_width + mode_indicator::PADDING_X * 2.0)
                .ceil(),
            glass::MODE_INDICATOR_SIZE,
        )
    } else {
        let inset = candidate::FRAME_WIDTH + candidate::BEVEL_WIDTH;
        (
            (text_width + mode_indicator::PADDING_X * 2.0 + inset * 2.0).ceil(),
            (measure.height(Font::Mode).ceil() + mode_indicator::PADDING_Y * 2.0 + inset * 2.0)
                .ceil(),
        )
    };
    let body = Frame::new(0.0, 0.0, width, height);
    painter.panel(body);
    painter.centered(label, Font::Mode, look.theme.text, body);
    painter.finish(width, height)
}

#[cfg(test)]
mod tests {
    use super::super::testing::*;
    use super::*;

    #[test]
    fn 予測は打った部分をふつうの色_補う部分を薄い色で描き_キーは文字にしない() {
        for name in ["automatic", "platinum"] {
            let theme = theme(name);
            let shown = ipc::Prediction {
                typed: "エピ".into(),
                completion: "ソード".into(),
                key: Some("Tab".into()),
            };
            let scene = prediction(&shown, &Look::new(&theme, 15.0), &Fixed);
            let drawn = texts(&scene);
            assert!(drawn.contains(&("エピ".into(), theme.text)));
            assert!(drawn.contains(&("ソード".into(), theme.text_muted)));
            assert!(!drawn.iter().any(|(text, _)| text.contains("Tab")));
            // キーの案内を出さない設定ではタグを付けず，そのぶん狭い
            let plain = prediction(
                &ipc::Prediction { key: None, ..shown },
                &Look::new(&theme, 15.0),
                &Fixed,
            );
            assert!(plain.width < scene.width);
        }
    }

    #[test]
    fn 読みは小さな字の_1_行のウィンドウにし_テーマの面と文字の色で描く() {
        for name in ["automatic", "washi", "platinum", "desk"] {
            let theme = theme(name);
            let look = Look::new(&theme, 15.0);
            let scene = reading("きょうはいいてんき", &look, &Fixed);
            assert_eq!(
                texts(&scene),
                vec![("きょうはいいてんき".to_string(), theme.text)],
                "{name}"
            );
            let inset = edge(&look);
            assert_eq!(
                scene.width,
                90.0 + (ruby::PADDING_X + inset) * 2.0,
                "{name}"
            );
            assert_eq!(
                scene.height,
                12.0 + (ruby::PADDING_Y + inset) * 2.0,
                "{name}"
            );
            // 予測のウィンドウより低い(組み立て中の文字に添える小さなウィンドウ)
            let prediction = prediction(
                &ipc::Prediction {
                    typed: "あ".into(),
                    completion: "い".into(),
                    key: None,
                },
                &look,
                &Fixed,
            );
            assert!(scene.height < prediction.height, "{name}");
            // 押せる所は無い
            assert!(scene.hits.is_empty(), "{name}");
        }
    }

    #[test]
    fn 読みのウィンドウの角の丸みは高さの半分まで() {
        let theme = theme("washi");
        let scene = reading("かな", &Look::new(&theme, 15.0), &Fixed);
        assert!(scene.draws.iter().any(|draw| matches!(draw,
            Draw::RoundRect { radius, fill: Some(fill), .. }
                if *radius <= scene.height / 2.0 && *fill == theme.surface)));
    }

    #[test]
    fn 長い読みは幅の上限に収め_頭を省いて終わりの側を見せる() {
        let theme = theme("washi");
        let long = "あ".repeat(60) + "おわり";
        let scene = reading(&long, &Look::new(&theme, 15.0), &Fixed);
        assert!(scene.width <= ruby::MAX_WIDTH);
        let drawn = texts(&scene);
        assert_eq!(drawn.len(), 1);
        assert!(drawn[0].0.starts_with('…'));
        assert!(drawn[0].0.ends_with("おわり"));
        // 上限いっぱいまで見せる(あと 1 字足すと上限を超える)
        assert!(scene.width + 10.0 > ruby::MAX_WIDTH);
    }

    #[test]
    fn すりガラスの背景では面を塗らない() {
        let theme = crate::theme::ResolvedTheme {
            backdrop: true,
            ..theme("nordic")
        };
        let scene = reading("かな", &Look::new(&theme, 15.0), &Fixed);
        assert!(!scene
            .draws
            .iter()
            .any(|draw| matches!(draw, Draw::RoundRect { .. })));
    }

    #[test]
    fn 角丸のテーマのモード表示は正方形() {
        let theme = theme("automatic");
        let scene = mode("あ", &Look::new(&theme, 15.0), &Fixed);
        assert_eq!(scene.width, glass::MODE_INDICATOR_SIZE);
        assert_eq!(scene.height, glass::MODE_INDICATOR_SIZE);
        assert!(texts(&scene).contains(&("あ".into(), theme.text)));
    }

    #[test]
    fn 長いタグは横に伸ばす() {
        let theme = theme("automatic");
        let scene = mode("ローマ字", &Look::new(&theme, 15.0), &Fixed);
        assert!(scene.width > glass::MODE_INDICATOR_SIZE);
        assert_eq!(scene.height, glass::MODE_INDICATOR_SIZE);
    }

    #[test]
    fn platinum_のモード表示は立体の縁() {
        let theme = theme("platinum");
        let scene = mode("A", &Look::new(&theme, 15.0), &Fixed);
        assert_eq!(
            scene.draws[0],
            Draw::Rect {
                frame: Frame::new(0.0, 0.0, scene.width, scene.height),
                color: theme.frame
            }
        );
    }

    fn correction_note() -> ipc::Note {
        ipc::Note {
            tone: ipc::NoteTone::Correction,
            title: "修正".into(),
            subject: Some("ようですね".into()),
            key: Some("Esc".into()),
            key_action: Some("元に戻す".into()),
            text: "修正「ようですね」　Esc 元に戻す".into(),
        }
    }

    #[test]
    fn 案内はアイコンのあとに主な語を補正の色で出し_直す前の字を薄く取り消す() {
        let theme = theme("washi");
        let scene = note(&correction_note(), &Look::new(&theme, 15.0), &Fixed);
        // 頭のアイコンの丸の右に主な語を置く
        let title = text_frame(&scene, "修正").expect("主な語");
        assert_eq!(
            title.x,
            candidate::FRAME_WIDTH
                + glass::COMPACT_PADDING_X
                + glass::NOTE_ICON_SIZE
                + glass::NOTE_GAP
        );
        assert!(texts(&scene).contains(&("修正".into(), theme.correction)));
        assert!(texts(&scene).contains(&("ようですね".into(), theme.text_muted)));
        assert!(texts(&scene).contains(&("元に戻す".into(), theme.text_muted)));
        // 直す前の字には取り消し線を引く
        let subject = text_frame(&scene, "ようですね").expect("直す前の字");
        assert!(scene.draws.iter().any(|draw| matches!(draw,
            Draw::Rect { frame, color } if *color == theme.text_muted && frame.x == subject.x && frame.height <= 1.0)));
    }

    #[test]
    fn ほかの知らせにはアイコンを付けない() {
        let theme = theme("washi");
        let info = ipc::Note {
            tone: ipc::NoteTone::Info,
            title: "学習から削除しました".into(),
            subject: None,
            key: None,
            key_action: None,
            text: "学習から削除しました".into(),
        };
        let scene = note(&info, &Look::new(&theme, 15.0), &Fixed);
        assert_eq!(
            text_frame(&scene, "学習から削除しました").map(|frame| frame.x),
            Some(candidate::FRAME_WIDTH + glass::COMPACT_PADDING_X)
        );
        assert!(!scene
            .draws
            .iter()
            .any(|draw| matches!(draw, Draw::Ellipse { .. })));
    }
}
