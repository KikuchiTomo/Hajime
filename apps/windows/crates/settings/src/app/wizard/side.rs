#![forbid(unsafe_code)]

//! 右側: 章の名前と一覧・章をスキップ・終了，見出しと説明，設定，操作と関連する項目，進み具合の点と戻る・次へ

use super::super::page::scrollbar;
use super::super::paint::{self, ButtonKind, Canvas, Measure, State, TextLayout, TextStyle};
use super::super::theme::Color;
use super::*;
use tokens::opacity::onboarding as shade;
use tokens::size::part;

/// 名前の行の高さ
const LINE: f32 = size::BODY_LINE_HEIGHT;
const NOTE_LINE: f32 = size::NOTE_LINE_HEIGHT;
/// メニューの影のにじみの輪の数
const MENU_SHADOW_RINGS: usize = 4;
/// 並べたボタンで出す選択肢の数と，文字の数の上限(これより多ければメニューにする)
const SEGMENTS: usize = 4;
const SEGMENT_LETTERS: usize = 14;

/// ページの中の置き場所(content の座標は，スクロールする領域の左上から)
pub(super) struct Layout {
    pub counter: Rect,
    pub title: Rect,
    pub body: Rect,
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
    /// 設定の行の背景と名前
    Row(usize),
    Switch(usize),
    Slider(usize),
    Menu(usize),
    /// 並べたボタンの背景と，その中の 1 つ
    SegmentTrack,
    Segment(usize, usize),
    /// 設定の画面で編集する行の右の文
    Edit(String),
    Details,
    Note(String),
    Heading(String),
    /// 操作(ops の番号)
    Operation(usize),
    /// 関連する項目(see の番号)
    Related(usize),
}

#[derive(Debug, Clone, PartialEq)]
pub(super) struct Part {
    pub kind: Kind,
    pub rect: Rect,
    pub target: Option<Target>,
}

/// スクロールする領域の中にあるものか
pub(super) fn scrolls(target: Target) -> bool {
    matches!(
        target,
        Target::Quick
            | Target::AddInput
            | Target::Chapter(_)
            | Target::Choice(..)
            | Target::Theme(..)
            | Target::Switch(_)
            | Target::Slider(_)
            | Target::Menu(_)
            | Target::Edit(_)
            | Target::EditPlace
            | Target::Details
            | Target::Related(_)
    )
}

fn part(kind: Kind, rect: Rect, target: Option<Target>) -> Part {
    Part { kind, rect, target }
}

impl Wizard {
    /// text を，語の切れ目で折り返した形にする(行のあいだに改行を入れる)
    pub(super) fn broken(&self, text: &str, style: TextStyle, width: f32) -> String {
        crate::onboarding::lines::lines(text, width, &|line| self.graphics.width(line, style))
            .join("\n")
    }

    pub(super) fn side_layout(&self) -> Layout {
        let page = self.current_page();
        let measure: &dyn Measure = &self.graphics;
        let x = board::STAGE_WIDTH + board::PADDING;
        let width = board::WIDTH - board::STAGE_WIDTH - board::PADDING * 2.0;
        let mut y = space::WINDOW;
        let counter = Rect::new(x, y, width, board::TOP_HEIGHT);
        y = counter.max_y() + space::GROUP;
        let title_height = measure.wrapped_height(
            &self.broken(&page.title, TextStyle::Title, width),
            TextStyle::Title,
            width,
        );
        let title = Rect::new(x, y, width, title_height);
        y = title.max_y() + space::STACK;
        let body_height = measure.wrapped_height(
            &self.broken(&self.guide.plain(&page.body), TextStyle::Body, width),
            TextStyle::Body,
            width,
        );
        let body = Rect::new(x, y, width, body_height);
        y = body.max_y() + space::SECTION;
        let footer = board::HEIGHT - board::PADDING - size::CONTROL_HEIGHT;
        let viewport = Rect::new(x, y, width, (footer - space::GROUP - y).max(0.0));
        let (parts, content_height) = self.parts(width);
        Layout {
            counter,
            title,
            body,
            viewport,
            parts,
            content_height,
        }
    }

    /// 選択肢を並べたボタンで出すか(少なくて短いとき)
    fn uses_segments(&self, name: &str) -> bool {
        self.guide.settings.get(name).is_some_and(|setting| {
            let letters: usize = setting
                .options
                .iter()
                .map(|option| option.label.text().chars().count())
                .sum();
            setting.options.len() <= SEGMENTS && letters <= SEGMENT_LETTERS
        })
    }

