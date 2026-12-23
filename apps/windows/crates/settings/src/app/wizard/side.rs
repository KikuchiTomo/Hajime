#![forbid(unsafe_code)]

//! 右側: 章の中の番号と題，設定，進み具合の点と足元のボタン．置く文字は，題と設定の名前とボタンだけにする

use super::super::page::scrollbar;
use super::super::paint::{self, ButtonKind, Canvas, Measure, State, TextLayout, TextStyle};
use super::super::theme::Color;
use super::*;
use crate::pages::Page as SettingsPage;
use tokens::opacity::onboarding as shade;
use tokens::size::part;

/// 名前の行の高さ
const LINE: f32 = size::BODY_LINE_HEIGHT;
const NOTE_LINE: f32 = size::NOTE_LINE_HEIGHT;
/// テーマのカードの見本の高さ
const SWATCH_HEIGHT: f32 = board::FIELD_HEIGHT;
/// メニューの影のにじみの輪の数
const MENU_SHADOW_RINGS: usize = 4;

/// ページの中の置き場所(content の座標は，スクロールする領域の左上から)
pub(super) struct Layout {
    pub counter: Rect,
    pub title: Rect,
    /// 選ぶ前に知らせること(通信など．無ければ高さ 0)
    pub notice: Rect,
    /// スクロールする領域(ウィンドウの座標)
    pub viewport: Rect,
    parts: Vec<Part>,
    content_height: f32,
}

/// ページに並べるもの
#[derive(Debug, Clone, PartialEq)]
pub(super) enum Kind {
    /// 推奨設定で開始
    Quick,
    /// 入力ソースに追加
    AddInput,
    /// 基本の設定の項目(番号)
    Overview(usize),
    /// 章のボタン(章の番号)
    Chapter(usize),
    /// 選択肢のカード(行，番号)
    Card(usize, usize),
    Theme(usize, usize),
    /// 設定の行の背景とアイコンと名前
    Row(usize),
    Switch(usize),
    Slider(usize),
    Menu(usize),
    /// 設定の画面で編集する行のボタン
    Edit,
    /// 設定の画面のページの名前の行
    Place(String),
    Details,
    Note(String),
}

#[derive(Debug, Clone, PartialEq)]
pub(super) struct Part {
    pub kind: Kind,
    pub rect: Rect,
    pub target: Option<Target>,
}

/// スクロールする領域の中にあるものか
pub(super) fn scrolls(target: Target) -> bool {
    !matches!(
        target,
        Target::Finish | Target::Dot(_) | Target::Back | Target::Next | Target::MenuItem(_)
    )
}

fn part(kind: Kind, rect: Rect, target: Option<Target>) -> Part {
    Part { kind, rect, target }
}

/// 章のアイコン(設定の画面の左の一覧と同じもの)
fn chapter_page(id: &str) -> SettingsPage {
    match id {
        "type" => SettingsPage::Input,
        "fix" => SettingsPage::Correction,
        "choose" => SettingsPage::Candidates,
        "handy" => SettingsPage::Conversion,
        "palette" => SettingsPage::Palette,
        "apps" => SettingsPage::Apps,
        "dict" => SettingsPage::Dictionary,
        "keys" => SettingsPage::Keys,
        "look" => SettingsPage::Appearance,
        "data" => SettingsPage::Learned,
        _ => SettingsPage::About,
    }
}

/// 基本の設定の項目のアイコン
fn overview_page(id: &str) -> SettingsPage {
    match id {
        "switch" => SettingsPage::Keys,
        "style" => SettingsPage::Input,
        "live" => SettingsPage::Live,
        "view" => SettingsPage::Candidates,
        "theme" => SettingsPage::Appearance,
        _ => SettingsPage::About,
    }
}

impl Wizard {
    /// text を，語の切れ目で折り返した形にする(行のあいだに改行を入れる)
    pub(super) fn broken(&self, text: &str, style: TextStyle, width: f32) -> String {
        crate::onboarding::lines::lines(text, width, &|line| {
            self.measured(|measure| measure.width(line, style))
        })
        .join("\n")
    }

    pub(super) fn side_layout(&self) -> Layout {
        self.measured(|measure| self.side_layout_with(measure))
    }

    /// 文字を測る道具で f を行う．舞台では，舞台の書体で測る
    pub(super) fn measured<T>(&self, f: impl FnOnce(&dyn Measure) -> T) -> T {
        match &self.faces {
            Some(faces) => f(&show::lettering::Ruler {
                faces: Rc::clone(faces),
                other: &self.graphics,
            }),
            None => f(&self.graphics),
        }
    }

    /// 設定を並べる面の左の端と右の端
    fn side_edges(&self) -> (f32, f32) {
        match self.layout_kind() {
            // 白い面は，窓の縁から 12 だけ内側にある
            Some(show::Layout::Left) => (12.0, 460.0),
            Some(_) => (440.0, 888.0),
            None => (board::STAGE_WIDTH, board::WIDTH),
        }
    }

    fn side_layout_with(&self, measure: &dyn Measure) -> Layout {
        let page = self.current_page();
        let gap = board::CARD_GAP;
        let (left, right) = self.side_edges();
        let staged = self.staged();
        let padding = if staged { 36.0 } else { board::PADDING };
        let x = left + padding;
        let width = right - left - padding * 2.0;
        let mut y = if staged { 34.0 } else { board::PADDING };
        let counter = Rect::new(x, y, width, board::COUNTER_HEIGHT);
        y = counter.max_y() + space::STACK;
        let title_height = measure.wrapped_height(
            &self.broken(&page.title, TextStyle::Title, width),
            TextStyle::Title,
            width,
        );
        let title = Rect::new(x, y, width, title_height);
        y = title.max_y() + space::STACK;
        let notice_height = page.notice.as_ref().map_or(0.0, |notice| {
            measure.wrapped_height(
                &self.broken(notice, TextStyle::Body, width),
                TextStyle::Body,
                width,
            )
        });
        let notice = Rect::new(x, y, width, notice_height);
        y = notice.max_y() + gap;
        let footer = if staged {
            506.0
        } else {
            board::HEIGHT - board::PADDING - size::CONTROL_HEIGHT
        };
        let viewport = Rect::new(x, y, width, (footer - gap - y).max(0.0));
        let (parts, content_height) = self.parts(width);
        Layout {
            counter,
            title,
            notice,
            viewport,
            parts,
            content_height,
        }
    }

