#![forbid(unsafe_code)]

//! 候補ウィンドウと分岐図に共通の部品(macOS の GlassDrawing と BevelDrawing に当たる)

use super::{Draw, Frame, Look, Measure, Point, Scene};
use crate::keys::{self, Icon, Part};
use crate::theme::{Color, Font, Kind, ResolvedTheme};
use ipc::{CommandKind, KeyHint};
use tokens::opacity;
use tokens::size::{branch, candidate, glass, part, space};

/// 候補の横のタグの色分け
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum TagStyle {
    /// 控えめな背景(「入力のまま」，取り込んだ辞書の名前，ユーザー辞書の語のコメント)
    Plain,
    /// 補正の色の背景(「修正」)
    Corrected,
    /// アクセントの色の背景(「コマンド」)
    Command,
}

impl TagStyle {
    /// 添え書きの文字から決める(コマンドかどうかは候補の種類で決める)
    pub fn of(text: &str, command: bool) -> Self {
        if command {
            Self::Command
        } else if text == crate::strings::CORRECTED {
            Self::Corrected
        } else {
            Self::Plain
        }
    }
}

pub(crate) struct Painter<'a> {
    pub theme: &'a ResolvedTheme,
    pub measure: &'a dyn Measure,
    pub draws: Vec<Draw>,
    pub hits: Vec<super::Hit>,
    /// 語の意味の吹き出しに覆わせない範囲
    pub keep_clear: Vec<Frame>,
    /// 語の意味の吹き出しをウィンドウの中の行の文字のすぐ右に置くときの範囲(一覧だけ)
    pub inside: Option<super::bubble::Inside>,
    /// 案内を押し続けているあいだだけ出すときの，押している修飾キーと案内の濃さ．None ならいつも出す
    pub hold: Option<(super::Held, f32)>,
    /// 候補と幹の字の大きさ(幹の文節の幅の下限に使う)
    pub font_size: f32,
}

impl<'a> Painter<'a> {
    pub fn new(look: &Look<'a>, measure: &'a dyn Measure) -> Self {
        Self {
            theme: look.theme,
            measure,
            draws: Vec::new(),
            hits: Vec::new(),
            keep_clear: Vec::new(),
            inside: None,
            hold: None,
            font_size: look.font_size,
        }
    }

    /// 今，この案内を出すか．押し続けて出すときは，押している修飾キーを使うキーの案内だけを出す
    pub fn shows_hint(&self, keys: &str) -> bool {
        self.hold.is_none_or(|(held, _)| held.uses(keys))
    }

    pub fn finish(self, width: f32, height: f32) -> Scene {
        Scene {
            width,
            height,
            body: Frame::new(0.0, 0.0, width, height),
            draws: self.draws,
            hits: self.hits,
            keep_clear: self.keep_clear,
            inside: self.inside,
            mirrored: false,
        }
    }

    /// マウスで押せる範囲を足す
    pub fn hit(&mut self, frame: Frame, target: ipc::PointerTarget) {
        self.hits.push(super::Hit { frame, target });
    }

    /// 文字の幅(切り上げ)
    pub fn width(&self, text: &str, font: Font) -> f32 {
        if text.is_empty() {
            0.0
        } else {
            self.measure.width(text, font).ceil()
        }
    }

    pub fn rect(&mut self, frame: Frame, color: Color) {
        self.draws.push(Draw::Rect { frame, color });
    }

    /// 行の高さの中で縦に中央にそろえて描く．左端は整数に丸め，文字の輪郭をぼかさない
    pub fn text(&mut self, text: &str, font: Font, color: Color, x: f32, row: Frame) {
        if text.is_empty() {
            return;
        }
        let width = self.width(text, font);
        self.draws.push(Draw::Text {
            frame: Frame::new(x.round(), row.y, width, row.height),
            text: text.to_string(),
            font,
            color,
        });
    }

