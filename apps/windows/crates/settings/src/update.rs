//! 更新の確認(R-19)．latest.json(https://haji.men/download/latest.json)を読み，今のバージョンより新しい配布物があるかを決める．
//!
//! 通信と画面は app::update が受け持ち，ここは OS に依存しない判断だけを置く(macOS でもテストを動かすため)．
//! latest.json は tools/release/upload_downloads.sh が書く:
//!   { "version": "0.2.7", "files": { "windows": "v0.2.7/Hajime-0.2.7.msi", … }, "sha256": { "windows": "<64 桁>", … },
//!     "releases": [{ "version": "0.2.7", "date": "2026-11-11", "notes": "### 追加\n\n- …" }] }
//!
//! リリース候補(0.5.0-rc1)では，"version" を数字だけ(0.5.0)にし，印を "label": "rc1" に分ける．配布物も数字のフォルダに置く
//! (v0.5.0/Hajime-IME-0.5.0-rc1.msi)．配布済みの 0.4.x は "version" を X.Y.Z だけで読み，知らない鍵を無視するので，候補を 0.5.0 として見つける．
//! この版からは (数字, 印) で比べ，label の無いものを正式版とする．正式版は同じ数字の候補より新しい(0.5.0-rc1 < 0.5.0-rc2 < 0.5.0)．
//! releases の候補の節も同じ形("version": "0.5.0", "label": "rc1")

use serde::Deserialize;
use std::collections::BTreeMap;
use std::fmt;

/// latest.json の files・sha256 の鍵
pub const PLATFORM: &str = "windows";

/// バージョン．正式版(0.5.0)か，リリース候補(0.5.0-rc1)．
/// 比べるときは数として比べ，正式版を同じ数字の候補より新しくする(0.2.10 > 0.2.9，0.5.0-rc10 > 0.5.0-rc9，0.5.0 > 0.5.0-rc2)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Version {
    pub major: u32,
    pub minor: u32,
    pub patch: u32,
    /// リリース候補の番号(rc1 なら 1)．正式版は None
    pub candidate: Option<u32>,
}

impl Version {
    /// 「0.2.7」か「0.5.0-rc1」の形だけを読む(前に v を付けない)
    pub fn parse(text: &str) -> Option<Self> {
        match text.split_once('-') {
            Some((number, label)) => Self::from_parts(number, Some(label)),
            None => Self::from_parts(text, None),
        }
    }

    /// latest.json の "version"(数字だけ)と "label"(rc1．正式版は無い)から作る
    pub fn from_parts(number: &str, label: Option<&str>) -> Option<Self> {
        let mut parts = number.split('.');
        let mut next = || -> Option<u32> { digits(parts.next()?) };
        let mut version = Self {
            major: next()?,
            minor: next()?,
            patch: next()?,
            candidate: None,
        };
        if parts.next().is_some() {
            return None;
        }
        if let Some(label) = label {
            // 0 で始まる番号(rc01)と rc0 は読まない．同じ候補に 2 つの書き方を作らない
            let candidate = label.strip_prefix("rc").filter(|n| !n.starts_with('0'))?;
            version.candidate = Some(digits(candidate)?);
        }
        Some(version)
    }

    /// 数字だけの部分(配布物のフォルダ v<数字>/ の版)
    pub fn number(self) -> Self {
        Self {
            candidate: None,
            ..self
        }
    }

    fn key(self) -> (u32, u32, u32, bool, u32) {
        (
            self.major,
            self.minor,
            self.patch,
            self.candidate.is_none(),
            self.candidate.unwrap_or(0),
        )
    }
}

/// 数字だけの空でない文字列を読む(「+7」や空を通さない)
fn digits(part: &str) -> Option<u32> {
    if part.is_empty() || !part.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    part.parse().ok()
}

impl Ord for Version {
    fn cmp(&self, other: &Self) -> std::cmp::Ordering {
        self.key().cmp(&other.key())
    }
}

