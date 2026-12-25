#![forbid(unsafe_code)]

//! 候補ウィンドウと同じ画像(候補の一覧・分岐図・案内・モード表示)を，ウィンドウを持たずに画素に描く．
//!
//! Wayland では，ほかのアプリの入力位置に自分のウィンドウを置けるのは入力メソッドだけなので，候補ウィンドウのプロセスはウィンドウを出せない．
//! Fcitx 5 のアドオンが，入力メソッドのインターフェースで作った入力位置のウィンドウ(zwp_input_popup_surface_v2)にこの画像を貼る(ADR 0012)．
//! 置く場所はコンポジターが決めるので，ここは中身(場面)と画素だけを作る．
//!
//! 候補ウィンドウのプロセス(app)と違うところ:
//! - 語の意味の吹き出しは別のウィンドウにできないので，候補のウィンドウと 1 枚の画像にする(見本の画像と同じ並べ方)
//! - 出し始めのフェード・ウィンドウの大きさの動き・重ね変わりはしない(キーのたびに 1 回だけ描く)
//!   ただし分岐図の枝が小さくなったときの保ち方(R-17．app::shrink)は同じに使い，縮め始める時刻は expires_after で描き直してもらう
//! - 修飾キーを押し続けて出す案内は出さない．続く語句の予測は，候補を出していないあいだだけこのウィンドウに出す
//! - 入力中の読み(R-31)は別のウィンドウにできないので，画像のいちばん上に帯として描く(下の候補・予測とは隙間を空け，重ねない)．
//!   コンポジターは画像を入力位置の行の下に置くので，読みの帯も行の下に出る．出す・消すときの濃さの動きはしない

use crate::announce::{self, Announcer};
use crate::app::render::Renderer;
use crate::app::shrink::{Shrink, Wake};
use crate::app::steady::Steady;
use crate::motion;
use crate::scene::{self, Frame, Look, Scene, Surround};
use crate::strings;
use crate::theme::{ResolvedTheme, SystemLook};
use ipc::{PointerTarget, Presentation, UiCommand, PROTOCOL_VERSION};
use linux_ui::cairo::ImageSurface;
use std::path::Path;
use std::time::{Duration, Instant};

/// 描く画像の画素の数の上限(幅 × 高さ)．中身が壊れていて場面が極端に大きくなっても，この大きさを超える画像は作らない
const MAXIMUM_PIXELS: u64 = 4096 * 4096;
/// 画面の拡大率の上限(整数倍)
const MAXIMUM_SCALE: u32 = 4;
/// 入力位置の行と候補のウィンドウの本体のあいだに空ける隙間(候補ウィンドウのプロセスがウィンドウを置くときと同じ)
const ANCHOR_GAP: f32 = 2.0;
/// 動いているあいだに描き直してもらう間隔(60 フレーム毎秒．候補ウィンドウの FRAME_MILLISECONDS と同じ)
const FRAME: Duration = Duration::from_millis(16);

enum Content {
    Hidden,
    /// 一覧と分岐図は大きいので箱に入れる
    Candidates(Box<ipc::CandidateList>),
    BranchMap(Box<ipc::BranchMap>),
    Note(ipc::Note),
    /// モード表示の文字と，出しておく期限
    Mode(String, Instant),
}

/// 描いた画像．画素は 1 行が width × 4 バイト(B・G・R・A．乗算済みのアルファ)で，Wayland の ARGB8888 と同じ並び
#[derive(Debug, Clone, PartialEq)]
pub struct Picture {
    /// 画素の数(論理ピクセルの大きさに scale を掛けたもの)
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
    /// 候補のウィンドウの本体(影と吹き出しを除いた部分)．論理ピクセルの (x, y, 幅, 高さ)．押せる範囲にする
    pub body: (i32, i32, i32, i32),
}

/// render の結果
#[derive(Debug, Clone, PartialEq)]
pub enum Shown {
    /// 出すものが無い(ウィンドウを隠す)
    Hidden,
    /// 前に描いた画像と同じ(貼り直さない)
    Unchanged,
    Picture(Picture),
}

pub struct Popup {
    renderer: Renderer,
    presentation: Presentation,
    content: Content,
    /// 打っているあいだの続く語句の予測．候補・知らせ・モード表示を出していないあいだだけ，このウィンドウに出す
    /// (候補ウィンドウは別のウィンドウを入力中の文字の右に出すが，入力位置のウィンドウは 1 つで，置く場所はコンポジターが決める)
    prediction: Option<ipc::Prediction>,
    /// 入力中の読み(R-31)．画像のいちばん上に帯として描く．候補を消す指示では消えず，showReading で出し入れする
    reading: Option<String>,
    /// 分岐図で同じ文節を選んでいるあいだ，ウィンドウの幅を狭めない
    steady: Steady,
    /// 分岐図の枝が小さくなったときに，大きいほうの大きさと位置を保つ覚え書き(R-17)．
    /// 判定は候補ウィンドウと同じ(app::shrink)．縮め始める時刻に描き直してもらうため，次にすることも持つ
    shrink: Shrink,
    shrink_wake: Wake,
    look: SystemLook,
    /// 最後に描いた場面と拡大率．同じものは描き直さない
    drawn: Option<(Scene, u32)>,
    /// 同じ文を続けて読み上げさせない
    announcer: Announcer,
    /// 動き(候補ウィンドウの App と同じ決まり．motion.rs)．アニメーション効果がオフなら動かさない
    reduce_motion: bool,
    /// 候補の一覧を出した瞬間は第 1 候補と選んでいる候補だけを濃く描き，残りを濃くしていく．その始まり
    rest: Option<Instant>,
    /// 一覧の大きさが変わる途中と，最後に出した一覧の大きさ(影を足す前)
    resize: Option<motion::Resize>,
    shown_size: Option<(f32, f32)>,
    /// 選んでいるものが同じまま中身が変わった(あとから届いた候補)．次に描くときに，前の画像の上に重ねて濃くしていく
    arrived: bool,
    crossfade: Option<(Scene, Instant)>,
    /// 語の意味の吹き出しの場所(場面の座標)と，選んでいる候補に付いて滑っている途中
    bubble_at: Option<(f32, f32)>,
    bubble_glide: Option<motion::Resize>,
}