    /// 候補の文字(font で x から row に描いたもの)のすぐあとに添える控えめな説明(絵文字の名前)の幅．
    /// 候補の文字とのあいだを含む．説明が無ければ 0
    pub fn detail_width(&self, detail: Option<&str>) -> f32 {
        detail
            .filter(|detail| !detail.is_empty())
            .map_or(0.0, |detail| {
                candidate::DETAIL_GAP + self.width(detail, Font::Label)
            })
    }

    /// 候補の文字(font で x から row に描いたもの)のすぐあとに，控えめな説明(絵文字の名前)を小さい文字で添える．
    /// 候補の文字とベースラインをそろえる(どちらも行の高さの真ん中に描くと，大きさの違う文字はベースラインがずれる)
    pub fn detail(
        &mut self,
        text: &str,
        font: Font,
        detail: &str,
        color: Color,
        x: f32,
        row: Frame,
    ) {
        if detail.is_empty() {
            return;
        }
        let (text_height, text_baseline) = self.measure.line(text, font);
        let (height, baseline) = self.measure.line(detail, Font::Label);
        let base_y = row.y + (row.height - text_height) / 2.0 + text_baseline;
        let left = x + self.width(text, font) + candidate::DETAIL_GAP;
        self.text(
            detail,
            Font::Label,
            color,
            left,
            Frame::new(left, base_y - baseline, 0.0, height),
        );
    }

    /// 右端を right にそろえて描く
    pub fn text_right(&mut self, text: &str, font: Font, color: Color, right: f32, row: Frame) {
        let width = self.width(text, font);
        self.text(text, font, color, right - width, row);
    }

    /// frame の中央に描く
    pub fn centered(&mut self, text: &str, font: Font, color: Color, frame: Frame) {
        let width = self.measure.width(text, font);
        self.text(text, font, color, frame.mid_x() - width / 2.0, frame);
    }

    // MARK: - 枠

    /// ウィンドウの枠．角丸のテーマは角丸の枠線と面(すりガラスの背景なら面を塗らない)，platinum と desk はベベル
    pub fn panel(&mut self, body: Frame) {
        if self.theme.is_rounded() {
            if self.theme.backdrop {
                // 背景と枠線と角の丸みは OS(DWM)が描く
                return;
            }
            self.draws.push(Draw::RoundRect {
                frame: body.inset(0.5, 0.5),
                radius: self.theme.corner_radius,
                fill: Some(self.theme.surface),
                stroke: Some((self.theme.frame, candidate::FRAME_WIDTH)),
            });
            return;
        }
        if self.theme.has_drop_shadow() {
            // ぼかしの無い影(desk だけ)．右と下に出す
            self.rect(
                body.offset(candidate::SHADOW_OFFSET, candidate::SHADOW_OFFSET),
                self.theme.frame,
            );
        }
        self.bevel(body, self.theme.surface);
    }

    /// 外枠 1 ドット，その内側に明るい線(左と上)と暗い線(右と下)を描き，面を塗る
    fn bevel(&mut self, frame: Frame, surface: Color) {
        let line = candidate::FRAME_WIDTH;
        let bevel = candidate::BEVEL_WIDTH;
        self.rect(frame, self.theme.frame);
        let inner = frame.inset(line, line);
        self.rect(inner, surface);
        self.rect(
            Frame::new(inner.x, inner.y, inner.width, bevel),
            self.theme.bevel_light,
        );
        self.rect(
            Frame::new(inner.x, inner.y, bevel, inner.height),
            self.theme.bevel_light,
        );
        self.rect(
            Frame::new(inner.x, inner.max_y() - bevel, inner.width, bevel),
            self.theme.bevel_shadow,
        );
        self.rect(
            Frame::new(inner.max_x() - bevel, inner.y, bevel, inner.height),
            self.theme.bevel_shadow,
        );
    }

    /// 区画を分ける 1 ドットの線
    pub fn separator(&mut self, y: f32, from: f32, to: f32) {
        self.rect(
            Frame::new(from, y, to - from, candidate::FRAME_WIDTH),
            self.theme.line,
        );
    }

