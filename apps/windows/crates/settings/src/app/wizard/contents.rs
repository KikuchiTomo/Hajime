#![forbid(unsafe_code)]

//! 「一覧」: すべての章とページを 4 列に並べ，見たページにチェックを付ける

use super::super::paint::{self, ButtonKind, Canvas, Measure, TextLayout, TextStyle};
use super::super::theme::Color;
use super::*;

const COLUMNS: usize = 4;

/// 一覧の 1 行
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum Line {
    Chapter(usize),
    Page(usize),
}

impl Wizard {
    pub(super) fn close_button(&self) -> Rect {
        let width = (self.graphics.width(&self.guide.ui.close, TextStyle::Body)
            + size::BUTTON_PADDING_X * 2.0)
            .ceil();
        Rect::new(
            board::WIDTH - board::PADDING - width,
            board::PADDING,
            width,
            size::CONTROL_HEIGHT,
        )
    }

    /// 章の途中で列を分けないように並べる．収まらない列が出るなら行を詰める
    pub(super) fn contents_lines(&self) -> Vec<(Line, Rect)> {
        let top = board::PADDING + size::CONTROL_HEIGHT + space::GROUP;
        let height = board::HEIGHT - board::PADDING - top;
        let gap = space::GROUP;
        let width =
            (board::WIDTH - board::PADDING * 2.0 - gap * (COLUMNS - 1) as f32) / COLUMNS as f32;
        let line = board::CONTENTS_LINE_HEIGHT;
        let mut placed = Vec::new();
        let (mut column, mut y) = (0, 0.0);
        for chapter in 0..self.guide.chapters.len() {
            let pages = self.guide.chapter_pages(chapter);
            let block = line * (pages.len() + 1) as f32;
            if y > 0.0 && y + block > height && column + 1 < COLUMNS {
                column += 1;
                y = 0.0;
            }
            let x = board::PADDING + column as f32 * (width + gap);
            let lines = std::iter::once(Line::Chapter(chapter)).chain(pages.map(Line::Page));
            for item in lines {
                placed.push((item, Rect::new(x, top + y, width, line)));
                y += line;
            }
            y += gap;
        }
        placed
    }

    pub(super) fn paint_contents(&self, canvas: &mut dyn Canvas, now: f64) {
        let palette = &self.theme.palette;
        canvas.set_opacity(1.0);
        canvas.fill_rect(
            Rect::new(0.0, 0.0, board::WIDTH, board::HEIGHT),
            self.background(),
        );
        let close = self.close_button();
        canvas.text(
            Rect::new(board::PADDING, close.y, close.x, close.height),
            &self.guide.ui.list,
            TextStyle::Subtitle,
            Color::from(palette.text),
            TextLayout::LINE,
        );
        paint::button(
            canvas,
            &self.theme,
            close,
            &self.guide.ui.close,
            ButtonKind::Standard,
            self.state(Target::CloseContents, now),
        );
        for (line, rect) in self.contents_lines() {
            match line {
                Line::Chapter(chapter) => canvas.text(
                    rect,
                    &self.guide.chapters[chapter].name,
                    TextStyle::NavHeader,
                    Color::from(palette.accent),
                    TextLayout::LINE,
                ),
                Line::Page(page) => {
                    let state = self.state(Target::ContentsPage(page), now);
                    let is_current = page == self.page;
                    let fill = if is_current {
                        Color::from(palette.nav_selected)
                    } else {
                        Color::from(palette.nav_hover).with_alpha(state.hover)
                    };
                    canvas.fill_round(rect, size::CONTROL_RADIUS, fill);
                    let mark = Rect::new(
                        rect.x + space::INSET,
                        rect.y,
                        size::CHEVRON_SIZE,
                        rect.height,
                    );
                    if self.seen.contains(&page) {
                        canvas.text(
                            mark,
                            self.theme.glyphs.check,
                            TextStyle::IconSmall,
                            Color::from(palette.accent),
                            TextLayout::CENTER,
                        );
                    }
                    let x = mark.max_x() + space::INLINE;
                    canvas.text(
                        Rect::new(x, rect.y, rect.max_x() - x, rect.height),
                        &self.guide.pages[page].title,
                        TextStyle::Caption,
                        Color::from(palette.text),
                        TextLayout::LINE,
                    );
                    if state.focus_visible {
                        paint::focus_ring(canvas, &self.theme, rect, size::CONTROL_RADIUS);
                    }
                }
            }
        }
    }
}
