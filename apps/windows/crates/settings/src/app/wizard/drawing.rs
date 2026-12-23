#![forbid(unsafe_code)]

//! 製品に部品の無い絵: キーボード，設定の画面の一部，1 ページだけの絵(ゲーム・同期など)．四角と文字だけで描く．
//! 中の文字は pages.json の場面にある(ここには書かない)

use super::super::page::TemplateMeasure;
use super::super::paint::{self, Canvas, State, TextLayout, TextStyle};
use super::super::theme::Color;
use super::*;
use crate::pages::{Control, Page as SettingsPage};
use crate::strings::{extras, settings as settings_text, templates};
use crate::template_reference::{pieces, place_chips, Item, Piece};
use tokens::onboarding_parts::part as parts;
use tokens::opacity::onboarding as shade;
use tokens::size::part;

/// 刻印どおりのかなと，親指シフト(NICOLA)のキーの並び
const KANA_ROWS: [&str; 4] = [
    "ぬふあうえおやゆよわほへ",
    "たていすかんなにらせ",
    "ちとしはきくまのりれけ",
    "つさそひこみもねるめろ",
];
const NICOLA_ROWS: [&str; 3] = [
    "。かたこさらちくつ，",
    "うしてけせはときいん",
    "．ひすふへめそねほ・",
];
const QWERTY_ROWS: [&str; 3] = ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"];
/// 設定の画面の縮図の，左の一覧の幅
const SIDEBAR_WIDTH: f32 = board::SLIDER_WIDTH;
/// 電卓のボタン(4 列)
const CALCULATOR: &str = "789÷456×123−0.=+";

fn text(source: &Value, name: &str) -> String {
    source.get(name).map(player::key_text).unwrap_or_default()
}

fn texts(value: Option<&Value>) -> Vec<String> {
    value
        .and_then(Value::as_array)
        .map(|list| list.iter().map(player::key_text).collect())
        .unwrap_or_default()
}

fn rows(source: &Value) -> Vec<Vec<String>> {
    source
        .get("rows")
        .and_then(Value::as_array)
        .map(|rows| rows.iter().map(|row| texts(Some(row))).collect())
        .unwrap_or_default()
}

/// count の値(on・n・x など)．無ければ 0
fn count(source: &Value, name: &str) -> usize {
    source.get(name).and_then(Value::as_u64).unwrap_or(0) as usize
}

/// area の中で，大きさ (width, height) のものを左右の真ん中に置く．alone なら上下も真ん中に置く
fn centered(area: Rect, width: f32, height: f32, alone: bool) -> Rect {
    let y = if alone {
        area.y + ((area.height - height) / 2.0).max(0.0)
    } else {
        area.y
    };
    Rect::new(area.x + (area.width - width) / 2.0, y, width, height)
}

/// 設定の画面のチップに無い書式の例の値(エンジンにつながないで開いたとき)
const EXTRA_EXAMPLES: [(&str, &str); 2] = [("{date+2d}", "2026/04/03"), ("{time:h:mm}", "9:30")];

/// 書式の例の値にした文(設定の画面のチップに添える例)．知らない書式はそのまま残す
pub(super) fn example(template: &str) -> String {
    pieces(template)
        .into_iter()
        .map(|piece| match piece {
            Piece::Placeholder(body) => {
                let code = format!("{{{body}}}");
                let extra = EXTRA_EXAMPLES.iter().find(|(name, _)| *name == code);
                item(&code)
                    .map(|item| item.example)
                    .or(extra.map(|(_, value)| *value))
                    .map_or(code, str::to_string)
            }
            Piece::Literal(text) | Piece::Unclosed(text) => text,
        })
        .collect()
}

/// ページの場面に出すチップの書き方
pub(super) fn chip_codes(page: &Page) -> Vec<String> {
    page.scenes
        .iter()
        .flat_map(|scene| &scene.steps)
        .filter_map(|step| step.get("p")?.get("chips"))
        .flat_map(|chips| texts(Some(chips)))
        .filter(|code| !code.starts_with("{text") && !code.starts_with("{reading"))
        .collect()
}

/// 書き方が code のチップ
fn item(code: &str) -> Option<&'static Item> {
    templates::MACRO
        .iter()
        .flat_map(|group| group.items)
        .find(|item| item.code == code)
}

/// 光の面の上の白
fn light() -> Color {
    Color::token(tokens::onboarding_sky::WHITE, 1.0)
}

impl Wizard {
    fn label(&self, name: &str) -> &str {
        self.guide.panel.labels.get(name).map_or("", String::as_str)
    }

    pub(super) fn paint_drawing(
        &self,
        canvas: &mut dyn Canvas,
        source: &Value,
        frame: &Frame,
        area: Rect,
    ) {
        let alone = Self::hides(frame);
        match text(source, "k").as_str() {
            "form" => self.paint_form(canvas, source, area, alone),
            "rule" => self.paint_rule(canvas, source, area),
            "settings" => self.paint_settings(canvas, &text(source, "page"), area),
            "table" => self.paint_table(canvas, source, area, alone),
            "file" => self.paint_file(canvas, source, area),
            "kb" => self.paint_keyboard(canvas, source, frame, area, alone),
            "swkeys" => self.paint_switch_keys(canvas, source, area),
            "thumb" => self.paint_thumb(canvas, source, area),
            "chips" => self.paint_chips(canvas, source, area),
            "toast" => self.paint_toast(canvas, source, area),
            "hand" => self.paint_handwriting(canvas, source, frame, area),
            "game" => self.paint_game(canvas, source, area),
            "calcapp" => self.paint_calculator(canvas, area),
            "ai" => self.paint_ai(canvas, source, area),
            "privacy" => self.paint_privacy(canvas, area),
            "sync" => self.paint_sync(canvas, source, area),
            _ => {}
        }
    }

    /// 入力欄を出さず，絵だけを真ん中に見せるか
    fn hides(frame: &Frame) -> bool {
        frame.marked.is_empty() && frame.committed.is_empty()
    }

    // MARK: - 部品

    /// 画面の絵の枠と背景
    fn screen(&self, canvas: &mut dyn Canvas, rect: Rect) {
        let palette = &self.theme.palette;
        if !self.theme.high_contrast {
            let shadow = Rect::new(rect.x, rect.y + space::INSET, rect.width, rect.height);
            canvas.fill_round(
                shadow,
                board::CARD_RADIUS,
                Color::from(parts::SHADOW).with_alpha(shade::KEYCAP_SHADOW),
            );
        }
        canvas.fill_round(rect, board::CARD_RADIUS, Color::from(palette.flyout));
        canvas.stroke_round(
            rect,
            board::CARD_RADIUS,
            part::STROKE,
            Color::from(palette.flyout_stroke),
        );
    }