impl Popup {
    /// fonts は配布物の書体のフォルダ(/usr/lib/hajime-ime/fonts)
    pub fn new(fonts: &Path) -> Option<Self> {
        Some(Self {
            renderer: Renderer::with_fonts(fonts).ok()?,
            presentation: Presentation {
                theme: String::new(),
                font_size: f64::from(tokens::size::candidate::FONT_SIZE),
                mode_indicator_milliseconds: tokens::motion::mode_indicator::VISIBLE as u32,
                custom_theme: None,
                branch_shrink_delay_milliseconds: None,
            },
            content: Content::Hidden,
            prediction: None,
            reading: None,
            steady: Steady::default(),
            shrink: Shrink::default(),
            shrink_wake: Wake::None,
            look: SystemLook::default(),
            drawn: None,
            announcer: Announcer::default(),
            reduce_motion: false,
            rest: None,
            resize: None,
            shown_size: None,
            arrived: false,
            crossfade: None,
            bubble_at: None,
            bubble_glide: None,
        })
    }

    /// デスクトップの外観(ライト・ダーク，コントラストを上げる設定，アクセントカラーの赤・緑・青)．
    /// すりガラスの背景は使えない(背景は自分で塗る)
    pub fn set_appearance(
        &mut self,
        dark: bool,
        increase_contrast: bool,
        accent: Option<(u8, u8, u8)>,
    ) {
        self.look = SystemLook {
            dark,
            accent: accent.map(|(red, green, blue)| tokens::Rgb { red, green, blue }),
            increase_contrast,
            backdrop: false,
        };
    }

    /// デスクトップのアニメーション効果がオフか．オフなら，大きさも中身もすぐ替える
    pub fn set_reduce_motion(&mut self, reduce_motion: bool) {
        self.reduce_motion = reduce_motion;
        if reduce_motion {
            self.stop_motion();
        }
    }

    fn stop_motion(&mut self) {
        self.rest = None;
        self.resize = None;
        self.arrived = false;
        self.crossfade = None;
        self.bubble_glide = None;
    }

    /// 動いている途中か(描き直しを続けてもらう)
    fn animating(&self, now: Instant) -> bool {
        self.rest.is_some()
            || self.resize.is_some()
            || self.arrived
            || self.crossfade.is_some()
            || self.bubble_glide.is_some()
            || self.shrink.is_gliding()
            || matches!(&self.content, Content::Mode(_, until) if now >= *until)
    }

    /// エンジンの指示を当てる(app の App::apply と同じ扱い)．ウィンドウの位置(anchor・Move)はコンポジターが決めるので見ない．
    /// 手書き・パレットは，このウィンドウには出さない(hajime-candidate-ui のウィンドウが出す)
    pub fn apply(&mut self, command: UiCommand, now: Instant) {
        match command {
            UiCommand::Hello { protocol_version } => {
                if protocol_version != PROTOCOL_VERSION {
                    self.content = Content::Hidden;
                }
            }
            UiCommand::SetPresentation { presentation } => self.presentation = presentation,
            UiCommand::ShowCandidates { list, .. } => {
                let was_list =
                    matches!(self.content, Content::Candidates(_) | Content::BranchMap(_));
                if !self.reduce_motion {
                    self.arrived = matches!(&self.content, Content::Candidates(shown) if motion::arrived_list(shown, &list));
                    // 一覧を出した瞬間は，残りの候補を薄くしておいて濃くしていく
                    if !was_list {
                        self.rest = Some(now);
                    }
                }
                self.content = Content::Candidates(Box::new(list));
            }
            UiCommand::ShowBranchMap { map, .. } => {
                // 操作があった．変換を始め直したときは，保った大きさを捨てる
                self.shrink.arrived(map.conversion_id, now);
                self.steady.show(&map);
                self.content = Content::BranchMap(Box::new(map));
            }
            UiCommand::ShowNote { note, .. } => self.content = Content::Note(note),
            UiCommand::ShowMode { mode, label, .. } => {
                let visible =
                    Duration::from_millis(u64::from(self.presentation.mode_indicator_milliseconds));
                self.content = Content::Mode(
                    label.unwrap_or_else(|| strings::mode(mode).to_string()),
                    now + visible,
                );
            }
            // 候補と知らせを消す．モード表示は残し，出しておく時間が過ぎたら消す(app と同じ)
            UiCommand::Hide => {
                if !matches!(self.content, Content::Mode(..)) {
                    self.content = Content::Hidden;
                }
            }
            UiCommand::ShowPrediction { prediction, .. } => self.prediction = prediction,
            UiCommand::ShowReading { reading, .. } => {
                // モード表示は消すときに画像の全体を薄くする．読みの帯を一緒に薄くしないよう，読みを出すときはモード表示を先に消す
                // (読みが出るのは打ち始めたあとで，モードを切り替えた知らせの役目は済んでいる)
                if reading.is_some() && matches!(self.content, Content::Mode(..)) {
                    self.content = Content::Hidden;
                }
                self.reading = reading;
            }
            UiCommand::ShowHandwriting { .. }
            | UiCommand::HideHandwriting
            | UiCommand::ShowPalette { .. }
            | UiCommand::HidePalette
            | UiCommand::SelectMode { .. }
            | UiCommand::Announce { .. }
            | UiCommand::Move { .. } => {}
        }
        if !matches!(self.content, Content::BranchMap(_)) {
            self.steady.reset();
            self.shrink.reset();
            self.shrink_wake = Wake::None;
        }
        // ウィンドウを動かすのは候補の一覧だけ．分岐図は，大きさも中身もその瞬間に替える(動いているあいだは候補を読めないため)．
        // 語の意味の吹き出しは，どちらでも選んでいる候補に付いて滑らせる
        if !matches!(self.content, Content::Candidates(_)) {
            let glide = self.bubble_glide;
            self.stop_motion();
            self.bubble_glide = glide;
            self.shown_size = None;
        }
    }

