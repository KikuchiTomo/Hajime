//! 共通コントロールのバージョン 6 を使う(ダークの見た目・入力欄の案内の文字・部品を自分で描く知らせに要る)．
//! マニフェストを実行ファイルに埋め込む．アプリのアイコン(タスクバーとタイトルバー)とバージョンの情報(製品名)もリソースに入れる

include!("../../build/icon_resource.rs");

fn main() {
    embed_resources("bins", "hajime-settings.exe");
    let windows = std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows");
    let msvc = std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc");
    // テストの実行ファイルにも同じマニフェストを入れる(入力欄のテストが，バージョン 6 の関数を使う)
    if windows && msvc {
        println!("cargo:rustc-link-arg=/MANIFEST:EMBED");
        // 対応する Windows の宣言(子のウィンドウの WS_EX_LAYERED に要る．hajime-settings.manifest)
        let manifest =
            std::path::Path::new(&std::env::var("CARGO_MANIFEST_DIR").unwrap_or_default())
                .join("hajime-settings.manifest");
        println!("cargo:rerun-if-changed={}", manifest.display());
        println!("cargo:rustc-link-arg=/MANIFESTINPUT:{}", manifest.display());
        println!(
            "cargo:rustc-link-arg=/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"
        );
    }
}
