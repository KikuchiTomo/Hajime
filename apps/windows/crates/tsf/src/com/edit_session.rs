use super::guard::guard;
use std::cell::RefCell;
use std::rc::Rc;
use windows::Win32::UI::TextServices::{
    ITfContext, ITfEditSession, ITfEditSession_Impl, TF_CONTEXT_EDIT_CONTEXT_FLAGS,
    TF_ES_ASYNCDONTCARE, TF_ES_READWRITE, TF_ES_SYNC,
};
use windows_core::{implement, Result};

type Body = Box<dyn FnOnce(u32) -> Result<()>>;

#[implement(ITfEditSession)]
struct EditSession {
    body: Rc<RefCell<Option<Body>>>,
}

impl ITfEditSession_Impl for EditSession_Impl {
    fn DoEditSession(&self, ec: u32) -> Result<()> {
        guard(|| match self.body.borrow_mut().take() {
            Some(body) => body(ec),
            None => Ok(()),
        })
    }
}

pub fn request(
    context: &ITfContext,
    client_id: u32,
    flags: TF_CONTEXT_EDIT_CONTEXT_FLAGS,
    body: impl FnOnce(u32) -> Result<()> + 'static,
) -> Result<()> {
    request_shared(
        context,
        client_id,
        flags,
        Rc::new(RefCell::new(Some(Box::new(body)))),
    )
}

fn request_shared(
    context: &ITfContext,
    client_id: u32,
    flags: TF_CONTEXT_EDIT_CONTEXT_FLAGS,
    body: Rc<RefCell<Option<Body>>>,
) -> Result<()> {
    let session: ITfEditSession = EditSession { body }.into();
    let result = unsafe { context.RequestEditSession(client_id, &session, flags)? };
    result.ok()
}

/// 文書への書き込みを，キーの返事を返すまでに終えるよう求める．確定してからキーをアプリに渡すときに使う
/// (非同期だと，IMM32 のアプリなどで確定の前にキーが届き，文字の順が入れ替わる)．同期で受け付けられなかった
/// (まだ動いていない)ときは，非同期で求め直す
pub fn request_before_return(
    context: &ITfContext,
    client_id: u32,
    body: impl FnOnce(u32) -> Result<()> + 'static,
) -> Result<()> {
    let body: Rc<RefCell<Option<Body>>> = Rc::new(RefCell::new(Some(Box::new(body))));
    let sync = request_shared(
        context,
        client_id,
        TF_ES_SYNC | TF_ES_READWRITE,
        body.clone(),
    );
    if sync.is_ok() || body.borrow().is_none() {
        return sync;
    }
    request_shared(
        context,
        client_id,
        TF_ES_ASYNCDONTCARE | TF_ES_READWRITE,
        body,
    )
}
