#!/usr/bin/env python3
"""初期設定ウィザードの見本(design/onboarding/pages.json)を，本物のエンジンの動きと比べる．

  scenes.py script <筋書き>            場面から，打つキーの筋書きを作る(hajime-playground --onboarding が読む)
  scenes.py check <筋書き> <結果>      見本と本物の違いを出す．違いがあれば終了コード 1
  scenes.py write <筋書き> <結果>      候補・文字種・先の枝・語の意味を，本物のとおりに pages.json に書き込む

make onboarding-scenes で書き込み，make check-onboarding-scenes で比べる(AI のモデルと同梱の辞書が要る)．
書き込むのは候補のウィンドウの中身だけ．入力中の文字と文節の区切りが違うときは知らせるので，場面を人が直す．
"""

from __future__ import annotations

import json
import re
import sys
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "design" / "onboarding" / "pages.json"
DEFAULTS = ROOT / "apps" / "windows" / "crates" / "settings" / "fixtures" / "sample.json"
# 比べるときの時刻と，そのときの書式の値(製品と同じ値かは OnboardingPlayerTests が確かめる)
CLOCK = json.loads((ROOT / "design" / "onboarding" / "templates.json").read_text(encoding="utf-8"))
NOW = datetime(*(CLOCK["now"][part] for part in ("year", "month", "day", "hour", "minute")))
BUILT_IN = {"@dateSlash": f"{NOW:%Y/%m/%d}", "@dateHyphen": f"{NOW:%Y-%m-%d}", "@dateKanji": "2026年10月26日", "@os": "linux", "@keymapPreset": "standard"}
TEMPLATES = CLOCK["values"]
MODIFIERS = {"Ctrl", "Shift", "Opt"}
PLACEHOLDER = re.compile(r"\{\{([\w@.]+)\}\}")
FULL = re.compile(r"^\{\{([\w@.]+)\}\}$")

# 本物と比べないページと，その理由
SKIPPED = {
    "exceptions": "利用者が登録した置き換えが要る", "linked": "利用者のファイルが要る",
    "switch": "入力モードの切り替え", "capslock": "入力モードの切り替え", "app-modes": "アプリの種類で変わる", "code": "アプリの種類で変わる",
    "games": "アプリの種類で変わる", "indicator": "入力モードの切り替え", "thumb": "親指シフトのキーの絵", "symbol-keys": "利用者が変えた記号のキーが要る",
    "romaji": "ほかの配列とローマ字の表", "handwriting": "手書き", "emoji-palette": "パレット", "symbol-palette": "パレット", "kanji-palette": "パレット",
    "chars": "文字の設定だけを見せる", "spacing": "確定した文字だけを見せる",
    "edit-reading": "打つキーを書いていない所がある", "learning": "学習したあとの結果を見せる", "style": "かな入力と英語入力の配列",
}
# まだ本物に合わせていないページと，違う見込みの所．違いは出すが，失敗にしない．合わせたら，ここから消す
PENDING: dict[str, str] = {}
# 上のページに出る変換のうち，ふつうに打てば確かめられるもの(打つキー，見せている文字)
PLAIN = [
    ("nihonn", "日本"), ("ekimaekafe", "駅前カフェ"), ("ekimaenokafe", "駅前のカフェ"), ("kaitouwoteisyutusuru", "回答を提出する"),
    ("kantandesu", "簡単です"), ("niwanohananimizuwoyaru", "庭の花に水をやる"), ("syuusei", "修正"), ("kaimono", "買い物"), ("desu", "です"),
    ("kyouha", "今日は"), ("dentaku", "電卓"), ("kisyagatoutyakusita", "汽車が到着した"),
]


def text_of(value: object) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return "" if value is None else str(value)


# 上のページの候補のウィンドウのうち，ふつうに打てば同じものが出るもの(ページ，場面の番号，行の番号，打つキー)
PANELS = [
    ("learning", 0, 2, "kaitouwoteisyutusuru Space"), ("learning", 0, 3, "kaitouwoteisyutusuru Space Down Down"),
]


TONES = {"correction": "fix", "suggestion": "suggest", "info": "info"}


# 選んで再変換するページと，その文字と読み
SELECTED = {"reconvert": {"word": "汽車", "reading": "きしゃ"}}