    /// ページに並べるものの置き場所と，中身の高さ
    fn parts(&self, width: f32) -> (Vec<Part>, f32) {
        let page = self.current_page();
        let measure: &dyn Measure = &self.graphics;
        let gap = board::CARD_GAP;
        let padding = board::CARD_PADDING;
        let mut parts = Vec::new();
        // 枠線がスクロールの端で切れないように空ける
        let mut y = space::INSET;
        if page.kind == Some(PageKind::Welcome) {
            y = self.action_part(Kind::Quick, Target::Quick, y, width, &mut parts);
            for index in 0..self.guide.overview.len() {
                parts.push(part(
                    Kind::Overview(index),
                    Rect::new(0.0, y, width, size::CONTROL_HEIGHT),
                    None,
                ));
                y += size::CONTROL_HEIGHT + space::STACK;
            }
        }
        if matches!(page.kind, Some(PageKind::Ready | PageKind::End)) {
            if page.kind == Some(PageKind::Ready) {
                if self.input_state == InputState::Missing {
                    y = self.action_part(Kind::AddInput, Target::AddInput, y, width, &mut parts);
                } else if let Some(note) = self.input_note() {
                    y = self.note_part(&[note], y, width, &mut parts);
                }
            }
            if page.kind == Some(PageKind::Ready) && self.ready() && self.guides_switch() {
                y = self.card_parts(0, values::SWITCH, y, width, &mut parts);
            }
            let columns = 2;
            let tile = (width - gap) / columns as f32;
            for chapter in 1..self.guide.chapters.len() {
                let index = chapter - 1;
                let rect = Rect::new(
                    (index % columns) as f32 * (tile + gap),
                    y + (index / columns) as f32 * (board::ROW_HEIGHT + gap),
                    tile,
                    board::ROW_HEIGHT,
                );
                parts.push(part(
                    Kind::Chapter(chapter),
                    rect,
                    Some(Target::Chapter(chapter)),
                ));
            }
            let rows = (self.guide.chapters.len() - 1).div_ceil(columns);
            y += rows as f32 * (board::ROW_HEIGHT + gap);
        }
        if self.ready() {
            for (row, name) in page.set.iter().enumerate() {
                y = if name == "theme" {
                    self.theme_parts(row, y, width, &mut parts)
                } else if page.cards {
                    self.card_parts(row, name, y, width, &mut parts)
                } else {
                    self.row_parts(row, name, y, width, &mut parts)
                };
            }
        }
        if let Some(place) = &page.link {
            let rect = Rect::new(0.0, y, width, board::ROW_HEIGHT);
            parts.push(part(
                Kind::Edit(self.place_text(place)),
                rect,
                Some(Target::EditPlace),
            ));
            y += board::ROW_HEIGHT + gap;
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
        let notes = self.page_notes();
        if !notes.is_empty() {
            y = self.note_part(&notes, y, width, &mut parts);
        }
        if !page.ops.is_empty() {
            y = self.heading(&self.guide.ui.operations, y, width, &mut parts);
            for index in 0..page.ops.len() {
                parts.push(part(
                    Kind::Operation(index),
                    Rect::new(0.0, y, width, board::CHIP_HEIGHT),
                    None,
                ));
                y += board::CHIP_HEIGHT;
            }
        }
        if !page.see.is_empty() {
            y = self.heading(&self.guide.ui.related, y, width, &mut parts);
            let mut x = 0.0;
            for (index, id) in page.see.iter().enumerate() {
                let title = self
                    .guide
                    .page_index(id)
                    .map_or("", |page| &self.guide.pages[page].title);
                let chip = measure.width(title, TextStyle::Caption).ceil() + padding * 2.0;
                if x > 0.0 && x + chip > width {
                    x = 0.0;
                    y += board::CHIP_HEIGHT + space::STACK;
                }
                parts.push(part(
                    Kind::Related(index),
                    Rect::new(x, y, chip.min(width), board::CHIP_HEIGHT),
                    Some(Target::Related(index)),
                ));
                x += chip + gap;
            }
            y += board::CHIP_HEIGHT;
        }
        (parts, y + space::INSET)
    }

    /// ページの補足の文．Linux の最後のページの補足は，入力ソースへの足し方なので，入力ソースを確かめられたときは出さない
    pub(super) fn page_notes(&self) -> Vec<String> {
        let page = self.current_page();
        let checked = page.kind == Some(PageKind::Ready) && self.input_state != InputState::Unknown;
        if cfg!(target_os = "linux") && checked {
            return vec![];
        }
        self.guide.notes(page)
    }

    /// 入力ソースに足したあとの案内．確かめられない環境では出さない
    pub(super) fn input_note(&self) -> Option<String> {
        let ui = &self.guide.ui;
        match self.input_state {
            InputState::Unknown | InputState::Missing => None,
            InputState::NeedsLogin => Some(ui.input_needs_login.clone()),
            InputState::Added => Some(match self.input.switch_key() {
                Some(key) => format!("{}\n{}", ui.input_added, ui.input_switch.replace("%@", key)),
                None => ui.input_added.clone(),
            }),
        }
    }

    /// 補足の文(1 行ずつ折り返す)
    fn note_part<T: AsRef<str>>(
        &self,
        notes: &[T],
        y: f32,
        width: f32,
        parts: &mut Vec<Part>,
    ) -> f32 {
        let inner = width - board::CARD_PADDING - part::STROKE;
        let text = notes
            .iter()
            .flat_map(|note| note.as_ref().split('\n'))
            .map(|note| self.broken(note, TextStyle::Caption, inner))
            .collect::<Vec<_>>()
            .join("\n");
        let height = self
            .graphics
            .wrapped_height(&text, TextStyle::Caption, inner);
        parts.push(part(
            Kind::Note(text),
            Rect::new(0.0, y + space::STACK, width, height),
            None,
        ));
        y + height + space::STACK + board::CARD_GAP
    }

    /// 大きなボタンの名前と，下に書く説明
    pub(super) fn action_texts(&self, kind: &Kind) -> (&str, &str) {
        let ui = &self.guide.ui;
        match kind {
            Kind::AddInput if self.input_failed => (&ui.add_input, &ui.add_input_failed),
            Kind::AddInput => (&ui.add_input, &ui.add_input_note),
            _ => (&ui.quick, &ui.quick_note),
        }
    }

    /// 説明の付いた大きなボタン
    fn action_part(
        &self,
        kind: Kind,
        target: Target,
        y: f32,
        width: f32,
        parts: &mut Vec<Part>,
    ) -> f32 {
        let padding = board::CARD_PADDING;
        let (_, note) = self.action_texts(&kind);
        let inner = width - padding * 2.0;
        let note = self.broken(note, TextStyle::Caption, inner);
        let note = self
            .graphics
            .wrapped_height(&note, TextStyle::Caption, inner);
        let height = padding * 2.0 + LINE + space::STACK + note;
        parts.push(part(kind, Rect::new(0.0, y, width, height), Some(target)));
        y + height + board::CARD_GAP
    }

    fn heading(&self, text: &str, y: f32, width: f32, parts: &mut Vec<Part>) -> f32 {
        let top = y + space::GROUP;
        parts.push(part(
            Kind::Heading(text.into()),
            Rect::new(0.0, top, width, NOTE_LINE),
            None,
        ));
        top + NOTE_LINE + space::STACK
    }

    fn card_parts(
        &self,
        row: usize,
        name: &str,
        mut y: f32,
        width: f32,
        parts: &mut Vec<Part>,
    ) -> f32 {
        let Some(setting) = self.guide.settings.get(name) else {
            return y;
        };
        for (index, option) in setting.options.iter().enumerate() {
            let note = option
                .note
                .as_ref()
                .map_or(0.0, |_| space::FINE + NOTE_LINE);
            let height = board::CARD_PADDING * 2.0 + LINE + note;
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
        let count = self
            .guide
            .settings
            .get("theme")
            .map_or(0, |setting| setting.options.len());
        let gap = board::CARD_GAP;
        let tile = (width - gap * (THEME_COLUMNS - 1) as f32) / THEME_COLUMNS as f32;
        let height = space::INSET * 2.0 + board::THEME_SAMPLE_HEIGHT + space::STACK + NOTE_LINE;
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

    /// 名前と，右の部品の 1 行
    fn row_parts(&self, row: usize, name: &str, y: f32, width: f32, parts: &mut Vec<Part>) -> f32 {
        let Some(setting) = self.guide.settings.get(name) else {
            return y;
        };
        let measure: &dyn Measure = &self.graphics;
        let padding = board::CARD_PADDING;
        let right = width - padding;
        // どのプリセットとも違うキー設定の表は，利用者の変更を消さないよう，ここでは替えない
        let kind = if name == values::PRESET && self.values.preset.is_none() {
            SettingKind::List
        } else {
            setting.kind
        };
        let control_width = match kind {
            SettingKind::Toggle => size::SWITCH_WIDTH,
            SettingKind::Num => board::SLIDER_WIDTH + board::VALUE_WIDTH,
            SettingKind::Pick if self.uses_segments(name) => setting
                .options
                .iter()
                .map(|option| self.segment_width(option.label.text()))
                .sum(),
            SettingKind::Pick => {
                let widest = setting
                    .options
                    .iter()
                    .map(|option| measure.width(option.label.text(), TextStyle::Body))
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
            SettingKind::List | SettingKind::Note => measure
                .width(
                    &self.place_text(setting.place.as_deref().unwrap_or("keys")),
                    TextStyle::Caption,
                )
                .ceil(),
        };
        // 名前と部品が 1 行に収まらなければ，部品を名前の下に置く
        let label_width = right - padding - control_width - board::CARD_GAP;
        let stacked = measure.width(&setting.label, TextStyle::Body) > label_width * 2.0
            || (kind == SettingKind::Pick
                && measure.width(&setting.label, TextStyle::Body) > label_width);
        let label_lines = if stacked {
            LINE
        } else {
            measure.wrapped_height(&setting.label, TextStyle::Body, label_width)
        };
        let height = if stacked {
            padding * 2.0 + LINE + space::STACK + size::CONTROL_HEIGHT
        } else {
            (label_lines + padding * 2.0).max(board::ROW_HEIGHT)
        };
        parts.push(part(Kind::Row(row), Rect::new(0.0, y, width, height), None));
        let control_y = if stacked {
            y + padding + LINE + space::STACK
        } else {
            y + (height - size::CONTROL_HEIGHT) / 2.0
        };
        let control = |x: f32, width: f32| Rect::new(x, control_y, width, size::CONTROL_HEIGHT);
        let left = if stacked {
            padding
        } else {
            right - control_width
        };
        match kind {
            SettingKind::Toggle => parts.push(part(
                Kind::Switch(row),
                control(left, size::SWITCH_WIDTH),
                Some(Target::Switch(row)),
            )),
            SettingKind::Num => parts.push(part(
                Kind::Slider(row),
                control(left, board::SLIDER_WIDTH),
                Some(Target::Slider(row)),
            )),
            SettingKind::Pick if self.uses_segments(name) => {
                parts.push(part(Kind::SegmentTrack, control(left, control_width), None));
                let mut x = left;
                for (index, option) in setting.options.iter().enumerate() {
                    let width = self.segment_width(option.label.text());
                    parts.push(part(
                        Kind::Segment(row, index),
                        control(x, width),
                        Some(Target::Choice(row, index)),
                    ));
                    x += width;
                }
            }
            SettingKind::Pick => parts.push(part(
                Kind::Menu(row),
                control(left, control_width.min(width - padding * 2.0)),
                Some(Target::Menu(row)),
            )),
            SettingKind::List | SettingKind::Note => {
                let text = self.place_text(setting.place.as_deref().unwrap_or("keys"));
                parts.push(part(
                    Kind::Edit(text),
                    control(left, control_width),
                    Some(Target::Edit(row)),
                ));
            }
        }
        y + height + board::CARD_GAP
    }

    fn segment_width(&self, label: &str) -> f32 {
        (self.graphics.width(label, TextStyle::Body) + size::FIELD_PADDING_X * 2.0)
            .ceil()
            .max(size::CONTROL_HEIGHT)
    }

    /// 上の行のボタン(一覧・章をスキップ・終了)．右からそろえる
    fn top_buttons(&self) -> Vec<(Target, &str, Rect)> {
        let ui = &self.guide.ui;
        let mut buttons = vec![(Target::Contents, ui.list.as_str())];
        if self.next_chapter().is_some() {
            buttons.push((Target::SkipChapter, ui.skip_chapter.as_str()));
        }
        buttons.push((Target::Finish, ui.finish.as_str()));
        let mut right = board::WIDTH - board::PADDING + space::GROUP;
        let mut placed = Vec::new();
        for (target, label) in buttons.into_iter().rev() {
            let width = self.graphics.width(label, TextStyle::Caption).ceil() + space::GROUP * 2.0;
            right -= width;
            placed.push((
                target,
                label,
                Rect::new(right, space::WINDOW, width, board::TOP_HEIGHT),
            ));
        }
        placed.reverse();
        placed
    }

    /// 足元のボタン(戻る・次へ)
    fn foot_buttons(&self) -> Vec<(Target, &str, Rect)> {
        let y = board::HEIGHT - board::PADDING - size::CONTROL_HEIGHT;
        let mut right = board::WIDTH - board::PADDING;
        let mut placed = Vec::new();
        for (target, label) in [
            (Target::Next, self.next_label()),
            (Target::Back, self.guide.ui.back.as_str()),
        ] {
            let width = (self.graphics.width(label, TextStyle::Body)
                + size::BUTTON_PADDING_X * 2.0)
                .max(board::BUTTON_MIN_WIDTH)
                .ceil();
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
        let mut x = board::STAGE_WIDTH + board::PADDING;
        self.guide
            .chapter_pages(self.chapter())
            .map(|index| {
                let width = if index == self.page {
                    board::DOT_CURRENT_WIDTH
                } else {
                    board::DOT_SIZE
                };
                let rect = Rect::new(x, y, width, board::DOT_SIZE);
                x += width + board::DOT_GAP;
                (index, rect)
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

    /// 右側の押せるものと場所(ウィンドウの座標)
    pub(super) fn side_targets(&self) -> Vec<(Target, Rect)> {
        let layout = self.side_layout();
        let mut targets: Vec<(Target, Rect)> = layout
            .parts
            .iter()
            .filter_map(|part| Some((part.target?, self.placed(&layout, part.rect))))
            .collect();
        targets.extend(
            self.foot_buttons()
                .into_iter()
                .chain(self.top_buttons())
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
        canvas.set_opacity(1.0);
        canvas.text(
            layout.counter,
            &format!(
                "{}  {} / {}",
                self.guide.chapters[self.chapter()].name,
                self.page - range.start + 1,
                range.len()
            ),
            TextStyle::NavHeader,
            Color::from(palette.accent),
            TextLayout::LINE,
        );
        for (target, label, rect) in self.top_buttons() {
            self.paint_quiet(canvas, rect, label, self.state(target, now));
        }
        // 見出しから下は，ページを替えたときに下から浮かび上がらせる
        let fade = self.fade.value(now);
        let lift = (1.0 - fade) * space::GROUP;
        canvas.set_opacity(fade);
        canvas.translate(0.0, lift);
        canvas.text(
            layout.title,
            &self.broken(&page.title, TextStyle::Title, layout.title.width),
            TextStyle::Title,
            Color::from(palette.text),
            TextLayout::WRAP,
        );
        canvas.text(
            layout.body,
            &self.broken(
                &self.guide.plain(&page.body),
                TextStyle::Body,
                layout.body.width,
            ),
            TextStyle::Body,
            Color::from(palette.text_secondary),
            TextLayout::WRAP,
        );
        // フォーカスの印と枠線が左右で切れないように，group だけ広く切り抜く
        canvas.push_clip(Rect::new(
            layout.viewport.x - space::GROUP,
            layout.viewport.y,
            layout.viewport.width + space::GROUP * 2.0,
            layout.viewport.height,
        ));
        for part in &layout.parts {
            let rect = self.placed(&layout, part.rect);
            if rect.max_y() >= layout.viewport.y && rect.y <= layout.viewport.max_y() {
                self.paint_part(canvas, part, rect, now);
            }
        }
        if !self.ready() && !page.set.is_empty() {
            self.paint_loading(canvas, &layout, now);
        }
        canvas.pop_clip();
        canvas.translate(0.0, -lift);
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
        self.paint_foot(canvas, now);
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
                        shade::KEYCAP_OLD + self.hover_value(Target::Dot(index), now) / 2.0,
                    )
                };
                canvas.fill_round(rect, rect.height / 2.0, color);
                if self.state(Target::Dot(index), now).focus_visible {
                    paint::focus_ring(canvas, theme, rect, rect.height / 2.0);
                }
            }
        }
        for (target, label, rect) in buttons {
            let kind = if target == Target::Next {
                ButtonKind::Accent
            } else {
                ButtonKind::Standard
            };
            paint::button(canvas, theme, rect, label, kind, self.state(target, now));
        }
    }

    /// 背景の無い文字だけのボタン(ポインターを載せると背景を付ける)
    pub(super) fn paint_quiet(
        &self,
        canvas: &mut dyn Canvas,
        rect: Rect,
        label: &str,
        state: State,
    ) {
        let theme = &self.theme;
        let palette = &theme.palette;
        let fill = if state.pressed {
            Color::from(palette.nav_pressed)
        } else {
            Color::from(palette.nav_hover).with_alpha(state.hover)
        };
        canvas.fill_round(rect, size::CONTROL_RADIUS, fill);
        canvas.text(
            rect,
            label,
            TextStyle::Caption,
            Color::from(palette.text_secondary).mix(Color::from(palette.text), state.hover),
            TextLayout::CENTER,
        );
        if state.focus_visible {
            paint::focus_ring(canvas, theme, rect, size::CONTROL_RADIUS);
        }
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
                Some(self.value(&name) == Some(json!(option.value)))
            })
            .unwrap_or(false)
            // カスタムテーマを使っているあいだは，どのテーマも選んでいない
            && !(self.row_name(row).as_deref() == Some("theme") && self.uses_custom_theme())
    }

    fn uses_custom_theme(&self) -> bool {
        self.model
            .as_ref()
            .is_some_and(|model| self.values.keeps_custom_theme(model))
    }

    fn paint_part(&self, canvas: &mut dyn Canvas, part: &Part, rect: Rect, now: f64) {
        let theme = &self.theme;
        let palette = &theme.palette;
        let padding = board::CARD_PADDING;
        let text_color = Color::from(palette.text);
        let secondary = Color::from(palette.text_secondary);
        let state = part
            .target
            .map_or(State::enabled(), |target| self.state(target, now));
        let line = |canvas: &mut dyn Canvas, rect: Rect, text: &str, style, color, layout| {
            canvas.text(rect, text, style, color, layout);
        };
        match &part.kind {
            Kind::Quick | Kind::AddInput => {
                let (name, note) = self.action_texts(&part.kind);
                let fill =
                    Color::from(palette.accent).mix(Color::from(palette.accent_hover), state.hover);
                canvas.fill_round(rect, board::CARD_RADIUS, fill);
                let inner = Rect::new(
                    rect.x + padding,
                    rect.y + padding,
                    rect.width - padding * 2.0,
                    LINE,
                );
                let color = Color::from(palette.accent_text);
                line(
                    canvas,
                    inner,
                    name,
                    TextStyle::Section,
                    color,
                    TextLayout::LINE,
                );
                let top = inner.max_y() + space::STACK;
                line(
                    canvas,
                    Rect::new(inner.x, top, inner.width, rect.max_y() - top),
                    &self.broken(note, TextStyle::Caption, inner.width),
                    TextStyle::Caption,
                    color,
                    TextLayout::WRAP,
                );
                self.ring(canvas, rect, board::CARD_RADIUS, state);
            }
            Kind::Overview(index) => {
                let item = &self.guide.overview[*index];
                let badge = board::CHECK_SIZE;
                let circle = Rect::new(rect.x, rect.y + (rect.height - badge) / 2.0, badge, badge);
                canvas.fill_round(circle, badge / 2.0, Color::from(palette.accent));
                line(
                    canvas,
                    circle,
                    &(index + 1).to_string(),
                    TextStyle::NavHeader,
                    Color::from(palette.accent_text),
                    TextLayout::CENTER,
                );
                let x = circle.max_x() + space::GROUP;
                let label = Rect::new(x, rect.y, rect.max_x() - x, rect.height);
                line(
                    canvas,
                    label,
                    &item.label,
                    TextStyle::Body,
                    text_color,
                    TextLayout::LINE,
                );
                line(
                    canvas,
                    label,
                    &item.note,
                    TextStyle::Caption,
                    secondary,
                    TextLayout::TRAILING,
                );
            }
            Kind::Chapter(chapter) => self.paint_chapter(canvas, rect, *chapter, state),
            Kind::Card(row, index) => self.paint_card(canvas, rect, *row, *index, state),
            Kind::Theme(row, index) => self.paint_theme(canvas, rect, *row, *index, state),
            Kind::Row(row) => {
                self.card(canvas, rect, false, State::enabled());
                let label = self
                    .row_name(*row)
                    .and_then(|name| self.guide.settings.get(&name))
                    .map_or("", |setting| setting.label.as_str());
                // 名前の幅は，同じ行の部品の左まで
                let layout = self.side_layout();
                let control = layout
                    .parts
                    .iter()
                    .skip_while(|other| other.kind != Kind::Row(*row))
                    .nth(1)
                    .map(|control| self.placed(&layout, control.rect));
                let stacked = control.is_some_and(|control| control.y > rect.y + padding + LINE);
                let right = match control {
                    Some(control) if !stacked => control.x - board::CARD_GAP,
                    _ => rect.max_x() - padding,
                };
                let width = (right - rect.x - padding).max(0.0);
                let height = if stacked {
                    LINE
                } else {
                    canvas.wrapped_height(label, TextStyle::Body, width)
                };
                let top = if stacked {
                    rect.y + padding
                } else {
                    rect.y + (rect.height - height) / 2.0
                };
                line(
                    canvas,
                    Rect::new(rect.x + padding, top, width, height + space::FINE),
                    label,
                    TextStyle::Body,
                    text_color,
                    TextLayout::WRAP,
                );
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
                let label = self.row_name(*row).and_then(|name| {
                    let current = self.value(&name);
                    self.guide
                        .settings
                        .get(&name)?
                        .options
                        .iter()
                        .find(|option| current.as_ref() == Some(&json!(option.value)))
                        .map(|option| option.label.text())
                });
                let open = self.menu.as_ref().is_some_and(|menu| menu.row == *row);
                paint::dropdown(canvas, theme, rect, label.unwrap_or_default(), open, state);
            }
            Kind::SegmentTrack => {
                canvas.fill_round(
                    rect,
                    size::CONTROL_RADIUS,
                    Color::from(palette.text).with_alpha(shade::CARD_IDLE),
                );
            }
            Kind::Segment(row, index) => {
                let label = self
                    .row_name(*row)
                    .and_then(|name| self.guide.settings.get(&name))
                    .and_then(|setting| setting.options.get(*index))
                    .map_or("", |option| option.label.text());
                paint::segment(
                    canvas,
                    theme,
                    rect,
                    label,
                    self.is_chosen(*row, *index),
                    state,
                );
            }
            Kind::Edit(text) => {
                line(
                    canvas,
                    rect,
                    text,
                    TextStyle::Caption,
                    Color::from(palette.accent).mix(Color::from(palette.accent_hover), state.hover),
                    TextLayout::LINE,
                );
                self.ring(canvas, rect, size::CONTROL_RADIUS, state);
            }
            Kind::Details => {
                let glyph = if self.details_open {
                    theme.glyphs.chevron_down
                } else {
                    theme.glyphs.chevron_right
                };
                let icon = Rect::new(rect.x, rect.y, size::CHEVRON_SIZE, rect.height);
                line(
                    canvas,
                    icon,
                    glyph,
                    TextStyle::IconSmall,
                    secondary,
                    TextLayout::CENTER,
                );
                let x = icon.max_x() + space::GROUP;
                let count = self.current_page().more.len();
                line(
                    canvas,
                    Rect::new(x, rect.y, rect.max_x() - x, rect.height),
                    &format!("{} ({count})", self.guide.ui.details),
                    TextStyle::Body,
                    secondary.mix(text_color, state.hover),
                    TextLayout::LINE,
                );
                self.ring(canvas, rect, size::CONTROL_RADIUS, state);
            }
            Kind::Note(text) => {
                canvas.fill_rect(
                    Rect::new(rect.x, rect.y, size::NAV_INDICATOR_WIDTH, rect.height),
                    Color::from(palette.card_stroke),
                );
                line(
                    canvas,
                    Rect::new(
                        rect.x + padding,
                        rect.y,
                        rect.width - padding,
                        rect.height + space::FINE,
                    ),
                    text,
                    TextStyle::Caption,
                    secondary,
                    TextLayout::WRAP,
                );
            }
            Kind::Heading(text) => line(
                canvas,
                rect,
                text,
                TextStyle::NavHeader,
                secondary,
                TextLayout::LINE,
            ),
            Kind::Operation(index) => self.paint_operation(canvas, rect, *index),
            Kind::Related(index) => {
                let title = self
                    .current_page()
                    .see
                    .get(*index)
                    .and_then(|id| self.guide.page_index(id))
                    .map_or("", |page| self.guide.pages[page].title.as_str());
                let fill =
                    Color::from(palette.accent).with_alpha(shade::CARD_SELECTED * state.hover);
                canvas.fill_round(rect, rect.height / 2.0, fill);
                canvas.stroke_round(
                    rect,
                    rect.height / 2.0,
                    part::STROKE,
                    Color::from(palette.control_stroke),
                );
                line(
                    canvas,
                    rect,
                    title,
                    TextStyle::Caption,
                    Color::from(palette.accent),
                    TextLayout::CENTER,
                );
                self.ring(canvas, rect, rect.height / 2.0, state);
            }
        }
    }

    fn paint_chapter(&self, canvas: &mut dyn Canvas, rect: Rect, chapter: usize, state: State) {
        let palette = &self.theme.palette;
        let padding = board::CARD_PADDING;
        self.card(canvas, rect, false, state);
        let mark = Rect::new(
            rect.x + padding,
            rect.y + (rect.height - board::CHAPTER_MARK_HEIGHT) / 2.0,
            board::CHAPTER_MARK_WIDTH,
            board::CHAPTER_MARK_HEIGHT,
        );
        let item = &self.guide.chapters[chapter];
        canvas.fill_round(
            mark,
            part::TAG_RADIUS,
            Color::from(stage::colors(&item.color).disc),
        );
        let range = self.guide.chapter_pages(chapter);
        let note = if range.clone().all(|page| self.seen.contains(&page)) {
            self.guide.ui.seen.clone()
        } else {
            format!("{} {}", range.len(), self.guide.ui.pages)
        };
        let x = mark.max_x() + space::GROUP;
        let label = Rect::new(x, rect.y, rect.max_x() - padding - x, rect.height);
        // 名前と「閲覧済み」が 1 行に並ぶよう，2 段にする
        let half = label.height / 2.0;
        canvas.text(
            Rect::new(
                label.x,
                label.y + space::INSET,
                label.width,
                half - space::INSET,
            ),
            &item.name,
            TextStyle::NavHeader,
            Color::from(palette.text),
            TextLayout::LINE,
        );
        canvas.text(
            Rect::new(label.x, label.y + half, label.width, half - space::INSET),
            &note,
            TextStyle::Caption,
            Color::from(palette.text_secondary),
            TextLayout::LINE,
        );
        self.ring(canvas, rect, board::CARD_RADIUS, state);
    }

    fn paint_card(
        &self,
        canvas: &mut dyn Canvas,
        rect: Rect,
        row: usize,
        index: usize,
        state: State,
    ) {
        let theme = &self.theme;
        let palette = &theme.palette;
        let padding = board::CARD_PADDING;
        let Some(name) = self.row_name(row) else {
            return;
        };
        let Some(option) = self
            .guide
            .settings
            .get(&name)
            .and_then(|setting| setting.options.get(index))
        else {
            return;
        };
        let selected = self.is_chosen(row, index);
        self.card(canvas, rect, selected, state);
        let circle = Rect::new(
            rect.x + padding,
            rect.y + (rect.height - board::CHECK_SIZE) / 2.0,
            board::CHECK_SIZE,
            board::CHECK_SIZE,
        );
        paint::radio(
            canvas,
            theme,
            circle,
            selected,
            State {
                focus_visible: false,
                ..state
            },
        );
        let x = circle.max_x() + board::CARD_GAP;
        let line = Rect::new(x, rect.y + padding, rect.max_x() - padding - x, LINE);
        canvas.text(
            line,
            option.label.text(),
            TextStyle::Section,
            Color::from(palette.text),
            TextLayout::LINE,
        );
        // 勧めるキーがあるときは，製品の既定ではなく，それに印を付ける
        let ui = &self.guide.ui;
        let mark = match self.recommended_switch.filter(|_| name == values::SWITCH) {
            Some(switch) => (option.value == switch).then_some(&ui.is_recommended),
            None => self
                .model
                .as_ref()
                .is_some_and(|model| {
                    Values::default_value(model, &name) == Some(json!(option.value))
                })
                .then_some(&ui.is_default),
        };
        if let Some(mark) = mark {
            canvas.text(
                line,
                mark,
                TextStyle::Caption,
                Color::from(palette.text_secondary),
                TextLayout::TRAILING,
            );
        }
        if let Some(note) = &option.note {
            canvas.text(
                Rect::new(x, line.max_y() + space::FINE, line.width, NOTE_LINE),
                note,
                TextStyle::Caption,
                Color::from(palette.text_secondary),
                TextLayout::LINE,
            );
        }
        self.ring(canvas, rect, board::CARD_RADIUS, state);
    }

    /// テーマのカード．そのテーマの背景・文字・選択の色を小さく並べた見本と名前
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
        let swatch = Rect::new(
            rect.x + space::INSET,
            rect.y + space::INSET,
            rect.width - space::INSET * 2.0,
            board::THEME_SAMPLE_HEIGHT,
        );
        let radius = if colors.is_rounded() {
            part::ROW_RADIUS
        } else {
            0.0
        };
        canvas.fill_round(
            swatch,
            radius,
            stage::ui_color(colors.surface).with_alpha(1.0),
        );
        let dot = board::DOT_SIZE;
        let text = stage::ui_color(colors.text).with_alpha(shade::SWATCH_TEXT);
        let bars = [
            (board::THEME_SAMPLE_WIDTH, text),
            (
                swatch.width - space::GROUP * 2.0,
                stage::ui_color(colors.selection),
            ),
            (board::THEME_SAMPLE_WIDTH * 0.75, text),
        ];
        let total = dot * bars.len() as f32 + space::STACK * (bars.len() - 1) as f32;
        let mut y = swatch.y + (swatch.height - total) / 2.0;
        for (width, color) in bars {
            canvas.fill_round(
                Rect::new(swatch.x + space::GROUP, y, width, dot),
                if colors.is_rounded() { dot / 2.0 } else { 0.0 },
                color,
            );
            y += dot + space::STACK;
        }
        canvas.stroke_round(
            swatch,
            radius,
            part::STROKE,
            stage::ui_color(colors.frame).with_alpha(shade::SWATCH_FRAME),
        );
        canvas.text(
            Rect::new(rect.x, swatch.max_y() + space::STACK, rect.width, NOTE_LINE),
            option.label.text(),
            TextStyle::Caption,
            Color::from(theme.palette.text),
            TextLayout::CENTER,
        );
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

    /// 操作の 1 行(キーキャップと働き)
    fn paint_operation(&self, canvas: &mut dyn Canvas, rect: Rect, index: usize) {
        let palette = &self.theme.palette;
        let Some(operation) = self.current_page().ops.get(index) else {
            return;
        };
        let height = NOTE_LINE + part::TAG_PADDING_Y * 2.0;
        let y = rect.y + (rect.height - height) / 2.0;
        let mut x = rect.x;
        for (position, key) in operation.key.split('+').enumerate() {
            if position > 0 {
                x += space::INLINE;
            }
            let label = self.guide.key_label(key, values::SWITCH_SEPARATE);
            let width = canvas.width(label, TextStyle::NavHeader).ceil() + space::GROUP * 2.0;
            let cap = Rect::new(x, y, width, height);
            canvas.fill_round(cap, part::TAG_RADIUS, Color::from(palette.control));
            canvas.stroke_round(
                cap,
                part::TAG_RADIUS,
                part::STROKE,
                Color::from(palette.control_stroke),
            );
            canvas.text(
                cap,
                label,
                TextStyle::NavHeader,
                Color::from(palette.text),
                TextLayout::CENTER,
            );
            x = cap.max_x();
        }
        // キーの列の幅をそろえ，長い組み合わせのときだけ右へずらす
        let left = (rect.x + board::KEY_WIDTH).max(x) + space::GROUP;
        canvas.text(
            Rect::new(left, rect.y, rect.max_x() - left, rect.height),
            &operation.text,
            TextStyle::Body,
            Color::from(palette.text),
            TextLayout::LINE,
        );
        canvas.fill_rect(
            Rect::new(
                rect.x,
                rect.max_y() - part::STROKE,
                rect.width,
                part::STROKE,
            ),
            Color::from(palette.card_stroke),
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
