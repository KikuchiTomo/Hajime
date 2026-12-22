//! デスクトップの入力メソッドの一覧に Hajime IME を加える(Linux の初期設定)．パッケージを入れただけでは，一覧に入らず日本語を打てない．
//! 利用者が押したときだけ加える．元からある入力ソースは，消さず，順番も変えない．
//! ここは判断だけを持ち，デスクトップとの通信(GSettings・D-Bus)は Desktop を実装する側(app/linux/input_source.rs)が行う

/// 入力メソッドの一覧を持つもの
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Framework {
    /// GNOME の入力ソース(IBus)
    Gnome,
    /// Fcitx 5 の入力メソッドのグループ
    Fcitx5,
}

/// 一覧に加わっているか
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    /// 加えられる
    Missing(Framework),
    /// 加わっている
    Added(Framework),
    /// このセッションではまだ使えない(パッケージを入れたあとに，ログインし直していない)
    NeedsLogin(Framework),
    /// 加えられなかった．手で加える手順を出す
    Failed(Framework),
    /// 一覧を扱えないデスクトップ．手で加える手順を出す
    Unknown,
}

/// 入力メソッドの一覧との通信
pub trait Desktop {
    /// 今の一覧を持つもの．分からなければ None
    fn framework(&self) -> Option<Framework>;
    /// 今の一覧に Hajime IME が入っているか．読めなければ None
    fn contains(&self, framework: Framework) -> Option<bool>;
    /// 動いているデスクトップが Hajime IME を知らないと答えたか(パッケージを入れたあとに，ログインし直していない)．
    /// 忙しくて答えないときは false(使えるのに，ログインし直すよう案内しない)
    fn is_unknown(&self, framework: Framework) -> bool;
    /// 一覧の終わりに Hajime IME を加える．書けなければ false
    fn append(&self, framework: Framework) -> bool;
    /// Hajime IME に切り替える．切り替えられなくても，利用者がキーで切り替えられる
    fn select(&self, framework: Framework);
}

/// 今の状態
pub fn status(desktop: &dyn Desktop) -> Status {
    let Some(framework) = desktop.framework() else {
        return Status::Unknown;
    };
    match desktop.contains(framework) {
        Some(true) if desktop.is_unknown(framework) => Status::NeedsLogin(framework),
        Some(true) => Status::Added(framework),
        // Fcitx 5 は，まだ知らない入力メソッドをグループに加えられない
        Some(false) if framework == Framework::Fcitx5 && desktop.is_unknown(framework) => {
            Status::NeedsLogin(framework)
        }
        Some(false) => Status::Missing(framework),
        None => Status::Unknown,
    }
}

/// 一覧に加えて，切り替える．もう入っていれば何も変えない
pub fn add(desktop: &dyn Desktop) -> Status {
    let before = status(desktop);
    let Status::Missing(framework) = before else {
        return before;
    };
    // 書けたと答えても，読み直して入っていることを確かめる
    if !desktop.append(framework) || desktop.contains(framework) != Some(true) {
        return Status::Failed(framework);
    }
    if desktop.is_unknown(framework) {
        return Status::NeedsLogin(framework);
    }
    desktop.select(framework);
    Status::Added(framework)
}

/// Fcitx 5 のグループ entries に entry を加えたもの．Fcitx 5 は，アプリを開くたびにグループの先頭の入力メソッドから始まる．
/// キーボードの配列だけのグループなら，先頭に置いて，切り替えずに日本語を打てるようにする．
/// ほかの入力メソッドがあれば，利用者が決めた並びなので，終わりに加える
pub fn joined(entries: Vec<(String, String)>, entry: (&str, &str)) -> Vec<(String, String)> {
    let only_keyboards = entries
        .iter()
        .all(|(name, _)| name.starts_with("keyboard-"));
    if !only_keyboards {
        return appended(entries, entry);
    }
    let first = (entry.0.to_owned(), entry.1.to_owned());
    std::iter::once(first).chain(entries).collect()
}

