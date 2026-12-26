# 自作のかな漢字変換のエンジンの辞書(HJCD)を取得し，SHA-256 を確かめて展開する(tools/dictionary/fetch_converter_dictionary.sh の Windows 版)．
# 版とハッシュは fetch_converter_dictionary.sh と同じ値にする．
#
# 使い方: tools/dictionary/fetch_converter_dictionary.ps1 -Output <置く場所>
# 置く場所の hajime-converter-dictionary-<版>\dictionary.hjcd に展開する
param(
    [Parameter(Mandatory = $true)][string]$Output
)

$ErrorActionPreference = 'Stop'
$version = '0.6.2'
$url = "https://github.com/KikuchiTomo/Hajime/releases/download/models%2Fhajime-converter-dictionary-$version-hjcd2/hajime-converter-dictionary-$version.tar.gz"
$expected = 'bb543bfca2455ed05548778df2b9ced43760b06e9ef8caa84bdaae7779682fa7'
# 展開した dictionary.hjcd の SHA-256
$dictionary = '8689ca05ef638b29e7132e4dd632d881d8274fee5836fe47315aaf967093950a'

New-Item -ItemType Directory -Force -Path $Output | Out-Null
$directory = Join-Path $Output "hajime-converter-dictionary-$version"
$file = Join-Path $directory 'dictionary.hjcd'
if ((Test-Path -LiteralPath $file) -and ((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash.ToLowerInvariant() -eq $dictionary)) {
    Write-Host "確かめました: $file"
    exit 0
}
$work = Join-Path ([System.IO.Path]::GetTempPath()) ("hajime-converter-dictionary-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force -Path $work | Out-Null
try {
    $archive = Join-Path $work 'dictionary.tar.gz'
    Invoke-WebRequest -Uri $url -OutFile $archive
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "自作のエンジンの辞書の SHA-256 が一致しません: $actual" }
    # Windows に入っている tar(bsdtar)で展開する(fetch_dictionary.ps1 と同じ理由で PATH の tar は使わない)
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    & $tar -xzf $archive -C $work
    if ($LASTEXITCODE -ne 0) { throw '自作のエンジンの辞書を展開できません' }
    $extracted = Join-Path $work "hajime-converter-dictionary-$version"
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $extracted 'dictionary.hjcd')).Hash.ToLowerInvariant() -ne $dictionary) {
        throw '自作のエンジンの辞書(dictionary.hjcd)の SHA-256 が一致しません'
    }
    if (Test-Path $directory) { Remove-Item -Recurse -Force $directory }
    Move-Item $extracted $directory
} finally {
    if (Test-Path $work) { Remove-Item -Recurse -Force $work }
}
Write-Host "確かめました: $file"
