#![forbid(unsafe_code)]

//! アプリが，組み立て中の文字を欄から消したかの見分け
//!
//! アプリは，組み立てを終わらせずに欄を空にすることがある(WPF の TextBox.Clear() など)．気づかずに書き続けると，消えた文字が次の
//! キーで欄に戻り，WPF では確定と次の組み立ての始まりが 1 回の書き込みに重なって，アプリが自分から落ちる

/// 書いたあとに読んだ文字(written)が，今の文字(now)に残っていないか．
///
/// 欄が空になったときと，別の文字に置き換えられたときに true．入力した字を大文字にする・後ろを削るといったアプリの書き換えは，
/// 組み立ての途中でも行われるので，頭か終わりの字が同じなら残っているとみなす
pub fn is_lost(written: &str, now: &str) -> bool {
    if written.is_empty() || written == now {
        return false;
    }
    let same = |left: Option<char>, right: Option<char>| match (left, right) {
        (Some(left), Some(right)) => left.to_lowercase().eq(right.to_lowercase()),
        _ => false,
    };
    !same(written.chars().next(), now.chars().next())
        && !same(written.chars().last(), now.chars().last())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 空にされたら残っていない() {
        assert!(is_lost("コオヒイ豆", ""));
        assert!(is_lost("k", ""));
    }

    #[test]
    fn 別の文字に置き換えられたら残っていない() {
        assert!(is_lost("コオヒイ豆", "abc"));
    }

    #[test]
    fn 書いたままと_アプリの小さな書き換えは残っている() {
        assert!(!is_lost("コオヒイ豆", "コオヒイ豆"));
        assert!(!is_lost("ka", "KA"));
        assert!(!is_lost("コオヒイ豆", "コオヒ"));
        assert!(!is_lost("コオヒイ豆", "(コオヒイ豆"));
        // 何も書いていない組み立て
        assert!(!is_lost("", ""));
        assert!(!is_lost("", "前の文字"));
    }
}
