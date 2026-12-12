#![forbid(unsafe_code)]

//! 候補のウィンドウ・予測のウィンドウ・読みのウィンドウを，入力位置と画面の使える範囲から置く場所を決める(core の PanelPlacement・PredictionPlacement・ReadingPlacement と同じ決まり)．
//! 値から値を求めるだけで，OS のウィンドウには触れない(Windows と Linux のウィンドウが同じ決まりで置く)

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

/// 入力位置に対してウィンドウを置いた側
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Side {
    Above,
    Below,
}

/// 置いたウィンドウの本体．次に置くときに，候補が並び始める辺を保つのに使う(macOS の PanelPlacement.Placement と同じ)
#[derive(Debug, Clone, Copy)]
pub struct Placed {
    /// 本体の左上
    pub x: i32,
    pub y: i32,
    pub side: Side,
    /// 置いたときの入力位置の行
    pub anchor: Edges,
}

/// 予測のウィンドウの左上．anchor(組み立て中の文字)の右端から gap 空けて置き，縦は anchor の中央にそろえる．
/// 行より高いウィンドウは，候補のウィンドウの側(candidates)へは行と候補のウィンドウのあいだ(candidate_gap)までしか出さない(入力中の候補のウィンドウに重ねない)．
/// 画面の右に入らないときは，左へ寄せると組み立て中の文字に重なるので，画面の右端にそろえて候補のウィンドウと反対の側の行の外に置く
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

impl Edges {
    /// other と，あいだを gap より空けずに重なるか
    fn crowds(&self, other: &Self, gap: i32) -> bool {
        self.left < other.right + gap
            && other.left < self.right + gap
            && self.top < other.bottom + gap
            && other.top < self.bottom + gap
    }
}

/// 入力中の読みのウィンドウ(R-31)の左上．line(組み立て中の文字の行．左端は組み立て中の文字の頭)のすぐ上に，左をそろえて置く．
/// occupied(出しているほかのウィンドウ: 候補のウィンドウ・予測のウィンドウ・語の意味の吹き出し)と行には重ねない．置く場所は，次の順に探して，
/// はじめに見つかった空いている所にする: 行のすぐ上，行のすぐ下(候補のウィンドウを上に出しているときなど)，
/// 行の上のふさいでいるウィンドウのさらに上，行の下のふさいでいるウィンドウのさらに下．左右は画面の中に収める．
/// どこにも重ねずに置けなければ None(ウィンドウを出さない)．core の ReadingPlacement と同じ決まり
pub fn clear_of(
    line: &Edges,
    work: &Edges,
    width: i32,
    height: i32,
    gap: i32,
    occupied: &[Edges],
) -> Option<(i32, i32)> {
    if width > work.right - work.left || height > work.bottom - work.top {
        return None;
    }
    let x = line.left.min(work.right - width).max(work.left);
    let frame = |y: i32| Edges {
        left: x,
        top: y,
        right: x + width,
        bottom: y + height,
    };
    let blocking = |y: i32| {
        let frame = frame(y);
        occupied
            .iter()
            .filter(move |other| frame.crowds(other, gap))
    };
    let fits = |y: i32| y >= work.top && y + height <= work.bottom && blocking(y).next().is_none();
    let above = line.top - gap - height;
    let below = line.bottom + gap;
    if fits(above) {
        return Some((x, above));
    }
    if fits(below) {
        return Some((x, below));
    }
    // ふさいでいるウィンドウがあるあいだ，その先へずらす(ずらすたびに行から離れるので，ウィンドウの数だけで終わる)
    let (mut higher, mut lower) = (above, below);
    for _ in occupied {
        if let Some(top) = blocking(higher).map(|other| other.top).min() {
            higher = top - gap - height;
        }
        if let Some(bottom) = blocking(lower).map(|other| other.bottom).max() {
            lower = bottom + gap;
        }
    }
    if fits(higher) {
        return Some((x, higher));
    }
    if fits(lower) {
        return Some((x, lower));
    }
    None
}

