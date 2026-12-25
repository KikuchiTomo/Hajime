#![forbid(unsafe_code)]

//! 設定の部品の文字を，舞台の書体(LINE Seed JP)で測り，描く包み．書体に無い字(アイコン・矢印・絵文字)を含む文は，元の描き方に任せる

use super::glyph::{Face, Faces};
use crate::app::paint::{
    Affine, Align, Arc, Canvas, Measure, Outline, Picture, Sprite, SpriteSheet, TextLayout,
    TextStyle,
};
use crate::app::theme::Color;
use crate::layout::Rect;
use std::rc::Rc;

/// 行の高さ(字の大きさの倍率)
const LINE: f32 = 1.42;

fn font(faces: &Faces, style: TextStyle) -> Option<(&Face, f32)> {
    Some(match style {
        TextStyle::Title => (&faces.heavy, 27.0),
        TextStyle::Heading => (&faces.heavy, 18.0),
        TextStyle::Section | TextStyle::Body => (&faces.bold, 14.0),
        TextStyle::Caption | TextStyle::NavHeader => (&faces.bold, 12.0),
        _ => return None,
    })
}

fn advance(face: &Face, text: &str, size: f32) -> Option<f32> {
    text.chars()
        .map(|character| face.glyph(character).map(|glyph| glyph.advance * size))
        .sum()
}

/// 測る側(置き場所を決めるときに使う)
pub struct Ruler<'a> {
    pub faces: Rc<Faces>,
    pub other: &'a dyn Measure,
}

fn width(faces: &Faces, other: &(impl Measure + ?Sized), text: &str, style: TextStyle) -> f32 {
    font(faces, style)
        .and_then(|(face, size)| advance(face, text, size))
        .unwrap_or_else(|| other.width(text, style))
}

/// 幅に収まる所で折り返した行
fn rows(
    faces: &Faces,
    other: &(impl Measure + ?Sized),
    text: &str,
    style: TextStyle,
    limit: f32,
) -> Vec<String> {
    text.split('\n')
        .flat_map(|line| {
            let mut rows = vec![String::new()];
            for character in line.chars() {
                let last = rows.last_mut().map(|row| {
                    row.push(character);
                    width(faces, other, row, style) > limit && row.chars().count() > 1
                });
                if last == Some(true) {
                    if let Some(row) = rows.last_mut() {
                        row.pop();
                    }
                    rows.push(character.to_string());
                }
            }
            rows
        })
        .collect()
}

fn height(
    faces: &Faces,
    other: &(impl Measure + ?Sized),
    text: &str,
    style: TextStyle,
    limit: f32,
) -> f32 {
    match font(faces, style) {
        Some((_, size)) => {
            rows(faces, other, text, style, limit).len() as f32 * (size * LINE).ceil()
        }
        None => other.wrapped_height(text, style, limit),
    }
}

impl Measure for Ruler<'_> {
    fn width(&self, text: &str, style: TextStyle) -> f32 {
        width(&self.faces, self.other, text, style)
    }

    fn wrapped_height(&self, text: &str, style: TextStyle, limit: f32) -> f32 {
        height(&self.faces, self.other, text, style, limit)
    }

    fn baseline(&self, text: &str, style: TextStyle) -> f32 {
        self.other.baseline(text, style)
    }
}

/// 描く側
pub struct Lettering<'a> {
    pub inner: &'a mut dyn Canvas,
    pub faces: Rc<Faces>,
}

impl Measure for Lettering<'_> {
    fn width(&self, text: &str, style: TextStyle) -> f32 {
        width(&self.faces, &*self.inner, text, style)
    }

    fn wrapped_height(&self, text: &str, style: TextStyle, limit: f32) -> f32 {
        height(&self.faces, &*self.inner, text, style, limit)
    }

    fn baseline(&self, text: &str, style: TextStyle) -> f32 {
        self.inner.baseline(text, style)
    }
}

