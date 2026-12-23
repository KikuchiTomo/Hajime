from __future__ import annotations

import json
import re
import sys
from pathlib import Path

# 同じディレクトリの references.py を読む(python3 -I ではスクリプトのディレクトリが探す先に入らない)
sys.path.insert(0, str(Path(__file__).resolve().parent))
from references import resolve  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
TOKENS = ROOT / "design" / "tokens" / "tokens.json"
OUTPUT = ROOT / "apps" / "windows" / "crates" / "tokens" / "src" / "generated.rs"


def snake(name: str) -> str:
    return re.sub(r"[-]", "_", name).lower()


def upper(name: str) -> str:
    return snake(name).upper()


def number(token: dict) -> float:
    value = token["$value"]
    if isinstance(value, dict):
        value = value["value"]
    return float(value)


def rgb(hex_color: str) -> str:
    value = hex_color.lstrip("#")
    r, g, b = (int(value[i : i + 2], 16) for i in (0, 2, 4))
    return f"Rgb {{ red: 0x{r:02X}, green: 0x{g:02X}, blue: 0x{b:02X} }}"


def render(tokens: dict) -> str:
    color_names = sorted(next(iter(tokens["theme"].values()))["color"].keys())
    lines = [
        "#[derive(Debug, Clone, Copy, PartialEq, Eq)]",
        "pub struct Rgb {",
        "    pub red: u8,",
        "    pub green: u8,",
        "    pub blue: u8,",
        "}",
        "",
        "#[derive(Debug, Clone, Copy, PartialEq, Eq)]",
        "pub struct Palette {",
    ]
    lines += [f"    pub {snake(name)}: Rgb," for name in color_names]
    lines += ["}", "", "pub const THEMES: &[(&str, Palette)] = &["]
    for theme, body in tokens["theme"].items():
        colors = body["color"]
        missing = set(color_names) - set(colors)
        if missing:
            raise ValueError(f"{theme} に色が足りません: {sorted(missing)}")
        lines.append(f'    ("{theme}", Palette {{')
        lines += [f"        {snake(n)}: {rgb(colors[n]['$value'])}," for n in color_names]
        lines.append("    }),")
    lines.append("];")
    # Windows の glass の色．ライトとダーク
    for appearance, body in tokens["glass"].items():
        if appearance.startswith("$"):
            continue
        if body.get("$type") == "color":
            lines.append("")
            lines.append(f"pub const GLASS_{upper(appearance)}: Rgb = {rgb(body['$value'])};")
            continue
        colors = body["color"]
        missing = set(color_names) - set(colors)
        if missing:
            raise ValueError(f"glass.{appearance} に色が足りません: {sorted(missing)}")
        lines.append("")
        lines.append(f"pub const GLASS_{upper(appearance)}: Palette = Palette {{")
        lines += [f"    {snake(n)}: {rgb(colors[n]['$value'])}," for n in color_names]
        lines.append("};")
    lines += render_settings_palettes(tokens["settings-windows"])
    lines += render_mode_colors("handwriting_windows", tokens["handwriting-windows"])
    lines += render_mode_colors("onboarding_stage", tokens["onboarding-stage"])
    lines += render_mode_colors("onboarding_parts", tokens["onboarding-parts"])
    lines += render_sky(tokens["onboarding-sky"])
    for group, sections in (("size", tokens["size"]), ("motion", tokens["motion"]), ("opacity", tokens["opacity"])):
        lines.append("")
        lines.append(f"pub mod {group} {{")
        for section, entries in sections.items():
            lines.append(f"    pub mod {snake(section)} {{")
            for name, token in entries.items():
                if name.startswith("$"):
                    continue
                if "$value" in token:
                    lines.append(f"        pub const {upper(name)}: f32 = {number(token)!r};")
                else:
                    for sub, subtoken in token.items():
                        lines.append(f"        pub const {upper(name + '-' + sub)}: f32 = {number(subtoken)!r};")
            lines.append("    }")
        lines.append("}")
    return "\n".join(lines) + "\n"


def render_settings_palettes(palettes: dict) -> list[str]:
    """Windows の設定の画面の色(ライトとダーク)"""
    modes = [mode for mode in palettes if not mode.startswith("$")]
    names = sorted(palettes[modes[0]]["color"].keys())
    lines = ["", "#[derive(Debug, Clone, Copy, PartialEq, Eq)]", "pub struct SettingsPalette {"]
    lines += [f"    pub {snake(name)}: Rgb," for name in names]
    lines += ["}", "", "pub mod settings_windows {", "    use super::{Rgb, SettingsPalette};", ""]
    for mode in modes:
        colors = palettes[mode]["color"]
        missing = set(names) - set(colors)
        if missing:
            raise ValueError(f"settings-windows.{mode} に色が足りません: {sorted(missing)}")
        lines.append(f"    pub const {upper(mode)}: SettingsPalette = SettingsPalette {{")
        lines += [f"        {snake(n)}: {rgb(colors[n]['$value'])}," for n in names]
        lines.append("    };")
    lines.append("}")
    return lines


def render_mode_colors(module: str, modes: dict) -> list[str]:
    """ライトとダークで分けた色を，モードごとの入れ子のモジュールの定数にする(例: handwriting_windows::dark::CLOSE_HOVER)"""
    lines = ["", f"pub mod {module} {{"]
    for mode, body in modes.items():
        if mode.startswith("$"):
            continue
        lines += [f"    pub mod {snake(mode)} {{", "        use crate::Rgb;", ""]
        lines += [f"        pub const {upper(name)}: Rgb = {rgb(token['$value'])};" for name, token in body["color"].items()]
        lines.append("    }")
    lines.append("}")
    return lines


def render_sky(sky: dict) -> list[str]:
    """初期設定の舞台の色．面の色は 4 色の配列にし，テーマと章は並びのまま配列にまとめる"""
    lines = ["", "pub mod onboarding_sky {", "    use crate::Rgb;", ""]
    lines += [f"    pub const {upper(name)}: Rgb = {rgb(token['$value'])};" for name, token in sky["part"]["color"].items()]
    lines += [f"    pub const {upper(name)}_OPACITY: f32 = {token['$value']};" for name, token in sky["part"]["opacity"].items()]
    for group in ("theme", "chapter"):
        items = [body["color"] for name, body in sky[group].items() if not name.startswith("$")]
        lines.append(f"    pub const {upper(group)}S: [[Rgb; 4]; {len(items)}] = [")
        for colors in items:
            lines += ["        ["] + [f"            {rgb(token['$value'])}," for token in colors.values()] + ["        ],"]
        lines.append("    ];")
    for name, body in sky["world"].items():
        if not name.startswith("$"):
            lines += [f"    pub const {upper(name)}: [Rgb; 4] = ["] + [f"        {rgb(token['$value'])}," for token in body["color"].values()] + ["    ];"]
    lines.append("}")
    return lines


def main(argv: list[str]) -> int:
    text = render(resolve(json.loads(TOKENS.read_text(encoding="utf-8"))))
    current = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else None
    if "--check" in argv:
        if current != text:
            print(f"{OUTPUT.relative_to(ROOT)}: design/tokens/tokens.json と合っていません．make tokens で作り直してください")
            return 1
        print("ok: Rust のトークンは design/tokens/tokens.json と合っています")
        return 0
    if current != text:
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_text(text, encoding="utf-8")
        print(f"wrote {OUTPUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
