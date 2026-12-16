#![forbid(unsafe_code)]

//! 語の意味の吹き出し(R-08．macOS の MeaningBubble と同じ決め方)．
//!
//! 候補のウィンドウの外に出す小さなウィンドウで，三角で選んでいる候補の行の縦の真ん中を指す．
//! - 候補のウィンドウの右に出す．画面の右の端に入らなければ左に出す
//! - 縦は，吹き出しの上の端を候補のウィンドウの上の端にそろえ，三角だけを動かして行を指す(候補を移っても吹き出しは動かない)．
//!   三角が行に届かないときだけ，届くところまで下げる．画面の上下の端からはみ出さないように寄せる
//! - 背景・枠線・角の丸みは候補のウィンドウと同じ決まりにし，枠線は三角まで途切れずにつなぐ
//! - 中身は語の意味の配置(card_layout)をそのまま使う．アクセントの色は使わない
//!
//! 座標は下が y の正

use super::card_layout::{self, Placement as CardPlacement};
use super::meaning::{self, Card};
use super::paint::Painter;
use super::{Color, Draw, Figure, Frame, Look, Measure, Point, Scene, Segment};
use ipc::HomophoneNote;
use tokens::size::{bubble, glass, part};

/// 吹き出しを候補のウィンドウのどちら側に出すか
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Side {
    Right,
    Left,
}

/// 吹き出しの寸法
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Metrics {
    /// 本体の幅(枠線を含み，三角を除く)
    pub width: f32,
    pub padding: f32,
    pub radius: f32,
    pub pointer_length: f32,
    pub pointer_width: f32,
    /// 候補のウィンドウの枠線と三角の頂点のあいだ
    pub gap: f32,
    /// 画面の端に寄せたときの，吹き出しの端と画面の端のあいだ
    pub screen_margin: f32,
}

impl Metrics {
    /// rounded は角丸のテーマか(platinum と desk は角を丸めない)
    pub fn tokens(rounded: bool) -> Self {
        Self {
            width: bubble::WIDTH,
            padding: bubble::PADDING,
            radius: if rounded { bubble::RADIUS } else { 0.0 },
            pointer_length: bubble::POINTER_LENGTH,
            pointer_width: bubble::POINTER_WIDTH,
            gap: bubble::GAP,
            screen_margin: bubble::SCREEN_MARGIN,
        }
    }
}

/// 吹き出しのウィンドウの置き方
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Placement {
    pub side: Side,
    /// ウィンドウ(本体と三角)の枠．画面の座標
    pub window: Frame,
    /// 本体の枠．ウィンドウの中の座標
    pub body: Frame,
    /// 三角の頂点の y．ウィンドウの中の座標
    pub pointer_y: f32,
}

