"""リリースの道具(tools/release)の試験．リリース候補(vX.Y.Z-rcN)の扱いを確かめる．

スクリプトはリポジトリの版の値を書き換えるので，試しの版の値を入れた一時のコピーの上で動かす(リポジトリの値は変えない)．
make check から動かす: python3 -m unittest discover -s tools/release -p 'test_*.py'
upload_downloads.sh の試験は jq が要る(無ければ飛ばす)．bump_version.sh は BSD sed でも GNU sed でも動く書き方にしてあり，ここでは GNU sed で動かす
"""

import json
import os
import shutil
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RELEASE = ROOT / "tools" / "release"
CRATES = ["candidate-ui", "installer-actions", "ipc", "linux-ui", "settings", "tokens", "tsf"]

CHANGELOG = """# 変更履歴

前置き．

## 未リリース

{unreleased}

## v0.4.22 (2026-12-25)

### 追加

- 前の版．
"""


class Repository:
    """版を書いた所だけを持つ，リポジトリの一時のコピー"""

    def __init__(self, directory, macos="0.4.22", label="", windows="0.4.22", unreleased="### 追加\n\n- 新しいこと．"):
        self.root = Path(directory)
        shutil.copytree(RELEASE, self.root / "tools" / "release", ignore=shutil.ignore_patterns("__pycache__", "test_*.py"))
        self.write("apps/macos/project.yml", f"""\
            settings:
              base:
                MARKETING_VERSION: "{macos}"
                HAJIME_VERSION_LABEL: "{label}"
                CURRENT_PROJECT_VERSION: "37"
            """)
        self.write("apps/windows/Cargo.toml", f"""\
            [workspace.package]
            version = "{windows}"
            edition = "2021"

            [workspace.metadata.hajime]
            build = 35

            [workspace.dependencies]
            serde = {{ version = "=1.0.229" }}
            """)
        lock = "".join(f'[[package]]\nname = "{crate}"\nversion = "{windows}"\n\n' for crate in CRATES)
        lock += '[[package]]\nname = "serde"\nversion = "1.0.229"\n'
        self.write("apps/windows/Cargo.lock", lock, dedent=False)
        self.write("apps/linux/fcitx5/bridge/Cargo.lock", lock, dedent=False)
        self.write("CHANGELOG.md", CHANGELOG.format(unreleased=unreleased), dedent=False)
        self.write("apps/docs-site/wrangler.jsonc", '{\n  "r2_buckets": [{\n    "bucket_name": "hajime-downloads"\n  }]\n}\n', dedent=False)

    def write(self, name, text, dedent=True):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(textwrap.dedent(text) if dedent else text, encoding="utf-8")

    def read(self, name):
        return (self.root / name).read_text(encoding="utf-8")

    def run(self, script, *arguments, env=None, check=True):
        result = subprocess.run([str(self.root / "tools" / "release" / script), *arguments], capture_output=True, text=True,
                                env={**os.environ, **(env or {})}, cwd=self.root)
        if check and result.returncode != 0:
            raise AssertionError(f"{script} {' '.join(arguments)} が失敗しました: {result.stderr}")
        return result

    def changelog(self, *arguments, check=True):
        result = subprocess.run(["python3", "-I", str(self.root / "tools" / "release" / "changelog.py"), *arguments],
                                capture_output=True, text=True)
        if check and result.returncode != 0:
            raise AssertionError(f"changelog.py {' '.join(arguments)} が失敗しました: {result.stderr}")
        return result


class ReleaseTestCase(unittest.TestCase):
    def repository(self, **values):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        return Repository(directory.name, **values)


