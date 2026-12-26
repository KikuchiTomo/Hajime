# Zenzai モデルと Jinen モデル(それぞれ small と xsmall)と自前のモデル nihongoKit と文字 n-gram の言語モデルを取得し，SHA-256 を確かめる(tools/models/fetch_zenzai.sh の Windows 版)．
# 取得元とハッシュは fetch_zenzai.sh・core/Sources/HajimeEngine/ZenzaiModel.swift(nihongoKit も)・JinenModel.swift・LanguageModelFile.swift と同じ値にする．
#
# 使い方: tools/windows/fetch_zenzai.ps1 -Output <置く場所> [-SkipAIModels]
#   -SkipAIModels  AI のモデル(Zenzai・Jinen・nihongoKit)は取らず，言語モデルと探索のデータだけを取る(自作のエンジンだけの試し版)
param(
    [Parameter(Mandatory = $true)][string]$Output,
    [switch]$SkipAIModels
)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $Output | Out-Null

# 1 つのモデルを取って確かめる．Hugging Face(コミットを固定)から取れないときは，同じファイルを置いた GitHub の Releases から取る．
# 予備の取得元が空なら，取れなかった時点で終わる
function Get-Model([string]$File, [string]$Url, [string]$Mirror, [string]$Expected) {
    $destination = Join-Path $Output $File
    if (-not (Test-Path $destination)) {
        $download = "$destination.download"
        try {
            Invoke-WebRequest -Uri $Url -OutFile $download
        } catch {
            if (-not $Mirror) { throw }
            Write-Host "Hugging Face から取れなかったので，予備の取得元から取ります: $File"
            Invoke-WebRequest -Uri $Mirror -OutFile $download
        }
        Move-Item -Force $download $destination
    }
    $actual = (Get-FileHash -Algorithm SHA256 -Path $destination).Hash.ToLowerInvariant()
    if ($actual -ne $Expected) {
        Remove-Item -Force $destination
        throw "モデルの SHA-256 が一致しません: $File $actual"
    }
    Write-Host "確かめました: $destination"
}

if (-not $SkipAIModels) {
    # Miwa-Keita/zenz-v3.2-small-gguf(Apache-2.0．今のモデルカードは CC BY-SA 4.0)
    Get-Model 'zenz-v3.2-small-Q5_K_M.gguf' `
        'https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf/resolve/c67e03e07d215c869f591b274c1631170d3e11fe/ggml-model-Q5_K_M.gguf' `
        'https://github.com/KikuchiTomo/Hajime/releases/download/models%2Fzenz-v3.2-small-c67e03e/zenz-v3.2-small-Q5_K_M.gguf' `
        '29c223d4c23327b80fd13ebb5ab2555057a46317997d5da391584ffbef0db673'
    # Miwa-Keita/zenz-v3.2-xsmall-gguf(Apache-2.0．今のモデルカードは CC BY-SA 4.0)．設定の「Zenzai モデル」で速さを優先するときと併用するときに使う
    Get-Model 'zenz-v3.2-xsmall-Q5_K_M.gguf' `
        'https://huggingface.co/Miwa-Keita/zenz-v3.2-xsmall-gguf/resolve/4f5423f0fad41a73b1242eb96fe5c12ae4fdca83/ggml-model-Q5_K_M.gguf' `
        'https://github.com/KikuchiTomo/Hajime/releases/download/models%2Fzenz-v3.2-xsmall-4f5423f/zenz-v3.2-xsmall-Q5_K_M.gguf' `
        '00c64b3d318045a708d0cad5434faccab10f5481a49e6362864551fd0995fa58'
    # togatogah/jinen-v2-small.gguf(CC BY-SA 4.0．国立国会図書館の書誌データを加工して作られている．THIRD_PARTY_NOTICES.md)．合議に使う
    Get-Model 'jinen-v2-small-Q5_K_M.gguf' `
        'https://huggingface.co/togatogah/jinen-v2-small.gguf/resolve/3461d0573ab447985badde3174165b967d06076c/jinen-v2-small-Q5_K_M.gguf' `
        'https://github.com/KikuchiTomo/Hajime/releases/download/models%2Fjinen-v2-small-3461d05/jinen-v2-small-Q5_K_M.gguf' `
        '80482707513d6b67dafc31774371cf95d765542abf8d74eebf5f32f92d788bd3'
    # togatogah/jinen-v2-xsmall.gguf(CC BY-SA 4.0)．合議で，遅い環境(GPU の無い PC)に使う
    Get-Model 'jinen-v2-xsmall-Q5_K_M.gguf' `
        'https://huggingface.co/togatogah/jinen-v2-xsmall.gguf/resolve/3910fd01bf4ba86eca89617f18db9b0c1c5b2283/jinen-v2-xsmall-Q5_K_M.gguf' `
        'https://github.com/KikuchiTomo/Hajime/releases/download/models%2Fjinen-v2-xsmall-3910fd0/jinen-v2-xsmall-Q5_K_M.gguf' `
        '24ff3af5db712fbbb4aa9254ee28ec4d731207134471ab68b06c1828726284c2'
    # 自前のモデル nihongoKit(Hajime IME のために一から学習した，かな漢字変換の文字ごとのモデル．THIRD_PARTY_NOTICES.md)．
    # Zenzai を使わない変換で，古典エンジンの上位の候補を選び直す(仲裁役)．Hajime の Releases にだけ置くので，予備の取得元は無い
    Get-Model 'nihongoKit-matsu-ema48000-Q4_K_M.gguf' `
        'https://github.com/KikuchiTomo/Hajime/releases/download/models%2FnihongoKit-matsu-ema48000/nihongoKit-matsu-ema48000-Q4_K_M.gguf' `
        '' `
        '7ab14ebbaa3bb5fbfc960d03890e2d66cab80a66ca76471d1ab11ba12e6a276f'
}
# 文字 n-gram の言語モデル(CC BY-SA 4.0．日本語版 Wikipedia と Tatoeba の文の統計から作った．THIRD_PARTY_NOTICES.md)．
# Zenzai を使わない変換の並べ直しに使う(R-25)．KikuchiTomo/hajime-dictionary の Releases にだけ置いてあるので，予備の取得元は無い
Get-Model 'hajime-language-model-0.1.0.bin' `
    'https://github.com/KikuchiTomo/hajime-dictionary/releases/download/language-model-v0.1.0/hajime-language-model-0.1.0.bin' `
    '' `
    '4e0aca9402bd88ca9b0df4e1c4bbeaa72197327eb8018f68ac04a1ca9e0e9874'
# 探索のデータと並べ直しの重み(取得元とハッシュは tools/models/search-tables.tsv)
& (Join-Path $PSScriptRoot 'fetch_search_tables.ps1') -Models $Output