class Scene:
    """1 つの設定で見せる場面．steps は，元の行と，値を入れた行の組"""

    def __init__(self, page: dict, settings: dict, defaults: dict):
        self.page, self.settings = page, settings
        self.values = {**defaults, **BUILT_IN, **settings}
        self.scene = next((s for s in page["scenes"] if self.matches(s)), page["scenes"][-1])
        self.steps = [(raw, self.resolve(raw)) for raw in self.scene["steps"]]

    def matches(self, scene: dict) -> bool:
        def same(name: str, wanted: object) -> bool:
            current = text_of(self.values.get(name))
            return current in [text_of(item) for item in (wanted if isinstance(wanted, list) else [wanted])]

        return all(same(name, wanted) for name, wanted in scene.get("when", {}).items())

    def variable(self, name: str) -> object:
        variable = self.page.get("vars", {}).get(name)
        if variable is None:
            return self.values.get(name)
        if "template" in variable:
            # NOW の値．本物のエンジンの結果と比べるので，間違っていれば分かる
            text = variable["template"]
            for template, value in TEMPLATES.items():
                text = text.replace(template, value)
            return text
        if "value" in variable:
            return self.resolve(variable["value"])
        return self.resolve(variable["map"].get(text_of(self.values.get(variable["of"]))))

    def resolve(self, value: object) -> object:
        if isinstance(value, dict):
            return {key: self.resolve(item) for key, item in value.items()}
        if isinstance(value, list):
            return [self.resolve(item) for item in value]
        if not isinstance(value, str):
            return value
        if full := FULL.match(value):
            return self.variable(full[1])
        return PLACEHOLDER.sub(lambda match: text_of(self.variable(match[1])), value)

    def product_settings(self) -> dict:
        """エンジンに渡す設定(場面の with に書いた，利用者が登録した単語やマクロを足す)"""
        added = {key: value for key, value in self.scene.get("with", {}).items() if key != "imports"}
        return {**{key: value for key, value in self.settings.items() if key[0] != "@"}, **added}

    def run(self, name: str) -> dict:
        """hajime-playground に渡す筋書き．with の imports は，取り込んだ辞書の語"""
        return {"id": name, "settings": self.product_settings(), "imports": self.scene.get("with", {}).get("imports", []), "steps": self.script()[0]}

    def pressed(self, step: dict, keys: list[str]) -> list[str]:
        """見本で押すキー．一覧で書いた候補をツリー表示で見せるときは，OnboardingPlayer と同じく，文節から候補へ移る 1 回を足す"""
        panel = step.get("p")
        listed = isinstance(panel, dict) and panel.get("k") == "list" and panel.get("s", -1) >= 0
        if not listed or self.page.get("keepList") or self.values.get("candidatePresentation") != "automatic":
            return keys
        if keys == ["Down"] and self.on_trunk:
            self.on_trunk = False
            return ["Down"] * (panel["s"] + panel.get("pos", 1))
        self.on_trunk = panel["s"] == 0 and "Down" not in keys
        return keys

    def script(self) -> tuple[list[dict], list[int | None]]:
        """打つ手順と，手順ごとの場面の行の番号(場面に無い手順は None)"""
        self.on_trunk = False
        operations: list[dict] = []
        owners: list[int | None] = []

        def add(owner: int | None, **operation: object) -> None:
            operations.append(operation)
            owners.append(owner)

        for token in self.scene.get("from", "").split():
            add(None, **({"keys": [token]} if token[0].isupper() else {"text": token, "fresh": True}))
        for number, (_, step) in enumerate(self.steps):
            keys = step.get("key")
            if typed := step.get("type") or step.get("lit"):
                # 見本は出る文字で書いてあるので，打つキーに戻す
                add(number, text=typed.translate(str.maketrans("。、ー", ".,-")), fresh="pre" not in step)
            # 文字を選んでいるときの再変換のキーは，読みを添えて渡す(アプリが OS か索引から求める読み)
            elif keys and "after" in step and (selected := SELECTED.get(self.page["id"])) and step.get("m"):
                add(number, reconvert=selected, fresh=True)
            # 設定の画面の絵の中で押すキー(割り当てるキー)は，エンジンには打たない
            elif keys and not (isinstance(step.get("p"), dict) and step["p"].get("k") in ("rule", "form", "table")):
                keys = self.pressed(step, keys if isinstance(keys, list) else [keys])
                combinations = [keys] if keys[0] in MODIFIERS else [[key] for key in keys]
                for index, combination in enumerate(combinations):
                    add(number if index + 1 == len(combinations) else None, keys=combination)
        return operations, owners


