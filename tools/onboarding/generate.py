"""design/onboarding/pages.json(初期設定ウィザードの章・ページ・場面・文)を検査し，Swift のソースに入れる．

使い方: python3 -I tools/onboarding/generate.py [--check]
生成先(手で編集しない): core/Sources/HajimeDomain/Onboarding/Generated/OnboardingGuideSource.swift
Rust は同じ pages.json をビルドのときに埋め込む(settings::onboarding の include_str!)ので，生成するものは無い．
どちらも実行時にファイルを読まない．

検査
- 章・ページ・設定・関連するページの名前が正しく，設定の項目(protocol/settings-catalog.json の fields)が，
  どれかのページか skipped(紹介しない項目と理由)のどちらかに 1 回だけある
- 場面の when・vars・meter・{{名前}} が，ある設定と変数を指す
- 文が書き方の決まりに合う: 説明は 2 文まで，1 文 45 字まで，主語がある，口語が無い，独自の略した言い方が無い

ページの書き方
  set・more    すぐ見せる設定と「詳細設定」に入れる設定(名前は Settings と同じ．@ で始まるものは複数の値をまとめた項目)
  show         既定がオフの機能で，設定に触れるまで仮に見せる値
  link・where   編集する設定の画面のページ(places の名前．設定の画面の --page に渡す識別子と同じ)．文の中では {{place.名前}} と書くと，ページの名前になる
  os           補足の文(all・mac・win・linux．linux が無ければ win)
  only         機能が働く OS(mac・win・linux)．ほかの OS ではページを出さない
  keepList・asList  一覧で書いた候補をツリー表示に置きかえない．asList は，候補の表示が一覧のときの動きを見せるページ(補足にそう書く)
  vars         設定の値で変わる文字やウィンドウ({"of": 設定, "map": {値: 中身}} か {"value": 中身} か {"template": 書式}．template は，今の値にした単語になる)．{{名前}} で場面に入れる
  settings の extra  キーボードによって出す選択肢(Windows と Linux．settings::app::input_source が決める)
  scenes       場面．when の設定に合う最初のものを使う．変換した所から始まる場面は，そこまでに打ったキーを from に書く
               (「syasinwotoru Space Right」．画面には出さず，本物のエンジンと比べるテストだけが使う)
  場面の with  利用者が登録した単語やマクロ．画面には出さず，本物のエンジンと比べるときだけ設定に足す
場面の steps(書いた項目だけが変わり，書いていない項目は前のまま)
  type・lit・dt  ローマ字・打ったとおりの未確定の文字・英数入力の文字．pre・post は前後に付ける文字，slow は間隔の倍率
  key          押すキー(Ctrl・Opt・toJa など共通の名前)
  m            入力中の文字．| で文節を分け，頭の * は選択中，~ は修正，? は誤変換の可能性，_ は読み
  c・sel・cur・after  確定した文字，選んだ範囲，入力位置(末尾からの字数)，後ろに続く文字
  p            ウィンドウ(k が種類，a が候補，s が選択の位置，v が文字種，n が候補の全体の数，pos がページの先頭の候補の番号(1 から)，st が候補の先に出る丸の名前，
               mean が語の意味，ann が候補の札，det が候補の薄い説明，use が表現の指摘，
               edit が打ち直している文節か，note が足元の知らせ，d が開いた丸の中身)．候補の中身は make onboarding-scenes が本物のとおりに書き込む
  mode・app・cap  入力モード，アプリの名前，場面の見出し
  ms・wait・meter  見せる時間，待つ時間，その設定の秒数だけ待つ
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "design" / "onboarding" / "pages.json"
CATALOG = ROOT / "protocol" / "settings-catalog.json"
OUTPUT = ROOT / "core" / "Sources" / "HajimeDomain" / "Onboarding" / "Generated" / "OnboardingGuideSource.swift"

SENTENCES = 2
SENTENCE_LENGTH = 45
# 補足の文は小さい字で下に置くので，少し長くてもよい
NOTE_LENGTH = 50
CAPTION_LENGTH = 28
# 熟語で書けるのに口語になっている動詞と，くだけた言い方
SPOKEN = re.compile(
    r"打[つちっ]|選[びぶべん]|直[すしさせ]|使[うっいわえ]|出[るすし]|見[るせ]|開[くけい]|始め|やめ|(?<!取り)消[すし]|変え|変わ[るり]"
    r"|ごと|だけ|みたい|けど|ちゃん|ください|ましょう|！|!"
)
SUBJECT = re.compile(r"は|が|には|では")
PLACEHOLDER = re.compile(r"\{\{([\w@.]+)\}\}")
# 場面が使う，設定ではない値(OS の名前と今日の日付)
BUILT_IN = {"@os", "@dateSlash", "@dateHyphen", "@dateKanji"}
STEP_KEYS = {
    "type", "lit", "dt", "pre", "post", "slow", "key", "m", "c", "sel", "cur", "after", "p", "mode", "app", "cap", "hit",
    "ms", "wait", "meter",
}
PANELS = {
    "tree", "list", "grid", "rule", "settings", "note", "predict", "reading", "palette", "hand", "kb", "swkeys", "thumb", "form", "table", "file",
    "chips", "toast", "game", "calcapp", "ai", "privacy", "sync",
}


def with_places(text: str, places: dict) -> str:
    """{{place.名前}} を設定の画面のページの名前にする．Rust は読み込むときに同じ置きかえをする(Guide::load)"""
    for name, title in places.items():
        text = text.replace(f"{{{{place.{name}}}}}", title)
    if "{{place." in text:
        raise ValueError(f"places に無いページ: {text[text.index('{{place.') :][:40]}")
    return text


def plain(text: str) -> str:
    """キーの書き方({Ctrl+E})を，文の長さを数えるための形にする"""
    text = PLACEHOLDER.sub("0", text)
    for name, arrow in (("Up", "↑"), ("Down", "↓"), ("Left", "←"), ("Right", "→")):
        text = re.sub(rf"\+{name}\}}", f"+{arrow}}}", text)
    return re.sub(r"\{([A-Za-z]+(?:\+[^\s{}]+)*)\}", r"\1", text)


def strings(value: object) -> list[str]:
    if isinstance(value, str):
        return [value]
    if isinstance(value, dict):
        return [text for item in value.values() for text in strings(item)]
    if isinstance(value, list):
        return [text for item in value for text in strings(item)]
    return []


def panels(value: object) -> list[dict]:
    if isinstance(value, dict):
        return ([value] if "k" in value else []) + [panel for item in value.values() for panel in panels(item)]
    if isinstance(value, list):
        return [panel for item in value for panel in panels(item)]
    return []


def check_structure(guide: dict, fields: list[str]) -> list[str]:
    errors: list[str] = []
    settings = guide["settings"]
    chapters = [chapter["id"] for chapter in guide["chapters"]]
    ids = [page["id"] for page in guide["pages"]]
    errors += [f"ページの名前が重なっています: {name}" for name in {name for name in ids if ids.count(name) > 1}]
    # ページは章の順にまとめて並べる
    order = [chapters.index(page["chapter"]) if page["chapter"] in chapters else -1 for page in guide["pages"]]
    if -1 in order or order != sorted(order) or set(order) != set(range(len(chapters))):
        errors.append("ページの章が chapters に無いか，章の順に並んでいません")
    places: dict[str, str] = {}
    for page in guide["pages"]:
        name = page["id"]
        for setting in page.get("set", []) + page.get("more", []):
            if setting not in settings:
                errors.append(f"{name}: settings に無い設定 {setting}")
            if setting in places:
                errors.append(f"{name}: {setting} が {places[setting]} にもあります")
            places[setting] = name
        errors += [f"{name}: 関連するページ {other} がありません" for other in page.get("see", []) if other not in ids]
        errors += [f"{name}: show の設定 {key} がありません" for key in page.get("show", {}) if key not in settings and key not in BUILT_IN]
        variables = page.get("vars", {})
        for key, variable in variables.items():
            if not {"value", "template"} & set(variable) and variable.get("of") not in settings and variable.get("of") not in BUILT_IN:
                errors.append(f"{name}: vars.{key} の of が設定ではありません")
            source = settings.get(variable.get("of"), {})
            wanted = {option["value"] for option in source.get("options", [])} or ({"true", "false"} if source.get("kind") == "toggle" else set())
            if "map" in variable and not wanted <= set(variable["map"]):
                errors.append(f"{name}: vars.{key} に足りない値 {sorted(wanted - set(variable['map']))}")
        # 章の一覧(contents)には見本が無い
        if page.get("kind") != "contents" and not any("when" not in scene for scene in page["scenes"][-1:]):
            errors.append(f"{name}: 最後の場面には when を書きません")
        for scene in page["scenes"]:
            errors += [f"{name}: when の設定 {key} がありません" for key in scene.get("when", {}) if key not in settings and key not in BUILT_IN]
            for step in scene["steps"]:
                errors += [f"{name}: 場面に知らない項目 {key}" for key in step if key not in STEP_KEYS]
                if step.get("meter") not in (None, *settings):
                    errors.append(f"{name}: meter の設定 {step['meter']} がありません")
        for text in strings(page["scenes"]):
            for key in PLACEHOLDER.findall(text):
                if key not in variables and key not in settings and key not in BUILT_IN:
                    errors.append(f"{name}: 場面の {{{{{key}}}}} がありません")
        errors += [f"{name}: 知らないウィンドウ {panel['k']}" for panel in panels([page["scenes"], variables]) if panel["k"] not in PANELS]
    errors += [f"どのページにも無い設定 {name}" for name in settings if name not in places]
    for name, setting in settings.items():
        if (setting["kind"] in ("list", "note")) != ("where" in setting) or setting.get("where", "about") not in guide["places"]:
            errors.append(f"{name}: where が places のページではありません")
    errors += [f"{page['id']}: link が places のページではありません" for page in guide["pages"] if page.get("link", "about") not in guide["places"]]
    errors += [f"overview のページ {item['page']} がありません" for item in guide["overview"] if item["page"] not in ids]
    # Settings の項目が，ページか skipped のどちらかにある
    introduced = {field for name, setting in settings.items() for field in setting.get("fields", [name.split(".")[0]])}
    skipped = {field for item in guide["skipped"] for field in item["fields"]}
    errors += [f"紹介も skipped への記入も無い設定の項目 {name}" for name in fields if name not in introduced | skipped]
    errors += [f"Settings に無い項目 {name}" for name in sorted((introduced | skipped) - set(fields))]
    errors += [f"紹介しているのに skipped にもある項目 {name}" for name in sorted(introduced & skipped)]
    return errors


def check_wording(guide: dict) -> list[str]:
    errors: list[str] = []
    for page in guide["pages"]:
        body = [plain(page["body"])]
        notes = [plain(text) for text in page.get("os", {}).values()]
        for text in [page["title"], *body, *notes]:
            if match := SPOKEN.search(text):
                errors.append(f"{page['id']}: 口語「{match.group(0)}」 {text}")
        for text in body + notes:
            sentences = [sentence for sentence in text.split("。") if sentence]
            if not text.endswith("。"):
                errors.append(f"{page['id']}: 文が「。」で終わっていません {text}")
            if len(sentences) > SENTENCES:
                errors.append(f"{page['id']}: {len(sentences)} 文あります(上限 {SENTENCES}) {text}")
            for sentence in sentences:
                limit = NOTE_LENGTH if text in notes else SENTENCE_LENGTH
                if len(sentence) > limit:
                    errors.append(f"{page['id']}: {len(sentence)} 字の文(上限 {limit}) {sentence}")
                if not SUBJECT.search(sentence):
                    errors.append(f"{page['id']}: 主語がありません {sentence}")
        for scene in page["scenes"]:
            for step in scene["steps"]:
                caption = plain(step.get("cap", ""))
                if len(caption) > CAPTION_LENGTH:
                    errors.append(f"{page['id']}: 場面の見出しが {len(caption)} 字 {caption}")
    for text in strings(guide["pages"]) + strings(guide["ui"]) + strings(guide["settings"]):
        if re.search(r"[，．]", text) and text not in ("，", "．", "，．", "、．", "，。"):
            errors.append(f"画面の文の句読点は「、。」にします: {text}")
    return errors


def render(guide: dict) -> str:
    text = json.dumps({key: value for key, value in guide.items() if key not in ("$description", "skipped")}, ensure_ascii=False, separators=(",", ":"))
    # 色の値(#ff8800)の前の引用符で終わらないよう，# を 3 つ付ける
    if '"###' in text:
        raise ValueError('文の始まりに ### は書けません')
    return (
        "// このファイルは tools/onboarding/generate.py が design/onboarding/pages.json から作る．手で編集しない．\n\n"
        "enum OnboardingGuideSource {\n"
        "    // swiftlint:disable:next line_length\n"
        f'    static let json = ###"{text}"###\n'
        "}\n"
    )


def main(argv: list[str]) -> int:
    source = SOURCE.read_text(encoding="utf-8")
    guide = json.loads(with_places(source, json.loads(source)["places"]))
    fields = json.loads(CATALOG.read_text(encoding="utf-8"))["fields"]
    errors = check_structure(guide, fields) + check_wording(guide)
    for error in errors:
        print(f"{SOURCE.relative_to(ROOT)}: {error}")
    if errors:
        return 1
    text = render(guide)
    current = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else None
    if "--check" in argv:
        if current != text:
            print(f"{OUTPUT.relative_to(ROOT)}: design/onboarding/pages.json と合っていません．make onboarding で作り直してください")
            return 1
        print(f"ok: 初期設定ウィザード {len(guide['pages'])} ページ，設定 {len(guide['settings'])} 項目")
        return 0
    if current != text:
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_text(text, encoding="utf-8")
        print(f"wrote {OUTPUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
