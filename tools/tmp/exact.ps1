# 一時(マージしない): exact.sh の Windows 版
$ErrorActionPreference = 'Stop'; [Console]::OutputEncoding = [Text.Encoding]::UTF8
$llama = "$env:RUNNER_TEMP\llama"; $src = "$env:RUNNER_TEMP\src"; $out = Join-Path (Get-Location) 'exact'; New-Item -ItemType Directory -Force $out | Out-Null
git init --quiet $src; git -C $src fetch --quiet --depth 1 https://github.com/KikuchiTomo/llama.cpp b3ae5413d9ed578b79a8baf2dfce4fb2212f9b15; git -C $src checkout --quiet FETCH_HEAD
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'; $vs = & $vswhere -latest -products * -property installationPath
cmd /c "`"$vs\VC\Auxiliary\Build\vcvars64.bat`" >nul && set" | ForEach-Object { if ($_ -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2]) } }
$clang = Join-Path (Split-Path (Get-Command swift).Source) 'clang.exe'
& $clang -O2 -w -I "$src\include" -I "$src\ggml\include" tools/llama/bench.c -o "$env:RUNNER_TEMP\bench.exe" "$llama\llama.lib" "$llama\ggml.lib" "$llama\ggml-base.lib"
if ($LASTEXITCODE -ne 0) { throw 'bench をビルドできませんでした' }
./tools/windows/fetch_zenzai.ps1 -Output "$env:RUNNER_TEMP\zenzai"
$cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name.Trim(); Write-Host "CPU: $cpu"
foreach ($v in 'x64', 'sse42', 'sandybridge', 'haswell', 'alderlake', 'skylakex', 'cascadelake', 'icelake', 'zen4', 'sapphirerapids') {
  $part = Join-Path $llama "ggml-cpu-$v.dll"; if (-not (Test-Path $part)) { "部品なし $v" | Tee-Object -Append "$out\exact.txt"; continue }
  $d = "$env:RUNNER_TEMP\parts\$v"; New-Item -ItemType Directory -Force $d | Out-Null
  Get-ChildItem $llama -Filter '*.dll' | Where-Object Name -notlike 'ggml-cpu-*' | Copy-Item -Destination $d; Copy-Item $part $d; Copy-Item "$env:RUNNER_TEMP\bench.exe" $d
  $env:LIBS = $d; $works = $true
  foreach ($m in 'zenz-v3.2-small', 'jinen-v2-small') { foreach ($n in 22, 60, 200) { foreach ($t in 1, 3) { if ($works) {
    $env:NAME = "Windows|$cpu|$v|$m"; $file = (Get-ChildItem -Recurse "$env:RUNNER_TEMP\zenzai" -Filter "$m-Q5_K_M.gguf" | Select-Object -First 1).FullName
    & "$d\bench.exe" $file $t 1.5 $n 2>$null | Tee-Object -Append "$out\exact.txt"; if ($LASTEXITCODE -ne 0) { $works = $false } } } } }
}
exit 0
