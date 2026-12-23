#![forbid(unsafe_code)]

//! 時計(エンジンに来てもらう・遅れた返事を受け取る・つなぎ直す)を，いつ鳴らすか
//!
//! 時計は 1 つしか無い．エンジンが頼む時刻(打鍵が止まったときの見直しなど)は，次の返事で掛け直してよい．
//! 待っているもの(つなぐ・返事を受け取る・溜めたキーを流す)があるあいだは，先に掛けた時刻を守る．打つたびに掛け直すと，
//! 続けて打っているあいだ 1 度も鳴らず，待っているものがいつまでも片付かない

use std::time::Instant;

/// 次に鳴らす時刻．set は今掛けている時刻，wanted は新しく頼まれた時刻(None なら止める)，is_pending は待っているものがあるか．
///
/// 過ぎた時刻が掛かったままなら，今すぐ鳴らす時刻に改める(OS の時計が失われていても，掛け直されて動き出す)
pub fn next(
    set: Option<Instant>,
    wanted: Option<Instant>,
    is_pending: bool,
    now: Instant,
) -> Option<Instant> {
    match (set.map(|set| set.max(now)), wanted) {
        (Some(set), Some(wanted)) if is_pending => Some(set.min(wanted)),
        (Some(set), None) if is_pending => Some(set),
        _ => wanted,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    const POLL: Duration = Duration::from_millis(50);
    const GAP: Duration = Duration::from_millis(30);

    /// GAP ごとに 20 字打ち，打つたびに POLL 後を頼む．打っているあいだに時計が鳴った時刻(初めの打鍵から)を返す
    fn rings_while_typing(is_pending: bool) -> Vec<Duration> {
        let start = Instant::now();
        let mut set: Option<Instant> = None;
        let mut rings = Vec::new();
        for count in 0..20 {
            let now = start + GAP * count;
            if let Some(at) = set.filter(|at| *at <= now) {
                rings.push(at.duration_since(start));
                set = None;
            }
            set = next(set, Some(now + POLL), is_pending, now);
        }
        rings
    }

    #[test]
    fn 待っているものがあれば続けて打っても_50_ミリ秒後に鳴る() {
        let rings = rings_while_typing(true);
        assert_eq!(rings.first(), Some(&POLL));
        // そのあとも，打つのをやめるまで鳴らなくなることはない
        assert!(rings.windows(2).all(|pair| pair[1] - pair[0] <= POLL + GAP));
        assert!(rings.last().is_some_and(|last| *last >= GAP * 17));
    }

    #[test]
    fn 待っているものが無ければ打つのをやめるまで鳴らない() {
        assert!(rings_while_typing(false).is_empty());
    }

    #[test]
    fn 待っているものがあれば止められず早めることはできる() {
        let now = Instant::now();
        let later = now + POLL;
        assert_eq!(next(Some(later), None, true, now), Some(later));
        assert_eq!(next(Some(later), Some(now), true, now), Some(now));
        assert_eq!(next(None, Some(later), true, now), Some(later));
        assert_eq!(next(Some(later), None, false, now), None);
    }

    #[test]
    fn 鳴らないまま過ぎた時計は掛け直す() {
        let set = Instant::now();
        let now = set + POLL * 3;
        // 掛けている時刻と違う値が返るので，呼ぶ側は掛け直す
        assert_eq!(next(Some(set), Some(now + POLL), true, now), Some(now));
        assert_eq!(next(Some(set), None, true, now), Some(now));
    }
}
