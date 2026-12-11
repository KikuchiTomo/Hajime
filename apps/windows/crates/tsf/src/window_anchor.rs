#![forbid(unsafe_code)]

//! 入力位置を読めない入力先で，候補ウィンドウやモード表示を置く基準
//!
//! 入力位置を知らせないアプリ(ゲームなど)では，基準を送らないとエンジンは前に使った別のアプリの位置を使う．
//! 入力先のウィンドウの中の決まった場所を基準にして，別のモニターやアプリの外に出ないようにする

use ipc::Rect;

/// 基準の左端．ウィンドウの左端から，幅をこの数で割った分だけ内側
const HORIZONTAL_DIVISOR: i32 = 8;
/// 基準の上下の位置．ウィンドウの上端から，高さの NUMERATOR / DENOMINATOR だけ下
/// (チャットの欄は下のほうにあることが多い．候補ウィンドウは基準の下に出るので，下端より少し上にする)
const VERTICAL_NUMERATOR: i32 = 2;
const VERTICAL_DENOMINATOR: i32 = 3;

/// 入力先のウィンドウの矩形(画面の座標)から基準を作る．大きさの無いウィンドウでは None
pub fn fallback(window: &Rect) -> Option<Rect> {
    if window.width <= 0 || window.height <= 0 {
        return None;
    }
    Some(Rect {
        x: window.x + window.width / HORIZONTAL_DIVISOR,
        y: window.y + window.height / VERTICAL_DENOMINATOR * VERTICAL_NUMERATOR,
        width: 1,
        height: 0,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rect(x: i32, y: i32, width: i32, height: i32) -> Rect {
        Rect {
            x,
            y,
            width,
            height,
        }
    }

    #[test]
    fn anchor_is_inside_the_window() {
        for window in [
            rect(0, 0, 1920, 1080),
            rect(100, 50, 800, 600),
            rect(-1920, 0, 1920, 1080),
            rect(2560, -300, 1280, 720),
            rect(10, 10, 1, 1),
        ] {
            let anchor = fallback(&window).unwrap();
            assert!(anchor.x >= window.x && anchor.x < window.x + window.width);
            assert!(anchor.y >= window.y && anchor.y < window.y + window.height);
        }
    }

    #[test]
    fn anchor_is_in_the_lower_left() {
        let anchor = fallback(&rect(100, 50, 800, 600)).unwrap();
        assert_eq!((anchor.x, anchor.y), (200, 450));
        assert_eq!((anchor.width, anchor.height), (1, 0));
    }

    #[test]
    fn window_without_size_has_no_anchor() {
        assert_eq!(fallback(&rect(0, 0, 0, 600)), None);
        assert_eq!(fallback(&rect(0, 0, 800, 0)), None);
        assert_eq!(fallback(&rect(0, 0, -5, -5)), None);
    }
}
