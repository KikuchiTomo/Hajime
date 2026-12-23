#![forbid(unsafe_code)]

//! 機能の紹介の実演を写すカメラ．候補のウィンドウが出ていないあいだは打つ文に寄り，出たら文とウィンドウを一かたまりにして収める．
//! ウィンドウが閉じたあとに，小さい文だけが残らないようにするため．
//! 次の変換がすぐ続くときは寄り直さず，最後の結果だけを大きく見せる

use crate::app::wizard::show::Layout;
use crate::layout::Rect;

/// 実演の座標から窓の座標への移し方(窓 = 実演 × scale + (x, y))
#[derive(Debug, Clone, Copy, PartialEq)]
pub(super) struct Camera {
    pub scale: f32,
    pub x: f32,
    pub y: f32,
}

/// コマに何が写っているか
#[derive(Debug, Clone, Copy, PartialEq)]
pub(super) enum Shot {
    /// 打つ文だけ(文の範囲)．文が無ければ None
    Line(Option<Rect>),
    /// 文と候補のウィンドウ(両方を合わせた範囲)
    Window(Rect),
    /// 絵．決まった場所に描く
    Drawing,
}

/// 動く長さ(ミリ秒)
pub(super) const LENGTH: f32 = 560.0;
/// ウィンドウのコマに挟まれた，文だけの場面がこれより短ければ，寄り直さない(ミリ秒)
const PAUSE: f64 = 3200.0;
/// 文に寄ったときに，左右に残す幅
const LINE_MARGIN: f32 = 6.0;
/// 文に寄ったときの，文の上下の真ん中
const LINE_MIDDLE: f32 = 282.0;
/// 文に寄る倍率と，ウィンドウを収める倍率の上限
const LINE_LARGEST: f32 = 5.4;
const LINE_LARGEST_NARROW: f32 = 3.6;
const WINDOW_LARGEST: f32 = 1.7;

impl Camera {
    pub fn mix(self, to: Self, t: f32) -> Self {
        // 倍率は，比で進める(近づく速さが一定に見える)
        let part = |from: f32, to: f32| from + (to - from) * t;
        Self {
            scale: (part(self.scale.ln(), to.scale.ln())).exp(),
            x: part(self.x, to.x),
            y: part(self.y, to.y),
        }
    }
}

/// 実演に使える範囲(窓の座標)．題・押したキー・下のボタンを除く
pub(super) fn room(layout: Layout) -> Rect {
    match layout {
        Layout::Open => Rect::new(46.0, 132.0, 808.0, 358.0),
        Layout::Left => Rect::new(494.0, 84.0, 388.0, 456.0),
        Layout::Right => Rect::new(30.0, 84.0, 388.0, 456.0),
    }
}

pub(super) fn union(a: Rect, b: Rect) -> Rect {
    let (x, y) = (a.x.min(b.x), a.y.min(b.y));
    Rect::new(
        x,
        y,
        a.max_x().max(b.max_x()) - x,
        a.max_y().max(b.max_y()) - y,
    )
}

/// 文に寄る
fn line(bounds: Rect, layout: Layout) -> Camera {
    let room = room(layout);
    let largest = if layout == Layout::Open {
        LINE_LARGEST
    } else {
        LINE_LARGEST_NARROW
    };
    let scale = ((room.width - LINE_MARGIN * 2.0) / bounds.width.max(1.0)).min(largest);
    Camera {
        scale,
        x: room.x + LINE_MARGIN - bounds.x * scale,
        y: LINE_MIDDLE - (bounds.y + bounds.height / 2.0) * scale,
    }
}

/// 文とウィンドウを，範囲の真ん中に収める
fn window(bounds: Rect, layout: Layout) -> Camera {
    let room = room(layout);
    let scale = (room.width / bounds.width.max(1.0))
        .min(room.height / bounds.height.max(1.0))
        .min(WINDOW_LARGEST);
    Camera {
        scale,
        x: room.x + (room.width - bounds.width * scale) / 2.0 - bounds.x * scale,
        y: room.y + (room.height - bounds.height * scale) / 2.0 - bounds.y * scale,
    }
}