class VersionTests(ReleaseTestCase):
    def test_正式版は数字と空の印を出す(self):
        repository = self.repository()
        for platform in ["macos", "windows", "linux"]:
            self.assertEqual(repository.run("version.sh", platform).stdout, "0.4.22\n")
            self.assertEqual(repository.run("version.sh", platform, "number").stdout, "0.4.22\n")
            self.assertEqual(repository.run("version.sh", platform, "label").stdout, "\n")

    def test_リリース候補は全体と数字と印を出す(self):
        repository = self.repository(macos="0.5.0", label="rc1", windows="0.5.0-rc1")
        for platform in ["macos", "windows"]:
            self.assertEqual(repository.run("version.sh", platform).stdout, "0.5.0-rc1\n")
            self.assertEqual(repository.run("version.sh", platform, "full").stdout, "0.5.0-rc1\n")
            self.assertEqual(repository.run("version.sh", platform, "number").stdout, "0.5.0\n")
            self.assertEqual(repository.run("version.sh", platform, "label").stdout, "rc1\n")

    def test_書き方の違う版は出さない(self):
        for macos, label, windows in [("0.5.0", "rc01", "0.5.0-rc01"), ("0.5.0", "beta1", "0.5.0-beta1"), ("0.5.0", "rc0", "0.5.0-rc0"),
                                      ("0.5.0-rc1", "", "0.5.0~rc1")]:
            repository = self.repository(macos=macos, label=label, windows=windows)
            for platform in ["macos", "windows"]:
                result = repository.run("version.sh", platform, check=False)
                self.assertEqual(result.returncode, 1, f"{platform} {macos} {label} {windows}")


class ChangelogTests(ReleaseTestCase):
    def changelog_with(self, *headings):
        sections = "".join(f"## {heading}\n\n- {heading}．\n\n" for heading in headings)
        repository = self.repository()
        repository.write("CHANGELOG.md", f"# 変更履歴\n\n## 未リリース\n\n{sections}", dedent=False)
        return repository

    def test_リリース候補の節を正式版の後ろに並べる(self):
        repository = self.changelog_with("v0.5.0 (2027-01-20)", "v0.5.0-rc10 (2027-01-15)", "v0.5.0-rc2 (2027-01-10)",
                                         "v0.5.0-rc1 (2027-01-01)", "v0.4.22 (2026-12-25)")
        repository.changelog("check")
        self.assertEqual(repository.changelog("section", "0.5.0-rc2").stdout, "- v0.5.0-rc2 (2027-01-10)．\n")
        self.assertEqual(repository.changelog("section", "0.5.0").stdout, "- v0.5.0 (2027-01-20)．\n")

    def test_並びの違う節を断る(self):
        for headings in [("v0.5.0-rc1 (2027-01-10)", "v0.5.0-rc2 (2027-01-01)"), ("v0.5.0-rc1 (2027-01-10)", "v0.5.0 (2027-01-01)"),
                         ("v0.5.0-rc1 (2027-01-10)", "v0.5.0-rc1 (2027-01-01)")]:
            result = self.changelog_with(*headings).changelog("check", check=False)
            self.assertEqual(result.returncode, 1, headings)

    def test_形の違う見出しとバージョンを断る(self):
        for heading in ["v0.5.0-rc0 (2027-01-01)", "v0.5.0-rc01 (2027-01-01)", "v0.5.0-beta1 (2027-01-01)", "v0.5.0~rc1 (2027-01-01)"]:
            self.assertEqual(self.changelog_with(heading).changelog("check", check=False).returncode, 1, heading)
        repository = self.changelog_with("v0.5.0-rc1 (2027-01-01)")
        for version in ["v0.5.0-rc1", "0.5.0-rc0", "0.5.0-beta1"]:
            self.assertEqual(repository.changelog("section", version, check=False).returncode, 1, version)

    def test_recent_は候補の節に数字の_version_と_label_を書く(self):
        repository = self.changelog_with("v0.5.0 (2027-01-20)", "v0.5.0-rc2 (2027-01-10)", "v0.5.0-rc1 (2027-01-01)", "v0.4.22 (2026-12-25)")
        recent = json.loads(repository.changelog("recent", "0.5.0-rc2", "10").stdout)
        self.assertEqual(recent, [
            {"version": "0.5.0", "date": "2027-01-10", "notes": "- v0.5.0-rc2 (2027-01-10)．", "label": "rc2"},
            {"version": "0.5.0", "date": "2027-01-01", "notes": "- v0.5.0-rc1 (2027-01-01)．", "label": "rc1"},
            {"version": "0.4.22", "date": "2026-12-25", "notes": "- v0.4.22 (2026-12-25)．"},
        ])
        # 正式版の節は前と同じ形(label を書かない)
        final = json.loads(repository.changelog("recent", "0.5.0", "1").stdout)
        self.assertEqual(final, [{"version": "0.5.0", "date": "2027-01-20", "notes": "- v0.5.0 (2027-01-20)．"}])

    def test_release_は候補を前の版より新しいときだけ足す(self):
        repository = self.repository()
        repository.changelog("release", "0.5.0-rc1", "2027-01-01")
        self.assertIn("## 未リリース\n\n## v0.5.0-rc1 (2027-01-01)\n\n### 追加\n\n- 新しいこと．", repository.read("CHANGELOG.md"))
        repository.write("CHANGELOG.md", repository.read("CHANGELOG.md").replace("## 未リリース\n", "## 未リリース\n\n- 次のこと．\n"),
                         dedent=False)
        for version in ["0.5.0-rc1", "0.4.23-rc1", "0.4.22"]:
            self.assertEqual(repository.changelog("release", version, "2027-01-02", check=False).returncode, 1, version)
        repository.changelog("release", "0.5.0", "2027-01-02")
        repository.changelog("check")