/// ウィンドウの左上と置いた側．下に入れば下，入らなければ上に置く．keeping の側に置いていたら，入るかぎりその側に置き続ける．
/// どちらにも入らなければ画面の中に詰める．
/// held に前のウィンドウを渡すと，候補が並び始める辺(上と左)を動かさない．上に置くときは，入力位置の行が上下に動いていなければ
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
    fn 予測のウィンドウは組み立て中の文字の右に置き_候補のウィンドウの側へは隙間までしか出さない() {
        let work = rect(0, 0, 1920, 1080);
        // 行より低いウィンドウは，行の中央にそろえる
        assert_eq!(
            beside(&rect(100, 100, 160, 140), &work, 120, 28, 8, Side::Below, 2),
            (168, 106)
        );
        // 行より高いウィンドウ: 候補のウィンドウが下なら下へは隙間まで，上なら上へは隙間まで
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
    fn 予測のウィンドウは画面の右に入らないとき_組み立て中の文字に重ねず行の外に置く() {
        let work = rect(0, 0, 1920, 1080);
        // 候補のウィンドウが下なら行の上，上なら行の下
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

    fn overlaps(first: &Edges, second: &Edges) -> bool {
        first.crowds(second, 0)
    }

    fn reading_at((x, y): (i32, i32)) -> Edges {
        rect(x, y, x + 160, y + 22)
    }

    #[test]
    fn 読みのウィンドウは組み立て中の文字の行のすぐ上に_頭をそろえて置く() {
        let work = rect(0, 0, 1920, 1080);
        let line = rect(300, 400, 420, 420);
        assert_eq!(clear_of(&line, &work, 160, 22, 4, &[]), Some((300, 374)));
        // 候補のウィンドウが行の下にあるときも，そのまま行の上
        let candidates = rect(300, 422, 540, 622);
        assert_eq!(
            clear_of(&line, &work, 160, 22, 4, &[candidates]),
            Some((300, 374))
        );
    }

    #[test]
    fn 候補のウィンドウを行の上に出しているときは_読みのウィンドウを空いている行の下に置く() {
        let work = rect(0, 0, 1920, 1080);
        let line = rect(300, 1000, 420, 1020);
        let candidates = rect(300, 798, 540, 998);
        let placed = clear_of(&line, &work, 160, 22, 4, &[candidates]).unwrap();
        assert_eq!(placed, (300, 1024));
        assert!(!overlaps(&reading_at(placed), &candidates));
        // 行の下にも入らなければ，候補のウィンドウのさらに上
        let low = rect(300, 1050, 420, 1070);
        let candidates = rect(300, 848, 540, 1048);
        assert_eq!(
            clear_of(&low, &work, 160, 22, 4, &[candidates]),
            Some((300, 822))
        );
    }

    #[test]
    fn 読みのウィンドウは画面の上に入らなければ行の下_下のウィンドウがあればそのさらに下に置く() {
        let work = rect(0, 0, 1920, 1080);
        let line = rect(300, 10, 420, 30);
        assert_eq!(clear_of(&line, &work, 160, 22, 4, &[]), Some((300, 34)));
        let candidates = rect(300, 32, 540, 232);
        assert_eq!(
            clear_of(&line, &work, 160, 22, 4, &[candidates]),
            Some((300, 236))
        );
    }

    #[test]
    fn 読みのウィンドウは画面の左右に収め_行には重ねない() {
        let work = rect(0, 0, 1920, 1080);
        let line = rect(1880, 400, 1910, 420);
        assert_eq!(clear_of(&line, &work, 160, 22, 4, &[]), Some((1760, 374)));
        let line = rect(-30, 400, 10, 420);
        assert_eq!(clear_of(&line, &work, 160, 22, 4, &[]), Some((0, 374)));
    }

    #[test]
    fn 読みのウィンドウはどの置き方でもほかのウィンドウにも行にも重ならず_画面に収まる_置けなければ出さない(
    ) {
        let work = rect(0, 0, 1920, 1080);
        for top in (0..=1060).step_by(20) {
            for left in [0, 300, 1800] {
                let line = rect(left, top, left + 90, top + 20);
                let below = rect(left, top + 22, left + 240, top + 222);
                let above = rect(left, top - 202, left + 240, top - 2);
                let prediction = rect(left + 98, top - 4, left + 218, top + 24);
                let bubble = rect(left + 244, top + 22, left + 444, top + 122);
                let layouts: [&[Edges]; 4] = [
                    &[],
                    &[below, prediction],
                    &[above, prediction],
                    &[below, prediction, bubble],
                ];
                for occupied in layouts {
                    let Some(placed) = clear_of(&line, &work, 160, 22, 4, occupied) else {
                        continue;
                    };
                    let frame = reading_at(placed);
                    assert!(!overlaps(&frame, &line));
                    for other in occupied {
                        assert!(!overlaps(&frame, other), "{frame:?} {other:?}");
                    }
                    assert!(frame.left >= work.left && frame.right <= work.right);
                    assert!(frame.top >= work.top && frame.bottom <= work.bottom);
                }
            }
        }
        // 上も下もふさがっていて，その先も画面の外なら出さない
        let line = rect(300, 500, 420, 520);
        let occupied = [rect(0, 0, 1920, 498), rect(0, 522, 1920, 1080)];
        assert_eq!(clear_of(&line, &work, 160, 22, 4, &occupied), None);
        // 画面より大きいウィンドウは出さない
        assert_eq!(clear_of(&line, &work, 2000, 22, 4, &[]), None);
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
    fn 上に置いたウィンドウは入るかぎり上に置き続け_どちらにも入らなければ画面に詰める() {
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
        // どちらにも入らない(画面より高いウィンドウ)なら画面の中に詰める
        let (_, y, _) = position(&rect(100, 500, 102, 520), &work, 200, 1200, 2, None, None);
        assert_eq!(y, 0);
    }

    fn placed(anchor: Edges, (x, y, side): (i32, i32, Side)) -> Placed {
        Placed { x, y, side, anchor }
    }

    #[test]
    fn 候補を選んでいるあいだは上に置いたウィンドウの上の辺を保つ() {
        let work = rect(0, 0, 1920, 1080);
        let anchor = rect(100, 1000, 102, 1020);
        let first = placed(anchor, position(&anchor, &work, 200, 150, 2, None, None));
        assert_eq!((first.y, first.side), (848, Side::Above));
        // 低くなっても上の辺は動かない(ウィンドウの下と入力位置の行のあいだが空く)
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
    fn 候補を選んでいるあいだは右端に寄せたウィンドウの左の辺を保つ() {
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