    /// 画面の絵の，上の真ん中の題と区切りの線．題の下の y
    fn screen_title(&self, canvas: &mut dyn Canvas, rect: Rect, title: &str) -> f32 {
        let palette = &self.theme.palette;
        let row = Rect::new(rect.x, rect.y, rect.width, size::CONTROL_HEIGHT);
        canvas.text(
            row,
            title,
            TextStyle::NavHeader,
            Color::from(palette.text),
            TextLayout::CENTER,
        );
        self.separator(canvas, rect, row.max_y());
        row.max_y()
    }

    fn separator(&self, canvas: &mut dyn Canvas, rect: Rect, y: f32) {
        canvas.fill_rect(
            Rect::new(rect.x, y, rect.width, part::STROKE),
            Color::from(self.theme.palette.card_stroke),
        );
    }

    /// 板の上の字の色
    fn plate_ink(&self, hit: bool) -> Color {
        match (self.staged(), hit) {
            (true, false) => light(),
            (true, true) => Color::token(tokens::onboarding_sky::INK, 1.0),
            (false, true) => Color::from(parts::HIGHLIGHT_TEXT),
            (false, false) => Color::from(parts::KEYCAP_TEXT),
        }
    }

    /// 白い板(絵の中のキー・札)と真ん中の文字
    fn plate(&self, canvas: &mut dyn Canvas, rect: Rect, label: &str, hit: bool, style: TextStyle) {
        if self.staged() {
            // 光の面の上では，透ける白いキーにし，押したキーを白く光らせる
            let ink = self.plate_ink(hit);
            let strength = if hit { 1.0 } else { shade::STAGE_KEY };
            canvas.fill_round(rect, part::ROW_RADIUS, light().with_alpha(strength));
            canvas.text(rect, label, style, ink, TextLayout::CENTER);
            return;
        }
        let depth = if hit { 0.0 } else { space::FINE };
        let radius = part::ROW_RADIUS;
        canvas.fill_round(
            Rect::new(rect.x, rect.y + depth, rect.width, rect.height),
            radius,
            Color::from(parts::SHADOW).with_alpha(shade::KEYCAP_SHADOW),
        );
        let (fill, text) = if hit {
            (parts::HIGHLIGHT, parts::HIGHLIGHT_TEXT)
        } else {
            (parts::KEYCAP, parts::KEYCAP_TEXT)
        };
        canvas.fill_round(rect, radius, Color::from(fill));
        if self.theme.high_contrast {
            canvas.stroke_round(rect, radius, part::STROKE, Color::from(parts::KEYCAP_TEXT));
        }
        canvas.text(rect, label, style, Color::from(text), TextLayout::CENTER);
    }

    // MARK: - 設定の画面の絵

    /// 名前と値の行．値が (on) ならスイッチ，[…] ならボタン．hot の行を強調する
    fn paint_form(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect, alone: bool) {
        let palette = &self.theme.palette;
        let mut rows = rows(source);
        for cell in rows.iter_mut().flatten() {
            *cell = self.guide.plain(cell);
        }
        let height =
            size::CONTROL_HEIGHT + rows.len() as f32 * board::SCREEN_ROW_HEIGHT + space::WINDOW;
        let rect = centered(area, board::SCREEN_WIDTH, height, alone);
        self.screen(canvas, rect);
        let mut y = self.screen_title(canvas, rect, &text(source, "title")) + space::INSET;
        let hot = source.get("hot").and_then(Value::as_u64);
        for (index, row) in rows.iter().enumerate() {
            let hot = hot == Some(index as u64);
            let label = row.first().map_or("", String::as_str);
            let value = row.get(1).map_or("", String::as_str);
            canvas.text(
                Rect::new(
                    rect.x + board::CARD_PADDING,
                    y,
                    board::SCREEN_LABEL_WIDTH,
                    board::SCREEN_ROW_HEIGHT,
                ),
                label,
                TextStyle::Caption,
                Color::from(palette.text_secondary),
                TextLayout::LINE,
            );
            let x = rect.x + board::CARD_PADDING + board::SCREEN_LABEL_WIDTH;
            let control = Rect::new(
                x,
                y + (board::SCREEN_ROW_HEIGHT - size::CONTROL_HEIGHT) / 2.0,
                rect.max_x() - board::CARD_PADDING - x,
                size::CONTROL_HEIGHT,
            );
            let shown = match value.strip_prefix('[').and_then(|v| v.strip_suffix(']')) {
                _ if value == "(on)" => {
                    let switch = Rect::new(x, control.y, size::SWITCH_WIDTH, control.height);
                    paint::toggle(
                        canvas,
                        &self.theme,
                        switch,
                        true,
                        1.0,
                        "",
                        "",
                        State::enabled(),
                    );
                    switch
                }
                Some(button) => {
                    let width =
                        canvas.width(button, TextStyle::Body).ceil() + size::BUTTON_PADDING_X * 2.0;
                    let rect = Rect::new(x, control.y, width, control.height);
                    paint::button(
                        canvas,
                        &self.theme,
                        rect,
                        button,
                        paint::ButtonKind::Standard,
                        State::enabled(),
                    );
                    rect
                }
                None => {
                    paint::field_frame(canvas, &self.theme, control, hot, State::enabled());
                    canvas.text(
                        Rect::new(
                            control.x + size::FIELD_PADDING_X,
                            control.y,
                            control.width - size::FIELD_PADDING_X * 2.0,
                            control.height,
                        ),
                        value,
                        TextStyle::Body,
                        Color::from(palette.text),
                        TextLayout::LINE,
                    );
                    control
                }
            };
            if hot {
                canvas.stroke_round(
                    shown,
                    size::CONTROL_RADIUS,
                    size::FOCUS_STROKE,
                    Color::from(palette.accent),
                );
            }
            y += board::SCREEN_ROW_HEIGHT;
        }
    }