def letters(step: dict) -> bool:
    """文字のキーだけを押す行か(「n を 2 回」のように，打つキーを見せる行)"""
    keys = step.get("key", [])
    return isinstance(keys, list) and bool(keys) and all(len(key) == 1 for key in keys)


def runs(guide: dict, defaults: dict) -> list[tuple[str, Scene]]:
    """場面ごとと，場面で使う値を決める設定の値ごとの，動かす組"""
    result: list[tuple[str, Scene]] = []
    for page in guide["pages"]:
        if page["id"] in SKIPPED or not any("type" in s or "lit" in s or "from" in scene or letters(s) for scene in page["scenes"] for s in scene["steps"]):
            continue
        # 一覧の動きを見せるページ(asList)は，候補の表示を一覧にして比べる
        show = {**page.get("show", {}), **({"candidatePresentation": "list"} if page.get("asList") else {})}
        for index, scene in enumerate(page["scenes"]):
            patch = {**show, **{name: (value[0] if isinstance(value, list) else value) for name, value in scene.get("when", {}).items()}}
            built = Scene(page, patch, defaults)
            if built.scene is not scene:
                # Linux では別の場面を見せるページ
                patch = {**patch, "@os": "win"}
                built = Scene(page, patch, defaults)
            if built.scene is not scene or not built.script()[0]:
                continue
            result.append((f"{page['id']}/{index}", built))
            used = set(PLACEHOLDER.findall(json.dumps(scene["steps"])))
            sources = {page["vars"][name]["of"]: page["vars"][name]["map"] for name in used if "of" in page.get("vars", {}).get(name, {})}
            for source, values in sources.items():
                for key in values:
                    if source.startswith("@") or key == text_of(built.values.get(source)):
                        continue
                    default = defaults.get(source)
                    value = key == "true" if isinstance(default, bool) else float(key) if isinstance(default, (int, float)) else key
                    varied = Scene(page, {**patch, source: value}, defaults)
                    if varied.scene is scene:
                        result.append((f"{page['id']}/{index}/{source}={key}", varied))
    return result


def keystrokes(text: str) -> list[dict]:
    """「kisya Space」を，打つ手順にする"""
    return [{"keys": [token]} if token[0].isupper() else {"text": token, "fresh": True} for token in text.split()]


def plain_text(marked: str) -> str:
    return "".join(re.sub(r"^[_*~?]", "", part) for part in marked.split("|"))