    /// 選んでいるものの角丸の背景
    pub fn capsule(&mut self, frame: Frame, color: Color) {
        self.draws.push(Draw::RoundRect {
            frame,
            radius: glass::SELECTION_RADIUS,
            fill: Some(color),
            stroke: None,
        });
    }

    // MARK: - 番号の丸

    /// 番号などを入れる小さな丸．selected は選んでいる行の上(選択の背景)に描くとき
    pub fn badge(
        &mut self,
        label: &str,
        center: Point,
        selected: bool,
        opacity: f32,
        side: f32,
        font: Font,
    ) {
        let frame = Frame::square(center, side);
        let fill = if selected {
            self.theme
                .selection_text
                .with_alpha(opacity::badge::SELECTED)
        } else {
            self.theme.badge.faded(opacity)
        };
        self.draws.push(Draw::Ellipse { frame, color: fill });
        let color = if selected {
            self.theme.selection_text
        } else {
            self.theme.text_muted.faded(opacity)
        };
        self.label(label, color, frame, font);
    }

    /// 番号は文字で，矢印などの記号はアイコンで，frame の中央に描く
    pub fn label(&mut self, label: &str, color: Color, frame: Frame, font: Font) {
        if let Some(icon) = keys::icon(label) {
            let side = self.icon_size(font) - 1.0;
            self.icon(
                icon,
                Frame::square(Point::new(frame.mid_x(), frame.mid_y()), side),
                color,
            );
            return;
        }
        self.centered(label, font, color, frame);
    }

    /// アイコンを frame の中に線画で描く
    pub fn icon(&mut self, icon: Icon, frame: Frame, color: Color) {
        self.draws.push(Draw::Icon {
            icon,
            frame,
            color,
            width: glass::LINE_WIDTH,
        });
    }

    /// アイコンの大きさ．文字の大きさと同じ正方形
    fn icon_size(&self, font: Font) -> f32 {
        self.theme.font(font, candidate::FONT_SIZE).size
    }

    // MARK: - 下線

    /// 文節の下線．実線か点線．角丸のテーマは丸い点と丸い端の線
    pub fn underline(&mut self, from: f32, to: f32, y: f32, color: Color, dotted: bool) {
        if self.theme.is_rounded() {
            self.draws.push(Draw::Line {
                from: Point::new(from, y),
                to: Point::new(to, y),
                color,
                width: glass::LINE_WIDTH_SELECTED,
                dot_pitch: dotted.then_some(glass::DOT_PITCH),
            });
            return;
        }
        let line = Frame::new(from, y, to - from, branch::LINE_WIDTH);
        if !dotted {
            self.rect(line, color);
            return;
        }
        let step = branch::LINE_WIDTH_SELECTED * 2.0;
        let mut x = line.x;
        while x < line.max_x() {
            self.rect(
                Frame::new(
                    x,
                    line.y,
                    branch::LINE_WIDTH_SELECTED.min(line.max_x() - x),
                    line.height,
                ),
                color,
            );
            x += step;
        }
    }

    // MARK: - 案内とタグ(macOS の NoteDrawing と同じ形)

    /// 案内の頭のアイコン．ほかの知らせにはアイコンを付けない
    fn note_icon(tone: ipc::NoteTone) -> Option<Icon> {
        match tone {
            ipc::NoteTone::Correction => Some(Icon::Sparkle),
            ipc::NoteTone::Suggestion => Some(Icon::Lightbulb),
            ipc::NoteTone::Info => None,
        }
    }

    fn note_hints(note: &ipc::Note) -> Vec<KeyHint> {
        match (&note.key, &note.key_action) {
            (Some(key), Some(action)) => vec![KeyHint {
                keys: key.clone(),
                label: action.clone(),
            }],
            _ => Vec::new(),
        }
    }

