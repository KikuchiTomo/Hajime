# エンジンのプロセスの CPU を Percent(0.01% きざみ)までに絞る(遅い PC の代わり)．0 なら上限を外す
param([double]$Percent)
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Job {
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern IntPtr CreateJobObjectW(IntPtr a, string name);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool SetInformationJobObject(IntPtr job, int type, ref Rate rate, int size);
  [StructLayout(LayoutKind.Sequential)] public struct Rate { public uint Flags; public uint Value; }
}
'@
$engine = Get-Process hajime-engine, hajime-engine-host -ErrorAction SilentlyContinue | Select-Object -First 1
$job = [Job]::CreateJobObjectW([IntPtr]::Zero, "hajime-slow-$($engine.Id)")
if (-not [Job]::AssignProcessToJobObject($job, $engine.Handle)) { throw "ジョブに入れられません $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
$rate = New-Object Job+Rate
if ($Percent -gt 0) { $rate.Flags = 5; $rate.Value = [uint32]($Percent * 100) }
if (-not [Job]::SetInformationJobObject($job, 15, [ref]$rate, 8)) { throw "上限を付けられません $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
Write-Host "エンジン $($engine.ProcessName) $($engine.Id) の CPU の上限 $Percent %(全 CPU に対して)"