class Comparison:
    def __init__(self) -> None:
        self.differences: list[str] = []
        # 前の行の候補(先の枝の中身を選んでいるあいだは，本物の候補の欄が中身に替わる)
        self.candidates: dict | None = None
        # 入力中の文字が見本と同じか
        self.matches = True

    def report(self, name: str, number: int, what: str, sample: object, actual: object) -> None:
        self.differences.append(f"{name} の {number + 1} 行目: {what}\n    見本 {json.dumps(sample, ensure_ascii=False)}\n    本物 {json.dumps(actual, ensure_ascii=False)}")

    def run(self, name: str, scene: Scene, frames: list[dict]) -> None:
        _, owners = scene.script()
        by_step = {owner: frame for owner, frame in zip(owners, frames) if owner is not None}
        # 変換した所から始まる場面は，そこまでに打ったキーの結果から始める
        before = next((index for index, owner in enumerate(owners) if owner is not None), len(owners))
        last = frames[before - 1] if scene.scene.get("from") else None
        marked = ""
        for number, (raw, step) in enumerate(scene.steps):
            last = by_step.get(number, last)
            marked = "" if "c" in step else marked
            if "m" in step:
                marked = step["m"] or ""
            if last is None:
                continue
            shown = [segment for segment, _ in last["marked"]]
            # 読みのまま見せる行は，打鍵の途中の形なので比べない
            if marked and "_" not in marked and ("m" in step or number in by_step) and not (step.get("type") or step.get("lit")):
                self.matches = plain_text(marked) == "".join(shown)
                if not self.matches:
                    self.report(name, number, "入力中の文字", marked, "|".join(shown))
                elif "|" in marked and [plain_text(part) for part in marked.split("|")] != shown:
                    self.report(name, number, "文節の区切り", marked, "|".join(shown))
            if step.get("c") and step.get("key") and number in by_step and last["committed"] and last["committed"] not in step["c"]:
                self.report(name, number, "確定した文字", step["c"], last["committed"])
            if number in by_step and step.get("m") == "" and "c" not in step and last["committed"]:
                self.report(name, number, "確定した文字", None, last["committed"])
            if isinstance(step.get("p"), dict):
                self.panel(name, number, scene, raw, step["p"], last)

    def panel(self, name: str, number: int, scene: Scene, raw: dict, sample: dict, frame: dict) -> None:
        kind = sample.get("k")
        if kind == "note":
            actual = frame.get("note")
            if not actual or (sample["title"], sample["text"]) != (actual["title"], actual["text"]):
                self.report(name, number, "知らせ", sample, actual)
        elif kind == "predict":
            real = frame.get("prediction")
            shown = real and {"typed": real["typed"] or None, "text": real["completion"]}
            if shown is None:
                self.report(name, number, "予測", sample, None)
            else:
                for key in shown:
                    if shown[key] != sample.get(key):
                        self.apply(name, number, key, sample.get(key), shown[key], self.target(scene, raw))
        elif kind == "grid":
            real = frame.get("list")
            entries = scene.page["grid"]
            if not real or real.get("selected") != sample["s"]:
                self.report(name, number, "表の選択", sample, real and real.get("selected"))
            else:
                # いちばん大きい表の候補を書いておき，描くときに設定の数だけ使う
                size = min(len(real["entries"]), len(entries["a"]))
                if real["entries"][:size] != entries["a"][:size] or real["total"] != entries["total"]:
                    self.apply(name, number, "a", entries["a"], real["entries"], entries)
                    self.apply(name, number, "total", entries["total"], real["total"], entries)
                    self.follow_grid(scene.page)
        elif kind in ("tree", "list"):
            target = self.target(scene, raw)
            wanted = real_panel(sample, frame, self.candidates)
            if wanted is None:
                self.report(name, number, "候補のウィンドウ", sample, {key: frame[key] for key in frame if key != "committed"})
                return
            if sample.get("few") is True:
                # 表示項目を減らす設定で畳んでいる枝は，描くときに外す
                for key in ("v", "st", "mean"):
                    wanted.pop(key, None)
            self.candidates = wanted
            expected = dict(sample)
            if kind == "tree" and sample.get("lv") in ("cand", "variant"):
                # 見本の seg は変換した直後の文節で，選んでいる候補は描くときに入れる
                chosen = wanted.get("a" if sample["lv"] == "cand" else "v") or []
                expected["seg"] = [chosen[sample["s"]] if index == sample["f"] and sample["s"] < len(chosen) else text for index, text in enumerate(sample["seg"])]
            # 日付を含む候補は，書いてある分だけを比べる
            if isinstance(raw["p"], dict) and "{{" in json.dumps(raw["p"].get("a", "")) and wanted.get("a"):
                wanted["a"] = wanted["a"][: len(expected.get("a", []))]
            for key in wanted:
                if wanted[key] != expected.get(key):
                    self.apply(name, number, key, sample.get(key), wanted[key], target)

    def follow_grid(self, page: dict) -> None:
        """表で右へ 1 列(g1)，下へ 1 つ(g2)移ったときに選ぶ文字を，表の候補から決める"""

    def target(self, scene: Scene, raw: dict) -> dict | None:
        """書き込む先(行の p か，設定の値ごとの p)"""
        panel = raw["p"]
        if isinstance(panel, dict):
            return panel
        variable = scene.page["vars"][FULL.match(panel)[1]]
        return variable["value"] if "value" in variable else variable["map"][text_of(scene.values[variable["of"]])]

    def apply(self, name: str, number: int, key: str, sample: object, actual: object, target: dict | None) -> None:
        self.report(name, number, key, sample, actual)


class Writer(Comparison):
    """候補の中身を書き込む．選んでいる位置と段は，場面の筋なので書き込まずに知らせる"""

    def __init__(self) -> None:
        super().__init__()
        self.changed: list[str] = []

    def follow_grid(self, page: dict) -> None:
        for name, offset in (("g1", 0), ("g2", 1)):
            page["vars"][name]["map"] = {rows: page["grid"]["a"][int(rows) + offset] for rows in page["vars"][name]["map"]}

    def apply(self, name: str, number: int, key: str, sample: object, actual: object, target: dict | None) -> None:
        # 選んでいる位置は，選んでいる文字が見本と同じときだけ本物にそろえる
        if key in ("f", "seg") or (key in ("s", "lv", "pos") and not self.matches) or target is None or "{{" in json.dumps(target.get(key, "")):
            return super().apply(name, number, key, sample, actual, target)
        if actual is None:
            target.pop(key, None)
        else:
            target[key] = actual
        self.changed.append(f"{name} の {number + 1} 行目: {key}")
        return None