/// 吹き出しのウィンドウの置き方を決める(core の MeaningBubbleLayout と同じ決め方)．
/// 三角の頂点は選んでいる行 row の右の端から gap(inline)の所に置き，行の縦の真ん中を指す．
/// 候補のウィンドウ window の空いている所に重ねてよいが，obstacles(ほかの候補・幹の文節・足元の案内・入力中の文字)は覆わない．
/// 覆ってしまう物があれば上か下へ寄せ，行の横に置けなければ候補のウィンドウの右の外，それも無理ならウィンドウの左の外に置く．
/// 上の端は候補のウィンドウの上の端にそろえ，三角が行に届かないときだけ下げる．
/// どれにも入らなければ(画面の端の近くの幅の広いウィンドウなど)，inside があればウィンドウの中の，選んでいる行の文字のすぐ右に置く．
/// このときは行の背景ではなく文字の範囲で覆わない物を見る(Inside)．
/// size は本体の大きさ，screen は画面の使える範囲(どれも画面の座標)
pub fn place(
    row: Frame,
    window: Frame,
    size: (f32, f32),
    screen: Frame,
    obstacles: &[Frame],
    inside: Option<&Inside>,
    metrics: &Metrics,
) -> Placement {
    let (width, height) = size;
    // 画面の端から screen_margin の内側に収める
    let screen = screen.inset(metrics.screen_margin, metrics.screen_margin);
    let window_width = width + metrics.pointer_length;
    let target = row.mid_y();
    let half = metrics.pointer_width / 2.0;
    let (lowest, highest) = (metrics.radius + half, height - metrics.radius - half);
    // 上の端は候補のウィンドウの上の端．三角が行に届かなければ，届くところまで下げる
    let preferred_y = window.y.max(target - highest);
    // ウィンドウの左の端を x に置いたときの縦の位置と三角の位置．覆う物があれば上か下へ寄せる．置けなければ None．
    // 吹き出しの上の端は floor より上に出さない
    let vertical = |x: f32, floor: f32, obstacles: &[Frame]| -> Option<(f32, f32)> {
        if x < screen.x || x + window_width > screen.max_x() {
            return None;
        }
        let (mut top, mut bottom) = (screen.y.max(floor), screen.max_y());
        // floor より上にある物(入力中の文字の行など)は，floor で止めるだけで覆わないので見ない．
        // 見ると，ウィンドウと入力中の文字のあいだが gap より狭いときに，吹き出しだけがウィンドウの上の端より下がる
        for obstacle in obstacles.iter().filter(|obstacle| {
            obstacle.x < x + window_width && x < obstacle.max_x() && obstacle.max_y() > floor
        }) {
            if obstacle.y >= target {
                bottom = bottom.min(obstacle.y - metrics.gap);
            } else if obstacle.max_y() <= target {
                top = top.max(obstacle.max_y() + metrics.gap);
            } else {
                return None;
            }
        }
        if bottom - top < height {
            return None;
        }
        let y = preferred_y.max(top).min(bottom - height);
        let pointer = target - y;
        (lowest..=highest)
            .contains(&pointer)
            .then_some((y, pointer))
    };
    let beside_row = (Side::Right, row.max_x() + metrics.gap);
    let outside_right = (Side::Right, window.max_x() + metrics.gap);
    let outside_left = (Side::Left, window.x - metrics.gap - window_width);
    // まずウィンドウの上の端より上に出さない置き方を探し，無ければ(ウィンドウが入力位置の上にあって吹き出しがウィンドウより高いときなど)
    // 入力中の文字やほかの候補を覆わないように，ウィンドウの上の端より上に出してよい置き方を探す
    // ウィンドウの外に置けなければ，ウィンドウの中の行の文字のすぐ右(文字の範囲で覆わない物を見る)
    let mut choices = vec![
        (beside_row.0, beside_row.1, obstacles),
        (outside_right.0, outside_right.1, obstacles),
        (outside_left.0, outside_left.1, obstacles),
    ];
    if let Some(inside) = inside {
        choices.push((
            Side::Right,
            inside.content.max_x() + metrics.gap,
            inside.obstacles.as_slice(),
        ));
    }
    let found = [window.y, screen.y].into_iter().find_map(|floor| {
        choices.iter().find_map(|&(side, x, obstacles)| {
            vertical(x, floor, obstacles).map(|(y, pointer)| (side, x, y, pointer))
        })
    });
    // どこにも置けなければ，候補のウィンドウの右の外に置いて画面の中へ寄せる(三角は角の丸みにかけない範囲で行を指す)
    let (side, x, y, pointer) = found.unwrap_or_else(|| {
        let x = outside_right
            .1
            .min(screen.max_x() - window_width)
            .max(screen.x);
        let y = preferred_y.min(screen.max_y() - height).max(screen.y);
        (Side::Right, x, y, (target - y).max(lowest).min(highest))
    });
    let body_x = match side {
        Side::Right => metrics.pointer_length,
        Side::Left => 0.0,
    };
    Placement {
        side,
        window: Frame::new(x.round(), y.round(), window_width, height),
        body: Frame::new(body_x, 0.0, width, height),
        pointer_y: pointer.round(),
    }
}

