//! 入力位置のウィンドウ(Wayland の zwp_input_popup_surface_v2)に貼る，候補ウィンドウと同じ画像を作る．
//! 場面と描く層は候補ウィンドウ(candidate-ui)のものをそのまま使い，ウィンドウはアドオンの C++(src/waylandpopup.cpp)が持つ(ADR 0012)．
//!
//! ここは Fcitx 5 のプロセスの中で動く．描く層で panic が起きても Fcitx 5 を落とさないよう，
//! 呼び出しはすべて guard で受け止め，起きたらこの機能を止める(アドオンは Fcitx 5 の候補の一覧に出す)

#![forbid(unsafe_code)]

use crate::ui::Arrival;
use ipc::PointerTarget;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::{Path, PathBuf};

#[cfg(feature = "popup")]
use candidate_ui::popup::{Popup, Shown};
#[cfg(feature = "popup")]
use ipc::UiCommand;
#[cfg(feature = "popup")]
use std::time::Instant;

/// 配布物の書体のフォルダ(エンジンの実行ファイルの隣．/usr/lib/hajime-ime/fonts)
const FONT_DIRECTORY: &str = "fonts";

/// 描いた画像(画素は B・G・R・A の 4 バイト．乗算済みのアルファ)
#[derive(Debug, Default)]
pub struct Picture {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
    /// 候補のウィンドウの本体(論理ピクセルの x・y・幅・高さ)
    pub body: (i32, i32, i32, i32),
}

/// render の結果
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Rendered {
    /// 出すものが無い
    Hidden,
    /// 前に描いた画像と同じ
    Unchanged,
    /// 描いた(Panel::picture で取り出す)
    Picture,
}

/// デスクトップの外観
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Appearance {
    pub dark: bool,
    pub high_contrast: bool,
    /// アクセントカラー(赤・緑・青)
    pub accent: Option<(u8, u8, u8)>,
}

#[derive(Default)]
enum State {
    /// まだ描く層を作っていない(初めて使うときに作る)
    #[default]
    Idle,
    #[cfg(feature = "popup")]
    Ready(Box<Popup>),
    /// 描く層を作れなかったか，描く途中で panic が起きた．もう使わない
    Failed,
}

/// 入力位置のウィンドウの中身
pub struct Panel {
    #[cfg_attr(not(feature = "popup"), allow(dead_code))]
    fonts: PathBuf,
    state: State,
    appearance: Appearance,
    /// デスクトップのアニメーション効果がオフか
    #[cfg_attr(not(feature = "popup"), allow(dead_code))]
    reduce_motion: bool,
    picture: Picture,
    /// 最後に描いた分岐図が，候補と先の枝を左へ出しているか．エンジンに知らせたものと違えば知らせる
    mirrored: bool,
    reported_mirrored: bool,
}

impl Panel {
    /// engine はエンジンの実行ファイル．配布物の書体は，その隣の fonts から読む
    pub fn new(engine: Option<&Path>) -> Self {
        Self {
            fonts: engine
                .and_then(Path::parent)
                .map(|directory| directory.join(FONT_DIRECTORY))
                .unwrap_or_else(|| PathBuf::from(FONT_DIRECTORY)),
            state: State::Idle,
            appearance: Appearance::default(),
            reduce_motion: false,
            picture: Picture::default(),
            mirrored: false,
            reported_mirrored: false,
        }
    }

    /// action を動かす．panic が起きたら受け止めてこの機能を止め，fallback を返す
    fn guard<T>(&mut self, fallback: T, action: impl FnOnce(&mut Self) -> T) -> T {
        match catch_unwind(AssertUnwindSafe(|| action(self))) {
            Ok(value) => value,
            Err(_) => {
                self.fail();
                fallback
            }
        }
    }

    /// この機能を止める．途中まで変えた描く層は，片付けの途中でまた panic が起きないよう，片付けずに手放す
    fn fail(&mut self) {
        let _ = std::mem::ManuallyDrop::new(std::mem::replace(&mut self.state, State::Failed));
        self.picture = Picture::default();
    }

    /// 入力位置のウィンドウに描けるか(描く層を作れて，失敗していない)．初めて呼んだときに描く層を作る
    pub fn supported(&mut self) -> bool {
        self.guard(false, |panel| {
            if matches!(panel.state, State::Idle) {
                panel.state = panel.start();
            }
            !matches!(panel.state, State::Failed | State::Idle)
        })
    }