    /// 設定の画面の縮図．左の一覧と，place のページの項目を，設定の画面と同じ名前・アイコン・部品で並べる
    fn paint_settings(&self, canvas: &mut dyn Canvas, place: &str, area: Rect) {
        let palette = &self.theme.palette;
        let secondary = Color::from(palette.text_secondary);
        let Some(shown) = SettingsPage::ALL
            .into_iter()
            .find(|page| format!("{page:?}").eq_ignore_ascii_case(place))
        else {
            return;
        };
        let rect = Rect::new(
            area.x,
            area.y,
            area.width,
            board::ILLUSTRATION_HEIGHT + board::ROW_HEIGHT * 2.0,
        );
        self.screen(canvas, rect);
        canvas.push_clip(rect);
        let line = size::NOTE_LINE_HEIGHT + space::GROUP;
        let list = Rect::new(rect.x, rect.y, SIDEBAR_WIDTH, rect.height);
        let mut y = list.y + space::GROUP;
        for page in SettingsPage::ALL {
            let row = Rect::new(
                list.x + space::GROUP,
                y,
                list.width - space::GROUP * 2.0,
                line,
            );
            if page == shown {
                canvas.fill_round(row, part::ROW_RADIUS, Color::from(palette.nav_selected));
            }
            let icon = Rect::new(row.x + space::INSET, row.y, size::CHEVRON_SIZE, row.height);
            canvas.text(
                icon,
                &page.glyph().to_string(),
                TextStyle::IconSmall,
                secondary,
                TextLayout::CENTER,
            );
            let x = icon.max_x() + space::INLINE;
            canvas.text(
                Rect::new(x, row.y, row.max_x() - x, row.height),
                page.title(),
                TextStyle::Caption,
                Color::from(palette.text),
                TextLayout::LINE,
            );
            y += line;
        }
        canvas.fill_rect(
            Rect::new(list.max_x(), rect.y, part::STROKE, rect.height),
            Color::from(palette.card_stroke),
        );
        let left = list.max_x() + board::CARD_PADDING;
        let width = rect.max_x() - board::CARD_PADDING - left;
        let mut y = rect.y + board::CARD_PADDING;
        canvas.text(
            Rect::new(left, y, width, size::BODY_LINE_HEIGHT),
            shown.title(),
            TextStyle::Section,
            Color::from(palette.text),
            TextLayout::LINE,
        );
        y += size::BODY_LINE_HEIGHT + space::GROUP;
        for section in crate::pages::sections(shown).unwrap_or_default() {
            if let Some(title) = section.title {
                canvas.text(
                    Rect::new(left, y, width, line),
                    title,
                    TextStyle::NavHeader,
                    secondary,
                    TextLayout::LINE,
                );
                y += line;
            }
            for row in &section.rows {
                if row.details.is_some() || row.path.is_empty() {
                    continue;
                }
                let bounds = Rect::new(left, y, width, size::CONTROL_HEIGHT);
                canvas.text(
                    bounds,
                    row.short.unwrap_or(row.title),
                    TextStyle::Caption,
                    Color::from(palette.text),
                    TextLayout::LINE,
                );
                let value = self.value(row.path);
                match row.control {
                    Control::Toggle => {
                        let on = value.as_ref().and_then(Value::as_bool) == Some(true);
                        let switch = Rect::new(
                            bounds.max_x() - size::SWITCH_WIDTH,
                            y,
                            size::SWITCH_WIDTH,
                            bounds.height,
                        );
                        let knob = f32::from(u8::from(on));
                        let state = State::enabled();
                        paint::toggle(canvas, &self.theme, switch, on, knob, "", "", state);
                    }
                    Control::Choice(options) => {
                        let current = value.as_ref().map(player::key_text);
                        let label = options
                            .iter()
                            .find(|(value, _)| Some(*value) == current.as_deref())
                            .map_or("", |(_, label)| label);
                        canvas.text(
                            bounds,
                            label,
                            TextStyle::Caption,
                            secondary,
                            TextLayout::TRAILING,
                        );
                    }
                    _ => {}
                }
                y += bounds.height;
            }
            y += space::GROUP;
        }
        canvas.pop_clip();
    }

    /// 単語と変換マクロの登録の欄(設定の画面と同じ部品)．hot は押している所: key・value・braces(「{ }」)・shortcut・add(「追加」)か，チップの書き方
    fn paint_rule(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        let palette = &self.theme.palette;
        let hot = text(source, "hot");
        let is_macro = source.get("macro").and_then(Value::as_bool) == Some(true);
        let inner = area.width - board::CARD_PADDING * 2.0;
        let items: Vec<Item> = texts(source.get("chips"))
            .iter()
            .filter_map(|code| item(code).copied())
            .collect();
        let values: Vec<String> = items
            .iter()
            .map(|item| self.template_value(item, source))
            .collect();
        let chips = place_chips(&items, &values, inner, &TemplateMeasure(&self.graphics));
        let result = text(source, "result");
        let result_height = if result.is_empty() {
            0.0
        } else {
            board::CARD_GAP + size::NOTE_LINE_HEIGHT + part::TAG_PADDING_Y * 2.0
        };
        let chips_height = if items.is_empty() {
            0.0
        } else {
            board::CARD_GAP + chips.height
        };
        let second_row = if is_macro {
            size::CONTROL_HEIGHT + space::GROUP
        } else {
            0.0
        };
        let rect = Rect::new(
            area.x,
            area.y,
            area.width,
            board::CARD_PADDING * 2.0
                + size::CONTROL_HEIGHT
                + second_row
                + chips_height
                + result_height,
        );
        self.screen(canvas, rect);
        let left = rect.x + board::CARD_PADDING;
        let row = |x: f32, width: f32| {
            Rect::new(x, rect.y + board::CARD_PADDING, width, size::CONTROL_HEIGHT)
        };
        // 右から，追加・「{ }」(マクロはショートカットの欄も)を置き，残りを欄にする
        let gap = space::GROUP;
        let add_width = (canvas.width(settings_text::ADD, TextStyle::Body)
            + size::BUTTON_PADDING_X * 2.0)
            .ceil();
        let mut add = row(left + inner - add_width, add_width);
        add.y += second_row;
        // マクロの書式は長いので，ショートカットと「追加」を次の行に置く
        let mut right = left + inner;
        if is_macro {
            let field = Rect::new(left, add.y, add.x - gap - left, add.height);
            let shortcut = self.guide.plain(&text(source, "shortcut"));
            self.rule_field(canvas, field, &shortcut, hot == "shortcut");
            if shortcut.is_empty() {
                self.rule_text(canvas, field, extras::MACRO_SHORTCUT, true);
            }
        } else {
            right = add.x - gap;
        }
        let braces = row(right - size::CONTROL_HEIGHT, size::CONTROL_HEIGHT);
        right = braces.x - gap;
        let mut x = left;
        if !is_macro {
            let field = row(x, board::SCREEN_LABEL_WIDTH);
            self.rule_field(canvas, field, &text(source, "key"), hot == "key");
            x = field.max_x() + gap;
        }
        self.rule_field(
            canvas,
            row(x, right - x),
            &text(source, "value"),
            hot == "value",
        );
        for (rect, label, kind, name) in [
            (braces, "{ }", paint::ButtonKind::Standard, "braces"),
            (add, settings_text::ADD, paint::ButtonKind::Standard, "add"),
        ] {
            paint::button(canvas, &self.theme, rect, label, kind, State::enabled());
            if hot == name || (name == "braces" && !items.is_empty()) {
                canvas.stroke_round(
                    rect,
                    size::CONTROL_RADIUS,
                    if hot == name {
                        size::FOCUS_STROKE
                    } else {
                        part::STROKE
                    },
                    Color::from(palette.accent),
                );
            }
        }
        let top = add.max_y() + board::CARD_GAP;
        let place = |rect: Rect| Rect::new(left + rect.x, top + rect.y, rect.width, rect.height);
        for chip in &chips.chips {
            let item = &items[chip.item];
            let pressed = hot == item.code;
            canvas.fill_round(
                place(chip.tag),
                part::TAG_RADIUS,
                if pressed {
                    Color::from(palette.accent)
                } else {
                    Color::from(palette.text).with_alpha(shade::CARD_IDLE)
                },
            );
            canvas.text(
                place(chip.code),
                item.code,
                TextStyle::Mono,
                Color::from(if pressed {
                    palette.accent_text
                } else {
                    palette.text
                }),
                TextLayout::WRAP,
            );
            canvas.text(
                place(chip.value),
                &values[chip.item],
                TextStyle::Caption,
                Color::from(palette.text_secondary),
                TextLayout::WRAP,
            );
        }
        if !result.is_empty() {
            let width =
                canvas.width(&result, TextStyle::Caption).ceil() + part::FIELD_PADDING_X * 2.0;
            let tag = Rect::new(
                left,
                rect.max_y() - board::CARD_PADDING - result_height + board::CARD_GAP,
                width.min(inner),
                result_height - board::CARD_GAP,
            );
            canvas.fill_round(
                tag,
                part::TAG_RADIUS,
                Color::from(palette.text).with_alpha(shade::CARD_IDLE),
            );
            canvas.text(
                tag,
                &result,
                TextStyle::Caption,
                Color::from(palette.text),
                TextLayout::CENTER,
            );
        }
    }