/// ウィンドウの中に置くときに使う，選んでいる行の文字の範囲と，文字の範囲で見た覆わない物(どれも画面の座標)
#[derive(Debug, Clone, PartialEq)]
pub struct Inside {
    /// 選んでいる候補の行の，番号から文字の終わりまで
    pub content: Frame,
    /// ほかの候補の文字とタグ・文字種の行・足元の区切りの線から下・入力中の文字
    pub obstacles: Vec<Frame>,
}

impl Inside {
    /// 場面の座標から画面の座標へ(dx, dy)だけずらす
    pub fn offset(&self, dx: f32, dy: f32) -> Self {
        Self {
            content: self.content.offset(dx, dy),
            obstacles: self
                .obstacles
                .iter()
                .map(|frame| frame.offset(dx, dy))
                .collect(),
        }
    }
}

/// 本体と三角を 1 本の線でなぞる閉じた図形．枠線の太さ stroke の半分だけ内側を通し，線をピクセルにそろえる
pub fn outline(placement: &Placement, metrics: &Metrics, stroke: f32) -> Figure {
    let half_stroke = stroke / 2.0;
    let body = placement.body.inset(half_stroke, half_stroke);
    let radius = (metrics.radius - half_stroke).max(0.0);
    let (top, bottom) = (body.y, body.max_y());
    let (left, right) = (body.x, body.max_x());
    let y = placement.pointer_y;
    let half = metrics.pointer_width / 2.0;
    let arc = |to: Point| Segment::Arc {
        to,
        radius,
        clockwise: true,
    };
    let mut segments = vec![Segment::Line(Point::new(right - radius, top))];
    if radius > 0.0 {
        segments.push(arc(Point::new(right, top + radius)));
    }
    if placement.side == Side::Left {
        // 三角は本体の右の辺
        segments.push(Segment::Line(Point::new(right, y - half)));
        segments.push(Segment::Line(Point::new(right + metrics.pointer_length, y)));
        segments.push(Segment::Line(Point::new(right, y + half)));
    }
    segments.push(Segment::Line(Point::new(right, bottom - radius)));
    if radius > 0.0 {
        segments.push(arc(Point::new(right - radius, bottom)));
    }
    segments.push(Segment::Line(Point::new(left + radius, bottom)));
    if radius > 0.0 {
        segments.push(arc(Point::new(left, bottom - radius)));
    }
    if placement.side == Side::Right {
        // 三角は本体の左の辺
        segments.push(Segment::Line(Point::new(left, y + half)));
        segments.push(Segment::Line(Point::new(left - metrics.pointer_length, y)));
        segments.push(Segment::Line(Point::new(left, y - half)));
    }
    segments.push(Segment::Line(Point::new(left, top + radius)));
    if radius > 0.0 {
        segments.push(arc(Point::new(left + radius, top)));
    }
    Figure {
        start: Point::new(left + radius, top),
        segments,
    }
}

/// 中身を決めた吹き出し．width・height は本体の大きさ
pub struct Bubble {
    card: Card,
    pub width: f32,
    pub height: f32,
}

/// 語の意味の吹き出しの中身．others は同音語のタグに出す語
pub fn bubble(
    note: &HomophoneNote,
    others: Vec<String>,
    look: &Look,
    measure: &dyn Measure,
) -> Bubble {
    let painter = Painter::new(look, measure);
    let metrics = Metrics::tokens(look.theme.is_rounded());
    let header = card_layout::header_height(look.theme);
    let position = CardPlacement {
        left: 0.0,
        header_mid_y: header / 2.0,
    };
    let card = Card::new(
        &painter,
        note,
        others,
        metrics.width - metrics.padding * 2.0,
        position,
    );
    Bubble {
        height: card.height + metrics.padding * 2.0,
        width: metrics.width,
        card,
    }
}

