# 自前のモデル nihongoKit と探索のデータを取得し，SHA-256 を確かめる(tools/models/fetch_models.sh の Windows 版)．
# 取得元とハッシュは fetch_models.sh・core/Sources/HajimeEngine/NihongoKitModel.swift と同じ値にする．
#
# 使い方: tools/windows/fetch_models.ps1 -Output <置く場所>
param(
    [Parameter(Mandatory = $true)][string]$Output
)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $Output | Out-Null

# 1 つのモデルを取って確かめる．取得元から取れないときは，予備の取得元から取る．
# 予備の取得元が空なら，取れなかった時点で終わる
function Get-Model([string]$File, [string]$Url, [string]$Mirror, [string]$Expected) {
    $destination = Join-Path $Output $File
    if (-not (Test-Path $destination)) {
        $download = "$destination.download"
        try {
            Invoke-WebRequest -Uri $Url -OutFile $download
        } catch {
            if (-not $Mirror) { throw }
            Write-Host "取得元から取れなかったので，予備の取得元から取ります: $File"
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

# 自前のモデル nihongoKit(Hajime IME のために一から学習した，かな漢字変換の文字ごとのモデル．THIRD_PARTY_NOTICES.md)．
# 自作の推論エンジンで動かし，変換の候補を選び直す．Hajime の Releases にだけ置くので，予備の取得元は無い
Get-Model 'nihongoKit-matsu-mv6e-Q4_K_M.gguf' `
    'https://github.com/KikuchiTomo/Hajime/releases/download/models%2FnihongoKit-matsu-mv6e/nihongoKit-matsu-mv6e-Q4_K_M.gguf' `
    '' `
    '05574a37e6bba7a2723d01c360234384b018d7d77d81a2ad480220598077773d'
# 探索のデータと並べ直しの重み(取得元とハッシュは tools/models/search-tables.tsv)
& (Join-Path $PSScriptRoot 'fetch_search_tables.ps1') -Models $Output
