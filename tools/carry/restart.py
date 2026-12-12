"""確認用: 選び直す → 離れる → 同じエンジンで見る → 終了 → 起動 → すぐ見る → 1 分後に見る．使い方: restart.py <名前> <エンジンのあるフォルダ>"""
import shutil
import os, sys
exec(open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[0])), "lib.py"), encoding="utf-8").read())
WORDS = "kikai seika kouen hashi kaitou kanshou taishou ishi kishou kouka shiji seisaku kousei ikou kakunin shuusei jishin douki kenntou hoshou".split()
label, folder = sys.argv[1:3]
def start():
    log = open(os.devnull, "w")
    return subprocess.Popen([os.path.join(folder, "hajime-engine-host" + (".exe" if WINDOWS else ""))], stdout=log, stderr=log)
def stop(p):
    p.kill(); p.wait(); time.sleep(1)
    if not WINDOWS:
        for role in ("engine", "ui"):
            path = os.path.join(os.environ["XDG_RUNTIME_DIR"], "haji.men", role + ".sock")
            if os.path.exists(path): os.remove(path)
def top(e): return {w: first(e, w) for w in WORDS}
def run(context, rounds):
    for d in data_directories(): shutil.rmtree(d, ignore_errors=True); os.makedirs(d)
    json.dump({"liveConversion": False, "contextLearning": context, "schemaVersion": 21}, open(SETTINGS, "w"))
    p = start(); e = Engine(); base = top(e); target = {w: choose(e, w) for w in WORDS}
    for _ in range(rounds - 1):
        for w in WORDS: choose(e, w, target[w])
    now = top(e); time.sleep(20); later = top(e); stop(p)
    p = start(); e = Engine(); cold = top(e); time.sleep(60); warm = top(e); stop(p)
    count = lambda t: sum(t[w] == target[w] for w in WORDS)
    print(f"RESULT {label} 文脈学習 {context} 回数 {rounds}: 直後 {count(now)} 20 秒後 {count(later)} 起動し直して {count(cold)} 1 分後 {count(warm)} / {len(WORDS)}")
    for w in WORDS:
        if not now[w] == later[w] == cold[w] == warm[w] == target[w]: print(f"RESULT    {w} 元 {base[w]} 選んだ {target[w]} 直後 {now[w]} 20秒後 {later[w]} 再起動 {cold[w]} 1分後 {warm[w]}")
    sys.stdout.flush()
for context in (False, True):
    for rounds in (1, 4): run(context, rounds)