    /// ページに並べるものの置き場所と，中身の高さ
    fn parts(&self, width: f32) -> (Vec<Part>, f32) {
        let page = self.current_page();
        let gap = board::CARD_GAP;
        let mut parts = Vec::new();
        // 枠線がスクロールの端で切れないように空ける
        let mut y = space::INSET;
        let card_height = board::CARD_PADDING * 2.0 + LINE;
        let row_height = space::GROUP * 2.0 + LINE;
        let mut action = |kind: Kind, target: Target, y: f32| {
            parts.push(part(
                kind,
                Rect::new(0.0, y, width, card_height),
                Some(target),
            ));
            y + card_height + gap
        };
        if page.kind == Some(PageKind::Welcome) {
            y = action(Kind::Quick, Target::Quick, y);
        }
        if page.kind == Some(PageKind::Ready) && self.input_state == InputState::Missing {
            y = action(Kind::AddInput, Target::AddInput, y);
        }
        if page.kind == Some(PageKind::Welcome) {
            for index in 0..self.guide.overview.len() {
                parts.push(part(
                    Kind::Overview(index),
                    Rect::new(0.0, y, width, row_height),
                    None,
                ));
                y += row_height + gap;
            }
        }
        if page.kind == Some(PageKind::Ready) {
            if self.input_state == InputState::NeedsLogin {
                let text = self.broken(
                    &self.guide.ui.input_needs_login,
                    TextStyle::Caption,
                    width - size::CHEVRON_SIZE - space::INLINE,
                );
                let height = text.lines().count() as f32 * NOTE_LINE;
                parts.push(part(
                    Kind::Note(text),
                    Rect::new(0.0, y, width, height),
                    None,
                ));
                y += height + gap;
            }
            if self.ready() && self.guides_switch() {
                y = self.card_parts(0, values::SWITCH, y, width, &mut parts);
            }
        }
        if matches!(page.kind, Some(PageKind::Ready | PageKind::End)) {
            let columns = 2;
            let tile = (width - gap) / columns as f32;
            for chapter in 1..self.guide.chapters.len() {
                let index = chapter - 1;
                parts.push(part(
                    Kind::Chapter(chapter),
                    Rect::new(
                        (index % columns) as f32 * (tile + gap),
                        y + (index / columns) as f32 * (row_height + gap),
                        tile,
                        row_height,
                    ),
                    Some(Target::Chapter(chapter)),
                ));
            }
            y += (self.guide.chapters.len() - 1).div_ceil(columns) as f32 * (row_height + gap);
        }
        if self.ready() {
            for (row, name) in page.set.iter().enumerate() {
                y = if name == "theme" {
                    self.theme_parts(row, y, width, &mut parts)
                } else if page.cards && row == 0 {
                    self.card_parts(row, name, y, width, &mut parts)
                } else {
                    self.row_parts(row, name, y, width, &mut parts)
                };
            }
        }
        if let Some(place) = &page.link {
            let title = self.guide.places.get(place).cloned().unwrap_or_default();
            parts.push(part(
                Kind::Place(title),
                Rect::new(0.0, y, width, row_height),
                None,
            ));
            parts.push(part(
                Kind::Edit,
                self.edit_rect(y, width, row_height),
                Some(Target::EditPlace),
            ));
            y += row_height + gap;
        }
        if self.ready() && !page.more.is_empty() {
            parts.push(part(
                Kind::Details,
                Rect::new(0.0, y, width, size::CONTROL_HEIGHT),
                Some(Target::Details),
            ));
            y += size::CONTROL_HEIGHT + gap;
            if self.details_open {
                for (index, name) in page.more.iter().enumerate() {
                    y = self.row_parts(page.set.len() + index, name, y, width, &mut parts);
                }
            }
        }
        (parts, y - gap + space::INSET)
    }

    /// 行の右の「編集」のボタン
    fn edit_rect(&self, y: f32, width: f32, height: f32) -> Rect {
        let label = self.measured(|measure| measure.width(&self.guide.ui.edit, TextStyle::Body));
        let button = (label + size::BUTTON_PADDING_X * 2.0).ceil();
        Rect::new(
            width - board::CARD_PADDING - button,
            y + space::STACK,
            button,
            height - space::STACK * 2.0,
        )
    }

    fn card_parts(
        &self,
        row: usize,
        name: &str,
        mut y: f32,
        width: f32,
        parts: &mut Vec<Part>,
    ) -> f32 {
        let count = self
            .guide
            .settings
            .get(name)
            .map_or(0, |setting| setting.options.len());
        let height = board::CARD_PADDING * 2.0 + LINE;
        for index in 0..count {
            parts.push(part(
                Kind::Card(row, index),
                Rect::new(0.0, y, width, height),
                Some(Target::Choice(row, index)),
            ));
            y += height + board::CARD_GAP;
        }
        y
    }

    fn theme_parts(&self, row: usize, y: f32, width: f32, parts: &mut Vec<Part>) -> f32 {
        let gap = board::CARD_GAP;
        let count = self
            .guide
            .settings
            .get("theme")
            .map_or(0, |setting| setting.options.len());
        let tile = (width - gap * (THEME_COLUMNS - 1) as f32) / THEME_COLUMNS as f32;
        let height = board::CARD_PADDING * 2.0 + SWATCH_HEIGHT + space::STACK + LINE;
        for index in 0..count {
            parts.push(part(
                Kind::Theme(row, index),
                Rect::new(
                    (index % THEME_COLUMNS) as f32 * (tile + gap),
                    y + (index / THEME_COLUMNS) as f32 * (height + gap),
                    tile,
                    height,
                ),
                Some(Target::Theme(row, index)),
            ));
        }
        y + count.div_ceil(THEME_COLUMNS) as f32 * (height + gap)
    }

