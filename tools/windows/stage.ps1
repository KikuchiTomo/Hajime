# 配布するファイルを，インストール先と同じ形に集める(core の InstallationLayout・apps/windows/crates/ipc/src/installation.rs と同じ決まり)．
#   hajime-settings.exe・ライセンスの表示   インストール先の直下(ピン留めと，動いているアプリが読み込んだ古い版の DLL が，この場所の設定の画面を使う)
#   hajime_tsf.dll・x86\hajime_tsf.dll      インストーラーが tsf\<版>\ に置く
#   hajime_installer_actions.dll           インストーラーの中だけに入れ，PC には置かない
#   bin\hajime-ime.exe                     コマンドの入り口．インストーラーが PATH に入れるのは，この場所だけ(apps/windows/crates/command)
#   app\<版>\                              エンジン・候補ウィンドウ・コマンドの本体・それが使う DLL と小さいデータ
#   data\<種類>-<中身のハッシュ>\          モデルと辞書．中身が同じなら，版が変わっても同じ場所になり，更新で置き直さない
# 更新のあいだも古いエンジンが動き続けられるよう，古い版と新しい版で，使っているファイルの場所が重ならないようにする
param(
    [Parameter(Mandatory = $true)][string]$Output,
    # tools/windows/build_llama.ps1 でビルドした llama.cpp の場所(-OwnEngine のときは要らない)
    [string]$Llama,
    # tools/windows/fetch_zenzai.ps1 でモデル(Zenzai・jinen・nihongoKit)と言語モデルを置いた場所
    [Parameter(Mandatory = $true)][string]$Zenzai,
    # tools/dictionary/fetch_dictionary.ps1 で展開した hajime-dictionary-<版> の場所
    [Parameter(Mandatory = $true)][string]$Dictionary,
    # 自作のかな漢字変換のエンジンだけの形(試し版)．llama.cpp と AI のモデルを入れず，辞書に -ConverterDictionary の HJCD を足す
    [switch]$OwnEngine,
    # tools/dictionary/fetch_converter_dictionary.ps1 で展開した dictionary.hjcd の場所
    [string]$ConverterDictionary
)

$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$rust = Join-Path $root 'apps\windows\target'
$swift = Join-Path $root 'core\.build\x86_64-unknown-windows-msvc\release'

New-Item -ItemType Directory -Force -Path $Output | Out-Null
$Output = (Resolve-Path -LiteralPath $Output).Path
New-Item -ItemType Directory -Force -Path (Join-Path $Output 'x86') | Out-Null
$manifest = Get-Content -Raw -Encoding utf8 (Join-Path $root 'apps\windows\Cargo.toml')
# 版ごとのフォルダの名前はバージョンの全体(リリース候補なら 0.5.0-rc1)．設定の画面(CARGO_PKG_VERSION)とインストーラーの ReleaseVersion と同じ
if ($manifest -notmatch '(?ms)^\[workspace\.package\].*?^version = "(\d+\.\d+\.\d+(?:-rc[1-9]\d*)?)"') { throw 'apps/windows/Cargo.toml のバージョンが読めません' }
$version = $Matches[1]
$app = Join-Path $Output "app\$version"
$data = Join-Path $Output 'data'
New-Item -ItemType Directory -Force -Path $app, $data, (Join-Path $Output 'bin') | Out-Null

Copy-Item (Join-Path $rust 'release\hajime_tsf.dll') $Output
Copy-Item (Join-Path $rust 'release\hajime_installer_actions.dll') $Output
# エンジンと候補ウィンドウは，ビルドしたときと違う名前にする．v0.4.4 までのインストーラーは，更新で外されるときに
# hajime-engine-host.exe と hajime-candidate-ui.exe を名前で止める(配布済みで直せない)．同じ名前だと，切り替えたばかりの新しいエンジンが止められる
Copy-Item (Join-Path $rust 'release\hajime-candidate-ui.exe') (Join-Path $app 'hajime-candidates.exe')
Copy-Item (Join-Path $rust 'release\hajime-settings.exe') $Output
Copy-Item (Join-Path $rust 'i686-pc-windows-msvc\release\hajime_tsf.dll') (Join-Path $Output 'x86')
Copy-Item (Join-Path $rust 'release\hajime-ime.exe') (Join-Path $Output 'bin')

Copy-Item (Join-Path $swift 'hajime-engine-host.exe') (Join-Path $app 'hajime-engine.exe')
Copy-Item (Join-Path $swift 'hajime-ime.exe') $app
# エンジンとコマンドが答えるバージョン(core の InstallationLayout.version)
[IO.File]::WriteAllText((Join-Path $app 'version.txt'), "$version`n")
Get-ChildItem -Path $swift -File -Filter '*.dll' | Copy-Item -Destination $app
Get-ChildItem -Path $swift -Directory -Filter '*.resources' | Copy-Item -Destination $app -Recurse