    /// 案内の幅．描くときと大きさを求めるときで同じものを使う
    pub fn note_width(&self, note: &ipc::Note) -> f32 {
        let mut parts = Vec::new();
        if Self::note_icon(note.tone).is_some() {
            parts.push(glass::NOTE_ICON_SIZE);
        }
        if !note.title.is_empty() {
            parts.push(self.width(&note.title, Font::Label));
        }
        if let Some(subject) = &note.subject {
            parts.push(self.width(subject, Font::Label));
        }
        let hints = Self::note_hints(note);
        if !hints.is_empty() {
            parts.push(self.hints_width(&hints));
        }
        parts.iter().sum::<f32>() + glass::NOTE_GAP * parts.len().saturating_sub(1) as f32
    }

    /// 案内を x から左寄せで描く: 頭のアイコン(補正の色の背景の丸)，主な語(補正の色)，
    /// 対象の字(直す前の字は薄く取り消し線，直した字は文字の色)，キーキャップとそのキーでできること
    pub fn note(&mut self, note: &ipc::Note, x: f32, mid_y: f32) {
        let theme = self.theme;
        let mut x = x;
        if let Some(icon) = Self::note_icon(note.tone) {
            let frame = Frame::square(
                Point::new(x + glass::NOTE_ICON_SIZE / 2.0, mid_y),
                glass::NOTE_ICON_SIZE,
            );
            if theme.is_rounded() {
                self.draws.push(Draw::Ellipse {
                    frame,
                    color: theme.correction_tint(),
                });
            } else {
                self.rect(frame, theme.correction_tint());
            }
            self.icon(
                icon,
                Frame::square(
                    Point::new(frame.mid_x(), frame.mid_y()),
                    glass::KEY_FONT_SIZE,
                ),
                theme.correction,
            );
            x = frame.max_x() + glass::NOTE_GAP;
        }
        let row = Frame::new(
            x,
            (mid_y - glass::FOOTER_HEIGHT / 2.0).round(),
            0.0,
            glass::FOOTER_HEIGHT,
        );
        if !note.title.is_empty() {
            let color = if note.tone == ipc::NoteTone::Info {
                theme.text_muted
            } else {
                theme.correction
            };
            self.text(&note.title, Font::Label, color, x, row);
            x += self.width(&note.title, Font::Label) + glass::NOTE_GAP;
        }
        if let Some(subject) = &note.subject {
            let width = self.width(subject, Font::Label);
            if note.tone == ipc::NoteTone::Correction {
                // 直す前の字は，消したことが分かるよう取り消し線で薄く
                self.text(subject, Font::Label, theme.text_muted, x, row);
                self.rect(
                    Frame::new(x, mid_y.round(), width, branch::LINE_WIDTH),
                    theme.text_muted,
                );
            } else {
                self.text(subject, Font::Label, theme.text, x, row);
            }
            x += width + glass::NOTE_GAP;
        }
        let hints = Self::note_hints(note);
        if !hints.is_empty() {
            self.hints(&hints, x, mid_y);
        }
    }

    /// 候補の横のタグの幅
    pub fn tag_width(&self, text: &str) -> f32 {
        (self.width(text, Font::Label) + glass::TAG_PADDING_X * 2.0).ceil()
    }

    /// タグの枠．描くときと押した位置を調べるときで同じものを使う
    pub fn tag_frame(&self, text: &str, max_x: f32, mid_y: f32) -> Frame {
        let width = self.tag_width(text);
        Frame::new(
            (max_x - width).round(),
            (mid_y - glass::TAG_HEIGHT / 2.0).round(),
            width,
            glass::TAG_HEIGHT,
        )
    }

    /// タグを押せる範囲．タグの左右の幅で，行(row)の高さいっぱいにする(背の低いタグでも押しやすいように．macOS の NoteDrawing.tagHitRect)
    pub fn tag_hit_frame(&self, text: &str, max_x: f32, row: Frame) -> Frame {
        let tag = self.tag_frame(text, max_x, row.mid_y());
        Frame::new(tag.x, row.y, tag.width, row.height)
    }