impl Canvas for Lettering<'_> {
    fn text(&mut self, rect: Rect, text: &str, style: TextStyle, color: Color, layout: TextLayout) {
        let faces = Rc::clone(&self.faces);
        let Some((face, size)) =
            font(&faces, style).filter(|(face, size)| advance(face, text, *size).is_some())
        else {
            self.inner.text(rect, text, style, color, layout);
            return;
        };
        let pitch = (size * LINE).ceil();
        let lines = if layout.wrap {
            rows(&faces, &*self.inner, text, style, rect.width)
        } else {
            let mut line = text.to_string();
            if width(&faces, &*self.inner, &line, style) > rect.width + 0.5 {
                // はみ出したら「…」にする(「…」が書体に無くても，点を 3 つ並べる)
                while !line.is_empty()
                    && width(&faces, &*self.inner, &format!("{line}..."), style) > rect.width
                {
                    line.pop();
                }
                line.push_str("...");
            }
            vec![line]
        };
        let top = if layout.center {
            rect.y + (rect.height - pitch * lines.len() as f32) / 2.0
        } else {
            rect.y
        };
        for (index, line) in lines.iter().enumerate() {
            let wide = advance(face, line, size).unwrap_or(0.0);
            let mut x = match layout.align {
                Align::Leading => rect.x,
                Align::Center => rect.x + (rect.width - wide) / 2.0,
                Align::Trailing => rect.max_x() - wide,
            };
            let base = top + (index as f32 + 0.5) * pitch + face.middle() * size;
            for character in line.chars() {
                if let Some(glyph) = face.glyph(character) {
                    self.inner
                        .fill_outline(&glyph.outline, Affine::placed(x, base, size), color);
                    x += glyph.advance * size;
                }
            }
        }
    }

    fn fill_outline(&mut self, outline: &Outline, place: Affine, color: Color) {
        self.inner.fill_outline(outline, place, color);
    }
    fn stroke_line(&mut self, points: &[(f32, f32)], width: f32, color: Color) {
        self.inner.stroke_line(points, width, color);
    }
    fn draw_sprites(&mut self, sheet: &SpriteSheet, sprites: &[Sprite]) {
        self.inner.draw_sprites(sheet, sprites);
    }
    fn fill_outline_picture(
        &mut self,
        outline: &Outline,
        place: Affine,
        picture: &Picture,
        area: Rect,
    ) {
        self.inner
            .fill_outline_picture(outline, place, picture, area);
    }
    fn fill_picture(&mut self, picture: &Picture, area: Rect, shape: Option<&[(f32, f32)]>) {
        self.inner.fill_picture(picture, area, shape);
    }
    fn push_scale(&mut self, x: f32, y: f32, scale: f32) {
        self.inner.push_scale(x, y, scale);
    }
    fn pop_scale(&mut self) {
        self.inner.pop_scale();
    }
    fn fill_rect(&mut self, rect: Rect, color: Color) {
        self.inner.fill_rect(rect, color);
    }
    fn fill_round(&mut self, rect: Rect, radius: f32, color: Color) {
        self.inner.fill_round(rect, radius, color);
    }
    fn stroke_round(&mut self, rect: Rect, radius: f32, width: f32, color: Color) {
        self.inner.stroke_round(rect, radius, width, color);
    }
    fn arc(&mut self, arc: Arc, color: Color) {
        self.inner.arc(arc, color);
    }
    fn preview(&mut self, rect: Rect) {
        self.inner.preview(rect);
    }
    fn preview_at(&mut self, slot: usize, x: f32, y: f32) {
        self.inner.preview_at(slot, x, y);
    }
    fn radial_glow(&mut self, area: Rect, x: f32, y: f32, radius: f32, color: Color) {
        self.inner.radial_glow(area, x, y, radius, color);
    }
    fn push_clip(&mut self, rect: Rect) {
        self.inner.push_clip(rect);
    }
    fn pop_clip(&mut self) {
        self.inner.pop_clip();
    }
    fn translate(&mut self, dx: f32, dy: f32) {
        self.inner.translate(dx, dy);
    }
    fn set_opacity(&mut self, opacity: f32) {
        self.inner.set_opacity(opacity);
    }
}
