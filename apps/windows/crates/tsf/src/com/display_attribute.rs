use super::guard::guard;
use super::ids::{
    GUID_ATTRIBUTE_AGREED, GUID_ATTRIBUTE_CONVERTED, GUID_ATTRIBUTE_CORRECTION,
    GUID_ATTRIBUTE_DISPUTED, GUID_ATTRIBUTE_FOCUSED, GUID_ATTRIBUTE_READING,
};
use crate::plan::Appearance;
use std::cell::Cell;
use windows::Win32::Foundation::{COLORREF, E_INVALIDARG};
use windows::Win32::UI::TextServices::{
    IEnumTfDisplayAttributeInfo, IEnumTfDisplayAttributeInfo_Impl, ITfDisplayAttributeInfo,
    ITfDisplayAttributeInfo_Impl, TF_ATTR_CONVERTED, TF_ATTR_INPUT, TF_ATTR_TARGET_CONVERTED,
    TF_CT_COLORREF, TF_CT_NONE, TF_DA_ATTR_INFO, TF_DA_COLOR, TF_DA_COLOR_0, TF_DA_LINESTYLE,
    TF_DISPLAYATTRIBUTE, TF_LS_DASH, TF_LS_DOT, TF_LS_SOLID,
};
use windows_core::{implement, Error, Result, BOOL, BSTR, GUID};

/// 結果がそろった所の字の色(0x8E8E93 を COLORREF の並び 0x00BBGGRR にしたもの．DefaultSettings.agreedTextGray と同じ色)
const AGREED_TEXT_COLORREF: u32 = 0x0093_8E8E;

pub const APPEARANCES: [Appearance; 6] = [
    Appearance::Reading,
    Appearance::Converted,
    Appearance::Focused,
    Appearance::Correction,
    Appearance::Disputed,
    Appearance::Agreed,
];

pub fn guid(appearance: Appearance) -> GUID {
    match appearance {
        Appearance::Reading => GUID_ATTRIBUTE_READING,
        Appearance::Converted => GUID_ATTRIBUTE_CONVERTED,
        Appearance::Focused => GUID_ATTRIBUTE_FOCUSED,
        Appearance::Correction => GUID_ATTRIBUTE_CORRECTION,
        Appearance::Disputed => GUID_ATTRIBUTE_DISPUTED,
        Appearance::Agreed => GUID_ATTRIBUTE_AGREED,
    }
}

fn attribute(appearance: Appearance) -> TF_DISPLAYATTRIBUTE {
    let (line, bold, info): (TF_DA_LINESTYLE, bool, TF_DA_ATTR_INFO) = match appearance {
        Appearance::Reading => (TF_LS_SOLID, false, TF_ATTR_INPUT),
        Appearance::Converted => (TF_LS_SOLID, false, TF_ATTR_CONVERTED),
        Appearance::Focused => (TF_LS_SOLID, true, TF_ATTR_TARGET_CONVERTED),
        Appearance::Correction => (TF_LS_DOT, false, TF_ATTR_INPUT),
        Appearance::Disputed => (TF_LS_DASH, false, TF_ATTR_INPUT),
        Appearance::Agreed => (TF_LS_SOLID, false, TF_ATTR_CONVERTED),
    };
    let none = TF_DA_COLOR {
        r#type: TF_CT_NONE,
        Anonymous: TF_DA_COLOR_0 { nIndex: 0 },
    };
    // 結果がそろった所だけ，字を薄い灰色にする(DefaultSettings.agreedTextGray = 0x8E8E93．COLORREF は 0x00BBGGRR)．
    // 入力先の背景の色は分からないので，明るくも暗くも読める中間の灰色にする．字の色を受け取らないアプリでは，下線だけが出る
    let text = if appearance == Appearance::Agreed {
        TF_DA_COLOR {
            r#type: TF_CT_COLORREF,
            Anonymous: TF_DA_COLOR_0 {
                cr: COLORREF(AGREED_TEXT_COLORREF),
            },
        }
    } else {
        none
    };
    TF_DISPLAYATTRIBUTE {
        crText: text,
        crBk: none,
        lsStyle: line,
        fBoldLine: BOOL::from(bold),
        crLine: none,
        bAttr: info,
    }
}

fn appearance_of(guid: &GUID) -> Option<Appearance> {
    APPEARANCES
        .into_iter()
        .find(|appearance| self::guid(*appearance) == *guid)
}

pub fn info(guid: &GUID) -> Result<ITfDisplayAttributeInfo> {
    let appearance = appearance_of(guid).ok_or_else(|| Error::from(E_INVALIDARG))?;
    Ok(DisplayAttributeInfo { appearance }.into())
}

pub fn enumerate() -> IEnumTfDisplayAttributeInfo {
    EnumDisplayAttributeInfo {
        index: Cell::new(0),
    }
    .into()
}

#[implement(ITfDisplayAttributeInfo)]
struct DisplayAttributeInfo {
    appearance: Appearance,
}

impl ITfDisplayAttributeInfo_Impl for DisplayAttributeInfo_Impl {
    fn GetGUID(&self) -> Result<GUID> {
        Ok(guid(self.appearance))
    }

    fn GetDescription(&self) -> Result<BSTR> {
        Ok(BSTR::from("Hajime IME"))
    }

    fn GetAttributeInfo(&self, pda: *mut TF_DISPLAYATTRIBUTE) -> Result<()> {
        guard(|| {
            if pda.is_null() {
                return Err(Error::from(E_INVALIDARG));
            }
            unsafe { *pda = attribute(self.appearance) };
            Ok(())
        })
    }

    fn SetAttributeInfo(&self, _pda: *const TF_DISPLAYATTRIBUTE) -> Result<()> {
        Ok(())
    }

    fn Reset(&self) -> Result<()> {
        Ok(())
    }
}

#[implement(IEnumTfDisplayAttributeInfo)]
struct EnumDisplayAttributeInfo {
    index: Cell<usize>,
}

impl IEnumTfDisplayAttributeInfo_Impl for EnumDisplayAttributeInfo_Impl {
    fn Clone(&self) -> Result<IEnumTfDisplayAttributeInfo> {
        Ok(EnumDisplayAttributeInfo {
            index: Cell::new(self.index.get()),
        }
        .into())
    }

    fn Next(
        &self,
        ulcount: u32,
        rginfo: *mut Option<ITfDisplayAttributeInfo>,
        pcfetched: *mut u32,
    ) -> Result<()> {
        guard(|| {
            if rginfo.is_null() {
                return Err(Error::from(E_INVALIDARG));
            }
            let mut fetched = 0u32;
            while fetched < ulcount {
                let Some(appearance) = APPEARANCES.get(self.index.get()).copied() else {
                    break;
                };
                let info: ITfDisplayAttributeInfo = DisplayAttributeInfo { appearance }.into();
                unsafe { rginfo.add(fetched as usize).write(Some(info)) };
                fetched += 1;
                self.index.set(self.index.get() + 1);
            }
            if !pcfetched.is_null() {
                unsafe { *pcfetched = fetched };
            }
            if fetched == ulcount {
                Ok(())
            } else {
                Err(Error::from(windows::Win32::Foundation::S_FALSE))
            }
        })
    }

    fn Reset(&self) -> Result<()> {
        self.index.set(0);
        Ok(())
    }

    fn Skip(&self, ulcount: u32) -> Result<()> {
        self.index
            .set(self.index.get().saturating_add(ulcount as usize));
        Ok(())
    }
}
