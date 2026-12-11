#![forbid(unsafe_code)]

//! キーなどのアイコンの形．macOS の SF Symbols(arrow.up・shift・arrow.right.to.line・escape など)に当たる線画を，
//! 正方形の枠の中の折れ線で決める．描く層は折れ線を同じ太さの線でなぞるだけにし，形をここで確かめられるようにする

use crate::geometry::{Frame, Point};
use crate::keys::Icon;
use std::f32::consts::PI;

/// 1 本の折れ線．closed なら最後の点から最初の点へ閉じる
#[derive(Debug, Clone, PartialEq)]
pub struct Figure {
    pub points: Vec<Point>,
    pub closed: bool,
}

/// 枠の 0〜1 の座標で書いた折れ線
type Unit = &'static [(f32, f32)];

const ARROW_UP: &[Unit] = &[
    &[(0.5, 0.88), (0.5, 0.14)],
    &[(0.2, 0.44), (0.5, 0.14), (0.8, 0.44)],
];
const LEFT_RIGHT: &[Unit] = &[
    &[(0.08, 0.5), (0.92, 0.5)],
    &[(0.3, 0.28), (0.08, 0.5), (0.3, 0.72)],
    &[(0.7, 0.28), (0.92, 0.5), (0.7, 0.72)],
];
/// ⇧ の形(中の空いた上向きの矢印)．閉じた折れ線
const SHIFT: Unit = &[
    (0.5, 0.1),
    (0.92, 0.52),
    (0.69, 0.52),
    (0.69, 0.9),
    (0.31, 0.9),
    (0.31, 0.52),
    (0.08, 0.52),
];
/// →| の形
const TAB: &[Unit] = &[
    &[(0.08, 0.5), (0.72, 0.5)],
    &[(0.46, 0.24), (0.72, 0.5), (0.46, 0.76)],
    &[(0.92, 0.2), (0.92, 0.8)],
];
/// ⎵ の形
const SPACE: &[Unit] = &[&[(0.06, 0.52), (0.06, 0.8), (0.94, 0.8), (0.94, 0.52)]];
/// ↵ の形
const ENTER: &[Unit] = &[
    &[(0.86, 0.16), (0.86, 0.62), (0.14, 0.62)],
    &[(0.36, 0.4), (0.14, 0.62), (0.36, 0.84)],
];
/// ⌫ の形(左を尖らせた形と ×)
const BACKSPACE_FRAME: Unit = &[
    (0.34, 0.2),
    (0.94, 0.2),
    (0.94, 0.8),
    (0.34, 0.8),
    (0.06, 0.5),
];
const BACKSPACE_CROSS: &[Unit] = &[&[(0.5, 0.36), (0.78, 0.64)], &[(0.78, 0.36), (0.5, 0.64)]];
/// ⎋ の矢印(左上へ抜ける)
const ESCAPE_ARROW: &[Unit] = &[
    &[(0.5, 0.5), (0.12, 0.12)],
    &[(0.12, 0.4), (0.12, 0.12), (0.4, 0.12)],
];
/// ⎋ の円の半径と，左上で円を切る角度(度．右が 0 で時計回り)
const ESCAPE_RADIUS: f32 = 0.38;
const ESCAPE_GAP_FROM: f32 = 195.0;
const ESCAPE_GAP_TO: f32 = 255.0;
/// 円を折れ線にするときの 1 周の分け方
const CIRCLE_STEPS: usize = 36;
/// ✦ の形(4 つの尖りの星)と，右上の小さな星
const SPARKLE: Unit = &[
    (0.4, 0.14),
    (0.5, 0.48),
    (0.82, 0.58),
    (0.5, 0.68),
    (0.4, 0.94),
    (0.3, 0.68),
    (0.04, 0.58),
    (0.3, 0.48),
];
const SPARKLE_SMALL: &[Unit] = &[&[(0.8, 0.06), (0.8, 0.34)], &[(0.66, 0.2), (0.94, 0.2)]];
/// 電球の球の中心と半径，口金の線
const BULB_CENTER: (f32, f32) = (0.5, 0.4);
const BULB_RADIUS: f32 = 0.3;
const BULB_BASE: &[Unit] = &[
    &[(0.36, 0.66), (0.36, 0.8), (0.64, 0.8), (0.64, 0.66)],
    &[(0.4, 0.94), (0.6, 0.94)],
];