/// 一覧で吹き出しに出す語の意味と同音語のタグの語，三角で指す行(候補のウィンドウの場面の座標)．
/// 候補の右(吹き出し)に出す設定で，候補を選んでいて意味があるときだけ
pub fn for_list<'a>(
    list: &'a ipc::CandidateList,
    scene: &Scene,
) -> Option<(&'a HomophoneNote, Vec<String>, Frame)> {
    if meaning::placement(list.meaning_placement) != ipc::MeaningPlacement::Side
        || list.focus != ipc::CandidateFocus::Candidate
    {
        return None;
    }
    let note = list.homophone.as_ref()?;
    let index = list.selected_entry?;
    let row = target_row(scene, &ipc::PointerTarget::Entry { index })?;
    Some((note, note.others.clone(), row))
}

/// 分岐図で吹き出しに出す語の意味と同音語のタグの語(枝に出ていない語だけ)，三角で指す枝の行．
/// 候補の右(吹き出し)に出す設定で，注目している文節で候補を選んでいて意味があり，区切っていないときだけ
pub fn for_branch<'a>(
    map: &'a ipc::BranchMap,
    scene: &Scene,
) -> Option<(&'a HomophoneNote, Vec<String>, Frame)> {
    // 先の枝を丸として出すときは，語の意味を意味の丸の下に枝として出す(吹き出しは使わない)
    if meaning::placement(map.meaning_placement) != ipc::MeaningPlacement::Side
        || map.detail.is_some()
    {
        return None;
    }
    let column = map.columns.iter().find(|column| column.is_focused)?;
    if column.split.is_some() {
        return None;
    }
    let note = column.homophone.as_ref()?;
    let index = column.selected_alternative?;
    let row = target_row(scene, &ipc::PointerTarget::Alternative { index })?;
    Some((note, meaning::branch_others(note, column), row))
}

/// 押せる範囲から，選んでいる行の枠を探す(押せる範囲は行と同じ高さ)
fn target_row(scene: &Scene, target: &ipc::PointerTarget) -> Option<Frame> {
    scene
        .hits
        .iter()
        .find(|hit| &hit.target == target)
        .map(|hit| hit.frame)
}

/// 置き方の決まった吹き出しのウィンドウを描く．背景と枠線は候補のウィンドウと同じ色で，三角まで 1 本の線で枠線を引く．
/// 角丸のテーマは，候補のウィンドウ(scene::surround)と同じぼかした影を本体の下に付け，そのぶんウィンドウのまわりを空ける．
/// 返す場面の body が吹き出し(本体と三角)の枠なので，ウィンドウは placement.window の左上から body の分だけずらして置く
pub fn bubble_scene(
    bubble: &Bubble,
    placement: &Placement,
    look: &Look,
    measure: &dyn Measure,
) -> Scene {
    let mut painter = Painter::new(look, measure);
    let theme = look.theme;
    let metrics = Metrics::tokens(theme.is_rounded());
    let (margin, offset) = if theme.is_rounded() {
        (glass::SHADOW_RADIUS, glass::SHADOW_OFFSET_Y)
    } else {
        (0.0, 0.0)
    };
    let shift = |frame: Frame| frame.offset(margin, margin);
    if theme.is_rounded() {
        painter.draws.push(Draw::Shadow {
            frame: shift(placement.body).offset(0.0, offset),
            radius: metrics.radius,
            blur: margin,
            color: Color::rgb(tokens::GLASS_SHADOW).with_alpha(tokens::opacity::shadow::WINDOW),
        });
    }
    let shape = outline(placement, &metrics, part::STROKE);
    painter.draws.push(
        Draw::Shape {
            figure: shape,
            fill: Some(theme.surface),
            stroke: Some((theme.frame, part::STROKE)),
        }
        .offset(margin, margin),
    );
    let content = shift(Frame::new(
        placement.body.x + metrics.padding,
        placement.body.y + metrics.padding,
        bubble.card.width,
        bubble.card.height,
    ));
    meaning::draw(&mut painter, &bubble.card, content);
    let mut scene = painter.finish(
        placement.window.width + margin * 2.0,
        placement.window.height + margin * 2.0 + offset,
    );
    scene.body = Frame::new(
        margin,
        margin,
        placement.window.width,
        placement.window.height,
    );
    scene
}