    /// チップに添える値．単語と読みの書式は見本の語に，ほかはエンジンから読んだ今の値にする
    fn template_value(&self, item: &Item, source: &Value) -> String {
        if !item.code.starts_with("{text") && !item.code.starts_with("{reading") {
            return self
                .values
                .templates
                .get(item.code)
                .cloned()
                .unwrap_or_else(|| item.example.to_string());
        }
        // 見本の語(東京)の例は，設定の画面のチップと同じ
        debug_assert_eq!(text(source, "text"), "東京");
        item.example.to_string()
    }

    fn rule_field(&self, canvas: &mut dyn Canvas, rect: Rect, value: &str, hot: bool) {
        paint::field_frame(canvas, &self.theme, rect, hot, State::enabled());
        self.rule_text(canvas, rect, value, false);
        if hot {
            canvas.stroke_round(
                rect,
                size::CONTROL_RADIUS,
                size::FOCUS_STROKE,
                Color::from(self.theme.palette.accent),
            );
        }
    }

    fn rule_text(&self, canvas: &mut dyn Canvas, rect: Rect, value: &str, dim: bool) {
        let palette = &self.theme.palette;
        let inner = Rect::new(
            rect.x + size::FIELD_PADDING_X,
            rect.y,
            rect.width - size::FIELD_PADDING_X * 2.0,
            rect.height,
        );
        // 長い文字は，欄に収まる小さい字で出す
        let style = if canvas.width(value, TextStyle::Body) > inner.width {
            TextStyle::Caption
        } else {
            TextStyle::Body
        };
        canvas.text(
            inner,
            value,
            style,
            Color::from(if dim {
                palette.text_secondary
            } else {
                palette.text
            }),
            TextLayout::LINE,
        );
    }

    /// 表の行．列の幅はそろえる
    fn table_rows(
        &self,
        canvas: &mut dyn Canvas,
        rect: Rect,
        mut y: f32,
        rows: &[Vec<String>],
        selected: Option<usize>,
        style: TextStyle,
    ) -> f32 {
        let palette = &self.theme.palette;
        let columns = rows.iter().map(Vec::len).max().unwrap_or(1).max(1);
        let inner = rect.width - board::CARD_PADDING * 2.0;
        let width = inner / columns as f32;
        for (index, row) in rows.iter().enumerate() {
            let is_selected = selected == Some(index);
            if is_selected {
                canvas.fill_rect(
                    Rect::new(rect.x, y, rect.width, board::SCREEN_ROW_HEIGHT),
                    Color::from(palette.accent),
                );
            }
            let color = Color::from(if is_selected {
                palette.accent_text
            } else {
                palette.text
            });
            for (column, cell) in row.iter().enumerate() {
                canvas.text(
                    Rect::new(
                        rect.x + board::CARD_PADDING + column as f32 * width,
                        y,
                        width,
                        board::SCREEN_ROW_HEIGHT,
                    ),
                    cell,
                    style,
                    color,
                    TextLayout::LINE,
                );
            }
            y += board::SCREEN_ROW_HEIGHT;
            if index + 1 < rows.len() {
                self.separator(canvas, rect, y);
            }
        }
        y
    }

    fn paint_table(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect, alone: bool) {
        let palette = &self.theme.palette;
        // 表の中のキーは，文と同じ書き方({Ctrl+N})で書いてある
        let mut rows = rows(source);
        for cell in rows.iter_mut().flatten() {
            *cell = self.guide.plain(cell);
        }
        let foot = text(source, "foot");
        let foot_height = if foot.is_empty() {
            0.0
        } else {
            size::CONTROL_HEIGHT + space::WINDOW * 2.0
        };
        let height =
            size::CONTROL_HEIGHT + rows.len() as f32 * board::SCREEN_ROW_HEIGHT + foot_height;
        let rect = centered(area, board::SCREEN_TABLE_WIDTH, height, alone);
        self.screen(canvas, rect);
        let head = texts(source.get("head"));
        let width = (rect.width - board::CARD_PADDING * 2.0) / head.len().max(1) as f32;
        for (column, title) in head.iter().enumerate() {
            canvas.text(
                Rect::new(
                    rect.x + board::CARD_PADDING + column as f32 * width,
                    rect.y,
                    width,
                    size::CONTROL_HEIGHT,
                ),
                title,
                TextStyle::NavHeader,
                Color::from(palette.text_secondary),
                TextLayout::LINE,
            );
        }
        let top = rect.y + size::CONTROL_HEIGHT;
        self.separator(canvas, rect, top);
        let selected = source
            .get("sel")
            .and_then(Value::as_u64)
            .map(|index| index as usize);
        let y = self.table_rows(canvas, rect, top, &rows, selected, TextStyle::Body);
        if !foot.is_empty() {
            let width = canvas.width(&foot, TextStyle::Body).ceil() + size::BUTTON_PADDING_X * 2.0;
            paint::button(
                canvas,
                &self.theme,
                Rect::new(
                    rect.max_x() - board::CARD_PADDING - width,
                    y + space::WINDOW,
                    width,
                    size::CONTROL_HEIGHT,
                ),
                &foot,
                paint::ButtonKind::Accent,
                State::enabled(),
            );
        }
    }

    /// 文字だけのファイル．add は，足した行
    fn paint_file(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        let mut rows = rows(source);
        let added = texts(source.get("add"));
        let selected = (!added.is_empty()).then_some(rows.len());
        // 行を足しても枠の場所が変わらないように，足す行の分も空けておく
        let lines = rows.len() + 1;
        if !added.is_empty() {
            rows.push(added);
        }
        let height = size::CONTROL_HEIGHT + lines as f32 * board::SCREEN_ROW_HEIGHT + space::INSET;
        let rect = centered(area, board::SCREEN_WIDTH, height, true);
        self.screen(canvas, rect);
        let y = self.screen_title(canvas, rect, &text(source, "name"));
        self.table_rows(canvas, rect, y, &rows, selected, TextStyle::Code);
    }

    // MARK: - キーボードの絵