def inline(value: object) -> str:
    """pages.json の 1 行の書き方"""
    if isinstance(value, dict):
        return "{ " + ", ".join(f"{json.dumps(key, ensure_ascii=False)}: {inline(item)}" for key, item in value.items()) + " }" if value else "{}"
    if isinstance(value, list):
        return "[" + ", ".join(inline(item) for item in value) + "]"
    return json.dumps(value, ensure_ascii=False)


def scene_lines(page: dict) -> str:
    """ページの場面を，pages.json の書き方(1 つの手順を 1 行)にする"""
    blocks = []
    for scene in page["scenes"]:
        heads = [f'          "{key}": {inline(scene[key])},\n' for key in scene if key != "steps"]
        blocks.append("        {\n" + "".join(heads) + '          "steps": [\n'
                      + ",\n".join("            " + inline(step) for step in scene["steps"]) + "\n          ]\n        }")
    return '      "scenes": [\n' + ",\n".join(blocks) + "\n      ]"


def variable_lines(page: dict) -> str:
    """設定の値で変わるウィンドウ(1 つの値を 1 行)"""
    blocks = []
    for name, variable in page["vars"].items():
        if "map" in variable and any(isinstance(item, dict) for item in variable["map"].values()):
            rows = ",\n".join(f"            {json.dumps(key)}: {inline(item)}" for key, item in variable["map"].items())
            blocks.append(f'        "{name}": {{\n          "of": {inline(variable["of"])},\n          "map": {{\n{rows}\n          }}\n        }}')
        else:
            blocks.append(f'        "{name}": {inline(variable)}')
    return '      "vars": {\n' + ",\n".join(blocks) + "\n      }"


def formatted(guide: dict, text: str) -> str:
    """guide の場面と値を書き込んだ pages.json．変わっていないページの行は，元のまま残す"""
    before = {page["id"]: page for page in json.loads(text)["pages"]}
    for page in guide["pages"]:
        grid = lambda page: f'      "grid": {inline(page["grid"])}'
        for key, lines in (("scenes", scene_lines), ("vars", variable_lines), ("grid", grid)):
            if page.get(key) == before[page["id"]].get(key):
                continue
            head = text.index(f'      "id": "{page["id"]}"')
            start = text.index(f'      "{key}": ', head)
            opening = text.index("[" if key == "scenes" else "{", start)
            _, end = json.JSONDecoder().raw_decode(text, opening)
            text = text[:start] + lines(page) + text[end:]
    assert json.loads(text) == guide
    return text


def real_panel(sample: dict, frame: dict, previous: dict | None) -> dict | None:
    """本物のウィンドウを，見本の書き方にする．None の値は，見本に書かない項目"""
    tree, listing = frame.get("tree"), frame.get("list")
    if tree:
        detail = tree.get("detail")
        inside = detail is not None and detail.get("current") is not None
        candidates = tree["candidates"]
        level = "detail" if inside else "variant" if "selectedVariant" in tree else "trunk" if tree["trunk"] else "cand"
        selected = tree.get("selectedVariant") if level == "variant" else tree.get("selected", 0)
        real: dict = {"a": candidates, "v": tree["variants"] or None, "n": tree["total"], "pos": tree["position"] if tree["position"] > 1 else None, "st": detail["stations"] if detail else None}
        if sample["k"] == "tree":
            real.update(seg=tree["segments"], f=tree["focus"], u=tree["uncertain"][0] if tree["uncertain"] else None)
            real["s"] = None if level == "trunk" else selected
            real["lv"] = None if level == "trunk" else level
            if sample.get("lv") == "trunk":
                real["lv"] = "trunk" if level == "trunk" else level
        if inside:
            # t は出ている丸の中の位置，g と gn は意味のまとまりの位置と数，n は中身の全体の数
            real["d"] = {"t": detail["current"], "head": detail["label"], "items": detail["items"], "s": detail.get("selected", 0),
                         "g": detail["group"], "gn": detail["groups"], "n": detail["total"]}
            if "selected" in detail and previous:
                real.update({key: previous.get(key) for key in ("a", "v", "n", "pos", "s")})
        # use はら抜き言葉などの指摘
        real["use"] = tree.get("usage")
        real["edit"] = tree["editing"] or None
        if tree["editing"]:
            real["lv"] = real["s"] = None
        meaning, notes = tree.get("meaning"), tree
    elif listing:
        real = {"a": listing["entries"], "v": None, "n": listing["total"], "s": listing.get("selected", -1)}
        meaning, notes = listing.get("meaning"), listing
    else:
        return None
    real["mean"] = meaning and {
        "w": meaning["word"], "pos": meaning["part"],
        "d": [[sense, example] if example else [sense] for sense, example in meaning["senses"]], "h": meaning["others"],
    }
    if note := frame.get("note"):
        real["note"] = {"tone": TONES[note["tone"]], "title": note["title"], "text": note["text"], "key": note["key"], "act": note["action"]}
    else:
        real["note"] = None
    # cmd は，コマンドの候補が起動するものの種類
    real["cmd"] = {str(index): kind for index, kind in enumerate(notes.get("commands", [])) if kind} or None
    # ann は札(「入力のまま」)，det は候補のすぐあとの薄い説明(絵文字の名前)
    for key, name in (("ann", "notes"), ("det", "details")):
        real[key] = {str(index): note for index, note in enumerate(notes[name]) if note} or None
    return real