/// 候補のウィンドウの場面 window の横に，row(window の座標)を指す吹き出しを並べた 1 つの場面(画像への書き出しに使う．
/// 画面は十分に広いとみなして右に出す)
pub fn beside(
    window: Scene,
    note: &HomophoneNote,
    others: Vec<String>,
    row: Frame,
    look: &Look,
    measure: &dyn Measure,
) -> Scene {
    let (scene, _) = attach(window, note, others, row, look, measure, None);
    Scene {
        body: Frame::new(0.0, 0.0, scene.width, scene.height),
        hits: Vec::new(),
        keep_clear: Vec::new(),
        inside: None,
        mirrored: false,
        ..scene
    }
}

/// beside と同じ画像で，候補のウィンドウの本体(body)・押せる範囲・枝の向きを残した場面．
/// 吹き出しを別のウィンドウに出せないとき(Wayland の入力位置のウィンドウ)に，候補のウィンドウと吹き出しを 1 枚の画像にして出すのに使う．
/// at があれば，吹き出しを決まりの場所ではなくそこ(window の場面の座標)に置く(選んでいる候補に付いて滑らせる途中)．
/// 返すのは場面と，吹き出しの決まりの場所
pub fn attach(
    window: Scene,
    note: &HomophoneNote,
    others: Vec<String>,
    row: Frame,
    look: &Look,
    measure: &dyn Measure,
    at: Option<(f32, f32)>,
) -> (Scene, (f32, f32)) {
    let shown = bubble(note, others, look, measure);
    let placement = place(
        row,
        window.body,
        (shown.width, shown.height),
        Frame::new(-10000.0, -10000.0, 20000.0, 20000.0),
        &window.keep_clear,
        window.inside.as_ref(),
        &Metrics::tokens(look.theme.is_rounded()),
    );
    let drawn = bubble_scene(&shown, &placement, look, measure);
    let target = (placement.window.x, placement.window.y);
    let (left, top) = at.unwrap_or(target);
    let x = left - drawn.body.x;
    let y = top - drawn.body.y;
    // 吹き出しがウィンドウの上にはみ出すときは，全体を下へずらす
    let shift = (-y).max(0.0);
    let mut draws: Vec<Draw> = window
        .draws
        .into_iter()
        .map(|draw| draw.offset(0.0, shift))
        .collect();
    draws.extend(
        drawn
            .draws
            .into_iter()
            .map(|draw| draw.offset(x, y + shift)),
    );
    let width = window.width.max(x + drawn.width);
    let height = (window.height + shift).max(y + shift + drawn.height);
    let scene = Scene {
        width,
        height,
        body: window.body.offset(0.0, shift),
        draws,
        hits: window
            .hits
            .into_iter()
            .map(|hit| super::Hit {
                frame: hit.frame.offset(0.0, shift),
                target: hit.target,
            })
            .collect(),
        keep_clear: window
            .keep_clear
            .into_iter()
            .map(|frame| frame.offset(0.0, shift))
            .collect(),
        inside: window.inside.map(|inside| inside.offset(0.0, shift)),
        mirrored: window.mirrored,
    };
    (scene, target)
}

#[cfg(test)]
mod tests {
    use super::*;

    const METRICS: Metrics = Metrics {
        width: 288.0,
        padding: 12.0,
        radius: 12.0,
        pointer_length: 8.0,
        pointer_width: 16.0,
        gap: 4.0,
        screen_margin: 12.0,
    };
    const SCREEN: Frame = Frame {
        x: 0.0,
        y: 0.0,
        width: 1200.0,
        height: 800.0,
    };

    /// ウィンドウ・選んでいる行・覆わない物
    type Setup = (Frame, Frame, Vec<Frame>);

