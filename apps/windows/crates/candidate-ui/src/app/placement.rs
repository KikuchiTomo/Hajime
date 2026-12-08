#![forbid(unsafe_code)]

//! 候補の窓と予測の窓を，入力位置と画面の使える範囲から置く場所を決める(core の PanelPlacement・PredictionPlacement と同じ決まり)．
//! 値から値を求めるだけで，OS の窓には触れない(Windows と Linux の窓が同じ決まりで置く)

/// 画面の上の長方形(画面のピクセル)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Edges {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl Edges {
    /// 画面の使える範囲が分からないときに使う，十分に広い範囲
    pub const UNBOUNDED: Self = Self {
        left: i32::MIN / 2,
        top: i32::MIN / 2,
        right: i32::MAX / 2,
        bottom: i32::MAX / 2,
    };

    /// 入力位置の行．幅と高さは 1 以上にする
    pub fn of_anchor(anchor: &ipc::Rect) -> Self {
        Self {
            left: anchor.x,
            top: anchor.y,
            right: anchor.x + anchor.width.max(1),
            bottom: anchor.y + anchor.height.max(1),
        }
    }
}

/// 入力位置に対して窓を置いた側
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Side {
    Above,
    Below,
}

/// 置いた窓の本体．次に置くときに，候補が並び始める辺を保つのに使う(macOS の PanelPlacement.Placement と同じ)
#[derive(Debug, Clone, Copy)]
pub struct Placed {
    /// 本体の左上
    pub x: i32,
    pub y: i32,
    pub side: Side,
    /// 置いたときの入力位置の行
    pub anchor: Edges,
}

/// 予測の窓の左上．anchor(組み立て中の文字)の右端から gap 空けて置き，縦は anchor の中央にそろえる．
/// 行より高い窓は，候補の窓の側(candidates)へは行と候補の窓のあいだ(candidate_gap)までしか出さない(入力中の候補の窓に重ねない)．
/// 画面の右に入らないときは，左へ寄せると組み立て中の文字に重なるので，画面の右端にそろえて候補の窓と反対の側の行の外に置く
/// (core の PredictionPlacement と同じ決まり)
pub fn beside(
    anchor: &Edges,
    work: &Edges,
    width: i32,
    height: i32,
    gap: i32,
    candidates: Side,
    candidate_gap: i32,
) -> (i32, i32) {
    let right = anchor.right + gap;
    let (x, y) = if right + width > work.right {
        let y = match candidates {
            Side::Below => anchor.top - gap - height,
            Side::Above => anchor.bottom + gap,
        };
        (work.right - width, y)
    } else {
        let centered = anchor.top + (anchor.bottom - anchor.top - height) / 2;
        let y = match candidates {
            Side::Below => centered.min(anchor.bottom + candidate_gap - height),
            Side::Above => centered.max(anchor.top - candidate_gap),
        };
        (right, y)
    };
    (x.max(work.left), y.min(work.bottom - height).max(work.top))
}