    #[cfg(feature = "popup")]
    fn start(&self) -> State {
        match Popup::new(&self.fonts) {
            Some(mut popup) => {
                popup.set_appearance(
                    self.appearance.dark,
                    self.appearance.high_contrast,
                    self.appearance.accent,
                );
                popup.set_reduce_motion(self.reduce_motion);
                State::Ready(Box::new(popup))
            }
            None => State::Failed,
        }
    }

    #[cfg(not(feature = "popup"))]
    fn start(&self) -> State {
        State::Failed
    }

    pub fn set_appearance(&mut self, appearance: Appearance) {
        self.appearance = appearance;
        self.guard((), |panel| {
            #[cfg(feature = "popup")]
            if let State::Ready(popup) = &mut panel.state {
                popup.set_appearance(appearance.dark, appearance.high_contrast, appearance.accent);
            }
            #[cfg(not(feature = "popup"))]
            let _ = panel;
        });
    }

    /// デスクトップのアニメーション効果がオフなら，ウィンドウの動き(大きさの変化・重ね変わり・フェード)を出さない
    pub fn set_reduce_motion(&mut self, reduce_motion: bool) {
        self.reduce_motion = reduce_motion;
        self.guard((), |panel| {
            #[cfg(feature = "popup")]
            if let State::Ready(popup) = &mut panel.state {
                popup.set_reduce_motion(reduce_motion);
            }
            #[cfg(not(feature = "popup"))]
            let _ = panel;
        });
    }

    /// エンジンから届いた知らせを当てる
    pub fn apply(&mut self, arrivals: Vec<Arrival>) {
        self.guard((), |panel| {
            #[cfg(feature = "popup")]
            if let State::Ready(popup) = &mut panel.state {
                let now = Instant::now();
                for arrival in arrivals {
                    match arrival {
                        Arrival::Command(command) => {
                            let command = *command;
                            // つなぎ直したエンジンは，枝の向きを覚えていない
                            if matches!(command, UiCommand::Hello { .. }) {
                                panel.reported_mirrored = false;
                            }
                            popup.apply(command, now);
                        }
                        Arrival::Disconnected => popup.clear(),
                    }
                }
            }
            #[cfg(not(feature = "popup"))]
            let _ = (panel, arrivals);
        });
    }

    /// 今の中身を scale 倍の画素に描く．force なら前と同じ画像でも描き直す
    pub fn render(&mut self, scale: u32, force: bool) -> Rendered {
        self.guard(Rendered::Hidden, |panel| {
            #[cfg(feature = "popup")]
            if let State::Ready(popup) = &mut panel.state {
                let shown = popup.render(scale, force, Instant::now());
                panel.mirrored = popup.mirrored();
                return match shown {
                    Shown::Hidden => Rendered::Hidden,
                    Shown::Unchanged => Rendered::Unchanged,
                    Shown::Picture(picture) => {
                        panel.picture = Picture {
                            width: picture.width,
                            height: picture.height,
                            pixels: picture.pixels,
                            body: picture.body,
                        };
                        Rendered::Picture
                    }
                };
            }
            #[cfg(not(feature = "popup"))]
            let _ = (panel, scale, force);
            Rendered::Hidden
        })
    }

    /// 最後に描いた画像(render が Picture を返したあとに読む)
    pub fn picture(&self) -> &Picture {
        &self.picture
    }

    /// 最後に描いた画像の (x, y)(論理ピクセル)を押したときの対象
    pub fn target_at(&mut self, x: f32, y: f32) -> Option<PointerTarget> {
        self.guard(None, |panel| {
            #[cfg(feature = "popup")]
            if let State::Ready(popup) = &panel.state {
                return popup.target_at(x, y);
            }
            #[cfg(not(feature = "popup"))]
            let _ = (panel, x, y);
            None
        })
    }

    /// 今の中身をスクリーンリーダーに読み上げてもらう文．前に返した文と同じか，読み上げるものが無ければ None
    pub fn announcement(&mut self) -> Option<String> {
        self.guard(None, |panel| {
            #[cfg(feature = "popup")]
            if let State::Ready(popup) = &mut panel.state {
                return popup.announcement();
            }
            #[cfg(not(feature = "popup"))]
            let _ = panel;
            None
        })
    }

    /// 次に render を呼び直してもらうまでの時間(ミリ秒)．動いている途中なら 1 フレーム，モード表示なら消し始めるまで．要らなければ None
    pub fn expires_after(&mut self) -> Option<u32> {
        self.guard(None, |panel| {
            #[cfg(feature = "popup")]
            if let State::Ready(popup) = &panel.state {
                return popup
                    .expires_after(Instant::now())
                    .map(|duration| u32::try_from(duration.as_millis()).unwrap_or(u32::MAX));
            }
            #[cfg(not(feature = "popup"))]
            let _ = panel;
            None
        })
    }

