//! 手書き認識の Zinnia(libzinnia．tegaki や tomoe が使う，端末の中だけで読む認識器)を呼ぶラッパー(Windows の Windows.UI.Input.Inking に当たる)．
//! 入れていない利用者も多いので，ビルドのときにはつながず，使うときに dlopen で読み込む．無ければ読み込めなかったことを返すだけにする．
//! 関数の型は zinnia.h のとおり
#![allow(unsafe_code)]

use crate::sys;
use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::os::unix::ffi::OsStrExt;
use std::path::Path;
use std::ptr::NonNull;

/// 読み込めなかった理由．案内を出し分けられるように分ける
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Missing {
    /// libzinnia が入っていない
    Library,
    /// 認識に使う字のモデルのファイルが無い(読めない)
    Model,
}

type RecognizerNew = unsafe extern "C" fn() -> *mut c_void;
type RecognizerOpen = unsafe extern "C" fn(*mut c_void, *const c_char) -> c_int;
type Destroy = unsafe extern "C" fn(*mut c_void);
type Classify = unsafe extern "C" fn(*mut c_void, *const c_void, usize) -> *mut c_void;
type CharacterNew = unsafe extern "C" fn() -> *mut c_void;
type CharacterSetSize = unsafe extern "C" fn(*mut c_void, usize);
type CharacterAdd = unsafe extern "C" fn(*mut c_void, usize, c_int, c_int) -> c_int;
type ResultSize = unsafe extern "C" fn(*mut c_void) -> usize;
type ResultValue = unsafe extern "C" fn(*mut c_void, usize) -> *const c_char;

/// 読み込んだ libzinnia の関数．ライブラリはプロセスが終わるまで読み込んだままにする(dlclose しない)ので，関数のポインタはずっと有効
#[derive(Clone, Copy)]
struct Functions {
    recognizer_new: RecognizerNew,
    recognizer_open: RecognizerOpen,
    recognizer_destroy: Destroy,
    recognizer_classify: Classify,
    character_new: CharacterNew,
    character_set_width: CharacterSetSize,
    character_set_height: CharacterSetSize,
    character_add: CharacterAdd,
    character_destroy: Destroy,
    result_size: ResultSize,
    result_value: ResultValue,
    result_destroy: Destroy,
}

/// handle から name の関数を引く．無ければ None
///
/// # Safety
/// handle は dlopen が返した生きているライブラリ．T は name の関数の C での型に合った関数のポインタの型
unsafe fn symbol<T: Copy>(handle: NonNull<c_void>, name: &CStr) -> Option<T> {
    // SAFETY: handle は生きているライブラリ，name は NUL で終わる
    let address = unsafe { sys::dlsym(handle.as_ptr(), name.as_ptr()) };
    if address.is_null() || std::mem::size_of::<T>() != std::mem::size_of::<*mut c_void>() {
        return None;
    }
    // SAFETY: T は関数のポインタの型(大きさはポインタと同じことを上で確かめた)．address は NULL でない関数の番地
    Some(unsafe { std::mem::transmute_copy::<*mut c_void, T>(&address) })
}

impl Functions {
    /// names を前から順に試して読み込む
    fn load(names: &[&CStr]) -> Option<Self> {
        let handle = names.iter().find_map(|name| {
            // SAFETY: name は NUL で終わる．名前だけを渡すので，OS のいつもの置き場所から探す
            NonNull::new(unsafe { sys::dlopen(name.as_ptr(), sys::RTLD_NOW) })
        })?;
        // SAFETY: handle は読み込んだばかりのライブラリ．それぞれの型は zinnia.h の宣言に合わせてある
        unsafe {
            Some(Self {
                recognizer_new: symbol(handle, c"zinnia_recognizer_new")?,
                recognizer_open: symbol(handle, c"zinnia_recognizer_open")?,
                recognizer_destroy: symbol(handle, c"zinnia_recognizer_destroy")?,
                recognizer_classify: symbol(handle, c"zinnia_recognizer_classify")?,
                character_new: symbol(handle, c"zinnia_character_new")?,
                character_set_width: symbol(handle, c"zinnia_character_set_width")?,
                character_set_height: symbol(handle, c"zinnia_character_set_height")?,
                character_add: symbol(handle, c"zinnia_character_add")?,
                character_destroy: symbol(handle, c"zinnia_character_destroy")?,
                result_size: symbol(handle, c"zinnia_result_size")?,
                result_value: symbol(handle, c"zinnia_result_value")?,
                result_destroy: symbol(handle, c"zinnia_result_destroy")?,
            })
        }
    }
}

