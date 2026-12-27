# インストーラーの上書き(アップデート)を，小さい見本の中身で通しで確かめる．この PC に実際に入れて消すので，CI か，使い捨ての環境で動かす．
#   - 上書きのあいだにエンジンがいなくなる時間．見本のエンジンはすぐに起動するので，インストーラーの並びだけの時間になる
#   - 古い版(v0.4.4 のインストーラーの定義)と，1 つ前の版のどちらからでも，新しいエンジンが止められずに残ること
#   - 中身の同じ辞書は置き直されず，変わった辞書の古いフォルダは消えること．何度上書きしても消し残りが積もらないこと
#   - 置いている途中で失敗したら，古い版が一度も止まらず，そのまま使えること
#   - DLL の登録のあと・エンジンの切り替えのあと・古い版を消したあとのどこで失敗しても，エンジンも，DLL とその登録も，前の版に戻ること
#   - 前の版の DLL が無くなり，登録の先も無い DLL になった PC(前の版のインストーラーが途中で失敗すると，こうなる)でも，
#     上書きで元どおりになり，削除もできること
#   - 止めたエンジンがすぐには消え終わらず，前の版のエンジンが 1 度で始まらなくても，前の版に戻ること
#   - コマンドの入り口(bin)が，上書きを重ねても PATH に 1 つだけ入り，削除で PATH が元に戻ること
#   - 削除で，何も残らないこと
#   - アプリの「更新を確認」から入れたとき，尋ねずに PC を再起動せず，入れ終えてから，再起動するかを尋ねるアプリが 1 度だけ起動すること
#     (尋ねずに再起動すると，この試験の機械ごと消える)
#
# 使い方(管理者の PowerShell): tools/windows/check_upgrade.ps1 -Tsf <hajime_tsf.dll> -Tsf32 <32 ビットの hajime_tsf.dll> -OldTsf <v0.4.4 の hajime_tsf.dll> -OldTsf32 <32 ビット> -Actions <hajime_installer_actions.dll> -Work <作業フォルダ>
#   wix(dotnet tool)と，タグ v0.4.4 を取得したリポジトリが要る
param(
    [Parameter(Mandatory = $true)][string]$Tsf,
    [Parameter(Mandatory = $true)][string]$Tsf32,
    # 古い版の定義は，古い版の DLL が公開する関数を呼ぶ．今の DLL を入れると，関数が無くて止まる
    [Parameter(Mandatory = $true)][string]$OldTsf,
    [Parameter(Mandatory = $true)][string]$OldTsf32,
    [Parameter(Mandatory = $true)][string]$Actions,
    [Parameter(Mandatory = $true)][string]$Work,
    # 切り替えでエンジンがいない時間の上限(ミリ秒)
    [int]$MaximumGap = 5000
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$install = Join-Path $env:ProgramFiles 'Hajime'
if (Test-Path $install) { throw "$install があります．Hajime IME の入っていない環境で動かしてください" }
$Tsf = (Resolve-Path $Tsf).Path
$Tsf32 = (Resolve-Path $Tsf32).Path
$OldTsf = (Resolve-Path $OldTsf).Path
$Actions = (Resolve-Path $Actions).Path
$OldTsf32 = (Resolve-Path $OldTsf32).Path
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$Work = (Resolve-Path $Work).Path
$engines = @('hajime-engine', 'hajime-engine-host')

# 入れる前の，PC 全体の PATH
$pathBefore = [Environment]::GetEnvironmentVariable('PATH', 'Machine')

function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "だめ: $Message" }
    Write-Host "ok: $Message"
}