    /// この行の部品の種類．どのプリセットとも違うキー設定の表は，利用者の変更を消さないよう，ここでは替えない
    fn row_kind(&self, name: &str) -> SettingKind {
        if name == values::PRESET && self.values.preset.is_none() {
            return SettingKind::List;
        }
        self.guide
            .settings
            .get(name)
            .map_or(SettingKind::Note, |setting| setting.kind)
    }

    /// カードで並べた選択肢の下に添える行か(背景を付けない)
    fn is_plain(&self, row: usize) -> bool {
        let page = self.current_page();
        page.cards && row < page.set.len()
    }

    /// アイコンの付くカードの，名前の左の端
    fn name_x() -> f32 {
        board::CARD_PADDING + board::INFO_SYMBOL_WIDTH + board::CARD_GAP
    }

    /// 名前と，右の部品の 1 行
    fn row_parts(&self, row: usize, name: &str, y: f32, width: f32, parts: &mut Vec<Part>) -> f32 {
        self.measured(|measure| self.row_parts_with(measure, row, name, y, width, parts))
    }

    fn row_parts_with(
        &self,
        measure: &dyn Measure,
        row: usize,
        name: &str,
        y: f32,
        width: f32,
        parts: &mut Vec<Part>,
    ) -> f32 {
        let Some(setting) = self.guide.settings.get(name) else {
            return y;
        };
        let width_all = width;
        let kind = self.row_kind(name);
        let has_card = matches!(
            kind,
            SettingKind::Toggle | SettingKind::List | SettingKind::Note
        );
        let inset = if self.is_plain(row) && !has_card {
            0.0
        } else {
            board::CARD_PADDING
        };
        let left = if has_card { Self::name_x() } else { inset };
        let control_width = match kind {
            SettingKind::Toggle => size::SWITCH_WIDTH,
            SettingKind::Num => board::SLIDER_WIDTH + board::VALUE_WIDTH,
            SettingKind::Pick => {
                let widest = setting
                    .options
                    .iter()
                    .map(|option| {
                        measure.width(&self.menu_label(name, &option.value), TextStyle::Body)
                    })
                    .fold(0.0, f32::max);
                // ドロップダウンの並び(左の余白・名前・名前と印のあいだ・山形の印・右の余白)に，
                // 測った幅と描いた幅の差の見込み(inset)を足す
                (size::FIELD_PADDING_X
                    + widest
                    + size::FIELD_PADDING_X
                    + size::CHEVRON_SIZE
                    + size::FIELD_PADDING_X
                    + space::INSET)
                    .ceil()
            }
            SettingKind::List | SettingKind::Note => self.edit_rect(0.0, width, LINE).width,
        };
        let style = if has_card {
            TextStyle::Section
        } else {
            TextStyle::Body
        };
        let label_width = width - inset - control_width - board::CARD_GAP - left;
        // 名前と部品が 1 行に収まらなければ，部品を名前の下に置く
        let stacked = !has_card && measure.width(&setting.label, style) > label_width;
        let label_height = if stacked {
            LINE
        } else {
            measure.wrapped_height(&setting.label, style, label_width)
        };
        let height = if stacked {
            space::GROUP * 2.0 + LINE + space::STACK + size::CONTROL_HEIGHT
        } else if has_card {
            space::GROUP * 2.0 + label_height.max(LINE)
        } else {
            size::CONTROL_HEIGHT
                + if inset > 0.0 {
                    board::CARD_PADDING
                } else {
                    0.0
                }
        };
        parts.push(part(Kind::Row(row), Rect::new(0.0, y, width, height), None));
        let control = |width: f32| {
            if stacked {
                let top = y + height - space::GROUP - size::CONTROL_HEIGHT;
                Rect::new(left, top, width, size::CONTROL_HEIGHT)
            } else {
                let top = y + (height - size::CONTROL_HEIGHT) / 2.0;
                Rect::new(
                    width_all - inset - control_width,
                    top,
                    width,
                    size::CONTROL_HEIGHT,
                )
            }
        };
        match kind {
            SettingKind::Toggle => parts.push(part(
                Kind::Switch(row),
                control(size::SWITCH_WIDTH),
                Some(Target::Switch(row)),
            )),
            SettingKind::Num => parts.push(part(
                Kind::Slider(row),
                control(board::SLIDER_WIDTH),
                Some(Target::Slider(row)),
            )),
            SettingKind::Pick => parts.push(part(
                Kind::Menu(row),
                control(control_width.min(width - inset * 2.0)),
                Some(Target::Menu(row)),
            )),
            SettingKind::List | SettingKind::Note => parts.push(part(
                Kind::Edit,
                self.edit_rect(y, width, height),
                Some(Target::Edit(row)),
            )),
        }
        y + height + board::CARD_GAP
    }

    /// 選択肢の名前．推奨のものには，そう書く
    fn menu_label(&self, name: &str, value: &str) -> String {
        let label = self
            .guide
            .settings
            .get(name)
            .and_then(|setting| setting.options.iter().find(|option| option.value == value))
            .map_or("", |option| option.label.text());
        if self.is_recommended(name, value) {
            format!("{label} ({})", self.guide.ui.recommended)
        } else {
            label.to_string()
        }
    }

    /// 製品の既定か，この環境で勧める切り替えキーか
    fn is_recommended(&self, name: &str, value: &str) -> bool {
        if let Some(switch) = self.recommended_switch.filter(|_| name == values::SWITCH) {
            return value == switch;
        }
        self.model
            .as_ref()
            .and_then(|model| Values::default_value(model, name))
            .is_some_and(|default| crate::onboarding::player::key_text(&default) == value)
    }

