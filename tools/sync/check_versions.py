"""古い版と今の版の同期を，本物の 2 つのプログラムで確かめる(tools/sync/check_old_version.sh から呼ぶ)．

使い方: python3 -I tools/sync/check_versions.py <古い版の sync-device> <今の版の sync-device> <リポジトリ>
同期のフォルダーの書き直しが 2 往復で収まらない場合と，値が失われたり古い値に戻ったりした場合を一覧に出し，あれば終了コード 1 で終わる．
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

OLD, NEW, ROOT = sys.argv[1], sys.argv[2], Path(sys.argv[3])
START = 1_800_000_000

# 値の決まった形が要る項目の見本．ここに無い項目は，真偽・数・名前の候補から自動で選ぶ
THEME = {"id": "t", "name": "夕焼け", "base": "automatic", "surface": "#2B1B17", "text": "#FFE8D6", "textMuted": "#C9A68F", "selection": "#FF7A3D",
         "selectionText": "#1A0E0A", "correction": "#FFD23F", "line": "#6B4A3E", "cornerRadius": 4, "branchStyle": "straight"}
ID = "D0000000-0000-0000-0000-00000000000"


def samples(defaults: dict) -> dict[str, list]:
    """項目ごとの，既定でない値"""
    keymap, macros = defaults["keymap"], defaults["macros"]
    return {
        "customThemes": [[THEME], [{**THEME, "textDetail": "#AABBCC", "fontName": "Meiryo"}]],
        "customRomaji": [[{"keys": "xn", "kana": "ん"}], [{"keys": "xq", "kana": "っ", "next": "q"}, {"keys": "xn", "kana": "ん"}]],
        "romajiTableRows": [[{"keys": "ka", "kana": "か"}, {"keys": "kk", "kana": "っ", "next": "k"}]],
        "chordLayoutRows": [[{"keys": ["j", "k"], "kind": "simultaneous", "output": "か"}]],
        "symbolRules": [[{"kind": "sequence", "input": "=>>", "output": "⇛", "isEnabled": True}],
                        [{"kind": "key", "input": "!", "output": "!", "isEnabled": True}, {"kind": "sequence", "input": "=>>", "output": "⇛", "isEnabled": True}]],
        "macros": [macros[1:], [{**macros[0], "isEnabled": not macros[0]["isEnabled"]}] + macros[1:],
                   macros + [{"id": ID + "3", "pattern": "<{text}>", "isEnabled": True, "shortcut": "Ctrl F9"}],
                   macros + [{"id": ID + "3", "pattern": "<{text}>", "isEnabled": True, "shortcut": "Ctrl F21"}]],
        "keymap": [keymap[1:], keymap + [{"state": "converting", "key": "Ctrl F9", "command": "commit"}],
                   keymap + [{"state": "anywhere", "key": "CapsLock", "command": "toggleMode"}],
                   keymap + [{"state": "anywhere", "key": "F21", "command": "toggleMode"}],
                   keymap + [{"state": "anywhere", "key": "Ctrl F9", "command": "thumbShiftStyle"}]],
        "profileRules": [defaults["profileRules"][1:], defaults["profileRules"] + [{"applicationPrefix": "com.example.App", "profile": "direct"}]],
        "hiddenPredictions": [["お世話になります"]],
        "englishTerms": [["nsenter"]],
        "importedDictionaries": [[{"id": ID + "1", "name": "電気", "field": "", "isEnabled": True, "condition": {"always": {}}, "wordCount": 3}]],
        "associationDictionaries": [defaults["associationDictionaries"] + [{"id": ID + "2", "name": "連想", "isEnabled": True, "groupCount": 3, "isBundled": False}]],
    }


# 単独では残らない項目に，一緒に決める項目
TOGETHER = {"customThemeID": {"customThemeID": "t", "customThemes": [THEME]}}


def run(program: str, device: Path, folder: Path, now: int, *operations: dict) -> list:
    result = subprocess.run([program, str(device), str(folder), str(now), json.dumps(operations)], capture_output=True, text=True, check=False)
    if result.returncode != 0:
        raise RuntimeError(f"{Path(program).parts[-4]} が失敗: {result.stderr[-600:]}")
    return [json.loads(line) for line in result.stdout.splitlines()]


class World:
    """1 つの同期のフォルダーと，それを使う端末．操作のたびに時刻を 1 分進める(どの版も 1 分ごとに同期する)"""

    def __init__(self, directory: str) -> None:
        self.root, self.now, self.programs = Path(directory), START, {}
        self.folder = self.root / "folder"
        self.folder.mkdir()

    def add(self, name: str, program: str) -> None:
        """端末を足す．すでにあれば，設定を残したまま版を替える(アップデート)"""
        (self.root / name).mkdir(exist_ok=True)
        self.programs[name] = program
        self.do(name, {"op": "scopes"})

    def do(self, name: str, *operations: dict) -> list:
        self.now += 60
        return run(self.programs[name], self.root / name, self.folder, self.now, *operations)

    def sync(self, *names: str) -> None:
        for name in names:
            self.do(name, {"op": "sync"})

    def set(self, name: str, values: dict) -> None:
        self.do(name, {"op": "set", "values": values}, {"op": "sync"})

    def dump(self, name: str) -> dict:
        return self.do(name, {"op": "dump"})[0]

    def files(self) -> dict[str, bytes]:
        return {path.name: path.read_bytes() for path in self.folder.iterdir() if path.is_file()}

    def settle(self) -> int:
        """全部の端末を順に同期し，どの端末もファイルを書き直さなくなるまでの往復の数を返す(5 往復で止める)．
        1 台ごとに比べる．1 周の終わりだけを比べると，互いに書き直し合っていても同じ中身に見える"""
        for rounds in range(5):
            rewritten = False
            for name in self.programs:
                before = self.files()
                self.sync(name)
                rewritten = rewritten or self.files() != before
            if not rewritten:
                return rounds
        return 5


class Report:
    def __init__(self) -> None:
        self.problems: list[str] = []

    def check(self, condition: bool, message: str) -> None:
        if not condition:
            self.problems.append(message)

    def settled(self, world: World, message: str) -> None:
        rounds = world.settle()
        self.check(rounds <= 2, f"書き直しが収まらない: {message}")


# 一緒に動く項目．待ち時間は「変換 ≦ 補正 ≦ 見直し」の順に保つので，片方を伸ばすともう片方も伸びる(Settings.clampToValidRanges)
COUPLED = {"liveConversionDelay": {"correctionDelay", "rereadingDelay"}, "correctionDelay": {"liveConversionDelay", "rereadingDelay"},
           "rereadingDelay": {"liveConversionDelay", "correctionDelay"}}


def short(value: object) -> str:
    text = json.dumps(value, ensure_ascii=False, sort_keys=True)
    return text if len(text) <= 160 else text[:40] + " ... " + text[-115:]


def canonical(value: object) -> str:
    return json.dumps(value, sort_keys=True)


def differences(before: dict, after: dict, ignoring: set[str]) -> list[str]:
    return [f"{name}: {short(before.get(name))} → {short(after.get(name))}" for name in sorted(before.keys() | after.keys())
            if name not in ignoring and before.get(name) != after.get(name)]


def choose_values(defaults: dict) -> dict[str, list]:
    """項目ごとに確かめる値．選択肢のある項目は，読める値を全部使う"""
    sources = [*(ROOT / "core/Sources/HajimeDomain/Settings").glob("*.swift"), *(ROOT / "core/Sources/HajimeDomain/Romaji").glob("*.swift"),
               *(ROOT / "core/Sources/HajimeDomain/Script").glob("AlphanumericSpacing.swift"), *(ROOT / "core/Sources/HajimeDomain/Correction").glob("*.swift"),
               *(ROOT / "core/Sources/HajimeDomain/Learning").glob("*.swift"), *(ROOT / "core/Sources/HajimeDomain/Input").glob("*.swift"),
               *(ROOT / "core/Sources/HajimeDomain/Notes").glob("*.swift"), *(ROOT / "core/Sources/HajimeDomain/Script").glob("CharacterWidth*.swift"),
               ROOT / "core/Sources/HajimeDomain/Script/Okurigana.swift", ROOT / "core/Sources/HajimeDomain/Lattice/SegmentLattice.swift"]
    names: set[str] = set()
    for source in sources:
        for line in re.findall(r"^\s*case ([a-zA-Z0-9, =\".]+)$", source.read_text(encoding="utf-8"), re.MULTILINE):
            names.update(re.findall(r"[A-Za-z][A-Za-z0-9]*", line))
    known = samples(defaults)

    def values(name: str) -> list:
        value = defaults.get(name)
        if name in known:
            return known[name]
        if name in TOGETHER:
            return [TOGETHER[name][name]]
        if isinstance(value, dict):
            changed = []
            for key, inner in value.items():
                if isinstance(inner, bool):
                    changed.append({**value, key: not inner})
            if name == "correction":
                changed.append({**value, "exceptions": ["pthon"]})
            return changed
        if isinstance(value, bool):
            return [not value]
        if isinstance(value, (int, float)):
            candidates = [value + 1, value - 1, round(value + 0.1, 3), round(value - 0.1, 3), value + 10]
        elif isinstance(value, str):
            candidates = sorted(names - {value})
        else:
            candidates = sorted(names)
        with tempfile.TemporaryDirectory() as directory:
            world = World(directory)
            (world.root / "x").mkdir()
            world.programs["x"] = NEW
            accepted = world.do("x", {"op": "accepts", "field": name, "values": candidates})[0]
        return accepted[:2] if isinstance(value, (int, float)) else accepted

    fields = [name for name in defaults if name != "schemaVersion"] + ["customThemeID"]
    with ThreadPoolExecutor() as pool:
        return dict(zip(fields, pool.map(values, fields)))


def alternative(chosen: dict[str, list], name: str) -> object:
    return chosen[name][0]


def scenario_field(name: str, value: object, chosen: dict[str, list], groups: dict[str, list[str]], old_fields: set[str]) -> list[str]:
    """今の版 2 台と 0.4.4 の 1 台で，今の版の 1 台が項目を 1 つ変え，続けて 0.4.4 が同じまとまりの別の項目を変える"""
    report = Report()
    label = f"{name} = {short(value)}"
    group = next(group for group, names in groups.items() if name in names)
    # 0.4.4 が変える項目(同じまとまりの，形の単純なもの)
    other = next((field for field in groups[group] if field != name and field in old_fields and field not in TOGETHER and isinstance(alternative(chosen, field), (bool, int, float, str))), None)
    values = TOGETHER.get(name, {name: value})
    with tempfile.TemporaryDirectory() as directory:
        world = World(directory)
        world.add("new", NEW)
        world.add("old", OLD)
        world.settle()
        old_before = world.dump("old")
        world.set("new", values)
        # 0.4.4 が先に読んで書き戻したあとで，もう 1 台の今の版が加わる
        world.sync("old", "old")
        world.add("late", NEW)
        report.settled(world, label)
        for device in ("new", "late"):
            report.check(world.dump(device).get(name) == value, f"{label}: {device} の値が {short(world.dump(device).get(name))} になった")
        for line in differences(old_before, world.dump("old"), set(values) | COUPLED.get(name, set())):
            report.check(False, f"{label}: 0.4.4 の触っていない項目が変わった {line}")
        if other:
            changed = alternative(chosen, other)
            before = world.dump("new")
            world.set("old", {other: changed})
            report.settled(world, f"{label} のあと，0.4.4 が {other} を変えた")
            for device in ("new", "late"):
                after = world.dump(device)
                report.check(after.get(other) == changed, f"{label}: 0.4.4 が変えた {other} が {device} に届かない")
                for line in differences(before, after, {other} | COUPLED.get(other, set())):
                    report.check(False, f"{label}: 0.4.4 が {other} を変えたら，{device} の {line}")
    return report.problems


def scenario_first_contact(group: str, names: list[str], chosen: dict[str, list], old_fields: set[str]) -> list[str]:
    """一度も同期していない 0.4.4 が項目を 1 つ変えてからフォルダーに加わる．ほかの項目(既定値の変わったものを含む)は今の版の値のまま"""
    report = Report()
    for name in names:
        if name not in old_fields or name in TOGETHER:
            continue
        with tempfile.TemporaryDirectory() as directory:
            world = World(directory)
            world.add("new", NEW)
            world.sync("new")
            before = world.dump("new")
            world.add("old", OLD)
            own = world.dump("old").get(name)
            # 今の版の既定と同じ値でも，0.4.4 の既定から変えたものなら利用者の変更
            value = next(item for item in [before[name], *chosen[name]] if item != own and not isinstance(item, list)) if not isinstance(own, list) else alternative(chosen, name)
            if isinstance(own, list) and name in ("keymap", "macros", "profileRules"):
                value = own[1:]
            world.set("old", {name: value})
            report.settled(world, f"0.4.4 が {name} を変えて加わった")
            after = world.dump("new")
            for line in differences(before, after, {name} | COUPLED.get(name, set())):
                report.check(False, f"0.4.4 が {name} を変えて加わったら，今の版の {line}")
            if name == "profileRules":
                # 今の版の既定で増えた決まりは残り，0.4.4 が消した決まりだけが消える
                expected = [rule for rule in before[name] if rule != own[0]]
                report.check(after[name] == expected, f"0.4.4 が除外設定を 1 行消したら {short(after[name])} になった")
            elif name == "keymap":
                removed = own[0]
                report.check(removed not in after[name], f"0.4.4 が消したキーの行が残った: {short(removed)}")
                lost = [row for row in before[name] if row != removed and row not in after[name]]
                report.check(not lost, f"0.4.4 がキーを 1 行消したら，今の版の行も消えた: {short(lost)}")
            else:
                report.check(after[name] == value, f"0.4.4 が変えた {name} が届かない: {short(after[name])}")
    return report.problems


def scenario_old_edits(name: str, chosen: dict[str, list]) -> list[str]:
    """0.4.4 が，今の版にしか無い中身を持つ一覧を変える"""
    report = Report()
    with tempfile.TemporaryDirectory() as directory:
        world = World(directory)
        world.add("new", NEW)
        world.add("old", OLD)
        world.settle()
        world.set("new", {name: chosen[name][-1]})
        world.settle()
        seen = world.dump("old")[name]
        if name == "customThemes":
            edited = [{**seen[0], "surface": "#101010"}]
            expected = [{**chosen[name][-1][0], "surface": "#101010"}]
        else:
            edited = [item for item in seen if item != seen[0]]
            expected = [item for item in chosen[name][-1] if item != seen[0]]
        world.set("old", {name: edited})
        report.settled(world, f"0.4.4 が {name} の一部を変えた")
        after = world.dump("new")[name]
        report.check(sorted(map(canonical, after)) == sorted(map(canonical, expected)), f"0.4.4 が {name} の一部を変えたら {short(after)} になった(正しくは {short(expected)})")
    return report.problems


def scenario_upgrade(chosen: dict[str, list], groups: dict[str, list[str]], old_fields: set[str]) -> list[str]:
    """0.4.4 で設定を変えて同期する前に今の版に上げても，ほかの今の版が決めた新しい項目を既定値に戻さない"""
    report = Report()
    for group, names in groups.items():
        added = [name for name in names if name not in old_fields]
        shared = [name for name in names if name in old_fields and name not in TOGETHER and isinstance(alternative(chosen, name), (bool, int, float, str))]
        if not added or not shared:
            continue
        with tempfile.TemporaryDirectory() as directory:
            world = World(directory)
            world.add("new", NEW)
            world.add("old", OLD)
            world.settle()
            values = {name: alternative(chosen, name) for name in added}
            world.set("new", values)
            world.settle()
            world.do("old", {"op": "set", "values": {shared[0]: alternative(chosen, shared[0])}})
            world.add("old", NEW)
            report.settled(world, f"{group} を変えた 0.4.4 を今の版に上げた")
            for device in ("new", "old"):
                after = world.dump(device)
                for name, value in {**values, shared[0]: alternative(chosen, shared[0])}.items():
                    report.check(after[name] == value, f"0.4.4 から上げたあと，{device} の {name} が {short(after[name])} になった")
    return report.problems


def scenario_existing_folder(chosen: dict[str, list]) -> list[str]:
    """0.4.4 が使っているフォルダーに，今の版が初めて加わる．続けて 0.4.4 をすべて今の版に上げる"""
    report = Report()
    with tempfile.TemporaryDirectory() as directory:
        world = World(directory)
        world.add("old", OLD)
        world.set("old", {"liveConversion": False, "calculation": alternative(chosen, "calculation"), "theme": "neon"})
        world.add("new", NEW)
        report.settled(world, "0.4.4 のフォルダーに今の版が加わった")
        after = world.dump("new")
        report.check(after["liveConversion"] is False and after["theme"] == "neon", "0.4.4 のフォルダーの設定が今の版に届かない")
        world.add("old", NEW)
        report.settled(world, "0.4.4 をすべて今の版に上げた")
        world.set("old", {"inputStyle": "thumbShift"})
        report.settled(world, "上げたあとの変更")
        report.check(world.dump("new")["inputStyle"] == "thumbShift", "上げたあとの変更が届かない")
    return report.problems


def scenario_defaults(name: str, old_value: object, value: object) -> list[str]:
    """既定値の違う項目を，それぞれの側で変えたり戻したりする．戻した値がどちらかの既定と同じでも，変えたことが届く"""
    report = Report()
    with tempfile.TemporaryDirectory() as directory:
        world = World(directory)
        world.add("new", NEW)
        world.add("old", OLD)
        world.settle()
        report.check(world.dump("new")[name] == value and world.dump("old")[name] == old_value, f"既定値の違う {name} が，同期しただけで変わった")
        for device, step in (("old", value), ("old", old_value), ("new", value), ("new", old_value), ("old", value), ("new", old_value)):
            world.set(device, {name: step})
            report.settled(world, f"{device} が {name} を {short(step)} にした")
            for other in ("new", "old"):
                report.check(world.dump(other)[name] == step, f"{device} が {name} を {short(step)} にしたことが {other} に届かない")
    return report.problems


def scenario_both(chosen: dict[str, list], met: bool) -> list[str]:
    """同じまとまりの別の項目を，同期する前に両方で変える．どちらの変更も両方に届く．met は，前に一度やり取りしているか"""
    report = Report()
    with tempfile.TemporaryDirectory() as directory:
        for index, names in enumerate((("new", "old"), ("old", "new"))):
            (Path(directory) / str(index)).mkdir()
            world = World(str(Path(directory) / str(index)))
            world.add("new", NEW)
            world.add("old", OLD)
            if met:
                world.settle()
            values = {"new": {"calculation": alternative(chosen, "calculation"), "hiddenPredictions": ["あ"]},
                      "old": {"misreadings": alternative(chosen, "misreadings"), "hiddenPredictions": ["い"]}}
            for name in names:
                world.do(name, {"op": "set", "values": values[name]})
            label = f"両方で別の項目を変えた(先は {names[0]}，やり取り{'あり' if met else 'なし'})"
            world.sync("old")
            report.settled(world, label)
            for name in names:
                after = world.dump(name)
                report.check(after["calculation"] == values["new"]["calculation"] and after["misreadings"] == values["old"]["misreadings"]
                             and sorted(after["hiddenPredictions"]) == ["あ", "い"], f"{label}: {name} の変更がそろわない {short(after['hiddenPredictions'])}")
    return report.problems


def frozen_defaults() -> dict:
    """今の版が持っている 0.4.4 の既定値(LegacyDefaults.swift)"""
    source = (ROOT / "core/Sources/HajimeDomain/Sync/LegacyDefaults.swift").read_text(encoding="utf-8")
    return json.loads(re.search(r'#"""\n(.*?)\n\s*"""#', source, re.DOTALL)[1])


def words(settings: dict) -> set[tuple[str, str, str]]:
    return {(entry["reading"], entry["word"], entry.get("comment", "")) for entry in settings["userDictionary"]}


def scenario_dictionary() -> list[str]:
    """両方で語を足し，並びが違っても書き直しが収まる．消した語は戻らない"""
    report = Report()
    a, b, c = ({"reading": reading, "word": word, "wordClass": "noun"} for reading, word in (("あ", "亜"), ("い", "井"), ("う", "宇")))
    with tempfile.TemporaryDirectory() as directory:
        world = World(directory)
        world.add("new", NEW)
        world.add("old", OLD)
        world.do("new", {"op": "set", "values": {"userDictionary": [a, b]}})
        world.do("old", {"op": "set", "values": {"userDictionary": [c]}})
        world.sync("new", "old")
        report.settled(world, "両方で語を足した")
        for device in ("new", "old"):
            report.check(len(words(world.dump(device))) == 3, f"語がそろわない: {device}")
        entries = world.dump("new")["userDictionary"]
        world.set("new", {"userDictionary": [entry for entry in entries if entry["word"] != "亜"]})
        entries = world.dump("old")["userDictionary"]
        world.set("old", {"userDictionary": [{**entry, "comment": "メモ"} if entry["word"] == "宇" else entry for entry in entries]})
        report.settled(world, "片方で語を消し，もう片方で語を書き換えた")
        for device in ("new", "old"):
            report.check(words(world.dump(device)) == {("い", "井", ""), ("う", "宇", "メモ")}, f"語の削除と書き換えが届かない: {device} {words(world.dump(device))}")
    return report.problems


def main() -> int:
    with tempfile.TemporaryDirectory() as directory:
        world = World(directory)
        for name, program in (("old", OLD), ("new", NEW)):
            (world.root / name).mkdir()
            world.programs[name] = program
        defaults, old_defaults = world.dump("new"), world.dump("old")
        groups, old_groups = world.do("new", {"op": "groups"})[0], world.do("old", {"op": "groups"})[0]
    old_fields = {name for names in old_groups.values() for name in names}
    groups = {group: names for group, names in groups.items() if group != "dictionary"}
    fields = [name for names in groups.values() for name in names]
    print(f"項目 {len(fields)}(うち 0.4.4 が知らない項目 {len([name for name in fields if name not in old_fields])})")
    frozen = differences(old_defaults, frozen_defaults(), {"schemaVersion"})
    for line in differences(old_defaults, defaults, set(fields) - old_fields | {"schemaVersion"}):
        print(f"既定値の違い  {line}")
    chosen = choose_values(defaults)
    missing = [name for name in fields if not chosen.get(name)]
    problems = [f"確かめる値が無い項目: {missing}(check_versions.py の samples に足す)"] if missing else []
    problems += [f"LegacyDefaults が 0.4.4 の既定値と違う {line}" for line in frozen]
    fields = [name for name in fields if chosen.get(name)]
    groups = {group: [name for name in names if chosen.get(name)] for group, names in groups.items()}

    tasks = [(scenario_field, name, value, chosen, groups, old_fields) for name in fields for value in chosen[name]]
    print(f"値 {len(tasks)}")
    tasks += [(scenario_first_contact, group, names, chosen, old_fields) for group, names in groups.items()]
    tasks += [(scenario_old_edits, name, chosen) for name in ("customThemes", "customRomaji", "symbolRules")]
    tasks += [(scenario_defaults, name, old_defaults[name], defaults[name]) for name in fields
              if name in old_defaults and old_defaults[name] != defaults[name] and not isinstance(defaults[name], list)]
    tasks += [(scenario_both, chosen, met) for met in (True, False)]
    tasks += [(scenario_upgrade, chosen, groups, old_fields), (scenario_existing_folder, chosen), (scenario_dictionary,)]
    with ThreadPoolExecutor() as pool:
        for found in pool.map(lambda task: task[0](*task[1:]), tasks):
            problems += found
    unsettled = [line for line in problems if line.startswith("書き直しが収まらない")]
    for line in problems:
        print(f"NG  {line}")
    print(f"場面 {len(tasks)}  問題 {len(problems)}(書き直しが収まらない {len(unsettled)}，値の問題 {len(problems) - len(unsettled)})")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