$runtime = Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA 'Programs\Swift\Runtimes') -Directory | Sort-Object Name | Select-Object -Last 1
if (-not $runtime) { throw 'Swift のランタイムが見つかりません' }
Get-ChildItem -Path (Join-Path $runtime.FullName 'usr\bin') -Filter '*.dll' | Copy-Item -Destination $app

if (-not $OwnEngine) {
    # Zenzai が使う llama.cpp の DLL と，確かめ済みのモデル(エンジンは Zenzai\ から読み，ハッシュを確かめ直す)．
    # CPU の命令ごとの ggml-cpu-*.dll は，エンジンが llama.dll と同じ場所から合うものを選んで読む
    foreach ($file in @('llama.dll', 'ggml.dll', 'ggml-base.dll')) {
        Copy-Item (Join-Path $Llama $file) $app
    }
    Get-ChildItem -Path $Llama -File -Filter 'ggml-cpu-*.dll' | Copy-Item -Destination $app
    New-Item -ItemType Directory -Force -Path (Join-Path $app 'Zenzai') | Out-Null
    Copy-Item (Join-Path $Zenzai 'zenz-v3.2-small-Q5_K_M.gguf') (Join-Path $app 'Zenzai')
    Copy-Item (Join-Path $Zenzai 'zenz-v3.2-xsmall-Q5_K_M.gguf') (Join-Path $app 'Zenzai')
    # 合議(ADR 0016 の案 2)に使う Jinen モデル(エンジンは Jinen\ から読み，ハッシュを確かめ直す)．CC BY-SA 4.0(THIRD_PARTY_NOTICES.md)
    New-Item -ItemType Directory -Force -Path (Join-Path $app 'Jinen') | Out-Null
    Copy-Item (Join-Path $Zenzai 'jinen-v2-small-Q5_K_M.gguf') (Join-Path $app 'Jinen')
    Copy-Item (Join-Path $Zenzai 'jinen-v2-xsmall-Q5_K_M.gguf') (Join-Path $app 'Jinen')
    # 自前のモデル nihongoKit(エンジンは NihongoKit\ から読み，ハッシュを確かめ直す)．THIRD_PARTY_NOTICES.md
    New-Item -ItemType Directory -Force -Path (Join-Path $app 'NihongoKit') | Out-Null
    Copy-Item (Join-Path $Zenzai 'nihongoKit-matsu-ema48000-Q4_K_M.gguf') (Join-Path $app 'NihongoKit')
}
# 文字 n-gram の言語モデル(エンジンは LanguageModel\ から読み，ハッシュを確かめ直す)．CC BY-SA 4.0(THIRD_PARTY_NOTICES.md)
New-Item -ItemType Directory -Force -Path (Join-Path $app 'LanguageModel') | Out-Null
Copy-Item (Join-Path $Zenzai 'hajime-language-model-0.1.0.bin') (Join-Path $app 'LanguageModel')
# 探索のデータと並べ直しの重み(エンジンは SearchTables\ から読み，ハッシュを確かめ直す)．CC BY-SA 4.0(THIRD_PARTY_NOTICES.md)
& (Join-Path $PSScriptRoot 'fetch_search_tables.ps1') -Models $Zenzai -Install (Join-Path $app 'SearchTables')

# かな漢字変換の辞書(エンジンは Dictionary\ から読み，ファイルごとのハッシュを確かめ直す)と，辞書のライセンスの表示
# 場所や名前に角かっこがあってもワイルドカードとして読まないよう，-LiteralPath で写す
Copy-Item -LiteralPath (Join-Path $Dictionary 'Dictionary') -Destination (Join-Path $app 'Dictionary') -Recurse -Force
# 自作のかな漢字変換のエンジンの辞書(同梱の辞書と同じ中身を詰め直したもの)
if ($OwnEngine) {
    if (-not $ConverterDictionary) { throw '-OwnEngine には -ConverterDictionary が要ります' }
    Copy-Item -LiteralPath $ConverterDictionary -Destination (Join-Path $app 'Dictionary\dictionary.hjcd')
}

