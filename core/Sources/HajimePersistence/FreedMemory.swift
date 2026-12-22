#if canImport(Glibc)
import Glibc
#elseif os(Windows)
import CWindowsProcess
#endif

/// 使い終わって空いたメモリーを OS に返す．
///
/// glibc は，空いたところをあとで使い回すために手元に残す．変換は大きさの違う値を多く作っては捨てるので，使い回せないすき間がたまり，
/// 使っている量の何倍にもなる(Linux，400 文を打ったあとで，使っている約 170 MB に対して空きが約 310 MB)．
/// Windows でも，malloc(UCRT)が使うプロセスのヒープが，小さい確保の空きを手元に残す．Swift の値・C++ の値・ggml の領域は，どれもこのヒープから確保する．
/// 返しても中身は変わらないので，変換の結果は同じ．返したところを次に使うときだけ，OS から受け取り直す時間がかかる
public enum FreedMemory {
    #if canImport(Glibc)
    /// glibc の malloc_trim．Swift の Glibc からは見えないので，動いている C ライブラリから探す
    private static let trim: (@convention(c) (Int) -> Int32)? = dlsym(nil, "malloc_trim").map { unsafeBitCast($0, to: (@convention(c) (Int) -> Int32).self) }
    #endif

    /// 返せる環境か
    public static var isSupported: Bool {
        #if canImport(Glibc)
        trim != nil
        #elseif os(Windows)
        true
        #else
        false
        #endif
    }

    /// 空いたメモリーを返す．時間がかかるので，打鍵を待たせないスレッドで呼ぶ
    public static func returnToSystem() {
        #if canImport(Glibc)
        _ = trim?(0)
        #elseif os(Windows)
        _ = hajime_heap_return()
        #endif
    }
}
