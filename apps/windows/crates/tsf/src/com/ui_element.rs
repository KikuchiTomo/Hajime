//! 候補を自分で描くアプリ(フルスクリーンのゲームなど)への知らせ(TSF の UILess モード)．
//!
//! 組み立てを始める前に，ウィンドウを出してよいかを BeginUIElement でアプリに尋ねる．アプリが断ったら，Hajime IME の候補ウィンドウは
//! 出さず，候補の文字をアプリに渡す(アプリは ITfCandidateListUIElement で読んで描く)．ふつうのアプリは断らないので，何も変わらない

use super::guard::guard;
use ipc::AppCandidates;
use std::cell::{Cell, RefCell};
use windows::Win32::Foundation::E_INVALIDARG;
use windows::Win32::UI::TextServices::{
    ITfCandidateListUIElement, ITfCandidateListUIElement_Impl, ITfDocumentMgr, ITfThreadMgr,
    ITfUIElement, ITfUIElementMgr, ITfUIElement_Impl, TF_CLUIE_COUNT, TF_CLUIE_CURRENTPAGE,
    TF_CLUIE_PAGEINDEX, TF_CLUIE_SELECTION, TF_CLUIE_STRING,
};
use windows_core::{implement, ComObject, Interface, Result, BOOL, BSTR, GUID};

const DESCRIPTION: &str = "Hajime IME の変換候補";
const GUID_CANDIDATES: GUID = GUID::from_u128(0x5f0c0f5e_6b0e_4c0b_9d53_2f1a7f6f8b21);

/// アプリに見せる候補の一覧．エンジンが渡すのは今のページの候補だけなので，ページは 1 つ
#[implement(ITfCandidateListUIElement, ITfUIElement)]
struct CandidateElement {
    document: Option<ITfDocumentMgr>,
    candidates: RefCell<AppCandidates>,
    shown: Cell<bool>,
}

impl ITfUIElement_Impl for CandidateElement_Impl {
    fn GetDescription(&self) -> Result<BSTR> {
        Ok(BSTR::from(DESCRIPTION))
    }

    fn GetGUID(&self) -> Result<GUID> {
        Ok(GUID_CANDIDATES)
    }

    /// アプリが，ウィンドウを出す・出さないを変えた
    fn Show(&self, bshow: BOOL) -> Result<()> {
        self.shown.set(bshow.as_bool());
        Ok(())
    }

    fn IsShown(&self) -> Result<BOOL> {
        Ok(self.shown.get().into())
    }
}

impl ITfCandidateListUIElement_Impl for CandidateElement_Impl {
    fn GetUpdatedFlags(&self) -> Result<u32> {
        Ok(TF_CLUIE_COUNT
            | TF_CLUIE_SELECTION
            | TF_CLUIE_STRING
            | TF_CLUIE_PAGEINDEX
            | TF_CLUIE_CURRENTPAGE)
    }

    fn GetDocumentMgr(&self) -> Result<ITfDocumentMgr> {
        self.document.clone().ok_or_else(|| E_INVALIDARG.into())
    }

    fn GetCount(&self) -> Result<u32> {
        Ok(self.candidates.borrow().texts.len() as u32)
    }

    fn GetSelection(&self) -> Result<u32> {
        Ok(self.candidates.borrow().selected.unwrap_or(0))
    }

    fn GetString(&self, uindex: u32) -> Result<BSTR> {
        guard(|| {
            self.candidates
                .borrow()
                .texts
                .get(uindex as usize)
                .map(BSTR::from)
                .ok_or_else(|| E_INVALIDARG.into())
        })
    }

    /// ページの先頭の候補の番号．pindex が無ければ，ページの数だけを返す
    fn GetPageIndex(&self, pindex: *mut u32, usize: u32, pupagecnt: *mut u32) -> Result<()> {
        if pupagecnt.is_null() {
            return Err(E_INVALIDARG.into());
        }
        // SAFETY: pupagecnt は null でないことを上で確かめた．pindex は，呼ぶ側が usize 個ぶん書けると約束したときだけ 1 個書く
        unsafe {
            pupagecnt.write(1);
            if !pindex.is_null() && usize >= 1 {
                pindex.write(0);
            }
        }
        Ok(())
    }

    /// ページの分け方はエンジンが決めるので，アプリからは変えさせない(変えなくても，アプリは GetPageIndex で読める)
    fn SetPageIndex(&self, _pindex: *const u32, _upagecnt: u32) -> Result<()> {
        Ok(())
    }

    fn GetCurrentPage(&self) -> Result<u32> {
        Ok(0)
    }
}

/// アプリに知らせている候補．組み立てを始めてから終わるまで持つ
pub struct UiElement {
    manager: ITfUIElementMgr,
    id: u32,
    element: ComObject<CandidateElement>,
}

impl UiElement {
    /// 組み立てを始める前に，ウィンドウを出してよいかをアプリに尋ねる．尋ねられなければ None(いつものウィンドウを出す)
    pub fn begin(thread_mgr: &ITfThreadMgr) -> Option<Self> {
        let manager: ITfUIElementMgr = thread_mgr.cast().ok()?;
        // SAFETY: 今注目している文書を返すだけ．無ければ None にする
        let document = unsafe { thread_mgr.GetFocus() }.ok();
        let element = ComObject::new(CandidateElement {
            document,
            candidates: RefCell::new(AppCandidates {
                texts: vec![],
                selected: None,
            }),
            shown: Cell::new(true),
        });
        let mut show = BOOL::from(true);
        let mut id = 0;
        // SAFETY: element・show・id はこの呼び出しのあいだ生きている
        unsafe {
            manager.BeginUIElement(&element.to_interface::<ITfUIElement>(), &mut show, &mut id)
        }
        .ok()?;
        element.shown.set(show.as_bool());
        Some(Self {
            manager,
            id,
            element,
        })
    }