# 見本のエンジン．本物と同じく，利用者ごとに 1 つだけ動く(パイプの代わりに名前付きの Mutex)
$source = Join-Path $Work 'engine.cs'
$saved = Join-Path $Work 'saved.txt'
$asked = Join-Path $Work 'asked.txt'
$code = @'
using System; using System.IO; using System.Threading;
static class Program {
    const string ExitName = "Local\\hajime-check-upgrade-exit";
    const string Saved = "SAVED_PATH";
    const string Asked = "ASKED_PATH";
    static int Main(string[] arguments) {
        string first = arguments.Length > 0 ? arguments[0] : "";
        if (first == "--verify-installation") {
            File.WriteAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "verification-record.json"), "{}");
            return 0;
        }
        // 設定の画面のアプリとして，再起動するかを尋ねる代わりに，自分の場所を 1 行残す
        if (first == "--updated") {
            File.AppendAllText(Asked, System.Reflection.Assembly.GetExecutingAssembly().Location + "\r\n");
            return 0;
        }
        // 終わるように頼む．頼まれたエンジンは，書き出したしるしに，自分の場所を 1 行残して終わる
        if (first == "--stop-running") {
            EventWaitHandle request;
            if (!EventWaitHandle.TryOpenExisting(ExitName, out request)) return 2;
            request.Set();
            using (var running = new Mutex(false, "Local\\hajime-check-upgrade")) {
                try { if (!running.WaitOne(4000)) return 1; } catch (AbandonedMutexException) { }
                running.ReleaseMutex();
            }
            return 0;
        }
        using (var only = new Mutex(false, "Local\\hajime-check-upgrade")) {
            bool taken;
            try { taken = only.WaitOne(first == "--wait-for-previous" ? 15000 : 0); } catch (AbandonedMutexException) { taken = true; }
            if (!taken) return 0;
            string self = System.Reflection.Assembly.GetExecutingAssembly().Location;
            // 古い版(hajime-engine-host.exe)は頼みを受けない．候補ウィンドウと設定の画面も，この見本を使う
            if (Path.GetFileName(self) != "hajime-engine.exe") Thread.Sleep(Timeout.Infinite);
            using (var request = new EventWaitHandle(false, EventResetMode.AutoReset, ExitName)) request.WaitOne();
            File.AppendAllText(Saved, self + "\r\n");
        }
        return 0;
    }
}
'@.Replace('SAVED_PATH', $saved.Replace('\', '\\')).Replace('ASKED_PATH', $asked.Replace('\', '\\'))
Set-Content -Encoding utf8 -Path $source -Value $code
$engine = Join-Path $Work 'engine.exe'
& "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe "/out:$engine" $source
if ($LASTEXITCODE -ne 0) { throw '見本のエンジンを作れませんでした' }

function New-Msi([string]$Definition, [string]$Version, [string]$Stage) {
    $msi = Join-Path $Work "$Version.msi"
    wix build $Definition -arch x64 -wx -d "Version=$Version" -d "StageDir=$Stage" -intermediateFolder (Join-Path $Work "obj-$Version") -o $msi | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Version のインストーラーを作れませんでした" }
    $msi
}

function New-File([string]$Path, [string]$Text) {
    New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
    [IO.File]::WriteAllText($Path, $Text)
}

# 決まった場所で必ず失敗するようにした定義．Registered: DLL の登録のあと，Switched: エンジンの切り替えのあと，Removed: 古い版を消したあと
function Add-Failure([string]$Definition, [string]$Version, [string]$Place) {
    $kind, $after = @{ Registered = @('deferred', 'Register32'); Switched = @('immediate', 'SwitchStart'); Removed = @('deferred', 'Reregister32') }[$Place]
    $action = "<CustomAction Id=`"Fail`" Directory=`"INSTALLFOLDER`" ExeCommand=`"&quot;[System64Folder]cmd.exe&quot; /d /c exit 1`" Execute=`"$kind`" Return=`"check`" />"
    $text = [IO.File]::ReadAllText($Definition).Replace('<InstallExecuteSequence>', "$action<InstallExecuteSequence><Custom Action=`"Fail`" After=`"$after`" Condition=`"NOT REMOVE`" />")
    $path = Join-Path $Work "fail-$Version.wxs"
    [IO.File]::WriteAllText($path, $text)
    $path
}

