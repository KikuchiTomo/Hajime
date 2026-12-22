#![forbid(unsafe_code)]

//! 「試し入力」: 舞台に打つ欄を出し，利用者がふだんどおり Hajime IME で打って試す．
//! 欄は OS の標準の部品なので，入力メソッドは，ほかのアプリの入力欄と同じ道筋で働く．
//! 打った文字は読まず，どこにも書かない．欄を閉じるときに消す

use super::*;

/// 欄の書体(設定の画面の欄と同じ)
const FACE: &str = "Yu Gothic UI";
const FIELD_ID: u16 = 1;

pub(super) struct Trial {
    field: Option<Window>,
    font: Option<ffi::Font>,
    brush: edit::Brush,
}

impl Trial {
    pub fn new(theme: &Theme) -> Self {
        Self {
            field: None,
            font: ffi::Font::new(FACE, theme.px(board::FIELD_FONT_SIZE)),
            brush: edit::Brush::new(theme.palette.control),
        }
    }

    /// 見た目か DPI が変わったので，書体と背景を作り直す．欄は，次に開くときに新しい書体で作る
    pub fn renewed(old: &mut Trial, theme: &Theme) -> Self {
        if let Some(field) = old.field.take() {
            ffi::destroy(field);
        }
        Self::new(theme)
    }

    pub fn is_open(&self) -> bool {
        self.field.is_some()
    }
}

impl Wizard {
    /// 打つ欄の場所(枠の中の，文字の場所)
    pub(super) fn trial_rect(&self) -> Rect {
        Rect::new(
            board::STAGE_PADDING,
            board::FIELD_ROOMY_TOP,
            board::STAGE_WIDTH - board::STAGE_PADDING * 2.0,
            board::FIELD_HEIGHT,
        )
    }

    pub(super) fn start_trial(&mut self) {
        // 基本の設定で選んだ値はまだ書いていないので，書いてから試す
        if !self.save() {
            self.play = Play::Watch;
            return;
        }
        if let Some(font) = &self.trial.font {
            self.trial.field = edit::create(self.window, FIELD_ID, "", font);
        }
        self.place_trial();
        if let Some(field) = self.trial.field {
            ffi::show(field, true);
            ffi::focus(field);
        }
    }

    pub(super) fn place_trial(&mut self) {
        let Some(field) = self.trial.field else {
            // 欄を作り直したときは，見る見方に戻す
            if self.play == Play::Try {
                self.play = Play::Watch;
                self.restart();
            }
            return;
        };
        let rect = self.trial_rect();
        let height = board::FIELD_FONT_SIZE + space::GROUP * 2.0;
        ffi::place(
            field,
            self.theme.px(rect.x + board::CARD_PADDING),
            self.theme.px(rect.y + (rect.height - height) / 2.0),
            self.theme.px(rect.width - board::CARD_PADDING * 2.0),
            self.theme.px(height),
        );
    }

    /// 欄を消す(打った文字も一緒に消える)
    pub(super) fn leave_trial(&mut self) {
        if let Some(field) = self.trial.field.take() {
            ffi::focus(self.window);
            ffi::destroy(field);
        }
    }

    pub(super) fn tab_from_trial(&mut self, backward: bool) {
        self.focus = Target::Play(Play::Try);
        self.move_focus(backward);
        ffi::focus(self.window);
        self.show_focus();
    }

    /// 欄の文字と背景の色
    pub(super) fn color_trial(&self, context: usize) -> isize {
        let palette = &self.theme.palette;
        edit::color_field(context, palette.text, palette.control);
        self.trial.brush.handle()
    }
}