    /// 候補の横のタグ(「修正」「入力のまま」「コマンド」，取り込んだ辞書の名前，ユーザー辞書の語のコメント)．「修正」は補正の色の背景，
    /// コマンドはアクセントの色の背景，ほかは控えめな背景．selected は選んでいる行の上(選択の背景)に描くとき
    pub fn tag(&mut self, text: &str, max_x: f32, mid_y: f32, selected: bool, style: TagStyle) {
        let theme = self.theme;
        let frame = self.tag_frame(text, max_x, mid_y);
        let (fill, color) = if selected {
            (
                theme.selection_text.with_alpha(opacity::badge::SELECTED),
                theme.selection_text,
            )
        } else {
            match style {
                TagStyle::Corrected => (theme.correction_tint(), theme.correction),
                TagStyle::Command => (theme.command_tint(), theme.selection),
                TagStyle::Plain => (theme.badge, theme.text_muted),
            }
        };
        let radius = if theme.is_rounded() {
            glass::TAG_RADIUS
        } else {
            0.0
        };
        self.draws.push(Draw::RoundRect {
            frame,
            radius,
            fill: Some(fill),
            stroke: None,
        });
        self.centered(text, Font::Label, color, frame);
    }

    // MARK: - コマンドの候補(macOS の CommandDrawing と同じ形)

    /// 種類ごとのアイコン
    fn command_icon(kind: CommandKind) -> Icon {
        match kind {
            CommandKind::OpenApplication => Icon::Window,
            CommandKind::OpenURL => Icon::Globe,
            CommandKind::OpenFile => Icon::Document,
            CommandKind::RunShortcut => Icon::Layers,
        }
    }

    /// 種類のアイコンと，そのあとの文字までの空きを合わせた幅
    pub fn command_width() -> f32 {
        glass::COMMAND_ICON_SIZE + glass::NOTE_GAP
    }

    /// x を左端に種類のアイコンを描く．アクセントの色を薄く敷いた四角(角丸のテーマは角を丸める)にアクセントの色の線画．
    /// selected は選んでいる行の上(選択の背景)に描くとき．opacity は出し始めの薄さ
    pub fn command(&mut self, kind: CommandKind, x: f32, mid_y: f32, selected: bool, opacity: f32) {
        let theme = self.theme;
        let size = glass::COMMAND_ICON_SIZE;
        let frame = Frame::new(x.round(), (mid_y - size / 2.0).round(), size, size);
        let (fill, color) = if selected {
            (
                theme.selection_text.with_alpha(opacity::badge::SELECTED),
                theme.selection_text,
            )
        } else {
            (theme.command_tint(), theme.selection)
        };
        let radius = if theme.is_rounded() {
            glass::COMMAND_ICON_RADIUS
        } else {
            0.0
        };
        self.draws.push(Draw::RoundRect {
            frame,
            radius,
            fill: Some(fill.faded(opacity)),
            stroke: None,
        });
        self.icon(
            Self::command_icon(kind),
            Frame::square(
                Point::new(frame.mid_x(), frame.mid_y()),
                glass::KEY_FONT_SIZE,
            ),
            color.faded(opacity),
        );
    }

    // MARK: - 足元の案内

    /// 案内の幅．描くときと大きさを求めるときで同じものを使う
    pub fn hints_width(&self, hints: &[KeyHint]) -> f32 {
        if hints.is_empty() {
            return 0.0;
        }
        hints.iter().map(|hint| self.hint_width(hint)).sum::<f32>()
            + glass::HINT_GAP * (hints.len() - 1) as f32
    }