# v0.4.4 と同じ置き方・同じ定義
function New-OldPackage([string]$Version, [string]$Fail) {
    $stage = Join-Path $Work "stage-$Version"
    New-File "$stage\Dictionary\a.louds" 'old'
    New-File "$stage\LICENSE.txt" 'license'
    New-Item -ItemType Directory -Force -Path "$stage\x86" | Out-Null
    Copy-Item $OldTsf "$stage\hajime_tsf.dll"; Copy-Item $OldTsf32 "$stage\x86\hajime_tsf.dll"
    foreach ($name in 'hajime-engine-host', 'hajime-candidate-ui', 'hajime-settings') { Copy-Item $engine "$stage\$name.exe" }
    $definition = Join-Path $Work 'v0.4.4.wxs'
    # git の出力(UTF-8)を，コンソールの文字コードで読まない
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    git -C $root show 'v0.4.4:apps/windows/installer/hajime.wxs' | Set-Content -Encoding utf8 $definition
    if ($LASTEXITCODE -ne 0) { throw 'タグ v0.4.4 の hajime.wxs を読めません' }
    if ($Fail) { $definition = Add-Failure $definition $Version $Fail }
    New-Msi $definition $Version $stage
}

# 今の置き方(tools/windows/stage.ps1)．$Broken なら，DLL の登録で必ず失敗する
# $Fail なら，その場所で必ず失敗する(Add-Failure)
function New-Package([string]$Version, [string]$Dictionary, [switch]$Broken, [string]$Fail) {
    $stage = Join-Path $Work "stage-$Version"
    foreach ($name in 'a', 'b', 'c') { New-File "$stage\data\Dictionary-$Dictionary\$name.louds" "$Dictionary $name" }
    New-File "$stage\data\NihongoKit-1\model.gguf" 'model'
    New-File "$stage\app\$Version\data-folders.txt" "Dictionary=Dictionary-$Dictionary"
    New-File "$stage\LICENSE.txt" 'license'
    New-Item -ItemType Directory -Force -Path "$stage\x86" | Out-Null
    if ($Broken) { New-File "$stage\hajime_tsf.dll" 'broken' } else { Copy-Item $Tsf "$stage\hajime_tsf.dll" }
    Copy-Item $Tsf32 "$stage\x86\hajime_tsf.dll"
    Copy-Item $Actions $stage
    foreach ($name in 'hajime-engine', 'hajime-candidates') { Copy-Item $engine "$stage\app\$Version\$name.exe" }
    Copy-Item $engine "$stage\hajime-settings.exe"
    New-Item -ItemType Directory -Force -Path "$stage\bin" | Out-Null
    Copy-Item $engine "$stage\bin\hajime-ime.exe"
    $definition = Join-Path $root 'apps\windows\installer\hajime.wxs'
    if ($Fail) { $definition = Add-Failure $definition $Version $Fail }
    New-Msi $definition $Version $stage
}

