#![forbid(unsafe_code)]

//! 続けて書いた線を，字ごとのまとまりに分ける．Zinnia は 1 字ずつしか読めないので，横に並べて書いた字を
//! 左から順に切り分けて，1 字ずつ読ませる(Windows の認識器は，続けて書いた文字をそのまま読める)．
//! 手がかりは線の横の位置だけ: 横に重なる線は同じ字，すき間が広いか，つなぐと 1 字の幅を超えるなら別の字

use crate::handwriting::ink::Point;

/// 字の大きさの見積もりに使う，書く欄の高さに対する下限の割合．「一」のように平たい字だけを書いても，字の大きさを小さく見積もらない
const MINIMUM_SIZE_RATIO: f32 = 0.5;
/// これより狭いすき間(字の大きさに対する割合)は，同じ字の中のすき間とみなす
const JOIN_GAP_RATIO: f32 = 0.08;
/// これより広いすき間(字の大きさに対する割合)は，字の切れ目とみなす
const SPLIT_GAP_RATIO: f32 = 0.3;
/// つないだ幅がこれ(字の大きさに対する割合)を超えるなら，別の字とみなす
const MAXIMUM_WIDTH_RATIO: f32 = 1.2;
/// 1 字を読ませる枠の，字のまとまりに対する余白の割合
const FRAME_MARGIN_RATIO: f32 = 1.1;

/// 線の横の範囲
#[derive(Debug, Clone, Copy, PartialEq)]
struct Span {
    left: f32,
    right: f32,
}

impl Span {
    fn of(stroke: &[Point]) -> Option<Self> {
        let first = stroke.first()?;
        Some(stroke.iter().fold(
            Span {
                left: first.x,
                right: first.x,
            },
            |span, point| Span {
                left: span.left.min(point.x),
                right: span.right.max(point.x),
            },
        ))
    }

    fn join(self, other: Span) -> Span {
        Span {
            left: self.left.min(other.left),
            right: self.right.max(other.right),
        }
    }

    fn width(self) -> f32 {
        self.right - self.left
    }
}

/// 書いた線ぜんぶの縦の範囲(上と下)．線が無ければ None
fn vertical(strokes: &[Vec<Point>]) -> Option<(f32, f32)> {
    let mut points = strokes.iter().flatten();
    let first = points.next()?;
    Some(points.fold((first.y, first.y), |(top, bottom), point| {
        (top.min(point.y), bottom.max(point.y))
    }))
}

/// 字の大きさの見積もり．書いた線の高さ．ただし書く欄の高さの MINIMUM_SIZE_RATIO 倍より小さくはしない
pub fn character_size(strokes: &[Vec<Point>], canvas_height: f32) -> f32 {
    let height = vertical(strokes).map_or(0.0, |(top, bottom)| bottom - top);
    height.max(canvas_height * MINIMUM_SIZE_RATIO).max(1.0)
}

/// 線を字ごとのまとまりに分ける．返すのは，左の字から順に，その字の線の番号(書いた順)．空の線は除く
pub fn split(strokes: &[Vec<Point>], canvas_height: f32) -> Vec<Vec<usize>> {
    let size = character_size(strokes, canvas_height);
    let mut spans: Vec<(usize, Span)> = strokes
        .iter()
        .enumerate()
        .filter_map(|(index, stroke)| Span::of(stroke).map(|span| (index, span)))
        .collect();
    spans.sort_by(|a, b| a.1.left.total_cmp(&b.1.left));

    // 横に重なるか，すき間がごく狭い線をまとめる(字の部品)
    let mut parts: Vec<(Vec<usize>, Span)> = Vec::new();
    for (index, span) in spans {
        match parts.last_mut() {
            Some((indices, joined)) if span.left - joined.right < size * JOIN_GAP_RATIO => {
                indices.push(index);
                *joined = joined.join(span);
            }
            _ => parts.push((vec![index], span)),
        }
    }

    // 部品を左からつないで字にする．すき間が広いか，つなぐと 1 字の幅を超えるところで切る
    let mut characters: Vec<(Vec<usize>, Span)> = Vec::new();
    for (indices, span) in parts {
        match characters.last_mut() {
            Some((joined_indices, joined))
                if span.left - joined.right < size * SPLIT_GAP_RATIO
                    && joined.join(span).width() <= size * MAXIMUM_WIDTH_RATIO =>
            {
                joined_indices.extend(indices);
                *joined = joined.join(span);
            }
            _ => characters.push((indices, span)),
        }
    }
    characters
        .into_iter()
        .map(|(mut indices, _)| {
            indices.sort_unstable();
            indices
        })
        .collect()
}

