# かな漢字変換の辞書(hajime-dictionary)を取得し，SHA-256 を確かめて展開する(tools/dictionary/fetch_dictionary.sh の Windows 版)．
# 版とハッシュは fetch_dictionary.sh・core/Sources/HajimeEngine/BundledDictionary.swift と同じ値にする．
#
# 使い方: tools/dictionary/fetch_dictionary.ps1 -Output <置く場所>
# 置く場所の hajime-dictionary-<版>\Dictionary に展開する
param(
    [Parameter(Mandatory = $true)][string]$Output
)

$ErrorActionPreference = 'Stop'
$version = '0.6.0'
$url = "https://github.com/KikuchiTomo/hajime-dictionary/releases/download/v$version/hajime-dictionary-$version.tar.gz"
$expected = 'd09f0ad7d66deb02c583927bdfb9150ad30b7b60ff921586d8334d64eb9b2a3a'
# 展開した Dictionary\SHA256SUMS の SHA-256(BundledDictionary.expectedManifestSHA256 と同じ値)
$manifest = '0e7684688257ad57d2d14ca77ab137b4b7d2e2e6b66c7a1c8c084236ae198d1c'

New-Item -ItemType Directory -Force -Path $Output | Out-Null
$directory = Join-Path $Output "hajime-dictionary-$version"
$sums = Join-Path $directory 'Dictionary\SHA256SUMS'
if ((Test-Path -LiteralPath $sums) -and ((Get-FileHash -Algorithm SHA256 -LiteralPath $sums).Hash.ToLowerInvariant() -eq $manifest)) {
    Write-Host "確かめました: $directory\Dictionary"
    exit 0
}
$work = Join-Path ([System.IO.Path]::GetTempPath()) ("hajime-dictionary-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force -Path $work | Out-Null
try {
    $archive = Join-Path $work 'dictionary.tar.gz'
    Invoke-WebRequest -Uri $url -OutFile $archive
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "辞書の SHA-256 が一致しません: $actual" }
    # Windows 10 以降に入っている tar(bsdtar)で展開する．PATH の tar は使わない(Git for Windows の usr\bin が先にあると GNU tar が呼ばれ，
    # C:\... を接続先のホストとして読んで展開できない)
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    & $tar -xzf $archive -C $work
    if ($LASTEXITCODE -ne 0) { throw '辞書を展開できません' }
    $extracted = Join-Path $work "hajime-dictionary-$version"
    $extractedSums = Join-Path $extracted 'Dictionary\SHA256SUMS'
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $extractedSums).Hash.ToLowerInvariant() -ne $manifest) { throw '辞書の一覧の SHA-256 が一致しません' }
    # 辞書には [0022].louds のように角かっこを含む名前のファイルがある．-Path はワイルドカードとして読むので，-LiteralPath で開く
    foreach ($line in Get-Content -Encoding UTF8 -LiteralPath $extractedSums) {
        $hash, $path = $line -split '  ', 2
        $file = Join-Path (Join-Path $extracted 'Dictionary') ($path -replace '/', '\')
        if ((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash.ToLowerInvariant() -ne $hash) { throw "辞書のファイルの SHA-256 が一覧と一致しません: $path" }
    }
    if (Test-Path $directory) { Remove-Item -Recurse -Force $directory }
    Move-Item $extracted $directory
} finally {
    if (Test-Path $work) { Remove-Item -Recurse -Force $work }
}
Write-Host "確かめました: $directory\Dictionary"