    /// エンジンとの接続が切れた．出しているものを消す
    pub fn clear(&mut self) {
        self.content = Content::Hidden;
        self.prediction = None;
        self.reading = None;
        self.steady.reset();
        self.shrink.reset();
        self.shrink_wake = Wake::None;
        self.announcer.reset();
        self.stop_motion();
        self.shown_size = None;
        self.bubble_at = None;
    }

    /// 今の中身をスクリーンリーダーに読み上げてもらう文(候補ウィンドウと同じ文: 選んでいる候補・注目している文節・案内・予測)．
    /// 前に返した文と同じか，読み上げるものが無ければ None．何も出していなければ，次に同じ文でも読み上げ直す
    pub fn announcement(&mut self) -> Option<String> {
        let text = match &self.content {
            Content::Candidates(list) => announce::candidates(list),
            Content::BranchMap(map) => announce::branch_map(map),
            Content::Note(note) => Some(note.text.clone()),
            Content::Mode(..) => None,
            Content::Hidden => match &self.prediction {
                Some(prediction) => Some(strings::prediction(&format!(
                    "{}{}",
                    prediction.typed, prediction.completion
                ))),
                None => {
                    self.announcer.reset();
                    None
                }
            },
        };
        text.as_ref()?;
        self.announcer.next(text)
    }

    /// 次に render を呼び直してもらうまでの時間．動いている途中なら 1 フレーム，モード表示を出しているなら消し始めるまで
    pub fn expires_after(&self, now: Instant) -> Option<Duration> {
        if self.animating(now) {
            return Some(FRAME);
        }
        // 小さくなった枝を保っているあいだは，縮め始める時刻に描き直してもらう
        if let Wake::After(wait) = self.shrink_wake {
            return Some(wait);
        }
        match &self.content {
            Content::Mode(_, until) => Some(until.saturating_duration_since(now)),
            _ => None,
        }
    }

    /// モード表示の濃さ．出しておく時間が過ぎたら薄くしていき，消えたら None
    fn mode_opacity(&self, until: Instant, now: Instant) -> Option<f32> {
        if now < until {
            return Some(1.0);
        }
        if self.reduce_motion {
            return None;
        }
        let total = Duration::from_secs_f32(tokens::motion::mode_indicator::FADE / 1000.0);
        let done = now.duration_since(until).as_secs_f32() / total.as_secs_f32();
        // ease-out で薄くする
        (done < 1.0).then(|| (1.0 - done).powi(2))
    }

    /// 最後に描いた分岐図が，候補と先の枝を左へ出しているか(エンジンに知らせて，矢印キーを表示の向きに効かせる)
    pub fn mirrored(&self) -> bool {
        matches!(self.content, Content::BranchMap(_))
            && self.drawn.as_ref().is_some_and(|(scene, _)| scene.mirrored)
    }

    /// 最後に描いた画像の (x, y)(論理ピクセル)を押したときの対象
    pub fn target_at(&self, x: f32, y: f32) -> Option<PointerTarget> {
        self.drawn.as_ref()?.0.target_at(x, y)
    }

    /// 今の中身を scale 倍(画面の拡大率)の画素に描く．force なら，前と同じ画像でも描き直す(ウィンドウを隠したあとに出し直すとき)
    pub fn render(&mut self, scale: u32, force: bool, now: Instant) -> Shown {
        let opacity = match &self.content {
            Content::Mode(_, until) => self.mode_opacity(*until, now),
            _ => Some(1.0),
        };
        let Some(opacity) = opacity else {
            self.content = Content::Hidden;
            return self.render(scale, force, now);
        };
        let scale = scale.clamp(1, MAXIMUM_SCALE);
        let Some(scene) = self.scene(scale, now) else {
            self.drawn = None;
            self.stop_motion();
            self.shown_size = None;
            self.bubble_at = None;
            return Shown::Hidden;
        };
        // あとから届いた中身は，前の画像の上に重ねて濃くしていく
        if std::mem::take(&mut self.arrived) {
            self.crossfade = self.drawn.as_ref().map(|(shown, _)| (shown.clone(), now));
        }
        if self
            .crossfade
            .as_ref()
            .is_some_and(|(_, start)| now.duration_since(*start) >= motion::crossfade_duration())
        {
            self.crossfade = None;
        }
        let below = self
            .crossfade
            .as_ref()
            .map(|(shown, start)| (shown.clone(), motion::crossfade_opacity(*start, now)));
        let steady = below.is_none() && opacity >= 1.0;
        if !force && steady && self.drawn.as_ref() == Some(&(scene.clone(), scale)) {
            return Shown::Unchanged;
        }
        match self.paint(&scene, scale, below.as_ref(), opacity) {
            Some(picture) => {
                // 重ね変わりの途中と薄くしている途中の画像は，次のフレームで描き直すので「同じ画像」の見分けには使わない．
                // 押した場所の対象と分岐図の向きは，いつも今の場面で答える
                self.drawn = Some((scene, if steady { scale } else { 0 }));
                Shown::Picture(picture)
            }
            None => {
                self.drawn = None;
                Shown::Hidden
            }
        }
    }