    /// 一覧のウィンドウ(幅 300)．行の背景はウィンドウの左右の余白 12 の内側
    fn list(x: f32, y: f32, selected: usize) -> Setup {
        let window = Frame::new(x, y, 300.0, 200.0);
        let rows: Vec<Frame> = (0..4)
            .map(|index| Frame::new(x + 12.0, y + 12.0 + 28.0 * index as f32, 276.0, 24.0))
            .collect();
        let footer = Frame::new(x + 12.0, y + 160.0, 276.0, 28.0);
        let mut obstacles: Vec<Frame> = (0..4)
            .filter(|index| *index != selected)
            .map(|index| rows[index])
            .collect();
        obstacles.push(footer);
        (window, rows[selected], obstacles)
    }

    /// 足元の案内が長くて横に広い分岐図のウィンドウ(幅 800)．枝の行は左に寄り，足元はウィンドウの幅いっぱい
    fn wide_branch(selected: usize) -> Setup {
        let window = Frame::new(100.0, 100.0, 800.0, 220.0);
        let rows: Vec<Frame> = (0..4)
            .map(|index| Frame::new(220.0, 140.0 + 28.0 * index as f32, 120.0, 24.0))
            .collect();
        let mut obstacles = vec![
            Frame::new(112.0, 112.0, 60.0, 24.0),
            Frame::new(180.0, 112.0, 60.0, 24.0),
        ];
        obstacles.extend(
            (0..4)
                .filter(|index| *index != selected)
                .map(|index| rows[index]),
        );
        obstacles.push(Frame::new(112.0, 270.0, 776.0, 38.0));
        (window, rows[selected], obstacles)
    }

    fn placed(setup: &Setup, size: (f32, f32), screen: Frame) -> Placement {
        place(setup.1, setup.0, size, screen, &setup.2, None, &METRICS)
    }

    fn body(placement: &Placement) -> Frame {
        Frame::new(
            placement.window.x + placement.body.x,
            placement.window.y,
            placement.body.width,
            placement.body.height,
        )
    }

    /// 三角の頂点(画面の座標)
    fn tip(placement: &Placement) -> Point {
        let x = match placement.side {
            Side::Right => placement.window.x,
            Side::Left => placement.window.max_x(),
        };
        Point::new(x, placement.window.y + placement.pointer_y)
    }

    fn intersects(a: Frame, b: Frame) -> bool {
        a.x < b.max_x() && b.x < a.max_x() && a.y < b.max_y() && b.y < a.max_y()
    }

    #[test]
    fn 三角の頂点は選んでいる行の右の端から_inline_の所で行の縦の真ん中を指す() {
        let setup = list(100.0, 100.0, 1);
        let placement = placed(&setup, (288.0, 160.0), SCREEN);
        assert_eq!(placement.side, Side::Right);
        assert_eq!(tip(&placement).x - setup.1.max_x(), METRICS.gap);
        assert_eq!(tip(&placement).y, setup.1.mid_y());
        assert_eq!(placement.window.y, setup.0.y);
    }

    #[test]
    fn 広いウィンドウでも三角は選んでいる行のすぐ横で_ほかの候補と幹と足元を覆わない() {
        for selected in 0..4 {
            let setup = wide_branch(selected);
            let placement = placed(&setup, (288.0, 110.0), SCREEN);
            assert_eq!(
                tip(&placement).x - setup.1.max_x(),
                METRICS.gap,
                "{selected}"
            );
            assert_eq!(tip(&placement).y, setup.1.mid_y(), "{selected}");
            for obstacle in &setup.2 {
                assert!(
                    !intersects(body(&placement), *obstacle),
                    "{selected}: {obstacle:?}"
                );
            }
        }
    }

