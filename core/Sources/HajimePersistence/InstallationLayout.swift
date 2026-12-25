import Foundation

/// 配布物の中で，実行ファイルとデータがどこにあるか．
///
/// Windows では，更新のあいだも古いエンジンが動き続けられるよう，使っているファイルと場所が重ならないように置く(tools/windows/stage.ps1)．
/// - 実行ファイルと小さいデータ: `インストール先\app\<版>\`
/// - モデルと辞書: `インストール先\data\<種類>-<中身のハッシュ>\`．中身が同じなら，版が変わっても同じ場所のまま置き直さない
/// - 設定の画面(hajime-settings.exe): インストール先の直下．ピン留めと，動いているアプリが読み込んだ古い版の DLL がこの場所を使う
///
/// どの種類がどのフォルダかは，実行ファイルと同じ場所の data-folders.txt に `種類=フォルダ` の行で書いてある．
/// この一覧が無ければ(Linux の配布物・開発中)，データも実行ファイルと同じ場所にある
public struct InstallationLayout: Sendable, Equatable {
    /// データのフォルダの一覧の名前
    public static let listFileName = "data-folders.txt"
    /// 配布物のバージョン(「0.5.0」の形)を書いた，実行ファイルの隣のファイル．配布物を集めるときに作る(tools/linux/stage.sh・tools/windows/stage.ps1)
    public static let versionFileName = "version.txt"
    private static let maximumVersionBytes = 64
    private static let applicationFolder = "app"
    private static let dataFolder = "data"
    /// 一覧の大きさの上限(数行のファイル)
    private static let maximumListBytes = 64 * 1024

    /// 実行ファイルのあるフォルダ
    public let program: URL
    /// インストール先
    public let root: URL
    private let dataFolders: [String: String]

    public init(program: URL) {
        let list = (try? FileHandle(forReadingFrom: program.appendingPathComponent(Self.listFileName)))
            .flatMap { try? $0.read(upToCount: Self.maximumListBytes) }
            .flatMap { String(bytes: $0, encoding: .utf8) }
        self.init(program: program, list: list)
    }

    init(program: URL, list: String?) {
        self.program = program
        let parent = program.deletingLastPathComponent()
        root = parent.lastPathComponent.lowercased() == Self.applicationFolder ? parent.deletingLastPathComponent() : program
        dataFolders = list.map(Self.parse) ?? [:]
    }

    /// 配布物のバージョン．書いたファイルが無いか，形が違えば nil(開発中)
    public var version: String? {
        (try? FileHandle(forReadingFrom: program.appendingPathComponent(Self.versionFileName)))
            .flatMap { try? $0.read(upToCount: Self.maximumVersionBytes) }
            .flatMap { String(bytes: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { !$0.isEmpty && $0.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || $0 == "." } ? $0 : nil }
    }

    /// name の種類のデータ(Dictionary・Zenzai など)のフォルダ
    public func data(_ name: String) -> URL {
        guard let folder = dataFolders[name] else { return program.appendingPathComponent(name, isDirectory: true) }
        return root.appendingPathComponent(Self.dataFolder, isDirectory: true).appendingPathComponent(folder, isDirectory: true)
    }

    private static func parse(_ list: String) -> [String: String] {
        var folders: [String: String] = [:]
        for line in list.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, isFolderName(parts[0]), isFolderName(parts[1]) else { continue }
            folders[parts[0]] = parts[1]
        }
        return folders
    }

    /// data の外を指せない，1 つのフォルダの名前か
    private static func isFolderName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
