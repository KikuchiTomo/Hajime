//! 入力先のアプリが知らせる欄の種類(InputScope)から，パスワードなどの秘密の欄と，打った内容を覚えてほしくない欄を見分ける

use windows::Win32::System::Com::CoTaskMemFree;
use windows::Win32::System::Variant::{VariantClear, VT_UNKNOWN};
use windows::Win32::UI::TextServices::{
    ITfContext, ITfInputScope, ITfRange, InputScope, GUID_PROP_INPUTSCOPE, IS_ALPHANUMERIC_PIN,
    IS_ALPHANUMERIC_PIN_SET, IS_NUMERIC_PASSWORD, IS_NUMERIC_PIN, IS_PASSWORD, IS_PRIVATE,
};
use windows_core::Interface;

/// キーをそのままアプリに渡す欄の種類
const SECURE_SCOPES: [InputScope; 5] = [
    IS_PASSWORD,
    IS_NUMERIC_PASSWORD,
    IS_NUMERIC_PIN,
    IS_ALPHANUMERIC_PIN,
    IS_ALPHANUMERIC_PIN_SET,
];

/// 入力欄の扱い
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum Privacy {
    #[default]
    Normal,
    /// 打った内容を覚えてほしくない欄(ブラウザーのシークレットウィンドウなど．IS_PRIVATE)．変換はするが，学習しない
    Private,
    /// パスワードなどの秘密の欄．キーをそのままアプリに渡す
    Secure,
}

/// range の位置の入力欄の扱い．欄の種類は入力先のアプリが文脈に付けるもの(アプリの属性)なので，GetAppProperty で読む
/// (GetProperty は文字に付けた値を返し，アプリが知らせた欄の種類は返さない)．アプリが欄の種類を知らせなければ Normal
pub fn privacy(ec: u32, context: &ITfContext, range: &ITfRange) -> Privacy {
    // SAFETY: context と range は TSF が返した生きているもので，ec はこの編集の中だけで使う．
    // VARIANT は型(vt)を確かめてから読み，読んだあと VariantClear で放す
    unsafe {
        let Ok(mut value) = context
            .GetAppProperty(&GUID_PROP_INPUTSCOPE)
            .and_then(|property| property.GetValue(ec, range))
        else {
            return Privacy::Normal;
        };
        let inner = &value.Anonymous.Anonymous;
        let scope = if inner.vt == VT_UNKNOWN {
            (*inner.Anonymous.punkVal)
                .as_ref()
                .and_then(|unknown| unknown.cast::<ITfInputScope>().ok())
        } else {
            None
        };
        let privacy = scope.map(|scope| privacy_of(&scope)).unwrap_or_default();
        let _ = VariantClear(&mut value);
        privacy
    }
}

fn privacy_of(scope: &ITfInputScope) -> Privacy {
    let mut scopes = std::ptr::null_mut();
    let mut count = 0u32;
    // SAFETY: GetInputScopes は count 個の並びを返し，受け取った側が CoTaskMemFree で放す
    unsafe {
        if scope.GetInputScopes(&mut scopes, &mut count).is_err() || scopes.is_null() {
            return Privacy::Normal;
        }
        let kinds = std::slice::from_raw_parts(scopes, count as usize);
        let privacy = if kinds.iter().any(|kind| SECURE_SCOPES.contains(kind)) {
            Privacy::Secure
        } else if kinds.contains(&IS_PRIVATE) {
            Privacy::Private
        } else {
            Privacy::Normal
        };
        CoTaskMemFree(Some(scopes as *const _));
        privacy
    }
}

#[cfg(test)]
mod tests {
    use super::super::edit_session;
    use super::*;
    use std::cell::Cell;
    use std::mem::ManuallyDrop;
    use std::rc::Rc;
    use windows::Win32::Foundation::{E_NOTIMPL, HWND, POINT, RECT};
    use windows::Win32::System::Com::{
        CoCreateInstance, CoInitializeEx, CoTaskMemAlloc, CLSCTX_INPROC_SERVER,
        COINIT_APARTMENTTHREADED,
    };
    use windows::Win32::System::Variant::VARIANT;
    use windows::Win32::UI::TextServices::{
        CLSID_TF_ThreadMgr, ITfContextOwner, ITfContextOwner_Impl, ITfInputScope_Impl, ITfSource,
        ITfThreadMgr, IS_DEFAULT, IS_URL, TF_ES_READ, TF_ES_SYNC, TS_STATUS,
    };
    use windows_core::{implement, IUnknown, Result, BOOL, BSTR, GUID};

    /// 欄の種類を 1 つ知らせる入力先
    #[implement(ITfInputScope)]
    struct Scope(InputScope);