    #[test]
    fn ウィンドウの左右に入らない幅の広いウィンドウでは_ウィンドウの中の行の文字のすぐ右に置き_ほかの候補の文字と足元を覆わない(
    ) {
        // 縦長の画面(x 1920〜3000)の右に寄った幅の広い一覧(Windows の PC で見た場面)
        let screen = Frame::new(1920.0, -383.0, 1080.0, 1920.0);
        let window = Frame::new(1982.0, -192.0, 899.0, 265.0);
        let rows: Vec<Frame> = (0..5)
            .map(|index| Frame::new(1994.0, -180.0 + 28.0 * index as f32, 875.0, 28.0))
            .collect();
        let texts: Vec<Frame> = rows
            .iter()
            .map(|row| Frame::new(row.x, row.y, 70.0, row.height))
            .collect();
        let footer = Frame::new(1982.0, 41.0, 899.0, 32.0);
        let selected = 4;
        let mut obstacles: Vec<Frame> = (0..5)
            .filter(|index| *index != selected)
            .map(|index| rows[index])
            .collect();
        obstacles.push(footer);
        let mut inside_obstacles: Vec<Frame> = (0..5)
            .filter(|index| *index != selected)
            .map(|index| texts[index])
            .collect();
        inside_obstacles.push(footer);
        let inside = Inside {
            content: texts[selected],
            obstacles: inside_obstacles,
        };
        let size = (288.0, 100.0);
        let placement = place(
            rows[selected],
            window,
            size,
            screen,
            &obstacles,
            Some(&inside),
            &METRICS,
        );
        assert_eq!(placement.side, Side::Right);
        assert_eq!(tip(&placement).x - texts[selected].max_x(), METRICS.gap);
        assert_eq!(tip(&placement).y, rows[selected].mid_y());
        for obstacle in &inside.obstacles {
            assert!(!intersects(body(&placement), *obstacle), "{obstacle:?}");
        }
        // ウィンドウの中に置かない場面(分岐図など)では，今までどおり画面の中へ寄せる
        let fallback = place(
            rows[selected],
            window,
            size,
            screen,
            &obstacles,
            None,
            &METRICS,
        );
        assert_eq!(
            fallback.window.max_x(),
            screen.max_x() - METRICS.screen_margin
        );
    }

    #[test]
    fn 足元を覆う高さなら上へ寄せ_三角は行を指したまま() {
        let setup = wide_branch(3);
        let placement = placed(&setup, (288.0, 110.0), SCREEN);
        let footer = *setup.2.last().expect("足元");
        assert!(body(&placement).max_y() <= footer.y - METRICS.gap);
        assert_eq!(tip(&placement).y, setup.1.mid_y());
    }

    #[test]
    fn 行の横に入らなければウィンドウの外の右_画面に入らなければ左に出す() {
        let tall = placed(
            &wide_branch(1),
            (288.0, 400.0),
            Frame::new(0.0, 0.0, 1400.0, 800.0),
        );
        assert_eq!(tall.side, Side::Right);
        assert_eq!(tall.window.x, 100.0 + 800.0 + METRICS.gap);
        let near_edge = placed(&list(880.0, 100.0, 0), (288.0, 160.0), SCREEN);
        assert_eq!(near_edge.side, Side::Left);
        assert_eq!(near_edge.window.max_x(), 880.0 - METRICS.gap);
        assert_eq!(tip(&near_edge).y, 100.0 + 12.0 + 12.0);
    }

    #[test]
    fn 画面の下に入らなければ上へ寄せ_画面の端とのあいだを空ける() {
        // ウィンドウの上の端にそろえると画面の下に入らない
        let setup = list(100.0, 650.0, 3);
        let placement = placed(&setup, (288.0, 160.0), SCREEN);
        assert!(placement.window.max_y() <= SCREEN.max_y() - METRICS.screen_margin);
        assert_eq!(tip(&placement).y, setup.1.mid_y());
    }

    #[test]
    fn 吹き出しの上の端は候補のウィンドウの上の端にそろえ_候補を移っても三角だけが動く() {
        for selected in 0..4 {
            let setup = list(100.0, 100.0, selected);
            let placement = placed(&setup, (288.0, 160.0), SCREEN);
            assert_eq!(placement.window.y, setup.0.y, "{selected}");
            assert_eq!(tip(&placement).y, setup.1.mid_y(), "{selected}");
        }
    }