    /// 足元のボタン(控えめなボタン・戻る・次へ)
    fn foot_buttons(&self) -> Vec<(Target, &str, Rect)> {
        let y = board::HEIGHT - board::PADDING - size::CONTROL_HEIGHT;
        let mut right = board::WIDTH - board::PADDING;
        let mut placed = Vec::new();
        for (target, label) in [
            (Target::Next, self.next_label()),
            (Target::Back, self.guide.ui.back.as_str()),
            (Target::Finish, self.close_label()),
        ] {
            // 最後のページは「使用を開始」で終える．同じ働きの「終了」は出さない
            let last = self.current_page().kind == Some(PageKind::End);
            if target == Target::Back && self.page == 0 || target == Target::Finish && last {
                continue;
            }
            let text = self.graphics.width(label, TextStyle::Body);
            // 控えめなボタンは文字だけ．ほかは文字に余白を足し，短い名前は幅をそろえる
            let width = if target == Target::Finish {
                text.ceil()
            } else {
                (text + size::BUTTON_PADDING_X * 2.0)
                    .max(board::BUTTON_MIN_WIDTH)
                    .ceil()
            };
            right -= width;
            placed.push((
                target,
                label,
                Rect::new(right, y, width, size::CONTROL_HEIGHT),
            ));
            right -= board::CARD_GAP;
        }
        placed.reverse();
        placed
    }

    /// 進み具合の点(章のページごと)
    fn dots(&self) -> Vec<(usize, Rect)> {
        let y = board::HEIGHT - board::PADDING - (size::CONTROL_HEIGHT + board::DOT_SIZE) / 2.0;
        let x = board::STAGE_WIDTH + board::PADDING;
        self.guide
            .chapter_pages(self.chapter())
            .enumerate()
            .map(|(at, index)| {
                let left = x + at as f32 * (board::DOT_SIZE + board::DOT_GAP);
                (index, Rect::new(left, y, board::DOT_SIZE, board::DOT_SIZE))
            })
            .collect()
    }

    /// part をウィンドウの座標にする
    fn placed(&self, layout: &Layout, rect: Rect) -> Rect {
        let offset = self.scroll.offset(self.now());
        Rect::new(
            layout.viewport.x + rect.x,
            layout.viewport.y + rect.y - offset,
            rect.width,
            rect.height,
        )
    }

    pub(super) fn measure_scroll(&mut self) {
        let layout = self.side_layout();
        self.scroll
            .set_extent(layout.content_height, layout.viewport.height);
    }

    pub(super) fn side_target_rect(&self, target: Target) -> Option<Rect> {
        let layout = self.side_layout();
        layout
            .parts
            .iter()
            .find(|part| part.target == Some(target))
            .map(|part| self.placed(&layout, part.rect))
    }

    /// 設定の並びの中の，押せるものと場所
    pub(super) fn part_targets(&self) -> Vec<(Target, Rect)> {
        let layout = self.side_layout();
        layout
            .parts
            .iter()
            .filter_map(|part| Some((part.target?, self.placed(&layout, part.rect))))
            .collect()
    }

    /// 右側の押せるものと場所(ウィンドウの座標)
    pub(super) fn side_targets(&self) -> Vec<(Target, Rect)> {
        let mut targets = self.part_targets();
        targets.extend(
            self.foot_buttons()
                .into_iter()
                .map(|(target, _, rect)| (target, rect)),
        );
        targets.extend(self.dots().into_iter().map(|(index, rect)| {
            // 点は小さいので，点のあいだと上下も押せるようにする
            let hit = Rect::new(
                rect.x - space::FINE,
                rect.y - space::GROUP,
                rect.width + space::FINE * 2.0,
                rect.height + space::GROUP * 2.0,
            );
            (Target::Dot(index), hit)
        }));
        targets
    }

    /// キーボードで選んだものが見えるようにスクロールする
    pub(super) fn reveal_focus(&mut self) {
        if !scrolls(self.focus) {
            return;
        }
        let layout = self.side_layout();
        let found = layout
            .parts
            .iter()
            .find(|part| part.target == Some(self.focus))
            .map(|part| part.rect);
        if let Some(rect) = found {
            let now = self.now();
            self.scroll
                .set_extent(layout.content_height, layout.viewport.height);
            self.scroll
                .reveal(rect.y - space::GROUP, rect.max_y() + space::GROUP, now);
        }
    }

    // MARK: - 描く

    pub(super) fn paint_side(&self, canvas: &mut dyn Canvas, now: f64) {
        let theme = &self.theme;
        let palette = &theme.palette;
        let layout = self.side_layout();
        let page = self.current_page();
        let range = self.guide.chapter_pages(self.chapter());
        if self.staged() {
            self.paint_side_parts(canvas, &layout, now);
            return;
        }
        canvas.set_opacity(1.0);
        canvas.text(
            layout.counter,
            &format!("{} / {}", self.page - range.start + 1, range.len()),
            TextStyle::NavHeader,
            Color::from(palette.accent),
            TextLayout::LINE,
        );
        let fade = self.fade.value(now);
        canvas.set_opacity(fade);
        canvas.text(
            layout.title,
            &self.broken(&page.title, TextStyle::Title, layout.title.width),
            TextStyle::Title,
            Color::from(palette.text),
            TextLayout::WRAP,
        );
        if let Some(notice) = &page.notice {
            canvas.text(
                layout.notice,
                &self.broken(notice, TextStyle::Body, layout.notice.width),
                TextStyle::Body,
                Color::from(palette.text_secondary),
                TextLayout::WRAP,
            );
        }
        self.paint_side_parts(canvas, &layout, now);
        self.paint_foot(canvas, now);
    }