/// ウィンドウの形(外枠と，題の帯の下の線)
const WINDOW_FRAME: Unit = &[(0.06, 0.16), (0.94, 0.16), (0.94, 0.84), (0.06, 0.84)];
const WINDOW_BAR: &[Unit] = &[&[(0.06, 0.36), (0.94, 0.36)]];
/// 地球の外の円の半径，経線の楕円の横の半径，緯線
const GLOBE_RADIUS: f32 = 0.44;
const GLOBE_MERIDIAN: f32 = 0.2;
const GLOBE_LINES: &[Unit] = &[&[(0.06, 0.5), (0.94, 0.5)], &[(0.5, 0.06), (0.5, 0.94)]];
/// 書類の形(右上を折った紙と，折り目)
const DOCUMENT: Unit = &[
    (0.18, 0.06),
    (0.6, 0.06),
    (0.82, 0.28),
    (0.82, 0.94),
    (0.18, 0.94),
];
const DOCUMENT_FOLD: &[Unit] = &[&[(0.6, 0.06), (0.6, 0.28), (0.82, 0.28)]];
/// 重なった 2 枚の板(上の板と，下の板の見える枠線)
const LAYERS_TOP: Unit = &[(0.5, 0.1), (0.94, 0.34), (0.5, 0.58), (0.06, 0.34)];
const LAYERS_BOTTOM: &[Unit] = &[&[(0.06, 0.6), (0.5, 0.84), (0.94, 0.6)]];
/// 閉じた本(表紙の外枠と，小口の線，背の線)．表紙に「あ」を入れた辞書のアイコンは線画では小さすぎて読めないので，本の形だけにする
const BOOK_COVER: Unit = &[(0.18, 0.06), (0.84, 0.06), (0.84, 0.94), (0.18, 0.94)];
const BOOK_LINES: &[Unit] = &[&[(0.18, 0.76), (0.84, 0.76)], &[(0.34, 0.06), (0.34, 0.76)]];
/// 耳の外側の弧の中心と半径，弧を描く角度(度．右が 0 で時計回り)と，耳たぶへ下りる線
const EAR_CENTER: (f32, f32) = (0.52, 0.4);
const EAR_RADIUS: f32 = 0.32;
const EAR_FROM: f32 = 170.0;
const EAR_TO: f32 = 420.0;
const EAR_LOBE: Unit = &[(0.58, 0.86), (0.44, 0.94), (0.32, 0.86)];
/// 耳の内側の渦の半径と角度，渦の先の線
const EAR_INNER_RADIUS: f32 = 0.14;
const EAR_INNER_FROM: f32 = 180.0;
const EAR_INNER_TO: f32 = 380.0;
const EAR_INNER_TAIL: (f32, f32) = (0.56, 0.62);