    fn paint_keyboard(
        &self,
        canvas: &mut dyn Canvas,
        source: &Value,
        frame: &Frame,
        area: Rect,
        alone: bool,
    ) {
        let on = |name: &str| source.get(name).and_then(Value::as_bool) == Some(true);
        let letters = texts(source.get("letters"));
        let rows: Vec<String> = if on("kana") {
            KANA_ROWS.iter().map(|row| (*row).to_string()).collect()
        } else if on("nicola") {
            NICOLA_ROWS.iter().map(|row| (*row).to_string()).collect()
        } else if letters.is_empty() {
            QWERTY_ROWS.iter().map(|row| (*row).to_string()).collect()
        } else {
            letters
        };
        let gap = board::CELL_GAP;
        let longest = rows
            .iter()
            .map(|row| row.chars().count())
            .max()
            .unwrap_or(1);
        // 段ごとに少しずつ右へずらす．かなの 12 列は，舞台に収まる大きさにする
        let shift = space::GROUP;
        let shifts = shift * (rows.len() - 1) as f32;
        let cell = ((area.width - shifts - gap * (longest - 1) as f32) / longest as f32)
            .min(board::CELL_SIZE);
        let width = cell * longest as f32 + gap * (longest - 1) as f32 + shifts;
        let height = (cell + gap) * (rows.len() + usize::from(on("nicola"))) as f32;
        let rect = centered(area, width, height, alone);
        let hit = frame.hit.as_deref().unwrap_or_default();
        // 濁る字は，同じキーのもとの字と，反対側の親指キーを同時に押す(NICOLA の「じ」は「し」と右の親指)
        let voiced = on("nicola") && hit == "じ";
        let hit = if voiced { "し" } else { hit };
        for (index, row) in rows.iter().enumerate() {
            let y = rect.y + index as f32 * (cell + gap);
            for (column, letter) in row.chars().enumerate() {
                let x = rect.x + index as f32 * shift + column as f32 * (cell + gap);
                let label: String = letter.to_uppercase().collect();
                self.plate(
                    canvas,
                    Rect::new(x, y, cell, cell),
                    &label,
                    !hit.is_empty() && label == hit,
                    TextStyle::Body,
                );
            }
        }
        if on("nicola") {
            let y = rect.y + rows.len() as f32 * (cell + gap);
            let width = board::SCREEN_LABEL_WIDTH;
            let left = rect.x + (rect.width - width * 2.0 - gap) / 2.0;
            for (index, name) in ["leftThumb", "rightThumb"].into_iter().enumerate() {
                self.plate(
                    canvas,
                    Rect::new(left + index as f32 * (width + gap), y, width, cell),
                    self.label(name),
                    voiced && index == 1,
                    TextStyle::Caption,
                );
            }
        }
    }

    /// 入力モードを切り替えるキー(キーボードの左上と下の段)
    fn paint_switch_keys(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        let switch = self.switch();
        let single = switch == values::SWITCH_SINGLE;
        // Ctrl と Space の 2 つを押す
        let chord = switch == values::SWITCH_CTRL_SPACE;
        let hit = text(source, "hit");
        let gap = board::CELL_GAP;
        let cell = board::CELL_SIZE;
        let wide = cell * 2.0 + gap;
        let row = |first: f32, letters: &str| -> Vec<(String, f32, bool)> {
            std::iter::once((String::new(), first, false))
                .chain(
                    letters
                        .chars()
                        .map(|letter| (letter.to_string(), cell, false)),
                )
                .collect()
        };
        let mut top = row(wide, "1234567");
        // 半角/全角キーは，日本語のキーの無いキーボードには描かない
        if single || switch == values::SWITCH_SEPARATE {
            top[0].0 = self.guide.key_label("HZ", &switch).to_string();
        }
        top[0].2 = single && !hit.is_empty();
        let mut tab = row(wide, "QWERTYU");
        tab[0].0 = "Tab".into();
        let bottom = if chord {
            vec![
                ("Ctrl".to_string(), wide, !hit.is_empty()),
                ("Space".to_string(), wide * 2.0 + gap, !hit.is_empty()),
                (String::new(), wide, false),
            ]
        } else {
            vec![
                (
                    self.guide.key_label("toEn", &switch).to_string(),
                    wide,
                    !single && hit == "toEn",
                ),
                (String::new(), wide * 2.0 + gap, false),
                (
                    self.guide.key_label("toJa", &switch).to_string(),
                    wide,
                    !single && hit == "toJa",
                ),
            ]
        };
        let rows = [top, tab, bottom];
        let width = |row: &[(String, f32, bool)]| -> f32 {
            row.iter().map(|(_, width, _)| width).sum::<f32>()
                + gap * row.len().saturating_sub(1) as f32
        };
        let widest = rows.iter().map(|row| width(row)).fold(0.0, f32::max);
        let rect = centered(area, widest, (cell + gap) * rows.len() as f32, false);
        for (index, row) in rows.iter().enumerate() {
            let y = rect.y + index as f32 * (cell + gap);
            // 下の段は真ん中にそろえる
            let mut x = if index == rows.len() - 1 {
                rect.x + (widest - width(row)) / 2.0
            } else {
                rect.x
            };
            for (label, width, hit) in row {
                self.plate(
                    canvas,
                    Rect::new(x, y, *width, cell),
                    label,
                    *hit,
                    TextStyle::Caption,
                );
                x += width + gap;
            }
        }
    }

    /// 1 つの文字キーと，左右の親指キー．hit は S(文字キー)・L・R
    fn paint_thumb(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        let hits = texts(source.get("hit"));
        let is_hit = |name: &str| hits.iter().any(|hit| hit == name);
        let gap = board::CARD_GAP * 2.0;
        let key = board::ROW_HEIGHT + board::CELL_SIZE;
        let width = board::SLIDER_WIDTH;
        let rect = centered(
            area,
            width * 2.0 + gap,
            key + gap + board::ROW_HEIGHT,
            false,
        );
        let face = Rect::new(rect.x + (rect.width - key) / 2.0, rect.y, key, key);
        self.plate(canvas, face, "", is_hit("S"), TextStyle::Section);
        // 上は文字キーだけ，左下は同じ側，右下は反対側の親指キーと同時に押したときの字
        let half = key / 2.0;
        let legends = [
            ("し", Rect::new(face.x, face.y, key, half), hits.len() == 1),
            (
                "あ",
                Rect::new(face.x, face.y + half, half, half),
                is_hit("L"),
            ),
            (
                "じ",
                Rect::new(face.x + half, face.y + half, half, half),
                is_hit("R"),
            ),
        ];
        let ink = self.plate_ink(is_hit("S"));
        for (legend, rect, on) in legends {
            let alpha = if on { 1.0 } else { shade::KEYCAP_OLD };
            canvas.text(
                rect,
                legend,
                TextStyle::Section,
                ink.with_alpha(alpha),
                TextLayout::CENTER,
            );
        }
        let y = face.max_y() + gap;
        let keys = self
            .shown("thumbShiftKeys")
            .and_then(|value| value.as_str().map(String::from))
            .unwrap_or_default();
        let option = self
            .guide
            .settings
            .get("thumbShiftKeys")
            .and_then(|setting| setting.options.iter().find(|option| option.value == keys))
            .map_or("", |option| option.label.text());
        let names: Vec<&str> = option.split(" / ").collect();
        for (index, (name, side)) in [("leftThumb", "L"), ("rightThumb", "R")]
            .into_iter()
            .enumerate()
        {
            let rect = Rect::new(
                rect.x + index as f32 * (width + gap),
                y,
                width,
                board::ROW_HEIGHT,
            );
            self.plate(canvas, rect, "", is_hit(side), TextStyle::Caption);
            let color = self.plate_ink(is_hit(side));
            let half = (rect.height - space::INSET * 2.0) / 2.0;
            for (line, text) in [names.get(index).copied().unwrap_or(""), self.label(name)]
                .into_iter()
                .enumerate()
            {
                canvas.text(
                    Rect::new(
                        rect.x,
                        rect.y + space::INSET + line as f32 * half,
                        rect.width,
                        half,
                    ),
                    text,
                    TextStyle::Caption,
                    color,
                    TextLayout::CENTER,
                );
            }
        }
    }

