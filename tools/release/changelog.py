"""CHANGELOG.md を読み書きする．

節は「## 未リリース」と「## vX.Y.Z (YYYY-MM-DD)」．リリース候補は「## vX.Y.Z-rcN (YYYY-MM-DD)」(N は 1 から)．
新しいバージョンほど上に書く．正式版 vX.Y.Z は同じ X.Y.Z のリリース候補より新しい(v0.5.0-rc1 < v0.5.0-rc2 < v0.5.0)．
バージョンの引数も同じ形(0.5.0 か 0.5.0-rc1)．

使い方:
  python3 -I tools/release/changelog.py check                       形を確かめる(make check)
  python3 -I tools/release/changelog.py section <バージョン>          その節の中身を出す(リリースノート)
  python3 -I tools/release/changelog.py release <バージョン> <日付>   「未リリース」の中身を新しいバージョンの節に移す(bump_version.sh)
  python3 -I tools/release/changelog.py recent <バージョン> <数>      そのバージョンまでの新しい節を JSON で出す(latest.json の releases)

recent の各節の "version" はいつも X.Y.Z の数字だけにし，リリース候補は "label"(rc1 など)を足す．
配布済みの 0.4.x のアプリは "version" を数字だけで読み，読めない節は見せないので，リリース候補の節も v0.5.0 として見せる
"""

import json
import re
import sys
from pathlib import Path

PATH = Path(__file__).resolve().parents[2] / "CHANGELOG.md"
UNRELEASED = "## 未リリース"
NUMBER = r"(0|[1-9][0-9]*)"
VERSION_TEXT = rf"{NUMBER}\.{NUMBER}\.{NUMBER}(?:-rc([1-9][0-9]*))?"
VERSION_HEADING = re.compile(rf"^## v{VERSION_TEXT} \((\d{{4}}-\d{{2}}-\d{{2}})\)$")
VERSION = re.compile(rf"^{VERSION_TEXT}$")
# 正式版を，同じ X.Y.Z のリリース候補より後ろに並べるための値．バージョンは (X, Y, Z, 正式版なら 1・候補なら 0, 候補の番号) の組で比べる
FINAL = 1
CANDIDATE = 0


class ChangelogError(Exception):
    pass


def parse(text):
    """前置き(最初の ## より前)と，節の一覧(見出し・バージョン・日付・中身)に分ける"""
    lines = text.split("\n")
    preamble = []
    sections = []
    for line in lines:
        if line.startswith("## "):
            sections.append({"heading": line, "body": []})
        elif sections:
            sections[-1]["body"].append(line)
        else:
            preamble.append(line)
    for section in sections:
        section["text"] = "\n".join(section.pop("body")).strip()
        match = VERSION_HEADING.match(section["heading"])
        if match:
            section["version"] = to_version(match)
            section["date"] = match.group(5)
        elif section["heading"] == UNRELEASED:
            section["version"] = None
        else:
            raise ChangelogError(f"見出しの形が違います(「{UNRELEASED}」か「## vX.Y.Z (YYYY-MM-DD)」か「## vX.Y.Z-rcN (YYYY-MM-DD)」): {section['heading']}")
    return "\n".join(preamble), sections


def check(sections):
    if not sections or sections[0]["version"] is not None:
        raise ChangelogError(f"最初の節は「{UNRELEASED}」にしてください")
    if sum(1 for section in sections if section["version"] is None) != 1:
        raise ChangelogError(f"「{UNRELEASED}」は 1 つだけにしてください")
    versions = [section["version"] for section in sections[1:]]
    for newer, older in zip(versions, versions[1:]):
        if newer <= older:
            raise ChangelogError(f"バージョンは新しい順に書いてください: v{format_version(newer)} の次に v{format_version(older)}")
    for section in sections[1:]:
        if not section["text"]:
            raise ChangelogError(f"中身がありません: {section['heading']}")


def to_version(match):
    major, minor, patch, candidate = match.group(1, 2, 3, 4)
    if candidate is None:
        return (int(major), int(minor), int(patch), FINAL, 0)
    return (int(major), int(minor), int(patch), CANDIDATE, int(candidate))


def parse_version(value):
    match = VERSION.match(value)
    if not match:
        raise ChangelogError(f"バージョンは X.Y.Z か X.Y.Z-rcN で書いてください: {value}")
    return to_version(match)


def format_number(version):
    return ".".join(str(part) for part in version[:3])


def label(version):
    """リリース候補の印(rc1 など)．正式版は None"""
    return None if version[3] == FINAL else f"rc{version[4]}"


def format_version(version):
    mark = label(version)
    return format_number(version) + (f"-{mark}" if mark else "")


def recent_entry(section):
    """latest.json の releases の 1 つ．正式版の形は前と同じ(version・date・notes)にし，リリース候補だけ label を足す"""
    entry = {"version": format_number(section["version"]), "date": section["date"], "notes": section["text"]}
    mark = label(section["version"])
    if mark:
        entry["label"] = mark
    return entry


def render(preamble, sections):
    parts = [preamble.rstrip()]
    for section in sections:
        parts.append(section["heading"] + ("\n\n" + section["text"] if section["text"] else ""))
    return "\n\n".join(parts) + "\n"


def find(sections, version):
    for section in sections:
        if section["version"] == version:
            return section
    raise ChangelogError(f"CHANGELOG.md に v{format_version(version)} の節がありません")


def main(arguments):
    command = arguments[0] if arguments else ""
    preamble, sections = parse(PATH.read_text(encoding="utf-8"))
    check(sections)
    if command == "check" and len(arguments) == 1:
        print("ok: CHANGELOG.md の形が合っています")
    elif command == "section" and len(arguments) == 2:
        print(find(sections, parse_version(arguments[1]))["text"])
    elif command == "release" and len(arguments) == 3:
        version = parse_version(arguments[1])
        date = arguments[2]
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", date):
            raise ChangelogError(f"日付は YYYY-MM-DD で書いてください: {date}")
        unreleased = sections[0]
        if not unreleased["text"]:
            raise ChangelogError(f"「{UNRELEASED}」に変更点を書いてからバージョンを上げてください")
        if len(sections) > 1 and version <= sections[1]["version"]:
            raise ChangelogError(f"v{format_version(version)} は前のバージョン(v{format_version(sections[1]['version'])})より新しくしてください")
        released = {"heading": f"## v{format_version(version)} ({date})", "text": unreleased["text"], "version": version}
        sections = [{"heading": UNRELEASED, "text": "", "version": None}, released, *sections[1:]]
        PATH.write_text(render(preamble, sections), encoding="utf-8")
    elif command == "recent" and len(arguments) == 3:
        latest = parse_version(arguments[1])
        limit = int(arguments[2])
        released = [section for section in sections[1:] if section["version"] <= latest][:limit]
        print(json.dumps([recent_entry(section) for section in released], ensure_ascii=False))
    else:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except ChangelogError as error:
        print(f"CHANGELOG.md: {error}", file=sys.stderr)
        sys.exit(1)