    /// 設定の並び(スクロールする)
    fn paint_side_parts(&self, canvas: &mut dyn Canvas, layout: &Layout, now: f64) {
        let theme = &self.theme;
        // フォーカスの印と枠線が左右で切れないように，group だけ広く切り抜く
        canvas.push_clip(Rect::new(
            layout.viewport.x - space::GROUP,
            layout.viewport.y,
            layout.viewport.width + space::GROUP * 2.0,
            layout.viewport.height,
        ));
        for part in &layout.parts {
            let rect = self.placed(layout, part.rect);
            if rect.max_y() >= layout.viewport.y && rect.y <= layout.viewport.max_y() {
                self.paint_part(canvas, part, rect, now);
            }
        }
        if self.shows_loading() {
            self.paint_loading(canvas, layout, now);
        }
        canvas.pop_clip();
        canvas.set_opacity(1.0);
        scrollbar(
            canvas,
            theme,
            Rect::new(
                layout.viewport.x,
                layout.viewport.y,
                // 中身から group だけ右に離し，ページの余白の中に置く
                layout.viewport.width + space::GROUP,
                layout.viewport.height,
            ),
            &self.scroll,
            now,
        );
    }

    /// 設定を読んでいるあいだの，回る輪を出しているか(選ぶものがあるページだけ)
    pub(super) fn shows_loading(&self) -> bool {
        !self.ready() && !self.current_page().set.is_empty()
    }

    fn paint_loading(&self, canvas: &mut dyn Canvas, layout: &Layout, now: f64) {
        let ring = size::PROGRESS_RING_SIZE;
        let period = f64::from(motion::PROGRESS_RING);
        let (x, y) = (layout.viewport.x, layout.viewport.y + space::GROUP);
        paint::progress_ring(
            canvas,
            &self.theme,
            x + ring / 2.0,
            y + ring / 2.0,
            ((now % period) / period) as f32,
        );
        canvas.text(
            Rect::new(
                x + ring + space::GROUP,
                y,
                layout.viewport.width - ring - space::GROUP,
                ring,
            ),
            &self.guide.ui.loading,
            TextStyle::Body,
            Color::from(self.theme.palette.text_secondary),
            TextLayout::LINE,
        );
    }

    fn paint_foot(&self, canvas: &mut dyn Canvas, now: f64) {
        let theme = &self.theme;
        let palette = &theme.palette;
        let buttons = self.foot_buttons();
        if self.failed {
            let x = board::STAGE_WIDTH + board::PADDING;
            let y = board::HEIGHT - board::PADDING - size::CONTROL_HEIGHT;
            let right = buttons.first().map_or(x, |(_, _, rect)| rect.x);
            canvas.text(
                Rect::new(
                    x,
                    y - NOTE_LINE / 2.0,
                    (right - x - board::CARD_GAP).max(0.0),
                    size::CONTROL_HEIGHT + NOTE_LINE,
                ),
                &self.guide.ui.save_failed,
                TextStyle::Caption,
                Color::from(palette.caution),
                TextLayout::WRAP,
            );
        } else {
            for (index, rect) in self.dots() {
                let color = if index == self.page {
                    Color::from(palette.accent)
                } else {
                    Color::from(palette.text_secondary).with_alpha(
                        shade::CARD_SELECTED * 3.0
                            + self.hover_value(Target::Dot(index), now) / 4.0,
                    )
                };
                canvas.fill_round(rect, rect.height / 2.0, color);
                if self.state(Target::Dot(index), now).focus_visible {
                    paint::focus_ring(canvas, theme, rect, rect.height / 2.0);
                }
            }
        }
        for (target, label, rect) in buttons {
            let state = self.state(target, now);
            match target {
                Target::Next => {
                    paint::button(canvas, theme, rect, label, ButtonKind::Accent, state)
                }
                Target::Finish => self.paint_plain_button(canvas, rect, label, state),
                _ => paint::button(canvas, theme, rect, label, ButtonKind::Standard, state),
            }
        }
    }

    /// 背景の無い文字だけのボタン(macOS の plain．ポインターを載せると文字を濃くし，押すと薄くする)
    fn paint_plain_button(&self, canvas: &mut dyn Canvas, rect: Rect, label: &str, state: State) {
        let palette = &self.theme.palette;
        let color = Color::from(palette.text_secondary).mix(Color::from(palette.text), state.hover);
        let color = if state.pressed {
            color.with_alpha(shade::SWATCH_TEXT)
        } else {
            color
        };
        canvas.text(rect, label, TextStyle::Body, color, TextLayout::CENTER);
        self.ring(canvas, rect, size::CONTROL_RADIUS, state);
    }

    /// カードの背景と枠線(選んだものはアクセントの色の背景と枠線)
    fn card(&self, canvas: &mut dyn Canvas, rect: Rect, selected: bool, state: State) {
        let palette = &self.theme.palette;
        let radius = board::CARD_RADIUS;
        if self.theme.high_contrast {
            let (width, stroke) = if selected {
                (size::FOCUS_STROKE, palette.accent)
            } else {
                (part::STROKE, palette.card_stroke)
            };
            canvas.fill_round(rect, radius, Color::from(palette.background));
            canvas.stroke_round(rect, radius, width, Color::from(stroke));
            return;
        }
        let lift = if state.pressed { 1.0 } else { state.hover };
        let fill = if selected {
            Color::from(palette.accent).with_alpha(shade::CARD_SELECTED * (1.0 + lift / 2.0))
        } else {
            Color::from(palette.text).with_alpha(shade::CARD_IDLE * (1.0 + lift))
        };
        canvas.fill_round(rect, radius, fill);
        if selected {
            canvas.stroke_round(
                rect,
                radius,
                size::FOCUS_STROKE,
                Color::from(palette.accent),
            );
        }
    }

    fn ring(&self, canvas: &mut dyn Canvas, rect: Rect, radius: f32, state: State) {
        if state.focus_visible {
            paint::focus_ring(canvas, &self.theme, rect, radius);
        }
    }

    fn is_chosen(&self, row: usize, index: usize) -> bool {
        self.row_name(row)
            .and_then(|name| {
                let option = self.guide.settings.get(&name)?.options.get(index)?;
                let current = self.value(&name)?;
                Some(crate::onboarding::player::key_text(&current) == option.value)
            })
            .unwrap_or(false)
            // カスタムテーマを使っているあいだは，どのテーマも選んでいない
            && !(self.row_name(row).as_deref() == Some("theme") && self.uses_custom_theme())
    }

