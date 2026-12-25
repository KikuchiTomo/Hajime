//! アプリのアイコンとバージョンの情報(製品名)をリソースに入れる

include!("../../build/icon_resource.rs");

fn main() {
    embed_resources("bins", "hajime-ime.exe");
}
