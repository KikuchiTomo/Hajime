# 探索のデータと並べ直しの重み(R-25)を取得して，大きさと SHA-256 を確かめる(tools/models/fetch_search_tables.sh の Windows 版)．
# ファイルの名前・大きさ・ハッシュ・取得元は tools/models/search-tables.tsv にある．
# 取得元がまだ無い(source が「-」)あいだは，HAJIME_SEARCH_TABLES_SOURCE に手元の置き場所を渡したときだけ写す．
#
# 使い方: tools/windows/fetch_search_tables.ps1 -Models <モデルの場所>                  取得して <モデルの場所>\hajime-search-tables に置く
#         tools/windows/fetch_search_tables.ps1 -Models <モデルの場所> -Install <入れる先>  置いたものを配布物の中へ写す
param(
    [Parameter(Mandatory = $true)][string]$Models,
    [string]$Install
)

$ErrorActionPreference = 'Stop'
$store = Join-Path $Models 'hajime-search-tables'
$rows = Get-Content -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot '..\models\search-tables.tsv') |
    Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object { , ($_ -split "`t") }
$source = ($rows | Where-Object { $_[0] -eq 'source' })[1]
$files = @($rows | Where-Object { $_[0] -ne 'source' })

function Test-Table([string]$Path, [long]$Size, [string]$Sha) {
    (Test-Path -LiteralPath $Path) -and (Get-Item -LiteralPath $Path).Length -eq $Size -and
        (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant() -eq $Sha
}

if ($Install) {
    if ($source -eq '-' -and -not (Test-Path -LiteralPath $store)) {
        Write-Host '探索のデータは入れません(取得元がまだ無く，手元にもありません)'
        return
    }
    New-Item -ItemType Directory -Force -Path $Install | Out-Null
    foreach ($file in $files) {
        $path = Join-Path $store $file[1]
        if (-not (Test-Table $path $file[2] $file[3])) { throw "探索のデータが無いか，一覧と合いません: $($file[1])" }
        Copy-Item -LiteralPath $path -Destination $Install
    }
    Write-Host "探索のデータを入れました: $Install"
    return
}

$local = $env:HAJIME_SEARCH_TABLES_SOURCE
if ($source -eq '-' -and -not $local) {
    Write-Host '探索のデータは取得しません(取得元がまだありません)'
    return
}
New-Item -ItemType Directory -Force -Path $store | Out-Null
foreach ($file in $files) {
    $path = Join-Path $store $file[1]
    if (-not (Test-Path -LiteralPath $path)) {
        $download = "$path.download"
        if ($local) { Copy-Item -LiteralPath (Join-Path $local $file[1]) -Destination $download }
        else { Invoke-WebRequest -Uri "$source/$($file[1])" -OutFile $download }
        Move-Item -Force -LiteralPath $download -Destination $path
    }
    if (-not (Test-Table $path $file[2] $file[3])) {
        Remove-Item -Force -LiteralPath $path
        throw "大きさか SHA-256 が一致しません: $($file[1])"
    }
    Write-Host "確かめました: $path"
}