    fn theme(&self) -> ResolvedTheme {
        ResolvedTheme::resolve(
            &self.presentation.theme,
            self.presentation.custom_theme.as_ref(),
            &self.look,
        )
    }

    /// 今の中身の場面．入力中の読みを出しているなら，その帯をいちばん上に置き，下に候補・予測などの場面を隙間を空けて置く
    /// (読みだけなら帯だけ)．出すものが無ければ None
    fn scene(&mut self, scale: u32, now: Instant) -> Option<Scene> {
        let content = self.content_scene(scale, now);
        let Some(reading) = &self.reading else {
            return content;
        };
        let theme = self.theme();
        let font_size = self.presentation.font_size as f32;
        let measure = self.renderer.measure(&theme, font_size).ok()?;
        let look = Look {
            pixel_scale: scale as f32,
            ..Look::new(&theme, font_size)
        };
        let strip = scene::surround(
            scene::reading(reading, &look, &measure),
            &theme,
            Surround::Shadow,
        );
        // 候補のウィンドウと同じく，影のための上の余白は入力位置の行との隙間の分だけ残す
        let margin = strip.body.y;
        let strip = raised(strip, (margin - ANCHOR_GAP).max(0.0));
        Some(match content {
            Some(content) => stacked(strip, content, tokens::size::reading::GAP),
            None => strip,
        })
    }

    /// 候補・分岐図・案内・モード表示・予測の場面(影と，語の意味の吹き出しを含む)．出すものが無ければ None
    fn content_scene(&mut self, scale: u32, now: Instant) -> Option<Scene> {
        let theme = self.theme();
        let font_size = self.presentation.font_size as f32;
        let measure = self.renderer.measure(&theme, font_size).ok()?;
        // 一覧の残りの候補の濃さ
        let rest_opacity = match self.rest {
            Some(start) => {
                let total =
                    Duration::from_secs_f32(tokens::motion::candidate_rest::FADE_IN / 1000.0);
                let done = now.duration_since(start).as_secs_f32() / total.as_secs_f32();
                if done >= 1.0 {
                    self.rest = None;
                }
                done.min(1.0)
            }
            None => 1.0,
        };
        let mut look = Look {
            pixel_scale: scale as f32,
            min_width: self.steady.min_width(),
            rest_opacity,
            ..Look::new(&theme, font_size)
        };
        // 選んでいる一覧は，大きさが変わるときに枠線を滑らかに動かす(背景と枠線は途中の大きさで描き，中身は新しい配置のまま)．
        // 打っているあいだの一覧(どれも選んでいない)は打つたびに変わるので，すぐ替える
        if let Content::Candidates(list) = &self.content {
            let natural = scene::candidate_list(list, &look, &measure);
            let natural = (natural.width, natural.height);
            if list.selected_entry.is_none() || self.reduce_motion {
                self.resize = None;
                self.shown_size = Some(natural);
            } else {
                if let Some(shown) = self.shown_size {
                    if self.resize.map(|resize| resize.to) != Some(natural) && shown != natural {
                        let from = self.resize.map_or(shown, |resize| resize.size_at(now));
                        self.resize = Some(motion::Resize {
                            from,
                            to: natural,
                            start: now,
                        });
                    }
                }
                if self.resize.is_some_and(|resize| resize.is_done(now)) {
                    self.resize = None;
                }
                let size = self.resize.map(|resize| resize.size_at(now));
                look.size = size;
                self.shown_size = Some(size.unwrap_or(natural));
            }
        }
        let bare = match &self.content {
            Content::Hidden => {
                let prediction = self.prediction.as_ref()?;
                // 予測のウィンドウは，候補のウィンドウの幅の下限を使わない(候補ウィンドウの予測のウィンドウと同じ)
                let look = Look::new(&theme, font_size);
                scene::prediction(prediction, &look, &measure)
            }
            Content::Candidates(list) => scene::candidate_list(list, &look, &measure),
            Content::BranchMap(map) => {
                let delay = Duration::from_millis(u64::from(
                    self.presentation
                        .branch_shrink_delay_milliseconds
                        .unwrap_or(0),
                ));
                let (wake, natural_width) =
                    self.shrink
                        .apply(map, &mut look, &measure, now, delay, !self.reduce_motion);
                self.shrink_wake = wake;
                // 同じ文節を選んでいるあいだの幅の下限は，保つ分を含めずに覚える
                self.steady.shown(natural_width);
                scene::branch_map(map, &look, &measure)
            }
            Content::Note(note) => scene::note(note, &look, &measure),
            Content::Mode(label, _) => scene::mode(label, &look, &measure),
        };
        // 吹き出しの三角で指す行は，影を足す前の場面(本体が原点)の座標で探す
        let bubble = match &self.content {
            Content::Candidates(list) => scene::bubble::for_list(list, &bare),
            Content::BranchMap(map) => scene::bubble::for_branch(map, &bare),
            _ => None,
        }
        .map(|(note, others, row)| (note.clone(), others, row));
        let origin = bare.body;
        let window = scene::surround(bare, &theme, Surround::Shadow);
        // コンポジターは画像の左上を入力位置の行のすぐ下に置く．影のための上の余白がそのまま行との隙間になるので，
        // 余白を隙間の分だけ残して切り詰める(影の上の端は画像の外になる)
        let margin = window.body.y;
        let window = raised(window, (margin - ANCHOR_GAP).max(0.0));
        let Some((note, others, row)) = bubble else {
            self.bubble_at = None;
            self.bubble_glide = None;
            return Some(window);
        };
        // 影を足した分だけ，行の位置をずらす
        let row = row.offset(window.body.x - origin.x, window.body.y - origin.y);
        // 吹き出しの幅の下限と，動いている途中の大きさは，候補のウィンドウのものなので使わない
        let look = Look {
            min_width: 0.0,
            size: None,
            ..look
        };
        let (settled, target) = scene::bubble::attach(
            window.clone(),
            &note,
            others.clone(),
            row,
            &look,
            &measure,
            None,
        );
        // 選んでいる候補が変わったら，吹き出しを前の場所から滑らせる(候補ウィンドウと同じ決まり．アニメーション効果がオフならすぐ移す)
        let moving = self.bubble_glide.map(|glide| glide.to);
        if moving != Some(target)
            && motion::glides_bubble(self.bubble_at, target, false, self.reduce_motion)
        {
            let from = self
                .bubble_glide
                .map_or(self.bubble_at.unwrap_or(target), |glide| glide.size_at(now));
            self.bubble_glide = Some(motion::Resize {
                from,
                to: target,
                start: now,
            });
        }
        if self.bubble_glide.is_some_and(|glide| glide.is_done(now)) {
            self.bubble_glide = None;
        }
        self.bubble_at = Some(target);
        Some(match self.bubble_glide {
            Some(glide) => {
                scene::bubble::attach(
                    window,
                    &note,
                    others,
                    row,
                    &look,
                    &measure,
                    Some(glide.size_at(now)),
                )
                .0
            }
            None => settled,
        })
    }

