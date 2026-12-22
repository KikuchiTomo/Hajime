# 変換中でないときの矢印の速さを，同じ機械で，DLL を替えながら順に測る．-Dll は「名前=フォルダ」の並び
param([string]$Program, [string[]]$Dll, [int]$Rounds = 10)
$folder = (Get-ChildItem "$env:ProgramFiles\Hajime\tsf" -Directory | Where-Object Name -match '^\d' | Select-Object -First 1).FullName
foreach ($round in 1..$Rounds) {
  # 順番の影響を消すため，回ごとに始める DLL をずらす
  foreach ($k in 0..($Dll.Count - 1)) {
    $name, $path = $Dll[($k + $round) % $Dll.Count] -split '=', 2
    Rename-Item "$folder\hajime_tsf.dll" ("old-" + [guid]::NewGuid() + ".dll"); Copy-Item $path "$folder\hajime_tsf.dll"
    foreach ($mode in 'idle-on', 'idle-off') {
      $line = @(& $Program $mode) -match '^まとめ'
      Write-Host "矢印`t$round`t$name`t$line"
    }
  }
}