class CheckTagTests(ReleaseTestCase):
    def outputs(self, repository, tag):
        lines = repository.run("check_tag.sh", tag).stdout.splitlines()
        return dict(line.split("=", 1) for line in lines)

    def test_リリース候補のタグを読む(self):
        repository = self.repository(macos="0.5.0", label="rc1", windows="0.5.0-rc1")
        repository.changelog("release", "0.5.0-rc1", "2027-01-01")
        self.assertEqual(self.outputs(repository, "v0.5.0-rc1"),
                         {"version": "0.5.0-rc1", "number": "0.5.0", "label": "rc1", "rc": "true", "tag": "v0.5.0-rc1"})

    def test_正式版のタグを読む(self):
        repository = self.repository()
        self.assertEqual(self.outputs(repository, "v0.4.22"),
                         {"version": "0.4.22", "number": "0.4.22", "label": "", "rc": "false", "tag": "v0.4.22"})

    def test_形の違うタグと合わないタグを断る(self):
        repository = self.repository(macos="0.5.0", label="rc1", windows="0.5.0-rc1")
        repository.changelog("release", "0.5.0-rc1", "2027-01-01")
        for tag in ["0.5.0-rc1", "v0.5.0-rc0", "v0.5.0-rc01", "v0.5.0-beta1", "v0.5.0~rc1", "v0.5.0-rc1\nv0.5.0", "v0.5.0", "v0.5.0-rc2", ""]:
            self.assertEqual(repository.run("check_tag.sh", tag, check=False).returncode, 1, tag)

    def test_CHANGELOG_に節が無ければ断る(self):
        repository = self.repository(macos="0.5.0", label="rc1", windows="0.5.0-rc1")
        self.assertEqual(repository.run("check_tag.sh", "v0.5.0-rc1", check=False).returncode, 1)

    def test_macOS_と_Windows_の印が違えば断る(self):
        repository = self.repository(macos="0.5.0", label="", windows="0.5.0-rc1")
        repository.changelog("release", "0.5.0-rc1", "2027-01-01")
        self.assertEqual(repository.run("check_tag.sh", "v0.5.0-rc1", check=False).returncode, 1)


