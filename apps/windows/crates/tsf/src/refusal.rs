#![forbid(unsafe_code)]

//! 入力先が組み立て(composition)を断ったあとのキーの扱い
//!
//! 入力先が組み立てを始めさせてくれないと，エンジンだけが組み立て中になり，画面に何も出ないまますべてのキーを受け取り続ける
//! (入力欄の無いゲームの画面など)．断られたらエンジンに組み立てをやめさせ，注目が動くまでその入力先のキーをアプリに渡す

/// 組み立てを断られたかどうか
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub enum Refusal {
    /// 断られていない
    #[default]
    None,
    /// 断られた．エンジンにはまだ組み立てをやめさせていない
    Pending,
    /// 断られ，エンジンにも組み立てをやめさせた
    Settled,
}

impl Refusal {
    /// 組み立てを始める編集が断られた
    pub fn refused(&mut self) {
        if *self == Refusal::None {
            *self = Refusal::Pending;
        }
    }

    /// エンジンに組み立てをやめさせる番なら true を返す(断られてから一度だけ)
    pub fn take_pending(&mut self) -> bool {
        let pending = *self == Refusal::Pending;
        if pending {
            *self = Refusal::Settled;
        }
        pending
    }

    /// エンジンにやめさせるのを待っているか
    pub fn is_pending(self) -> bool {
        self == Refusal::Pending
    }

    /// 注目が動いた(別の入力欄・別の文書に移った)．次の入力先ではまた組み立てを試す
    pub fn focus_changed(&mut self) {
        *self = Refusal::None;
    }

    /// キーを受け取らずアプリに渡すか
    pub fn passes_keys(self) -> bool {
        self != Refusal::None
    }
}

/// 組み立てを始める編集が断られたとみなすか．
/// starts は編集が組み立て中の文字を出そうとしたか，failed は編集が失敗したか，has_composition は編集のあとに組み立てがあるか．
/// 組み立てが残っていれば(始められたあとの飾りなどの失敗)，キーは受け取り続ける
pub fn is_refused(starts: bool, failed: bool, has_composition: bool) -> bool {
    starts && failed && !has_composition
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn passes_keys_until_focus_changes() {
        let mut refusal = Refusal::default();
        assert!(!refusal.passes_keys());
        refusal.refused();
        assert!(refusal.passes_keys());
        assert!(refusal.is_pending());
        // エンジンにやめさせるのは一度だけ
        assert!(refusal.take_pending());
        assert!(!refusal.take_pending());
        assert!(!refusal.is_pending());
        // やめさせたあとも，注目が動くまではキーを渡す
        assert!(refusal.passes_keys());
        refusal.focus_changed();
        assert!(!refusal.passes_keys());
        assert_eq!(refusal, Refusal::None);
    }

    #[test]
    fn refusing_again_does_not_ask_the_engine_twice() {
        let mut refusal = Refusal::default();
        refusal.refused();
        assert!(refusal.take_pending());
        refusal.refused();
        assert!(!refusal.take_pending());
        assert!(refusal.passes_keys());
    }

    #[test]
    fn focus_change_before_settling_clears_the_refusal() {
        let mut refusal = Refusal::default();
        refusal.refused();
        refusal.focus_changed();
        assert!(!refusal.take_pending());
        assert!(!refusal.passes_keys());
    }

    #[test]
    fn nothing_is_pending_without_a_refusal() {
        let mut refusal = Refusal::default();
        assert!(!refusal.take_pending());
        assert!(!refusal.passes_keys());
    }

    #[test]
    fn only_a_failed_start_counts_as_refused() {
        assert!(is_refused(true, true, false));
        // 確定だけの編集の失敗・成功した編集・組み立てが残っている失敗は，断られたとみなさない
        assert!(!is_refused(false, true, false));
        assert!(!is_refused(true, false, false));
        assert!(!is_refused(true, true, true));
    }
}
