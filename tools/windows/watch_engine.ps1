# エンジンのプロセスと，パイプの口を 1 秒ごとに記録する(中身は読まない)．変わったときだけ書く
param([string]$Output)
Add-Type @'
using System; using System.IO.Pipes; using System.Runtime.InteropServices;
public static class Probe {
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetNamedPipeServerProcessId(Microsoft.Win32.SafeHandles.SafePipeHandle pipe, out uint id);
  public static string Try(string name) {
    try { using (var pipe = new NamedPipeClientStream(".", name, PipeDirection.InOut)) { pipe.Connect(200); uint id; GetNamedPipeServerProcessId(pipe.SafePipeHandle, out id); return "つながる(相手 " + id + ")"; } }
    catch (Exception e) { return "つながらない(" + e.GetType().Name + ")"; }
  }
}
'@
$last = ''
while ($true) {
  $engines = (Get-Process hajime-engine, hajime-engine-host -ErrorAction SilentlyContinue | Sort-Object Id | ForEach-Object { "$($_.Id)@$($_.StartTime.ToString('HH:mm:ss'))" }) -join ' '
  $pipes = [IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -match 'hajime.*engine$' } | ForEach-Object { $_.Substring(9) } | Sort-Object -Unique
  $state = "エンジン [$engines] パイプ $(@($pipes).Count) " + (($pipes | ForEach-Object { [Probe]::Try($_) }) -join ' ')
  if ($state -ne $last) { "$([DateTimeOffset]::Now.ToString('HH:mm:ss.fff')) $state" | Add-Content -Encoding utf8 $Output; $last = $state }
  Start-Sleep 1
}