/// entries の終わりに entry を加えたもの．もう入っていれば同じもの
pub fn appended(mut entries: Vec<(String, String)>, entry: (&str, &str)) -> Vec<(String, String)> {
    if !entries
        .iter()
        .any(|(first, second)| (first.as_str(), second.as_str()) == entry)
    {
        entries.push((entry.0.to_owned(), entry.1.to_owned()));
    }
    entries
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::{Cell, RefCell};

    /// 覚えるだけのデスクトップ
    struct Fake {
        framework: Option<Framework>,
        entries: RefCell<Option<Vec<(String, String)>>>,
        known: bool,
        writable: bool,
        selected: Cell<u32>,
    }

    const ENTRY: (&str, &str) = ("ibus", "hajime");

    fn entries(names: &[(&str, &str)]) -> Vec<(String, String)> {
        names
            .iter()
            .map(|(first, second)| ((*first).to_owned(), (*second).to_owned()))
            .collect()
    }

    fn fake(names: &[(&str, &str)]) -> Fake {
        Fake {
            framework: Some(Framework::Gnome),
            entries: RefCell::new(Some(entries(names))),
            known: true,
            writable: true,
            selected: Cell::new(0),
        }
    }

    impl Desktop for Fake {
        fn framework(&self) -> Option<Framework> {
            self.framework
        }
        fn contains(&self, _: Framework) -> Option<bool> {
            let entries = self.entries.borrow();
            let wanted = (ENTRY.0.to_owned(), ENTRY.1.to_owned());
            entries.as_ref().map(|entries| entries.contains(&wanted))
        }
        fn is_unknown(&self, _: Framework) -> bool {
            !self.known
        }
        fn append(&self, _: Framework) -> bool {
            if self.writable {
                let mut entries = self.entries.borrow_mut();
                *entries = entries.take().map(|entries| appended(entries, ENTRY));
            }
            // 書けないときも成功と答え，読み直しで気づけるかを確かめる
            true
        }
        fn select(&self, _: Framework) {
            self.selected.set(self.selected.get() + 1);
        }
    }

    #[test]
    fn 元の入力ソースと順番を変えずに_終わりに加えて切り替える() {
        let desktop = fake(&[("xkb", "jp"), ("ibus", "mozc-jp")]);
        assert_eq!(status(&desktop), Status::Missing(Framework::Gnome));
        assert_eq!(add(&desktop), Status::Added(Framework::Gnome));
        assert_eq!(
            desktop.entries.borrow().clone().unwrap(),
            entries(&[("xkb", "jp"), ("ibus", "mozc-jp"), ENTRY])
        );
        assert_eq!(desktop.selected.get(), 1);
        assert_eq!(status(&desktop), Status::Added(Framework::Gnome));
    }

    #[test]
    fn もう入っていれば_一覧も切り替えも変えない() {
        let desktop = fake(&[ENTRY, ("xkb", "us")]);
        assert_eq!(add(&desktop), Status::Added(Framework::Gnome));
        assert_eq!(
            desktop.entries.borrow().clone().unwrap(),
            entries(&[ENTRY, ("xkb", "us")])
        );
        assert_eq!(desktop.selected.get(), 0);
    }

    #[test]
    fn ログインし直していなければ_加えたうえで知らせる() {
        let mut desktop = fake(&[("xkb", "us")]);
        desktop.known = false;
        assert_eq!(add(&desktop), Status::NeedsLogin(Framework::Gnome));
        assert_eq!(desktop.contains(Framework::Gnome), Some(true));
        assert_eq!(desktop.selected.get(), 0);
        assert_eq!(status(&desktop), Status::NeedsLogin(Framework::Gnome));
    }

    #[test]
    fn 今の_fcitx5_が知らなければ_一覧を変えずに知らせる() {
        let mut desktop = fake(&[("keyboard-jp", "")]);
        desktop.framework = Some(Framework::Fcitx5);
        desktop.known = false;
        assert_eq!(add(&desktop), Status::NeedsLogin(Framework::Fcitx5));
        assert_eq!(desktop.contains(Framework::Fcitx5), Some(false));
    }

    #[test]
    fn キーボードの配列だけなら先頭に置き_ほかの入力メソッドがあれば終わりに加える() {
        let entry = ("hajime", "");
        let keyboards = [("keyboard-us", ""), ("keyboard-jp", "")];
        assert_eq!(
            joined(entries(&keyboards), entry),
            entries(&[entry, keyboards[0], keyboards[1]])
        );
        assert_eq!(joined(Vec::new(), entry), entries(&[entry]));
        let others = [("keyboard-jp", ""), ("mozc", "")];
        let result = joined(entries(&others), entry);
        assert_eq!(result, entries(&[others[0], others[1], entry]));
        assert_eq!(joined(result.clone(), entry), result);
    }

    #[test]
    fn 書けなければ失敗とし_読めなければ手順だけを出す() {
        let mut desktop = fake(&[("xkb", "us")]);
        desktop.writable = false;
        assert_eq!(add(&desktop), Status::Failed(Framework::Gnome));
        *desktop.entries.borrow_mut() = None;
        assert_eq!(status(&desktop), Status::Unknown);
        assert_eq!(add(&desktop), Status::Unknown);
        desktop.framework = None;
        assert_eq!(status(&desktop), Status::Unknown);
    }
}