impl PartialOrd for Version {
    fn partial_cmp(&self, other: &Self) -> Option<std::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

impl fmt::Display for Version {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "{}.{}.{}", self.major, self.minor, self.patch)?;
        if let Some(candidate) = self.candidate {
            write!(formatter, "-rc{candidate}")?;
        }
        Ok(())
    }
}

/// 更新の確認の通信に付ける User-Agent．手動の確認も自動の確認も同じ形にする(版と OS 名だけ)
pub fn user_agent() -> String {
    let os = if cfg!(windows) {
        "Windows"
    } else if cfg!(target_os = "linux") {
        "Linux"
    } else {
        "macOS"
    };
    format!("Hajime/{} ({os})", env!("CARGO_PKG_VERSION"))
}

/// latest.json の最新のバージョンだけを読む(自動の確認．配布物の files と sha256 は見ない)．形が違えば None
pub fn latest_version(manifest: &[u8]) -> Option<Version> {
    #[derive(Deserialize)]
    struct Latest {
        version: String,
        #[serde(default)]
        label: Option<String>,
    }
    let latest: Latest = serde_json::from_slice(manifest).ok()?;
    Version::from_parts(&latest.version, latest.label.as_deref())
}

#[derive(Debug, Deserialize)]
struct Manifest {
    version: String,
    /// リリース候補の印(rc1)．正式版には無い
    #[serde(default)]
    label: Option<String>,
    #[serde(default)]
    files: BTreeMap<String, String>,
    #[serde(default)]
    sha256: BTreeMap<String, String>,
    #[serde(default)]
    releases: Vec<Release>,
}

#[derive(Debug, Deserialize)]
struct Release {
    version: String,
    #[serde(default)]
    label: Option<String>,
    #[serde(default)]
    date: String,
    #[serde(default)]
    notes: String,
}