# インストーラーを動かし，そのあいだエンジンがいなかった最長の時間(ミリ秒)と終了コードを返す
function Invoke-Msi([string[]]$Arguments, [string]$Name) {
    $log = Join-Path $Work "$Name.log"
    $process = Start-Process msiexec.exe -ArgumentList ($Arguments + @('/qn', '/norestart', '/l*v', "`"$log`"")) -PassThru
    # 終わったあとで終了コードを読めるよう，ハンドルを取っておく
    $null = $process.Handle
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $last = 0; $gap = 0; $settled = $null; $limit = 300000
    # 終わったあとも 3 秒見る(終わりの近くで止められていないか)
    while ($null -eq $settled -or $clock.ElapsedMilliseconds - $settled -lt 3000) {
        $now = $clock.ElapsedMilliseconds
        if (Get-Process -Name $engines -ErrorAction SilentlyContinue) { $last = $now }
        $gap = [Math]::Max($gap, $now - $last)
        if ($null -eq $settled -and $process.HasExited) { $settled = $now }
        # 見えないエラーの画面で待つプログラムがあると，いつまでも終わらない
        if ($null -eq $settled -and $now -gt $limit) {
            Get-CimInstance Win32_Process -Filter "Name='rundll32.exe' OR Name='regsvr32.exe' OR Name='msiexec.exe' OR Name='cmd.exe'" | ForEach-Object { Write-Host "    $($_.Name): $($_.CommandLine)" }
            throw "だめ: $Name が終わらない"
        }
        Start-Sleep -Milliseconds 50
    }
    [pscustomobject]@{ Code = $process.ExitCode; Gap = $gap }
}

# 書き出してから終わったエンジン(終わった順)
function Get-Saved { if (Test-Path $saved) { @(Get-Content $saved | ForEach-Object { Split-Path (Split-Path $_) -Leaf }) -join ',' } else { '' } }

function Get-EnginePath { @(Get-Process -Name $engines -ErrorAction SilentlyContinue | ForEach-Object { $_.Path }) }

# コマンドの入り口が PATH に入っている数
function Get-CommandPathCount { @([Environment]::GetEnvironmentVariable('PATH', 'Machine') -split ';' | Where-Object { $_.TrimEnd('\') -eq "$install\bin" }).Count }

function Assert-PathRestored { Assert ([Environment]::GetEnvironmentVariable('PATH', 'Machine').TrimEnd(';') -eq $pathBefore.TrimEnd(';')) 'PATH は入れる前と同じ' }

function Assert-Installed([string]$Version, [string]$Dictionary) {
    # 1 つだけのときに文字列にならないよう，配列にする
    $paths = @(Get-EnginePath)
    Assert ($paths.Count -eq 1 -and $paths[0] -eq "$install\app\$Version\hajime-engine.exe") "$Version のエンジンだけが動いている ($paths)"
    Assert ((@(Get-ChildItem "$install\app").Name -join ',') -eq $Version) "app には $Version だけがある"
    $data = (@(Get-ChildItem "$install\data").Name | Sort-Object) -join ','
    Assert ($data -eq "Dictionary-$Dictionary,NihongoKit-1") "data には使っているものだけがある ($data)"
    Assert (Test-Path "$install\app\$Version\verification-record.json") '確かめた記録がある'
    $run = (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run').Hajime
    Assert ($run -eq "`"$install\app\$Version\hajime-engine.exe`"") "ログオンのときに起動するのは $Version ($run)"
    Assert ((Get-CommandPathCount) -eq 1 -and (Test-Path "$install\bin\hajime-ime.exe")) 'コマンドの入り口が PATH に 1 つだけある'
    $versions = (Get-Item 'HKLM:\Software\haji.men\IME\Versions').GetValueNames() -join ','
    Assert ($versions -eq $Version) "版の記録は $Version だけ ($versions)"
    $wrong = @(Test-Restored $paths[0] $Version)
    Assert ($wrong.Count -eq 0) "DLL とその登録も $Version ($($wrong -join '，'))"
}

# 失敗したあと，前の版がそのまま使えること．$Engine は前の版のエンジン，$Version は前の版(DLL のフォルダの名前)
function Test-Restored([string]$Engine, [string]$Version) {
    $wrong = @()
    # 巻き戻しは，エンジンを起動だけして戻るので，少し待つ
    foreach ($attempt in 1..50) { if ((@(Get-EnginePath) -join ',') -eq $Engine) { break }; Start-Sleep -Milliseconds 100 }
    $paths = @(Get-EnginePath) -join ','
    if ($paths -ne $Engine) { $wrong += "動いているエンジンが [$paths]" }
    $run = (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run').Hajime
    if ($run -ne "`"$Engine`"") { $wrong += "ログオンのときの起動が [$run]" }
    $class = 'CLSID\{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}\InprocServer32'
    foreach ($item in @("HKLM:\Software\Classes\$class", "$install\tsf\$Version\hajime_tsf.dll"), @("HKLM:\Software\Classes\WOW6432Node\$class", "$install\tsf\$Version\x86\hajime_tsf.dll")) {
        $registered = (Get-Item $item[0] -ErrorAction SilentlyContinue).GetValue('')
        if ($registered -ne $item[1]) { $wrong += "DLL の登録の先が [$registered]" }
        if (-not (Test-Path $item[1])) { $wrong += "$($item[1]) が無い" }
    }
    $folders = @(Get-ChildItem "$install\tsf" -Directory -Force | Where-Object Name -ne '.old').Name -join ','
    if ($folders -ne $Version) { $wrong += "tsf の中が [$folders]" }
    $wrong
}

# 前の版の DLL を読み込んだままのアプリの代わり(ほぼすべてのアプリが読み込んでいる)
function Start-Holder([string]$Dll) {
    $command = "Add-Type -Namespace N -Name K -MemberDefinition '[DllImport(`"kernel32.dll`", CharSet = CharSet.Unicode)] public static extern IntPtr LoadLibraryW(string path);'; if ([N.K]::LoadLibraryW('$Dll') -eq 0) { exit 1 }; Set-Content '$Work\held' 1; Start-Sleep 600"
    Remove-Item "$Work\held" -ErrorAction SilentlyContinue
    $holder = Start-Process powershell.exe -ArgumentList '-NoProfile', '-EncodedCommand', ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))) -PassThru -WindowStyle Hidden
    foreach ($attempt in 1..300) { if (Test-Path "$Work\held") { return $holder }; Start-Sleep -Milliseconds 100 }
    throw "$Dll を読み込めませんでした"
}