    // MARK: - 1 ページだけの絵

    /// 分野の札．hot の札だけオフにする
    fn paint_chips(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        let items = texts(source.get("items"));
        let off = source.get("hot").and_then(Value::as_i64).unwrap_or(-1);
        let gap = space::GROUP;
        let check = size::CHEVRON_SIZE;
        // 先に置き場所を決め，全体を上下の真ん中に寄せる
        let (mut x, mut y) = (0.0, 0.0);
        let mut placed = Vec::new();
        for item in &items {
            let width = canvas.width(item, TextStyle::Caption).ceil()
                + board::CARD_PADDING * 2.0
                + check
                + space::INLINE;
            if x > 0.0 && x + width > area.width {
                x = 0.0;
                y += board::CHIP_HEIGHT + gap;
            }
            placed.push(Rect::new(x, y, width, board::CHIP_HEIGHT));
            x += width + gap;
        }
        let rect = centered(area, area.width, y + board::CHIP_HEIGHT, true);
        for (index, (item, chip)) in items.iter().zip(placed).enumerate() {
            let on = index as i64 != off;
            let chip = Rect::new(rect.x + chip.x, rect.y + chip.y, chip.width, chip.height);
            let (fill, color) = if on {
                (Color::from(parts::KEYCAP), Color::from(parts::KEYCAP_TEXT))
            } else {
                (
                    Color::from(parts::KEYCAP).with_alpha(shade::STAGE_BUTTON),
                    Color::from(self.theme.palette.text),
                )
            };
            canvas.fill_round(chip, chip.height / 2.0, fill);
            if self.theme.high_contrast {
                canvas.stroke_round(chip, chip.height / 2.0, part::STROKE, color);
            }
            if on {
                canvas.text(
                    Rect::new(chip.x + board::CARD_PADDING, chip.y, check, chip.height),
                    self.theme.glyphs.check,
                    TextStyle::IconSmall,
                    color,
                    TextLayout::CENTER,
                );
            }
            let left = chip.x + board::CARD_PADDING + check + space::INLINE;
            canvas.text(
                Rect::new(left, chip.y, chip.max_x() - left, chip.height),
                item,
                TextStyle::Caption,
                color,
                TextLayout::LINE,
            );
        }
    }

    /// OS の通知．on が false なら，まだ出ていない
    fn paint_toast(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        if source.get("on").and_then(Value::as_bool) != Some(true) {
            return;
        }
        let palette = &self.theme.palette;
        let width = board::SCREEN_WIDTH;
        let height = board::ROW_HEIGHT + board::CARD_PADDING * 2.0;
        let rect = Rect::new(area.max_x() - width, area.y, width, height);
        self.screen(canvas, rect);
        let icon = Rect::new(
            rect.x + board::CARD_PADDING,
            rect.y + board::CARD_PADDING,
            board::ROW_HEIGHT,
            board::ROW_HEIGHT,
        );
        canvas.fill_round(
            icon,
            board::KEYCAP_RADIUS,
            Color::from(tokens::onboarding_stage::indigo::GROUND),
        );
        canvas.text(
            icon,
            candidate_ui::strings::mode(ipc::InputMode::Japanese),
            TextStyle::Demo,
            Color::from(tokens::onboarding_stage::indigo::TEXT),
            TextLayout::CENTER,
        );
        let x = icon.max_x() + board::CARD_PADDING;
        let half = icon.height / 2.0;
        for (index, (name, style, color)) in [
            ("title", TextStyle::Section, palette.text),
            ("text", TextStyle::Body, palette.text_secondary),
        ]
        .into_iter()
        .enumerate()
        {
            canvas.text(
                Rect::new(
                    x,
                    icon.y + index as f32 * half,
                    rect.max_x() - board::CARD_PADDING - x,
                    half,
                ),
                &text(source, name),
                style,
                Color::from(color),
                TextLayout::LINE,
            );
        }
    }

    /// 手書きの欄．「田」を 1 画ずつ書き，書き終えたら候補を出す
    fn paint_handwriting(
        &self,
        canvas: &mut dyn Canvas,
        source: &Value,
        frame: &Frame,
        area: Rect,
    ) {
        let theme = self.candidate_theme(frame);
        let color = stage::ui_color(theme.text);
        let line = stage::ui_color(theme.line);
        let drawn = count(source, "n");
        let pad = board::CARD_PADDING;
        let side = (area.height - pad * 2.0 - board::CHIP_HEIGHT - space::GROUP)
            .min(board::ILLUSTRATION_HEIGHT);
        let rect = centered(
            area,
            side + pad * 2.0,
            side + pad * 2.0 + board::CHIP_HEIGHT + space::GROUP,
            true,
        );
        canvas.fill_round(
            rect,
            theme.corner_radius,
            stage::ui_color(theme.surface).with_alpha(1.0),
        );
        canvas.stroke_round(
            rect,
            theme.corner_radius,
            part::STROKE,
            stage::ui_color(theme.frame),
        );
        let field = Rect::new(rect.x + pad, rect.y + pad, side, side);
        canvas.stroke_round(field, part::ROW_RADIUS, part::STROKE, line);
        // 書いている 1 画は，コマの時間に合わせて伸ばす
        let now = self.now();
        let ink = board::KEYCAP_DEPTH + space::FINE;
        let at = |ratio: f32| side * ratio;
        let mut stroke = |x: f32, y: f32, width: f32, height: f32, shown: f32| {
            let (width, height) = if width > height {
                (width * shown, height)
            } else {
                (width, height * shown)
            };
            canvas.fill_round(
                Rect::new(
                    field.x + x - ink / 2.0,
                    field.y + y - ink / 2.0,
                    width + ink,
                    height + ink,
                ),
                ink / 2.0,
                color,
            );
        };
        // 縦，横から縦(2 つの線で 1 画)，縦，横，横
        let strokes: [&[(f32, f32, f32, f32)]; 5] = [
            &[(0.25, 0.22, 0.0, 0.56)],
            &[(0.25, 0.22, 0.5, 0.0), (0.75, 0.22, 0.0, 0.56)],
            &[(0.5, 0.22, 0.0, 0.56)],
            &[(0.25, 0.5, 0.5, 0.0)],
            &[(0.25, 0.78, 0.5, 0.0)],
        ];
        for (index, lines) in strokes.iter().take(drawn).enumerate() {
            let shown = if index + 1 == drawn && self.animations {
                (((now - self.frame_started) / f64::from(pace::CONVERT)) as f32).clamp(0.0, 1.0)
            } else {
                1.0
            };
            for (position, (x, y, width, height)) in lines.iter().enumerate() {
                let part = (shown * lines.len() as f32 - position as f32).clamp(0.0, 1.0);
                if part > 0.0 {
                    stroke(at(*x), at(*y), at(*width), at(*height), part);
                }
            }
        }
        if drawn >= strokes.len() {
            let chip = Rect::new(
                field.x,
                field.max_y() + space::GROUP,
                board::ROW_HEIGHT,
                board::CHIP_HEIGHT,
            );
            canvas.fill_round(
                chip,
                part::ROW_RADIUS.min(theme.corner_radius),
                stage::ui_color(theme.selection),
            );
            canvas.text(
                chip,
                "田",
                TextStyle::Section,
                stage::ui_color(theme.selection_text),
                TextLayout::CENTER,
            );
        }
    }