    pub(super) fn uses_custom_theme(&self) -> bool {
        self.model
            .as_ref()
            .is_some_and(|model| self.values.keeps_custom_theme(model))
    }

    fn paint_part(&self, canvas: &mut dyn Canvas, part: &Part, rect: Rect, now: f64) {
        let theme = &self.theme;
        let palette = &theme.palette;
        let secondary = Color::from(palette.text_secondary);
        let state = part
            .target
            .map_or(State::enabled(), |target| self.state(target, now));
        match &part.kind {
            Kind::Quick => {
                self.paint_option(canvas, rect, &self.guide.ui.quick, true, false, state)
            }
            Kind::AddInput => {
                self.paint_option(canvas, rect, &self.guide.ui.add_input, true, false, state);
            }
            Kind::Overview(index) => {
                let item = &self.guide.overview[*index];
                self.paint_named(
                    canvas,
                    rect,
                    overview_page(&item.page),
                    &item.label,
                    false,
                    state,
                );
            }
            Kind::Chapter(chapter) => {
                let item = &self.guide.chapters[*chapter];
                // 「次へ」で進む章に印を付ける
                let next = self.guide.chapter_pages(*chapter).start == self.page + 1;
                self.paint_named(
                    canvas,
                    rect,
                    chapter_page(&item.id),
                    &item.name,
                    next,
                    state,
                );
            }
            Kind::Card(row, index) => {
                let Some(name) = self.row_name(*row) else {
                    return;
                };
                let Some(option) = self
                    .guide
                    .settings
                    .get(&name)
                    .and_then(|setting| setting.options.get(*index))
                else {
                    return;
                };
                self.paint_option(
                    canvas,
                    rect,
                    option.label.text(),
                    self.is_chosen(*row, *index),
                    self.is_recommended(&name, &option.value),
                    state,
                );
            }
            Kind::Theme(row, index) => self.paint_theme(canvas, rect, *row, *index, state),
            Kind::Row(row) => self.paint_row(canvas, rect, *row),
            Kind::Place(title) => {
                let icon = chapter_page(&self.guide.chapters[self.chapter()].id);
                self.paint_named(canvas, rect, icon, title, false, State::enabled());
            }
            Kind::Switch(row) => {
                let on = self.row_name(*row).is_some_and(|name| self.is_on(&name));
                let knob = self
                    .knobs
                    .iter()
                    .find(|(known, _)| known == row)
                    .map_or(f32::from(u8::from(on)), |(_, knob)| knob.value(now));
                paint::toggle(canvas, theme, rect, on, knob, "", "", state);
            }
            Kind::Slider(row) => self.paint_slider(canvas, rect, *row, state),
            Kind::Menu(row) => {
                let label = self.row_name(*row).map_or(String::new(), |name| {
                    self.value(&name).map_or(String::new(), |value| {
                        self.menu_label(&name, &crate::onboarding::player::key_text(&value))
                    })
                });
                let open = self.menu.as_ref().is_some_and(|menu| menu.row == *row);
                paint::dropdown(canvas, theme, rect, &label, open, state);
            }
            Kind::Edit => paint::button(
                canvas,
                theme,
                rect,
                &self.guide.ui.edit,
                ButtonKind::Standard,
                state,
            ),
            Kind::Details => {
                let glyph = if self.details_open {
                    theme.glyphs.chevron_down
                } else {
                    theme.glyphs.chevron_right
                };
                let icon = Rect::new(rect.x, rect.y, size::CHEVRON_SIZE, rect.height);
                canvas.text(
                    icon,
                    glyph,
                    TextStyle::IconSmall,
                    secondary,
                    TextLayout::CENTER,
                );
                let x = icon.max_x() + space::GROUP;
                canvas.text(
                    Rect::new(x, rect.y, rect.max_x() - x, rect.height),
                    &self.guide.ui.details,
                    TextStyle::Body,
                    secondary.mix(Color::from(palette.text), state.hover),
                    TextLayout::LINE,
                );
                self.ring(canvas, rect, size::CONTROL_RADIUS, state);
            }
            Kind::Note(text) => {
                // アイコンの付いた小さい案内
                canvas.text(
                    Rect::new(rect.x, rect.y, size::CHEVRON_SIZE, NOTE_LINE),
                    &SettingsPage::About.glyph().to_string(),
                    TextStyle::IconSmall,
                    secondary,
                    TextLayout::CENTER,
                );
                let x = rect.x + size::CHEVRON_SIZE + space::INLINE;
                canvas.text(
                    Rect::new(x, rect.y, rect.max_x() - x, rect.height + space::FINE),
                    text,
                    TextStyle::Caption,
                    secondary,
                    TextLayout::WRAP,
                );
            }
        }
    }

    /// 選択肢のカード．選んだものはアクセントの色の丸にチェック，推奨のものにはタグを付ける
    fn paint_option(
        &self,
        canvas: &mut dyn Canvas,
        rect: Rect,
        title: &str,
        selected: bool,
        recommended: bool,
        state: State,
    ) {
        let theme = &self.theme;
        let palette = &theme.palette;
        // 押せないあいだは，選んだ印を付けず，文字と丸を薄くする
        let selected = selected && state.enabled;
        let (text, outline) = if state.enabled {
            (palette.text, palette.text_secondary)
        } else {
            (palette.text_disabled, palette.text_disabled)
        };
        self.card(canvas, rect, selected, state);
        let check = board::CHECK_SIZE;
        let circle = Rect::new(
            rect.x + board::CARD_PADDING,
            rect.y + (rect.height - check) / 2.0,
            check,
            check,
        );
        if selected {
            canvas.fill_round(circle, check / 2.0, Color::from(palette.accent));
            canvas.text(
                circle,
                theme.glyphs.check,
                TextStyle::IconSmall,
                Color::from(palette.accent_text),
                TextLayout::CENTER,
            );
        } else {
            canvas.stroke_round(circle, check / 2.0, part::STROKE, Color::from(outline));
        }
        let x = circle.max_x() + board::CARD_GAP;
        let line = Rect::new(
            x,
            rect.y + board::CARD_PADDING,
            rect.max_x() - board::CARD_PADDING - x,
            LINE,
        );
        canvas.text(
            line,
            title,
            TextStyle::Section,
            Color::from(text),
            TextLayout::LINE,
        );
        if recommended {
            let width = canvas.width(title, TextStyle::Section);
            self.paint_badge(canvas, x + width + space::INLINE, line);
        }
        self.ring(canvas, rect, board::CARD_RADIUS, state);
    }

