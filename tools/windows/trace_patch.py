# 確認用: 入力側の DLL に，処理の名前と時刻だけの記録(文字は書かない)と，送ったキーの数の記録を足す
import re, sys
root = sys.argv[1]
p = root + '/apps/windows/crates/ipc/src/client.rs'
s = open(p, encoding='utf-8').read()
a = '        let id = self.next_id.fetch_add(1, Ordering::Relaxed);\n'
assert s.count(a) == 1
s = s.replace(a, a + """        if let RequestBody::Key { context, .. } = &body {
            trace(if context.is_secure { "KEY secure" } else { "KEY plain" });
        }
""")
s = s.replace("            connection = connect().map_err(FrameError::from).and_then(greet).ok();\n", "            connection = match connect().map_err(FrameError::from).and_then(greet) {\n                Ok(stream) => Some(stream),\n                Err(error) => {\n                    trace(&format!(\"CONNECT failed {error:?}\"));\n                    None\n                }\n            };\n            trace(\"CONNECT tried\");\n")
s += """
pub fn trace(step: &str) {
    if let Ok(path) = std::env::var("HAJIME_TRACE") {
        if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |at| at.as_millis() % 1_000_000);
            let _ = writeln!(file, "{now} {step}");
        }
    }
}
"""
open(p, 'w', encoding='utf-8').write(s)
p = root + '/apps/windows/crates/tsf/src/com/text_service.rs'
s = open(p, encoding='utf-8').read()
for name in ['OnSetFocus', 'OnKillThreadFocus', 'OnSetThreadFocus', 'Deactivate', 'OnCompositionTerminated', 'recover', 'type_unanswered', 'restart_engine',
             'finish_composition', 'activate', 'settle_terminated', 'settle_lost', 'forget_lost', 'discard_late', 'end_terminated', 'forget_session', 'commit_shown']:
    s = re.sub(r'(\n    fn ' + name + r'\((?:[^{;]*)\{\n)', lambda m: m[1] + f'        ipc::client::trace("{name}");\n', s)
s = s.replace('        let has_composition = self.inner.borrow().composition.is_some();\n        if refusal::is_refused(starts, requested.is_err()',
 '        let has_composition = self.inner.borrow().composition.is_some();\n        ipc::client::trace(&format!("edit starts={starts} error={} composition={has_composition}", requested.is_err()));\n        if refusal::is_refused(starts, requested.is_err()', 1)
s = s.replace('        if let Some(mark) = keyboard::replay_mark() {\n', '        if let Some(mark) = keyboard::replay_mark() {\n            ipc::client::trace("MARK");\n')
s = s.replace('        let sent = keyboard::replay(&strokes);\n', '        ipc::client::trace(&format!("REPLAY {}", strokes.len()));\n        let sent = keyboard::replay(&strokes);\n')
a = '        let moved = self.inner.borrow_mut().tab_sent.take();\n'
if a in s:
    s = s.replace(a, a + """        if let Some((from, at)) = &moved {
            let stays = from.is_some() && same_context(from.as_ref(), focused.as_ref());
            ipc::client::trace(&format!("SETTLE {} {}ms", if stays { "移らず" } else { "移った" }, at.elapsed().as_millis()));
        }
""")
for name in ['ensure_session', 'keep_holding', 'hold_key', 'release_held', 'send_held', 'on_wake', 'lose_session', 'survive_engine_loss']:
    s = re.sub(r'(\n    fn ' + name + r'\((?:[^{;]*)\{\n)', lambda m: m[1] + f'        ipc::client::trace("{name}");\n', s)
s = s.replace('            Outcome::Unavailable => return,\n        };\n        if let ResponseBody::SessionOpened', '            Outcome::Unavailable => {\n                ipc::client::trace("OPEN unavailable");\n                return;\n            }\n        };\n        ipc::client::trace("OPEN reply");\n        if let ResponseBody::SessionOpened')
open(p, 'w', encoding='utf-8').write(s)

p = root + '/apps/windows/crates/ipc/src/liveness.rs'
s = open(p, encoding='utf-8').read()
a = 'Outcome::Reply(ResponseBody::Progress { value }) => self.clock.answered(value),'
assert s.count(a) == 1
s = s.replace(a, """Outcome::Reply(ResponseBody::Progress { value }) => {
                    crate::client::trace(&format!("LIVE {value} quiet {}", self.clock.quiet.as_millis()));
                    self.clock.answered(value)
                }""")
a = '        self.quiet >= STALL\n'
assert s.count(a) == 1
s = s.replace(a, '        if self.quiet >= STALL {\n            crate::client::trace("LIVE stalled");\n        }\n' + a)
open(p, 'w', encoding='utf-8').write(s)