    /// ゲームの画面．x は進んだ量，chat は打っている文字，sent は送った文字
    fn paint_game(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        let rect = centered(
            area,
            board::ILLUSTRATION_WIDTH,
            board::ILLUSTRATION_HEIGHT,
            true,
        );
        canvas.push_clip(rect);
        canvas.fill_rect(rect, Color::from(parts::SKY));
        let ground = rect.height * 0.62;
        canvas.fill_rect(
            Rect::new(rect.x, rect.y + ground, rect.width, rect.height - ground),
            Color::from(parts::GRASS),
        );
        let cell = board::CELL_SIZE;
        let trunk = Rect::new(
            rect.x + rect.width * 0.7,
            rect.y + ground - cell * 2.0,
            cell,
            cell * 2.0,
        );
        canvas.fill_rect(trunk, Color::from(parts::TRUNK));
        canvas.fill_rect(
            Rect::new(trunk.x - cell, trunk.y - cell, cell * 3.0, cell * 1.5),
            Color::from(parts::LEAF),
        );
        let walked = count(source, "x") as f32;
        canvas.fill_round(
            Rect::new(
                rect.x + cell * (1.5 + walked * 1.5),
                rect.y + ground - cell,
                cell,
                cell * 1.5,
            ),
            part::TAG_RADIUS,
            Color::from(parts::PLAYER),
        );
        let (chat, sent) = (text(source, "chat"), text(source, "sent"));
        let shown = if chat.is_empty() { &sent } else { &chat };
        if !shown.is_empty() {
            // 送った文字は，打つ欄の 1 つ上に出る
            let lines = if chat.is_empty() { 2.0 } else { 1.0 };
            let bar = Rect::new(
                rect.x + space::GROUP,
                rect.max_y() - (size::CONTROL_HEIGHT + space::INSET) * lines - space::INSET,
                rect.width - space::GROUP * 2.0,
                size::CONTROL_HEIGHT,
            );
            canvas.fill_round(
                bar,
                part::TAG_RADIUS,
                Color::from(parts::FOOTER).with_alpha(shade::SWATCH_TEXT),
            );
            canvas.text(
                Rect::new(
                    bar.x + board::CARD_PADDING,
                    bar.y,
                    bar.width - board::CARD_PADDING * 2.0,
                    bar.height,
                ),
                shown,
                TextStyle::Body,
                Color::from(parts::KEYCAP),
                TextLayout::LINE,
            );
        }
        canvas.pop_clip();
    }

    fn paint_calculator(&self, canvas: &mut dyn Canvas, area: Rect) {
        let palette = &self.theme.palette;
        let columns = 4;
        let gap = space::INLINE;
        let cell = board::ROW_HEIGHT;
        let keys: Vec<char> = CALCULATOR.chars().collect();
        let rows = keys.len().div_ceil(columns);
        let width = cell * columns as f32 + gap * (columns - 1) as f32 + board::CARD_PADDING * 2.0;
        let height = size::CONTROL_HEIGHT
            + board::ROW_HEIGHT
            + rows as f32 * (size::CONTROL_HEIGHT + gap)
            + space::GROUP;
        let rect = centered(area, width, height, true);
        self.screen(canvas, rect);
        let top = self.screen_title(canvas, rect, self.label("calculator"));
        canvas.text(
            Rect::new(
                rect.x + board::CARD_PADDING,
                top,
                width - board::CARD_PADDING * 2.0,
                board::ROW_HEIGHT,
            ),
            "0",
            TextStyle::Subtitle,
            Color::from(palette.text),
            TextLayout::TRAILING,
        );
        for (index, key) in keys.iter().enumerate() {
            let button = Rect::new(
                rect.x + board::CARD_PADDING + (index % columns) as f32 * (cell + gap),
                top + board::ROW_HEIGHT + (index / columns) as f32 * (size::CONTROL_HEIGHT + gap),
                cell,
                size::CONTROL_HEIGHT,
            );
            paint::button(
                canvas,
                &self.theme,
                button,
                &key.to_string(),
                paint::ButtonKind::Standard,
                State::enabled(),
            );
        }
    }

    /// パソコンの中だけで AI が動く様子．on は 0 読み，1 解析中，2 候補を選んだところ
    fn paint_ai(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        let step = count(source, "on");
        let color = Color::from(self.theme.palette.text);
        let (readings, words) = (texts(source.get("a")), texts(source.get("b")));
        let pad = board::CARD_PADDING * 2.0;
        let gap = space::GROUP;
        let widths: Vec<f32> = readings
            .iter()
            .map(|reading| canvas.width(reading, TextStyle::Body).ceil() + space::GROUP * 2.0)
            .collect();
        let inner = widths.iter().sum::<f32>() + gap * widths.len().saturating_sub(1) as f32;
        let row = size::CONTROL_HEIGHT;
        let outside = board::SCREEN_LABEL_WIDTH / 2.0;
        let device_width = inner + pad * 2.0;
        let rect = centered(area, device_width + outside * 2.0, row * 4.0 + pad, false);
        let device = Rect::new(rect.x, rect.y, device_width, rect.height);
        canvas.fill_round(
            device,
            board::CARD_RADIUS,
            color.with_alpha(shade::STAGE_BUTTON),
        );
        canvas.text(
            Rect::new(device.x, device.y, device.width, row),
            self.label("device"),
            TextStyle::Caption,
            color,
            TextLayout::CENTER,
        );
        let mut x = device.x + pad;
        for ((reading, word), width) in readings.iter().zip(&words).zip(&widths) {
            let top = Rect::new(x, device.y + row, *width, row);
            self.plate(canvas, top, reading, step > 0, TextStyle::Body);
            if step > 1 {
                canvas.fill_rect(
                    Rect::new(
                        x + width / 2.0,
                        top.max_y() + space::INSET,
                        space::FINE,
                        pad - space::INSET * 2.0,
                    ),
                    Color::from(parts::HIGHLIGHT),
                );
                let bottom = Rect::new(x, top.max_y() + pad, *width, row);
                self.plate(canvas, bottom, word, false, TextStyle::Section);
            }
            x += width + gap;
        }
        let middle = device.y + device.height / 2.0;
        self.paint_blocked(
            canvas,
            Rect::new(device.max_x(), middle, outside, 0.0),
            color,
        );
        canvas.text(
            Rect::new(device.max_x() + outside, middle - row / 2.0, outside, row),
            self.label("outside"),
            TextStyle::Caption,
            color,
            TextLayout::CENTER,
        );
    }