    /// 分岐図の向きがエンジンに知らせたものから変わっていたら，知らせる向きを返す(知らせたことにする)
    pub fn take_mirrored_change(&mut self) -> Option<bool> {
        if self.mirrored == self.reported_mirrored {
            return None;
        }
        self.reported_mirrored = self.mirrored;
        Some(self.mirrored)
    }
}

#[cfg(test)]
#[cfg(feature = "popup")]
mod tests {
    use super::*;

    fn command(json: serde_json::Value) -> Arrival {
        Arrival::Command(Box::new(serde_json::from_value(json).unwrap()))
    }

    fn candidates() -> Arrival {
        command(serde_json::json!({
            "type": "showCandidates",
            "list": {
                "variants": [],
                "entries": [{"text": "仮名"}, {"text": "かな", "annotation": "入力のまま"}],
                "selectedEntry": 0,
                "focus": "candidate",
                "position": 1,
                "total": 2,
            },
        }))
    }

    #[test]
    fn 候補の一覧を画素に描き_押した位置の候補を返し_消すと隠す() {
        let mut panel = Panel::new(None);
        assert!(panel.supported());
        // 動き(一覧を出した瞬間のフェード)があると，同じ中身でも描き直す．ここでは止めておく
        panel.set_reduce_motion(true);
        assert_eq!(panel.render(1, false), Rendered::Hidden);
        panel.apply(vec![candidates()]);
        assert_eq!(panel.render(1, false), Rendered::Picture);
        let picture = panel.picture();
        assert_eq!(
            picture.pixels.len(),
            picture.width as usize * picture.height as usize * 4
        );
        let (x, y, width, height) = picture.body;
        // 本体の中を上から順に押していくと，はじめに 1 つ目の候補に当たる
        let middle = x as f32 + width as f32 / 2.0;
        let hit = (0..height)
            .find_map(|offset| panel.target_at(middle, (y + offset) as f32))
            .unwrap();
        assert_eq!(hit, PointerTarget::Entry { index: 0 });
        assert_eq!(panel.render(1, false), Rendered::Unchanged);
        panel.apply(vec![Arrival::Disconnected]);
        assert_eq!(panel.render(1, false), Rendered::Hidden);
    }

    #[test]
    fn 入力中の読みは_候補の上に帯として描き_候補の押せる位置を下げる() {
        let mut panel = Panel::new(None);
        assert!(panel.supported());
        panel.set_reduce_motion(true);
        panel.apply(vec![candidates()]);
        assert_eq!(panel.render(1, false), Rendered::Picture);
        let (x, y, width, height) = panel.picture().body;
        let middle = x as f32 + width as f32 / 2.0;
        let first = |panel: &mut Panel, top: i32, height: i32| {
            (0..height)
                .find(|offset| panel.target_at(middle, (top + offset) as f32).is_some())
                .unwrap()
        };
        let alone = first(&mut panel, y, height);
        let picture_height = panel.picture().height;
        panel.apply(vec![command(serde_json::json!({
            "type": "showReading",
            "reading": "かな",
        }))]);
        assert_eq!(panel.render(1, false), Rendered::Picture);
        let (_, top, _, taller) = panel.picture().body;
        // 本体は帯と候補のウィンドウを合わせた範囲．1 つ目の候補は帯の分だけ下にある
        assert_eq!(top, y);
        assert!(taller > height);
        assert!(panel.picture().height > picture_height);
        let moved = first(&mut panel, top, taller);
        assert_eq!(moved - alone, taller - height);
        // 候補を消しても読みの帯は残り，読みを消すと隠す
        panel.apply(vec![command(serde_json::json!({"type": "hide"}))]);
        assert_eq!(panel.render(1, false), Rendered::Picture);
        panel.apply(vec![command(serde_json::json!({"type": "showReading"}))]);
        assert_eq!(panel.render(1, false), Rendered::Hidden);
    }

    #[test]
    fn panic_が起きたら受け止めて_この入力欄への表示を止める() {
        let mut panel = Panel::new(None);
        assert!(panel.supported());
        let hook = std::panic::take_hook();
        std::panic::set_hook(Box::new(|_| {}));
        let value = panel.guard(1, |_| panic!("描く層の中で失敗した"));
        std::panic::set_hook(hook);
        assert_eq!(value, 1);
        assert!(!panel.supported());
        panel.apply(vec![candidates()]);
        assert_eq!(panel.render(1, false), Rendered::Hidden);
    }
}
