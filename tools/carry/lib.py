"""確認用: 版を替えても設定・学習・ユーザー辞書が残り，変換に効くかを，本物のエンジンと話して見る．
使い方: carry.py <段> <記録のファイル>   段: old-write，new-read，new-write，old-read，new-again"""
import hashlib, json, os, socket, struct, subprocess, sys, time
WINDOWS = os.name == "nt"
PLAIN = {"shift": False, "control": False, "alt": False}
CONTEXT = {"applicationId": "notepad.exe", "isSecure": False, "canReplacePrecedingText": True}
WORDS = ["kouen", "kikai", "seika", "hashi", "kaitou"]
DICTIONARY = {"reading": "ざぴょん", "word": "ザピョン確認語", "wordClass": "noun", "comment": "持ち越しの確認"}

def data_directories():
    if WINDOWS: return [os.path.join(os.environ[n], "haji.men", "IME") for n in ("APPDATA", "LOCALAPPDATA")]
    return [os.path.join(os.environ[n], "haji.men", "IME") for n in ("XDG_CONFIG_HOME", "XDG_DATA_HOME")]

def files():
    result = {}
    for root in data_directories():
        for folder, _, names in os.walk(root):
            for name in names:
                path = os.path.join(folder, name)
                try: result[os.path.relpath(path, root)] = [os.path.getsize(path), hashlib.sha256(open(path, "rb").read()).hexdigest()[:8]]
                except OSError as error: result[os.path.relpath(path, root)] = [str(error)]
    return result

class Engine:
    def __init__(self):
        if WINDOWS:
            out = subprocess.run(["powershell", "-NoProfile", "-Command", "[Security.Principal.WindowsIdentity]::GetCurrent().User.Value; (Get-Process -Id $PID).SessionId"], capture_output=True, text=True).stdout.split()
            name = rf"\\.\pipe\hajime.{out[0]}.{out[1]}.engine"
        else: name = os.path.join(os.environ["XDG_RUNTIME_DIR"], "haji.men", "engine.sock")
        for attempt in range(120):
            try:
                if WINDOWS: self.stream = open(name, "r+b", buffering=0)
                else:
                    s = socket.socket(socket.AF_UNIX); s.connect(name); self.stream = s.makefile("rwb", buffering=0)
                break
            except OSError as error:
                last = error; time.sleep(1)
        else: raise SystemExit(f"エンジンにつなげない: {last}")
        self.id = 0
        print("つないだ", self.ask({"type": "hello", "protocolVersion": 4}))
    def read(self, count):
        data = b""
        while len(data) < count:
            part = self.stream.read(count - len(data))
            if not part: raise SystemExit("接続が閉じた")
            data += part
        return data
    def ask(self, body):
        self.id += 1
        frame = json.dumps({"id": self.id, "body": body}, ensure_ascii=False).encode()
        self.stream.write(struct.pack("<I", len(frame)) + frame)
        while True:
            reply = json.loads(self.read(struct.unpack("<I", self.read(4))[0]))
            if reply["id"] == self.id: return reply["body"]
    def rewrite(self):
        """入力メニューでライブ変換を 2 回切り替える．値は元に戻り，エンジンが読んだ設定の全体がファイルに書き直される"""
        for _ in range(2):
            reply = self.ask({"type": "menu", "command": {"type": "toggleLiveConversion"}})
            if reply["type"] == "error": raise SystemExit(f"メニューを使えない: {reply}")
        time.sleep(1)
    def fields(self, names=()):
        self.rewrite()
        values = load()
        return {k: values.get(k) for k in names} if names else {k: v for k, v in values.items() if k != "schemaVersion"}
    def write(self, values):
        """設定のファイルを書き換え，エンジンが見張りで読み直すのを待つ"""
        self.rewrite(); now = load(); now.update(values)
        temporary = SETTINGS + ".carry"
        with open(temporary, "w", encoding="utf-8") as f: json.dump(now, f, ensure_ascii=False)
        os.replace(temporary, SETTINGS); time.sleep(5)
    def words(self): return load()["userDictionary"]

SETTINGS = os.path.join(data_directories()[0], "settings.json")
def load(): return json.load(open(SETTINGS, encoding="utf-8"))

class Field:
    """1 つの入力欄．見えている文字(text)と確定した文字(committed)を持つ"""
    def __init__(self, engine):
        self.engine, self.text, self.committed = engine, "", ""
        self.session = engine.ask({"type": "openSession"})["session"]
        self.apply(engine.ask({"type": "activate", "session": self.session, "context": CONTEXT}))
        self.apply(engine.ask({"type": "setMode", "session": self.session, "mode": "japanese"}))
    def apply(self, reply):
        for operation in reply.get("operations", []):
            if operation["type"] == "commit": self.committed += operation["text"]; self.text = ""
            if operation["type"] == "setComposition": self.text = "".join(s["text"] for s in operation["segments"])
    def key(self, key, **extra):
        self.apply(self.engine.ask({"type": "key", "session": self.session, "input": {"key": key, "modifiers": PLAIN, "isKeypad": False, **extra}, "context": CONTEXT}))
    def type(self, keys):
        for c in keys: self.key({"kind": "character", "text": c}, keyLabel=c)
    def close(self):
        # 入力欄から離れる．学習はこのときファイルに書き出される
        self.engine.ask({"type": "deactivate", "session": self.session})
        self.engine.ask({"type": "closeSession", "session": self.session})

def first(engine, keys):
    field = Field(engine); field.type(keys); field.key({"kind": "space"}); text = field.text
    for _ in range(3): field.key({"kind": "escape"})
    field.close(); return text

def choose(engine, keys, wanted=None):
    """2 番目(か wanted)の候補を選んで確定する"""
    field = Field(engine); field.type(keys); field.key({"kind": "space"}); top = field.text
    for _ in range(0 if top == wanted else 12):
        field.key({"kind": "space"})
        if field.text != top and (wanted is None or field.text == wanted): break
    field.key({"kind": "enter"}); field.close(); return field.committed

failures = []
def check(name, ok, detail=""):
    print(("良い  " if ok else "だめ  ") + name, detail); 
    if not ok: failures.append(name)

def same(name, before, after, ignore=()):
    different = {k: (before[k], after.get(k)) for k in before if k in after and k not in ignore and before[k] != after[k]}
    if "keymap" in different:
        # 表は行ごとに見る．元の行が順も含めてすべて残っていて，行が足されただけなら良い
        old, new = different["keymap"]; rows = iter(new); added = [r for r in new if r not in old]; gone = [r for r in old if r not in new]
        print("  キー設定: 足された行", json.dumps(added, ensure_ascii=False), "消えた行", json.dumps(gone, ensure_ascii=False))
        if all(any(r == n for n in rows) for r in old): del different["keymap"]
    missing = [k for k in before if k not in after]
    check(name, not different and not missing, f"比べた項目 {len(before)} 違い {json.dumps(different, ensure_ascii=False)[:700]} 無い {missing}")