    /// キーキャップとその説明を左から並べる．1 つの案内に複数のキーがあれば(「↓ Tab」)，
    /// キーごとにキーキャップを並べてから説明を書く．タグの形はテーマに合わせる:
    /// 角丸のテーマは角丸，platinum はベベル，desk は文字の色の縁取り
    pub fn hints(&mut self, hints: &[KeyHint], x: f32, mid_y: f32) {
        let mut x = x;
        for hint in hints {
            let mut cap_x = x;
            for parts in keys::keycaps(&hint.keys) {
                let cap = Frame::new(
                    cap_x,
                    (mid_y - glass::KEYCAP_HEIGHT / 2.0).round(),
                    self.keycap_width(&parts),
                    glass::KEYCAP_HEIGHT,
                );
                self.keycap(cap);
                let mut part_x = cap.x + glass::KEYCAP_PADDING_X;
                for part in &parts {
                    let width = self.part_width(part);
                    let frame = Frame::new(part_x, cap.y, width, cap.height);
                    match part {
                        Part::Icon(icon) => {
                            let side = glass::KEY_FONT_SIZE;
                            self.icon(
                                *icon,
                                Frame::square(Point::new(frame.mid_x(), frame.mid_y()), side),
                                self.theme.text,
                            );
                        }
                        Part::Text(text) => self.centered(text, Font::Key, self.theme.text, frame),
                    }
                    part_x += width + glass::KEYCAP_PART_GAP;
                }
                cap_x = cap.max_x() + glass::KEYCAP_GAP;
            }
            self.text(
                &hint.label,
                Font::Label,
                self.theme.text_muted,
                x + self.keycaps_width(&hint.keys) + glass::KEYCAP_PADDING_X,
                Frame::new(
                    x,
                    (mid_y - glass::FOOTER_HEIGHT / 2.0).round(),
                    0.0,
                    glass::FOOTER_HEIGHT,
                ),
            );
            x += self.hint_width(hint) + glass::HINT_GAP;
        }
    }

    /// キーキャップの背景と枠線(パレットの肌の色のボタンも同じ形にする)
    pub fn keycap(&mut self, cap: Frame) {
        match self.theme.kind {
            Kind::Platinum => self.bevel(cap, self.theme.surface),
            Kind::Desk => {
                // 蛍光表示管の琥珀色で縁取ったキーキャップ
                self.rect(cap, self.theme.text.with_alpha(opacity::keycap::DESK_FILL));
                self.draws.push(Draw::RoundRect {
                    frame: cap.inset(0.5, 0.5),
                    radius: 0.0,
                    fill: None,
                    stroke: Some((
                        self.theme.text.with_alpha(opacity::keycap::DESK_STROKE),
                        candidate::FRAME_WIDTH,
                    )),
                });
            }
            _ => self.draws.push(Draw::RoundRect {
                frame: cap.inset(0.5, 0.5),
                radius: glass::KEYCAP_RADIUS,
                fill: Some(self.theme.badge),
                stroke: Some((self.theme.line, candidate::FRAME_WIDTH)),
            }),
        }
    }

    fn part_width(&self, part: &Part) -> f32 {
        match part {
            Part::Icon(_) => glass::KEY_FONT_SIZE.ceil(),
            Part::Text(text) => self.width(text, Font::Key),
        }
    }

    fn keycap_width(&self, parts: &[Part]) -> f32 {
        let content = parts.iter().map(|part| self.part_width(part)).sum::<f32>()
            + glass::KEYCAP_PART_GAP * parts.len().saturating_sub(1) as f32;
        glass::KEYCAP_HEIGHT.max((content + glass::KEYCAP_PADDING_X * 2.0).ceil())
    }

    /// 案内のキーキャップを並べた幅(説明を除く)
    /// キーキャップだけ(説明なし)の幅．予測のウィンドウの確定のキーに使う
    pub fn keys_width(&self, keys: &str) -> f32 {
        self.keycaps_width(keys)
    }

    /// キーキャップだけ(説明なし)を x から描く
    pub fn keys(&mut self, keys: &str, x: f32, mid_y: f32) {
        self.hints(
            &[KeyHint {
                keys: keys.to_string(),
                label: String::new(),
            }],
            x,
            mid_y,
        );
    }

    fn keycaps_width(&self, keys: &str) -> f32 {
        let caps = keys::keycaps(keys);
        caps.iter()
            .map(|parts| self.keycap_width(parts))
            .sum::<f32>()
            + glass::KEYCAP_GAP * caps.len().saturating_sub(1) as f32
    }