/// コマごとのカメラ．続いている同じ種類のコマは，1 つの構図で写す(打つたびに動かない)
pub(super) fn plan(shots: &[(Shot, f64)], layout: Layout, drawing: Camera) -> Vec<Camera> {
    let same = |a: &Shot, b: &Shot| std::mem::discriminant(a) == std::mem::discriminant(b);
    // 同じ種類が続く範囲ごとにまとめる
    let mut runs: Vec<(usize, usize)> = Vec::new();
    for index in 0..shots.len() {
        match runs.last_mut() {
            Some((_, end)) if same(&shots[*end - 1].0, &shots[index].0) => *end = index + 1,
            _ => runs.push((index, index + 1)),
        }
    }
    let mut cameras: Vec<Option<Camera>> = runs
        .iter()
        .map(|(start, end)| {
            let run = &shots[*start..*end];
            let bounds = run
                .iter()
                .filter_map(|(shot, _)| match shot {
                    Shot::Line(bounds) => *bounds,
                    Shot::Window(bounds) => Some(*bounds),
                    Shot::Drawing => None,
                })
                .reduce(union);
            match (run[0].0, bounds) {
                (Shot::Drawing, _) => Some(drawing),
                (Shot::Line(_), Some(bounds)) => Some(line(bounds, layout)),
                (Shot::Window(_), Some(bounds)) => Some(window(bounds, layout)),
                (_, None) => None,
            }
        })
        .collect();
    for index in 1..runs.len().saturating_sub(1) {
        let (start, end) = runs[index];
        let length: f64 = shots[start..end].iter().map(|(_, length)| length).sum();
        let between = matches!(shots[start].0, Shot::Line(_))
            && matches!(shots[runs[index - 1].0].0, Shot::Window(_))
            && matches!(shots[runs[index + 1].0].0, Shot::Window(_));
        if between && length < PAUSE {
            cameras[index] = cameras[index - 1];
        }
    }
    // 何も写っていない所は，次(無ければ前)の構図にする
    for index in (0..cameras.len()).rev() {
        if cameras[index].is_none() {
            cameras[index] = cameras.get(index + 1).copied().flatten();
        }
    }
    let mut last = drawing;
    let mut planned = Vec::with_capacity(shots.len());
    for ((start, end), camera) in runs.iter().zip(cameras) {
        last = camera.unwrap_or(last);
        planned.extend(std::iter::repeat_n(last, end - start));
    }
    planned
}

#[cfg(test)]
mod tests {
    use super::*;

    const DRAWING: Camera = Camera {
        scale: 1.3,
        x: 0.0,
        y: 0.0,
    };
    const TEXT: Rect = Rect {
        x: 36.0,
        y: 108.0,
        width: 90.0,
        height: 22.0,
    };
    const BOTH: Rect = Rect {
        x: 24.0,
        y: 108.0,
        width: 260.0,
        height: 240.0,
    };

    #[test]
    fn ウィンドウが閉じたら結果に寄る() {
        let cameras = plan(
            &[
                (Shot::Line(None), 500.0),
                (Shot::Line(Some(TEXT)), 900.0),
                (Shot::Window(BOTH), 1500.0),
                (Shot::Line(Some(TEXT)), 1700.0),
            ],
            Layout::Open,
            DRAWING,
        );
        assert_eq!(cameras[0], cameras[1]);
        assert_eq!(cameras[1], cameras[3]);
        assert!(cameras[1].scale > cameras[2].scale * 2.0);
        // 文とウィンドウは，使える範囲に収まる
        let (camera, room) = (cameras[2], room(Layout::Open));
        assert!(BOTH.x * camera.scale + camera.x >= room.x - 0.1);
        assert!(BOTH.max_y() * camera.scale + camera.y <= room.max_y() + 0.1);
    }

    #[test]
    fn 次の変換がすぐ続くときは寄り直さない() {
        let shots = |pause: f64| {
            plan(
                &[
                    (Shot::Window(BOTH), 900.0),
                    (Shot::Line(Some(TEXT)), pause),
                    (Shot::Window(BOTH), 900.0),
                    (Shot::Line(Some(TEXT)), 900.0),
                ],
                Layout::Left,
                DRAWING,
            )
        };
        let quick = shots(1200.0);
        assert_eq!(quick[1], quick[0]);
        assert_ne!(quick[3], quick[0]);
        let slow = shots(4000.0);
        assert_ne!(slow[1], slow[0]);
    }

    #[test]
    fn 絵は決まった場所に描く() {
        let cameras = plan(
            &[(Shot::Line(None), 1.0), (Shot::Drawing, 1.0)],
            Layout::Right,
            DRAWING,
        );
        assert_eq!(cameras, vec![DRAWING, DRAWING]);
    }
}