    /// 推奨のタグ．x は左端，line は名前の行
    fn paint_badge(&self, canvas: &mut dyn Canvas, x: f32, line: Rect) {
        let palette = &self.theme.palette;
        let label = &self.guide.ui.recommended;
        let rect = Rect::new(
            x,
            line.y + (line.height - board::BADGE_HEIGHT) / 2.0,
            canvas.width(label, TextStyle::NavHeader) + board::CARD_PADDING,
            board::BADGE_HEIGHT,
        );
        canvas.fill_round(rect, board::BADGE_RADIUS, Color::from(palette.accent));
        canvas.text(
            rect,
            label,
            TextStyle::NavHeader,
            Color::from(palette.accent_text),
            TextLayout::CENTER,
        );
    }

    /// アイコンと名前のカード
    fn paint_named(
        &self,
        canvas: &mut dyn Canvas,
        rect: Rect,
        icon: SettingsPage,
        title: &str,
        highlighted: bool,
        state: State,
    ) {
        let palette = &self.theme.palette;
        self.card(canvas, rect, highlighted, state);
        canvas.text(
            Rect::new(
                rect.x + board::CARD_PADDING,
                rect.y,
                board::INFO_SYMBOL_WIDTH,
                rect.height,
            ),
            &icon.glyph().to_string(),
            TextStyle::Icon,
            Color::from(if highlighted {
                palette.accent
            } else {
                palette.text_secondary
            }),
            TextLayout::CENTER,
        );
        let x = rect.x + Self::name_x();
        canvas.text(
            Rect::new(
                x,
                rect.y,
                (rect.max_x() - board::CARD_PADDING - x).max(0.0),
                rect.height,
            ),
            title,
            TextStyle::Section,
            Color::from(palette.text),
            TextLayout::LINE,
        );
        self.ring(canvas, rect, board::CARD_RADIUS, state);
    }

    /// 設定の行の背景と名前
    fn paint_row(&self, canvas: &mut dyn Canvas, rect: Rect, row: usize) {
        let Some(name) = self.row_name(row) else {
            return;
        };
        let label = self
            .guide
            .settings
            .get(&name)
            .map_or("", |setting| setting.label.as_str());
        let palette = &self.theme.palette;
        if matches!(
            self.row_kind(&name),
            SettingKind::Toggle | SettingKind::List | SettingKind::Note
        ) {
            let icon = chapter_page(&self.guide.chapters[self.chapter()].id);
            let highlighted = row == 0 && !self.is_plain(row);
            // 名前が 2 行になるときは，下で折り返して描く
            let width = self.row_name_width(rect, row);
            if canvas.width(label, TextStyle::Section) <= width {
                self.paint_named(canvas, rect, icon, label, highlighted, State::enabled());
                return;
            }
            self.paint_named(canvas, rect, icon, "", highlighted, State::enabled());
            canvas.text(
                Rect::new(
                    rect.x + Self::name_x(),
                    rect.y + space::GROUP,
                    width,
                    rect.height - space::GROUP,
                ),
                label,
                TextStyle::Section,
                Color::from(palette.text),
                TextLayout::WRAP,
            );
            return;
        }
        let inset = if self.is_plain(row) {
            0.0
        } else {
            self.card(canvas, rect, false, State::enabled());
            board::CARD_PADDING
        };
        let stacked = rect.height > size::CONTROL_HEIGHT + board::CARD_PADDING;
        let line = if stacked {
            Rect::new(
                rect.x + inset,
                rect.y + space::GROUP,
                rect.width - inset,
                LINE,
            )
        } else {
            Rect::new(rect.x + inset, rect.y, rect.width - inset, rect.height)
        };
        canvas.text(
            line,
            label,
            TextStyle::Body,
            Color::from(palette.text),
            TextLayout::LINE,
        );
    }

    /// 行の名前に使える幅(右の部品の左まで)
    fn row_name_width(&self, rect: Rect, row: usize) -> f32 {
        let layout = self.side_layout();
        let control = layout
            .parts
            .iter()
            .skip_while(|other| other.kind != Kind::Row(row))
            .nth(1)
            .map_or(rect.width, |control| control.rect.x);
        control - Self::name_x() - board::CARD_GAP
    }