# 止めたエンジンが消え終わらない代わりに，エンジンが 1 つだけ動くための Mutex を，空いたらすぐ取って 6 秒持つ．
# そのあいだに始めた前の版のエンジンは，もう動いていると見て，すぐ終わる
function Start-Blocker {
    $command = "`$only = [Threading.Mutex]::new(`$false, 'Local\hajime-check-upgrade'); try { `$null = `$only.WaitOne() } catch [Threading.AbandonedMutexException] { }; Set-Content '$Work\blocked' 1; Start-Sleep 6; `$only.ReleaseMutex()"
    Remove-Item "$Work\blocked" -ErrorAction SilentlyContinue
    Start-Process powershell.exe -ArgumentList '-NoProfile', '-EncodedCommand', ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))) -PassThru -WindowStyle Hidden
}

$failures = @()
# $Failing(失敗する場所 → インストーラー)のどれを上書きしても，前の版に戻ること．戻らなければ，前の版($Base)を入れ直して，残りも確かめる
function Test-Failures([string]$Engine, [string]$Version, [string]$Base, $Failing, [switch]$Blocked) {
    foreach ($fail in $Failing.Keys) {
        # 登録のあとの失敗では，エンジンを止めない
        if ($Blocked -and $fail -eq 'Registered') { continue }
        $blocker = $null
        if ($Blocked) { $blocker = Start-Blocker; Start-Sleep 2 }
        $holder = Start-Holder "$install\tsf\$Version\hajime_tsf.dll"
        try {
            $result = Invoke-Msi @('/i', "`"$($Failing[$fail])`"") "fail-$fail-from-$Version-$([IO.Path]::GetFileNameWithoutExtension($Failing[$fail]))"
            $wrong = @(Test-Restored $Engine $Version)
        } finally { Stop-Process $holder -Force }
        if ($blocker) {
            if (-not (Test-Path "$Work\blocked")) { $wrong += 'エンジンが始まるのを妨げられなかった(試験になっていない)' }
            Stop-Process $blocker -Force -ErrorAction SilentlyContinue
        }
        if ($result.Code -ne 1603) { $wrong += "終了コードが $($result.Code)" }
        if (-not $wrong) {
            Write-Host "ok: $Version からの上書きが $fail で失敗しても，前の版に戻った(エンジンがいなかったのは $($result.Gap) ミリ秒)"
            continue
        }
        $script:failures += "$Version から $fail"
        Write-Host "だめ: $Version からの上書きが $fail で失敗したあと: $($wrong -join '，')"
        $null = Invoke-Msi @('/x', "`"$Base`"") "reset-remove-$fail-$Version"
        $null = Invoke-Msi @('/i', "`"$Base`"") "reset-install-$fail-$Version"
        $left = @(Test-Restored $Engine $Version)
        if ($left) { throw "前の版を入れ直せません: $($left -join '，')" }
    }
}

# 前の版の DLL が無く，登録の先も無い DLL になった状態にする
function Break-Installation([string]$Version) {
    Remove-Item "$install\tsf\$Version" -Recurse -Force
    foreach ($view in @('', ''), @('WOW6432Node\', 'x86\')) {
        Set-Item "HKLM:\Software\Classes\$($view[0])CLSID\{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}\InprocServer32" "$install\tsf\0.9.99\$($view[1])hajime_tsf.dll"
    }
}

# 並びを番号で確かめる．WiX は「前」「後」の指定から番号を決めるので，決まった結果を見る
function Assert-Sequence([string]$Msi) {
    function Call($Object, [string]$Name, [string]$Kind, $Arguments) {
        [__ComObject].InvokeMember($Name, [Reflection.BindingFlags]$Kind, $null, $Object, $Arguments)
    }
    $database = Call (New-Object -ComObject WindowsInstaller.Installer) 'OpenDatabase' 'InvokeMethod' @($Msi, 0)
    $view = Call $database 'OpenView' 'InvokeMethod' @('SELECT `Action`, `Sequence` FROM `InstallExecuteSequence`')
    $null = Call $view 'Execute' 'InvokeMethod' $null
    $numbers = @{}
    while ($row = Call $view 'Fetch' 'InvokeMethod' $null) { $numbers[(Call $row 'StringData' 'GetProperty' @(1))] = Call $row 'IntegerData' 'GetProperty' @(2) }
    $null = Call $view 'Close' 'InvokeMethod' $null
    foreach ($object in $view, $database) { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($object) }
    $order = @('CloseSettings', 'InstallValidate', 'InstallInitialize', 'InstallFiles', 'RollbackVerification', 'VerifyInstallation', 'RollbackRegister64', 'RollbackRegister32', 'RollbackUnregister64', 'RollbackUnregister32', 'Register64', 'Register32', 'InstallExecute',
        'RestoreOldVersions', 'RetireOldVersions', 'RollbackStart', 'RollbackStop', 'InstallExecuteAgain', 'SwitchSave', 'SwitchStop', 'SwitchStart', 'RemoveExistingProducts',
        'Reregister64', 'Reregister32', 'RemoveOldVersions', 'InstallFinalize', 'StartEngine', 'RestoreProfile', 'AskRestart', 'ScheduleReboot')
    for ($index = 1; $index -lt $order.Count; $index++) {
        $before = $order[$index - 1]; $after = $order[$index]
        Assert ($numbers[$before] -gt 0 -and $numbers[$before] -lt $numbers[$after]) "並び: $before → $after"
    }
}

# 進み具合の画面を出して上書きする(/passive)．$FromApp なら，アプリの「更新を確認」が .msi を取ってくる場所から入れる
function Test-Restart([string]$Msi, [string[]]$Options, [switch]$FromApp, [string]$Name) {
    Remove-Item $asked -ErrorAction SilentlyContinue
    if ($FromApp) {
        $folder = Join-Path $env:LOCALAPPDATA 'haji.men\IME\updates'
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $Msi = (Copy-Item $Msi $folder -PassThru -Force).FullName
    }
    $process = Start-Process msiexec.exe -ArgumentList (@('/i', "`"$Msi`"") + $Options + @('/l*v', "`"$(Join-Path $Work "$Name.log")`"")) -PassThru
    $null = $process.Handle
    if (-not $process.WaitForExit(300000)) { throw "だめ: $Name が終わらない" }
    # 再起動は，終わったすぐあとに始まる
    Start-Sleep 10
    Assert ($process.ExitCode -eq 3010) "${Name}: 再起動が要ることだけを返した ($($process.ExitCode))"
    $question = (@(Get-Content $asked -ErrorAction SilentlyContinue) -join ',')
    $expected = if ($FromApp) { "$install\hajime-settings.exe" } else { '' }
    Assert ($question -eq $expected) "${Name}: 再起動するかを尋ねた回数と場所 [$question]"
}

$old = New-OldPackage '0.4.4'
$first = New-Package '0.9.1' 'A'
$second = New-Package '0.9.2' 'A'
$third = New-Package '0.9.3' 'B'
$broken = New-Package '0.9.4' 'C' -Broken
$failing = [ordered]@{
    Registered = New-Package '0.9.5' 'C' -Fail Registered
    Switched = New-Package '0.9.6' 'C' -Fail Switched
    Removed = New-Package '0.9.7' 'C' -Fail Removed
}
Assert-Sequence $first

# 初めて入れるのに失敗したら，DLL の登録もファイルも残らないこと
$result = Invoke-Msi @('/i', "`"$($failing['Registered'])`"") 'fail-first-install'
Assert ($result.Code -eq 1603) "初めて入れるのに失敗した ($($result.Code))"
foreach ($view in '', 'WOW6432Node\') { Assert (-not (Test-Path "HKLM:\Software\Classes\${view}CLSID\{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}")) "DLL の登録は残っていない ($view)" }
Assert (@(Get-ChildItem $install -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0) 'ファイルは残っていない'
Assert-PathRestored

$result = Invoke-Msi @('/i', "`"$old`"") 'install-old'
Assert ($result.Code -in 0, 3010) "古い版を入れた ($($result.Code))"
Assert ((Get-EnginePath) -eq "$install\hajime-engine-host.exe") '古い版のエンジンが動いている'
Test-Failures "$install\hajime-engine-host.exe" '0.4.4' $old $failing
Test-Failures "$install\hajime-engine-host.exe" '0.4.4' $old $failing -Blocked

$result = Invoke-Msi @('/i', "`"$first`"") 'old-to-first'
Assert ($result.Code -in 0, 3010) "古い版から上書きした ($($result.Code))"
Assert ($result.Gap -lt $MaximumGap) "古い版からの上書きで，エンジンがいなかったのは $($result.Gap) ミリ秒"
Assert-Installed '0.9.1' 'A'
Assert (-not (Test-Path "$install\Dictionary") -and -not (Test-Path "$install\hajime-engine-host.exe")) '古い置き方のファイルは残っていない'

# 壊れた古い版からでも，上書きで元どおりになること
$result = Invoke-Msi @('/x', "`"$first`"") 'remove-first'
Assert ($result.Code -in 0, 3010) "削除した ($($result.Code))"
$result = Invoke-Msi @('/i', "`"$old`"") 'install-old-again'
Break-Installation '0.4.4'
$result = Invoke-Msi @('/i', "`"$first`"") 'broken-old-to-first'
Assert ($result.Code -in 0, 3010) "DLL の無くなった古い版から上書きした ($($result.Code))"
Assert-Installed '0.9.1' 'A'
Remove-Item $saved -ErrorAction SilentlyContinue

$dictionary = Get-Item "$install\data\Dictionary-A\a.louds"
$created = $dictionary.CreationTimeUtc
$result = Invoke-Msi @('/i', "`"$second`"") 'first-to-second'
Assert ($result.Code -in 0, 3010) "辞書の同じ版を上書きした ($($result.Code))"
Assert ($result.Gap -lt $MaximumGap) "エンジンがいなかったのは $($result.Gap) ミリ秒"
Assert-Installed '0.9.2' 'A'
Assert ((Get-Saved) -eq '0.9.1') "前の版は，書き出してから終わった ($(Get-Saved))"
Assert ((Get-Item "$install\data\Dictionary-A\a.louds").CreationTimeUtc -eq $created) '同じ中身の辞書は置き直していない'

$result = Invoke-Msi @('/i', "`"$third`"") 'second-to-third'
Assert ($result.Code -in 0, 3010) "辞書の違う版を上書きした ($($result.Code))"
Assert ($result.Gap -lt $MaximumGap) "エンジンがいなかったのは $($result.Gap) ミリ秒"
Assert-Installed '0.9.3' 'B'

# 2 つの名前の片方は無いので，見つからないことを失敗にしない
$running = (Get-Process -Name $engines -ErrorAction SilentlyContinue).Id
$result = Invoke-Msi @('/i', "`"$broken`"") 'third-to-broken'
Assert ((Get-Saved) -eq '0.9.1,0.9.2') "入れるのに失敗したときは，終わるように頼んでいない ($(Get-Saved))"
Assert ($result.Code -eq 1603) "壊れた版は入らない ($($result.Code))"
Assert ($running -and (Get-Process -Name $engines -ErrorAction SilentlyContinue).Id -eq $running) '失敗しても，動いていたエンジンは一度も止まっていない'
Assert-Installed '0.9.3' 'B'

Test-Failures "$install\app\0.9.3\hajime-engine.exe" '0.9.3' $third $failing
Test-Failures "$install\app\0.9.3\hajime-engine.exe" '0.9.3' $third $failing -Blocked
Assert ($failures.Count -eq 0) "どこで失敗しても前の版に戻った ($($failures -join '，'))"

$result = Invoke-Msi @('/x', "`"$third`"") 'uninstall'
Assert ($result.Code -in 0, 3010) "削除した ($($result.Code))"
Assert ((Get-EnginePath).Count -eq 0) 'エンジンは止まっている'
Assert ((Get-Saved) -match '^0\.9\.1,0\.9\.2(,0\.9\.3)+$') "削除でも，書き出してから終わった ($(Get-Saved))"
$left = @(Get-ChildItem $install -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike "$install\tsf\.old\*" })
Assert ($left.Count -eq 0) "ファイルは残っていない ($($left.FullName))"
Assert (-not (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run').Hajime) 'ログオンのときの起動は残っていない'
Assert-PathRestored
# DLL の無くなった版も削除できること
$result = Invoke-Msi @('/i', "`"$third`"") 'install-third-again'
Break-Installation '0.9.3'
$result = Invoke-Msi @('/x', "`"$third`"") 'uninstall-broken'
Assert ($result.Code -in 0, 3010) "DLL の無くなった版を削除した ($($result.Code))"
$left = @(Get-ChildItem $install -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike "$install\tsf\.old\*" })
Assert ($left.Count -eq 0) "ファイルは残っていない ($($left.FullName))"
# 登録を外す処理は DLL の中にあるので，DLL が無いと登録は残る(入れ直せば，新しい DLL を指すようになる)．今の動きとして書いておく
$left = @('', 'WOW6432Node\' | Where-Object { Test-Path "HKLM:\Software\Classes\${_}CLSID\{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}" })
Write-Host "DLL の無くなった版を削除したあとに残った登録: $($left.Count)"

# アプリの「更新を確認」からの更新で，尋ねずに再起動しないこと．公開済みの版(v0.4.4〜v0.4.19)は /promptrestart で入れる
$result = Invoke-Msi @('/i', "`"$old`"") 'install-old-for-update'
Assert ($result.Code -in 0, 3010) "古い版を入れた ($($result.Code))"
Test-Restart $first @('/passive', '/promptrestart', 'MSIRESTARTMANAGERCONTROL=Disable') -FromApp -Name 'update-from-old-app'
Assert-Installed '0.9.1' 'A'
Test-Restart $second @('/passive', '/norestart', 'MSIRESTARTMANAGERCONTROL=Disable') -FromApp -Name 'update-from-app'
Test-Restart $third @('/passive') -Name 'update-by-tool'
$result = Invoke-Msi @('/x', "`"$third`"") 'uninstall-updated'
Assert ($result.Code -in 0, 3010) "削除した ($($result.Code))"
Write-Host 'ok: 上書きの確かめを終えました'
