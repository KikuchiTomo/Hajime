# エンジンのメインスレッドを止めたまま，500 ミリ秒ごとに進み(progress)を尋ね，値の増え方を記録する(止まっているあいだに増えないか)
param([int]$Seconds = 60)
Add-Type @'
using System; using System.Collections.Generic; using System.IO; using System.IO.Pipes; using System.Text; using System.Text.RegularExpressions; using System.Threading; using System.Runtime.InteropServices; using System.Diagnostics;
public static class Margin {
  [DllImport("kernel32.dll")] static extern IntPtr OpenThread(uint access, bool inherit, uint id);
  [DllImport("kernel32.dll")] static extern uint SuspendThread(IntPtr thread);
  [DllImport("kernel32.dll")] static extern uint ResumeThread(IntPtr thread);
  static string Ask(Stream pipe, string body) {
    var text = Encoding.UTF8.GetBytes(body); pipe.Write(BitConverter.GetBytes(text.Length), 0, 4); pipe.Write(text, 0, text.Length); pipe.Flush();
    var head = Read(pipe, 4); return Encoding.UTF8.GetString(Read(pipe, BitConverter.ToInt32(head, 0)));
  }
  static byte[] Read(Stream pipe, int count) { var data = new byte[count]; int at = 0; while (at < count) { int n = pipe.Read(data, at, count - at); if (n == 0) throw new EndOfStreamException(); at += n; } return data; }
  public static string Run(string name, int clients, int seconds, int engine, bool suspend) {
    IntPtr main = IntPtr.Zero;
    if (suspend) {
      ProcessThread first = null; foreach (ProcessThread one in Process.GetProcessById(engine).Threads) if (first == null || one.StartTime < first.StartTime) first = one;
      main = OpenThread(2, false, (uint)first.Id); if (main == IntPtr.Zero || SuspendThread(main) == uint.MaxValue) return "メインスレッドを止められません";
    }
    var all = new List<long>[clients]; var threads = new List<Thread>(); string failed = "";
    for (int k = 0; k < clients; k++) {
      int me = k; all[me] = new List<long>();
      var thread = new Thread(() => {
        try {
          Thread.Sleep(me * 170);
          using (var pipe = new NamedPipeClientStream(".", name, PipeDirection.InOut)) {
            pipe.Connect(5000); Ask(pipe, "{\"id\":0,\"body\":{\"type\":\"hello\",\"protocolVersion\":4}}");
            for (int i = 0; i < seconds * 2; i++) { all[me].Add(long.Parse(Regex.Match(Ask(pipe, "{\"id\":" + (i + 1) + ",\"body\":{\"type\":\"progress\"}}"), "\"value\":(\\d+)").Groups[1].Value)); Thread.Sleep(500); }
          }
        } catch (Exception e) { failed = e.GetType().Name + " " + e.Message; }
      }); thread.Start(); threads.Add(thread);
    }
    foreach (var thread in threads) thread.Join();
    if (suspend) ResumeThread(main);
    var text = new StringBuilder();
    for (int k = 0; k < clients; k++) {
      var v = all[k]; if (v.Count < 5) { text.Append(" 答えが足りない " + failed); continue; }
      int still = 0, longest = 0; var at = new List<string>();
      for (int i = 1; i < v.Count; i++) { if (v[i] != v[i - 1]) { still = 0; at.Add((i * 0.5).ToString("0.0") + "秒+" + (v[i] - v[i - 1])); } else { still++; longest = Math.Max(longest, still); } }
      text.Append(" [つなぐ側 " + (k + 1) + ": 初めの 3 回のあとの増え方 " + (v[v.Count - 1] - v[3]) + "，増えなかった最長 " + (longest * 0.5) + " 秒，増えた時 " + string.Join(" ", at.ToArray()) + "]");
    }
    return text.ToString();
  }
}
'@
$name = ([IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -match 'hajime.*engine$' } | Select-Object -First 1).Substring(9)
$engine = (Get-Process hajime-engine, hajime-engine-host -ErrorAction SilentlyContinue | Select-Object -First 1).Id
# 止めるのは slow.exe の stophold(計算しているスレッドを選ぶ)に任せ，こちらは尋ねるだけ．前後に 1% に絞ったエンジンで打つ
foreach ($clients in 1, 2, 1, 2) {
  $log = "$env:RUNNER_TEMP\hold.txt"; Remove-Item $log -ErrorAction SilentlyContinue
  $hold = Start-Process "$env:RUNNER_TEMP\slow.exe" -ArgumentList 'stophold' -RedirectStandardOutput $log -PassThru
  foreach ($try in 1..60) { Start-Sleep 1; if ((Test-Path $log) -and ((Get-Content $log -Raw) -match 'stophold')) { break } }
  Write-Host "余裕`t$((Get-Content $log -Encoding UTF8) -match 'stophold') $Seconds 秒，つなぐ側 ${clients}:$([Margin]::Run($name, $clients, $Seconds, $engine, $false))"
  $hold.WaitForExit(60000) | Out-Null; Start-Sleep 20
}
Write-Host "余裕`t止めずに何もしていない $Seconds 秒:$([Margin]::Run($name, 1, $Seconds, $engine, $false))"