    /// scene を opacity の濃さで描く．below があれば，その場面を先に描いて，上に scene を below の濃さで重ねる(重ね変わり)
    fn paint(
        &self,
        scene: &Scene,
        scale: u32,
        below: Option<&(Scene, f32)>,
        opacity: f32,
    ) -> Option<Picture> {
        // ウィンドウの大きさは論理ピクセルの整数にする(Wayland のウィンドウは，画素の数を拡大率で割り切れる大きさにする)
        let width = (scene.width.ceil().max(1.0) as u32).checked_mul(scale)?;
        let height = (scene.height.ceil().max(1.0) as u32).checked_mul(scale)?;
        if u64::from(width) * u64::from(height) > MAXIMUM_PIXELS {
            return None;
        }
        let theme = self.theme();
        let measure = self
            .renderer
            .measure(&theme, self.presentation.font_size as f32)
            .ok()?;
        let surface = ImageSurface::new(width, height).ok()?;
        let context = surface.context().ok()?;
        match below {
            Some((shown, arriving)) => {
                self.renderer
                    .paint(&context, shown, &measure, scale as f32, opacity)
                    .ok()?;
                self.renderer
                    .paint_over(&context, scene, &measure, scale as f32, opacity * arriving)
                    .ok()?;
            }
            None => self
                .renderer
                .paint(&context, scene, &measure, scale as f32, opacity)
                .ok()?,
        }
        let pixels = surface.pixels();
        if pixels.len() != width as usize * height as usize * 4 {
            return None;
        }
        let body = scene.body;
        Some(Picture {
            width,
            height,
            pixels,
            body: (
                body.x.floor() as i32,
                body.y.floor() as i32,
                body.width.ceil() as i32,
                body.height.ceil() as i32,
            ),
        })
    }
}

/// 場面を by だけ上へずらし，そのぶん高さを縮める(上の端からはみ出た部品は，画像の外になって描かれない)
fn raised(scene: Scene, by: f32) -> Scene {
    if by <= 0.0 {
        return scene;
    }
    shifted(scene, 0.0, -by)
}

/// 場面を (dx, dy) だけずらし，そのぶん大きさを変える(押せる範囲も一緒にずらす)
fn shifted(scene: Scene, dx: f32, dy: f32) -> Scene {
    Scene {
        width: scene.width + dx,
        height: scene.height + dy,
        body: scene.body.offset(dx, dy),
        draws: scene
            .draws
            .into_iter()
            .map(|draw| draw.offset(dx, dy))
            .collect(),
        hits: scene
            .hits
            .into_iter()
            .map(|hit| scene::Hit {
                frame: hit.frame.offset(dx, dy),
                target: hit.target,
            })
            .collect(),
        keep_clear: scene
            .keep_clear
            .into_iter()
            .map(|frame| frame.offset(dx, dy))
            .collect(),
        inside: scene.inside.map(|inside| inside.offset(dx, dy)),
        mirrored: scene.mirrored,
    }
}