/// 字のモデルを開いた認識器．作ったスレッドの中だけで使う(Send でも Sync でもない)
pub struct Recognizer {
    functions: Functions,
    raw: NonNull<c_void>,
}

impl Recognizer {
    /// libraries(共有ライブラリの名前)と models(字のモデルのファイル)を，それぞれ前から順に試して開く
    pub fn open(libraries: &[&CStr], models: &[&Path]) -> Result<Self, Missing> {
        let functions = Functions::load(libraries).ok_or(Missing::Library)?;
        for model in models {
            if !model.is_file() {
                continue;
            }
            let Ok(path) = CString::new(model.as_os_str().as_bytes()) else {
                continue;
            };
            // SAFETY: 引数の無い作成の関数．返った認識器は，開けなければすぐ destroy し，開ければこの型が destroy する
            let Some(raw) = NonNull::new(unsafe { (functions.recognizer_new)() }) else {
                continue;
            };
            // SAFETY: raw は生きている認識器，path は NUL で終わる
            if unsafe { (functions.recognizer_open)(raw.as_ptr(), path.as_ptr()) } != 0 {
                return Ok(Self { functions, raw });
            }
            // SAFETY: raw は上で作った認識器
            unsafe { (functions.recognizer_destroy)(raw.as_ptr()) };
        }
        Err(Missing::Model)
    }

    /// 幅 width・高さ height の欄に書いた線(線ごとの点の列．欄の左上が原点)を 1 字として読み，よさそうな順に count 個までの字を返す
    pub fn classify(
        &self,
        width: usize,
        height: usize,
        strokes: &[Vec<(i32, i32)>],
        count: usize,
    ) -> Vec<String> {
        let functions = &self.functions;
        // SAFETY: 引数の無い作成の関数．返った字は，この関数の終わりで destroy する
        let Some(character) = NonNull::new(unsafe { (functions.character_new)() }) else {
            return Vec::new();
        };
        // SAFETY: character は生きている字．点は値で渡す
        unsafe {
            (functions.character_set_width)(character.as_ptr(), width);
            (functions.character_set_height)(character.as_ptr(), height);
            for (index, stroke) in strokes.iter().enumerate() {
                for (x, y) in stroke {
                    (functions.character_add)(character.as_ptr(), index, *x, *y);
                }
            }
        }
        let mut values = Vec::new();
        // SAFETY: raw と character は生きている．返った結果(NULL のこともある)は読み終えたら destroy する．
        // 結果の文字列は結果が生きているあいだ有効な，NUL で終わる UTF-8
        unsafe {
            let result =
                (functions.recognizer_classify)(self.raw.as_ptr(), character.as_ptr(), count);
            if !result.is_null() {
                for index in 0..(functions.result_size)(result) {
                    let value = (functions.result_value)(result, index);
                    if !value.is_null() {
                        values.push(CStr::from_ptr(value).to_string_lossy().into_owned());
                    }
                }
                (functions.result_destroy)(result);
            }
            (functions.character_destroy)(character.as_ptr());
        }
        values
    }
}

impl Drop for Recognizer {
    fn drop(&mut self) {
        // SAFETY: raw はこの型が持つ認識器
        unsafe { (self.functions.recognizer_destroy)(self.raw.as_ptr()) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ライブラリが無ければ_無いことを返す() {
        let opened = Recognizer::open(&[c"libhajime-no-such-library.so"], &[]);
        assert_eq!(opened.err(), Some(Missing::Library));
    }

    /// Zinnia が入っていれば，モデルが無いことを見分ける(入っていない機械では確かめない)
    #[test]
    fn モデルが無ければ_無いことを返す() {
        if Functions::load(&[c"libzinnia.so.0"]).is_none() {
            return;
        }
        let opened = Recognizer::open(
            &[c"libzinnia.so.0"],
            &[Path::new("/nonexistent/handwriting-ja.model")],
        );
        assert_eq!(opened.err(), Some(Missing::Model));
    }
}
