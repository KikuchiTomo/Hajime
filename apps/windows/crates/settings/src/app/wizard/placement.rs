#![forbid(unsafe_code)]

//! ウィザードのウィンドウの置き場所と大きさ

use super::super::ffi::BASE_DPI;

/// 使える範囲(左・上・右・下)の真ん中に，大きさ size のものを置く左上の点．入り切らない向きは，左と上の端にそろえる
pub(super) fn centered(area: (i32, i32, i32, i32), size: (i32, i32)) -> (i32, i32) {
    let (left, top, right, bottom) = area;
    (
        left + ((right - left - size.0) / 2).max(0),
        top + ((bottom - top - size.1) / 2).max(0),
    )
}

/// 左上が corner，大きさ size のものを，使える範囲 area に入る所まで動かした左上の点
pub(super) fn inside(
    area: (i32, i32, i32, i32),
    corner: (i32, i32),
    size: (i32, i32),
) -> (i32, i32) {
    let (left, top, right, bottom) = area;
    (
        corner.0.min(right - size.0).max(left),
        corner.1.min(bottom - size.1).max(top),
    )
}

/// 中身 size(96dpi の値)と枠 frame が，使える範囲 area に収まる DPI．画面の DPI(dpi)で収まるなら，そのまま使う．
/// 低い DPI で描くと，文字も部品も同じ割合で小さくなる
pub(super) fn fitting_dpi(
    dpi: u32,
    area: (i32, i32, i32, i32),
    frame: (i32, i32),
    size: (f32, f32),
) -> u32 {
    let (left, top, right, bottom) = area;
    let ratio = |available: i32, frame: i32, size: f32| (available - frame) as f32 / size;
    let fitting = ratio(right.saturating_sub(left), frame.0, size.0).min(ratio(
        bottom.saturating_sub(top),
        frame.1,
        size.1,
    )) * BASE_DPI as f32;
    // 使える範囲を読めないとき(0 以下)は，縮めない
    if fitting < 1.0 {
        dpi
    } else {
        dpi.min(fitting as u32)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SIZE: (f32, f32) = (900.0, 600.0);

    #[test]
    fn はみ出したときだけ動かす() {
        let area = (0, 0, 1920, 1010);
        assert_eq!(inside(area, (324, 10), (1440, 1008)), (324, 2));
        assert_eq!(inside(area, (300, 200), (916, 639)), (300, 200));
        assert_eq!(
            inside((-1280, 200, 0, 1184), (-1300, 700), (916, 639)),
            (-1280, 545)
        );
    }

    #[test]
    fn 収まる画面では縮めない() {
        // 1920x1080 の 100% と 150%，1366x768 の 100%
        assert_eq!(fitting_dpi(96, (0, 0, 1920, 1040), (16, 39), SIZE), 96);
        assert_eq!(fitting_dpi(144, (0, 0, 1920, 1020), (22, 56), SIZE), 144);
        assert_eq!(fitting_dpi(96, (0, 0, 1366, 728), (16, 39), SIZE), 96);
        // 使える範囲が分からないとき
        assert_eq!(
            fitting_dpi(192, (0, 0, i32::MAX, i32::MAX), (0, 0), SIZE),
            192
        );
        assert_eq!(fitting_dpi(192, (0, 0, 0, 0), (0, 0), SIZE), 192);
    }

    #[test]
    fn 入り切らない画面では全体が収まる大きさにする() {
        for (dpi, area, frame) in [
            (192, (0, 0, 1920, 984), (30, 78)),
            (120, (0, 0, 1366, 708), (18, 47)),
            (144, (0, 60, 1280, 720), (22, 56)),
            (192, (-1366, 0, 0, 672), (30, 78)),
        ] {
            let fitted = fitting_dpi(dpi, area, frame, SIZE);
            assert!(fitted < dpi);
            let px = |value: f32| (value * fitted as f32 / BASE_DPI as f32).round() as i32;
            assert!(px(SIZE.0) + frame.0 <= area.2 - area.0);
            assert!(px(SIZE.1) + frame.1 <= area.3 - area.1);
        }
    }

    #[test]
    fn 使える範囲の真ん中に置く() {
        // 1920x1080 の 150%．タスクバーは下
        assert_eq!(centered((0, 0, 1920, 1020), (1372, 956)), (274, 32));
        // タスクバーが上と左
        assert_eq!(centered((0, 60, 1920, 1080), (1372, 956)), (274, 92));
        assert_eq!(centered((93, 0, 1920, 1080), (1372, 956)), (320, 62));
        // 左にある 2 つ目の画面(座標が負)
        assert_eq!(centered((-1280, 200, 0, 1184), (916, 639)), (-1098, 372));
    }

    #[test]
    fn 入り切らないときは左と上の端にそろえる() {
        assert_eq!(centered((0, 40, 1366, 768), (1826, 1278)), (0, 40));
    }
}