/// 1 字ぶんの線を，その字を読ませる正方形の枠の中の位置に直す．返すのは枠の辺の長さと，枠の左上を原点にした線．
/// 横は字のまとまりを枠の真ん中に置く．縦は書いた線ぜんぶの真ん中を枠の真ん中にする(小さく下に書いた「、」が下に残る)
pub fn frame(
    strokes: &[Vec<Point>],
    character: &[usize],
    canvas_height: f32,
) -> (f32, Vec<Vec<Point>>) {
    let size = character_size(strokes, canvas_height);
    let chosen: Vec<&Vec<Point>> = character
        .iter()
        .filter_map(|index| strokes.get(*index))
        .collect();
    let span = chosen
        .iter()
        .filter_map(|stroke| Span::of(stroke))
        .reduce(Span::join);
    let (Some(span), Some((top, bottom))) = (span, vertical(strokes)) else {
        return (size, Vec::new());
    };
    let side = size.max(span.width()) * FRAME_MARGIN_RATIO;
    let left = (span.left + span.right) / 2.0 - side / 2.0;
    let upper = (top + bottom) / 2.0 - side / 2.0;
    let moved = chosen
        .into_iter()
        .map(|stroke| {
            stroke
                .iter()
                .map(|point| Point {
                    x: point.x - left,
                    y: point.y - upper,
                })
                .collect()
        })
        .collect();
    (side, moved)
}

