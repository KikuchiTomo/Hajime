//! 描いた場面を PNG に書き出す(見本の画像．デバッグビルドだけ)．WIC のビットマップに Direct2D で描いて符号化する

use super::render::{Renderer, TextMeasure};
use crate::scene::Scene;
use std::path::Path;
use windows::Win32::Foundation::GENERIC_WRITE;
use windows::Win32::Graphics::Direct2D::Common::{
    D2D1_ALPHA_MODE_PREMULTIPLIED, D2D1_PIXEL_FORMAT,
};
use windows::Win32::Graphics::Direct2D::D2D1_RENDER_TARGET_PROPERTIES;
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::Win32::Graphics::Imaging::{
    CLSID_WICImagingFactory, GUID_ContainerFormatPng, GUID_WICPixelFormat32bppPBGRA, IWICBitmap,
    IWICImagingFactory, WICBitmapCacheOnLoad, WICBitmapEncoderNoCache,
};
use windows::Win32::System::Com::StructuredStorage::IPropertyBag2;
use windows::Win32::System::Com::{
    CoCreateInstance, CoInitializeEx, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED,
};
use windows_core::{Result, HSTRING};

const BASE_DPI: f32 = 96.0;

pub struct Writer {
    imaging: IWICImagingFactory,
}

impl Writer {
    pub fn new() -> Result<Self> {
        // SAFETY: このスレッドで COM を使う前に 1 度だけ呼ぶ
        let _ = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
        // SAFETY: WIC の工場を作る
        let imaging: IWICImagingFactory =
            unsafe { CoCreateInstance(&CLSID_WICImagingFactory, None, CLSCTX_INPROC_SERVER)? };
        Ok(Self { imaging })
    }

    /// pixels の大きさの WIC のビットマップに draw で描き，PNG に書き出す
    pub fn write_bitmap(
        &self,
        pixels: (u32, u32),
        path: &Path,
        draw: impl FnOnce(&IWICBitmap, &D2D1_RENDER_TARGET_PROPERTIES) -> Result<()>,
    ) -> Result<()> {
        let scale = tokens::size::snapshot::SCALE;
        let (width, height) = pixels;
        // SAFETY: 大きさと形式は定まった値
        let bitmap: IWICBitmap = unsafe {
            self.imaging.CreateBitmap(
                width,
                height,
                &GUID_WICPixelFormat32bppPBGRA,
                WICBitmapCacheOnLoad,
            )?
        };
        let properties = D2D1_RENDER_TARGET_PROPERTIES {
            pixelFormat: D2D1_PIXEL_FORMAT {
                format: DXGI_FORMAT_B8G8R8A8_UNORM,
                alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED,
            },
            dpiX: BASE_DPI * scale,
            dpiY: BASE_DPI * scale,
            ..Default::default()
        };
        draw(&bitmap, &properties)?;
        encode_png(&self.imaging, &bitmap, pixels, path)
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
        let width = (scene.width * scale).ceil() as u32;
        let height = (scene.height * scale).ceil() as u32;
        self.write_bitmap((width, height), path, |bitmap, properties| {
            // SAFETY: bitmap は作ったばかりの WIC のビットマップ
            let target = unsafe {
                renderer
                    .factory()
                    .CreateWicBitmapRenderTarget(bitmap, properties)?
            };
            // SAFETY: BeginDraw と EndDraw を対にする
            unsafe { target.BeginDraw() };
            let painted = renderer.paint(&target, scene, measure, scale, 1.0);
            // SAFETY: 同上
            unsafe { target.EndDraw(None, None)? };
            painted
        })
    }
}

fn encode_png(
    imaging: &IWICImagingFactory,
    bitmap: &IWICBitmap,
    (width, height): (u32, u32),
    path: &Path,
) -> Result<()> {
    // SAFETY: WIC の部品を順に作って書く．どれも呼び出しのあいだ有効
    unsafe {
        let stream = imaging.CreateStream()?;
        stream.InitializeFromFilename(&HSTRING::from(path.as_os_str()), GENERIC_WRITE.0)?;
        let encoder = imaging.CreateEncoder(&GUID_ContainerFormatPng, std::ptr::null())?;
        encoder.Initialize(&stream, WICBitmapEncoderNoCache)?;
        let mut frame = None;
        let mut options: Option<IPropertyBag2> = None;
        encoder.CreateNewFrame(&mut frame, &mut options)?;
        let frame = frame.ok_or_else(windows_core::Error::empty)?;
        frame.Initialize(options.as_ref())?;
        frame.SetSize(width, height)?;
        let mut format = GUID_WICPixelFormat32bppPBGRA;
        frame.SetPixelFormat(&mut format)?;
        frame.WriteSource(bitmap, std::ptr::null())?;
        frame.Commit()?;
        encoder.Commit()?;
    }
    Ok(())
}