    /// アプリが候補を描くか(描くなら，こちらのウィンドウを出さない)
    pub fn app_draws(&self) -> bool {
        !self.element.shown.get()
    }

    /// 候補が変わっていれば，アプリに描き直してもらう
    pub fn update(&self, candidates: Option<&AppCandidates>) {
        let next = candidates.cloned().unwrap_or(AppCandidates {
            texts: vec![],
            selected: None,
        });
        if *self.element.candidates.borrow() == next {
            return;
        }
        self.element.candidates.replace(next);
        // SAFETY: id は BeginUIElement が返したもの．アプリはこの中で候補を読む(candidates はもう借りていない)
        let _ = unsafe { self.manager.UpdateUIElement(self.id) };
    }

    pub fn end(self) {
        // SAFETY: id は BeginUIElement が返したもの
        let _ = unsafe { self.manager.EndUIElement(self.id) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::rc::Rc;
    use windows::Win32::System::Com::{
        CoCreateInstance, CoInitializeEx, CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED,
    };
    use windows::Win32::UI::TextServices::{
        CLSID_TF_ThreadMgr, ITfSource, ITfThreadMgrEx, ITfUIElementSink, ITfUIElementSink_Impl,
        TF_TMAE_UIELEMENTENABLEDONLY,
    };

    /// 候補を自分で描くアプリ．届いた候補を覚える
    #[implement(ITfUIElementSink)]
    struct Game {
        manager: ITfUIElementMgr,
        draws: bool,
        seen: Rc<RefCell<Vec<(Vec<String>, u32)>>>,
        ended: Rc<Cell<bool>>,
    }

    impl ITfUIElementSink_Impl for Game_Impl {
        fn BeginUIElement(&self, _id: u32, pbshow: *mut BOOL) -> Result<()> {
            // SAFETY: TSF が書き込める場所を渡す
            unsafe { pbshow.write((!self.draws).into()) };
            Ok(())
        }

        fn UpdateUIElement(&self, id: u32) -> Result<()> {
            // SAFETY: id は TSF が知らせた番号．ゲームと同じ手順で候補を読む
            let list = unsafe {
                let element: ITfCandidateListUIElement = self.manager.GetUIElement(id)?.cast()?;
                let mut pages = 0;
                element.GetPageIndex(&mut [], &mut pages)?;
                let mut starts = vec![u32::MAX; pages as usize];
                element.GetPageIndex(&mut starts, &mut pages)?;
                assert_eq!(starts[element.GetCurrentPage()? as usize], 0);
                let texts = (0..element.GetCount()?)
                    .map(|index| element.GetString(index).map(|text| text.to_string()))
                    .collect::<Result<Vec<_>>>()?;
                (texts, element.GetSelection()?)
            };
            self.seen.borrow_mut().push(list);
            Ok(())
        }

        fn EndUIElement(&self, _id: u32) -> Result<()> {
            self.ended.set(true);
            Ok(())
        }
    }

    /// 実際の TSF に，候補を描く(描かない)アプリを作り，候補を 2 回知らせて終える
    #[allow(clippy::type_complexity)]
    fn play(draws: bool) -> Result<(bool, Vec<(Vec<String>, u32)>, bool)> {
        // SAFETY: 引数はどれもこの関数の中で作った生きているもの．COM はこのテストのスレッドで初期化する
        unsafe {
            let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
            let thread_mgr: ITfThreadMgr =
                CoCreateInstance(&CLSID_TF_ThreadMgr, None, CLSCTX_INPROC_SERVER)?;
            let mut client = 0;
            let flags = if draws {
                TF_TMAE_UIELEMENTENABLEDONLY
            } else {
                0
            };
            thread_mgr
                .cast::<ITfThreadMgrEx>()?
                .ActivateEx(&mut client, flags)?;
            let seen = Rc::new(RefCell::new(vec![]));
            let ended = Rc::new(Cell::new(false));
            let sink: ITfUIElementSink = Game {
                manager: thread_mgr.cast()?,
                draws,
                seen: seen.clone(),
                ended: ended.clone(),
            }
            .into();
            let source: ITfSource = thread_mgr.cast()?;
            let cookie = source.AdviseSink(&ITfUIElementSink::IID, &sink)?;

            let element = UiElement::begin(&thread_mgr).ok_or(E_INVALIDARG)?;
            let app_draws = element.app_draws();
            let candidates = AppCandidates {
                texts: vec!["今日".into(), "京".into()],
                selected: Some(1),
            };
            element.update(Some(&candidates));
            // 変わっていなければ知らせない
            element.update(Some(&candidates));
            element.update(None);
            element.end();

            source.UnadviseSink(cookie)?;
            thread_mgr.Deactivate()?;
            let seen = seen.borrow().clone();
            Ok((app_draws, seen, ended.get()))
        }
    }

    #[test]
    fn 候補を描くアプリには候補を渡し_自分のウィンドウを出さない() {
        let (app_draws, seen, ended) = play(true).unwrap();
        assert!(app_draws);
        assert_eq!(
            seen,
            vec![(vec!["今日".to_string(), "京".to_string()], 1), (vec![], 0)]
        );
        assert!(ended);
    }

    #[test]
    fn 候補を描かないアプリでは自分のウィンドウを出す() {
        let (app_draws, _, ended) = play(false).unwrap();
        assert!(!app_draws);
        assert!(ended);
    }
}