/// 字ごとの候補(よさそうな順)から，文字列の候補を count 個まで作る．先頭は，どの字もいちばんよさそうな候補をつないだもの．
/// 続けて，1 字だけを次の候補に替えたものを，替える候補の順位の高い順・左の字から順に並べる．候補の無い字は飛ばす
pub fn combine(characters: &[Vec<String>], count: usize) -> Vec<String> {
    let characters: Vec<&Vec<String>> = characters
        .iter()
        .filter(|candidates| !candidates.is_empty())
        .collect();
    if characters.is_empty() || count == 0 {
        return Vec::new();
    }
    let best: Vec<&str> = characters
        .iter()
        .map(|candidates| candidates[0].as_str())
        .collect();
    let mut combined = vec![best.concat()];
    let deepest = characters.iter().map(|c| c.len()).max().unwrap_or(1);
    'ranks: for rank in 1..deepest {
        for (position, candidates) in characters.iter().enumerate() {
            let Some(replacement) = candidates.get(rank) else {
                continue;
            };
            if combined.len() >= count {
                break 'ranks;
            }
            let mut parts = best.clone();
            parts[position] = replacement.as_str();
            let text = parts.concat();
            if !combined.contains(&text) {
                combined.push(text);
            }
        }
    }
    combined
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 書く欄の高さ
    const CANVAS: f32 = 100.0;

    fn line(from: (f32, f32), to: (f32, f32)) -> Vec<Point> {
        vec![
            Point {
                x: from.0,
                y: from.1,
            },
            Point { x: to.0, y: to.1 },
        ]
    }

    /// 左上が (x, 10) で大きさ 80 の「十」
    fn ten(x: f32) -> Vec<Vec<Point>> {
        vec![
            line((x, 50.0), (x + 80.0, 50.0)),
            line((x + 40.0, 10.0), (x + 40.0, 90.0)),
        ]
    }

    #[test]
    fn 重なる線は_1_字にまとめる() {
        assert_eq!(split(&ten(10.0), CANVAS), vec![vec![0, 1]]);
    }

    #[test]
    fn 字の中のすき間では切らない() {
        // 「川」: 縦の線が 3 本，すき間は字の大きさの 4 分の 1 ほど
        let river = vec![
            line((10.0, 10.0), (12.0, 90.0)),
            line((35.0, 10.0), (37.0, 90.0)),
            line((60.0, 10.0), (62.0, 90.0)),
        ];
        assert_eq!(split(&river, CANVAS), vec![vec![0, 1, 2]]);
    }

    #[test]
    fn 離して書いた字を分ける() {
        let mut strokes = ten(10.0);
        strokes.extend(ten(140.0));
        assert_eq!(split(&strokes, CANVAS), vec![vec![0, 1], vec![2, 3]]);
    }

    #[test]
    fn 詰めて書いた字も_幅で分ける() {
        // すき間は狭い(字の大きさの 8 分の 1)が，つなぐと 1 字の幅を超える
        let mut strokes = ten(10.0);
        strokes.extend(ten(100.0));
        assert_eq!(split(&strokes, CANVAS), vec![vec![0, 1], vec![2, 3]]);
    }

    #[test]
    fn 書いた順によらず_左の字から並べる() {
        let mut strokes = ten(140.0);
        strokes.extend(ten(10.0));
        assert_eq!(split(&strokes, CANVAS), vec![vec![2, 3], vec![0, 1]]);
    }

    #[test]
    fn 平たい字だけでも_字の大きさを小さく見積もらない() {
        // 「一」を 2 つ．線の高さは 0 でも，書く欄の高さから字の大きさを見積もって，すき間で分ける
        let strokes = vec![
            line((10.0, 50.0), (60.0, 50.0)),
            line((90.0, 50.0), (140.0, 50.0)),
        ];
        assert_eq!(split(&strokes, CANVAS), vec![vec![0], vec![1]]);
    }

    #[test]
    fn 空の線は除く() {
        let mut strokes = ten(10.0);
        strokes.push(Vec::new());
        assert_eq!(split(&strokes, CANVAS), vec![vec![0, 1]]);
        assert!(split(&[], CANVAS).is_empty());
    }

    #[test]
    fn 字を枠の真ん中に置く() {
        let mut strokes = ten(10.0);
        strokes.extend(ten(140.0));
        let (side, moved) = frame(&strokes, &[2, 3], CANVAS);
        // 字の大きさは 80．枠は余白を足して 88．字の横の真ん中(180)と，線ぜんぶの縦の真ん中(50)が枠の真ん中(44)に来る
        assert!((side - 88.0).abs() < 0.01);
        assert_eq!(moved.len(), 2);
        assert!((moved[0][0].x - 4.0).abs() < 0.01);
        assert!((moved[0][0].y - 44.0).abs() < 0.01);
        assert!((moved[1][0].x - 44.0).abs() < 0.01);
        assert!((moved[1][0].y - 4.0).abs() < 0.01);
    }

    #[test]
    fn 候補をつないで_1_字ずつ替えた候補を続ける() {
        let characters = vec![
            vec!["十".to_owned(), "+".to_owned()],
            vec!["二".to_owned(), "ニ".to_owned(), "こ".to_owned()],
        ];
        assert_eq!(
            combine(&characters, 10),
            vec!["十二", "+二", "十ニ", "十こ"]
        );
        assert_eq!(combine(&characters, 2), vec!["十二", "+二"]);
    }

    #[test]
    fn 候補の無い字は飛ばす() {
        let characters = vec![vec!["十".to_owned()], Vec::new(), vec!["二".to_owned()]];
        assert_eq!(combine(&characters, 10), vec!["十二"]);
        assert!(combine(&[Vec::new()], 10).is_empty());
    }
}
