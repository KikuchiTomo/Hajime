/// 日本語のモードのまま打ったファイル名・ドメイン(「settei.json」「example.com」「.env」)の，「.」のあとの語(R-02)．
///
/// 「.」は句点として入るので，続く語が拡張子やドメインの末尾で，前の語が名前のときだけ「.」に戻す．
/// 句点のあとに文が続くこと(「行った。ごはん」)と区別するため，決まった語だけを見る
public enum TypedFileName {
    /// 「.」のあとの語の種類
    public enum Ending: Sendable, Equatable {
        /// プログラムや設定のファイルの拡張子とドメインの末尾．前の語は英字の名前とみなす(「settei.json」)
        case code
        /// 文書や画像の拡張子．前の語は日本語のことが多い(「議事録.pdf」)
        case document
        /// ローマ字として読めてしまう拡張子(「go」→ ご)．前の語が英字のときだけ認める
        case readable
    }

    /// 打ったキー(keys)の頭にある拡張子かドメインの末尾のうち，いちばん長いもの．
    /// isFollowing は，その後ろに残ったキーが名前のあとに続く日本語かを答える(後ろに何も無いときは聞かない)
    public static func ending(atHeadOf keys: String, isFollowing: (Substring) -> Bool) -> (keys: String, kind: Ending)? {
        for length in stride(from: min(keys.count, longest), through: 1, by: -1) {
            let head = String(keys.prefix(length))
            guard let kind = kind(of: head) else { continue }
            let rest = keys.dropFirst(length)
            if rest.isEmpty || isFollowing(rest) { return (head, kind) }
        }
        return nil
    }

    /// 「.」で始まる名前(「.gitignore」)の「.」のあとの語か．拡張子だけを書くこと(「.json に書く」)もある
    public static func isDotName(_ keys: String) -> Bool {
        dotNames.contains(keys) || kind(of: keys).map { $0 != .readable } ?? false
    }

    /// 打ったキーの頭にある，「.」で始まる名前のうちいちばん長いもの
    public static func dotName(atHeadOf keys: String, isFollowing: (Substring) -> Bool) -> String? {
        for length in stride(from: min(keys.count, longest), through: 1, by: -1) {
            let head = String(keys.prefix(length)), rest = keys.dropFirst(length)
            if isDotName(head), rest.isEmpty || isFollowing(rest) { return head }
        }
        return nil
    }

    /// 国別のドメインの前に付く語(「example.co.jp」の co)
    public static func isSecondLevelDomain(_ keys: String) -> Bool { secondLevelDomains.contains(keys) }

    private static func kind(of keys: String) -> Ending? {
        if code.contains(keys) || domains.contains(keys) { return .code }
        if documents.contains(keys) { return .document }
        return readable.contains(keys) ? .readable : nil
    }

    private static let code: Set<String> = [
        "json", "jsonc", "jsonl", "yaml", "yml", "toml", "xml", "plist", "conf", "cfg", "env", "lock", "sql", "log",
        "js", "mjs", "cjs", "jsx", "ts", "tsx", "css", "scss", "html", "htm", "py", "rb", "php", "rs", "c", "h", "cc", "cpp", "hpp", "cs",
        "swift", "kt", "sh", "zsh", "bash", "ps", "md", "mdx", "gradle", "wasm", "dll", "app", "dmg", "deb", "rpm", "apk", "tar", "gz",
    ]
    private static let domains: Set<String> = ["com", "net", "org", "jp", "dev", "info", "edu", "gov", "xyz"]
    private static let documents: Set<String> = [
        "txt", "pdf", "csv", "tsv", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "png", "jpg", "jpeg", "gif", "svg", "webp", "bmp", "psd",
        "zip", "mp3", "mp4", "mov", "wav", "epub",
    ]
    private static let readable: Set<String> = ["go", "ini", "exe", "bin", "java", "lua", "vue", "io", "moe", "be"]
    private static let dotNames: Set<String> = [
        "gitignore", "gitattributes", "gitmodules", "dockerignore", "npmrc", "nvmrc", "editorconfig", "prettierrc", "eslintrc", "babelrc",
        "bashrc", "zshrc", "zshenv", "profile", "vimrc", "tmux", "ssh", "config", "local", "cache", "git", "github", "vscode",
    ]
    private static let secondLevelDomains: Set<String> = ["co", "ne", "or", "ac", "go", "gr", "ed"]
    private static let longest = 13
}
