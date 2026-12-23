// 確認用: サーバーのプロセスが終わったあと，つないだままのクライアントがいると，同じ名前のパイプを作り直せるか
using System; using System.Diagnostics; using System.IO; using System.Runtime.InteropServices; using System.Threading;
static class P {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr CreateNamedPipeW(string n, uint open, uint mode, uint max, uint o, uint i, uint t, IntPtr sa);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool ConnectNamedPipe(IntPtr h, IntPtr o);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr CreateFileW(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern bool WaitNamedPipeW(string n, uint ms);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetNamedPipeServerProcessId(IntPtr h, out uint id);
    static readonly IntPtr Bad = new IntPtr(-1);
    static IntPtr Make(string n, bool first, out int error) {
        IntPtr h = CreateNamedPipeW(n, 3u | (first ? 0x00080000u : 0u), 8u, 255, 65536, 65536, 0, IntPtr.Zero);
        error = h == Bad ? Marshal.GetLastWin32Error() : 0; return h;
    }
    static IntPtr Open(string n, out int error) { IntPtr h = CreateFileW(n, 0xC0000000u, 0, IntPtr.Zero, 3, 0, IntPtr.Zero); error = h == Bad ? Marshal.GetLastWin32Error() : 0; return h; }
    static string R(int e) { return e == 0 ? "できた" : "失敗 " + e; }
    static int Main(string[] a) {
        int e;
        if (a.Length > 0) { // サーバー: つないだものを受けて，次の口も用意し，殺されるまで待つ
            IntPtr h = Make(a[0], true, out e); if (e != 0) return e; File.WriteAllText(a[1], "1");
            while (true) { ConnectNamedPipe(h, IntPtr.Zero); h = Make(a[0], false, out e); }
        }
        string self = Process.GetCurrentProcess().MainModule.FileName;
        foreach (int clients in new[] { 0, 1, 3 }) for (int round = 1; round <= 3; round++) {
            string name = @"\\.\pipe\hajime-orphan-" + Guid.NewGuid(), ready = Path.GetTempFileName(); File.Delete(ready);
            var server = Process.Start(new ProcessStartInfo(self, "\"" + name + "\" \"" + ready + "\"") { UseShellExecute = false });
            while (!File.Exists(ready)) Thread.Sleep(10);
            var held = new IntPtr[clients];
            for (int i = 0; i < clients; i++) { do { held[i] = Open(name, out e); Thread.Sleep(20); } while (e != 0); }
            Thread.Sleep(200); server.Kill(); server.WaitForExit(); Thread.Sleep(1000);
            Console.WriteLine("== つないだままのクライアント " + clients + "，" + round + " 回目");
            IntPtr first = Make(name, true, out e); Console.WriteLine("  1 秒後，初めの口として作る: " + R(e)); if (e == 0) CloseHandle(first);
            Console.WriteLine("  WaitNamedPipe: " + (WaitNamedPipeW(name, 300) ? "できた" : "失敗 " + Marshal.GetLastWin32Error()));
            IntPtr c = Open(name, out e); Console.WriteLine("  つなぐ: " + R(e)); if (e == 0) CloseHandle(c);
            IntPtr more = Make(name, false, out e); Console.WriteLine("  初めの口の印なしで作る: " + R(e));
            if (e == 0) { c = Open(name, out e); uint id = 0; if (e == 0) GetNamedPipeServerProcessId(c, out id); Console.WriteLine("    そこへつなぐ: " + R(e) + (id == Process.GetCurrentProcess().Id ? "，相手は新しいサーバー" : "，相手 " + id)); if (e == 0) CloseHandle(c); CloseHandle(more); }
            Thread.Sleep(10000);
            first = Make(name, true, out e); Console.WriteLine("  さらに 10 秒後，初めの口として作る: " + R(e)); if (e == 0) CloseHandle(first);
            foreach (var h in held) CloseHandle(h);
            first = Make(name, true, out e); Console.WriteLine("  クライアントが閉じたすぐあと: " + R(e)); if (e == 0) CloseHandle(first);
        }
        return 0;
    }
}
