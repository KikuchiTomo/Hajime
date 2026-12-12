import Foundation
@testable import HajimeEngine
import Testing

@Suite("Windows の子プロセスの起動")
struct ChildProcessTests {
    @Test("引数を，受け取る側で元の並びに戻せるコマンドの行にする")
    func commandLine() {
        #expect(WindowsCommandLine.make(["tar.exe", "-xzf"]) == "tar.exe -xzf")
        #expect(WindowsCommandLine.make(["C:\\Program Files\\a.exe", ""]) == "\"C:\\Program Files\\a.exe\" \"\"")
        // 囲まない引数の \\ はそのまま．囲む引用符の前の \\ と，引用符の前の \\ は重ねる
        #expect(WindowsCommandLine.make(["C:\\a\\"]) == "C:\\a\\")
        #expect(WindowsCommandLine.make(["C:\\a b\\"]) == "\"C:\\a b\\\\\"")
        #expect(WindowsCommandLine.make(["a\\\"b"]) == "\"a\\\\\\\"b\"")
    }

    #if os(Windows)
    @Test("終わりの値を返し，無いプログラムは番号を付けて断る")
    func exitStatus() throws {
        let system = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows", isDirectory: true).appendingPathComponent("System32", isDirectory: true)
        let shell = system.appendingPathComponent("cmd.exe", isDirectory: false)
        #expect(try ChildProcess(shell, arguments: ["/c", "exit", "0"]).waitUntilExit() == 0)
        #expect(try ChildProcess(shell, arguments: ["/c", "exit", "3"]).waitUntilExit() == 3)
        #expect(throws: ChildProcess.LaunchFailed(code: 2)) { try ChildProcess(system.appendingPathComponent("hajime-missing.exe", isDirectory: false)) }
    }

    @Test("子プロセスを起動しているあいだも，ほかの所で書いているファイルを置き換えられる(書いている途中のファイルを子に引き継がせない)")
    func doesNotInheritOpenFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-child-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let launches = Task.detached {
            for _ in 0..<Self.launchCount { try ArchiveTool.run(["--version"]) }
        }
        let writes = await withTaskGroup(of: Int.self) { group in
            for writer in 0..<Self.writerCount {
                group.addTask {
                    var failures = 0
                    for index in 0..<Self.writeCount {
                        let url = directory.appendingPathComponent("\(writer)-\(index % 5)", isDirectory: false)
                        do { try Data(repeating: 1, count: 20_000).write(to: url, options: .atomic) } catch { failures += 1 }
                    }
                    return failures
                }
            }
            return await group.reduce(0, +)
        }
        try await launches.value
        #expect(writes == 0)
    }

    private static let launchCount = 100
    private static let writerCount = 4
    private static let writeCount = 1500
    #endif
}