Copy-Item (Join-Path $root 'data\postal\postal-codes.tsv') $app
Copy-Item (Join-Path $root 'data\thesaurus\wordnet-ja.tsv') $app
Copy-Item (Join-Path $root 'data\usage\usage_dict.txt') $app
Copy-Item (Join-Path $root 'data\usage\usage_dict_extra.tsv') $app
Copy-Item (Join-Path $root 'data\usage\usage_dict_words.tsv') $app
Copy-Item (Join-Path $root 'data\english\english-terms.txt') $app
Copy-Item (Join-Path $root 'data\english\english-words.txt') $app
Copy-Item (Join-Path $root 'data\english\word-counts.txt') $app
Copy-Item (Join-Path $root 'data\palette\palette.tsv') $app
Copy-Item (Join-Path $root 'data\palette\emoji-synonyms.tsv') $app
Copy-Item (Join-Path $root 'data\palette\kanji.tsv') $app
# 候補ウィンドウの既定の書体(Kiwi Maru．SIL OFL 1.1)．候補ウィンドウと設定の画面が fonts\ から読む
Copy-Item (Join-Path $root 'data\fonts') (Join-Path $app 'fonts') -Recurse -Force
Copy-Item (Join-Path $root 'LICENSE') (Join-Path $Output 'LICENSE.txt')
Copy-Item (Join-Path $root 'THIRD_PARTY_NOTICES.md') (Join-Path $Output 'THIRD_PARTY_NOTICES.md')
Copy-Item (Join-Path $root 'LICENSES') (Join-Path $Output 'LICENSES') -Recurse -Force
New-Item -ItemType Directory -Force -Path (Join-Path $Output 'LICENSES\hajime-dictionary') | Out-Null
Copy-Item (Join-Path $Dictionary 'NOTICE.md') (Join-Path $Output 'LICENSES\hajime-dictionary')
Copy-Item (Join-Path $Dictionary 'LICENSES\*') (Join-Path $Output 'LICENSES\hajime-dictionary')

# モデルと辞書を，中身のハッシュを名前に付けたフォルダへ移し，どの種類がどのフォルダかをエンジンの隣に書く．
# ハッシュは，中のファイルの相対の場所と中身から求める(1 つでも変われば別のフォルダになる)
$kinds = if ($OwnEngine) { @('Dictionary', 'LanguageModel', 'SearchTables') } else { @('Dictionary', 'Zenzai', 'Jinen', 'NihongoKit', 'LanguageModel', 'SearchTables') }
$folders = foreach ($name in $kinds) {
    $source = Join-Path $app $name
    $lines = Get-ChildItem -LiteralPath $source -Recurse -File | ForEach-Object {
        $path = $_.FullName.Substring($source.Length).TrimStart('\').Replace('\', '/')
        "$path $((Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash)"
    }
    if (-not $lines) { throw "$name の中身がありません" }
    $sorted = [string[]]@($lines)
    [Array]::Sort($sorted, [StringComparer]::Ordinal)
    $digest = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes(($sorted -join "`n")))
    $folder = "$name-$(([BitConverter]::ToString($digest, 0, 8) -replace '-').ToLowerInvariant())"
    Move-Item -LiteralPath $source -Destination (Join-Path $data $folder)
    "$name=$folder"
}
[IO.File]::WriteAllLines((Join-Path $app 'data-folders.txt'), [string[]]$folders)

$required = @('hajime_tsf.dll', 'x86\hajime_tsf.dll', 'hajime_installer_actions.dll', 'hajime-settings.exe', 'bin\hajime-ime.exe', 'LICENSES\Apache-2.0.txt',
    'LICENSES\hajime-dictionary\NOTICE.md', 'LICENSES\hajime-dictionary\Mozc-LICENSE.txt', 'LICENSES\hajime-dictionary\mozcdic-ut-LICENSE.txt', 'LICENSES\OFL-1.1-KiwiMaru.txt')
$required += @('hajime-engine.exe', 'hajime-candidates.exe', 'hajime-ime.exe', 'version.txt', 'data-folders.txt', 'postal-codes.tsv', 'wordnet-ja.tsv', 'usage_dict.txt', 'usage_dict_extra.tsv', 'usage_dict_words.tsv',
    'english-terms.txt', 'english-words.txt', 'word-counts.txt', 'palette.tsv', 'emoji-synonyms.tsv', 'kanji.tsv',
    'fonts\KiwiMaru-Regular.ttf', 'fonts\KiwiMaru-Medium.ttf') | ForEach-Object { "app\$(Split-Path $app -Leaf)\$_" }
$required += @('LanguageModel-*\hajime-language-model-0.1.0.bin', 'Dictionary-*\SHA256SUMS', 'Dictionary-*\dictionary.pack') | ForEach-Object { "data\$_" }
if ($OwnEngine) {
    $required += @('data\Dictionary-*\dictionary.hjcd')
} else {
    $required += @('llama.dll', 'ggml.dll', 'ggml-base.dll', 'ggml-cpu-x64.dll', 'ggml-cpu-sandybridge.dll', 'ggml-cpu-haswell.dll') | ForEach-Object { "app\$(Split-Path $app -Leaf)\$_" }
    $required += @('Zenzai-*\zenz-v3.2-small-Q5_K_M.gguf', 'Zenzai-*\zenz-v3.2-xsmall-Q5_K_M.gguf', 'Jinen-*\jinen-v2-small-Q5_K_M.gguf', 'Jinen-*\jinen-v2-xsmall-Q5_K_M.gguf',
        'NihongoKit-*\nihongoKit-matsu-ema48000-Q4_K_M.gguf') | ForEach-Object { "data\$_" }
}
foreach ($file in $required) {
    if (-not (Test-Path (Join-Path $Output $file))) { throw "$file がありません" }
}
Write-Host "ok: $Output に集めました"
