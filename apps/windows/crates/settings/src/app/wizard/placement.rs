#![forbid(unsafe_code)]

//! ウィザードのウィンドウの置き場所

/// 使える範囲(左・上・右・下)の真ん中に，大きさ size のものを置く左上の点．入り切らない向きは，左と上の端にそろえる
pub(super) fn centered(area: (i32, i32, i32, i32), size: (i32, i32)) -> (i32, i32) {
    let (left, top, right, bottom) = area;
    (
        left + ((right - left - size.0) / 2).max(0),
        top + ((bottom - top - size.1) / 2).max(0),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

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