/// 読みの帯 strip をいちばん上に置き，その本体の下に gap 空けて content(候補などの場面)を置いた 1 枚の場面．
/// 2 つの本体の左をそろえる．content の本体より上にあるのは影のための余白(入力位置の行との隙間の分)だけなので，
/// その余白を除いた所から gap を測る(語の意味の吹き出しが本体より上に出ていても，帯には重ならない)．
/// 本体は 2 つを合わせた範囲にする: 置く場所を決める側(GNOME Shell の拡張)は本体の上の端を行の下にそろえるので，
/// 帯を本体の外にすると，帯が組み立て中の文字に重なる．押したときの対象は content のものだけ(帯を押しても何も起きない)
fn stacked(strip: Scene, content: Scene, gap: f32) -> Scene {
    let left = strip.body.x.max(content.body.x);
    let strip = {
        let dx = left - strip.body.x;
        shifted(strip, dx, 0.0)
    };
    let top = strip.body.max_y() + gap - content.body.y.min(ANCHOR_GAP);
    let content = {
        let dx = left - content.body.x;
        shifted(content, dx, top)
    };
    let body = {
        let (first, second) = (strip.body, content.body);
        let x = first.x.min(second.x);
        let y = first.y.min(second.y);
        Frame::new(
            x,
            y,
            first.max_x().max(second.max_x()) - x,
            first.max_y().max(second.max_y()) - y,
        )
    };
    // 候補のウィンドウを先に描き，帯をその上に描く(候補のウィンドウの影で帯の字を暗くしない)
    let mut draws = content.draws;
    draws.extend(strip.draws);
    Scene {
        width: strip.width.max(content.width),
        height: strip.height.max(content.height),
        body,
        draws,
        hits: content.hits,
        keep_clear: content.keep_clear,
        inside: content.inside,
        mirrored: content.mirrored,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::scene::sample;

    fn popup() -> Popup {
        // 配布物の書体が無くても，OS の書体で描ける
        Popup::new(Path::new("/nonexistent")).unwrap()
    }

    fn picture(shown: Shown) -> Picture {
        match shown {
            Shown::Picture(picture) => picture,
            other => panic!("絵が無い: {other:?}"),
        }
    }

    #[test]
    fn 分岐図を画素に描き_同じ中身は描き直さず_隠すと消す() {
        let mut popup = popup();
        let now = Instant::now();
        assert_eq!(popup.render(1, false, now), Shown::Hidden);
        popup.apply(
            UiCommand::ShowBranchMap {
                map: sample::branch(),
                anchor: None,
            },
            now,
        );
        let first = picture(popup.render(1, false, now));
        assert_eq!(
            first.pixels.len(),
            first.width as usize * first.height as usize * 4
        );
        // 何かが描かれている(すべて透明ではない)
        assert!(first.pixels.chunks(4).any(|pixel| pixel[3] != 0));
        assert!(first.body.2 > 0 && first.body.3 > 0);
        // 本体は，入力位置の行とのあいだに隙間だけを空けて置く(影のための上の余白は切り詰める)
        assert_eq!(first.body.1, ANCHOR_GAP as i32);
        assert_eq!(popup.render(1, false, now), Shown::Unchanged);
        // 隠したあとに出し直すときは，同じ画像でも描く
        assert_eq!(picture(popup.render(1, true, now)), first);
        // 拡大率を変えると，画素の数が倍になる
        let doubled = picture(popup.render(2, false, now));
        assert_eq!(
            (doubled.width, doubled.height),
            (first.width * 2, first.height * 2)
        );
        assert_eq!(doubled.body, first.body);
        popup.apply(UiCommand::Hide, now);
        assert_eq!(popup.render(2, false, now), Shown::Hidden);
    }

    #[test]
    fn 描いた絵の押した位置から対象を返す() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(
            UiCommand::ShowBranchMap {
                map: sample::branch(),
                anchor: None,
            },
            now,
        );
        assert_eq!(popup.target_at(1.0, 1.0), None);
        picture(popup.render(1, false, now));
        let (scene, _) = popup.drawn.as_ref().unwrap();
        let hit = scene.hits.first().unwrap().clone();
        assert_eq!(
            popup.target_at(hit.frame.mid_x(), hit.frame.mid_y()),
            Some(hit.target)
        );
        // 影のところは押せない
        assert_eq!(popup.target_at(0.5, 0.5), None);
    }

    #[test]
    fn モード表示は出しておく時間が過ぎたら消し_候補を消す指示では消さない() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(
            UiCommand::ShowMode {
                mode: ipc::InputMode::Japanese,
                anchor: None,
                label: None,
            },
            now,
        );
        popup.apply(UiCommand::Hide, now);
        let visible = popup.expires_after(now).unwrap();
        assert!(visible > Duration::ZERO);
        picture(popup.render(1, false, now));
        // 出しておく時間が過ぎたら，薄くしていって(描き直しを続けてもらう)消す
        let fading = now + visible + Duration::from_millis(10);
        picture(popup.render(1, false, fading));
        assert_eq!(popup.expires_after(fading), Some(FRAME));
        let gone =
            now + visible + Duration::from_secs_f32(tokens::motion::mode_indicator::FADE / 1000.0);
        assert_eq!(popup.render(1, false, gone), Shown::Hidden);
        assert_eq!(popup.expires_after(gone), None);
    }

    #[test]
    fn 入力位置の知らせと空の予測では中身を変えない() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(
            UiCommand::ShowBranchMap {
                map: sample::branch(),
                anchor: None,
            },
            now,
        );
        picture(popup.render(1, false, now));
        popup.apply(
            UiCommand::ShowPrediction {
                prediction: None,
                anchor: None,
            },
            now,
        );
        assert_eq!(popup.render(1, false, now), Shown::Unchanged);
    }

    fn prediction() -> UiCommand {
        UiCommand::ShowPrediction {
            prediction: Some(ipc::Prediction {
                typed: "よろしく".into(),
                completion: "お願いします".into(),
                key: Some("Tab".into()),
            }),
            anchor: None,
        }
    }

    #[test]
    fn 予測は_候補を出していないあいだだけ出す() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(prediction(), now);
        let predicted = picture(popup.render(1, false, now));
        // 候補を出しているあいだは候補の画像
        popup.apply(
            UiCommand::ShowBranchMap {
                map: sample::branch(),
                anchor: None,
            },
            now,
        );
        let candidates = picture(popup.render(1, false, now));
        assert_ne!(predicted, candidates);
        // 候補を消すと予測に戻り，予測を消すとウィンドウを隠す
        popup.apply(UiCommand::Hide, now);
        assert_eq!(picture(popup.render(1, false, now)), predicted);
        popup.apply(
            UiCommand::ShowPrediction {
                prediction: None,
                anchor: None,
            },
            now,
        );
        assert_eq!(popup.render(1, false, now), Shown::Hidden);
    }

    #[test]
    fn 接続が切れたら予測も消す() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(prediction(), now);
        picture(popup.render(1, false, now));
        popup.clear();
        assert_eq!(popup.render(1, false, now), Shown::Hidden);
    }

    #[test]
    fn 読み上げる文は_変わったときだけ返し_消したあとは読み上げ直す() {
        let mut popup = popup();
        let now = Instant::now();
        assert_eq!(popup.announcement(), None);
        let show = || UiCommand::ShowBranchMap {
            map: sample::branch(),
            anchor: None,
        };
        popup.apply(show(), now);
        let first = popup.announcement();
        assert!(first.is_some());
        assert_eq!(popup.announcement(), None);
        popup.apply(UiCommand::Hide, now);
        assert_eq!(popup.announcement(), None);
        popup.apply(show(), now);
        assert_eq!(popup.announcement(), first);
    }

    fn reading(text: Option<&str>) -> UiCommand {
        UiCommand::ShowReading {
            reading: text.map(str::to_string),
            anchor: None,
        }
    }

    #[test]
    fn 読みだけのときは_読みの帯だけを行のすぐ下に描き_押せる対象は無い() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(reading(Some("きょうはいいてんき")), now);
        let strip = picture(popup.render(1, false, now));
        assert!(strip.pixels.chunks(4).any(|pixel| pixel[3] != 0));
        assert!(strip.body.2 > 0 && strip.body.3 > 0);
        assert!(strip.body.1 <= ANCHOR_GAP as i32);
        let (x, y, width, height) = strip.body;
        for offset in 0..height {
            assert_eq!(
                popup.target_at(x as f32 + width as f32 / 2.0, (y + offset) as f32),
                None
            );
        }
        // 読み上げる文は無い(打つたびに変わるので読み上げない)
        assert_eq!(popup.announcement(), None);
        assert_eq!(popup.expires_after(now), None);
        assert_eq!(popup.render(1, false, now), Shown::Unchanged);
        // 読みを消すとウィンドウを隠す
        popup.apply(reading(None), now);
        assert_eq!(popup.render(1, false, now), Shown::Hidden);
    }

    #[test]
    fn 読みの帯は候補の上に隙間を空けて置き_候補の押せる範囲を帯の分だけ下げる() {
        let mut popup = popup();
        let now = Instant::now();
        let show = || UiCommand::ShowBranchMap {
            map: sample::branch(),
            anchor: None,
        };
        popup.apply(show(), now);
        let alone = popup.scene(1, now).unwrap();
        popup.apply(reading(Some("きょうはいいてんき")), now);
        let both = popup.scene(1, now).unwrap();
        popup.apply(UiCommand::Hide, now);
        // 候補を消す指示では読みは消えない
        let strip = popup.scene(1, now).unwrap();
        popup.apply(show(), now);

        let gap = tokens::size::reading::GAP;
        let shift = strip.body.max_y() + gap - alone.body.y;
        // 本体は帯と候補のウィンドウを合わせた範囲．帯の下の端と候補のウィンドウの上の端のあいだは gap(重ならない)
        assert_eq!(both.body.y, strip.body.y);
        assert_eq!(both.body.max_y(), alone.body.max_y() + shift);
        assert_eq!(both.body.x, alone.body.x.min(strip.body.x));
        assert_eq!(both.height, alone.height + shift);
        assert!(both.width >= alone.width);
        // 候補の押せる範囲は，帯と隙間の分だけ下がる(帯の下の端より上には無い)
        assert_eq!(both.hits.len(), alone.hits.len());
        for (moved, original) in both.hits.iter().zip(&alone.hits) {
            assert_eq!(moved.frame, original.frame.offset(0.0, shift));
            assert_eq!(moved.target, original.target);
            assert!(moved.frame.y >= strip.body.max_y() + gap);
        }
        // 描いた画像でも，押した位置から同じ対象を返し，帯のところは押せない
        let drawn = picture(popup.render(1, false, now));
        assert_eq!(drawn.body.3, both.body.height.ceil() as i32);
        let hit = both.hits.first().unwrap().clone();
        assert_eq!(
            popup.target_at(hit.frame.mid_x(), hit.frame.mid_y()),
            Some(hit.target)
        );
        assert_eq!(
            popup.target_at(strip.body.mid_x(), strip.body.mid_y()),
            None
        );
        assert_eq!(popup.mirrored(), alone.mirrored);
    }

    #[test]
    fn 読みの帯は予測の上にも置き_読みを消すと元の絵に戻る() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(prediction(), now);
        let predicted = picture(popup.render(1, false, now));
        popup.apply(reading(Some("よろしく")), now);
        let both = picture(popup.render(1, false, now));
        assert!(both.height > predicted.height);
        assert!(both.body.3 > predicted.body.3);
        // 読みが変わったら描き直す
        popup.apply(reading(Some("よろしくお")), now);
        assert_ne!(picture(popup.render(1, false, now)), both);
        popup.apply(reading(None), now);
        assert_eq!(picture(popup.render(1, false, now)), predicted);
    }

    #[test]
    fn 読みを出しているあいだも_一覧の動きは続き_終わったら描き直しを求めない() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(reading(Some("ねこ")), now);
        popup.apply(list(1, true), now);
        let first = picture(popup.render(1, false, now));
        assert_eq!(popup.expires_after(now), Some(FRAME));
        let done = now + Duration::from_secs(1);
        let settled = picture(popup.render(1, false, done));
        assert_ne!(first, settled);
        assert_eq!(popup.expires_after(done), None);
        assert_eq!(popup.render(1, false, done), Shown::Unchanged);
    }

    #[test]
    fn 読みを出すときはモード表示を消し_接続が切れたら読みも消す() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(
            UiCommand::ShowMode {
                mode: ipc::InputMode::Japanese,
                anchor: None,
                label: None,
            },
            now,
        );
        popup.apply(reading(Some("かな")), now);
        picture(popup.render(1, false, now));
        // モード表示の期限を待たない(読みの帯だけの画像)
        assert_eq!(popup.expires_after(now), None);
        popup.clear();
        assert_eq!(popup.render(1, false, now), Shown::Hidden);
    }

    /// 絵文字を count 個はさんだ「ねこ」の一覧(count が多いほど行が増える)．selected なら第 1 候補を選んでいる
    fn list(count: usize, selected: bool) -> UiCommand {
        let mut list = sample::emoji_placement(sample::EmojiSettings {
            whole: true,
            position: 2,
            count,
            names: false,
            per_page: 9,
        });
        list.selected_entry = selected.then_some(0);
        UiCommand::ShowCandidates { list, anchor: None }
    }

    #[test]
    fn 一覧は出した瞬間から残りの候補を濃くしていき_終わったら描き直しを求めない() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(list(1, true), now);
        let first = picture(popup.render(1, false, now));
        assert_eq!(popup.expires_after(now), Some(FRAME));
        // 途中のフレームは，出した瞬間とも，終わったあととも違う画像
        let middle = now + Duration::from_millis(100);
        let fading = picture(popup.render(1, false, middle));
        assert_ne!(first, fading);
        let done = now + Duration::from_secs_f32(tokens::motion::candidate_rest::FADE_IN / 1000.0);
        let settled = picture(popup.render(1, false, done));
        assert_ne!(fading, settled);
        assert_eq!(popup.expires_after(done), None);
        assert_eq!(popup.render(1, false, done), Shown::Unchanged);
    }

    #[test]
    fn 選んでいる一覧の大きさが変わるときは_途中の大きさを通る() {
        let mut popup = popup();
        let now = Instant::now();
        popup.apply(list(0, true), now);
        let settled = now + Duration::from_secs(1);
        let small = picture(popup.render(1, false, settled));
        popup.apply(list(3, true), settled);
        // 動き始めのフレームは前の大きさ．そこから新しい大きさへ動く
        picture(popup.render(1, false, settled));
        let moving = picture(popup.render(1, false, settled + Duration::from_millis(30)));
        assert_eq!(
            popup.expires_after(settled + Duration::from_millis(30)),
            Some(FRAME)
        );
        let large = picture(popup.render(1, false, settled + Duration::from_secs(1)));
        assert!(large.height > small.height);
        assert!(moving.height > small.height && moving.height < large.height);
        assert_eq!(popup.expires_after(settled + Duration::from_secs(1)), None);
    }

    #[test]
    fn アニメーション効果がオフなら_すぐ替える() {
        let mut popup = popup();
        popup.set_reduce_motion(true);
        let now = Instant::now();
        popup.apply(list(0, true), now);
        let small = picture(popup.render(1, false, now));
        assert_eq!(popup.expires_after(now), None);
        popup.apply(list(3, true), now);
        let large = picture(popup.render(1, false, now));
        assert!(large.height > small.height);
        assert_eq!(popup.expires_after(now), None);
        assert_eq!(popup.render(1, false, now), Shown::Unchanged);
    }

    #[test]
    fn 語の意味の吹き出しは_選んでいる候補に付いて滑る() {
        let mut popup = popup();
        let now = Instant::now();
        let chosen = |alternative: u32| {
            let mut map = sample::branch();
            let column = map
                .columns
                .iter_mut()
                .find(|column| column.is_focused)
                .unwrap();
            column.selected_alternative = Some(alternative);
            column.homophone = Some(ipc::HomophoneNote {
                word: "撮る".into(),
                part_of_speech: Some(ipc::PartOfSpeech::Verb),
                senses: vec![ipc::HomophoneSense {
                    meaning: "写真や動画を写す".into(),
                    example: Some("記念写真を撮った".into()),
                }],
                others: vec![],
            });
            map.meaning_placement = Some(ipc::MeaningPlacement::Side);
            UiCommand::ShowBranchMap { map, anchor: None }
        };
        popup.apply(chosen(0), now);
        picture(popup.render(1, false, now));
        // 出し始めは滑らせない
        assert_eq!(popup.expires_after(now), None);
        popup.apply(chosen(1), now);
        picture(popup.render(1, false, now));
        let middle = now + Duration::from_millis(30);
        let gliding = picture(popup.render(1, false, middle));
        assert_eq!(popup.expires_after(middle), Some(FRAME));
        let done = now + Duration::from_secs(1);
        let settled = picture(popup.render(1, false, done));
        assert_ne!(gliding, settled);
        assert_eq!(popup.expires_after(done), None);
        assert_eq!(popup.render(1, false, done), Shown::Unchanged);
    }
}
