# 自作のかな漢字変換のエンジンの辞書(hajime-converter-dictionary．Mozc を土台にした HJCD と索引)を取得し，SHA-256 を確かめて展開する(tools/dictionary/fetch_converter_dictionary.sh の Windows 版)．
# 版とハッシュは fetch_converter_dictionary.sh と同じ値にする．
#
# 使い方: tools/dictionary/fetch_converter_dictionary.ps1 -Output <置く場所>
# 置く場所の hajime-converter-dictionary-<版>\Dictionary に展開する
param(
    [Parameter(Mandatory = $true)][string]$Output
)

$ErrorActionPreference = 'Stop'
$version = '0.7.0'
$url = "https://github.com/KikuchiTomo/Hajime/releases/download/models%2Fhajime-converter-dictionary-$version/hajime-converter-dictionary-$version.tar.gz"
$expected = 'b12d95dfd8accc72f319dbdb0938e9f70e8279af00a591ef450a815b8392e54e'
# 展開した Dictionary\SHA256SUMS の SHA-256
$manifest = '47220f5df8506bdb9c9ad631b06f473a9fc8ea4a8c18418ce132714099cf9b03'

New-Item -ItemType Directory -Force -Path $Output | Out-Null
$directory = Join-Path $Output "hajime-converter-dictionary-$version"
$sums = Join-Path $directory 'Dictionary\SHA256SUMS'
if ((Test-Path -LiteralPath $sums) -and ((Get-FileHash -Algorithm SHA256 -LiteralPath $sums).Hash.ToLowerInvariant() -eq $manifest)) {
    Write-Host "確かめました: $directory\Dictionary"
    exit 0
}
$work = Join-Path ([System.IO.Path]::GetTempPath()) ("hajime-converter-dictionary-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force -Path $work | Out-Null
try {
    $archive = Join-Path $work 'dictionary.tar.gz'
    Invoke-WebRequest -Uri $url -OutFile $archive
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "自作のエンジンの辞書の SHA-256 が一致しません: $actual" }
    # Windows 10 以降に入っている tar(bsdtar)で展開する．PATH の tar は使わない(Git for Windows の usr\bin が先にあると GNU tar が呼ばれ，
    # C:\... を接続先のホストとして読んで展開できない)
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    & $tar -xzf $archive -C $work
    if ($LASTEXITCODE -ne 0) { throw '自作のエンジンの辞書を展開できません' }
    $extracted = Join-Path $work "hajime-converter-dictionary-$version"
    $extractedSums = Join-Path $extracted 'Dictionary\SHA256SUMS'
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $extractedSums).Hash.ToLowerInvariant() -ne $manifest) { throw '自作のエンジンの辞書の一覧の SHA-256 が一致しません' }
    foreach ($line in Get-Content -Encoding UTF8 -LiteralPath $extractedSums) {
        $hash, $path = $line -split '  ', 2
        $file = Join-Path (Join-Path $extracted 'Dictionary') ($path -replace '/', '\')
        if ((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash.ToLowerInvariant() -ne $hash) { throw "自作のエンジンの辞書のファイルの SHA-256 が一覧と一致しません: $path" }
    }
    if (Test-Path $directory) { Remove-Item -Recurse -Force $directory }
    Move-Item $extracted $directory
} finally {
    if (Test-Path $work) { Remove-Item -Recurse -Force $work }
}
Write-Host "確かめました: $directory\Dictionary"