    fn hint_width(&self, hint: &KeyHint) -> f32 {
        self.keycaps_width(&hint.keys)
            + glass::KEYCAP_PADDING_X
            + self.width(&hint.label, Font::Label)
    }

    // MARK: - 分岐図の案内(macOS の BranchMapDrawing)

    /// キーの部品(文字かアイコン)を並べた幅．キーキャップの枠は含めない
    fn parts_width(&self, keys: &str) -> f32 {
        let caps = keys::keycaps(keys);
        caps.iter()
            .map(|parts| {
                parts.iter().map(|part| self.part_width(part)).sum::<f32>()
                    + glass::KEYCAP_PART_GAP * parts.len().saturating_sub(1) as f32
            })
            .sum::<f32>()
            + glass::KEYCAP_GAP * caps.len().saturating_sub(1) as f32
    }

    /// キーの部品を x から row の高さの真ん中に描き，描き終えた右の端(最後の部品のあとの空きを含む)を返す
    fn draw_parts(&mut self, keys: &str, x: f32, row: Frame, ink: Color) -> f32 {
        let mut part_x = x;
        for (index, parts) in keys::keycaps(keys).iter().enumerate() {
            if index > 0 {
                part_x += glass::KEYCAP_GAP - glass::KEYCAP_PART_GAP;
            }
            for part in parts {
                let width = self.part_width(part);
                let frame = Frame::new(part_x, row.y, width, row.height);
                match part {
                    Part::Icon(icon) => self.icon(
                        *icon,
                        Frame::square(
                            Point::new(frame.mid_x(), frame.mid_y()),
                            glass::KEY_FONT_SIZE,
                        ),
                        ink,
                    ),
                    Part::Text(text) => self.centered(text, Font::Key, ink, frame),
                }
                part_x += width + glass::KEYCAP_PART_GAP;
            }
        }
        part_x
    }

    /// 分岐図の，操作する場所に置く案内の幅．キーと言葉を 1 つの面で囲む
    pub fn placed_hint_width(&self, hint: &KeyHint) -> f32 {
        let label = if hint.label.is_empty() {
            0.0
        } else {
            self.width(&hint.label, Font::Key).ceil() + space::INLINE
        };
        glass::TAG_HEIGHT.max(part::TAG_PADDING_X * 2.0 + self.parts_width(&hint.keys) + label)
    }

    /// 案内を並べた幅
    pub fn placed_hints_width(&self, hints: &[KeyHint]) -> f32 {
        if hints.is_empty() {
            return 0.0;
        }
        hints
            .iter()
            .map(|hint| self.placed_hint_width(hint))
            .sum::<f32>()
            + glass::HINT_GAP * (hints.len() - 1) as f32
    }

    /// 案内を x から描く．候補の中身と見分けられるよう，文字の色の面に背景の色の文字(背景と反転した色)．
    /// selected なら選択の色の面(選んでいる文節へ移るキー)
    /// 押し続けて出す設定で，押している修飾キーを使わない案内は描かない(場所は呼ぶ側で空けたままにする)
    pub fn placed_hint(&mut self, hint: &KeyHint, x: f32, mid_y: f32, selected: bool) {
        if !self.shows_hint(&hint.keys) {
            return;
        }
        let opacity = self.hold.map_or(1.0, |(_, opacity)| opacity);
        let theme = self.theme;
        let width = self.placed_hint_width(hint);
        let rect = Frame::new(
            x.round(),
            (mid_y - glass::TAG_HEIGHT / 2.0).round(),
            width,
            glass::TAG_HEIGHT,
        );
        let (fill, ink) = if selected {
            (theme.selection, theme.selection_text)
        } else {
            (theme.hint_fill(), theme.hint_ink())
        };
        let (fill, ink) = (fill.faded(opacity), ink.faded(opacity));
        self.draws.push(Draw::RoundRect {
            frame: rect,
            radius: if theme.is_rounded() {
                tokens::size::branch_map::BADGE_RADIUS
            } else {
                0.0
            },
            fill: Some(fill),
            stroke: None,
        });
        // 言葉の無い案内(キーだけ)は，面の真ん中に置く
        let start = if hint.label.is_empty() {
            rect.mid_x() - self.parts_width(&hint.keys) / 2.0
        } else {
            rect.x + part::TAG_PADDING_X
        };
        let end = self.draw_parts(&hint.keys, start, rect, ink);
        if !hint.label.is_empty() {
            self.text(
                &hint.label,
                Font::Key,
                ink,
                end - glass::KEYCAP_PART_GAP + space::INLINE,
                rect,
            );
        }
    }