/// 入れられる新しいバージョン
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Offer {
    pub version: Version,
    /// 配布物の URL(download_base_url の後ろに files の値を付けたもの)
    pub url: String,
    /// 保存するときの名前(Hajime-0.2.7.msi)
    pub file_name: String,
    /// 配布物の SHA-256(小文字の 16 進 64 桁)
    pub sha256: String,
    /// 今のバージョンより新しいバージョンの変更点(新しい順．長さは notes_length まで)
    pub notes: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Check {
    /// 今のバージョンが最新か，それより新しい
    UpToDate,
    Available(Offer),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
pub enum CheckError {
    #[error("latest.json を読めない")]
    Malformed,
    /// 新しいバージョンはあるが，この OS の配布物が無いか，場所や SHA-256 が無い・形が違う．
    /// 前の形の latest.json(sha256 と releases が無い)もこれになり，配布物は取らずにページを開いてもらう
    #[error("v{0} の配布物を確かめられない")]
    NoPackage(Version),
    #[error("今のバージョンを読めない")]
    UnknownCurrentVersion,
}

/// latest.json を読み，current(今のバージョン)より新しい配布物があるかを決める．
/// 配布物は base_url(https://haji.men/download/)の下の「v<バージョン>/<名前>」からだけ取る
pub fn check(
    manifest: &[u8],
    current: &str,
    base_url: &str,
    notes_length: usize,
) -> Result<Check, CheckError> {
    let current = Version::parse(current).ok_or(CheckError::UnknownCurrentVersion)?;
    let manifest: Manifest = serde_json::from_slice(manifest).map_err(|_| CheckError::Malformed)?;
    let latest = Version::from_parts(&manifest.version, manifest.label.as_deref())
        .ok_or(CheckError::Malformed)?;
    if latest <= current {
        return Ok(Check::UpToDate);
    }
    let unverifiable = CheckError::NoPackage(latest);
    let path = manifest.files.get(PLATFORM).ok_or(unverifiable)?;
    let file_name = package_name(path, latest).ok_or(unverifiable)?;
    let sha256 = manifest
        .sha256
        .get(PLATFORM)
        .and_then(|digest| normalized_digest(digest))
        .ok_or(unverifiable)?;
    Ok(Check::Available(Offer {
        version: latest,
        url: format!("{base_url}{path}"),
        file_name: file_name.to_string(),
        sha256,
        notes: notes(&manifest.releases, current, latest, notes_length),
    }))
}

/// 「v0.2.7/Hajime-0.2.7.msi」の形(配る Worker の VERSIONED と同じ)で，フォルダが latest のバージョンの数字のときだけ名前を返す．
/// リリース候補も数字のフォルダに置く(v0.5.0/Hajime-IME-0.5.0-rc1.msi)
fn package_name(path: &str, latest: Version) -> Option<&str> {
    let (folder, name) = path.split_once('/')?;
    let version = Version::from_parts(folder.strip_prefix('v')?, None)?;
    let mut characters = name.chars();
    let first = characters.next()?;
    let valid = version == latest.number()
        && first.is_ascii_alphanumeric()
        && characters.all(|character| {
            character.is_ascii_alphanumeric() || matches!(character, '.' | '_' | '-')
        })
        && name.ends_with(".msi");
    valid.then_some(name)
}

/// 64 桁の 16 進だけを受け付け，小文字にそろえる
pub fn normalized_digest(digest: &str) -> Option<String> {
    (digest.len() == 64 && digest.bytes().all(|byte| byte.is_ascii_hexdigit()))
        .then(|| digest.to_ascii_lowercase())
}

/// 今のバージョンより新しく，知らせのバージョン(latest)までの変更点を，新しい順に「v0.2.7 (2026-11-11)」の見出しを付けて並べる．
/// Markdown の見出しの「###」と箇条書きの「-」は，確かめるウィンドウで読みやすい形にする．長ければ limit 文字で切る
fn notes(releases: &[Release], current: Version, latest: Version, limit: usize) -> String {
    let mut newer: Vec<(Version, &Release)> = releases
        .iter()
        .filter_map(|release| {
            let version = Version::from_parts(&release.version, release.label.as_deref())?;
            Some((version, release))
        })
        .filter(|(version, _)| *version > current && *version <= latest)
        .collect();
    newer.sort_by_key(|(version, _)| std::cmp::Reverse(*version));
    let mut text = String::new();
    for (version, release) in newer {
        if !text.is_empty() {
            text.push_str("\n\n");
        }
        if release.date.is_empty() {
            text.push_str(&format!("v{version}"));
        } else {
            text.push_str(&format!("v{version} ({})", release.date));
        }
        for line in release.notes.lines().map(str::trim_end) {
            if line.is_empty() {
                continue;
            }
            text.push('\n');
            if let Some(heading) = line.strip_prefix("### ") {
                text.push_str(&format!("【{heading}】"));
            } else if let Some(item) = line.strip_prefix("- ") {
                text.push_str(&format!("・{item}"));
            } else {
                text.push_str(line);
            }
        }
    }
    truncate(&text, limit)
}

/// 「https://<ホスト>/<道筋>」をホストと道筋(/ から)に分ける．利用者名・ポート・# の付いた URL は受け付けない
pub fn split_https(url: &str) -> Option<(&str, &str)> {
    let rest = url.strip_prefix("https://")?;
    let slash = rest.find('/')?;
    let (host, path) = rest.split_at(slash);
    let host_valid = !host.is_empty()
        && host
            .chars()
            .all(|character| character.is_ascii_alphanumeric() || matches!(character, '.' | '-'));
    (host_valid && !path.contains('#')).then_some((host, path))
}

/// SHA-256 を小文字の 16 進にする(latest.json の sha256 と比べる)
pub fn hex(digest: &[u8]) -> String {
    digest.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn truncate(text: &str, limit: usize) -> String {
    if text.chars().count() <= limit {
        return text.to_string();
    }
    let mut cut: String = text.chars().take(limit).collect();
    cut.push('…');
    cut
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cmp::Ordering;

    fn compare(left: &str, right: &str) -> Option<Ordering> {
        Some(Version::parse(left)?.cmp(&Version::parse(right)?))
    }

    const BASE: &str = "https://haji.men/download/";
    const DIGEST: &str = "0263829989B6FD954F72BAAF2FC64BC2E2F01D692D4DE72986EA808F6E99813F";

    fn manifest(version: &str, windows: &str, digest: &str) -> Vec<u8> {
        serde_json::json!({
            "version": version,
            "files": { "macos": format!("v{version}/Hajime-{version}.pkg"), "windows": windows },
            "sha256": { "macos": DIGEST, "windows": digest },
            "releases": [
                { "version": "0.2.8", "date": "2026-11-12", "notes": "### 修正\n\n- B を直しました (#2)" },
                { "version": "0.2.7", "date": "2026-11-11", "notes": "### 追加\n\n- A を足しました (#1)" },
                { "version": "0.2.6", "date": "2026-11-07", "notes": "### 修正\n\n- 古い変更 (#0)" }
            ]
        })
        .to_string()
        .into_bytes()
    }

    #[test]
    fn バージョンを読む() {
        assert_eq!(
            Version::parse("0.2.10"),
            Some(Version {
                major: 0,
                minor: 2,
                patch: 10,
                candidate: None
            })
        );
        for text in ["v0.2.7", "0.2", "0.2.7.1", "0.2.x", "0..7", "", "0.2.+7"] {
            assert_eq!(Version::parse(text), None, "{text}");
        }
        assert_eq!(compare("0.2.10", "0.2.9"), Some(Ordering::Greater));
        assert_eq!(compare("1.0.0", "0.99.99"), Some(Ordering::Greater));
    }

    #[test]
    fn 新しいバージョンがあれば配布物と変更点を返す() {
        let body = manifest("0.2.8", "v0.2.8/Hajime-0.2.8.msi", DIGEST);
        let Ok(Check::Available(offer)) = check(&body, "0.2.6", BASE, 1000) else {
            panic!("新しいバージョンがあるはず");
        };
        assert_eq!(offer.version.to_string(), "0.2.8");
        assert_eq!(
            offer.url,
            "https://haji.men/download/v0.2.8/Hajime-0.2.8.msi"
        );
        assert_eq!(offer.file_name, "Hajime-0.2.8.msi");
        assert_eq!(offer.sha256, DIGEST.to_ascii_lowercase());
        assert_eq!(
            offer.notes,
            "v0.2.8 (2026-11-12)\n【修正】\n・B を直しました (#2)\n\nv0.2.7 (2026-11-11)\n【追加】\n・A を足しました (#1)"
        );
    }

    #[test]
    fn 同じか古ければ最新とする() {
        let body = manifest("0.2.8", "v0.2.8/Hajime-0.2.8.msi", DIGEST);
        assert_eq!(check(&body, "0.2.8", BASE, 1000), Ok(Check::UpToDate));
        assert_eq!(check(&body, "0.3.0", BASE, 1000), Ok(Check::UpToDate));
    }

    #[test]
    fn 配布物の場所が決まりの形でなければ取らない() {
        for path in [
            "https://example.com/Hajime.msi",
            "../v0.2.8/Hajime-0.2.8.msi",
            "v0.2.8/../../Hajime-0.2.8.msi",
            "v0.2.8/sub/Hajime-0.2.8.msi",
            "v0.2.7/Hajime-0.2.7.msi",
            "v0.2.8/Hajime-0.2.8.exe",
            "v0.2.8/.msi",
            "v0.2.8/Hajime 0.2.8.msi",
            "v0.2.8/Hajime-0.2.8.msi?x=1",
        ] {
            let body = manifest("0.2.8", path, DIGEST);
            assert_eq!(
                check(&body, "0.2.6", BASE, 1000),
                Err(CheckError::NoPackage(Version::parse("0.2.8").unwrap())),
                "{path}"
            );
        }
    }

    #[test]
    fn sha256_が_64_桁の_16_進でなければ取らない() {
        for digest in ["", "abc", &DIGEST[1..], &format!("{}g", &DIGEST[1..])] {
            let body = manifest("0.2.8", "v0.2.8/Hajime-0.2.8.msi", digest);
            assert_eq!(
                check(&body, "0.2.6", BASE, 1000),
                Err(CheckError::NoPackage(Version::parse("0.2.8").unwrap()))
            );
        }
    }

    #[test]
    fn 読めない_json_や今のバージョンは誤りにする() {
        assert_eq!(
            check(b"not json", "0.2.6", BASE, 1000),
            Err(CheckError::Malformed)
        );
        let body = manifest("latest", "v0.2.8/Hajime-0.2.8.msi", DIGEST);
        assert_eq!(
            check(&body, "0.2.6", BASE, 1000),
            Err(CheckError::Malformed)
        );
        let body = manifest("0.2.8", "v0.2.8/Hajime-0.2.8.msi", DIGEST);
        assert_eq!(
            check(&body, "dev", BASE, 1000),
            Err(CheckError::UnknownCurrentVersion)
        );
    }

    #[test]
    fn https_の_url_をホストと道筋に分ける() {
        assert_eq!(
            split_https("https://haji.men/download/latest.json"),
            Some(("haji.men", "/download/latest.json"))
        );
        for url in [
            "http://haji.men/download/latest.json",
            "https://haji.men",
            "https://user@haji.men/x",
            "https://haji.men:8443/x",
            "https:///x",
            "https://haji.men/x#y",
        ] {
            assert_eq!(split_https(url), None, "{url}");
        }
    }

    #[test]
    fn user_agent_は版と_os_名だけ() {
        let agent = user_agent();
        assert!(agent.starts_with(&format!("Hajime/{} (", env!("CARGO_PKG_VERSION"))));
        assert!(agent.ends_with(')'));
        #[cfg(target_os = "linux")]
        assert_eq!(
            agent,
            format!("Hajime/{} (Linux)", env!("CARGO_PKG_VERSION"))
        );
    }

    #[test]
    fn 最新のバージョンだけを読む() {
        let body = manifest("0.2.8", "v0.2.8/Hajime-0.2.8.msi", DIGEST);
        assert_eq!(latest_version(&body), Version::parse("0.2.8"));
        // Linux の latest.json には linux の配布物が無くても，バージョンだけで決める
        let linux = br#"{"version":"0.4.5","files":{"macos":"v0.4.5/Hajime-0.4.5.pkg"}}"#;
        assert_eq!(latest_version(linux), Version::parse("0.4.5"));
        for bad in [
            &b"not json"[..],
            br#"{"version":"latest"}"#,
            br#"{"files":{}}"#,
            b"",
        ] {
            assert_eq!(latest_version(bad), None);
        }
    }

    #[test]
    fn ハッシュを小文字の_16_進にする() {
        assert_eq!(hex(&[0x00, 0xab, 0x0f]), "00ab0f");
    }

    #[test]
    fn 前の形の_latest_json_でも最新かどうかは決められる() {
        // sha256 と releases の無い形(v0.2.6 までの upload_downloads.sh が書いたもの)
        let body = br#"{"version":"0.2.6","files":{"macos":"v0.2.6/Hajime-0.2.6.pkg","windows":"v0.2.6/Hajime-0.2.6.msi"}}"#;
        assert_eq!(check(body, "0.2.6", BASE, 1000), Ok(Check::UpToDate));
        assert_eq!(check(body, "0.3.0", BASE, 1000), Ok(Check::UpToDate));
    }

    #[test]
    fn 前の形の_latest_json_で新しければ配布物を取らない() {
        let body = br#"{"version":"0.2.6","files":{"macos":"v0.2.6/Hajime-0.2.6.pkg","windows":"v0.2.6/Hajime-0.2.6.msi"}}"#;
        assert_eq!(
            check(body, "0.2.5", BASE, 1000),
            Err(CheckError::NoPackage(Version::parse("0.2.6").unwrap()))
        );
    }

    #[test]
    fn releases_が無くても配布物は取れ_変更点は空にする() {
        let body = serde_json::json!({
            "version": "0.2.8",
            "files": { "windows": "v0.2.8/Hajime-0.2.8.msi" },
            "sha256": { "windows": DIGEST }
        })
        .to_string();
        let Ok(Check::Available(offer)) = check(body.as_bytes(), "0.2.6", BASE, 1000) else {
            panic!("新しいバージョンがあるはず");
        };
        assert_eq!(offer.notes, "");
    }

    #[test]
    fn 変更点は上限で切る() {
        let body = manifest("0.2.8", "v0.2.8/Hajime-0.2.8.msi", DIGEST);
        let Ok(Check::Available(offer)) = check(&body, "0.2.6", BASE, 10) else {
            panic!("新しいバージョンがあるはず");
        };
        assert_eq!(offer.notes, "v0.2.8 (20…");
    }

    /// upload_downloads.sh が書く形の latest.json．label が None なら正式版(label の鍵を書かない)
    fn release_manifest(number: &str, label: Option<&str>) -> Vec<u8> {
        let full = label.map_or(number.to_string(), |label| format!("{number}-{label}"));
        let mut body = serde_json::json!({
            "version": number,
            "files": {
                "macos": format!("v{number}/Hajime-IME-{full}.pkg"),
                "windows": format!("v{number}/Hajime-IME-{full}.msi")
            },
            "sha256": { "macos": DIGEST, "windows": DIGEST },
            "releases": [
                { "version": "0.5.0", "date": "2027-01-20", "notes": "### 修正\n\n- 正式版 (#3)" },
                { "version": "0.5.0", "label": "rc2", "date": "2027-01-10", "notes": "### 修正\n\n- 候補 2 (#2)" },
                { "version": "0.5.0", "label": "rc1", "date": "2027-01-01", "notes": "### 追加\n\n- 候補 1 (#1)" },
                { "version": "0.4.22", "date": "2026-12-25", "notes": "### 追加\n\n- 前の版 (#0)" }
            ]
        });
        if let Some(label) = label {
            body["label"] = serde_json::json!(label);
        }
        body.to_string().into_bytes()
    }

    fn offered(body: &[u8], current: &str) -> Offer {
        match check(body, current, BASE, 1000) {
            Ok(Check::Available(offer)) => offer,
            other => panic!("{current} から新しいバージョンがあるはず: {other:?}"),
        }
    }

    #[test]
    fn リリース候補のバージョンを読んで比べる() {
        assert_eq!(
            Version::parse("0.5.0-rc1"),
            Some(Version {
                major: 0,
                minor: 5,
                patch: 0,
                candidate: Some(1)
            })
        );
        assert_eq!(
            Version::from_parts("0.5.0", Some("rc12")),
            Version::parse("0.5.0-rc12")
        );
        assert_eq!(Version::from_parts("0.5.0", None), Version::parse("0.5.0"));
        assert_eq!(
            Version::parse("0.5.0-rc1").unwrap().to_string(),
            "0.5.0-rc1"
        );
        assert_eq!(
            Version::parse("0.5.0-rc1").unwrap().number().to_string(),
            "0.5.0"
        );
        for text in [
            "0.5.0-rc0",
            "0.5.0-rc01",
            "0.5.0-rc",
            "0.5.0-beta1",
            "0.5.0-",
            "0.5.0-rc1-rc2",
            "0.5-rc1",
            "0.5.0-RC1",
        ] {
            assert_eq!(Version::parse(text), None, "{text}");
        }
        // "version" に印を混ぜた形や，rc でない印は読まない
        assert_eq!(Version::from_parts("0.5.0-rc1", None), None);
        assert_eq!(Version::from_parts("0.5.0", Some("")), None);
        assert_eq!(Version::from_parts("0.5.0", Some("beta1")), None);
        let ordered = [
            "0.4.22",
            "0.5.0-rc1",
            "0.5.0-rc2",
            "0.5.0-rc9",
            "0.5.0-rc10",
            "0.5.0",
            "0.5.1-rc1",
            "0.5.1",
        ];
        for pair in ordered.windows(2) {
            assert_eq!(
                compare(pair[0], pair[1]),
                Some(Ordering::Less),
                "{} < {}",
                pair[0],
                pair[1]
            );
        }
    }

    #[test]
    fn 今のバージョン_cargo_の版_を読める() {
        // 読めないと，更新の確認が「今のバージョンを読めない」で止まる(apps/windows/Cargo.toml に書く形は X.Y.Z か X.Y.Z-rcN)
        let current = Version::parse(env!("CARGO_PKG_VERSION"));
        assert!(current.is_some(), "{}", env!("CARGO_PKG_VERSION"));
        assert_eq!(current.unwrap().to_string(), env!("CARGO_PKG_VERSION"));
    }

    #[test]
    fn 前の正式版からリリース候補が見える() {
        let body = release_manifest("0.5.0", Some("rc1"));
        let offer = offered(&body, "0.4.22");
        assert_eq!(offer.version.to_string(), "0.5.0-rc1");
        assert_eq!(
            offer.url,
            "https://haji.men/download/v0.5.0/Hajime-IME-0.5.0-rc1.msi"
        );
        assert_eq!(offer.file_name, "Hajime-IME-0.5.0-rc1.msi");
        // 変更点は知らせのバージョン(rc1)までの，今より新しい節だけ
        assert_eq!(
            offer.notes,
            "v0.5.0-rc1 (2027-01-01)\n【追加】\n・候補 1 (#1)"
        );
        assert_eq!(latest_version(&body), Version::parse("0.5.0-rc1"));
    }

    #[test]
    fn 同じリリース候補なら最新とする() {
        let body = release_manifest("0.5.0", Some("rc1"));
        assert_eq!(check(&body, "0.5.0-rc1", BASE, 1000), Ok(Check::UpToDate));
        assert_eq!(check(&body, "0.5.0-rc2", BASE, 1000), Ok(Check::UpToDate));
    }

    #[test]
    fn リリース候補から次の候補と正式版が見える() {
        let rc2 = release_manifest("0.5.0", Some("rc2"));
        let offer = offered(&rc2, "0.5.0-rc1");
        assert_eq!(offer.version.to_string(), "0.5.0-rc2");
        assert_eq!(
            offer.notes,
            "v0.5.0-rc2 (2027-01-10)\n【修正】\n・候補 2 (#2)"
        );
        let release = release_manifest("0.5.0", None);
        let offer = offered(&release, "0.5.0-rc1");
        assert_eq!(offer.version.to_string(), "0.5.0");
        assert_eq!(offer.file_name, "Hajime-IME-0.5.0.msi");
        assert_eq!(
            offer.notes,
            "v0.5.0 (2027-01-20)\n【修正】\n・正式版 (#3)\n\nv0.5.0-rc2 (2027-01-10)\n【修正】\n・候補 2 (#2)"
        );
    }

    #[test]
    fn 正式版からは同じ数字のリリース候補が見えない() {
        for label in ["rc1", "rc2", "rc10"] {
            let body = release_manifest("0.5.0", Some(label));
            assert_eq!(
                check(&body, "0.5.0", BASE, 1000),
                Ok(Check::UpToDate),
                "{label}"
            );
        }
        // 次の数字の候補は見える
        let next = release_manifest("0.5.1", Some("rc1"));
        assert_eq!(offered(&next, "0.5.0").version.to_string(), "0.5.1-rc1");
    }

    #[test]
    fn label_の無い_latest_json_は正式版とする() {
        let body = release_manifest("0.5.0", None);
        assert_eq!(latest_version(&body), Version::parse("0.5.0"));
        assert_eq!(offered(&body, "0.4.22").version.candidate, None);
        // null も印なしとして読む
        let null = br#"{"version":"0.5.0","label":null}"#;
        assert_eq!(latest_version(null), Version::parse("0.5.0"));
    }

    #[test]
    fn 読めない印の_latest_json_は誤りにする() {
        for label in ["", "beta1", "rc0", "rc1-x"] {
            let body = serde_json::json!({ "version": "0.5.0", "label": label }).to_string();
            assert_eq!(latest_version(body.as_bytes()), None, "{label}");
            assert_eq!(
                check(body.as_bytes(), "0.4.22", BASE, 1000),
                Err(CheckError::Malformed),
                "{label}"
            );
        }
    }

    #[test]
    fn リリース候補の配布物は数字のフォルダからだけ取る() {
        let rc1 = Version::parse("0.5.0-rc1").unwrap();
        assert_eq!(
            package_name("v0.5.0/Hajime-IME-0.5.0-rc1.msi", rc1),
            Some("Hajime-IME-0.5.0-rc1.msi")
        );
        for path in [
            "v0.5.0-rc1/Hajime-IME-0.5.0-rc1.msi",
            "v0.4.22/Hajime-IME-0.5.0-rc1.msi",
            "v0.5.1/Hajime-IME-0.5.0-rc1.msi",
            "v0.5.0/Hajime-IME-0.5.0~rc1.msi",
            "v0.5.0/rc1/Hajime-IME-0.5.0-rc1.msi",
        ] {
            assert_eq!(package_name(path, rc1), None, "{path}");
            let body = serde_json::json!({
                "version": "0.5.0", "label": "rc1",
                "files": { "windows": path }, "sha256": { "windows": DIGEST }
            })
            .to_string();
            assert_eq!(
                check(body.as_bytes(), "0.4.22", BASE, 1000),
                Err(CheckError::NoPackage(rc1)),
                "{path}"
            );
        }
    }

    /// 配布済みの 0.4.x の読み方の写し(Version::parse は X.Y.Z だけ．知らない鍵は serde が無視する．
    /// 配布物はフォルダの版が "version" と同じときだけ取る)．0.4.x のコードは変えられないので，ここで形を守る
    mod released {
        use serde::Deserialize;

        #[derive(Debug, PartialEq, Eq, PartialOrd, Ord, Clone, Copy)]
        pub struct Version(pub u32, pub u32, pub u32);

        pub fn parse(text: &str) -> Option<Version> {
            let mut parts = text.split('.');
            let mut next = || -> Option<u32> {
                let part = parts.next()?;
                if part.is_empty() || !part.bytes().all(|byte| byte.is_ascii_digit()) {
                    return None;
                }
                part.parse().ok()
            };
            let version = Version(next()?, next()?, next()?);
            parts.next().is_none().then_some(version)
        }

        #[derive(Deserialize)]
        pub struct Manifest {
            pub version: String,
            #[serde(default)]
            pub files: std::collections::BTreeMap<String, String>,
            #[serde(default)]
            pub releases: Vec<Release>,
        }

        #[derive(Deserialize)]
        pub struct Release {
            pub version: String,
        }

        pub fn package_name(path: &str, latest: Version) -> Option<&str> {
            let (folder, name) = path.split_once('/')?;
            (parse(folder.strip_prefix('v')?)? == latest && name.ends_with(".msi")).then_some(name)
        }
    }

    #[test]
    fn 配布済みの版はリリース候補の_latest_json_を_0_5_0_として読む() {
        let body = release_manifest("0.5.0", Some("rc1"));
        let manifest: released::Manifest = serde_json::from_slice(&body).unwrap();
        let latest = released::parse(&manifest.version).unwrap();
        assert_eq!(latest, released::Version(0, 5, 0));
        assert!(latest > released::parse("0.4.22").unwrap());
        assert_eq!(
            released::package_name(&manifest.files["windows"], latest),
            Some("Hajime-IME-0.5.0-rc1.msi")
        );
        // 候補の節も v0.5.0 として読める(読めない節は 0.4.x では見せない)
        let versions: Vec<_> = manifest
            .releases
            .iter()
            .filter_map(|release| released::parse(&release.version))
            .collect();
        assert_eq!(versions.len(), 4);
    }
}
