#![forbid(unsafe_code)]

//! 設定の画面の外観の見本(Windows の app/preview.rs と同じ役)．候補ウィンドウと同じ描き方で，見本の候補のウィンドウを cairo の描き先に描く

use super::preview_plan::{self, Plan};
use super::render::{Renderer, Result, TextMeasure};
use crate::theme::ResolvedTheme;
use linux_ui::cairo::Context;

pub use super::preview_plan::{Placement, Shown};

pub struct Preview {
    renderer: Renderer,
}

impl Preview {
    pub fn new() -> Result<Self> {
        Ok(Self {
            renderer: Renderer::new()?,
        })
    }

    /// shown を測る書体(パレットはマスの大きさに合わせた書体．パレットのウィンドウと同じ)
    fn measure_for(
        &self,
        shown: Shown,
        theme: &ResolvedTheme,
        font_size: f32,
    ) -> Result<std::rc::Rc<TextMeasure>> {
        match shown {
            Shown::Palette(panel) => {
                let fonts =
                    crate::palette::layout::Fonts::new(crate::palette::layout::cell_size(panel));
                self.renderer.measure_with(theme, font_size, &fonts.all())
            }
            _ => self.renderer.measure(theme, font_size),
        }
    }

    /// shown を等倍で描いたときの大きさ(96dpi のピクセル．置き方が TopLeft・Fit のとき)
    pub fn size(&self, theme: &ResolvedTheme, font_size: f32, shown: Shown) -> Result<(f32, f32)> {
        let measure = self.measure_for(shown, theme, font_size)?;
        let scene = preview_plan::scene(shown, theme, font_size, &*measure);
        let zoom = preview_plan::zoom(shown);
        Ok((scene.width * zoom, scene.height * zoom))
    }

    /// context の rect(左・上・右・下．デバイスのピクセル)に，候補のウィンドウ shown を描く．scale は画面の DPI の倍率．
    /// 見本が rect より大きければ見本ごと縮める(macOS の ScaledPreview と同じ)
    #[allow(clippy::too_many_arguments)]
    pub fn paint(
        &self,
        context: &Context,
        rect: (i32, i32, i32, i32),
        theme: &ResolvedTheme,
        font_size: f32,
        dark: bool,
        scale: f32,
        shown: Shown,
        placement: Placement,
    ) -> Result<()> {
        let measure = self.measure_for(shown, theme, font_size)?;
        let scene = preview_plan::scene(shown, theme, font_size, &*measure);
        // パレットは設定の倍率を DPI の倍率に掛けて，全体をまとめて拡大・縮小する(パレットのウィンドウと同じ)
        let scale = scale * preview_plan::zoom(shown);
        let Some(Plan {
            scene,
            scale,
            left,
            top,
            width,
            height,
        }) = preview_plan::plan(scene, theme, dark, scale, placement, rect)
        else {
            return Ok(());
        };
        // 見本を置く場所の外には描かない(Windows は描き先をその場所に結び付ける)
        context.save();
        context.new_path();
        context.rectangle(
            f64::from(left),
            f64::from(top),
            f64::from(width),
            f64::from(height),
        );
        context.clip();
        context.translate(f64::from(left), f64::from(top));
        let painted = self
            .renderer
            .paint_over(context, &scene, &measure, scale, 1.0);
        context.restore();
        painted
    }
}
