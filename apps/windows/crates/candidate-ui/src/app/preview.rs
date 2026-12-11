//! 設定の画面の外観の見本(macOS の ThemePreview)．候補ウィンドウと同じ描き方で，見本の分岐図を描く．
//! 設定の画面(hajime-settings)が GDI の画面の中に描けるよう，DC に結び付ける Direct2D の描き先を使う

use super::preview_plan::{self, Plan};
use super::render::Renderer;
use crate::theme::ResolvedTheme;
use windows::Win32::Foundation::RECT;
use windows::Win32::Graphics::Direct2D::Common::{D2D1_ALPHA_MODE_IGNORE, D2D1_PIXEL_FORMAT};
use windows::Win32::Graphics::Direct2D::{
    ID2D1DCRenderTarget, ID2D1RenderTarget, D2D1_FEATURE_LEVEL_DEFAULT,
    D2D1_RENDER_TARGET_PROPERTIES, D2D1_RENDER_TARGET_TYPE_DEFAULT,
    D2D1_RENDER_TARGET_USAGE_GDI_COMPATIBLE,
};
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::Win32::Graphics::Gdi::HDC;
use windows_core::{Interface, Result};

const BASE_DPI: f32 = 96.0;

pub use super::preview_plan::{Placement, Shown};

pub struct Preview {
    renderer: Renderer,
    target: ID2D1DCRenderTarget,
}

impl Preview {
    pub fn new() -> Result<Self> {
        let renderer = Renderer::new()?;
        let properties = D2D1_RENDER_TARGET_PROPERTIES {
            r#type: D2D1_RENDER_TARGET_TYPE_DEFAULT,
            pixelFormat: D2D1_PIXEL_FORMAT {
                format: DXGI_FORMAT_B8G8R8A8_UNORM,
                alphaMode: D2D1_ALPHA_MODE_IGNORE,
            },
            dpiX: BASE_DPI,
            dpiY: BASE_DPI,
            usage: D2D1_RENDER_TARGET_USAGE_GDI_COMPATIBLE,
            minLevel: D2D1_FEATURE_LEVEL_DEFAULT,
        };
        // SAFETY: properties は呼び出しのあいだ有効
        let target = unsafe { renderer.factory().CreateDCRenderTarget(&properties)? };
        Ok(Self { renderer, target })
    }

    /// shown を測る書体(パレットはマスの大きさに合わせた書体．パレットのウィンドウと同じ)
    fn measure_for(
        &self,
        shown: Shown,
        theme: &ResolvedTheme,
        font_size: f32,
    ) -> Result<std::rc::Rc<super::render::TextMeasure>> {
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

    /// hdc の rect(デバイスのピクセル)に，候補のウィンドウ shown を描く．scale は画面の DPI の倍率．
    /// 見本が rect より大きければ見本ごと縮める(macOS の ScaledPreview と同じ)
    #[allow(clippy::too_many_arguments)]
    pub fn paint(
        &self,
        hdc: HDC,
        rect: RECT,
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
            scale: shown,
            left,
            top,
            width,
            height,
        }) = preview_plan::plan(
            scene,
            theme,
            dark,
            scale,
            placement,
            (rect.left, rect.top, rect.right, rect.bottom),
        )
        else {
            return Ok(());
        };
        let bound = RECT {
            left,
            top,
            right: left + width,
            bottom: top + height,
        };
        let target: ID2D1RenderTarget = self.target.cast()?;
        // SAFETY: hdc は描いている途中の DC．BeginDraw と EndDraw を対にする
        unsafe {
            self.target.BindDC(hdc, &bound)?;
            target.SetDpi(BASE_DPI * shown, BASE_DPI * shown);
            target.BeginDraw();
        }
        let painted = self.renderer.paint(&target, &scene, &measure, shown, 1.0);
        // SAFETY: 同上
        unsafe { target.EndDraw(None, None)? };
        painted
    }
}