pub fn figures(icon: Icon, frame: Frame) -> Vec<Figure> {
    let place =
        |(x, y): (f32, f32)| Point::new(frame.x + x * frame.width, frame.y + y * frame.height);
    // center を中心に，from から to の角度(度)までの弧の点
    let arc = |center: (f32, f32), radius: f32, from: f32, to: f32| -> Vec<Point> {
        (0..=CIRCLE_STEPS)
            .map(|step| {
                let degrees = from + (to - from) * step as f32 / CIRCLE_STEPS as f32;
                let radians = degrees * PI / 180.0;
                place((
                    center.0 + radius * radians.cos(),
                    center.1 + radius * radians.sin(),
                ))
            })
            .collect()
    };
    let open = |lines: &[Unit], turn: fn((f32, f32)) -> (f32, f32)| {
        lines
            .iter()
            .map(|line| Figure {
                points: line.iter().map(|point| place(turn(*point))).collect(),
                closed: false,
            })
            .collect::<Vec<_>>()
    };
    match icon {
        Icon::Up => open(ARROW_UP, |p| p),
        Icon::Down => open(ARROW_UP, |(x, y)| (x, 1.0 - y)),
        Icon::Left => open(ARROW_UP, |(x, y)| (y, x)),
        Icon::Right => open(ARROW_UP, |(x, y)| (1.0 - y, x)),
        Icon::LeftRight => open(LEFT_RIGHT, |p| p),
        Icon::Shift => vec![Figure {
            points: SHIFT.iter().map(|point| place(*point)).collect(),
            closed: true,
        }],
        Icon::Tab => open(TAB, |p| p),
        Icon::Space => open(SPACE, |p| p),
        Icon::Enter => open(ENTER, |p| p),
        Icon::Backspace => {
            let mut figures = vec![Figure {
                points: BACKSPACE_FRAME.iter().map(|point| place(*point)).collect(),
                closed: true,
            }];
            figures.extend(open(BACKSPACE_CROSS, |p| p));
            figures
        }
        Icon::Sparkle => {
            let mut figures = vec![Figure {
                points: SPARKLE.iter().map(|point| place(*point)).collect(),
                closed: true,
            }];
            figures.extend(open(SPARKLE_SMALL, |p| p));
            figures
        }
        Icon::Lightbulb => {
            // 球は下を開けた円(口金につなぐ)
            let arc = (0..=CIRCLE_STEPS)
                .map(|step| {
                    let degrees = 120.0 + 300.0 * step as f32 / CIRCLE_STEPS as f32;
                    let radians = degrees * PI / 180.0;
                    place((
                        BULB_CENTER.0 + BULB_RADIUS * radians.cos(),
                        BULB_CENTER.1 + BULB_RADIUS * radians.sin(),
                    ))
                })
                .collect();
            let mut figures = vec![Figure {
                points: arc,
                closed: false,
            }];
            figures.extend(open(BULB_BASE, |p| p));
            figures
        }
        Icon::Window => {
            let mut figures = vec![Figure {
                points: WINDOW_FRAME.iter().map(|point| place(*point)).collect(),
                closed: true,
            }];
            figures.extend(open(WINDOW_BAR, |p| p));
            figures
        }
        Icon::Globe => {
            // 外の円と，縦長の楕円(経線)．円は 1 周を折れ線にする
            let ellipse = |radius_x: f32| Figure {
                points: (0..CIRCLE_STEPS)
                    .map(|step| {
                        let radians = 2.0 * PI * step as f32 / CIRCLE_STEPS as f32;
                        place((
                            0.5 + radius_x * radians.cos(),
                            0.5 + GLOBE_RADIUS * radians.sin(),
                        ))
                    })
                    .collect(),
                closed: true,
            };
            let mut figures = vec![ellipse(GLOBE_RADIUS), ellipse(GLOBE_MERIDIAN)];
            figures.extend(open(GLOBE_LINES, |p| p));
            figures
        }
        Icon::Document => {
            let mut figures = vec![Figure {
                points: DOCUMENT.iter().map(|point| place(*point)).collect(),
                closed: true,
            }];
            figures.extend(open(DOCUMENT_FOLD, |p| p));
            figures
        }
        Icon::Layers => {
            let mut figures = vec![Figure {
                points: LAYERS_TOP.iter().map(|point| place(*point)).collect(),
                closed: true,
            }];
            figures.extend(open(LAYERS_BOTTOM, |p| p));
            figures
        }
        Icon::Book => {
            let mut figures = vec![Figure {
                points: BOOK_COVER.iter().map(|point| place(*point)).collect(),
                closed: true,
            }];
            figures.extend(open(BOOK_LINES, |p| p));
            figures
        }
        Icon::Ear => {
            // 外側の弧から耳たぶへ下り，内側の渦を別に描く
            let mut outer = arc(EAR_CENTER, EAR_RADIUS, EAR_FROM, EAR_TO);
            outer.extend(EAR_LOBE.iter().map(|point| place(*point)));
            let mut inner = arc(EAR_CENTER, EAR_INNER_RADIUS, EAR_INNER_FROM, EAR_INNER_TO);
            inner.push(place(EAR_INNER_TAIL));
            vec![
                Figure {
                    points: outer,
                    closed: false,
                },
                Figure {
                    points: inner,
                    closed: false,
                },
            ]
        }
        Icon::Escape => {
            let span = 360.0 - (ESCAPE_GAP_TO - ESCAPE_GAP_FROM);
            let arc = (0..=CIRCLE_STEPS)
                .map(|step| {
                    let degrees = ESCAPE_GAP_TO + span * step as f32 / CIRCLE_STEPS as f32;
                    let radians = degrees * PI / 180.0;
                    place((
                        0.5 + ESCAPE_RADIUS * radians.cos(),
                        0.5 + ESCAPE_RADIUS * radians.sin(),
                    ))
                })
                .collect();
            let mut figures = vec![Figure {
                points: arc,
                closed: false,
            }];
            figures.extend(open(ESCAPE_ARROW, |p| p));
            figures
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ALL: [Icon; 19] = [
        Icon::Up,
        Icon::Down,
        Icon::Left,
        Icon::Right,
        Icon::LeftRight,
        Icon::Shift,
        Icon::Tab,
        Icon::Space,
        Icon::Enter,
        Icon::Escape,
        Icon::Backspace,
        Icon::Sparkle,
        Icon::Lightbulb,
        Icon::Window,
        Icon::Globe,
        Icon::Document,
        Icon::Layers,
        Icon::Book,
        Icon::Ear,
    ];

    #[test]
    fn アイコンは枠からはみ出さない() {
        let frame = Frame::new(10.0, 20.0, 11.0, 11.0);
        for icon in ALL {
            let figures = figures(icon, frame);
            assert!(!figures.is_empty());
            for point in figures.iter().flat_map(|figure| &figure.points) {
                assert!(point.x >= frame.x && point.x <= frame.max_x(), "{icon:?}");
                assert!(point.y >= frame.y && point.y <= frame.max_y(), "{icon:?}");
            }
        }
    }

    #[test]
    fn 矢印は向きのとおりに尖る() {
        let frame = Frame::new(0.0, 0.0, 10.0, 10.0);
        let tip = |icon| figures(icon, frame)[1].points[1];
        assert!(tip(Icon::Up).y < 5.0);
        assert!(tip(Icon::Down).y > 5.0);
        assert!(tip(Icon::Left).x < 5.0);
        assert!(tip(Icon::Right).x > 5.0);
    }
}