    /// 案内を x から左へ並べて描く
    pub fn placed_hints(&mut self, hints: &[KeyHint], x: f32, mid_y: f32) {
        let mut x = x;
        for hint in hints {
            self.placed_hint(hint, x, mid_y, false);
            x += self.placed_hint_width(hint) + glass::HINT_GAP;
        }
    }

    /// 文字種の前に置く，キーだけの印の幅．候補の番号と同じキーキャップの形
    pub fn key_mark_width(&self, keys: &str) -> f32 {
        glass::TAG_HEIGHT.max(part::TAG_PADDING_X * 2.0 + self.parts_width(keys))
    }

    /// キーだけの印を x から描く．selected なら選択の背景の上の描き方
    pub fn key_mark(&mut self, keys: &str, x: f32, mid_y: f32, selected: bool) {
        let theme = self.theme;
        let rect = Frame::new(
            x.round(),
            (mid_y - glass::TAG_HEIGHT / 2.0).round(),
            self.key_mark_width(keys),
            glass::TAG_HEIGHT,
        );
        self.badge_box(rect, selected);
        let ink = if selected {
            theme.selection_text
        } else {
            theme.text_muted
        };
        let start = rect.mid_x() - self.parts_width(keys) / 2.0;
        self.draw_parts(keys, start, rect, ink);
    }

    /// 分岐図の候補の番号と，キーだけの印の面．番号キー・キーで選べる物の印なので，キーキャップの形にする．
    /// 角の丸みは候補の行と同じ比率(size.branch-map.badge-radius)．選んでいる行の上では，選択の文字の色を薄く敷く
    pub fn badge_box(&mut self, rect: Frame, selected: bool) {
        let theme = self.theme;
        if !theme.is_rounded() {
            if !selected {
                self.keycap(rect);
            }
            return;
        }
        let stroke = tokens::size::part::STROKE;
        let (fill, line) = if selected {
            (
                theme.selection_text.with_alpha(opacity::badge::SELECTED),
                None,
            )
        } else {
            (theme.badge, Some((theme.line, stroke)))
        };
        self.draws.push(Draw::RoundRect {
            frame: rect.inset(stroke / 2.0, stroke / 2.0),
            radius: tokens::size::branch_map::BADGE_RADIUS,
            fill: Some(fill),
            stroke: line,
        });
    }

    /// 幅に収まる案内．前から並べ，収まらなくなったところから後ろを出さない(macOS の GlassDrawing.hints(fitting:))
    pub fn hints_fitting(&self, hints: &[KeyHint], width: f32) -> Vec<KeyHint> {
        let mut used = 0.0;
        let mut fitting = Vec::new();
        for hint in hints {
            let gap = if fitting.is_empty() {
                0.0
            } else {
                glass::HINT_GAP
            };
            let next = used + gap + self.hint_width(hint);
            if next > width {
                break;
            }
            used = next;
            fitting.push(hint.clone());
        }
        fitting
    }

    /// 幅に収まるよう末尾を「…」で省く
    pub fn truncated(&self, text: &str, font: Font, width: f32) -> String {
        if self.measure.width(text, font) <= width {
            return text.to_string();
        }
        let mut characters: Vec<char> = text.chars().collect();
        while !characters.is_empty() {
            let candidate: String = characters.iter().chain(std::iter::once(&'…')).collect();
            if self.measure.width(&candidate, font) <= width {
                return candidate;
            }
            characters.pop();
        }
        String::new()
    }
}