class BumpVersionTests(ReleaseTestCase):
    def versions(self, repository):
        return (repository.run("version.sh", "macos").stdout.strip(), repository.run("version.sh", "windows").stdout.strip())

    def next_change(self, repository, text):
        repository.write("CHANGELOG.md", repository.read("CHANGELOG.md").replace("## 未リリース\n", f"## 未リリース\n\n- {text}\n"),
                         dedent=False)

    def test_候補を始め_次の候補にし_正式版にする(self):
        repository = self.repository()
        self.assertIn("タグは v0.5.0-rc1", repository.run("bump_version.sh", "rc-minor").stdout)
        self.assertEqual(self.versions(repository), ("0.5.0-rc1", "0.5.0-rc1"))
        project = repository.read("apps/macos/project.yml")
        self.assertIn('MARKETING_VERSION: "0.5.0"', project)
        self.assertIn('HAJIME_VERSION_LABEL: "rc1"', project)
        self.assertIn('CURRENT_PROJECT_VERSION: "38"', project)
        self.assertIn("build = 36", repository.read("apps/windows/Cargo.toml"))
        for lock in ["apps/windows/Cargo.lock", "apps/linux/fcitx5/bridge/Cargo.lock"]:
            text = repository.read(lock)
            self.assertEqual(text.count('version = "0.5.0-rc1"'), len(CRATES), lock)
            self.assertIn('name = "serde"\nversion = "1.0.229"', text)

        self.next_change(repository, "候補 2．")
        self.assertIn("タグは v0.5.0-rc2", repository.run("bump_version.sh", "rc").stdout)
        self.assertEqual(self.versions(repository), ("0.5.0-rc2", "0.5.0-rc2"))

        self.next_change(repository, "正式版．")
        self.assertIn("タグは v0.5.0", repository.run("bump_version.sh", "final").stdout)
        self.assertEqual(self.versions(repository), ("0.5.0", "0.5.0"))
        project = repository.read("apps/macos/project.yml")
        self.assertIn('HAJIME_VERSION_LABEL: ""', project)
        self.assertIn('CURRENT_PROJECT_VERSION: "40"', project)
        self.assertIn("build = 38", repository.read("apps/windows/Cargo.toml"))
        repository.changelog("check")
        for version in ["0.5.0", "0.5.0-rc2", "0.5.0-rc1"]:
            repository.changelog("section", version)

    def test_候補は_10_番目より先も数える(self):
        repository = self.repository(macos="0.5.0", label="rc9", windows="0.5.0-rc9")
        self.assertIn("タグは v0.5.0-rc10", repository.run("bump_version.sh", "rc").stdout)
        self.assertEqual(self.versions(repository), ("0.5.0-rc10", "0.5.0-rc10"))

    def test_patch_と_minor_は今までどおり(self):
        repository = self.repository()
        repository.run("bump_version.sh")
        self.assertEqual(self.versions(repository), ("0.4.23", "0.4.23"))
        self.assertIn('HAJIME_VERSION_LABEL: ""', repository.read("apps/macos/project.yml"))
        self.next_change(repository, "次．")
        repository.run("bump_version.sh", "minor")
        self.assertEqual(self.versions(repository), ("0.5.0", "0.5.0"))
        repository = self.repository()
        repository.run("bump_version.sh", "rc-patch")
        self.assertEqual(self.versions(repository), ("0.4.23-rc1", "0.4.23-rc1"))

    def test_候補と正式版で使えない上げ方を断る(self):
        release = self.repository()
        for level in ["rc", "final", "beta"]:
            self.assertNotEqual(release.run("bump_version.sh", level, check=False).returncode, 0, level)
        candidate = self.repository(macos="0.5.0", label="rc1", windows="0.5.0-rc1")
        for level in ["patch", "minor", "rc-patch", "rc-minor"]:
            self.assertEqual(candidate.run("bump_version.sh", level, check=False).returncode, 1, level)
        # 断ったときは何も書き換えない
        self.assertEqual(self.versions(candidate), ("0.5.0-rc1", "0.5.0-rc1"))
        self.assertNotIn("v0.5.0-rc2", candidate.read("CHANGELOG.md"))


class SortTagsTests(ReleaseTestCase):
    def test_候補を同じ数字の正式版より前に並べる(self):
        tags = "v0.5.0\nv0.4.22\nv0.5.0-rc10\nv0.5.0-rc2\nv0.5.0-rc1\nv0.10.0\nv0.9.1\nnightly\nv0.5.0-rc01\n"
        result = subprocess.run([str(RELEASE / "sort_tags.sh")], input=tags, capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.split(), ["v0.4.22", "v0.5.0-rc1", "v0.5.0-rc2", "v0.5.0-rc10", "v0.5.0", "v0.9.1", "v0.10.0"])


class PackageTestCase(ReleaseTestCase):
    """配布物の名前だけをそろえた，中身の無い配布物の置き場所"""

    def dist(self, version, names=None):
        directory = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, directory)
        names = names or [f"Hajime-IME-{version}.pkg", f"Hajime-IME-{version}.msi", f"hajime-ime_{version}_amd64.deb",
                          f"hajime-ime-{version}-1.x86_64.rpm", f"hajime-ime-{version}-linux-x86_64.tar.zst"]
        for name in names + ["PKGBUILD"]:
            (directory / name).write_text(name, encoding="utf-8")
        return directory


class ChecksumsTests(PackageTestCase):
    def test_名前に配れない文字があれば断る(self):
        repository = self.repository()
        dist = self.dist("0.5.0-rc1")
        repository.run("checksums.sh", str(dist))
        self.assertEqual(len((dist / "SHA256SUMS.txt").read_text(encoding="utf-8").splitlines()), 5)
        (dist / "hajime-ime_0.5.0-rc1_amd64.deb").rename(dist / "hajime-ime_0.5.0~rc1_amd64.deb")
        self.assertEqual(repository.run("checksums.sh", str(dist), check=False).returncode, 1)