    /// テーマのカード．そのテーマの背景・選択・文字・補正の色を小さく並べた見本と名前
    fn paint_theme(
        &self,
        canvas: &mut dyn Canvas,
        rect: Rect,
        row: usize,
        index: usize,
        state: State,
    ) {
        let theme = &self.theme;
        let Some(option) = self
            .guide
            .settings
            .get("theme")
            .and_then(|setting| setting.options.get(index))
        else {
            return;
        };
        self.card(canvas, rect, self.is_chosen(row, index), state);
        let colors = candidate_ui::theme::ResolvedTheme::resolve(
            &option.value,
            None,
            &stage::system_look(theme),
        );
        let inset = board::CARD_PADDING;
        let swatch = Rect::new(
            rect.x + inset,
            rect.y + inset,
            rect.width - inset * 2.0,
            SWATCH_HEIGHT,
        );
        let radius = board::CARD_RADIUS / 2.0;
        canvas.fill_round(
            swatch,
            radius,
            stage::ui_color(colors.surface).with_alpha(1.0),
        );
        let dot = board::DOT_SIZE;
        let sample = board::THEME_SAMPLE_WIDTH;
        let bars = [
            (sample, dot * 1.6, stage::ui_color(colors.selection)),
            (
                sample * 0.75,
                dot / 1.5,
                stage::ui_color(colors.text).with_alpha(shade::SWATCH_TEXT),
            ),
            (sample * 0.5, dot / 2.0, stage::ui_color(colors.correction)),
        ];
        let total: f32 =
            bars.iter().map(|(_, height, _)| height).sum::<f32>() + board::DOT_GAP * 2.0;
        let mut y = swatch.y + (swatch.height - total) / 2.0;
        for (width, height, color) in bars {
            canvas.fill_round(
                Rect::new(swatch.x + space::GROUP, y, width, height),
                height / 2.0,
                color,
            );
            y += height + board::DOT_GAP;
        }
        canvas.stroke_round(
            swatch,
            radius,
            part::STROKE,
            stage::ui_color(colors.frame).with_alpha(shade::SWATCH_FRAME),
        );
        let line = Rect::new(swatch.x, swatch.max_y() + space::STACK, swatch.width, LINE);
        let label = option.label.text();
        canvas.text(
            line,
            label,
            TextStyle::Body,
            Color::from(theme.palette.text),
            TextLayout::LINE,
        );
        if self.is_recommended("theme", &option.value) {
            let width = canvas.width(label, TextStyle::Body);
            self.paint_badge(canvas, line.x + width + space::INLINE, line);
        }
        self.ring(canvas, rect, board::CARD_RADIUS, state);
    }

    fn paint_slider(&self, canvas: &mut dyn Canvas, rect: Rect, row: usize, state: State) {
        let Some(name) = self.row_name(row) else {
            return;
        };
        let Some(setting) = self.guide.settings.get(&name) else {
            return;
        };
        let value = self
            .dragging
            .filter(|(dragged, _)| *dragged == row)
            .map_or_else(|| self.number(&name), |(_, value)| value);
        let progress = ((value - setting.min) / (setting.max - setting.min)) as f32;
        paint::slider(canvas, &self.theme, rect, progress, state);
        canvas.text(
            Rect::new(rect.max_x(), rect.y, board::VALUE_WIDTH, rect.height),
            &setting.number_text(value),
            TextStyle::Caption,
            Color::from(self.theme.palette.text),
            TextLayout::TRAILING,
        );
    }

    /// 開いているメニュー(WinUI の ComboBox の一覧)
    pub(super) fn paint_menu(&self, canvas: &mut dyn Canvas, now: f64) {
        let Some(menu) = &self.menu else {
            return;
        };
        let Some(name) = self.row_name(menu.row) else {
            return;
        };
        let Some(setting) = self.guide.settings.get(&name) else {
            return;
        };
        let theme = &self.theme;
        let palette = &theme.palette;
        let opened = menu.opened.value(now);
        canvas.set_opacity(opened);
        let lift = (1.0 - opened) * -size::CONTROL_GAP;
        canvas.translate(0.0, lift);
        // 柔らかい影(WinUI のメニューの影に近いもの)．にじみの輪を重ねて描く
        if !theme.high_contrast {
            let shadow = if theme.dark { 0.14 } else { 0.035 };
            for ring in 1..=MENU_SHADOW_RINGS {
                let spread = ring as f32 * 1.5;
                canvas.fill_round(
                    Rect::new(
                        menu.rect.x - spread,
                        menu.rect.y - spread + ring as f32,
                        menu.rect.width + spread * 2.0,
                        menu.rect.height + spread * 2.0,
                    ),
                    size::FLYOUT_RADIUS + spread,
                    Color::from(tokens::onboarding_parts::part::SHADOW).with_alpha(shadow),
                );
            }
        }
        canvas.fill_round(menu.rect, size::FLYOUT_RADIUS, Color::from(palette.flyout));
        canvas.stroke_round(
            menu.rect,
            size::FLYOUT_RADIUS,
            part::STROKE,
            Color::from(palette.flyout_stroke),
        );
        for (index, option) in setting.options.iter().enumerate() {
            let row = menu_row(menu, index);
            let selected = self.is_chosen(menu.row, index);
            let fill = if self.pressed == Some(Target::MenuItem(index)) {
                Some(palette.nav_pressed)
            } else if index == menu.highlighted {
                Some(palette.nav_hover)
            } else if selected {
                Some(palette.nav_selected)
            } else {
                None
            };
            if let Some(fill) = fill {
                let inner = Rect::new(
                    row.x,
                    row.y + space::FINE,
                    row.width,
                    row.height - space::FINE * 2.0,
                );
                canvas.fill_round(inner, size::CONTROL_RADIUS, Color::from(fill));
            }
            if selected {
                canvas.fill_round(
                    Rect::new(
                        row.x,
                        row.y + (row.height - size::NAV_INDICATOR_HEIGHT) / 2.0,
                        size::NAV_INDICATOR_WIDTH,
                        size::NAV_INDICATOR_HEIGHT,
                    ),
                    size::NAV_INDICATOR_WIDTH / 2.0,
                    Color::from(palette.accent),
                );
            }
            canvas.text(
                Rect::new(
                    row.x + size::FIELD_PADDING_X,
                    row.y,
                    row.width - size::FIELD_PADDING_X * 2.0,
                    row.height,
                ),
                option.label.text(),
                TextStyle::Body,
                Color::from(palette.text),
                TextLayout::LINE,
            );
            if self.focus_visible && index == menu.highlighted {
                paint::focus_ring(canvas, theme, row, size::CONTROL_RADIUS);
            }
        }
        canvas.translate(0.0, -lift);
        canvas.set_opacity(1.0);
    }
}

pub(super) fn menu_row(menu: &Menu, index: usize) -> Rect {
    Rect::new(
        menu.rect.x + size::FLYOUT_PADDING,
        menu.rect.y + size::FLYOUT_PADDING + index as f32 * size::FLYOUT_ITEM_HEIGHT,
        menu.rect.width - size::FLYOUT_PADDING * 2.0,
        size::FLYOUT_ITEM_HEIGHT,
    )
}