    #[test]
    fn 入力中の文字の行がウィンドウのすぐ上にあっても吹き出しの上の端はウィンドウの上の端にそろう()
    {
        // 入力位置と候補のウィンドウのあいだは ANCHOR_GAP の 2(gap の 4 より狭い)
        let mut setup = list(100.0, 100.0, 1);
        setup.2.push(Frame::new(0.0, 80.0, 1200.0, 18.0));
        let placement = placed(&setup, (288.0, 160.0), SCREEN);
        assert_eq!(placement.window.y, setup.0.y);
        assert_eq!(tip(&placement).y, setup.1.mid_y());
    }

    #[test]
    fn 負の座標の画面でも画面の中に置き_右の端では左に出す() {
        // メインの画面の左上に置いた 2 枚目の画面(Windows の PC の配置)
        let screen = Frame::new(-1920.0, -300.0, 1920.0, 1080.0);
        let inside = |placement: &Placement| {
            let margin = METRICS.screen_margin;
            placement.window.x >= screen.x + margin
                && placement.window.max_x() <= screen.max_x() - margin
                && placement.window.y >= screen.y + margin
                && placement.window.max_y() <= screen.max_y() - margin
        };
        let middle = list(-1200.0, -200.0, 1);
        let right = placed(&middle, (288.0, 160.0), screen);
        assert_eq!(right.side, Side::Right);
        assert_eq!(right.window.y, middle.0.y);
        assert_eq!(tip(&right).y, middle.1.mid_y());
        assert!(inside(&right));
        let edge = list(-320.0, -200.0, 1);
        let left = placed(&edge, (288.0, 160.0), screen);
        assert_eq!(left.side, Side::Left);
        assert_eq!(left.window.max_x(), edge.0.x - METRICS.gap);
        assert_eq!(tip(&left).y, edge.1.mid_y());
        assert!(inside(&left));
    }

    #[test]
    fn ウィンドウが入力位置の上にあって吹き出しがウィンドウより高いときは入力中の文字を覆わない() {
        let mut setup = list(100.0, 500.0, 1);
        // 入力中の文字の行はウィンドウの下(あいだ 2)
        let caret = Frame::new(0.0, 702.0, 1200.0, 18.0);
        setup.2.push(caret);
        let placement = placed(&setup, (288.0, 260.0), SCREEN);
        assert!(placement.window.max_y() <= caret.y - METRICS.gap);
        assert_eq!(tip(&placement).y, setup.1.mid_y());
        assert!(!intersects(body(&placement), caret));
    }

    #[test]
    fn 三角が行に届かないときだけ届くところまで下げる() {
        let setup = list(100.0, 100.0, 3);
        let short = placed(&setup, (288.0, 100.0), SCREEN);
        assert!(short.window.y > setup.0.y);
        assert_eq!(
            short.pointer_y,
            100.0 - METRICS.radius - METRICS.pointer_width / 2.0
        );
        assert_eq!(tip(&short).y, setup.1.mid_y());
    }

    #[test]
    fn 候補のウィンドウより高い吹き出しもウィンドウの上の端にそろえる() {
        let setup = list(100.0, 100.0, 1);
        let placement = placed(&setup, (288.0, 260.0), SCREEN);
        assert_eq!(placement.window.y, setup.0.y);
        assert_eq!(tip(&placement).y, setup.1.mid_y());
    }

    #[test]
    fn 枠線は三角まで途切れずにつながる() {
        for x in [100.0, 880.0] {
            let placement = placed(&list(x, 100.0, 1), (288.0, 160.0), SCREEN);
            let figure = outline(&placement, &METRICS, 1.0);
            let points: Vec<Point> = figure
                .segments
                .iter()
                .map(|segment| match segment {
                    Segment::Line(to) | Segment::Arc { to, .. } => *to,
                })
                .collect();
            assert_eq!(*points.last().expect("点"), figure.start);
            let tip_x = match placement.side {
                Side::Right => 0.5,
                Side::Left => placement.window.width - 0.5,
            };
            assert!(points
                .iter()
                .any(|point| point.x == tip_x && point.y == placement.pointer_y));
        }
    }
}
