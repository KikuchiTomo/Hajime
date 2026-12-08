#![forbid(unsafe_code)]

//! 描いた場面を PNG に書き出す(見本の画像．デバッグビルドだけ)

use super::render::{Renderer, Result, TextMeasure};
use crate::scene::Scene;
use linux_ui::cairo::ImageSurface;
use std::path::Path;

pub struct Writer;

impl Writer {
    pub fn new() -> Result<Self> {
        Ok(Self)
    }

    /// scene を PNG に書き出す
    pub fn write(
        &self,
        renderer: &Renderer,
        scene: &Scene,
        measure: &TextMeasure,
        path: &Path,
    ) -> Result<()> {
        // 2 倍で描き，1 ドットの線がデバイスのピクセルにそろうかを確かめられるようにする
        let scale = tokens::size::snapshot::SCALE;
        let surface = ImageSurface::new(
            (scene.width * scale).ceil() as u32,
            (scene.height * scale).ceil() as u32,
        )?;
        renderer.paint(&surface.context()?, scene, measure, scale, 1.0)?;
        surface.write_png(path)
    }
}