    /// 外へ送らないことを示す，点線と×の印．line は点線の左端と長さ
    fn paint_blocked(&self, canvas: &mut dyn Canvas, line: Rect, color: Color) {
        self.dashes(canvas, line, color);
        let side = board::STILL_SIZE;
        let mark = Rect::new(
            line.x + (line.width - side) / 2.0,
            line.y - side / 2.0,
            side,
            side,
        );
        canvas.fill_round(mark, side / 2.0, Color::from(parts::STOP));
        canvas.text(
            mark,
            self.theme.glyphs.close,
            TextStyle::IconSmall,
            Color::from(parts::KEYCAP),
            TextLayout::CENTER,
        );
    }

    fn dashes(&self, canvas: &mut dyn Canvas, line: Rect, color: Color) {
        let dash = space::GROUP;
        let mut x = line.x + space::INSET;
        while x + dash <= line.max_x() {
            canvas.fill_rect(
                Rect::new(x, line.y - space::FINE / 2.0, dash, space::FINE),
                color,
            );
            x += dash + space::INLINE;
        }
    }

    /// パソコンの絵と，画面の中の行
    fn paint_computer(&self, canvas: &mut dyn Canvas, rect: Rect, lines: &[&str]) {
        let bezel = space::GROUP;
        canvas.fill_round(rect, part::ROW_RADIUS, Color::from(parts::KEYCAP));
        let screen = Rect::new(
            rect.x + bezel,
            rect.y + bezel,
            rect.width - bezel * 2.0,
            rect.height - bezel * 2.0,
        );
        canvas.fill_round(screen, part::TAG_RADIUS, Color::from(parts::PANEL));
        canvas.fill_round(
            Rect::new(
                rect.x - space::GROUP,
                rect.max_y() + space::FINE,
                rect.width + space::GROUP * 2.0,
                space::GROUP,
            ),
            space::GROUP / 2.0,
            Color::from(parts::KEYCAP),
        );
        let line = size::NOTE_LINE_HEIGHT;
        let top = screen.y + (screen.height - line * lines.len() as f32) / 2.0;
        for (index, text) in lines.iter().enumerate() {
            canvas.text(
                Rect::new(screen.x, top + index as f32 * line, screen.width, line),
                text,
                TextStyle::Caption,
                Color::from(parts::KEYCAP_TEXT),
                TextLayout::CENTER,
            );
        }
    }

    fn paint_privacy(&self, canvas: &mut dyn Canvas, area: Rect) {
        let color = Color::from(self.theme.palette.text);
        let height = board::SCREEN_LABEL_WIDTH;
        let rect = centered(area, board::ILLUSTRATION_WIDTH, height, false);
        let computer = Rect::new(
            rect.x + space::GROUP,
            rect.y,
            rect.width / 3.0 + space::GROUP,
            height - space::GROUP * 2.0,
        );
        self.paint_computer(
            canvas,
            computer,
            &[self.label("typed"), self.label("learned")],
        );
        let middle = rect.y + height / 2.0;
        let gap = space::GROUP * 2.0;
        let cloud = Rect::new(
            rect.max_x() - board::SCREEN_LABEL_WIDTH,
            middle - board::ROW_HEIGHT / 2.0,
            board::SCREEN_LABEL_WIDTH,
            board::ROW_HEIGHT,
        );
        self.paint_blocked(
            canvas,
            Rect::new(
                computer.max_x() + gap,
                middle,
                cloud.x - computer.max_x() - gap * 2.0,
                0.0,
            ),
            color,
        );
        canvas.fill_round(
            cloud,
            cloud.height / 2.0,
            color.with_alpha(shade::STAGE_BUTTON),
        );
        canvas.text(
            cloud,
            self.label("outside"),
            TextStyle::Body,
            color,
            TextLayout::CENTER,
        );
    }

    /// 2 台のパソコンと共有フォルダ．on が 1 なら，2 台目にも同じ設定がある
    fn paint_sync(&self, canvas: &mut dyn Canvas, source: &Value, area: Rect) {
        let color = Color::from(self.theme.palette.text);
        let items = texts(source.get("a"));
        let items: Vec<&str> = items.iter().map(String::as_str).collect();
        let synced = count(source, "on") > 0;
        let rect = centered(
            area,
            board::ILLUSTRATION_WIDTH,
            board::SCREEN_LABEL_WIDTH,
            true,
        );
        let width = board::SLIDER_WIDTH;
        let inset = space::GROUP;
        let height = rect.height - space::GROUP * 2.0;
        let left = Rect::new(rect.x + inset, rect.y, width, height);
        let right = Rect::new(rect.max_x() - inset - width, rect.y, width, height);
        self.paint_computer(canvas, left, &items);
        self.paint_computer(canvas, right, if synced { &items } else { &[] });
        let middle = rect.y + height / 2.0;
        let folder = Rect::new(
            rect.x + (rect.width - board::ROW_HEIGHT) / 2.0,
            middle - board::CELL_SIZE / 2.0,
            board::ROW_HEIGHT,
            board::CELL_SIZE,
        );
        let gold = Color::from(parts::HIGHLIGHT);
        canvas.fill_round(
            Rect::new(
                folder.x,
                folder.y - space::GROUP,
                folder.width / 2.0,
                space::GROUP * 2.0,
            ),
            part::TAG_RADIUS,
            gold,
        );
        canvas.fill_round(folder, part::TAG_RADIUS, gold);
        canvas.text(
            Rect::new(
                folder.x - board::ROW_HEIGHT,
                folder.max_y() + space::STACK,
                folder.width + board::ROW_HEIGHT * 2.0,
                size::NOTE_LINE_HEIGHT,
            ),
            self.label("sharedFolder"),
            TextStyle::Caption,
            color,
            TextLayout::CENTER,
        );
        let gap = space::GROUP;
        for (from, to) in [(left.max_x(), folder.x), (folder.max_x(), right.x)] {
            self.dashes(
                canvas,
                Rect::new(from + gap, middle, to - from - gap * 2.0, 0.0),
                color,
            );
        }
    }
}