def main() -> int:
    command, script, *rest = sys.argv[1:]
    guide = json.loads(SOURCE.read_text(encoding="utf-8"))
    defaults = json.loads(DEFAULTS.read_text(encoding="utf-8"))["defaults"]
    scenes = runs(guide, defaults)
    if command == "script":
        plan = [scene.run(name) for name, scene in scenes]
        plan += [{"id": f"plain/{keys}", "settings": {}, "steps": [{"text": keys, "fresh": True}]} for keys, _ in PLAIN]
        plan += [{"id": f"panel/{keys}", "settings": {}, "steps": keystrokes(keys)} for _, _, _, keys in PANELS]
        Path(script).write_text(json.dumps({"now": NOW.timestamp(), "runs": plan}, ensure_ascii=False), encoding="utf-8")
        return 0
    results = {}
    for line in Path(rest[0]).read_text(encoding="utf-8").splitlines():
        if line.startswith("onboarding\t"):
            result = json.loads(line.split("\t", 1)[1])
            results[result["id"]] = result["frames"]
    # 場面を直したあとの古い結果は使わない
    ran = {run["id"]: run["steps"] for run in json.loads(Path(script).read_text(encoding="utf-8"))["runs"]}
    results = {name: frames for name, frames in results.items() if name not in dict(scenes) or ran.get(name) == dict(scenes)[name].script()[0]}
    comparison = Writer() if command == "write" else Comparison()
    for name, scene in scenes:
        if name in results:
            comparison.run(name, scene, results[name])
        else:
            comparison.differences.append(f"{name}: 結果がありません")
    for keys, shown in PLAIN:
        frames = results.get(f"plain/{keys}")
        actual = "".join(segment for segment, _ in frames[0]["marked"]) if frames else None
        if actual != shown:
            comparison.differences.append(f"{keys}\n    見本 {shown}\n    本物 {actual}")
    pages = {page["id"]: page for page in guide["pages"]}
    for name, index, number, keys in PANELS:
        scene = Scene(pages[name], {}, defaults)
        scene.scene = pages[name]["scenes"][index]
        raw = scene.scene["steps"][number]
        frames = results.get(f"panel/{keys}")
        if frames:
            comparison.panel(f"{name}/{index}", number, scene, raw, scene.resolve(raw["p"]), frames[-1])
        else:
            comparison.differences.append(f"panel/{keys}: 結果がありません")
    if isinstance(comparison, Writer):
        SOURCE.write_text(formatted(guide, SOURCE.read_text(encoding="utf-8")), encoding="utf-8")
        print(f"書き込んだ項目: {len(comparison.changed)}")
        for change in comparison.changed:
            print(f"  {change}")
    page_of = {difference: re.split(r"[/ :\n]", difference)[0] for difference in comparison.differences}
    failures = [difference for difference in comparison.differences if page_of[difference] not in PENDING]
    waiting = [difference for difference in comparison.differences if page_of[difference] in PENDING]
    for title, group in (("まだ比べないページの違い", waiting), ("違い", failures)):
        print(f"== {title}({len(group)})")
        for difference in group:
            print(difference)
    done = sorted(set(PENDING) - {page_of[difference] for difference in waiting})
    if done:
        print(f"== 本物と合ったので，PENDING から消せるページ: {' '.join(done)}")
    print(f"動かした場面 {len(scenes)}，違い {len(failures)}，まだ比べない違い {len(waiting)}(ページ {len(PENDING) - len(done)})")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