@unittest.skipUnless(shutil.which("jq"), "jq がありません")
class UploadDownloadsTests(PackageTestCase):
    def upload(self, repository, version, dist):
        """aws の代わりに，置いた鍵と中身をフォルダに写す"""
        bin_directory = Path(tempfile.mkdtemp())
        bucket = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, bin_directory)
        self.addCleanup(shutil.rmtree, bucket)
        aws = bin_directory / "aws"
        aws.write_text(textwrap.dedent(f"""\
            #!/bin/sh
            while [ $# -gt 0 ]; do
              case "$1" in --key) key=$2; shift ;; --body) body=$2; shift ;; esac
              shift
            done
            mkdir -p "$(dirname "{bucket}/$key")" && cp "$body" "{bucket}/$key"
            """), encoding="utf-8")
        aws.chmod(0o755)
        result = repository.run("upload_downloads.sh", version, str(dist), check=False,
                                env={"PATH": f"{bin_directory}:{os.environ['PATH']}", "CLOUDFLARE_ACCOUNT_ID": "test"})
        return result, bucket

    def test_候補の_latest_json_は数字の_version_と_label_を書く(self):
        repository = self.repository(macos="0.5.0", label="rc1", windows="0.5.0-rc1")
        repository.changelog("release", "0.5.0-rc1", "2027-01-01")
        result, bucket = self.upload(repository, "0.5.0-rc1", self.dist("0.5.0-rc1"))
        self.assertEqual(result.returncode, 0, result.stderr)
        latest = json.loads((bucket / "latest.json").read_text(encoding="utf-8"))
        self.assertEqual(latest["version"], "0.5.0")
        self.assertEqual(latest["label"], "rc1")
        self.assertEqual(latest["files"], {
            "macos": "v0.5.0/Hajime-IME-0.5.0-rc1.pkg", "windows": "v0.5.0/Hajime-IME-0.5.0-rc1.msi",
            "linux-deb": "v0.5.0/hajime-ime_0.5.0-rc1_amd64.deb", "linux-rpm": "v0.5.0/hajime-ime-0.5.0-rc1-1.x86_64.rpm",
            "linux-tar": "v0.5.0/hajime-ime-0.5.0-rc1-linux-x86_64.tar.zst"})
        self.assertEqual(set(latest["sha256"]), set(latest["files"]))
        self.assertEqual(latest["releases"][0], {"version": "0.5.0", "label": "rc1", "date": "2027-01-01", "notes": "### 追加\n\n- 新しいこと．"})
        # 正式版と名前の重なる一覧と PKGBUILD は，候補の名前で置く
        self.assertTrue((bucket / "v0.5.0" / "SHA256SUMS-0.5.0-rc1.txt").is_file())
        self.assertTrue((bucket / "v0.5.0" / "PKGBUILD-0.5.0-rc1").is_file())
        self.assertFalse((bucket / "v0.5.0" / "SHA256SUMS.txt").exists())
        self.assertFalse((bucket / "v0.5.0-rc1").exists())

    def test_正式版の_latest_json_は前と同じ形(self):
        repository = self.repository()
        result, bucket = self.upload(repository, "0.4.22", self.dist("0.4.22"))
        self.assertEqual(result.returncode, 0, result.stderr)
        latest = json.loads((bucket / "latest.json").read_text(encoding="utf-8"))
        self.assertEqual(list(latest), ["version", "files", "sha256", "releases"])
        self.assertEqual(latest["version"], "0.4.22")
        self.assertEqual(latest["files"]["windows"], "v0.4.22/Hajime-IME-0.4.22.msi")
        self.assertNotIn("label", latest["releases"][0])
        self.assertTrue((bucket / "v0.4.22" / "SHA256SUMS.txt").is_file())
        self.assertTrue((bucket / "v0.4.22" / "PKGBUILD").is_file())

    def test_版の違う配布物は置かない(self):
        repository = self.repository(macos="0.5.0", label="", windows="0.5.0")
        repository.changelog("release", "0.5.0", "2027-01-01")
        # 正式版のときに候補の配布物を，rc1 のときに rc10 を取り違えない
        for version, dist in [("0.5.0", self.dist("0.5.0-rc1")), ("0.5.0-rc1", self.dist("0.5.0-rc10"))]:
            result, bucket = self.upload(repository, version, dist)
            self.assertEqual(result.returncode, 1, version)
            self.assertFalse((bucket / "latest.json").exists())


if __name__ == "__main__":
    unittest.main()