/// 窓の左上と置いた側．下に入れば下，入らなければ上に置く．keeping の側に置いていたら，入るかぎりその側に置き続ける．
/// どちらにも入らなければ画面の中に詰める．
/// held に前の窓を渡すと，候補が並び始める辺(上と左)を動かさない．上に置くときは，入力位置の行が上下に動いていなければ
/// 上の辺を保ち，入力位置の行に重なるほど高くなったときだけ上に伸ばす．入力位置が左右に動いていなければ左の辺を保ち，
/// 画面の右からはみ出すときだけ左に寄せる(core の PanelPlacement と同じ決まり)
pub fn position(
    anchor: &Edges,
    work: &Edges,
    width: i32,
    height: i32,
    gap: i32,
    keeping: Option<Side>,
    held: Option<&Placed>,
) -> (i32, i32, Side) {
    let below = anchor.bottom + gap;
    let above = anchor.top - gap - height;
    let fits_below = below + height <= work.bottom;
    let fits_above = above >= work.top;
    let side = match keeping {
        Some(Side::Above) if fits_above || !fits_below => Side::Above,
        Some(Side::Above) => Side::Below,
        _ if fits_below => Side::Below,
        _ => Side::Above,
    };
    let y = match (side, held) {
        (Side::Below, _) => below,
        (Side::Above, Some(held)) if held.side == Side::Above && held.anchor.top == anchor.top => {
            held.y.min(above)
        }
        (Side::Above, _) => above,
    };
    let y = y.min(work.bottom - height).max(work.top);
    let x = match held {
        Some(held) if held.anchor.left == anchor.left => held.x,
        _ => anchor.left,
    };
    let x = x.min(work.right - width).max(work.left);
    (x, y, side)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rect(left: i32, top: i32, right: i32, bottom: i32) -> Edges {
        Edges {
            left,
            top,
            right,
            bottom,
        }
    }

    #[test]
    fn 予測の窓は組み立て中の文字の右に置き_候補の窓の側へは隙間までしか出さない() {
        let work = rect(0, 0, 1920, 1080);
        // 行より低い窓は，行の中央にそろえる
        assert_eq!(
            beside(&rect(100, 100, 160, 140), &work, 120, 28, 8, Side::Below, 2),
            (168, 106)
        );
        // 行より高い窓: 候補の窓が下なら下へは隙間まで，上なら上へは隙間まで
        assert_eq!(
            beside(&rect(100, 100, 160, 116), &work, 120, 28, 8, Side::Below, 2),
            (168, 90)
        );
        assert_eq!(
            beside(&rect(100, 100, 160, 116), &work, 120, 28, 8, Side::Above, 2),
            (168, 98)
        );
    }

    #[test]
    fn 予測の窓は画面の右に入らないとき_組み立て中の文字に重ねず行の外に置く() {
        let work = rect(0, 0, 1920, 1080);
        // 候補の窓が下なら行の上，上なら行の下
        assert_eq!(
            beside(
                &rect(1700, 100, 1880, 120),
                &work,
                120,
                28,
                8,
                Side::Below,
                2
            ),
            (1800, 64)
        );
        assert_eq!(
            beside(
                &rect(1700, 100, 1880, 120),
                &work,
                120,
                28,
                8,
                Side::Above,
                2
            ),
            (1800, 128)
        );
        // 画面の上下からははみ出さない
        assert_eq!(
            beside(&rect(1700, 10, 1880, 30), &work, 120, 28, 8, Side::Below, 2),
            (1800, 0)
        );
    }

    #[test]
    fn 入力位置の下に出す() {
        let work = rect(0, 0, 1920, 1080);
        assert_eq!(
            position(&rect(100, 100, 102, 120), &work, 200, 150, 2, None, None),
            (100, 122, Side::Below)
        );
    }

    #[test]
    fn 画面の下にはみ出すなら上に出す() {
        let work = rect(0, 0, 1920, 1080);
        assert_eq!(
            position(&rect(100, 1000, 102, 1020), &work, 200, 150, 2, None, None),
            (100, 848, Side::Above)
        );
    }

    #[test]
    fn 画面の右にはみ出さない() {
        let work = rect(0, 0, 1920, 1080);
        assert_eq!(
            position(&rect(1900, 100, 1902, 120), &work, 200, 150, 2, None, None).0,
            1720
        );
    }

    #[test]
    fn 上に置いた窓は入るかぎり上に置き続け_どちらにも入らなければ画面に詰める() {
        let work = rect(0, 0, 1920, 1080);
        // 上に置いていれば，下に入る位置でも上のまま
        assert_eq!(
            position(
                &rect(100, 800, 102, 820),
                &work,
                200,
                150,
                2,
                Some(Side::Above),
                None
            ),
            (100, 648, Side::Above)
        );
        // 上に入らなくなったら下へ
        assert_eq!(
            position(
                &rect(100, 100, 102, 120),
                &work,
                200,
                150,
                2,
                Some(Side::Above),
                None
            )
            .2,
            Side::Below
        );
        // どちらにも入らない(画面より高い窓)なら画面の中に詰める
        let (_, y, _) = position(&rect(100, 500, 102, 520), &work, 200, 1200, 2, None, None);
        assert_eq!(y, 0);
    }

    fn placed(anchor: Edges, (x, y, side): (i32, i32, Side)) -> Placed {
        Placed { x, y, side, anchor }
    }

    #[test]
    fn 候補を選んでいるあいだは上に置いた窓の上の辺を保つ() {
        let work = rect(0, 0, 1920, 1080);
        let anchor = rect(100, 1000, 102, 1020);
        let first = placed(anchor, position(&anchor, &work, 200, 150, 2, None, None));
        assert_eq!((first.y, first.side), (848, Side::Above));
        // 低くなっても上の辺は動かない(窓の下と入力位置の行のあいだが空く)
        let short = placed(
            anchor,
            position(&anchor, &work, 200, 80, 2, Some(first.side), Some(&first)),
        );
        assert_eq!(short.y, 848);
        // 入力位置の行に重なるほど高くなったら，下の辺を入力位置の行の上に付けて上に伸ばす
        assert_eq!(
            position(&anchor, &work, 200, 200, 2, Some(short.side), Some(&short)).1,
            798
        );
        // 保たないとき(打っているあいだ)と，入力位置の行が上下に動いたときは，入力位置の行に寄せる
        assert_eq!(
            position(&anchor, &work, 200, 80, 2, Some(first.side), None).1,
            918
        );
        let moved = rect(100, 990, 102, 1010);
        assert_eq!(
            position(&moved, &work, 200, 80, 2, Some(first.side), Some(&first)).1,
            908
        );
    }

    #[test]
    fn 候補を選んでいるあいだは右端に寄せた窓の左の辺を保つ() {
        let work = rect(0, 0, 1920, 1080);
        let anchor = rect(1900, 100, 1902, 120);
        let first = placed(anchor, position(&anchor, &work, 200, 150, 2, None, None));
        assert_eq!(first.x, 1720);
        // 狭くなっても左の辺は動かない
        let narrow = placed(
            anchor,
            position(&anchor, &work, 120, 150, 2, Some(first.side), Some(&first)),
        );
        assert_eq!(narrow.x, 1720);
        // 右からはみ出すほど広くなったら左に寄せる
        assert_eq!(
            position(
                &anchor,
                &work,
                300,
                150,
                2,
                Some(narrow.side),
                Some(&narrow)
            )
            .0,
            1620
        );
        // 入力位置が左右に動いたら(文節を移った)，入力位置に寄せて置き直す
        let moved = rect(1500, 100, 1502, 120);
        assert_eq!(
            position(&moved, &work, 200, 150, 2, Some(first.side), Some(&first)).0,
            1500
        );
    }
}
