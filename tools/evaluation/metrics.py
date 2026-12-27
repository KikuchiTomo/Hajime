"""ある版の hajime-playground と辞書で，かな漢字変換の指標(R-25)を測り，JSON に書く．

使い方:
    python3 -I tools/evaluation/metrics.py --playground <hajime-playground> --dictionary <Dictionary>
        (--nihongokit-model <gguf> [--search-tables <探索のデータ>]
         | --small-model <small の gguf> --xsmall-model <xsmall の gguf> [--jinen-small-model <gguf> --jinen-xsmall-model <gguf>])
        --evaluation <評価用の文の置き場所> --sets <リポジトリの core/Evaluation> --output <出力.json> [--label <版の名前>]

- 文: conversion-basic・conversion-everyday・conversion-terms(リポジトリの core/Evaluation)，AJIMEE-Bench・Tatoeba(make fetch-evaluation で取得)．
  語彙: vocabulary-person・place・other．それぞれを hajime-playground --evaluate で変換する．
  今の版は自前のモデル nihongoKit で(--nihongokit-model)，Zenzai を使っていた古い版(0.4 まで)は Zenzai small と xsmall で変換する
- 測るもの: 第 1 候補の正解の数と割合，上位 10 候補の正解率，MinCER，1 回の変換の時間の中央値
- 起動の時間(hajime-playground --startup)も測る．古い版には無いので，無ければ空にする．
  古い版で jinen のモデル(合議．ADR 0016)を渡すと，アプリと同じく起動のときに jinen のモデルも確かめて読む(古い版はモデルの取得のスクリプトに無いので渡さない)．
  確かめた結果の記録(ADR 0017)は使わず，毎回すべてのハッシュを求めた時間を測る(初めて起動したときと入れ直したときの時間)
- 前の版と比べるときは，評価用の文は新しい版のもの(--sets)を両方に使う(同じ問題で比べるため)

評価用の文が無いもの(AJIMEE-Bench・Tatoeba を取得していない)は飛ばす．古い版で Zenzai を読み込めなかった変換は，結果に zenzai: false と書く
"""
import argparse
import json
import pathlib
import re
import subprocess
import sys

SETS = [
    ("conversion-basic", "sets", "conversion-basic.tsv"),
    ("conversion-everyday", "sets", "conversion-everyday.tsv"),
    ("conversion-terms", "sets", "conversion-terms.tsv"),
    ("ajimee", "evaluation", "ajimee.tsv"),
    ("tatoeba", "evaluation", "tatoeba.tsv"),
    ("vocabulary-person", "sets", "vocabulary-person.tsv"),
    ("vocabulary-place", "sets", "vocabulary-place.tsv"),
    ("vocabulary-other", "sets", "vocabulary-other.tsv"),
]
SUMMARY = re.compile(r"正解: (\d+) / (\d+) \(([\d.]+)%\)\s+上位 \d+ 候補: ([\d.]+)%\s+MinCER: ([\d.]+)%\s+変換の時間 中央値: ([\d.e-]+) seconds")
STARTUP = re.compile(r"確認 ([\d.e-]+) seconds\s+エンジン ([\d.e-]+) seconds\s+warmUp ([\d.e-]+) seconds\s+最初の変換 ([\d.e-]+) seconds")


def configurations(arguments):
    """測る構成の名前と，hajime-playground に渡す引数"""
    if arguments.nihongokit_model:
        tables = ["--search-tables", arguments.search_tables] if arguments.search_tables else []
        return {"nihongokit": ["--nihongokit", arguments.nihongokit_model, *tables]}
    return {"small": ["--zenzai", arguments.small_model], "xsmall": ["--zenzai", arguments.xsmall_model, "--zenzai-variant", "xsmall"]}


def evaluate(playground, dictionary, options, path, zenzai):
    result = subprocess.run([playground, "--evaluate", str(path), *options, "--dictionary", dictionary],
                            capture_output=True, text=True)
    lines = result.stdout.splitlines()
    match = next((SUMMARY.search(line) for line in reversed(lines) if SUMMARY.search(line)), None)
    if match is None:
        return {"error": (result.stderr or result.stdout)[-500:]}
    passed, total, accuracy, top10, mincer, median = match.groups()
    loaded = {"zenzai": any(line.startswith("Zenzai: あり") for line in lines)} if zenzai else {}
    return {
        **loaded,
        "passed": int(passed), "total": int(total), "accuracy": float(accuracy), "top10": float(top10),
        "mincer": float(mincer), "median_seconds": float(median),
    }


def startup(playground, dictionary, version):
    arguments = [playground, "--startup", dictionary]
    if version.nihongokit_model:
        arguments += ["--nihongokit", version.nihongokit_model]
        if version.search_tables:
            arguments += ["--search-tables", version.search_tables]
    else:
        arguments += ["--zenzai", version.small_model, "--zenzai-fast", version.xsmall_model]
        for flag, path in [("--jinen", version.jinen_small_model), ("--jinen-fast", version.jinen_xsmall_model)]:
            if path and pathlib.Path(path).is_file():
                arguments += [flag, path]
    result = subprocess.run(arguments, capture_output=True, text=True)
    match = next((STARTUP.search(line) for line in result.stdout.splitlines() if STARTUP.search(line)), None)
    if match is None:
        return None
    verification, engine, warm_up, first = (float(value) for value in match.groups())
    return {"verification_seconds": verification, "engine_seconds": engine, "warm_up_seconds": warm_up, "first_conversion_seconds": first}


def main():
    parser = argparse.ArgumentParser()
    for name in ["playground", "dictionary", "evaluation", "sets", "output"]:
        parser.add_argument(f"--{name}", required=True)
    parser.add_argument("--label", default="")
    parser.add_argument("--nihongokit-model", default="")
    parser.add_argument("--search-tables", default="")
    parser.add_argument("--small-model", default="")
    parser.add_argument("--xsmall-model", default="")
    parser.add_argument("--jinen-small-model", default="")
    parser.add_argument("--jinen-xsmall-model", default="")
    arguments = parser.parse_args()
    if not arguments.nihongokit_model and not (arguments.small_model and arguments.xsmall_model):
        parser.error("--nihongokit-model か，--small-model と --xsmall-model を渡してください")
    models = configurations(arguments)
    zenzai = not arguments.nihongokit_model
    places = {"sets": pathlib.Path(arguments.sets), "evaluation": pathlib.Path(arguments.evaluation)}
    metrics = {"label": arguments.label, "dictionary": arguments.dictionary, "sets": {}, "startup": None}
    for name, place, file in SETS:
        path = places[place] / file
        if not path.exists():
            print(f"評価用の文がありません(飛ばします): {path}", file=sys.stderr)
            continue
        metrics["sets"][name] = {model: evaluate(arguments.playground, arguments.dictionary, options, path, zenzai) for model, options in models.items()}
        print(f"{name}: " + "，".join(f"{model} {value.get('accuracy')}%" for model, value in metrics["sets"][name].items()), file=sys.stderr)
    metrics["startup"] = startup(arguments.playground, arguments.dictionary, arguments)
    pathlib.Path(arguments.output).write_text(json.dumps(metrics, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
