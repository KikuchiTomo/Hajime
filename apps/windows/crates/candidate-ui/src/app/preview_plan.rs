//! 設定の画面の見本(app/preview.rs・app/linux/preview.rs)に描く候補のウィンドウと，その置き方．
//! 何をどの大きさでどこに置くかは OS によらないのでここで決め，描く層(Direct2D・cairo)だけを OS ごとに持つ

use crate::geometry::Frame;
use crate::scene::{self, sample, Draw, Look, Scene, Surround};
use crate::theme::{Color, ResolvedTheme};

/// 下地を描き先の外へ広げて塗る量(1 ドット)．余白ではなく，ピクセルへの切り上げで端が塗り残らないようにする
const BLEED: f32 = 1.0;

/// 見本に描く候補のウィンドウ
#[derive(Debug, Clone, Copy)]
pub enum Shown<'a> {
    /// 外観の見本の分岐図(sample::theme_branch)
    Sample,
    Branch(&'a ipc::BranchMap),
    List(&'a ipc::CandidateList),
    /// 足元の行を出さない候補の一覧(設定の画面の絵文字の見本)
    CompactList(&'a ipc::CandidateList),
    /// 入力位置の下の案内(初期設定の実演の「修正」「もしかして」)
    Note(&'a ipc::Note),
    /// モード表示(初期設定の実演の「あ」「A」)
    Mode(&'a str),
    /// 入力中の予測(初期設定の見本)
    Prediction(&'a ipc::Prediction),
    /// 入力中の読み(初期設定の見本)
    Reading(&'a str),
    /// 絵文字と記号のパレット(設定の画面のパレットの見本)
    Palette(&'a ipc::PalettePanel),
}

/// rect の中のどこに置くか
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Placement {
    /// 真ん中に置く(設定の画面の外観・パレットの見本)．見本のまわりは ground の色で塗る
    Center { ground: tokens::Rgb },
    /// 左上に寄せる(初期設定ウィザードの実演．文字の下に出す)
    TopLeft { ground: tokens::Rgb },
    /// 余白を足さずに真ん中に置く(設定の画面の見本．余白は rect の外に呼ぶ側がとる)．見本のまわりは ground の色で塗る
    Fit { ground: tokens::Rgb },
}

/// shown の部品の並び(等倍)
pub(super) fn scene(
    shown: Shown,
    theme: &ResolvedTheme,
    font_size: f32,
    measure: &dyn scene::Measure,
) -> scene::Scene {
    let look = Look::new(theme, font_size);
    match shown {
        Shown::Sample => scene::branch_map(&sample::theme_branch(), &look, measure),
        // 語の意味を吹き出しに出す設定なら，本物では別のウィンドウの吹き出しも並べて描く(初期設定の見本)
        Shown::Branch(map) => {
            let window = scene::branch_map(map, &look, measure);
            match scene::bubble::for_branch(map, &window) {
                Some((note, others, row)) => {
                    scene::bubble::beside(window, note, others, row, &look, measure)
                }
                None => window,
            }
        }
        Shown::List(list) => {
            let window = scene::candidate_list(list, &look, measure);
            match scene::bubble::for_list(list, &window) {
                Some((note, others, row)) => {
                    scene::bubble::beside(window, note, others, row, &look, measure)
                }
                None => window,
            }
        }
        Shown::CompactList(list) => scene::candidate_list(
            list,
            &Look {
                shows_footer: false,
                ..look
            },
            measure,
        ),
        Shown::Note(note) => scene::note(note, &look, measure),
        Shown::Mode(label) => scene::mode(label, &look, measure),
        Shown::Prediction(prediction) => scene::prediction(prediction, &look, measure),
        Shown::Reading(text) => scene::reading(text, &look, measure),
        Shown::Palette(panel) => {
            let layout = crate::palette::layout::Layout::new(panel, theme, measure);
            crate::palette::scene::palette(
                panel,
                &layout,
                &look,
                measure,
                crate::palette::motion::Tween::default(),
            )
        }
    }
}

/// パレットの全体の倍率(設定のパレットの倍率)．ほかのウィンドウは等倍
pub(super) fn zoom(shown: Shown) -> f32 {
    match shown {
        Shown::Palette(panel) => crate::palette::layout::zoom(panel),
        _ => 1.0,
    }
}

/// 描き先の中の，見本を描く場所(デバイスのピクセル)と，そこに描く部品と倍率
pub(super) struct Plan {
    pub scene: Scene,
    /// 1 ドットのデバイスピクセル数(見本が場所より大きければ縮めた倍率)
    pub scale: f32,
    pub left: i32,
    pub top: i32,
    pub width: i32,
    pub height: i32,
}

/// scene を rect(左・上・右・下．デバイスのピクセル)の中に placement で置く．scale は画面の DPI の倍率(パレットは設定の倍率を掛けたもの)．
/// 見本が rect より大きければ見本ごと縮める(macOS の ScaledPreview と同じ)．描くものが無ければ None
pub(super) fn plan(
    scene: Scene,
    theme: &ResolvedTheme,
    dark: bool,
    scale: f32,
    placement: Placement,
    rect: (i32, i32, i32, i32),
) -> Option<Plan> {
    let (rect_left, rect_top, rect_right, rect_bottom) = rect;
    // 外観の見本は下地の上に置き，実演はウィザードの背景にそのまま置く(画像は不透明なので影は付けない)
    let surround = match placement {
        Placement::Center { .. } => Surround::Snapshot { dark },
        Placement::TopLeft { .. } | Placement::Fit { .. } => Surround::Bare,
    };
    let mut scene = scene::surround(scene, theme, surround);
    match placement {
        Placement::TopLeft { ground } | Placement::Fit { ground } => {
            // 角の丸みの外を背景の色で塗る(画像は不透明)．描き先の幅と高さはピクセルに切り上げるので，端の 1 列も塗れるよう四方に広く塗る
            scene.draws.insert(
                0,
                Draw::Rect {
                    frame: Frame::new(
                        -BLEED,
                        -BLEED,
                        scene.width + BLEED * 2.0,
                        scene.height + BLEED * 2.0,
                    ),
                    color: Color::rgb(ground),
                },
            );
        }
        Placement::Center { ground } => {
            // 下地は設定の画面のカードの色で塗る(見本のまわりに別の色の四角を出さない)．
            // 描き先(DC に結んだ描き先)は前の中身を読まないので，塗らないと黒く残る
            // 描き先の幅と高さはピクセルに切り上げるので，端の 1 列も塗れるよう四方に 1 ドット広く塗る
            let (width, height) = (scene.width, scene.height);
            if let Some(Draw::Rect { frame, color }) = scene.draws.first_mut() {
                *frame = Frame::new(-BLEED, -BLEED, width + BLEED * 2.0, height + BLEED * 2.0);
                *color = Color::rgb(ground);
            }
        }
    }
    let available_width = (rect_right - rect_left).max(0) as f32;
    let available_height = (rect_bottom - rect_top).max(0) as f32;
    if scene.width <= 0.0 || scene.height <= 0.0 {
        return None;
    }
    let fit = (available_width / (scene.width * scale))
        .min(available_height / (scene.height * scale))
        .min(1.0);
    let shown = scale * fit;
    let width = (scene.width * shown).ceil() as i32;
    let height = (scene.height * shown).ceil() as i32;
    let (left, top) = match placement {
        Placement::Center { .. } | Placement::Fit { .. } => (
            rect_left + (rect_right - rect_left - width) / 2,
            rect_top + (rect_bottom - rect_top - height) / 2,
        ),
        Placement::TopLeft { .. } => (rect_left, rect_top),
    };
    Some(Plan {
        scene,
        scale: shown,
        left,
        top,
        width,
        height,
    })
}