    impl ITfInputScope_Impl for Scope_Impl {
        fn GetInputScopes(&self, scopes: *mut *mut InputScope, count: *mut u32) -> Result<()> {
            // SAFETY: 呼ぶ側が書き込める場所を渡す．並びは受け取った側が CoTaskMemFree で放す
            unsafe {
                let list = CoTaskMemAlloc(std::mem::size_of::<InputScope>()) as *mut InputScope;
                list.write(self.0);
                scopes.write(list);
                count.write(1);
            }
            Ok(())
        }
        fn GetPhrase(&self, _: *mut *mut BSTR, _: *mut u32) -> Result<()> {
            Err(E_NOTIMPL.into())
        }
        fn GetRegularExpression(&self) -> Result<BSTR> {
            Err(E_NOTIMPL.into())
        }
        fn GetSRGS(&self) -> Result<BSTR> {
            Err(E_NOTIMPL.into())
        }
        fn GetXML(&self) -> Result<BSTR> {
            Err(E_NOTIMPL.into())
        }
    }

    #[implement(ITfContextOwner)]
    struct Owner(Option<InputScope>);

    impl ITfContextOwner_Impl for Owner_Impl {
        fn GetACPFromPoint(&self, _: *const POINT, _: u32) -> Result<i32> {
            Err(E_NOTIMPL.into())
        }
        fn GetTextExt(&self, _: i32, _: i32, _: *mut RECT, _: *mut BOOL) -> Result<()> {
            Err(E_NOTIMPL.into())
        }
        fn GetScreenExt(&self) -> Result<RECT> {
            Err(E_NOTIMPL.into())
        }
        fn GetStatus(&self) -> Result<TS_STATUS> {
            Ok(TS_STATUS::default())
        }
        fn GetWnd(&self) -> Result<HWND> {
            Ok(HWND::default())
        }
        fn GetAttribute(&self, attribute: *const GUID) -> Result<VARIANT> {
            let mut value = VARIANT::default();
            // SAFETY: attribute は TSF が渡す識別子．VARIANT は型と中身をそろえて書く
            unsafe {
                if let (true, Some(scope)) = (*attribute == GUID_PROP_INPUTSCOPE, self.0) {
                    let scope: ITfInputScope = Scope(scope).into();
                    let inner = &mut *value.Anonymous.Anonymous;
                    inner.vt = VT_UNKNOWN;
                    inner.Anonymous.punkVal = ManuallyDrop::new(scope.cast::<IUnknown>().ok());
                }
            }
            Ok(value)
        }
    }

    /// 欄の種類を知らせる(None なら知らせない)入力先の文脈を実際の TSF に作り，読み取った扱いを返す
    fn read(scope: Option<InputScope>) -> Result<Privacy> {
        // SAFETY: 引数はどれもこの関数の中で作った生きているもの．COM はこのテストのスレッドで初期化する
        unsafe {
            let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
            let manager: ITfThreadMgr =
                CoCreateInstance(&CLSID_TF_ThreadMgr, None, CLSCTX_INPROC_SERVER)?;
            let client_id = manager.Activate()?;
            let document = manager.CreateDocumentMgr()?;
            let mut context: Option<ITfContext> = None;
            let mut cookie = 0;
            document.CreateContext(client_id, 0, None::<&IUnknown>, &mut context, &mut cookie)?;
            let context = context.ok_or(E_NOTIMPL)?;
            let owner: ITfContextOwner = Owner(scope).into();
            let source: ITfSource = context.cast()?;
            let advised = source.AdviseSink(&ITfContextOwner::IID, &owner)?;
            document.Push(&context)?;

            let found = Rc::new(Cell::new(None));
            let output = found.clone();
            let target = context.clone();
            edit_session::request(&context, client_id, TF_ES_SYNC | TF_ES_READ, move |ec| {
                let start = target.GetStart(ec)?;
                output.set(Some(privacy(ec, &target, &start)));
                Ok(())
            })?;

            source.UnadviseSink(advised)?;
            document.Pop(windows::Win32::UI::TextServices::TF_POPF_ALL)?;
            manager.Deactivate()?;
            found.get().ok_or_else(|| E_NOTIMPL.into())
        }
    }

    #[test]
    fn アプリが知らせた欄の種類から秘密の欄と覚えない欄を見分ける() {
        for scope in SECURE_SCOPES {
            assert_eq!(read(Some(scope)), Ok(Privacy::Secure), "{scope:?}");
        }
        assert_eq!(read(Some(IS_PRIVATE)), Ok(Privacy::Private));
        for scope in [IS_DEFAULT, IS_URL] {
            assert_eq!(read(Some(scope)), Ok(Privacy::Normal), "{scope:?}");
        }
        assert_eq!(read(None), Ok(Privacy::Normal));
    }
}
